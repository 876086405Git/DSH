// Package-manager processes shared by local SDK and global CLI installation.
import { execFile, spawn } from 'node:child_process';
import { accessSync, constants, existsSync, realpathSync, statSync } from 'node:fs';
import { homedir } from 'node:os';
import { dirname, join } from 'node:path';
import { promisify } from 'node:util';
import { dedupePathEntries, injectNodeDir, pathKeyOf, splitPathEnv } from './cli-env.js';
import { cleanAgentDiagnostic } from './diagnostics.js';

const NPMJS = 'https://registry.npmjs.org/';
const MIRROR = 'https://registry.npmmirror.com/';
const NETWORK_ERRORS = new Set(['ETIMEDOUT', 'ESOCKETTIMEDOUT', 'ECONNRESET', 'ECONNREFUSED', 'ENOTFOUND', 'EAI_AGAIN', 'ENETUNREACH']);
const DOWNLOAD_ERRORS = new Set([...NETWORK_ERRORS, 'E502', 'E503', 'E504', 'ERR_PNPM_FETCH_502', 'ERR_PNPM_FETCH_503', 'ERR_PNPM_FETCH_504']);
const STOP_GRACE_MS = 1000;

/** Prefer JS entry points so Windows paths never pass through cmd.exe. */
export function managerCommand(name, { env = process.env } = {}) {
  const entries = name === 'npm' ? ['npm-cli.js'] : ['pnpm.mjs', 'pnpm.cjs'];
  const bin = dirname(process.execPath);
  const entryAt = directory => entries.map(entry => join(directory, 'node_modules', name, 'bin', entry)).find(existsSync);
  const bundled = entryAt(join(bin, '..', 'lib')) ?? entryAt(bin);
  if (bundled) return { name, file: process.execPath, args: [bundled] };
  const rawPath = env[pathKeyOf(env)] ?? '';
  const pathDirs = splitPathEnv(rawPath);
  const home = homedir();
  const fallbackDirs = rawPath === '' ? [] : (process.platform === 'win32'
    ? [
      env.APPDATA && join(env.APPDATA, 'npm'),
      env.PNPM_HOME,
      env.LOCALAPPDATA && join(env.LOCALAPPDATA, 'pnpm'),
      env.VOLTA_HOME && join(env.VOLTA_HOME, 'bin'),
      join(home, '.volta', 'bin'),
      'C:\\Program Files\\nodejs',
    ]
    : [
      join(home, '.local', 'share', 'pnpm'),
      join(home, 'Library', 'pnpm'),
      join(home, '.volta', 'bin'),
      '/opt/homebrew/bin',
      '/usr/local/bin',
    ]).filter(Boolean);
  for (const directory of dedupePathEntries([...pathDirs, ...fallbackDirs])) {
    for (const suffix of process.platform === 'win32' ? ['.exe', '.cmd', '.bat', ''] : ['']) {
      const file = join(directory, `${name}${suffix}`);
      try {
        if (!statSync(file).isFile()) continue;
        accessSync(file, process.platform === 'win32' ? constants.F_OK : constants.X_OK);
        const target = realpathSync(file);
        if (/\.[cm]?js$/.test(target)) return { name, file: process.execPath, args: [target] };
        if (suffix === '.cmd' || suffix === '.bat') {
          const cli = entryAt(directory) ?? (name === 'pnpm' && join(directory, 'node_modules', 'corepack', 'dist', 'pnpm.js'));
          if (cli && existsSync(cli)) return { name, file: process.execPath, args: [cli] };
          continue;
        }
        return { name, file, args: [] };
      } catch { /* Another PATH entry may contain the command. */ }
    }
  }
  return undefined;
}

const run = promisify(execFile);

async function stopWindowsManager(child, keep) {
  // Killing only the wrapper first loses the tree and can leave inherited pipes open.
  if (child.pid && child.exitCode === null && child.signalCode === null) {
    try {
      await run(join(process.env.SystemRoot || 'C:\\Windows', 'System32', 'taskkill.exe'), ['/PID', String(child.pid), '/T', '/F'],
        { windowsHide: true, timeout: 5000 });
    } catch (error) {
      if (child.exitCode === null && child.signalCode === null) {
        keep(error.message);
        child.kill('SIGKILL');
      }
    }
  }
  child.stdout.destroy();
  child.stderr.destroy();
}

export function runManager(manager, args, { cwd, signal, onLine, env = process.env } = {}) {
  return new Promise(resolve => {
    const tail = [];
    let stdout = '', failureCode, lifecycle = false, child, killTimer, stopping, closed;
    const keep = raw => {
      const line = cleanAgentDiagnostic(raw);
      if (!line.trim()) return;
      failureCode = /^npm (?:ERR!|error) code ([A-Z0-9_]+)/.exec(line)?.[1]
        ?? /\b(ERR_PNPM_[A-Z0-9_]+)\b/.exec(line)?.[1] ?? failureCode;
      if (line.includes('ERR_PNPM_META_FETCH_FAIL')) {
        // This wrapper also covers non-network failures; only an explicit
        // network reason on the same error line permits a mirror attempt.
        failureCode = line.match(/\bE[A-Z_]+\b/g)?.find(code => NETWORK_ERRORS.has(code)) ?? failureCode;
      }
      lifecycle ||= /^npm (?:ERR!|error) command\b/.test(line) || /\b(?:ELIFECYCLE|ERR_PNPM_RECURSIVE_RUN_FIRST_FAIL)\b/.test(line);
      tail.push(line);
      if (tail.length > 20) tail.shift();
      onLine?.(line);
    };
    if (signal?.aborted) { resolve({ code: null, tail }); return; }
    const grouped = process.platform !== 'win32';
    try {
      child = spawn(manager.file, [...manager.args, ...args], { cwd, env: injectNodeDir(env), stdio: ['ignore', 'pipe', 'pipe'], windowsHide: true, detached: grouped });
    } catch (error) {
      keep(error.message);
      resolve({ code: null, tail });
      return;
    }
    const terminate = name => {
      if (!child.pid) return;
      try {
        process.kill(-child.pid, name);
      } catch (error) { if (error.code !== 'ESRCH') keep(error.message); }
    };
    const groupAlive = () => {
      try { process.kill(-child.pid, 0); return true; } catch (error) { return error.code !== 'ESRCH'; }
    };
    const abort = () => {
      if (!grouped) { stopping = stopWindowsManager(child, keep); return; }
      terminate('SIGTERM');
      // Await close, even when the package manager ignores graceful shutdown.
      killTimer = setTimeout(() => {
        killTimer = undefined;
        terminate('SIGKILL');
        if (closed) resolve(closed);
      }, STOP_GRACE_MS);
      killTimer.unref?.();
    };
    signal?.addEventListener('abort', abort, { once: true });
    for (const [name, stream] of [['stdout', child.stdout], ['stderr', child.stderr]]) {
      let pending = '';
      const flush = () => { if (name === 'stdout' && pending.trim()) stdout = pending.trim(); keep(pending); pending = ''; };
      stream.setEncoding('utf8');
      stream.on('data', chunk => {
        const lines = chunk.split(/\r?\n/);
        for (let i = 0; i < lines.length; i += 1) {
          pending = (pending + lines[i]).slice(0, 4096);
          if (i < lines.length - 1) flush();
        }
      });
      stream.on('end', () => { if (pending) flush(); });
    }
    child.on('error', error => keep(error.message));
    child.on('close', async code => {
      signal?.removeEventListener('abort', abort);
      if (stopping) await stopping;
      closed = { code, tail, failureCode, lifecycle, stdout };
      // A cancelled manager can exit and leave the rest of its group running: kill that at the deadline.
      if (killTimer && child.pid && groupAlive()) { killTimer.ref?.(); return; }
      clearTimeout(killTimer);
      resolve(closed);
    });
  });
}

/** An explicit scoped or private registry stays authoritative. */
async function canUseMirror(manager, packages, options) {
  const scopes = new Set(packages.filter(pkg => pkg.name.startsWith('@')).map(pkg => pkg.name.split('/')[0]));
  for (const scope of scopes) {
    const result = await runManager(manager, ['config', 'get', `${scope}:registry`], options);
    if (result.code !== 0 || !['', 'undefined', 'null'].includes(result.stdout)) return false;
  }
  const registry = await runManager(manager, ['config', 'get', 'registry'], options);
  return registry.code === 0 && registry.stdout.replace(/\/?$/, '/') === NPMJS;
}

/** Completion is reported by the caller after checking its installed component. */
export async function installPackages(packages, { directory, global = false, signal, onProgress, env = process.env } = {}) {
  const manager = managerCommand('npm', { env }) ?? (global ? undefined : managerCommand('pnpm', { env }));
  if (!manager) return { code: null, tail: [global ? 'npm was not found on this host.' : 'Neither npm nor pnpm was found on this host.'] };
  const progress = (stage, details = {}) => onProgress?.({ stage, manager: manager.name, ...details });
  progress('starting');
  const options = { cwd: directory, signal, env };
  const mirror = await canUseMirror(manager, packages, options);
  const specs = packages.map(pkg => `${pkg.name}@${pkg.version}`);
  const args = global
    ? ['install', '--global', '--no-audit', '--no-fund', '--save-exact', '--include=optional', ...specs]
    : manager.name === 'npm'
      ? ['install', '--prefix', directory, '--no-audit', '--no-fund', '--omit=dev', '--save-exact', ...specs]
      : ['add', '--dir', directory, '--prod', '--save-exact', '--reporter=append-only', ...specs];
  const run = extra => runManager(manager, [...args, ...extra], { ...options, onLine: text => progress('output', { text }) });
  let result = await run([]);
  if (result.code !== 0 && mirror && !signal?.aborted && !result.lifecycle && DOWNLOAD_ERRORS.has(result.failureCode)) {
    progress('retrying', { registry: MIRROR });
    result = await run([`--registry=${MIRROR}`]);
  }
  return { ...result, manager };
}
