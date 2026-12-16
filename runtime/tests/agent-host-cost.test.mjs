// Session cost is the latest public CostReport, not a sum of cumulative reports.
// These use the real hub/channel with scripted public AgentSessions, no agent CLI.
import assert from 'node:assert/strict';
import { EventEmitter } from 'node:events';
import { mkdtempSync, rmSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { test } from 'node:test';
import { AgentHub } from '../agent-host/lib/agents/hub.js';
import { serve } from '../agent-host/lib/agents/routes.js';

const report = (amount, currency = 'credits', source = 'backend') => ({ amount, currency, source });
const end = (turn, cost, time = turn) => ({
  type: 'turn.end', turn, reason: { kind: 'completed' }, time,
  ...(cost === undefined ? {} : { cost }),
});
const turn = (id, cost, time = id) => [
  { type: 'turn.start', turn: id, origin: 'user', time }, end(id, cost, time),
];
function snapshot(hub, key) {
  const { detach, ...view } = hub.attach(key, () => {});
  detach();
  return view;
}

function fixture(t, { seeds = [] } = {}) {
  const dataRoot = mkdtempSync(join(tmpdir(), 'agent-cost-'));
  const sessions = [];
  const backend = {
    id: 'codex', descriptor: { label: 'Codex' }, detect: async () => ({ installed: true }),
    async open() {
      const seed = seeds[sessions.length] ?? [];
      const sessionId = `s${sessions.length + 1}`;
      const listeners = new Set();
      const session = {
        ref: { backendId: 'codex', sessionId }, cwd: '/w', status: 'idle', capabilities: {},
        async history() { return [{ type: 'session.ready', sessionId, cwd: '/w', model: 'test' }, ...seed]; },
        subscribe(listener) { listeners.add(listener); return () => listeners.delete(listener); },
        emit(batch) { for (const listener of listeners) listener(batch, { replay: false }); },
        async dispose() { session.status = 'disposed'; },
      };
      sessions.push(session);
      return session;
    },
  };
  const hub = new AgentHub({ dataRoot, load: async () => ({
    claudeBackend: { id: 'claude', descriptor: { label: 'Claude' }, detect: async () => ({ installed: false }) },
    codexBackend: backend, ACP_PRESETS: [],
  }) });
  t.after(async () => { await hub.dispose(); rmSync(dataRoot, { recursive: true, force: true }); });
  const start = () => hub.start({ backendId: 'codex', target: { kind: 'create', cwd: '/w' } });
  return { hub, sessions, start };
}

test('history and live replace complete reports, retaining zero, negative, currency and source', async t => {
  const initial = report(9, 'EUR');
  const { hub, sessions, start } = fixture(t, { seeds: [turn(10, initial)] });
  const key = await start();
  const frames = [];
  const first = hub.attach(key, frame => frames.push(frame));
  assert.deepEqual(first.cost, initial);
  for (const [id, cost] of [[11, report(0, 'EUR')], [12, report(-0.5)], [13, report(1.25, 'JPY', 'estimate')]]) {
    sessions[0].emit(turn(id, cost));
    assert.deepEqual(frames.at(-1).cost, cost);
    assert.deepEqual(hub.liveSessions()[0].cost, cost);
    assert.deepEqual(snapshot(hub, key).cost, cost);
  }
  sessions[0].emit(turn(14));
  assert.deepEqual(frames.at(-1).cost, report(1.25, 'JPY', 'estimate'), 'a missing report leaves the latest known value');
  assert.deepEqual(first.cost, initial, 'later reports do not mutate an earlier snapshot');
});

test('public turn identity makes replay idempotent without sorting turn, time or amount', async t => {
  const old = report(9);
  const latest = report(2, 'EUR', 'estimate');
  const history = turn(90, old, 900);
  const { hub, sessions, start } = fixture(t, { seeds: [history] });
  const key = await start();
  const seen = [];
  hub.attach(key, frame => seen.push(frame));
  sessions[0].emit(turn(3, latest, 1));
  assert.deepEqual(seen.at(-1).cost, latest, 'later distinct reports may have a lower turn, clock and amount');
  sessions[0].emit([history[1], end(3, latest, 1), history[1]]);
  assert.deepEqual(snapshot(hub, key).cost, latest, 'an already accepted terminal cannot restore its older report');
  assert.deepEqual(seen.at(-1).cost, latest);
});

class Socket extends EventEmitter {
  sent = [];
  pending = new Map();
  send(text) {
    const message = JSON.parse(text);
    this.sent.push(message);
    this.pending.get(message.id)?.(message);
    return true;
  }
  async request(frame) {
    const response = new Promise(resolve => this.pending.set(frame.id, resolve));
    this.emit('message', JSON.stringify(frame));
    const reply = await response;
    this.pending.delete(frame.id);
    assert.equal(reply.ok, true);
    return reply.result;
  }
}

test('channel snapshots, live pushes and listing expose the same report without changing raw events', async t => {
  const initial = report(0, 'EUR');
  const { hub, sessions } = fixture(t, { seeds: [turn(1, initial)] });
  const socket = new Socket();
  serve(socket, hub);
  t.after(() => socket.emit('close'));
  const opened = await socket.request({ id: 1, op: 'open', backend: 'codex', target: { kind: 'create', cwd: '/w' } });
  assert.deepEqual(opened.cost, initial);
  const batch = turn(2, report(-0.5, 'credits', 'estimate'));
  sessions[0].emit(batch);
  assert.deepEqual(socket.sent.at(-1).cost, batch[1].cost);
  assert.deepEqual(socket.sent.at(-1).events, batch);
  const again = await socket.request({ id: 2, op: 'attach', key: opened.key });
  const listing = await socket.request({ id: 3, op: 'list' });
  assert.deepEqual(again.cost, batch[1].cost);
  assert.deepEqual(listing.live[0].cost, batch[1].cost);
});
