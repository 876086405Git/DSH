// The attachment snapshot must precede events emitted while its reply is pending.
import assert from 'node:assert/strict';
import { EventEmitter } from 'node:events';
import { test } from 'node:test';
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

function fixture(afterAttach) {
  const socket = new Socket();
  const callbacks = [];
  const hub = {
    capabilities: async () => ({}),
    async prepareAttachment(key) {
      const capabilities = await hub.capabilities(key);
      return listener => ({ ...hub.attach(key, listener), capabilities });
    },
    attach(key, listener) {
      callbacks.push(listener);
      afterAttach?.(listener, socket);
      return { key, events: [{ type: 'session.ready', sessionId: 's1' }], detach() {} };
    },
  };
  serve(socket, hub);
  return { socket, callbacks };
}

const event = turn => ({ op: 'events', key: 'codex/s1', events: [{ type: 'turn.start', turn }] });

test('an attach reply precedes live events queued in the same microtask turn', async () => {
  const { socket } = fixture(listener => {
    queueMicrotask(() => listener(event(1)));
    queueMicrotask(() => listener(event(2)));
  });
  const reply = await socket.request({ id: 1, op: 'attach', key: 'codex/s1' });
  assert.equal(reply.ok, true);
  assert.deepEqual(socket.sent.map(m => m.op ?? 'reply'), ['ready', 'reply', 'events', 'events']);
  assert.deepEqual(socket.sent.filter(m => m.op === 'events').map(m => m.events[0].turn), [1, 2]);
  socket.close();
});

test('detaching before the snapshot is sent rejects that snapshot and discards its buffered events', async () => {
  const { socket, callbacks } = fixture((listener, peer) => {
    queueMicrotask(() => {
      listener(event(1));
      peer.emit('message', JSON.stringify({ id: 2, op: 'detach', key: 'codex/s1' }));
    });
  });
  const reply = await socket.request({ id: 1, op: 'attach', key: 'codex/s1' });
  assert.equal(reply.ok, false);
  assert.equal(reply.error.code, 'attachment-cancelled');
  callbacks[0](event(2));
  assert.equal(socket.sent.some(m => m.op === 'events'), false);
  socket.close();
});

test('a detached callback cannot deliver late events after a new attachment owns the same key', async () => {
  const { socket, callbacks } = fixture();
  await socket.request({ id: 1, op: 'attach', key: 'codex/s1' });
  await socket.request({ id: 2, op: 'attach', key: 'codex/s1' });
  callbacks[0](event(1));
  callbacks[1](event(2));
  assert.deepEqual(socket.sent.filter(m => m.op === 'events').map(m => m.events[0].turn), [2]);
  socket.close();
});
