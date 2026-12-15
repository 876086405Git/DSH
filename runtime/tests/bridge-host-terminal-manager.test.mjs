// The installed engine's terminal screen/retention helpers with controlled
// public providers. Paths are provider-owned strings; no PTY or Windows runs.
import assert from 'node:assert/strict';
import { join } from 'node:path';
import { test as nodeTest } from 'node:test';
import { loadTerminalEngine } from '../bridge/dsh-go-bridge/lib/terminals/engine.js';
import { createHostTerminalManager } from '../bridge/dsh-go-bridge/lib/terminals/host-manager.js';

const prefix = process.env.DSH_PREFIX;
const engine = prefix && await loadTerminalEngine(join(prefix, 'node_modules/@deepseek-ai/dsh/package.json'));
const test = (name, run) => nodeTest(name, { skip: !prefix && 'requires the installed 0.3 runtime at DSH_PREFIX' }, run);

class Queue {
  items = [];
  waiters = [];
  ended = false;
  push(value) {
    assert.equal(this.ended, false);
    const next = this.waiters.shift();
    if (next) next({ value, done: false }); else this.items.push(value);
  }
  end() {
    this.ended = true;
    for (const resolve of this.waiters.splice(0)) resolve({ done: true });
  }
  next() {
    if (this.items.length) return Promise.resolve({ value: this.items.shift(), done: false });
    if (this.ended) return Promise.resolve({ done: true });
    return new Promise(resolve => this.waiters.push(resolve));
  }
  return() { this.end(); return Promise.resolve({ done: true }); }
  [Symbol.asyncIterator]() { return this; }
}

const tick = () => new Promise(resolve => setImmediate(resolve));
async function until(check) {
  const end = performance.now() + 2000;
  while (!check()) {
    assert.ok(performance.now() < end, 'controlled lifecycle did not settle');
    await new Promise(resolve => setTimeout(resolve, 2));
  }
}

const policy = {
  shell: { path: 'controlled-shell', name: 'controlled shell', args: ['-i'] },
  shellCandidates: [], maxTerminals: 2, maxAgentTerminals: 1,
  maxCols: 120, maxRows: 60, scrollback: 100,
  maxInputBytes: 4096, maxBufferedBytes: 64 * 1024, disposeGraceMs: 50,
  unattendedTimeoutMs: 0, activityPollIntervalMs: 5, cleanupRetryMs: 10000,
};

function fixture(t, options = {}) {
  const handles = [], spawns = [], fsCalls = [], writes = [], resizes = [], errors = [];
  const config = { ...policy, ...options.config };
  const target = { targetKey: 'controlled-target' };
  const subprocess = {
    async terminalEnvironment() { return { platform: 'posix', defaultShell: 'controlled-shell' }; },
    async resolveExecutable(path) { return path; },
    async spawnTerminal(spec) {
      spawns.push(spec);
      const ended = Promise.withResolvers(), output = new Queue();
      const handle = {
        pid: 200 + handles.length, output, done: ended.promise, attempts: 0,
        failure: undefined, termination: undefined, autoFinish: true,
        async write(data) { writes.push(data); await options.write?.(data, handle); },
        async resize(cols, rows) { resizes.push({ cols, rows }); },
        async inspectActivity() { return { state: options.idle ? 'idle' : 'busy', revision: 1 }; },
        async terminate() {
          this.attempts++;
          if (this.failure) throw this.failure;
          await this.termination;
          if (this.autoFinish) this.finish();
        },
        finish() { output.end(); ended.resolve({ exitCode: 0, signal: null }); },
      };
      handles.push(handle);
      await options.allocate;
      return handle;
    },
  };
  const fs = {
    async resolve(path, opts) { fsCalls.push({ op: 'resolve', path, ...opts }); return target; },
    async stat(value) {
      assert.strictEqual(value, target); fsCalls.push({ op: 'stat' });
      return options.missing ? undefined : { type: 'directory' };
    },
    processPath(value) {
      assert.strictEqual(value, target); fsCalls.push({ op: 'processPath' });
      return options.processPath ?? '/controlled work';
    },
  };
  const manager = createHostTerminalManager({
    engine, subprocess, fs, workingDirectory: { defaultDirectory: '/default dir' },
    config: () => config, onError: error => errors.push(error), closedIds: options.closedIds,
  });
  const attachments = [];
  t.after(async () => {
    options.release?.();
    for (const item of attachments) { item.abort.abort(); await item.stream.return?.().catch(() => {}); }
    for (const handle of handles) { handle.failure = undefined; handle.termination = undefined; handle.autoFinish = true; handle.finish(); }
    await manager.dispose();
  });
  function create(request = {}, signal) {
    const pending = manager.create({ id: 'one', cols: 80, rows: 24, ...request }, signal);
    pending.catch(() => {});
    return pending;
  }
  function attach(id = 'one') {
    const input = new Queue(), abort = new AbortController();
    const stream = manager.attach(id, input, abort.signal)[Symbol.asyncIterator]();
    const item = { input, abort, stream }; attachments.push(item); return item;
  }
  return { manager, create, attach, handles, spawns, fsCalls, writes, resizes, errors, config };
}

const badRequest = error => error.code === 'bad-request' && error.isDSHRemoteError === true;
const limited = error => error.code === 'terminal/limit-reached' && error.details.limit === 1;

test('Host metadata and launch cwd retain the provider paths, including spaces and Windows syntax', async t => {
  const f = fixture(t, { processPath: 'C:\\Work Space\\项目' });
  await f.create({ cwd: '.\\child folder' });
  assert.equal(f.spawns[0].cwd, 'C:\\Work Space\\项目');
  assert.equal(f.fsCalls[0].path, '.\\child folder');
  assert.equal(f.fsCalls[0].cwd, '/default dir');
  assert.equal(Object.hasOwn(f.spawns[0], 'env'), false);
  assert.deepEqual(f.manager.environment(), {
    cwd: '/default dir', maxInputBytes: 4096, maxBufferedBytes: 65536,
    maxCols: 120, maxRows: 60, scrollback: 100,
  });
  f.manager.rename('one', '  local shell  ');
  assert.equal(f.manager.list()[0].title, 'local shell');
});

test('missing cwd is bad-request before spawn and does not poison a later create with the same id', async t => {
  const options = { missing: true, config: { maxTerminals: 1 } }, f = fixture(t, options);
  await assert.rejects(f.create({ cwd: '/not-present' }), badRequest);
  assert.equal(f.spawns.length, 0);
  options.missing = false;
  await f.create({ cwd: '/now-present' });
  assert.equal(f.spawns.length, 1);
});

test('multiline initial input is bad-request before filesystem work or PTY allocation', async t => {
  const f = fixture(t);
  await assert.rejects(f.create({ initialInput: 'one\ntwo' }), badRequest);
  assert.equal(f.fsCalls.length, 0); assert.equal(f.spawns.length, 0);
});

test('quiet creation returns; manual input works before output, and applied output triggers one ordered prefill across reattachment', async t => {
  const writing = Promise.withResolvers(), accept = Promise.withResolvers();
  let f, observedScreen;
  f = fixture(t, { release: () => accept.resolve(), async write(data) {
    if (data !== 'prefill 你好') return;
    const screen = f.attach();
    observedScreen = (await screen.stream.next()).value.screen;
    screen.abort.abort(); await screen.stream.return();
    writing.resolve(); await accept.promise;
  } });
  let created;
  const creation = f.create({ initialInput: 'prefill 你好' }).then(value => { created = value; });
  creation.catch(() => {});
  await until(() => created);
  await creation;
  const handle = f.handles[0], first = f.attach();
  assert.equal((await first.stream.next()).value.screen, '');
  first.input.push({ type: 'write', sequence: 1, data: '\t', typed: true });
  while ((await first.stream.next()).value.type !== 'ack') {}
  assert.deepEqual(f.writes, ['\t']);
  handle.output.push(Buffer.from([0xe2, 0x82]));
  await tick(); assert.deepEqual(f.writes, ['\t']);
  handle.output.push(Buffer.from([0xac, 0x3e, 0x20]));
  await writing.promise;
  assert.match(observedScreen, /€> /u);

  first.abort.abort(); await first.stream.return();
  const second = f.attach(); await second.stream.next();
  second.input.push({ type: 'write', sequence: 1, data: 'typed', typed: true });
  second.input.push({ type: 'resize', sequence: 2, cols: 90, rows: 30 });
  handle.output.push(Buffer.from('echo while prefill is pending'));
  let output = '';
  while (!output.includes('echo while prefill is pending')) {
    const frame = (await second.stream.next()).value;
    if (frame.type === 'output') output += frame.data;
  }
  assert.deepEqual(f.writes, ['\t', 'prefill 你好']);
  accept.resolve();
  const acks = [];
  while (acks.length < 2) {
    const frame = (await second.stream.next()).value;
    if (frame.type === 'ack') acks.push(frame.sequence);
  }
  assert.deepEqual(acks, [1, 2]);
  await f.create({ initialInput: 'must not be resent' });
  assert.deepEqual(f.writes, ['\t', 'prefill 你好', 'typed']);
  assert.deepEqual(f.resizes, [{ cols: 90, rows: 30 }]);
  assert.equal(f.spawns.length, 1);
});

test('failed initial write is reported once and does not replay on retry or block later manual input', async t => {
  const failure = new Error('controlled write failure');
  const f = fixture(t, { write(data) { if (data === 'once') throw failure; } });
  const creation = f.create({ initialInput: 'once' });
  await until(() => f.handles.length === 1);
  f.handles[0].output.push(Buffer.from('ready> '));
  await creation;
  await until(() => f.errors.length === 1);
  await f.create({ initialInput: 'never replay' });
  const view = f.attach(); await view.stream.next();
  view.input.push({ type: 'write', sequence: 1, data: 'manual', typed: true });
  while ((await view.stream.next()).value.type !== 'ack') {}
  assert.deepEqual(f.writes, ['once', 'manual']);
  assert.equal(f.errors[0].cause, failure);
  assert.equal(f.spawns.length, 1);
});

test('one Host pool counts pending and failed cleanup until successful close, then admits a previously refused id', async t => {
  const allocation = Promise.withResolvers();
  const termination = Promise.withResolvers();
  const f = fixture(t, {
    allocate: allocation.promise, config: { maxTerminals: 1 },
    release() { allocation.resolve(); termination.resolve(); },
  });
  const first = f.create();
  await until(() => f.spawns.length === 1);
  let refused = false;
  const refusal = assert.rejects(f.create({ id: 'two' }), limited).finally(() => { refused = true; });
  refusal.catch(() => {});
  await until(() => refused); await refusal;
  allocation.resolve(); await first;
  const handle = f.handles[0];
  handle.failure = new Error('controlled cleanup failure');
  await assert.rejects(f.manager.close('one'), /controlled cleanup failure/u);
  await assert.rejects(f.create({ id: 'two' }), limited);
  handle.failure = undefined;
  handle.termination = termination.promise;
  const closing = f.manager.close('one');
  await assert.rejects(f.create({ id: 'two' }), limited);
  termination.resolve(); await closing;
  await f.create({ id: 'two' });
  assert.equal(f.spawns.length, 2);
});

test('an active follow holds an idle terminal; detachment resumes the existing idle policy', async t => {
  // Polls stay coarser than Windows' ~16 ms timer so consecutive idle readings count.
  const f = fixture(t, { idle: true, config: { unattendedTimeoutMs: 60, activityPollIntervalMs: 25 } });
  await f.create();
  const view = f.attach();
  assert.equal((await view.stream.next()).value.type, 'snapshot');
  await new Promise(resolve => setTimeout(resolve, 150));
  assert.equal(f.handles[0].attempts, 0);
  view.abort.abort(); await view.stream.return();
  await until(() => f.manager.list().length === 0);
  assert.equal(f.handles[0].attempts, 1);
});

test('replacing providers within one bridge lifetime cannot recreate an id closed by the previous manager', async t => {
  const closedIds = new Set();
  const first = fixture(t, { closedIds });
  await first.create({ initialInput: 'once' });
  first.handles[0].output.push(Buffer.from('ready> '));
  await until(() => first.writes.length === 1);
  await first.manager.dispose();
  const replacement = fixture(t, { closedIds });
  await assert.rejects(replacement.create({ initialInput: 'once' }), error => error.code === 'terminal/unavailable');
  assert.equal(replacement.spawns.length, 0);
});
