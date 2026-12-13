// Full published services own adapter preparation and request serialization.
// The caller supplies a numeric loopback HTTP peer; no source slices or Agent.
import { join, resolve } from 'node:path';
import { pathToFileURL } from 'node:url';

export async function createTaskModel(prefix, { baseURL, extensionFields } = {}) {
  const base = join(resolve(prefix), 'node_modules/@deepseek-ai');
  const load = name => import(pathToFileURL(join(base, name, 'lib/index.js')).href);
  const [cordis, data, projections, agents, engine, provider] = await Promise.all([
    load('cordis'), load('dsh-session-data-persisted'), load('dsh-session-projection'),
    load('dsh-agent'), load('dsh-llm'), load('dsh-llm-deepseek'),
  ]);
  const ctx = new cordis.Context();
  try {
    for (const module of [data, projections, agents, engine]) await ctx.plugin(module.default);
    const config = { provider: 'chosen-provider', model: 'chosen-model', reasoningEffort: 'off', maxTokens: 512 };
    const connection = provider.resolveAdapterOptions({
      baseURL, models: [{ id: config.model, inputModalities: ['text'], contextWindow: 8192 }],
      thinking: 'disabled', maxTokens: 1024, defaultContextWindow: 8192,
      streamIdleTimeoutMs: 5000, retryPolicy: { mode: 'normal', maxRetries: 0 },
    });
    const adapter = new provider.DeepSeekAdapter({
      options: () => connection,
      resolveAuth: async () => ({ headers: { authorization: 'synthetic-test-only' } }),
      prepareExtensions: async () => ({ fields: extensionFields ?? {}, accept: async () => {} }),
      resolveUserId: () => 'synthetic-user',
    });
    const llm = ctx.get('llm');
    llm.registerAdapter([config.provider], adapter);
    return { ctx, llm, adapter, connection, config, dispose: () => ctx.fiber.dispose() };
  } catch (error) {
    await ctx.fiber.dispose();
    throw error;
  }
}
