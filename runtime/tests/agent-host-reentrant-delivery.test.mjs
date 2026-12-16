import assert from 'node:assert/strict';
import { mkdtempSync, rmSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { test } from 'node:test';
import { AgentHub } from '../agent-host/lib/agents/hub.js';

function fixture(t, deferred) {
  const root = mkdtempSync(join(tmpdir(), 'agent-delivery-'));
  const gate = Promise.withResolvers();
  const listeners = new Set();
  const session = {
    ref: { backendId: 'codex', sessionId: 's1' }, cwd: '/work', status: 'idle', capabilities: {},
    async history() { return [{ type: 'session.ready', sessionId: 's1', cwd: '/work', model: 'm1' }]; },
    subscribe(listener) { listeners.add(listener); return () => listeners.delete(listener); },
    emit(batch) { for (const listener of listeners) listener(batch); },
    async dispose() {
      if (deferred) await gate.promise;
      session.status = 'disposed';
    },
  };
  const hub = new AgentHub({ dataRoot: root, load: async () => ({
    claudeBackend: { id: 'claude' }, codexBackend: { id: 'codex', open: async () => session }, ACP_PRESETS: [],
  }) });
  t.after(async () => {
    gate.resolve();
    await hub.dispose();
    rmSync(root, { recursive: true, force: true });
  });
  return { hub, session, gate };
}

for (const deferred of [false, true]) {
  test(`closing during delivery ends every observer before later events (${deferred ? 'deferred' : 'synchronous'} disposal)`, async t => {
    const { hub, session, gate } = fixture(t, deferred);
    const key = await hub.start({ backendId: 'codex', target: { kind: 'create', cwd: '/work' } });
    let closing;
    const first = [], second = [];
    hub.attach(key, message => {
      first.push(message.op);
      if (message.op === 'events') closing = hub.close(key);
    });
    hub.attach(key, message => second.push(message.op));
    try {
      session.emit([{ type: 'session.title', title: 'before close', source: 'auto' }]);
      assert.deepEqual(second, ['closed']);
      assert.deepEqual(first, ['events', 'closed']);
      assert.deepEqual(hub.liveSessions(), []);
    } finally {
      gate.resolve();
      await closing;
    }
  });
}

test('an observer detaching during delivery leaves the other observer attached', async t => {
  const { hub, session } = fixture(t, false);
  const key = await hub.start({ backendId: 'codex', target: { kind: 'create', cwd: '/work' } });
  let first;
  first = hub.attach(key, () => first.detach());
  const observed = [];
  hub.attach(key, message => observed.push(message));
  const events = [{ type: 'session.title', title: 'still live', source: 'auto' }];
  session.emit(events);
  assert.equal(observed.length, 1);
  assert.deepEqual(observed[0].events, events);
  assert.equal(hub.liveSessions().length, 1);
});
