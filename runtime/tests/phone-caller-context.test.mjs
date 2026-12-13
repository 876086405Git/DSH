// Real locked batch/pipeline/MCP client, shared stdio connection, and real Agents.
// PTC binding fixtures and a real Node worker cover nested attribution separately.
// DSH_PREFIX=<prepared patched prefix> node --test runtime/tests/phone-caller-context.test.mjs
import test from 'node:test';
import assert from 'node:assert/strict';
import { mkdtempSync, readFileSync, rmSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join, resolve } from 'node:path';
import { fileURLToPath, pathToFileURL } from 'node:url';

if (!process.env.DSH_PREFIX) throw new Error('Set DSH_PREFIX to the prepared patched runtime');
const base = join(resolve(process.env.DSH_PREFIX), 'node_modules/@deepseek-ai');
const load = name => import(pathToFileURL(join(base, name, 'lib/index.js')));
const { Context } = await load('cordis');
const { PtcToolRegistry } = await load('dsh-tool-registry-ptc');
const { PtcInspectableValue } = await load('dsh-ptc-runtime');
const { executeToolBatch, NativeToolRegistry, ToolExecutionPipeline, ToolStep } =
  await import(pathToFileURL(join(base, 'dsh-tools/lib/pipeline.js')));
let serial = 0;

async function fixture(t, { enabled = true, supported = true, lifecycle = false, reconnect = false, extra = [], toolCallTimeoutMs } = {}) {
  const ctx = new Context();
  t.after(() => ctx.fiber.dispose());
  for (const name of ['dsh-session-data-persisted', 'dsh-session-store', 'dsh-session-projection', 'dsh-agent', 'dsh-llm',
    'dsh-tools', 'dsh-system-prompt', 'dsh-mcp-resources']) await ctx.plugin((await load(name)).default);
  await ctx.plugin((await load('dsh-agent-loop')).AgentLoop);
  await ctx.plugin(await load('dsh-mcp-client'), {
    serverName: 'phone', transport: 'stdio', command: process.execPath,
    args: [fileURLToPath(new URL('./fixtures/phone-caller-mcp.mjs', import.meta.url)), lifecycle ? 'lifecycle' : supported ? 'supported' : 'legacy', ...extra],
    dshGoPhoneCaller: enabled, failOnStartupError: true,
    ...(toolCallTimeoutMs === undefined ? {} : { toolCallTimeoutMs }),
    reconnect: reconnect ? { enabled: true, initialDelayMs: 10, maxDelayMs: 50, maxAttempts: 100 } : { enabled: false },
  });
  const native = ctx.tools;
  const root = new NativeToolRegistry();
  const removeNative = ctx.tools.setRoot(root);
  const pipeline = new ToolExecutionPipeline(ctx, { get(name, scope, toolStep) {
    const entry = root.get(name, scope);
    return entry !== undefined && (toolStep?.declares(entry) ?? true) ? entry : undefined;
  } });
  const ptc = () => {
    removeNative();
    new PtcToolRegistry(ctx, { name: 'run_code', host: 'bound' }).mountRoot();
    return { execute: input => ctx.tools.execute(input) };
  };
  const create = async () => (await ctx.agents.create({ sessionId: `phone-caller-${++serial}` })).agent;
  const run = async (agent, turn = 1, args = {}, log = true, executor = native) => {
    const id = `phone-call-${++serial}`;
    const ptc = executor !== native;
    const batch = await executor.execute({
      calls: [{ id, name: ptc ? 'run_code' : 'mcp__phone__screen', arguments: JSON.stringify(
        ptc ? { code: 'fixture invokes the SDK binding', description: 'Caller propagation fixture' } : args) }],
      ...(agent === undefined ? {} : { agent, toolStep: ToolStep.capture(ctx.tools, agent) }),
      ...(log ? { log: { turn, step: 1 } } : {}), signal: new AbortController().signal,
    });
    const result = batch.results[0].result;
    assert.equal(result.isError, false, JSON.stringify(result));
    const text = ptc ? result.value.logs.join('') : result.value.content[0].text;
    return { id, ...JSON.parse(text) };
  };
  // An unowned query of the peer's records; undefined while no connection can answer.
  const probe = async () => { try { return await run(undefined, 1, {}, false); } catch { return undefined; } };
  return { ctx, create, run, native, pipeline, ptc, probe };
}

async function until(read, done, what) {
  const deadline = Date.now() + 10_000;
  for (;;) {
    const value = await read();
    if (value !== undefined && done(value)) return value;
    if (Date.now() > deadline) assert.fail(`timed out waiting for ${what}`);
    await new Promise(resolve => setTimeout(resolve, 10));
  }
}

function marker(t) {
  const dir = mkdtempSync(join(tmpdir(), 'phone-run-end-'));
  t.after(() => rmSync(dir, { recursive: true, force: true }));
  return join(dir, 'first-end');
}

test('shared MCP client keeps two Agents and each turn separate, arguments cannot replace caller', async t => {
  const f = await fixture(t), a = await f.create(), b = await f.create();
  const forged = { sessionId: b.session.id, phoneCaller: { sessionId: b.session.id, runId: 'forged' } };
  const [one, other] = await Promise.all([f.run(a, 1, forged), f.run(b)]);
  assert.equal(one.caller.sessionId, a.session.id);
  assert.equal(other.caller.sessionId, b.session.id);
  assert.notEqual(one.caller.runId, other.caller.runId);
  assert.equal(one.caller.callId, one.id);
  assert.deepEqual(one.args, forged);
  const same = await f.run(a, 1), next = await f.run(a, 2);
  assert.equal(same.caller.runId, one.caller.runId);
  assert.notEqual(next.caller.runId, one.caller.runId);
});

test('direct task start records the host caller and skipped calls never acquire it', async t => {
  const f = await fixture(t), a = await f.create(), starts = [], results = [];
  a.ctx.on('session/event', (subject, event) => {
    if (subject !== a.session) return;
    if (event.type === 'tool/call') starts.push(event);
    if (event.type === 'tool/result') results.push(event);
  });
  const call = { id: 'same', name: 'mcp__phone__task', arguments: '{"goal":"fixture","phoneRunId":"forged","dispatchSeq":999}' };
  const execute = (turn, signal) => f.native.execute({ agent: a, calls: [call], log: { turn, step: 1 }, signal });
  for (const [turn, id] of [[1, 'same'], [2, 'same'], [2, 'other']]) {
    call.id = id;
    const batch = await execute(turn, new AbortController().signal);
    const peer = JSON.parse(batch.results[0].result.value.content[0].text);
    assert.equal(starts.at(-1).data.phoneRunId, peer.caller.runId);
    assert.equal(peer.caller.dispatchSeq, starts.at(-1).seq);
    assert.equal('dispatchSeq' in starts.at(-1).data, false);
    assert.equal(peer.args.dispatchSeq, 999, 'model arguments stay separate from private attribution');
    assert.notEqual(peer.args.phoneRunId, peer.caller.runId);
    assert.deepEqual(results.at(-1).sourceEventSeqs, [starts.at(-1).seq]);
  }
  assert.equal(starts[0].seq, 0, 'the first durable call is a valid dispatch identity');
  assert.notEqual(starts[0].data.phoneRunId, starts[1].data.phoneRunId);
  assert.equal(starts[1].data.phoneRunId, starts[2].data.phoneRunId);
  assert.notEqual(starts[1].data.callId, starts[2].data.callId);
  let upload;
  f.ctx.provide('deepseekLlmApiExtensions', { registerHeader() {}, register: (name, contributor) => {
    assert.equal(name, 'dsh_session_log');
    upload = contributor;
  } });
  const { SessionLogDeepSeekService } = await load('dsh-session-log-deepseek');
  await f.ctx.plugin(SessionLogDeepSeekService, { enabled: { get: () => true }, maxBytes: 65536 });
  const publicCalls = (await upload.prepare({ sessionId: a.session.id, hostname: 'api.deepseek.com' })).value.events.filter(e => e.type === 'tool/call');
  assert.equal(publicCalls.length, 3);
  for (const [i, entry] of publicCalls.entries()) {
    const { phoneRunId, ...expected } = starts[i].data;
    assert.equal(typeof phoneRunId, 'string');
    assert.deepEqual(entry.data, expected);
    assert.equal(a.session.eventAt(starts[i].seq).data.phoneRunId, phoneRunId);
  }
  await execute(3, AbortSignal.abort());
  assert.equal(starts.length, 4);
  assert.equal('phoneRunId' in starts.at(-1).data, false);
  await f.run(a, 4);
  assert.equal('phoneRunId' in starts.at(-1).data, false);
});

for (const implementation of ['native', 'batch module']) test(`each direct task keeps its own durable sequence across exclusive group boundaries: ${implementation}`, async t => {
  const f = await fixture(t), a = await f.create(), starts = [], results = [];
  a.ctx.on('session/event', (subject, event) => {
    if (subject !== a.session) return;
    if (event.type === 'tool/call') starts.push(event);
    if (event.type === 'tool/result') results.push(event);
  });
  const calls = ['task', 'screen', 'task'].map(name => ({
    id: 'same', name: `mcp__phone__${name}`, arguments: '{"goal":"same","dispatchSeq":999}',
  }));
  const input = { agent: a, calls, log: { turn: 1, step: 1 }, signal: new AbortController().signal };
  const batch = implementation === 'native' ? await f.native.execute(input)
    : await executeToolBatch(input, f.pipeline);
  const peers = batch.results.map(({ result }) => {
    assert.equal(result.isError, false);
    return JSON.parse(result.value.content[0].text);
  });
  assert.deepEqual(starts.map(event => event.seq), [0, 2, 4]);
  assert.deepEqual(peers.map(peer => peer.caller.dispatchSeq), [0, undefined, 4]);
  assert.equal(new Set(peers.map(peer => peer.caller.runId)).size, 1);
  for (const [index, result] of results.entries()) {
    assert.deepEqual(result.sourceEventSeqs, [starts[index].seq]);
    assert.equal('dispatchSeq' in starts[index].data, false);
    assert.deepEqual(peers[index].args, { goal: 'same', dispatchSeq: 999 });
  }
});

test('identical overlapping task calls retain their own sequence when prepare completes in reverse order', async t => {
  const f = await fixture(t), a = await f.create(), starts = [];
  a.ctx.on('session/event', (subject, event) => {
    if (subject === a.session && event.type === 'tool/call') starts.push(event);
  });
  const entered = Promise.withResolvers(), release = Promise.withResolvers();
  let first = true;
  f.ctx.on('tools/pre-execute', async (_input, next) => {
    if (first) { first = false; entered.resolve(); await release.promise; }
    return next();
  });
  const execute = () => f.native.execute({ agent: a,
    calls: [{ id: 'same', name: 'mcp__phone__task', arguments: '{"goal":"same"}' }],
    log: { turn: 1, step: 1 }, signal: new AbortController().signal,
  });
  const earlier = execute();
  await entered.promise;
  try {
    const later = await execute();
    release.resolve();
    const old = await earlier;
    const peers = [old, later].map(batch => JSON.parse(batch.results[0].result.value.content[0].text));
    assert.deepEqual(starts.map(event => event.seq), [0, 1]);
    assert.deepEqual(peers.map(peer => peer.caller.dispatchSeq), [0, 1]);
    const [{ dispatchSeq: oldSeq, ...oldCaller }, { dispatchSeq: newSeq, ...newCaller }] = peers.map(peer => peer.caller);
    assert.deepEqual(oldCaller, newCaller, 'all pre-existing caller fields are deliberately identical');
    assert.notEqual(oldSeq, newSeq);
    assert.deepEqual(peers[0].args, peers[1].args);
  } finally { release.resolve(); }
});

test('a task cancelled in prepare cannot donate its sequence to the next identical dispatch', async t => {
  const f = await fixture(t), a = await f.create(), starts = [], results = [];
  a.ctx.on('session/event', (subject, event) => {
    if (subject !== a.session) return;
    if (event.type === 'tool/call') starts.push(event);
    if (event.type === 'tool/result') results.push(event);
  });
  const entered = Promise.withResolvers(), release = Promise.withResolvers();
  let first = true, dispatched = 0;
  f.ctx.on('tools/pre-execute', async (_input, next) => {
    if (first) { first = false; entered.resolve(); await release.promise; }
    return next();
  });
  f.ctx.on('tools/execute', async (_exec, next) => { dispatched++; return next(); });
  const execute = signal => f.native.execute({ agent: a,
    calls: [{ id: 'same', name: 'mcp__phone__task', arguments: '{"goal":"same"}' }],
    log: { turn: 1, step: 1 }, signal,
  });
  const abort = new AbortController(), earlier = execute(abort.signal);
  await entered.promise;
  abort.abort(); release.resolve();
  const old = await earlier;
  assert.equal(old.results[0].result.isError, true);
  assert.equal(dispatched, 0);
  const later = await execute(new AbortController().signal);
  assert.equal(later.results[0].result.isError, false);
  assert.equal(dispatched, 1);
  assert.deepEqual(starts.map(event => event.seq), [0, 2]);
  assert.deepEqual(results.map(event => event.sourceEventSeqs), [[0], [2]]);
  const peer = JSON.parse(later.results[0].result.value.content[0].text);
  assert.equal(peer.caller.dispatchSeq, 2);
});

test('a delayed call keeps its admitted turn while a later turn completes', async t => {
  const f = await fixture(t), a = await f.create();
  const entered = Promise.withResolvers(), release = Promise.withResolvers();
  let first = true;
  f.ctx.on('tools/pre-execute', async (_input, next) => {
    if (first) { first = false; entered.resolve(); await release.promise; }
    return next();
  });
  const old = f.run(a, 1);
  await entered.promise;
  try {
    const next = await f.run(a, 2);
    release.resolve();
    const previous = await old;
    assert.notEqual(previous.caller.runId, next.caller.runId);
    assert.equal((await f.run(a, 1)).caller.runId, previous.caller.runId);
  } finally { release.resolve(); }
});

test('PTC inherits the outer caller through the real nested binding, with its own cancellation signal', async t => {
  const f = await fixture(t), a = await f.create();
  f.ctx.provide('workingDirectory', { ensure: async () => process.cwd() });
  f.ctx.provide('ptcRuntime', {
    language: 'typescript', programFormat: 'function-body',
    resolve: request => ({ ...request, cwd: process.cwd(), timeoutMs: null }),
    async run(request) {
      const value = await request.bindings[0].functions.mcp__phone__screen({
        phoneCaller: { sessionId: 'forged', runId: 'forged' },
      });
      assert.ok(value instanceof PtcInspectableValue);
      return { output: [{ type: 'text', text: value.text }] };
    },
    release() {},
  });
  const starts = [];
  a.ctx.on('session/event', (subject, event) => {
    if (subject === a.session && event.type === 'tool/call') starts.push(event.data);
  });
  const native = await f.run(a, 1);
  const ptc = await f.run(a, 1, {}, true, f.ptc());
  assert.equal(ptc.caller.sessionId, a.session.id);
  assert.equal(ptc.caller.runId, native.caller.runId);
  assert.equal(ptc.caller.callId, `${ptc.id}:ptc:1`);
  assert.equal(ptc.caller.dispatchSeq, undefined);
  assert.equal(native.caller.dispatchSeq, undefined);
  assert.equal(starts.at(-1).name, 'run_code');
  assert.equal('phoneRunId' in starts.at(-1), false);
});

test('a nested PTC task has no direct durable dispatch sequence', async t => {
  const f = await fixture(t), a = await f.create();
  f.ctx.provide('workingDirectory', { ensure: async () => process.cwd() });
  f.ctx.provide('ptcRuntime', {
    language: 'typescript', programFormat: 'function-body', resolve: request => ({ ...request, cwd: process.cwd(), timeoutMs: null }),
    async run(request) {
      const value = await request.bindings[0].functions.mcp__phone__task({ goal: 'nested', dispatchSeq: 999 });
      assert.ok(value instanceof PtcInspectableValue);
      return { output: [{ type: 'text', text: value.text }] };
    },
    release() {},
  });
  const peer = await f.run(a, 1, {}, true, f.ptc());
  assert.equal(peer.caller.dispatchSeq, undefined);
  assert.equal(peer.caller.callId, `${peer.id}:ptc:1`);
  assert.equal(peer.args.dispatchSeq, 999);
});

async function nodeRuntime(f) {
  for (const [name, config] of [
    ['dsh-fs-local', { cwd: process.cwd() }],
    ['dsh-subprocess-local'], ['dsh-sandbox-local'],
    ['dsh-working-directory', { defaultDirectory: process.cwd() }],
    ['dsh-sandbox-policy', { mode: 'danger-full-access', workspaceRoot: process.cwd() }],
    ['dsh-ptc-runtime-node', { executionMode: 'per-call', maxOldGenerationSizeMb: 96 }],
  ]) await f.ctx.plugin((await load(name)).default, config);
  return f.ptc();
}

function runProgram(f, executor, agent, code, signal = new AbortController().signal) {
  return executor.execute({ agent, toolStep: ToolStep.capture(f.ctx.tools, agent),
    calls: [{ id: `phone-node-${++serial}`, name: 'run_code', arguments: JSON.stringify({ code, description: 'Caller propagation' }) }],
    log: { turn: 1, step: 1 }, signal,
  });
}

test('real Node PTC preserves parent target and host caller through its program binding', async t => {
  const f = await fixture(t, { lifecycle: true });
  const executor = await nodeRuntime(f), a = await f.create(), executions = [];
  f.ctx.on('tools/execute', async (exec, next) => { executions.push(exec); return next(); });
  const batch = await runProgram(f, executor, a,
    'console.log((await tools.mcp__phone__task({goal: "nested", dispatchSeq: 999})).content[0].text)');
  const result = batch.results[0].result;
  assert.equal(result.isError, false, JSON.stringify(result));
  const peer = JSON.parse(result.value.logs.join(''));
  const outer = executions.find(exec => exec.name === 'run_code');
  const nested = executions.find(exec => exec.name === 'mcp__phone__task');
  assert.ok(outer && nested);
  assert.deepEqual(Object.keys(nested.parent).sort(), ['host', 'token']);
  assert.equal(nested.parent.token, outer.token);
  assert.equal(nested.parent.host, outer.host);
  assert.equal(nested.toolStep, outer.toolStep);
  assert.notEqual(nested.signal, outer.signal);
  assert.equal(peer.caller.runId, outer.phoneCaller.runId);
  assert.equal(peer.caller.sessionId, a.session.id);
  assert.equal(peer.caller.runLifecycle, 1);
  assert.equal(peer.caller.dispatchSeq, undefined);
  assert.equal(peer.args.dispatchSeq, 999);
});

test('cancelling real Node PTC aborts the nested binding and keeps the next run usable', async t => {
  const f = await fixture(t), executor = await nodeRuntime(f), a = await f.create();
  const entered = Promise.withResolvers(), aborted = Promise.withResolvers();
  let nestedSignal;
  const remove = f.ctx.on('tools/execute', async (exec, next) => {
    if (exec.name === 'mcp__phone__screen') {
      nestedSignal = exec.signal;
      exec.signal.addEventListener('abort', () => aborted.resolve(), { once: true });
      entered.resolve();
      await aborted.promise;
    }
    return next();
  });
  const controller = new AbortController();
  const pending = runProgram(f, executor, a, 'await tools.mcp__phone__screen({})', controller.signal);
  await Promise.race([entered.promise, pending.then(result => assert.fail(JSON.stringify(result)))]);
  assert.notEqual(nestedSignal, controller.signal);
  controller.abort();
  await aborted.promise;
  assert.equal((await pending).results[0].result.isError, true);
  remove();
  const resumed = await runProgram(f, executor, a, 'console.log((await tools.mcp__phone__screen({})).content[0].text)');
  assert.equal(resumed.results[0].result.isError, false, JSON.stringify(resumed));
  assert.equal(JSON.parse(resumed.results[0].result.value.logs.join('')).caller.sessionId, a.session.id);
});

test('direct task without host logging or private negotiation keeps legacy metadata', async t => {
  for (const options of [{}, { enabled: false }, { supported: false }]) {
    const f = await fixture(t, options), a = await f.create();
    for (const log of [undefined, { turn: 1, step: 1 }]) {
      if (log !== undefined && options.enabled !== false && options.supported !== false) continue;
      const batch = await f.native.execute({ agent: a,
        calls: [{ id: 'same', name: 'mcp__phone__task', arguments: '{}' }],
        ...(log === undefined ? {} : { log }), signal: new AbortController().signal,
      });
      assert.equal(batch.results[0].result.isError, false);
      assert.equal(JSON.parse(batch.results[0].result.value.content[0].text).caller, null);
    }
  }
});

test('no host Agent/log, no opt-in, or old server capability preserves legacy wire', async t => {
  const f = await fixture(t), a = await f.create();
  assert.equal((await f.run(a, 1, {}, false)).caller, null);
  assert.equal((await f.run(undefined, 1, {}, false)).caller, null);
  for (const options of [{ enabled: false }, { supported: false }]) {
    const old = await fixture(t, options);
    assert.equal((await old.run(await old.create())).caller, null);
  }
});


test('actual session end reaches managed MCP as a private ACK request with captured identity', async t => {
  const f = await fixture(t, { lifecycle: true });
  const a = await f.create(), b = await f.create();
  const first = await f.run(a, 1), second = await f.run(b, 4);
  assert.equal(first.caller.runLifecycle, 1);
  assert.equal(second.caller.runLifecycle, 1);
  a.session.append('turn/end', { turn: 1, reason: { kind: 'completed' } });
  // The real Session event and MCP transport are async. Barrier through the peer's
  // tool handler observes recorded requests; an unowned query cannot manufacture a run.
  let ends;
  const deadline = Date.now() + 5_000;
  do {
    ends = (await f.run(undefined, 1, {}, false)).ends;
    if (ends.length === 0) await new Promise(resolve => setTimeout(resolve, 5));
  } while (ends.length === 0 && Date.now() < deadline);
  assert.deepEqual(ends, [{ v: 1, sessionId: a.session.id, runId: first.caller.runId, completion: 'completed' }]);
  a.session.append('turn/end', { turn: 1, reason: { kind: 'error', error: { message: 'must not leak', code: 'UNKNOWN' } } });
  b.session.append('turn/end', { turn: 4, reason: { kind: 'aborted', reason: 'must not leak' } });
  do {
    ends = (await f.run(undefined, 1, {}, false)).ends;
    if (ends.length < 2) await new Promise(resolve => setTimeout(resolve, 5));
  } while (ends.length < 2 && Date.now() < deadline);
  assert.deepEqual(ends, [
    { v: 1, sessionId: a.session.id, runId: first.caller.runId, completion: 'completed' },
    { v: 1, sessionId: b.session.id, runId: second.caller.runId, completion: 'other' },
  ]);
});

// Native keys a run by launch, not connection, so a replacement relay connection reaches the same task.
test('an end whose calls used a retired connection reaches the replacement connection', async t => {
  const f = await fixture(t, { lifecycle: true, reconnect: true }), a = await f.create();
  const call = await f.run(a, 1);
  const retired = await f.run(undefined, 1, { exit: true }, false);
  assert.equal(retired.pid, call.pid);
  await until(f.probe, value => value.pid !== retired.pid, 'a replacement connection');
  a.session.append('turn/end', { turn: 1, reason: { kind: 'completed' } });
  const { ends } = await until(f.probe, value => value.ends.length > 0, 'the end on the replacement');
  assert.deepEqual(ends, [{ v: 1, sessionId: a.session.id, runId: call.caller.runId, completion: 'completed' }]);
});

test('an end lost before its ACK is kept and delivered once on the next connection', async t => {
  const f = await fixture(t, { lifecycle: true, reconnect: true, extra: [`--first-end=exit:${marker(t)}`] });
  const a = await f.create(), call = await f.run(a, 1);
  a.session.append('turn/end', { turn: 1, reason: { kind: 'aborted', reason: 'must not leak' } });
  const delivered = await until(f.probe, value => value.ends.length > 0, 'the retained end');
  assert.notEqual(delivered.pid, call.pid);
  const expected = [{ v: 1, sessionId: a.session.id, runId: call.caller.runId, completion: 'other' }];
  assert.deepEqual(delivered.ends, expected);
  await f.run(a, 2); // A later phone call flushes only ends that are still unacknowledged.
  a.session.append('turn/end', { turn: 1, reason: { kind: 'completed' } });
  assert.deepEqual((await f.probe()).ends, expected);
});

test('an accepted tool call is not replayed when its response transport is lost', async t => {
  const record = marker(t);
  const f = await fixture(t, { lifecycle: true, reconnect: true, extra: [`--accepted-call=${record}`] });
  const a = await f.create();
  const batch = await f.native.execute({ agent: a,
    calls: [{ id: 'accepted-call', name: 'mcp__phone__task', arguments: '{"goal":"accepted-once"}' }],
    log: { turn: 1, step: 1 }, signal: new AbortController().signal,
  });
  assert.equal(batch.results[0].result.isError, true);
  const accepted = readFileSync(record, 'utf8').trim().split('\n').map(line => JSON.parse(line));
  assert.equal(accepted.length, 1);
  const replacement = await until(f.probe, value => value.pid !== accepted[0].pid, 'replacement after accepted call');
  assert.notEqual(replacement.pid, accepted[0].pid);
  a.session.append('turn/end', { turn: 1, reason: { kind: 'error', error: { message: 'lost response' } } });
  const ended = await until(f.probe, value => value.ends.length === 1, 'retirement of accepted work');
  assert.equal(ended.ends[0].completion, 'other');
  assert.equal(readFileSync(record, 'utf8').trim().split('\n').length, 1, 'only run ends may be retried');
});

test('a recreated real Agent with the same session id owns a fresh run epoch', async t => {
  const f = await fixture(t, { lifecycle: true });
  const sessionId = `phone-recreated-${++serial}`;
  const original = await f.ctx.agents.create({ sessionId });
  const first = await f.run(original.agent, 1);
  original.agent.session.append('turn/end', { turn: 1, reason: { kind: 'completed' } });
  await until(f.probe, value => value.ends.length === 1, 'original run end');
  await original.dispose();
  const restored = await f.ctx.agents.create({ sessionId });
  const next = await f.run(restored.agent, 1);
  assert.equal(next.caller.sessionId, first.caller.sessionId);
  assert.notEqual(next.caller.runId, first.caller.runId);
  restored.agent.session.append('turn/end', { turn: 1, reason: { kind: 'completed' } });
  const result = await until(f.probe, value => value.ends.length === 2, 'fresh Agent run end');
  assert.deepEqual(result.ends.map(end => end.runId), [first.caller.runId, next.caller.runId]);
});

test('more than 256 pending runs do not impose an unrelated host admission cap', async t => {
  const f = await fixture(t, { lifecycle: true }), a = await f.create(), runs = [];
  for (let turn = 1; turn <= 257; turn++) {
    const call = await f.run(a, turn);
    assert.equal(call.caller.runLifecycle, 1);
    runs.push(call.caller.runId);
  }
  assert.equal(new Set(runs).size, 257);
  for (let turn = 1; turn <= 257; turn++) a.session.append('turn/end', { turn, reason: { kind: 'completed' } });
  const retired = await until(f.probe, value => value.ends.length === 257, 'every admitted run end');
  assert.deepEqual(retired.ends.map(end => end.runId).sort(), runs.sort());
  assert.equal((await f.run(a, 258)).caller.runLifecycle, 1);
});

test('a dropped end is retried on the same live connection without another owned call', async t => {
  const f = await fixture(t, { lifecycle: true, reconnect: false, toolCallTimeoutMs: 5_000,
    extra: [`--first-end=drop:${marker(t)}`] });
  const a = await f.create(), first = await f.run(a, 1);
  assert.equal(first.caller?.runLifecycle, 1);
  // Only the host timer is virtual. The child peer and stdio are real; unowned probes
  // cannot invoke onPhoneCall or flush retained ends.
  const realSetTimeout = globalThis.setTimeout, realClearTimeout = globalThis.clearTimeout;
  const probe = async () => {
    let watchdog;
    try {
      return await Promise.race([f.probe(), new Promise((_, reject) => {
        watchdog = realSetTimeout(() => reject(new Error('real stdio probe stalled')), 10_000);
      })]);
    } finally { realClearTimeout(watchdog); }
  };
  t.mock.timers.enable({ apis: ['setTimeout'] });
  const barrier = async done => {
    const deadline = Date.now() + 10_000;
    for (;;) {
      const value = await probe();
      if (value !== undefined && done(value)) return value;
      if (Date.now() >= deadline) assert.fail('stdio barrier did not observe the expected end state');
    }
  };
  try {
    a.session.append('turn/end', { turn: 1, reason: { kind: 'completed' } });
    const expected = { v: 1, sessionId: a.session.id, runId: first.caller.runId, completion: 'completed' };
    const dropped = await barrier(value => value.dropped.length === 1);
    assert.equal(dropped.pid, first.pid);
    assert.deepEqual(dropped.dropped, [expected]);
    assert.deepEqual(dropped.ends, []);
    t.mock.timers.tick(5_000); // Actual SDK RequestTimeout, not a simulated request rejection.
    await probe(); // Drain the rejection microtask before advancing the retry delay.
    t.mock.timers.tick(1_000);
    const delivered = await barrier(value => value.ends.length === 1);
    assert.equal(delivered.pid, first.pid);
    assert.deepEqual(delivered.ends, [expected]);
    t.mock.timers.tick(6_000);
    const acked = await probe();
    assert.deepEqual(acked.ends, [expected], 'ACK must retire the retry, not duplicate the end');
    assert.deepEqual(acked.dropped, [expected]);
  } finally {
    t.mock.timers.reset();
  }
});

test('disposing a plugin cancels its pending same-connection end retry', async t => {
  const f = await fixture(t, { lifecycle: true, toolCallTimeoutMs: 5_000,
    extra: [`--first-end=drop:${marker(t)}`] });
  const a = await f.create();
  const first = await f.run(a, 1);
  assert.equal(first.caller?.runLifecycle, 1);
  const realSetTimeout = globalThis.setTimeout, realClearTimeout = globalThis.clearTimeout;
  const bounded = async promise => {
    let watchdog;
    try {
      return await Promise.race([promise, new Promise((_, reject) => {
        watchdog = realSetTimeout(() => reject(new Error('real stdio/disposal stalled')), 10_000);
      })]);
    } finally { realClearTimeout(watchdog); }
  };
  t.mock.timers.enable({ apis: ['setTimeout'] });
  const fakeSetTimeout = globalThis.setTimeout, fakeClearTimeout = globalThis.clearTimeout;
  const retries = [], cleared = new Set();
  const set = t.mock.method(globalThis, 'setTimeout', (callback, ms, ...args) => {
    const handle = fakeSetTimeout(callback, ms, ...args);
    if (ms === 1_000) retries.push(handle);
    return handle;
  });
  const clear = t.mock.method(globalThis, 'clearTimeout', handle => {
    cleared.add(handle);
    return fakeClearTimeout(handle);
  });
  try {
    a.session.append('turn/end', { turn: 1, reason: { kind: 'completed' } });
    const deadline = Date.now() + 10_000;
    for (;;) {
      const value = await bounded(f.probe());
      if (value?.dropped.length === 1) break;
      if (Date.now() >= deadline) assert.fail('peer did not receive the first end');
    }
    t.mock.timers.tick(5_000);
    await bounded(f.probe());
    assert.equal(retries.length, 1, 'one plugin retry timer after actual SDK timeout');
    await bounded(f.ctx.fiber.dispose());
    assert.equal(cleared.has(retries[0]), true, 'dispose must cancel the actual retry timer');
    t.mock.timers.tick(1_000);
    assert.equal(retries.length, 1, 'disposed retry must not schedule another wakeup');
  } finally {
    set.mock.restore(); clear.mock.restore();
    t.mock.timers.reset();
  }
});

test('a peer refusal is final and later ends still flow', async t => {
  const f = await fixture(t, { lifecycle: true, extra: [`--first-end=refuse:${marker(t)}`] });
  const a = await f.create(), b = await f.create();
  const first = await f.run(a, 1), second = await f.run(b, 1);
  a.session.append('turn/end', { turn: 1, reason: { kind: 'completed' } });
  await until(f.probe, value => value.refused.length > 0, 'the refusal');
  await f.run(b, 1); // Would re-send a retained end ahead of this call.
  b.session.append('turn/end', { turn: 1, reason: { kind: 'completed' } });
  const { ends, refused } = await until(f.probe, value => value.ends.length > 0, 'the later end');
  assert.deepEqual(refused, [{ v: 1, sessionId: a.session.id, runId: first.caller.runId, completion: 'completed' }]);
  assert.deepEqual(ends, [{ v: 1, sessionId: b.session.id, runId: second.caller.runId, completion: 'completed' }]);
});

for (const options of [{ enabled: false, lifecycle: true }, { lifecycle: false }, { supported: false }]) {
  test(`private end is not sent without opt-in and lifecycle negotiation: ${JSON.stringify(options)}`, async t => {
    const f = await fixture(t, options), a = await f.create();
    const call = await f.run(a, 1);
    assert.equal(call.caller?.runLifecycle, undefined);
    a.session.append('turn/end', { turn: 1, reason: { kind: 'completed' } });
    assert.deepEqual((await f.run(undefined, 1, {}, false)).ends, []);
  });
}
