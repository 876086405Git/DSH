// Attachment replacement and channel closure must not lose or retain listeners.
import assert from 'node:assert/strict';
import { EventEmitter } from 'node:events';
import { mkdtempSync, rmSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { test } from 'node:test';
import { AgentHub } from '../agent-host/lib/agents/hub.js';
import { serve } from '../agent-host/lib/agents/routes.js';

const tick = () => new Promise(resolve => setImmediate(resolve));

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

function fixture(t, { Hub = AgentHub, channel = serve } = {}) {
  const dataRoot = mkdtempSync(join(tmpdir(), 'agent-channel-'));
  const sessions = [];
  const backend = {
    id: 'codex',
    async open(target) {
      const listeners = new Set();
      const session = {
        ref: { backendId: 'codex', sessionId: target.kind === 'resume' ? target.sessionId : `s${sessions.length + 1}` },
        cwd: target.cwd,
        status: 'idle',
        capabilities: { models: { current: () => ({ model: 'm1' }), list: async () => [] } },
        history: async () => [],
        subscribe(listener) { listeners.add(listener); return () => listeners.delete(listener); },
        emit(event) { for (const listener of listeners) listener([event]); },
        async dispose() { session.status = 'disposed'; },
      };
      sessions.push(session);
      return session;
    },
  };
  const hub = new Hub({
    dataRoot,
    maxLive: 1,
    load: async () => ({ claudeBackend: { id: 'claude' }, codexBackend: backend, ACP_PRESETS: [] }),
  });
  t.after(async () => { await hub.dispose(); rmSync(dataRoot, { recursive: true, force: true }); });
  const socket = new Socket();
  channel(socket, hub);
  return { hub, socket, sessions };
}

// Observe the public attachment release, without relying on garbage collection.
function attachments(hub, socket, afterAttach) {
  const attach = hub.attach.bind(hub), records = [];
  hub.attach = (key, listener) => {
    const attached = attach(key, listener);
    const record = { listener, releasedAfter: [] };
    records.push(record);
    afterAttach?.();
    return { ...attached, detach() { record.releasedAfter.push(socket.sent.at(-1)); attached.detach(); } };
  };
  return records;
}

test('repeated attach and live resume keep exactly one event subscription', async t => {
  const { socket, sessions } = fixture(t);
  const opened = await socket.request({ id: 1, op: 'open', backend: 'codex', target: { kind: 'create', cwd: '/w' } });
  const { key, sessionId } = opened.result;
  await socket.request({ id: 2, op: 'attach', key });
  sessions[0].emit({ type: 'turn.start', turn: 1 });
  await socket.request({ id: 3, op: 'open', backend: 'codex', target: { kind: 'resume', sessionId } });
  sessions[0].emit({ type: 'turn.end', turn: 1 });
  assert.deepEqual(socket.sent.filter(m => m.op === 'events').flatMap(m => m.events).map(e => e.type), ['turn.start', 'turn.end']);
  assert.equal(sessions.length, 1);
});

test('closing while capabilities are pending leaves the live session detached', async t => {
  const { hub, socket, sessions } = fixture(t);
  const key = await hub.start({ backendId: 'codex', target: { kind: 'create', cwd: '/w' } });
  const entered = Promise.withResolvers();
  const release = Promise.withResolvers();
  sessions[0].capabilities.models.list = () => { entered.resolve(); return release.promise; };
  socket.emit('message', JSON.stringify({ id: 1, op: 'attach', key }));
  await entered.promise;
  socket.close();
  const before = socket.sent.length;
  release.resolve([]);
  await tick();
  sessions[0].emit({ type: 'turn.start', turn: 1 });
  assert.equal(socket.sent.length, before, 'neither a late reply nor an event reaches the closed channel');
  await hub.start({ backendId: 'codex', target: { kind: 'create', cwd: '/other' } });
  assert.equal(sessions[0].status, 'disposed', 'the idle session has no leaked attachment preventing eviction');
});

test('detach cancels an attachment still waiting for capabilities', async t => {
  const { hub, socket, sessions } = fixture(t);
  const key = await hub.start({ backendId: 'codex', target: { kind: 'create', cwd: '/w' } });
  const entered = Promise.withResolvers();
  const release = Promise.withResolvers();
  sessions[0].capabilities.models.list = () => { entered.resolve(); return release.promise; };
  const pending = socket.request({ id: 1, op: 'attach', key });
  await entered.promise;
  assert.equal((await socket.request({ id: 2, op: 'detach', key })).ok, true);
  release.resolve([]);
  assert.equal((await pending).error?.code, 'attachment-cancelled');
  sessions[0].emit({ type: 'turn.start', turn: 1 });
  assert.equal(socket.sent.filter(m => m.op === 'events').length, 0);
});

test('a newer attach supersedes a pending attach without losing its listener', async t => {
  const { hub, socket, sessions } = fixture(t);
  const key = await hub.start({ backendId: 'codex', target: { kind: 'create', cwd: '/w' } });
  const entered = Promise.withResolvers();
  const release = Promise.withResolvers();
  sessions[0].capabilities.models.list = () => { entered.resolve(); return release.promise; };
  const older = socket.request({ id: 1, op: 'attach', key });
  await entered.promise;
  sessions[0].capabilities.models.list = async () => [];
  assert.equal((await socket.request({ id: 2, op: 'attach', key })).ok, true);
  release.resolve([]);
  assert.equal((await older).error?.code, 'attachment-cancelled');
  sessions[0].emit({ type: 'turn.start', turn: 1 });
  assert.equal(socket.sent.filter(m => m.op === 'events').length, 1);
});

function pauseCapabilities(session) {
  const entered = Promise.withResolvers(), release = Promise.withResolvers();
  session.capabilities.models.list = () => { entered.resolve(); return release.promise; };
  return { entered: entered.promise, release: () => release.resolve([]) };
}

function observe(t, { hub, socket }, { watchAgent, createAgentCommands }, carrier, key) {
  let pending, stream;
  if (carrier === 'watch') {
    stream = watchAgent(hub, key);
    pending = stream.next().then(frame => frame.value);
    t.after(() => stream.return());
  } else if (carrier === 'channel') {
    pending = socket.request({ id: 1, op: 'attach', key }).then(reply => {
      if (!reply.ok) throw Object.assign(new Error(reply.error.message), { code: reply.error.code });
      return reply.result;
    });
  } else pending = createAgentCommands(hub).attach({ key });
  return { result: pending.then(view => ({ view }), error => ({ error })), stream };
}

for (const [name, path] of [['host', '../agent-host/lib/agents/'], ['bridge', '../bridge/dsh-go-bridge/lib/agents/']]) {
  const [{ AgentHub: Hub }, { serve: channel }, { watchAgent }, { createAgentCommands }] = await Promise.all(
    ['hub.js', 'routes.js', 'watch.js', 'commands.js'].map(file => import(new URL(path + file, import.meta.url))),
  );
  const implementation = { Hub, channel, watchAgent, createAgentCommands };
  for (const carrier of ['watch', 'channel', 'unary']) {
    test(`${name} ${carrier} rejects an attachment whose session was replaced during capability discovery`, async t => {
      const f = fixture(t, implementation);
      const key = await f.hub.start({ backendId: 'codex', target: { kind: 'create', cwd: '/w' } });
      const gate = pauseCapabilities(f.sessions[0]);
      const observation = observe(t, f, implementation, carrier, key);
      await gate.entered;
      await f.hub.close(key);
      assert.equal(await f.hub.start({ backendId: 'codex', target: { kind: 'resume', sessionId: 's1', cwd: '/w' } }), key);
      gate.release();
      const { error } = await observation.result;
      assert.equal(error?.code, 'not-live', 'a retired session must not lend its capabilities to the replacement');
      assert.equal(f.sessions.length, 2, 'the observer does not reopen the session');
    });

    test(`${name} ${carrier} attaches with capabilities and events of the same live session`, async t => {
      const f = fixture(t, implementation);
      const key = await f.hub.start({ backendId: 'codex', target: { kind: 'create', cwd: '/w' } });
      const gate = pauseCapabilities(f.sessions[0]);
      const observation = observe(t, f, implementation, carrier, key);
      await gate.entered;
      f.sessions[0].emit({ type: 'notice', text: 'during capabilities' });
      gate.release();
      const { view, error } = await observation.result;
      assert.equal(error, undefined);
      assert.deepEqual(view.events.map(event => event.type), ['notice']);
      assert.equal(view.capabilities.models.current, 'm1');
      if (carrier !== 'unary') {
        f.sessions[0].emit({ type: 'notice', text: 'after attachment' });
        const delta = carrier === 'watch' ? (await observation.stream.next()).value : f.socket.sent.find(frame => frame.op === 'events');
        assert.equal(delta.events[0].text, 'after attachment');
      }
    });
  }

  test(`${name} a prepared attachment checks its session when the caller finally attaches`, async t => {
    const f = fixture(t, implementation);
    const key = await f.hub.start({ backendId: 'codex', target: { kind: 'create', cwd: '/w' } });
    const attach = await f.hub.prepareAttachment(key);
    await f.hub.close(key);
    assert.equal(await f.hub.start({ backendId: 'codex', target: { kind: 'resume', sessionId: 's1', cwd: '/w' } }), key);
    assert.throws(() => attach(() => {}), { code: 'not-live' });
    await f.hub.start({ backendId: 'codex', target: { kind: 'create', cwd: '/other' } });
    assert.equal(f.sessions[1].status, 'disposed', 'a rejected attachment leaves no listener on the replacement');
  });

  test(`${name} a terminal releases its attachment, and a new attachment at the same key still gets events`, async t => {
    const { hub, socket, sessions } = fixture(t, implementation);
    const records = attachments(hub, socket);
    const key = await hub.start({ backendId: 'codex', target: { kind: 'create', cwd: '/w' } });
    await socket.request({ id: 1, op: 'attach', key });
    await hub.close(key); // Another observer closes the session; this channel stays open.
    assert.deepEqual(records[0].releasedAfter.map(m => m.op), ['closed']);
    await hub.start({ backendId: 'codex', target: { kind: 'resume', sessionId: 's1', cwd: '/w' } });
    const second = await socket.request({ id: 2, op: 'attach', key });
    sessions[1].emit({ type: 'notice', level: 'info', text: 'replacement event' });
    assert.equal(socket.sent.at(-1).instanceId, second.result.instanceId);
    assert.deepEqual(records.map(record => record.releasedAfter.length), [1, 0], 'reattaching does not release the old attachment again');
  });

  test(`${name} a terminal held before the snapshot is delivered in order and then releases its attachment`, async t => {
    const { hub, socket, sessions } = fixture(t, implementation);
    const key = await hub.start({ backendId: 'codex', target: { kind: 'create', cwd: '/w' } });
    const records = attachments(hub, socket, () => queueMicrotask(() => {
      sessions[0].emit({ type: 'notice', level: 'info', text: 'last event' });
      sessions[0].status = 'disposed';
      sessions[0].emit({ type: 'session.status', status: 'disposed' });
    }));
    const reply = await socket.request({ id: 1, op: 'attach', key });
    assert.equal(reply.ok, true, 'a held terminal does not cancel the preceding snapshot');
    assert.deepEqual(socket.sent.map(m => m.op ?? 'reply'), ['ready', 'reply', 'events', 'events', 'closed']);
    assert.deepEqual(socket.sent.filter(m => m.op === 'events').flatMap(m => m.events).map(event => event.type), ['notice', 'session.status']);
    assert.deepEqual(records[0].releasedAfter.map(m => m.op), ['closed']);
    await socket.request({ id: 2, op: 'detach', key });
    socket.close();
    assert.equal(records[0].releasedAfter.length, 1, 'later channel cleanup does not release the terminal attachment again');
  });
}
