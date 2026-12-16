// Listing known backends need not probe every external command.
import assert from 'node:assert/strict';
import { mkdtempSync, rmSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { test } from 'node:test';
import { AgentHub as HostHub } from '../agent-host/lib/agents/hub.js';
import { AgentHub as BridgeHub } from '../bridge/dsh-go-bridge/lib/agents/hub.js';
import { createAgentCommands as hostCommands } from '../agent-host/lib/agents/commands.js';
import { createAgentCommands as bridgeCommands } from '../bridge/dsh-go-bridge/lib/agents/commands.js';
import { createAgentRoutes as hostRoutes } from '../agent-host/lib/agents/routes.js';
import { createAgentRoutes as bridgeRoutes } from '../bridge/dsh-go-bridge/lib/agents/routes.js';

function fixture(t, Hub, commands) {
  const root = mkdtempSync(join(tmpdir(), 'agent-selective-detection-'));
  const calls = [];
  const pauses = new Map();
  const backend = id => ({
    id, descriptor: { label: id },
    async detect(host) {
      calls.push({ id, cwd: host.cwd, locale: host.locale() });
      if (id.startsWith('acp:')) this.catalog = undefined;
      const pause = pauses.get(id);
      if (pause) { pause.entered.resolve(); await pause.finish.promise; }
      if (id.startsWith('acp:')) this.catalog = { list: async () => [] };
      return { installed: id !== 'claude', version: String(calls.filter(call => call.id === id).length),
        hint: `${host.cwd}|${host.locale()}` };
    },
  });
  const module = {
    CLAUDE_SDK_VERSION: 'fixture-version',
    claudeBackend: backend('claude'), codexBackend: backend('codex'),
    ACP_PRESETS: [{ key: 'agy', label: 'agy' }],
    createAcpBackend: spec => backend(`acp:${spec.key}`),
  };
  const hub = new Hub({ dataRoot: root, load: async () => module });
  t.after(async () => { await hub.dispose(); rmSync(root, { recursive: true, force: true }); });
  return { hub, commands: commands(hub), calls, pauses };
}

function unknown(row) {
  assert.equal(row.unknown, true);
  assert.equal(Object.hasOwn(row, 'installed'), false, 'not checked is not a missing installation');
  assert.equal(row.install, undefined, 'no install offer before the backend has been checked');
}

for (const [name, Hub, commands, routes] of [
  ['host', HostHub, hostCommands, hostRoutes], ['bridge', BridgeHub, bridgeCommands, bridgeRoutes],
]) {
  test(`${name}: list only probes the named backend and keeps the other rows unknown`, async t => {
    const f = fixture(t, Hub, commands);
    const { backends } = await f.commands.list({ only: ['codex'] });
    assert.deepEqual(f.calls.map(call => call.id), ['codex']);
    assert.deepEqual(backends.map(row => row.id), ['claude', 'codex', 'acp:agy']);
    assert.equal(backends[1].installed, true);
    unknown(backends[0]);
    unknown(backends[2]);
  });

  test(`${name}: an empty selection probes nothing and does not cache unknown as a result`, async t => {
    const f = fixture(t, Hub, commands);
    const empty = await f.commands.list({ only: [], refresh: true });
    assert.deepEqual(f.calls, []);
    empty.backends.forEach(unknown);
    const checked = await f.commands.list({});
    assert.deepEqual(f.calls.map(call => call.id), ['claude', 'codex', 'acp:agy']);
    assert.equal(checked.backends[0].installed, false);
    assert.deepEqual(checked.backends[0].install, { kind: 'claude-sdk', version: 'fixture-version' });
    assert.equal(checked.backends[0].unknown, undefined);
    assert.equal(checked.backends[2].resumable, true);
  });

  test(`${name}: selective refresh retains the last unchecked result across TTL and context changes`, async t => {
    t.mock.timers.enable({ apis: ['Date'], now: 10_000 });
    const f = fixture(t, Hub, commands);
    const before = await f.hub.list({ cwd: '/first', locale: 'zh' });
    t.mock.timers.tick(31_000);
    const after = await f.hub.list({ only: ['codex'], refresh: true, cwd: '/second', locale: 'en' });
    assert.deepEqual(f.calls.map(call => call.id), ['claude', 'codex', 'acp:agy', 'codex']);
    assert.deepEqual(after[0], before[0]);
    assert.deepEqual(after[2], before[2]);
    assert.equal(after[1].version, '2');
    assert.equal(after[1].hint, '/second|en');
  });

  test(`${name}: an unchecked installed ACP keeps its catalog offer during another list's detection`, async t => {
    const f = fixture(t, Hub, commands);
    const before = await f.hub.list({ only: ['acp:agy'] });
    const pause = { entered: Promise.withResolvers(), finish: Promise.withResolvers() };
    f.pauses.set('acp:agy', pause);
    const refreshing = f.hub.list({ only: ['acp:agy'], refresh: true });
    await pause.entered.promise;
    try {
      const retained = await f.hub.list({ only: [] });
      assert.deepEqual(retained[2], before[2]);
    } finally {
      pause.finish.resolve();
      await refreshing;
    }
  });

  test(`${name}: invalid only is rejected before any detection`, async t => {
    const f = fixture(t, Hub, commands);
    for (const only of ['codex', ['']]) {
      await assert.rejects(f.commands.list({ only }), { code: 'bad-request' });
    }
    assert.deepEqual(f.calls, []);
  });

  test(`${name}: HTTP list carries a JSON selection including the empty selection`, async t => {
    const f = fixture(t, Hub, commands);
    let reply;
    const route = routes({ getHub: () => f.hub, send: (_res, status, body) => { reply = { status, body }; } });
    t.after(() => route.dispose());
    const url = new URL('http://fixture/dsh-go/v1/agent-backends?refresh=1');
    url.searchParams.set('only', JSON.stringify(['codex']));
    await route.handle({ method: 'GET' }, {}, url.pathname, url);
    assert.equal(reply.status, 200);
    assert.deepEqual(f.calls.map(call => call.id), ['codex']);
    unknown(reply.body.backends[0]);
    url.searchParams.set('only', '[]');
    await route.handle({ method: 'GET' }, {}, url.pathname, url);
    assert.equal(reply.status, 200);
    assert.deepEqual(f.calls.map(call => call.id), ['codex']);
    url.searchParams.set('only', '[');
    await route.handle({ method: 'GET' }, {}, url.pathname, url);
    assert.equal(reply.status, 400);
    assert.equal(reply.body.error.code, 'bad-request');
    assert.deepEqual(f.calls.map(call => call.id), ['codex']);
  });
}
