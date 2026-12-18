// What a hub adds for its agents to take part together: DSH as an agent of its own where
// DSH does not run the host, and sessions that start as the person's own new ones do.
import assert from 'node:assert/strict';
import { mkdtempSync, rmSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { test } from 'node:test';
import { AgentHub } from '../agent-host/lib/agents/hub.js';

function fakeModule() {
  const set = []; let next = 0;
  const backend = (id, label) => ({
    id, descriptor: { label }, detect: async () => ({ installed: true, auth: 'ok', version: '1.0.0' }),
    async open(target) {
      const listeners = new Set(), sessionId = target.kind === 'resume' ? target.sessionId : `s${++next}`;
      return {
        ref: { backendId: id, sessionId }, cwd: target.cwd, status: 'idle',
        capabilities: {
          native: {},
          models: { list: async () => [], current: () => ({ model: 'm0' }), set: async ({ model }) => { if (model === 'gone') throw new Error('no such model'); set.push([id, 'model', model]); return { kind: 'switched' }; } },
          modes: { list: () => [], current: () => 'default', set: async mode => { set.push([id, 'mode', mode]); } },
          effort: { levels: () => [], current: () => null, set: async effort => { set.push([id, 'effort', effort]); } },
        },
        history: async () => [], subscribe(listener) { listeners.add(listener); return () => listeners.delete(listener); },
        submit: async () => ({ accepted: true }), cancel: async () => ({ outcome: 'confirmed' }), dispose: async () => {},
      };
    },
  });
  return { set, module: { claudeBackend: backend('claude', 'Claude Code'), codexBackend: backend('codex', 'Codex'), ACP_PRESETS: [], createAcpBackend: spec => backend(`acp:${spec.key}`, spec.label), useClaudeSdkModule() {}, closeAllCodexHubs() {} } };
}

const hubs = t => {
  const dataRoot = mkdtempSync(join(tmpdir(), 'agent-peer-hub-'));
  const all = []; t.after(async () => { for (const hub of all) await hub.dispose().catch(() => {}); rmSync(dataRoot, { recursive: true, force: true, maxRetries: 5, retryDelay: 100 }); });
  return (fake, options) => { const hub = new AgentHub({ dataRoot, load: async () => fake.module, ...options }); all.push(hub); return hub; };
};

test('DSH takes part by its own command, unless the host is DSH', async t => {
  const hub = hubs(t), ids = async options => (await hub(fakeModule(), options).list()).map(({ id }) => id);
  assert.deepEqual(await ids({ peers: [] }), ['claude', 'codex', 'acp:dsh']);
  const driver = { owns: key => key.startsWith('dsh/'), agents: async () => [], sessions: () => [] };
  assert.deepEqual(await ids({ peers: [driver] }), ['claude', 'codex']);
  assert.deepEqual(await ids({}), ['claude', 'codex'], 'nobody to take part with');
});

test("sessions agents open for each other start with the person's picks, also after a restart", async t => {
  const hub = hubs(t), fake = fakeModule(), warned = [];
  const first = hub(fake, { peers: [], logger: { warn: line => warned.push(line) } });
  await first.keepPeerDefaults({ claude: { model: 'opus', mode: 'acceptEdits', effort: '' }, codex: { model: 'gone', effort: 'high', other: 1 }, odd: null });
  await first.peers.open('claude', '/w'); await first.peers.open('codex', '/w');
  assert.deepEqual(fake.set, [['claude', 'model', 'opus'], ['claude', 'mode', 'acceptEdits'], ['codex', 'effort', 'high']]);
  assert.match(warned.join(), /codex\/s2 did not take its usual model \(no such model\)/);
  await first.keepPeerDefaults({ codex: {} });
  await first.dispose();

  fake.set.length = 0;
  const second = hub(fake, { peers: [] });
  await second.peers.open('claude', '/w', 'claude/kept'); // one it had: it keeps what it was set to
  await second.peers.open('claude', '/w'); await second.peers.open('codex', '/w');
  assert.deepEqual(fake.set, [['claude', 'model', 'opus'], ['claude', 'mode', 'acceptEdits']]);
});

test('an evicted acp:agy/<uuid> session remains readable and resumable by address via peers', async t => {
  const events = new Map(), sessions = new Map(), resumedTargets = [], submitted = [];
  let next = 0;
  const backend = (id, label, { preview } = {}) => ({
    id, descriptor: { label }, detect: async () => ({ installed: true, auth: 'ok', version: '1.0.0' }),
    ...(preview ? { catalog: { preview } } : {}),
    async open(target) {
      const listeners = new Set();
      if (target.kind === 'resume') {
        resumedTargets.push([id, target.sessionId, target.cwd]);
        if (!events.has(`${id}/${target.sessionId}`)) throw new Error('session not found');
      }
      const sessionId = target.kind === 'resume' ? target.sessionId : `uuid-${++next}`;
      const key = `${id}/${sessionId}`;
      if (!events.has(key)) events.set(key, []);
      const session = {
        ref: { backendId: id, sessionId }, cwd: target.cwd, status: 'idle',
        capabilities: { native: {} },
        history: async () => events.get(key),
        subscribe(listener) { listeners.add(listener); return () => listeners.delete(listener); },
        submit: async input => {
          submitted.push([key, input.text]);
          const batch = [
            { type: 'turn.start', turn: 1 },
            { type: 'user.message', id: input.clientMessageId, text: input.text },
            { type: 'assistant.message', anchor: `a-${submitted.length}`, blocks: [{ type: 'text', text: `reply from ${key}` }] },
            { type: 'turn.end', turn: 1, reason: { kind: 'completed' } },
          ];
          events.get(key).push(...batch);
          setImmediate(() => { for (const listener of listeners) listener(batch); });
          return { accepted: true };
        },
        cancel: async () => ({ outcome: 'confirmed' }),
        dispose: async () => {},
      };
      sessions.set(key, session);
      return session;
    },
  });
  const module = {
    claudeBackend: backend('claude', 'Claude Code', {
      preview: async sessionId => sessionId === 'disk-only' ? { events: [{ type: 'user.message', id: 'u1', text: 'from disk' }], hasEarlier: false } : undefined,
    }),
    codexBackend: backend('codex', 'Codex'),
    ACP_PRESETS: [{ key: 'agy', label: 'Antigravity' }],
    createAcpBackend: spec => backend(`acp:${spec.key}`, spec.label),
    useClaudeSdkModule() {}, closeAllCodexHubs() {},
  };
  const hub = hubs(t)({ module }, { peers: [], maxLive: 2 });
  const agy = await hub.start({ backendId: 'acp:agy', target: { kind: 'create', cwd: '/proj-a' } });
  await hub.submit(agy, { text: 'initial check', clientMessageId: 'c1' }, 'turn');
  await new Promise(resolve => setImmediate(resolve));
  const dsh = await hub.start({ backendId: 'acp:dsh', target: { kind: 'create', cwd: '/proj-b' } });
  // Listed while live, then evicted from #live when codex takes the 2nd slot while dsh is running its turn.
  sessions.get(dsh).status = 'running';
  assert.match(await hub.peers.call(dsh, 'peers'), new RegExp(`- ${agy}: Antigravity`));
  await hub.start({ backendId: 'codex', target: { kind: 'create', cwd: '/proj-c' } });
  assert.equal(hub.liveSessions().some(session => session.key === agy), false, 'agy was evicted by maxLive');

  assert.match(await hub.peers.call(dsh, 'read', { from: agy }), /#c1 asked: initial check\n\n#a-1 said: reply from acp:agy\/uuid-1/);
  assert.match(await hub.peers.call(dsh, 'send', { to: agy, message: 'ping evicted agy' }), new RegExp(`is with Antigravity \\(${agy}\\)`));
  assert.match(await hub.peers.call(dsh, 'wait'), /reply from acp:agy\/uuid-1/);
  assert.deepEqual(resumedTargets, [['acp:agy', 'uuid-1', '/proj-a']], 'resumes in the evicted session original cwd, not caller cwd');
  // Claude saved-only session falls back to catalog.preview without starting a live process.
  assert.equal(await hub.peers.call(dsh, 'read', { from: 'claude/disk-only' }), '#u1 asked: from disk');
  await assert.rejects(hub.peers.call(dsh, 'read', { from: 'acp:agy/never-existed' }), /there is no conversation acp:agy\/never-existed/);
});

test('maxLive=2 completes a 4-seat each:true room without too-many-sessions or trouble', async t => {
  const events = new Map();
  let next = 0, maxSeenLive = 0;
  let hub;
  const makeBackend = (id, label) => ({
    id, descriptor: { label }, detect: async () => ({ installed: true, auth: 'ok', version: '1.0.0' }),
    async open(target) {
      const listeners = new Set();
      const sessionId = target.kind === 'resume' ? target.sessionId : `s${++next}`;
      const key = `${id}/${sessionId}`;
      if (!events.has(key)) events.set(key, []);
      const session = {
        ref: { backendId: id, sessionId }, cwd: target.cwd, status: 'idle',
        capabilities: { native: {} },
        history: async () => events.get(key),
        subscribe(listener) { listeners.add(listener); return () => listeners.delete(listener); },
        submit: async input => {
          session.status = 'running';
          maxSeenLive = Math.max(maxSeenLive, hub.liveSessions().length);
          const emit = batch => { events.get(key).push(...batch); for (const listener of listeners) listener(batch); };
          emit([{ type: 'turn.start', turn: 1 }, { type: 'user.message', id: input.clientMessageId, text: input.text }]);
          setTimeout(async () => {
            try {
              let reply = `summary from ${key}`;
              if (/Finish with work \(done\)/.test(input.text)) {
                await hub.peers.call(key, 'work', { done: `answer from ${id}` });
                reply = `finished ${id}`;
              }
              session.status = 'idle';
              emit([
                { type: 'assistant.message', anchor: `m-${Date.now()}-${Math.random()}`, blocks: [{ type: 'text', text: reply }] },
                { type: 'turn.end', turn: 1, reason: { kind: 'completed' } },
              ]);
            } catch (error) {
              session.status = 'idle';
              emit([{ type: 'turn.end', turn: 1, reason: { kind: 'failed', message: error.message } }]);
            }
          }, 15);
          return { accepted: true };
        },
        cancel: async () => ({ outcome: 'confirmed' }),
        dispose: async () => { session.status = 'disposed'; },
      };
      return session;
    },
  });
  const module = {
    claudeBackend: makeBackend('claude', 'Claude'),
    codexBackend: makeBackend('codex', 'Codex'),
    ACP_PRESETS: [{ key: 'a', label: 'A' }, { key: 'b', label: 'B' }],
    createAcpBackend: spec => makeBackend(`acp:${spec.key}`, spec.label),
    useClaudeSdkModule() {}, closeAllCodexHubs() {},
  };
  hub = hubs(t)({ module }, { peers: [], maxLive: 2 });
  const roomId = await hub.rooms.open({
    title: 'Four on two slots',
    agents: ['claude', 'codex', 'acp:a', 'acp:b'],
    each: true,
    cwd: '/work',
    text: 'Give your independent view',
  });
  const readLog = () => {
    const records = [...hub.node.feed(`t/${roomId}`).entries.values()].map(([, r]) => r);
    return records;
  };
  for (let i = 0; i < 300; i++) {
    const records = readLog();
    if (records.some(r => r.finished === 4)) break;
    await new Promise(resolve => setTimeout(resolve, 15));
  }
  const records = readLog();
  assert.equal(records.filter(r => r.trouble).length, 0, `unexpected trouble: ${JSON.stringify(records.filter(r => r.trouble))}`);
  assert.ok(records.some(r => r.finished === 4), 'all 4 independent answers completed and synthesized');
  assert.ok(maxSeenLive <= 2, `never exceeded maxLive=2 (saw ${maxSeenLive})`);
});

test('maxLive=2 parks idle A for 3-hop A -> B -> C and resumes A, while failing fast if all slots block in wait()', async t => {
  const events = new Map(), heard = new Map();
  let next = 0, hub;
  const makeBackend = (id, label, run) => ({
    id, descriptor: { label }, detect: async () => ({ installed: true, auth: 'ok', version: '1.0.0' }),
    async open(target) {
      const listeners = new Set();
      const sessionId = target.kind === 'resume' ? target.sessionId : `s${++next}`;
      const key = `${id}/${sessionId}`;
      if (!events.has(key)) events.set(key, []);
      if (!heard.has(key)) heard.set(key, []);
      const session = {
        ref: { backendId: id, sessionId }, cwd: target.cwd, status: 'idle',
        capabilities: { native: {} },
        history: async () => events.get(key),
        subscribe(listener) { listeners.add(listener); return () => listeners.delete(listener); },
        submit: async input => {
          session.status = 'running';
          heard.get(key).push(input.text);
          const emit = batch => { events.get(key).push(...batch); for (const listener of listeners) listener(batch); };
          emit([{ type: 'turn.start', turn: 1 }, { type: 'user.message', id: input.clientMessageId, text: input.text }]);
          setImmediate(async () => {
            try {
              const reply = await run(key, input.text);
              session.status = 'idle';
              emit([
                { type: 'assistant.message', anchor: `m-${Math.random()}`, blocks: [{ type: 'text', text: reply }] },
                { type: 'turn.end', turn: 1, reason: { kind: 'completed' } },
              ]);
            } catch (error) {
              session.status = 'idle';
              emit([{ type: 'turn.end', turn: 1, reason: { kind: 'failed', message: error.message } }]);
            }
          });
          return { accepted: true };
        },
        cancel: async () => ({ outcome: 'confirmed' }),
        dispose: async () => { session.status = 'disposed'; },
      };
      return session;
    },
  });

  // Part 1: A asks B and ends its turn (parkable); B asks C -> hub parks A, opens C, then resumes A with B's answer.
  let aGotAnswer;
  const aDone = new Promise(resolve => { aGotAnswer = resolve; });
  const module1 = {
    claudeBackend: makeBackend('claude', 'Claude', async (key, text) => {
      if (text === 'start-3hop') {
        await hub.peers.call(key, 'send', { to: 'codex', message: 'ask B' });
        return 'A ended turn (parkable)';
      }
      if (/from C via B/.test(text)) aGotAnswer(text);
      return 'A received final answer';
    }),
    codexBackend: makeBackend('codex', 'Codex', async (key, text) => {
      if (/ask B/.test(text)) {
        // Wait briefly so A's turn finishes and A becomes parkable.
        await new Promise(resolve => setTimeout(resolve, 25));
        await hub.peers.call(key, 'send', { to: 'acp:c', message: 'ask C' });
        const reply = await hub.peers.call(key, 'wait');
        assert.match(reply, /answer from C/);
        return 'from C via B';
      }
      return 'ok';
    }),
    ACP_PRESETS: [{ key: 'c', label: 'C' }],
    createAcpBackend: spec => makeBackend(`acp:${spec.key}`, spec.label, async () => 'answer from C'),
    useClaudeSdkModule() {}, closeAllCodexHubs() {},
  };
  hub = hubs(t)({ module: module1 }, { peers: [], maxLive: 2 });
  const aKey = await hub.start({ backendId: 'claude', target: { kind: 'create', cwd: '/work' } });
  await hub.submit(aKey, { text: 'start-3hop', clientMessageId: 'start-1' }, 'turn');
  const finalA = await Promise.race([aDone, new Promise((_, reject) => setTimeout(() => reject(new Error('3-hop timed out')), 4000))]);
  assert.match(finalA, /from C via B/);

  // Part 2: A blocks inside wait() (occupies slot 1), B (slot 2) tries to open C -> fails fast with too-many-sessions.
  let bError;
  let bDoneResolve;
  const bDone = new Promise(resolve => { bDoneResolve = resolve; });
  const module2 = {
    claudeBackend: makeBackend('claude', 'Claude', async (key, text) => {
      if (text === 'block-wait') {
        await hub.peers.call(key, 'send', { to: 'codex', message: 'try open C' });
        return await hub.peers.call(key, 'wait');
      }
      return 'ok';
    }),
    codexBackend: makeBackend('codex', 'Codex', async key => {
      await new Promise(resolve => setTimeout(resolve, 25));
      try { await hub.peers.call(key, 'send', { to: 'acp:c', message: 'need slot' }); }
      catch (error) { bError = error; }
      bDoneResolve();
      return 'could not open C';
    }),
    ACP_PRESETS: [{ key: 'c', label: 'C' }],
    createAcpBackend: spec => makeBackend(`acp:${spec.key}`, spec.label, async () => 'never'),
    useClaudeSdkModule() {}, closeAllCodexHubs() {},
  };
  hub = hubs(t)({ module: module2 }, { peers: [], maxLive: 2 });
  const a2 = await hub.start({ backendId: 'claude', target: { kind: 'create', cwd: '/work' } });
  await hub.submit(a2, { text: 'block-wait', clientMessageId: 'blk-1' }, 'turn');
  await Promise.race([bDone, new Promise((_, reject) => setTimeout(() => reject(new Error('deadlocked instead of failing fast')), 3000))]);
  assert.match(bError?.message ?? '', /at most 2 agent sessions/);
});

test('ACP queued delivery discarded on cancel triggers peers.dropped and rolls back room.told', async t => {
  const listenersByKey = new Map(), sessions = new Map();
  let submitCount = 0;
  const makeAcp = (id, label) => ({
    id, descriptor: { label }, detect: async () => ({ installed: true, auth: 'ok', version: '1.0.0' }),
    async open(target) {
      const listeners = new Set();
      const key = `${id}/s1`;
      listenersByKey.set(key, listeners);
      const session = {
        ref: { backendId: id, sessionId: 's1' }, cwd: target.cwd, status: 'idle',
        capabilities: { native: {} },
        history: async () => [],
        subscribe(listener) { listeners.add(listener); return () => listeners.delete(listener); },
        submit: async input => {
          submitCount += 1;
          session.status = 'running';
          setImmediate(() => {
            for (const listener of listeners) listener([
              { type: 'turn.start', turn: submitCount },
              { type: 'user.message', id: input.clientMessageId, text: input.text },
            ]);
          });
          return { accepted: true };
        },
        cancel: async () => {
          session.status = 'idle';
          setImmediate(() => {
            for (const listener of listeners) listener([{ type: 'turn.end', turn: submitCount, reason: { kind: 'cancelled' } }]);
          });
          return { outcome: 'confirmed' };
        },
        dispose: async () => { session.status = 'disposed'; },
      };
      sessions.set(key, session);
      return session;
    },
  });
  const module = {
    claudeBackend: makeAcp('claude', 'Claude'),
    codexBackend: makeAcp('codex', 'Codex'),
    ACP_PRESETS: [{ key: 'agy', label: 'Agy' }],
    createAcpBackend: spec => makeAcp(`acp:${spec.key}`, spec.label),
    useClaudeSdkModule() {}, closeAllCodexHubs() {},
  };
  const hub = hubs(t)({ module }, { peers: [], maxLive: 2 });
  const roomId = await hub.rooms.open({ title: 'ACP queue drop', agents: ['acp:agy'], cwd: '/work', text: 'first turn' });
  for (let i = 0; i < 50 && !sessions.has('acp:agy/s1'); i++) await new Promise(r => setTimeout(r, 10));
  await new Promise(r => setTimeout(r, 20));
  const key = 'acp:agy/s1';
  // Finish turn 1 cleanly so the ACP session is idle.
  sessions.get(key).status = 'idle';
  for (const listener of listenersByKey.get(key)) listener([{ type: 'turn.end', turn: 1, reason: { kind: 'completed' } }]);
  await new Promise(r => setTimeout(r, 20));
  assert.equal(sessions.get(key).status, 'idle');

  // Race a concurrent user turn against the peer wake so the peer delivery lands in ACP live.queue.
  const pendingEvents = [];
  let queuedPeerId;
  const attachment = hub.attach(key, msg => {
    if (msg.op !== 'events') return;
    for (const event of msg.events) {
      if (event.type === 'input.delivery' && event.state === 'received' && event.clientMessageId.startsWith('peer-') && !queuedPeerId) {
        queuedPeerId = event.clientMessageId;
        // User turn enters running right before the peer delivery's #deliver microtask runs.
        sessions.get(key).status = 'running';
      }
      if (event.type === 'pending.changed') pendingEvents.push(event);
    }
  });
  await hub.rooms.say({ room: roomId, to: 'agy', text: 'queued second message' });
  await new Promise(r => setTimeout(r, 30));
  assert.ok(queuedPeerId, 'peer delivery was submitted');
  assert.ok(pendingEvents.some(e => e.items?.some(item => item.id === queuedPeerId)), 'peer delivery entered ACP live.queue');
  // Emit turn.start for the active user turn so cancel targets it and #discardQueue drops the queued peer delivery.
  submitCount += 1;
  for (const listener of listenersByKey.get(key)) listener([{ type: 'turn.start', turn: submitCount }]);
  await new Promise(r => setTimeout(r, 15));

  // Cancel active turn with cause='interrupt' -> #discardQueue discards the queued peer delivery and notifies peers.dropped + rolls back room.told!
  const liveInfo = hub.liveSessions().find(s => s.key === key);
  await hub.cancel(key, 'interrupt', { instanceId: liveInfo.instanceId, turnToken: liveInfo.activeTurn.turnToken });
  await new Promise(r => setTimeout(r, 40));
  attachment.detach();

  // Verify unread count rolled back (queued second message is still unread!) and trouble was recorded.
  const mineLine = hub.rooms.mine(key)[0];
  assert.match(mineLine, /: 1 unread$/, `expected queued message rolled back to 1 unread, got: ${mineLine}`);
  const records = [...hub.node.feed(`t/${roomId}`).entries.values()].map(([, r]) => r);
  assert.ok(records.some(r => r.trouble), 'discarded ACP delivery reported trouble instead of hanging delivery');
});

test('waitForSlot releases #opening so live reattach is never blocked and concurrent peer opens never deadlock', async t => {
  const sessions = new Map(), listenersByKey = new Map();
  let next = 0, hub;
  const makeBackend = (id, label, run) => ({
    id, descriptor: { label }, detect: async () => ({ installed: true, auth: 'ok', version: '1.0.0' }),
    async open(target) {
      const listeners = new Set();
      const sessionId = target.kind === 'resume' ? target.sessionId : `s${++next}`;
      const key = `${id}/${sessionId}`;
      listenersByKey.set(key, listeners);
      const session = {
        ref: { backendId: id, sessionId }, cwd: target.cwd, status: 'idle',
        capabilities: { native: {} },
        history: async () => [],
        subscribe(listener) { listeners.add(listener); return () => listeners.delete(listener); },
        submit: async input => {
          session.status = 'running';
          const emit = batch => { for (const listener of listeners) listener(batch); };
          emit([{ type: 'turn.start', turn: 1 }, { type: 'user.message', id: input.clientMessageId, text: input.text }]);
          setImmediate(async () => {
            try {
              const reply = await run(key, input.text);
              session.status = 'idle';
              emit([
                { type: 'assistant.message', anchor: `m-${Math.random()}`, blocks: [{ type: 'text', text: reply }] },
                { type: 'turn.end', turn: 1, reason: { kind: 'completed' } },
              ]);
            } catch (error) {
              session.status = 'idle';
              emit([{ type: 'turn.end', turn: 1, reason: { kind: 'failed', message: error.message } }]);
            }
          });
          return { accepted: true };
        },
        cancel: async () => ({ outcome: 'confirmed' }),
        dispose: async () => { session.status = 'disposed'; },
      };
      sessions.set(key, session);
      return session;
    },
  });

  let bStarted, releaseB, bError, aReply;
  const bRunning = new Promise(resolve => { bStarted = resolve; });
  const holdB = new Promise(resolve => { releaseB = resolve; });
  let aFinished;
  const aDone = new Promise(resolve => { aFinished = resolve; });

  const module = {
    claudeBackend: makeBackend('claude', 'Claude', async key => {
      await bRunning;
      // A waits for a slot to open acp:c while B is still running.
      await hub.peers.call(key, 'send', { to: 'acp:c', message: 'ping C' });
      aReply = await hub.peers.call(key, 'wait');
      aFinished();
      return 'A finished';
    }),
    codexBackend: makeBackend('codex', 'Codex', async key => {
      bStarted();
      await holdB;
      // B simultaneously tries to open acp:d while A is already waiting for a slot -> B must fail fast instead of deadlocking!
      try { await hub.peers.call(key, 'send', { to: 'acp:d', message: 'ping D' }); }
      catch (error) { bError = error; }
      return 'B finished after fast fail';
    }),
    ACP_PRESETS: [{ key: 'c', label: 'C' }, { key: 'd', label: 'D' }],
    createAcpBackend: spec => makeBackend(`acp:${spec.key}`, spec.label, async () => `reply from ${spec.key}`),
    useClaudeSdkModule() {}, closeAllCodexHubs() {},
  };

  hub = hubs(t)({ module }, { peers: [], maxLive: 2 });
  const aKey = await hub.start({ backendId: 'claude', target: { kind: 'create', cwd: '/work' } });
  const bKey = await hub.start({ backendId: 'codex', target: { kind: 'create', cwd: '/work' } });
  await hub.submit(aKey, { text: 'go A', clientMessageId: 'a-1' }, 'turn');
  await hub.submit(bKey, { text: 'go B', clientMessageId: 'b-1' }, 'turn');
  await bRunning;
  await new Promise(r => setTimeout(r, 30));

  // While A is waiting inside waitForSlot, a user reattach to live aKey AND a direct non-waiting start must NOT block on #opening!
  const reattached = await Promise.race([
    hub.start({ backendId: 'claude', target: { kind: 'resume', sessionId: aKey.split('/')[1], cwd: '/work' } }),
    new Promise((_, reject) => setTimeout(() => reject(new Error('reattach head-of-line blocked by waitForSlot')), 500)),
  ]);
  assert.equal(reattached, aKey);
  await assert.rejects(
    hub.start({ backendId: 'acp:d', target: { kind: 'create', cwd: '/work' } }),
    { code: 'too-many-sessions' },
  );

  // Release B: B attempts to open acp:d -> fails fast (no mutual deadlock with A), ends turn -> A wakes, evicts B, opens C and succeeds!
  releaseB();
  await Promise.race([aDone, new Promise((_, reject) => setTimeout(() => reject(new Error('mutual peer slot deadlock')), 3000))]);
  assert.match(bError?.message ?? '', /at most 2 agent sessions/);
  assert.match(aReply, /reply from c/);
});
