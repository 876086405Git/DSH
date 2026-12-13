import test from 'node:test';
import assert from 'node:assert/strict';
import { createServer } from 'node:http';
import { once } from 'node:events';
import { createCompanionRoutes } from '../bridge/dsh-go-bridge/lib/companion/routes.js';
import { createCompanionPromptContext, FULL_PRESET } from '../bridge/dsh-go-bridge/lib/companion/prompt-context.js';
import { modelRestorationEvents } from '../bridge/dsh-go-bridge/lib/companion/phone-ownership.js';

const ROOT = '/dsh-go/v1/companion';
const emptyBlock = JSON.stringify({ type: 'companion_memory', version: 3, scope: 'real', items: [] });

function makeSession(id, { events = [], isSeeded = false, parentSession = undefined, inheritedEventCount = 0 } = {}) {
  const log = [...events];
  return {
    id,
    header: { id, isSeeded, parentSession },
    inheritedEventCount,
    get seq() { return log.length; },
    eventAt: seq => log[seq],
    append(event) { log.push(event); },
    log,
  };
}

function makeOwnershipStore() {
  const persisted = new Map();
  const calls = [];
  return {
    supported: true,
    persisted,
    calls,
    flushes: 0,
    read(session) { return persisted.get(session.id); },
    bind(session, phone, options = {}) {
      calls.push({ sessionId: session.id, phone, options });
      if (!options.adopt) {
        for (let i = 0; i < session.seq; i++) {
          const type = session.eventAt(i)?.type;
          if (!['agent-preset/selected', 'model/selection'].includes(type)) {
            const error = new Error('stale');
            error.status = 409;
            error.code = 'memory-context-stale';
            throw error;
          }
        }
      }
      if (session.header.isSeeded !== false || session.header.parentSession !== undefined || session.inheritedEventCount !== 0) {
        const error = new Error('stale');
        error.status = 409;
        error.code = 'memory-context-stale';
        throw error;
      }
      persisted.set(session.id, { ...phone });
    },
    async flush() { this.flushes++; },
  };
}

async function httpFixture(t, { sessions, presets = {}, ownership } = {}) {
  const clock = Date.UTC(2026, 11, 7, 10);
  const agents = new Map();
  for (const [id, session] of Object.entries(sessions)) {
    agents.set(id, {
      id,
      session,
      ctx: { get: name => name === 'llm' ? { dshGoPhoneMemory: true } : undefined },
    });
  }
  const service = createCompanionPromptContext({ now: () => clock, instanceId: 'rebind-boot', phoneOwnership: ownership });
  const ctx = {
    get(name) {
      return {
        connection: {
          admit: req => req.headers.authorization === 'owner'
            ? { peer: { principal: { kind: 'owner' } } }
            : { rejection: 403 },
        },
        sessionController: {
          async resolveAgent(id) {
            const agent = agents.get(id);
            return agent ? { agent } : { error: { code: 'session/not-found' } };
          },
        },
        agentPresets: { presetForSession: session => presets[session.id] ?? FULL_PRESET },
        agents,
      }[name];
    },
  };
  const route = createCompanionRoutes({
    ctx,
    promptContext: service,
    send(res, status, body) {
      res.writeHead(status, { 'content-type': 'application/json' });
      res.end(JSON.stringify(body));
    },
  });
  const server = createServer((req, res) => { void route.handle(req, res, new URL(req.url, 'http://local').pathname); });
  server.listen(0, '127.0.0.1');
  await once(server, 'listening');
  t.after(async () => {
    server.closeAllConnections();
    await new Promise(resolve => server.close(resolve));
  });
  const base = `http://127.0.0.1:${server.address().port}${ROOT}`;
  return {
    agents,
    service,
    async request(endpoint, { method = 'POST', auth = 'owner', body, type = 'application/json', query = '' } = {}) {
      const res = await fetch(`${base}/${endpoint}${query}`, {
        method,
        headers: { authorization: auth, ...(body === undefined ? {} : { 'content-type': type }) },
        ...(body === undefined ? {} : { body: typeof body === 'string' ? body : JSON.stringify(body) }),
      });
      return { status: res.status, body: await res.json() };
    },
  };
}

test('rebindPhone adopts a dirty pre-1.7.0 session while ordinary bind/prepare still refuse it', async t => {
  const dirty = makeSession('legacy-room', {
    events: [
      { type: 'agent-preset/selected', data: { agentPreset: FULL_PRESET } },
      { type: 'user/message', time: Date.UTC(2026, 11, 6, 8), data: { source: { kind: 'user' } } },
      { type: 'assistant/message', time: Date.UTC(2026, 11, 6, 8, 1), data: { message: { id: 'a1' } } },
    ],
  });
  const ownership = makeOwnershipStore();
  const f = await httpFixture(t, { sessions: { 'legacy-room': dirty }, ownership });
  const phone = { archiveId: 'phone-a', controlRevision: 2, historyAfterSeq: 5 };

  // Ordinary bind and prepare still refuse a dirty unowned session.
  const ordinaryBind = await f.request('phone-memory/bind', { body: { sessionId: 'legacy-room', ...phone } });
  assert.equal(ordinaryBind.status, 409);
  assert.equal(ordinaryBind.body.error.code, 'companion/memory-context-stale');

  const ordinaryPrepare = await f.request('prompt-context', {
    body: { v: 1, sessionId: 'legacy-room', requestId: 'r1', instanceId: 'rebind-boot', events: [],
      phoneMemory: { ...phone, block: emptyBlock } },
  });
  assert.equal(ordinaryPrepare.status, 409);
  assert.equal(ordinaryPrepare.body.error.code, 'companion/memory-context-stale');

  // Explicit rebind adopts the dirty session, persists ownership, and allows prompt-context.
  const rebound = await f.request('phone-memory/rebind', { body: { sessionId: 'legacy-room', ...phone } });
  assert.deepEqual(rebound, { status: 200, body: { sessionId: 'legacy-room', ...phone } });
  assert.equal(ownership.calls.length, 1);
  assert.equal(ownership.calls[0].options.adopt, true);
  assert.equal(ownership.flushes, 1);

  // Repeat rebind with identical generation is idempotent and does not append again.
  const again = await f.request('phone-memory/rebind', { body: { sessionId: 'legacy-room', ...phone } });
  assert.deepEqual(again, { status: 200, body: { sessionId: 'legacy-room', ...phone } });
  assert.equal(ownership.calls.length, 1);

  const info = await f.request('prompt-context', { method: 'GET', query: '?sessionId=legacy-room' });
  assert.equal(info.status, 200);
  assert.equal(info.body.memoryMode, 'phone');

  const prepared = await f.request('prompt-context', {
    body: { v: 1, sessionId: 'legacy-room', requestId: 'r2', instanceId: 'rebind-boot', events: [],
      phoneMemory: { ...phone, block: emptyBlock } },
  });
  assert.equal(prepared.status, 200);
  assert.equal(prepared.body.memoryMode, 'phone');

  // Fresh prompt-context service (simulated engine restart) recovers ownership via phoneOwnership.read().
  const restarted = createCompanionPromptContext({ now: () => Date.UTC(2026, 11, 7, 11), instanceId: 'boot-2', phoneOwnership: ownership });
  const freshAgent = { id: 'legacy-room', session: dirty, ctx: f.agents.get('legacy-room').ctx };
  assert.equal(restarted.info(freshAgent).memoryMode, 'phone');
  const afterRestart = restarted.prepare(freshAgent, {
    v: 1, sessionId: 'legacy-room', requestId: 'r3', instanceId: 'boot-2', events: [],
    phoneMemory: { ...phone, block: emptyBlock },
  });
  assert.equal(afterRestart.memoryMode, 'phone');
});

test('rebindPhone rejects forks, seeded sessions, non-companion presets, non-owners, and backward revisions', async t => {
  const fork = makeSession('forked-room', {
    parentSession: 'legacy-room',
    inheritedEventCount: 3,
  });
  const seeded = makeSession('seeded-room', { isSeeded: true });
  const ordinary = makeSession('ordinary-chat', {
    events: [{ type: 'user/message', time: Date.UTC(2026, 11, 6, 8), data: { source: { kind: 'user' } } }],
  });
  const roomA = makeSession('room-a', {
    events: [{ type: 'user/message', time: Date.UTC(2026, 11, 6, 8), data: { source: { kind: 'user' } } }],
  });
  const roomB = makeSession('room-b', {
    events: [{ type: 'user/message', time: Date.UTC(2026, 11, 6, 9), data: { source: { kind: 'user' } } }],
  });
  const ownership = makeOwnershipStore();
  const f = await httpFixture(t, {
    sessions: { 'forked-room': fork, 'seeded-room': seeded, 'ordinary-chat': ordinary, 'room-a': roomA, 'room-b': roomB },
    presets: { 'ordinary-chat': 'standard' },
    ownership,
  });

  // Security & validation boundaries.
  assert.equal((await f.request('phone-memory/rebind', { auth: 'reader', body: { sessionId: 'room-a', archiveId: 'a', controlRevision: 1, historyAfterSeq: 0 } })).status, 403);
  assert.equal((await f.request('phone-memory/rebind', { method: 'GET', query: '?sessionId=room-a' })).status, 405);
  assert.equal((await f.request('phone-memory/rebind', { type: 'text/plain', body: '{}' })).status, 415);
  assert.equal((await f.request('phone-memory/rebind', { body: '{"sessionId":"room-a","sessionId":"room-a","archiveId":"a","controlRevision":1,"historyAfterSeq":0}' })).status, 400);

  const wrongPreset = await f.request('phone-memory/rebind', { body: { sessionId: 'ordinary-chat', archiveId: 'a', controlRevision: 1, historyAfterSeq: 0 } });
  assert.equal(wrongPreset.status, 409);
  assert.equal(wrongPreset.body.error.code, 'companion/wrong-session');

  for (const rejectedId of ['forked-room', 'seeded-room']) {
    const res = await f.request('phone-memory/rebind', { body: { sessionId: rejectedId, archiveId: 'a', controlRevision: 1, historyAfterSeq: 0 } });
    assert.equal(res.status, 409);
    assert.equal(res.body.error.code, 'companion/memory-context-stale');
  }

  // Rebind roomA at rev 2, then roomB advances archive to rev 3 -> roomA becomes stale,
  // cannot rebind backwards to rev 2, CAN explicitly rebind forward to rev 3 while roomB stays valid at rev 3.
  assert.equal((await f.request('phone-memory/rebind', { body: { sessionId: 'room-a', archiveId: 'arc', controlRevision: 2, historyAfterSeq: 4 } })).status, 200);
  assert.equal((await f.request('phone-memory/rebind', { body: { sessionId: 'room-b', archiveId: 'arc', controlRevision: 3, historyAfterSeq: 9 } })).status, 200);

  const stalePrepare = await f.request('prompt-context', {
    body: { v: 1, sessionId: 'room-a', requestId: 'stale-a', instanceId: 'rebind-boot', events: [],
      phoneMemory: { archiveId: 'arc', controlRevision: 2, historyAfterSeq: 4, block: emptyBlock } },
  });
  assert.equal(stalePrepare.status, 409);
  assert.equal(stalePrepare.body.error.code, 'companion/memory-context-stale');

  const backward = await f.request('phone-memory/rebind', { body: { sessionId: 'room-a', archiveId: 'arc', controlRevision: 2, historyAfterSeq: 4 } });
  assert.equal(backward.status, 409);
  assert.equal(backward.body.error.code, 'companion/memory-context-stale');

  const forward = await f.request('phone-memory/rebind', { body: { sessionId: 'room-a', archiveId: 'arc', controlRevision: 3, historyAfterSeq: 9 } });
  assert.equal(forward.status, 200);

  const revivedPrepare = await f.request('prompt-context', {
    body: { v: 1, sessionId: 'room-a', requestId: 'revived-a', instanceId: 'rebind-boot', events: [],
      phoneMemory: { archiveId: 'arc', controlRevision: 3, historyAfterSeq: 9, block: emptyBlock } },
  });
  assert.equal(revivedPrepare.status, 200);
});

test('ifUnowned adopts unowned legacy sessions idempotently but never reverses another phone transfer', async t => {
  const session = makeSession('shared-room', {
    events: [
      { type: 'user/message', time: Date.UTC(2026, 11, 6, 8), data: { source: { kind: 'user' } } },
    ],
  });
  const ownership = makeOwnershipStore();
  const f = await httpFixture(t, { sessions: { 'shared-room': session }, ownership });

  const phoneA = { sessionId: 'shared-room', archiveId: 'phone-a', controlRevision: 1, historyAfterSeq: 5 };
  const phoneB = { sessionId: 'shared-room', archiveId: 'phone-b', controlRevision: 1, historyAfterSeq: 2 };

  // /phone-memory/bind stays strict and rejects ifUnowned; invalid types on /rebind return 400.
  assert.equal((await f.request('phone-memory/bind', { body: { ...phoneA, ifUnowned: true } })).status, 400);
  assert.equal((await f.request('phone-memory/rebind', { body: { ...phoneA, ifUnowned: 'yes' } })).status, 400);

  // Automatic legacy adoption claims an unowned pre-1.7.0 session and stays idempotent on retry.
  const firstAdopt = await f.request('phone-memory/rebind', { body: { ...phoneA, ifUnowned: true } });
  assert.equal(firstAdopt.status, 200);
  const retryAdopt = await f.request('phone-memory/rebind', { body: { ...phoneA, ifUnowned: true } });
  assert.equal(retryAdopt.status, 200);
  assert.equal(ownership.calls.length, 1);
  assert.equal(ownership.calls[0].options.ifUnowned, true);

  // Phone B explicitly rebinds via user-confirmed picker (ifUnowned omitted).
  const transfer = await f.request('phone-memory/rebind', { body: phoneB });
  assert.equal(transfer.status, 200);
  assert.deepEqual(ownership.read(session), { archiveId: 'phone-b', controlRevision: 1, historyAfterSeq: 2 });

  // Phone A's automatic retry with ifUnowned: true must NOT reverse Phone B's transfer.
  const stealInRam = await f.request('phone-memory/rebind', { body: { ...phoneA, ifUnowned: true } });
  assert.equal(stealInRam.status, 409);
  assert.equal(stealInRam.body.error.code, 'companion/memory-context-stale');
  assert.deepEqual(ownership.read(session), { archiveId: 'phone-b', controlRevision: 1, historyAfterSeq: 2 });

  // Same guarantee across a bridge restart where ownership is restored from persisted v2 records.
  const restarted = createCompanionPromptContext({
    now: () => Date.UTC(2026, 11, 7, 13, 0),
    instanceId: 'boot-after-transfer',
    phoneOwnership: ownership,
  });
  const freshAgent = { id: 'shared-room', session, ctx: f.agents.get('shared-room').ctx };
  assert.throws(
    () => restarted.rebindPhone(freshAgent, { ...phoneA, ifUnowned: true }),
    error => error?.status === 409 && error?.code === 'companion/memory-context-stale',
  );
  // Phone B's own idempotent ifUnowned retry still succeeds after restart.
  assert.deepEqual(restarted.rebindPhone(freshAgent, { ...phoneB, ifUnowned: true }), phoneB);
});

test('ifOwned carries a phone its own room forward but never takes back another phone transfer', async t => {
  const session = makeSession('kept-room', {
    events: [
      { type: 'user/message', time: Date.UTC(2026, 11, 6, 8), data: { source: { kind: 'user' } } },
    ],
  });
  const ownership = makeOwnershipStore();
  const f = await httpFixture(t, { sessions: { 'kept-room': session }, ownership });
  const phoneA = { sessionId: 'kept-room', archiveId: 'phone-a', controlRevision: 2, historyAfterSeq: 5 };
  const phoneB = { sessionId: 'kept-room', archiveId: 'phone-b', controlRevision: 1, historyAfterSeq: 2 };

  assert.equal((await f.request('phone-memory/bind', { body: { ...phoneA, ifOwned: true } })).status, 400);
  assert.equal((await f.request('phone-memory/rebind', { body: { ...phoneA, ifOwned: 'yes' } })).status, 400);
  assert.equal((await f.request('phone-memory/rebind', { body: { ...phoneA, ifOwned: true, ifUnowned: true } })).status, 400);
  // An unowned room is not "her own": that is ifUnowned's legacy adoption.
  assert.equal((await f.request('phone-memory/rebind', { body: { ...phoneA, ifOwned: true } })).status, 409);
  assert.equal(ownership.read(session), undefined);

  assert.equal((await f.request('phone-memory/rebind', { body: phoneA })).status, 200);
  // Her diary moved the control revision on; the history cutoff did not.
  const forward = await f.request('phone-memory/rebind', { body: { ...phoneA, controlRevision: 6, ifOwned: true } });
  assert.equal(forward.status, 200);
  assert.deepEqual(ownership.read(session), { archiveId: 'phone-a', controlRevision: 6, historyAfterSeq: 5 });
  // A moved cutoff (a forget) is not carried this way.
  const forgot = await f.request('phone-memory/rebind', { body: { ...phoneA, controlRevision: 7, historyAfterSeq: 8, ifOwned: true } });
  assert.equal(forgot.status, 409);
  assert.equal(forgot.body.error.code, 'companion/memory-context-stale');
  assert.deepEqual(ownership.read(session), { archiveId: 'phone-a', controlRevision: 6, historyAfterSeq: 5 });

  // Phone B explicitly takes the room through the picker.
  assert.equal((await f.request('phone-memory/rebind', { body: phoneB })).status, 200);
  const takeBack = await f.request('phone-memory/rebind', { body: { ...phoneA, controlRevision: 9, ifOwned: true } });
  assert.equal(takeBack.status, 409);
  assert.equal(takeBack.body.error.code, 'companion/memory-context-stale');
  assert.deepEqual(ownership.read(session), { archiveId: 'phone-b', controlRevision: 1, historyAfterSeq: 2 });

  // The same after a bridge restart that restores B's persisted ownership.
  const restarted = createCompanionPromptContext({
    now: () => Date.UTC(2026, 11, 7, 13, 0),
    instanceId: 'boot-after-transfer',
    phoneOwnership: ownership,
  });
  const freshAgent = { id: 'kept-room', session, ctx: f.agents.get('kept-room').ctx };
  assert.throws(
    () => restarted.rebindPhone(freshAgent, { ...phoneA, controlRevision: 9, ifOwned: true }),
    error => error?.status === 409 && error?.code === 'companion/memory-context-stale',
  );
  assert.deepEqual(
    restarted.rebindPhone(freshAgent, { ...phoneB, controlRevision: 3, ifOwned: true }),
    { ...phoneB, controlRevision: 3 },
  );
});

test('rebindPhone requires persisted ownership support and rejects a revision superseded during flush', async t => {
  const session = makeSession('durable-room', {
    events: [
      { type: 'user/message', time: Date.UTC(2026, 11, 6, 8), data: { source: { kind: 'user' } } },
    ],
  });
  const unsupportedFixture = await httpFixture(t, {
    sessions: { 'durable-room': session },
    ownership: { supported: false, read: () => undefined, bind() {}, async flush() {} },
  });
  const unsupportedRes = await unsupportedFixture.request('phone-memory/rebind', {
    body: { sessionId: 'durable-room', archiveId: 'arc', controlRevision: 1, historyAfterSeq: 0 },
  });
  assert.equal(unsupportedRes.status, 409);
  assert.equal(unsupportedRes.body.error.code, 'companion/phone-memory-unsupported');

  // Overlapping rebind: rev 2 arrives while rev 1 is awaiting flush; rev 1 must NOT return 200.
  const ownership = makeOwnershipStore();
  let releaseFirstFlush;
  let firstFlushEntered;
  const firstFlushStarted = new Promise(resolve => { firstFlushEntered = resolve; });
  const baseFlush = ownership.flush.bind(ownership);
  let flushCount = 0;
  ownership.flush = async () => {
    flushCount++;
    if (flushCount === 1) {
      firstFlushEntered();
      await new Promise(resolve => { releaseFirstFlush = resolve; });
    }
    return baseFlush();
  };
  const f = await httpFixture(t, { sessions: { 'durable-room': session }, ownership });
  const firstReq = f.request('phone-memory/rebind', {
    body: { sessionId: 'durable-room', archiveId: 'arc', controlRevision: 1, historyAfterSeq: 1 },
  });
  await firstFlushStarted;
  const secondRes = await f.request('phone-memory/rebind', {
    body: { sessionId: 'durable-room', archiveId: 'arc', controlRevision: 2, historyAfterSeq: 2 },
  });
  assert.equal(secondRes.status, 200);
  assert.equal(secondRes.body.controlRevision, 2);
  releaseFirstFlush();
  const firstRes = await firstReq;
  assert.equal(firstRes.status, 409);
  assert.equal(firstRes.body.error.code, 'companion/memory-context-stale');
});

test('modelRestorationEvents still rejects v2 adopted ownership records', () => {
  const session = makeSession('adopted-clean', {
    events: [
      { type: 'agent-preset/selected', data: { agentPreset: FULL_PRESET } },
      {
        type: 'plugin:dsh-go/companion-phone-ownership',
        ignorable: true,
        data: { v: 2, sessionId: 'adopted-clean', archiveId: 'arc', controlRevision: 1, historyAfterSeq: 0 },
      },
    ],
  });
  assert.equal(modelRestorationEvents(session), undefined);
});
