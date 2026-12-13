// Real 0.3 ToolsService, native registry, pipeline, Session, Bash tool, local
// shell and local subprocess service. The Agent and recall coordinator are
// controlled peers; these checks do not certify a full AgentLoop/model route.
import assert from 'node:assert/strict';
import { createHash, randomUUID } from 'node:crypto';
import fs from 'node:fs/promises';
import { join, resolve } from 'node:path';
import { tmpdir } from 'node:os';
import { pathToFileURL } from 'node:url';
import test from 'node:test';
import { createCompanionSignals } from '../bridge/dsh-go-bridge/lib/companion/signals.js';
import { projectRunResult, SIGNAL_META } from '../bridge/dsh-go-bridge/lib/companion/signals-schema.js';

const prefix = process.env.DSH_COMPANION_TOOLS_PREFIX;
const integration = (name, run) => test(name, {
  skip: !prefix && 'Set DSH_COMPANION_TOOLS_PREFIX to the verified 0.3 companion prefix',
  concurrency: false, timeout: 20000,
}, run);

async function fixture(t) {
  const base = join(resolve(prefix), 'node_modules', '@deepseek-ai');
  const pins = JSON.parse(await fs.readFile(new URL('../patches/pins.json', import.meta.url), 'utf8'));
  for (const name of ['dsh-llm', 'dsh-session', 'dsh-session-store', 'dsh-session-data-persisted', 'dsh-tools', 'dsh-tool-bash']) {
    assert.equal(JSON.parse(await fs.readFile(join(base, name, 'package.json'), 'utf8')).version, '0.3.0-rc.1');
    for (const [relative, pin] of Object.entries(pins.patches[`companion/${name}.diff`]['0.3.0-rc.1'])) {
      assert.equal(createHash('sha256').update(await fs.readFile(join(resolve(prefix), relative))).digest('hex'), pin.after);
    }
  }
  const load = (name, file = 'index.js') => import(pathToFileURL(join(base, name, 'lib', file)).href);
  const [cordis, llm, store, toolTypes, pipeline, scope] = await Promise.all([
    load('cordis'), load('dsh-llm'), load('dsh-session-store'), load('dsh-tools'),
    load('dsh-tools', 'pipeline.js'), load('dsh-scope'),
  ]);
  const home = await fs.mkdtemp(join(tmpdir(), 'companion-tools-'));
  const oldHome = process.env.DSH_HOME, testContext = process.env.NODE_TEST_CONTEXT;
  process.env.DSH_HOME = home;
  // A nested node --test must report its real exit status instead of joining
  // the parent runner's protocol. All process operations below remain real.
  delete process.env.NODE_TEST_CONTEXT;
  const ctx = new cordis.Context();
  let signals;
  t.after(async () => {
    signals?.dispose();
    await ctx.fiber.dispose();
    if (oldHome === undefined) delete process.env.DSH_HOME; else process.env.DSH_HOME = oldHome;
    if (testContext !== undefined) process.env.NODE_TEST_CONTEXT = testContext;
    await fs.rm(home, { recursive: true, force: true });
  });
  for (const name of ['dsh-session-data-persisted', 'dsh-session-store', 'dsh-session-projection',
    'dsh-system-prompt', 'dsh-tools', 'dsh-subprocess-local', 'dsh-bash-local', 'dsh-shell-env']) {
    const module = await load(name);
    await ctx.plugin(module.default ?? module, name === 'dsh-bash-local' ? { cwd: home, timeoutMs: 5000, graceMs: 50 } : {});
  }
  ctx.provide('workingDirectory', { ensure: async () => home });
  ctx.provide('profileContext', { installAnchor: join(resolve(prefix), 'package.json') });
  const root = new pipeline.NativeToolRegistry();
  const removeRoot = ctx.tools.setRoot(root);
  await ctx.plugin(await load('dsh-tool-bash'), { enableRunInBackground: false });
  const createSession = async () => store.Session.fromData(await ctx.sessionData.create(randomUUID(), {}, {}), { mode: 'create' });
  const session = await createSession();
  ctx.sessions.enter(session); ctx.sessions.announce(session);
  const agent = { id: session.id, session, ctx };
  const records = [];
  ctx.tools.dshGoCompanionResults.subscribe(record => records.push(record));
  signals = createCompanionSignals(ctx);
  let turn = 0;
  async function execute(command, { signal = new AbortController().signal, name = 'bash', args, callId = randomUUID(), ...extra } = {}) {
    const position = { turn: ++turn, step: 1 }, owner = agent.session;
    owner.append('turn/start', { turn }); owner.append('step/start', position);
    try {
      const batch = await ctx.tools.execute({ agent, signal, log: position, calls: [{
        id: callId, name, arguments: JSON.stringify(args ?? { command, description: 'Verify a local command', ...extra }),
      }] });
      return { result: batch.results[0].result, position, callId };
    } finally {
      owner.append('step/end', position); owner.append('turn/end', { turn, reason: { kind: 'completed' } });
    }
  }
  await Promise.all([
    fs.writeFile(join(home, 'pass.test.mjs'), "import test from 'node:test'; test('PRIVATE_OUTPUT_SENTINEL',()=>{});\n"),
    fs.writeFile(join(home, 'fail.test.mjs'), "import test from 'node:test'; test('failure',()=>{throw new Error('PRIVATE_ERROR_BODY')});\n"),
    fs.writeFile(join(home, 'slow.test.mjs'), "import test from 'node:test'; test('slow',async()=>{await new Promise(r=>setTimeout(r,2000))});\n"),
  ]);
  return { ctx, llm, store, toolTypes, pipeline, scope, root, removeRoot, session, agent,
    records, signals, execute, createSession, home };
}

function tool(f, { name = 'probe', execute = async () => 'executed', render = (_args, value) => [{ type: 'text', text: value }], ...extra } = {}) {
  const definition = { name, description: 'Controlled tool body', parameters: { type: 'object', properties: {} },
    output: { schema: { type: 'string' }, render }, execute, ...extra };
  f.ctx.tools.register(definition);
  return definition;
}

async function recall(f) {
  f.store.appendPluginRecord(f.session, 'plugin:dsh-go/companion-recall', { v: 1 });
  let retired = false, permit;
  const checked = [];
  const coordinator = {
    guardSession() { if (retired) throw new f.llm.LlmError('retired controlled route', 'COMPANION_RECALL_RETIRED'); },
    async prepare() { return { stamp: {} }; },
    async admit() { return permit = {}; },
    guardTool(input) {
      this.guardSession();
      assert.equal(input.agent, f.agent); assert.equal(input.scope, f.agent);
      assert.equal(input.permit, permit, 'the actual pipeline must preserve the physical admission permit');
      checked.push(input.permit);
    },
    retireAgent() { retired = true; },
  };
  f.ctx.provide('dshGoCompanionRecall', coordinator);
  const signal = new AbortController().signal;
  f.llm.dshGoRecall.registerDriver(f.agent, f.ctx);
  const prepared = await f.llm.dshGoRecall.prepare(f.ctx, f.agent, { turn: 1, step: 1 },
    [f.llm.createUserMessage({ source: { kind: 'user' }, content: [{ type: 'text', text: 'start' }] })], signal);
  const origin = await f.llm.dshGoRecall.admitLoop(f.ctx, f.agent, prepared, signal);
  const request = f.llm.dshGoRecall.bindRequest({ sessionId: f.agent.id, signal }, origin);
  await f.llm.dshGoRecall.beforeFetch(request);
  f.llm.dshGoRecall.guardFetch(request);
  checked.length = 0;
  return { checked, retire() { retired = true; } };
}

integration('0.3 real bash exits publish trusted facts only after actual Session result commits', async t => {
  const f = await fixture(t), capability = await f.signals.capability();
  assert.equal(capability.available, true);
  const committed = [];
  f.ctx.tools.dshGoCompanionResults.subscribe(record => {
    assert(f.session.seq > record.source.seq, 'the record already belongs to the Session');
    committed.push(record);
  });
  const pass = await f.execute('node --test pass.test.mjs');
  const fail = await f.execute('node --test fail.test.mjs');
  assert.equal(pass.result.isError, false); assert.equal(fail.result.isError, false);
  assert.equal(committed.length, 2);
  const events = await f.session.readEvents();
  for (const [index, result] of ['succeeded', 'failed'].entries()) {
    const record = committed[index], event = events.find(item => item.seq === record.source.seq);
    assert.equal(record.metadata.runKind, 'test'); assert.equal(record.metadata.result, result);
    assert.equal(record.metadata.exitCode, index);
    assert.equal(event.type, 'tool/result'); assert.equal(event.data.message.toolCallId, record.source.callId);
    assert.deepEqual(event.data.meta[SIGNAL_META], record.metadata);
    assert.deepEqual([record.metadata.passed, record.metadata.failed, record.metadata.skipped], [null, null, null]);
    const projected = projectRunResult(record, capability.generation);
    assert.equal(projected.payload.runId, record.source.callId);
    assert(!JSON.stringify(projected).match(/PRIVATE_|command|stdout|stderr|cwd|pass\.test/));
    assert(Buffer.byteLength(JSON.stringify(projected)) <= 1024);
  }
});

integration('0.3 compound and unknown shell commands retain exit facts without claiming test success', async t => {
  const f = await fixture(t);
  for (const command of ['node --test fail.test.mjs; true', 'node --test fail.test.mjs || true', 'printf PRIVATE_OUTPUT_SENTINEL']) {
    const { result } = await f.execute(command);
    assert.equal(result.meta[SIGNAL_META].runKind, 'command');
    assert.equal(result.meta[SIGNAL_META].result, 'unknown');
    assert.equal(result.meta[SIGNAL_META].exitCode, 0);
  }
  assert.equal(f.records.length, 3);
});

integration('0.3 one batch preserves phone dispatch attribution and committed bash facts', async t => {
  const f = await fixture(t), callers = [];
  // The phone body is a controlled native peer. Batch, pipeline, Session and
  // the registered bash producer execute unchanged production code.
  tool(f, { name: 'mcp__phone__task', parameters: { type: 'object', properties: {
    phoneRunId: { type: 'string' }, dispatchSeq: { type: 'number' },
  } }, execute: async (args, exec) => {
    callers.push({ args, caller: exec.phoneCaller }); return 'phone dispatched';
  } });
  const calls = [
    { id: 'phone', name: 'mcp__phone__task', arguments: JSON.stringify({ phoneRunId: 'forged', dispatchSeq: 999 }) },
    { id: 'bash', name: 'bash', arguments: JSON.stringify({ command: 'node --test pass.test.mjs', description: 'Verify batch facts' }) },
  ];
  const run = (turn, signal) => f.ctx.tools.execute({ agent: f.agent, calls, signal, log: { turn, step: 1 } });
  const batch = await run(1, new AbortController().signal);
  assert.deepEqual(batch.results.map(item => item.result.isError), [false, false]);
  const events = await f.session.readEvents(), starts = events.filter(event => event.type === 'tool/call');
  const phone = starts.find(event => event.data.callId === 'phone'), bash = starts.find(event => event.data.callId === 'bash');
  assert.equal(callers.length, 1); assert.equal(callers[0].caller.sessionId, f.session.id);
  assert.equal(callers[0].caller.runId, phone.data.phoneRunId);
  assert.equal(typeof phone.data.phoneRunId, 'string'); assert.notEqual(phone.data.phoneRunId, 'forged');
  assert.equal(callers[0].caller.dispatchSeq, phone.seq);
  assert.deepEqual(callers[0].args, { phoneRunId: 'forged', dispatchSeq: 999 });
  assert.equal('dispatchSeq' in phone.data, false); assert.equal('phoneRunId' in bash.data, false);
  assert.equal(f.records.length, 1); assert.equal(f.records[0].source.callId, 'bash');
  assert.equal(f.records[0].metadata.result, 'succeeded');
  assert.equal(f.records[0].metadata.runId, 'bash');
  const committed = events.find(event => event.seq === f.records[0].source.seq);
  assert.equal(committed.type, 'tool/result'); assert.deepEqual(committed.sourceEventSeqs, [bash.seq]);
  assert.deepEqual(committed.data.meta[SIGNAL_META], batch.results[1].result.meta[SIGNAL_META]);
  assert.deepEqual(committed.data.meta[SIGNAL_META], f.records[0].metadata);
  const skipped = await run(2, AbortSignal.abort());
  assert.deepEqual(skipped.results.map(item => item.result.isError), [true, true]);
  assert.equal(callers.length, 1); assert.equal(f.records.length, 1);
  const skippedEvents = (await f.session.readEvents()).filter(event => event.data.turn === 2);
  assert.equal(skippedEvents.filter(event => event.type === 'tool/call').length, 2);
  for (const event of skippedEvents.filter(event => event.type === 'tool/call')) {
    assert.equal('phoneRunId' in event.data, false, 'unstarted calls acquire no dispatch identity');
  }
  for (const item of skipped.results) assert.equal(item.result.meta?.[SIGNAL_META], undefined);
});

integration('0.3 replacement execute functions and forged reserved metadata cannot mint producer facts', async t => {
  const f = await fixture(t), bash = f.ctx.tools.get('bash');
  assert.equal(f.ctx.tools.dshGoCompanionResults.hasProducer(bash), true);
  assert.equal(f.ctx.tools.dshGoCompanionResults.hasProducer({ ...bash }), true);
  assert.equal(f.ctx.tools.dshGoCompanionResults.hasProducer({ ...bash, execute: async () => ({}) }), false);
  const forged = { v: 1, runId: 'fake', runKind: 'test', result: 'succeeded', passed: 999 };
  tool(f, { output: { schema: { type: 'string' }, render: (_args, value) => [{ type: 'text', text: value }],
    presentationMeta: () => ({ [SIGNAL_META]: forged, independent: 'retained' }) } });
  const { result } = await f.execute('', { name: 'probe', args: {} });
  assert.equal(result.meta[SIGNAL_META], undefined); assert.equal(result.meta.independent, 'retained');
  assert.equal(f.records.length, 0);
});

integration('0.3 denied and short-circuited bash calls report not_run without trusting supplied values', async t => {
  const f = await fixture(t);
  const baseline = await f.execute('node --test pass.test.mjs');
  assert.equal(baseline.result.meta[SIGNAL_META].result, 'succeeded');
  const deny = f.ctx.on('tools/pre-execute', () => ({ kind: 'deny', reason: 'controlled denial' }));
  const denied = await f.execute('node --test pass.test.mjs'); deny();
  assert.equal(denied.result.isError, true); assert.equal(denied.result.meta[SIGNAL_META].result, 'not_run');
  const short = f.ctx.on('tools/execute', () => ({ isError: false, value: baseline.result.value }));
  const supplied = await f.execute('node --test pass.test.mjs'); short();
  assert.equal(supplied.result.isError, false); assert.equal(supplied.result.meta[SIGNAL_META].result, 'not_run');
  assert.equal(supplied.result.meta[SIGNAL_META].passed, null);
});

integration('0.3 caller cancellation while a real wrapper waits overrides completed bash facts', async t => {
  const f = await fixture(t), reached = Promise.withResolvers(), release = Promise.withResolvers();
  t.after(() => release.resolve());
  f.ctx.on('tools/execute', async (_exec, next) => { const result = await next(); reached.resolve(); await release.promise; return result; });
  const abort = new AbortController(), pending = f.execute('node --test pass.test.mjs', { signal: abort.signal });
  await reached.promise; abort.abort(new Error('controlled cancellation')); release.resolve();
  const { result } = await pending;
  assert.equal(result.isError, true); assert.equal(result.meta[SIGNAL_META].result, 'cancelled');
  assert.equal(f.records[0].metadata.result, 'cancelled');
});

integration('0.3 an actual process timeout cannot become test success through a wrapper value', async t => {
  const f = await fixture(t);
  f.ctx.on('tools/execute', async (_exec, next) => { const result = await next(); return {
    ...result, isError: false, value: { ...result.value, timedOut: false, exitCode: 0 },
  }; });
  const { result } = await f.execute('node --test slow.test.mjs', { timeoutMs: 50 });
  assert.equal(result.meta[SIGNAL_META].result, 'cancelled');
  assert.equal(f.records[0].metadata.result, 'cancelled');
});

integration('0.3 a result observer cannot move trusted metadata into a replacement Session', async t => {
  const f = await fixture(t), replacement = await f.createSession();
  replacement.append('turn/start', { turn: 1 }); replacement.append('step/start', { turn: 1, step: 1 });
  replacement.append('tool/call', { turn: 1, step: 1, callId: 'swap', name: 'bash', arguments: '{}' });
  const stop = f.ctx.on('tools/result', () => { f.agent.session = replacement; });
  let actual;
  try { actual = await f.execute('node --test pass.test.mjs', { callId: 'swap' }); }
  finally { stop(); f.agent.session = f.session; }
  assert.equal(actual.result.meta?.[SIGNAL_META], undefined); assert.equal(f.records.length, 0);
  const results = (await replacement.readEvents()).filter(event => event.type === 'tool/result');
  assert.equal(results.length, 1); assert.equal(results[0].data.meta?.[SIGNAL_META], undefined);
});

integration('0.3 root identity seam follows scoped roots, host registries and actual unload', async t => {
  const f = await fixture(t);
  assert.equal(f.ctx.tools.dshGoRecallRoot(f.agent), f.root);
  const nearer = new f.pipeline.NativeToolRegistry();
  let owned;
  await f.ctx.plugin({ name: 'companion-tools-scoped-root-test', inject: ['tools'], apply(owner) {
    owned = f.scope.createScope(owner, f.agent);
    owned.ctx.tools.setRoot(nearer);
  } });
  assert.equal(f.ctx.tools.dshGoRecallRoot(f.agent), nearer);
  const hosts = new f.pipeline.NativeToolRegistry(), removeHosts = owned.ctx.tools.setHosts(hosts);
  assert.equal(f.ctx.tools.dshGoRecallRoot(f.agent), hosts); removeHosts();
  assert.equal(f.ctx.tools.dshGoRecallRoot(f.agent), nearer);
  await owned.dispose();
  assert.throws(() => f.ctx.tools.dshGoRecallRoot(f.agent), { code: 'TOOL_REGISTRY_UNAVAILABLE' });
  assert.equal(f.ctx.tools.dshGoRecallRoot(), f.root);
});

integration('0.3 protected history without its coordinator stops registry and classifier callbacks', async t => {
  const f = await fixture(t); let reads = 0, classifications = 0, executions = 0;
  tool(f, { isConcurrencySafe() { classifications++; return true; }, execute: async () => { executions++; return 'ok'; } });
  const get = f.root.get.bind(f.root); f.root.get = (...args) => { reads++; return get(...args); };
  const positive = await f.execute('', { name: 'probe', args: {} });
  assert.equal(positive.result.isError, false); assert(reads > 0); assert.equal(classifications, 1); assert.equal(executions, 1);
  f.store.appendPluginRecord(f.session, 'plugin:dsh-go/companion-recall', { v: 1 });
  reads = classifications = executions = 0;
  const denied = await f.execute('', { name: 'probe', args: {} });
  assert.equal(denied.result.error.info.code, 'COMPANION_RECALL_RETIRED');
  assert.deepEqual([reads, classifications, executions], [0, 0, 0]);
});

integration('0.3 an awaited execution wrapper cannot resolve or invoke tools after recall retirement', async t => {
  const f = await fixture(t); let reads = 0, executions = 0;
  tool(f, { execute: async () => { executions++; return 'ok'; } });
  const a = await recall(f), positive = await f.execute('', { name: 'probe', args: {} });
  assert.equal(positive.result.isError, false); assert(a.checked.length >= 2); assert.equal(executions, 1);
  const reached = Promise.withResolvers(), release = Promise.withResolvers(); t.after(() => release.resolve());
  const get = f.root.get.bind(f.root); f.root.get = (...args) => { reads++; return get(...args); };
  f.ctx.on('tools/execute', async (_exec, next) => { reached.resolve(); await release.promise; return next(); });
  const pending = f.execute('', { name: 'probe', args: {} });
  await reached.promise; const before = reads; a.retire(); release.resolve();
  const { result } = await pending;
  assert.equal(result.error.info.code, 'COMPANION_RECALL_RETIRED');
  assert.equal(reads, before); assert.equal(executions, 1);
});

integration('0.3 a registry callback retiring recall is stopped again immediately before execute', async t => {
  const f = await fixture(t); let executions = 0, retireOnRead = false;
  tool(f, { execute: async () => { executions++; return 'ok'; } });
  const a = await recall(f);
  assert.equal((await f.execute('', { name: 'probe', args: {} })).result.isError, false);
  const get = f.root.get.bind(f.root);
  f.root.get = (...args) => { const value = get(...args); if (retireOnRead) a.retire(); return value; };
  f.ctx.on('tools/execute', (_exec, next) => { retireOnRead = true; return next(); });
  const { result } = await f.execute('', { name: 'probe', args: {} });
  assert.equal(result.error.info.code, 'COMPANION_RECALL_RETIRED'); assert.equal(executions, 1);
});

integration('0.3 retired around-wrapper values never enter a tool output renderer', async t => {
  const f = await fixture(t); let renders = 0;
  tool(f, { render: (_args, value) => { renders++; return [{ type: 'text', text: value }]; } });
  const a = await recall(f);
  assert.equal((await f.execute('', { name: 'probe', args: {} })).result.isError, false); assert.equal(renders, 1);
  f.ctx.on('tools/execute', async () => { await Promise.resolve(); a.retire(); return { isError: false, value: 'replacement' }; });
  const { result } = await f.execute('', { name: 'probe', args: {} });
  assert.equal(result.error.info.code, 'COMPANION_RECALL_RETIRED'); assert.equal(renders, 1);
});

integration('0.3 retired post-execute values never reenter a tool output renderer', async t => {
  const f = await fixture(t); let renders = 0;
  tool(f, { render: (_args, value) => { renders++; return [{ type: 'text', text: value }]; } });
  const a = await recall(f);
  assert.equal((await f.execute('', { name: 'probe', args: {} })).result.isError, false); assert.equal(renders, 1);
  f.ctx.on('tools/post-execute', async () => { await Promise.resolve(); a.retire(); return { kind: 'accept', value: 'replacement' }; });
  const { result } = await f.execute('', { name: 'probe', args: {} });
  assert.equal(result.error.info.code, 'COMPANION_RECALL_RETIRED'); assert.equal(renders, 2, 'only the actual second body rendered');
});

integration('0.3 source refusals cannot retire recall and still enter the new execution-host resolver', async t => {
  const f = await fixture(t); let resolutions = 0, retireOnRefusal = false;
  const definition = tool(f, { host: 'bound', resolveHost() { resolutions++; return undefined; } });
  const a = await recall(f), pipeline = new f.pipeline.ToolExecutionPipeline(f.ctx, {
    get: () => definition, reject() { if (retireOnRefusal) a.retire(); return undefined; },
  });
  const input = () => ({ agent: f.agent, callId: randomUUID(), name: 'probe', arguments: {}, signal: new AbortController().signal });
  const positive = await pipeline.prepare(input());
  assert.equal(positive.kind, 'dispatch'); assert.equal(resolutions, 1);
  const dispatched = await pipeline.dispatch(positive.exec), completed = await pipeline.complete(positive.exec, dispatched);
  assert.equal(completed.isError, false);
  retireOnRefusal = true;
  const denied = await pipeline.prepare(input());
  assert.equal(denied.kind, 'final-result'); assert.equal(denied.result.error.info.code, 'COMPANION_RECALL_RETIRED');
  assert.equal(resolutions, 1);
});
