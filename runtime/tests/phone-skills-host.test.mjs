// Real pinned AgentLoop, skill registry/tool, request projection, and auxiliary LlmRuntime.
// Native persistence/physical actions are the explicit RPC boundary of this test.
import test from 'node:test';
import assert from 'node:assert/strict';
import { join, resolve } from 'node:path';
import { pathToFileURL } from 'node:url';
import { setTimeout as delay } from 'node:timers/promises';
import { mkdtemp, mkdir, writeFile, rm } from 'node:fs/promises';
import { tmpdir } from 'node:os';
import { attachPhoneSkills, inject, guestPhoneNames, selectSkills, nativeBridge } from
  '../../app/android/app/src/main/assets/phone/skills.mjs';
import { createPaths } from '../direct/paths.mjs';

if (!process.env.DSH_PREFIX) throw new Error('Set DSH_PREFIX to the prepared patched runtime');
const base = join(resolve(process.env.DSH_PREFIX), 'node_modules/@deepseek-ai');
const load = name => import(pathToFileURL(join(base, name, 'lib/index.js')));
const { Context } = await load('cordis');
const { LocalFileSystem } = await load('dsh-fs-local');
const { LlmAdapter, createUserMessage, isAgentLoopRequest } = await load('dsh-llm');
const { renderSkillContent } = await load('dsh-skill');
let sequence = 0;
const item = (name = 'phone-search', state = 'trial') => ({
  name, display: 'Find an item', description: 'Search for an item', whenToUse: 'When searching',
  apps: ['com.example.app'], state, fingerprint: 'b'.repeat(64), readFingerprint: 'a'.repeat(64), updatedAt: 1,
  body: '---\nname: ' + name + '\n---\n\n## Entry\nOpen the app.\n## Steps\nSearch and verify.\n',
});
const tool = (name, args = {}) => ({ type: 'tool-call', id: 'call-' + ++sequence,
  name, arguments: JSON.stringify(args) });
async function until(check) {
  for (let i = 0; i < 1000; i++) { if (check()) return; await delay(5); }
  assert.fail('Timed out waiting for the integration boundary');
}

async function fixture(t, { script = [], skills = [item()], nativeFailure, restricted = false,
  quarantine = [], beforeRequest, suppress = false, guestRoot, mountLate = false, beforeAux,
  auxiliary = 'delta', replaceAdapter = false, omitCaller = false, replacePreStepSignal = false,
  nativeFinish, nativeOffer, nativeRead, nativeGet, initialGuestNames, onBridgeClose, ptc = false } = {}) {
  const root = await mkdtemp(join(tmpdir(), 'phone-skills-host-'));
  const ctx = new Context(), requests = [], calls = [], actions = [], events = [], warnings = [];
  t.after(async () => { try { await ctx.fiber.dispose(); } finally { await rm(root, { recursive: true, force: true }); } });
  await ctx.plugin(LocalFileSystem, { cwd: root }).await();
  for (const name of ['dsh-llm', 'dsh-session-store', 'dsh-session-data-persisted', 'dsh-session-projection',
    'dsh-system-prompt', 'dsh-tools', ...(ptc ? [] : ['dsh-tool-registry-native']), 'dsh-agent', 'dsh-agent-loop', 'dsh-skill', 'dsh-tool-skill']) {
    const plugin = await load(name);
    await ctx.plugin(plugin.default ?? plugin, {}).await();
  }
  await ctx.plugin((await load('dsh-working-directory')).default, { defaultDirectory: root }).await();
  if (ptc) {
    for (const [name, config] of [
      ['dsh-subprocess-local', {}], ['dsh-sandbox-local', {}],
      ['dsh-sandbox-policy', { mode: 'danger-full-access', workspaceRoot: root }],
      ['dsh-ptc-runtime-node', { executionMode: 'per-call' }], ['dsh-tool-registry-ptc', {}],
    ]) {
      const plugin = await load(name);
      await ctx.plugin(plugin.default ?? plugin, config).await();
    }
  }
  t.after(ctx.logger.exporter({ export(message) {
    if (message.type === 'warn') warnings.push(message.args.map(String).join(' '));
  } }));
  if (omitCaller) ctx.on('tools/pre-execute', (exec, next) => {
    // Only the legacy metadata boundary is simulated; AgentLoop and tool execution stay real.
    if (exec.name.startsWith('mcp__phone__')) delete exec.phoneCaller;
    return next();
  });
  if (replacePreStepSignal) ctx.on('agent/pre-step', (event, next) => {
    // Only observer metadata changes; the loop keeps its own signal for requests and tools.
    event.signal = AbortSignal.any([event.signal]);
    return next();
  });
  if (suppress) ctx.systemPrompt.suppressRuntimeContext();
  for (const name of ['mcp__phone__screen', 'mcp__phone__tap']) ctx.tools.register({
    name, description: 'Synthetic phone action', parameters: { type: 'object', properties: {} },
    output: { schema: { type: 'string' }, render: (_args, value) => [{ type: 'text', text: value }] },
    async execute() { actions.push(calls.filter(call => call.op === 'read').length); return 'accepted'; },
  });
  class Adapter extends LlmAdapter {
    async *stream(options) {
      requests.push(options);
      const main = options.sessionId !== undefined;
      if (!main) {
        await beforeAux?.(options);
        if (auxiliary === 'tool') yield { type: 'block-end', index: 0, block: tool('invented') };
        else {
          if (auxiliary !== 'block') yield { type: 'text-delta', index: 0, text: 'SKIP' };
          yield { type: 'block-end', index: 0, block: { type: 'text', text: 'SKIP' } };
        }
        yield { type: 'finish', reason: { kind: 'stop' } };
        return;
      }
      const index = requests.filter(request => request.sessionId !== undefined).length - 1;
      if (replaceAdapter && index === 0) registration.replace(['actual-provider', 'other-provider'], new Adapter());
      await beforeRequest?.(index, ctx, options);
      const blocks = script[index] ?? [{ type: 'text', text: 'Finished.' }];
      for (let i = 0; i < blocks.length; i++) yield { type: 'block-end', index: i, block: blocks[i] };
      yield { type: 'finish', reason: { kind: 'stop' } };
    }
  }
  const registration = ctx.llm.registerAdapter(['actual-provider', 'other-provider'], new Adapter());
  let bridgeClosed = false;
  const bridge = {
    async call(params) {
      if (bridgeClosed) throw new Error('PHONE_SKILLS_UNAVAILABLE');
      calls.push(params);
      if (nativeFailure === params.op) throw new Error('synthetic-private-path-must-not-be-logged');
      switch (params.op) {
        case 'catalog': return { control: true, learn: true, skills: structuredClone(skills), quarantined: quarantine };
        case 'get': return structuredClone(nativeGet ? await nativeGet(params) : skills.find(skill => skill.name === params.name));
        case 'read': return nativeRead ? nativeRead(params) : {};
        case 'finish': return typeof nativeFinish === 'function' ? nativeFinish(params) : nativeFinish ?? (params.draft ? { ticket: 'ticket', prompt: 'FIXED_SAFE_ABSTRACT_TRACE' } : {});
        case 'offer': return typeof nativeOffer === 'function' ? nativeOffer(params) : nativeOffer ?? {};
        default: assert.fail('Unexpected native operation');
      }
    },
    close() { bridgeClosed = true; onBridgeClose?.(); },
  };
  let attachment;
  const mount = () => {
    attachment = ctx.plugin({ name: 'test-phone-skills', inject,
      apply: context => attachPhoneSkills(context, bridge, renderSkillContent,
        initialGuestNames ?? (() => guestRoot ? guestPhoneNames(guestRoot) : Promise.resolve([])), isAgentLoopRequest) });
    return attachment;
  };
  if (!mountLate) await mount();
  ctx.on('session/event', (_session, event) => events.push(event));
  const handle = await ctx.agents.create({ sessionId: 'phone-skills-' + ++sequence,
    meta: { cwd: root },
    agentOptions: { provider: 'actual-provider', model: 'actual-model' } });
  const { agent } = handle;
  if (mountLate) await mount();
  if (guestRoot) await ctx.plugin(await load('dsh-skill-filesystem'),
    { customSkillDirs: [guestRoot], includeDefaultRoots: false, watch: false });
  if (restricted) agent.ctx.tools.restrict({ allow: [] });
  const send = async text => {
    agent.followup(createUserMessage({ source: { kind: 'user' }, content: [{ type: 'text', text }] }));
    await agent.whenIdle();
  };
  return { ctx, agent, calls, requests, actions, events, warnings, send, handle, attachment };
}

test('a completed phone turn with its actual goal and final answer requests a draft', async t => {
  const goal = 'PRIVATE_PHONE_GOAL: search and open the requested result.';
  const finalAnswer = 'PRIVATE_PHONE_ANSWER: the requested result is open.';
  const f = await fixture(t, { skills: [], script: [
    [tool('mcp__phone__tap')],
    [{ type: 'text', text: finalAnswer }],
  ] });
  await f.send(goal);
  await until(() => f.calls.some(call => call.op === 'finish'));
  const finishes = f.calls.filter(call => call.op === 'finish');
  assert.equal(finishes.length, 1);
  assert.equal(finishes[0].sessionId, f.agent.session.id);
  assert.equal(finishes[0].runLifecycle, 1);
  assert.equal(finishes[0].completion, 'completed');
  assert.equal(finishes[0].observationComplete, true);
  assert.equal(finishes[0].draft, true);
  assert.deepEqual(f.actions, [0]);
  assert.equal(f.events.findLast(event => event.type === 'turn/end').data.reason.kind, 'completed');

  await until(() => f.calls.some(call => call.op === 'offer'));
  const main = f.requests.filter(request => request.sessionId !== undefined);
  const auxiliary = f.requests.filter(request => request.sessionId === undefined);
  assert.equal(main.length, 2);
  assert.equal(auxiliary.length, 1);
  assert.deepEqual(JSON.parse(auxiliary[0].messages[0].content[0].text), { goal, finalAnswer });
  assert.equal(f.calls.filter(call => call.op === 'finish').length, 1);
  assert(!JSON.stringify(f.calls).includes(goal));
  assert(!JSON.stringify(f.calls).includes(finalAnswer));
  assert.deepEqual(f.warnings.filter(line => line.startsWith('phone skills: DRAFT_')), []);
  assert(!JSON.stringify(f.warnings).includes(goal));
  assert(!JSON.stringify(f.warnings).includes(finalAnswer));
});

test('cancelling after a phone action records an incomplete turn without requesting a draft', async t => {
  const goal = 'PRIVATE_PHONE_GOAL: cancel after the phone action.';
  let agent;
  const f = await fixture(t, { skills: [], script: [[tool('mcp__phone__tap')]],
    beforeRequest(index, _ctx, options) {
      if (index === 1) {
        agent.cancel({ kind: 'user' });
        options.signal.throwIfAborted();
      }
    },
  });
  agent = f.agent;
  await f.send(goal);
  await until(() => f.calls.some(call => call.op === 'finish'));
  assert.deepEqual(f.actions, [0]);
  assert.equal(f.events.findLast(event => event.type === 'turn/end').data.reason.kind, 'aborted');
  const finishes = f.calls.filter(call => call.op === 'finish');
  assert.equal(finishes.length, 1);
  assert.equal(finishes[0].completion, 'other');
  assert.equal(finishes[0].observationComplete, true);
  assert.equal(finishes[0].draft, false);
  assert.equal(f.requests.filter(request => request.sessionId !== undefined).length, 2);
  assert.equal(f.requests.filter(request => request.sessionId === undefined).length, 0);
  assert.equal(f.calls.filter(call => call.op === 'offer').length, 0);
  assert.deepEqual(f.warnings.filter(line => line.startsWith('phone skills: DRAFT_')),
    ['phone skills: DRAFT_SKIPPED: completion phase=engine']);
  assert(!JSON.stringify([f.calls, f.warnings]).includes(goal));
});

test('an automatic goal can complete a phone action without becoming a user goal for drafting', async t => {
  const goal = 'PRIVATE_PHONE_GOAL: an automatic phone followup.';
  const finalAnswer = 'PRIVATE_PHONE_ANSWER: the action is complete.';
  const f = await fixture(t, { skills: [], script: [
    [tool('mcp__phone__tap')], [{ type: 'text', text: finalAnswer }],
  ] });
  const message = createUserMessage({ source: { kind: 'goal' }, content: [{ type: 'text', text: goal }] });
  f.agent.followup(message);
  await f.agent.whenIdle();
  await until(() => f.calls.some(call => call.op === 'finish'));
  assert.deepEqual(f.actions, [0]);
  assert.equal(f.events.findLast(event => event.type === 'turn/end').data.reason.kind, 'completed');
  const main = f.requests.filter(request => request.sessionId !== undefined);
  assert.equal(main.length, 2);
  assert(main.every(request => request.messages.some(candidate => candidate.id === message.id &&
    candidate.role === 'user' && candidate.source.kind === 'goal')));
  const final = f.events.findLast(event => event.type === 'assistant/message').data.message;
  assert.equal(final.content.filter(block => block.type === 'text').map(block => block.text).join('\n'), finalAnswer);
  const finishes = f.calls.filter(call => call.op === 'finish');
  assert.equal(finishes.length, 1);
  assert.equal(finishes[0].completion, 'completed');
  assert.equal(finishes[0].observationComplete, true);
  assert.equal(finishes[0].draft, false);
  assert.equal(f.requests.filter(request => request.sessionId === undefined).length, 0);
  assert.equal(f.calls.filter(call => call.op === 'offer').length, 0);
  assert.deepEqual(f.warnings.filter(line => line.startsWith('phone skills: DRAFT_')),
    ['phone skills: DRAFT_SKIPPED: noGoal phase=engine']);
  assert(!JSON.stringify([f.calls, f.warnings]).includes(goal));
  assert(!JSON.stringify([f.calls, f.warnings]).includes(finalAnswer));
});

test('a completed phone turn with an empty final answer skips drafting', async t => {
  const goal = 'PRIVATE_PHONE_GOAL: perform the phone action.';
  const f = await fixture(t, { skills: [], script: [
    [tool('mcp__phone__tap')], [{ type: 'text', text: '' }],
  ] });
  await f.send(goal);
  await until(() => f.calls.some(call => call.op === 'finish'));
  assert.deepEqual(f.actions, [0]);
  assert.equal(f.events.findLast(event => event.type === 'turn/end').data.reason.kind, 'completed');
  const final = f.events.findLast(event => event.type === 'assistant/message').data.message;
  assert.equal(final.source.provider, 'actual-provider');
  assert.equal(final.source.model, 'actual-model');
  assert(!final.content.some(block => block.type === 'tool-call'));
  assert.equal(final.content.filter(block => block.type === 'text').map(block => block.text).join('\n'), '');
  const finishes = f.calls.filter(call => call.op === 'finish');
  assert.equal(finishes.length, 1);
  assert.equal(finishes[0].completion, 'completed');
  assert.equal(finishes[0].observationComplete, true);
  assert.equal(finishes[0].draft, false);
  assert.equal(f.requests.filter(request => request.sessionId !== undefined).length, 2);
  assert.equal(f.requests.filter(request => request.sessionId === undefined).length, 0);
  assert.equal(f.calls.filter(call => call.op === 'offer').length, 0);
  assert.deepEqual(f.warnings.filter(line => line.startsWith('phone skills: DRAFT_')),
    ['phone skills: DRAFT_SKIPPED: noFinalAnswer phase=engine']);
  assert(!JSON.stringify([f.calls, f.warnings]).includes(goal));
});

test('parallel skill read is not attributed until its complete result enters an actual later request', async t => {
  const f = await fixture(t, { script: [
    [tool('skill', { name: 'phone-search' }), tool('mcp__phone__tap')],
    [tool('mcp__phone__tap')],
  ] });
  await f.send('Original TASK words\nCase and newlines stay.');
  await until(() => f.calls.some(call => call.op === 'offer'));
  assert.deepEqual(f.actions, [0, 1]);
  assert.deepEqual(f.calls.find(call => call.op === 'read').reads,
    [{ name: 'phone-search', fingerprint: 'a'.repeat(64) }]);
  const auxiliary = f.requests.filter(request => request.sessionId === undefined);
  assert.equal(auxiliary.length, 1);
  assert.equal(auxiliary[0].provider, 'actual-provider');
  assert.equal(auxiliary[0].model, 'actual-model');
  assert.equal(auxiliary[0].tools, undefined);
  assert.equal(auxiliary[0].system, 'FIXED_SAFE_ABSTRACT_TRACE');
  assert.deepEqual(JSON.parse(auxiliary[0].messages[0].content[0].text),
    { goal: 'Original TASK words\nCase and newlines stay.', finalAnswer: 'Finished.' });
  assert(!JSON.stringify(f.calls).includes('Original TASK words'));
  assert.equal(f.calls.find(call => call.op === 'offer').response, 'SKIP');
  assert(!JSON.stringify(f.events).includes('FIXED_SAFE_ABSTRACT_TRACE'));
});

test('explicit slash reads can justify an action from the same model request', async t => {
  const f = await fixture(t, { script: [[tool('mcp__phone__tap')]] });
  await f.send('/phone-search');
  await until(() => f.calls.some(call => call.op === 'offer'));
  assert.deepEqual(f.actions, [1]);
  assert(f.requests[0].messages.some(message => message.source?.kind === 'skill-invocation'));
});

for (const source of ['tool', 'slash']) {
  test(source + ' skill witnesses follow the actual request across turns and content replacements', async t => {
    const call = tool('skill', { name: 'phone-search' });
    const script = Array.from({ length: 5 }, () => [
      [tool('mcp__phone__tap')], [{ type: 'text', text: 'Finished.' }],
    ]).flat();
    if (source === 'tool') script.unshift([call]);
    const f = await fixture(t, { script, nativeFinish: {} });
    await f.send(source === 'slash' ? '/phone-search' : 'Use the phone skill.');
    await until(() => f.calls.filter(call => call.op === 'finish').length === 1);
    assert.deepEqual(f.actions, [1]);
    let current = f.events.find(event => source === 'tool'
      ? event.type === 'tool/result' && event.data.message.toolCallId === call.id
      : event.type === 'user/message' && event.data.source?.kind === 'skill-invocation' &&
        event.data.source.form === 'instructions');
    assert(current);
    const original = source === 'tool' ? current.data.message : current.data;
    const visible = request => request.messages.find(message => source === 'tool'
      ? message.role === 'tool' && message.toolCallId === call.id
      : message.role === 'user' && message.id === original.id);
    assert(f.requests.some(request => visible(request)?.content[0]?.text === original.content[0].text));
    const nextTurn = async () => {
      const first = f.requests.length, finishes = f.calls.filter(call => call.op === 'finish').length;
      await f.send('Continue with the same phone procedure.');
      await until(() => f.calls.filter(call => call.op === 'finish').length === finishes + 1);
      assert.equal(f.requests.length - first, 2);
      return f.requests[first];
    };
    assert.deepEqual(visible(await nextTurn()), original);
    assert.deepEqual(f.actions, [1, 2]);

    // Use the real Session replacement boundary, not a mutation of frozen request options.
    const replaceContent = content => {
      const data = source === 'tool'
        ? { ...current.data, message: { ...current.data.message, content } }
        : { ...current.data, content };
      current = f.agent.session.append(current.type, data, {
        surfaceOp: { op: 'replace', startSeq: current.seq, endSeq: current.seq },
        sourceEventSeqs: [current.seq],
      });
    };
    replaceContent([{ type: 'text', text: 'Shortened procedure context.' }]);
    assert.equal(visible(await nextTurn()).content[0].text, 'Shortened procedure context.');
    assert.deepEqual(f.actions, [1, 2, 2]);
    replaceContent(original.content);
    assert.deepEqual(visible(await nextTurn()), original);
    assert.deepEqual(f.actions, [1, 2, 2, 3]);

    // Remove the paired skill call as well as its result so the remaining tool history is valid.
    const start = source === 'tool' ? f.events.find(event => event.type === 'assistant/message' &&
      event.data.message.content.some(block => block.type === 'tool-call' && block.id === call.id)) : current;
    assert(start);
    const nodes = f.agent.session.surface.nodes;
    const shadowed = nodes.slice(nodes.indexOf(start.seq), nodes.indexOf(current.seq) + 1);
    f.agent.session.append('user/message', createUserMessage({ source: { kind: 'user' },
      content: [{ type: 'text', text: 'The prior procedure context has been removed.' }] }), {
      surfaceOp: { op: 'replace', startSeq: start.seq, endSeq: current.seq },
      sourceEventSeqs: shadowed,
    });
    const removed = await nextTurn();
    assert.equal(visible(removed), undefined);
    assert(!removed.messages.some(message => message.content.some(block =>
      block.type === 'tool-call' && block.id === call.id)));
    assert.deepEqual(f.actions, [1, 2, 2, 3, 3]);
    assert.equal(f.calls.filter(call => call.op === 'get').length, 1);
    const reads = f.calls.filter(call => call.op === 'read');
    assert.equal(reads.length, 3);
    assert.equal(new Set(reads.map(call => call.runId)).size, 3);
    for (const read of reads) {
      assert.equal(read.sessionId, f.agent.session.id);
      assert.deepEqual(read.reads, [{ name: 'phone-search', fingerprint: 'a'.repeat(64) }]);
    }
    assert.equal(f.requests.filter(request => request.sessionId === undefined).length, 0);
    assert.equal(f.calls.filter(call => call.op === 'offer').length, 0);
    assert.equal(f.requests.length, source === 'tool' ? 11 : 10);
    assert(f.calls.filter(call => call.op === 'finish').every(call =>
      call.completion === 'completed' && call.observationComplete === true));
    assert.deepEqual(f.warnings, []);
  });
}

test('slash witnesses keep distinct approved versions until their messages leave the request', async t => {
  const original = item(), revised = { ...original, readFingerprint: 'b'.repeat(64),
    body: original.body.replace('Search and verify.', 'Filter, search and verify.') };
  const skills = [original];
  const script = Array.from({ length: 4 }, () => [
    [tool('mcp__phone__tap')], [{ type: 'text', text: 'Finished.' }],
  ]).flat();
  const f = await fixture(t, { skills, script, nativeFinish: {}, nativeRead({ reads }) {
    const current = skills[0];
    return reads.every(read => read.name === current.name && read.fingerprint === current.readFingerprint)
      ? {} : { error: 'changed' };
  } });
  const nextTurn = async text => {
    const first = f.requests.length, finishes = f.calls.filter(call => call.op === 'finish').length;
    await f.send(text);
    await until(() => f.calls.filter(call => call.op === 'finish').length === finishes + 1);
    assert.equal(f.requests.length - first, 2);
    return f.requests[first];
  };
  const first = await nextTurn('/phone-search');
  const originalMessage = first.messages.find(message => message.source?.kind === 'skill-invocation' &&
    message.source.form === 'instructions');
  assert(originalMessage);
  assert.deepEqual(f.actions, [1]);

  // Native snapshots model a normal edit, then a restore of the same approved body.
  skills[0] = revised;
  const second = await nextTurn('/phone-search');
  const revisedMessage = second.messages.find(message => message.source?.kind === 'skill-invocation' &&
    message.source.form === 'instructions' && message.id !== originalMessage.id);
  assert(revisedMessage);
  assert.notEqual(revisedMessage.content[0].text, originalMessage.content[0].text);
  assert.deepEqual(second.messages.find(message => message.id === originalMessage.id), originalMessage);
  assert.deepEqual(f.actions, [1, 2]);

  skills[0] = original;
  const restored = await nextTurn('Continue with the restored phone procedure.');
  assert.deepEqual(restored.messages.find(message => message.id === originalMessage.id), originalMessage);
  assert.deepEqual(restored.messages.find(message => message.id === revisedMessage.id), revisedMessage);
  assert.deepEqual(f.actions, [1, 2, 3]);

  const removed = f.events.find(event => event.type === 'user/message' && event.data.id === originalMessage.id);
  assert(removed);
  f.agent.session.append('user/message', createUserMessage({ source: { kind: 'user' },
    content: [{ type: 'text', text: 'The original procedure context has been removed.' }] }), {
    surfaceOp: { op: 'replace', startSeq: removed.seq, endSeq: removed.seq },
    sourceEventSeqs: [removed.seq],
  });
  const remaining = await nextTurn('Continue with the current conversation context.');
  assert(!remaining.messages.some(message => message.id === originalMessage.id));
  assert.deepEqual(remaining.messages.find(message => message.id === revisedMessage.id), revisedMessage);
  assert.deepEqual(f.actions, [1, 2, 3, 3]);
  assert.equal(f.calls.filter(call => call.op === 'get').length, 2);
  const reads = f.calls.filter(call => call.op === 'read');
  assert.deepEqual(reads.map(call => call.reads), [original, revised, original].map(skill =>
    [{ name: skill.name, fingerprint: skill.readFingerprint }]));
  assert.equal(new Set(reads.map(call => call.runId)).size, 3);
  assert(reads.every(call => call.sessionId === f.agent.session.id));
  const finishes = f.calls.filter(call => call.op === 'finish');
  assert.equal(new Set(finishes.map(call => call.runId)).size, 4);
  assert(finishes.every(call => call.completion === 'completed' && call.observationComplete === true));
  assert.equal(f.requests.length, 8);
  assert.equal(f.requests.filter(request => request.sessionId === undefined).length, 0);
  assert.equal(f.calls.filter(call => call.op === 'offer').length, 0);
  assert.deepEqual(f.warnings, []);
});

test('separate tool results remain attributable when two turns reuse a tool call id', async t => {
  const books = item('phone-books'), music = { ...item('phone-music'),
    apps: ['example.music'], readFingerprint: 'c'.repeat(64),
    body: books.body.replaceAll('phone-books', 'phone-music').replace('Search and verify.', 'Play the song.') };
  const firstRead = tool('skill', { name: books.name });
  const secondRead = { ...tool('skill', { name: music.name }), id: firstRead.id };
  const f = await fixture(t, { skills: [books, music], nativeFinish: {}, script: [
    [firstRead], [tool('mcp__phone__tap')], [{ type: 'text', text: 'Finished.' }],
    [secondRead], [tool('mcp__phone__tap')], [{ type: 'text', text: 'Finished.' }],
  ] });
  await f.send('Use the books procedure.');
  await until(() => f.calls.filter(call => call.op === 'finish').length === 1);
  await f.send('Use the music procedure.');
  await until(() => f.calls.filter(call => call.op === 'finish').length === 2);
  const results = f.requests[4].messages.filter(message => message.role === 'tool' &&
    message.toolCallId === firstRead.id);
  assert.equal(results.length, 2);
  assert.notEqual(results[0].id, results[1].id);
  assert(results[0].content[0].text.includes('Search and verify.'));
  assert(results[1].content[0].text.includes('Play the song.'));
  const ref = skill => ({ name: skill.name, fingerprint: skill.readFingerprint });
  assert.deepEqual(f.calls.filter(call => call.op === 'read').map(call => call.reads),
    [[ref(books)], [ref(books), ref(music)]]);
  assert.equal(f.calls.filter(call => call.op === 'get').length, 2);
  assert.deepEqual(f.actions, [1, 2]);
  assert.equal(f.requests.length, 6);
  assert.deepEqual(f.warnings, []);
});

test('a suspended receipt needs a newly delivered read before it can be accepted', async t => {
  const skill = item();
  const tap = () => [tool('mcp__phone__tap')];
  const get = () => [tool('skill', { name: skill.name })];
  let reads = 0;
  const f = await fixture(t, { skills: [skill], script: [tap(), tap(), get(), tap(), get(), tap(),
    [{ type: 'text', text: 'Finished.' }]], nativeFinish: {}, nativeRead() {
    return ++reads === 1 ? { suspended: [skill.name] } : {};
  } });
  await f.send('/phone-search');
  await until(() => f.calls.some(call => call.op === 'finish'));
  assert.deepEqual(f.actions, [1, 1, 2, 2]);
  const witness = { name: skill.name, fingerprint: skill.readFingerprint };
  assert.deepEqual(f.calls.filter(call => call.op === 'read').map(call => call.reads), [[witness], [witness]]);
  assert.equal(f.calls.filter(call => call.op === 'get').length, 3);
  assert.deepEqual(f.warnings, []);
});

test('native refusal of a retained witness preserves the later action and disables drafting', async t => {
  let reads = 0;
  const f = await fixture(t, { script: [
    [tool('mcp__phone__tap')], [{ type: 'text', text: 'Finished.' }],
    [tool('mcp__phone__tap')], [{ type: 'text', text: 'Finished again.' }],
  ], nativeFinish: {}, nativeRead() {
    // Current-version/suspension checks stay native; exercise their existing refusal boundary here.
    return ++reads === 1 ? {} : { error: 'changed' };
  } });
  await f.send('/phone-search');
  await until(() => f.calls.filter(call => call.op === 'finish').length === 1);
  await f.send('Continue with the same phone procedure.');
  await until(() => f.calls.filter(call => call.op === 'finish').length === 2);
  const instructions = f.requests[0].messages.find(message => message.source?.kind === 'skill-invocation');
  assert(instructions);
  assert.deepEqual(f.requests[2].messages.find(message => message.id === instructions.id), instructions);
  assert.deepEqual(f.actions, [1, 2]);
  assert.equal(f.calls.filter(call => call.op === 'get').length, 1);
  const witnesses = f.calls.filter(call => call.op === 'read');
  assert.equal(witnesses.length, 2);
  assert.notEqual(witnesses[0].runId, witnesses[1].runId);
  assert.deepEqual(witnesses[1].reads, [{ name: 'phone-search', fingerprint: 'a'.repeat(64) }]);
  const finishes = f.calls.filter(call => call.op === 'finish');
  assert.equal(finishes[0].observationComplete, true);
  assert.equal(finishes[1].observationComplete, false);
  assert.equal(finishes[1].completion, 'completed');
  assert.equal(finishes[1].draft, false);
  assert.equal(f.requests.length, 4);
  assert.equal(f.requests.filter(request => request.sessionId === undefined).length, 0);
  assert.equal(f.calls.filter(call => call.op === 'offer').length, 0);
  assert.deepEqual(f.warnings, [
    'phone skills: READ_WITNESS_UNAVAILABLE',
    'phone skills: DRAFT_SKIPPED: observationIncomplete phase=engine',
  ]);
});

test('a slash get that observes suspension preserves the other skill in the same request', async t => {
  const skills = [item('phone-browser'), { ...item('phone-contacts'), apps: ['com.example.contacts'],
    readFingerprint: 'c'.repeat(64) }];
  let suspendOnGet = false, reenableDuringContactsGet = false;
  let holdBrowserReply;
  const script = Array.from({ length: 4 }, () => [
    [tool('mcp__phone__tap')], [{ type: 'text', text: 'Finished.' }],
  ]).flat();
  const f = await fixture(t, { skills, script, nativeFinish: {}, async nativeGet({ name }) {
    if (name === 'phone-browser' && suspendOnGet) {
      suspendOnGet = false;
      skills[0] = { ...skills[0], state: 'suspended' };
    }
    if (name === 'phone-browser' && holdBrowserReply) {
      const snapshot = skills[0], { entered, release } = holdBrowserReply;
      holdBrowserReply = undefined;
      entered.resolve();
      await release.promise;
      return snapshot;
    }
    if (name === 'phone-contacts' && reenableDuringContactsGet) {
      // Release an older suspended reply after the newer active get from this same step.
      const entered = Promise.withResolvers(), release = Promise.withResolvers();
      holdBrowserReply = { entered, release };
      const late = f.ctx.skills.get('phone-browser', { scope: f.agent });
      await entered.promise;
      skills[0] = { ...skills[0], state: 'trial' };
      try {
        const latest = await f.ctx.skills.get('phone-browser', { scope: f.agent });
        assert.equal(latest.invocation.userInvocable, true);
      } finally { release.resolve(); }
      assert.equal((await late).invocation.userInvocable, false);
    }
    return skills.find(skill => skill.name === name);
  }, nativeRead({ reads }) {
    return reads.every(read => skills.some(skill => skill.name === read.name &&
      skill.state !== 'suspended' && skill.readFingerprint === read.fingerprint)) ? {} : { error: 'changed' };
  } });
  const send = async (text, count) => {
    await f.send(text);
    await until(() => f.calls.filter(call => call.op === 'finish').length === count);
  };
  await send('/phone-browser', 1);
  const original = f.requests[0].messages.find(message => message.source?.kind === 'skill-invocation');
  assert.equal(original.source.name, 'phone-browser');
  suspendOnGet = true;
  await send('/phone-browser /phone-contacts', 2);
  const instructions = f.requests[2].messages.filter(message => message.source?.kind === 'skill-invocation' &&
    message.source.form === 'instructions');
  assert.deepEqual(instructions.map(message => message.source.name), ['phone-browser', 'phone-contacts']);
  assert.deepEqual(instructions[0], original);
  const witnesses = () => f.calls.filter(call => call.op === 'read').map(call => call.reads);
  const [browser, contacts] = skills.map(skill => ({ name: skill.name, fingerprint: skill.readFingerprint }));
  assert.deepEqual(witnesses(), [[browser], [contacts]]);

  skills[0] = { ...skills[0], state: 'trial' };
  await send('Continue with the approved procedures.', 3);
  assert.deepEqual(witnesses(), [[browser], [contacts], [browser, contacts]]);
  assert.deepEqual(f.actions, [1, 2, 3]);
  assert.deepEqual(f.calls.filter(call => call.op === 'get').map(call => call.name),
    ['phone-browser', 'phone-browser', 'phone-contacts']);
  suspendOnGet = reenableDuringContactsGet = true;
  await send('/phone-browser /phone-contacts', 4);
  assert.deepEqual(witnesses().at(-1), [browser, contacts]);
  assert.deepEqual(f.calls.filter(call => call.op === 'get').slice(3).map(call => call.name),
    ['phone-browser', 'phone-contacts', 'phone-browser', 'phone-browser']);
  assert.deepEqual(f.actions, [1, 2, 3, 4]);
  assert(f.calls.filter(call => call.op === 'finish').every(call => call.observationComplete && call.draft));
  assert.equal(f.requests.length, 8);
  assert.equal(f.requests.filter(request => request.sessionId === undefined).length, 0);
  assert.deepEqual(f.warnings, []);
});

test('an unsuccessful parallel lookup leaves a successful slash read attributable', async t => {
  const skill = item();
  let gets = 0;
  const f = await fixture(t, { skills: [skill], script: [[tool('mcp__phone__tap')]], nativeFinish: {},
    async nativeGet() {
      if (++gets === 2) return { error: 'io' };
      assert.equal(await f.ctx.skills.get(skill.name, { scope: f.agent }), undefined);
      return skill;
    } });
  await f.send('/phone-search');
  await until(() => f.calls.some(call => call.op === 'finish'));
  const instructions = f.requests[0].messages.find(message => message.source?.form === 'instructions');
  assert(instructions.content[0].text.includes('Search and verify.'));
  assert.equal(gets, 2);
  assert.deepEqual(f.calls.filter(call => call.op === 'read').map(call => call.reads),
    [[{ name: skill.name, fingerprint: skill.readFingerprint }]]);
  assert.deepEqual(f.actions, [1]);
});

test('later catalogs in the same turn retire a previously approved tool read', async t => {
  const skills = [item('phone-browser'), { ...item('phone-contacts'),
    apps: ['com.example.contacts'], readFingerprint: 'c'.repeat(64) }];
  let browserGets = 0;
  const f = await fixture(t, { skills, nativeFinish: {}, script: [
    [tool('skill', { name: 'phone-browser' })],
    [tool('skill', { name: 'phone-browser' }), tool('skill', { name: 'phone-contacts' })],
    [tool('mcp__phone__tap')], [tool('mcp__phone__tap')], [{ type: 'text', text: 'Finished.' }],
  ], nativeGet({ name }) {
    if (name === 'phone-browser' && ++browserGets === 2) skills[0] = { ...skills[0], state: 'suspended' };
    return skills.find(skill => skill.name === name);
  }, nativeRead({ reads }) {
    return reads.some(read => skills.find(skill => skill.name === read.name).state === 'suspended')
      ? { error: 'changed' } : {};
  } });
  await f.send('Use the browser and contact phone procedures.');
  await until(() => f.calls.some(call => call.op === 'finish'));
  assert.deepEqual(f.calls.filter(call => call.op === 'read').map(call => call.reads),
    [[{ name: 'phone-contacts', fingerprint: skills[1].readFingerprint }]]);
  assert.deepEqual(f.actions, [1, 1]);
  assert.equal(f.calls.find(call => call.op === 'finish').observationComplete, true);
  assert.deepEqual(f.warnings, []);
});

test('known invalid historical witnesses do not block a freshly read skill from another app', async t => {
  for (const change of ['suspended', 'changed', 'deleted']) {
    const skills = [item('phone-browser'), { ...item('phone-contacts'),
      apps: ['com.example.contacts'], readFingerprint: 'b'.repeat(64) }];
    const f = await fixture(t, { skills, script: [
      [tool('mcp__phone__tap')], [{ type: 'text', text: 'Finished.' }],
      [tool('mcp__phone__tap')], [{ type: 'text', text: 'Finished contacts.' }],
    ], nativeFinish: {}, nativeGet({ name }) {
      const index = skills.findIndex(skill => skill.name === name);
      if (name === 'phone-contacts') {
        // The slash get follows this step's catalog. Its newer definition must remain eligible.
        skills[index] = { ...skills[index], readFingerprint: 'c'.repeat(64),
          body: skills[index].body.replace('Search and verify.', 'Find the contact and verify.') };
      }
      return skills[index];
    }, nativeRead({ reads }) {
      // Model the existing atomic native refusal boundary, not native usage accounting.
      const changed = reads.some(read => {
        const current = skills.find(skill => skill.name === read.name);
        return !current || current.state === 'suspended' || current.readFingerprint !== read.fingerprint;
      });
      return changed ? { error: 'changed' } : {};
    } });
    await f.send('/phone-browser');
    await until(() => f.calls.filter(call => call.op === 'finish').length === 1);
    const oldInstructions = f.requests[0].messages.find(message => message.source?.kind === 'skill-invocation');
    assert.equal(oldInstructions.source.name, 'phone-browser');
    if (change === 'deleted') skills.shift();
    else skills[0] = { ...skills[0], ...(change === 'suspended'
      ? { state: 'suspended' } : { readFingerprint: 'd'.repeat(64) }) };

    await f.send('/phone-contacts');
    await until(() => f.calls.filter(call => call.op === 'finish').length === 2);
    const next = f.requests[2];
    assert.deepEqual(next.messages.find(message => message.id === oldInstructions.id), oldInstructions);
    const fresh = next.messages.find(message => message.source?.kind === 'skill-invocation' &&
      message.source.name === 'phone-contacts');
    assert(fresh.content[0].text.includes('Find the contact and verify.'));
    assert.deepEqual(f.actions, [1, 2]);
    assert.deepEqual(f.calls.filter(call => call.op === 'get').map(call => call.name),
      ['phone-browser', 'phone-contacts']);
    const reads = f.calls.filter(call => call.op === 'read');
    assert.equal(reads.length, 2);
    assert.notEqual(reads[0].runId, reads[1].runId);
    assert.deepEqual(reads[1].reads, [{ name: 'phone-contacts', fingerprint: 'c'.repeat(64) }]);
    assert.equal(f.requests.length, 4);
    assert.equal(f.requests.filter(request => request.sessionId === undefined).length, 0);
    assert.equal(f.calls.filter(call => call.op === 'offer').length, 0);
    const finish = f.calls.filter(call => call.op === 'finish')[1];
    assert.equal(finish.completion, 'completed');
    assert.equal(finish.observationComplete, true);
    assert.equal(finish.draft, true);
    assert.deepEqual(f.warnings, []);
  }
});

test('model catalog is capped at forty, native suspended and unreviewed entries shadow filesystem skills', async t => {
  const skills = Array.from({ length: 42 }, (_, i) =>
    item('phone-item-' + String.fromCharCode(97 + Math.floor(i / 26), 97 + i % 26)));
  skills.push(item('phone-suspended', 'suspended'));
  skills[41].state = 'active';
  skills[41].whenToUse = 'Unique topic';
  const f = await fixture(t, { skills, quarantine: ['phone-unreviewed'], suppress: true });
  await f.send('Unique topic');
  const listing = await f.ctx.skills.list({ scope: f.agent });
  assert.equal(listing.filter(skill => skill.invocation.modelInvocable).length, 40);
  assert.equal(listing.filter(skill => skill.invocation.userInvocable).length, 42);
  assert.equal(listing.find(skill => skill.name === 'phone-unreviewed').invocation.userInvocable, false);
  const contexts = f.requests[0].messages.filter(message => message.source?.kind === 'runtime-context');
  const index = contexts.flatMap(message => message.source.sections ?? [])
    .find(section => section.name === 'dsh-go:phone-skills').text;
  assert(index.includes('"display":"Find an item"'));
  assert(index.includes('"description":'));
  assert(index.indexOf(skills[41].name) < index.indexOf(skills[0].name));
  assert(!index.includes('phone-suspended'));
  assert(!index.includes('phone-unreviewed'));
});

test('no-phone scopes and unavailable native learning do not block ordinary conversations', async t => {
  for (const options of [{ restricted: true }, { nativeFailure: 'catalog' }]) {
    const f = await fixture(t, options);
    await f.send('Ordinary conversation');
    assert.equal(f.requests.length, 1);
    assert.equal(f.events.findLast(event => event.type === 'turn/end').data.reason.kind, 'completed');
    assert(!JSON.stringify(f.requests[0].messages).includes('Phone procedures approved by the user'));
    if (options.nativeFailure === 'catalog')
      assert(f.warnings.includes('phone skills: DRAFT_SKIPPED: catalogUnavailable phase=engine'));
  }
});

test('missing catalog or legacy caller metadata explains the absent draft without suppressing phone actions', async t => {
  const goal = 'PRIVATE_PHONE_GOAL: perform the phone action.';
  for (const [options, reason] of [[{ nativeFailure: 'catalog' }, 'disabled'], [{ omitCaller: true }, 'caller']]) {
    const f = await fixture(t, { ...options, script: [[tool('mcp__phone__tap')]] });
    await f.send(goal);
    assert.deepEqual(f.actions, [0]);
    assert.equal(f.events.findLast(event => event.type === 'turn/end').data.reason.kind, 'completed');
    assert.equal(f.calls.filter(call => call.op === 'finish').length, 0);
    assert.equal(f.calls.filter(call => call.op === 'offer').length, 0);
    assert.equal(f.requests.filter(request => request.sessionId === undefined).length, 0);
    assert(f.warnings.includes('phone skills: DRAFT_SKIPPED: ' + reason + ' phase=engine'));
    if (options.nativeFailure)
      assert(f.warnings.includes('phone skills: DRAFT_SKIPPED: catalogUnavailable phase=engine'));
    assert(!JSON.stringify(f.warnings).includes(goal));
    assert(!JSON.stringify(f.warnings).includes('synthetic-private-path-must-not-be-logged'));
  }
});

test('read witness failure identifies both engine and native finish without suppressing the phone action', async t => {
  const f = await fixture(t, { script: [[tool('mcp__phone__tap')]], nativeFailure: 'read',
    nativeFinish: { draftSkipped: 'observationIncomplete' } });
  await f.send('/phone-search');
  await until(() => f.calls.some(call => call.op === 'finish'));
  assert.deepEqual(f.actions, [1]);
  assert.equal(f.calls.filter(call => call.op === 'read').length, 1);
  const finishes = f.calls.filter(call => call.op === 'finish');
  assert.equal(finishes.length, 1);
  assert.equal(finishes[0].observationComplete, false);
  assert.equal(finishes[0].draft, false);
  assert.equal(f.calls.filter(call => call.op === 'offer').length, 0);
  assert.equal(f.requests.filter(request => request.sessionId === undefined).length, 0);
  assert.deepEqual(f.warnings.filter(line => line.startsWith('phone skills: ')), [
    'phone skills: READ_WITNESS_UNAVAILABLE',
    'phone skills: DRAFT_SKIPPED: observationIncomplete phase=engine',
    'phone skills: DRAFT_SKIPPED: observationIncomplete phase=finish',
  ]);
  assert(!JSON.stringify(f.warnings).includes('synthetic-private-path-must-not-be-logged'));
});

test('a task that actually changes model route skips drafting instead of using a later selected route', async t => {
  let agent;
  const f = await fixture(t, { script: [[tool('mcp__phone__tap')]],
    beforeRequest(index) { if (index === 0) agent.model.select({ provider: 'other-provider', model: 'other-model' }); },
  });
  agent = f.agent;
  await f.send('Change route after this action');
  await until(() => f.calls.some(call => call.op === 'finish'));
  assert.equal(f.calls.find(call => call.op === 'finish').draft, false);
  assert.equal(f.requests.filter(request => request.sessionId === undefined).length, 0);
  assert.deepEqual(f.warnings.filter(line => line.startsWith('phone skills: DRAFT_SKIPPED:')),
    ['phone skills: DRAFT_SKIPPED: mixed phase=engine']);
});

test('a different pre-step observer signal explains the missing route without suppressing phone actions', async t => {
  const goal = 'PRIVATE_PHONE_GOAL: perform the phone action.';
  const finalAnswer = 'PRIVATE_PHONE_ANSWER: the action is complete.';
  const f = await fixture(t, { replacePreStepSignal: true,
    script: [[tool('mcp__phone__tap')], [{ type: 'text', text: finalAnswer }]] });
  await f.send(goal);
  assert.deepEqual(f.actions, [0]);
  assert.equal(f.events.findLast(event => event.type === 'turn/end').data.reason.kind, 'completed');
  assert.equal(f.requests.filter(request => request.sessionId !== undefined).length, 2);
  await until(() => f.calls.some(call => call.op === 'finish'));
  const finishes = f.calls.filter(call => call.op === 'finish');
  assert.equal(finishes.length, 1);
  assert.equal(finishes[0].draft, false);
  assert.equal(f.calls.filter(call => call.op === 'offer').length, 0);
  assert.equal(f.requests.filter(request => request.sessionId === undefined).length, 0);
  assert.deepEqual(f.warnings.filter(line => line.startsWith('phone skills: DRAFT_')), [
    'phone skills: DRAFT_SKIPPED: route phase=engine',
    'phone skills: DRAFT_OBSERVATION: signalMismatch phase=engine',
  ]);
  assert(!JSON.stringify(f.warnings).includes(goal));
  assert(!JSON.stringify(f.warnings).includes(finalAnswer));
});

test('same-named adapter replacement after a task request prevents auxiliary dispatch', async t => {
  const f = await fixture(t, { script: [[tool('mcp__phone__tap')]], replaceAdapter: true });
  await f.send('Use the phone');
  await until(() => f.calls.some(call => call.op === 'finish'));
  assert.equal(f.calls.find(call => call.op === 'finish').draft, false);
  assert.equal(f.requests.filter(request => request.sessionId === undefined).length, 0);
  assert.deepEqual(f.warnings.filter(line => line.startsWith('phone skills: DRAFT_SKIPPED:')),
    ['phone skills: DRAFT_SKIPPED: adapterChanged phase=engine']);
});

test('native finish skips retain their outcomes and identify the finish phase', async t => {
  const goal = 'PRIVATE_PHONE_GOAL: perform the phone action.';
  for (const result of [{ draftSkipped: 'canLearn' }, { draftSkipped: 'learnOff' },
    { error: 'changed', draftSkipped: 'epoch' }]) {
    const f = await fixture(t, { script: [[tool('mcp__phone__tap')]], nativeFinish: result });
    await f.send(goal);
    await until(() => f.warnings.some(line => line.startsWith('phone skills: DRAFT_SKIPPED: ' + result.draftSkipped)));
    assert.deepEqual(f.actions, [0]);
    assert.equal(f.calls.filter(call => call.op === 'finish').length, 1);
    assert.equal(f.calls.find(call => call.op === 'finish').draft, true);
    assert.equal(f.calls.filter(call => call.op === 'offer').length, 0);
    assert.equal(f.requests.filter(request => request.sessionId === undefined).length, 0);
    const expected = ['phone skills: DRAFT_SKIPPED: ' + result.draftSkipped + ' phase=finish'];
    if (result.error) expected.push('phone skills: FINISH_REFUSED');
    assert.deepEqual(f.warnings.filter(line => line.startsWith('phone skills: ')), expected);
    assert(!JSON.stringify(f.warnings).includes(goal));
  }
});

test('native offer skips retain their outcomes and identify the offer phase', async t => {
  const goal = 'PRIVATE_PHONE_GOAL: perform the phone action.';
  const finalAnswer = 'PRIVATE_PHONE_ANSWER: the action is complete.';
  for (const result of [{ draftSkipped: 'modelSkip' }, { draftSkipped: 'learnOff' },
    { error: 'changed', draftSkipped: 'error:changed' }]) {
    const f = await fixture(t, { script: [[tool('mcp__phone__tap')], [{ type: 'text', text: finalAnswer }]],
      nativeOffer: result });
    await f.send(goal);
    await until(() => f.warnings.some(line => line.startsWith('phone skills: DRAFT_SKIPPED: ' + result.draftSkipped)));
    assert.deepEqual(f.actions, [0]);
    assert.equal(f.calls.filter(call => call.op === 'finish').length, 1);
    assert.equal(f.calls.find(call => call.op === 'finish').draft, true);
    const offers = f.calls.filter(call => call.op === 'offer');
    assert.equal(offers.length, 1);
    assert.equal(offers[0].response, 'SKIP');
    assert.equal(f.requests.filter(request => request.sessionId === undefined).length, 1);
    const expected = ['phone skills: DRAFT_SKIPPED: ' + result.draftSkipped + ' phase=offer'];
    if (result.error) expected.push('phone skills: DRAFT_REFUSED');
    assert.deepEqual(f.warnings.filter(line => line.startsWith('phone skills: ')), expected);
    assert(!JSON.stringify(f.warnings).includes(goal));
    assert(!JSON.stringify(f.warnings).includes(finalAnswer));
  }
});

test('cleanup results follow the original draft failure without becoming skip reasons', async t => {
  const goal = 'PRIVATE_PHONE_GOAL: perform the phone action.';
  const finalAnswer = 'PRIVATE_PHONE_ANSWER: the action is complete.';
  for (const result of [{ draftSkipped: 'released' }, { error: 'changed', draftSkipped: 'error:changed' }]) {
    const f = await fixture(t, { script: [[tool('mcp__phone__tap')], [{ type: 'text', text: finalAnswer }]],
      nativeOffer: result, auxiliary: 'tool' });
    await f.send(goal);
    await until(() => f.warnings.some(line => line.includes(result.draftSkipped)));
    assert.deepEqual(f.actions, [0]);
    assert.equal(f.calls.filter(call => call.op === 'finish').length, 1);
    assert.equal(f.calls.find(call => call.op === 'finish').draft, true);
    const offers = f.calls.filter(call => call.op === 'offer');
    assert.equal(offers.length, 1);
    assert.equal(offers[0].response, null);
    assert.equal(f.requests.filter(request => request.sessionId !== undefined).length, 2);
    assert.equal(f.requests.filter(request => request.sessionId === undefined).length, 1);
    assert.deepEqual(f.warnings.filter(line => line.startsWith('phone skills: ')), [
      'phone skills: DRAFT_FAILED',
      'phone skills: DRAFT_CLEANUP: ' + result.draftSkipped,
    ]);
    assert(!JSON.stringify(f.warnings).includes(goal));
    assert(!JSON.stringify(f.warnings).includes(finalAnswer));
  }
});

test('a rejected offer releases its known ticket without resubmitting the proposal', async t => {
  for (const consumedBeforeFailure of [false, true]) {
    let ticketAvailable = true;
    const goal = 'PRIVATE_PHONE_GOAL: perform the phone action.';
    const finalAnswer = 'PRIVATE_PHONE_ANSWER: the action is complete.';
    const f = await fixture(t, { script: [[tool('mcp__phone__tap')], [{ type: 'text', text: finalAnswer }]],
      nativeOffer: params => {
        assert.equal(params.ticket, 'ticket');
        // Native persistence is this test's RPC boundary. Both delivery outcomes reject
        // the same host request; the original proposal must never be submitted again.
        if (params.response !== null) {
          assert.equal(params.response, 'SKIP');
          if (consumedBeforeFailure) ticketAvailable = false;
          throw new Error('synthetic-private-offer-transport-failure');
        }
        if (!ticketAvailable) return { error: 'changed', draftSkipped: 'error:changed' };
        ticketAvailable = false;
        return { draftSkipped: 'released' };
      } });
    await f.send(goal);
    const cleanup = 'phone skills: DRAFT_CLEANUP: ' + (consumedBeforeFailure ? 'error:changed' : 'released');
    await until(() => f.warnings.includes(cleanup));
    assert.equal(ticketAvailable, false);
    assert.deepEqual(f.actions, [0]);
    assert.equal(f.calls.filter(call => call.op === 'finish').length, 1);
    assert.deepEqual(f.calls.filter(call => call.op === 'offer').map(call => call.response), ['SKIP', null]);
    assert.equal(f.requests.filter(request => request.sessionId !== undefined).length, 2);
    assert.equal(f.requests.filter(request => request.sessionId === undefined).length, 1);
    assert.deepEqual(f.warnings.filter(line => line.startsWith('phone skills: ')), [
      'phone skills: DRAFT_FAILED', cleanup,
    ]);
    for (const privateText of [goal, finalAnswer, 'synthetic-private-offer-transport-failure'])
      assert(!JSON.stringify(f.warnings).includes(privateText));
  }
});

test('a failed ticket release does not retry the offer or the auxiliary request', async t => {
  const f = await fixture(t, { script: [[tool('mcp__phone__tap')]], nativeFailure: 'offer' });
  await f.send('Complete the phone task');
  await until(() => f.warnings.includes('phone skills: DRAFT_RELEASE_FAILED'));
  assert.deepEqual(f.actions, [0]);
  assert.equal(f.calls.filter(call => call.op === 'finish').length, 1);
  assert.deepEqual(f.calls.filter(call => call.op === 'offer').map(call => call.response), ['SKIP', null]);
  assert.equal(f.requests.filter(request => request.sessionId !== undefined).length, 2);
  assert.equal(f.requests.filter(request => request.sessionId === undefined).length, 1);
  assert.deepEqual(f.warnings.filter(line => line.startsWith('phone skills: ')), [
    'phone skills: DRAFT_FAILED', 'phone skills: DRAFT_RELEASE_FAILED',
  ]);
});

test('first native outage shadows actual filesystem definitions and hot-mounted agents initialize', async t => {
  const root = await mkdtemp(join(tmpdir(), 'phone-skill-files-'));
  t.after(() => rm(root, { recursive: true, force: true }));
  await mkdir(join(root, 'phone-search'));
  await writeFile(join(root, 'phone-search/SKILL.md'),
    '---\nname: phone-search\ndescription: Unapproved filesystem body\n---\nNever execute this fixture.\n');
  const f = await fixture(t, { nativeFailure: 'catalog', guestRoot: root, mountLate: true });
  await f.send('Ordinary conversation');
  const skill = (await f.ctx.skills.list({ scope: f.agent })).find(skill => skill.name === 'phone-search');
  assert.equal(skill.provider, 'dsh-go-phone');
  assert.deepEqual(skill.invocation, { modelInvocable: false, userInvocable: false });
  assert(!JSON.stringify(f.requests[0].messages).includes('Unapproved filesystem body'));
});

test('Chinese task words select a relevant older procedure beyond the first forty', () => {
  const skills = Array.from({ length: 40 }, (_, index) => ({ ...item('phone-recent-' + index),
    display: '打开设置', description: '调节亮度', whenToUse: '屏幕', updatedAt: 100 + index }));
  skills.push({ ...item('phone-voice'), display: '微信发语音', description: '给联系人发送语音消息',
    whenToUse: '微信聊天', apps: ['com.tencent.mm'], updatedAt: 1 });
  assert(selectSkills(skills, '请在微信给同事发语音').some(skill => skill.name === 'phone-voice'));
});

test('auxiliary complete text blocks are accepted once and tool blocks are rejected', async t => {
  for (const auxiliary of ['block', 'tool']) {
    const f = await fixture(t, { script: [[tool('mcp__phone__tap')]], auxiliary });
    await f.send('Use the phone');
    await until(() => f.calls.some(call => call.op === 'offer'));
    assert.equal(f.calls.find(call => call.op === 'offer').response, auxiliary === 'block' ? 'SKIP' : null);
  }
});

test('disposing phone skills releases live agents and does not attach a pending one', async t => {
  const entered = Promise.withResolvers(), release = Promise.withResolvers();
  const marker = 'phone-lifecycle-observation';
  let lookups = 0, closes = 0;
  const f = await fixture(t, {
    initialGuestNames: async () => {
      if (++lookups === 2) { entered.resolve(); await release.promise; }
      return [marker];
    },
    onBridgeClose: () => { closes++; },
  });
  const listed = async agent => (await f.ctx.skills.list({ scope: agent })).some(skill => skill.name === marker);
  assert.equal(await listed(f.agent), true);
  const sessionId = 'phone-skills-pending-' + ++sequence;
  const creation = f.ctx.agents.create({ sessionId, agentOptions: { provider: 'actual-provider', model: 'actual-model' } });
  await entered.promise;
  const second = f.ctx.agents.get(sessionId);
  try { await f.attachment.dispose(); } finally { release.resolve(); }
  assert.equal((await creation).agent, second);
  assert.equal(closes, 1);
  assert.equal(await listed(f.agent), false);
  assert.equal(await listed(second), false);
  assert.equal(lookups, 2);
  assert.deepEqual(f.calls, []);
  assert.deepEqual(f.requests, []);
});

test('unloading releases a known draft ticket even when the auxiliary stream ignores abort', async t => {
  const entered = Promise.withResolvers(), resume = Promise.withResolvers();
  t.after(() => resume.resolve());
  const order = [];
  const f = await fixture(t, { script: [[tool('mcp__phone__tap')]],
    beforeAux: async () => { entered.resolve(); await resume.promise; },
    nativeOffer: ({ ticket, response }) => { order.push([ticket, response]); return { draftSkipped: 'released' }; },
    onBridgeClose: () => order.push('closed'),
  });
  await f.send('First phone task');
  await entered.promise;
  await f.attachment.dispose();
  assert.deepEqual(order, [['ticket', null], 'closed']);
  resume.resolve();
  await new Promise(resolve => setImmediate(resolve));
  assert.deepEqual(order, [['ticket', null], 'closed']);
  assert.equal(f.calls.filter(call => call.op === 'finish').length, 1);
  assert.equal(f.requests.filter(request => request.sessionId === undefined).length, 1);
});

test('unloading drains a second ticket received while the first release is in flight', async t => {
  const firstAux = Promise.withResolvers(), resumeAux = Promise.withResolvers();
  t.after(() => resumeAux.resolve());
  const secondFinish = Promise.withResolvers(), returnSecond = Promise.withResolvers();
  const releaseStarted = [Promise.withResolvers(), Promise.withResolvers()];
  const allowRelease = [Promise.withResolvers(), Promise.withResolvers()];
  t.after(() => { returnSecond.resolve(); for (const pending of allowRelease) pending.resolve(); });
  const order = [];
  let issued = 0;
  const f = await fixture(t, { script: [[tool('mcp__phone__tap')], [{ type: 'text', text: 'Done.' }], [tool('mcp__phone__tap')]],
    beforeAux: async () => { firstAux.resolve(); await resumeAux.promise; },
    nativeFinish: async () => {
      const ticket = String(++issued);
      if (ticket === '2') { secondFinish.resolve(); await returnSecond.promise; }
      return { ticket, prompt: 'Synthetic trace' };
    },
    nativeOffer: async ({ ticket, response }) => {
      const index = Number(ticket) - 1;
      releaseStarted[index].resolve();
      await allowRelease[index].promise;
      order.push([ticket, response]);
      return { draftSkipped: 'released' };
    },
    onBridgeClose: () => order.push('closed'),
  });
  await f.send('First phone task'); await firstAux.promise;
  await f.send('Second phone task'); await secondFinish.promise;
  const unloading = f.attachment.dispose();
  await releaseStarted[0].promise;
  returnSecond.resolve(); await releaseStarted[1].promise;
  allowRelease[0].resolve(); await new Promise(resolve => setImmediate(resolve));
  assert.deepEqual(order, [['1', null]]);
  allowRelease[1].resolve(); await unloading;
  assert.deepEqual(order, [['1', null], ['2', null], 'closed']);
  assert.equal(f.requests.filter(request => request.sessionId === undefined).length, 1);
});

test('disposing an agent cancels an earlier turn draft even after a later turn starts', async t => {
  const entered = Promise.withResolvers(), release = Promise.withResolvers();
  t.after(() => release.resolve());
  const f = await fixture(t, { script: [[tool('mcp__phone__tap')]],
    beforeAux: async () => { entered.resolve(); await release.promise; } });
  await f.send('First phone task');
  await entered.promise;
  await f.send('Second ordinary turn');
  await f.handle.dispose();
  release.resolve();
  await until(() => f.calls.some(call => call.op === 'offer'));
  assert.equal(f.calls.find(call => call.op === 'offer').response, null);
});

test('Direct paths and a later relay connection work without replaying a failed request', async t => {
  const root = await mkdtemp(join(tmpdir(), 'phone-skills-direct-'));
  const symbol = Symbol.for('dsh.go.direct'), before = globalThis[symbol];
  globalThis[symbol] = createPaths(root, []);
  t.after(async () => { if (before === undefined) delete globalThis[symbol]; else globalThis[symbol] = before;
    await rm(root, { recursive: true, force: true }); });
  await mkdir(join(root, 'opt/dsh-app/phone'), { recursive: true });
  await mkdir(join(root, 'var/lib/dsh-app/phone'), { recursive: true });
  await writeFile(join(root, 'opt/dsh-app/phone/relay.cjs'),
    "const fs=require('fs'),rl=require('readline');" +
    "if(JSON.parse(fs.readFileSync(process.argv[2])).fail)process.exit(2);" +
    "rl.createInterface({input:process.stdin}).on('line',l=>{const q=JSON.parse(l);" +
    "process.stdout.write(JSON.stringify({id:q.id,result:{operation:q.params.op}})+'\\n')});");
  const config = join(root, 'var/lib/dsh-app/phone/bridge.json');
  await writeFile(config, JSON.stringify({ fail: true }));
  const bridge = nativeBridge();
  t.after(() => bridge.close());
  await assert.rejects(bridge.call({ op: 'catalog' }), /PHONE_SKILLS_UNAVAILABLE/);
  await writeFile(config, JSON.stringify({ fail: false }));
  assert.deepEqual(await bridge.call({ op: 'get' }), { operation: 'get' });
});


for (const restricted of [false, true]) test(`real PTC phone bindings respect scoped visibility (${restricted ? 'restricted' : 'available'})`, { timeout: 15_000 }, async t => {
  const f = await fixture(t, { ptc: true, restricted, skills: [], script: [
    [tool('run_code', { code: "inspect(await tools.mcp__phone__tap({}));", description: 'Synthetic phone action' })],
    [{ type: 'text', text: 'The requested action completed.' }],
  ] });
  await f.send('Perform the synthetic phone action.');
  const main = f.requests.filter(request => request.sessionId !== undefined);
  assert.equal(main.length, 2);
  assert.deepEqual(main[0].tools.map(tool => tool.name), ['run_code'], 'phone tools are PTC bindings, not root declarations');
  assert.equal(f.events.findLast(event => event.type === 'turn/end').data.reason.kind, 'completed');
  if (restricted) {
    assert.deepEqual(f.actions, []);
    assert.equal(f.calls.filter(call => call.op === 'catalog').length, 0);
    assert.equal(f.calls.filter(call => call.op === 'finish').length, 0);
    assert.equal(f.calls.filter(call => call.op === 'offer').length, 0);
    assert.equal(f.requests.filter(request => request.sessionId === undefined).length, 0);
    const result = f.events.find(event => event.type === 'tool/result').data.message;
    assert.equal(result.isError, true, 'the real PTC pipeline must reject an unavailable binding');
  } else {
    assert.deepEqual(f.actions, [0]);
    await until(() => f.calls.some(call => call.op === 'offer'));
    const finishes = f.calls.filter(call => call.op === 'finish');
    assert.equal(finishes.length, 1);
    assert.equal(finishes[0].draft, true);
    assert.equal(finishes[0].observationComplete, true);
    assert.equal(finishes[0].completion, 'completed');
    assert.equal(f.requests.filter(request => request.sessionId === undefined).length, 1);
  }
});
