// Hardening regressions for AgentHub, Peers, Rooms, Neighbours, PeerDefaults, PeerServer,
// FileUploads, RoomFiles, instruction files, package/agent installers, and bridge ask_dsh.
import assert from 'node:assert/strict';
import { spawn } from 'node:child_process';
import { once } from 'node:events';
import { copyFileSync, existsSync, linkSync, lstatSync, mkdirSync, mkdtempSync, readFileSync, readdirSync, renameSync, rmdirSync, rmSync, symlinkSync, writeFileSync } from 'node:fs';
import fs from 'node:fs/promises';
import { request } from 'node:http';
import { syncBuiltinESMExports } from 'node:module';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { test } from 'node:test';
import { setTimeout as delay } from 'node:timers/promises';
import { AgentHub } from '../agent-host/lib/agents/hub.js';
import { writeInstructionFile } from '../agent-host/lib/agents/instruction-files.js';
import { Neighbours } from '../agent-host/lib/agents/neighbours.js';
import { runManager } from '../agent-host/lib/agents/package-install.js';
import { PeerDefaults } from '../agent-host/lib/agents/peer-defaults.js';
import { PeerServer } from '../agent-host/lib/agents/peer-server.js';
import { Peers } from '../agent-host/lib/agents/peers.js';
import { RoomFiles } from '../agent-host/lib/agents/room-files.js';
import { Rooms } from '../agent-host/lib/agents/rooms.js';
import { Node } from '../agent-host/lib/hive/node.js';
import { RoomLog } from '../agent-host/lib/hive/room.js';
import { createDshAsk } from '../bridge/dsh-go-bridge/lib/agents/dsh-ask.js';
import { idOf, stage, tick } from './fixtures/room-stage.mjs';

function directory() {
  const root = mkdtempSync(join(tmpdir(), 'dsh-hardening-'));
  return { root, remove: () => fs.rm(root, { recursive: true, force: true, maxRetries: 10, retryDelay: 100 }) };
}

function alive(pid) {
  try { process.kill(pid, 0); return true; }
  catch (error) { if (error.code !== 'ESRCH') throw error; return false; }
}

async function until(check, timeout = 3000) {
  const deadline = Date.now() + timeout;
  while (!check()) {
    assert.ok(Date.now() < deadline, `Timed out: ${check}`);
    await delay(10);
  }
}

function cloneNodeBinary(dest) {
  try { linkSync(process.execPath, dest); }
  catch { copyFileSync(process.execPath, dest); }
}

function canCreateFileSymlink(dir) {
  const target = join(dir, '.symlink-probe-target');
  const link = join(dir, '.symlink-probe-link');
  writeFileSync(target, 'probe');
  try {
    symlinkSync(target, link, 'file');
    return true;
  } catch (error) {
    if (error?.code === 'EPERM' || error?.code === 'EACCES') return false;
    throw error;
  } finally {
    rmSync(link, { force: true });
    rmSync(target, { force: true });
  }
}

const DIR_LINK_TYPE = process.platform === 'win32' ? 'junction' : 'dir';

test('shared agent modules match byte for byte between agent-host and bridge', () => {
  const host = new URL('../agent-host/lib/', import.meta.url);
  const bridge = new URL('../bridge/dsh-go-bridge/lib/', import.meta.url);
  const shared = [
    'agents/agent-install.js',
    'agents/commands.js',
    'agents/file-upload.js',
    'agents/hub.js',
    'agents/instruction-files.js',
    'agents/neighbours.js',
    'agents/package-install.js',
    'agents/peer-defaults.js',
    'agents/peer-server.js',
    'agents/peers.js',
    'agents/room-files.js',
    'agents/rooms.js',
    'hive/room.js',
  ];
  for (const file of shared) {
    assert.ok(readFileSync(new URL(file, host)).equals(readFileSync(new URL(file, bridge))), file);
  }
});

function fixture(t, options) {
  const { root, remove } = directory(), sessions = [], warnings = [];
  const backend = {
    id: 'acp:test',
    descriptor: { label: 'Test' },
    open: async () => {
      let send;
      const session = {
        ref: { backendId: backend.id, sessionId: `s${sessions.length}` }, cwd: root, status: 'idle',
        capabilities: {}, history: async () => [], submitted: [],
        subscribe(fn) { send = fn; return () => {}; },
        async submit(input) {
          const turn = this.submitted.push(input.text);
          this.status = 'running';
          send([{ type: 'turn.start', turn }, { type: 'user.message', turn, id: input.clientMessageId, text: input.text }]);
          return { accepted: true };
        },
        async cancel() { return { outcome: 'confirmed' }; },
        finish() { this.status = 'idle'; send([{ type: 'turn.end', turn: this.submitted.length }]); },
        emit(events) { send(events); },
        exit() { this.status = 'disposed'; send([{ type: 'session.status', status: 'disposed' }]); },
        async dispose() {},
      };
      sessions.push(session);
      return session;
    },
  };
  const hub = new AgentHub({
    dataRoot: root,
    logger: { warn: line => warnings.push(line) },
    ...options,
    load: async () => ({
      CLAUDE_SDK_VERSION: '0.3.287',
      useClaudeSdkModule() {},
      claudeBackend: { id: 'claude', descriptor: { label: 'Claude' } },
      codexBackend: { id: 'codex', descriptor: { label: 'Codex' } },
      ACP_PRESETS: [{}],
      createAcpBackend: () => backend,
      inventory: session => session.capabilities.inventory(),
    }),
  });
  t.after(async () => { await hub.dispose(); await remove(); });
  const open = (waitForSlot = false) => hub.start({ backendId: backend.id, target: { kind: 'create', cwd: root }, waitForSlot });
  const submit = (key, text) => hub.submit(key, { text, clientMessageId: text }, 'followup');
  return { hub, open, sessions, warnings, root, submit };
}

async function lock(path) {
  if (process.platform !== 'win32') {
    renameSync(path, `${path}.saved`);
    mkdirSync(path);
    return () => { rmdirSync(path); renameSync(`${path}.saved`, path); };
  }
  const child = spawn('powershell.exe', ['-NoProfile', '-NonInteractive', '-Command',
    '$f=[IO.File]::Open($env:TEST_FILE,"Open","ReadWrite","None"); [Console]::WriteLine("locked"); [Console]::ReadLine(); $f.Dispose()'],
    { windowsHide: true, env: { ...process.env, TEST_FILE: path } });
  const exit = once(child, 'exit');
  const ready = await Promise.race([once(child.stdout, 'data'), exit]);
  assert.equal(String(ready[0]).trim(), 'locked');
  return async () => { child.stdin.end('\n'); await exit; };
}

test('a locked room journal or cursor cannot trigger attachment GC or rewrite another journal', async () => {
  const { root, remove } = directory(), hive = join(root, 'hive'), dir = join(root, 'rooms', 'room1', 'files');
  mkdirSync(hive); mkdirSync(dir, { recursive: true });
  const log = new RoomLog('local');
  const record = log.draft({ by: 'you', open: { title: 'kept' } });
  const line = JSON.stringify({ room: 'room1', record }) + '\n';
  const files = { 'rooms.jsonl': line + line, 'talk.jsonl': '{}\n\n', 'state.json': '{}' };
  for (const [name, bytes] of Object.entries(files)) writeFileSync(join(hive, name), bytes);
  writeFileSync(join(dir, 'data'), 'attachment');
  try {
    for (const name of Object.keys(files)) {
      const warnings = [], unlock = await lock(join(hive, name));
      try {
        const rooms = new Rooms({ node: new Node('local'), peers: new Peers([]), dataRoot: root, logger: { warn: line => warnings.push(line) } });
        await rooms.ready;
        await assert.rejects(rooms.open({ agents: ['a'], text: 'blocked' }), /EISDIR|EPERM|EACCES|EBUSY/);
        await rooms.dispose();
        assert.ok(warnings.some(line => line.includes(name)), warnings.join('\n'));
        assert.equal(readFileSync(join(dir, 'data'), 'utf8'), 'attachment');
      } finally { await unlock(); }
      for (const [file, bytes] of Object.entries(files)) assert.equal(readFileSync(join(hive, file), 'utf8'), bytes);
    }
  } finally { await remove(); }
});

test('room attachment cleanup ignores missing root and surfaces real directory errors', async t => {
  const { root, remove } = directory();
  t.after(remove);
  const missing = new RoomFiles(join(root, 'absent'));
  await missing.keepOnly(new Set());
  const blockedPath = join(root, 'not-a-dir');
  writeFileSync(blockedPath, 'file');
  const blocked = new RoomFiles(blockedPath);
  await assert.rejects(blocked.keepOnly(new Set()), /ENOTDIR|EINVAL|EPERM/);
});

test('automatic retirement skips a locked upload part, removes its siblings, and retries on shutdown', async t => {
  const { hub, root, open, sessions, warnings } = fixture(t);
  const key = await open();
  const part = name => join(root, '.dsh-go', 'uploads', `.${hub.putFile(key, { name, data: 'YQ==', more: true }).upload}.part`);
  const first = part('busy'), other = part('free'), unlock = await lock(first);
  try {
    sessions[0].exit();
    await until(() => warnings.some(line => /upload cleanup/.test(line)));
    assert.equal(existsSync(first), true);
    assert.equal(existsSync(other), false);
  } finally { await unlock(); }
  await hub.dispose();
  assert.equal(existsSync(first), false);
});

test('session teardown errors are reported with the session key and error code', async t => {
  const { hub, open, sessions, warnings } = fixture(t);
  const key = await open();
  sessions[0].dispose = async () => { throw Object.assign(new Error('cleanup failed'), { code: 'EBUSY' }); };
  await hub.close(key);
  assert.ok(warnings.some(line => line.includes(key) && line.includes('EBUSY')));
});

test('disposing a session via status event clears cancellation, active turn, and drops queued inputs', async t => {
  const { hub, open, sessions, submit } = fixture(t);
  const key = await open();
  const events = [];
  await submit(key, 'running');
  await submit(key, 'queued');
  const { instanceId, activeTurn } = hub.attach(key, message => events.push(...message.events ?? []));
  assert.ok(activeTurn);
  sessions[0].cancel = () => new Promise(() => {});
  void hub.cancel(key, 'user', { instanceId, turnToken: activeTurn.turnToken });
  await tick();
  // Emit session.status: disposed before session.status property flips.
  sessions[0].emit([{ type: 'session.status', status: 'disposed' }]);
  await tick();
  assert.equal(hub.liveSessions().length, 0);
  const pendingDrop = events.find(event => event.type === 'pending.changed' && event.dropped?.includes('queued'));
  assert.ok(pendingDrop, 'queued input must be reported dropped on disposal');
});

test('room commands reject on disk errors without creating phantom rooms, publishing records, or waking agents', async t => {
  const s = await stage(t, ['a'], () => 'PASS');
  const log = join(s.dataRoot, 'hive', 'rooms.jsonl');
  const hiveRoomIds = () => [...s.rooms.feedOf('hive').entries.values()].flatMap(([, body]) => (body.room ? [body.room] : []));
  const roomFeedNames = () => [...s.node.feeds.keys()].filter(name => name.startsWith('t/'));

  // Failed open must leave zero phantom rooms, zero feeds, and zero woken agents.
  mkdirSync(log);
  await assert.rejects(s.rooms.open({ agents: ['a'], text: 'start' }), /EISDIR|EPERM|EACCES/);
  await s.settle();
  assert.deepEqual(hiveRoomIds(), []);
  assert.deepEqual(roomFeedNames(), []);
  assert.equal(s.sessions.size, 0);

  // Removing the obstruction lets subsequent writes succeed cleanly.
  rmdirSync(log);
  const room = await s.rooms.open({ agents: ['a'], text: 'start' });
  await s.settle();
  assert.ok(readFileSync(log, 'utf8').includes(room));
  assert.deepEqual(hiveRoomIds(), [room]);
  assert.deepEqual(roomFeedNames(), [`t/${room}`]);

  const [key] = s.sessions.keys();
  const recordsBefore = s.room(room).all().length;
  const saidBefore = s.said(room);
  const tasksBefore = s.tasks(room);
  const turnsBefore = s.sessions.get(key).turns;
  const heardBefore = s.sessions.get(key).heard.length;

  const unlock = await lock(log);
  try {
    await Promise.all([
      s.rooms.say({ room, text: 'speak' }),
      s.rooms.add({ room, title: 'do' }),
      s.rooms.work(key, { room, add: { title: 'agent task' } }),
      s.rooms.post(key, `room/${room}`, 'agent message'),
      s.rooms.stop({ room }),
      s.rooms.work(key, { title: 'phantom room', add: [{ title: 'ghost' }] }),
    ].map(op => assert.rejects(op, /EISDIR|EPERM|EACCES|EBUSY/)));
    await s.settle();

    assert.deepEqual(hiveRoomIds(), [room], 'failed work(title) must not index a phantom room');
    assert.deepEqual(roomFeedNames(), [`t/${room}`], 'failed work(title) must not create a phantom feed');
    assert.equal(s.room(room).all().length, recordsBefore, 'failed commands must not publish records to t/<room>');
    assert.deepEqual(s.said(room), saidBefore, 'failed say/post must not appear in room transcript');
    assert.deepEqual(s.tasks(room), tasksBefore, 'failed add/work must not appear on board');
    assert.equal(s.room(room).paused, false, 'failed stop must not pause room');
    assert.equal(s.sessions.get(key).turns, turnsBefore, 'failed commands must not wake agents');
    assert.equal(s.sessions.get(key).heard.length, heardBefore, 'failed commands must not deliver wakes');
  } finally { await unlock(); }

  await s.rooms.say({ room, text: 'saved' });
  assert.ok(readFileSync(log, 'utf8').includes('saved'));
  await s.settle();
  assert.equal(s.said(room).at(-1), 'you: saved');
  assert.equal(s.sessions.get(key).turns, turnsBefore + 1);
});

function peerFixture() {
  const opened = Promise.withResolvers(), release = Promise.withResolvers(), claims = [], delivered = [];
  const driver = {
    owns: () => true, agents: async () => [{ id: 'b' }],
    describe: key => key.includes('/') ? { key, label: key, cwd: '/work' } : undefined,
    open: async () => { opened.resolve(); return release.promise; }, unclaim: key => claims.push(key),
    idle: () => true, deliver: async key => { delivered.push(key); return { accepted: true }; },
  };
  const peers = new Peers([driver]);
  const send = (to, signal) => peers.call('a/1', 'send', { to, message: 'question' }, signal);
  return { peers, send, opened, release, claims, delivered };
}

test('duplicate wait rejects without replacing the first waiter', async () => {
  const { peers, send } = peerFixture();
  await send('b/1');
  const first = peers.call('a/1', 'wait');
  await assert.rejects(peers.call('a/1', 'wait'), /already waiting/);
  peers.ended('a/1');
  assert.match(await first, /turn is over/);
});

for (const cause of ['abort', 'close', 'replace']) {
  test(`sender ${cause} during reach releases the claim and does not deliver`, async () => {
    const { peers, send, opened, release, claims, delivered } = peerFixture(), abort = new AbortController();
    const sending = send('b', abort.signal);
    await opened.promise;
    if (cause === 'abort') abort.abort();
    else if (cause === 'close') peers.gone('a/1');
    else { peers.ended('a/1'); peers.started('a/1'); }
    release.resolve('b/1');
    await assert.rejects(sending, /abort|turn is over/i);
    assert.deepEqual(claims.filter(key => key === 'b/1'), ['b/1']);
    assert.deepEqual(delivered, []);
    assert.equal(peers.expects('a/1'), false);
  });
}

test('closing a peer loan cancels an HTTP call still opening its target', async () => {
  const { root, remove } = directory(), { peers, opened, release, claims, delivered } = peerFixture();
  const server = new PeerServer(peers, root);
  try {
    const caller = await server.lend(); caller.bind('a/1');
    const endpoint = JSON.parse(readFileSync(caller.server.args[1]));
    const response = splitPost(endpoint, { tool: 'send', args: { to: 'b', message: '中文' } });
    await opened.promise;
    caller.end(); release.resolve('b/1');
    assert.equal((await response).status, 400);
    assert.deepEqual(claims, ['b/1']);
    assert.deepEqual(delivered, []);
  } finally { await server.close(); await remove(); }
});

test('stop invalidates pending opening and directed wakes even after resume', async t => {
  const s = await stage(t, ['a'], () => 'PASS'), release = Promise.withResolvers(), opened = Promise.withResolvers();
  const open = s.peers.open.bind(s.peers);
  s.peers.open = async (...args) => { opened.resolve(); await release.promise; return open(...args); };
  const room = await s.rooms.open({ agents: ['a'], text: 'old opening' });
  await opened.promise;
  await s.rooms.say({ room, to: 'a', text: 'old directed' });
  await s.rooms.stop({ room });
  await s.rooms.say({ room, to: 'a', text: 'after stop' });
  release.resolve();
  await s.settle();
  const [session] = s.sessions.values();
  assert.equal(session.heard.length, 1);
  assert.match(session.heard[0], /^The person says to you .*after stop/s);
});

test('a member address resolving across stop cannot deliver an old peer ask', async t => {
  const s = await stage(t, ['a', 'b'], () => 'PASS'), key = await s.open('a');
  const view = await s.rooms.work(key, { title: 'two', with: ['b'] });
  const room = /room\/(\w+)/.exec(view)[1];
  const opened = Promise.withResolvers(), release = Promise.withResolvers(), open = s.peers.open.bind(s.peers);
  s.peers.open = async (...args) => { opened.resolve(); await release.promise; return open(...args); };
  const sending = s.peers.call(key, 'send', { to: 'b', message: 'old ask' });
  await opened.promise;
  await s.rooms.stop({ room });
  release.resolve();
  await assert.rejects(sending, /stopped|paused/);
  await s.settle();
  assert.deepEqual(s.sessions.get('b/2').heard, []);
  assert.equal(s.peers.expects(key), false);
});

test('an old made-file check cannot finish a newly acquired task', async t => {
  const s = await stage(t, ['a'], () => 'PASS'), key = await s.open('a');
  s.peers.started(key);
  const work = args => s.rooms.work(key, args);
  const view = await work({ title: 'work', add: [{ title: 'one' }, { title: 'two' }] });
  await work({ take: idOf(view, 'one') });
  const entered = Promise.withResolvers(), release = Promise.withResolvers();
  const stat = fs.stat;
  fs.stat = async (...args) => { entered.resolve(); await release.promise; return stat(...args); };
  syncBuiltinESMExports();
  try {
    const done = work({ done: 'old result', made: ['made.txt'] });
    await entered.promise;
    await work({ drop: 'release' });
    await work({ take: idOf(view, 'two') });
    release.resolve();
    await assert.rejects(done, /task|changed|finish/);
    assert.match(await work({}), /"two": yours/);
  } finally { release.resolve(); fs.stat = stat; syncBuiltinESMExports(); }
});

test('increasing maxLive wakes an already blocked start', { timeout: 4000 }, async t => {
  const { hub, open, submit } = fixture(t, { maxLive: 1 });
  await submit(await open(), 'busy');
  const waiting = open(true);
  await tick();
  assert.equal(hub.liveSessions().length, 1);
  await hub.settings({ maxLive: 2 });
  assert.equal(await waiting, 'acp:test/s1');
});

test('budget reservations cap simultaneous sends and failed or aborted opens refund the budget', async () => {
  const { send, opened, release } = peerFixture(), abort = new AbortController();
  await assert.rejects(send('missing'), /there is no/);
  const pending = send('b', abort.signal);
  await opened.promise;
  const batch = await Promise.allSettled(Array.from({ length: 22 }, (_, i) => send(`b/${i}`)));
  assert.equal(batch.filter(row => row.status === 'fulfilled').length, 19);
  abort.abort(); release.resolve('b/new');
  await assert.rejects(pending, /abort/i);
  await send('b/new');
  await assert.rejects(send('b/last'), /20 asks/);
});

test('a stale interrupt preserves the current follow-up queue', async t => {
  const { hub, open, sessions, submit } = fixture(t), key = await open();
  await submit(key, 'old');
  const { instanceId, activeTurn } = hub.attach(key, () => {});
  sessions[0].finish();
  await submit(key, 'current'); await submit(key, 'queued');
  assert.equal((await hub.cancel(key, 'interrupt', { instanceId, turnToken: activeTurn.turnToken })).outcome, 'skipped');
  sessions[0].finish();
  await tick();
  assert.deepEqual(sessions[0].submitted, ['old', 'current', 'queued']);
});

test('concurrent peer defaults survive restart and failed writes never become visible', async t => {
  const { root, remove } = directory(); t.after(remove);
  const defaults = new PeerDefaults(root), restart = new PeerDefaults(root);
  await Promise.all(['a', 'b', 'c'].map(agent => defaults.keep({ [agent]: { model: agent } })));
  for (const agent of ['a', 'b', 'c']) assert.deepEqual(await restart.of(agent), { model: agent });
  const path = join(root, 'hive', 'defaults.json');
  rmSync(path); mkdirSync(path);
  await assert.rejects(defaults.keep({ a: { model: 'lost' } }));
  assert.deepEqual(await defaults.of('a'), { model: 'a' });
});

async function splitPost({ url, token }, data) {
  const bytes = Buffer.from(JSON.stringify(data)), split = bytes.indexOf('中') + 1;
  assert.ok(split > 0);
  const req = request(url, { method: 'POST', headers: { authorization: `Bearer ${token}` } });
  const response = once(req, 'response');
  req.write(bytes.subarray(0, split));
  await delay(25);
  req.end(bytes.subarray(split));
  const [res] = await response;
  const chunks = [];
  for await (const chunk of res) chunks.push(chunk);
  return { status: res.statusCode, ...JSON.parse(Buffer.concat(chunks).toString()) };
}

test('peer and bridge ask requests decode split UTF-8 once and enforce byte limits', async () => {
  const { root, remove } = directory(), home = process.env.DSH_HOME;
  process.env.DSH_HOME = root;
  const server = new PeerServer({ call: async (_key, _tool, args) => args.message }, root);
  let prompt;
  const bridge = createDshAsk(() => ({
    state: async () => ({ cursor: 0 }), prompt: async ({ content }) => { prompt = content[0].text; },
    wait: async () => ({ reason: 'input-required', output: { records: [] } }),
  }));
  try {
    const caller = await server.lend(); caller.bind('a/1');
    const peer = JSON.parse(readFileSync(caller.server.args[1])), ask = JSON.parse((await bridge.publish()).body);
    const text = '分块中文😀';
    assert.deepEqual(await splitPost(peer, { tool: 'send', args: { message: text } }), { status: 200, text });
    const data = { key: 'agent', sessionId: 'test', cwd: root, prompt: text };
    assert.equal((await splitPost(ask, data)).status, 200);
    assert.equal(prompt, text);
    assert.equal((await splitPost(peer, { args: { message: '中'.repeat(180000) } })).status, 413);
    assert.equal((await splitPost(ask, { ...data, prompt: '中'.repeat(90000) })).status, 413);
    caller.end();
  } finally {
    if (home === undefined) delete process.env.DSH_HOME; else process.env.DSH_HOME = home;
    await Promise.all([server.close(), bridge.close()]); await remove();
  }
});

test('saving instruction files validates project and user scopes, linked dirs, and dangling links', async t => {
  const { hub, root, open, sessions } = fixture(t), key = await open();
  const savedEnv = Object.fromEntries(['HOME', 'USERPROFILE'].map(name => [name, process.env[name]]));
  const home = join(root, 'home');
  const workspace = join(root, 'work');
  const outsideDir = join(root, 'outside');
  const outsideFile = join(outsideDir, 'secret.md');
  mkdirSync(home, { recursive: true });
  mkdirSync(workspace, { recursive: true });
  mkdirSync(outsideDir, { recursive: true });
  writeFileSync(outsideFile, 'untouched');
  process.env.HOME = home;
  process.env.USERPROFILE = home;
  t.after(() => {
    for (const [name, value] of Object.entries(savedEnv)) {
      if (value === undefined) delete process.env[name]; else process.env[name] = value;
    }
  });

  sessions[0].cwd = workspace;

  // Linked parent directories (junctions on Windows, dir symlinks on POSIX) work without elevation.
  const projRealDir = join(workspace, 'real-claude');
  const projLinkDir = join(workspace, '.claude');
  const projFile = join(projRealDir, 'CLAUDE.md');
  const projViaLink = join(projLinkDir, 'CLAUDE.md');
  mkdirSync(projRealDir, { recursive: true });
  writeFileSync(projFile, 'project-before');
  symlinkSync(projRealDir, projLinkDir, DIR_LINK_TYPE);

  const projEscapeDir = join(workspace, 'escape');
  const projEscapeFile = join(projEscapeDir, 'secret.md');
  symlinkSync(outsideDir, projEscapeDir, DIR_LINK_TYPE);

  const dotfilesDir = join(home, 'dotfiles', 'claude');
  const userLinkDir = join(home, '.claude');
  const userRealFile = join(dotfilesDir, 'CLAUDE.md');
  const userViaLink = join(userLinkDir, 'CLAUDE.md');
  mkdirSync(dotfilesDir, { recursive: true });
  writeFileSync(userRealFile, 'user-before');
  symlinkSync(dotfilesDir, userLinkDir, DIR_LINK_TYPE);

  const userEscapeDir = join(home, '.escape');
  const userEscapeFile = join(userEscapeDir, 'secret.md');
  symlinkSync(outsideDir, userEscapeDir, DIR_LINK_TYPE);

  // Dangling link and non-regular link target at file path (via directory junction/dir symlink).
  const goneTarget = join(workspace, 'gone-target');
  const danglingLink = join(workspace, 'DANGLING.md');
  mkdirSync(goneTarget);
  symlinkSync(goneTarget, danglingLink, DIR_LINK_TYPE);
  rmdirSync(goneTarget);

  const dirTarget = join(workspace, 'dir-target');
  const dirLinkFile = join(workspace, 'DIRLINK.md');
  mkdirSync(dirTarget);
  symlinkSync(dirTarget, dirLinkFile, DIR_LINK_TYPE);

  sessions[0].capabilities.inventory = async () => ({
    instructionFiles: [
      { path: projViaLink, scope: 'project' },
      { path: projEscapeFile, scope: 'project' },
      { path: userViaLink, scope: 'user' },
      { path: userEscapeFile, scope: 'user' },
      { path: danglingLink, scope: 'project' },
      { path: dirLinkFile, scope: 'project' },
    ],
  });
  await hub.inventory(key);

  hub.saveInstructionFile(key, projViaLink, 'project-saved');
  assert.equal(readFileSync(projFile, 'utf8'), 'project-saved');

  assert.throws(() => hub.saveInstructionFile(key, projEscapeFile, 'wrong'), /outside/);
  assert.equal(readFileSync(outsideFile, 'utf8'), 'untouched');

  hub.saveInstructionFile(key, userViaLink, 'user-saved');
  assert.equal(readFileSync(userRealFile, 'utf8'), 'user-saved');

  assert.throws(() => hub.saveInstructionFile(key, userEscapeFile, 'wrong'), /outside/);
  assert.equal(readFileSync(outsideFile, 'utf8'), 'untouched');

  assert.throws(() => hub.saveInstructionFile(key, danglingLink, 'broken'), /does not exist/);
  assert.throws(() => hub.saveInstructionFile(key, dirLinkFile, 'dir'), /not a regular file/);

  // Direct file symlink coverage whenever the OS permits unprivileged file symlinks.
  if (canCreateFileSymlink(root)) {
    const nestedDir = join(workspace, 'nested');
    const targetInWorkspace = join(workspace, 'AGENTS.md');
    const projFileLink = join(nestedDir, 'CLAUDE.md');
    mkdirSync(nestedDir, { recursive: true });
    writeFileSync(targetInWorkspace, 'before');
    symlinkSync('../AGENTS.md', projFileLink, 'file');

    const userDotfileTarget = join(home, 'dotfiles', 'USER.md');
    const userDotfileLink = join(home, '.codex', 'AGENTS.md');
    mkdirSync(join(home, '.codex'), { recursive: true });
    writeFileSync(userDotfileTarget, 'user-dotfile-before');
    symlinkSync(userDotfileTarget, userDotfileLink, 'file');

    const brokenFileLink = join(workspace, 'BROKEN.md');
    symlinkSync(join(workspace, 'missing.md'), brokenFileLink, 'file');

    const unlistedTarget = join(workspace, 'package.json');
    const unlistedLink = join(workspace, 'UNLISTED.md');
    writeFileSync(unlistedTarget, 'untouched');
    symlinkSync(unlistedTarget, unlistedLink, 'file');

    sessions[0].capabilities.inventory = async () => ({
      instructionFiles: [
        { path: projFileLink, scope: 'project' },
        { path: targetInWorkspace, scope: 'project' },
        { path: unlistedLink, scope: 'project' },
        { path: userDotfileLink, scope: 'user' },
        { path: brokenFileLink, scope: 'project' },
      ],
    });
    await hub.inventory(key);

    hub.saveInstructionFile(key, projFileLink, 'saved-project-symlink');
    assert.ok(lstatSync(projFileLink).isSymbolicLink());
    assert.equal(readFileSync(targetInWorkspace, 'utf8'), 'saved-project-symlink');

    assert.throws(() => hub.saveInstructionFile(key, unlistedLink, 'overwrite'), /not a listed instruction file/);
    assert.ok(lstatSync(unlistedLink).isSymbolicLink());
    assert.equal(readFileSync(unlistedTarget, 'utf8'), 'untouched');

    rmSync(projFileLink);
    symlinkSync(outsideFile, projFileLink, 'file');
    assert.throws(() => hub.saveInstructionFile(key, projFileLink, 'wrong'), /outside/);
    assert.ok(lstatSync(projFileLink).isSymbolicLink());
    assert.equal(readFileSync(outsideFile, 'utf8'), 'untouched');

    hub.saveInstructionFile(key, userDotfileLink, 'saved-user-symlink');
    assert.ok(lstatSync(userDotfileLink).isSymbolicLink());
    assert.equal(readFileSync(userDotfileTarget, 'utf8'), 'saved-user-symlink');

    rmSync(userDotfileLink);
    symlinkSync(outsideFile, userDotfileLink, 'file');
    assert.throws(() => hub.saveInstructionFile(key, userDotfileLink, 'wrong'), /outside/);
    assert.ok(lstatSync(userDotfileLink).isSymbolicLink());
    assert.equal(readFileSync(outsideFile, 'utf8'), 'untouched');

    assert.throws(() => hub.saveInstructionFile(key, brokenFileLink, 'broken'), /does not exist/);
  }

  // Standalone writeInstructionFile also rejects outside targets when called with default options.
  assert.throws(() => writeInstructionFile(projEscapeFile, 'direct', { cwd: workspace, scope: 'project' }), /outside/);
});

test('install timeout terminates a stuck package manager and each install gets its own deadline', { timeout: 20000 }, async t => {
  const { root, hub } = fixture(t, { installTimeoutMs: 2500 });
  const node = join(root, 'bin', process.platform === 'win32' ? 'node.exe' : 'node');
  const cli = join(root, 'lib', 'node_modules', 'npm', 'bin'), record = join(root, 'managers');
  mkdirSync(join(root, 'bin')); mkdirSync(cli, { recursive: true });
  cloneNodeBinary(node);
  writeFileSync(join(cli, 'npm-cli.js'), `
    if (process.argv[2] === 'config') { console.log('undefined'); return; }
    require('node:fs').appendFileSync(${JSON.stringify(record)}, process.pid + '\\n');
    process.on('SIGTERM', () => {});
    setInterval(() => { if (!require('node:fs').existsSync(__filename)) process.exit(); }, 100);
  `);
  const realNode = process.execPath;
  try {
    process.execPath = node;
    for (let n = 1; n <= 2; n++) {
      const result = await hub.install('codex');
      assert.equal(result.ok, false);
      assert.match(result.tail.join('\n'), /timed out/);
      const pids = readFileSync(record, 'utf8').trim().split('\n').map(Number);
      assert.equal(pids.length, n);
      assert.ok(!pids.some(alive));
    }
  } finally { process.execPath = realNode; }
});

test('Claude SDK install timeout rewrites the final diagnostic cleanly without crashing', { timeout: 20000 }, async t => {
  const { root, hub } = fixture(t, { installTimeoutMs: 2500 });
  const node = join(root, 'bin', process.platform === 'win32' ? 'node.exe' : 'node');
  const cli = join(root, 'lib', 'node_modules', 'npm', 'bin');
  mkdirSync(join(root, 'bin')); mkdirSync(cli, { recursive: true });
  cloneNodeBinary(node);
  writeFileSync(join(cli, 'npm-cli.js'), `
    if (process.argv[2] === 'config') { console.log('undefined'); return; }
    process.on('SIGTERM', () => {});
    setInterval(() => { if (!require('node:fs').existsSync(__filename)) process.exit(); }, 100);
  `);
  const realNode = process.execPath;
  try {
    process.execPath = node;
    const result = await hub.install('claude');
    assert.equal(result.ok, false);
    assert.equal(result.tail.at(-1), 'SDK installation timed out.');
  } finally { process.execPath = realNode; }
});

test('Windows package-manager abort falls back when SystemRoot is unset and reaps child trees', { skip: process.platform !== 'win32', timeout: 10000 }, async t => {
  const { root, remove } = directory();
  t.after(remove);
  const pidFile = join(root, 'pids.json');
  const script = join(root, 'hang.cjs');
  writeFileSync(script, `
    const fs = require('node:fs');
    const cp = require('node:child_process');
    const hold = 'setInterval(() => { if (!require("node:fs").existsSync(process.env.HOLD_FILE)) process.exit(); }, 100)';
    const child = cp.spawn(process.execPath, ['-e', hold], { stdio: 'ignore', windowsHide: true, env: { ...process.env, HOLD_FILE: __filename } });
    fs.writeFileSync(${JSON.stringify(pidFile)}, JSON.stringify([process.pid, child.pid]));
    console.log('ready');
    setInterval(() => { if (!fs.existsSync(__filename)) process.exit(); }, 100);
  `);
  const abort = new AbortController();
  const savedSystemRoot = process.env.SystemRoot;
  try {
    const running = runManager({ name: 'npm', file: process.execPath, args: [] }, [script], {
      cwd: root,
      signal: abort.signal,
      onLine: line => {
        if (line === 'ready') {
          delete process.env.SystemRoot;
          abort.abort();
        }
      },
    });
    await running;
    const pids = JSON.parse(readFileSync(pidFile, 'utf8'));
    assert.equal(pids.length, 2);
    await until(() => !pids.some(alive));
  } finally {
    if (savedSystemRoot === undefined) delete process.env.SystemRoot;
    else process.env.SystemRoot = savedSystemRoot;
    await fs.rm(script, { force: true, maxRetries: 10, retryDelay: 100 });
  }
});

test('restored room feed bounds ordinary chat without losing competing task branches', async t => {
  const { root, remove } = directory(), log = new RoomLog('writer'), id = 'test';
  const put = body => { const record = log.draft({ by: 'a', ...body }); log.know(record); return record.id; };
  put({ open: { title: 'long' } });
  const on = put({ add: { id: 't1', title: 'build' } });
  put({ task: 't1', on, change: { state: 'done', result: 'one' } });
  put({ task: 't1', on, change: { state: 'done', result: 'two' } });
  for (let i = 0; i < 800; i++) put({ say: `chat ${i}`, to: [] });
  mkdirSync(join(root, 'hive'));
  writeFileSync(join(root, 'hive', 'rooms.jsonl'), log.all().map(record => JSON.stringify({ room: id, record }) + '\n').join(''));
  const node = new Node('local'), rooms = new Rooms({ node, peers: new Peers([]), dataRoot: root });
  t.after(async () => { await rooms.dispose(); await remove(); });
  await rooms.ready;
  const replay = new RoomLog('reader');
  for (const [, record] of node.feed(`t/${id}`).entries.values()) replay.know(record);
  assert.deepEqual(replay.board(), log.board());
  assert.equal(replay.about.title, 'long');
  assert.equal(replay.all().filter(row => row.say).length, 500);
  assert.equal(replay.all().at(-1).say, 'chat 799');
});

test('forgetting a neighbour drops backlog without resetting the feed cursor of the same boot', async t => {
  const a = new Node('A'), heard = [], b = new Node('B', { onMessage: (_, body) => heard.push(body) });
  const neighbours = new Neighbours({ node: a, rooms: { self: 'local', reachChanged() {} }, peers: { lost() {} } });
  t.after(() => neighbours.dispose());
  b.feed('hive').append({ here: { id: 'remote', name: 'desk' } });
  b.listen('A');
  function connect() {
    const left = a.link('B', frame => queueMicrotask(() => right.receive(frame)));
    const right = b.link('A', frame => queueMicrotask(() => left.receive(frame)));
    return () => { left.down(); right.down(); };
  }
  const cut = connect();
  a.send('B', 'one'); await tick();
  assert.deepEqual(heard, ['one']);
  t.mock.timers.enable({ apis: ['setTimeout'] });
  cut();
  a.send('B', 'backlog');
  t.mock.timers.tick(30 * 60_000);
  assert.equal(neighbours.nodeOf('remote'), undefined);
  connect(); a.send('B', 'new'); await tick();
  assert.deepEqual(heard, ['one', 'new']);
  assert.equal(a.feed('to/B').floor, 3);
});

test('Rooms.dispose stops post-dispose patrols, wakes, and appends while flushing in-flight writes', async t => {
  let tookTask, releaseTurn;
  const taken = new Promise(resolve => { tookTask = resolve; });
  const hold = new Promise(resolve => { releaseTurn = resolve; });
  t.after(() => releaseTurn());
  const s1 = await stage(t, ['a'], async ({ text, call }) => {
    if (/opened a room/.test(text)) {
      const view = await call('work', { add: [{ title: 'keep doing', for: 'a' }] });
      const taskId = idOf(view, 'keep doing');
      await call('work', { take: taskId });
      tookTask(taskId);
      await hold;
      return 'late finish';
    }
    return 'PASS';
  });
  const roomId = await s1.rooms.open({ agents: ['a'], cwd: '/work', text: 'dispose guard' });
  const taskId = await taken;
  await until(() => s1.room(roomId).board().get(taskId)?.state === 'doing');
  await s1.rooms.dispose();
  // Finishing the in-flight turn after dispose must not patrol, wake, or append `open` to rooms.jsonl.
  releaseTurn();
  await delay(50);
  await assert.rejects(s1.rooms.add({ room: roomId, title: 'after dispose' }), /rooms are closed/);
  const turns = [...s1.sessions.values()].reduce((n, s) => n + s.turns, 0);
  assert.equal(turns, 1);

  const s2 = await stage(t, ['a'], async () => 'PASS', s1.dataRoot);
  assert.equal(s2.room(roomId).board().get(taskId)?.state, 'doing');
});

test('work accepts combined take, done, and made in one call', async t => {
  const { root, remove } = directory();
  t.after(remove);
  writeFileSync(join(root, 'report.md'), '# Report\n');
  let finished;
  const donePromise = new Promise(resolve => { finished = resolve; });
  const s = await stage(t, ['a'], async ({ text, call }) => {
    if (/opened a room/.test(text)) {
      const view = await call('work', { add: [{ title: 'ship report', for: 'a' }] });
      const taskId = idOf(view, 'ship report');
      await call('work', { take: taskId, done: 'Report complete', made: ['report.md'] });
      finished(taskId);
      return 'done';
    }
    return 'PASS';
  });
  const roomId = await s.rooms.open({ agents: ['a'], cwd: root, text: 'one-shot work' });
  const taskId = await donePromise;
  await until(() => s.room(roomId).board().get(taskId)?.state === 'done');
  const task = s.room(roomId).board().get(taskId);
  assert.equal(task.result, 'Report complete');
  assert.deepEqual(task.made.map(each => each.path), ['report.md']);
});

test('reassignment stays committed when the current owner emits plan updates during the journal append', async t => {
  let took, releaseTurn;
  const taken = new Promise(resolve => { took = resolve; });
  const hold = new Promise(resolve => { releaseTurn = resolve; });
  t.after(() => releaseTurn());
  const s1 = await stage(t, ['a', 'b'], async ({ agent, key, text, call }) => {
    if (agent === 'a' && /opened a room/.test(text)) {
      const view = await call('work', { add: [{ title: 'move me', for: 'a' }] });
      const taskId = idOf(view, 'move me');
      await call('work', { take: taskId });
      took({ taskId, key });
      await hold;
      return 'done';
    }
    return 'PASS';
  });
  const roomId = await s1.rooms.open({ agents: ['a', 'b'], cwd: '/work', text: 'reassign race' });
  const { taskId, key } = await taken;
  await until(() => s1.room(roomId).board().get(taskId)?.who === 'a');
  const reassign = s1.rooms.assign({ room: roomId, task: taskId, to: 'b' });
  // Emit two competing plan updates while the reassignment transaction is awaiting disk append.
  s1.rooms.planned(key, [{ content: 'step 1', status: 'in_progress' }, { content: 'step 2', status: 'pending' }]);
  s1.rooms.planned(key, [{ content: 'step 1', status: 'completed' }, { content: 'step 2', status: 'in_progress' }]);
  await reassign;
  assert.equal(s1.room(roomId).board().get(taskId)?.who, 'b');
  await s1.rooms.dispose();

  const s2 = await stage(t, ['a', 'b'], async () => 'PASS', s1.dataRoot);
  assert.equal(s2.room(roomId).board().get(taskId)?.who, 'b');
});

test('an uncommitted partial multi-row room batch never resurrects an incomplete room after restart', async t => {
  const { root, remove } = directory();
  t.after(remove);
  const s1 = await stage(t, ['a'], async () => 'PASS', root);
  const keptId = await s1.rooms.open({ agents: ['a'], cwd: '/work', text: 'kept room' });
  await s1.rooms.dispose();

  const journal = join(root, 'hive', 'rooms.jsonl');
  const log = new RoomLog('local');
  // Simulate ENOSPC writing the first row (header) of a multi-row transaction without its commit sentinel,
  // followed by a later complete command before restart.
  const partialRow = JSON.stringify({ room: 'phantom', record: log.draft({ by: 'you', open: { title: 'phantom' } }), tx: 'abortedtx' });
  writeFileSync(journal, `${readFileSync(journal, 'utf8')}${partialRow}\n`);

  const s2 = await stage(t, ['a'], async () => 'PASS', root);
  await s2.rooms.add({ room: keptId, title: 'after crash' });
  await s2.rooms.dispose();

  const s3 = await stage(t, ['a'], async () => 'PASS', root);
  assert.ok(s3.room(keptId).about);
  assert.equal(s3.room('phantom').about, undefined);
  assert.equal(s3.room('phantom').all().length, 0);
});

test('setSeatMode still applies the stricter mode when a seat finishes opening during persistence', async t => {
  const { root, remove } = directory();
  t.after(remove);
  let resolveOpen;
  const openGate = new Promise(resolve => { resolveOpen = resolve; });
  const modes = [];
  const peers = {
    around: async () => ({ agents: [{ id: 'a', label: 'a' }] }),
    folder: cwd => cwd,
    describe: () => ({ cwd: '/work' }),
    expects: () => false,
    busy: () => false,
    free: () => true,
    open: async (_agent, _cwd, _handle, _onLost, opts) => {
      modes.push(['open', opts?.mode ?? null]);
      await openGate;
      return 'live-key-1';
    },
    setMode: async (key, mode) => { modes.push(['setMode', key, mode]); },
    send: async () => ({}),
    close: async () => {},
  };
  const node = new Node('local');
  const rooms = new Rooms({ node, peers, dataRoot: root });
  t.after(() => rooms.dispose());
  await rooms.ready;
  const roomId = await rooms.open({ agents: ['a'], cwd: '/work', text: 'permission race' });
  // Wait until seat 'a' has entered peers.open() (before seat.key is bound).
  await until(() => modes.length === 1);
  const changing = rooms.setSeatMode({ room: roomId, seat: 'a', mode: 'read-only' });
  // Complete peers.open() while setSeatMode's #transact is still persisting on disk.
  resolveOpen();
  await changing;
  assert.ok(modes.some(entry => entry[0] === 'setMode' && entry[1] === 'live-key-1' && entry[2] === 'read-only'), JSON.stringify(modes));
});
