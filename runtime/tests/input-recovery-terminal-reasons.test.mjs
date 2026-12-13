// Released Session logs accept plugin-defined turn reasons. Only an explicit
// consumed result may retire an input which has not reached user/message.
import assert from 'node:assert/strict';
import test from 'node:test';
import { readFile, mkdir, writeFile } from 'node:fs/promises';
import { join, dirname } from 'node:path';
import { fixture, load, message, events, admitted, ids } from './fixtures/input-recovery-runtime.mjs';

async function terminalSeed(f, label, reason) {
  const owner = await f.create({ sessionId: `${f.id}-${label}-source` });
  const { agent } = owner;
  const input = message(`${label}-unadmitted`);
  agent.inbox.append('next-turn', input);
  agent.session.append('turn/start', { turn: 1 });
  assert.deepEqual(agent.inbox.claim('next-turn', 1), [input]);
  agent.session.append('turn/end', { turn: 1, reason });
  const seed = events(agent);
  await f.retire(owner);
  const id = `${f.id}-${label}-cold`;
  await f.seed(id, seed);
  const stored = await f.storedEvents(id);
  assert.deepEqual(stored, seed, 'The actual JSONL decoder accepts the exact persisted event sequence');
  assert.deepEqual(stored.findLast(event => event.type === 'turn/end').data.reason, reason);
  assert.equal(stored.some(event => event.type === 'user/message'), false);
  return { id, input };
}

test('an extensible non-success turn reason retains unadmitted input through real JSONL recovery', async t => {
  const f = await fixture(t);
  const { id, input } = await terminalSeed(f, 'plugin-restart', { kind: 'plugin/service-restarted' });
  const { agent } = await f.resume(id);
  assert.deepEqual(agent.inbox.nextTurn, [input]);
  assert.deepEqual(admitted(agent), []);
  assert.equal(agent.status, 'idle');
  assert.equal(f.adapter.requests.length, 0, 'Cold recovery cannot wake the model');
  assert.deepEqual(await f.storedEvents(id), events(agent), 'Recovery is durable before publication');
  assert.equal(events(agent).filter(event => event.type === 'agent/inbox/spliced'
    && event.data.inserted.some(value => value.id === input.id)).length, 2);
  const fresh = message('explicit-cue-after-restart');
  agent.followup(fresh);
  await agent.whenIdle();
  assert.deepEqual(ids(admitted(agent)), [input.id, fresh.id]);
  assert.equal(f.adapter.requests.length, 2);
  assert.deepEqual(agent.inbox.nextTurn, []);
});

test('known non-success turn reasons recover unadmitted claims without an implicit wake', async t => {
  const f = await fixture(t);
  for (const reason of [
    { kind: 'interrupted' },
    { kind: 'error', error: { code: 'UNKNOWN', message: 'Synthetic failed turn' } },
    { kind: 'aborted', reason: { kind: 'user' } },
  ]) {
    const { id, input } = await terminalSeed(f, reason.kind, reason);
    const { agent } = await f.resume(id);
    assert.deepEqual(agent.inbox.nextTurn, [input], reason.kind);
    assert.deepEqual(admitted(agent), []);
    assert.equal(agent.status, 'idle');
  }
  assert.equal(f.adapter.requests.length, 0);
});

test('explicitly consumed turn reasons never resurrect claims on JSONL recovery', async t => {
  const f = await fixture(t);
  for (const kind of ['completed', 'blocked', 'max-tokens', 'forked']) {
    const { id } = await terminalSeed(f, kind, { kind });
    const { agent } = await f.resume(id);
    assert.deepEqual(agent.inbox.nextTurn, [], kind);
    assert.deepEqual(admitted(agent), []);
    assert.equal(agent.status, 'idle');
  }
  assert.equal(f.adapter.requests.length, 0);
});

test('an actual inbox v4 checkpoint is ignored on readonly cold open before writable recovery', async t => {
  const captured = JSON.parse(await readFile(new URL('./fixtures/input-recovery-inbox-v4.json', import.meta.url), 'utf8'));
  const f = await fixture(t);
  for (const file of captured.files) {
    const path = join(f.root, file.path);
    await mkdir(dirname(path), { recursive: true });
    await writeFile(path, file.text);
  }
  for (const [name, config] of [
    ['dsh-storage'], ['dsh-storage-json', { root: join(f.root, 'storage') }],
    ['dsh-storage-domain', { backend: 'json' }],
    ['dsh-session-projection-cache', { writeEveryEvents: 1000, writeIntervalMs: 60000 }],
  ]) {
    const module = await load(name);
    await f.ctx.plugin(module.default ?? module, config).await();
  }
  const record = f.ctx.storageDomain.get('session_projcache').table('sessions').get(captured.sessionId);
  assert.equal(record.rows.inbox.ver, 4);
  assert.deepEqual(record.rows.inbox.val.claim, { pending: [], interrupted: [] });
  const cached = f.ctx.sessionData.getStatesFromCache(captured.header, ['inbox']);
  const cold = await f.ctx.sessionData.open(captured.sessionId, { mode: 'read' });
  const snapshot = f.ctx.sessionData.getStates(cold, ['inbox']);
  t.diagnostic(JSON.stringify({ cachedVersion: cached?.meta.inbox?.stateVersion,
    coldVersion: snapshot.meta.inbox.stateVersion,
    coldInterrupted: ids(snapshot.states.inbox.claim.interrupted) }));
  assert.deepEqual(await cold.readEvents(), captured.events, 'The original current-format log requires no envelope conversion');
  for (const file of captured.files) {
    assert.equal(await readFile(join(f.root, file.path), 'utf8'), file.text, `Readonly open preserves ${file.path}`);
  }
  assert.equal(cached?.states.inbox, undefined, 'The version-4 row cannot be served as the current definition');
  assert.equal(snapshot.meta.inbox.stateVersion, 5);
  assert.deepEqual(snapshot.states.inbox.claim, { pending: [], interrupted: [captured.input] });
  assert.deepEqual(snapshot.states.inbox.queues, { 'next-turn': [], 'next-step': [] });
  assert.equal(f.adapter.requests.length, 0);
  const { agent } = await f.resume(captured.sessionId);
  assert.deepEqual(agent.inbox.nextTurn, [captured.input]);
  assert.equal(f.adapter.requests.length, 0);
  assert.deepEqual(await f.storedEvents(captured.sessionId), events(agent));
});
