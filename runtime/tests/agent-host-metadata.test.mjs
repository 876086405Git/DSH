// A session's model and title follow its latest events, even after the log that set them is clipped.
import assert from 'node:assert/strict';
import { mkdtempSync, rmSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { test } from 'node:test';
import { AgentHub } from '../agent-host/lib/agents/hub.js';

const ready = (model, title) => ({ type: 'session.ready', sessionId: 's1', cwd: '/w', model, title });
const changed = model => ({ type: 'model.changed', model, source: 'settings' });
const renamed = title => ({ type: 'session.title', title, source: 'auto' });

function view(hub, key) {
  const { model, title, events, detach } = hub.attach(key, () => {});
  detach();
  return { model, title, events };
}

async function fixture(t, seed) {
  const root = mkdtempSync(join(tmpdir(), 'agent-metadata-'));
  const listeners = new Set();
  const session = {
    ref: { backendId: 'codex', sessionId: 's1' }, cwd: '/w', status: 'idle', capabilities: {},
    history: async () => seed,
    subscribe(listener) { listeners.add(listener); return () => listeners.delete(listener); },
    emit(batch) { for (const listener of listeners) listener(batch); },
    async dispose() { session.status = 'disposed'; },
  };
  const hub = new AgentHub({ dataRoot: root, load: async () => ({
    claudeBackend: { id: 'claude' }, codexBackend: { id: 'codex', open: async () => session }, ACP_PRESETS: [],
  }) });
  t.after(async () => { await hub.dispose(); rmSync(root, { recursive: true, force: true }); });
  const key = await hub.start({ backendId: 'codex', target: { kind: 'create', cwd: '/w' } });
  return { hub, session, key };
}

test('history sets the model from its last change and the title from session.ready', async t => {
  const seed = [ready('initial', 'saved title'), changed('resumed')];
  const { hub, key } = await fixture(t, seed);
  assert.deepEqual(view(hub, key), { model: 'resumed', title: 'saved title', events: seed });
});

test('live changes are current when observers see them; a later ready without a title keeps it', async t => {
  const { hub, session, key } = await fixture(t, [ready('initial', 'saved title')]);
  const seen = [];
  const { detach } = hub.attach(key, frame => { if (frame.op === 'events') seen.push(view(hub, key)); });
  t.after(detach);
  session.emit([changed('next'), renamed('new title')]);
  assert.deepEqual([seen[0].model, seen[0].title], ['next', 'new title']);
  session.emit([{ type: 'session.reset', trigger: 'clear-context' }, ready('after reset')]);
  assert.deepEqual([view(hub, key).model, view(hub, key).title], ['after reset', 'new title']);
});

test('model and title survive clipping the events that set them', async t => {
  const { hub, session, key } = await fixture(t, [ready('initial', 'saved title'), changed('current'), renamed('current title')]);
  session.emit(Array.from({ length: 20_001 }, (_, i) => ({ type: 'notice', level: 'info', text: String(i) })));
  const snapshot = view(hub, key);
  assert.ok(snapshot.events.every(event => event.type === 'notice'));
  assert.deepEqual([snapshot.model, snapshot.title], ['current', 'current title']);
  assert.deepEqual([hub.liveSessions()[0].model, hub.liveSessions()[0].title], ['current', 'current title']);
});
