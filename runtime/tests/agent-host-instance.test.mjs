// One standalone host per data directory, and the installed one: started in the background,
// brought back when it crashes, replaced by a newer version and put back when that one fails.
import assert from 'node:assert/strict';
import { execFile } from 'node:child_process';
import { appendFile, chmod, cp, mkdir, mkdtemp, readFile, readdir, rm, stat, writeFile } from 'node:fs/promises';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { test } from 'node:test';
import { setTimeout as delay } from 'node:timers/promises';
import { fileURLToPath } from 'node:url';
import { callHost, findHost } from '../agent-host/lib/instance.js';
import { startAgentHost } from '../agent-host/lib/server.js';

const source = fileURLToPath(new URL('../agent-host/', import.meta.url));
const SERVICE = '/dsh-go/v1/agent-host';

async function directory(t) {
  const root = await mkdtemp(join(tmpdir(), 'agent-host-instance-'));
  const dataRoot = join(root, 'data'), home = join(root, 'host');
  await mkdir(dataRoot);
  const hosts = [], env = { ...process.env, DSH_HOME: join(root, 'missing-dsh'), DSH_GO_HOST_HOME: home };
  const runFrom = (from, command, ...args) => new Promise(resolve => {
    execFile(process.execPath, [join(from, 'bin', 'dsh-go-agents.js'), command, '--data', dataRoot, ...args], { timeout: 60_000, env },
      (failure, stdout, stderr) => resolve({ code: failure ? failure.code : 0, stdout: stdout.trim(), stderr }));
  });
  const run = (...args) => runFrom(source, ...args);
  t.after(async () => {
    for (const host of hosts) await host.close();
    await run('stop');
    await rm(root, { recursive: true, force: true, maxRetries: 10, retryDelay: 200 });
  });
  return {
    root, dataRoot, home, env, run, runFrom,
    start: async () => { const host = await startAgentHost({ dataRoot }); hosts.push(host); return host; },
    state: async () => JSON.parse(await readFile(join(home, 'state.json'), 'utf8')),
    /** Another version of the package, differing by what [change] appends to its entry. */
    async version(name, change) {
      const copy = join(root, name);
      for (const part of ['bin', 'lib', 'package.json']) await cp(join(source, part), join(copy, part), { recursive: true });
      await appendFile(join(copy, 'lib', 'server.js'), change);
      return copy;
    },
  };
}
async function until(what, check, ms = 40_000) {
  for (const end = Date.now() + ms; ; await delay(100)) {
    const value = await check();
    if (value) return value;
    assert.ok(Date.now() < end, `timed out: ${what}`);
  }
}
const gone = pid => { try { process.kill(pid, 0); return false; } catch { return true; } };
const hostFiles = async dataRoot => (await readdir(dataRoot)).filter(name => name.startsWith('host.json'));

test('a running host is found through its data directory until it closes', async t => {
  const { dataRoot, start } = await directory(t);
  assert.equal(await findHost(dataRoot), undefined);
  const host = await start();
  const found = await findHost(dataRoot);
  assert.equal(`${found.url}/?token=${found.token}`, host.url);
  assert.equal(found.pid, process.pid);
  if (process.platform !== 'win32') assert.equal((await stat(join(dataRoot, 'host.json'))).mode & 0o777, 0o600);
  await host.close();
  assert.deepEqual(await hostFiles(dataRoot), []);
});

test('a second host on the same data directory is refused and leaves the first alone', async t => {
  const { dataRoot, start } = await directory(t);
  const first = await start();
  await assert.rejects(start(), { code: 'already-running' });
  assert.equal((await findHost(dataRoot)).token, new URL(first.url).searchParams.get('token'));
});

test('what a crashed host left behind is taken over, by one of those starting', async t => {
  const { dataRoot, start } = await directory(t);
  const { url } = await start().then(async host => { await host.close(); return host; });
  for (const left of [JSON.stringify({ v: 1, url: new URL(url).origin, token: 'old', pid: 1 }), '{"v":1,']) {
    await writeFile(join(dataRoot, 'host.json'), left);
    const starts = await Promise.allSettled(Array.from({ length: 6 }, start));
    const up = starts.filter(each => each.status === 'fulfilled');
    assert.equal(up.length, 1, String(starts.map(each => each.reason)));
    assert.equal((await findHost(dataRoot)).url, new URL(up[0].value.url).origin);
    assert.deepEqual(await hostFiles(dataRoot), ['host.json']);
    await up[0].value.close();
  }
});

test('the service needs the token, and only an installed host restarts or starts by itself', async t => {
  const { dataRoot, start } = await directory(t);
  const url = new URL(SERVICE, (await start()).url);
  assert.equal((await fetch(url, { method: 'POST', body: '{"action":"stop"}' })).status, 401);
  const running = await findHost(dataRoot);
  const service = await (await callHost(running, SERVICE)).json();
  assert.deepEqual(service.autostart, { supported: false, on: false });
  for (const body of ['{"action":"restart"}', '{"autostart":true}', 'null', '']) {
    assert.equal((await callHost(running, SERVICE, { method: 'POST', body })).status, 400, body);
  }
});

test('start installs it and runs it in the background once; status and stop follow it', { timeout: 120_000 }, async t => {
  const { dataRoot, home, run, state } = await directory(t);
  assert.deepEqual(await run('status').then(r => [r.code, r.stdout]), [1, 'not running']);
  const first = await run('start');
  assert.equal(first.code, 0, first.stderr);
  assert.match(first.stdout, /^http:\/\/127\.0\.0\.1:\d+\/\?token=/);
  assert.equal((await run('start')).stdout, first.stdout);
  const running = await findHost(dataRoot);
  assert.equal(running.build, (await state()).current.hash);
  const status = await run('status');
  assert.ok(status.stdout.includes(`pid ${running.pid}`));
  assert.ok(!status.stdout.includes(running.token));
  assert.equal((await run('stop')).stdout, 'stopped');
  assert.ok(gone(running.pid));
  assert.deepEqual(await hostFiles(dataRoot), []);
  assert.equal((await run('stop')).stdout, 'not running');
  assert.equal((await run('uninstall')).stdout, 'removed');
  await assert.rejects(readdir(home), { code: 'ENOENT' });
  assert.ok((await stat(dataRoot)).isDirectory());
});

test('a host that crashes comes back where it was', { timeout: 120_000 }, async t => {
  const { dataRoot, run } = await directory(t);
  await run('start');
  const before = await findHost(dataRoot);
  process.kill(before.pid, 'SIGKILL');
  const after = await until('it is back', async () => { const now = await findHost(dataRoot); return now && now.pid !== before.pid && now; });
  assert.deepEqual([after.url, after.token], [before.url, before.token]);
});

test('a new version takes over while no agent works, at the same address, and an unchanged one changes nothing', { timeout: 120_000 }, async t => {
  const { dataRoot, home, run, runFrom, state, version } = await directory(t);
  await run('start', '--id', '1.0.0+1');
  const before = await findHost(dataRoot);
  await run('update', '--id', '1.0.0+1');
  assert.equal((await state()).previous, undefined);
  const next = await version('next', '\n// next\n');
  assert.equal((await runFrom(next, 'update', '--id', '1.0.1+2')).stdout, '1.0.1+2');
  const { current, previous } = await state();
  assert.equal(previous.hash, before.build);
  const after = await until('the new one runs', async () => { const now = await findHost(dataRoot); return now?.build === current.hash && now; });
  assert.deepEqual([after.url, after.token], [before.url, before.token]);
  assert.deepEqual((await readdir(join(home, 'versions'))).sort(), [current.hash, previous.hash].sort());
});

test('a new version that does not come up gives way to the one before it', { timeout: 120_000 }, async t => {
  const { dataRoot, run, runFrom, state, version } = await directory(t);
  await run('start');
  const before = await findHost(dataRoot);
  const broken = await version('broken', "\nif (process.env.DSH_GO_HOST_SUPERVISED || process.argv.includes('serve')) throw new Error('broken build');\n");
  await runFrom(broken, 'update');
  const failed = (await state()).current.hash;
  const after = await until('the old one is back', async () => { const now = await findHost(dataRoot); return now && now.pid !== before.pid && now; });
  assert.equal(after.build, before.build);
  assert.deepEqual([(await state()).current.hash, (await state()).failed], [before.build, failed]);
});

test('a host that cannot come up says why, within seconds', { timeout: 120_000 }, async t => {
  const { run } = await directory(t);
  const failed = await run('start', '--host', '192.0.2.1');
  assert.equal(failed.code, 1);
  assert.match(failed.stderr, /did not start[^]*EADDRNOTAVAIL/);
});

test('starting with the computer is the system\'s own entry', { skip: process.platform !== 'linux' && 'systemd and cron', timeout: 60_000 }, async t => {
  const { root, home, env } = await directory(t);
  const bin = join(root, 'bin'), tab = join(root, 'crontab');
  await mkdir(bin);
  const script = async (name, text) => { await writeFile(join(bin, name), `#!/bin/sh\n${text}\n`); await chmod(join(bin, name), 0o755); };
  const call = (on, extra) => new Promise((resolve, reject) => {
    const code = `import { setAutostart, readAutostart } from ${JSON.stringify(new URL('../agent-host/lib/service/autostart.js', import.meta.url).href)};
      ${on === undefined ? '' : `await setAutostart(${on}, ${JSON.stringify(join(home, "it's 100%", 'run.mjs'))});`}
      console.log(JSON.stringify(await readAutostart()));`;
    execFile(process.execPath, ['--input-type=module', '-e', code], { env: { ...env, HOME: root, XDG_CONFIG_HOME: '', PATH: `${bin}:/usr/bin:/bin`, ...extra } },
      (failure, stdout, stderr) => (failure ? reject(new Error(stderr)) : resolve(JSON.parse(stdout))));
  });
  // No systemd for this user: cron, leaving the user's own lines alone.
  await script('systemctl', 'exit 1');
  await script('crontab', `case "$1" in -l) cat "${tab}" 2>/dev/null || exit 1;; -) cat > "${tab}";; esac`);
  await writeFile(tab, '5 4 * * * backup\n');
  assert.deepEqual(await call(), { supported: true, on: false });
  assert.deepEqual(await call(true), { supported: true, on: true });
  await call(true);
  const lines = (await readFile(tab, 'utf8')).trim().split('\n');
  assert.equal(lines.length, 2);
  assert.ok(lines[1].includes(`it'\\''s 100\\%`), lines[1]);
  assert.deepEqual(await call(false), { supported: true, on: false });
  assert.equal(await readFile(tab, 'utf8'), '5 4 * * * backup\n');
  // systemd, where staying up without a login was refused.
  await script('systemctl', `case "$2" in is-enabled) test -e "${root}/on";; enable) touch "${root}/on";; disable) rm "${root}/on";; esac`);
  await script('loginctl', 'test "$1" = show-user && echo Linger=no');
  assert.deepEqual(await call(true), { supported: true, on: true, needsLogin: true });
  const unit = await readFile(join(root, '.config', 'systemd', 'user', 'dsh-go-agents.service'), 'utf8');
  assert.ok(unit.includes("it's 100%%/run.mjs\""), unit);
  assert.deepEqual(await call(false), { supported: true, on: false });
});
