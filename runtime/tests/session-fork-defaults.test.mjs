// Real controller fork, SessionData and Agent model state; defaults are the controlled configuration boundary.
import test from 'node:test';
import assert from 'node:assert/strict';
import { fixture, events } from './fixtures/input-receipts-runtime.mjs';

for (const origin of [undefined, 'side']) for (const reasoningEffort of [undefined, 'max']) {
  test(`fork ${origin ?? 'ordinary'} without a recorded model uses default effort ${reasoningEffort ?? 'unset'}`, { timeout: 5000 }, async t => {
    const f = await fixture(t), live = await f.open();
    const source = live.agent;
    const configured = live.ctx.agentDefaultModel.currentSelection();
    // A no-request completed turn is a valid fork source but has no model choice to inherit.
    source.session.append('turn/start', { turn: 1 });
    source.session.append('turn/end', { turn: 1, reason: { kind: 'completed' } });
    const before = events(source);
    let reads = 0;
    const selected = { ...configured, ...(reasoningEffort === undefined ? {} : { reasoningEffort }) };
    live.ctx.agentDefaultModel.currentSelection = () => { reads++; return { ...selected }; };
    const result = await live.controller.fork({ sessionId: f.id, ...(origin === undefined ? {} : { origin }) });
    const child = live.ctx.agents.get(result.sessionId);
    assert.ok(child);
    assert.notEqual(child.id, source.id);
    assert.deepEqual(child.model.current(), selected);
    assert.equal(reads, 1, 'one configuration cut chooses provider, model and effort together');
    assert.deepEqual(events(source), before, 'fork does not rewrite the source history');
    if (origin === 'side') {
      assert.equal(child.session.header.origin, 'side');
      assert.equal(child.session.header.parentSession, f.id);
    }
    await live.ctx.sessions.flush(child.session);
    const persisted = await live.ctx.sessionPersistence.open(child.id, 'read');
    try {
      assert.equal(persisted.header.id, child.id);
      assert.ok((await persisted.read()).events.some(event => event.type === 'turn/end'));
    } finally { await persisted.close(); }
  });
}

for (const origin of [undefined, 'side']) test(`fork ${origin ?? 'ordinary'} preserves an explicit source selection`, { timeout: 5000 }, async t => {
  const f = await fixture(t), live = await f.open();
  const selection = { ...live.ctx.agentDefaultModel.currentSelection(), reasoningEffort: 'low' };
  live.agent.model.select(selection);
  await live.submit('recorded-source'); await live.agent.whenIdle();
  live.ctx.agentDefaultModel.currentSelection = () => ({ ...selection, reasoningEffort: 'max' });
  const before = events(live.agent);
  const result = await live.controller.fork({ sessionId: f.id, ...(origin === undefined ? {} : { origin }) });
  assert.deepEqual(live.ctx.agents.get(result.sessionId).model.current(), selection, 'logged model state has precedence over route fallback');
  assert.deepEqual(events(live.agent), before);
});
