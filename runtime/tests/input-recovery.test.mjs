// Actual 0.3 services exercise Android recovery; the platform-only legacy fixture stays scoped to its simulator.
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { mkdtemp, rm } from 'node:fs/promises';
import { tmpdir } from 'node:os';
import { createRequire } from 'node:module';
import { resolve, join, dirname } from 'node:path';
import { pathToFileURL } from 'node:url';
import test from 'node:test';

if (globalThis[Symbol.for('dsh.go.ohos.sim')] !== true) {
  const { fixture, load, message, interruptedSeed, events, admitted, ids, selection } = await import('./fixtures/input-recovery-runtime.mjs');
  const { buildForkSeed, SessionSeq, SessionLogOffset } = await load('dsh-session');

  // This is the client splice reducer, not a second recovery implementation.
  function clientQueue(log) {
    const queue = { 'next-turn': [], 'next-step': [] };
    for (const event of log) if (event.type === 'agent/inbox/spliced') {
      const { target, start, removedCount = 0, inserted } = event.data;
      queue[target].splice(start, removedCount, ...inserted);
    }
    return queue;
  }
  function assertWire(f, agent) {
    const wire = f.ctx.sessionProjections.getProjections(agent.session, ['inbox']).values.inbox;
    assert.deepEqual(Object.keys(wire).sort(), ['next-step', 'next-turn']);
    assert.deepEqual(wire, { 'next-turn': agent.inbox.nextTurn, 'next-step': agent.inbox.nextStep });
    assert.deepEqual(clientQueue(events(agent)), wire);
  }
  const attachmentInput = label => message(label, [
    { type: 'text', text: `Synthetic attachment input ${label}` },
    { type: 'image', attachment: { attachmentId: `sha256:${'a'.repeat(64)}`, mediaType: 'image/png', bytes: 1, width: 1, height: 1, name: '保留图片.png' } },
    { type: 'file', attachment: { attachmentId: `sha256:${'b'.repeat(64)}`, name: '保留文件.txt', bytes: 1 } },
  ]);
  function replaceMethod(f, service, name, replacement) {
    const original = service[name];
    service[name] = replacement;
    const stop = () => { service[name] = original; };
    f.cleanup.push(stop);
    return { original, stop };
  }

  for (const stage of ['assemble', 'prepareCall', 'refreshContext', 'system/message']) test(`native ${stage} failure retains input once until an explicit cue`, async t => {
    const f = await fixture(t), { agent } = await f.create();
    const fault = Error(`Synthetic ${stage} failure`);
    let hits = 0;
    const fail = () => { hits++; throw fault; };
    let stop;
    if (stage === 'system/message') {
      stop = f.ctx.on('internal/dispatch', (_mode, name, args) => {
        if (name === 'session/event' && args[0] === agent.session && args[1].type === stage) fail();
      });
      f.cleanup.push(stop);
    } else {
      const service = stage === 'prepareCall' ? f.ctx.llm : f.ctx.systemPrompt;
      stop = replaceMethod(f, service, stage, fail).stop;
    }
    const errors = [];
    f.ctx.on('agent/error', ({ error }) => errors.push(error));
    const original = message(`retained-${stage}`);
    agent.followup(original);
    await agent.whenIdle();
    assert.equal(hits, 1);
    if (stage === 'system/message') {
      assert.equal(errors.length, 1);
      assert.ok(errors[0] instanceof AggregateError);
      assert.deepEqual(errors[0].errors, [fault], 'Cordis retains the original dispatch failure');
    } else assert.deepEqual(errors, [fault]);
    assert.equal(agent.status, 'idle');
    assert.deepEqual(agent.inbox.nextTurn, [original]);
    assert.deepEqual(admitted(agent), []);
    assert.equal(f.adapter.requests.length, 0);
    assert.equal(events(agent).filter(event => event.type === 'turn/start').length, 1);
    assert.equal(events(agent).findLast(event => event.type === 'turn/end').data.reason.kind, 'error');
    assertWire(f, agent);
    const length = events(agent).length;
    assert.equal(agent.inbox.restoreInterrupted(), false);
    assert.equal(events(agent).length, length);
    stop();
    const cue = message(`explicit-cue-${stage}`);
    agent.followup(cue);
    await agent.whenIdle();
    assert.deepEqual(ids(admitted(agent)), [original.id, cue.id]);
    assert.equal(f.adapter.requests.length, 2);
    assertWire(f, agent);
  });

  test('native preparation keeps provider, model and effort while retrying the retained original text', async t => {
    const f = await fixture(t);
    const chosen = { ...selection, reasoningEffort: 'max' };
    const resolveModel = f.adapter.resolveModel;
    replaceMethod(f, f.adapter, 'resolveModel', async function(...args) {
      return { ...await resolveModel.apply(this, args), reasoning: { efforts: [{ id: 'max', name: 'Maximum' }] } };
    });
    const { agent } = await f.create({ agentOptions: chosen });
    const prepared = [], fault = Error('Synthetic unsupported route');
    const originalPrepare = f.ctx.llm.prepareCall;
    let failing = true;
    replaceMethod(f, f.ctx.llm, 'prepareCall', async function(config, ...rest) {
      prepared.push(config);
      if (failing) throw fault;
      return originalPrepare.call(this, config, ...rest);
    });
    const original = message('original-route-input');
    agent.followup(original);
    await agent.whenIdle();
    assert.deepEqual(prepared, [chosen]);
    assert.deepEqual(agent.inbox.nextTurn, [original]);
    assert.deepEqual(admitted(agent), []);
    failing = false;
    const cue = message('route-fixed-cue');
    agent.followup(cue);
    await agent.whenIdle();
    assert.equal(prepared.length, 3);
    for (const config of prepared) assert.deepEqual(config, chosen);
    assert.deepEqual(admitted(agent), [original, cue]);
    assert.equal(f.adapter.requests.length, 2);
    assertWire(f, agent);
  });

  async function partialAdmissionHistory(f) {
    const { agent } = await f.create({ sessionId: `${f.id}-source` });
    const s1 = message('first-step-input'), s2 = attachmentInput('second-step-input');
    const t1 = message('first-turn-input'), t2 = message('later-turn-input');
    const stop = f.ctx.on('internal/dispatch', (_mode, name, args) => {
      if (name === 'session/event' && args[0] === agent.session
        && args[1].type === 'user/message' && args[1].data.id === s2.id) throw Error('Synthetic second admission refusal');
    });
    f.cleanup.push(stop);
    agent.inject(s1); agent.inject(s2);
    agent.followup(t1);
    agent.inbox.append('next-turn', t2);
    await agent.whenIdle();
    stop();
    assert.deepEqual(admitted(agent), [s1]);
    assert.deepEqual(agent.inbox.nextTurn, [s2, t1, t2]);
    assert.deepEqual(agent.inbox.nextStep, []);
    assert.equal(f.adapter.requests.length, 0);
    return { history: events(agent), inputs: [s1, s2, t1, t2], attachment: s2 };
  }

  test('every native claim, admission and return crash cut preserves order, identities and attachment references', async t => {
    const f = await fixture(t);
    const { history, inputs, attachment } = await partialAdmissionHistory(f);
    const start = history.findIndex(event => event.type === 'turn/start') + 1;
    let checked = 0;
    for (let cut = start; cut <= history.length; cut++) {
      const prefix = history.slice(0, cut);
      const seen = new Set(prefix.filter(event => event.type === 'agent/inbox/spliced').flatMap(event => ids(event.data.inserted)));
      const consumed = new Set(prefix.filter(event => event.type === 'user/message').map(event => event.data.id));
      const expected = inputs.filter(input => seen.has(input.id) && !consumed.has(input.id));
      const id = `${f.id}-crash-${cut}`;
      await f.seed(id, prefix);
      const owner = await f.resume(id), agent = owner.agent;
      assert.deepEqual([...agent.inbox.nextStep, ...agent.inbox.nextTurn], expected, `crash cut ${cut}`);
      assert.deepEqual([...agent.inbox.nextStep, ...agent.inbox.nextTurn].find(input => input.id === attachment.id), attachment);
      assert.deepEqual(ids(admitted(agent)), [...consumed]);
      assert.equal(agent.status, 'idle');
      assertWire(f, agent);
      const recovered = events(agent), againId = `${id}-again`;
      await f.seed(againId, recovered);
      const repeated = await f.resume(againId);
      assert.deepEqual(repeated.agent.inbox.nextStep, agent.inbox.nextStep);
      assert.deepEqual(repeated.agent.inbox.nextTurn, agent.inbox.nextTurn);
      assert.deepEqual(events(repeated.agent).filter(event => event.type === 'agent/inbox/spliced'),
        recovered.filter(event => event.type === 'agent/inbox/spliced'), 'Reattachment appends no duplicate recovery splice');
      await f.retire(repeated); await f.retire(owner);
      checked++;
    }
    assert.equal(f.adapter.requests.length, 0);
    t.diagnostic(`Checked ${checked} physical crash cuts and ${checked} repeated native attachments`);
  });

  test('recovery observers see initialized services and a published Session before Agent publication', async t => {
    const f = await fixture(t), { input, seed } = await interruptedSeed(f);
    const observed = [];
    f.ctx.on('agent/inbox/inserted', ({ agent, message: inserted }) => {
      if (agent.id !== f.id || inserted.id !== input.id) return;
      observed.push({ status: agent.status, phase: agent.phase.kind,
        runtimeReady: !!agent.runtimeContext, promptReady: !!agent.ctx.systemPrompt,
        selection: agent.model.current(), sessionPublished: f.ctx.sessions.get(agent.id) === agent.session,
        agentPublished: f.ctx.agents.get(agent.id) !== undefined,
        pending: [...agent.inbox.nextTurn] });
    });
    const { agent } = await f.create({ seed });
    assert.deepEqual(observed, [{ status: 'idle', phase: 'maintenance', runtimeReady: true, promptReady: true,
      selection, sessionPublished: true, agentPublished: false, pending: [input] }]);
    assert.equal(agent.phase.kind, 'idle');
    assert.equal(f.ctx.agents.get(agent.id), agent);
    assert.equal(f.adapter.requests.length, 0);
    assertWire(f, agent);
  });

  test('native return prepends the claimed batch while a next-step claim leaves queued turns intact', async t => {
    const f = await fixture(t), { agent } = await f.create();
    const [s1, s2, s3, t1, t2, t3] = ['s1', 's2', 's3', 't1', 't2', 't3'].map(label => message(label));
    for (const input of [s1, s2]) agent.inbox.append('next-step', input);
    for (const input of [t1, t2]) agent.inbox.append('next-turn', input);
    agent.session.append('turn/start', { turn: 1 });
    assert.deepEqual(agent.inbox.claim('next-turn', 1), [s1, s2, t1]);
    agent.inbox.append('next-step', s3); agent.inbox.append('next-turn', t3);
    assert.equal(agent.inbox.returnClaims(), true);
    assert.deepEqual(agent.inbox.nextTurn, [s1, s2, t1, t2, t3]);
    assert.deepEqual(agent.inbox.nextStep, [s3]);
    assert.deepEqual(agent.inbox.claim('next-step', 1), [s3]);
    assert.deepEqual(agent.inbox.nextTurn, [s1, s2, t1, t2, t3]);
    agent.session.append('turn/end', { turn: 1, reason: { kind: 'interrupted' } });
    assertWire(f, agent);
    const id = `${f.id}-arrivals-cold`;
    await f.seed(id, events(agent));
    const cold = await f.resume(id);
    assert.deepEqual(cold.agent.inbox.nextTurn, [s3, s1, s2, t1, t2, t3]);
    assert.equal(f.adapter.requests.length, 0);
  });

  test('a plugin replacement durably consumes its original input before request preparation fails', async t => {
    const f = await fixture(t), { agent } = await f.create();
    const original = message('plugin-consumed-original'), replacement = message('plugin-owned-replacement');
    f.ctx.on('agent/pre-step', () => ({ kind: 'enter', messages: [replacement] }));
    f.ctx.on('agent/request', () => { throw Error('Synthetic preparation failure after replacement'); });
    agent.followup(original);
    await agent.whenIdle();
    const marker = events(agent).findIndex(event => event.data.settledIds?.includes(original.id));
    assert.ok(marker >= 0);
    assert.deepEqual(admitted(agent), []);
    assert.equal(agent.inbox.hasPending, false);
    const id = `${f.id}-replacement-cold`;
    await f.seed(id, events(agent).slice(0, marker + 1));
    const cold = await f.resume(id);
    assert.equal(cold.agent.inbox.hasPending, false);
    assert.deepEqual(admitted(cold.agent), []);
    assert.equal(f.adapter.requests.length, 0);
    assertWire(f, cold.agent);
  });

  for (const kind of ['user', 'disposed']) test(`native default ${kind} cancellation retires claimed and pending inputs without cold resurrection`, async t => {
    const f = await fixture(t), owner = await f.create(), { agent } = owner;
    const entered = Promise.withResolvers(), release = Promise.withResolvers();
    f.cleanup.push(() => release.resolve());
    const stop = f.ctx.on('agent/request', async (_request, next) => {
      entered.resolve(); await release.promise; return next();
    });
    f.cleanup.push(stop);
    const claimed = message('disposed-claimed'), pending = message('disposed-pending');
    agent.followup(claimed);
    await entered.promise;
    agent.inbox.append('next-turn', pending);
    if (kind === 'user') {
      agent.cancel({ kind: 'user' });
      release.resolve();
      await agent.whenIdle();
      await f.retire(owner);
    } else {
      const disposal = f.retire(owner);
      release.resolve();
      await disposal;
    }
    stop();
    assert.deepEqual(admitted(agent), []);
    assert.equal(events(agent).findLast(event => event.type === 'turn/end').data.reason.kind, 'aborted');
    assert.equal(events(agent).findLast(event => event.type === 'turn/end').data.reason.reason.kind, kind);
    const cold = await f.resume();
    assert.deepEqual(cold.agent.inbox.nextTurn, []);
    assert.deepEqual(cold.agent.inbox.nextStep, []);
    assert.equal(f.adapter.requests.length, 0);
    assertWire(f, cold.agent);
  });

  test('explicit native inbox removal and clear remain canceled across cold resume and maintenance', async t => {
    const f = await fixture(t), { agent } = await f.create();
    const removed = message('explicitly-removed'), cleared = message('explicitly-cleared');
    agent.inject(removed); agent.inbox.append('next-turn', cleared);
    assert.equal(agent.inbox.remove(removed.id), true);
    agent.cancel({ kind: 'user' });
    assert.equal(agent.inbox.hasPending, false);
    const id = `${f.id}-removed-cold`;
    await f.seed(id, events(agent));
    const cold = await f.resume(id);
    assert.equal(cold.agent.inbox.hasPending, false);
    await cold.agent.runMaintenance(async () => {});
    assert.equal(cold.agent.inbox.hasPending, false);
    assert.equal(f.adapter.requests.length, 0);
    assertWire(f, cold.agent);
  });

  test('a failed live return blocks a new public followup until the held input can be restored', async t => {
    const f = await fixture(t), { agent } = await f.create();
    const held = message('unreturned-held'), fresh = message('not-yet-admitted');
    const prepareFailure = Error('Synthetic preparation failure'), returnFailure = Error('Synthetic return refusal');
    const errors = [];
    f.ctx.on('agent/error', ({ error }) => errors.push(error));
    const stopPrepare = f.ctx.on('agent/pre-step', () => { throw prepareFailure; });
    let armed = false;
    const stopReturn = f.ctx.on('internal/dispatch', (_mode, name, args) => {
      if (armed && name === 'session/event' && args[0] === agent.session && args[1].type === 'agent/inbox/spliced'
        && args[1].data.inserted.some(input => input.id === held.id)) throw returnFailure;
    });
    f.cleanup.push(stopPrepare, stopReturn);
    agent.followup(held); armed = true;
    await agent.whenIdle();
    assert.equal(errors.length, 1);
    assert.ok(errors[0] instanceof AggregateError);
    assert.deepEqual(errors[0].errors, [returnFailure], 'The notification preserves the exact failed return cause');
    assert.equal(events(agent).findLast(event => event.type === 'turn/end').data.reason.error.message,
      prepareFailure.message, 'The durable turn records the original preparation failure');
    const turns = events(agent).filter(event => event.type === 'turn/start').length;
    assert.throws(() => agent.followup(fresh), error => {
      assert.ok(error instanceof AggregateError);
      assert.deepEqual(error.errors, [returnFailure]);
      return true;
    });
    assert.equal(events(agent).filter(event => event.type === 'turn/start').length, turns);
    assert.equal(events(agent).some(event => event.type === 'agent/inbox/spliced' && event.data.inserted.some(input => input.id === fresh.id)), false);
    assert.deepEqual(agent.inbox.nextTurn, []);
    assert.deepEqual(agent.inbox.readState().claim.interrupted, [held]);
    assert.equal(agent.status, 'idle');
    assert.equal(f.adapter.requests.length, 0);
    stopReturn(); stopPrepare();
    agent.followup(fresh);
    await agent.whenIdle();
    assert.deepEqual(admitted(agent), [held, fresh]);
    assert.equal(f.adapter.requests.length, 2);
    assertWire(f, agent);
  });

  test('every native fork cut inherits only queued input and never replays parent-owned claims', async t => {
    const f = await fixture(t);
    const { history } = await partialAdmissionHistory(f);
    const start = history.findIndex(event => event.type === 'turn/start') + 1;
    let checked = 0;
    for (let cut = start; cut <= history.length; cut++) {
      const prefix = history.slice(0, cut), expected = clientQueue(prefix);
      const seed = buildForkSeed(history, SessionSeq(cut - 1));
      const options = { seed, inheritedEventCount: SessionLogOffset(cut), meta: { isSeeded: true } };
      const child = await f.create({ ...options, sessionId: `${f.id}-fork-${cut}` });
      assert.deepEqual(child.agent.inbox.nextTurn, expected['next-turn'], `fork cut ${cut}`);
      assert.deepEqual(child.agent.inbox.nextStep, expected['next-step'], `fork cut ${cut}`);
      assert.deepEqual(child.agent.inbox.readState().claim, { pending: [], interrupted: [] });
      assert.deepEqual(admitted(child.agent), prefix.filter(event => event.type === 'user/message').map(event => event.data));
      assertWire(f, child.agent);
      const repeated = await f.create({ ...options, sessionId: `${f.id}-fork-${cut}-again`, seed: events(child.agent) });
      assert.deepEqual(repeated.agent.inbox.nextTurn, child.agent.inbox.nextTurn);
      assert.deepEqual(repeated.agent.inbox.nextStep, child.agent.inbox.nextStep);
      assert.deepEqual(events(repeated.agent).filter(event => event.type === 'agent/inbox/spliced'),
        events(child.agent).filter(event => event.type === 'agent/inbox/spliced'));
      await f.retire(repeated); await f.retire(child);
      checked++;
    }
    assert.equal(f.adapter.requests.length, 0);
    t.diagnostic(`Checked ${checked} native fork cuts and repeated attachments`);
  });

  test('native fork seeds cannot revive blocked or explicitly settled plugin input', async t => {
    const f = await fixture(t);
    for (const kind of ['blocked', 'settled-before-terminal']) {
      const { agent } = await f.create({ sessionId: `${f.id}-${kind}-parent` });
      const input = message(`${kind}-consumed`);
      agent.inbox.append('next-turn', input);
      agent.session.append('turn/start', { turn: 1 });
      agent.inbox.claim('next-turn', 1);
      if (kind === 'blocked') agent.session.append('turn/end', { turn: 1, reason: { kind } });
      else agent.inbox.settle([input.id]);
      const history = events(agent);
      const child = await f.create({ sessionId: `${f.id}-${kind}-child`,
        seed: buildForkSeed(history, SessionSeq(history.length - 1)),
        inheritedEventCount: SessionLogOffset(history.length), meta: { isSeeded: true } });
      assert.equal(child.agent.inbox.hasPending, false);
      assert.deepEqual(child.agent.inbox.readState().claim, { pending: [], interrupted: [] });
      assertWire(f, child.agent);
    }
    assert.equal(f.adapter.requests.length, 0);
  });

  test('same request ID with different text cannot replace first acceptance across claim, recovery and reopen', { timeout: 10000 }, async t => {
    const { fixture: receiptFixture, inserted } = await import('./fixtures/input-receipts-runtime.mjs');
    const f = await receiptFixture(t), first = await f.open();
    const entered = Promise.withResolvers(), release = Promise.withResolvers();
    t.after(() => release.resolve());
    const stopFault = first.ctx.on('agent/request', async () => {
      entered.resolve(); await release.promise;
      throw Error('Synthetic failure after the claimed retry');
    });
    const accepted = { accepted: true }, originalText = 'Original A must remain unchanged';
    assert.deepEqual(await first.submit('rpc-a', { text: originalText }), accepted);
    await entered.promise;
    const original = inserted(first.agent, 'rpc-a')[0];
    let seq = first.agent.session.seq;
    assert.deepEqual(await first.submit('rpc-a', { text: 'Retry B during claim must not replace A' }), accepted);
    assert.equal(first.agent.session.seq, seq);
    assert.equal(first.adapter.requests.length, 0);
    assert.deepEqual(first.agent.inbox.readState().claim.pending, [original]);
    assert.deepEqual(original.content, [{ type: 'text', text: originalText }]);
    // Identical text under another business identity remains a separate input.
    assert.deepEqual(await first.submit('rpc-b', { text: originalText }), accepted);
    const distinct = inserted(first.agent, 'rpc-b')[0];
    assert.notEqual(distinct.id, original.id);
    release.resolve();
    await first.agent.whenIdle();
    stopFault();
    assert.deepEqual(first.agent.inbox.nextTurn, [original, distinct]);
    assert.equal(first.adapter.requests.length, 0);
    seq = first.agent.session.seq;
    assert.deepEqual(await first.submit('rpc-a', { text: 'Retry C after return must not replace A' }), accepted);
    assert.equal(first.agent.session.seq, seq);
    assert.equal(first.adapter.requests.length, 0);
    assert.deepEqual(first.agent.inbox.nextTurn, [original, distinct]);

    const coldId = `${f.id}-different-payload`;
    await first.seedCrash(coldId, first.agent);
    await first.close();
    const second = await f.open({ create: false });
    assert.deepEqual(await second.submit('rpc-a', { sessionId: coldId, text: 'Retry D after cold recovery must not replace A' }), accepted);
    const agent = second.ctx.agents.get(coldId);
    assert.deepEqual(agent.inbox.nextTurn, [original, distinct]);
    assert.equal(second.adapter.requests.length, 0);
    assert.deepEqual(admitted(agent), []);
    assert.deepEqual(await second.submit('fresh-cue', { sessionId: coldId, text: 'Explicit fresh cue' }), accepted);
    await agent.whenIdle();
    const sent = admitted(agent);
    assert.deepEqual(sent.map(input => input.source.rpcId), ['rpc-a', 'rpc-b', 'fresh-cue']);
    assert.deepEqual(sent.slice(0, 2), [original, distinct]);
    assert.deepEqual(sent.slice(0, 2).map(input => input.content), [
      [{ type: 'text', text: originalText }], [{ type: 'text', text: originalText }],
    ]);
    assert.equal(second.adapter.requests.length, 3);
    seq = agent.session.seq;
    assert.deepEqual(await second.submit('rpc-a', { sessionId: coldId, text: 'Retry E after admission must not replace A' }), accepted);
    assert.equal(agent.session.seq, seq);
    assert.equal(second.adapter.requests.length, 3);
    assert.deepEqual(admitted(agent), sent);
    await second.ctx.sessions.flush(agent.session);
    await second.close();

    const third = await f.open({ create: false });
    assert.deepEqual(await third.submit('rpc-a', { sessionId: coldId, text: 'Retry F after completed reopen must not replace A' }), accepted);
    assert.deepEqual(admitted(third.ctx.agents.get(coldId)), sent);
    assert.equal(third.adapter.requests.length, 0);
  });

} else {
const prefix = process.env.DSH_PREFIX;
const modulePath = process.env.INPUT_RECOVERY_MODULE
  ?? (prefix && join(prefix, 'node_modules/@deepseek-ai/dsh-agent-loop/lib/index.js'));
if (!modulePath) throw Error('Set INPUT_RECOVERY_MODULE or DSH_PREFIX to the patched candidate');
const source = readFileSync(modulePath, 'utf8');
assert.match(source, /settledIds: messageIds/, 'tests require the applied recovery patch');
const deps = process.env.INPUT_RECOVERY_DEPS_PREFIX ?? prefix;
if (!deps) throw Error('Set INPUT_RECOVERY_DEPS_PREFIX to an isolated or installed dependency tree');
const require = createRequire(resolve(deps, 'package.json'));
const { z } = require('zod');
const { AgentModel, modelSelectionProjectionDefinition } = await import(pathToFileURL(join(deps, 'node_modules/@deepseek-ai/dsh-agent/lib/index.js')));
const { ToolActivationError } = await import(pathToFileURL(join(deps, 'node_modules/@deepseek-ai/dsh-tools/lib/index.js')));
const sessionApi = await import(pathToFileURL(join(deps, 'node_modules/@deepseek-ai/dsh-session/lib/index.js')));
// The companion recall gates (runtime/patches/*-companion-recall-gates.diff)
// add an import of dshGoRecall to the agent loop; the extracted classes need it
// in scope. With no recall module registered its gates let everything through.
// From the dependency tree, else from the patched candidate itself (a separate
// deps prefix may be an older, unpatched install).
async function recallBinding() {
  for (const llm of [
    join(deps, 'node_modules/@deepseek-ai/dsh-llm/lib/index.js'),
    resolve(dirname(modulePath), '../../dsh-llm/lib/index.js'),
  ]) {
    try {
      const { dshGoRecall: binding } = await import(pathToFileURL(llm));
      if (binding !== undefined) return binding;
    } catch {
      // Not there: try the next tree.
    }
  }
  throw Error('no patched @deepseek-ai/dsh-llm with dshGoRecall in the deps prefix or beside the candidate');
}
const dshGoRecall = await recallBinding();

function region(name) {
  const start = source.indexOf(`//#region lib/types/${name}.js`);
  const end = source.indexOf('//#endregion', start);
  assert(start >= 0 && end > start, `candidate region ${name}`);
  return source.slice(start, end);
}

class LlmError extends Error {}
const bindings = {
  z$1: z, AgentModel, ToolActivationError, dshGoRecall,
  agentEvents: (ctx, agent) => { ctx.constructingAgent = agent; return ctx.dispatch; },
  createScope: ctx => ({ ctx }),
  assembleContextFor: (agent, signal) => ({ agent, signal }),
  renderContextSections: () => [],
  joinContextSections: () => '',
  renderPrompt: () => 'synthetic prompt',
  createSystemMessage: text => ({ role: 'system', content: [{ type: 'text', text }] }),
  ToolCallRecovery: sessionApi.ToolCallRecovery,
  LlmError,
  errorChain: error => error.message,
  deepFreeze: value => value,
  assertNever: value => { throw Error(`Unexpected ${value}`); },
};
// The OHOS agent calls this module-local helper before claiming input.
const lifecycleHelper = source.match(/^function ohosLifecycle\(\) \{[\s\S]*?^\}/m)?.[0] ?? '';
const api = Function(...Object.keys(bindings), [
  lifecycleHelper,
  region('inbox'), region('runtime-context'), region('agent'),
  'return {ReactLoopInbox, ReactLoopAgent, inboxProjectionDefinition};',
].join('\n'))(...Object.values(bindings));
const definition = api.inboxProjectionDefinition;
const ids = messages => messages.map(message => message.id);
const message = (id, attachment = false) => ({
  id, role: 'user', source: { kind: 'user', rpcId: `rpc-${id}` },
  content: [{ type: 'text', text: `synthetic input ${id}` },
    ...(attachment ? [{ type: 'image', mimeType: 'image/png', data: 'c3ludGhldGlj' },
      { type: 'file', path: '/synthetic/attachment.txt', name: 'attachment.txt' }] : [])],
});

function fixture({ events = [], assemble, preStep, prepareCall, failAppend, notify } = {}) {
  let state = definition.init();
  const log = [];
  const listeners = new Set();
  const notifications = [];
  const counters = { assembly: 0, preparation: 0, wake: 0 };
  let session;
  function observe(event) {
    state = definition.stateSchema.parse(definition.apply(state, event));
    log.push(structuredClone(event));
  }
  for (const event of events) observe(event);
  session = {
    id: 'synthetic-session',
    surface: { contentGeneration: 0, nodes: [] },
    append(type, data, intent = {}) {
      if (failAppend?.(type, data, log)) throw Error('synthetic storage failure');
      const event = { type, data: structuredClone(data), seq: log.length, time: '2026-01-01T00:00:00Z', ...intent };
      observe(event);
      if (intent.surfaceOp === 'append') session.surface.nodes.push(event.seq);
      for (const listener of listeners) listener(session, event);
      return event;
    },
    snapshotEvents: () => [...log],
    eventAt: seq => log[seq],
    requestHeader: () => undefined,
  };
  const projections = {
    stateOf(_session, key) {
      if (key === 'inbox') return state;
      if (key === 'turnBoundary') return { lastTurn: log.findLast(e => e.type === 'turn/start')?.data.turn ?? 0 };
      throw Error(`Unexpected projection ${key}`);
    },
  };
  const dispatch = {
    emit: (type, data) => { notifications.push({ type, data }); notify?.(type, data, ctx.constructingAgent); },
    serial: async () => {},
    waterfall: async (type, args, fallback) => {
      if (type === 'agent/pre-step' && preStep) return preStep(args, fallback);
      return fallback();
    },
  };
  const ctx = {
    dispatch, sessionProjections: projections,
    tools: { resolve: async () => ({ dispose() {} }) },
    get: () => undefined,
    on: (type, listener) => { assert.equal(type, 'session/event'); listeners.add(listener); return () => listeners.delete(listener); },
    agents: { withInitiator: (_agent, fn) => fn() },
    systemPrompt: {
      async assemble(context) { counters.assembly++; return assemble ? assemble(context) : { tools: [] }; },
      refreshContext: assembly => assembly,
    },
    llm: {
      async prepareCall(config, signal) {
        counters.preparation++;
        return prepareCall ? prepareCall(config, signal) : { config };
      },
    },
  };
  const agent = new api.ReactLoopAgent(ctx, session.id, { provider: 'synthetic', model: 'test', reasoningEffort: 'max' }, session, { modelSelection: () => modelSelectionProjectionDefinition.init(), inbox: () => state }, log.findLast(e => e.type === 'turn/start')?.data.turn ?? 0);
  // The factory now calls recovery after SessionStore announcement; this isolated class fixture models that handoff.
  agent.inbox.recover();
  // Exercise the real step/admission path, then stop before starting any real model request.
  agent.buildRequest = () => { throw Error('synthetic post-admission failure'); };
  const originalWake = agent.wakeDriver;
  agent.wakeDriver = function (...args) { counters.wake++; return originalWake.apply(this, args); };
  return { agent, session, log, notifications, counters, state: () => state };
}
function running(f) {
  f.agent.phase = { kind: 'running', turn: 1, step: 0, abort: new AbortController(), wakeRequested: false };
  f.session.append('turn/start', { turn: 1 });
}
function cold(events, options = {}) {
  const committed = structuredClone(events);
  const closers = sessionApi.interruptedTurnClosers(committed);
  return fixture({ ...options, events: [...committed, ...closers] });
}
function clientInbox(events) {
  const pending = { 'next-turn': [], 'next-step': [] };
  for (const event of events) if (event.type === 'agent/inbox/spliced') {
    const data = event.data;
    pending[data.target].splice(data.start, data.removedCount ?? 0, ...data.inserted);
  }
  return pending;
}
function assertClientSees(f) {
  const view = definition.wire.viewSchema.parse(definition.wire.view(f.state()));
  assert.deepEqual(Object.keys(view).sort(), ['next-step', 'next-turn']);
  assert.deepEqual(clientInbox(f.log), view);
}

// OHOS-only integration: the real module helper and coordinator own admission.
// The existing fixture retains the real ReactLoopAgent/inbox and synthetic LLM.
if (globalThis[Symbol.for('dsh.go.ohos.sim')] === true) {
  try {
    assert.equal(source.match(/^function ohosLifecycle\(\) \{[\s\S]*?^\}/gm)?.length, 1,
      'OHOS simulation requires the unique real lifecycle helper');
    const { BoundaryCoordinator, lifecycleSymbol } = await import('../ohos/lifecycle/coordinator.mjs');
    const { openBoundaryJournal } = await import('../ohos/lifecycle/journal.mjs');
    const fs = await import('node:fs/promises');
    const { tmpdir } = await import('node:os');
    const { setImmediate: nextTurn } = await import('node:timers/promises');
    const binding = process._linkedBinding('dsh_ohos_publication');
    async function lifecycleFixture(t, f, directory) {
      const root = directory ?? await fs.mkdtemp(join(tmpdir(), 'input-lifecycle-'));
      const journal = await openBoundaryJournal({ directory: root, lockExclusive: binding.lockExclusive });
      const owner = new BoundaryCoordinator({ journal, bootId: 'input-test',
        flushSession: async () => true, readEvents: async () => f.log,
        resolveAgent: id => id === f.session.id ? f.agent : undefined });
      assert.equal(globalThis[lifecycleSymbol], undefined);
      globalThis[lifecycleSymbol] = owner;
      t.after(async () => {
        delete globalThis[lifecycleSymbol];
        await owner.close();
        if (!directory) await fs.rm(root, { recursive: true, force: true });
      });
      return { owner, journal, root };
    }
    function assertUnclaimed(f, original) {
      assert.deepEqual(f.agent.inbox.nextTurn, [original]);
      assert.deepEqual(f.state().inFlight, []);
      assert.equal(f.counters.assembly, 0);
      assert.equal(f.log.filter(e => e.type === 'user/message').length, 0);
      assert.equal(f.log.filter(e => e.type === 'agent/inbox/spliced' && e.data.removedCount).length, 0);
    }
    test('OHOS actual background gate keeps input unclaimed until foreground, then admits once', async t => {
      const f = fixture(), original = message('background', true);
      const { owner } = await lifecycleFixture(t, f);
      await owner.observeHost({ revision: 1, foreground: false });
      f.agent.followup(original); await nextTurn();
      assertUnclaimed(f, original);
      await owner.observeHost({ revision: 2, foreground: true });
      await f.agent.whenIdle();
      assert.equal(f.counters.assembly, 1);
      assert.deepEqual(ids(f.log.filter(e => e.type === 'user/message').map(e => e.data)), ['background']);
      assert.deepEqual(f.agent.inbox.nextTurn, []);
      await owner.observeHost({ revision: 3, foreground: true });
      await nextTurn();
      assert.equal(f.counters.assembly, 1);
    });
    test('OHOS actual paused cancellation consumes pending input without resurrection on resume', async t => {
      const f = fixture(), original = message('cancelled', true);
      const { owner } = await lifecycleFixture(t, f);
      await owner.pause(); f.agent.followup(original); await nextTurn();
      assertUnclaimed(f, original);
      await owner.cancel(f.session.id); await f.agent.whenIdle();
      assert.deepEqual(f.agent.inbox.nextTurn, []);
      assert.equal(f.counters.assembly, 0);
      assert.deepEqual(cold(f.log).agent.inbox.nextTurn, []);
      await owner.resume(); await nextTurn();
      assert.equal(f.counters.assembly, 0, 'resume alone must not restart the cancelled turn');
      f.agent.followup(message('fresh')); await f.agent.whenIdle();
      assert.deepEqual(ids(f.log.filter(e => e.type === 'user/message').map(e => e.data)), ['fresh']);
    });
    test('OHOS actual closed gate reports its error before claiming input', async t => {
      const f = fixture(), original = message('closed');
      const { owner } = await lifecycleFixture(t, f);
      await owner.close(); f.agent.followup(original); await f.agent.whenIdle();
      assertUnclaimed(f, original);
      assert.equal(f.notifications.find(e => e.type === 'agent/error').data.error.code, 'ERR_OHOS_LIFECYCLE_CLOSED');
    });
    test('OHOS actual resumed preparation failure cold-recovers original input without duplication', async t => {
      const f = fixture({ prepareCall: async () => { throw Error('OHOS preparation failed'); } });
      const original = message('cold', true);
      const { owner } = await lifecycleFixture(t, f);
      await owner.pause(); f.agent.followup(original); await nextTurn(); assertUnclaimed(f, original);
      await owner.resume(); await f.agent.whenIdle();
      assert.equal(f.counters.preparation, 1);
      assert.deepEqual(f.agent.inbox.nextTurn, [original]);
      const recovered = cold(f.log);
      assert.deepEqual(recovered.agent.inbox.nextTurn, [original]);
      recovered.agent.wakeDriver(); await recovered.agent.whenIdle();
      assert.deepEqual(ids(recovered.log.filter(e => e.type === 'user/message').map(e => e.data)), ['cold']);
      assert.deepEqual(recovered.state().inFlight, []);
    });
  } catch (error) {
    // Node --test-isolation=none can otherwise lose a top-level import failure.
    test('OHOS lifecycle fixture dependencies initialize', () => { throw error; });
  }
}

}
