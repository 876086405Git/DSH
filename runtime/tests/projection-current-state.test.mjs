import test from 'node:test';
import assert from 'node:assert/strict';
import { resolve } from 'node:path';
import { pathToFileURL } from 'node:url';

test('current state reads retain identity without rescanning an unchanged SessionData log', async t => {
  const prefix = process.env.DSH_TEST_PREFIX ?? process.env.DSH_PREFIX;
  assert.ok(prefix, 'Set DSH_TEST_PREFIX or DSH_PREFIX to a prepared runtime');
  const load = name => import(pathToFileURL(resolve(prefix, 'node_modules/@deepseek-ai', name, 'lib/index.js')));
  const [{ Context }, { Session }, { PersistedSessionDataService }, { SessionProjectionRegistry }, { modelSelectionProjectionDefinition }] =
    await Promise.all(['cordis', 'dsh-session-store', 'dsh-session-data-persisted', 'dsh-session-projection', 'dsh-agent'].map(load));
  const ctx = new Context();
  t.after(() => ctx.fiber.dispose());
  await ctx.plugin(PersistedSessionDataService).await();
  await ctx.plugin(SessionProjectionRegistry).await();
  const handle = await ctx.sessionProjections.register(modelSelectionProjectionDefinition);
  const session = Session.fromData(await ctx.sessionData.create('test-current-state'), { mode: 'create' });
  const view = session.readonlyView();
  const snapshots = t.mock.method(view, 'snapshotEvents');
  const events = t.mock.method(view, 'eventAt');
  const read = handle.readerFor(session);
  const first = read();
  assert.equal(first.pending, null);
  assert.equal(read(), first);
  assert.equal(handle.stateOf(session), first);
  assert.equal(snapshots.mock.callCount(), 1);
  assert.equal(events.mock.callCount(), 0);

  session.append('model/selection', { provider: 'p', model: 'a' });
  const next = read();
  assert.equal(next.pending.model, 'a');
  assert.equal(read(), next);
  await handle.dispose();
  session.append('model/selection', { provider: 'p', model: 'b' });
  const last = read();
  assert.equal(last.pending.model, 'b');
  assert.equal(handle.stateOf(session), last);
  assert.equal(snapshots.mock.callCount(), 1);
  assert.equal(events.mock.callCount(), 2);
});
