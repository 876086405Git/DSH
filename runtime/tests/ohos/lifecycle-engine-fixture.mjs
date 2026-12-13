import assert from 'node:assert/strict';
import * as fs from 'node:fs/promises';
import { randomUUID } from 'node:crypto';
import { dirname, join, resolve } from 'node:path';
import { createRequire } from 'node:module';
import { pathToFileURL } from 'node:url';
import { openBoundaryJournal } from '../../ohos/lifecycle/journal.mjs';
import { lifecycleSymbol } from '../../ohos/lifecycle/coordinator.mjs';
const { BoundaryCoordinator } = await import(process.env.DSH_BACKGROUND_COORDINATOR_BEFORE ?? new URL('../../ohos/lifecycle/coordinator.mjs', import.meta.url));

const prefix = resolve(process.env.DSH_LIFECYCLE_TEST_PREFIX);
const require = createRequire(join(prefix, 'package.json'));
export const load = name => import(pathToFileURL(require.resolve('@deepseek-ai/' + name)));
const [{ Context }, { SystemPrompt }, { ToolRuntime, defineTool, ToolBatchExecutionError }, { SessionStore }, { interruptedTurnClosers },
  { PersistedSessionDataService }, { AgentRegistry }, jsonl] = await Promise.all([
  'cordis', 'dsh-system-prompt', 'dsh-tools', 'dsh-session-store', 'dsh-session',
  'dsh-session-data-persisted', 'dsh-agent', 'dsh-session-persistence-jsonl',
].map(load));
const { createAssistantMessage, LlmRuntime } = await load('dsh-llm');
const checkpointPolicy = await load('dsh-session-checkpoint-policy');
const { SessionProjectionRegistry } = await load('dsh-session-projection');

/** Load the real registry; observer copies change only the append probe and test exports. */
export async function loadActualScheduler({ sourcePath, beforeResultAppend = '' } = {}) {
  if (sourcePath === undefined && !beforeResultAppend) {
    return { ...await load('dsh-tool-registry-native'), ToolRuntime, ToolBatchExecutionError };
  }
  const pipelinePath = require.resolve('@deepseek-ai/dsh-tools/pipeline');
  const entryPath = sourcePath ?? pipelinePath;
  let source = await fs.readFile(entryPath, 'utf8');
  let implementationName;
  if (!source.includes('async function executeToolBatch(')) {
    // The 0.3 public entry re-exports the actual implementation from one shared chunk.
    const imports = [...source.matchAll(/^import .* from "(\.\/[^"\n]+)";$/gm)];
    assert.equal(imports.length, 1, 'expected one implementation import in the public pipeline');
    implementationName = imports[0][1];
    source = await fs.readFile(resolve(dirname(entryPath), implementationName), 'utf8');
  }
  assert(source.includes('async function executeToolBatch('), 'sourcePath must resolve the actual public scheduler');
  assert(source.includes('var NativeToolRegistry = class'), 'scheduler must contain its actual native registry');
  assert(implementationName, 'supply the current public pipeline entry so its ToolsService uses the same implementation');
  if (beforeResultAppend) {
    const marker = source.includes('callSeqs[committed], durableSessionData);')
      ? '\t\t\tsettlement.commit(call.block, result, callSeqs[committed], durableSessionData);'
      : '\t\t\tsettlement.commit(call.block, result, callSeqs[committed]);';
    assert.equal(source.split(marker).length, 2);
    source = source.replace(marker, beforeResultAppend + '\n' + marker);
  }
  // ToolsService owns dispatch in 0.3; selecting a copied registry alone would
  // leave the original scheduler active and make the before-append probe inert.
  const toolsSource = await fs.readFile(join(dirname(entryPath), 'index.js'), 'utf8');
  const importSpecifier = JSON.stringify(implementationName);
  assert.equal(toolsSource.split(importSpecifier).length, 2, 'ToolsService must import the same shared scheduler once');
  const suffix = randomUUID();
  const exportedPipeline = join(dirname(pipelinePath), `.lifecycle-fixture-${suffix}.mjs`);
  const exportedTools = join(dirname(pipelinePath), `.lifecycle-fixture-${suffix}-tools.mjs`);
  await fs.writeFile(exportedPipeline, source + '\nexport { NativeToolRegistry as lifecycleRegistry, ToolBatchExecutionError as lifecycleBatchError };\n', { flag: 'wx' });
  try {
    await fs.writeFile(exportedTools, toolsSource.replace(importSpecifier,
      JSON.stringify(pathToFileURL(exportedPipeline).href)), { flag: 'wx' });
    try {
      const observed = await import(pathToFileURL(exportedPipeline));
      return { ...await import(pathToFileURL(exportedTools)), NativeToolRegistry: observed.lifecycleRegistry,
        ToolBatchExecutionError: observed.lifecycleBatchError };
    } finally { await fs.unlink(exportedTools); }
  } finally { await fs.unlink(exportedPipeline); }
}

// Unit/engine fixture injects a trusted foreground snapshot explicitly. The
// product DSO integration separately exercises the unmodified native default.
export async function engineFixture({ root, bootId = randomUUID(), journalOptions, onStage, existing = false,
  sourcePath, beforeResultAppend, useLifecycle = true, flushSession, revalidateTransport, readHost = () => ({ version: 1, engineGeneration: 1, ownerGeneration: 1, revision: 1,
    grantGeneration: 0, nowMs: 1000, deadlineMs: 0, drainAtMs: 0, phase: 0, available: 1, foreground: 1, clockFailed: 0 }) } = {}) {
  assert(root);
  await fs.mkdir(join(root, 'workspace'), { recursive: true });
  const { ToolRuntime: SchedulerToolRuntime, NativeToolRegistry, ToolBatchExecutionError: SchedulerBatchError } =
    await loadActualScheduler({ sourcePath, beforeResultAppend });
  const ctx = new Context();
  await ctx.plugin(SystemPrompt, {});
  await ctx.plugin(SchedulerToolRuntime, {});
  await ctx.plugin(PersistedSessionDataService);
  await ctx.plugin(SessionStore);
  await ctx.plugin(SessionProjectionRegistry);
  await ctx.plugin(AgentRegistry);
  await ctx.plugin(jsonl, { root: join(root, 'sessions'), compression: 'none' });
  await ctx.plugin(LlmRuntime);
  await ctx.plugin(checkpointPolicy);
  const removeSchedulerConfig = ctx.provide('agentLoop', { config: { maxParallelToolCalls: { get: () => 2 } } });
  ctx.tools.setRoot(new NativeToolRegistry());
  const readEvents = async (id, offset = 0, length) => {
    const handle = await ctx.sessionPersistence.open(id, 'read');
    try { return (await handle.read(offset, length)).events; }
    finally { await handle.close(); }
  };
  const owners = new Map(), attachments = [], dataOwners = [], handles = [];
  const journal = await openBoundaryJournal({ directory: join(root, 'boundary'),
    lockExclusive: process._linkedBinding('dsh_ohos_publication').lockExclusive, ...journalOptions });
  const coordinator = new BoundaryCoordinator({ journal, bootId,
    flushSession: flushSession ?? (session => ctx.sessions.flush(session)), readEvents,
    resolveAgent: id => owners.get(id), onStage, revalidateTransport, readHost });
  if (useLifecycle) {
    assert.equal(globalThis[lifecycleSymbol], undefined);
    globalThis[lifecycleSymbol] = coordinator;
  }
  const create = async (id = 'session-A') => {
    const data = await ctx.sessionData.create(id, { cwd: join(root, 'workspace') });
    dataOwners.push(data);
    const session = ctx.sessions.prepare(data, { mode: 'create' });
    await data.flush();
    attachments.push(ctx.sessions.enter(session)); ctx.sessions.announce(session);
    session.append('turn/start', { turn: 1 });
    session.append('step/start', { turn: 1, step: 1 });
    const signal = new AbortController();
    let active = Promise.resolve();
    const agent = { id, ctx, session, status: 'idle', inject() {},
      cancel(reason) { signal.abort(reason); }, whenIdle: () => active.catch(() => {}) };
    const run = (calls, { turn = 1, step = 1 } = {}) => {
      agent.status = 'running';
      const blocks = calls.map((call, index) => ({ type: 'tool-call', id: call.id ?? `call-${index}`, name: call.name ?? 'effect',
        arguments: JSON.stringify(call.arguments ?? {}) }));
      session.append('assistant/message', { turn, step, stream: [], message: createAssistantMessage({ content: blocks,
        source: { provider: 'lifecycle-fixture', model: 'actual-scheduler-fixture' } }) }, { surfaceOp: 'append' });
      active = Promise.resolve(ctx.agents.withInitiator(agent, () => ctx.tools.execute({
        calls: blocks, signal: signal.signal, agent, log: { turn, step }, maxParallelToolCalls: 2,
      })))
        // AgentLoop exposes the underlying failure after accepting partial context.
        // These fixture tools produce no additional context; keep original error assertions.
        .catch(error => { if (error instanceof SchedulerBatchError) throw error.cause; throw error; })
        .finally(() => { agent.status = 'idle'; });
      return active;
    };
    owners.set(id, agent);
    return { agent, session, data, signal, run };
  };
  const register = (name, execute, options = {}) => ctx.tools.register(defineTool({
    name, description: 'Real lifecycle fixture tool', parameters: { label: { type: 'string' } },
    output: {
      schema: { type: 'array', items: { type: 'object', additionalProperties: false,
        properties: { type: { type: 'string', const: 'text', required: true }, text: { type: 'string', required: true } } } },
      render: (_args, value) => value,
    },
    execute, ...options,
  }));
  const recover = async (id = 'session-A', { originalOnly = false, onFlushed, publicFactory = false } = {}) => {
    if (publicFactory) {
      const persisted = await readEvents(id);
      const originalClosers = interruptedTurnClosers(persisted);
      await removeSchedulerConfig();
      const { AgentLoop } = await load('dsh-agent-loop');
      await ctx.plugin(AgentLoop, { maxParallelToolCalls: 2 });
      const restored = await ctx.agents.resume({ resumeSessionId: id });
      owners.set(id, restored.agent);
      await restored.agent.whenIdle();
      const events = await readEvents(id);
      return { header: restored.agent.session.header, events, originalClosers,
        closers: events.slice(persisted.length), status: coordinator.status(id), publicAgentFactoryResume: true };
    }
    const handle = await ctx.sessionPersistence.open(id, 'write'); handles.push(handle);
    const persisted = (await handle.read(0)).events;
    const originalClosers = interruptedTurnClosers(persisted);
    const closers = originalOnly ? originalClosers : await coordinator.reconcileCold(id, persisted, originalClosers);
    if (closers.length) await handle.append(closers);
    await handle.flush();
    const events = (await handle.read(0)).events;
    await onFlushed?.(events);
    const status = originalOnly ? null : await coordinator.recoveredCommitted(id, events);
    return { header: handle.header, events, originalClosers, closers, status };
  };
  return { root, ctx, journal, coordinator, create, register, readEvents, recover,
    async close() {
      await coordinator.close();
      if (globalThis[lifecycleSymbol] === coordinator) delete globalThis[lifecycleSymbol];
      for (const data of dataOwners) await data.close();
      for (const detach of attachments) detach();
      for (const handle of handles) await handle.close();
      await ctx.fiber.dispose();
    } };
}
