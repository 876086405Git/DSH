// A client that links as a node reads a session as a feed: over the channel's own
// socket, or over Remote, where frames come as a watch and go out as commands.
import assert from 'node:assert/strict';
import { EventEmitter } from 'node:events';
import { mkdtempSync, rmSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { test } from 'node:test';
import { AgentHub as HostHub } from '../agent-host/lib/agents/hub.js';
import { serve as serveHost } from '../agent-host/lib/agents/routes.js';
import { Node } from '../agent-host/lib/hive/node.js';
import { AgentHub as BridgeHub } from '../bridge/dsh-go-bridge/lib/agents/hub.js';
import { takeFrames, watchFrames } from '../bridge/dsh-go-bridge/lib/agents/link.js';
import { serve as serveBridge } from '../bridge/dsh-go-bridge/lib/agents/routes.js';

const settle = async () => { for (let i = 0; i < 12; i++) await new Promise(resolve => setImmediate(resolve)); };
const delta = text => ({ type: 'assistant.delta', attemptId: 'a1', delta: { kind: 'text', text } });

async function fixture(t, Hub, options = {}) {
  const root = mkdtempSync(join(tmpdir(), 'agent-link-')), answered = [];
  let emit;
  const session = {
    ref: { backendId: 'claude', sessionId: 's1' }, cwd: root, status: 'idle',
    capabilities: { permissions: { respond: (...answer) => answered.push(answer) } },
    history: async () => [{ type: 'user.message', id: 'u1', text: 'before', source: 'user' }],
    subscribe(listener) { emit = listener; return () => {}; }, dispose: async () => {},
  };
  const hub = new Hub({ dataRoot: root, ...options, load: async () => ({
    claudeBackend: { id: 'claude', descriptor: { label: 'Claude' }, detect: async () => ({ installed: true }), open: async () => session },
    codexBackend: { id: 'codex', descriptor: { label: 'Codex' }, detect: async () => ({ installed: false }) },
    ACP_PRESETS: [],
    createAcpBackend: spec => ({ id: `acp:${spec.key}`, descriptor: { label: spec.label }, detect: async () => ({ installed: false }) }),
  }) });
  t.after(async () => { await hub.dispose(); rmSync(root, { recursive: true, force: true }); });
  const key = await hub.start({ backendId: 'claude', target: { kind: 'resume', sessionId: 's1', cwd: root } });
  return { hub, key, session, answered, emit: events => emit(events) };
}

/** A client on the channel's socket: commands get replies, arrays are frames. */
function client(hub, serve) {
  const socket = new EventEmitter(), replies = new Map(), node = new Node(`phone-${Math.random()}`);
  const early = []; // frames right behind the answer that names the host
  let link, id = 0;
  socket.close = () => {};
  socket.send = text => {
    const message = JSON.parse(text);
    if (Array.isArray(message)) link ? link.receive(message) : early.push(message); else if (message.id) replies.get(message.id)(message);
  };
  serve(socket, hub);
  const request = (op, fields = {}) => new Promise(resolve => { replies.set(++id, resolve); socket.emit('message', JSON.stringify({ id, op, ...fields })); });
  return { node, request, async link() {
    const { result } = await request('link', { node: node.id });
    link = node.link(result.node, frame => socket.emit('message', JSON.stringify(frame)));
    early.splice(0).forEach(link.receive);
    return result;
  }, drop() { link?.down(); socket.emit('close'); } };
}

for (const [name, Hub, serve] of [['host', HostHub, serveHost], ['bridge', BridgeHub, serveBridge]]) {
  test(`${name}: a linked client reads the session's feed, and misses nothing when it comes back`, async t => {
    const f = await fixture(t, Hub), seen = [];
    let c = client(f.hub, serve); await c.link();
    const { result } = await c.request('attach', { key: f.key, feed: true });
    assert.equal(result.events, undefined);
    assert.equal(result.feed, `${f.hub.node.id}/s/${f.key}`);
    const read = (entries, { reset }) => { if (reset) seen.length = 0; seen.push(...entries.map(([, event]) => event).filter(event => !event.type.startsWith('host.'))); };
    const sub = c.node.subscribe(result.feed, {}, read);
    await settle();
    f.emit([{ type: 'turn.start', turn: 1 }, delta('hel')]); await settle();
    assert.deepEqual(seen.map(event => event.type), ['user.message', 'turn.start', 'assistant.delta']);
    assert.equal(f.hub.liveSessions()[0].clients, 1);
    const { epoch, after } = sub; c.drop(); await settle();
    assert.equal(f.hub.liveSessions()[0].clients, 0);
    f.emit([delta('lo'), { type: 'assistant.message', attemptId: 'a1', blocks: [] }, { type: 'assistant.attempt.end', attemptId: 'a1', outcome: 'committed' }, { type: 'turn.end', turn: 1, reason: { kind: 'completed' } }]);
    c = client(f.hub, serve); await c.link(); seen.length = 0;
    c.node.subscribe(result.feed, { epoch, after }, read); await settle();
    assert.deepEqual(seen.map(event => event.type), ['assistant.message', 'assistant.attempt.end', 'turn.end'], 'the words streamed meanwhile are in the message');
    c.drop();
  });

  test(`${name}: the turn that runs, and the end, are told on the feed`, async t => {
    const f = await fixture(t, Hub), c = client(f.hub, serve), told = []; await c.link();
    const { result } = await c.request('attach', { key: f.key, feed: true });
    c.node.subscribe(result.feed, {}, entries => told.push(...entries.map(([, event]) => event).filter(event => event.type.startsWith('host.'))));
    await settle(); f.emit([{ type: 'turn.start', turn: 1 }]); await settle();
    assert.deepEqual(told.at(-1).activeTurn, { turn: 1, turnToken: 1 });
    f.emit([{ type: 'turn.end', turn: 1, reason: { kind: 'completed' } }]); await settle();
    assert.equal(told.at(-1).activeTurn, null);
    await f.hub.close(f.key); await settle();
    assert.deepEqual(told.at(-1), { type: 'host.closed', reason: 'closed' });
    let gone = 0; c.node.subscribe(result.feed, {}, () => {}, { onGone: () => { gone += 1; } }); await settle();
    assert.equal(gone, 1);
  });

  test(`${name}: the first answer to an approval counts, the second is told what it was`, async t => {
    const f = await fixture(t, Hub), c = client(f.hub, serve), ask = kind => c.request('permission', { key: f.key, requestId: 'r1', decision: { kind } });
    assert.deepEqual((await ask('reject')).result, {});
    f.emit([{ type: 'permission.settled', requestId: 'r1', outcome: 'rejected' }]);
    assert.deepEqual((await ask('allow-once')).result, { already: 'rejected' });
    assert.equal(f.answered.length, 1);
  });

  test(`${name}: a session somebody reads is not idle`, async t => {
    const f = await fixture(t, Hub), c = client(f.hub, serve); await c.link();
    const { result } = await c.request('attach', { key: f.key, feed: true });
    const sub = c.node.subscribe(result.feed, {}, () => {}); await settle();
    await f.hub.settings({ idleMinutes: 0 });
    assert.equal(f.hub.liveSessions().length, 1);
    t.mock.timers.enable({ apis: ['Date'], now: Date.now() + 60_000 });
    sub.close(); await settle();
    assert.equal(f.hub.liveSessions().length, 0);
  });
}

test('over Remote the same frames go through a watch and commands', async t => {
  const f = await fixture(t, BridgeHub), node = new Node('phone'), stop = new AbortController(), frames = watchFrames(f.hub, 'phone', [stop.signal]), seen = [];
  const { value: hello } = await frames.next();
  assert.deepEqual(hello, { v: 1, node: f.hub.node.id });
  const link = node.link(hello.node, frame => setImmediate(() => { try { takeFrames(f.hub, { node: 'phone', frames: [JSON.parse(JSON.stringify(frame))] }); } catch { /* the link is gone */ } }));
  const pumping = (async () => { for await (const { frames: batch } of { [Symbol.asyncIterator]: () => frames }) for (const frame of batch) link.receive(JSON.parse(JSON.stringify(frame))); })();
  node.subscribe(`${f.hub.node.id}/s/${f.key}`, {}, entries => seen.push(...entries.map(([, event]) => event.type)));
  await settle(); f.emit([delta('hi')]); await settle();
  assert.deepEqual(seen.filter(type => !type.startsWith('host.')), ['user.message', 'assistant.delta']);
  stop.abort(); await pumping; await settle();
  assert.equal(f.hub.node.links.size, 0);
  assert.throws(() => takeFrames(f.hub, { node: 'phone', frames: [] }), { code: 'link-lost' });
});

test('leaving a Remote link nothing comes over does not wait for a frame', async t => {
  const f = await fixture(t, BridgeHub), frames = watchFrames(f.hub, 'phone');
  await frames.next(); await frames.next();
  const waiting = frames.next(); await settle();
  await frames.return(); await waiting;
  assert.equal(f.hub.node.links.size, 0);
});

test('host relays neighbour hive, talk and room feeds to a linked desktop UI client while blocking private session feeds', async t => {
  const f = await fixture(t, HostHub, { peers: [] });
  await f.hub.rooms.ready;

  // Phone's local bridge publishes hive (with phone: true), talk, a room, and a private session feed.
  const phoneBridge = new Node('phone-bridge');
  phoneBridge.feed('hive').append({
    here: { id: 'phone-1', name: 'Pixel', phone: true, agents: [{ id: 'dsh', label: 'DSH' }], sessions: [] },
  }, { k: 'here', x: 'here' });
  phoneBridge.feed('hive').append({ room: 'r-phone', title: 'phone work', nodes: ['phone-1'] }, { k: 'r/r-phone', x: 'r/r-phone' });
  phoneBridge.feed('t/r-phone').append({ id: '1.phone-1.1', at: [1, 'phone-1'], time: 1, by: 'you', open: { title: 'phone work', cwd: '/phone' } });
  phoneBridge.feed('talk').append({ time: 2, from: 'dsh/1', to: 'claude/1', kind: 'note', text: 'hello from phone' });
  phoneBridge.feed('s/dsh/1').append({ type: 'user.message', text: 'private chat' });

  // Phone app links phoneBridge <-> desktop agent-host over the channel.
  // Deliberately permissive relay proves desktop's own hub.node enforces the no-private-chat relay fence.
  const phoneRelay = client(f.hub, serveHost);
  await phoneRelay.link();
  let bridgeUp = true;
  const linkA = phoneBridge.link(phoneRelay.node.id, frame => {
    const copy = JSON.parse(JSON.stringify(frame));
    setImmediate(() => bridgeUp && linkB.receive(copy));
  });
  const linkB = phoneRelay.node.link(phoneBridge.id, frame => {
    const copy = JSON.parse(JSON.stringify(frame));
    setImmediate(() => bridgeUp && linkA.receive(copy));
  });
  t.after(() => { bridgeUp = false; linkA.down(); linkB.down(); phoneRelay.drop(); });

  // Desktop UI links to its own agent-host over the channel and subscribes to the phone neighbour.
  const desktopUi = client(f.hub, serveHost);
  t.after(() => desktopUi.drop());
  await desktopUi.link();
  await settle();
  assert.equal(desktopUi.node.reaches('phone-bridge'), true);

  const hiveEntries = [], talkEntries = [], roomEntries = [], privateEntries = [];
  let privateGone = false;
  desktopUi.node.subscribe('phone-bridge/hive', {}, entries => hiveEntries.push(...entries.map(([, body]) => body)));
  desktopUi.node.subscribe('phone-bridge/talk', {}, entries => talkEntries.push(...entries.map(([, body]) => body)));
  desktopUi.node.subscribe('phone-bridge/t/r-phone', {}, entries => roomEntries.push(...entries.map(([, body]) => body)));
  desktopUi.node.subscribe('phone-bridge/s/dsh/1', {}, entries => privateEntries.push(...entries), { onGone: () => { privateGone = true; } });
  await settle();

  assert.equal(hiveEntries.find(e => e.here)?.here.id, 'phone-1');
  assert.equal(hiveEntries.find(e => e.here)?.here.phone, true);
  assert.equal(talkEntries[0]?.text, 'hello from phone');
  assert.equal(roomEntries[0]?.open?.title, 'phone work');
  assert.deepEqual(privateEntries, []);
  assert.equal(privateGone, true, 'hub.node must never relay another host\'s private s/* feed');

  // Desktop UI can open a cross-device room targeting the discovered phone agent.
  const opened = await desktopUi.request('room-open', { text: 'check phone', agents: ['claude', 'dsh@phone-1'], cwd: '/work' });
  assert.equal(opened.ok, true, JSON.stringify(opened));
  assert.ok(opened.result.room);
});

test('phone runtime sets here.phone on its hive feed while desktop omits it', async t => {
  const prev = process.env.DSH_GO_RUNTIME_ROOT;
  try {
    process.env.DSH_GO_RUNTIME_ROOT = '/fixture-phone';
    const phone = await fixture(t, BridgeHub, { peers: [] });
    await phone.hub.rooms.ready;
    phone.hub.rooms.look();
    await new Promise(resolve => setTimeout(resolve, 200));
    const phoneHere = [...phone.hub.node.feed('hive').entries.values()].map(([, body]) => body).find(body => body.here)?.here;
    assert.equal(phoneHere?.phone, true);

    delete process.env.DSH_GO_RUNTIME_ROOT;
    const desktop = await fixture(t, HostHub, { peers: [] });
    await desktop.hub.rooms.ready;
    desktop.hub.rooms.look();
    await new Promise(resolve => setTimeout(resolve, 200));
    const desktopHere = [...desktop.hub.node.feed('hive').entries.values()].map(([, body]) => body).find(body => body.here)?.here;
    assert.equal(desktopHere?.phone, undefined);
  } finally {
    if (prev === undefined) delete process.env.DSH_GO_RUNTIME_ROOT;
    else process.env.DSH_GO_RUNTIME_ROOT = prev;
  }
});
