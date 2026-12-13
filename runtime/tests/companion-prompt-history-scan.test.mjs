// Real 0.3 Session/ArraySessionData and HTTP. Agent identity, preset, clock,
// memory query and detached Session commit delivery are controlled boundaries.
import test from 'node:test';
import assert from 'node:assert/strict';
import { createServer } from 'node:http';
import { once } from 'node:events';
import { readFile } from 'node:fs/promises';
import { resolve, join } from 'node:path';
import { pathToFileURL } from 'node:url';
import { createCompanionRoutes } from '../bridge/dsh-go-bridge/lib/companion/routes.js';
import { createCompanionPromptContext, FULL_PRESET } from '../bridge/dsh-go-bridge/lib/companion/prompt-context.js';

assert.ok(process.env.DSH_PREFIX, 'Set DSH_PREFIX to the official 0.3 runtime');
const base = join(resolve(process.env.DSH_PREFIX), 'node_modules/@deepseek-ai');
const load = name => import(pathToFileURL(join(base, name, 'lib/index.js')).href);
const [types, store, data, llm] = await Promise.all(['dsh-session', 'dsh-session-store', 'dsh-session-data', 'dsh-llm'].map(load));
for (const name of ['dsh-session', 'dsh-session-store', 'dsh-session-data', 'dsh-llm']) {
  assert.equal(JSON.parse(await readFile(join(base, name, 'package.json'), 'utf8')).version, '0.3.0-rc.1');
}
const hour = 3600000, originAt = Date.UTC(2026, 10, 8), path = '/dsh-go/v1/companion/prompt-context';
const integration = (name, run) => test(name, { concurrency: false, timeout: 10000 }, run);
let serial = 0;

async function fixture(t, tail = 0, { owner = true, invalidLatest = false } = {}) {
  const id = 'PROMPT_SCAN_' + ++serial;
  const state = { clock: originAt + 24 * hour, preset: FULL_PRESET, reads: 0 };
  const message = (rpcId, principal) => llm.createUserMessage({ source: { kind: 'user', rpcId,
    ...(principal === undefined ? {} : { principal }) }, content: [{ type: 'text', text: rpcId }] });
  const newSession = () => {
    const checked = types.checkSessionLog(id, types.buildSessionHeader(id, { createdAt: originAt }), [], undefined, 'snapshot');
    const session = store.Session.fromData(new data.ArraySessionData(checked, undefined), { mode: 'create' });
    assert(session instanceof store.Session);
    const read = session.eventAt.bind(session);
    session.eventAt = seq => { state.reads++; return read(seq); };
    return session;
  };
  const peer = session => ({ id, session, ctx: { get() {} } });
  let agent = peer(newSession());
  const context = createCompanionPromptContext({ instanceId: 'scan', now: () => state.clock,
    isCurrent: candidate => candidate === agent && state.preset === FULL_PRESET });
  const append = (rpcId, at, principal, deliver = true) => {
    const input = message(rpcId, principal), old = Date.now;
    let event;
    try { Date.now = () => at; event = agent.session.append('user/message', input, { surfaceOp: 'append' }); }
    finally { Date.now = old; }
    if (deliver) context.commit(agent.session, input, event.time);
    return event;
  };
  const plugin = count => {
    for (let i = 0; i < count; i++) store.appendPluginRecord(agent.session, 'plugin:dsh-go/prompt-scan-test', { i });
  };
  if (owner) append('initial-owner', originAt, undefined, false);
  if (invalidLatest) append('negative-owner', -1, undefined, false);
  plugin(tail);
  const ctx = { get(name) { return {
    connection: { admit: () => ({ peer: { principal: { kind: 'owner' } } }) },
    sessionController: { resolveAgent: async () => ({ agent }) },
    agentPresets: { presetForSession: () => state.preset }, agents: { get: () => agent },
  }[name]; } };
  const routes = createCompanionRoutes({ ctx, promptContext: context, recall: {}, store: {
    async getContext() { state.queryEntered?.resolve(); await state.queryGate; return { memories: [] }; },
  }, send(res, status, body) {
    res.writeHead(status, { 'content-type': 'application/json' }); res.end(JSON.stringify(body));
  } });
  const server = createServer((req, res) => { void routes.handle(req, res, path); });
  server.listen(0, '127.0.0.1'); await once(server, 'listening');
  t.after(async () => {
    state.releaseQuery?.resolve(); await routes.dispose(); context.clear();
    server.closeAllConnections(); await new Promise(resolve => server.close(resolve));
  });
  const url = `http://127.0.0.1:${server.address().port}${path}`;
  const request = async (requestId, extra = {}, expectedStatus = 200) => {
    state.reads = 0;
    const response = await fetch(url, { method: 'POST', headers: { 'content-type': 'application/json' },
      body: JSON.stringify({ v: 1, sessionId: id, requestId, instanceId: 'scan', events: [], ...extra }) });
    const body = await response.json(); assert.equal(response.status, expectedStatus, JSON.stringify(body));
    return { reads: state.reads, seq: agent.session.seq, body };
  };
  const gap = rpcId => {
    context.claim(agent, message(rpcId), 1);
    const rendered = context.render(agent);
    const value = rendered ? JSON.parse(rendered.slice('<companion_context>'.length, -'</companion_context>'.length)) : {};
    return value.idleSinceHumanMinutes ?? null;
  };
  return { state, context, append, plugin, request, gap,
    get agent() { return agent; }, replace() { const old = agent; agent = peer(newSession()); return old; } };
}

for (const tail of [0, 32, 1024]) integration('unchanged real history is scanned once: tail ' + tail, async t => {
  const f = await fixture(t, tail), samples = [];
  samples.push((await f.request('same')).reads);
  for (let i = 0; i < 4; i++) samples.push((await f.request('same')).reads);
  assert.equal(f.gap('same'), 1440);
  t.diagnostic(JSON.stringify({ tail, reads: samples, idleMinutes: 1440 }));
  assert.deepEqual(samples, [tail + 1, 0, 0, 0, 0]);
});

integration('guest, ordinary-mode commits and clock rollback preserve the last owner by sequence', async t => {
  const f = await fixture(t, 1024), samples = [], gaps = [];
  await f.request('cold');
  f.append('guest', originAt + 12 * hour, { kind: 'guest' });
  samples.push((await f.request('guest')).reads); gaps.push(f.gap('guest'));
  f.state.preset = 'ordinary'; f.append('ordinary-owner', originAt + 20 * hour);
  f.state.preset = FULL_PRESET;
  samples.push((await f.request('ordinary')).reads); gaps.push(f.gap('ordinary'));
  f.state.clock = originAt + 12 * hour; f.append('full-rollback', originAt + 10 * hour);
  samples.push((await f.request('full-rollback')).reads); gaps.push(f.gap('full-rollback'));
  f.state.preset = 'ordinary';
  f.append('ordinary-before-rollback', originAt + 20 * hour);
  f.append('ordinary-after-rollback', originAt + 5 * hour);
  f.state.preset = FULL_PRESET;
  samples.push((await f.request('ordinary-rollback')).reads); gaps.push(f.gap('ordinary-rollback'));
  assert.deepEqual(gaps, [1440, 240, 120, 120]);
  t.diagnostic(JSON.stringify({ reads: samples, idleMinutes: gaps }));
  assert.deepEqual(samples, [1, 1, 1, 1]);
});

integration('owner history appended while the real HTTP query waits is included after the await', async t => {
  const f = await fixture(t, 32); await f.request('cold');
  f.state.queryEntered = Promise.withResolvers(); f.state.releaseQuery = Promise.withResolvers();
  f.state.queryGate = f.state.releaseQuery.promise;
  const pending = f.request('query', { query: 'synthetic memory query' });
  await f.state.queryEntered.promise;
  f.state.preset = 'ordinary'; f.append('during-query', originAt + 20 * hour);
  f.append('query-guest', originAt + 23 * hour, { kind: 'guest' }); f.plugin(32);
  f.state.preset = FULL_PRESET; f.state.releaseQuery.resolve();
  const result = await pending;
  assert.equal(f.gap('query'), 240);
  assert.equal(result.reads, 34);
  assert.equal((await f.request('query', { query: 'synthetic memory query' })).reads, 0);
});

integration('a replacement Agent and real Session with the same id start a fresh history cursor', async t => {
  const f = await fixture(t, 1024); await f.request('old');
  const old = f.replace(); f.append('replacement-owner', originAt + 22 * hour, undefined, false);
  f.plugin(3); assert(f.agent.session.seq < old.session.seq);
  const result = await f.request('replacement');
  assert.equal(f.gap('replacement'), 120); assert.equal(result.reads, 4);
  assert.equal((await f.request('replacement')).reads, 0);
});

integration('a late query cannot reopen a slot retired after its memory ticket was captured', async t => {
  const f = await fixture(t, 32); await f.request('cold');
  f.state.queryEntered = Promise.withResolvers(); f.state.releaseQuery = Promise.withResolvers();
  f.state.queryGate = f.state.releaseQuery.promise;
  const pending = f.request('retired-query', { query: 'synthetic memory query' }, 409);
  await f.state.queryEntered.promise; f.context.retire(f.agent); f.state.releaseQuery.resolve();
  assert.equal((await pending).body.error.code, 'companion/session-unavailable');
  // The fresh explicit request must open and scan its own slot. An old query
  // that had silently reopened it would make this read count zero.
  assert.equal((await f.request('fresh')).reads, 33);
});

integration('an initially ownerless log and a negative latest timestamp keep the existing baseline rules', async t => {
  const empty = await fixture(t, 32, { owner: false });
  const first = await empty.request('empty'); assert.equal(empty.gap('empty'), null);
  const repeated = await empty.request('empty');
  empty.state.preset = 'ordinary'; empty.append('first-owner', originAt + 20 * hour);
  empty.state.preset = FULL_PRESET; await empty.request('first-owner');
  assert.equal(empty.gap('first-owner'), 240);
  const invalid = await fixture(t, 3, { invalidLatest: true });
  const result = await invalid.request('negative');
  assert.equal(invalid.gap('negative'), 1440);
  const invalidRepeated = await invalid.request('negative');
  const reads = [first.reads, repeated.reads, result.reads, invalidRepeated.reads];
  t.diagnostic(JSON.stringify({ reads, initiallyOwnerless: null, firstOwnerMinutes: 240, negativeLatestMinutes: 1440 }));
  assert.deepEqual(reads, [32, 0, 5, 0]);
});
