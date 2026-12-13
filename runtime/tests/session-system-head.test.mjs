// Real Session/SystemPrompt/JSONL boundaries. This prevents a new unreadable
// log; it does not migrate or enable continuation of headless old histories.
import test from 'node:test';
import assert from 'node:assert/strict';
import { join, resolve } from 'node:path';
import { pathToFileURL } from 'node:url';
import { mkdtemp, rm } from 'node:fs/promises';
import { tmpdir } from 'node:os';

assert.ok(process.env.DSH_PREFIX, 'DSH_PREFIX must name the complete runtime prefix');
const prefix = resolve(process.env.DSH_PREFIX);
const load = (name) => import(pathToFileURL(join(prefix, 'node_modules/@deepseek-ai', name, 'lib/index.js')));
const { Context } = await load('cordis');
const { buildSessionHeader, KNOWN_SESSION_EVENT_TYPES } = await load('dsh-session');
const store = await load('dsh-session-store');
const modules = await Promise.all([
  'dsh-session-data-persisted', 'dsh-session-projection', 'dsh-system-prompt',
].map(load));
const jsonl = await load('dsh-session-persistence-jsonl');
const { assertReleasedV4Relationships } = await load('dsh-session-format-v3-to-v4');
const headError = /system\/message requires a protected first surface head/;
const user = (id) => ({
  id, role: 'user', content: [{ type: 'text', text: id }],
  source: { kind: 'user', rpcId: `request-${id}` },
});

function history(withHead) {
  const events = [];
  const add = (type, data, metadata = {}) => events.push({
    type, seq: events.length, time: 1797033600000 + events.length, data, ...metadata,
  });
  add('turn/start', { turn: 1 });
  add('step/start', { turn: 1, step: 1 });
  if (withHead) add('system/message', {
    turn: 1, step: 1,
    message: { id: 'empty-head', role: 'system', content: [], source: { kind: 'system-prompt' } },
  }, { surfaceOp: 'append' });
  add('user/message', user('old-user'), { surfaceOp: 'append' });
  add('assistant/message', {
    turn: 1, step: 1,
    message: { id: 'old-assistant', role: 'assistant', content: [{ type: 'text', text: 'Stored answer.' }],
      source: { kind: 'model', provider: 'synthetic-history', model: 'stored-text-only' } },
    stream: [],
  }, { surfaceOp: 'append' });
  add('step/end', { turn: 1, step: 1 });
  add('turn/end', { turn: 1, reason: { kind: 'completed' } });
  return events;
}

async function fixture(t, { persisted = false, withHead = false } = {}) {
  const root = persisted ? await mkdtemp(join(tmpdir(), 'session-system-head-')) : undefined;
  const contexts = new Set();
  const cleanup = [];
  t.after(async () => {
    try {
      for (const close of cleanup.reverse()) await close();
      for (const ctx of contexts) await ctx.fiber.dispose();
    } finally { if (root) await rm(root, { recursive: true, force: true }); }
  });
  async function openContext() {
    const ctx = new Context();
    contexts.add(ctx);
    for (const module of [store, ...modules]) await ctx.plugin(module.default, {});
    if (root) await ctx.plugin(jsonl, { root, compression: 'none', listConcurrency: 1 });
    assert.equal(ctx.get('llm'), undefined);
    return ctx;
  }
  const header = buildSessionHeader('system-head-fixture', { cwd: root ?? tmpdir(), createdAt: 1797033600000 });
  const events = persisted ? history(withHead) : [];
  assertReleasedV4Relationships({ header, events, inheritedEventCount: 0 }, KNOWN_SESSION_EVENT_TYPES);
  let ctx = await openContext();
  let data = await ctx.sessionData.create(header, { seed: events });
  if (persisted) {
    await data.flush();
    await data.close();
    await ctx.fiber.dispose();
    contexts.delete(ctx);
    ctx = await openContext();
    const read = await ctx.sessionData.open(header.id, { mode: 'read' });
    assert.deepEqual(read.snapshotEvents(), events);
    await read.close();
    data = await ctx.sessionData.open(header.id, { mode: 'write' });
  }
  const session = ctx.sessions.prepare(data, { mode: persisted ? 'restore' : 'create' });
  await data.flush();
  const detach = ctx.sessions.enter(session);
  ctx.sessions.announce(session);
  let closed = false;
  const close = async () => {
    if (closed) return;
    closed = true;
    detach();
    await data.close();
    await ctx.fiber.dispose();
    contexts.delete(ctx);
  };
  cleanup.push(close);
  return { ctx, session, data, events, header, close, openContext };
}

async function updatesFor(ctx, session) {
  const assembly = await ctx.systemPrompt.assemble({ session });
  assert.ok(assembly.sections.some((section) => section.name === 'harness:identity' && section.text.length > 0));
  const updates = assembly.systemUpdates(false);
  assert.equal(updates.length, 1);
  return updates;
}

test('a headless history rejects the system write before log, data, and publication; cold read remains valid', async (t) => {
  const f = await fixture(t, { persisted: true });
  f.session.append('turn/start', { turn: 2 });
  f.session.append('step/start', { turn: 2, step: 1 });
  const [{ message, intent }] = await updatesFor(f.ctx, f.session);
  assert.equal(intent.surfaceOp, 'append');
  const beforeLog = f.session.snapshotEvents();
  const beforeData = f.data.snapshotEvents();
  const beforeSurface = [...f.session.surface.nodes];
  const emitted = [];
  f.ctx.on('session/event', (session, event) => { if (session === f.session) emitted.push(event); });
  assert.throws(() => f.session.append('system/message', { turn: 2, step: 1, message }, intent), headError);
  assert.deepEqual(f.session.snapshotEvents(), beforeLog);
  assert.deepEqual(f.data.snapshotEvents(), beforeData);
  assert.deepEqual(f.session.surface.nodes, beforeSurface);
  assert.deepEqual(emitted, []);
  assert.equal(await f.ctx.sessions.flush(f.session), true);
  await f.close();
  const cold = await f.openContext();
  const read = await cold.sessionData.open(f.header.id, { mode: 'read' });
  t.after(() => read.close());
  assert.deepEqual(read.snapshotEvents().slice(0, f.events.length), f.events);
  assert.equal(read.snapshotEvents().some((event) => event.type === 'system/message'), false);
});

test('an existing empty head keeps the real system prompt and remains readable after replacement', async (t) => {
  const f = await fixture(t, { persisted: true, withHead: true });
  f.session.append('turn/start', { turn: 2 });
  f.session.append('step/start', { turn: 2, step: 1 });
  const [{ message, intent }] = await updatesFor(f.ctx, f.session);
  assert.deepEqual(intent, { surfaceOp: { op: 'replace', startSeq: 2, endSeq: 2 }, sourceEventSeqs: [2] });
  f.session.append('system/message', { turn: 2, step: 1, message }, intent);
  f.session.append('user/message', user('new-user'), { surfaceOp: 'append' });
  f.session.append('step/end', { turn: 2, step: 1 });
  f.session.append('turn/end', { turn: 2, reason: { kind: 'completed' } });
  assert.ok(f.session.deriveMessages().some((item) => item.role === 'system' &&
    item.content.some((part) => part.type === 'text' && part.text.includes('DeepSeek Harness'))));
  const expected = f.session.snapshotEvents();
  assert.equal(await f.ctx.sessions.flush(f.session), true);
  await f.close();
  const cold = await f.openContext();
  const read = await cold.sessionData.open(f.header.id, { mode: 'read' });
  t.after(() => read.close());
  assert.deepEqual(read.snapshotEvents(), expected);
});

test('an empty surface batch containing user then system is rejected atomically', async (t) => {
  const f = await fixture(t);
  const [{ message, intent }] = await updatesFor(f.ctx, f.session);
  const batch = [
    ['turn/start', { turn: 1 }],
    ['step/start', { turn: 1, step: 1 }],
    ['user/message', user('batch-user'), { surfaceOp: 'append' }],
    ['system/message', { turn: 1, step: 1, message }, intent],
    ['step/end', { turn: 1, step: 1 }],
    ['turn/end', { turn: 1, reason: { kind: 'completed' } }],
  ];
  const emitted = [];
  f.ctx.on('session/event', (session, event) => { if (session === f.session) emitted.push(event); });
  assert.throws(() => f.session.append(batch), headError);
  assert.deepEqual(f.session.snapshotEvents(), []);
  assert.deepEqual(f.data.snapshotEvents(), []);
  assert.deepEqual(f.session.surface.nodes, []);
  assert.deepEqual(emitted, []);
});

test('a nonzero-offset surface window retains its existing system acceptance', async (t) => {
  const f = await fixture(t);
  const [{ message }] = await updatesFor(f.ctx, f.session);
  // The published Session.surface is the real SurfaceManager instance. Reuse
  // its documented (log, baseSeq, projections) constructor; do not copy its fold.
  const SurfaceManager = f.session.surface.constructor;
  const windowLog = [{ type: 'user/message', seq: 100, time: 1797033600000,
    data: user('window-user'), surfaceOp: 'append' }];
  const surface = new SurfaceManager(windowLog, 100, []);
  assert.deepEqual(surface.nodes, [100]);
  const update = { type: 'system/message', seq: 101, time: 1797033600001,
    data: { turn: 1, step: 1, message }, surfaceOp: 'append' };
  assert.doesNotThrow(() => surface.validateNext(update));
  windowLog.push(update);
  assert.deepEqual(surface.nodes, [100, 101]);
});
