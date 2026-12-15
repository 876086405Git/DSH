// Keeps the agent host running. Installed as ~/.dsh-go/host/run.mjs, the one path a
// login item points at; it stands alone there, as the versions beside it come and go.
import { spawn } from 'node:child_process';
import { closeSync, existsSync, openSync, readFileSync, renameSync, rmSync, writeFileSync } from 'node:fs';
import { homedir } from 'node:os';
import { dirname, join } from 'node:path';
import { setTimeout as delay } from 'node:timers/promises';
import { fileURLToPath } from 'node:url';

const STOPPED = 0, ALREADY_RUNNING = 3, RESTART = 75; // the host's exit codes (bin/dsh-go-agents.js)
const EARLY_MS = 30_000, STEADY_MS = 10 * 60_000, MAX_WAIT_MS = 5 * 60_000;
const home = dirname(fileURLToPath(import.meta.url));
const stateFile = join(home, 'state.json');
// `stop` leaves this for a runner that is waiting to try again, with no host to ask.
const stopFile = join(home, 'stop');
const readState = () => JSON.parse(readFileSync(stateFile, 'utf8'));

/** The environment of the user's terminal: a login item starts without its PATH, so no agent would be found. */
async function shellEnvironment() {
  if (process.platform === 'win32') return {};
  const mark = '__dsh_go_env__';
  const print = `'${process.execPath}' -e 'process.stdout.write("${mark}"+JSON.stringify(process.env)+"${mark}")'`;
  const shell = spawn(process.env.SHELL || '/bin/sh', ['-i', '-l', '-c', print], {
    cwd: homedir(), stdio: ['ignore', 'pipe', 'ignore'], detached: true,
  });
  let text = '';
  shell.stdout.on('data', chunk => { text += chunk; });
  // Its group: a profile may leave something running that holds the pipe open.
  const timer = setTimeout(() => { try { process.kill(-shell.pid, 'SIGKILL'); } catch { /* ended */ } }, 10_000);
  await new Promise(resolve => { shell.once('close', resolve); shell.once('error', resolve); });
  clearTimeout(timer);
  try {
    const { PWD, OLDPWD, SHLVL, _, ...env } = JSON.parse(text.split(mark)[1]);
    return env;
  } catch { return {}; }
}

let child, stopping = false;
for (const signal of ['SIGTERM', 'SIGINT', 'SIGHUP']) {
  process.on(signal, () => { stopping = true; if (child) child.kill('SIGTERM'); else process.exit(0); });
}

function run(version, env) {
  return new Promise(resolve => {
    const log = openSync(join(home, 'last-run.log'), 'w', 0o600);
    child = spawn(process.execPath, [join(home, 'versions', version.hash, 'bin', 'dsh-go-agents.js'), 'serve', ...process.argv.slice(2)], {
      env: { ...process.env, ...env, DSH_GO_HOST_SUPERVISED: '1' }, cwd: homedir(), windowsHide: true, stdio: ['ignore', 'ignore', log],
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
