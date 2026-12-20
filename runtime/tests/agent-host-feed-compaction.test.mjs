// Claude settles attempts with `assistant.message` (without `assistant.attempt.end`).
// Verify both hubs compact Claude's deltas on settled `assistant.message`, keep `host.state`
// resident across `MAX_LOG` feed trims so `activeTurn` survives for cancel, and ignore
// subagent `parentCallId` turn events when tracking main-thread `activeTurn`.
import assert from 'node:assert/strict';
import { EventEmitter } from 'node:events';
import { mkdtempSync, rmSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { test } from 'node:test';
import { AgentHub as HostHub } from '../agent-host/lib/agents/hub.js';
import { serve as serveHost } from '../agent-host/lib/agents/routes.js';
import { Node } from '../agent-host/lib/hive/node.js';
import { AgentHub as BridgeHub } from '../bridge/dsh-go-bridge/lib/agents/hub.js';
import { serve as serveBridge } from '../bridge/dsh-go-bridge/lib/agents/routes.js';

const settle = async () => { for (let i = 0; i < 12; i++) await new Promise(resolve => setImmediate(resolve)); };

async function fixture(t, Hub) {
  const root = mkdtempSync(join(tmpdir(), 'agent-compaction-'));
  let emit;
  const cancels = [];
  const session = {
    ref: { backendId: 'claude', sessionId: 's1' },
    cwd: root,
    status: 'idle',
    capabilities: {},
    history: async () => [{ type: 'session.ready', sessionId: 's1', cwd: root }],
    subscribe(listener) { emit = listener; return () => {}; },
    cancel(cause) { cancels.push(cause); return Promise.resolve({ outcome: 'confirmed', stillQueued: [] }); },
    dispose: async () => { session.status = 'disposed'; },
  };
  const hub = new Hub({
    dataRoot: root,
    load: async () => ({
      claudeBackend: { id: 'claude', descriptor: { label: 'Claude' }, detect: async () => ({ installed: true }), open: async () => session },
      codexBackend: { id: 'codex', descriptor: { label: 'Codex' }, detect: async () => ({ installed: false }) },
      ACP_PRESETS: [],
      createAcpBackend: spec => ({ id: `acp:${spec.key}`, descriptor: { label: spec.label }, detect: async () => ({ installed: false }) }),
    }),
  });
  t.after(async () => { await hub.dispose(); rmSync(root, { recursive: true, force: true }); });
  const key = await hub.start({ backendId: 'claude', target: { kind: 'create', cwd: root } });
  return { hub, key, session, cancels, emit: events => emit(events) };
}

function linkClient(hub, serve) {
  const socket = new EventEmitter(), replies = new Map(), node = new Node(`client-${Math.random()}`);
  const early = [];
  let link, id = 0;
  socket.close = () => {};
  socket.send = text => {
    const message = JSON.parse(text);
    if (Array.isArray(message)) link ? link.receive(message) : early.push(message);
    else if (message.id) replies.get(message.id)(message);
  };
  serve(socket, hub);
  const request = (op, fields = {}) => new Promise(resolve => {
    replies.set(++id, resolve);
    socket.emit('message', JSON.stringify({ id, op, ...fields }));
  });
  return {
    node,
    request,
    async link() {
      const { result } = await request('link', { node: node.id });
      link = node.link(result.node, frame => socket.emit('message', JSON.stringify(frame)));
      early.splice(0).forEach(link.receive);
      return result;
    },
    drop() { link?.down(); socket.emit('close'); },
  };
}

for (const [name, Hub, serve] of [['host', HostHub, serveHost], ['bridge', BridgeHub, serveBridge]]) {
  test(`${name}: canonical assistant.message compacts prior Claude deltas without assistant.attempt.end`, async t => {
    const f = await fixture(t, Hub);
    f.session.status = 'running';
    f.emit([
      { type: 'turn.start', turn: 1, origin: 'user', time: 1 },
      { type: 'assistant.attempt.start', attemptId: 'm1', turn: 1, step: 1, time: 2 },
      { type: 'assistant.delta', attemptId: 'm1', index: 0, time: 3, delta: { kind: 'reasoning', text: 'think 1' } },
      { type: 'assistant.delta', attemptId: 'm1', index: 0, time: 4, delta: { kind: 'reasoning', text: 'think 2' } },
      { type: 'assistant.message', seq: 1, attemptId: 'm1', turn: 1, step: 1, time: 5, canonical: true, blocks: [{ type: 'reasoning', text: 'think 1think 2' }] },
      // Subagent lane non-canonical message must not clear an active main attempt's deltas.
      { type: 'assistant.attempt.start', attemptId: 'm2', turn: 1, step: 2, time: 6 },
      { type: 'assistant.delta', attemptId: 'm2', index: 0, time: 7, delta: { kind: 'reasoning', text: 'live' } },
      { type: 'assistant.message', seq: 2, attemptId: 'm2', parentCallId: 'sub1', canonical: false, blocks: [{ type: 'text', text: 'lane' }] },
    ]);
    const attached = f.hub.attach(f.key, () => {});
    attached.detach();
    const m1Deltas = attached.events.filter(e => e.type === 'assistant.delta' && e.attemptId === 'm1');
    const m2Deltas = attached.events.filter(e => e.type === 'assistant.delta' && e.attemptId === 'm2');
    assert.equal(m1Deltas.length, 0, 'settled Claude attempt deltas must be compacted');
    assert.equal(m2Deltas.length, 1, 'still-streaming main attempt deltas must be retained');
    assert.ok(attached.events.some(e => e.type === 'turn.start'));
  });

  test(`${name}: host.state stays resident in feed across MAX_LOG trims so feed readers keep activeTurn for cancel`, async t => {
    const f = await fixture(t, Hub);
    f.session.status = 'running';
    f.emit([{ type: 'turn.start', turn: 1, origin: 'user', time: 1 }]);
    const feed = f.hub.node.feed(`s/${f.key}`);
    // Lower the feed cap on this instance to exercise real MAX_LOG trimming quickly.
    feed.maxEntries = 12;

    f.emit([{ type: 'assistant.attempt.start', attemptId: 'huge', turn: 1, step: 1, time: 2 }]);
    for (let i = 0; i < 30; i += 1) {
      f.emit([{ type: 'assistant.delta', attemptId: 'huge', index: 0, time: 3 + i, delta: { kind: 'reasoning', text: `r${i}` } }]);
    }

    const hostStates = [...feed.entries.values()].map(([, body]) => body).filter(e => e.type === 'host.state');
    assert.equal(hostStates.length, 1, 'host.state must remain resident after feed trims');
    assert.deepEqual(hostStates[0].activeTurn, { turn: 1, turnToken: 1 });

    // A linked client attaching after the trim still gets activeTurn from the feed and can cancel.
    const c = linkClient(f.hub, serve);
    t.after(() => c.drop());
    await c.link();
    const { result } = await c.request('attach', { key: f.key, feed: true });
    let seenState = null;
    c.node.subscribe(result.feed, {}, entries => {
      for (const [, body] of entries) if (body.type === 'host.state') seenState = body;
    });
    await settle();
    assert.ok(seenState, 'linked reader must observe host.state after trim');
    assert.deepEqual(seenState.activeTurn, { turn: 1, turnToken: 1 });

    const cancelled = await c.request('cancel', {
      key: f.key,
      target: { instanceId: seenState.instanceId, turnToken: seenState.activeTurn.turnToken },
    });
    assert.equal(cancelled.ok, true);
    assert.equal(cancelled.result.outcome, 'confirmed');
    assert.deepEqual(f.cancels, ['user']);
  });

  test(`${name}: subagent turn events with parentCallId do not clobber main-thread activeTurn`, async t => {
    const f = await fixture(t, Hub);
    f.session.status = 'running';
    f.emit([{ type: 'turn.start', turn: 1, origin: 'user', time: 1 }]);
    const before = f.hub.attach(f.key, () => {});
    before.detach();
    assert.deepEqual(before.activeTurn, { turn: 1, turnToken: 1 });

    f.emit([
      { type: 'turn.start', turn: 1, parentCallId: 'sub1', origin: 'system', time: 2 },
      { type: 'turn.end', turn: 1, parentCallId: 'sub1', reason: { kind: 'completed' }, time: 3 },
    ]);
    const after = f.hub.attach(f.key, () => {});
    after.detach();
    assert.deepEqual(after.activeTurn, { turn: 1, turnToken: 1 });
  });
}
