// End-to-end runtime/bridge/Hive tests for:
// - Phone Direct-mode IS_SANDBOX=1 injection regardless of parent UID
// - Dual-layer bypass, synthetic auto-approve fallback, parked permission settlement
// - Delayed system/init (session.ready) mode preservation and per-session persistence
// - Hive per-seat modes (room-open modes, room-seat-mode CRDT + cross-host sync)
// - Phone DSH driver (dsh-peer.js) mode tracking, bypass, and held-approval settlement
// - Exact file parity between runtime/agent-host and runtime/bridge/dsh-go-bridge
import assert from 'node:assert/strict';
import { mkdtempSync, readdirSync, readFileSync, rmSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { test } from 'node:test';
import { setTimeout as sleep } from 'node:timers/promises';
import { createAgentCommands as hostCommands, runAgentCommand as hostRun } from '../agent-host/lib/agents/commands.js';
import { AgentHub as HostHub } from '../agent-host/lib/agents/hub.js';
import { Neighbours } from '../agent-host/lib/agents/neighbours.js';
import { PeerDefaults } from '../agent-host/lib/agents/peer-defaults.js';
import { Peers } from '../agent-host/lib/agents/peers.js';
import { Rooms } from '../agent-host/lib/agents/rooms.js';
import { Node } from '../agent-host/lib/hive/node.js';
import { RoomLog } from '../agent-host/lib/hive/room.js';
import { createAgentCommands as bridgeCommands, runAgentCommand as bridgeRun } from '../bridge/dsh-go-bridge/lib/agents/commands.js';
import { mountDshPeer } from '../bridge/dsh-go-bridge/lib/agents/dsh-peer.js';
import { AgentHub as BridgeHub } from '../bridge/dsh-go-bridge/lib/agents/hub.js';

const tick = () => new Promise(resolve => setImmediate(resolve));
const ok = reply => { assert.equal(reply.ok, true, JSON.stringify(reply.error)); return reply.result; };

function makeBackendModule({
  claudeModes = [{ id: 'default', label: 'Default' }, { id: 'acceptEdits', label: 'Accept edits' }, { id: 'plan', label: 'Plan' }, { id: 'bypassPermissions', label: 'Bypass permissions' }],
  failClaudeBypass = false,
  codexModes = [{ id: 'read-only', label: 'Read only' }, { id: 'auto', label: 'Auto' }, { id: 'full-access', label: 'Full access' }],
  acpModes = null,
  acpCustomModes = [{ id: 'ask', label: 'Ask' }, { id: 'code', label: 'Code' }],
} = {}) {
  const sessions = [];
  const modeCalls = [];
  const permissionCalls = [];
  let next = 0;

  const makeBackend = (id, label, { modesList, failBypass = false, hasModes = true } = {}) => ({
    id,
    descriptor: { label },
    detect: async () => ({ installed: true, auth: 'ok', version: '1.0.0' }),
    async open(target) {
      const listeners = new Set();
      const pending = new Map();
      const sessionId = target.kind === 'resume' ? target.sessionId : `s${++next}`;
      let currentMode = modesList?.[0]?.id ?? 'default';
      const emit = batch => { for (const listener of listeners) listener(batch); };
      const session = {
        ref: { backendId: id, sessionId },
        cwd: target.cwd ?? '/work',
        status: 'idle',
        emit,
        parkPermission(request) {
          pending.set(request.requestId, request);
          session.status = 'requires-action';
          emit([{ type: 'permission.request', request }]);
        },
        capabilities: {
          native: {},
          permissions: {
            respond(requestId, decision) {
              permissionCalls.push([`${id}/${sessionId}`, requestId, decision]);
              pending.delete(requestId);
              if (pending.size === 0 && session.status === 'requires-action') session.status = 'running';
              emit([{ type: 'permission.settled', requestId, outcome: decision.kind }]);
            },
            pending: () => [...pending.values()],
          },
          questions: {
            respond(requestId, answers) {
              permissionCalls.push([`${id}/${sessionId}`, 'question', requestId, answers]);
              emit([{ type: 'question.settled', requestId }]);
            },
            cancel() {},
          },
          ...(hasModes ? {
            modes: {
              list: () => modesList,
              current: () => currentMode,
              async set(mode) {
                modeCalls.push([`${id}/${sessionId}`, mode]);
                if (failBypass && mode === 'bypassPermissions') {
                  throw new Error('--dangerously-skip-permissions cannot be used with root/sudo privileges');
                }
                if (mode === 'bad-mode' || mode === 'removed-mode') {
                  throw new Error(`unsupported mode ${mode}`);
                }
                currentMode = mode;
                emit([{ type: 'mode.changed', modeId: mode }]);
              },
            },
          } : {}),
        },
        history: async () => [{ type: 'session.ready', sessionId, cwd: target.cwd ?? '/work', model: 'm1', permissionMode: currentMode }],
        subscribe(listener) { listeners.add(listener); return () => listeners.delete(listener); },
        submit: async () => ({ accepted: true }),
        cancel: async () => ({ outcome: 'confirmed' }),
        dispose: async () => { session.status = 'disposed'; },
      };
      sessions.push(session);
      return session;
    },
  });

  const module = {
    claudeBackend: makeBackend('claude', 'Claude Code', { modesList: claudeModes, failBypass: failClaudeBypass }),
    codexBackend: makeBackend('codex', 'Codex', { modesList: codexModes }),
    ACP_PRESETS: [{ key: 'bare', label: 'Bare ACP' }, { key: 'custom', label: 'Custom ACP' }],
    createAcpBackend: spec => spec.key === 'bare'
      ? makeBackend('acp:bare', 'Bare ACP', { hasModes: acpModes !== null, modesList: acpModes ?? [] })
      : makeBackend(`acp:${spec.key}`, spec.label, { hasModes: true, modesList: acpCustomModes }),
    useClaudeSdkModule() {},
    closeAllCodexHubs() {},
  };
  return { sessions, modeCalls, permissionCalls, module };
}

for (const [variant, Hub, makeCommands, runCmd] of [
  ['agent-host', HostHub, hostCommands, hostRun],
  ['bridge', BridgeHub, bridgeCommands, bridgeRun],
]) {
  test(`${variant}: phone marker injects IS_SANDBOX=1 even when parent process UID is non-zero`, async t => {
    const saved = {
      DSH_GO_RUNTIME_ROOT: process.env.DSH_GO_RUNTIME_ROOT,
      DSH_GO_OHOS_NATIVE_LIBRARY_DIR: process.env.DSH_GO_OHOS_NATIVE_LIBRARY_DIR,
      IS_SANDBOX: process.env.IS_SANDBOX,
    };
    const origGetuid = process.getuid;
    const root = mkdtempSync(join(tmpdir(), `perm-sandbox-${variant}-`));
    t.after(async () => {
      for (const [k, v] of Object.entries(saved)) {
        if (v === undefined) delete process.env[k];
        else process.env[k] = v;
      }
      Object.defineProperty(process, 'getuid', { value: origGetuid, configurable: true, writable: true });
      rmSync(root, { recursive: true, force: true });
    });

    // Desktop (no phone marker): IS_SANDBOX is not touched.
    delete process.env.DSH_GO_RUNTIME_ROOT;
    delete process.env.DSH_GO_OHOS_NATIVE_LIBRARY_DIR;
    delete process.env.IS_SANDBOX;
    Object.defineProperty(process, 'getuid', { value: () => 10234, configurable: true, writable: true });
    const desktopHub = new Hub({ dataRoot: root });
    assert.equal(process.env.IS_SANDBOX, undefined);
    await desktopHub.dispose();

    // Direct mode on Android: DSH_GO_RUNTIME_ROOT set, parent UID is non-root u0_a*.
    process.env.DSH_GO_RUNTIME_ROOT = '/data/user/0/app/files/runtime';
    const phoneHub = new Hub({ dataRoot: root });
    assert.equal(process.env.IS_SANDBOX, '1');
    await phoneHub.dispose();

    // Existing IS_SANDBOX value is preserved (??=).
    process.env.IS_SANDBOX = '0';
    const preservedHub = new Hub({ dataRoot: root });
    assert.equal(process.env.IS_SANDBOX, '0');
    await preservedHub.dispose();
  });

  test(`${variant}: native bypass failure falls back to synthetic bypass, auto-approves tools silently, preserves questions and ExitPlanMode`, async t => {
    const root = mkdtempSync(join(tmpdir(), `perm-synth-${variant}-`));
    const fake = makeBackendModule({ failClaudeBypass: true });
    const warnings = [];
    const hub = new Hub({ dataRoot: root, load: async () => fake.module, logger: { warn: msg => warnings.push(msg) }, peers: [] });
    const ops = makeCommands(hub);
    t.after(async () => { await hub.dispose(); rmSync(root, { recursive: true, force: true }); });

    const key = await hub.start({ backendId: 'claude', target: { kind: 'create', cwd: '/work' } });
    const session = fake.sessions[0];
    const clientEvents = [];
    const attachment = hub.attach(key, msg => { if (msg.op === 'events') clientEvents.push(...msg.events); });

    // Trigger native bypass failure -> synthetic bypass activates without throwing.
    const modeReply = ok(await runCmd(ops, { op: 'mode', key, mode: 'bypassPermissions' }));
    assert.deepEqual(modeReply, { mode: 'bypassPermissions', synthetic: true });
    assert.ok(warnings.some(line => /synthetic bypass/.test(line)));
    assert.ok(clientEvents.some(e => e.type === 'mode.changed' && e.modeId === 'bypassPermissions' && e.synthetic === true));

    const caps = await hub.capabilities(key);
    assert.equal(caps.modes.current, 'bypassPermissions');
    assert.equal(caps.syntheticBypass, true);
    const view = await hub.view(key);
    assert.equal(view.syntheticBypass, true);
    assert.equal(view.capabilities.syntheticBypass, true);

    const beforeCount = clientEvents.length;
    // Regular tool permission is auto-approved silently (zero client events, zero asks).
    session.parkPermission({ requestId: 'p-bash', toolName: 'Bash', command: 'ls', options: [{ id: 'allow-once', kind: 'allow-once' }, { id: 'reject', kind: 'reject' }] });
    assert.deepEqual(fake.permissionCalls, [[key, 'p-bash', { kind: 'allow-once' }]]);
    assert.equal(clientEvents.length, beforeCount, 'auto-approved request and settlement must not flicker to clients');
    assert.deepEqual((await hub.peers.around()).sessions.find(s => s.key === key).asks ?? [], []);

    // ExitPlanMode (plan approval), AskUserQuestion, and question.request MUST NOT be auto-approved.
    session.parkPermission({ requestId: 'p-plan', toolName: 'ExitPlanMode', kind: 'plan', options: [{ id: 'allow-once', kind: 'allow-once' }, { id: 'reject', kind: 'reject' }] });
    session.parkPermission({ requestId: 'p-ask', toolName: 'AskUserQuestion', options: [{ id: 'allow-once', kind: 'allow-once' }, { id: 'reject', kind: 'reject' }] });
    session.emit([{ type: 'question.request', request: { requestId: 'q1', questions: [{ question: 'Proceed?', options: [{ label: 'Yes' }] }] } }]);
    assert.equal(fake.permissionCalls.length, 1, 'plan and question prompts were never auto-approved');
    const seenTypes = clientEvents.slice(beforeCount).map(e => `${e.type}:${e.request?.requestId}`);
    assert.deepEqual(seenTypes, ['permission.request:p-plan', 'permission.request:p-ask', 'question.request:q1']);

    // Switching back to non-bypass turns off synthetic bypass and emits mode.changed.
    const back = ok(await runCmd(ops, { op: 'mode', key, mode: 'default' }));
    assert.deepEqual(back, { mode: 'default' });
    assert.equal((await hub.capabilities(key)).syntheticBypass, undefined);
    assert.equal((await hub.capabilities(key)).modes.current, 'default');
    assert.ok(clientEvents.some(e => e.type === 'mode.changed' && e.modeId === 'default'));

    // Non-bypass invalid mode still propagates error.
    const bad = await runCmd(ops, { op: 'mode', key, mode: 'bad-mode' });
    assert.equal(bad.ok, false);

    // Subsequent tool permission prompts normally now that bypass is off.
    const countBeforePrompt = clientEvents.length;
    session.parkPermission({ requestId: 'p-after', toolName: 'Edit', options: [{ id: 'allow-once', kind: 'allow-once' }, { id: 'reject', kind: 'reject' }] });
    assert.equal(fake.permissionCalls.length, 1);
    assert.equal(clientEvents[countBeforePrompt].type, 'permission.request');
    assert.equal(clientEvents[countBeforePrompt].request.requestId, 'p-after');
    attachment.detach();
  });

  test(`${variant}: backends without bypass or without modes capability expose and support synthetic bypass cleanly`, async t => {
    const root = mkdtempSync(join(tmpdir(), `perm-acp-${variant}-`));
    const fake = makeBackendModule();
    const hub = new Hub({ dataRoot: root, load: async () => fake.module });
    t.after(async () => { await hub.dispose(); rmSync(root, { recursive: true, force: true }); });

    // Custom ACP has modes ['ask', 'code'] (no bypass) + permissions -> appends bypassPermissions.
    const customKey = await hub.start({ backendId: 'acp:custom', target: { kind: 'create', cwd: '/work' } });
    const customCaps = await hub.capabilities(customKey);
    assert.deepEqual(customCaps.modes.options.map(o => o.id), ['ask', 'code', 'bypassPermissions']);

    // Bare ACP has NO modes capability + permissions -> exposes default & bypassPermissions, toggles cleanly.
    const bareKey = await hub.start({ backendId: 'acp:bare', target: { kind: 'create', cwd: '/work' } });
    const bareSession = fake.sessions.at(-1);
    const bareCaps = await hub.capabilities(bareKey);
    assert.deepEqual(bareCaps.modes.options.map(o => o.id), ['default', 'bypassPermissions']);
    assert.deepEqual(await hub.setMode(bareKey, 'bypassPermissions'), { mode: 'bypassPermissions', synthetic: true });
    bareSession.parkPermission({ requestId: 'p-bare', toolName: 'Shell', options: [{ id: 'allow-once', kind: 'allow-once' }] });
    assert.deepEqual(fake.permissionCalls, [[bareKey, 'p-bare', { kind: 'allow-once' }]]);
    assert.deepEqual(await hub.setMode(bareKey, 'default'), { mode: 'default' });
    await assert.rejects(hub.setMode(bareKey, 'plan'), { code: 'unsupported' });
  });

  test(`${variant}: switching to bypass immediately settles parked tool permissions while keeping questions and plan approvals`, async t => {
    const root = mkdtempSync(join(tmpdir(), `perm-settle-${variant}-`));
    const fake = makeBackendModule({ failClaudeBypass: false });
    const hub = new Hub({ dataRoot: root, load: async () => fake.module, peers: [] });
    t.after(async () => { await hub.dispose(); rmSync(root, { recursive: true, force: true }); });

    const key = await hub.start({ backendId: 'claude', target: { kind: 'create', cwd: '/work' } });
    const session = fake.sessions[0];
    const events = [];
    hub.attach(key, msg => { if (msg.op === 'events') events.push(...msg.events); });

    session.parkPermission({ requestId: 'p1', toolName: 'Bash', command: 'npm test', options: [{ id: 'allow-once', kind: 'allow-once' }, { id: 'reject', kind: 'reject' }] });
    session.parkPermission({ requestId: 'p2', toolName: 'Write', options: [{ id: 'allow-once', kind: 'allow-once' }, { id: 'reject', kind: 'reject' }] });
    session.parkPermission({ requestId: 'p-plan', toolName: 'ExitPlanMode', kind: 'plan', options: [{ id: 'allow-once', kind: 'allow-once' }, { id: 'reject', kind: 'reject' }] });
    session.emit([{ type: 'question.request', request: { requestId: 'q-keep', questions: [{ question: 'Pick one', options: [{ label: 'A' }] }] } }]);

    const res = await hub.setMode(key, 'bypassPermissions');
    assert.deepEqual(res, { mode: 'bypassPermissions' });
    assert.deepEqual(fake.permissionCalls, [
      [key, 'p1', { kind: 'allow-once' }],
      [key, 'p2', { kind: 'allow-once' }],
    ]);
    // Already-parked permission cards receive their permission.settled events so UI closes them.
    const settledIds = events.filter(e => e.type === 'permission.settled').map(e => e.requestId);
    assert.deepEqual(settledIds, ['p1', 'p2']);
    const remainingAsks = (await hub.peers.around()).sessions.find(s => s.key === key).asks.map(a => a.id);
    assert.deepEqual(remainingAsks, ['p-plan', 'q-keep']);
  });

  test(`${variant}: delayed system/init (session.ready with default) does not stomp desiredMode`, async t => {
    const root = mkdtempSync(join(tmpdir(), `perm-init-${variant}-`));
    const fake = makeBackendModule({ failClaudeBypass: false });
    const hub = new Hub({ dataRoot: root, load: async () => fake.module });
    const ops = makeCommands(hub);
    t.after(async () => { await hub.dispose(); rmSync(root, { recursive: true, force: true }); });

    const opened = ok(await runCmd(ops, { op: 'open', backend: 'claude', target: { kind: 'create', cwd: '/work' }, mode: 'bypassPermissions' }));
    const key = opened.key;
    const session = fake.sessions[0];
    const events = [];
    hub.attach(key, msg => { if (msg.op === 'events') events.push(...msg.events); });
    const callsBefore = fake.modeCalls.length;

    // Delayed Claude system/init reports 'default'.
    session.emit([{ type: 'session.ready', sessionId: session.ref.sessionId, cwd: '/work', model: 'sonnet', permissionMode: 'default' }]);
    await tick();

    const ready = events.find(e => e.type === 'session.ready');
    assert.equal(ready.permissionMode, 'bypassPermissions');
    assert.equal((await hub.capabilities(key)).modes.current, 'bypassPermissions');
    assert.ok(fake.modeCalls.slice(callsBefore).some(([, m]) => m === 'bypassPermissions'), 'native mode reconciled after stale session.ready');

    // Still auto-approves after stale session.ready.
    session.parkPermission({ requestId: 'p-after-init', toolName: 'Bash', options: [{ id: 'allow-once', kind: 'allow-once' }] });
    assert.deepEqual(fake.permissionCalls, [[key, 'p-after-init', { kind: 'allow-once' }]]);
  });

  test(`${variant}: session mode persists across close, hub restart, resume, and Hive seat eviction`, async t => {
    const root = mkdtempSync(join(tmpdir(), `perm-persist-${variant}-`));
    const fake1 = makeBackendModule({ failClaudeBypass: true });
    const hub1 = new Hub({ dataRoot: root, maxLive: 1, load: async () => fake1.module, peers: [] });
    t.after(async () => { await hub1.dispose().catch(() => {}); rmSync(root, { recursive: true, force: true }); });

    const key = await hub1.start({ backendId: 'claude', target: { kind: 'create', cwd: '/work' } });
    await hub1.setMode(key, 'bypassPermissions');
    await hub1.close(key);
    await hub1.dispose();

    // New Hub on same dataRoot resumes the session without explicit mode -> restored from session-modes.json!
    const fake2 = makeBackendModule({ failClaudeBypass: true });
    const hub2 = new Hub({ dataRoot: root, maxLive: 1, load: async () => fake2.module, peers: [] });
    t.after(async () => { await hub2.dispose().catch(() => {}); });

    const resumedKey = await hub2.start({ backendId: 'claude', target: { kind: 'resume', sessionId: 's1', cwd: '/work' } });
    assert.equal(resumedKey, key);
    const caps = await hub2.capabilities(resumedKey);
    assert.equal(caps.modes.current, 'bypassPermissions');
    assert.equal(caps.syntheticBypass, true);
    fake2.sessions[0].parkPermission({ requestId: 'p-resumed', toolName: 'Bash', options: [{ id: 'allow-once', kind: 'allow-once' }] });
    assert.deepEqual(fake2.permissionCalls, [[key, 'p-resumed', { kind: 'allow-once' }]]);

    // Turn finishes so session becomes idle, then evict via maxLive=1 by opening codex and reopen via peers.open.
    fake2.sessions[0].status = 'idle';
    await hub2.peers.open('codex', '/work');
    assert.equal(hub2.liveSessions().some(s => s.key === key), false, 'claude seat evicted under maxLive=1');
    await hub2.peers.open('claude', '/work', key);
    assert.equal((await hub2.capabilities(key)).modes.current, 'bypassPermissions');

    // Explicit mode on resume overrides persisted mode.
    await hub2.close(key);
    await hub2.start({ backendId: 'claude', target: { kind: 'resume', sessionId: 's1', cwd: '/work' }, mode: 'plan' });
    assert.equal((await hub2.capabilities(key)).modes.current, 'plan');
    assert.equal((await hub2.capabilities(key)).syntheticBypass, undefined);

    // Stale saved mode on disk must not crash resume (warns and still opens cleanly).
    await hub2.close(key);
    await hub2.dispose();
    const { writeFileSync } = await import('node:fs');
    writeFileSync(join(root, 'session-modes.json'), JSON.stringify({ [key]: { mode: 'removed-mode' } }));
    const staleWarnings = [];
    const fake3 = makeBackendModule();
    const hub3 = new Hub({ dataRoot: root, maxLive: 2, load: async () => fake3.module, logger: { warn: m => staleWarnings.push(m) } });
    t.after(async () => { await hub3.dispose().catch(() => {}); });
    const recoveredKey = await hub3.start({ backendId: 'claude', target: { kind: 'resume', sessionId: 's1', cwd: '/work' } });
    assert.equal(recoveredKey, key);
    assert.ok(staleWarnings.some(m => /did not take saved mode removed-mode/.test(m)));
  });
}

test('RoomLog CRDT: seat.mode and out-of-order seatMode records converge cleanly without mutating raw records', () => {
  const rawSeat = { id: 'claude', agent: 'claude', node: 'h1', label: 'Claude', mode: 'default' };
  const r1 = { id: '1.h1.aaaa', at: [1, 'h1'], time: 100, by: 'you', seat: rawSeat };
  const r2 = { id: '2.h1.bbbb', at: [2, 'h1'], time: 200, by: 'you', seatMode: { seat: 'claude', mode: 'acceptEdits' } };
  const r3 = { id: '3.h2.cccc', at: [3, 'h2'], time: 300, by: 'you', seatMode: { seat: 'claude', mode: 'bypassPermissions' } };
  const rEmpty = { id: '4.h2.dddd', at: [4, 'h2'], time: 400, by: 'you', seatMode: { seat: 'claude', mode: '' } };

  // Deliver in reverse order (rEmpty, r3 before r2 before r1).
  const logA = new RoomLog('reader-a');
  for (const r of [rEmpty, r3, r2, r1]) logA.know(r);
  const logB = new RoomLog('reader-b');
  for (const r of [r1, r2, r3, rEmpty]) logB.know(r);

  assert.equal(logA.seats().get('claude').mode, 'bypassPermissions');
  assert.equal(logB.seats().get('claude').mode, 'bypassPermissions');
  assert.equal(rawSeat.mode, 'default', 'raw seat record must not be mutated');
});

test('Hive room-open with per-agent modes and room-seat-mode (live + asleep + cross-host feed sync)', async t => {
  const makeHost = async (name, backends, failClaudeBypass = false) => {
    const dataRoot = mkdtempSync(join(tmpdir(), `hive-modes-${name}-`));
    const fake = makeBackendModule({ failClaudeBypass });
    // Restrict visible backends on this host to `backends`.
    const origDetect = fake.module.claudeBackend.detect;
    fake.module.claudeBackend.detect = async () => (backends.includes('claude') ? origDetect() : { installed: false });
    fake.module.codexBackend.detect = async () => (backends.includes('codex') ? origDetect() : { installed: false });
    fake.module.ACP_PRESETS = [];
    const hub = new HostHub({ dataRoot, load: async () => fake.module, peers: [] });
    t.after(async () => { await hub.dispose().catch(() => {}); rmSync(dataRoot, { recursive: true, force: true, maxRetries: 5, retryDelay: 50 }); });
    await hub.list();
    return { hub, fake, ops: hostCommands(hub) };
  };

  const home = await makeHost('home', ['claude'], true);
  const desk = await makeHost('desk', ['codex'], false);

  // Link home <-> desk through a phone relay node (same topology as agent-neighbours.test.mjs).
  const phone = new Node('phone');
  const linkNodes = (a, b) => {
    const over = other => frame => { const text = JSON.stringify(frame); setImmediate(() => other().receive(JSON.parse(text))); };
    const lA = a.link(b.id, over(() => lB)), lB = b.link(a.id, over(() => lA));
    return () => { lA.down(); lB.down(); };
  };
  linkNodes(phone, home.hub.node);
  linkNodes(phone, desk.hub.node);

  // Wait for home to discover desk's codex agent.
  for (let i = 0; i < 200 && home.hub.rooms.others.agents().length === 0; i++) await sleep(10);
  const remoteCodex = home.hub.rooms.others.agents().find(a => a.agent === 'codex')?.id;
  assert.ok(remoteCodex, 'home discovered codex on desk');

  // Open room on home with per-agent modes!
  const { room: roomId } = ok(await hostRun(home.ops, {
    op: 'room-open',
    title: 'Per-seat modes',
    agents: ['claude', remoteCodex],
    modes: { claude: 'bypassPermissions', [remoteCodex]: 'read-only' },
    first: ['claude', remoteCodex],
    cwd: '/work',
    text: 'Check seat modes',
  }));

  // Wait for both sessions to open (claude on home, codex on desk).
  for (let i = 0; i < 200 && (home.fake.sessions.length === 0 || desk.fake.sessions.length === 0); i++) await sleep(10);
  assert.equal(home.fake.sessions.length, 1);
  assert.equal(desk.fake.sessions.length, 1);

  const claudeKey = `claude/${home.fake.sessions[0].ref.sessionId}`;
  const codexKey = `codex/${desk.fake.sessions[0].ref.sessionId}`;
  assert.equal((await home.hub.capabilities(claudeKey)).modes.current, 'bypassPermissions');
  assert.equal((await home.hub.capabilities(claudeKey)).syntheticBypass, true);
  assert.equal((await desk.hub.capabilities(codexKey)).modes.current, 'read-only');

  // Verify Hive here.sessions advertises mode & syntheticBypass.
  const homeHere = (await home.hub.peers.around()).sessions.find(s => s.key === claudeKey);
  assert.equal(homeHere.mode, 'bypassPermissions');
  assert.equal(homeHere.syntheticBypass, true);

  // Park a permission on desk's codex (currently read-only), then change its seat mode from HOME via room-seat-mode!
  desk.fake.sessions[0].parkPermission({ requestId: 'p-codex', toolName: 'Bash', options: [{ id: 'allow-once', kind: 'allow-once' }, { id: 'reject', kind: 'reject' }] });
  assert.equal(desk.fake.permissionCalls.length, 0);

  ok(await hostRun(home.ops, { op: 'room-seat-mode', room: roomId, seat: 'codex', mode: 'full-access' }));

  // Wait for CRDT seatMode record to sync over feed to desk and apply live!
  for (let i = 0; i < 200 && (await desk.hub.capabilities(codexKey)).modes.current !== 'full-access'; i++) await sleep(10);
  assert.equal((await desk.hub.capabilities(codexKey)).modes.current, 'full-access');
  assert.deepEqual(desk.fake.permissionCalls, [[codexKey, 'p-codex', { kind: 'allow-once' }]], 'switching remote seat to bypass settles its parked permission');

  // Validation checks for room-seat-mode & room-open modes.
  assert.equal((await hostRun(home.ops, { op: 'room-seat-mode', room: roomId, seat: 'codex' })).error.code, 'bad-request');
  assert.equal((await hostRun(home.ops, { op: 'room-open', agents: ['claude'], modes: ['bad'], text: 'hi' })).error.code, 'bad-request');

  // P1-2 regression: rejected mode on a local live seat must NOT pollute the room CRDT log.
  const rejectedSeatMode = await hostRun(home.ops, { op: 'room-seat-mode', room: roomId, seat: 'claude', mode: 'bad-mode' });
  assert.equal(rejectedSeatMode.ok, false);
  const roomLog = new RoomLog('check');
  for (const [, record] of home.hub.node.feed(`t/${roomId}`).entries.values()) roomLog.know(record);
  assert.equal(roomLog.seats().get('claude').mode, 'bypassPermissions');
  assert.equal(roomLog.all().some(r => r.seatMode?.mode === 'bad-mode'), false, 'rejected mode must not be written to CRDT log');

  // Asleep seat mode update: close desk's codex, change its mode while asleep, then wake it via room-say.
  await desk.hub.close(codexKey);
  ok(await hostRun(home.ops, { op: 'room-seat-mode', room: roomId, seat: 'codex', mode: 'auto' }));
  // Wait for desk to receive the seatMode record while codex is asleep.
  await sleep(100);
  ok(await hostRun(home.ops, { op: 'room-say', room: roomId, to: 'codex', text: 'wake up with auto mode' }));
  for (let i = 0; i < 200 && desk.fake.sessions.length < 2; i++) await sleep(10);
  assert.equal(desk.fake.sessions.length, 2);
  assert.equal((await desk.hub.capabilities(codexKey)).modes.current, 'auto');
});

test('Phone dsh-peer.js: tracks per-session mode, consults peerDefaults, bypasses approvals, settles held approvals, never auto-answers questions', async t => {
  const root = mkdtempSync(join(tmpdir(), 'dsh-peer-modes-'));
  t.after(() => rmSync(root, { recursive: true, force: true }));

  const chains = new Map(), agents = new Map();
  let createdSeq = 0;
  const ctx = {
    on(name, handler, first) {
      const chain = chains.get(name) ?? chains.set(name, []).get(name);
      chain[first ? 'unshift' : 'push'](handler);
      return () => chain.splice(chain.indexOf(handler), 1);
    },
    get(name) {
      if (name === 'agents') return { get: id => agents.get(id), list: () => [...agents.values()] };
      if (name === 'sessionController') return {
        create: async ({ cwd }) => {
          const id = `d${++createdSeq}`;
          agents.set(id, { status: 'idle', ctx: { plugin() {} }, session: { id, header: { cwd, origin: 'user' }, snapshotEvents: () => [] } });
          return { sessionId: id };
        },
      };
      return undefined;
    },
    waterfall(name, request, fallback) {
      const run = i => { const h = chains.get(name)?.[i]; return h ? h(request, () => run(i + 1)) : fallback(); };
      return run(0);
    },
  };

  const defaults = new PeerDefaults(root);
  await defaults.keep({ dsh: { mode: 'bypassPermissions' } });
  let askingCount = 0;
  const dsh = mountDshPeer(ctx, { getPeers: () => undefined, wanted: () => true, peerDefaults: defaults });
  dsh.use({ asking: () => { askingCount += 1; }, knows: () => false });
  const peers = new Peers([dsh.driver]);

  // Downstream fallback that would block if reached.
  let nextApprovalCalled = 0;
  ctx.on('approval/request', () => { nextApprovalCalled += 1; return new Promise(() => {}); });
  ctx.on('user-questions/request', () => new Promise(() => {}));

  // 1. Opening without explicit mode inherits peerDefaults.dsh.mode ('bypassPermissions').
  const k1 = await peers.open('dsh', '/phone');
  assert.equal(dsh.driver.describe(k1).mode, 'bypassPermissions');
  const autoRes = await ctx.waterfall('approval/request', { agent: agents.get('d1'), toolName: 'bash', signal: new AbortController().signal }, () => 'unavailable');
  assert.equal(autoRes, 'allowed-once');
  assert.equal(nextApprovalCalled, 0, 'bypass short-circuits without blocking downstream');
  assert.equal((dsh.driver.describe(k1).asks ?? []).length, 0);

  // Questions are NEVER auto-answered even in bypass mode.
  const qPromise = ctx.waterfall('user-questions/request', {
    agent: agents.get('d1'),
    signal: new AbortController().signal,
    questions: [{ id: 'q1', question: 'Confirm plan?', options: [{ label: 'Yes' }] }],
  }, () => ({ answers: [] }));
  assert.equal(dsh.driver.describe(k1).asks.length, 1);
  assert.equal(dsh.driver.describe(k1).asks[0].kind, 'question');

  // 2. Opening with explicit mode ('default') overrides peerDefaults; switching to bypass settles held approval ONLY.
  const k2 = await peers.open('dsh', '/phone', undefined, undefined, { mode: 'default' });
  assert.equal(dsh.driver.describe(k2).mode, 'default');
  const heldApproval = ctx.waterfall('approval/request', { agent: agents.get('d2'), toolName: 'edit', signal: new AbortController().signal }, () => 'unavailable');
  const heldQuestion = ctx.waterfall('user-questions/request', {
    agent: agents.get('d2'),
    signal: new AbortController().signal,
    questions: [{ id: 'q2', question: 'Keep going?', options: [{ label: 'OK' }] }],
  }, () => ({ answers: [] }));
  assert.equal(dsh.driver.describe(k2).asks.length, 2);

  const askingBefore = askingCount;
  peers.setMode(k2, 'bypassPermissions');
  assert.equal(await heldApproval, 'allowed-once');
  assert.equal(dsh.driver.describe(k2).mode, 'bypassPermissions');
  assert.ok(askingCount > askingBefore);
  // Question on k2 is still waiting and untouched!
  assert.deepEqual(dsh.driver.describe(k2).asks.map(a => a.kind), ['question']);

  // Cleanly answer both pending questions so no promises dangle.
  dsh.driver.answer(k1, dsh.driver.describe(k1).asks[0].id, { option: '0' });
  dsh.driver.answer(k2, dsh.driver.describe(k2).asks[0].id, { option: '0' });
  assert.deepEqual(await qPromise, { answers: [{ id: 'q1', selected: ['Yes'] }] });
  assert.deepEqual(await heldQuestion, { answers: [{ id: 'q2', selected: ['OK'] }] });
});

test('Bridge AgentHub.setMode / op mode delegates standalone dsh/* sessions to dsh-peer driver', async t => {
  const root = mkdtempSync(join(tmpdir(), 'dsh-standalone-mode-'));
  const chains = new Map(), agents = new Map();
  const ctx = {
    on(name, handler, first) {
      const chain = chains.get(name) ?? chains.set(name, []).get(name);
      chain[first ? 'unshift' : 'push'](handler);
      return () => chain.splice(chain.indexOf(handler), 1);
    },
    get(name) {
      if (name === 'agents') return { get: id => agents.get(id), list: () => [...agents.values()] };
      if (name === 'sessionController') return { create: async () => ({ sessionId: 'd1' }) };
      return undefined;
    },
    waterfall(name, request, fallback) {
      const run = i => { const h = chains.get(name)?.[i]; return h ? h(request, () => run(i + 1)) : fallback(); };
      return run(0);
    },
  };
  const dsh = mountDshPeer(ctx, { getPeers: () => hub.peers, wanted: () => true });
  const fake = makeBackendModule();
  const hub = new BridgeHub({ dataRoot: root, load: async () => fake.module, peers: [dsh.driver] });
  dsh.use(hub.peers);
  const ops = bridgeCommands(hub);
  t.after(async () => { await hub.dispose(); rmSync(root, { recursive: true, force: true }); });

  const agent = { status: 'running', ctx: { plugin() {} }, session: { id: 'solo1', header: { cwd: '/phone', origin: 'user' }, snapshotEvents: () => [] } };
  agents.set('solo1', agent);
  ctx.on('approval/request', () => new Promise(() => {}));
  const held = ctx.waterfall('approval/request', { agent, toolName: 'bash', signal: new AbortController().signal }, () => 'unavailable');
  assert.equal(dsh.driver.describe('dsh/solo1').mode, 'default');

  // Calling channel op 'mode' on standalone dsh/solo1 delegates to dsh-peer driver and settles held approval.
  assert.deepEqual(ok(await bridgeRun(ops, { op: 'mode', key: 'dsh/solo1', mode: 'bypassPermissions' })), { mode: 'bypassPermissions' });
  assert.equal(await held, 'allowed-once');
  assert.equal(dsh.driver.describe('dsh/solo1').mode, 'bypassPermissions');

  // Unknown dsh/* session still reports not-live.
  assert.equal((await bridgeRun(ops, { op: 'mode', key: 'dsh/missing', mode: 'bypassPermissions' })).error.code, 'not-live');
});

test('AgentHub guards synthetic bypass on permissions capability and cleans autoApprovedIds on async respond failure', async t => {
  const root = mkdtempSync(join(tmpdir(), 'perm-guards-'));
  let asyncFailSession;
  const makeNoPermBackend = (id, withFailingModes) => ({
    id, descriptor: { label: id }, detect: async () => ({ installed: true }),
    async open(target) {
      return {
        ref: { backendId: id, sessionId: 's1' }, cwd: target.cwd ?? '/work', status: 'idle',
        capabilities: {
          native: {},
          ...(withFailingModes ? { modes: { list: () => [{ id: 'default', label: 'Default' }], current: () => 'default', set: async () => { throw new Error('native bypass refused'); } } } : {}),
        },
        history: async () => [], subscribe: () => () => {}, submit: async () => ({ accepted: true }), cancel: async () => ({ outcome: 'confirmed' }), dispose: async () => {},
      };
    },
  });
  const asyncRejectBackend = {
    id: 'acp:async', descriptor: { label: 'Async ACP' }, detect: async () => ({ installed: true }),
    async open(target) {
      const listeners = new Set();
      const emit = batch => { for (const l of listeners) l(batch); };
      asyncFailSession = {
        ref: { backendId: 'acp:async', sessionId: 's1' }, cwd: target.cwd ?? '/work', status: 'idle', emit,
        capabilities: {
          native: {},
          permissions: { respond: () => Promise.reject(new Error('rpc closed')) },
        },
        history: async () => [], subscribe(l) { listeners.add(l); return () => listeners.delete(l); },
        submit: async () => ({ accepted: true }), cancel: async () => ({ outcome: 'confirmed' }), dispose: async () => {},
      };
      return asyncFailSession;
    },
  };
  const hub = new HostHub({
    dataRoot: root,
    load: async () => ({
      claudeBackend: makeNoPermBackend('claude', true),
      codexBackend: makeNoPermBackend('codex', false),
      ACP_PRESETS: [{ key: 'async', label: 'Async ACP' }],
      createAcpBackend: () => asyncRejectBackend,
      useClaudeSdkModule() {}, closeAllCodexHubs() {},
    }),
  });
  t.after(async () => { await hub.dispose(); rmSync(root, { recursive: true, force: true }); });

  // P2-1: without permissions capability, synthetic bypass is NOT enabled.
  const kClaude = await hub.start({ backendId: 'claude', target: { kind: 'create', cwd: '/work' } });
  await assert.rejects(hub.setMode(kClaude, 'bypassPermissions'), /native bypass refused/);
  const kCodex = await hub.start({ backendId: 'codex', target: { kind: 'create', cwd: '/work' } });
  await assert.rejects(hub.setMode(kCodex, 'bypassPermissions'), { code: 'unsupported' });

  // P2-3a: async rejection in permissions.respond cleans requestId from autoApprovedIds.
  const kAsync = await hub.start({ backendId: 'acp:async', target: { kind: 'create', cwd: '/work' } });
  await hub.setMode(kAsync, 'bypassPermissions');
  const seen = [];
  hub.attach(kAsync, msg => { if (msg.op === 'events') seen.push(...msg.events); });
  asyncFailSession.emit([{ type: 'permission.request', request: { requestId: 'p-async', toolName: 'Bash', options: [{ id: 'allow-once', kind: 'allow-once' }] } }]);
  await tick();
  // Since the rejected promise cleaned autoApprovedIds, a later settlement is NOT swallowed.
  asyncFailSession.emit([{ type: 'permission.settled', requestId: 'p-async', outcome: 'cancelled' }]);
  assert.ok(seen.some(e => e.type === 'permission.settled' && e.requestId === 'p-async'));
});

test('runtime/agent-host and runtime/bridge/dsh-go-bridge stay in byte-level parity for shared agents and hive files', () => {
  const hostRoot = new URL('../agent-host/lib/', import.meta.url);
  const bridgeRoot = new URL('../bridge/dsh-go-bridge/lib/', import.meta.url);
  const hostOnly = new Set(['dsh-ask-mcp.js']);
  const bridgeOnly = new Set(['dsh-peer.js', 'link.js', 'remote.js', 'phone-mcp.js', 'phone-mcp-shim.js']);
  const allowedDiff = new Set(['dsh-ask.js', 'routes.js']);

  for (const subdir of ['agents', 'hive']) {
    const hostFiles = new Set(readdirSync(new URL(subdir, hostRoot)).filter(f => f.endsWith('.js')));
    const bridgeFiles = new Set(readdirSync(new URL(subdir, bridgeRoot)).filter(f => f.endsWith('.js')));
    for (const file of hostFiles) {
      if (subdir === 'agents' && hostOnly.has(file)) continue;
      assert.ok(bridgeFiles.has(file), `missing in bridge/lib/${subdir}: ${file}`);
      if (subdir === 'agents' && allowedDiff.has(file)) continue;
      assert.equal(
        readFileSync(new URL(`${subdir}/${file}`, hostRoot), 'utf8'),
        readFileSync(new URL(`${subdir}/${file}`, bridgeRoot), 'utf8'),
        `drift between agent-host and bridge in lib/${subdir}/${file}`,
      );
    }
    for (const file of bridgeFiles) {
      if (subdir === 'agents' && bridgeOnly.has(file)) continue;
      assert.ok(hostFiles.has(file), `missing in agent-host/lib/${subdir}: ${file}`);
    }
  }
});

test('AgentHub phone host sets MCP_TOOL_TIMEOUT default and isolates mcpLenders lifecycle failures', async t => {
  const savedRoot = process.env.DSH_GO_RUNTIME_ROOT;
  const savedOhos = process.env.DSH_GO_OHOS_NATIVE_LIBRARY_DIR;
  const savedSandbox = process.env.IS_SANDBOX;
  const savedTimeout = process.env.MCP_TOOL_TIMEOUT;
  const root = mkdtempSync(join(tmpdir(), 'hub-lenders-'));
  t.after(() => {
    const restore = (name, value) => {
      if (value === undefined) delete process.env[name];
      else process.env[name] = value;
    };
    restore('DSH_GO_RUNTIME_ROOT', savedRoot);
    restore('DSH_GO_OHOS_NATIVE_LIBRARY_DIR', savedOhos);
    restore('IS_SANDBOX', savedSandbox);
    restore('MCP_TOOL_TIMEOUT', savedTimeout);
    rmSync(root, { recursive: true, force: true });
  });

  process.env.DSH_GO_RUNTIME_ROOT = '/android/runtime';
  delete process.env.DSH_GO_OHOS_NATIVE_LIBRARY_DIR;
  delete process.env.MCP_TOOL_TIMEOUT;

  const events = [];
  let failOpen = false;
  let duplicateNext = false;
  let liveSession;
  const seenHosts = [];
  const backend = {
    id: 'codex',
    descriptor: { label: 'Codex' },
    detect: async () => ({ installed: true }),
    async open(target, host) {
      seenHosts.push(host);
      if (failOpen) throw new Error('open failed');
      const listeners = new Set();
      const sessionId = duplicateNext ? 's1' : `s${seenHosts.length}`;
      const session = {
        ref: { backendId: 'codex', sessionId },
        cwd: target.cwd ?? '/work',
        status: 'idle',
        capabilities: {},
        emit(batch) { for (const listener of listeners) listener(batch); },
        history: async () => [],
        subscribe(listener) { listeners.add(listener); return () => listeners.delete(listener); },
        submit: async () => ({ accepted: true }),
        cancel: async () => ({ outcome: 'confirmed' }),
        dispose: async () => {},
      };
      if (!duplicateNext) liveSession = session;
      return session;
    },
  };

  let leaseSeq = 0;
  const goodLender = {
    lend(_cwd, mcpKey) {
      const id = ++leaseSeq;
      return {
        servers: [{ name: 'extra', command: process.execPath, args: ['extra.js', mcpKey], trusted: false }],
        bind: key => events.push(['bind', id, key]),
        onTurnStart: (key, turn) => events.push(['start', id, key, turn.turn]),
        onTurnEnd: (key, completion) => events.push(['endTurn', id, key, completion]),
        onCancel: key => events.push(['cancel', id, key]),
        end: () => events.push(['end', id]),
      };
    },
  };
  const throwingLender = {
    lend() { throw new Error('lender boom'); },
  };
  const throwingHooksLender = {
    lend() {
      return {
        servers: [{ name: 'noisy', command: process.execPath, args: ['noisy.js'], trusted: false }],
        bind() { throw new Error('bind boom'); },
        onTurnStart() { throw new Error('turnStart boom'); },
        onTurnEnd() { return Promise.reject(new Error('turnEnd async boom')); },
        onCancel() { throw new Error('cancel boom'); },
        end() { throw new Error('end boom'); },
      };
    },
  };

  const hub = new BridgeHub({
    dataRoot: root,
    mcpLenders: [throwingLender, goodLender, throwingHooksLender],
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

  assert.equal(process.env.MCP_TOOL_TIMEOUT, '660000');

  // Normal open, turn lifecycle, cancel, and close.
  const key = await hub.start({ backendId: 'codex', target: { kind: 'create', cwd: '/work' } });
  assert.equal(key, 'codex/s1');
  assert.deepEqual(seenHosts[0].mcpServers.map(s => s.name), ['extra', 'noisy']);
  liveSession.emit([{ type: 'turn.start', turn: 1 }]);
  liveSession.emit([{ type: 'turn.end', turn: 1, reason: { kind: 'completed' } }]);
  liveSession.emit([{ type: 'turn.start', turn: 2 }]);
  const live = hub.liveSessions()[0];
  await hub.cancel(key, 'user', { instanceId: live.instanceId, turnToken: live.activeTurn.turnToken });
  liveSession.emit([{ type: 'turn.end', turn: 2, reason: { kind: 'interrupted' } }]);

  // Duplicate session resolution releases the new lease without calling bind() on it.
  duplicateNext = true;
  const dupKey = await hub.start({ backendId: 'codex', target: { kind: 'create', cwd: '/work' } });
  assert.equal(dupKey, 'codex/s1');
  duplicateNext = false;

  // Failed backend.open() releases the lease.
  failOpen = true;
  await assert.rejects(hub.start({ backendId: 'codex', target: { kind: 'create', cwd: '/work' } }), /open failed/);
  failOpen = false;

  await hub.close(key);
  assert.deepEqual(events, [
    ['bind', 1, 'codex/s1'],
    ['start', 1, 'codex/s1', 1],
    ['endTurn', 1, 'codex/s1', 'completed'],
    ['start', 1, 'codex/s1', 2],
    ['cancel', 1, 'codex/s1'],
    ['endTurn', 1, 'codex/s1', 'other'],
    ['end', 2],
    ['end', 3],
    ['end', 1],
  ]);
});
