// Actual SessionData and SessionStore in memory; no alternate surface or history fold.
import assert from 'node:assert/strict';
import { resolve, join } from 'node:path';
import { pathToFileURL } from 'node:url';
assert.ok(process.env.DSH_PREFIX, 'DSH_PREFIX must name an isolated 0.3 runtime');
const prefix = resolve(process.env.DSH_PREFIX);
const load = name => import(pathToFileURL(join(prefix, 'node_modules/@deepseek-ai', name, 'lib/index.js')));
const { Context } = await load('cordis');
const { default: Data } = await load('dsh-session-data-persisted');
const { Session, default: Store, foldSurface } = await load('dsh-session-store');
const { createDeveloperMessage } = await load('dsh-llm');
export { foldSurface, createDeveloperMessage };
let serial = 0;
export async function createSession(t) {
  const ctx = new Context();
  const dataHandles = [];
  t.after(async () => {
    try { for (const data of dataHandles) await data.close(); }
    finally { await ctx.fiber.dispose(); }
  });
  await ctx.plugin(Data).await();
  await ctx.plugin(Store).await();
  async function from(header, seed, mode) {
    const data = typeof header === 'string'
      ? await ctx.sessionData.create(header)
      : await ctx.sessionData.create(header, { seed });
    dataHandles.push(data);
    return Session.fromData(data, { mode });
  }
  const s = await from('session-header-' + ++serial, undefined, 'create');
  return { s, restore: (events, header) => from(header, events, 'restore') };
}
