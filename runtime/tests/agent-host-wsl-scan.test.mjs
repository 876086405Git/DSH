// Windows WSL three-layer anti-cold-start discovery (wsl-scan.js) and AgentHub integration.
import assert from 'node:assert/strict';
import { existsSync, mkdtempSync, readFileSync, rmSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { test } from 'node:test';
import {
  WslScanner,
  buildWslProbeScript,
  classifyWslSource,
  decodeWslOutput,
  indexWslMatches,
  isWindowsMountedPath,
  parseLxssDistros,
  parseRunningDistros,
  parseWslBatchOutput,
} from '../agent-host/lib/agents/wsl-scan.js';
import { CliEnvironmentManager } from '../agent-host/lib/agents/cli-env.js';
import { AgentHub as HostHub } from '../agent-host/lib/agents/hub.js';
import { AgentHub as BridgeHub } from '../bridge/dsh-go-bridge/lib/agents/hub.js';
import { createAgentCommands as hostCommands } from '../agent-host/lib/agents/commands.js';
import { createAgentCommands as bridgeCommands } from '../bridge/dsh-go-bridge/lib/agents/commands.js';
import { createAgentRoutes as hostRoutes } from '../agent-host/lib/agents/routes.js';
import { createAgentRoutes as bridgeRoutes } from '../bridge/dsh-go-bridge/lib/agents/routes.js';

function makeTempDir(t) {
  const dir = mkdtempSync(join(tmpdir(), 'wsl-scan-test-'));
  t.after(() => rmSync(dir, { recursive: true, force: true, maxRetries: 10, retryDelay: 100 }));
  return dir;
}

function toUtf16Le(text, { bom = true } = {}) {
  const body = Buffer.from(text, 'utf16le');
  return bom ? Buffer.concat([Buffer.from([0xff, 0xfe]), body]) : body;
}

// ── Decoding & parsing unit tests ─────────────────────────────────────────────

test('decodeWslOutput handles UTF-16LE with BOM, UTF-16LE without BOM, UTF-8 BOM, and plain UTF-8', () => {
  assert.equal(decodeWslOutput(toUtf16Le('Ubuntu\r\nDebian\r\n', { bom: true })), 'Ubuntu\r\nDebian\r\n');
  assert.equal(decodeWslOutput(toUtf16Le('Ubuntu-24.04\r\n', { bom: false })), 'Ubuntu-24.04\r\n');
  assert.equal(decodeWslOutput(Buffer.concat([Buffer.from([0xef, 0xbb, 0xbf]), Buffer.from('Alpine\n')])), 'Alpine\n');
  assert.equal(decodeWslOutput(Buffer.from('Ubuntu\n', 'utf8')), 'Ubuntu\n');
});

test('parseLxssDistros and parseRunningDistros filter docker-desktop* and dedupe case-insensitively', () => {
  const regOut = [
    '',
    'HKEY_CURRENT_USER\\Software\\Microsoft\\Windows\\CurrentVersion\\Lxss\\{1111}',
    '    DistributionName    REG_SZ    Ubuntu-24.04',
    '',
    'HKEY_CURRENT_USER\\Software\\Microsoft\\Windows\\CurrentVersion\\Lxss\\{2222}',
    '    DistributionName    REG_SZ    docker-desktop',
    '',
    'HKEY_CURRENT_USER\\Software\\Microsoft\\Windows\\CurrentVersion\\Lxss\\{3333}',
    '    DistributionName    REG_SZ    docker-desktop-data',
    '',
    'HKEY_CURRENT_USER\\Software\\Microsoft\\Windows\\CurrentVersion\\Lxss\\{4444}',
    '    DistributionName    REG_SZ    Debian',
  ].join('\r\n');
  assert.deepEqual(parseLxssDistros(regOut), ['Ubuntu-24.04', 'Debian']);

  const runningOut = toUtf16Le('Ubuntu-24.04\r\ndocker-desktop\r\nDOCKER-DESKTOP-DATA\r\n', { bom: false });
  assert.deepEqual(parseRunningDistros(runningOut), ['Ubuntu-24.04']);
});

test('isWindowsMountedPath and parseWslBatchOutput reject Windows drvfs/9p paths and classify Linux sources', () => {
  assert.equal(isWindowsMountedPath('/mnt/c/Users/demo/AppData/Roaming/npm/claude'), true);
  assert.equal(isWindowsMountedPath('/mnt/d/tools/codex'), true);
  assert.equal(isWindowsMountedPath('/win/c/bin/claude', ['/win/c']), true);
  assert.equal(isWindowsMountedPath('/home/dev/.local/bin/claude'), false);
  assert.equal(isWindowsMountedPath('/mnt/linux-data/bin/claude'), false);

  assert.equal(classifyWslSource('/home/dev/.nvm/versions/node/v22.0.0/bin/codex'), 'nvm');
  assert.equal(classifyWslSource('/home/dev/.local/share/fnm/aliases/default/bin/claude'), 'fnm');
  assert.equal(classifyWslSource('/home/dev/.bun/bin/opencode'), 'bun');
  assert.equal(classifyWslSource('/home/dev/.volta/bin/gemini'), 'volta');
  assert.equal(classifyWslSource('/home/dev/.local/bin/claude'), 'local-bin');

  const nonce = 'testnonce123';
  const rawOutput = [
    'Welcome to Ubuntu 24.04 LTS (MOTD banner noise)',
    `__DSH_WSL_BEGIN_${nonce}__`,
    'MOUNT\t/win/c',
    'CLI\tclaude\tclaude\t/home/dev/.local/bin/claude\t/home/dev/.local/bin/claude\t2.1.12 (Claude Code)',
    'CLI\tcodex\tcodex\t/mnt/c/Users/dev/AppData/Roaming/npm/codex\t/mnt/c/Users/dev/AppData/Roaming/npm/codex\t0.177.4',
    'CLI\tacp:gemini\tgemini\t/home/dev/.local/bin/gemini\t/win/c/Users/dev/gemini.exe\t1.0.0',
    'CLI\tacp:opencode\topencode\t/home/dev/.bun/bin/opencode\t/home/dev/.bun/bin/opencode\t0.4.1',
    `__DSH_WSL_END_${nonce}__`,
    'logout',
  ].join('\n');

  const clis = parseWslBatchOutput(Buffer.from(rawOutput, 'utf8'), nonce);
  assert.deepEqual(clis, [
    {
      backendId: 'claude',
      command: 'claude',
      executablePath: '/home/dev/.local/bin/claude',
      version: '2.1.12',
      source: 'local-bin',
    },
    {
      backendId: 'acp:opencode',
      command: 'opencode',
      executablePath: '/home/dev/.bun/bin/opencode',
      version: '0.4.1',
      source: 'bun',
    },
  ]);
});

// ── WslScanner three-layer anti-cold-start tests ──────────────────────────────

test('Layer 1 hard gate: 0 registered distros or enabled=false makes ZERO wsl.exe calls', async t => {
  const root = makeTempDir(t);
  let wslCalls = 0;

  const emptyScanner = new WslScanner({
    dataRoot: root,
    platform: 'win32',
    runReg: async () => '',
    runWsl: async () => { wslCalls += 1; return { ok: true, stdout: Buffer.alloc(0), durationMs: 1 }; },
  });
  assert.deepEqual(await emptyScanner.scan(), { available: false, enabled: true, distros: [] });
  assert.equal(wslCalls, 0);

  const disabledScanner = new WslScanner({
    dataRoot: root,
    platform: 'win32',
    runReg: async () => '    DistributionName    REG_SZ    Ubuntu\r\n',
    runWsl: async () => { wslCalls += 1; return { ok: true, stdout: Buffer.alloc(0), durationMs: 1 }; },
  });
  assert.deepEqual(await disabledScanner.scan({ enabled: false }), { available: true, enabled: false, distros: [] });
  assert.equal(wslCalls, 0);

  const macScanner = new WslScanner({
    dataRoot: root,
    platform: 'darwin',
    runReg: async () => { throw new Error('must not query Windows registry on darwin'); },
    runWsl: async () => { throw new Error('must not call wsl.exe on darwin'); },
  });
  assert.deepEqual(await macScanner.scan(), { available: false, enabled: true, distros: [] });
});

test('Layer 2 & 3: probes ONLY running distros once, persists cache, and serves asleep distros from cache without waking them', async t => {
  const root = makeTempDir(t);
  let now = 1_700_000_000_000;
  let runningNames = ['Ubuntu', 'docker-desktop'];
  const wslInvocations = [];
  const regOut = [
    '    DistributionName    REG_SZ    Ubuntu',
    '    DistributionName    REG_SZ    Debian',
    '    DistributionName    REG_SZ    docker-desktop',
  ].join('\r\n');

  const scanner = new WslScanner({
    dataRoot: root,
    platform: 'win32',
    now: () => now,
    nonce: () => 'fixednonce',
    runReg: async () => regOut,
    runWsl: async args => {
      wslInvocations.push(args);
      if (args[0] === '-l') {
        return { ok: true, stdout: toUtf16Le(`${runningNames.join('\r\n')}\r\n`, { bom: true }), elapsedMs: 20 };
      }
      assert.equal(args[0], '-d');
      assert.equal(args[1], 'Ubuntu', 'must NEVER invoke wsl -d on stopped Debian distro');
      assert.equal(args[2], '--exec');
      assert.equal(args[3], 'sh');
      assert.equal(args[4], '-lc');
      const payload = [
        '__DSH_WSL_BEGIN_fixednonce__',
        'CLI\tclaude\tclaude\t/home/u/.local/bin/claude\t/home/u/.local/bin/claude\t2.0.1',
        'CLI\tcodex\tcodex\t/home/u/.nvm/versions/node/v22.1.0/bin/codex\t/home/u/.nvm/versions/node/v22.1.0/bin/codex\t0.177.4',
        '__DSH_WSL_END_fixednonce__',
      ].join('\n');
      return { ok: true, stdout: Buffer.from(payload, 'utf8'), elapsedMs: 40 };
    },
  });

  // First scan: Ubuntu is running (probed once), Debian is asleep (never woken).
  const first = await scanner.scan();
  assert.equal(first.available, true);
  assert.equal(first.enabled, true);
  assert.equal(first.distros.length, 2);
  assert.equal(first.distros[0].name, 'Ubuntu');
  assert.equal(first.distros[0].state, 'running');
  assert.equal(first.distros[0].clis.length, 2);
  assert.equal(first.distros[1].name, 'Debian');
  assert.equal(first.distros[1].state, 'asleep');
  assert.deepEqual(first.distros[1].clis, []);
  assert.equal(wslInvocations.length, 2, '1x -l --running -q + 1x single batch probe for Ubuntu');

  const cacheFile = join(root, 'wsl-scan-cache.json');
  assert.equal(existsSync(cacheFile), true);
  assert.equal(JSON.parse(readFileSync(cacheFile, 'utf8')).distros.Ubuntu.clis.length, 2);

  // Fast mode returns cached snapshot with ZERO additional wsl.exe invocations.
  const fastSnapshot = await scanner.scan({ fast: true });
  assert.equal(wslInvocations.length, 2);
  assert.equal(fastSnapshot.distros[0].clis.length, 2);

  // Now Ubuntu stops -> fresh scanner reads wsl-scan-cache.json and returns Ubuntu as asleep with cached CLIs, never calling `wsl -d Ubuntu`.
  runningNames = [];
  now += 60_000;
  const afterStop = await scanner.scan({ refresh: true });
  assert.equal(afterStop.distros[0].name, 'Ubuntu');
  assert.equal(afterStop.distros[0].state, 'asleep');
  assert.equal(afterStop.distros[0].probedAt, 1_700_000_000_000);
  assert.equal(afterStop.distros[0].clis.length, 2);
  assert.equal(wslInvocations.length, 3, 'only 1x -l --running -q; zero wsl -d probes for asleep distros');

  const byBackend = indexWslMatches(afterStop);
  assert.deepEqual(byBackend.get('claude'), [{
    distro: 'Ubuntu',
    executablePath: '/home/u/.local/bin/claude',
    version: '2.0.1',
    source: 'local-bin',
    state: 'asleep',
  }]);
});

test('Layer 2 circuit breaker skips wsl.exe for cooldown window after slow >=5s failure', async t => {
  const root = makeTempDir(t);
  let now = 1_700_000_000_000;
  let wslCalls = 0;

  const scanner = new WslScanner({
    dataRoot: root,
    platform: 'win32',
    now: () => now,
    runReg: async () => '    DistributionName    REG_SZ    Ubuntu\r\n',
    runWsl: async () => {
      wslCalls += 1;
      return { ok: false, stdout: Buffer.alloc(0), elapsedMs: 5_200 };
    },
  });

  await scanner.scan();
  assert.equal(wslCalls, 1);

  // 10s later (past 3s running TTL, still within 30s circuit breaker): must NOT invoke wsl.exe.
  now += 10_000;
  await scanner.scan();
  assert.equal(wslCalls, 1, 'circuit breaker must hold off slow failing wsl.exe');

  // After 31s cooldown expires: retries wsl.exe.
  now += 25_000;
  await scanner.scan();
  assert.equal(wslCalls, 2);
});

test('Layer 2 & 3 resilience: truncated/failed probe preserves cached CLIs, fast non-zero running check caches 3s, and probe script keeps IFS clean', async t => {
  const script = buildWslProbeScript('nonce1');
  assert.doesNotMatch(script, /\bold_ifs=/, 'is_win_path and dir loop must not share old_ifs in POSIX sh');
  assert.match(script, /\(sort -rV 2>\/dev\/null \|\| sort -r\)/, 'must fall back cleanly on BusyBox sort');
  assert.deepEqual(
    parseWslBatchOutput(Buffer.from('__DSH_WSL_BEGIN_nonce1__\nCLI\tclaude\tclaude\t/usr/bin/claude\t/usr/bin/claude\t1.0.0\n'), 'nonce1'),
    [],
    'truncated output missing END sentinel must not be treated as complete',
  );

  const root = makeTempDir(t);
  let now = 1_700_000_000_000;
  let phase = 'healthy';
  let listCalls = 0;
  const scanner = new WslScanner({
    dataRoot: root,
    platform: 'win32',
    now: () => now,
    nonce: () => 'resnonce',
    runReg: async () => '    DistributionName    REG_SZ    Ubuntu\r\n',
    runWsl: async args => {
      if (args[0] === '-l') {
        listCalls += 1;
        if (phase === 'no-running-nonzero') return { ok: false, stdout: Buffer.alloc(0), elapsedMs: 15, timedOut: false };
        return { ok: true, stdout: toUtf16Le('Ubuntu\r\n'), elapsedMs: 10, timedOut: false };
      }
      if (phase === 'healthy') {
        return {
          ok: true,
          stdout: Buffer.from('__DSH_WSL_BEGIN_resnonce__\nCLI\tclaude\tclaude\t/home/u/.local/bin/claude\t/home/u/.local/bin/claude\t2.4.0\n__DSH_WSL_END_resnonce__\n'),
          elapsedMs: 25,
          timedOut: false,
        };
      }
      // Simulated truncated error output (no END sentinel) or timeout.
      return { ok: false, stdout: Buffer.from('wsl: error mounting distro\n'), elapsedMs: 100, timedOut: false };
    },
  });

  const healthy = await scanner.scan();
  assert.equal(healthy.distros[0].clis.length, 1);

  // Failed/truncated refresh must preserve prior cached CLIs instead of overwriting with [].
  phase = 'broken-output';
  now += 60_000;
  const preserved = await scanner.scan({ refresh: true });
  assert.equal(preserved.distros[0].clis.length, 1, 'prior cached CLIs must survive failed probe');
  assert.equal(preserved.distros[0].clis[0].version, '2.4.0');
  assert.equal(JSON.parse(readFileSync(join(root, 'wsl-scan-cache.json'), 'utf8')).distros.Ubuntu.clis.length, 1);

  // Fast non-zero exit from `wsl -l --running -q` (e.g. 0 running distros) caches empty set for 3s.
  phase = 'no-running-nonzero';
  now += 60_000;
  const beforeCalls = listCalls;
  await scanner.scan({ refresh: true });
  now += 1_000;
  await scanner.scan();
  assert.equal(listCalls, beforeCalls + 1, 'fast non-zero exit must be cached for RUNNING_TTL_MS');
});

// ── AgentHub + routes + commands WSL integration (both host & bridge) ─────────

for (const [name, Hub, commandsFactory, routesFactory] of [
  ['host', HostHub, hostCommands, hostRoutes],
  ['bridge', BridgeHub, bridgeCommands, bridgeRoutes],
]) {
  test(`${name}: listSnapshot, HTTP route, and WS command attach top-level wsl and per-backend wslMatches`, async t => {
    const root = makeTempDir(t);
    const scanner = new WslScanner({
      dataRoot: root,
      platform: 'win32',
      nonce: () => 'hubnonce',
      runReg: async () => '    DistributionName    REG_SZ    Ubuntu\r\n',
      runWsl: async args => {
        if (args[0] === '-l') return { ok: true, stdout: toUtf16Le('Ubuntu\r\n'), elapsedMs: 10 };
        return {
          ok: true,
          stdout: Buffer.from('__DSH_WSL_BEGIN_hubnonce__\nCLI\tclaude\tclaude\t/home/u/.local/bin/claude\t/home/u/.local/bin/claude\t2.3.4\n__DSH_WSL_END_hubnonce__\n'),
          elapsedMs: 20,
        };
      },
    });
    const stubCliEnv = new CliEnvironmentManager({
      platform: 'win32',
      home: root,
      execPath: process.execPath,
      runReg: async () => '',
      existsSync: () => false,
    });
    const backend = id => ({
      id,
      descriptor: { label: id },
      detect: async () => ({ installed: false }),
    });
    const hub = new Hub({
      dataRoot: root,
      cliEnv: stubCliEnv,
      wslScanner: scanner,
      load: async () => ({
        CLAUDE_SDK_VERSION: '0.9.9',
        claudeBackend: backend('claude'),
        codexBackend: backend('codex'),
        ACP_PRESETS: [],
        useClaudeSdkModule() {},
        closeAllCodexHubs() {},
      }),
    });
    t.after(() => hub.dispose());

    const commands = commandsFactory(hub);
    const wsRes = await commands.list({});
    assert.equal(wsRes.wsl.available, true);
    assert.equal(wsRes.wsl.enabled, true);
    assert.equal(wsRes.wsl.distros[0].name, 'Ubuntu');
    const claude = wsRes.backends.find(b => b.id === 'claude');
    assert.deepEqual(claude.wslMatches, [{
      distro: 'Ubuntu',
      executablePath: '/home/u/.local/bin/claude',
      version: '2.3.4',
      source: 'local-bin',
      state: 'running',
    }]);
    assert.equal(wsRes.backends.find(b => b.id === 'codex').wslMatches, undefined);

    // HTTP ?wsl=0 omits WSL snapshot.
    let reply;
    const route = routesFactory({ getHub: () => hub, send: (_res, status, body) => { reply = { status, body }; } });
    t.after(() => route.dispose());
    await route.handle({ method: 'GET' }, {}, '/dsh-go/v1/agent-backends', new URL('http://fixture/dsh-go/v1/agent-backends?wsl=0'));
    assert.equal(reply.status, 200);
    assert.equal(reply.body.wsl, undefined);

    // Standalone WSL refresh (`only: [], wsl: true`) still attaches wslMatches even on unknown rows.
    const hubFresh = new Hub({
      dataRoot: root,
      cliEnv: stubCliEnv,
      wslScanner: scanner,
      load: async () => ({
        CLAUDE_SDK_VERSION: '0.9.9',
        claudeBackend: backend('claude'),
        codexBackend: backend('codex'),
        ACP_PRESETS: [],
        useClaudeSdkModule() {},
        closeAllCodexHubs() {},
      }),
    });
    t.after(() => hubFresh.dispose());
    const wslOnly = await commandsFactory(hubFresh).list({ only: [], wsl: true });
    assert.equal(wslOnly.wsl.available, true);
    assert.equal(wslOnly.backends.find(b => b.id === 'claude').unknown, true);
    assert.equal(wslOnly.backends.find(b => b.id === 'claude').wslMatches?.length, 1);

    // Persisting scanWsl: false keeps available=true, enabled=false, distros=[] with zero WSL matches.
    await commands.settings({ scanWsl: false });
    const disabled = await commands.list({});
    assert.deepEqual(disabled.wsl, { available: true, enabled: false, distros: [] });
    assert.equal(disabled.backends.find(b => b.id === 'claude').wslMatches, undefined);
  });
}
