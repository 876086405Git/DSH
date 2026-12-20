// The host's program files on this computer (docs/design/agent-host.md): versions side
// by side under ~/.dsh-go/host, named by what is in them, and which one to run.
import { spawn } from 'node:child_process';
import { createHash, randomUUID } from 'node:crypto';
import { cp, mkdir, readdir, readFile, rename, rm, stat, writeFile } from 'node:fs/promises';
import { homedir } from 'node:os';
import { basename, dirname, join, relative } from 'node:path';
import { setTimeout as delay } from 'node:timers/promises';
import { fileURLToPath } from 'node:url';
import { callHost, claimInstall, findHost } from '../instance.js';
import { readAutostart, refreshAutostart, setAutostart } from './autostart.js';

const PACKAGE = fileURLToPath(new URL('../../', import.meta.url));
const PARTS = ['bin', 'lib', 'package.json'];
export const PROGRAM_ROOT = process.env.DSH_GO_HOST_HOME?.trim() || join(homedir(), '.dsh-go', 'host');
const stateFile = join(PROGRAM_ROOT, 'state.json');
const versions = join(PROGRAM_ROOT, 'versions');
export const RUNNER = join(PROGRAM_ROOT, 'run.mjs');

/** `{current: {id, hash}, previous?, failed?}`, or undefined when nothing is installed. */
export async function readInstalled() {
  try { return JSON.parse(await readFile(stateFile, 'utf8')); } catch { return undefined; }
}

/** What a version is: its paths and bytes. The App computes the same for the one it carries. */
export async function contentHash(root = PACKAGE) {
  const listed = await Promise.all(PARTS.map(async part => {
    const full = join(root, part);
    if (part.includes('.')) return [full];
    const entries = await readdir(full, { recursive: true, withFileTypes: true });
    return entries.filter(entry => entry.isFile()).map(entry => join(entry.parentPath, entry.name));
  }));
  const files = listed.flat();
  const named = files.map(file => [relative(root, file).replaceAll('\\', '/'), file]).sort(([a], [b]) => (a < b ? -1 : 1));
  const contents = await Promise.all(named.map(([, file]) => readFile(file)));
  const hash = createHash('sha256');
  for (let i = 0; i < named.length; i++) {
    const [name] = named[i];
    const bytes = contents[i];
    hash.update(`${name}\0${bytes.length}\0`).update(bytes);
  }
  return hash.digest('hex').slice(0, 16);
}

const ask = (running, action) => callHost(running, '/dsh-go/v1/agent-host', { method: 'POST', body: JSON.stringify({ action }) });

/** Puts [text] at [file] in one step, for whoever reads it meanwhile. */
async function replace(file, text) {
  const next = `${file}.${randomUUID()}`;
  await writeFile(next, text, { mode: 0o600 });
  await rename(next, file);
}

function absent(failure) {
  if (failure.code === 'ENOENT') return false;
  throw failure;
}

/** Makes the package this file is in the version to run; a running host moves to it once no agent is working. */
export async function install({ id, dataRoot }) {
  await mkdir(versions, { recursive: true, mode: 0o700 });
  const release = await claimInstall(join(PROGRAM_ROOT, 'install.lock'));
  try { return await publish(id, dataRoot); }
  finally { await release(); }
}

const AUTOSTART_REFRESH_MS = 2_000;

async function refreshAutostartBounded(script) {
  const ac = new AbortController();
  const timeout = delay(AUTOSTART_REFRESH_MS, undefined, { ref: false, signal: ac.signal }).catch(() => {});
  try {
    await Promise.race([refreshAutostart(script, { timeoutMs: AUTOSTART_REFRESH_MS }).catch(() => {}), timeout]);
  } finally {
    ac.abort();
  }
}

async function publish(id, dataRoot) {
  const hash = await contentHash(), state = await readInstalled(), target = join(versions, hash);
  const present = name => stat(join(target, name)).then(info => info.isFile(), absent);
  if (!await present('bin/dsh-go-agents.js') || !await present('lib/server.js') || !await present('package.json')) {
    const copy = join(versions, `.${randomUUID()}`);
    try {
      for (const part of PARTS) await cp(join(PACKAGE, part), join(copy, part), { recursive: true });
      await rm(target, { recursive: true, force: true });
      await rename(copy, target);
    } finally { await rm(copy, { recursive: true, force: true }); }
  }
  const previous = state?.current.hash === hash ? state.previous : state?.current;
  const runner = await readFile(new URL('./run.mjs', import.meta.url), 'utf8');
  if (await readFile(RUNNER, 'utf8').catch(absent) !== runner) await replace(RUNNER, runner);
  await replace(stateFile, JSON.stringify({ current: { id, hash }, ...(previous ? { previous } : {}) }));
  // Best-effort bounded refresh: a slow/restricted registry or cron policy must not block installation.
  await refreshAutostartBounded(RUNNER);
  const running = await findHost(dataRoot);
  if (running && running.build !== hash) await ask(running, 'restart-idle');
  // Only published versions: a staging directory is not ours to remove.
  const kept = new Set([hash, previous?.hash, running?.build]);
  for (const name of await readdir(versions)) if (/^[0-9a-f]{16}$/.test(name) && !kept.has(name)) await rm(join(versions, name), { recursive: true, force: true }).catch(() => {});
  // What the app sent to get here, and uploads that were cut short (app/lib/remote/ssh/agent_host_link.dart).
  for (const name of await readdir(dirname(PROGRAM_ROOT))) {
    if (!/^incoming-[0-9a-f]{1,16}(\.tgz)?$/.test(name)) continue;
    const path = join(dirname(PROGRAM_ROOT), name);
    // Another phone may be sending its own right now.
    const own = name.replace('.tgz', '') === basename(PACKAGE);
    if (own || Date.now() - (await stat(path)).mtimeMs > 3600_000) await rm(path, { recursive: true, force: true }).catch(() => {});
  }
  return { id, hash };
}

/** Starts the installed host in the background unless it runs, and answers where it is. */
export async function start(dataRoot, args = []) {
  let running = await findHost(dataRoot);
  if (running) return running;
  // Best-effort bounded refresh: a slow/restricted registry or cron policy must never stall cold-start.
  await refreshAutostartBounded(RUNNER);
  const child = spawn(process.execPath, [RUNNER, ...args], { detached: true, stdio: 'ignore', windowsHide: true, cwd: homedir() });
  let ended;
  child.once('error', failure => { ended = failure.message; });
  child.once('exit', () => { ended ??= 'it ended at once'; });
  child.unref();
  for (const until = Date.now() + 45_000; !(running = await findHost(dataRoot)); await delay(100)) {
    if (!ended && Date.now() < until) continue;
    const log = (await readFile(join(PROGRAM_ROOT, 'last-run.log'), 'utf8').catch(() => '')).trim().split('\n').slice(-5).join('\n');
    throw new Error(`the agent host did not start: ${log || ended || 'no answer'}`);
  }
  return running;
}

/** Ends the host, with its agents, and waits until it is gone. */
export async function stop(dataRoot) {
  if (await readInstalled()) await writeFile(join(PROGRAM_ROOT, 'stop'), '');
  const running = await findHost(dataRoot);
  if (!running) return false;
  await ask(running, 'stop');
  for (const until = Date.now() + 30_000; ; await delay(100)) {
    try { process.kill(running.pid, 0); } catch { return true; }
    if (Date.now() > until) throw new Error(`the agent host is still closing (pid ${running.pid})`);
  }
}

/** Takes the program and its login item off this computer; the agents' data stays. */
export async function uninstall(dataRoot) {
  await stop(dataRoot);
  if ((await readAutostart()).on) await setAutostart(false, RUNNER);
  await rm(PROGRAM_ROOT, { recursive: true, force: true, maxRetries: 5, retryDelay: 200 });
}
