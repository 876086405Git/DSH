// Real public AgentLoop and SessionData; the model adapter stops before provider IO.
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { join, resolve } from 'node:path';
import { pathToFileURL } from 'node:url';
import { installMemorySessions } from './session-fixture.mjs';

const prefix = resolve(process.env.DSH_LIFECYCLE_TEST_PREFIX);
const modulePath = process.env.DSH_BACKGROUND_AGENT_BEFORE
  ?? join(prefix, 'node_modules/@deepseek-ai/dsh-agent-loop/lib/index.js');
const source = readFileSync(modulePath, 'utf8');
const load = name => import(pathToFileURL(join(prefix, 'node_modules/@deepseek-ai', name, 'lib/index.js')));
const { AgentLoop } = await import(pathToFileURL(modulePath));
const [{ Context }, { AgentRegistry }, { SessionProjectionRegistry }, { SystemPrompt },
  { ToolRuntime }, nativeRegistry, { LlmAdapter, LlmRuntime }] = await Promise.all([
  'cordis', 'dsh-agent', 'dsh-session-projection', 'dsh-system-prompt',
  'dsh-tools', 'dsh-tool-registry-native', 'dsh-llm',
].map(load));

const message = (id, attachment = false) => ({
  id, role: 'user', source: { kind: 'user', rpcId: `rpc-${id}` },
  content: [{ type: 'text', text: `synthetic input ${id}` },
    ...(attachment ? [{ type: 'image', mimeType: 'image/png', data: 'c3ludGhldGlj' },
      { type: 'file', path: '/synthetic/attachment.txt', name: 'attachment.txt' }] : [])],
});

async function fixture() {
  const ctx = new Context(), log = [], counters = { assembly: 0, preparation: 0, wake: 0 };
  class CountedPrompt extends SystemPrompt {
    assemble(context) { counters.assembly++; return super.assemble(context); }
  }
  class FixtureAdapter extends LlmAdapter {
    prepareCall(...args) { counters.preparation++; return super.prepareCall(...args); }
    stream() { throw Error('synthetic provider must not run'); }
  }
  try {
    await installMemorySessions(ctx, load);
    for (const plugin of [SessionProjectionRegistry, AgentRegistry, CountedPrompt,
      ToolRuntime, nativeRegistry, LlmRuntime, AgentLoop]) await ctx.plugin(plugin, {});
    ctx.llm.registerAdapter(['synthetic'], new FixtureAdapter());
    ctx.on('session/event', (_session, event) => log.push(event));
    const { agent } = await ctx.agents.create({ sessionId: 'synthetic-session',
      agentOptions: { provider: 'synthetic', model: 'test' } });
    assert.equal(ctx.agents.get(agent.id), agent);
    // Keep the observed real step/admission path, then stop before any provider request.
    agent.buildRequest = () => { throw Error('synthetic post-admission failure'); };
    const wake = agent.wakeDriver;
    agent.wakeDriver = function (...args) { counters.wake++; return wake.apply(this, args); };
    return { ctx, agent, session: agent.session, log, counters };
  } catch (error) { await ctx.fiber.dispose(); throw error; }
}

export { fixture, message, modulePath, source };
