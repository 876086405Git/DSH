// The installed engine's screen/input helper over a controlled provider. These
// tests do not exercise a live Gateway, Relay allowlist, native PTY, or account.
import assert from 'node:assert/strict';
import { join } from 'node:path';
import { PassThrough } from 'node:stream';
import { test as nodeTest } from 'node:test';
import { loadTerminalEngine } from '../bridge/dsh-go-bridge/lib/terminals/engine.js';

const prefix = process.env.DSH_PREFIX;
const engine = prefix && await loadTerminalEngine(join(prefix, 'node_modules/@deepseek-ai/dsh/package.json'));
const test = (name, run) => nodeTest(name, { skip: !prefix && 'requires the installed 0.3 runtime at DSH_PREFIX' }, run);

const load = () => import('../bridge/dsh-go-bridge/lib/terminals/remote.js');
const tick = () => new Promise(resolve => setImmediate(resolve));
const gate = () => Promise.withResolvers();
const context = (kind = 'owner') => {
  const lifetime = new AbortController();
  return { lifetime, invocation: { peer: { principal: { kind }, signal: lifetime.signal } } };
};

async function fixture(t, { maxBufferedBytes = 4096 } = {}) {
  const { createHostTerminalRemote } = await load();
  const { BrowserTerminal } = engine;
  const output = new PassThrough(), done = gate(), entered = gate(), released = gate(), writes = [];
  const configuration = { maxInputBytes: 4096, maxBufferedBytes, maxCols: 200, maxRows: 80, scrollback: 50 };
  const info = { id: 'term-1', title: 'shell', shell: { path: '/shell', args: [], name: 'shell' },
    cwd: '/work', cols: 80, rows: 24, state: 'running', exitCode: null, origin: 'user', control: 'user' };
  let terminated = false, attaches = 0;
  const terminal = new BrowserTerminal({ pid: 41, output, done: done.promise,
    async write(data) { writes.push(['write', data]); entered.resolve(); await released.promise; },
    async resize(cols, rows) { writes.push(['resize', cols, rows]); },
    async terminate() { terminated = true; output.end(); done.resolve({ exitCode: 0, signal: null }); },
  }, info, configuration.scrollback, maxBufferedBytes);
  const manager = {
    configuration, list: () => [terminal.info],
    environment: async () => ({ cwd: info.cwd, ...configuration }),
    create: async request => { assert.equal(request.id, info.id); return terminal.info; },
    rename: (id, title) => { assert.equal(id, info.id); terminal.rename(title); },
    close: async id => { assert.equal(id, info.id); await terminal.close(); },
    attach: (id, input, signal) => { assert.equal(id, info.id); attaches++; return terminal.attach(input, configuration, signal); },
    async *retain(id, signal) {
      assert.equal(id, info.id);
      yield { type: 'retained' };
      await new Promise(resolve => { if (signal.aborted) resolve(); else signal.addEventListener('abort', resolve, { once: true }); });
    },
  };
  const ctx = context(), remote = createHostTerminalRemote(ctx, { getManager: () => manager, available: () => true });
  t.after(async () => { ctx.lifetime.abort(); released.resolve(); await terminal.close(); });
  return { ctx, remote, manager, terminal, writes, output, entered, released,
    get terminated() { return terminated; }, get attaches() { return attaches; } };
}

function observe(remote, id = 'view-1', signal) {
  const frames = [], waiting = [], first = gate();
  const stream = remote.follow('term-1', id, signal)[Symbol.asyncIterator]();
  const ended = (async () => {
    for await (const frame of stream) {
      frames.push(frame);
      if (frame.type === 'snapshot') first.resolve(frame);
      for (const waiter of waiting.splice(0)) {
        if (waiter.match(frame)) waiter.resolve(frame); else waiting.push(waiter);
      }
    }
  })();
  ended.catch(() => {});
  return { frames, stream, ended, first: first.promise,
    after(match) { return new Promise(resolve => waiting.push({ match, resolve })); } };
}

test('Host Remote uses the existing terminal argument shapes and checks authority before access', async t => {
  const { HOST_TERMINAL_REMOTE_METADATA, createHostTerminalRemote } = await load(), f = await fixture(t);
  const descriptors = new Map(HOST_TERMINAL_REMOTE_METADATA.invocations.map(value => [value.method, value]));
  const invoke = (method, args = {}) => f.remote[method](...descriptors.get(method).parameters.map(parameter => args[parameter.wire]));
  assert.equal(descriptors.get('follow').mode, 'stream');
  assert.equal(descriptors.get('retain').mode, 'stream');
  assert.deepEqual(await invoke('capabilities'), { hostTerminal: true });
  assert.equal((await invoke('environment')).cwd, '/work');
  assert.equal((await invoke('create', { request: { id: 'term-1', cols: 80, rows: 24 } })).id, 'term-1');
  await invoke('rename', { id: 'term-1', title: 'renamed' });
  assert.equal((await invoke('list'))[0].title, 'renamed');
  const hold = f.remote.retain('term-1')[Symbol.asyncIterator]();
  assert.deepEqual((await hold.next()).value, { type: 'retained' });
  await hold.return();
  let touched = 0;
  const denied = createHostTerminalRemote(context('guest'), { getManager() { touched++; }, available() { touched++; } });
  await assert.rejects(denied.create({ id: 'forged', cols: 80, rows: 24, principal: { kind: 'owner' } }), { code: 'owner-required' });
  assert.throws(() => denied.capabilities(), { code: 'owner-required' });
  assert.equal(touched, 0);
  const absent = createHostTerminalRemote(context(), { getManager() { throw new Error('must not allocate'); }, available: () => false });
  assert.deepEqual(absent.capabilities(), { hostTerminal: false });
  await invoke('close', { id: 'term-1' });
  assert.equal(f.terminated, true);
});

test('follow sends a snapshot and unary input settles only at ordered real helper acknowledgements', async t => {
  const f = await fixture(t), view = observe(f.remote);
  assert.equal((await view.first).info.controllerId, 'view-1');
  let settled = false;
  const write = f.remote.write('term-1', 'view-1', 'typed').then(() => { settled = true; });
  await f.entered.promise;
  const resize = f.remote.resize('term-1', 'view-1', 100, 30);
  await tick();
  assert.equal(settled, false);
  assert.deepEqual(f.writes, [['write', 'typed']]);
  f.released.resolve();
  await Promise.all([write, resize]);
  assert.deepEqual(f.writes, [['write', 'typed'], ['resize', 100, 30]]);
  assert.equal(view.frames.some(frame => frame.type === 'ack'), false);
  await f.remote.close('term-1');
  await view.ended;
});

test('a newer observer takes input, and disconnect during a write never replays it on reconnect', async t => {
  const f = await fixture(t), older = observe(f.remote, 'older');
  await older.first;
  const readOnly = older.after(frame => frame.type === 'state' && frame.writable === false);
  const lost = new AbortController(), current = observe(f.remote, 'current', lost.signal);
  await current.first; await readOnly;
  await assert.rejects(f.remote.write('term-1', 'older', 'refused'), {
    code: 'terminal/control-unavailable', details: { reason: 'read-only' },
  });
  const writing = f.remote.write('term-1', 'current', 'once');
  const rejected = assert.rejects(writing, { code: 'terminal/unavailable' });
  await f.entered.promise;
  lost.abort();
  await rejected;
  f.released.resolve();
  await current.ended;
  const next = observe(f.remote, 'next');
  await next.first;
  const oldOutput = older.after(frame => frame.type === 'output');
  const nextOutput = next.after(frame => frame.type === 'output');
  f.output.write('visible');
  assert.equal((await oldOutput).data, 'visible');
  assert.equal((await nextOutput).data, 'visible');
  assert.deepEqual(f.writes, [['write', 'once']]);
  // Carriers independently supply live owner authority; the public contract
  // does not require their Peer objects to be the same JavaScript instance.
  const otherCarrier = Object.create(f.remote); otherCarrier.ctx = context();
  await otherCarrier.write('term-1', 'next', 'cross-carrier');
  assert.deepEqual(f.writes, [['write', 'once'], ['write', 'cross-carrier']]);
  await f.remote.close('term-1');
  await Promise.all([older.ended, next.ended]);
});

test('pending encoded input stays bounded until ack and attachment return wakes an idle read', async t => {
  const f = await fixture(t, { maxBufferedBytes: 1024 }), view = observe(f.remote);
  await view.first;
  const first = f.remote.write('term-1', 'view-1', 'x'.repeat(700));
  const firstRejected = assert.rejects(first, { code: 'terminal/unavailable' });
  await f.entered.promise;
  await assert.rejects(f.remote.write('term-1', 'view-1', 'y'.repeat(700)), { code: 'bad-request' });
  await firstRejected;
  f.released.resolve(); await view.ended;
  const next = observe(f.remote, 'next');
  await next.first;
  await next.stream.return(); await next.ended;
  assert.deepEqual(f.writes, [['write', 'x'.repeat(700)]]);
  assert.equal(f.terminated, false);
});
