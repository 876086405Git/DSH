// Real Agent/Session/LLM services; only marker filesystem failures and the
// synthetic model transport are controlled by this fixture.
import assert from 'node:assert/strict';
import test from 'node:test';
import * as fs from 'node:fs/promises';
import { createFixture, requestSystemText } from './fixtures/companion-recall-engine.mjs';

const integration = (name, body) => test(name, {
  skip: !process.env.DSH_PREFIX, concurrency: false, timeout: 15000,
}, body);
const code = expected => error => error.code === `companion/recall-${expected}`;

async function fixture(t, { failure = 'before-link', ...options } = {}) {
  let remaining = 1, afterLink = false, linkCalls = 0, registration;
  const markerIO = {
    ...fs,
    async link(from, to) {
      if (to.endsWith('.json')) {
        linkCalls++;
        if (remaining && failure === 'before-link') {
          remaining--;
          throw Object.assign(new Error('Synthetic marker link failure'), { code: 'EIO' });
        }
        await fs.link(from, to);
        if (remaining && failure === 'after-link') { remaining--; afterLink = true; }
        return;
      }
      return fs.link(from, to);
    },
    async open(path, ...args) {
      const handle = await fs.open(path, ...args);
      if (afterLink && String(path).endsWith('/recall-sessions')) {
        afterLink = false;
        return {
          async sync() { throw Object.assign(new Error('Synthetic marker directory sync failure'), { code: 'EIO' }); },
          close: () => handle.close(),
        };
      }
      return handle;
    },
  };
  const f = await createFixture({ ...options, markerIO, configureLlm({ ctx, provider, route }) {
    route.provider = 'recall-retry-fixture';
    registration = ctx.llm.registerAdapter([route.provider], provider);
  } });
  t.after(() => f.dispose());
  return { ...f, linkCalls: () => linkCalls,
    replaceRegistration() {
      const before = f.ctx.llm.registration(f.route.provider);
      f.providerOptions.retryPolicy = f.engine.deepseek.resolveAdapterOptions({
        retryPolicy: { mode: 'normal', maxRetries: f.providerOptions.retryPolicy.maxRetries + 1,
          backoff: { initialDelayMs: 1, maxDelayMs: 1, jitterRatio: 0 } },
      }).retryPolicy;
      registration.replace([f.route.provider]);
      const after = f.ctx.llm.registration(f.route.provider);
      assert.notEqual(after, before);
      assert.equal(after.adapter, before.adapter);
    },
  };
}

async function failedUnpublishedBind(f, id, beforeBind) {
  const { agent } = await f.createAgent(id);
  await beforeBind?.(agent);
  const input = await f.bindInput(id);
  await assert.rejects(f.coordinator.bind(input), code('tag-unavailable'));
  assert.equal(f.markers.readSync(id), null);
  assert.equal(agent.session.dshGoRecallHistory, false);
  assert.equal((await f.coordinator.capability()).activeBindingId, null);
  assert.equal(f.linkCalls(), 1);
  await assert.rejects(f.coordinator.bind(input), code('tag-unavailable'));
  assert.equal(f.linkCalls(), 1, 'same operation replays its failure without another marker write');
  return { agent, input };
}

integration('an unpublished marker failure permits a new explicit bind with unchanged registration', async t => {
  const f = await fixture(t);
  await failedUnpublishedBind(f, 'unchanged-registration');
  assert.equal((await f.bind('unchanged-registration')).status, 'ready');
  assert.equal(f.linkCalls(), 2);
});

integration('an unpublished marker failure permits a new explicit bind after public registration replacement', async t => {
  const f = await fixture(t);
  await failedUnpublishedBind(f, 'replaced-registration');
  f.replaceRegistration();
  assert.equal((await f.bind('replaced-registration')).status, 'ready');
  assert.equal(f.linkCalls(), 2);
});

integration('a marker already published before a directory sync failure is never rebound', async t => {
  const f = await fixture(t, { failure: 'after-link' });
  const { agent } = await f.createAgent('published-marker');
  const input = await f.bindInput(agent.id);
  await assert.rejects(f.coordinator.bind(input), code('tag-unavailable'));
  assert.equal(f.markers.readSync(agent.id).storeId, input.storeId);
  assert.equal(agent.session.dshGoRecallHistory, false);
  assert.equal((await f.coordinator.capability()).activeBindingId, null);
  f.replaceRegistration();
  await assert.rejects(f.bind(agent.id), error => ['companion/recall-session-not-clean',
    'companion/recall-adapter-unavailable'].includes(error.code));
  await assert.rejects(f.coordinator.bind(input), code('tag-unavailable'));
  assert.equal(f.linkCalls(), 1);
});

integration('a bound route cannot refresh its identity or reuse an old physical permit after registration replacement', async t => {
  const f = await fixture(t, { failure: 'none' });
  await f.saveMemory('A confirmed memory for the physical admission control.');
  const { agent } = await f.createAgent('pinned-registration');
  const binding = await f.bind(agent.id);
  const admissions = [], admit = f.coordinator.admit;
  f.coordinator.admit = async input => {
    const permit = await admit(input);
    admissions.push({ input, permit });
    return permit;
  };
  await f.send(agent, 'Establish a real physical admission.');
  assert.equal(f.requests.length, 1);
  assert.equal(admissions.length, 2); // logical admission, then the physical POST
  const admission = admissions.at(-1);
  f.replaceRegistration();
  // Call the adapter before capability/status can retire the old binding.
  // A blanket resnapshot here would revive the old route and is forbidden.
  await assert.rejects(f.adapter.resolveTarget(agent.id), code('adapter-unavailable'));
  assert.equal((await f.coordinator.status(binding.bindingId)).status, 'retired');
  await assert.rejects(f.coordinator.admit({ ...admission.input, attemptId: 'late-physical-attempt' }), code('retired'));
  assert.throws(() => f.coordinator.guardTool({ agent, scope: agent, permit: admission.permit }), code('retired'));
  assert.throws(() => agent.wakeDriver(), /recall|continue/i);
  assert.equal(f.requests.length, 1);
  assert.equal(f.linkCalls(), 1);
});

integration('an explicit retry never revives a query-memory ticket captured before the first failed bind', async t => {
  const f = await fixture(t);
  let ticket, info;
  const { agent } = await failedUnpublishedBind(f, 'retired-query-ticket', actor => {
    info = f.promptContext.info(actor);
    ticket = f.promptContext.captureMemory(actor);
    assert.equal(ticket.allowed, true);
    assert.equal(info.memoryMode, 'query');
  });
  assert.equal(f.promptContext.captureMemory(agent).allowed, false);
  f.replaceRegistration();
  assert.equal((await f.bind(agent.id)).status, 'ready');
  const requestId = 'late-query-result';
  f.promptContext.prepare(agent, { v: 1, sessionId: agent.id, requestId,
    instanceId: info.instanceId, query: 'Synthetic query', events: [] },
  [{ text: 'FORBIDDEN_OLD_QUERY_RESULT', expiresAt: null }], undefined, ticket);
  agent.followup(f.engine.llm.createUserMessage({ source: { kind: 'user', rpcId: requestId },
    content: [{ type: 'text', text: 'Use the current authorized context.' }] }));
  await agent.whenIdle();
  assert.equal(f.requests.length, 1);
  assert.doesNotMatch(requestSystemText(f.requests[0]), /FORBIDDEN_OLD_QUERY_RESULT/);
  assert.equal(f.promptContext.info(agent).memoryMode, 'automatic');
  assert.equal(f.promptContext.captureMemory(agent).allowed, false);
});

integration('synchronous registration replacement during the real binding record append cannot publish ready or reopen its identity', async t => {
  const f = await fixture(t, { failure: 'none' });
  const { agent } = await f.createAgent('append-registration-change');
  let changed = 0;
  f.ctx.on('session/event', (session, event) => {
    if (session === agent.session && event.type === f.engine.llm.dshGoRecall.historyType) {
      changed++;
      f.replaceRegistration();
    }
  });
  const input = await f.bindInput(agent.id);
  await assert.rejects(f.coordinator.bind(input), code('adapter-unavailable'));
  assert.equal(changed, 1);
  assert.equal(agent.session.dshGoRecallHistory, true);
  assert.equal(f.markers.readSync(agent.id).storeId, input.storeId);
  await assert.rejects(f.adapter.resolveTarget(agent.id), code('adapter-unavailable'));
  assert.equal((await f.coordinator.capability()).activeBindingId, null);
  await assert.rejects(f.coordinator.bind(input), code('adapter-unavailable'));
  await assert.rejects(f.bind(agent.id), code('adapter-unavailable'));
  assert.equal(f.linkCalls(), 1);
  assert.equal(f.requests.length, 0);
});
