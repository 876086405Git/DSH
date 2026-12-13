import { createRequire } from 'node:module';
import { resolve } from 'node:path';
import { pathToFileURL } from 'node:url';
export async function load(prefix) {
  const require = createRequire(resolve(prefix, 'package.json'));
  const get = name => import(pathToFileURL(require.resolve('@deepseek-ai/' + name)));
  return { ...(await get('cordis')), ...(await get('dsh-session-store')),
    ...(await get('dsh-session-data-persisted')), ...(await get('dsh-session-projection')),
    ...(await get('dsh-session-query')) };
}
export async function createCorpus(api, count) {
  const ctx = new api.Context();
  await ctx.plugin(api.PersistedSessionDataService).await();
  await ctx.plugin(api.SessionProjectionRegistry).await();
  new api.SessionStore(ctx);
  const ids = [];
  for (let i = 0; i < count; i++) {
    const id = 'fixture-session-' + String(i).padStart(6, '0');
    ids.push(id);
    const data = await ctx.sessionData.create(id, { cwd: i % 5 === 0 ? '/other-workspace' : '/workspace', createdAt: 1000 + i });
    const session = ctx.sessions.prepare(data, { mode: 'create' });
    ctx.sessions.enter(session);
    ctx.sessions.announce(session);
  }
  await ctx.plugin(api.SessionQueryEngine).await();
  const query = ctx.sessionQuery;
  return { ctx, query, ids };
}
export function filtersFor(ids, count) {
  const values = Array.from({ length: count }, (_, i) => ids.length
    ? ids[Math.floor(i * ids.length / count)] : 'fixture-session-' + String(i).padStart(6, '0'));
  return [{ kind: 'id', values }, { kind: 'cwd', values: ['/workspace'] }];
}
export function countIncludes(action) {
  const original = Array.prototype.includes;
  let calls = 0;
  Array.prototype.includes = function (...args) {
    if (this.length > 1 && typeof this[0] === 'string' && this[0].startsWith('fixture-session-')) calls++;
    return Reflect.apply(original, this, args);
  };
  return Promise.resolve().then(action).then(value => ({ value, calls })).finally(() => { Array.prototype.includes = original; });
}
