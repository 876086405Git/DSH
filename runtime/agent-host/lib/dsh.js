// The person's own DSH on this computer, when there is one: found, reused when it already runs, started
// when asked, installed when asked. Its settings and keys are never touched: it is only run as
// `dsh web --host 127.0.0.1 --port 0 --no-open`, like the app does over SSH (remote_bootstrap.dart).
import { execFile, spawn } from 'node:child_process';
import { closeSync, existsSync, openSync, readdirSync, readFileSync, statSync } from 'node:fs';
import { chmod, mkdir, readFile, readlink, rm, writeFile } from 'node:fs/promises';
import { request as httpRequest } from 'node:http';
import { homedir } from 'node:os';
import { dirname, join } from 'node:path';
import { setTimeout as delay } from 'node:timers/promises';
import { CliEnvironmentManager, dedupePathEntries, injectNodeDir, pathKeyOf, resolveWindowsFnmDefaultDirs, splitPathEnv } from './agents/cli-env.js';
import { installPackages } from './agents/package-install.js';

const PACKAGE = '@deepseek-ai/dsh';
const WINDOWS = process.platform === 'win32';
const TASKKILL = join(process.env.SystemRoot || 'C:\\Windows', 'System32', 'taskkill.exe');
const TASKLIST = join(process.env.SystemRoot || 'C:\\Windows', 'System32', 'tasklist.exe');
const WIN_DSH_PROCESS_QUERY =
  "Get-CimInstance Win32_Process -Filter \"Name='DeepSeek Harness.exe'\" -ErrorAction SilentlyContinue | Select-Object ProcessId,ParentProcessId,CommandLine | ConvertTo-Json -Compress";
const ELECTRON_CHILD_FLAG = /(?:^|\s)--type=/i;
const CLI_WEB_CMD = /\bcli\.[cm]?js\b.*\bweb\b/i;
const LAUNCH = /https?:\/\/[^\s]*[?&]token=[^\s&]+/g;

function envValue(env, upper) {
  for (const [key, value] of Object.entries(env ?? {})) {
    if (key.toUpperCase() === upper && typeof value === 'string' && value) return value;
  }
  return undefined;
}

function semverDesc(a, b) {
  const parse = name => name.replace(/^v/i, '').split('.').map(part => Number.parseInt(part, 10) || 0);
  const pa = parse(a), pb = parse(b);
  for (let i = 0; i < Math.max(pa.length, pb.length); i += 1) {
    const diff = (pb[i] ?? 0) - (pa[i] ?? 0);
    if (diff !== 0) return diff;
  }
  return b.localeCompare(a);
}

/** Appends this Node's directory to PATH when missing, so shims and child processes work with bundled Node. */
function withNodeOnPath(env) {
  return injectNodeDir(env);
}

/** Where npm, nvm, fnm, volta, bun, pnpm, scoop, winget, mise, yarn and Homebrew put commands. */
function places(home, env) {
  const nested = (root, ...rest) => {
    try { return readdirSync(root).sort(semverDesc).map(name => join(root, name, ...rest)); } catch { return []; }
  };
  const pathEntries = splitPathEnv(env[pathKeyOf(env)] ?? '')
    .filter(dir => !(WINDOWS && /(?:^|[\\/])microsoft[\\/]windowsapps(?:[\\/]|$)/i.test(dir)));
  if (WINDOWS) {
    const appData = envValue(env, 'APPDATA') ?? join(home, 'AppData', 'Roaming');
    const localAppData = envValue(env, 'LOCALAPPDATA') ?? join(home, 'AppData', 'Local');
    const pnpmHome = envValue(env, 'PNPM_HOME');
    const bunInstall = envValue(env, 'BUN_INSTALL');
    const voltaHome = envValue(env, 'VOLTA_HOME');
    const fnmDir = envValue(env, 'FNM_DIR');
    const nvmHome = envValue(env, 'NVM_HOME');
    const nvmSymlink = envValue(env, 'NVM_SYMLINK');
    const scoop = envValue(env, 'SCOOP');
    const scoopGlobal = envValue(env, 'SCOOP_GLOBAL');
    const choco = envValue(env, 'CHOCOLATEYINSTALL');
    const programData = envValue(env, 'PROGRAMDATA') ?? 'C:\\ProgramData';
    const miseData = envValue(env, 'MISE_DATA_DIR') ?? join(localAppData, 'mise');
    return dedupePathEntries([
      ...pathEntries,
      join(appData, 'npm'),
      pnpmHome,
      pnpmHome && join(pnpmHome, 'bin'),
      join(localAppData, 'pnpm'),
      join(localAppData, 'pnpm', 'bin'),
      join(home, '.local', 'bin'),
      bunInstall && join(bunInstall, 'bin'),
      join(home, '.bun', 'bin'),
      voltaHome && join(voltaHome, 'bin'),
      join(localAppData, 'Volta', 'bin'),
      join(home, '.volta', 'bin'),
      ...resolveWindowsFnmDefaultDirs({ env, home }),
      ...(fnmDir ? nested(join(fnmDir, 'node-versions'), 'installation') : []),
      ...nested(join(appData, 'fnm', 'node-versions'), 'installation'),
      ...nested(join(home, '.fnm', 'node-versions'), 'installation'),
      nvmSymlink,
      ...(nvmHome ? nested(nvmHome) : []),
      ...nested(join(appData, 'nvm')),
      join(miseData, 'shims'),
      scoop && join(scoop, 'shims'),
      join(home, 'scoop', 'shims'),
      scoopGlobal && join(scoopGlobal, 'shims'),
      join(localAppData, 'Microsoft', 'WinGet', 'Links'),
      choco && join(choco, 'bin'),
      join(programData, 'chocolatey', 'bin'),
      join(home, '.yarn', 'bin'),
      join(localAppData, 'Yarn', 'bin'),
      join(home, '.cargo', 'bin'),
      'C:\\Program Files\\nodejs',
    ].filter(Boolean));
  }
  return dedupePathEntries([
    ...pathEntries,
    join(home, '.local', 'bin'),
    join(home, '.npm-global', 'bin'),
    join(home, '.npm', 'bin'),
    join(home, '.volta', 'bin'),
    join(home, '.bun', 'bin'),
    join(home, '.local', 'share', 'pnpm'),
    join(home, 'Library', 'pnpm'),
    join(home, '.yarn', 'bin'),
    join(home, '.local', 'share', 'mise', 'shims'),
    join(home, '.asdf', 'shims'),
    join(home, '.cargo', 'bin'),
    join(home, '.deno', 'bin'),
    '/opt/homebrew/bin',
    '/usr/local/bin',
    ...nested(join(home, '.nvm', 'versions', 'node'), 'bin'),
    join(home, '.local', 'share', 'fnm', 'aliases', 'default', 'bin'),
    ...nested(join(home, '.local', 'share', 'fnm', 'node-versions'), 'installation', 'bin'),
    join(home, '.fnm', 'aliases', 'default', 'bin'),
    ...nested(join(home, '.fnm', 'node-versions'), 'installation', 'bin'),
  ].filter(Boolean));
}

const isFile = path => { try { return statSync(path).isFile(); } catch { return false; } };

/** How to run the `dsh` at `file`: an npm shim on Windows is a .cmd, which Node will not start without a shell, so the script behind it is. */
function launcher(file) {
  if (!WINDOWS || !/\.(cmd|bat)$/i.test(file)) return { file, args: [] };
  const text = readFileSync(file, 'utf8');
  const script = /"(?:%~?dp0%?|%dp0%|\$\{?basedir\}?)[\\/]?([^"\r\n]+\.[cm]?js)"/i.exec(text)?.[1];
  const entry = script && join(dirname(file), script);
  return entry && existsSync(entry) ? { file: process.execPath, args: [entry] } : { file, args: [], shell: true };
}

/** `dsh` on this computer: `{ file, args, shell? }`, or undefined. */
export function findDsh({ home = homedir(), env = process.env } = {}) {
  for (const directory of places(home, env)) {
    for (const name of WINDOWS ? ['dsh.cmd', 'dsh.exe', 'dsh.bat'] : ['dsh']) {
      const file = join(directory, name);
      if (isFile(file)) return launcher(file);
    }
  }
}

// Only fixed arguments go through cmd. /s strips the outer quotes and leaves the path quoted.
function invocation(command, args) {
  if (!command.shell) return [command.file, [...command.args, ...args]];
  return [process.env.ComSpec || 'cmd.exe', ['/d', '/s', '/c', `""${command.file}" ${args.join(' ')}"`]];
}

function output(command, args, { env, timeout = 15_000 } = {}) {
  return new Promise(resolve => {
    execFile(...invocation(command, args), { env, timeout, windowsHide: true, windowsVerbatimArguments: command.shell }, (failure, stdout) => resolve(failure ? undefined : String(stdout).trim()));
  });
}

const alive = pid => { try { process.kill(pid, 0); return true; } catch (failure) { return failure.code === 'EPERM'; } };

function launchOf(text) {
  const line = text.match(LAUNCH)?.at(-1);
  if (!line) return undefined;
  try {
    const url = new URL(line);
    const port = Number(url.port);
    const token = url.searchParams.get('token');
    return port > 0 && token ? { port, token } : undefined;
  } catch { return undefined; }
}

const redactTokens = text => text.replace(/([?&]token=)[^\s&]+/g, '$1<redacted>');

/** Classifies Windows `DeepSeek Harness.exe` process rows, excluding our own managed `dsh web` tree and Electron helper subprocesses. */
export function parseWindowsDshProcesses(stdout, knownPids = new Set()) {
  const text = String(stdout ?? '').trim();
  if (!text) return [];
  let parsed;
  try { parsed = JSON.parse(text); } catch { return []; }
  const rows = Array.isArray(parsed) ? parsed : (parsed && typeof parsed === 'object' ? [parsed] : []);
  const external = [];
  const seen = new Set();
  for (const row of rows) {
    const pid = Number(row?.ProcessId);
    const parentPid = Number(row?.ParentProcessId);
    if (!Number.isInteger(pid) || pid <= 0 || pid === process.pid) continue;
    if (knownPids.has(pid) || knownPids.has(parentPid)) continue;
    const cmd = String(row?.CommandLine ?? '');
    if (CLI_WEB_CMD.test(cmd)) {
      if (!seen.has(pid)) { seen.add(pid); external.push({ kind: 'web', pid }); }
      continue;
    }
    if (ELECTRON_CHILD_FLAG.test(cmd)) continue;
    if (!seen.has(pid)) { seen.add(pid); external.push({ kind: 'desktop', pid }); }
  }
  return external;
}

function probeWindowsDshProcesses(knownPids) {
  return new Promise(resolve => {
    execFile(TASKLIST, ['/FI', 'IMAGENAME eq DeepSeek Harness.exe', '/FO', 'CSV', '/NH'], { timeout: 2000, windowsHide: true }, (listErr, listOut) => {
      if (listErr || !String(listOut ?? '').toLowerCase().includes('deepseek harness.exe')) return resolve([]);
      execFile('powershell.exe', ['-NoProfile', '-NonInteractive', '-Command', WIN_DSH_PROCESS_QUERY], { timeout: 3000, windowsHide: true }, (psErr, psOut) => {
        resolve(psErr ? [] : parseWindowsDshProcesses(psOut, knownPids));
      });
    });
  });
}

async function probePosixDesktopLock(home, effectiveEnv, knownPids) {
  const candidates = process.platform === 'darwin'
    ? [join(home, 'Library', 'Application Support', 'DeepSeek Harness', 'SingletonLock')]
    : [join(envValue(effectiveEnv, 'XDG_CONFIG_HOME') ?? join(home, '.config'), 'DeepSeek Harness', 'SingletonLock')];
  for (const lockPath of candidates) {
    const target = await readlink(lockPath).catch(() => '');
    const pid = Number(/-(\d+)$/.exec(target)?.[1]);
    if (pid > 0 && pid !== process.pid && !knownPids.has(pid) && alive(pid)) {
      return [{ kind: 'desktop', pid }];
    }
  }
  return [];
}

/** `dataRoot`: where this host keeps what it knows of the DSH it started (`dsh/`). `home`/`env`/`cliEnv`/`detectExternal`: for tests and shared env caching. */
export function createDsh({ dataRoot, home = homedir(), env, cliEnv: sharedCliEnv, startMs = 55_000, detectExternal }) {
  const directory = join(dataRoot, 'dsh'), pidFile = join(directory, 'web.pid'), logFile = join(directory, 'web.log');
  const remotePidFile = join(home, '.dsh-app-remote', 'web.pid'), remoteLogFile = join(home, '.dsh-app-remote', 'web.log');
  const cliEnv = env === undefined ? (sharedCliEnv ?? new CliEnvironmentManager({ home })) : undefined;
  let installing, starting, stopping, restarting, versionCache, versionPending, externalCache, externalPending;
  let ownedPid, ownedExited = true, lifecycle = 0;

  async function resolveEnv(refresh = false) {
    if (env !== undefined) return env;
    const resolved = await cliEnv.resolve({ refresh }).catch(() => undefined);
    return resolved?.env ?? process.env;
  }

  /** Direct loopback login probe: `dsh web` accepts its launch token only on `GET /?token=...`, answering 302/303 + `dsh-auth-*` cookie. */
  const answers = ({ port, token }) => new Promise(resolve => {
    const req = httpRequest({
      host: '127.0.0.1',
      port,
      path: `/?token=${encodeURIComponent(token)}`,
      method: 'GET',
      agent: false,
      timeout: 2000,
    }, response => {
      const cookies = [].concat(response.headers['set-cookie'] ?? []);
      const ok = (response.statusCode === 303 || response.statusCode === 302)
        && cookies.some(cookie => cookie.startsWith('dsh-auth-'));
      response.destroy();
      resolve(ok);
    });
    req.on('timeout', () => { req.destroy(); resolve(false); });
    req.on('error', () => resolve(false));
    req.end();
  });

  function cachedVersion(command) {
    if (!command) return undefined;
    const target = command.args[0] ?? command.file;
    try {
      const info = statSync(target);
      const stamp = `${command.file}\0${target}\0${info.mtimeMs}\0${info.size}`;
      if (versionCache?.stamp === stamp) return versionCache.value;
    } catch { /* unstatable command */ }
    return undefined;
  }

  function mergeExternal(otherWeb, detected) {
    const merged = [];
    const seen = new Set();
    for (const item of [...otherWeb, ...(Array.isArray(detected) ? detected : [])]) {
      const pid = Number(item?.pid);
      if (!item?.kind || !Number.isInteger(pid) || pid <= 0 || seen.has(pid)) continue;
      seen.add(pid);
      merged.push({ kind: item.kind, pid });
    }
    return merged;
  }

  function versionOf(command, effectiveEnv) {
    const target = command.args[0] ?? command.file;
    let stamp = null;
    try {
      const info = statSync(target);
      stamp = `${command.file}\0${target}\0${info.mtimeMs}\0${info.size}`;
    } catch { /* unstatable command */ }
    if (stamp && versionCache?.stamp === stamp) return Promise.resolve(versionCache.value);
    if (stamp && versionPending?.stamp === stamp) return versionPending.promise;
    const promise = output(command, ['--version'], { env: withNodeOnPath(effectiveEnv) }).then(value => {
      const resolved = value ?? null;
      if (stamp && resolved !== null) versionCache = { stamp, value: resolved };
      return resolved;
    }).finally(() => {
      if (versionPending?.promise === promise) versionPending = undefined;
    });
    if (stamp) versionPending = { stamp, promise };
    return promise;
  }

  async function probeSlot(pidPath, logPath, managed) {
    const pid = Number(await readFile(pidPath, 'utf8').catch(() => ''));
    if (!pid || !alive(pid)) return undefined;
    const found = launchOf(await readFile(logPath, 'utf8').catch(() => ''));
    if (found && await answers(found)) return { ...found, pid, managed };
  }

  /** The `dsh web` this host started and is still there, or one the app started over SSH on this computer. */
  async function inspectRunning() {
    const managed = await probeSlot(pidFile, logFile, true);
    const remote = await probeSlot(remotePidFile, remoteLogFile, false);
    if (managed) {
      const otherWeb = remote && remote.pid !== managed.pid ? [{ kind: 'web', pid: remote.pid }] : [];
      return { primary: managed, otherWeb };
    }
    return { primary: remote, otherWeb: [] };
  }

  async function running() {
    const { primary } = await inspectRunning();
    return primary ? { port: primary.port, token: primary.token } : undefined;
  }

  async function externalOf(effectiveEnv, launch, otherWeb) {
    const knownPids = new Set([launch?.pid, ...otherWeb.map(item => item.pid)].filter(Boolean));
    let detected = [];
    if (detectExternal) {
      detected = await Promise.resolve(detectExternal({ knownPids, home, env: effectiveEnv })).catch(() => []);
    } else if (WINDOWS) {
      // Isolated tests pass a synthetic `env`; skip host-wide process scanning there.
      if (env === undefined) {
        const key = [...knownPids].sort((a, b) => a - b).join(',');
        if (externalCache && externalCache.key === key && Date.now() - externalCache.at < 3_000) {
          detected = externalCache.value;
        } else if (externalPending?.key === key) {
          detected = await externalPending.promise;
        } else {
          const promise = probeWindowsDshProcesses(knownPids).then(value => {
            externalCache = { key, at: Date.now(), value };
            return value;
          }).finally(() => {
            if (externalPending?.promise === promise) externalPending = undefined;
          });
          externalPending = { key, promise };
          detected = await promise;
        }
      }
    } else {
      detected = await probePosixDesktopLock(home, effectiveEnv, knownPids);
    }
    return mergeExternal(otherWeb, detected);
  }

  function cachedExternal(knownPids, otherWeb) {
    const key = [...knownPids].sort((a, b) => a - b).join(',');
    const detected = externalCache && externalCache.key === key && Date.now() - externalCache.at < 15_000
      ? externalCache.value
      : [];
    return mergeExternal(otherWeb, detected);
  }

  async function startStatus(ready) {
    const effectiveEnv = await resolveEnv(false);
    const command = findDsh({ home, env: effectiveEnv });
    let otherWeb = [];
    if (ready.managed) {
      const remote = await probeSlot(remotePidFile, remoteLogFile, false);
      if (remote && remote.pid !== ready.pid) otherWeb = [{ kind: 'web', pid: remote.pid }];
    }
    const knownPids = new Set([ready.pid, ...otherWeb.map(item => item.pid)].filter(Boolean));
    let version = cachedVersion(command) ?? null;
    if (version === null && command) {
      // Wait briefly only when `--version` (warmed during spawn) has not settled yet.
      const ac = new AbortController();
      const timeout = delay(250, undefined, { ref: false, signal: ac.signal }).catch(() => undefined);
      version = await Promise.race([versionOf(command, effectiveEnv).catch(() => null), timeout.then(() => null)]);
      ac.abort();
    }
    let externalInstances;
    if (detectExternal) {
      externalInstances = await externalOf(effectiveEnv, ready, otherWeb);
    } else if (WINDOWS && env === undefined) {
      // Never block `start()` on post-ready tasklist/powershell; refresh in background if cold/stale.
      externalInstances = cachedExternal(knownPids, otherWeb);
      const key = [...knownPids].sort((a, b) => a - b).join(',');
      if (!externalCache || externalCache.key !== key || Date.now() - externalCache.at >= 3_000) {
        externalOf(effectiveEnv, ready, otherWeb).catch(() => []);
      }
    } else {
      externalInstances = await externalOf(effectiveEnv, ready, otherWeb);
    }
    const result = {
      v: 1, installed: command !== undefined, version,
      running: true, port: ready.port, token: ready.token,
      managed: ready.managed,
    };
    if (ready.pid) result.pid = ready.pid;
    if (externalInstances.length > 0) {
      result.externalInstances = externalInstances;
      result.dualInstance = true;
    }
    return result;
  }

  async function status(ready, { maxProbeMs } = {}) {
    const effectiveEnv = await resolveEnv(false);
    const command = findDsh({ home, env: effectiveEnv });
    let launch = ready, otherWeb = [];
    if (ready) {
      if (ready.managed) {
        const remote = await probeSlot(remotePidFile, remoteLogFile, false);
        if (remote && remote.pid !== ready.pid) otherWeb = [{ kind: 'web', pid: remote.pid }];
      }
    } else {
      ({ primary: launch, otherWeb } = await inspectRunning());
    }
    const externalProbe = externalOf(effectiveEnv, launch, otherWeb);
    let version = null, externalInstances = [];
    const probeBudgetMs = maxProbeMs ?? (ready ? 1000 : undefined);
    if (probeBudgetMs !== undefined) {
      // Leave room for slow cold version/process probes; pending promises stay warm for subsequent polls.
      const ac = new AbortController();
      const timeout = delay(probeBudgetMs, undefined, { ref: false, signal: ac.signal }).catch(() => undefined);
      const [v, ext] = await Promise.all([
        command ? Promise.race([versionOf(command, effectiveEnv), timeout.then(() => null)]) : Promise.resolve(null),
        Promise.race([externalProbe, timeout.then(() => otherWeb)]),
      ]);
      ac.abort();
      version = v;
      externalInstances = ext;
    } else {
      [version, externalInstances] = await Promise.all([
        command ? versionOf(command, effectiveEnv) : Promise.resolve(null),
        externalProbe,
      ]);
    }
    const result = {
      v: 1, installed: command !== undefined, version,
      running: launch !== undefined, port: launch?.port ?? null, token: launch?.token ?? null,
    };
    if (launch !== undefined) {
      result.managed = launch.managed;
      if (launch.pid) result.pid = launch.pid;
    }
    if (externalInstances.length > 0) {
      result.externalInstances = externalInstances;
      if (launch !== undefined) result.dualInstance = true;
    }
    return result;
  }

  async function launch() {
    const epoch = lifecycle;
    // Wait for any in-flight stop() teardown before probing or spawning so it cannot
    // delete the new web.pid or race with an exiting managed process.
    while (stopping) {
      await stopping.catch(() => {});
      if (epoch !== lifecycle) throw Object.assign(new Error('DSH start was cancelled'), { code: 'stopped' });
    }
    const { primary: have } = await inspectRunning();
    if (epoch !== lifecycle) throw Object.assign(new Error('DSH start was cancelled'), { code: 'stopped' });
    if (have) return have;
    const effectiveEnv = await resolveEnv(false);
    if (epoch !== lifecycle) throw Object.assign(new Error('DSH start was cancelled'), { code: 'stopped' });
    const command = findDsh({ home, env: effectiveEnv });
    if (!command) throw Object.assign(new Error('DSH is not installed on this computer'), { code: 'not-installed' });
    // The log holds the token of the web page.
    await mkdir(directory, { recursive: true, mode: 0o700 });
    await chmod(directory, 0o700);
    await writeFile(logFile, '', { mode: 0o600 });
    await chmod(logFile, 0o600);
    if (epoch !== lifecycle) throw Object.assign(new Error('DSH start was cancelled'), { code: 'stopped' });
    const log = openSync(logFile, 'a');
    let child;
    try {
      child = spawn(...invocation(command, ['web', '--host', '127.0.0.1', '--port', '0', '--no-open']), {
        cwd: home, env: { ...withNodeOnPath(effectiveEnv), NO_COLOR: '1' }, stdio: ['ignore', log, log],
        // A detached cmd.exe loses the log handles its child needs to publish the URL.
        detached: !command.shell, windowsHide: true, windowsVerbatimArguments: command.shell,
      });
    } finally { closeSync(log); }
    let exited = false, spawnError;
    if (child.pid) {
      ownedPid = child.pid;
      ownedExited = false;
    }
    child.once('exit', () => { exited = true; if (ownedPid === child.pid) ownedExited = true; });
    child.once('error', failure => { exited = true; spawnError = failure; if (ownedPid === child.pid) ownedExited = true; });
    child.unref();
    if (child.pid) await writeFile(pidFile, String(child.pid));
    // Warm version and Windows external-instance caches alongside `dsh web` boot so `start()` returns right after readiness.
    versionOf(command, effectiveEnv).catch(() => null);
    if (WINDOWS && env === undefined && !detectExternal) {
      externalOf(effectiveEnv, { pid: child.pid ?? null, managed: true }, []).catch(() => []);
    }
    for (const deadline = Date.now() + startMs; Date.now() < deadline && epoch === lifecycle;) {
      const found = launchOf(await readFile(logFile, 'utf8').catch(() => ''));
      if (found && !exited && epoch === lifecycle && await answers(found) && epoch === lifecycle) {
        return { ...found, pid: child.pid ?? null, managed: true };
      }
      if (exited || epoch !== lifecycle) break;
      await delay(100);
    }
    if (child.pid && !exited) await stopProcess(child.pid);
    if (ownedPid === child.pid) { ownedPid = undefined; ownedExited = true; }
    await rm(pidFile, { force: true });
    if (epoch !== lifecycle) throw Object.assign(new Error('DSH start was cancelled'), { code: 'stopped' });
    const tail = redactTokens(await readFile(logFile, 'utf8').catch(() => '')).trim().split(/\r?\n/).slice(-5).join('\n');
    const detail = tail || spawnError?.message || '';
    throw Object.assign(new Error(`DSH did not start${detail ? `: ${detail}` : ''}`), { code: 'start-failed' });
  }

  async function stopProcess(pid) {
    if (WINDOWS) {
      const stopped = await new Promise(resolve => {
        execFile(TASKKILL, ['/PID', String(pid), '/T', '/F'], { windowsHide: true, timeout: 5_000 }, failure => resolve(!failure));
      });
      if (stopped) return;
    }
    try { process.kill(pid); } catch { return; }
    for (const until = Date.now() + 2_000; alive(pid) && Date.now() < until;) await delay(25);
    if (alive(pid)) {
      try { process.kill(pid, 'SIGKILL'); } catch { return; }
      for (const until = Date.now() + 1_000; alive(pid) && Date.now() < until;) await delay(25);
    }
  }

  async function stopManaged() {
    let stopped = false;
    const inFlight = starting;
    if (inFlight) {
      const hadOwned = Boolean(ownedPid && !ownedExited);
      await inFlight.catch(() => {});
      if (hadOwned && !ownedPid) stopped = true;
    }
    const pid = Number(await readFile(pidFile, 'utf8').catch(() => ''));
    const targetPid = pid || (ownedPid && !ownedExited ? ownedPid : 0);
    if (targetPid && targetPid !== process.pid) {
      // Only stop a process we spawned or whose web.log proves it is our managed `dsh web` (never kill a recycled PID or DSH Desktop).
      let verified = targetPid === ownedPid && !ownedExited;
      if (!verified && alive(targetPid)) {
        const found = launchOf(await readFile(logFile, 'utf8').catch(() => ''));
        verified = Boolean(found && await answers(found));
      }
      if (verified) {
        await stopProcess(targetPid);
        stopped = true;
      }
    }
    ownedPid = undefined;
    ownedExited = true;
    await rm(pidFile, { force: true });
    return { stopped };
  }

  const stopInner = () => stopping ??= stopManaged().finally(() => { stopping = undefined; });
  const stop = () => {
    lifecycle += 1;
    return stopInner();
  };
  const start = () => starting ??= launch().then(startStatus).finally(() => { starting = undefined; });
  const restart = () => restarting ??= (async () => {
    const afterStop = ++lifecycle;
    await stopInner();
    if (lifecycle !== afterStop) throw Object.assign(new Error('DSH restart was cancelled'), { code: 'stopped' });
    return start();
  })().finally(() => { restarting = undefined; });

  return {
    status,
    /** Started when it is not running; one start at a time. */
    start,
    /** Stops the host-managed `dsh web` (if any) and starts a fresh one. */
    restart,
    install: async () => {
      const effectiveEnv = await resolveEnv(false);
      installing ??= installPackages([{ name: PACKAGE, version: 'latest' }], { global: true, env: effectiveEnv }).finally(() => { installing = undefined; });
      const result = await installing;
      if (result.code !== 0) throw Object.assign(new Error(`installing DSH failed: ${result.tail.slice(-3).join(' ')}`), { code: 'install-failed' });
      versionCache = undefined;
      cliEnv?.invalidate();
      return status();
    },
    /** For the port a tunnelled `dsh` stream goes to. */
    endpoint: running,
    /** Ends the one this host started (not one that was already there). */
    stop,
  };
}
