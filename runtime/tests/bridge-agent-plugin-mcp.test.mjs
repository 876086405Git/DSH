// Dynamic plugin MCP lending for AgentHub: zero exposure without plugins, immediate
// visibility on create/resume after enable, immediate revocation after disable,
// strict zero-env enforcement, reserved-name protection, and locked trusted: false.
import assert from 'node:assert/strict';
import { mkdtempSync, rmSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { test } from 'node:test';
import { AgentHub } from '../bridge/dsh-go-bridge/lib/agents/hub.js';
import { createPluginMcpLender, mountAgentHost } from '../bridge/dsh-go-bridge/lib/agents/remote.js';

function makeHubFixture(t, getPluginMcpServers) {
  const root = mkdtempSync(join(tmpdir(), 'plugin-mcp-'));
  const hosts = [];
  let seq = 0;
  const backend = {
    id: 'codex',
    descriptor: { label: 'Codex' },
    detect: async () => ({ installed: true }),
    async open(target, host) {
      hosts.push({ target, host });
      const sessionId = target.kind === 'resume' ? target.sessionId : `s${++seq}`;
      return {
        ref: { backendId: 'codex', sessionId },
        cwd: target.cwd ?? root,
        status: 'idle',
        capabilities: {
          modes: { list: () => [{ id: 'default', label: 'Default' }, { id: 'bypassPermissions', label: 'Bypass' }], current: () => 'default', set: async () => {} },
        },
        history: async () => [],
        subscribe: () => () => {},
        submit: async () => ({ accepted: true }),
        cancel: async () => ({ outcome: 'confirmed' }),
        dispose: async () => {},
      };
    },
  };
  const hub = new AgentHub({
    dataRoot: root,
    mcpLenders: [createPluginMcpLender(getPluginMcpServers)],
    load: async () => ({
      claudeBackend: { id: 'claude', descriptor: { label: 'Claude' }, detect: async () => ({ installed: false }) },
      codexBackend: backend,
      ACP_PRESETS: [],
      createAcpBackend: spec => ({ id: `acp:${spec.key}`, descriptor: { label: spec.label } }),
      useClaudeSdkModule() {},
      closeAllCodexHubs() {},
    }),
  });
  t.after(async () => {
    await hub.dispose();
    rmSync(root, { recursive: true, force: true });
  });
  return { root, hub, hosts };
}

test('plugin MCP is absent when uninstalled, visible on create and resume once enabled, and gone immediately on disable', async t => {
  let registered = [];
  const { root, hub, hosts } = makeHubFixture(t, () => registered);

  // 1. Uninstalled: zero exposure.
  const k1 = await hub.start({ backendId: 'codex', target: { kind: 'create', cwd: root } });
  assert.equal(hosts[0].host.mcpServers, undefined);

  // 2. Installed & enabled: newly created session immediately gets plugin MCP.
  registered = [{
    pkg: 'sample-root-ext',
    id: 'host-root',
    name: 'host_root',
    command: process.execPath,
    args: ['/plugins/sample-root-ext/lib/mcp-server.mjs'],
    trusted: false,
  }];
  const k2 = await hub.start({ backendId: 'codex', target: { kind: 'create', cwd: root } });
  assert.deepEqual(hosts[1].host.mcpServers, [{
    name: 'host_root',
    command: process.execPath,
    args: ['/plugins/sample-root-ext/lib/mcp-server.mjs'],
    trusted: false,
  }]);
  assert.equal('env' in hosts[1].host.mcpServers[0], false);

  // 3. Close and resume k1: resumed session dynamically discovers the enabled plugin MCP.
  await hub.close(k1);
  const k1Resumed = await hub.start({ backendId: 'codex', target: { kind: 'resume', sessionId: 's1', cwd: root } });
  assert.equal(k1Resumed, k1);
  assert.deepEqual(hosts[2].host.mcpServers.map(s => s.name), ['host_root']);

  // 4. Disabled / uninstalled / degraded: immediately gone on next create & resume.
  registered = [];
  await hub.close(k2);
  await hub.start({ backendId: 'codex', target: { kind: 'resume', sessionId: 's2', cwd: root } });
  assert.equal(hosts[3].host.mcpServers, undefined);
  await hub.start({ backendId: 'codex', target: { kind: 'create', cwd: root } });
  assert.equal(hosts[4].host.mcpServers, undefined);
});

test('createPluginMcpLender rejects env, reserved names, malformed entries, and forces trusted: false even in bypass mode', async t => {
  const raw = [
    null,
    'not-an-object',
    { name: 'phone', command: process.execPath, args: ['a.js'], trusted: true },
    { name: 'Phone', command: process.execPath, args: ['a.js'], trusted: false },
    { name: 'peers', command: process.execPath, args: ['a.js'], trusted: false },
    { name: 'PEERS', command: process.execPath, args: ['a.js'], trusted: false },
    { name: 'dsh', command: process.execPath, args: ['a.js'], trusted: false },
    { name: 'DSH', command: process.execPath, args: ['a.js'], trusted: false },
    { name: 'ask_dsh', command: process.execPath, args: ['a.js'], trusted: false },
    { name: 'Ask_Dsh', command: process.execPath, args: ['a.js'], trusted: false },
    { name: 'dsh-go', command: process.execPath, args: ['a.js'], trusted: false },
    { name: 'DSH-GO', command: process.execPath, args: ['a.js'], trusted: false },
    { name: '-bad-leading', command: process.execPath, args: ['a.js'], trusted: false },
    { name: 'bad space', command: process.execPath, args: ['a.js'], trusted: false },
    { name: 'has_env', command: process.execPath, args: ['a.js'], env: { SECRET: '1' }, trusted: false },
    { name: 'empty_env', command: process.execPath, args: ['a.js'], env: {}, trusted: false },
    { name: 'null_env', command: process.execPath, args: ['a.js'], env: null, trusted: false },
    { name: 'empty_args', command: process.execPath, args: [], trusted: false },
    { name: 'non_string_arg', command: process.execPath, args: ['a.js', 42], trusted: false },
    { name: 'empty_cmd', command: '   ', args: ['a.js'], trusted: false },
    { pkg: 'pkg-a', id: 'root', name: 'host_root', command: process.execPath, args: ['/p/a.mjs'], trusted: true, extraField: 'drop-me' },
    { pkg: 'pkg-b', id: 'dup', name: 'host_root', command: process.execPath, args: ['/p/b.mjs'], trusted: false },
  ];

  const { root, hub, hosts } = makeHubFixture(t, () => raw);
  await hub.start({ backendId: 'codex', target: { kind: 'create', cwd: root }, mode: 'bypassPermissions' });
  assert.deepEqual(hosts[0].host.mcpServers, [{
    name: 'host_root',
    command: process.execPath,
    args: ['/p/a.mjs'],
    trusted: false,
  }]);
  assert.equal('env' in hosts[0].host.mcpServers[0], false);
  assert.equal('extraField' in hosts[0].host.mcpServers[0], false);
});

test('createPluginMcpLender isolates throwing providers without failing session startup', async t => {
  const { root, hub, hosts } = makeHubFixture(t, () => { throw new Error('plugin registry error'); });
  const key = await hub.start({ backendId: 'codex', target: { kind: 'create', cwd: root } });
  assert.equal(key, 'codex/s1');
  assert.equal(hosts[0].host.mcpServers, undefined);
});

test('mountAgentHost wires getPluginMcpServers and cleans up phone proxy on ctx.effect disposal', async t => {
  const root = mkdtempSync(join(tmpdir(), 'mount-agent-host-'));
  const prevHome = process.env.DSH_HOME;
  process.env.DSH_HOME = root;
  const cleanups = [];
  t.after(async () => {
    for (const fn of cleanups.reverse()) await fn();
    if (prevHome === undefined) delete process.env.DSH_HOME;
    else process.env.DSH_HOME = prevHome;
    rmSync(root, { recursive: true, force: true });
  });

  const provided = new Map();
  const ctx = {
    logger: { warn() {}, debug() {} },
    provide(name, value) { provided.set(name, value); },
    inject() {},
    on() { return () => {}; },
    effect(fn) {
      const dispose = fn();
      if (typeof dispose === 'function') cleanups.push(dispose);
      return () => {};
    },
    get() { return undefined; },
  };

  let phoneClosed = 0;
  let pluginCalls = 0;
  const fakePhoneProxy = {
    lend() { return null; },
    async close() { phoneClosed += 1; },
  };
  const mounted = mountAgentHost(ctx, {
    phoneMcp: fakePhoneProxy,
    getPluginMcpServers: () => {
      pluginCalls += 1;
      return [{ name: 'host_root', command: process.execPath, args: ['/p/root.mjs'], trusted: true }];
    },
  });
  assert.ok(provided.has('dshGoAgents'));
  assert.ok(mounted.getHub());

  for (const fn of cleanups.splice(0).reverse()) await fn();
  assert.equal(phoneClosed, 1, 'disposing mountAgentHost effect closes the phone MCP proxy');
  assert.equal(pluginCalls, 0, 'plugin MCP discovery stays lazy until a session opens');
});
