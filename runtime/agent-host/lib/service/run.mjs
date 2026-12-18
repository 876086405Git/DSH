// Keeps the agent host running. Installed as ~/.dsh-go/host/run.mjs, the one path a
// login item points at; it stands alone there, as the versions beside it come and go.
import { execFile, spawn } from 'node:child_process';
import { randomBytes } from 'node:crypto';
import { closeSync, existsSync, openSync, readFileSync, renameSync, rmSync, writeFileSync } from 'node:fs';
import { homedir } from 'node:os';
import { basename, delimiter, dirname, join } from 'node:path';
import { setTimeout as delay } from 'node:timers/promises';
import { fileURLToPath } from 'node:url';

const STOPPED = 0, ALREADY_RUNNING = 3, RESTART = 75; // the host's exit codes (bin/dsh-go-agents.js)
const EARLY_MS = 30_000, STEADY_MS = 10 * 60_000, MAX_WAIT_MS = 5 * 60_000;
const ALLOWED_SHELLS = new Set(['zsh', 'bash', 'fish', 'sh', 'dash']);
const home = dirname(fileURLToPath(import.meta.url));
const stateFile = join(home, 'state.json');
// `stop` leaves this for a runner that is waiting to try again, with no host to ask.
const stopFile = join(home, 'stop');
const readState = () => JSON.parse(readFileSync(stateFile, 'utf8'));

function splitPath(value) {
  return String(value ?? '').split(delimiter).map(part => {
    const trimmed = part.trim();
    return (trimmed.startsWith('"') && trimmed.endsWith('"')) || (trimmed.startsWith("'") && trimmed.endsWith("'"))
      ? trimmed.slice(1, -1).trim()
      : trimmed;
  }).filter(Boolean);
}

function dedupePath(entries) {
  const win = process.platform === 'win32';
  const seen = new Set();
  const kept = [];
  for (const entry of entries) {
    if (!entry) continue;
    let key = win ? entry.replace(/\//g, '\\') : entry;
    if (win) {
      if (!/^[a-zA-Z]:\\$/.test(key)) key = key.replace(/\\+$/, '');
      key = key.toLowerCase();
    } else if (key.length > 1) {
      key = key.replace(/\/+$/, '');
    }
    if (seen.has(key)) continue;
    seen.add(key);
    kept.push(entry);
  }
  return kept;
}

function pathKeyOf(env) {
  return (process.platform === 'win32' ? Object.keys(env).find(k => k.toUpperCase() === 'PATH') : undefined) ?? 'PATH';
}

function withNodeDir(env) {
  const key = pathKeyOf(env);
  const merged = dedupePath([...splitPath(env[key]), dirname(process.execPath)]);
  return { ...env, [key]: merged.join(delimiter) };
}

function expandWinVars(text, lookup, maxDepth = 32) {
  const walk = (value, depth, stack) => {
    if (depth >= maxDepth || !value.includes('%')) return value;
    return value.replace(/%([^%\r\n]+)%/g, (match, name) => {
      const upper = name.toUpperCase();
      if (stack.has(upper)) return match;
      const resolved = lookup(upper);
      if (resolved === undefined) return match;
      const next = new Set(stack);
      next.add(upper);
      return walk(String(resolved), depth + 1, next);
    });
  };
  return walk(String(text ?? ''), 0, new Set());
}

function parseRegValues(stdout) {
  const map = {};
  for (const line of String(stdout ?? '').split(/\r?\n/)) {
    const match = /^\s{4}(.+?)\s{4}(REG_[A-Z0-9_]+)\s{4}(.*)$/.exec(line);
    if (!match) continue;
    const name = match[1].trim();
    if (name && name !== '(Default)') map[name.toUpperCase()] = match[3];
  }
  return map;
}

function queryReg(key) {
  const sysRoot = process.env.SystemRoot || process.env.SYSTEMROOT || 'C:\\Windows';
  const reg = join(sysRoot, 'System32', 'reg.exe');
  return new Promise(resolve => {
    try {
      execFile(existsSync(reg) ? reg : 'reg.exe', ['query', key], { timeout: 3000, killSignal: 'SIGKILL', windowsHide: true }, (_err, stdout) => {
        resolve(parseRegValues(stdout));
      });
    } catch { resolve({}); }
  });
}

async function windowsEnvironment() {
  const [userReg, sysReg] = await Promise.all([
    queryReg('HKCU\\Environment'),
    queryReg('HKLM\\SYSTEM\\CurrentControlSet\\Control\\Session Manager\\Environment'),
  ]);
  const procUpper = new Map(Object.entries(process.env).filter(([, v]) => typeof v === 'string').map(([k, v]) => [k.toUpperCase(), v]));
  const lookup = upper => procUpper.get(upper) ?? userReg[upper] ?? sysReg[upper];
  const userPath = expandWinVars(userReg.PATH ?? '', lookup);
  const sysPath = expandWinVars(sysReg.PATH ?? '', lookup);
  const key = pathKeyOf(process.env);
  const merged = dedupePath([...splitPath(process.env[key]), ...splitPath(userPath), ...splitPath(sysPath), dirname(process.execPath)]);
  return { [key]: merged.join(delimiter) };
}

function probeShell(shell, args, mark) {
  return new Promise(resolve => {
    let shellProc;
    try {
      shellProc = spawn(shell, args, {
        cwd: homedir(),
        env: { ...process.env, DSH_GO_ENV_MARK: mark, DSH_GO_SHELL_PROBE: '1' },
        stdio: ['ignore', 'pipe', 'ignore'],
        detached: true,
      });
    } catch { return resolve(undefined); }
    let text = '', bytes = 0, settled = false;
    const done = value => { if (!settled) { settled = true; clearTimeout(timer); resolve(value); } };
    const timer = setTimeout(() => {
      try { process.kill(-shellProc.pid, 'SIGKILL'); } catch { /* ended */ }
      done(undefined);
    }, 5_000);
    shellProc.stdout?.on('data', chunk => {
      if (bytes >= 256 * 1024) return;
      const room = 256 * 1024 - bytes;
      text += chunk.subarray(0, room).toString('utf8');
      bytes += Math.min(chunk.length, room);
    });
    shellProc.once('error', () => done(undefined));
    shellProc.once('close', () => {
      const parts = text.split(mark);
      if (parts.length < 3) return done(undefined);
      try {
        const { PWD, OLDPWD, SHLVL, _, DSH_GO_ENV_MARK, DSH_GO_SHELL_PROBE, ...env } = JSON.parse(parts[parts.length - 2]);
        done(env);
      } catch { done(undefined); }
    });
  });
}

/** The environment of the user's terminal: a login item starts without its PATH, so no agent would be found. */
async function shellEnvironment() {
  const noProbe = Object.entries(process.env)
    .find(([k]) => k.toUpperCase() === 'DSH_GO_NO_HOST_ENV_PROBE')?.[1]?.trim().toLowerCase();
  if (noProbe === '1' || noProbe === 'true') return {};
  if (process.platform === 'win32') return windowsEnvironment();
  const raw = (process.env.SHELL ?? '').trim();
  const shell = raw && ALLOWED_SHELLS.has(basename(raw).toLowerCase()) ? raw : (process.platform === 'darwin' ? '/bin/zsh' : '/bin/sh');
  const shellName = basename(shell).toLowerCase();
  const mark = `__dsh_go_env_${randomBytes(6).toString('hex')}__`;
  const quoted = `'${process.execPath.replace(/'/g, "'\\''")}'`;
  const print = `${quoted} -e 'process.stdout.write(process.env.DSH_GO_ENV_MARK+JSON.stringify(process.env)+process.env.DSH_GO_ENV_MARK)'`;
  const attempts = (shellName === 'zsh' || shellName === 'bash')
    ? [['-i', '-l', '-c', print], ['-l', '-c', print]]
    : shellName === 'fish'
      ? [['-l', '-c', print]]
      : [['-l', '-c', print], ['-c', print]];
  for (const args of attempts) {
    const probed = await probeShell(shell, args, mark);
    if (probed && Object.keys(probed).length > 0) return withNodeDir(probed);
  }
  return {};
}

let child, stopping = false;
for (const signal of ['SIGTERM', 'SIGINT', 'SIGHUP']) {
  process.on(signal, () => { stopping = true; if (child) child.kill('SIGTERM'); else process.exit(0); });
}

function run(version, env) {
  return new Promise(resolve => {
    const log = openSync(join(home, 'last-run.log'), 'w', 0o600);
    const childEnv = withNodeDir({ ...process.env, ...env, DSH_GO_HOST_SUPERVISED: '1' });
    child = spawn(process.execPath, [join(home, 'versions', version.hash, 'bin', 'dsh-go-agents.js'), 'serve', ...process.argv.slice(2)], {
      env: childEnv, cwd: homedir(), windowsHide: true, stdio: ['ignore', 'ignore', log],
    });
    closeSync(log);
    child.once('error', () => resolve(1));
    child.once('exit', code => resolve(code ?? 1));
  }).finally(() => { child = undefined; });
}

rmSync(stopFile, { force: true });
const env = await shellEnvironment();
let waits = 0, early = 0, steady = false;
for (;;) {
  const state = readState(), started = Date.now();
  const code = await run(state.current, env);
  if (stopping || code === STOPPED || code === ALREADY_RUNNING) break;
  if (code === RESTART) { waits = early = 0; steady = true; continue; }
  const lasted = Date.now() - started;
  steady ||= lasted > EARLY_MS;
  if (lasted > STEADY_MS) waits = 0;
  early = lasted < EARLY_MS ? early + 1 : 0;
  if (early >= 2 && state.previous) {
    // Only what this run was: an install may have replaced it meanwhile.
    const { previous, ...now } = readState();
    if (now.current.hash === state.current.hash) {
      writeFileSync(`${stateFile}.tmp`, JSON.stringify({ current: previous, failed: state.current.hash }), { mode: 0o600 });
      renameSync(`${stateFile}.tmp`, stateFile);
    }
    waits = early = 0;
    continue;
  }
  // Never up since this began: whoever started it hears about it instead of waiting.
  if (!steady && early >= 3) process.exit(1);
  await delay(Math.min(MAX_WAIT_MS, 1000 * 2 ** waits++));
  if (existsSync(stopFile)) break;
}
