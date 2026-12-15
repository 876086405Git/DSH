// ask_dsh: an agent the hub runs reaches DSH through the lent stdio MCP server,
// handed over directly by the bridge's own hub or found in ask.json by the
// separate agent host. A scripted session controller stands in for DSH.
import assert from 'node:assert/strict';
import { spawn } from 'node:child_process';
import { EventEmitter, once } from 'node:events';
import { existsSync, mkdirSync, mkdtempSync, readFileSync, rmSync, statSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { createInterface } from 'node:readline';
import { test } from 'node:test';
import { askDsh, createDshAsk } from '../bridge/dsh-go-bridge/lib/agents/dsh-ask.js';
import { AgentHub } from '../agent-host/lib/agents/hub.js';
import { AgentHub as BridgeHub } from '../bridge/dsh-go-bridge/lib/agents/hub.js';
import { dshMcpServers as mcpServers } from '../agent-host/lib/agents/dsh-ask.js';

const reply = text => ({ type: 'event', event: { type: 'assistant/message', data: { message: { content: [{ type: 'thinking', text: 'hmm' }, { type: 'text', text }] } } } });
const ended = (seq, kind = 'completed', message) => ({ type: 'turn/end', seq, data: { reason: { kind, ...(message ? { error: { message } } : {}) } } });
const idle = (cursor, text) => ({ reason: 'idle', state: { cursor }, output: { records: text === undefined ? [] : [reply(text)] } });
const never = signal => new Promise((_, reject) => signal.addEventListener('abort', () => reject(signal.reason)));

// `ends` are turn/end events; a page only shows those up to the request's throughSeq.
function controller(waits, ends = []) {
  const calls = [];
  let created = 0;
  return {
    calls,
    status: { cursor: 4, running: false, queue: [], pendingInput: [] },
    async events(request) { return { records: ends.filter(event => event.seq <= request.throughSeq).map(event => ({ type: 'event', event })) }; },
    async create(request) { calls.push(['create', request]); return { sessionId: `s${++created}` }; },
    async state() { return this.status; },
    async prompt(request) { calls.push(['prompt', request.sessionId, request.content[0].text]); this.requestId = request.requestId; return { accepted: true }; },
    async wait(request) { calls.push(['wait', request.afterSeq]); return waits.shift(); },
    async cancel(request) { calls.push(['cancel', request.sessionId]); },
    async updateQueue(request) { calls.push(['remove', request.itemId]); },
  };
}

const ask = (dsh, prompt, sessionId) => askDsh(dsh, { prompt, sessionId, cwd: '/w' }, new AbortController().signal);

test('askDsh runs one turn in a new session and returns the final reply', async () => {
  const dsh = controller([
    { reason: 'timeout', state: { cursor: 4 }, output: { records: [] } },
    idle(5), // queued, no turn yet
    { reason: 'idle', state: { cursor: 9 }, output: { records: [reply('42'), reply('earlier')] } },
  ], [ended(2), ended(9)]);
  assert.deepEqual(await ask(dsh, 'six times seven?'), { sessionId: 's1', reason: 'idle', text: '42' });
  assert.deepEqual(dsh.calls, [['create', { cwd: '/w' }], ['prompt', 's1', 'six times seven?'], ['wait', 4], ['wait', 4], ['wait', 4]]);
});

test('a turn that ends in an error fails, even after a partial reply', async () => {
  const bare = controller([idle(8)], [ended(7, 'error', 'no model')]);
  assert.deepEqual(await ask(bare, 'hi'), { sessionId: 's1', reason: 'failed', text: 'no model' });
  const partial = controller([idle(8, 'half an answer')], [ended(7, 'error', 'context overflow')]);
  assert.deepEqual(await ask(partial, 'hi'), { sessionId: 's1', reason: 'failed', text: 'context overflow' });
});

test('the turn ending is read at the wait cursor, not past it', async () => {
  // The next turn already failed when the ending is read; this one completed.
  const dsh = controller([idle(8, 'done')], [ended(7), ended(11, 'error', 'later')]);
  assert.deepEqual(await ask(dsh, 'hi'), { sessionId: 's1', reason: 'idle', text: 'done' });
});

test('an empty prompt only waits; a busy session takes no new prompt', async () => {
  const dsh = controller([{ reason: 'input-required', state: { cursor: 5 }, output: { records: [] } }]);
  dsh.status = { cursor: 4, running: true, queue: [], pendingInput: ['approval'] };
  assert.deepEqual(await ask(dsh, '', 's7'), { sessionId: 's7', reason: 'input-required', text: '' });
  await assert.rejects(ask(dsh, 'another task', 's7'), { code: 'dsh-session-busy' });
  assert.deepEqual(dsh.calls, [['wait', 4]]);
});

test('an abandoned ask withdraws its queued prompt, or stops its running turn', async () => {
  const run = async queued => {
    const dsh = controller([]);
    dsh.wait = async (_request, signal) => never(signal);
    const abort = new AbortController();
    const asking = askDsh(dsh, { prompt: 'long job', sessionId: 's1' }, abort.signal);
    setImmediate(() => {
      if (queued) dsh.status = { ...dsh.status, queue: [{ id: 'other', rpcId: 'x' }, { id: 'mine', rpcId: dsh.requestId }] };
      abort.abort();
    });
    await assert.rejects(asking);
    return dsh.calls.at(-1);
  };
  assert.deepEqual(await run(true), ['remove', 'mine']);
  assert.deepEqual(await run(false), ['cancel', 's1']);
});

/** What the MCP server is started with: where the endpoint is told, whose calls these are. */
function lent({ args: [, file, key, cwd] }) {
  return { ...JSON.parse(readFileSync(file, 'utf8')), key, cwd };
}

async function localAsk(entry, prompt, sessionId) {
  const { url, token, key, cwd } = lent(entry);
  const response = await fetch(url, {
    method: 'POST',
    headers: { authorization: `Bearer ${token}` },
    body: JSON.stringify({ prompt, sessionId, key, cwd }),
  });
  return { status: response.status, body: await response.json() };
}

function dshHome(t) {
  const previous = process.env.DSH_HOME, home = mkdtempSync(join(tmpdir(), 'ask-discovery-'));
  process.env.DSH_HOME = home;
  const services = [];
  t.after(async () => {
    for (const service of services.reverse()) await service.close();
    if (previous === undefined) delete process.env.DSH_HOME;
    else process.env.DSH_HOME = previous;
    rmSync(home, { recursive: true, force: true });
  });
  return { home, file: join(home, 'dsh-go', 'ask.json'), async start(dsh, options) {
    const service = createDshAsk(() => dsh, options);
    services.push(service);
    await service.publish();
    return service;
  } };
}

const mcpEntry = async (cwd, key) => (await mcpServers(cwd, key))[0];

test('ask discovery is private, and closing an older service retains its replacement', async t => {
  const f = dshHome(t);
  mkdirSync(join(f.home, 'dsh-go'));
  writeFileSync(f.file, '{}', { mode: 0o644 });
  const first = await f.start(controller([]));
  const original = JSON.parse(readFileSync(f.file, 'utf8'));
  assert.deepEqual(Object.keys(original).sort(), ['token', 'url']);
  assert.match(original.url, /^http:\/\/127\.0\.0\.1:\d+\/ask$/);
  assert.equal(typeof original.token, 'string');
  if (process.platform !== 'win32') assert.equal(statSync(f.file).mode & 0o777, 0o600);
  const second = await f.start(controller([]));
  const replacement = readFileSync(f.file, 'utf8');
  assert.notEqual(JSON.parse(replacement).token, original.token);
  await first.close();
  assert.equal(readFileSync(f.file, 'utf8'), replacement);
  await second.close();
  assert.equal(existsSync(f.file), false);
});

test('only sessions opened after DSH appears borrow its MCP server', async t => {
  const f = dshHome(t), hosts = [];
  const backend = { id: 'codex', async open(_target, host) {
    const sessionId = `s${hosts.push(host)}`;
    return { ref: { sessionId }, status: 'idle', history: async () => [], subscribe: () => () => {}, async dispose() {} };
  } };
  const hub = new AgentHub({ dataRoot: f.home, maxLive: 4, mcpServers,
    load: async () => ({ claudeBackend: { id: 'claude' }, codexBackend: backend, ACP_PRESETS: [] }) });
  t.after(() => hub.dispose());
  const create = { backendId: 'codex', target: { kind: 'create', cwd: f.home } };
  await hub.start(create);
  assert.deepEqual(hosts[0].mcpServers, []);
  const service = await f.start(controller([]));
  await hub.start(create);
  assert.deepEqual(hosts[1].mcpServers.map(server => server.name), ['dsh']);
  const { key, cwd, token } = lent(hosts[1].mcpServers[0]);
  assert.equal(cwd, f.home);
  assert.equal(typeof key, 'string');
  // Claude Code may get servers on its command line, which is no place for a token.
  assert(!JSON.stringify(hosts[1].mcpServers).includes(token));
  await service.close();
  writeFileSync(f.file, '{unfinished');
  await hub.start(create);
  assert.deepEqual(hosts[2].mcpServers, []);
});

function mcpClient(entry, t) {
  const child = spawn(entry.command, entry.args, { env: { ...process.env, ...entry.env }, stdio: ['pipe', 'pipe', 'inherit'] });
  t.after(() => child.kill());
  const replies = new Map();
  createInterface({ input: child.stdout }).on('line', line => { const m = JSON.parse(line); replies.get(m.id)?.(m); });
  const call = (id, method, params) => new Promise(resolve => {
    replies.set(id, resolve);
    child.stdin.write(`${JSON.stringify({ jsonrpc: '2.0', id, method, params })}\n`);
  });
  return { child, call };
}

function longTask(t) {
  let elapsed = 0;
  t.mock.method(performance, 'now', () => elapsed);
  const dsh = controller([], [ended(9), ended(20, 'error', 'later turn')]);
  let complete = false;
  dsh.finish = () => { complete = true; dsh.status = { ...dsh.status, cursor: 10, running: false }; };
  dsh.wait = async request => {
    dsh.calls.push(['wait', request.afterSeq]);
    if (!complete) {
      elapsed += Math.min(request.timeoutMs, 200 - elapsed);
      if (elapsed >= 200) dsh.finish();
    }
    return complete ? idle(10, request.afterSeq < 8 ? 'finished during the gap' : undefined)
      : { reason: 'timeout', state: { cursor: 5 }, output: { records: [] } };
  };
  const events = dsh.events;
  dsh.events = async request => { dsh.calls.push(['events', request.throughSeq]); return events(request); };
  return dsh;
}

test('empty continuation retains its cursor and cancellation target until a terminal reply', async t => {
  const dsh = longTask(t);
  await dshHome(t).start(dsh, { maxWaitMs: 25 });
  const entry = await mcpEntry('/w', 'scope-a');
  const first = await localAsk(entry, 'long job');
  dsh.finish();
  const next = await localAsk(entry, '', first.body.sessionId);
  assert.deepEqual(next, { status: 200, body: { sessionId: 's1', reason: 'idle', text: 'finished during the gap' } });
  assert.equal(first.body.reason, 'still-running');
  assert.deepEqual(dsh.calls.filter(call => call[0] === 'events'), [['events', 10]]);
  assert.equal((await localAsk(entry, '', 's1')).body.text, '');
  assert.deepEqual(dsh.calls.filter(call => call[0] === 'wait').slice(-2), [['wait', 4], ['wait', 10]]);
  assert.equal(dsh.calls.filter(call => call[0] === 'prompt').length, 1);
  assert.deepEqual(dsh.calls.filter(call => ['cancel', 'remove'].includes(call[0])), []);
  // Cancelling during the first state read withdraws only a previously submitted question.
  for (const continuing of [false, true]) {
    const stopped = controller([]), abort = new AbortController();
    stopped.state = async (_request, signal) => {
      stopped.calls.push(['state']);
      if (stopped.calls.length === 1) return never(signal);
      return { queue: [{ id: 'queued', rpcId: 'original-input' }] };
    };
    const waiting = askDsh(stopped, { prompt: continuing ? '' : 'new question', sessionId: 's1' }, abort.signal, {
      pending: continuing ? { sessionId: 's1', cursor: 4, requestId: 'original-input' } : undefined,
    });
    queueMicrotask(() => abort.abort());
    await assert.rejects(waiting, { name: 'AbortError' });
    assert.deepEqual(stopped.calls, continuing ? [['state'], ['state'], ['remove', 'queued']] : [['state']]);
  }
});

test('a scope serializes its calls and keeps its DSH session independently of other scopes', async t => {
  const dsh = controller(Array.from({ length: 5 }, (_, i) => idle(8 + i * 4, `reply ${i}`)), [8, 12, 16, 20, 24].map(seq => ended(seq)));
  await dshHome(t).start(dsh);
  const first = await mcpEntry('/a', 'scope-a');
  const [one, two] = await Promise.all([localAsk(first, 'one'), localAsk(first, 'two')]);
  assert.deepEqual([one.body, two.body].map(body => [body.sessionId, body.text]), [['s1', 'reply 0'], ['s1', 'reply 1']]);
  assert.equal((await localAsk(first, 'explicit', 'chosen')).body.sessionId, 'chosen');
  const continued = await mcpEntry('/a', 'scope-a');
  assert.equal((await localAsk(continued, 'same scope')).body.sessionId, 'chosen');
  const other = await mcpEntry('/b', 'scope-b');
  assert.equal((await localAsk(other, 'other agent')).body.sessionId, 's2');
  assert.deepEqual(dsh.calls.filter(call => call[0] === 'prompt').map(call => call[1]), ['s1', 's1', 'chosen', 'chosen', 's2']);
});

test('the bridge lends its MCP server directly; it answers through the loopback endpoint, which wants its token', async t => {
  const dsh = controller([idle(6, 'done')], [ended(6)]);
  const service = await dshHome(t).start(dsh);
  const entry = await service.server('/project', 'scope-p');
  assert.equal(entry.env, undefined);
  assert.equal(entry.name, 'dsh');
  assert.equal((await fetch(lent(entry).url, { method: 'POST', body: '{}' })).status, 404);

  const { child, call } = mcpClient(entry, t);
  assert.equal((await call(1, 'initialize', { protocolVersion: '2025-11-25', capabilities: {} })).result.serverInfo.name, 'dsh');
  assert.deepEqual((await call(2, 'tools/list', {})).result.tools.map(tool => tool.name), ['ask_dsh']);
  const result = (await call(3, 'tools/call', { name: 'ask_dsh', arguments: { prompt: 'finish it' }, _meta: { progressToken: 0 } })).result;
  assert.equal(result.content[0].text, 'done\n\n(DSH session_id: s1)');
  assert.deepEqual(dsh.calls[0], ['create', { cwd: '/project' }]);
  assert.equal((await call(4, 'server/discover', {})).error.code, -32601);

  // Closing its input (the agent exiting) drops an outstanding call and withdraws the DSH work.
  dsh.wait = async (_request, signal) => never(signal);
  const asked = new Promise(resolve => {
    const prompt = dsh.prompt;
    dsh.prompt = async request => { const accepted = await prompt.call(dsh, request); resolve(); return accepted; };
  });
  child.stdin.write(`${JSON.stringify({ jsonrpc: '2.0', id: 5, method: 'tools/call', params: { name: 'ask_dsh', arguments: { prompt: 'slow' } } })}\n`);
  await asked;
  const exited = new Promise(resolve => child.once('exit', resolve));
  child.stdin.end();
  await exited;
  for (let i = 0; i < 100 && dsh.calls.at(-1)[0] !== 'cancel'; i++) await new Promise(resolve => setTimeout(resolve, 10));
  assert.deepEqual(dsh.calls.at(-1), ['cancel', 's1']);
});

for (const [where, Hub, lend] of [
  ['the agent host, through ask.json,', AgentHub, () => mcpServers],
  ['the bridge, directly,', BridgeHub, service => async (cwd, key) => [await service.server(cwd, key)]],
]) test(`an ACP agent on ${where} waits twice through the real MCP and returns DSH output to the hub`, { timeout: 10_000 }, async t => {
  const dir = mkdtempSync(join(tmpdir(), 'ask-acp-chain-')), agent = join(dir, 'agent.cjs');
  writeFileSync(agent, String.raw`
const { spawn } = require('node:child_process');
const { once } = require('node:events');
const { createInterface } = require('node:readline');
const send = m => process.stdout.write(JSON.stringify({ jsonrpc: '2.0', ...m }) + '\n');
let child, closed, stopping, seq = 0, toolCalls = 0;
const replies = new Map();
const rpc = (method, params) => new Promise(resolve => {
  if (method === 'tools/call') toolCalls++;
  const id = ++seq; replies.set(id, resolve);
  child.stdin.write(JSON.stringify({ jsonrpc: '2.0', id, method, params }) + '\n');
});
const stop = () => stopping ??= (async () => {
  if (!child) return;
  const kill = setTimeout(() => child.kill('SIGKILL'), 1000);
  child.stdin.end();
  try { return await closed; } finally { clearTimeout(kill); }
})();
const input = createInterface({ input: process.stdin });
input.once('close', () => void stop());
process.once('SIGTERM', () => void stop().finally(() => process.exit()));
process.once('exit', () => child?.kill());
input.on('line', async line => {
  const m = JSON.parse(line);
  if (m.method === 'initialize') return send({ id: m.id, result: { protocolVersion: 1, agentCapabilities: {} } });
  if (m.method === 'session/new') {
    const entry = m.params.mcpServers.find(server => server.name === 'dsh');
    child = spawn(entry.command, entry.args, { env: { ...process.env, ...Object.fromEntries(entry.env.map(({ name, value }) => [name, value])) }, stdio: ['pipe', 'pipe', 'inherit'] });
    closed = once(child, 'close');
    createInterface({ input: child.stdout }).on('line', line => { const m = JSON.parse(line); replies.get(m.id)?.(m.result); });
    await rpc('initialize', { protocolVersion: '2025-11-25', capabilities: {} });
    return send({ id: m.id, result: { sessionId: 'chain' } });
  }
  if (m.method === 'session/prompt') {
    const first = await rpc('tools/call', { name: 'ask_dsh', arguments: { prompt: m.params.prompt[0].text } });
    const session_id = first.content[0].text.match(/session_id (\S+)/)[1];
    const second = await rpc('tools/call', { name: 'ask_dsh', arguments: { session_id, prompt: '' } });
    const exit = await stop();
    send({ method: 'session/update', params: { sessionId: 'chain', update: { sessionUpdate: 'agent_message_chunk', content: { type: 'text', text: JSON.stringify({ first, second, exit, toolCalls, pid: process.pid }) } } } });
    send({ id: m.id, result: { stopReason: 'end_turn' } });
  }
});
`);
  const real = await import('../agent-host/lib/vendor/agent-backends/agent-backends.mjs');
  const dsh = longTask(t), state = dsh.state.bind(dsh);
  let reads = 0;
  // Finish at the second call's state boundary, independent of subprocess notification timing.
  dsh.state = async () => { if (++reads === 2) dsh.finish(); return state(); };
  const service = await dshHome(t).start(dsh, { maxWaitMs: 25 });
  const hub = new Hub({ dataRoot: dir, mcpServers: lend(service),
    load: async () => ({ ...real, ACP_PRESETS: [{ key: 'chain', label: 'Chain', command: process.execPath, args: [agent] }] }) });
  try {
    const key = await hub.start({ backendId: 'acp:chain', target: { kind: 'create', cwd: dir } });
    const events = [], bus = new EventEmitter(), finished = once(bus, 'end', { signal: t.signal });
    hub.attach(key, frame => { for (const event of frame.events ?? []) { events.push(event); if (event.type === 'turn.end') bus.emit('end', event); } });
    assert.deepEqual(await hub.submit(key, { text: 'long job', clientMessageId: 'ask-chain-once' }), { accepted: true });
    assert.deepEqual((await finished)[0].reason, { kind: 'completed' });
    const result = JSON.parse(events.find(event => event.type === 'assistant.message').blocks[0].text);
    assert.notEqual(result.first.isError, true); assert.match(result.first.content[0].text, /still working/);
    assert.notEqual(result.second.isError, true); assert.match(result.second.content[0].text, /finished during the gap/);
    assert.deepEqual(result.exit, [0, null]);
    assert.equal(result.toolCalls, 2);
    assert.equal(dsh.calls.filter(call => call[0] === 'create').length, 1);
    assert.equal(dsh.calls.filter(call => call[0] === 'prompt').length, 1);
    assert.deepEqual(dsh.calls.filter(call => call[0] === 'wait'), [['wait', 4], ['wait', 4]]);
    assert.deepEqual(dsh.calls.filter(call => ['cancel', 'remove'].includes(call[0])), []);
    assert.equal(events.filter(event => event.type === 'user.message').length, 1);
    await hub.close(key);
    assert.throws(() => process.kill(result.pid, 0), { code: 'ESRCH' });
  } finally {
    await hub.dispose(); await service.close(); rmSync(dir, { recursive: true, force: true });
  }
});
