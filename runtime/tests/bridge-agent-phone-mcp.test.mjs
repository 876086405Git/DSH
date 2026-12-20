// Bridge-only Android PhoneMcpProxy + phone-mcp-shim.js tests: host gating, zero-env
// argv delivery, Direct path translation, caller attribution, image preservation,
// progress heartbeats, cancellation, and idempotent run-end lifecycle with retry.
import assert from 'node:assert/strict';
import { spawn } from 'node:child_process';
import { existsSync, mkdtempSync, readFileSync, rmSync, statSync, writeFileSync } from 'node:fs';
import { createServer as createNetServer } from 'node:net';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { createInterface } from 'node:readline';
import { test } from 'node:test';
import { AgentHub } from '../bridge/dsh-go-bridge/lib/agents/hub.js';
import { isAndroidPhoneHost, PhoneMcpProxy } from '../bridge/dsh-go-bridge/lib/agents/phone-mcp.js';

const DIRECT_SYMBOL = Symbol.for('dsh.go.direct');

function createMockPhoneBridge(t, {
  token = 'bridge-secret-token-64',
  tools = [
    { name: 'screen', description: 'Read phone screen', inputSchema: { type: 'object', properties: { image: { type: 'boolean' } } } },
    { name: 'handoff', description: 'Wait for user action', inputSchema: { type: 'object', properties: {} } },
  ],
  onCall,
  onRunEnd,
  onNotification,
  capabilities = {
    tools: { listChanged: false },
    experimental: { 'dsh-go/phone-caller': { v: 1, taskIsolation: 1, parallelLimit: 1, runLifecycle: 1 } },
  },
} = {}) {
  const calls = [];
  const runEnds = [];
  const notifications = [];
  const sockets = new Set();
  let connections = 0;

  const server = createNetServer(socket => {
    sockets.add(socket);
    let authed = false;
    let buf = '';
    socket.setEncoding('utf8');
    const send = msg => {
      if (!socket.destroyed) socket.write(`${JSON.stringify({ jsonrpc: '2.0', ...msg })}\n`);
    };
    socket.on('data', chunk => {
      buf += chunk;
      for (;;) {
        const nl = buf.indexOf('\n');
        if (nl < 0) break;
        const line = buf.slice(0, nl).replace(/\r$/, '');
        buf = buf.slice(nl + 1);
        if (!line) continue;
        let msg;
        try { msg = JSON.parse(line); } catch { socket.destroy(); return; }
        if (!authed) {
          if (msg.dshPhone === 1 && msg.token === token) {
            authed = true;
            connections += 1;
            continue;
          }
          socket.destroy();
          return;
        }
        if (msg.id === undefined) {
          notifications.push(msg);
          onNotification?.(msg, socket);
          continue;
        }
        const { id, method, params } = msg;
        if (method === 'initialize') {
          send({
            id,
            result: {
              protocolVersion: params?.protocolVersion ?? '2025-11-25',
              capabilities,
              serverInfo: { name: 'dsh-app-phone', version: 'test' },
            },
          });
        } else if (method === 'tools/list') {
          send({ id, result: { tools } });
        } else if (method === 'ping') {
          send({ id, result: {} });
        } else if (method === 'tools/call') {
          calls.push(params);
          Promise.resolve(onCall ? onCall(params, { id, socket, send }) : {
            content: [{ type: 'text', text: `ran ${params.name}` }],
            isError: false,
          }).then(result => {
            if (result === undefined) return;
            if (result && 'error' in result) send({ id, error: result.error });
            else send({ id, result });
          });
        } else if (method === 'dsh-go/phone-run-end') {
          runEnds.push(params);
          Promise.resolve(onRunEnd ? onRunEnd(params, { id, socket, send }) : {}).then(result => {
            if (result === undefined) return;
            if (result && 'error' in result) send({ id, error: result.error });
            else send({ id, result });
          });
        } else {
          send({ id, error: { code: -32601, message: 'Method not found' } });
        }
      }
    });
    socket.on('close', () => sockets.delete(socket));
  });

  const ready = new Promise((resolve, reject) => {
    server.once('error', reject).listen(0, '127.0.0.1', () => resolve(server.address().port));
  });
  t.after(async () => {
    for (const socket of sockets) socket.destroy();
    await new Promise(resolve => server.close(resolve));
  });

  return {
    ready,
    token,
    calls,
    runEnds,
    notifications,
    get connections() { return connections; },
    dropAll() { for (const socket of sockets) socket.destroy(); },
  };
}

function spawnShim(entry, t, { env } = {}) {
  assert.equal('env' in entry, false, 'phone MCP server must not set env (Claude < 2.1.326 argv compatibility)');
  const child = spawn(entry.command, entry.args, {
    stdio: ['pipe', 'pipe', 'pipe'],
    ...(env ? { env } : {}),
  });
  const stderr = [];
  child.stderr.setEncoding('utf8').on('data', chunk => stderr.push(chunk));
  t.after(() => { if (!child.killed) child.kill(); });
  const pending = new Map();
  const notifications = [];
  createInterface({ input: child.stdout }).on('line', line => {
    const msg = JSON.parse(line);
    if (msg.id === undefined) {
      notifications.push(msg);
      return;
    }
    const resolve = pending.get(msg.id);
    if (resolve) {
      pending.delete(msg.id);
      resolve(msg);
    }
  });
  let seq = 0;
  const request = (method, params) => {
    const id = ++seq;
    return new Promise(resolve => {
      pending.set(id, resolve);
      child.stdin.write(`${JSON.stringify({ jsonrpc: '2.0', id, method, params })}\n`);
    });
  };
  const notify = (method, params) => {
    child.stdin.write(`${JSON.stringify({ jsonrpc: '2.0', method, params })}\n`);
  };
  const sendRaw = (id, method, params) => {
    const promise = new Promise(resolve => pending.set(id, resolve));
    child.stdin.write(`${JSON.stringify({ jsonrpc: '2.0', id, method, params })}\n`);
    return promise;
  };
  return { child, request, notify, sendRaw, notifications, stderr };
}

async function waitFor(predicate, timeoutMs = 5_000, what = 'condition') {
  const deadline = Date.now() + timeoutMs;
  for (;;) {
    const value = predicate();
    if (value) return value;
    if (Date.now() > deadline) assert.fail(`timed out waiting for ${what}`);
    await new Promise(resolve => setTimeout(resolve, 15));
  }
}

function makeFakeHub(t, { dataRoot, mcpLenders }) {
  const hosts = [];
  const sessions = [];
  const backend = {
    id: 'codex',
    descriptor: { label: 'Codex' },
    detect: async () => ({ installed: true }),
    async open(target, host) {
      hosts.push(host);
      const listeners = new Set();
      const sessionId = `s${hosts.length}`;
      const session = {
        ref: { backendId: 'codex', sessionId },
        cwd: target.cwd ?? dataRoot,
        status: 'idle',
        capabilities: {},
        emit(batch) { for (const listener of listeners) listener(batch); },
        history: async () => [],
        subscribe(listener) { listeners.add(listener); return () => listeners.delete(listener); },
        submit: async () => ({ accepted: true }),
        cancel: async () => ({ outcome: 'confirmed' }),
        dispose: async () => {},
      };
      sessions.push(session);
      return session;
    },
  };
  const hub = new AgentHub({
    dataRoot,
    mcpLenders,
    load: async () => ({
      claudeBackend: { id: 'claude', descriptor: { label: 'Claude' }, detect: async () => ({ installed: false }) },
      codexBackend: backend,
      ACP_PRESETS: [],
      createAcpBackend: spec => ({ id: `acp:${spec.key}`, descriptor: { label: spec.label } }),
      useClaudeSdkModule() {},
      closeAllCodexHubs() {},
    }),
  });
  t.after(() => hub.dispose());
  return { hub, hosts, sessions };
}

test('non-Android hosts, HarmonyOS, Safe Mode, and standalone agent-host mount zero phone MCP', async t => {
  assert.equal(isAndroidPhoneHost({}), false);
  assert.equal(isAndroidPhoneHost({ DSH_GO_RUNTIME_ROOT: '  ' }), false);
  assert.equal(isAndroidPhoneHost({ DSH_GO_RUNTIME_ROOT: '/android/rt' }), true);
  assert.equal(isAndroidPhoneHost({ DSH_GO_RUNTIME_ROOT: '/ohos/rt', DSH_GO_OHOS_NATIVE_LIBRARY_DIR: '/ohos/libs' }), false);
  assert.equal(isAndroidPhoneHost({ DSH_GO_OHOS_NATIVE_LIBRARY_DIR: '/ohos/libs' }), false);

  // Standalone runtime/agent-host physically excludes bridge-only phone MCP modules.
  assert.equal(existsSync(new URL('../agent-host/lib/agents/phone-mcp.js', import.meta.url)), false);
  assert.equal(existsSync(new URL('../agent-host/lib/agents/phone-mcp-shim.js', import.meta.url)), false);

  const root = mkdtempSync(join(tmpdir(), 'phone-mcp-gate-'));
  t.after(() => rmSync(root, { recursive: true, force: true }));

  // Disabled proxy (desktop / OHOS) lends nothing even if bridge.json exists.
  const cfgFile = join(root, 'bridge.json');
  writeFileSync(cfgFile, JSON.stringify({ tcpPort: 12345, token: 'abc' }));
  const disabled = new PhoneMcpProxy({ dataRoot: root, enabled: false, configPath: cfgFile });
  t.after(() => disabled.close());
  assert.equal(await disabled.lend(root, 'k1'), null);

  // Enabled proxy in Safe Mode (bridge.json absent) lends nothing.
  const safeMode = new PhoneMcpProxy({ dataRoot: root, enabled: true, configPath: join(root, 'missing.json') });
  t.after(() => safeMode.close());
  assert.equal(await safeMode.lend(root, 'k2'), null);
});

test('PhoneMcpProxy translates Direct toHost paths, injects caller meta, preserves image blocks, emits progress, and forwards cancel', async t => {
  const root = mkdtempSync(join(tmpdir(), 'phone-mcp-e2e-'));
  const prevDirect = globalThis[DIRECT_SYMBOL];
  t.after(() => {
    if (prevDirect === undefined) delete globalThis[DIRECT_SYMBOL];
    else globalThis[DIRECT_SYMBOL] = prevDirect;
    rmSync(root, { recursive: true, force: true });
  });

  const pngBytes = Buffer.from([0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a, 0x00, 0x01]).toString('base64');
  let releaseSlow;
  let cancelNotified;
  const cancelSeen = new Promise(resolve => { cancelNotified = resolve; });

  const bridge = createMockPhoneBridge(t, {
    async onCall(params) {
      if (params.name === 'screen') {
        return {
          content: [
            { type: 'text', text: 'Screen captured (1080x2400)' },
            { type: 'image', data: pngBytes, mimeType: 'image/png' },
          ],
          isError: false,
        };
      }
      if (params.name === 'handoff') {
        await new Promise(resolve => { releaseSlow = resolve; });
        return { content: [{ type: 'text', text: 'handoff complete' }], isError: false };
      }
      return { content: [{ type: 'text', text: 'ok' }], isError: false };
    },
    onNotification(msg) {
      if (msg.method === 'notifications/cancelled') cancelNotified(msg);
    },
  });
  const port = await bridge.ready;

  // Simulate Android Direct mode guest -> host translation for bridge.json.
  const hostBridgeJson = join(root, 'host-bridge.json');
  writeFileSync(hostBridgeJson, JSON.stringify({ tcpPort: port, token: bridge.token }));
  const translatedPaths = [];
  globalThis[DIRECT_SYMBOL] = {
    toHost(path) {
      translatedPaths.push(path);
      return path === '/var/lib/dsh-app/phone/bridge.json' ? hostBridgeJson : path;
    },
  };

  const proxy = new PhoneMcpProxy({ dataRoot: root, enabled: true, progressIntervalMs: 30 });
  t.after(() => proxy.close());
  const { hub, hosts, sessions } = makeFakeHub(t, { dataRoot: root, mcpLenders: [proxy] });

  const key1 = await hub.start({ backendId: 'codex', target: { kind: 'create', cwd: root } });
  const key2 = await hub.start({ backendId: 'codex', target: { kind: 'create', cwd: root } });
  assert.equal(key1, 'codex/s1');
  assert.equal(key2, 'codex/s2');
  assert.ok(translatedPaths.includes('/var/lib/dsh-app/phone/bridge.json'));

  const server1 = hosts[0].mcpServers.find(s => s.name === 'phone');
  const server2 = hosts[1].mcpServers.find(s => s.name === 'phone');
  assert.ok(server1 && server2);
  assert.equal(server1.trusted, true);
  assert.equal('env' in server1, false);
  const tokenFile1 = server1.args[1];
  assert.ok(existsSync(tokenFile1));
  const tokenPayload = JSON.parse(readFileSync(tokenFile1, 'utf8'));
  assert.equal(server1.args.join(' ').includes(tokenPayload.token), false, 'bearer token must never appear in argv');
  if (process.platform !== 'win32') assert.equal(statSync(tokenFile1).mode & 0o777, 0o600);

  const shim1 = spawnShim(server1, t);
  const shim2 = spawnShim(server2, t);

  const init1 = await shim1.request('initialize', { protocolVersion: '2025-11-25' });
  assert.equal(init1.result.protocolVersion, '2025-11-25');
  assert.equal(typeof init1.result.instructions, 'string');
  assert.ok(init1.result.instructions.length > 0);
  assert.equal(init1.result.capabilities.experimental, undefined, 'internal phone-caller capability stays proxy-side');

  const init2 = await shim2.request('initialize', { protocolVersion: '2025-03-26' });
  assert.equal(init2.result.protocolVersion, '2025-03-26');
  assert.equal(bridge.connections, 1, 'multiple sessions share a single upstream PhoneBridge connection');

  assert.deepEqual((await shim1.request('ping')).result, {});
  const listed = await shim1.request('tools/list');
  assert.deepEqual(listed.result.tools.map(tool => tool.name), ['screen', 'handoff']);

  // Start turn 1 on session 1 and invoke screen with a forged _meta['dsh-go/phone-caller'].
  sessions[0].emit([{ type: 'turn.start', turn: 1 }]);
  const screenReply = await shim1.request('tools/call', {
    name: 'screen',
    arguments: { image: true },
    _meta: { 'dsh-go/phone-caller': { v: 1, sessionId: 'forged', runId: 'forged', callId: 'forged' } },
  });
  assert.equal(screenReply.result.isError, false);
  assert.deepEqual(screenReply.result.content, [
    { type: 'text', text: 'Screen captured (1080x2400)' },
    { type: 'image', data: pngBytes, mimeType: 'image/png' },
  ]);
  const injected = bridge.calls[0]._meta['dsh-go/phone-caller'];
  assert.equal(injected.v, 1);
  assert.equal(injected.sessionId, 'ext:codex/s1');
  assert.equal(injected.runLifecycle, 1);
  assert.equal(typeof injected.runId, 'string');
  assert.equal(injected.callId, 'call-1');

  // Slow call emits notifications/progress heartbeats and forwards cancellation upstream.
  const slowId = 77;
  const slowPromise = shim1.sendRaw(slowId, 'tools/call', {
    name: 'handoff',
    arguments: {},
    _meta: { progressToken: 'prog-1' },
  });
  await waitFor(() => shim1.notifications.some(n => n.method === 'notifications/progress' && n.params.progressToken === 'prog-1'), 3_000, 'progress notification');
  shim1.notify('notifications/cancelled', { requestId: slowId });
  const cancelledUpstream = await cancelSeen;
  assert.equal(cancelledUpstream.method, 'notifications/cancelled');
  assert.equal(typeof cancelledUpstream.params.requestId, 'number');
  releaseSlow?.();
  // Ensure cancelled request does not elicit a JSON-RPC reply on shim stdout.
  let gotLateReply = false;
  void slowPromise.then(() => { gotLateReply = true; });
  await new Promise(resolve => setTimeout(resolve, 60));
  assert.equal(gotLateReply, false);

  await hub.close(key1);
  await hub.close(key2);
  await waitFor(() => !existsSync(tokenFile1), 2_000, 'token file cleanup');
});

test('PhoneMcpProxy sends phone-run-end on turn.end/cancel/close only for phone-using turns and retries unacknowledged ends', async t => {
  const root = mkdtempSync(join(tmpdir(), 'phone-mcp-lifecycle-'));
  t.after(() => rmSync(root, { recursive: true, force: true }));

  let dropFirstEnd = true;
  let bridge2;
  const cfgFile = join(root, 'bridge.json');

  const bridge1 = createMockPhoneBridge(t, {
    onRunEnd(params, { socket }) {
      if (dropFirstEnd && params.completion === 'completed') {
        dropFirstEnd = false;
        // Simulate PhoneBridge disconnect before ACK, while a new bridge publishes updated bridge.json.
        socket.destroy();
        return undefined;
      }
      return {};
    },
  });
  const port1 = await bridge1.ready;

  // Secondary bridge to prove retry re-reads bridge.json and delivers the retained run-end.
  bridge2 = createMockPhoneBridge(t, { token: 'restarted-bridge-token' });
  const port2 = await bridge2.ready;
  writeFileSync(cfgFile, JSON.stringify({ tcpPort: port1, token: bridge1.token }));

  const proxy = new PhoneMcpProxy({
    dataRoot: root,
    enabled: true,
    configPath: cfgFile,
    runEndRetryMs: 40,
    runEndTimeoutMs: 500,
  });
  t.after(() => proxy.close());
  const { hub, hosts, sessions } = makeFakeHub(t, { dataRoot: root, mcpLenders: [proxy] });

  const key = await hub.start({ backendId: 'codex', target: { kind: 'create', cwd: root } });
  const shim = spawnShim(hosts[0].mcpServers.find(s => s.name === 'phone'), t);
  await shim.request('initialize', { protocolVersion: '2025-11-25' });

  // Turn 1: non-phone turn -> must NOT send phone-run-end.
  sessions[0].emit([{ type: 'turn.start', turn: 1 }]);
  sessions[0].emit([{ type: 'turn.end', turn: 1, reason: { kind: 'completed' } }]);
  await new Promise(resolve => setTimeout(resolve, 60));
  assert.deepEqual(bridge1.runEnds, []);

  // Turn 2: calls phone tool, then ends normally -> first attempt drops on bridge1,
  // update bridge.json to bridge2 and verify retry delivers exact idempotent run-end.
  sessions[0].emit([{ type: 'turn.start', turn: 2 }]);
  await shim.request('tools/call', { name: 'screen', arguments: {} });
  const turn2RunId = bridge1.calls[0]._meta['dsh-go/phone-caller'].runId;
  writeFileSync(cfgFile, JSON.stringify({ tcpPort: port2, token: bridge2.token }));
  sessions[0].emit([{ type: 'turn.end', turn: 2, reason: { kind: 'completed' } }]);

  await waitFor(() => bridge1.runEnds.length === 1, 2_000, 'first dropped run-end');
  await waitFor(() => bridge2.runEnds.length === 1, 3_000, 'retried run-end on restarted bridge');
  assert.deepEqual(bridge2.runEnds[0], {
    v: 1,
    sessionId: 'ext:codex/s1',
    runId: turn2RunId,
    completion: 'completed',
  });

  // Turn 3: calls phone tool, then cancelled via hub.cancel -> sends completion: 'other' once (no duplicate on turn.end).
  sessions[0].emit([{ type: 'turn.start', turn: 3 }]);
  await shim.request('tools/call', { name: 'screen', arguments: {} });
  const turn3RunId = bridge2.calls[0]._meta['dsh-go/phone-caller'].runId;
  const live = hub.liveSessions()[0];
  await hub.cancel(key, 'user', { instanceId: live.instanceId, turnToken: live.activeTurn.turnToken });
  await waitFor(() => bridge2.runEnds.length === 2, 2_000, 'cancel run-end');
  assert.deepEqual(bridge2.runEnds[1], {
    v: 1,
    sessionId: 'ext:codex/s1',
    runId: turn3RunId,
    completion: 'other',
  });
  sessions[0].emit([{ type: 'turn.end', turn: 3, reason: { kind: 'interrupted' } }]);
  await new Promise(resolve => setTimeout(resolve, 80));
  assert.equal(bridge2.runEnds.length, 2, 'turn.end after cancel must not double-send run-end');

  // Turn 4: calls phone tool, then session closes mid-turn -> sends completion: 'other'.
  sessions[0].emit([{ type: 'turn.start', turn: 4 }]);
  await shim.request('tools/call', { name: 'screen', arguments: {} });
  const turn4RunId = bridge2.calls[1]._meta['dsh-go/phone-caller'].runId;
  await hub.close(key);
  await waitFor(() => bridge2.runEnds.length === 3, 2_000, 'close run-end');
  assert.deepEqual(bridge2.runEnds[2], {
    v: 1,
    sessionId: 'ext:codex/s1',
    runId: turn4RunId,
    completion: 'other',
  });
});

test('PhoneMcpProxy treats explicit JSON-RPC refusal on phone-run-end as final without infinite retry', async t => {
  const root = mkdtempSync(join(tmpdir(), 'phone-mcp-refuse-'));
  t.after(() => rmSync(root, { recursive: true, force: true }));

  const bridge = createMockPhoneBridge(t, {
    onRunEnd() {
      return { error: { code: -32602, message: 'Invalid phone run end context' } };
    },
  });
  const port = await bridge.ready;
  const cfgFile = join(root, 'bridge.json');
  writeFileSync(cfgFile, JSON.stringify({ tcpPort: port, token: bridge.token }));

  const proxy = new PhoneMcpProxy({ dataRoot: root, enabled: true, configPath: cfgFile, runEndRetryMs: 30 });
  t.after(() => proxy.close());
  const { hub, hosts, sessions } = makeFakeHub(t, { dataRoot: root, mcpLenders: [proxy] });

  await hub.start({ backendId: 'codex', target: { kind: 'create', cwd: root } });
  const shim = spawnShim(hosts[0].mcpServers.find(s => s.name === 'phone'), t);
  await shim.request('initialize', { protocolVersion: '2025-11-25' });

  sessions[0].emit([{ type: 'turn.start', turn: 1 }]);
  await shim.request('tools/call', { name: 'screen', arguments: {} });
  sessions[0].emit([{ type: 'turn.end', turn: 1, reason: { kind: 'completed' } }]);
  await waitFor(() => bridge.runEnds.length === 1, 2_000, 'refused run-end');
  await new Promise(resolve => setTimeout(resolve, 120));
  assert.equal(bridge.runEnds.length, 1, 'explicit protocol refusal must not retry');
});

test('phone-mcp-shim connects directly over node:http, ignores proxy env vars, and reports unavailable proxy cleanly', async t => {
  const shimSource = readFileSync(new URL('../bridge/dsh-go-bridge/lib/agents/phone-mcp-shim.js', import.meta.url), 'utf8');
  assert.equal(/\bfetch\s*\(/.test(shimSource), false, 'shim must not use global fetch() (300s undici headersTimeout / proxy interception)');
  assert.match(shimSource, /from\s+['"]node:http['"]/);

  const root = mkdtempSync(join(tmpdir(), 'phone-mcp-direct-http-'));
  t.after(() => rmSync(root, { recursive: true, force: true }));

  const bridge = createMockPhoneBridge(t);
  const port = await bridge.ready;
  const cfgFile = join(root, 'bridge.json');
  writeFileSync(cfgFile, JSON.stringify({ tcpPort: port, token: bridge.token }));

  const proxy = new PhoneMcpProxy({ dataRoot: root, enabled: true, configPath: cfgFile });
  t.after(() => proxy.close());
  const { hub, hosts, sessions } = makeFakeHub(t, { dataRoot: root, mcpLenders: [proxy] });

  await hub.start({ backendId: 'codex', target: { kind: 'create', cwd: root } });
  const serverSpec = hosts[0].mcpServers.find(s => s.name === 'phone');
  // Point every proxy env var at a dead loopback port with empty NO_PROXY to prove node:http bypasses proxies.
  const shim = spawnShim(serverSpec, t, {
    env: {
      ...process.env,
      NODE_USE_ENV_PROXY: '1',
      HTTP_PROXY: 'http://127.0.0.1:1',
      HTTPS_PROXY: 'http://127.0.0.1:1',
      ALL_PROXY: 'http://127.0.0.1:1',
      http_proxy: 'http://127.0.0.1:1',
      NO_PROXY: '',
      no_proxy: '',
    },
  });

  const init = await shim.request('initialize', { protocolVersion: '2025-11-25' });
  assert.equal(init.result.protocolVersion, '2025-11-25');
  const listed = await shim.request('tools/list');
  assert.deepEqual(listed.result.tools.map(tool => tool.name), ['screen', 'handoff']);
  sessions[0].emit([{ type: 'turn.start', turn: 1 }]);
  const call = await shim.request('tools/call', { name: 'screen', arguments: {} });
  assert.equal(call.result.isError, false);
  assert.equal(call.result.content[0].text, 'ran screen');

  // Closing the loopback proxy makes subsequent tools/call return isError and tools/list return JSON-RPC -32603.
  await proxy.close();
  const unavailableCall = await shim.request('tools/call', { name: 'screen', arguments: {} });
  assert.equal(unavailableCall.result.isError, true);
  assert.match(unavailableCall.result.content[0].text, /Phone bridge unavailable/);
  const unavailableList = await shim.request('tools/list');
  assert.equal(unavailableList.error.code, -32603);
  assert.match(unavailableList.error.message, /Phone bridge unavailable/);
});
