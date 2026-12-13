// First acceptance survives claim/removal/reopen; inherited input never owns a child's RPC id.
// The API controller is published 0.3 code; input retention is the separately validated S02n Loop.
import test from 'node:test';
import assert from 'node:assert/strict';
import { fixture, events, inserted, userRequests } from './fixtures/input-receipts-runtime.mjs';
const accepted = { accepted: true };

test('preparation failure and a same-ID retry keep one input until an explicit new wake', { timeout: 5000 }, async t => {
  const f = await fixture(t), live = await f.open();
  const removeFault = live.ctx.on('agent/request', () => { throw Error('fixture request preparation failed'); });
  assert.deepEqual(await live.submit('original'), accepted);
  await live.agent.whenIdle();
  assert.equal(userRequests(live.agent).length, 0);
  assert.equal(live.adapter.requests.length, 0);
  assert.equal(live.agent.inbox.nextTurn.length, 1);
  const originalId = live.agent.inbox.nextTurn[0].id;
  const seq = live.agent.session.seq;
  assert.deepEqual(await live.submit('original'), accepted);
  assert.equal(live.agent.session.seq, seq, 'duplicate ACK appends no new input and does not wake');
  assert.equal(new Set(inserted(live.agent, 'original').map(message => message.id)).size, 1);
  removeFault();
  assert.deepEqual(await live.submit('fresh-wake'), accepted);
  await live.agent.whenIdle();
  assert.deepEqual(userRequests(live.agent).map(message => message.requestId), ['original', 'fresh-wake']);
  assert.equal(userRequests(live.agent)[0].id, originalId);
  assert.equal(live.adapter.requests.length, 2);
});

test('same-ID retry during the claimed window has a durable receipt before user/message', { timeout: 5000 }, async t => {
  const entered = Promise.withResolvers(), release = Promise.withResolvers();
  t.after(() => release.resolve());
  const f = await fixture(t), live = await f.open();
  live.ctx.on('agent/request', async (_request, next) => {
    entered.resolve(); await release.promise; return next();
  });
  assert.deepEqual(await live.submit('claimed'), accepted);
  await entered.promise;
  assert.deepEqual(live.agent.inbox.nextTurn, []);
  assert.deepEqual(live.agent.inbox.nextStep, []);
  assert.deepEqual(userRequests(live.agent), []);
  const seq = live.agent.session.seq;
  assert.deepEqual(await live.submit('claimed'), accepted);
  assert.equal(live.agent.session.seq, seq);
  assert.equal(inserted(live.agent, 'claimed').length, 1);
  release.resolve();
  await live.agent.whenIdle();
  assert.deepEqual(userRequests(live.agent).map(message => message.requestId), ['claimed']);
  assert.equal(live.adapter.requests.length, 1);
});

test('intentional rejection retains acceptance and a same-ID retry cannot resurrect its input', { timeout: 5000 }, async t => {
  const f = await fixture(t), live = await f.open();
  const removeReject = live.ctx.on('agent/pre-step', () => ({ kind: 'reject' }));
  assert.deepEqual(await live.submit('rejected'), accepted);
  await live.agent.whenIdle();
  assert.deepEqual(userRequests(live.agent), []);
  assert.deepEqual(live.agent.inbox.nextTurn, []);
  assert.equal(events(live.agent).findLast(e => e.type === 'turn/end').data.reason.kind, 'blocked');
  const seq = live.agent.session.seq;
  removeReject();
  assert.deepEqual(await live.submit('rejected'), accepted);
  assert.equal(live.agent.session.seq, seq);
  assert.deepEqual(await live.submit('after-reject'), accepted);
  await live.agent.whenIdle();
  assert.deepEqual(userRequests(live.agent).map(message => message.requestId), ['after-reject']);
});

test('cold JSONL resume recovers the first-insertion receipt and the unadmitted original identity', { timeout: 5000 }, async t => {
  const f = await fixture(t), first = await f.open();
  first.ctx.on('agent/request', () => { throw Error('fixture before-model failure'); });
  assert.deepEqual(await first.submit('cold-original'), accepted);
  await first.agent.whenIdle();
  const originalId = first.agent.inbox.nextTurn[0].id;
  const coldId = f.id + '-crash';
  // Preserve actual execution events before graceful disposal intentionally clears a live queue.
  await first.seedCrash(coldId, first.agent);
  await first.close();
  const second = await f.open({ create: false });
  assert.equal(second.ctx.agents.get(coldId), undefined);
  assert.deepEqual(await second.submit('cold-original', { sessionId: coldId }), accepted);
  const agent = second.ctx.agents.get(coldId);
  assert.ok(agent, 'real API resolver cold-resumed the Agent from JSONL');
  assert.deepEqual(agent.inbox.nextTurn.map(message => message.id), [originalId]);
  assert.equal(new Set(inserted(agent, 'cold-original').map(message => message.id)).size, 1);
  assert.deepEqual(userRequests(agent), []);
  assert.equal(second.adapter.requests.length, 0);
  assert.deepEqual(await second.submit('cold-fresh', { sessionId: coldId }), accepted);
  await agent.whenIdle();
  assert.deepEqual(userRequests(agent).map(message => message.requestId), ['cold-original', 'cold-fresh']);
  assert.equal(userRequests(agent)[0].id, originalId);
});

test('completed user/message receipt remains idempotent in a fresh controller after JSONL reopen', { timeout: 5000 }, async t => {
  const f = await fixture(t), first = await f.open();
  await first.submit('completed'); await first.agent.whenIdle();
  const originalId = userRequests(first.agent)[0].id;
  await first.ctx.sessions.flush(first.agent.session); await first.close();
  const second = await f.open({ create: false });
  assert.deepEqual(await second.submit('completed'), accepted);
  const agent = second.ctx.agents.get(f.id);
  assert.deepEqual(userRequests(agent).map(message => message.id), [originalId]);
  assert.equal(second.adapter.requests.length, 0);
  assert.deepEqual(agent.inbox.nextTurn, []);
});

test('forked completed history does not occupy the child request ID namespace', { timeout: 5000 }, async t => {
  const f = await fixture(t), live = await f.open();
  await live.submit('parent-rpc'); await live.agent.whenIdle();
  const parentMessage = userRequests(live.agent)[0];
  const result = await live.controller.fork({ sessionId: f.id });
  const child = live.ctx.agents.get(result.sessionId);
  assert.ok(child.session.inheritedEventCount > parentMessage.seq);
  assert.deepEqual(await live.submit('parent-rpc', { sessionId: child.id }), accepted);
  await child.whenIdle();
  const own = userRequests(child).filter(message => message.seq >= child.session.inheritedEventCount);
  assert.equal(own.length, 1);
  assert.equal(own[0].requestId, 'parent-rpc');
  assert.notEqual(own[0].id, parentMessage.id);
  const seq = child.session.seq;
  assert.deepEqual(await live.submit('parent-rpc', { sessionId: child.id }), accepted);
  assert.equal(child.session.seq, seq, 'only the new child-local receipt owns this RPC id');
});

test('an inherited queued message later admitted in the child still cannot occupy its RPC id', { timeout: 5000 }, async t => {
  const entered = Promise.withResolvers(), release = Promise.withResolvers();
  t.after(() => release.resolve());
  const f = await fixture(t), live = await f.open();
  const stop = live.ctx.on('agent/request', async ({ agent }, next) => {
    if (agent.id === f.id) { entered.resolve(); await release.promise; }
    return next();
  });
  await live.submit('parent-claimed'); await entered.promise;
  await live.submit('inherited-queued');
  const inherited = live.agent.inbox.nextTurn[0];
  assert.equal(inherited.source.rpcId, 'inherited-queued');
  const result = await live.controller.fork({ sessionId: f.id, atSeq: live.agent.session.seq - 1 });
  const child = live.ctx.agents.get(result.sessionId);
  assert.deepEqual(child.inbox.nextTurn.map(message => message.id), [inherited.id]);
  await live.submit('child-wake', { sessionId: child.id }); await child.whenIdle();
  assert.ok(userRequests(child).some(message => message.id === inherited.id && message.seq >= child.session.inheritedEventCount));
  assert.deepEqual(await live.submit('inherited-queued', { sessionId: child.id }), accepted);
  await child.whenIdle();
  const matching = userRequests(child).filter(message => message.requestId === 'inherited-queued');
  assert.equal(matching.length, 2);
  assert.equal(matching[0].id, inherited.id);
  assert.notEqual(matching[1].id, inherited.id);
  const seq = child.session.seq;
  assert.deepEqual(await live.submit('inherited-queued', { sessionId: child.id }), accepted);
  assert.equal(child.session.seq, seq);
  stop(); release.resolve(); await live.agent.whenIdle();
});
