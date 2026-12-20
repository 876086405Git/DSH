// Keeps the agent host running. Installed as ~/.dsh-go/host/run.mjs, the one path a
// login item points at; it stands alone there, as the versions beside it come and go.
import { spawn } from 'node:child_process';
import { closeSync, existsSync, openSync, readFileSync, renameSync, rmSync, writeFileSync } from 'node:fs';
import { homedir } from 'node:os';
import { delimiter, dirname, join } from 'node:path';
import { setTimeout as delay } from 'node:timers/promises';
import { fileURLToPath } from 'node:url';

const STOPPED = 0, ALREADY_RUNNING = 3, RESTART = 75; // the host's exit codes (bin/dsh-go-agents.js)
const EARLY_MS = 30_000, STEADY_MS = 10 * 60_000, MAX_WAIT_MS = 5 * 60_000;
const STOP_POLL_MS = 200;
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

async function waitOrStop(ms) {
  for (const until = Date.now() + ms; !stopping && !existsSync(stopFile);) {
    const left = until - Date.now();
    if (left <= 0) break;
    await delay(Math.min(STOP_POLL_MS, left));
  }
}

let child, stopping = false;
for (const signal of ['SIGTERM', 'SIGINT', 'SIGHUP']) {
  process.on(signal, () => { stopping = true; if (child) child.kill('SIGTERM'); else process.exit(0); });
}

function run(version) {
  return new Promise(resolve => {
    const log = openSync(join(home, 'last-run.log'), 'w', 0o600);
    // The host resolves login-shell/registry PATH lazily inside CliEnvironmentManager so startup never blocks on it.
    const childEnv = withNodeDir({ ...process.env, DSH_GO_HOST_SUPERVISED: '1' });
    child = spawn(process.execPath, [join(home, 'versions', version.hash, 'bin', 'dsh-go-agents.js'), 'serve', ...process.argv.slice(2)], {
      env: childEnv, cwd: homedir(), windowsHide: true, stdio: ['ignore', 'ignore', log],
    });
    closeSync(log);
    child.once('error', () => resolve(1));
    child.once('exit', code => resolve(code ?? 1));
  }).finally(() => { child = undefined; });
}

rmSync(stopFile, { force: true });
let waits = 0, early = 0, steady = false;
for (;;) {
  if (stopping || existsSync(stopFile)) break;
  const state = readState(), started = Date.now();
  const code = await run(state.current);
  if (stopping || code === STOPPED || code === ALREADY_RUNNING || existsSync(stopFile)) break;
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
  await waitOrStop(Math.min(MAX_WAIT_MS, 1000 * 2 ** waits++));
  if (stopping || existsSync(stopFile)) break;
}
