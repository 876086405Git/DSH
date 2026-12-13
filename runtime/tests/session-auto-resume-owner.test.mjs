import assert from 'node:assert/strict';
import fs from 'node:fs/promises';
import { tmpdir } from 'node:os';
import { join, resolve } from 'node:path';
import test, { before, after } from 'node:test';
import { pathToFileURL } from 'node:url';

const prefixArg = process.env.DSH_TEST_PREFIX ?? process.env.DSH_PREFIX;
const options = { skip: !prefixArg && 'requires a prepared DSH_TEST_PREFIX or DSH_PREFIX', timeout: 20000 };
const markerType = 'plugin:dsh-go/session-owner';
let runtime;
before(async () => { if (prefixArg) runtime = await openRuntime(); });
after(async () => { await runtime?.close(); });

async function openRuntime() {
  const prefix = resolve(prefixArg), root = await fs.mkdtemp(join(tmpdir(), 'auto-resume-owner-'));
  const base = join(prefix, 'node_modules/@deepseek-ai');
  const load = name => import(pathToFileURL(join(base, name, 'lib/index.js')));
  const [{ boot }, { Session, appendPluginRecord }, { LlmAdapter, createUserMessage }, { default: AutoResume },
    { SessionAlreadyOwnedError }] = await Promise.all(['dsh-app-boot', 'dsh-session-store', 'dsh-llm',
    'dsh-session-auto-resume', 'dsh-session-persistence'].map(load));
  const selection = { provider: 'auto-owner-test', model: 'local' };
  class LocalAdapter extends LlmAdapter {
    requests = [];
    async resolveModel(provider, id) { return { provider, id, name: id }; }
    async *stream(request) {
      this.requests.push(request);
      yield { type: 'block-start', index: 0, blockType: 'text' };
      yield { type: 'text-delta', index: 0, text: 'done' };
      yield { type: 'block-end', index: 0, block: { type: 'text', text: 'done' } };
      yield { type: 'finish', reason: { kind: 'stop' } };
    }
  }
  const previous = { home: process.env.DSH_HOME, telemetry: process.env.DSH_TELEMETRY_DISABLED, fetch: globalThis.fetch };
  process.env.DSH_HOME = root; process.env.DSH_TELEMETRY_DISABLED = '1';
  globalThis.fetch = async () => { throw new Error('this fixture must not fetch'); };
  let ctx, active;
  async function close() {
    await active?.stop();
    await ctx?.fiber.dispose();
    await fs.rm(root, { recursive: true, force: true });
    if (previous.home === undefined) delete process.env.DSH_HOME; else process.env.DSH_HOME = previous.home;
    if (previous.telemetry === undefined) delete process.env.DSH_TELEMETRY_DISABLED; else process.env.DSH_TELEMETRY_DISABLED = previous.telemetry;
    globalThis.fetch = previous.fetch;
  }
  try {
    const cwd = join(root, 'documents'); await fs.mkdir(cwd);
    const entry = (id, name, config = {}) => ({ id, name: pathToFileURL(join(base, name, 'lib/index.js')).href, config });
    const main = join(root, 'main.json');
    await fs.writeFile(main, JSON.stringify([
      entry('data', 'dsh-session-data-persisted'), entry('sessions', 'dsh-session-store'), entry('projections', 'dsh-session-projection'),
      entry('agents', 'dsh-agent'), entry('prompt', 'dsh-system-prompt'), entry('llm', 'dsh-llm'),
      entry('tools', 'dsh-tools'), entry('native', 'dsh-tool-registry-native'), entry('loop', 'dsh-agent-loop'),
      entry('jsonl', 'dsh-session-persistence-jsonl', { root: join(root, 'sessions'), compression: 'none', listConcurrency: 1 }),
      entry('storage', 'dsh-storage'), entry('storage-json', 'dsh-storage-json', { root: join(root, 'storage') }),
      entry('domains', 'dsh-storage-domain', { backend: 'json' }),
      entry('typert', 'dsh-typert-registry'), entry('access', 'dsh-api-remote-access'),
      entry('gateway', 'dsh-api-gateway'), entry('remotes', 'dsh-api-remotes'),
      entry('defaults', 'dsh-agent-default-model', selection),
      entry('attachments', 'dsh-attachment-local', { dshHome: root }), entry('commands', 'dsh-commands'),
      entry('connection', 'dsh-client-connection'), entry('uploads', 'dsh-client-file-upload'),
      entry('query', 'dsh-session-query-sqlite', { path: ':memory:', openAt: 'never' }),
      entry('workspace', 'dsh-workspace'), entry('controller', 'dsh-api-session-controller'),
    ]));
    ctx = await boot('dsh', main, [], child => {
      child.provide('profileContext', { dir: root, installAnchor: join(base, 'dsh-session/package.json') });
    });
    const adapter = new LocalAdapter(); ctx.llm.registerAdapter([selection.provider], adapter);
    const start = async (t, policy = 'ask') => {
      assert.equal(active, undefined);
      const fiber = ctx.plugin(AutoResume, { policy, unsettledPolicy: policy, settleMs: 60000, concurrency: 1, selectionLimit: 10 });
      await fiber.await();
      const service = ctx.get('sessionAutoResume'); assert.ok(service);
      let closed = false;
      const current = { service, async stop() {
        if (closed) return; closed = true;
        try { await fiber.dispose(); } finally { if (active === current) active = undefined; }
      } };
      active = current; t?.after(() => current.stop());
      return current;
    };
    const seed = async (id, record, type = markerType) => {
      const data = await ctx.sessionData.create(id, { cwd });
      const session = Session.fromData(data, { mode: 'create' });
      if (record !== undefined) appendPluginRecord(session, type, record);
      session.append('turn/start', { turn: 1 });
      await data.flush(); await data.close();
      return { id, header: session.header, events: await session.readonlyView().readEvents() };
    };
    // Use the service's real opened Domain tables to make old running/report
    // fixtures. Their format is unchanged; no fake storage or recovery algorithm.
    const prime = async (ids, reports = []) => {
      const current = await start(undefined, 'off');
      try {
        await current.service.writes;
        const domain = current.service.domain;
        for (const [id] of domain.table('running').entries()) await domain.table('running').delete(id);
        for (const [id] of domain.table('runs').entries()) await domain.table('runs').delete(id);
        for (const id of ids) await domain.table('running').put(id, {});
        for (const [id, items] of reports) await domain.table('runs').put(id, { startedAt: 1, items });
        await domain.global.set({ settled: true });
      } finally { await current.stop(); }
    };
    const frame = async service => {
      const abort = new AbortController(), stream = service.watch(abort.signal)[Symbol.asyncIterator]();
      try { const result = await stream.next(); assert.equal(result.done, false); return result.value; }
      finally { abort.abort(); await stream.return(); }
    };
    const until = async (service, predicate) => {
      const abort = new AbortController(), timer = setTimeout(() => abort.abort(new Error('watch timeout')), 5000);
      try {
        for await (const value of service.watch(abort.signal)) if (predicate(value)) return value;
        assert.fail('watch ended before its expected state');
      } finally { clearTimeout(timer); abort.abort(); }
    };
    return { ctx, root, cwd, selection, Session, SessionAlreadyOwnedError, appendPluginRecord,
      createUserMessage, adapter, start, seed, prime, frame, until, close };
  } catch (error) { await close(); throw error; }
}

const owner = id => ({ kind: 'companion-fixed-task', sessionId: id });
const reportItem = sessionId => ({ sessionId, status: 'resumed' });

test('cold ownership is removed before candidates, mixed earlier reports and manual decisions are published', options, async t => {
  const f = runtime, fixed = 'cold-fixed', ordinary = 'cold-ordinary';
  await f.seed(fixed, owner(fixed)); await f.seed(ordinary);
  await f.prime([fixed, ordinary], [['mixed', [reportItem(fixed), reportItem(ordinary)]], ['fixed-only', [reportItem(fixed)]]]);
  const { service } = await f.start(t);
  const first = await f.frame(service);
  assert.deepEqual(first.items.map(item => item.sessionId), [ordinary]);
  assert.deepEqual(first.earlierRuns.map(run => [run.runId, run.items.map(item => item.sessionId)]), [['mixed', [ordinary]]]);
  const calls = f.adapter.requests.length;
  service.decide({ resume: [fixed], dismiss: [] });
  await service.writes;
  assert.equal(f.ctx.agents.get(fixed), undefined);
  assert.equal(f.adapter.requests.length, calls);
  assert.deepEqual((await f.frame(service)).items.map(item => item.sessionId), [ordinary]);
  assert.equal(service.domain.table('running').get(fixed), undefined);
  assert.equal(f.ctx.sessions.get(fixed), undefined, 'read-side filtering never attaches the cold Session');
});

test('unknown records and a real fork do not inherit another session identity as fixed-task ownership', options, async t => {
  const f = runtime, parent = 'fork-fixed-parent';
  const source = await f.seed(parent, owner(parent));
  const cold = await f.ctx.sessionData.open(parent, { mode: 'read' });
  const child = await cold.fork('fork-ordinary-child', { at: source.events.at(-1).seq });
  await child.flush(); await child.close();
  const ids = ['owner-wrong-id', 'owner-other-kind', 'owner-other-type', 'owner-opaque-payload', 'fork-ordinary-child'];
  await f.seed(ids[0], owner('different-id'));
  await f.seed(ids[1], { kind: 'another-owner', sessionId: ids[1] });
  await f.seed(ids[2], owner(ids[2]), 'plugin:other/session-owner');
  await f.seed(ids[3], 'opaque-but-valid-json');
  await f.prime([parent, ...ids]);
  const { service } = await f.start(t);
  assert.deepEqual((await f.frame(service)).items.map(item => item.sessionId), ids);
  const forkEvents = await (await f.ctx.sessionData.open(ids[4], { mode: 'read' })).readEvents();
  assert.ok(forkEvents.some(event => event.type === markerType && event.data.sessionId === parent));
});

test('a live fixed task flushes ownership before Agent publication and never creates an auto running marker', options, async t => {
  const f = runtime;
  await f.prime([]);
  const { service } = await f.start(t);
  const fixed = 'live-fixed', ordinary = 'live-ordinary';
  const gates = new Map([fixed, ordinary].map(id => [id, { entered: Promise.withResolvers(), release: Promise.withResolvers() }]));
  const unlisten = f.ctx.on('agent/request', async ({ agent }, next) => {
    const gate = gates.get(agent.id); if (!gate) return next();
    gate.entered.resolve(); await gate.release.promise; return next();
  });
  const handles = [];
  try {
    const fixedHandle = await f.ctx.agents.create({ sessionId: fixed, meta: { cwd: f.cwd }, agentOptions: f.selection, setup: async (scope, agent) => {
      f.appendPluginRecord(agent.session, markerType, owner(agent.id));
      assert.equal(await scope.sessions.flush(agent.session), true);
      assert.equal(f.ctx.agents.get(fixed), undefined);
      const persisted = await f.ctx.sessionData.open(fixed, { mode: 'read' });
      const events = await persisted.readEvents();
      assert.ok(events.some(event => event.type === markerType && event.data.sessionId === fixed));
      assert.equal(events.some(event => event.type === 'turn/start'), false);
    } });
    handles.push(fixedHandle);
    handles.push(await f.ctx.agents.create({ sessionId: ordinary, meta: { cwd: f.cwd }, agentOptions: f.selection }));
    for (const handle of handles) handle.agent.followup(f.createUserMessage({
      content: [{ type: 'text', text: 'ordinary read/write stays available' }], source: { kind: 'user' },
    }));
    await Promise.all(handles.map(handle => Promise.race([
      gates.get(handle.agent.id).entered.promise,
      handle.agent.whenIdle().then(() => { throw new Error(`Agent ${handle.agent.id} stopped before the real request gate`); }),
    ])));
    await service.writes;
    assert.equal(service.domain.table('running').get(fixed), undefined);
    assert.deepEqual(service.domain.table('running').get(ordinary), {});
    for (const handle of handles) assert.equal(handle.agent.status, 'running');
    for (const gate of gates.values()) gate.release.resolve();
    await Promise.all(handles.map(handle => handle.agent.whenIdle()));
    await service.writes;
    assert.equal(service.domain.table('running').get(fixed), undefined);
    assert.equal(service.domain.table('running').get(ordinary), undefined);
    assert.ok((await handles[0].agent.session.readonlyView().readEvents()).some(event => event.type === 'assistant/message'));
  } finally {
    for (const gate of gates.values()) gate.release.resolve();
    unlisten(); for (const handle of handles) await handle.dispose();
  }
});

test('a failed ownership read stays hidden and durable until a later successful startup rechecks it', options, async t => {
  const f = runtime, fixed = 'read-retry-fixed', ordinary = 'read-retry-ordinary', readable = 'read-retry-readable';
  await f.seed(fixed, owner(fixed)); await f.seed(ordinary); await f.seed(readable);
  await f.prime([fixed, ordinary, readable], [['read-retry-report', [reportItem(fixed), reportItem(ordinary)]]]);
  const open = f.ctx.sessionData.open.bind(f.ctx.sessionData);
  const fault = new Error('one read failed before a later read would succeed');
  const failed = new Set();
  t.mock.method(f.ctx.sessionData, 'open', async (id, options) => {
    if ((id === fixed || id === ordinary) && options.mode === 'read' && !failed.has(id)) {
      failed.add(id); throw fault;
    }
    return open(id, options);
  });
  const first = await f.start(t);
  const firstFrame = await f.frame(first.service);
  assert.deepEqual(firstFrame.items.map(item => item.sessionId), [readable]);
  assert.deepEqual(firstFrame.earlierRuns, []);
  assert.equal(failed.size, 2);
  assert.deepEqual(first.service.domain.table('running').get(fixed), {});
  assert.deepEqual(first.service.domain.table('running').get(ordinary), {});
  assert.equal(first.service.domain.table('runs').get('read-retry-report').items.length, 2);
  assert.equal(f.ctx.agents.get(fixed), undefined);
  await first.stop();
  const second = await f.start(t);
  const secondFrame = await f.frame(second.service);
  assert.deepEqual(secondFrame.items.map(item => item.sessionId).sort(), [ordinary, readable].sort());
  assert.deepEqual(secondFrame.earlierRuns.map(run => run.items.map(item => item.sessionId)), [[ordinary]]);
  await second.service.writes;
  assert.equal(second.service.domain.table('running').get(fixed), undefined);
});

test('a first cold read failure cannot admit a fixed task even when the next native read succeeds', options, async t => {
  const f = runtime, id = 'first-read-fixed';
  await f.seed(id, owner(id)); await f.prime([id]);
  const open = f.ctx.sessionData.open.bind(f.ctx.sessionData);
  let failures = 0;
  t.mock.method(f.ctx.sessionData, 'open', async (sessionId, options) => {
    if (sessionId === id && options.mode === 'read' && failures === 0) {
      failures++; throw new Error('one transient physical read failure');
    }
    return open(sessionId, options);
  });
  const { service } = await f.start(t);
  const view = await f.frame(service);
  assert.deepEqual(view.items, []);
  assert.equal(failures, 1);
  const readable = await f.ctx.sessionData.open(id, { mode: 'read' });
  assert.ok((await readable.readEvents()).some(event => event.type === markerType && event.data.sessionId === id));
  const initial = f.adapter.requests.length;
  service.decide({ resume: [id], dismiss: [] }); await service.writes;
  assert.equal(f.ctx.agents.get(id), undefined);
  assert.equal(f.adapter.requests.length, initial);
  assert.deepEqual(service.domain.table('running').get(id), {});
});

test('ordinary ask and decide still use one native Controller resume and one model request', options, async t => {
  const f = runtime, id = 'ordinary-decide';
  await f.seed(id); await f.prime([id]);
  const { service } = await f.start(t), initial = f.adapter.requests.length;
  assert.equal((await f.frame(service)).items[0].status, 'awaiting-decision');
  service.decide({ resume: [id], dismiss: [] });
  const view = await f.until(service, value => value.items.some(item => item.sessionId === id && item.status === 'resumed'));
  const agent = f.ctx.agents.get(id); assert.ok(agent); await agent.whenIdle();
  assert.equal(f.adapter.requests.length, initial + 1);
  assert.equal(view.items[0].sessionId, id);
  service.decide({ resume: [id], dismiss: [] }); await service.writes;
  assert.equal(f.adapter.requests.length, initial + 1);
});

test('a later native writer failure keeps its original error and does not replay a model request', options, async t => {
  const f = runtime, id = 'ordinary-writer-error';
  await f.seed(id); await f.prime([id]);
  const open = f.ctx.sessionData.open.bind(f.ctx.sessionData);
  const fault = new f.SessionAlreadyOwnedError(id);
  let writes = 0;
  t.mock.method(f.ctx.sessionData, 'open', async (sessionId, options) => {
    if (sessionId === id && options.mode === 'write') { writes++; throw fault; }
    return open(sessionId, options);
  });
  const initial = f.adapter.requests.length, { service } = await f.start(t, 'resume');
  const view = await f.until(service, value => value.items.some(item => item.sessionId === id && item.status === 'failed'));
  const item = view.items.find(item => item.sessionId === id);
  assert.equal(item.error, fault.message); assert.equal(item.errorCode, 'session/writer-held');
  assert.equal(writes, 1); assert.equal(f.adapter.requests.length, initial);
  await service.writes;
  assert.ok(service.domain.table('running').get(id));
});
