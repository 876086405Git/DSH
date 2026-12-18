// The person's own DSH on this computer, when there is one: found, reused when it already runs, started
// when asked, installed when asked. Its settings and keys are never touched: it is only run as
// `dsh web --host 127.0.0.1 --port 0 --no-open`, like the app does over SSH (remote_bootstrap.dart).
import { execFile, spawn } from 'node:child_process';
import { closeSync, existsSync, openSync, readdirSync, readFileSync, statSync } from 'node:fs';
import { chmod, mkdir, readFile, rm, writeFile } from 'node:fs/promises';
import { request as httpRequest } from 'node:http';
import { homedir } from 'node:os';
import { dirname, join } from 'node:path';
import { setTimeout as delay } from 'node:timers/promises';
import { CliEnvironmentManager, dedupePathEntries, injectNodeDir, pathKeyOf, resolveWindowsFnmDefaultDirs, splitPathEnv } from './agents/cli-env.js';
import { installPackages } from './agents/package-install.js';

const PACKAGE = '@deepseek-ai/dsh';
const WINDOWS = process.platform === 'win32';
const TASKKILL = join(process.env.SystemRoot || 'C:\\Windows', 'System32', 'taskkill.exe');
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

/** `dataRoot`: where this host keeps what it knows of the DSH it started (`dsh/`). `home`/`env`: for tests. */
export function createDsh({ dataRoot, home = homedir(), env, startMs = 55_000 }) {
  const directory = join(dataRoot, 'dsh'), pidFile = join(directory, 'web.pid'), logFile = join(directory, 'web.log');
  const cliEnv = env === undefined ? new CliEnvironmentManager({ home }) : undefined;
  let installing, starting, versionCache, versionPending;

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

  /** The `dsh web` this host started and is still there, or one the app started over SSH on this computer. */
  async function running() {
    for (const [pidPath, log] of [[pidFile, logFile], [join(home, '.dsh-app-remote', 'web.pid'), join(home, '.dsh-app-remote', 'web.log')]]) {
      const pid = Number(await readFile(pidPath, 'utf8').catch(() => ''));
      if (!pid || !alive(pid)) continue;
      const launch = launchOf(await readFile(log, 'utf8').catch(() => ''));
      if (launch && await answers(launch)) return launch;
    }
  }

  async function status(ready) {
    const effectiveEnv = await resolveEnv(false);
    const command = findDsh({ home, env: effectiveEnv }), launch = ready ?? await running();
    let version = null;
    if (command) {
      // Leave room in the client's 60s for a cold version probe after web is ready.
      const probe = versionOf(command, effectiveEnv);
      if (ready) {
        const ac = new AbortController();
        version = await Promise.race([probe, delay(1000, null, { ref: false, signal: ac.signal }).catch(() => null)]);
        ac.abort();
      } else version = await probe;
    }
    return {
      v: 1, installed: command !== undefined, version,
      running: launch !== undefined, port: launch?.port ?? null, token: launch?.token ?? null,
    };
  }

  async function launch() {
    const have = await running();
    if (have) return have;
    const effectiveEnv = await resolveEnv(false);
    const command = findDsh({ home, env: effectiveEnv });
    if (!command) throw Object.assign(new Error('DSH is not installed on this computer'), { code: 'not-installed' });
    // The log holds the token of the web page.
    await mkdir(directory, { recursive: true, mode: 0o700 });
    await chmod(directory, 0o700);
    await writeFile(logFile, '', { mode: 0o600 });
    await chmod(logFile, 0o600);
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
    child.once('exit', () => { exited = true; });
    child.once('error', failure => { exited = true; spawnError = failure; });
    child.unref();
    if (child.pid) await writeFile(pidFile, String(child.pid));
    for (const stop = Date.now() + startMs; Date.now() < stop;) {
      const found = launchOf(await readFile(logFile, 'utf8').catch(() => ''));
      if (found && !exited && await answers(found)) return found;
      if (exited) break;
      await delay(100);
    }
    if (child.pid && !exited) await stopProcess(child.pid);
    await rm(pidFile, { force: true });
    const tail = redactTokens(await readFile(logFile, 'utf8').catch(() => '')).trim().split(/\r?\n/).slice(-5).join('\n');
    const detail = tail || spawnError?.message || '';
    throw Object.assign(new Error(`DSH did not start${detail ? `: ${detail}` : ''}`), { code: 'start-failed' });
  }

  async function stopProcess(pid) {
    if (WINDOWS) {
      const stopped = await new Promise(resolve => {
        execFile(TASKKILL, ['/PID', String(pid), '/T', '/F'], { windowsHide: true }, failure => resolve(!failure));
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

  return {
    status,
    /** Started when it is not running; one start at a time. */
    start: () => starting ??= launch().then(status).finally(() => { starting = undefined; }),
    install: async () => {
      installing ??= installPackages([{ name: PACKAGE, version: 'latest' }], { global: true }).finally(() => { installing = undefined; });
      const result = await installing;
      if (result.code !== 0) throw Object.assign(new Error(`installing DSH failed: ${result.tail.slice(-3).join(' ')}`), { code: 'install-failed' });
      versionCache = undefined;
      cliEnv?.invalidate();
      return status();
    },
    /** For the port a tunnelled `dsh` stream goes to. */
    endpoint: running,
    /** Ends the one this host started (not one that was already there). */
    async stop() {
      const pid = Number(await readFile(pidFile, 'utf8').catch(() => ''));
      if (pid) await stopProcess(pid);
      await rm(pidFile, { force: true });
    },
  };
}
