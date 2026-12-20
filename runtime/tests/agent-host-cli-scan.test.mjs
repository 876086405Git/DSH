// Cross-platform CLI environment synthesis, custom path overrides, fast two-phase
// scan, non-silent diagnostics, scanWsl persistence, and host/bridge parity.
import assert from 'node:assert/strict';
import { EventEmitter } from 'node:events';
import { mkdirSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { test } from 'node:test';
import {
  CliEnvironmentManager,
  dedupePathEntries,
  expandWindowsEnvVars,
  injectNodeDir,
  normalizeEnv,
  parseRegQueryValues,
  readPosixLoginShellEnv,
  readWindowsRegistryEnvironment,
  resolveCliEnvironment,
  splitPathEnv,
} from '../agent-host/lib/agents/cli-env.js';
import { CliPaths, normalizeOverridePath } from '../agent-host/lib/agents/cli-paths.js';
import { AgentHub as HostHub } from '../agent-host/lib/agents/hub.js';
import { AgentHub as BridgeHub } from '../bridge/dsh-go-bridge/lib/agents/hub.js';
import { createAgentCommands as hostCommands } from '../agent-host/lib/agents/commands.js';
import { createAgentCommands as bridgeCommands } from '../bridge/dsh-go-bridge/lib/agents/commands.js';
import { createAgentRoutes as hostRoutes } from '../agent-host/lib/agents/routes.js';
import { createAgentRoutes as bridgeRoutes } from '../bridge/dsh-go-bridge/lib/agents/routes.js';
import { findDsh } from '../agent-host/lib/dsh.js';
import { managerCommand } from '../agent-host/lib/agents/package-install.js';

const WINDOWS = process.platform === 'win32';

function makeTempDir(t, prefix = 'cli-scan-test-') {
  const dir = mkdtempSync(join(tmpdir(), prefix));
  t.after(() => rmSync(dir, { recursive: true, force: true, maxRetries: 10, retryDelay: 100 }));
  return dir;
}

function fakeChildProcess({ stdout = '', exitCode = 0, delayMs = 0, error } = {}) {
  const child = new EventEmitter();
  child.pid = 424242;
  child.stdout = new EventEmitter();
  child.kill = () => {};
  setTimeout(() => {
    if (error) {
      child.emit('error', error);
      return;
    }
    if (stdout) child.stdout.emit('data', Buffer.from(stdout, 'utf8'));
    child.emit('close', exitCode);
  }, delayMs);
  return child;
}

// ── cli-env.js unit tests ─────────────────────────────────────────────────────

test('splitPathEnv strips matching quotes and drops empty entries on Windows and POSIX', () => {
  assert.deepEqual(
    splitPathEnv('"C:\\Program Files\\nodejs"; ;\'C:\\Tools\\My Bin\';C:\\Windows\\System32;', 'win32'),
    ['C:\\Program Files\\nodejs', 'C:\\Tools\\My Bin', 'C:\\Windows\\System32'],
  );
  assert.deepEqual(
    splitPathEnv('"/opt/my bin"::/usr/local/bin:\'/home/user/a b\'', 'linux'),
    ['/opt/my bin', '/usr/local/bin', '/home/user/a b'],
  );
});

test('dedupePathEntries normalizes slashes and casing on Windows while preserving drive root', () => {
  assert.deepEqual(
    dedupePathEntries(['C:\\Tools\\Bin\\', 'c:/tools/bin', 'C:\\', 'c:\\', '"C:\\Tools\\Bin"'], 'win32'),
    ['C:\\Tools\\Bin\\', 'C:\\'],
  );
  assert.deepEqual(
    dedupePathEntries(['/usr/local/bin/', '/usr/local/bin', '/', '/opt/bin'], 'darwin'),
    ['/usr/local/bin/', '/', '/opt/bin'],
  );
});

test('normalizeEnv reconciles Path/PATH case-insensitively on Windows and supports unsetting', () => {
  const merged = normalizeEnv({ Path: 'C:\\Old', KEEP: '1', DROP: 'x' }, { PATH: 'C:\\New', DROP: undefined }, 'win32');
  assert.equal(merged.PATH, 'C:\\New');
  assert.equal(Object.hasOwn(merged, 'Path'), false);
  assert.equal(merged.KEEP, '1');
  assert.equal(Object.hasOwn(merged, 'DROP'), false);
});

test('injectNodeDir appends bundled node directory without duplicating existing entry', () => {
  const winAdded = injectNodeDir({ Path: 'C:\\Windows\\System32' }, 'C:\\App\\data\\node\\node.exe', 'win32');
  assert.equal(winAdded.Path, 'C:\\Windows\\System32;C:\\App\\data\\node');
  const winDedup = injectNodeDir({ Path: 'c:\\app\\data\\node\\;C:\\Windows' }, 'C:\\App\\data\\node\\node.exe', 'win32');
  assert.equal(winDedup.Path, 'c:\\app\\data\\node\\;C:\\Windows');
});

test('expandWindowsEnvVars expands nested variables, stops cycles, and caps recursion at 32', () => {
  const vars = {
    A: '%B%\\leaf',
    B: '%C%\\mid',
    C: 'C:\\Root',
    LOOP1: '%LOOP2%',
    LOOP2: '%LOOP1%',
    SELF: '%SELF%\\x',
  };
  for (let i = 0; i < 40; i += 1) vars[`D${i}`] = `%D${i + 1}%`;
  vars.D40 = 'END';
  const lookup = key => vars[key];

  assert.equal(expandWindowsEnvVars('%A%', lookup), 'C:\\Root\\mid\\leaf');
  assert.equal(expandWindowsEnvVars('%LOOP1%', lookup), '%LOOP1%');
  assert.equal(expandWindowsEnvVars('%SELF%', lookup), '%SELF%\\x');
  assert.equal(expandWindowsEnvVars('%UNKNOWN%\\bin', lookup), '%UNKNOWN%\\bin');
  // Depth cap prevents runaway expansion past 32 levels.
  assert.equal(expandWindowsEnvVars('%D0%', lookup, 32), '%D32%');
});

test('readWindowsRegistryEnvironment merges HKCU + HKLM PATH with priority expansion and fnm default', async () => {
  const userOut = [
    '',
    'HKEY_CURRENT_USER\\Environment',
    '    Path    REG_EXPAND_SZ    %USERPROFILE%\\AppData\\Roaming\\npm;"%CUSTOM_TOOLS%\\bin"',
    '    CUSTOM_TOOLS    REG_EXPAND_SZ    %USERPROFILE%\\DevTools',
    '    PNPM_HOME    REG_SZ    C:\\Users\\demo\\AppData\\Local\\pnpm',
    '    FNM_DIR    REG_SZ    C:\\Users\\demo\\fnm-root',
  ].join('\r\n');
  const systemOut = [
    '',
    'HKEY_LOCAL_MACHINE\\SYSTEM\\CurrentControlSet\\Control\\Session Manager\\Environment',
    '    Path    REG_EXPAND_SZ    %SystemRoot%\\System32;C:\\Program Files\\nodejs',
    '    CUSTOM_TOOLS    REG_SZ    C:\\SystemFallback',
  ].join('\r\n');

  assert.equal(parseRegQueryValues(userOut).PATH.type, 'REG_EXPAND_SZ');

  const reg = await readWindowsRegistryEnvironment({
    baseEnv: { USERPROFILE: 'C:\\Users\\demo', SystemRoot: 'C:\\Windows' },
    home: 'C:\\Users\\demo',
    runReg: async args => (args[1].startsWith('HKCU') ? userOut : systemOut),
    existsSync: p => p === 'C:\\Users\\demo\\fnm-root\\aliases\\default\\installation',
  });

  assert.deepEqual(reg.userEntries, ['C:\\Users\\demo\\AppData\\Roaming\\npm', 'C:\\Users\\demo\\DevTools\\bin']);
  assert.deepEqual(reg.systemEntries, ['C:\\Windows\\System32', 'C:\\Program Files\\nodejs']);
  assert.deepEqual(reg.fnmDirs, ['C:\\Users\\demo\\fnm-root\\aliases\\default\\installation']);
  assert.equal(reg.extraVars.PNPM_HOME, 'C:\\Users\\demo\\AppData\\Local\\pnpm');

  const resolved = await resolveCliEnvironment({
    platform: 'win32',
    baseEnv: { Path: 'C:\\ProcOnly', USERPROFILE: 'C:\\Users\\demo', SystemRoot: 'C:\\Windows' },
    home: 'C:\\Users\\demo',
    execPath: 'C:\\App\\data\\node\\node.exe',
    runReg: async args => (args[1].startsWith('HKCU') ? userOut : systemOut),
    existsSync: p => p === 'C:\\Users\\demo\\fnm-root\\aliases\\default\\installation',
  });

  const entries = splitPathEnv(resolved.env.Path, 'win32');
  assert.equal(entries[0], 'C:\\ProcOnly');
  assert.ok(entries.includes('C:\\Users\\demo\\AppData\\Roaming\\npm'));
  assert.ok(entries.includes('C:\\Users\\demo\\DevTools\\bin'));
  assert.ok(entries.includes('C:\\Users\\demo\\fnm-root\\aliases\\default\\installation'));
  assert.ok(entries.includes('C:\\Program Files\\nodejs'));
  assert.equal(entries.at(-1), 'C:\\App\\data\\node');
});

test('readPosixLoginShellEnv whitelists shell, falls back from -ilc to -lc, and strips MOTD banners', async () => {
  const calls = [];
  const probed = await readPosixLoginShellEnv({
    baseEnv: { SHELL: '/bin/zsh', PATH: '/usr/bin' },
    home: '/Users/tester',
    execPath: '/app/node/bin/node',
    platform: 'darwin',
    spawnImpl: (shell, args, opts) => {
      calls.push({ shell, args: args.slice(0, -1), detached: opts.detached, probeFlag: opts.env.DSH_GO_SHELL_PROBE });
      const mark = opts.env.DSH_GO_ENV_MARK;
      // First attempt (-i -l -c) outputs only MOTD without sentinel, simulating hung/failed interactive rc.
      if (args.includes('-i')) return fakeChildProcess({ stdout: 'Welcome to zsh!\n', exitCode: 1 });
      const payload = JSON.stringify({ PATH: '/opt/homebrew/bin:/Users/tester/.local/bin', VOLTA_HOME: '/Users/tester/.volta', SHLVL: '2', DSH_GO_SHELL_PROBE: '1' });
      return fakeChildProcess({ stdout: `Banner line\n${mark}${payload}${mark}\ntrailing noise\n`, exitCode: 0 });
    },
  });

  assert.equal(calls.length, 2);
  assert.equal(calls[0].shell, '/bin/zsh');
  assert.deepEqual(calls[0].args, ['-i', '-l', '-c']);
  assert.equal(calls[0].detached, true);
  assert.equal(calls[0].probeFlag, '1');
  assert.deepEqual(calls[1].args, ['-l', '-c']);
  assert.equal(probed.PATH, '/opt/homebrew/bin:/Users/tester/.local/bin');
  assert.equal(probed.VOLTA_HOME, '/Users/tester/.volta');
  assert.equal(Object.hasOwn(probed, 'SHLVL'), false);
  assert.equal(Object.hasOwn(probed, 'DSH_GO_SHELL_PROBE'), false);

  // Unknown shell outside whitelist falls back to safe default (/bin/sh on linux).
  const badShellCalls = [];
  await readPosixLoginShellEnv({
    baseEnv: { SHELL: '/usr/local/bin/evil-shell' },
    home: '/home/tester',
    execPath: '/app/node',
    platform: 'linux',
    spawnImpl: (shell, args) => {
      badShellCalls.push(shell);
      return fakeChildProcess({ stdout: '', exitCode: 1 });
    },
  });
  assert.equal(badShellCalls[0], '/bin/sh');
});

test('CliEnvironmentManager caches within TTL and forces re-read on refresh=true', async () => {
  let regCalls = 0;
  const manager = new CliEnvironmentManager({
    platform: 'win32',
    home: 'C:\\Users\\demo',
    execPath: 'C:\\App\\node.exe',
    ttlMs: 15_000,
    runReg: async args => {
      if (args[1].startsWith('HKCU')) {
        regCalls += 1;
        return `\r\nHKEY_CURRENT_USER\\Environment\r\n    Path    REG_SZ    C:\\Rev${regCalls}\r\n`;
      }
      return '';
    },
    existsSync: () => false,
  });

  const first = await manager.resolve({ baseEnv: { PATH: 'C:\\Base' } });
  const second = await manager.resolve({ baseEnv: { PATH: 'C:\\Base' } });
  assert.equal(regCalls, 1);
  assert.ok(first.env.PATH.includes('C:\\Rev1'));
  assert.equal(second.env.PATH, first.env.PATH);

  const refreshed = await manager.resolve({ baseEnv: { PATH: 'C:\\Base' }, refresh: true });
  assert.equal(regCalls, 2);
  assert.ok(refreshed.env.PATH.includes('C:\\Rev2'));
});

test('DSH_GO_NO_HOST_ENV_PROBE skips Windows registry and POSIX shell probes while keeping bundled Node', async () => {
  let regCalls = 0;
  let spawnCalls = 0;
  const win = await resolveCliEnvironment({
    platform: 'win32',
    baseEnv: { PATH: 'C:\\Isolated', DSH_GO_NO_HOST_ENV_PROBE: '1' },
    home: 'C:\\Users\\iso',
    execPath: 'C:\\App\\node\\node.exe',
    runReg: async () => { regCalls += 1; return ''; },
  });
  assert.equal(regCalls, 0);
  assert.deepEqual(splitPathEnv(win.env.PATH, 'win32'), ['C:\\Isolated', 'C:\\App\\node']);

  const mac = await resolveCliEnvironment({
    platform: 'darwin',
    baseEnv: { PATH: '/isolated/bin', DSH_GO_NO_HOST_ENV_PROBE: 'true' },
    home: '/Users/iso',
    execPath: '/app/node/bin/node',
    spawnImpl: () => { spawnCalls += 1; return fakeChildProcess(); },
  });
  assert.equal(spawnCalls, 0);
  assert.deepEqual(splitPathEnv(mac.env.PATH, 'darwin'), ['/isolated/bin', '/app/node/bin']);
});

// ── cli-paths.js unit tests ───────────────────────────────────────────────────

test('normalizeOverridePath validates input and CliPaths persists atomically', async t => {
  assert.equal(normalizeOverridePath(null), null);
  assert.equal(normalizeOverridePath('   '), null);
  assert.equal(normalizeOverridePath('  "C:\\My Tools\\claude.exe"  '), 'C:\\My Tools\\claude.exe');
  assert.throws(() => normalizeOverridePath('C:\\bad\0path'), { code: 'bad-request' });
  assert.throws(() => normalizeOverridePath('C:\\bad\npath'), { code: 'bad-request' });
  assert.throws(() => normalizeOverridePath('x'.repeat(4097)), { code: 'bad-request' });
  assert.throws(() => normalizeOverridePath(123), { code: 'bad-request' });

  const root = makeTempDir(t, 'cli-paths-');
  const store = new CliPaths(root);
  assert.equal(await store.set('claude', '"C:\\Bin\\claude.exe"'), 'C:\\Bin\\claude.exe');
  assert.equal(store.getSync('claude'), 'C:\\Bin\\claude.exe');

  const reloaded = new CliPaths(root);
  assert.equal(reloaded.getSync('claude'), 'C:\\Bin\\claude.exe');
  assert.deepEqual(await reloaded.all(), { claude: 'C:\\Bin\\claude.exe' });

  assert.equal(await reloaded.set('claude', ''), null);
  assert.equal(reloaded.getSync('claude'), undefined);
  assert.deepEqual(JSON.parse(readFileSync(join(root, 'cli-paths.json'), 'utf8')), {});
});

// ── Hub / Routes / Commands tests (both host and bridge) ──────────────────────

function makeHubFixture(t, Hub, commandsFactory, routesFactory, {
  detectImpl,
  locateImpl,
  readPackageVersion,
  invalidateScanCache,
  cliEnv,
  wslScanner,
} = {}) {
  const root = makeTempDir(t, 'hub-scan-');
  const detectCalls = [];
  const openCalls = [];
  const specs = new Map();

  const makeBackend = (id, label, spec) => ({
    id,
    descriptor: { label },
    async detect(host) {
      detectCalls.push({ id, host, command: spec?.command });
      if (detectImpl) return detectImpl(id, host, spec);
      return { installed: id === 'codex', version: id === 'codex' ? '1.2.3' : undefined };
    },
    async open(target, host) {
      openCalls.push({ id, target, host, command: spec?.command });
      return {
        ref: { backendId: id, sessionId: 's1' },
        cwd: target.cwd ?? root,
        status: 'idle',
        capabilities: {},
        history: async () => [{ type: 'session.ready', sessionId: 's1', cwd: target.cwd ?? root }],
        subscribe: () => () => {},
        submit: async () => ({ accepted: true }),
        cancel: async () => ({ outcome: 'confirmed', stillQueued: [] }),
        dispose: async () => {},
      };
    },
  });

  const module = {
    CLAUDE_SDK_VERSION: '0.9.9',
    claudeBackend: makeBackend('claude', 'Claude Code'),
    codexBackend: makeBackend('codex', 'Codex'),
    ACP_PRESETS: [{ key: 'gemini', label: 'Gemini CLI', command: 'gemini', args: ['--acp'] }],
    createAcpBackend: spec => {
      specs.set(`acp:${spec.key}`, spec);
      return makeBackend(`acp:${spec.key}`, spec.label, spec);
    },
    useClaudeSdkModule() {},
    closeAllCodexHubs() {},
    ...(locateImpl ? { locateExecutable: locateImpl } : {}),
    ...(readPackageVersion ? { readPackageVersion } : {}),
    ...(invalidateScanCache ? { invalidateScanCache } : {}),
  };

  const stubCliEnv = cliEnv ?? new CliEnvironmentManager({
    platform: 'win32',
    home: root,
    execPath: process.execPath,
    runReg: async () => '',
    existsSync: () => false,
  });

  const hub = new Hub({
    dataRoot: root,
    load: async () => module,
    cliEnv: stubCliEnv,
    ...(wslScanner ? { wslScanner } : {}),
  });
  t.after(() => hub.dispose());

  let lastReply;
  const route = routesFactory({
    getHub: () => hub,
    send: (_res, status, body) => { lastReply = { status, body }; },
  });
  t.after(() => route.dispose());

  return {
    root,
    hub,
    commands: commandsFactory(hub),
    route,
    getReply: () => lastReply,
    detectCalls,
    openCalls,
    specs,
  };
}

for (const [name, Hub, commandsFactory, routesFactory] of [
  ['host', HostHub, hostCommands, hostRoutes],
  ['bridge', BridgeHub, bridgeCommands, bridgeRoutes],
]) {
  test(`${name}: mode=fast locates binaries without running detect(), distinguishes checking/needs-component/not-installed, and does not poison full cache`, async t => {
    const locatedMap = {
      claude: { executablePath: '/opt/bin/claude', source: 'homebrew', offPath: true },
      codex: { executablePath: '/usr/local/bin/codex', source: 'npm', offPath: false },
    };
    const f = makeHubFixture(t, Hub, commandsFactory, routesFactory, {
      locateImpl: cmd => locatedMap[cmd],
      readPackageVersion: path => (path.includes('codex') ? '0.177.4' : undefined),
    });

    const url = new URL('http://fixture/dsh-go/v1/agent-backends?mode=fast&wsl=0');
    await f.route.handle({ method: 'GET' }, {}, url.pathname, url);
    assert.equal(f.getReply().status, 200);
    assert.equal(f.detectCalls.length, 0, 'fast mode must not spawn backend.detect()');
    const byId = Object.fromEntries(f.getReply().body.backends.map(b => [b.id, b]));
    assert.equal(byId.claude.status, 'needs-component');
    assert.equal(byId.claude.cliFound, true);
    assert.equal(byId.claude.executablePath, '/opt/bin/claude');
    assert.equal(byId.claude.source, 'homebrew');
    assert.equal(byId.claude.offPath, true);
    assert.deepEqual(byId.claude.install, { kind: 'claude-sdk', version: '0.9.9' });

    assert.equal(byId.codex.status, 'checking');
    assert.equal(byId.codex.cliFound, true);
    assert.equal(byId.codex.executablePath, '/usr/local/bin/codex');
    assert.equal(byId.codex.version, '0.177.4');
    assert.equal(byId.codex.install, undefined, 'checking must not flash an install button');

    assert.equal(byId['acp:gemini'].status, 'not-installed');
    assert.equal(byId['acp:gemini'].cliFound, false);

    // Subsequent full scan must still probe because fast results are not cached in #detected.
    const full = await f.commands.list({ wsl: false });
    assert.equal(f.detectCalls.length, 3);
    assert.equal(full.backends.find(b => b.id === 'codex').status, 'ready');

    // Warm full cache is reused directly in subsequent mode=fast calls.
    const warmFast = await f.commands.list({ mode: 'fast', wsl: false });
    assert.equal(f.detectCalls.length, 3);
    assert.equal(warmFast.backends.find(b => b.id === 'codex').status, 'ready');

    // Invalid mode or wsl query param returns 400 bad-request.
    await f.route.handle({ method: 'GET' }, {}, '/dsh-go/v1/agent-backends', new URL('http://fixture/dsh-go/v1/agent-backends?mode=bogus'));
    assert.equal(f.getReply().status, 400);
    assert.equal(f.getReply().body.error.code, 'bad-request');
    await f.route.handle({ method: 'GET' }, {}, '/dsh-go/v1/agent-backends', new URL('http://fixture/dsh-go/v1/agent-backends?wsl=maybe'));
    assert.equal(f.getReply().status, 400);
    assert.equal(f.getReply().body.error.code, 'bad-request');
  });

  test(`${name}: detect() exceptions and timeouts surface broken status, diagnostic, and executablePath instead of silent not-installed`, async t => {
    const f = makeHubFixture(t, Hub, commandsFactory, routesFactory, {
      locateImpl: cmd => (cmd === 'codex' ? { executablePath: '/bin/codex', source: 'npm', offPath: false } : undefined),
      detectImpl: async id => {
        if (id === 'codex') throw new Error('EACCES: permission denied spawning codex');
        return { installed: false };
      },
    });

    const { backends } = await f.commands.list({ only: ['codex'], wsl: false });
    const codex = backends.find(b => b.id === 'codex');
    assert.equal(codex.installed, false);
    assert.equal(codex.status, 'broken');
    assert.equal(codex.cliFound, true);
    assert.equal(codex.executablePath, '/bin/codex');
    assert.match(codex.diagnostic, /EACCES/);
    assert.match(codex.hint, /EACCES/);
  });

  test(`${name}: backend-path-set persists override, re-detects immediately, applies to open() and login, and clears cleanly`, async t => {
    let invalidated = 0;
    const f = makeHubFixture(t, Hub, commandsFactory, routesFactory, {
      invalidateScanCache: () => { invalidated += 1; },
      locateImpl: (cmd, opts) => {
        const target = opts?.executableOverride ?? cmd;
        return target.includes('custom-gemini') ? { executablePath: target, source: 'path', offPath: false } : undefined;
      },
      detectImpl: async (id, host, spec) => {
        if (id === 'acp:gemini' && spec.command.includes('custom-gemini')) {
          return { installed: true, version: '2.0.0', executablePath: spec.command, source: 'override' };
        }
        if (id === 'codex' && host.executableOverride) {
          return { installed: true, version: '0.999.0', executablePath: host.executableOverride, source: 'override' };
        }
        return { installed: false };
      },
    });

    const fakeBin = join(f.root, WINDOWS ? 'custom-gemini.exe' : 'custom-gemini');
    writeFileSync(fakeBin, 'stub', { mode: 0o755 });

    // Set override on ACP preset.
    const setRes = await f.commands['backend-path-set']({ backend: 'acp:gemini', path: `"${fakeBin}"` });
    assert.equal(setRes.backend, 'acp:gemini');
    assert.equal(setRes.overridePath, fakeBin);
    assert.equal(setRes.item.installed, true);
    assert.equal(setRes.item.status, 'ready');
    assert.equal(setRes.item.overridePath, fakeBin);
    assert.equal(setRes.item.executablePath, fakeBin);
    assert.ok(invalidated >= 1);

    // Opening a session passes the overridden spec.command and host.executableOverride.
    await f.hub.start({ backendId: 'acp:gemini', target: { kind: 'create', cwd: f.root } });
    assert.equal(f.openCalls.at(-1).command, fakeBin);
    assert.equal(f.openCalls.at(-1).host.executableOverride, fakeBin);

    // Set override on Codex -> injects CODEX_EXECUTABLE and executableOverride on open().
    const fakeCodex = join(f.root, WINDOWS ? 'my-codex.cmd' : 'my-codex');
    writeFileSync(fakeCodex, WINDOWS ? '@echo off\r\nexit /b 0\r\n' : '#!/bin/sh\nexit 0\n', { mode: 0o755 });
    const codexRes = await f.commands['backend-path-set']({ backend: 'codex', path: fakeCodex });
    assert.equal(codexRes.item.installed, true);
    await f.hub.start({ backendId: 'codex', target: { kind: 'create', cwd: f.root } });
    assert.equal(f.openCalls.at(-1).host.executableOverride, fakeCodex);
    assert.equal(f.openCalls.at(-1).host.env.CODEX_EXECUTABLE, fakeCodex);

    // Auth/login also honors the custom overridePath even when PATH does not contain the CLI.
    const fakeLoginCodex = join(f.root, WINDOWS ? 'login-codex.cmd' : 'login-codex');
    const loginJs = join(f.root, 'login-codex.js');
    writeFileSync(loginJs, 'if (process.argv.slice(2).join(" ") === "login status") process.exit(0); process.exit(1);\n');
    writeFileSync(
      fakeLoginCodex,
      WINDOWS ? `@ECHO off\r\n"${process.execPath}" "${loginJs}" %*\r\n` : `#!/bin/sh\nexec "${process.execPath}" "${loginJs}" "$@"\n`,
      { mode: 0o755 },
    );
    await f.commands['backend-path-set']({ backend: 'codex', path: fakeLoginCodex });
    const savedPath = process.env.PATH;
    const savedOpenAi = process.env.OPENAI_API_KEY;
    const savedCodexKey = process.env.CODEX_API_KEY;
    delete process.env.OPENAI_API_KEY;
    delete process.env.CODEX_API_KEY;
    process.env.PATH = '';
    try {
      const loginStatus = await f.hub.authBackend('codex', 'status');
      assert.equal(loginStatus.auth, 'ok');
    } finally {
      process.env.PATH = savedPath;
      if (savedOpenAi !== undefined) process.env.OPENAI_API_KEY = savedOpenAi;
      if (savedCodexKey !== undefined) process.env.CODEX_API_KEY = savedCodexKey;
    }

    // acp:pi overridePath pointing to pi-acp still resolves sibling `pi` for host login.
    const piDir = join(f.root, 'pi-bundle');
    const piEntryDir = join(piDir, 'node_modules', '@earendil-works', 'pi-coding-agent', 'dist', 'bundle');
    mkdirSync(piEntryDir, { recursive: true });
    writeFileSync(join(piEntryDir, 'cli.js'), '// stub pi sdk entry\n');
    const piAcpFile = join(piDir, WINDOWS ? 'pi-acp.cmd' : 'pi-acp');
    const piCliFile = join(piDir, WINDOWS ? 'pi.cmd' : 'pi');
    writeFileSync(piAcpFile, WINDOWS ? '@echo off\r\n' : '#!/bin/sh\n', { mode: 0o755 });
    writeFileSync(piCliFile, WINDOWS ? '@echo off\r\n' : '#!/bin/sh\n', { mode: 0o755 });
    const { AgentLogin } = await import('../agent-host/lib/agents/login.js');
    const piLogin = new AgentLogin({
      resolveOverride: id => (id === 'acp:pi' ? piAcpFile : undefined),
      resolveEnv: () => ({ PATH: '' }),
    });
    assert.equal(piLogin.installed('acp:pi'), true, 'acp:pi override pointing to pi-acp resolves sibling pi');

    // Validation rejects unknown backend and control characters.
    await assert.rejects(f.commands['backend-path-set']({ backend: 'acp:nope', path: fakeBin }), { code: 'unknown-backend' });
    await assert.rejects(f.commands['backend-path-set']({ backend: 'codex', path: 'bad\0path' }), { code: 'bad-request' });

    // Clearing override with null restores default command and re-detects.
    const cleared = await f.commands['backend-path-set']({ backend: 'acp:gemini', path: null });
    assert.equal(cleared.overridePath, null);
    assert.equal(cleared.item.overridePath, undefined);
    assert.equal(cleared.item.installed, false);
    assert.equal(f.specs.get('acp:gemini').command, 'gemini');
  });

  test(`${name}: settings persists scanWsl and validates boolean type`, async t => {
    const f = makeHubFixture(t, Hub, commandsFactory, routesFactory);
    const initial = await f.commands.settings({});
    assert.equal(Object.hasOwn(initial, 'scanWsl'), false, 'default response preserves backward compatibility');
    const updated = await f.commands.settings({ scanWsl: false });
    assert.equal(updated.scanWsl, false);
    assert.throws(() => f.commands.settings({ scanWsl: 'yes' }), { code: 'bad-request' });

    // Persisted value survives a brand new Hub against the same dataRoot.
    const hub2 = new Hub({ dataRoot: f.root, load: async () => { throw new Error('must not load'); } });
    t.after(() => hub2.dispose());
    assert.equal((await hub2.settings()).scanWsl, false);
  });
}

// ── dsh.js & package-install.js quoted PATH tests ─────────────────────────────

test('findDsh and managerCommand locate binaries inside quoted PATH directories with spaces', t => {
  const root = makeTempDir(t, 'quoted-path-');
  const spacedDir = join(root, 'My Spaced Tools');
  mkdirSync(spacedDir, { recursive: true });
  const dshName = WINDOWS ? 'dsh.exe' : 'dsh';
  const dshFile = join(spacedDir, dshName);
  writeFileSync(dshFile, 'stub', { mode: 0o755 });

  const foundDsh = findDsh({ home: root, env: { PATH: `"${spacedDir}"` } });
  assert.ok(foundDsh);
  assert.equal(foundDsh.file, dshFile);

  if (!WINDOWS) {
    const pnpmFile = join(spacedDir, 'pnpm');
    writeFileSync(pnpmFile, '#!/bin/sh\n', { mode: 0o755 });
    const foundMgr = managerCommand('pnpm', { env: { PATH: `"${spacedDir}"` } });
    assert.equal(foundMgr?.file, pnpmFile);
  }
});

// ── agent-host vs bridge mirror parity ────────────────────────────────────────

test('agent-host and bridge lib/agents modules remain in sync', () => {
  const hostDir = new URL('../agent-host/lib/agents/', import.meta.url);
  const bridgeDir = new URL('../bridge/dsh-go-bridge/lib/agents/', import.meta.url);
  const identical = [
    'cli-env.js',
    'cli-paths.js',
    'wsl-scan.js',
    'hub.js',
    'commands.js',
    'login.js',
    'session-settings.js',
    'package-install.js',
    'claude-sdk.js',
  ];
  for (const file of identical) {
    const a = readFileSync(new URL(file, hostDir), 'utf8');
    const b = readFileSync(new URL(file, bridgeDir), 'utf8');
    assert.equal(a, b, `${file} must be identical between agent-host and bridge`);
  }
  const hostRoutesBody = readFileSync(new URL('routes.js', hostDir), 'utf8').split("import { AgentError } from './hub.js';")[1];
  const bridgeRoutesBody = readFileSync(new URL('routes.js', bridgeDir), 'utf8').split("import { AgentError } from './hub.js';")[1];
  assert.ok(hostRoutesBody && bridgeRoutesBody);
  assert.equal(hostRoutesBody, bridgeRoutesBody, 'routes.js implementation must stay identical between agent-host and bridge');

  const hostBundle = readFileSync(new URL('../vendor/agent-backends/agent-backends.mjs', hostDir), 'utf8');
  const bridgeBundle = readFileSync(new URL('../vendor/agent-backends/agent-backends.mjs', bridgeDir), 'utf8');
  assert.equal(hostBundle, bridgeBundle, 'vendored agent-backends.mjs must stay identical between agent-host and bridge');
});

// ── End-to-end integration with real vendored agent-backends.mjs ──────────────

test('real vendored agent-backends.mjs exports discovery API and drives mode=fast + full detect + backend-path-set end to end', async t => {
  const vendor = await import('../agent-host/lib/vendor/agent-backends/agent-backends.mjs');
  for (const name of [
    'discoverExecutable',
    'discoverExecutables',
    'locateExecutable',
    'getUserBinDirs',
    'invalidateScanCache',
    'readPackageVersion',
    'isGuiExecutable',
    'splitPathEnv',
    'normalizeEnv',
  ]) {
    assert.equal(typeof vendor[name], 'function', `vendored bundle must export ${name}`);
  }

  const root = makeTempDir(t, 'vendor-e2e-');
  const fakeNpmDir = join(root, 'My Tools', 'npm');
  const codexPkgDir = join(fakeNpmDir, 'node_modules', '@openai', 'codex');
  const codexBinDir = join(codexPkgDir, 'bin');
  mkdirSync(codexBinDir, { recursive: true });
  writeFileSync(join(codexPkgDir, 'package.json'), JSON.stringify({ name: '@openai/codex', version: '0.199.1' }));
  const codexEntry = join(codexBinDir, 'codex.js');
  writeFileSync(codexEntry, 'console.log("codex-cli 0.199.1");\n', { mode: 0o755 });
  const codexLauncher = join(fakeNpmDir, WINDOWS ? 'codex.cmd' : 'codex');
  writeFileSync(
    codexLauncher,
    WINDOWS
      ? '@ECHO off\r\nnode "%~dp0node_modules\\@openai\\codex\\bin\\codex.js" %*\r\n'
      : `#!/bin/sh\nexec "${process.execPath}" "${codexEntry}" "$@"\n`,
    { mode: 0o755 },
  );

  // Synthetic Windows registry PATH containing the spaced quoted npm dir.
  const cliEnv = new CliEnvironmentManager({
    platform: process.platform,
    home: root,
    execPath: process.execPath,
    runReg: async args => (args[1].startsWith('HKCU')
      ? `\r\nHKEY_CURRENT_USER\\Environment\r\n    Path    REG_SZ    "${fakeNpmDir}"\r\n`
      : ''),
    existsSync: () => false,
  });

  const savedPath = process.env.PATH;
  const savedCodexExec = process.env.CODEX_EXECUTABLE;
  delete process.env.CODEX_EXECUTABLE;
  // On POSIX, simulate PATH containing the fake npm dir; on Windows, cliEnv injects it from registry!
  process.env.PATH = WINDOWS ? '' : fakeNpmDir;
  t.after(() => {
    process.env.PATH = savedPath;
    if (savedCodexExec !== undefined) process.env.CODEX_EXECUTABLE = savedCodexExec;
    else delete process.env.CODEX_EXECUTABLE;
  });

  const hub = new HostHub({ dataRoot: root, cliEnv });
  t.after(() => hub.dispose());
  const commands = hostCommands(hub);

  // Phase 1: mode=fast locates codex via registry-synthesized PATH and reads packageVersion with zero subprocesses.
  const fast = await commands.list({ mode: 'fast', only: ['codex'], wsl: false });
  const fastCodex = fast.backends.find(b => b.id === 'codex');
  assert.equal(fastCodex.status, 'checking');
  assert.equal(fastCodex.cliFound, true);
  assert.equal(fastCodex.executablePath, codexLauncher);
  assert.equal(fastCodex.version, '0.199.1');

  // Phase 2: full detection runs real vendored codexBackend.detect(host) with host.env.
  const full = await commands.list({ only: ['codex'], wsl: false });
  const fullCodex = full.backends.find(b => b.id === 'codex');
  assert.equal(fullCodex.installed, true);
  assert.equal(fullCodex.status, 'ready');
  assert.equal(fullCodex.executablePath, codexLauncher);
  assert.equal(fullCodex.version, '0.199.1');

  // Setting a nonexistent overridePath marks codex as broken (never silently falls back to PATH).
  const missingPath = join(root, 'does-not-exist-codex.exe');
  const broken = await commands['backend-path-set']({ backend: 'codex', path: missingPath });
  assert.equal(broken.overridePath, missingPath);
  assert.equal(broken.item.installed, false);
  assert.equal(broken.item.status, 'broken');
  assert.equal(broken.item.overridePath, missingPath);
  assert.ok(broken.item.diagnostic);

  // Clearing override restores auto-discovery and ready status.
  const restored = await commands['backend-path-set']({ backend: 'codex', path: '' });
  assert.equal(restored.overridePath, null);
  assert.equal(restored.item.installed, true);
  assert.equal(restored.item.status, 'ready');
});
