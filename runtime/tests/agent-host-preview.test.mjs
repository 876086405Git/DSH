import assert from 'node:assert/strict';
import { mkdtempSync, rmSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { test } from 'node:test';
import { createAgentCommands } from '../agent-host/lib/agents/commands.js';
import { AgentHub } from '../agent-host/lib/agents/hub.js';

function fixture(t, preview) {
  const root = mkdtempSync(join(tmpdir(), 'agent-preview-'));
  const calls = [];
  const backend = id => ({
    id, descriptor: { label: id },
    async detect() { return { installed: true }; },
    async open() { throw new Error('a preview must not open a session'); },
  });
  const [claude, codex, saved] = ['claude', 'codex', 'acp:saved'].map(backend);
  claude.catalog = { async list() { return []; }, async preview(...args) { calls.push(args); return preview(...args); } };
  // A catalog without preview: listing works, reading history needs the agent.
  saved.catalog = { async list() { return []; } };
  const hub = new AgentHub({ dataRoot: root, load: async () => ({ claudeBackend: claude, codexBackend: codex, ACP_PRESETS: [saved], createAcpBackend: spec => spec }) });
  t.after(async () => { await hub.dispose(); rmSync(root, { recursive: true, force: true }); });
  return { hub, calls, ops: createAgentCommands(hub, {}) };
}

test('a preview returns the saved history without starting the agent', async t => {
  const events = [
    { type: 'user.message', id: 'u1', text: 'look', images: [{ id: 'i1', width: 4, height: 3, mediaType: 'image/png', read: () => {} }] },
    { type: 'assistant.message', id: 'a1', text: 'seen' },
  ];
  const { hub, calls, ops } = fixture(t, async () => ({ events, hasEarlier: true }));
  assert.deepEqual(await ops.preview({ backend: 'claude', sessionId: 's1', cwd: '/work', limit: 50 }), {
    events: [
      { type: 'user.message', id: 'u1', text: 'look', images: [{ id: 'i1', width: 4, height: 3, mediaType: 'image/png' }] },
      { type: 'assistant.message', id: 'a1', text: 'seen' },
    ],
    hasEarlier: true,
  });
  assert.deepEqual(calls, [['s1', { cwd: '/work', limit: 50 }]]);
  assert.deepEqual(hub.liveSessions(), []);
});

test('a session that cannot be read is null, an empty one is an empty list', async t => {
  const unreadable = fixture(t, async () => undefined);
  assert.equal(await unreadable.ops.preview({ backend: 'claude', sessionId: 's1' }), null);
  const empty = fixture(t, async () => ({ events: [], hasEarlier: false }));
  assert.deepEqual(await empty.ops.preview({ backend: 'claude', sessionId: 's1' }), { events: [], hasEarlier: false });
});

test('preview rejects what it cannot serve before reading anything', async t => {
  const { calls, ops } = fixture(t, async () => ({ events: [], hasEarlier: false }));
  const code = promise => promise.then(() => 'ok', error => error.code);
  assert.equal(await code(ops.preview({ backend: 'acp:saved', sessionId: 's1' })), 'unsupported');
  assert.equal(await code(ops.preview({ backend: 'codex', sessionId: 's1' })), 'unsupported');
  assert.equal(await code(ops.preview({ backend: 'nope', sessionId: 's1' })), 'unknown-backend');
  assert.equal(await code(ops.preview({ backend: 'claude' })), 'bad-request');
  assert.equal(await code(ops.preview({ backend: 'claude', sessionId: 's1', limit: 0 })), 'bad-request');
  assert.equal(await code(ops.preview({ backend: 'claude', sessionId: 's1', limit: 1.5 })), 'bad-request');
  assert.deepEqual(calls, []);
});
