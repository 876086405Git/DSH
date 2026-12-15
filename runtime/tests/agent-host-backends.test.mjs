// The bridge's external agent backends (lib/agents/): the session hub, the WS
// channel protocol, and the vendored dsh-TUI bundle driving a fake ACP agent.
// No real agent CLI, network or credentials.
//   node --test runtime/tests/agent-host-backends.test.mjs
import assert from 'node:assert/strict';
import { EventEmitter } from 'node:events';
import { mkdtempSync, rmSync, writeFileSync } from 'node:fs';
import { createServer } from 'node:http';
import { homedir, tmpdir } from 'node:os';
import { join } from 'node:path';
import { test } from 'node:test';
import { AgentHub } from '../agent-host/lib/agents/hub.js';
import { createAgentRoutes, serve } from '../agent-host/lib/agents/routes.js';

const tick = () => new Promise(resolve => setImmediate(resolve));

/** An ImageRef: a JSON-unfriendly facade whose bytes come from read(). */
const imageRef = (id, bytes, extra = {}) => ({ id, width: 2, height: 1, ...extra, read: async () => bytes });

/** The session controls a native fake offers (ACP fakes have none). */
function controls(calls) {
  return {
    effort: {
      levels: () => [{ id: 'low', label: 'Low' }, { id: 'high', label: 'High', description: 'Thinks longer' }],
      current: () => 'low',
      set: async id => { calls.push(['effort', id]); },
    },
    commands: { list: async () => [{ name: 'review', description: 'Review a diff', argumentHint: '<pr>' }, { name: 'init' }] },
    compact: { run: async () => { calls.push(['compact']); } },
    init: { run: async () => { calls.push(['init']); } },
    context: { usage: async detail => { calls.push(['context', detail]); return { used: 10, max: 100, categories: [] }; } },
    tasks: {
      stop: async taskId => { calls.push(['task-stop', taskId]); return true; },
      readOutput: async taskId => `tail of ${taskId}`,
    },
    account: { info: async () => ({ subscription: 'pro', provider: 'anthropic' }) },
  };
}

/** A scriptable backend session. */
function fakeSession(sessionId, cwd, { native = true, seed = [] } = {}) {
  const listeners = new Set();
  const decisions = [];
  const calls = [];
  const session = {
    ref: { backendId: 'fake', sessionId },
    cwd,
    status: 'idle',
    submitted: [],
    cancelled: 0,
    disposed: false,
    capabilities: {
      native: {},
      permissions: { respond: (id, decision) => decisions.push([id, decision]), pending: () => [] },
      models: { list: async () => [{ id: 'm1', label: 'One' }], current: () => ({ model: 'm1' }), set: async () => ({ kind: 'switched' }) },
      ...(native ? controls(calls) : {}),
    },
    decisions,
    calls,
    history: async () => [{ type: 'session.ready', sessionId, cwd, model: 'm1' }, ...seed],
    subscribe(listener) { listeners.add(listener); return () => listeners.delete(listener); },
    async submit(input) { session.submitted.push(input); return { accepted: true }; },
    async cancel() { session.cancelled += 1; return { stillQueued: [], outcome: 'confirmed' }; },
    async dispose() { session.disposed = true; session.status = 'disposed'; },
    emit(events) { for (const listener of listeners) listener(events, { replay: false }); },
  };
  return session;
}

function fakeModule({ seed } = {}) {
  const opened = [];
  let next = 0;
  const backend = (id, label) => ({
    id,
    descriptor: { label },
    detect: async () => (id === 'claude' ? { installed: false, hint: 'sdk missing' } : { installed: true, auth: 'ok', version: '1.0.0' }),
    async open(target) {
      const session = fakeSession(target.kind === 'resume' ? target.sessionId : `s${++next}`, target.cwd ?? '/w', { native: !id.startsWith('acp:'), seed });
      session.ref.backendId = id;
      opened.push(session);
      return session;
    },
  });
  return {
    opened,
    module: {
      CLAUDE_SDK_VERSION: '0.3.287',
      claudeBackend: backend('claude', 'Claude Code'),
      codexBackend: backend('codex', 'Codex'),
      ACP_PRESETS: [{ key: 'agy', label: 'Antigravity' }],
      createAcpBackend: spec => backend(`acp:${spec.key}`, spec.label),
      useClaudeSdkModule() {},
      closeAllCodexHubs() {},
    },
  };
}

function hubWith(fake, options = {}) {
  const dataRoot = mkdtempSync(join(tmpdir(), 'agent-hub-'));
  const hub = new AgentHub({ dataRoot, load: async () => fake.module, ...options });
  return { hub, cleanup: async () => { await hub.dispose(); rmSync(dataRoot, { recursive: true, force: true }); } };
}

test('list reports every backend with its detection and the Claude SDK install offer', async () => {
  const { hub, cleanup } = hubWith(fakeModule());
  try {
    const rows = await hub.list({ locale: 'zh' });
    assert.deepEqual(rows.map(r => [r.id, r.kind, r.installed]), [['claude', 'native', false], ['codex', 'native', true], ['acp:agy', 'acp', true]]);
    assert.deepEqual(rows[0].install, { kind: 'claude-sdk', version: '0.3.287' });
    assert.equal(rows[1].install, undefined);
  } finally { await cleanup(); }
});

test('a session outlives its client: detach keeps it running, attach replays the settled log', async () => {
  const fake = fakeModule();
  const { hub, cleanup } = hubWith(fake);
  try {
    const key = await hub.start({ backendId: 'codex', target: { kind: 'create', cwd: '/w' } });
    assert.equal(key, 'codex/s1');
    const seen = [];
    const first = hub.attach(key, message => seen.push(message));
    assert.deepEqual(first.events.map(e => e.type), ['session.ready']);
    const session = fake.opened[0];
    session.emit([
      { type: 'assistant.attempt.start', attemptId: 'a1', turn: 1, step: 1 },
      { type: 'assistant.delta', attemptId: 'a1', index: 0, time: 1, delta: { kind: 'text', text: 'hi' } },
    ]);
    assert.equal(seen.length, 1);
    assert.equal(seen[0].op, 'events');
    first.detach();
    session.emit([
      { type: 'assistant.message', seq: 1, anchor: 'a1', attemptId: 'a1', time: 2, blocks: [{ type: 'text', text: 'hi' }], canonical: true },
      { type: 'assistant.attempt.end', attemptId: 'a1', outcome: 'committed' },
    ]);
    assert.equal(seen.length, 1, 'a detached client receives nothing');
    assert.equal(session.disposed, false, 'detaching never ends the session');
    const again = hub.attach(key, () => {});
    assert.deepEqual(again.events.map(e => e.type), ['session.ready', 'assistant.attempt.start', 'assistant.message', 'assistant.attempt.end'],
      'settled deltas are dropped from the log');
    assert.equal(hub.liveSessions()[0].key, key);
  } finally { await cleanup(); }
});

test('resuming a live session attaches to it instead of starting a second process', async () => {
  const fake = fakeModule();
  const { hub, cleanup } = hubWith(fake);
  try {
    const key = await hub.start({ backendId: 'codex', target: { kind: 'resume', sessionId: 'old', cwd: '/w' } });
    const same = await hub.start({ backendId: 'codex', target: { kind: 'resume', sessionId: 'old' } });
    assert.equal(same, key);
    assert.equal(fake.opened.length, 1);
  } finally { await cleanup(); }
});

test('the live limit closes the longest-idle unattached session, and refuses when all are busy', async () => {
  const fake = fakeModule();
  const { hub, cleanup } = hubWith(fake, { maxLive: 2 });
  try {
    const a = await hub.start({ backendId: 'codex', target: { kind: 'create', cwd: '/a' } });
    const b = await hub.start({ backendId: 'codex', target: { kind: 'create', cwd: '/b' } });
    hub.attach(b, () => {});
    await hub.start({ backendId: 'codex', target: { kind: 'create', cwd: '/c' } });
    await tick();
    assert.equal(fake.opened[0].disposed, true, `${a} was idle and unattached`);
    assert.equal(fake.opened[1].disposed, false, `${b} is attached`);
    fake.opened[2].status = 'running';
    await assert.rejects(hub.start({ backendId: 'codex', target: { kind: 'create', cwd: '/d' } }), { code: 'too-many-sessions' });
  } finally { await cleanup(); }
});

test('a backend that ends its session closes it for attached clients', async () => {
  const fake = fakeModule();
  const { hub, cleanup } = hubWith(fake);
  try {
    const key = await hub.start({ backendId: 'acp:agy', target: { kind: 'create', cwd: '/w' } });
    const seen = [];
    hub.attach(key, message => seen.push(message));
    fake.opened[0].status = 'disposed';
    fake.opened[0].emit([{ type: 'session.status', status: 'disposed' }]);
    assert.deepEqual(seen.map(m => m.op), ['events', 'closed']);
    assert.throws(() => hub.attach(key, () => {}), { code: 'not-live' });
  } finally { await cleanup(); }
});

class FakeSocket extends EventEmitter {
  sent = [];
  closed;
  send(text) { this.sent.push(JSON.parse(text)); return true; }
  close(code, reason) { this.closed = [code, reason]; this.emit('close', code); }
  request(message) {
    this.emit('message', JSON.stringify(message));
    return new Promise((resolve, reject) => {
      const deadline = Date.now() + 2000;
      const poll = () => {
        const reply = this.sent.find(m => m.id === message.id);
        if (reply) return resolve(reply);
        if (Date.now() > deadline) return reject(new Error(`no reply to ${message.op}`));
        setImmediate(poll);
      };
      poll();
    });
  }
}

test('the channel opens a session, relays input and decisions, and detaches on close', async () => {
  const fake = fakeModule();
  const { hub, cleanup } = hubWith(fake);
  try {
    const socket = new FakeSocket();
    serve(socket, hub);
    assert.deepEqual(socket.sent[0], { op: 'ready', v: 1 });
    const opened = await socket.request({ id: 1, op: 'open', backend: 'codex', target: { kind: 'create', cwd: '/w' }, lang: 'en' });
    assert.equal(opened.ok, true);
    const { key, events, capabilities } = opened.result;
    assert.equal(key, 'codex/s1');
    assert.deepEqual(events.map(e => e.type), ['session.ready', 'context.usage']);
    assert.deepEqual(capabilities.models, { current: 'm1', options: [{ id: 'm1', label: 'One' }] });
    assert.equal(capabilities.permissions, true);
    assert.equal(capabilities.questions, false);

    const session = fake.opened[0];
    session.emit([{ type: 'turn.start', turn: 1, origin: 'user', time: 1 }]);
    const started = socket.sent.at(-1);
    const cancelTarget = { instanceId: opened.result.instanceId, turnToken: started.activeTurn.turnToken };
    assert.ok(Number.isSafeInteger(cancelTarget.turnToken) && cancelTarget.turnToken > 0);
    assert.deepEqual(started, { op: 'events', key, instanceId: cancelTarget.instanceId,
      activeTurn: { turn: 1, turnToken: cancelTarget.turnToken }, cost: null, events: [{ type: 'turn.start', turn: 1, origin: 'user', time: 1 }] });

    const submitted = await socket.request({ id: 2, op: 'submit', key, input: { text: 'hi', clientMessageId: 'c1' } });
    assert.deepEqual(submitted.result, { accepted: true });
    assert.deepEqual(session.submitted, [{ text: 'hi', clientMessageId: 'c1' }]);

    await socket.request({ id: 3, op: 'permission', key, requestId: 'p1', decision: { kind: 'allow-always', optionId: 'o2' } });
    assert.deepEqual(session.decisions, [['p1', { kind: 'allow-always', optionId: 'o2' }]]);
    const badDecision = await socket.request({ id: 4, op: 'permission', key, requestId: 'p1', decision: { kind: 'yes' } });
    assert.equal(badDecision.error.code, 'bad-request');

    await socket.request({ id: 5, op: 'cancel', key, target: cancelTarget });
    assert.equal(session.cancelled, 1);
    const unknown = await socket.request({ id: 6, op: 'exec', command: 'rm -rf /' });
    assert.equal(unknown.error.code, 'unknown-op');
    const noQuestions = await socket.request({ id: 7, op: 'question', key, requestId: 'q', answers: { answers: [] } });
    assert.equal(noQuestions.error.code, 'unsupported');

    socket.emit('close', 1000);
    const before = socket.sent.length;
    session.emit([{ type: 'turn.end', turn: 1, reason: { kind: 'completed' }, time: 2 }]);
    assert.equal(socket.sent.length, before, 'a closed channel is detached');
    assert.equal(session.disposed, false, 'closing the channel leaves the session running');
  } finally { await cleanup(); }
});

test('a new session without a folder starts in the home folder, and ~ is expanded', async () => {
  const fake = fakeModule();
  const { hub, cleanup } = hubWith(fake);
  try {
    const socket = new FakeSocket();
    serve(socket, hub);
    await socket.request({ id: 1, op: 'open', backend: 'codex', target: { kind: 'create' } });
    await socket.request({ id: 2, op: 'open', backend: 'codex', target: { kind: 'create', cwd: '~/work' } });
    await socket.request({ id: 3, op: 'open', backend: 'codex', target: { kind: 'create', cwd: '/w' } });
    assert.deepEqual(fake.opened.map(session => session.cwd), [homedir(), join(homedir(), 'work'), '/w']);
  } finally { await cleanup(); }
});

test('capabilities report effort levels, commands and which session controls exist', async () => {
  const { hub, cleanup } = hubWith(fakeModule());
  try {
    const socket = new FakeSocket();
    serve(socket, hub);
    const native = (await socket.request({ id: 1, op: 'open', backend: 'codex', target: { kind: 'create', cwd: '/w' } })).result.capabilities;
    assert.deepEqual(native.effort, { current: 'low', levels: [{ id: 'low', label: 'Low' }, { id: 'high', label: 'High', description: 'Thinks longer' }] });
    assert.deepEqual(native.commands, [{ name: 'review', description: 'Review a diff', argumentHint: '<pr>' }, { name: 'init' }]);
    for (const name of ['compact', 'init', 'context', 'tasks', 'account']) assert.equal(native[name], true, name);
    for (const name of ['fork', 'rewind']) assert.equal(native[name], false, name);

    const acp = (await socket.request({ id: 2, op: 'open', backend: 'acp:agy', target: { kind: 'create', cwd: '/w' } })).result.capabilities;
    assert.equal(acp.effort, null);
    assert.deepEqual(acp.commands, []);
    for (const name of ['compact', 'init', 'context', 'tasks', 'account', 'fork', 'rewind']) assert.equal(acp[name], false, name);
  } finally { await cleanup(); }
});

test('the channel relays each session control, and a session without it answers unsupported', async () => {
  const fake = fakeModule();
  const { hub, cleanup } = hubWith(fake);
  try {
    const socket = new FakeSocket();
    serve(socket, hub);
    let id = 0;
    const call = message => socket.request({ id: ++id, ...message });
    const key = (await call({ op: 'open', backend: 'codex', target: { kind: 'create', cwd: '/w' } })).result.key;
    const session = fake.opened[0];
    session.calls.length = 0; // opening reads the context once by itself

    assert.deepEqual((await call({ op: 'effort', key, effort: 'high' })).result, {});
    assert.deepEqual((await call({ op: 'effort', key, effort: null })).result, {});
    assert.equal((await call({ op: 'effort', key })).error.code, 'bad-request');
    assert.deepEqual((await call({ op: 'compact', key })).result, {});
    assert.deepEqual((await call({ op: 'init', key })).result, {});
    assert.deepEqual((await call({ op: 'context', key })).result, { used: 10, max: 100, categories: [] });
    assert.deepEqual((await call({ op: 'task-stop', key, taskId: 't1' })).result, { stopped: true });
    assert.deepEqual((await call({ op: 'task-output', key, taskId: 't1' })).result, { text: 'tail of t1' });
    assert.equal((await call({ op: 'task-stop', key })).error.code, 'bad-request');
    assert.deepEqual((await call({ op: 'account', key })).result, { subscription: 'pro', provider: 'anthropic' });
    assert.deepEqual((await call({ op: 'commands', key })).result.commands.map(c => c.name), ['review', 'init']);
    assert.deepEqual(session.calls, [['effort', 'high'], ['effort', null], ['compact'], ['init'], ['context', 'summary'], ['task-stop', 't1']]);
    session.capabilities.tasks = { stop: async () => false };
    assert.deepEqual((await call({ op: 'task-output', key, taskId: 't1' })).result, { text: null });

    const bare = (await call({ op: 'open', backend: 'acp:agy', target: { kind: 'create', cwd: '/w' } })).result.key;
    for (const message of [{ op: 'effort', effort: 'high' }, { op: 'compact' }, { op: 'init' }, { op: 'context' }, { op: 'task-stop', taskId: 't1' }, { op: 'task-output', taskId: 't1' }, { op: 'account' }]) {
      assert.equal((await call({ ...message, key: bare })).error?.code, 'unsupported', message.op);
    }
    assert.deepEqual((await call({ op: 'commands', key: bare })).result, { commands: [] });
    assert.equal((await call({ op: 'compact', key: 'codex/gone' })).error.code, 'not-live');
  } finally { await cleanup(); }
});

/** The HTTP JSON responder supplied to the routes. */
function send(res, status, body) {
  res.writeHead(status, { 'cache-control': 'no-store', 'content-type': 'application/json; charset=utf-8' });
  res.end(JSON.stringify(body));
}

test('image refs become descriptors in relayed events and the image route serves their bytes', async () => {
  const png = new Uint8Array([0x89, 0x50, 0x4e, 0x47]);
  const fake = fakeModule({ seed: [
    { type: 'user.message', id: 'u', anchor: 'u', seq: 1, time: 1, source: 'user', text: 'look', blocks: [], images: [imageRef('u1', png, { mediaType: 'image/png', name: 'shot.png', bytes: 4, path: '/home/me/shot.png' })] },
  ] });
  const { hub, cleanup } = hubWith(fake);
  const routes = createAgentRoutes({ send, getHub: () => hub });
  const server = createServer(async (req, res) => {
    const url = new URL(req.url, 'http://bridge.invalid');
    if (!await routes.handle(req, res, url.pathname, url)) send(res, 404, {});
  });
  await new Promise(resolve => server.listen(0, '127.0.0.1', resolve));
  const image = (key, id) => fetch(`http://127.0.0.1:${server.address().port}/dsh-go/v1/agent-backends/image?${new URLSearchParams({ key, id })}`);
  try {
    const socket = new FakeSocket();
    serve(socket, hub);
    const { key, events } = (await socket.request({ id: 1, op: 'open', backend: 'codex', target: { kind: 'create', cwd: '/w' } })).result;
    assert.deepEqual(events[1].images, [{ id: 'u1', width: 2, height: 1, mediaType: 'image/png', name: 'shot.png' }], 'history images are described');

    const session = fake.opened[0];
    session.emit([{ type: 'tool.result', seq: 2, turn: 1, step: 1, callId: 'c1', isError: false, time: 2, content: [], text: '', images: [imageRef('r1', new Uint8Array([1, 2, 3]))] }]);
    assert.deepEqual(socket.sent.at(-1).events[0].images, [{ id: 'r1', width: 2, height: 1 }], 'live images are described');
    assert.deepEqual(hub.attach(key, () => {}).events.at(-1).images, [{ id: 'r1', width: 2, height: 1 }], 'the log keeps the descriptor');

    const shot = await image(key, 'u1');
    assert.equal(shot.status, 200);
    assert.equal(shot.headers.get('content-type'), 'image/png');
    assert.equal(shot.headers.get('cache-control'), 'private, max-age=3600');
    assert.deepEqual(new Uint8Array(await shot.arrayBuffer()), png);
    const untyped = await image(key, 'r1');
    assert.equal(untyped.headers.get('content-type'), 'application/octet-stream');
    assert.deepEqual(new Uint8Array(await untyped.arrayBuffer()), new Uint8Array([1, 2, 3]));
    const unknownId = await image(key, 'nope');
    assert.equal(unknownId.status, 404);
    assert.equal((await unknownId.json()).error.code, 'not-found');
    assert.equal((await image('codex/gone', 'u1')).status, 404);

    session.emit([{ type: 'assistant.message', seq: 3, anchor: 'a', attemptId: 'a', time: 3, blocks: [], canonical: true, images: [imageRef('big', new Uint8Array(25 * 1024 * 1024 + 1))] }]);
    const big = await image(key, 'big');
    assert.equal(big.status, 413);
    assert.equal((await big.json()).error.code, 'too-large');

    session.emit(Array.from({ length: 200 }, (_, i) => ({ type: 'tool.result', seq: 10 + i, turn: 2, step: 1, callId: `k${i}`, isError: false, time: 4, content: [], text: '', images: [imageRef(`n${i}`, png)] })));
    assert.equal((await image(key, 'u1')).status, 404, 'the oldest refs are evicted past the cap');
    assert.equal((await image(key, 'n199')).status, 200);
  } finally {
    server.closeAllConnections();
    await new Promise(resolve => server.close(resolve));
    await cleanup();
  }
});

test('the vendored dsh-TUI bundle drives an ACP agent end to end through the hub', async () => {
  const dir = mkdtempSync(join(tmpdir(), 'agent-acp-'));
  const agent = join(dir, 'agent.cjs');
  writeFileSync(agent, String.raw`
const rl = require('node:readline').createInterface({ input: process.stdin })
const send = m => process.stdout.write(JSON.stringify({ jsonrpc: '2.0', ...m }) + '\n')
rl.on('line', line => {
  const m = JSON.parse(line)
  if (m.method === 'initialize') return send({ id: m.id, result: { protocolVersion: 1, agentCapabilities: {} } })
  if (m.method === 'session/new') return send({ id: m.id, result: { sessionId: 'acp-1' } })
  if (m.method === 'session/prompt') {
    send({ method: 'session/update', params: { sessionId: 'acp-1', update: { sessionUpdate: 'agent_message_chunk', content: { type: 'text', text: 'pong: ' + m.params.prompt[0].text } } } })
    return send({ id: m.id, result: { stopReason: 'end_turn' } })
  }
})
`);
  const real = await import('../agent-host/lib/vendor/agent-backends/agent-backends.mjs');
  const stub = id => ({ id, descriptor: { label: id }, detect: async () => ({ installed: false }), open: async () => { throw new Error('not here'); } });
  const hub = new AgentHub({
    dataRoot: dir,
    load: async () => ({ ...real, claudeBackend: stub('claude'), codexBackend: stub('codex'), ACP_PRESETS: [{ key: 'echo', label: 'Echo', command: process.execPath, args: [agent] }] }),
  });
  try {
    const rows = await hub.list({});
    assert.equal(rows.find(r => r.id === 'acp:echo')?.installed, true);
    const socket = new FakeSocket();
    serve(socket, hub);
    const opened = await socket.request({ id: 1, op: 'open', backend: 'acp:echo', target: { kind: 'create', cwd: dir } });
    assert.equal(opened.ok, true, JSON.stringify(opened.error));
    const { key } = opened.result;
    assert.equal(key, 'acp:echo/acp-1');
    await socket.request({ id: 2, op: 'submit', key, input: { text: 'ping', clientMessageId: 'c1' } });
    const deadline = Date.now() + 5000;
    let message;
    while (Date.now() < deadline) {
      const events = socket.sent.filter(m => m.op === 'events').flatMap(m => m.events);
      message = events.find(e => e.type === 'assistant.message');
      if (events.some(e => e.type === 'turn.end')) break;
      await new Promise(resolve => setTimeout(resolve, 20));
    }
    assert.deepEqual(message?.blocks, [{ type: 'text', text: 'pong: ping' }]);
  } finally {
    await hub.dispose();
    try { rmSync(dir, { recursive: true, force: true }); } catch { /* the agent may still hold its cwd on Windows */ }
  }
});
