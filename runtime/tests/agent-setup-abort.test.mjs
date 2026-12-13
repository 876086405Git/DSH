// Cancellation must observe an already-started setup without waiting for it or
// publishing its Agent. The native Factory and Node's unhandled-rejection checks
// stay active; a public session/flush subscriber supplies the delayed I/O fault.
import test from 'node:test';
import assert from 'node:assert/strict';
import { join, resolve } from 'node:path';
import { pathToFileURL } from 'node:url';
import { setImmediate as nextTurn } from 'node:timers/promises';

assert.ok(process.env.DSH_PREFIX, 'DSH_PREFIX must name a complete runtime prefix');
const prefix = resolve(process.env.DSH_PREFIX);
const load = name => import(pathToFileURL(join(prefix, 'node_modules/@deepseek-ai', name, 'lib/index.js')));
const { Context } = await load('cordis');
const { default: LlmRuntime, LlmAdapter } = await load('dsh-llm');
const plugins = await Promise.all([
  'dsh-session-store', 'dsh-session-data-persisted', 'dsh-session-projection',
  'dsh-system-prompt', 'dsh-tools', 'dsh-tool-registry-native', 'dsh-agent', 'dsh-agent-loop',
].map(load));

class LocalAdapter extends LlmAdapter {
  async resolveModel(provider, id) { return { provider, id, name: id }; }
  async *stream() { throw new Error('setup must not call the model'); }
}
async function fixture(t) {
  const ctx = new Context();
  t.after(() => ctx.fiber.dispose());
  await ctx.plugin(LlmRuntime);
  for (const plugin of plugins) await ctx.plugin(plugin.default ?? plugin, {});
  ctx.llm.registerAdapter(['setup-fixture'], new LocalAdapter());
  return { ctx, create: options => ctx.agents.create({
    sessionId: 'setup-cancel', agentOptions: { provider: 'setup-fixture', model: 'local' }, ...options,
  }) };
}

for (const synchronousAbort of [true, false]) {
  test(`late setup flush rejection stays observed after ${synchronousAbort ? 'synchronous' : 'pending'} cancellation`, { timeout: 10000 }, async t => {
    const { ctx, create } = await fixture(t);
    const abort = new AbortController(), reason = new Error('caller canceled setup');
    const entered = Promise.withResolvers(), release = Promise.withResolvers(), finished = Promise.withResolvers();
    t.after(() => release.resolve());
    ctx.on('session/flush', async () => {
      try {
        await release.promise;
        throw new Error('late setup flush failed');
      } finally { finished.resolve(); }
    });
    const creating = create({ signal: abort.signal, setup(scope, agent) {
      entered.resolve();
      if (synchronousAbort) abort.abort(reason);
      return scope.sessions.flush(agent.session);
    } });
    const rejected = assert.rejects(creating, error => error === reason);
    await entered.promise;
    if (!synchronousAbort) abort.abort(reason);
    await rejected;
    assert.equal(ctx.agents.get('setup-cancel'), undefined);
    assert.equal(ctx.sessions.get('setup-cancel'), undefined);
    release.resolve();
    await finished.promise;
    await nextTurn();
    assert.equal(ctx.agents.get('setup-cancel'), undefined);
  });
}

test('an uncanceled setup rejection keeps its original error', async t => {
  const { ctx, create } = await fixture(t), failure = new Error('setup refused');
  await assert.rejects(create({ async setup() { throw failure; } }), error => error === failure);
  assert.equal(ctx.agents.get('setup-cancel'), undefined);
  assert.equal(ctx.sessions.get('setup-cancel'), undefined);
});

test('a successful setup commits once before Agent publication', async t => {
  const { ctx, create } = await fixture(t);
  let committed = 0;
  const handle = await create({ async setup() {
    assert.equal(ctx.agents.get('setup-cancel'), undefined);
    return { commit() { assert.equal(ctx.agents.get('setup-cancel'), undefined); committed++; } };
  } });
  t.after(() => handle.dispose());
  assert.equal(committed, 1);
  assert.equal(ctx.agents.get('setup-cancel'), handle.agent);
});
