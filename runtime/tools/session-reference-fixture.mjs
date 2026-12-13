import { createRequire } from 'node:module';
import { resolve } from 'node:path';
import { pathToFileURL } from 'node:url';

export async function load(prefix) {
  const require = createRequire(resolve(prefix, 'package.json'));
  const get = name => import(pathToFileURL(require.resolve('@deepseek-ai/' + name)));
  return {
    ...(await get('cordis')), ...(await get('dsh-session')),
    ...(await get('dsh-session-store')), ...(await get('dsh-session-data-persisted')),
    ...(await get('dsh-session-projection')),
    ...(await get('dsh-session-query')), ...(await get('dsh-session-reference')),
    ...(await get('dsh-llm')), ...(await get('dsh-compaction')), ...(await get('dsh-spill-local')),
  };
}

export async function fixture(api, texts, maxReferenceBytes = 4096) {
  const ctx = new api.Context();
  try {
    await ctx.plugin(api.SessionStore);
    await ctx.plugin(api.PersistedSessionDataService);
    await ctx.plugin(api.SessionProjectionRegistry);
    await ctx.plugin(api.SessionQueryEngine);
    await ctx.plugin(api.SessionReferenceResolver, maxReferenceBytes === null ? {} : { maxReferenceBytes });
    async function createSession(id, createdAt) {
      const data = await ctx.sessionData.create(id, { cwd: '/reference-fixture', createdAt });
      ctx.effect(() => () => data.close(), 'referenceFixture.data()');
      const session = ctx.sessions.prepare(data, { mode: 'create' });
      await data.flush();
      ctx.effect(() => ctx.sessions.enter(session), 'referenceFixture.session()');
      ctx.sessions.announce(session);
      return session;
    }
    const target = await createSession('reference-target', 1);
    const source = await createSession('reference-source', 2);
    for (const value of texts) {
      const text = typeof value === 'string' ? value : value.text;
      const sourceKind = typeof value === 'string' || !value.checkpoint ? { kind: 'user' } : api.compactCheckpointSource('fixture-compaction');
      source.append('user/message', api.createUserMessage({ source: sourceKind, content: [{ type: 'text', text }] }), { surfaceOp: 'append' });
    }
    const query = ctx.sessionQuery;
    const resolver = ctx.sessionReferenceResolver;
    // The receiving Agent is a fixed boundary. SessionData, the live Store,
    // readSurface and reference preparation use the upstream implementations.
    const agent = { id: target.id, session: target, options: {} };
    const route = { provider: 'reference-fixture', model: 'reference-fixture' };
    const prepare = () => resolver.prepare(agent, [{ type: 'text', text: 'read this reference' }], [{ sessionId: source.id, label: 'source' }], route);
    return { ctx, source, target, query, resolver, agent, prepare };
  } catch (error) {
    await ctx.fiber.dispose();
    throw error;
  }
}

export function preparedData(result) {
  const prompt = result.additionalContext.content[0].text;
  const start = prompt.indexOf('<referenced-sessions>\n') + '<referenced-sessions>\n'.length;
  const end = prompt.indexOf('\n</referenced-sessions>', start);
  return JSON.parse(prompt.slice(start, end));
}

export async function encodedDuring(text, action) {
  const original = TextEncoder.prototype.encode;
  let calls = 0;
  let bytes = 0;
  TextEncoder.prototype.encode = function (...args) {
    const value = Reflect.apply(original, this, args);
    if (args[0] === text) { calls++; bytes += value.byteLength; }
    return value;
  };
  try { return { result: await action(), calls, bytes }; }
  finally { TextEncoder.prototype.encode = original; }
}
