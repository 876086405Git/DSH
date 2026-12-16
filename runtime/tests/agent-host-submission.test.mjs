// A clientMessageId is admitted at most once for the lifetime of a live session.
// Losing the reply never means that an input is safe to send again.
import assert from 'node:assert/strict';
import { EventEmitter } from 'node:events';
import { mkdtempSync, rmSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { test } from 'node:test';
import { AgentHub } from '../agent-host/lib/agents/hub.js';
import { serve } from '../agent-host/lib/agents/routes.js';

class Socket extends EventEmitter {
  sent = [];
  pending = new Map();
  send(text) {
    const message = JSON.parse(text);
    this.sent.push(message);
    this.pending.get(message.id)?.(message);
    this.pending.delete(message.id);
  }
  request(message) {
    const reply = new Promise(resolve => this.pending.set(message.id, resolve));
    this.emit('message', JSON.stringify(message));
    return reply;
  }
  close() { this.emit('close'); }
}

async function fixture(t, submit) {
  const root = mkdtempSync(join(tmpdir(), 'agent-submission-'));
  const listeners = new Set();
  const calls = [];
  const session = {
    ref: { backendId: 'codex', sessionId: 's1' },
    cwd: '/w', status: 'idle', capabilities: {}, history: async () => [],
    subscribe(listener) { listeners.add(listener); return () => listeners.delete(listener); },
    async submit(input, placement) { calls.push({ input, placement }); return submit ? submit(input, placement) : { accepted: true }; },
    emit(events) { for (const listener of listeners) listener(events); },
    async dispose() { session.status = 'disposed'; },
  };
  const hub = new AgentHub({ dataRoot: root, load: async () => ({
    claudeBackend: { id: 'claude' }, codexBackend: { id: 'codex', open: async () => session }, ACP_PRESETS: [],
  }) });
  t.after(async () => { await hub.dispose(); rmSync(root, { recursive: true, force: true }); });
  const key = await hub.start({ backendId: 'codex', target: { kind: 'create', cwd: '/w' } });
  const socket = () => { const peer = new Socket(); serve(peer, hub); return peer; };
  return { hub, key, calls, session, socket };
}

const input = { text: 'hello', clientMessageId: 'message-1' };

test('disconnect after submission preserves admission and the eventual receipt for reattach', async t => {
  const entered = Promise.withResolvers();
  const finish = Promise.withResolvers();
  const { hub, key, calls, socket } = await fixture(t, () => { entered.resolve(); return finish.promise; });
  const first = socket();
  await first.request({ id: 1, op: 'attach', key });
  first.emit('message', JSON.stringify({ id: 2, op: 'submit', key, input }));
  first.close();
  await entered.promise;
  const second = socket();
  const reattached = await second.request({ id: 3, op: 'attach', key });
  assert.equal(reattached.result.submissions?.[0]?.state, 'received');
  assert.equal(reattached.result.events.find(e => e.type === 'input.delivery')?.clientMessageId, input.clientMessageId);
  finish.resolve({ accepted: true });
  const receipt = await second.request({ id: 4, op: 'submit', key, input });
  assert.deepEqual(receipt.result, { accepted: true });
  assert.equal(calls.length, 1);
  const observed = await second.request({ id: 5, op: 'submission', key, clientMessageId: input.clientMessageId });
  assert.equal(observed.result.state, 'accepted');
  assert.equal(hub.liveSessions().length, 1);
});

test('concurrent clients observe one submission and retain its clientMessageId', async t => {
  const finish = Promise.withResolvers();
  const { key, calls, socket } = await fixture(t, () => finish.promise);
  const a = socket();
  const b = socket();
  await a.request({ id: 1, op: 'attach', key });
  await b.request({ id: 2, op: 'attach', key });
  const one = a.request({ id: 3, op: 'submit', key, input });
  const two = b.request({ id: 4, op: 'submit', key, input });
  finish.resolve({ accepted: true });
  assert.deepEqual((await one).result, (await two).result);
  assert.equal(calls.length, 1);
  for (const peer of [a, b]) {
    const receipts = peer.sent.filter(m => m.op === 'events').flatMap(m => m.events).filter(e => e.type === 'input.delivery');
    assert.deepEqual(receipts.map(e => [e.clientMessageId, e.state]), [['message-1', 'received'], ['message-1', 'accepted']]);
  }
});

test('a reused id cannot change text or placement', async t => {
  const { hub, key, calls } = await fixture(t);
  await hub.submit(key, input);
  await assert.rejects(hub.submit(key, { ...input, text: 'changed' }), { code: 'input-id-conflict' });
  await assert.rejects(hub.submit(key, input, 'followup'), { code: 'input-id-conflict' });
  assert.equal(calls.length, 1);
});

test('a backend failure is an unknown delivery and never invokes the backend again', async t => {
  const { hub, key, calls } = await fixture(t, () => { throw new Error('reply was lost'); });
  await assert.rejects(hub.submit(key, input), { code: 'submission-unknown' });
  await assert.rejects(hub.submit(key, input), { code: 'submission-unknown' });
  assert.equal(calls.length, 1);
  assert.equal(hub.attach(key, () => {}).submissions[0].state, 'unknown');
});

test('a refusal remains a refusal on duplicate input and read-only receipt lookup', async t => {
  const result = { accepted: false, reason: 'busy', dropped: true };
  const { hub, key, calls, socket } = await fixture(t, () => result);
  assert.deepEqual(await hub.submit(key, input), result);
  assert.deepEqual(await hub.submit(key, input), result);
  const peer = socket();
  const receipt = await peer.request({ id: 1, op: 'submission', key, clientMessageId: input.clientMessageId });
  assert.equal(receipt.result.state, 'refused');
  assert.deepEqual(receipt.result.result, result);
  assert.equal((await peer.request({ id: 2, op: 'submission', key, clientMessageId: 'never-arrived' })).result, null);
  assert.equal(calls.length, 1);
});

test('trimming the transcript does not forget admission or allow a duplicate execution', async t => {
  const { hub, key, calls, session } = await fixture(t);
  await hub.submit(key, input);
  session.emit(Array.from({ length: 20_001 }, (_, i) => ({ type: 'session.title', title: String(i), source: 'auto' })));
  const replay = hub.attach(key, () => {});
  assert.equal(replay.events.some(e => e.type === 'input.delivery'), false);
  assert.equal(replay.submissions[0].state, 'accepted');
  await hub.submit(key, input);
  assert.equal(calls.length, 1);
});
