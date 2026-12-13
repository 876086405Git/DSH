// Published rc.1 Cordis, SSH provider, registry, selection and daemon. The
// synthetic App peer supplies target-probe/cache/preinstalled-daemon facts;
// only the final, unchanged daemon launch command executes locally. This does
// not measure SSH authentication, first-download bootstrap, or a device.
import assert from 'node:assert/strict';
import { spawn } from 'node:child_process';
import { createHash, randomUUID } from 'node:crypto';
import { mkdir, mkdtemp, readFile, rm } from 'node:fs/promises';
import { createRequire } from 'node:module';
import { tmpdir } from 'node:os';
import { join, resolve } from 'node:path';
import { PassThrough, Readable, Writable } from 'node:stream';
import { finished } from 'node:stream/promises';
import test from 'node:test';
import { pathToFileURL } from 'node:url';
import { createAppExecHostProviders } from '../bridge/dsh-go-bridge/lib/exec-hosts/provider.js';
import { APP_KEYGEN, APP_SSH, appSshAlias, createAppSshSubprocessPlugin } from '../bridge/dsh-go-bridge/lib/exec-hosts/subprocess.js';

const prefix = process.env.DSH_PREFIX;
const integration = (name, run) => test(name, {
  skip: !prefix && 'Set DSH_PREFIX to the published rc.1 execution-host packages',
  concurrency: false, timeout: 15000,
}, run);
const deferred = () => {
  let resolve, reject;
  const promise = new Promise((yes, no) => { resolve = yes; reject = no; });
  promise.catch(() => {});
  return { promise, resolve, reject };
};
const pin = 'SHA256:' + Buffer.alloc(32, 17).toString('base64').replace(/=+$/, '');
const saved = Object.freeze({ id: 'saved;$(not-a-command)', name: '保存的电脑', host: 'example.invalid',
  port: 2222, user: 'owner', hostKeyType: 'ssh-ed25519', hostKeyFingerprint: pin });
const signal = () => new AbortController().signal;

async function fixture(t, broker = { open: async () => { throw new Error('Unexpected SSH command'); }, status() {} }) {
  const require = createRequire(join(resolve(prefix), 'package.json'));
  const load = name => import(pathToFileURL(require.resolve('@deepseek-ai/' + name)).href);
  const [{ Context, symbols }, { default: Registry }, { SubprocessRuntime }, ssh] = await Promise.all([
    load('cordis'), load('dsh-exec-host'), load('dsh-subprocess'), load('dsh-exec-host-ssh'),
  ]);
  assert.equal(JSON.parse(await readFile(require.resolve('@deepseek-ai/dsh-exec-host-ssh/package.json'), 'utf8')).version, '0.3.0-rc.1');
  const root = await mkdtemp(join(tmpdir(), 'app-exec-provider-'));
  const previousHome = process.env.DSH_HOME;
  process.env.DSH_HOME = join(root, 'dsh-state');
  const ctx = new Context();
  ctx.provide('profileContext', { installAnchor: join(resolve(prefix), 'package.json') });
  const native = { spawn() { throw new Error('The parent subprocess provider must remain untouched'); } };
  ctx.provide('subprocess', native);
  const registryFiber = await ctx.plugin(Registry, { connectTimeoutMs: 5000 });
  const manager = createAppExecHostProviders(ctx, broker);
  t.after(async () => {
    await manager.dispose();
    await ctx.fiber.dispose();
    if (previousHome === undefined) delete process.env.DSH_HOME;
    else process.env.DSH_HOME = previousHome;
    await rm(root, { recursive: true, force: true });
  });
  const adapter = async (host = saved, current = () => true) => {
    const scope = ctx.isolate('subprocess');
    await scope.plugin(createAppSshSubprocessPlugin(SubprocessRuntime, {
      host, broker, ErrorType: ssh.SshExecHostError, isCurrent: current,
    }));
    return scope.get('subprocess');
  };
  return { root, ctx, manager, broker, load, require, adapter, native, symbols, Registry, registryFiber };
}

function controlledChannel() {
  const completion = deferred(), input = [];
  const stdout = new PassThrough(), stderr = new PassThrough();
  let ended = false, closed = 0, eof = false;
  const stdin = new Writable({ write(bytes, _encoding, done) { input.push(Buffer.from(bytes)); done(); },
    final(done) { eof = true; done(); } });
  for (const stream of [stdin, stdout, stderr]) stream.on('error', () => {});
  return { stdin, stdout, stderr, done: completion.promise, input,
    get closeCount() { return closed; }, get eof() { return eof; },
    finish(value = { exitCode: 0, signal: null }) {
      if (ended) return;
      ended = true; stdout.end(); stderr.end(); stdin.destroy();
      if (value instanceof Error) completion.reject(value); else completion.resolve(value);
    },
    close() { closed++; this.finish(Object.assign(new Error('Synthetic channel was closed'), { code: 'EXEC_HOST_SSH_CHANNEL_CLOSED' })); },
  };
}

function spec(command, options = {}) {
  return { argv: [APP_SSH, '-T', '-o', 'BatchMode=yes', '-o', 'StrictHostKeyChecking=yes',
    '-o', 'UserKnownHostsFile="/unused"', '--', appSshAlias(saved.id), command],
  cwd: '/unused', graceMs: 100, stdio: { stdin: 'pipe', stdout: 'pipe', stderr: { maxBytes: 16 } }, ...options };
}

integration('saved hosts register through the official provider; missing pins never contact the App', async t => {
  let opens = 0;
  const f = await fixture(t, { open: async () => { opens++; throw new Error('Unexpected open'); }, status() {} });
  const untrusted = { ...saved, hostKeyFingerprint: null };
  await f.manager.syncHosts([untrusted]);
  assert.deepEqual(f.ctx.execHosts.list(), [{ handle: `app-ssh-${saved.id}`, displayName: saved.name }]);
  await assert.rejects(f.ctx.execHosts.capabilities(f.ctx.execHosts.handle(`app-ssh-${saved.id}`), { signal: signal() }),
    error => error.code === 'EXEC_HOST_SSH_HOST_KEY_UNTRUSTED');
  assert.equal(opens, 0);
  const parent = f.ctx.get('subprocess');
  assert.equal(parent[f.symbols.original] ?? parent, f.native);
  await f.manager.syncHosts([]);
  assert.deepEqual(f.ctx.execHosts.list(), []);
});

integration('raw command and binary streams survive a delayed App open; collection is bounded in bytes', async t => {
  const opened = deferred(), remote = controlledChannel(), requests = [];
  const f = await fixture(t, { open: async (...args) => { requests.push(args); return opened.promise; }, status() {} });
  const runtime = await f.adapter();
  const command = 'printf \'a;$(literal)\' && printf 中文';
  const handle = runtime.spawn(spec(command, { stdio: { stdin: 'pipe', stdout: 'pipe', stderr: { maxBytes: 5 } } }));
  const received = Array.fromAsync(handle.stdout);
  const bytes = Buffer.from([0, 255, 128, 10, 34]);
  handle.stdin.end(bytes);
  opened.resolve(remote);
  await finished(handle.stdin);
  remote.stdout.write(bytes);
  remote.stderr.write(Buffer.from('xx汉字'));
  remote.finish({ exitCode: null, signal: 'TERM' });
  assert.deepEqual(await handle.done, { exitCode: null, signal: 'SIGTERM' });
  assert.deepEqual(Buffer.concat(await received), bytes);
  assert.deepEqual(Buffer.concat(remote.input), bytes);
  assert.equal(remote.eof, true);
  assert.equal(requests.length, 1);
  assert.equal(requests[0][0], saved.id);
  assert.equal(requests[0][1], command);
  const source = Buffer.from('xx汉字');
  assert.deepEqual(handle.collected.stderr.readFrom(0), {
    text: source.subarray(-5).toString(), nextOffset: source.length, lossy: true,
  });
  assert.equal(await handle.waitForExit(), true);
});

integration('SSH exit signals preserve Node names and leave unsupported signal exits unknown', async t => {
  let remote;
  const f = await fixture(t, { open: async () => remote, status() {} });
  const runtime = await f.adapter();
  for (const [source, expected] of [['SIGTERM', 'SIGTERM'], ['HUP', 'SIGHUP'], ['INT', 'SIGINT'],
    ['KILL', 'SIGKILL'], ['custom@example.invalid', null], ['SIGCUSTOM', null], [null, null]]) {
    remote = controlledChannel();
    const handle = runtime.spawn(spec('synthetic-signal', {
      stdio: { stdin: 'ignore', stdout: { maxBytes: 16 }, stderr: { maxBytes: 16 } },
    }));
    remote.finish({ exitCode: null, signal: source });
    assert.deepEqual(await handle.done, { exitCode: null, signal: expected }, String(source));
    assert.equal(await handle.waitForExit(), true);
  }
});

integration('incremental collected output holds an incomplete UTF-8 suffix until the next chunk', async t => {
  const remote = controlledChannel(), ready = deferred();
  const f = await fixture(t, { open: async () => { ready.resolve(); return remote; }, status() {} });
  const runtime = await f.adapter();
  const handle = runtime.spawn(spec('synthetic-command', { stdio: { stdin: 'ignore', stdout: { maxBytes: 16 }, stderr: { maxBytes: 16 } } }));
  await ready.promise;
  await new Promise(resolve => setImmediate(resolve));
  const bytes = Buffer.from('汉');
  remote.stdout.write(bytes.subarray(0, 2));
  assert.deepEqual(handle.collected.stdout.readFrom(0), { text: '', nextOffset: 0, lossy: false });
  remote.stdout.write(bytes.subarray(2));
  assert.deepEqual(handle.collected.stdout.readFrom(0), { text: '汉', nextOffset: 3, lossy: false });
  remote.finish(); await handle.done;
  assert.deepEqual(handle.collected.stdout.readFrom(3), { text: '', nextOffset: 3, lossy: false });
});

integration('unknown key scans and non-strict SSH invocations are refused', async t => {
  let opens = 0;
  const f = await fixture(t, { open: async () => { opens++; }, status() {} });
  const runtime = await f.adapter();
  const request = spec('true');
  request.argv[5] = 'StrictHostKeyChecking=accept-new';
  assert.throws(() => runtime.spawn(request), error => error.code === 'EXEC_HOST_SSH_CHANNEL_CLOSED');
  assert.throws(() => runtime.spawn({ ...spec('true'), argv: [APP_KEYGEN, '-l', '-f', '-'] }),
    error => error.code === 'EXEC_HOST_SSH_CHANNEL_CLOSED');
  await assert.rejects(runtime.resolveExecutable('ssh'), error => error.code === 'EXEC_HOST_SSH_CHANNEL_CLOSED');
  assert.equal(opens, 0);
});

integration('a cancelled pending open cannot be reported as an observed successful exit', async t => {
  const entered = deferred();
  const f = await fixture(t, { open: (_id, _command, { signal }) => new Promise((resolve, reject) => {
    entered.resolve(); signal.addEventListener('abort', () => reject(signal.reason), { once: true });
  }), status() {} });
  const runtime = await f.adapter(), abort = new AbortController();
  const handle = runtime.spawn(spec('synthetic-pending', { signal: abort.signal }));
  await entered.promise;
  abort.abort();
  await assert.rejects(handle.done, error => error.code === 'EXEC_HOST_SSH_CHANNEL_CLOSED');
  await assert.rejects(handle.waitForExit(), error => error.code === 'EXEC_HOST_SSH_CHANNEL_CLOSED');
  assert.equal(await handle.waitForExit(AbortSignal.abort()), false);
});

integration('removing a saved host closes its in-flight official bootstrap and permits a fresh registration', async t => {
  const entered = deferred(), remote = controlledChannel(), statuses = [];
  const f = await fixture(t, { open: async () => { entered.resolve(); return remote; },
    status: (...args) => statuses.push(args) });
  await f.manager.syncHosts([saved]);
  const connection = f.ctx.execHosts.capabilities(f.ctx.execHosts.handle(`app-ssh-${saved.id}`), { signal: signal() });
  connection.catch(() => {});
  await entered.promise;
  await f.manager.syncHosts([]);
  await assert.rejects(connection);
  assert.equal(remote.closeCount, 1);
  assert.deepEqual(f.ctx.execHosts.list(), []);
  const oldStatusCount = statuses.length;
  await f.manager.syncHosts([{ ...saved, name: '重新添加' }]);
  assert.deepEqual(f.ctx.execHosts.list(), [{ handle: `app-ssh-${saved.id}`, displayName: '重新添加' }]);
  assert.equal(statuses.length, oldStatusCount);
});

integration('renaming a saved host preserves its active channel and updates the label on registry replacement', async t => {
  const entered = deferred(), remote = controlledChannel();
  const f = await fixture(t, { open: async () => { entered.resolve(); return remote; }, status() {} });
  await f.manager.syncHosts([saved]);
  let settled = false;
  const connection = f.ctx.execHosts.capabilities(f.ctx.execHosts.handle(`app-ssh-${saved.id}`), { signal: signal() });
  connection.then(() => { settled = true; }, () => { settled = true; });
  await entered.promise;
  const renamed = { ...saved, name: '新的电脑名称' };
  await f.manager.syncHosts([renamed]);
  assert.equal(remote.closeCount, 0, 'a metadata-only rename must not close the active App channel');
  assert.equal(settled, false);
  // rc.1 has no metadata update operation. Preserve the registered label until
  // the provider is naturally mounted in a replacement public registry.
  assert.deepEqual(f.ctx.execHosts.list(), [{ handle: `app-ssh-${saved.id}`, displayName: saved.name }]);
  await f.registryFiber.dispose();
  await assert.rejects(connection);
  assert.equal(remote.closeCount, 1);
  const ready = deferred();
  f.ctx.on('exec-hosts/change', () => {
    if (f.ctx.get('execHosts')?.list().some(host => host.handle === `app-ssh-${saved.id}`)) ready.resolve();
  });
  await f.ctx.plugin(f.Registry, { connectTimeoutMs: 5000 });
  await ready.promise;
  assert.deepEqual(f.ctx.execHosts.list(), [{ handle: `app-ssh-${saved.id}`, displayName: renamed.name }]);
});

integration('disposal before queued setup prevents a late registration', async t => {
  const f = await fixture(t);
  const setup = f.manager.syncHosts([saved]);
  await f.manager.dispose(); await setup;
  assert.deepEqual(f.ctx.execHosts.list(), []);
  await assert.rejects(f.manager.syncHosts([saved]), error => error.code === 'EXEC_HOST_SSH_HOST_REMOVED');
});

integration('a replacement registry receives one current registration through public dependency injection', async t => {
  const f = await fixture(t);
  await f.manager.syncHosts([saved]);
  const oldRegistry = f.ctx.execHosts;
  await f.registryFiber.dispose();
  assert.deepEqual(oldRegistry.list(), []);
  const ready = deferred();
  f.ctx.on('exec-hosts/change', () => {
    if (f.ctx.get('execHosts')?.list().some(host => host.handle === `app-ssh-${saved.id}`)) ready.resolve();
  });
  await f.ctx.plugin(f.Registry, { connectTimeoutMs: 5000 });
  await ready.promise;
  assert.deepEqual(f.ctx.execHosts.list(), [{ handle: `app-ssh-${saved.id}`, displayName: saved.name }]);
  await f.manager.dispose();
  assert.deepEqual(oldRegistry.list(), []);
  assert.deepEqual(f.ctx.execHosts.list(), []);
});

integration('broker authentication errors retain their code and discard raw error messages', async t => {
  const statuses = [], marker = 'SYNTHETIC_PASSWORD_MUST_NOT_ESCAPE';
  const f = await fixture(t, { open: async () => {
    throw Object.assign(new Error(marker), { code: 'EXEC_HOST_SSH_AUTH_FAILED', cause: new Error(marker) });
  }, status: (...args) => statuses.push(args) });
  const runtime = await f.adapter();
  const handle = runtime.spawn(spec('synthetic-auth-failure'));
  await assert.rejects(handle.done, error => {
    assert.equal(error.code, 'EXEC_HOST_SSH_AUTH_FAILED');
    assert.ok(!error.message.includes(marker));
    assert.equal(error.cause, undefined);
    return true;
  });
  assert.equal(statuses.at(-1)[1], 'error');
  assert.equal(statuses.at(-1)[2].code, 'EXEC_HOST_SSH_AUTH_FAILED');
  assert.ok(!statuses.some(entry => entry[2]?.message.includes(marker)));
});

function completedChannel(stdout) {
  return { stdin: new Writable({ write(_bytes, _encoding, done) { done(); } }),
    stdout: Readable.from([Buffer.from(stdout)]), stderr: Readable.from([]),
    done: Promise.resolve({ exitCode: 0, signal: null }), close() {} };
}

integration('official option selects and browses the App host, then the published daemon executes in that directory', async t => {
  const commands = [], children = [];
  let target, daemonPath, metadata, digest;
  const broker = {
    status() {},
    async open(id, command) {
      assert.equal(id, saved.id); commands.push(command);
      if (command.startsWith('system=$(uname -s)')) return completedChannel('Linux\nx86_64\n');
      if (command.startsWith("'sh' '-c' ") && command.includes("'dsh-node-installer' 'cached' ")) {
        return completedChannel(process.execPath + '\n');
      }
      if (command.startsWith('command -v ')) {
        const request = JSON.parse(command.slice(command.lastIndexOf(" '{") + 2, -1));
        assert.equal(request.mode, 'probe');
        assert.equal(request.digest, digest);
        assert.deepEqual(request.protocol, metadata.protocol);
        return completedChannel(JSON.stringify({ status: 'existing', daemonPath, nodeVersion: process.versions.node,
          platform: process.platform, arch: process.arch, version: metadata.version,
          protocol: metadata.protocol, capabilities: metadata.capabilities, digest,
          ripgrep: { path: join(target, 'unavailable-rg'), digest: null, writable: false } }));
      }
      assert.ok(command.startsWith('exec '), 'only the official final launch reaches the local shell');
      assert.ok(command.includes('Execution daemon changed after bootstrap'));
      assert.ok(command.includes(digest));
      const child = spawn('/bin/sh', ['-c', command], { cwd: target, stdio: ['pipe', 'pipe', 'pipe'] });
      children.push(child);
      const done = new Promise((resolve, reject) => {
        child.once('error', reject);
        child.once('close', (exitCode, signal) => resolve({ exitCode, signal }));
      });
      done.catch(() => {});
      return { stdin: child.stdin, stdout: child.stdout, stderr: child.stderr, done,
        close() { child.stdin.destroy(); child.kill('SIGTERM'); } };
    },
  };
  const f = await fixture(t, broker);
  target = join(f.root, 'remote-working-directory');
  await mkdir(join(target, 'child'), { recursive: true });
  daemonPath = f.require.resolve('@deepseek-ai/dsh-exec-host/daemon.js');
  const source = await readFile(daemonPath, 'utf8');
  metadata = JSON.parse(source.slice('// dsh-exec-host-daemon '.length, source.indexOf('\n')));
  digest = createHash('sha256').update(source).digest('hex');
  const mount = async (name, config) => {
    const module = await f.load(name);
    const fiber = await f.ctx.plugin(module.default ?? module, config);
    assert.equal(fiber.state, 2, `${name} activated`);
  };
  for (const name of ['dsh-session-data-persisted', 'dsh-session-projection', 'dsh-system-prompt',
    'dsh-tools', 'dsh-tool-registry-native']) await mount(name);
  await mount('dsh-fs-local', { cwd: f.root });
  await mount('dsh-working-directory', { defaultDirectory: f.root });
  await mount('dsh-tool-exec-host');
  await mount('dsh-client-ui-exec-host');
  const [{ buildSessionHeader }, { Session }] = await Promise.all([f.load('dsh-session'), f.load('dsh-session-store')]);
  const data = await f.ctx.sessionData.create(buildSessionHeader(randomUUID(), { cwd: f.root }));
  const session = Session.fromData(data, { mode: 'create' });
  const stop = signal();
  assert.deepEqual((await f.ctx.execHostOption.state(session, stop)).hosts, []);
  await f.manager.syncHosts([saved]);
  const handle = `app-ssh-${saved.id}`;
  assert.deepEqual((await f.ctx.execHostOption.state(session, stop)).hosts, [{ handle, displayName: saved.name }]);
  const listing = await f.ctx.execHostOption.listDirectories(handle, target, stop);
  assert.equal(listing.path, target);
  assert.deepEqual(listing.directories.map(entry => entry.name), ['child']);
  await f.ctx.execHostOption.setSelection(session, handle, listing.path, stop);
  const selected = (await f.ctx.execHostOption.state(session, stop)).selection;
  assert.deepEqual(selected, { host: handle, cwd: target });
  assert.equal(session.seq, 1);
  const { z } = f.require('zod');
  const run = f.ctx.execHosts.define((args, env) => env.exec([args.node, '-e', 'process.stdout.write(process.cwd())'], { cwd: args.cwd }),
    { result: z.object({ exitCode: z.number().nullable(), stdout: z.string(), stderr: z.string() }) });
  const result = await run(f.ctx.execHosts.handle(selected.host), { node: process.execPath, cwd: selected.cwd }, { signal: stop });
  assert.equal(result.exitCode, 0);
  assert.equal(result.stdout, target);
  assert.equal(result.stderr, '');
  assert.equal(commands.length, 4);
  assert.equal(children.length, 1);
  await f.manager.syncHosts([]);
  assert.deepEqual((await f.ctx.execHostOption.state(session, stop)).hosts, []);
  assert.ok(children.every(child => child.exitCode !== null || child.signalCode !== null));
  await data.close();
});
