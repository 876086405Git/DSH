// Cancellation targets and the new-input fence at the bridge. No real agent process or network.
//   node --test runtime/tests/agent-host-cancel.test.mjs
import assert from 'node:assert/strict';
import { EventEmitter } from 'node:events';
import { mkdtempSync, rmSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { test } from 'node:test';
import { AgentHub } from '../agent-host/lib/agents/hub.js';
import { serve } from '../agent-host/lib/agents/routes.js';

const tick = () => new Promise(resolve => setImmediate(resolve));

async function fixture() {
  const root = mkdtempSync(join(tmpdir(), 'agent-cancel-'));
  const sessions = [];
  const backend = {
    id: 'codex', descriptor: { label: 'Fake' },
    async open() {
      const listeners = new Set();
      const session = {
        ref: { backendId: 'codex', sessionId: 's1' }, cwd: '/w', status: 'idle', capabilities: {},
        calls: [], submitted: [], reply: undefined,
        history: async () => [],
        subscribe(listener) { listeners.add(listener); return () => listeners.delete(listener); },
        emit(events) { for (const listener of listeners) listener(events, { replay: false }); },
        cancel(cause) { session.calls.push(cause); return session.reply?.promise ?? Promise.resolve({ outcome: 'confirmed', stillQueued: [] }); },
        async submit(input) { session.submitted.push(input); return { accepted: true }; },
        async dispose() { session.status = 'disposed'; },
      };
      sessions.push(session);
      return session;
    },
  };
  const hub = new AgentHub({ dataRoot: root, load: async () => ({ claudeBackend: { id: 'claude' }, codexBackend: backend, ACP_PRESETS: [] }) });
  let submitted = 0;
  let key = await hub.start({ backendId: 'codex', target: { kind: 'create', cwd: '/w' } });
  const snapshot = () => { const view = hub.attach(key, () => {}); view.detach(); return view; };
  const f = {
    hub, get key() { return key; }, get session() { return sessions.at(-1); }, snapshot,
    begin(turn = 1) {
      f.session.status = 'running';
      f.session.emit([{ type: 'turn.start', turn, origin: 'user', time: 1 }]);
      const view = snapshot();
      return { instanceId: view.instanceId, turnToken: view.activeTurn?.turnToken };
    },
    end(turn = 1) {
      f.session.status = 'idle';
      f.session.emit([{ type: 'turn.end', turn, reason: { kind: 'completed' }, time: 2 }]);
    },
    hold() { return f.session.reply = Promise.withResolvers(); },
    async replace() {
      await hub.close(key);
      key = await hub.start({ backendId: 'codex', target: { kind: 'resume', sessionId: 's1', cwd: '/w' } });
    },
    submit() { return hub.submit(key, { text: 'next', clientMessageId: `next-${++submitted}` }); },
    async cleanup() { await hub.dispose(); rmSync(root, { recursive: true, force: true }); },
  };
  return f;
}

test('active cancellation requires a target; idle cancellation records a skipped request', async () => {
  const f = await fixture();
  try {
    assert.equal((await f.hub.cancel(f.key)).outcome, 'skipped');
    assert.equal(f.session.calls.length, 0);
    const target = f.begin();
    assert.equal(typeof target.instanceId, 'string');
    assert.ok(Number.isSafeInteger(target.turnToken));
    assert.throws(() => f.hub.cancel(f.key), error => error.code === 'cancel-target-required');
    assert.equal(f.session.calls.length, 0);
    assert.deepEqual(f.snapshot().events.filter(event => event.type.startsWith('turn.cancel.')).map(event => event.type), ['turn.cancel.request', 'turn.cancel.receipt']);
  } finally { await f.cleanup(); }
});

test('reservation blocks submit synchronously and confirmed waits for the real target end', async () => {
  const f = await fixture();
  try {
    const target = f.begin(), reply = f.hold();
    const cancelled = f.hub.cancel(f.key, 'user', target);
    assert.equal((await f.submit()).dropped, true);
    assert.equal(f.session.submitted.length, 0);
    await tick();
    assert.deepEqual(f.session.calls, ['user']);
    reply.resolve({ outcome: 'confirmed', stillQueued: [] });
    const receipt = await cancelled;
    assert.deepEqual(receipt.target, target);
    assert.equal(receipt.outcome, 'confirmed');
    assert.equal((await f.submit()).dropped, true);
    assert.equal(f.snapshot().events.some(event => event.type === 'turn.end'), false);
    f.end();
    assert.equal((await f.submit()).accepted, true);
    assert.equal(f.session.submitted.length, 1);
  } finally { await f.cleanup(); }
});

test('a turn ending before the backend call produces skipped with zero cancel calls', async () => {
  const f = await fixture();
  try {
    const target = f.begin();
    const cancelled = f.hub.cancel(f.key, 'user', target);
    f.end();
    const receipt = await cancelled;
    assert.equal(receipt.outcome, 'skipped');
    assert.deepEqual(receipt.target, target);
    assert.equal(f.session.calls.length, 0);
    assert.deepEqual(f.snapshot().events.map(event => event.type), ['turn.start', 'turn.cancel.request', 'turn.end', 'turn.cancel.receipt']);
    assert.equal((await f.submit()).accepted, true);
  } finally { await f.cleanup(); }
});

test('reused adapter turn numbers and a replacement instance cannot reuse a cancel target', async () => {
  const f = await fixture();
  try {
    const first = f.begin(1);
    f.end(1);
    const second = f.begin(1);
    assert.notEqual(first.turnToken, second.turnToken);
    assert.equal((await f.hub.cancel(f.key, 'user', first)).outcome, 'skipped');
    assert.equal(f.session.calls.length, 0);
    await f.replace();
    const replacement = f.begin(1);
    assert.notEqual(first.instanceId, replacement.instanceId);
    const receipt = await f.hub.cancel(f.key, 'user', second);
    assert.equal(receipt.outcome, 'skipped');
    assert.deepEqual(receipt.target, second);
    assert.equal(f.session.calls.length, 0);
  } finally { await f.cleanup(); }
});

test('same-target concurrent cancellation shares one call and rejects a conflicting cause', async () => {
  const f = await fixture();
  try {
    const target = f.begin(), reply = f.hold();
    const first = f.hub.cancel(f.key, 'user', target);
    const second = f.hub.cancel(f.key, 'user', target);
    assert.equal(first, second);
    assert.throws(() => f.hub.cancel(f.key, 'interrupt', target), error => error.code === 'cancel-conflict');
    await tick();
    assert.equal(f.session.calls.length, 1);
    reply.resolve({ outcome: 'confirmed', stillQueued: [] });
    await first;
    assert.deepEqual(f.snapshot().events.filter(event => event.type.startsWith('turn.cancel.')).map(event => event.type), ['turn.cancel.request', 'turn.cancel.receipt']);
  } finally { await f.cleanup(); }
});

test('unknown, failed or thrown cancellation remains fenced even after a real end', async () => {
  for (const outcome of ['unknown', 'failed', 'throw']) {
    const f = await fixture();
    try {
      const target = f.begin(), reply = f.hold();
      const cancelled = f.hub.cancel(f.key, 'interrupt', target);
      await tick();
      if (outcome === 'throw') reply.reject(new Error('transport lost'));
      else reply.resolve({ outcome, stillQueued: ['queued-input'] });
      assert.equal((await cancelled).outcome, outcome === 'throw' ? 'unknown' : outcome);
      f.end();
      const refused = await f.submit();
      assert.equal(refused.accepted, false);
      assert.equal(refused.dropped, true);
      assert.equal(f.session.submitted.length, 0);
      assert.equal(f.snapshot().events.filter(event => event.type === 'turn.end').length, 1);
    } finally { await f.cleanup(); }
  }
});

test('late receipts retain their original target after an adapter starts another turn', async () => {
  const f = await fixture();
  try {
    const first = f.begin(1), reply = f.hold();
    const cancelled = f.hub.cancel(f.key, 'user', first);
    await tick();
    f.end(1);
    const second = f.begin(2);
    reply.resolve({ outcome: 'confirmed', stillQueued: ['internal-followup'] });
    assert.deepEqual((await cancelled).target, first);
    const view = f.snapshot();
    assert.equal(view.activeTurn.turnToken, second.turnToken);
    assert.deepEqual(view.events.find(event => event.type === 'turn.cancel.receipt').target, first);
    assert.equal((await f.hub.cancel(f.key, 'user', first)).outcome, 'skipped');
    assert.equal(f.session.calls.length, 1);
  } finally { await f.cleanup(); }
});

test('a receipt from a closed instance never appends to or removes its replacement', async () => {
  const f = await fixture();
  try {
    const target = f.begin(), reply = f.hold();
    const cancelled = f.hub.cancel(f.key, 'user', target);
    await tick();
    await f.replace();
    const current = f.begin();
    reply.resolve({ outcome: 'confirmed', stillQueued: [] });
    assert.deepEqual((await cancelled).target, target);
    assert.equal(f.snapshot().instanceId, current.instanceId);
    assert.equal(f.snapshot().events.some(event => event.type === 'turn.cancel.receipt'), false);
    assert.equal(f.session.calls.length, 0);
  } finally { await f.cleanup(); }
});

test('replacement before dispatch also skips the old cancellation without calling either instance', async () => {
  const f = await fixture();
  try {
    const target = f.begin(), old = f.session;
    const cancelled = f.hub.cancel(f.key, 'user', target);
    await f.replace();
    f.begin();
    assert.equal((await cancelled).outcome, 'skipped');
    assert.equal(old.calls.length, 0);
    assert.equal(f.session.calls.length, 0);
  } finally { await f.cleanup(); }
});

test('an overlapping reused adapter number cannot release the cancellation fence', async () => {
  const f = await fixture();
  try {
    const target = f.begin(1), reply = f.hold();
    const cancelled = f.hub.cancel(f.key, 'user', target);
    await tick();
    const next = f.begin(1);
    reply.resolve({ outcome: 'confirmed', stillQueued: [] });
    await cancelled;
    f.end(1);
    assert.equal(f.snapshot().activeTurn.turnToken, next.turnToken);
    assert.equal((await f.submit()).dropped, true);
    assert.throws(() => f.hub.cancel(f.key, 'user', next), error => error.code === 'cancel-pending');
    assert.equal(f.snapshot().events.filter(event => event.type === 'turn.end').length, 1, 'the real event is still recorded');
  } finally { await f.cleanup(); }
});

test('cancellation inherits ambiguity created before its target was reserved', async () => {
  const f = await fixture();
  try {
    f.begin(1);
    const target = f.begin(1), reply = f.hold();
    const cancelled = f.hub.cancel(f.key, 'user', target);
    await tick();
    f.end(1); // This may be the first start's end, not the cancelled target's.
    reply.resolve({ outcome: 'confirmed', stillQueued: [] });
    assert.deepEqual((await cancelled).target, target);
    assert.equal((await f.submit()).dropped, true);
    assert.equal(f.session.submitted.length, 0);
    assert.equal(f.snapshot().activeTurn.turnToken, target.turnToken);
    f.end(1); // Counting indistinguishable ends is not a target identity proof.
    assert.equal((await f.submit()).dropped, true);
    assert.equal(f.snapshot().events.filter(event => event.type === 'turn.end').length, 2);
  } finally { await f.cleanup(); }
});

test('overlapping-number ambiguity survives moving the active pointer to a different number', async () => {
  const f = await fixture();
  try {
    const target = f.begin(1), reply = f.hold();
    const cancelled = f.hub.cancel(f.key, 'user', target);
    await tick();
    f.begin(1);
    const current = f.begin(2);
    f.end(1); // Could belong to either of the two starts numbered 1.
    reply.resolve({ outcome: 'confirmed', stillQueued: [] });
    assert.deepEqual((await cancelled).target, target);
    assert.equal((await f.submit()).dropped, true);
    assert.equal(f.session.submitted.length, 0);
    assert.equal(f.snapshot().activeTurn.turnToken, current.turnToken);
    f.end(2);
    assert.equal(f.snapshot().activeTurn, null);
    assert.equal((await f.submit()).dropped, true);
    assert.equal(f.snapshot().events.filter(event => event.type === 'turn.end').length, 2);
  } finally { await f.cleanup(); }
});

test('an already-ended target does not hide the end of a later reused adapter number', async () => {
  const f = await fixture();
  try {
    const target = f.begin(1), reply = f.hold();
    const cancelled = f.hub.cancel(f.key, 'user', target);
    await tick();
    f.end(1);
    f.begin(1);
    f.end(1);
    assert.equal(f.snapshot().activeTurn, null);
    reply.resolve({ outcome: 'confirmed', stillQueued: [] });
    await cancelled;
    assert.equal((await f.submit()).accepted, true);
  } finally { await f.cleanup(); }
});

class Socket extends EventEmitter {
  sent = [];
  pending = new Map();
  send(text) {
    const message = JSON.parse(text);
    this.sent.push(message);
    if (typeof message.ok === 'boolean') { this.pending.get(message.id)?.(message); this.pending.delete(message.id); }
  }
  request(message) {
    return new Promise(resolve => { this.pending.set(message.id, resolve); this.emit('message', JSON.stringify(message)); });
  }
}

test('the channel validates targets and exposes the same active target in attachment and events', async () => {
  const f = await fixture();
  try {
    f.begin();
    const socket = new Socket();
    serve(socket, f.hub);
    const missing = await socket.request({ id: 1, op: 'cancel', key: f.key });
    assert.equal(missing.error.code, 'cancel-target-required');
    const malformed = await socket.request({ id: 2, op: 'cancel', key: f.key, target: { instanceId: 12, turnToken: 0 } });
    assert.equal(malformed.error.code, 'bad-request');
    assert.equal(f.session.calls.length, 0);
    const attached = await socket.request({ id: 3, op: 'attach', key: f.key });
    const target = { instanceId: attached.result.instanceId, turnToken: attached.result.activeTurn.turnToken };
    const cancelled = await socket.request({ id: 4, op: 'cancel', key: f.key, target });
    assert.equal(cancelled.ok, true);
    assert.deepEqual(cancelled.result.target, target);
    const event = socket.sent.find(message => message.events?.[0]?.type === 'turn.cancel.request');
    assert.equal(event.instanceId, target.instanceId);
    assert.equal(event.activeTurn.turnToken, target.turnToken);
    f.end();
    assert.equal(socket.sent.at(-1).activeTurn, null);
    assert.equal((await socket.request({ id: 5, op: 'cancel', key: f.key, target })).result.outcome, 'skipped');
    assert.equal(f.session.calls.length, 1);
    socket.emit('close');
  } finally { await f.cleanup(); }
});
