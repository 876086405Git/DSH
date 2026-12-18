// One host per data directory: the running one leaves host.json there, which is
// also how programs on this computer find it. A crash leaves the file behind, so
// a refused port is stale, but a live host can be too busy to answer in time.
import { randomUUID } from 'node:crypto';
import { link, mkdir, readFile, rm, rmdir, stat, writeFile } from 'node:fs/promises';
import { homedir } from 'node:os';
import { join } from 'node:path';
import { setTimeout as delay } from 'node:timers/promises';

export const DEFAULT_DATA_ROOT = join(homedir(), '.dsh-go', 'agents');
const fileOf = dataRoot => join(dataRoot, 'host.json');
const read = path => readFile(path, 'utf8').catch(failure => {
  if (failure.code === 'ENOENT') return undefined;
  throw failure;
});

/** A request to the host [instance] names, with its token in a header, never in the URL. */
export const callHost = (instance, path, init) => fetch(new URL(path, instance.url), {
  ...init, headers: { authorization: `Bearer ${instance.token}` }, signal: AbortSignal.timeout(3000),
});

function alive(pid) {
  if (!Number.isInteger(pid) || pid <= 0) return false;
  try { process.kill(pid, 0); return true; } catch (failure) { return failure.code === 'EPERM'; }
}

function lockPid(text) {
  try {
    const pid = JSON.parse(text)?.pid;
    return Number.isInteger(pid) && pid > 0 ? pid : undefined;
  } catch { return undefined; }
}

async function answering(text, own) {
  let instance;
  try {
    instance = JSON.parse(text);
    // Its place is ours now (lastHost), so whoever answers there is not it.
    if (instance.url === own?.url) return undefined;
    const response = await callHost(instance, '/');
    if (response.ok && (await response.json()).name === 'dsh-go-agent-host') return instance;
  } catch (failure) {
    if (own && (failure.name === 'TimeoutError' || failure.name === 'AbortError') && alive(instance?.pid)) return instance;
  }
}

/** The host running on [dataRoot], or undefined. */
export async function findHost(dataRoot = DEFAULT_DATA_ROOT) {
  const text = await read(fileOf(dataRoot));
  return text === undefined ? undefined : answering(text);
}

/** Where the last host of [dataRoot] was, if it left without saying goodbye: the one after it takes its place, so clients find it again. */
export async function lastHost(dataRoot) {
  try { return JSON.parse(await read(fileOf(dataRoot))); } catch { return undefined; }
}

/** Records [instance] as the host of [dataRoot]; answers how to take that back. */
export async function claimHost(dataRoot, instance) {
  return claim(fileOf(dataRoot), JSON.stringify(instance), async left => {
    const running = await answering(left, instance);
    if (running) throw Object.assign(new Error(`an agent host is already running (pid ${running.pid})`), { code: 'already-running' });
    return false;
  });
}

/** A slow install still owns its lock. Reclaim corrupt/dead locks, and bound waits against a stuck/reused PID. */
export function claimInstall(path, { timeoutMs = 120_000 } = {}) {
  const deadline = Date.now() + timeoutMs;
  return claim(path, JSON.stringify({ pid: process.pid, id: randomUUID() }), left => {
    const pid = lockPid(left);
    if (!alive(pid)) return false;
    if (Date.now() >= deadline) {
      throw Object.assign(new Error(`timed out waiting for install lock held by pid ${pid}`), { code: 'install-lock-timeout' });
    }
    return true;
  });
}

async function claim(path, text, held) {
  const own = `${path}.${randomUUID()}`;
  // Linked into place, so nobody reads it half written.
  await writeFile(own, text, { flag: 'wx', mode: 0o600 });
  try {
    for (;;) {
      try {
        await link(own, path);
        return async () => { if (await read(path) === text) await rm(path, { force: true }); };
      } catch (failure) {
        if (failure.code !== 'EEXIST') throw failure;
      }
      const left = await read(path);
      if (left === undefined) continue;
      if (await held(left)) await delay(20);
      else await drop(path, left);
    }
  } finally { await rm(own, { force: true }); }
}

/** Removes what a crash left at [path]: one at a time, as a host starting alongside may have put its own there since. */
async function drop(path, left) {
  const lock = `${path}.lock`;
  try { await mkdir(lock); } catch (failure) {
    // EPERM: Windows, while another is removing it.
    if (failure.code !== 'EEXIST' && failure.code !== 'EPERM') throw failure;
    const age = await stat(lock).then(found => Date.now() - found.mtimeMs, () => 0);
    if (age > 10_000) await rmdir(lock).catch(() => {});
    return delay(20);
  }
  try { if (await read(path) === left) await rm(path, { force: true }); }
  finally { await rmdir(lock); }
}
