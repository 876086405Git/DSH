// What a session waits for the person to decide, shown in the hive and answerable from it: an
// external agent on a host (Claude and Codex ask the same way; ACP agents, DSH on a computer among
// them, only permissions), and DSH's own sessions on a phone (dsh-peer.js). Fake agents only.
import assert from 'node:assert/strict';
import { mkdtempSync, rmSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { test } from 'node:test';
import { setTimeout as sleep } from 'node:timers/promises';
import { createAgentCommands, runAgentCommand } from '../agent-host/lib/agents/commands.js';
import { AgentHub } from '../agent-host/lib/agents/hub.js';
import { Peers } from '../agent-host/lib/agents/peers.js';
import { mountDshPeer } from '../bridge/dsh-go-bridge/lib/agents/dsh-peer.js';

const tick = () => new Promise(resolve => setImmediate(resolve));

// ── external agents ─────────────────────────────────────────────────────────

/** Backends whose sessions do what the test makes them do; what the host tells them is kept in `told`. */
function fakeModule(told) {
  const sessions = [];
  const backend = (id, label) => ({
    id, descriptor: { label }, detect: async () => ({ installed: true, auth: 'ok', version: '1.0.0' }),
    async open(target) {
      const listeners = new Set(), sessionId = `s${sessions.length + 1}`;
      const emit = batch => { for (const listener of listeners) listener(batch); };
      const session = {
        ref: { backendId: id, sessionId }, cwd: target.cwd, status: 'idle', emit,
        capabilities: {
          native: {},
          // As the real backends do: the decision settles the request, and the session goes on.
          permissions: { respond(requestId, decision) { told.push(['permission', requestId, decision]); session.status = 'running'; emit([{ type: 'permission.settled', requestId, outcome: 'allowed' }]); } },
          questions: { respond(requestId, answers) { told.push(['question', requestId, answers]); session.status = 'running'; emit([{ type: 'question.settled', requestId }]); }, cancel() {} },
        },
        history: async () => [], subscribe(listener) { listeners.add(listener); return () => listeners.delete(listener); },
        submit: async () => ({ accepted: true }), cancel: async () => ({ outcome: 'confirmed' }), dispose: async () => { session.status = 'disposed'; emit([{ type: 'session.status', status: 'disposed' }]); },
      };
      sessions.push(session);
      return session;
    },
  });
  return { sessions, module: { claudeBackend: backend('claude', 'Claude Code'), codexBackend: backend('codex', 'Codex'), ACP_PRESETS: [], createAcpBackend: spec => backend(`acp:${spec.key}`, spec.label), useClaudeSdkModule() {}, closeAllCodexHubs() {} } };
}

async function host(t) {
  const dataRoot = mkdtempSync(join(tmpdir(), 'hive-asks-')), told = [], fake = fakeModule(told);
  const hub = new AgentHub({ dataRoot, load: async () => fake.module, peers: [] });
  t.after(async () => { await hub.dispose().catch(() => {}); rmSync(dataRoot, { recursive: true, force: true, maxRetries: 5, retryDelay: 100 }); });
  const open = async backendId => {
    const key = await hub.start({ backendId, target: { kind: 'create', cwd: '/work' } });
    return { key, session: fake.sessions.at(-1) };
  };
  const asks = async key => (await hub.peers.around()).sessions.find(session => session.key === key).asks ?? [];
  return { hub, told, open, asks, commands: createAgentCommands(hub) };
}

const bash = { requestId: 'p1', toolName: 'Bash', callId: 'c1', title: 'Claude wants to run a command', command: 'npm test', input: { command: 'npm test' }, options: [{ id: 'allow-once', kind: 'allow-once' }, { id: 'allow-always', kind: 'allow-always', label: 'Always allow npm' }, { id: 'reject', kind: 'reject' }] };

test('a permission shows what it wants to do and the options the agent gives; the first answer counts', async t => {
  const f = await host(t), { key, session } = await f.open('claude');
  assert.deepEqual(await f.asks(key), []);
  session.status = 'requires-action';
  session.emit([{ type: 'permission.request', request: bash }]);
  assert.deepEqual(await f.asks(key), [{
    id: 'p1', kind: 'permission', title: 'Claude wants to run a command', text: 'npm test', free: false,
    options: [{ id: 'allow-once', label: 'Allow', kind: 'allow-once' }, { id: 'allow-always', label: 'Always allow npm', kind: 'allow-always' }, { id: 'reject', label: 'Reject', kind: 'reject' }],
  }]);
  assert.equal((await f.hub.peers.around()).sessions.find(row => row.key === key).waiting, true);

  // Two people answer at once: the second finds nothing to answer, and nobody is told off.
  const [first, second] = await Promise.all([f.hub.answerAsk(key, 'p1', { option: 'allow-always' }), f.hub.answerAsk(key, 'p1', { option: 'reject' })]);
  assert.deepEqual([first, second], [{}, { already: true }]);
  assert.deepEqual(f.told, [['permission', 'p1', { kind: 'allow-always', optionId: 'allow-always' }]]);
  assert.deepEqual(await f.asks(key), []);
  assert.deepEqual(await f.hub.answerAsk(key, 'p1', { option: 'allow-once' }), { already: true });
});

test('allowing once, refusing with a word, and an option the agent did not give', async t => {
  const f = await host(t), { key, session } = await f.open('codex');
  const request = id => ({ ...bash, requestId: id, options: [{ id: 'accept', kind: 'allow-once', label: 'Yes' }, { id: 'no', kind: 'reject', label: 'No' }] });
  session.emit([{ type: 'permission.request', request: request('p1') }, { type: 'permission.request', request: request('p2') }]);
  assert.deepEqual((await f.asks(key)).map(({ id }) => id), ['p1', 'p2']);
  await assert.rejects(f.hub.answerAsk(key, 'p1', { text: 'sure' }), /option is not one/);
  await assert.rejects(f.hub.answerAsk(key, 'p1', { option: 'yolo' }), /option is not one/);
  assert.equal((await runAgentCommand(f.commands, { op: 'ask-answer', key, ask: 'p1', option: 'yolo' })).error.code, 'bad-request');
  assert.equal((await runAgentCommand(f.commands, { op: 'ask-answer', key })).error.code, 'bad-request');
  await f.hub.answerAsk(key, 'p1', { option: 'accept' });
  await f.hub.answerAsk(key, 'p2', { option: 'no', text: 'use the other folder' });
  assert.deepEqual(f.told, [['permission', 'p1', { kind: 'allow-once' }], ['permission', 'p2', { kind: 'reject', message: 'use the other folder' }]]);
});

test('a question with parts is asked one part at a time, and may take the person\'s own words', async t => {
  const f = await host(t), { key, session } = await f.open('claude');
  session.emit([{ type: 'question.request', request: { requestId: 'q1', questions: [
    { header: 'Branch', question: 'Which branch do I build on?', options: [{ label: 'main' }, { label: 'dev', description: 'the busy one' }] },
    { question: 'And what should the commit say, in as many words as you like?', options: [{ label: 'fix' }], hideCustomInput: true },
    { question: 'Anything else I should know before I start?', options: [] },
  ] } }]);
  const seen = async () => (await f.asks(key)).map(({ id, kind, title, text, options, free }) => ({ id, kind, title, text, options: options.map(({ id, label, kind }) => `${id}:${label}:${kind}`), free }));
  assert.deepEqual(await seen(), [{ id: 'q1#0', kind: 'question', title: 'Branch', text: 'Which branch do I build on?', options: ['0:main:choice', '1:dev:choice'], free: true }]);

  assert.deepEqual(await f.hub.answerAsk(key, 'q1#0', { option: '1' }), {});
  assert.deepEqual(await f.hub.answerAsk(key, 'q1#0', { option: '0' }), { already: true }, 'a part answered is not asked again');
  const next = await seen();
  assert.deepEqual([next[0].id, next[0].title, next[0].free], ['q1#1', 'And what should the commit say, in as many words as you lik…', false]);
  await assert.rejects(f.hub.answerAsk(key, 'q1#1', { text: 'my words' }), /takes no words/);
  assert.deepEqual(f.told, [], 'the agent hears nothing until the last part');
  await f.hub.answerAsk(key, 'q1#1', { option: '0' });
  assert.deepEqual((await f.asks(key)).map(({ id, free, options }) => [id, free, options.length]), [['q1#2', true, 0]]);
  await assert.rejects(f.hub.answerAsk(key, 'q1#2', {}), /option or text/);
  await f.hub.answerAsk(key, 'q1#2', { text: 'mind the lockfile' });
  assert.deepEqual(f.told, [['question', 'q1', { answers: [{ selected: ['dev'] }, { selected: ['fix'] }, { selected: [], custom: 'mind the lockfile' }] }]]);
  assert.deepEqual(await f.asks(key), []);
});

test('a single question keeps the request\'s own id and may be answered in words', async t => {
  const f = await host(t), { key, session } = await f.open('codex');
  session.emit([{ type: 'question.request', request: { requestId: 'q9', questions: [{ question: 'Which one?', options: [{ label: 'a' }, { label: 'b' }] }] } }]);
  assert.deepEqual((await f.asks(key)).map(({ id, title }) => [id, title]), [['q9', 'Which one?']]);
  await f.hub.answerAsk(key, 'q9', { text: 'neither: c' });
  assert.deepEqual(f.told, [['question', 'q9', { answers: [{ selected: [], custom: 'neither: c' }] }]]);
});

test('a sign-in question cannot be answered from the hive, and is not shown as one', async t => {
  const f = await host(t), { key, session } = await f.open('claude');
  session.status = 'requires-action';
  session.emit([{ type: 'question.request', request: { requestId: 'q1', questions: [{ question: 'Paste the key', secret: true, options: [] }] } }]);
  const row = (await f.hub.peers.around()).sessions.find(each => each.key === key);
  assert.deepEqual([row.waiting, row.asks], [true, undefined]);
});

test('an ask answered in the agent\'s own conversation, or by the companion, is gone from the hive', async t => {
  const f = await host(t), { key, session } = await f.open('claude');
  session.emit([{ type: 'permission.request', request: bash }, { type: 'question.request', request: { requestId: 'q1', questions: [{ question: 'Sure?', options: [{ label: 'yes' }] }] } }]);
  assert.equal((await f.asks(key)).length, 2);
  f.hub.respondPermission(key, 'p1', { kind: 'allow-once' }); // what the chat of the app does
  assert.deepEqual((await f.asks(key)).map(({ id }) => id), ['q1']);
  f.hub.answerQuestion(key, 'q1', { answers: [{ selected: ['yes'] }] });
  assert.deepEqual(await f.asks(key), []);
  assert.deepEqual(await f.hub.answerAsk(key, 'q1', { option: '0' }), { already: true });
  assert.equal(f.told.length, 2, 'and the agent was told once each');
});

test('the end of the turn, a stopped session and a session that is gone take their asks with them', async t => {
  const f = await host(t), a = await f.open('claude'), b = await f.open('codex');
  for (const { session } of [a, b]) session.emit([{ type: 'permission.request', request: bash }]);
  a.session.emit([{ type: 'turn.end', turn: 1, reason: { kind: 'aborted' } }]);
  assert.deepEqual(await f.asks(a.key), []);
  assert.deepEqual(await f.hub.answerAsk(a.key, 'p1', { option: 'allow-once' }), { already: true });
  // A subagent's turn ends without ending the main one's wait.
  b.session.emit([{ type: 'turn.end', turn: 2, parentCallId: 'sub' }]);
  assert.equal((await f.asks(b.key)).length, 1);
  await f.hub.close(b.key);
  assert.deepEqual(await f.hub.answerAsk(b.key, 'p1', { option: 'allow-once' }), { already: true });
  assert.deepEqual(f.told, []);
});

test('an ACP agent such as DSH on a computer asks permissions with its own option ids', async t => {
  const f = await host(t), { key, session } = await f.open('acp:dsh');
  session.emit([{ type: 'permission.request', request: { requestId: 'edit:1', toolName: 'Edit src/app.ts', callId: 'edit', displayName: 'Edit src/app.ts', command: 'src/app.ts\n+ new line', options: [{ id: 'proceed', kind: 'allow-once', label: 'Allow' }, { id: 'proceed-always', kind: 'allow-always', label: 'Allow for this session' }, { id: 'cancel', kind: 'reject', label: 'Reject' }] } }]);
  const [ask] = await f.asks(key);
  assert.deepEqual([ask.title, ask.text, ask.options.map(({ id }) => id)], ['Edit src/app.ts', 'src/app.ts\n+ new line', ['proceed', 'proceed-always', 'cancel']]);
  await f.hub.answerAsk(key, 'edit:1', { option: 'proceed-always' });
  assert.deepEqual(f.told, [['permission', 'edit:1', { kind: 'allow-always', optionId: 'proceed-always' }]]);
});

test('the host puts asks in its hive feed, and takes them out again; a host without any says nothing new', async t => {
  const f = await host(t), { key, session } = await f.open('claude'), quiet = await f.open('codex');
  const latest = async () => {
    await sleep(300); // the hive is told once things settle
    return [...f.hub.node.feed('hive').entries.values()].map(([, body]) => body.here).filter(Boolean).at(-1).sessions;
  };
  session.emit([{ type: 'permission.request', request: bash }]);
  const rows = await latest();
  assert.deepEqual(rows.find(row => row.key === key).asks.map(({ id }) => id), ['p1']);
  assert.equal(rows.find(row => row.key === key).waiting, true);
  assert.equal('asks' in rows.find(row => row.key === quiet.key), false);
  await f.hub.answerAsk(key, 'p1', { option: 'reject' });
  assert.equal('asks' in (await latest()).find(row => row.key === key), false);
});

// ── DSH's own sessions, on a phone ──────────────────────────────────────────

/** A context with the two things dsh-peer.js uses of the engine: handlers in a chain, and agents. */
function engine() {
  const chains = new Map(), agents = new Map(), spoken = [];
  const ctx = {
    on(name, handler, first) { const chain = chains.get(name) ?? chains.set(name, []).get(name); chain[first ? 'unshift' : 'push'](handler); return () => chain.splice(chain.indexOf(handler), 1); },
    get: name => (name === 'agents' ? { get: id => agents.get(id), list: () => [...agents.values()] } : undefined),
    // Each handler gets the request and the rest of the chain, and the last has an answer for when nobody does.
    waterfall(name, request, fallback) {
      const run = index => { const handler = chains.get(name)?.[index]; return handler ? handler(request, () => run(index + 1)) : fallback(); };
      return run(0);
    },
    event: (name, ...args) => { for (const handler of chains.get(name) ?? []) handler(...args); },
  };
  const agent = (id, origin = 'user') => {
    const made = { status: 'running', ctx: { plugin() {} }, session: { id, header: { cwd: '/phone', origin }, snapshotEvents: () => [] } };
    agents.set(id, made);
    return made;
  };
  return { ctx, agent, spoken };
}

function phone() {
  const e = engine(), looks = [];
  const dsh = mountDshPeer(e.ctx, { getPeers: () => undefined, wanted: () => true });
  dsh.use({ asking: () => looks.push(1), knows: () => false });
  const peers = new Peers([dsh.driver]);
  const rows = async () => (await peers.around()).sessions;
  return { ...e, dsh, looks, rows, peers, asks: async () => (await rows())[0]?.asks ?? [] };
}
const never = () => new Promise(() => {});

test('DSH on a phone: an approval waits in the chain, shows what the tool does, and the hive may allow it', async t => {
  const p = phone(), agent = p.agent('s1');
  p.ctx.event('session/event', agent.session, { type: 'tool/call', data: { callId: 'c1', name: 'bash', arguments: '{"command":"rm build -rf"}' } });
  // Below this one, the app's clients go on waiting.
  p.ctx.on('approval/request', never);
  assert.deepEqual(await p.asks(), []);
  const again = p.ctx.waterfall('approval/request', { agent, toolName: 'bash', callId: 'c1', reason: 'delete the build folder', signal: new AbortController().signal }, () => 'unavailable');
  assert.deepEqual(await p.asks(), [{ id: 'r1', kind: 'permission', title: 'bash', text: 'rm build -rf', free: false, options: [{ id: 'allowed-once', label: 'Allow', kind: 'allow-once' }, { id: 'rejected', label: 'Reject', kind: 'reject' }] }]);
  assert.equal((await p.rows())[0].waiting, true);
  assert.ok(p.looks.length > 0, 'the hive is told');
  assert.deepEqual(await Promise.all([p.dsh.driver.answer('dsh/s1', 'r1', { option: 'allowed-once' }), p.dsh.driver.answer('dsh/s1', 'r1', { option: 'rejected' })]), [{}, { already: true }]);
  assert.equal(await again, 'allowed-once');
  assert.deepEqual(await p.asks(), []);
});

test('DSH on a phone: the app answers first, or the turn is cancelled, and the ask goes with it', async t => {
  const p = phone(), agent = p.agent('s1');
  const answered = Promise.withResolvers();
  p.ctx.on('approval/request', () => answered.promise);
  const cancel = new AbortController();
  const first = p.ctx.waterfall('approval/request', { agent, toolName: 'edit', signal: new AbortController().signal }, () => 'unavailable');
  const second = p.ctx.waterfall('approval/request', { agent, toolName: 'write', signal: cancel.signal }, () => 'unavailable');
  assert.deepEqual((await p.asks()).map(({ title }) => title), ['edit', 'write']);
  answered.resolve('rejected');
  assert.equal(await first, 'rejected');
  assert.equal(await second, 'rejected');
  assert.deepEqual(await p.asks(), []);
  assert.deepEqual(await p.dsh.driver.answer('dsh/s1', 'r1', { option: 'allowed-once' }), { already: true });
});

test('DSH on a phone: a request its turn withdrew, and a turn that ends, take their asks away', async t => {
  const p = phone(), agent = p.agent('s1'), cancel = new AbortController();
  p.ctx.on('approval/request', never);
  p.ctx.waterfall('approval/request', { agent, toolName: 'a', signal: cancel.signal }, () => 'unavailable').catch(() => {});
  p.ctx.waterfall('approval/request', { agent, toolName: 'b', signal: new AbortController().signal }, () => 'unavailable').catch(() => {});
  assert.equal((await p.asks()).length, 2);
  cancel.abort();
  assert.deepEqual((await p.asks()).map(({ title }) => title), ['b']);
  p.ctx.event('session/event', agent.session, { type: 'turn/end', data: { reason: { kind: 'completed' } } });
  assert.deepEqual(await p.asks(), []);
});

test('DSH on a phone: its questions come one part at a time and are answered in the engine\'s own shape', async t => {
  const p = phone(), agent = p.agent('s1');
  p.ctx.on('user-questions/request', never);
  const result = p.ctx.waterfall('user-questions/request', { agent, signal: new AbortController().signal, questions: [
    { id: 'q-a', header: 'Plan', question: 'Go ahead with the plan?', detail: 'Step one, step two.', options: [{ label: 'Go' }, { label: 'Keep planning' }], intent: { kind: 'plan-review', approve: 'Go' } },
    { id: 'q-b', question: 'Name the branch', options: [] },
  ] }, () => ({ answers: [] }));
  const [ask] = await p.asks();
  assert.deepEqual([ask.id, ask.kind, ask.title, ask.text, ask.free], ['r1#0', 'question', 'Plan', 'Go ahead with the plan?\n\nStep one, step two.', true]);
  await p.dsh.driver.answer('dsh/s1', 'r1#0', { option: '0' });
  assert.deepEqual((await p.asks()).map(({ id, title }) => [id, title]), [['r1#1', 'Name the branch']]);
  await p.dsh.driver.answer('dsh/s1', 'r1#1', { text: 'feature/hive-asks' });
  assert.deepEqual(await result, { answers: [{ id: 'q-a', selected: ['Go'] }, { id: 'q-b', selected: [], custom: 'feature/hive-asks' }] });
  assert.deepEqual(await p.asks(), []);
});

test('DSH on a phone: a subagent, the companion and a host nobody else is on pass straight through', async t => {
  const p = phone(), sub = p.agent('sub', 'subagent');
  p.ctx.on('approval/request', () => 'allowed-once');
  assert.equal(await p.ctx.waterfall('approval/request', { agent: sub, toolName: 'x', signal: new AbortController().signal }, () => 'unavailable'), 'allowed-once');
  assert.deepEqual(await p.rows(), [], 'a subagent is not listed, and asks nothing of the person here');

  const alone = engine(), dsh = mountDshPeer(alone.ctx, { getPeers: () => undefined, wanted: () => false });
  alone.ctx.on('approval/request', () => 'rejected');
  assert.equal(await alone.ctx.waterfall('approval/request', { agent: alone.agent('s1'), toolName: 'x', signal: new AbortController().signal }, () => 'unavailable'), 'rejected');
  assert.deepEqual(dsh.driver.sessions(), [{ key: 'dsh/s1', agent: 'dsh', label: 'DSH', title: null, cwd: '/phone', busy: true, mode: 'default' }], 'no asks field without asks');
});
