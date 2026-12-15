// Node-only Remote handler and iterator behavior. The actual Cordis/Gateway
// boundary is tested separately in bridge-agent-remote-engine.test.mjs.
import assert from 'node:assert/strict';
import { homedir } from 'node:os';
import { join } from 'node:path';
import test from 'node:test';
import { createAgentRoutes, AGENTS_ROOT } from '../bridge/dsh-go-bridge/lib/agents/routes.js';
import { gate, hubSink, ownerContext, tick } from './agent-remote-fixture.mjs';

const load = () => import('../bridge/dsh-go-bridge/lib/agents/remote.js');
const opened = async remote => (await remote.call({ op: 'open', backend: 'codex', target: { kind: 'create', cwd: '/work' } })).result;
async function fixture() {
  const { createAgentRemote } = await load();
  const hub = hubSink(), ctx = ownerContext();
  return { hub, ctx, remote: createAgentRemote(ctx, { getHub: () => hub }) };
}

test('Remote call lists, opens without a lingering observer, and executes submit exactly once', async () => {
  const { hub, remote } = await fixture();
  assert.equal((await remote.call({ op: 'list' })).result.backends[0].id, 'codex');
  assert.equal((await remote.call({ op: 'sessions', backend: 'codex' })).result.sessions[0].id, 'saved');
  const view = await opened(remote);
  assert.equal(view.key, 'codex/s1');
  assert.deepEqual(view.events, [{ type: 'session.ready', sessionId: 's1' }]);
  assert.equal(hub.observers(view.key), 0);
  assert.deepEqual(await remote.call({ op: 'submit', key: view.key, input: { text: 'once', clientMessageId: 'input-1' } }),
    { ok: true, result: { accepted: true } });
  assert.equal(hub.starts.length, 1);
  assert.deepEqual(hub.submissions, [{ key: view.key, input: { text: 'once', clientMessageId: 'input-1' }, placement: 'turn' }]);
  assert.equal((await remote.call({ op: 'submit', key: view.key, input: { text: 'missing id' } })).error.code, 'bad-request');
  assert.equal((await remote.call({ op: 'not-an-operation' })).error.code, 'unknown-op');
  assert.equal(hub.submissions.length, 1);
});

test('Remote create and resume use the Host home folder rules', async () => {
  const { hub, remote } = await fixture();
  for (const target of [
    { kind: 'create' }, { kind: 'create', cwd: '~' }, { kind: 'create', cwd: '~/project' },
    { kind: 'resume', sessionId: 'saved' }, { kind: 'resume', sessionId: 'saved', cwd: '~/project' },
  ]) assert.equal((await remote.call({ op: 'open', backend: 'codex', target })).ok, true);
  assert.deepEqual(hub.starts.map(request => request.target), [
    { kind: 'create', cwd: homedir() }, { kind: 'create', cwd: homedir() }, { kind: 'create', cwd: join(homedir(), 'project') },
    { kind: 'resume', sessionId: 'saved' }, { kind: 'resume', sessionId: 'saved', cwd: join(homedir(), 'project') },
  ]);
});

test('Remote dispatch preserves upstream image inputs, explicit cancel targets and read-only recovery operations', async () => {
  const { hub, remote } = await fixture(), view = await opened(remote), seen = [];
  const handoff = { version: 1, scope: 'retained-session-log', goals: [] };
  hub.auth = async (key, action) => { seen.push(['auth', key, action]); return { status: 'ok' }; };
  hub.handoff = key => { seen.push(['handoff', key]); return handoff; };
  hub.submission = (key, id) => { seen.push(['submission', key, id]); return { accepted: true, state: 'pending' }; };
  hub.cancel = async (key, cause, target) => { seen.push(['cancel', key, cause, target]); return { kind: 'requested' }; };
  const images = [{ mediaType: 'image/png', name: 'provided.png',
    base64: 'iVBORw0KGgoAAAANSUhEUgAAAAIAAAADCAYAAAC56t6BAAAAFklEQVR4nGP8z8Dwn4GBgYGJAQrgDAAxOwIE7x6DkQAAAABJRU5ErkJggg==' }];
  await remote.call({ op: 'submit', key: view.key, input: { text: 'image', clientMessageId: 'image-1', images }, placement: 'followup' });
  assert.deepEqual(hub.submissions, [{ key: view.key, input: { text: 'image', clientMessageId: 'image-1', images }, placement: 'followup' }]);
  const target = { instanceId: 'process-1', turnToken: 7 };
  assert.deepEqual(await remote.call({ op: 'cancel', key: view.key, cause: 'interrupt', target }), { ok: true, result: { kind: 'requested' } });
  assert.deepEqual(await remote.call({ op: 'auth', key: view.key, action: 'status' }), { ok: true, result: { status: 'ok' } });
  assert.deepEqual(await remote.call({ op: 'handoff', key: view.key }), { ok: true, result: handoff });
  assert.deepEqual(await remote.call({ op: 'submission', key: view.key, clientMessageId: 'image-1' }),
    { ok: true, result: { accepted: true, state: 'pending' } });
  assert.deepEqual(seen, [
    ['cancel', view.key, 'interrupt', target], ['auth', view.key, 'status'], ['handoff', view.key], ['submission', view.key, 'image-1'],
  ]);
  assert.equal((await remote.call({ op: 'cancel', key: view.key, target: { instanceId: 'process-1', turnToken: 0 } })).error.code, 'bad-request');
  assert.equal((await remote.call({ op: 'auth', key: view.key, action: 'invented' })).error.code, 'bad-request');
  assert.equal((await remote.call({ op: 'submission', key: view.key })).error.code, 'bad-request');
  assert.equal(seen.length, 4);
});

test('Remote owner checks use invocation authority before lazy hub access, never wire principal', async () => {
  const { createAgentRemote } = await load();
  for (const ctx of [{}, ownerContext('guest'), ownerContext()]) {
    if (ctx.invocation?.peer.principal.kind === 'owner') ctx.lifetime.abort();
    let touched = 0;
    const remote = createAgentRemote(ctx, { getHub() { touched++; throw new Error('must not touch a hub'); } });
    const result = await remote.call({ op: 'open', principal: { kind: 'owner' }, target: { kind: 'create', cwd: '/work' } });
    assert.equal(result.ok, false);
    assert.equal(result.error.code, 'owner-required');
    assert.throws(() => remote.watch({ key: 'codex/s1', principal: { kind: 'owner' } }), { code: 'owner-required' });
    await assert.rejects(remote.image({ key: 'codex/s1', id: 'i', principal: { kind: 'owner' } }), { code: 'owner-required' });
    assert.equal(touched, 0);
  }
});

test('watch publishes its retained snapshot before later deltas and abort only detaches', async () => {
  const { hub, remote } = await fixture(), view = await opened(remote), release = gate(), abort = new AbortController();
  hub.beforeCapabilities = () => release.promise;
  const stream = remote.watch({ key: view.key }, abort.signal)[Symbol.asyncIterator]();
  const first = stream.next();
  hub.emit(view.key, [{ type: 'notice', text: 'during capabilities' }]);
  release.resolve();
  const snapshot = (await first).value;
  assert.equal(snapshot.op, 'attached');
  assert.deepEqual(snapshot.events.map(event => event.type), ['session.ready', 'notice']);
  hub.emit(view.key, [{ type: 'turn.start', turn: 1 }]);
  assert.deepEqual((await stream.next()).value, { op: 'events', key: view.key, events: [{ type: 'turn.start', turn: 1 }] });
  const pending = stream.next();
  abort.abort();
  assert.deepEqual(await pending, { value: undefined, done: true });
  assert.equal(hub.observers(view.key), 0);
  assert.equal(hub.starts.length, 1);
  assert.deepEqual(hub.closes, []);
  assert.equal(hub.disposed, 0);
});

test('aborting or returning during capabilities cannot create a late attachment', async () => {
  for (const finish of ['abort', 'return']) {
    const { hub, remote } = await fixture(), view = await opened(remote), release = gate(), abort = new AbortController();
    hub.beforeCapabilities = () => release.promise;
    const before = hub.attaches;
    const stream = remote.watch({ key: view.key }, abort.signal)[Symbol.asyncIterator]();
    const pending = stream.next();
    if (finish === 'abort') abort.abort(); else await stream.return();
    assert.deepEqual(await pending, { value: undefined, done: true });
    release.resolve(); await tick();
    assert.equal(hub.attaches, before);
    assert.equal(hub.observers(view.key), 0);
  }
});

test('watch is isolated by key and observer, and close is terminal exactly once', async () => {
  const { hub, remote } = await fixture(), a = await opened(remote), b = await opened(remote);
  const first = remote.watch({ key: a.key })[Symbol.asyncIterator]();
  const second = remote.watch({ key: a.key })[Symbol.asyncIterator]();
  const other = remote.watch({ key: b.key })[Symbol.asyncIterator]();
  await Promise.all([first.next(), second.next(), other.next()]);
  await first.return();
  hub.emit(a.key, [{ type: 'notice', text: 'only a' }]);
  assert.equal((await second.next()).value.key, a.key);
  assert.deepEqual(await first.next(), { value: undefined, done: true });
  hub.emit(b.key, [{ type: 'notice', text: 'only b' }]);
  assert.equal((await other.next()).value.events[0].text, 'only b');
  hub.end(a.key);
  assert.deepEqual((await second.next()).value, { op: 'closed', key: a.key, reason: 'ended' });
  assert.equal((await second.next()).done, true);
  assert.equal(hub.observers(b.key), 1);
  await other.return();
  assert.equal(hub.detaches, hub.attaches);
});

test('slow watch overflow fails only that observer and never closes its session', async () => {
  const { hub, remote } = await fixture(), view = await opened(remote);
  const stream = remote.watch({ key: view.key })[Symbol.asyncIterator]();
  await stream.next();
  hub.emit(view.key, [{ type: 'notice', text: 'x'.repeat(4 * 1024 * 1024) }]);
  await assert.rejects(stream.next(), { code: 'watch-overflow' });
  assert.equal(hub.observers(view.key), 0);
  assert.equal(hub.liveSessions().length, 1);
  assert.deepEqual(hub.closes, []);
});

test('an already aborted call is not dispatched; an abort after dispatch does not retry', async () => {
  const { hub, remote } = await fixture(), view = await opened(remote), abort = new AbortController();
  abort.abort();
  const rejected = await remote.call({ op: 'submit', key: view.key, input: { text: 'never', clientMessageId: 'input-1' } }, abort.signal);
  assert.equal(rejected.error.code, 'cancelled');
  assert.equal(hub.submissions.length, 0);
  const pendingAbort = new AbortController(), entered = gate(), release = gate();
  hub.submit = async () => { hub.submissions.push('once'); entered.resolve(); await release.promise; return { accepted: true }; };
  const pending = remote.call({ op: 'submit', key: view.key, input: { text: 'once', clientMessageId: 'input-2' } }, pendingAbort.signal);
  await entered.promise; pendingAbort.abort(); release.resolve(); await pending;
  assert.deepEqual(hub.submissions, ['once']);
});

test('disposing borrowed HTTP routes does not dispose the plugin lifetime hub', async () => {
  const hub = hubSink(), responses = [];
  const routes = createAgentRoutes({ send: (...args) => responses.push(args), getHub: () => hub });
  await routes.handle({ method: 'GET' }, {}, AGENTS_ROOT, new URL(`http://localhost${AGENTS_ROOT}`));
  assert.equal(responses[0][2].backends[0].id, 'codex');
  await routes.dispose();
  assert.equal(hub.disposed, 0);
});

test('Remote image reads only a registered session reference and returns exact bytes', async () => {
  const { hub, remote } = await fixture(), view = await opened(remote), abort = new AbortController();
  const requests = [], bytes = Uint8Array.of(1, 3, 5, 7);
  hub.image = (key, id) => {
    requests.push([key, id]);
    return { bytes: bytes.byteLength, async read(signal) { assert.equal(signal, abort.signal); return bytes; } };
  };
  assert.deepEqual(await remote.image({ key: view.key, id: 'registered-image', path: '/must-not-be-read' }, abort.signal),
    { base64: Buffer.from(bytes).toString('base64') });
  assert.deepEqual(requests, [[view.key, 'registered-image']]);
  assert.equal(hub.submissions.length, 0);
  assert.deepEqual(hub.closes, []);
});

test('Remote image enforces byte bounds before known reads and after unknown reads', async () => {
  const { hub, remote } = await fixture();
  let reads = 0;
  hub.image = () => ({ bytes: 25 * 1024 * 1024 + 1, async read() { reads++; return new Uint8Array(0); } });
  await assert.rejects(remote.image({ key: 'codex/live', id: 'known-large' }), { code: 'too-large' });
  assert.equal(reads, 0);
  hub.image = () => ({ async read() { reads++; return new Uint8Array(25 * 1024 * 1024 + 1); } });
  await assert.rejects(remote.image({ key: 'codex/live', id: 'unknown-large' }), { code: 'too-large' });
  assert.equal(reads, 1, 'unknown bytes cannot be bounded before invoking ImageRef.read');
});
