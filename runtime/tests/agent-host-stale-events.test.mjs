import assert from 'node:assert/strict';
import { mkdtempSync, rmSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { test } from 'node:test';
import { AgentHub } from '../agent-host/lib/agents/hub.js';

function fixture(t) {
  const root = mkdtempSync(join(tmpdir(), 'agent-stale-events-'));
  const sessions = [];
  const backend = {
    id: 'codex',
    async open() {
      const listeners = new Set();
      const session = {
        ref: { backendId: 'codex', sessionId: 'same' }, cwd: '/w', status: 'idle', capabilities: {}, calls: [],
        async history() { return [{ type: 'session.ready', sessionId: 'same', cwd: '/w' }]; },
        subscribe(listener) { listeners.add(listener); return () => listeners.delete(listener); },
        queued(batch) {
          const recipients = [...listeners];
          return () => { for (const listener of recipients) listener(batch); };
        },
        async submit(input) { session.calls.push(input); return { accepted: true }; },
        async dispose() { session.status = 'disposed'; },
      };
      sessions.push(session);
      return session;
    },
  };
  const hub = new AgentHub({ dataRoot: root, load: async () => ({ claudeBackend: { id: 'claude' }, codexBackend: backend, ACP_PRESETS: [] }) });
  t.after(async () => { await hub.dispose(); rmSync(root, { recursive: true, force: true }); });
  const start = () => hub.start({ backendId: 'codex', target: { kind: 'create', cwd: '/w' } });
  return { hub, sessions, start };
}

test('a callback captured before unsubscribe cannot push after close', async t => {
  const { hub, sessions, start } = fixture(t);
  const key = await start();
  const frames = [];
  hub.attach(key, frame => frames.push(frame));
  const deliver = sessions[0].queued([{ type: 'session.title', title: 'late', source: 'auto' }]);
  await hub.close(key);
  deliver();
  assert.deepEqual(frames, [{ op: 'closed', key, reason: 'closed' }]);
  assert.deepEqual(hub.liveSessions(), []);
});

test('an old process callback cannot delete a replacement with the same key', async t => {
  const { hub, sessions, start } = fixture(t);
  const key = await start();
  const deliver = sessions[0].queued([{ type: 'turn.end', turn: 1, outcome: 'cancelled' }]);
  await hub.close(key);
  assert.equal(await start(), key);
  const frames = [];
  hub.attach(key, frame => frames.push(frame));
  deliver();
  assert.equal(hub.liveSessions().length, 1);
  assert.equal(hub.attach(key, () => {}).events.some(event => event.type === 'turn.end'), false);
  assert.deepEqual(await hub.submit(key, { text: 'new', clientMessageId: 'new-1' }), { accepted: true });
  assert.equal(sessions[0].calls.length, 0);
  assert.equal(sessions[1].calls.length, 1);
  assert.equal(frames.flatMap(frame => frame.events).some(event => event.type === 'turn.end'), false);
});
