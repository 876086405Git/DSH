// Actual 0.3 services and Agent factory; only the remote model is a deterministic adapter.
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
const { default: LlmRuntime, LlmAdapter, LlmError, createUserMessage } = await load('dsh-llm');
const plugins = await Promise.all([
  'dsh-session-store', 'dsh-session-data-persisted', 'dsh-session-projection',
  'dsh-system-prompt', 'dsh-tools', 'dsh-tool-registry-native', 'dsh-agent', 'dsh-agent-loop',
].map(load));
const jsonl = await load('dsh-session-persistence-jsonl');
const { buildForkSeed, interruptedTurnClosers, SessionSeq, SessionLogOffset } = await load('dsh-session');

class LocalAdapter extends LlmAdapter {
  requests = [];
  resolveModel(provider, model) { return Promise.resolve({ provider, id: model, name: model }); }
  async *stream(options) {
    this.requests.push(options);
    yield { type: 'block-start', index: 0, blockType: 'text' };
    yield { type: 'text-delta', index: 0, text: 'done' };
    yield { type: 'block-end', index: 0, block: { type: 'text', text: 'done' } };
    yield { type: 'finish', reason: { kind: 'stop' } };
  }
}
const message = (id) => createUserMessage({
  content: [{ type: 'text', text: id }], source: { kind: 'user', rpcId: `request-${id}` },
});
async function harness(t, { persisted = false } = {}) {
  const ctx = new Context();
  const root = persisted ? await mkdtemp(join(tmpdir(), 'input-recovery-jsonl-')) : undefined;
  t.after(async () => {
    try { await ctx.fiber.dispose(); }
    finally { if (root) await rm(root, { recursive: true, force: true }); }
  });
  await ctx.plugin(LlmRuntime);
  for (const plugin of plugins) await ctx.plugin(plugin.default ?? plugin, {});
  if (persisted) await ctx.plugin(jsonl, { root, compression: 'none', listConcurrency: 1 });
  const adapter = new LocalAdapter();
  ctx.llm.registerAdapter(['local-fixture'], adapter);
  const handle = await ctx.agents.create({
    sessionId: 'input-recovery', agentOptions: { provider: 'local-fixture', model: 'deterministic' },
  });
  t.after(() => handle.dispose());
  return { ctx, adapter, handle, root, agent: handle.agent };
}
const userIds = (agent) => agent.session.snapshotEvents()
  .filter((event) => event.type === 'user/message').map((event) => event.data.id);

test('request preparation failure retains the unadmitted message without a second wake', async (t) => {
  const { ctx, agent, adapter } = await harness(t);
  const stop = ctx.on('agent/request', () => { throw new LlmError('fixture route refused', 'AUTH'); });
  const input = message('route-failure');
  agent.followup(input);
  await agent.whenIdle();
  const events = agent.session.snapshotEvents();
  assert.equal(events.filter((e) => e.type === 'turn/start').length, 1);
  assert.equal(events.filter((e) => e.type === 'step/start').length, 1);
  assert.deepEqual(userIds(agent), []);
  assert.equal(adapter.requests.length, 0);
  assert.deepEqual(agent.inbox.nextTurn, [input]);
  stop();
  const afterFix = message('route-fixed');
  agent.followup(afterFix);
  await agent.whenIdle();
  assert.deepEqual(userIds(agent), [input.id, afterFix.id]);
  assert.equal(adapter.requests.length, 2);
  assert.deepEqual(agent.inbox.nextTurn, []);
});

test('pre-step failure returns a whole claimed batch once and resumes in order', async (t) => {
  const { ctx, agent, adapter } = await harness(t);
  const stop = ctx.on('agent/pre-step', () => { throw Error('fixture pre-step failure'); });
  const steering = message('steering');
  const queued = message('queued');
  agent.inject(steering);
  agent.followup(queued);
  await agent.whenIdle();
  assert.deepEqual(agent.inbox.nextTurn, [steering, queued]);
  assert.deepEqual(userIds(agent), []);
  assert.equal(adapter.requests.length, 0);
  assert.equal(agent.session.snapshotEvents().filter((e) => e.type === 'turn/start').length, 1);
  stop();
  const afterFix = message('pre-step-fixed');
  agent.followup(afterFix);
  await agent.whenIdle();
  assert.deepEqual(userIds(agent), [steering.id, queued.id, afterFix.id]);
  assert.equal(adapter.requests.length, 3);
});

test('intentional pre-step rejection consumes its message', async (t) => {
  const { ctx, agent, adapter } = await harness(t);
  ctx.on('agent/pre-step', () => ({ kind: 'reject' }));
  agent.followup(message('rejected'));
  await agent.whenIdle();
  assert.deepEqual(agent.inbox.nextTurn, []);
  assert.deepEqual(userIds(agent), []);
  assert.equal(adapter.requests.length, 0);
  assert.equal(agent.session.snapshotEvents().findLast((e) => e.type === 'turn/end').data.reason.kind, 'blocked');
});

test('completed input stays admitted once when another turn wakes', async (t) => {
  const { agent, adapter } = await harness(t);
  const first = message('completed');
  agent.followup(first);
  await agent.whenIdle();
  const second = message('new');
  agent.followup(second);
  await agent.whenIdle();
  assert.deepEqual(userIds(agent), [first.id, second.id]);
  assert.equal(adapter.requests.length, 2);
  assert.deepEqual(agent.inbox.nextTurn, []);
});

test('a filtered-out message is settled even when the plugin mutates its input array', async (t) => {
  const { ctx, agent } = await harness(t);
  const ignored = message('intentionally-filtered');
  const retained = message('retained');
  const stopFilter = ctx.on('agent/pre-step', (proposal) => {
    proposal.messages.splice(0, 1);
    return { kind: 'enter', messages: proposal.messages };
  });
  const stopFailure = ctx.on('agent/request', () => { throw Error('fixture preparation after filtering'); });
  agent.inject(ignored);
  agent.followup(retained);
  await agent.whenIdle();
  assert.deepEqual(agent.inbox.nextTurn, [retained]);
  stopFilter();
  stopFailure();
  const fresh = message('after-filter-fix');
  agent.followup(fresh);
  await agent.whenIdle();
  assert.deepEqual(userIds(agent), [retained.id, fresh.id]);
});

for (const keepInbox of [true, false]) test(`Stop during request preparation preserves keepInbox=${keepInbox}`, async (t) => {
  const { ctx, agent, adapter } = await harness(t);
  const entered = Promise.withResolvers();
  const release = Promise.withResolvers();
  t.after(() => release.resolve());
  const stop = ctx.on('agent/request', async (_request, next) => {
    entered.resolve();
    await release.promise;
    return next();
  });
  const input = message(`stop-${keepInbox}`);
  agent.followup(input);
  await entered.promise;
  agent.cancel({ kind: 'user' }, { keepInbox });
  release.resolve();
  await agent.whenIdle();
  assert.equal(adapter.requests.length, 0);
  assert.deepEqual(userIds(agent), []);
  assert.deepEqual(agent.inbox.nextTurn, keepInbox ? [input] : []);
  stop();
  const fresh = message(`after-stop-${keepInbox}`);
  agent.followup(fresh);
  await agent.whenIdle();
  assert.deepEqual(userIds(agent), [...(keepInbox ? [input.id] : []), fresh.id]);
});

test('partial message admission returns only the message whose commit failed', async (t) => {
  const { ctx, agent } = await harness(t);
  const first = message('admitted');
  const second = message('append-failed');
  const stop = ctx.on('internal/dispatch', (_mode, name, args) => {
    if (name !== 'session/event') return;
    const [session, event] = args;
    if (session === agent.session && event.type === 'user/message' && event.data.id === second.id) {
      throw Error('fixture second admission failed');
    }
  });
  agent.inject(first);
  agent.followup(second);
  await agent.whenIdle();
  assert.deepEqual(userIds(agent), [first.id]);
  assert.deepEqual(agent.inbox.nextTurn, [second]);
  stop();
  const fresh = message('after-admission-fix');
  agent.followup(fresh);
  await agent.whenIdle();
  assert.deepEqual(userIds(agent), [first.id, second.id, fresh.id]);
});

async function failedEvents(f) {
  const stop = f.ctx.on('agent/request', () => { throw Error('fixture route refused'); });
  const input = message('persisted-unadmitted');
  f.agent.followup(input);
  await f.agent.whenIdle();
  stop();
  const events = f.agent.session.snapshotEvents();
  const stepStart = events.findIndex((event) => event.type === 'step/start');
  assert.ok(stepStart >= 0);
  return { input, events, crashPrefix: events.slice(0, stepStart + 1) };
}
async function storeSeed(ctx, id, events) {
  const data = await ctx.sessionData.create(id, {}, { seed: events });
  try { await data.flush(); }
  finally { await data.close(); }
}
async function coldRead(root, id) {
  const other = new Context();
  try {
    await other.plugin(jsonl, { root, compression: 'none', listConcurrency: 1 });
    const reader = await other.sessionPersistence.open(id, 'read');
    try { return (await reader.read()).events; }
    finally { await reader.close(); }
  } finally { await other.fiber.dispose(); }
}
const agentOptions = { provider: 'local-fixture', model: 'deterministic' };

test('a crash after step/start restores and checkpoints unadmitted input before Agent publication', async (t) => {
  const f = await harness(t, { persisted: true });
  const { input, crashPrefix } = await failedEvents(f);
  const id = 'crashed-before-admission';
  await storeSeed(f.ctx, id, crashPrefix);
  let published = 0;
  f.ctx.on('agent/created', async ({ agent }) => {
    if (agent.id !== id) return;
    published++;
    assert.deepEqual(agent.inbox.nextTurn, [input]);
    assert.deepEqual(await coldRead(f.root, id), agent.session.snapshotEvents(), 'independent reader sees the recovery before publication');
  });
  const handle = await f.ctx.agents.resume({ resumeSessionId: id, agentOptions });
  assert.equal(published, 1);
  assert.deepEqual(handle.agent.inbox.nextTurn, [input]);
  assert.equal(handle.agent.status, 'idle');
  const inserted = handle.agent.session.snapshotEvents().filter((e) => e.type === 'agent/inbox/spliced' && e.data.inserted.some((m) => m.id === input.id));
  assert.equal(inserted.length, 2, 'original enqueue plus exactly one return');
  await handle.dispose();
});

for (const kind of ['error', 'abort']) test(`recovery checkpoint ${kind} rejects publication and permits a later resume`, async (t) => {
  const f = await harness(t, { persisted: true });
  const { input, crashPrefix } = await failedEvents(f);
  const id = `checkpoint-${kind}`;
  await storeSeed(f.ctx, id, crashPrefix);
  let published = 0;
  f.ctx.on('agent/created', ({ agent }) => { if (agent.id === id) published++; });
  const controller = new AbortController();
  const stop = f.ctx.on('session/flush', (session) => {
    if (session.id !== id) return;
    if (kind === 'abort') controller.abort(Error('fixture checkpoint canceled'));
    else throw Error('fixture checkpoint failed');
  });
  await assert.rejects(f.ctx.agents.resume({ resumeSessionId: id, agentOptions, signal: controller.signal }), /fixture checkpoint/);
  assert.equal(published, 0);
  assert.equal(f.ctx.agents.get(id), undefined);
  assert.equal(f.ctx.sessions.get(id), undefined);
  assert.equal(f.ctx.sessionPersistence.tracker.writers.has(id), false);
  stop();
  const handle = await f.ctx.agents.resume({ resumeSessionId: id, agentOptions });
  assert.deepEqual(handle.agent.inbox.nextTurn, [input]);
  assert.equal(published, 1);
  await handle.dispose();
});

for (const cold of [false, true]) test(`a refused input return survives the failed turn (${cold ? 'cold JSONL resume' : 'next live wake'})`, async (t) => {
  const f = await harness(t, { persisted: cold });
  const original = message(`return-failed-${cold}`);
  const errors = [];
  f.ctx.on('agent/error', ({ error }) => errors.push(error));
  const stopFault = f.ctx.on('agent/pre-step', () => { throw Error('fixture environment broken'); });
  const returnFailure = Error('fixture return append refused');
  let armed = false;
  const stopReturn = f.ctx.on('internal/dispatch', (_mode, name, args) => {
    if (name !== 'session/event' || !armed) return;
    const [session, event] = args;
    if (session === f.agent.session && event.type === 'agent/inbox/spliced' && event.data.inserted.some((m) => m.id === original.id)) {
      throw returnFailure;
    }
  });
  f.agent.followup(original);
  armed = true;
  await f.agent.whenIdle();
  assert.equal(f.agent.status, 'idle');
  assert.equal(f.adapter.requests.length, 0);
  assert.equal(f.agent.session.snapshotEvents().filter((e) => e.type === 'turn/start').length, 1);
  assert.equal(errors.length, 1);
  assert.ok(errors[0] instanceof AggregateError && errors[0].errors.includes(returnFailure));
  assert.deepEqual(f.agent.inbox.nextTurn, []);
  stopReturn();
  stopFault();
  let agent = f.agent;
  let resumed;
  if (cold) {
    await storeSeed(f.ctx, 'return-failed-cold', f.agent.session.snapshotEvents());
    resumed = await f.ctx.agents.resume({ resumeSessionId: 'return-failed-cold', agentOptions });
    agent = resumed.agent;
    assert.deepEqual(agent.inbox.nextTurn, [original]);
  }
  const fresh = message('after-storage-recovers');
  agent.followup(fresh);
  await agent.whenIdle();
  assert.deepEqual(userIds(agent), [original.id, fresh.id]);
  assert.equal(f.adapter.requests.length, 2);
  await resumed?.dispose();
});

test('a new followup after Stop keeps its wake while older unadmitted input is returned', async (t) => {
  const { ctx, agent, adapter } = await harness(t);
  const entered = Promise.withResolvers();
  const release = Promise.withResolvers();
  t.after(() => release.resolve());
  let first = true;
  ctx.on('agent/request', async (_request, next) => {
    if (first) {
      first = false;
      entered.resolve();
      await release.promise;
    }
    return next();
  });
  const original = message('before-stop');
  const fresh = message('after-stop');
  agent.followup(original);
  await entered.promise;
  agent.cancel({ kind: 'user' }, { keepInbox: true });
  agent.followup(fresh);
  release.resolve();
  await agent.whenIdle();
  assert.deepEqual(userIds(agent), [original.id, fresh.id]);
  assert.equal(adapter.requests.length, 2);
  const ends = agent.session.snapshotEvents().filter((e) => e.type === 'turn/end').map((e) => e.data.reason.kind);
  assert.deepEqual(ends, ['aborted', 'completed', 'completed']);
});

test('a fork clears inherited claims while preserving the inherited pending queue', async (t) => {
  const f = await harness(t);
  const stop = f.ctx.on('agent/request', () => { throw Error('fixture parent interrupted'); });
  const claimed = message('parent-owned-claim');
  const queued = message('parent-pending');
  f.agent.followup(claimed);
  f.agent.followup(queued);
  await f.agent.whenIdle();
  stop();
  const events = f.agent.session.snapshotEvents();
  const cut = events.findIndex((e) => e.type === 'step/start') + 1;
  assert.ok(cut > 0);
  const prefix = events.slice(0, cut);
  const repaired = [...prefix, ...interruptedTurnClosers(prefix)];
  const handle = await f.ctx.agents.create({
    sessionId: 'fork-with-unadmitted-parent',
    seed: buildForkSeed(repaired, SessionSeq(repaired.length - 1)),
    inheritedEventCount: SessionLogOffset(repaired.length), meta: { isSeeded: true }, agentOptions,
  });
  assert.deepEqual(handle.agent.inbox.nextTurn, [queued]);
  const fresh = message('child-owned');
  handle.agent.followup(fresh);
  await handle.agent.whenIdle();
  assert.deepEqual(userIds(handle.agent), [queued.id, fresh.id]);
  assert.ok(!userIds(handle.agent).includes(claimed.id));
  await handle.dispose();
});

test('legacy settledIds in a crash prefix do not resurrect an intentionally consumed input', async (t) => {
  const f = await harness(t, { persisted: true });
  const input = message('legacy-filtered');
  // The exact rc.1 input-recovery event vocabulary, before a process dies after the filter.
  f.agent.session.append('agent/inbox/spliced', { target: 'next-turn', start: 0, inserted: [input] });
  f.agent.session.append('turn/start', { turn: 1 });
  f.agent.session.append('agent/inbox/spliced', { target: 'next-turn', start: 0, removedCount: 1, inserted: [] });
  f.agent.session.append('agent/inbox/spliced', { target: 'next-step', start: 0, inserted: [], settledIds: [input.id] });
  const id = 'legacy-filtered-cold';
  await storeSeed(f.ctx, id, f.agent.session.snapshotEvents());
  const handle = await f.ctx.agents.resume({ resumeSessionId: id, agentOptions });
  assert.deepEqual(handle.agent.inbox.nextTurn, []);
  const fresh = message('after-legacy-resume');
  handle.agent.followup(fresh);
  await handle.agent.whenIdle();
  assert.deepEqual(userIds(handle.agent), [fresh.id]);
  await handle.dispose();
});
