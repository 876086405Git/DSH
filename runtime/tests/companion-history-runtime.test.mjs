// Actual 0.3 SessionData, SessionStore, Session, AgentRegistry and subagent
// manager. There is no persistence backend or model. Child creation is stopped
// at a controlled AgentFactory; the manager's admission/read path runs intact.
import assert from 'node:assert/strict';
import { createHash, randomUUID } from 'node:crypto';
import fs from 'node:fs/promises';
import { join, resolve } from 'node:path';
import { tmpdir } from 'node:os';
import { pathToFileURL } from 'node:url';
import test from 'node:test';

const prefix = process.env.DSH_COMPANION_HISTORY_PREFIX;
const integration = (name, run) => test(name, {
  skip: !prefix && 'Set DSH_COMPANION_HISTORY_PREFIX to the verified 0.3 companion prefix',
  concurrency: false, timeout: 15000,
}, run);
const recordType = 'plugin:dsh-go/companion-recall';

async function fixture(t) {
  const base = join(resolve(prefix), 'node_modules', '@deepseek-ai');
  const pins = JSON.parse(await fs.readFile(new URL('../patches/pins.json', import.meta.url), 'utf8'));
  for (const name of ['dsh-llm', 'dsh-session', 'dsh-session-store', 'dsh-session-data-persisted', 'dsh-subagent']) {
    const manifest = JSON.parse(await fs.readFile(join(base, name, 'package.json'), 'utf8'));
    assert.equal(manifest.version, '0.3.0-rc.1');
    const bytes = await fs.readFile(join(base, name, 'lib/index.js'));
    assert.equal(createHash('sha256').update(bytes).digest('hex'),
      pins.patches[`companion/${name}.diff`]['0.3.0-rc.1'][`node_modules/@deepseek-ai/${name}/lib/index.js`].after);
  }
  const load = name => import(pathToFileURL(join(base, name, 'lib/index.js')).href);
  const [cordis, llm, sessionTypes, store, data, projections, agents, subagent] = await Promise.all([
    load('cordis'), load('dsh-llm'), load('dsh-session'), load('dsh-session-store'),
    load('dsh-session-data-persisted'), load('dsh-session-projection'), load('dsh-agent'), load('dsh-subagent'),
  ]);
  const home = await fs.mkdtemp(join(tmpdir(), 'companion-history-'));
  const previousHome = process.env.DSH_HOME;
  process.env.DSH_HOME = home;
  const ctx = new cordis.Context();
  t.after(async () => {
    await ctx.fiber.dispose();
    if (previousHome === undefined) delete process.env.DSH_HOME;
    else process.env.DSH_HOME = previousHome;
    await fs.rm(home, { recursive: true, force: true });
  });
  ctx.provide('workingDirectory', {});
  for (const module of [data, store, projections, agents, llm, subagent]) await ctx.plugin(module.default);
  const sessions = ctx.get('sessions'), sessionData = ctx.get('sessionData');
  async function create(id = randomUUID(), options = {}) {
    const value = await sessionData.create(id, {}, options);
    return store.Session.fromData(value, { mode: 'create' });
  }
  const user = text => llm.createUserMessage({ source: { kind: 'user' }, content: [{ type: 'text', text }] });
  async function marker(id) {
    const dir = join(home, 'companion/recall-sessions');
    await fs.mkdir(dir, { recursive: true });
    await fs.writeFile(join(dir, `${createHash('sha256').update(id).digest('hex')}.json`), '{}');
  }
  return { ctx, llm, sessionTypes, store, sessions, sessionData, create, user, marker };
}

integration('0.3 Session records recall before observers and preserves historical message identity', async t => {
  const f = await fixture(t), session = await f.create();
  const detach = f.sessions.enter(session);
  t.after(detach);
  f.sessions.announce(session);
  session.append('user/message', f.user('history'), { surfaceOp: 'append' });
  assert.equal(session.dshGoRecallHistory, false);
  const before = session.deriveMessages();
  f.llm.dshGoRecall.guardLlm(f.ctx, { messages: before });
  const flags = [];
  f.ctx.on('session/event', (owner, event) => {
    if (owner === session && event.type === recordType) flags.push(owner.dshGoRecallHistory);
  });
  f.store.appendPluginRecord(session, recordType, { v: 1 });
  assert.deepEqual(flags, [true]);
  const after = session.deriveMessages();
  assert.equal(after.length, 1, 'plugin record is never model-visible');
  assert.equal(after[0], before[0]);
  assert.throws(() => f.ctx.get('llm').stream({ provider: 'irrelevant', model: 'irrelevant', messages: after }),
    { code: 'COMPANION_RECALL_AUXILIARY_BLOCKED' });
  assert.throws(() => { session.dshGoRecallHistory = false; }, TypeError);
});

integration('0.3 Session rejects invalid records without marking an ordinary session', async t => {
  const f = await fixture(t), session = await f.create();
  const seq = session.seq;
  assert.throws(() => f.store.appendPluginRecord(session, recordType, () => 'not JSON'), /non-JSON-serializable/);
  assert.equal(session.seq, seq);
  assert.equal(session.dshGoRecallHistory, false);
});

integration('0.3 Session replay quarantines restored recall history before Store publication', async t => {
  const f = await fixture(t), source = await f.create();
  f.store.appendPluginRecord(source, recordType, { v: 1 });
  const seed = await source.readEvents();
  const data = await f.sessionData.create(randomUUID(), {}, { seed });
  const restored = f.sessions.prepare(data, { mode: 'restore' });
  assert.equal(restored.dshGoRecallHistory, true);
  assert.throws(() => f.sessions.enter(restored), { code: 'COMPANION_RECALL_RETIRED' });
  assert.equal(f.sessions.get(restored.id), undefined);
  const ordinary = await f.create();
  const detach = f.sessions.enter(ordinary);
  f.sessions.announce(ordinary);
  assert.equal(f.sessions.get(ordinary.id), ordinary);
  detach();
});

integration('0.3 batch publication cannot miss a recall event type accepted by the append API', async t => {
  const f = await fixture(t), session = await f.create();
  const detach = f.sessions.enter(session); t.after(detach);
  f.sessions.announce(session);
  const flags = [];
  f.ctx.on('session/event', owner => { if (owner === session) flags.push(owner.dshGoRecallHistory); });
  // The public JS append overload accepts these log-only event payloads. The
  // history gate remains conservative even for a caller bypassing the dedicated
  // plugin-record constructor; this is not a persistence-format compatibility claim.
  session.append([[recordType, { v: 1 }], ['session/end-seed', {}]]);
  assert.equal(session.dshGoRecallHistory, true);
  assert.deepEqual(flags, [true, true]);
});

integration('0.3 pure fork seed refuses recall even beyond the chosen inherited prefix', async t => {
  const f = await fixture(t), session = await f.create();
  session.append('user/message', f.user('ordinary first'), { surfaceOp: 'append' });
  const ordinary = await session.readEvents();
  assert.equal(f.sessionTypes.buildForkSeed(ordinary, 0).length, 2);
  f.store.appendPluginRecord(session, recordType, { v: 1 });
  const events = await session.readEvents();
  assert.throws(() => f.sessionTypes.buildForkSeed(events, 0), { code: 'COMPANION_RECALL_HISTORY_PROTECTED' });
  await assert.rejects(session.readonlyView().fork(randomUUID(), { at: 0 }),
    { code: 'COMPANION_RECALL_HISTORY_PROTECTED' });
});

integration('0.3 persisted data fork checks marker-only quarantine before creating a child', async t => {
  const f = await fixture(t), session = await f.create();
  session.append('user/message', f.user('ordinary'), { surfaceOp: 'append' });
  const childId = randomUUID();
  const child = await session.readonlyView().fork(childId, { at: 0 });
  assert.equal(child.header.id, childId);
  assert.equal(session.dshGoRecallHistory, false);
  await f.marker(session.id);
  const writes = [];
  f.ctx.provide('sessionPersistence', { create(...args) { writes.push(args); throw new Error('unexpected child write'); } });
  await assert.rejects(session.readonlyView().fork(randomUUID(), { at: 0 }), { code: 'COMPANION_RECALL_RETIRED' });
  assert.equal(writes.length, 0);
});

async function childBoundary(f, session) {
  const calls = [], reached = Object.assign(new Error('controlled child factory reached'), { code: 'TEST_CHILD_FACTORY' });
  f.ctx.get('agents').setFactory({ createAgent(_owner, options) { calls.push(options); throw reached; } });
  const parent = { id: session.id, session, ctx: f.ctx };
  const manager = f.ctx.get('subagents').manager;
  assert(manager, 'the actual subagent service owns a manager');
  const run = () => manager.materializeTracked({ kind: 'local', root: parent, provider: 'fork',
    create: { parent, forkAsOf: session.seq, meta: {} }, childId: randomUUID(),
    composition: {}, agentOptions: {}, signal: new AbortController().signal, ancestors: [], path: 'child',
  }, () => {});
  return { calls, run };
}

integration('0.3 subagent manager guards an empty inherited fork before its child factory', async t => {
  const f = await fixture(t), session = await f.create(), b = await childBoundary(f, session);
  await assert.rejects(b.run(), { code: 'TEST_CHILD_FACTORY' });
  assert.equal(b.calls.length, 1);
  await f.marker(session.id);
  await assert.rejects(b.run(), { code: 'COMPANION_RECALL_RETIRED' });
  assert.equal(b.calls.length, 1, 'no second child factory call after marker-only quarantine');
});

integration('0.3 subagent manager rechecks recall after the real asynchronous history read', async t => {
  const f = await fixture(t), session = await f.create(), b = await childBoundary(f, session);
  const pending = b.run();
  f.store.appendPluginRecord(session, recordType, { v: 1 });
  await assert.rejects(pending, { code: 'COMPANION_RECALL_RETIRED' });
  assert.equal(b.calls.length, 0);
});
