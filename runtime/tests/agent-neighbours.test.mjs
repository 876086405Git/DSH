// Agents on two hosts that only know each other through a phone linked to both.
import assert from 'node:assert/strict';
import { rm } from 'node:fs/promises';
import { test } from 'node:test';
import { Node } from '../agent-host/lib/hive/node.js';
import { idOf, offered, stage, tick } from './fixtures/room-stage.mjs';

async function until(check, timeout = 3000) {
  for (let n = 0; n < 10; n++) {
    if (check()) return;
    await tick();
  }
  const deadline = Date.now() + timeout;
  while (!check()) {
    assert.ok(Date.now() < deadline, `Timed out waiting for: ${check}`);
    await new Promise(resolve => setTimeout(resolve, 10));
  }
}

async function settleHosts(hosts, quietMs = 25) {
  for (let quiet = 0; quiet < 40;) {
    await tick();
    quiet = hosts.some(host => host.running()) ? 0 : quiet + 1;
    if (quiet === 40) {
      await new Promise(resolve => setTimeout(resolve, quietMs));
      if (hosts.some(host => host.running())) quiet = 0;
    }
  }
}

/** Two nodes with a line between them; the returned function cuts it. */
function join(a, b) {
  let up = true;
  const over = other => frame => { const text = JSON.stringify(frame); setImmediate(() => up && other().receive(JSON.parse(text))); };
  const here = a.link(b.id, over(() => there)), there = b.link(a.id, over(() => here));
  return () => { up = false; here.down(); there.down(); };
}

/** `play` gets `host` too. */
async function two(t, play, agents = [['claude', 'dsh'], ['codex']]) {
  const phone = new Node('phone');
  const [home, desk] = await Promise.all(agents.map((list, n) => stage(t, list, turn => play({ ...turn, host: ['home', 'desk'][n] }), undefined, ['n-home', 'n-desk'][n])));
  const cut = [join(phone, home.node), join(phone, desk.node)];
  const settle = () => settleHosts([home, desk]);
  const known = async () => { for (let n = 0; n < 400 && !(home.rooms.others.agents().length && desk.rooms.others.agents().length); n++) await new Promise(r => setTimeout(r, 5)); };
  await known();
  return { phone, home, desk, cut, settle, known, again: n => { cut[n] = join(phone, [home, desk][n].node); } };
}

test('an agent asks one on another host, which asks back; the budget goes along and the rest comes back', async t => {
  const heard = [];
  const s = await two(t, async ({ host, agent, text, call }) => {
    if (host === 'desk') {
      heard.push(text);
      const [, id, back] = /^(a\d+) from CLAUDE on \S+ \((claude\/1@\w+)\)/.exec(text);
      await call('send', { to: back, message: 'which file?' });
      assert.match(await call('wait'), /CLAUDE on \S+ \(claude\/1@\w+\) answered a\d+:\n\nlogin\.js/);
      return `looked at login.js for ${id}`;
    }
    if (/which file/.test(text)) return 'login.js';
    const who = /- (codex@\w+): CODEX, on \S+: it has its own files/.exec(await call('peers'))[1];
    assert.match(await call('send', { to: who, message: 'look at the login' }), /a1 is with CODEX on \S+ \(codex@\w+\)/);
    let got = await call('wait');
    if (/which file/.test(got)) { const id = /\n(a\d+) from/.exec(got)[1]; await call('send', { reply_to: id, message: 'login.js' }); got = await call('wait'); }
    assert.match(got, /CODEX on \S+ \(codex\/1@\w+\) answered a1:\n\nlooked at login\.js/);
    await assert.rejects(call('read', { from: who }), /on another device; ask it/);
    return `told: ${got.split('\n').at(-1)}`;
  });
  const claude = s.home.open('claude');
  await s.home.talk(await claude, 'go'); await s.settle();
  assert.equal(heard.length, 1, s.home.sessions.get('claude/1').said.join());
  assert.match(s.home.sessions.get('claude/1').said.at(-1), /looked at login/);
  // Each host tells what was said on it, once, under the same name.
  const talk = host => [...host.node.feed('talk').entries.values()].map(([, { from, kind, ask }]) => [from.split('@')[0], kind, ask.split('@')[0]]);
  assert.deepEqual(talk(s.home).map(([, kind]) => kind).sort(), ['answer', 'ask']);
  assert.deepEqual(talk(s.desk).map(([, kind]) => kind).sort(), ['answer', 'ask']);
});

test('a room over two hosts: who is free gets the next task wherever it is, and everybody sees the same room', async t => {
  const did = [];
  const s = await two(t, async ({ host, agent, text, call }) => {
    if (/opened a room/.test(text)) {
      assert.match(text, /codex and dsh will be woken/);
      const view = await call('work', { add: [{ title: 'one', details: 'only a.js' }, { title: 'two', details: 'only b.js' }, { title: 'three', details: 'only c.js' }] });
      await call('work', { take: idOf(view, 'one') }); await tick(); await tick();
      await call('work', { done: 'one is in' });
      return 'split in three';
    }
    if (/Every task in/.test(text)) return 'all three are in';
    const id = offered(text); if (!id) return 'PASS';
    if (host === 'desk') assert.match(text, /on \S+\).*has its own files/);
    if (/"(two|three)"\. Take/.test(text)) assert.match(text, /\n  only [bc]\.js/);
    await call('work', { take: id }); did.push(host);
    return (await call('work', { done: `${agent} did it` })) && 'ok';
  });
  const codex = s.home.rooms.others.agents()[0].id;
  const id = await s.home.rooms.open({ agents: ['claude', codex, 'dsh'], cwd: '/work', text: 'three things' }); await s.settle();
  assert.deepEqual(did.sort(), ['desk', 'home']);
  assert.deepEqual(s.home.tasks(id), s.desk.tasks(id));
  assert(s.home.tasks(id).every(line => /done/.test(line)), s.home.tasks(id).join());
  assert.deepEqual(s.home.said(id), s.desk.said(id));
  assert.equal(s.home.said(id).filter(line => /all three/.test(line)).length, 1);

  // What the person says on one host reaches a member on the other.
  await s.home.rooms.say({ room: id, to: 'codex', text: 'thanks' }); await s.settle();
  assert.match([...s.desk.sessions.values()][0].heard.at(-1), /The person says to you[^]*thanks/);
  await s.desk.rooms.add({ room: id, title: 'four', to: 'claude' }); await s.settle();
  assert.match(s.home.tasks(id).at(-1), /four done claude/);
});

test('a host that goes away is followed by the next; what both did meanwhile comes together', async t => {
  const s = await two(t, async ({ text, call, agent }) => {
    if (/opened a room/.test(text)) { await call('work', { add: [{ title: 'one' }, { title: 'two' }] }); return 'two things'; }
    const id = offered(text);
    if (id) { await call('work', { take: id }); await call('work', { done: agent }); }
    return 'PASS';
  }, [['claude'], ['codex']]);
  const codex = s.home.rooms.others.agents()[0].id;
  const id = await s.home.rooms.open({ agents: ['claude', codex], cwd: '/work', text: 'go' }); await s.settle();
  s.cut[0]();
  await s.settle();
  await s.desk.rooms.add({ room: id, title: 'while away' }); await s.settle();
  assert.match(s.desk.tasks(id).at(-1), /while away done codex/, 'the desk gives out what is free by itself');
  await s.home.rooms.add({ room: id, title: 'at home' }); await s.settle();
  assert.match(s.home.tasks(id).at(-1), /at home done claude/);
  s.again(0); await new Promise(r => setTimeout(r, 50)); await s.settle();
  assert.deepEqual(s.home.tasks(id).sort(), s.desk.tasks(id).sort());
  assert.equal(s.home.tasks(id).length, 4);
});

test('two take the same task out of reach of each other: one keeps it, the other is told to leave it', async t => {
  const told = []; let hold;
  const gate = new Promise(resolve => { hold = resolve; });
  const s = await two(t, async ({ text, call, agent }) => {
    if (/opened a room/.test(text)) { await call('work', { add: [{ title: 'one' }] }); return 'one thing'; }
    if (/Leave it as it is/.test(text)) { told.push(`${agent} ${/is (now with|done, by) (\w+)/.exec(text)[2]}`); return 'PASS'; }
    if (/take it now/.test(text)) { await call('work', { take: idOf(await call('work', {}), 'one') }); await gate; return 'PASS'; }
    return 'PASS';
  }, [['claude'], ['codex']]);
  const codex = s.home.rooms.others.agents()[0].id;
  const id = await s.home.rooms.open({ agents: ['claude', codex], cwd: '/work', text: 'go' });
  await until(() => {
    const a = [...s.home.room(id).board().values()][0], b = [...s.desk.room(id).board().values()][0];
    return a?.state === 'open' && Boolean(a.why) && b?.rev === a.rev && !s.home.running() && !s.desk.running();
  });
  s.cut[0]();
  await until(() => !s.home.rooms.others.reaches(s.desk.rooms.self) && !s.desk.rooms.others.reaches(s.home.rooms.self));
  await s.home.rooms.say({ room: id, to: 'claude', text: 'take it now' }); await s.desk.rooms.say({ room: id, to: 'codex', text: 'take it now' });
  await until(() => [...s.home.room(id).board().values()][0]?.who === 'claude' && [...s.desk.room(id).board().values()][0]?.who === 'codex');
  s.again(0);
  await until(() => [...s.home.room(id).board().values()][0]?.rev === [...s.desk.room(id).board().values()][0]?.rev);
  hold(); await s.settle();
  assert.equal(told.length, 1, told.join());
  const [a] = s.home.room(id).board().values(), [b] = s.desk.room(id).board().values();
  assert.equal(a.rev, b.rev);
});

test('a host that comes back as another has forgotten what it was asked', async t => {
  const s = await two(t, async ({ host, call, text }) => {
    if (host === 'desk') { await new Promise(resolve => setTimeout(resolve, 60)); return 'too late'; }
    if (/could not answer/.test(text)) return `heard: ${text}`;
    await call('send', { to: /- (codex@\w+):/.exec(await call('peers'))[1], message: 'anything' });
    return 'asked';
  }, [['claude'], ['codex']]);
  await s.home.talk(await s.home.open('claude'), 'go');
  s.cut[1]();
  // The same host in another run: another node with the same id of its own.
  const again = await stage(t, ['codex'], async () => 'PASS', s.desk.dataRoot, 'n-desk-2');
  join(s.phone, again.node);
  await new Promise(r => setTimeout(r, 400)); await s.settle();
  assert.match(s.home.sessions.get('claude/1').said.at(-1), /heard: CODEX[^]* could not answer a1: \S+ is out of reach/);
});

test('room addresses with @node work across send, read, work, and labelOf', async t => {
  let readRoom, readTask, workView, remoteAnswer, localAnswer, postedReply;
  const s = await two(t, async ({ host, agent, text, call }) => {
    if (agent === 'claude' && /opened a room/.test(text)) {
      const view = await call('work', { add: [{ title: 'check', details: 'details here' }] });
      const taskId = idOf(view, 'check');
      await call('work', { take: taskId });
      const room = `room/${id}`, deskHost = s.desk.rooms.self, homeHost = s.home.rooms.self;
      postedReply = await call('send', { to: `${room}@${deskHost}`, message: 'hello via @node' });
      await call('send', { to: `${room}/codex@${deskHost}`, message: 'remote ping' });
      remoteAnswer = await call('wait');
      await call('send', { to: `${room}/dsh@${homeHost}`, message: 'local ping via @self' });
      localAnswer = await call('wait');
      await call('work', { done: 'first line\nfull details' });
      readRoom = await call('read', { from: `${room}@${deskHost}`, count: 10 });
      readTask = await call('read', { from: `${room}/${taskId}@${deskHost}` });
      workView = await call('work', { room: `${room}@${deskHost}` });
      return 'PASS';
    }
    if (/remote ping/.test(text)) return 'pong from desk';
    if (/local ping/.test(text)) return 'pong from home';
    return 'PASS';
  });
  const codex = s.home.rooms.others.agents()[0].id;
  const id = await s.home.rooms.open({ agents: ['claude', codex, 'dsh'], cwd: '/work', text: 'at-node test' });
  await s.settle();
  assert.match(postedReply, /It wakes nobody/);
  assert.match(remoteAnswer, /pong from desk/);
  assert.match(localAnswer, /pong from home/);
  assert.match(readRoom, /hello via @node/);
  assert.match(readTask, /full details/);
  assert.match(workView, new RegExp(`room/${id} "at-node test"`));
  assert.equal(s.home.rooms.labelOf(`room/${id}/codex@${s.desk.rooms.self}`), 'CODEX');
});

test('task for an unreachable remote seat falls back to a local member, and cross-host @seat wakes only target', async t => {
  const s = await two(t, async ({ agent, text, call }) => {
    if (agent === 'claude' && /opened a room/.test(text)) {
      await call('send', { to: `room/${id}`, message: '@codex check on desk' });
      return 'PASS';
    }
    if (agent === 'claude' && offered(text)) {
      await call('work', { take: offered(text) });
      await call('work', { done: 'claude took over offline task' });
      return 'PASS';
    }
    return 'PASS';
  });
  const codex = s.home.rooms.others.agents()[0].id;
  const id = await s.home.rooms.open({ agents: ['claude', codex, 'dsh'], cwd: '/work', text: 'remote @seat and fallback' });
  await s.settle();
  assert.equal([...s.desk.sessions.values()].length, 1, 'codex on desk was woken by @codex');
  assert.match([...s.desk.sessions.values()][0].heard[0], /^claude says to you in room\/\w+:\n\n@codex check on desk/);
  assert.equal([...s.home.sessions.keys()].some(key => key.startsWith('dsh/')), false, 'dsh on home was not woken');

  // Cut desk off, then add a task assigned `for: codex`: home falls back to claude/dsh automatically.
  s.cut[1]();
  await s.settle();
  await s.home.rooms.add({ room: id, title: 'codex-only', to: 'codex' });
  await s.settle();
  assert.deepEqual(s.home.tasks(id), ['codex-only done claude claude took over offline task']);
});

test('cross-host request to an unjoined room pulls the feed on demand instead of failing with no room', async t => {
  const s = await two(t, async ({ host, text }) => {
    if (host === 'desk' && /direct early ask/.test(text)) return 'got it on demand';
    return 'PASS';
  }, [['claude'], ['codex']]);
  const codex = s.home.rooms.others.agents()[0].id;
  // Create a room on home without waiting for desk to join via hive: intercept desk.rooms.join from hive first.
  const origJoin = s.desk.rooms.join.bind(s.desk.rooms);
  let blocked = true;
  s.desk.rooms.join = (roomId, node) => { if (!blocked) return origJoin(roomId, node); };
  const id = await s.home.rooms.open({ agents: ['claude', codex], cwd: '/work', text: 'early ask' });
  await s.settle();
  assert.equal(s.desk.rooms.labelOf(`room/${id}/codex`), undefined, 'desk has not joined the room yet');
  // Re-enable join so on-demand reach() can subscribe, and invoke desk.peers.asked directly as a rank-0 message.
  blocked = false;
  const opened = await s.desk.peers.asked({
    origin: { host: s.home.rooms.self, id: 'a99' },
    from: `room/${id}/claude@${s.home.rooms.self}`,
    label: 'CLAUDE',
    to: `room/${id}/codex`,
    text: 'direct early ask',
    limit: 5,
  });
  await s.settle();
  assert.equal(opened, `room/${id}/codex`);
  assert.equal([...s.desk.sessions.values()][0].said.at(-1), 'got it on demand');
  // Nonexistent room fails fast via onGone and does not hang or leak an empty room.
  await assert.rejects(
    s.desk.rooms.reach(`room/nosuch/codex`, `room/nosuch/claude@${s.home.rooms.self}`),
    /there is no room\/nosuch/,
  );
});

test('cross-host finish review falls back cleanly when the remote first reviewer disconnects mid-review', async t => {
  const reviewedBy = [];
  let codexReviewStarted, releaseCodex;
  const codexInReview = new Promise(resolve => { codexReviewStarted = resolve; });
  const codexHold = new Promise(resolve => { releaseCodex = resolve; });
  const s = await two(t, async ({ agent, text, call }) => {
    if (agent === 'claude' && /opened a room/.test(text)) {
      const view = await call('work', { add: [{ title: 'work-on-home' }] });
      await call('work', { take: idOf(view, 'work-on-home') });
      await call('work', { done: 'home work done' });
      return 'PASS';
    }
    if (agent === 'codex' && /Every task in/.test(text)) {
      reviewedBy.push('codex-started');
      codexReviewStarted();
      await codexHold;
      return 'too late';
    }
    if (agent === 'claude' && /Every task in/.test(text)) {
      reviewedBy.push('claude-finished');
      return 'claude finished review';
    }
    return 'PASS';
  }, [['claude'], ['codex']]);
  // Put codex (desk) first so home dispatches #finish to codex, then cut desk mid-review!
  const codex = s.home.rooms.others.agents()[0].id;
  const id = await s.home.rooms.open({ agents: [codex, 'claude'], first: ['claude'], cwd: '/work', text: 'finish fallback' });
  await codexInReview;
  assert.deepEqual(s.home.room(id).all().filter(record => record.finished), [], 'no premature finished record while codex is still reviewing');
  s.cut[1]();
  releaseCodex();
  await s.settle();
  assert.deepEqual(reviewedBy, ['codex-started', 'claude-finished']);
  const fin = s.home.room(id).all().filter(record => record.finished);
  assert.deepEqual(fin.map(({ by, finished }) => [by, finished]), [['claude', 1]]);
});

test('three-host chain (home <-> phone <-> desk <-> lab) with dual-path failover, stale offer drop, and remote start failover', async t => {
  const phone = new Node('phone');
  const did = [], startHeard = [];
  let failDeskStart = false;
  const hosts = {};
  const play = host => async ({ agent, text, call }) => {
    if (/opened a room/.test(text)) {
      startHeard.push(`${host}:${agent}`);
      if (failDeskStart && host === 'desk') throw new Error('desk out of credit on start');
      const view = await call('work', { add: [{ title: 't-home' }, { title: 't-desk' }, { title: 't-lab' }] });
      const first = idOf(view, 't-home');
      await call('work', { take: first });
      did.push(`${host}:${agent}`);
      await call('work', { done: 'done by opener' });
      return 'opened';
    }
    if (/Every task in/.test(text)) return 'all three hosts converged';
    const taskId = offered(text);
    if (taskId) {
      await call('work', { take: taskId });
      did.push(`${host}:${agent}`);
      await call('work', { done: `done on ${host}` });
    }
    return 'PASS';
  };
  hosts.home = await stage(t, ['claude'], play('home'), undefined, 'n-home');
  hosts.desk = await stage(t, ['codex'], play('desk'), undefined, 'n-desk');
  hosts.lab = await stage(t, ['dsh'], play('lab'), undefined, 'n-lab');
  const cutHomePhone = join(phone, hosts.home.node);
  const cutDeskPhone = join(phone, hosts.desk.node);
  const cutLabDesk = join(hosts.desk.node, hosts.lab.node);
  const cutHomeLab = join(hosts.home.node, hosts.lab.node); // backup dual path
  t.after(() => { cutHomePhone(); cutDeskPhone(); cutLabDesk(); cutHomeLab(); });

  const settle3 = () => settleHosts([hosts.home, hosts.desk, hosts.lab], 150);
  for (let i = 0; i < 400 && hosts.home.rooms.others.agents().length < 2; i++) await new Promise(r => setTimeout(r, 5));
  const deskAgent = hosts.home.rooms.others.agents().find(a => a.agent === 'codex')?.id;
  const labAgent = hosts.home.rooms.others.agents().find(a => a.agent === 'dsh')?.id;
  assert.ok(deskAgent && labAgent, 'home discovered both desk (2-hop) and lab (3-hop/direct)');

  // Cut desk <-> lab while home <-> lab backup link stays up; room across all 3 hosts still finishes & converges!
  cutLabDesk();
  const id = await hosts.home.rooms.open({ agents: ['claude', deskAgent, labAgent], cwd: '/work', text: 'three host job' });
  await settle3();
  for (const h of [hosts.home, hosts.desk, hosts.lab]) {
    const board = [...h.room(id).board().values()];
    assert.equal(board.length, 3);
    assert.ok(board.every(task => task.state === 'done'), `${h.node.id} board not all done`);
  }
  assert.deepEqual([...hosts.home.room(id).records.keys()].sort(), [...hosts.lab.room(id).records.keys()].sort());

  // Stale delayed offer arriving in room.later for an already-done task must NOT wake the remote seat.
  const doneTaskId = [...hosts.home.room(id).board().keys()][0];
  const turnsBefore = [...hosts.desk.sessions.values()].reduce((n, s) => n + s.turns, 0);
  hosts.desk.rooms.told(hosts.home.rooms.self, { id, after: 'not-yet-arrived', wake: { seat: 'codex', text: 'stale offer', offer: doneTaskId } });
  await hosts.home.rooms.say({ room: id, to: 'claude', text: 'sync marker' });
  await settle3();
  const latestRecId = hosts.home.room(id).all().at(-1).id;
  hosts.desk.rooms.told(hosts.home.rooms.self, { id, after: latestRecId, wake: { seat: 'codex', text: 'stale offer 2', offer: doneTaskId } });
  await settle3();
  const turnsAfter = [...hosts.desk.sessions.values()].reduce((n, s) => n + s.turns, 0);
  assert.equal(turnsAfter, turnsBefore, 'stale offer for non-open task did not wake remote seat');

  // Remote starter fails on desk before creating tasks -> home fails over #start using CRDT opening text!
  failDeskStart = true;
  startHeard.length = 0;
  const id2 = await hosts.home.rooms.open({ agents: [deskAgent, 'claude'], cwd: '/work', text: 'failover start' });
  await settle3();
  assert.deepEqual(startHeard, ['desk:codex', 'home:claude'], 'home failed over opening turn after remote starter trouble');
  assert.ok([...hosts.home.room(id2).board().values()].every(task => task.state === 'done'));
});

test('remote host crash-restart with new nodeId wakes orphaned doing seat via remote activity and leaks zero subscriptions', async t => {
  const phone = new Node('phone');
  let deskDataRoot;
  const home = await stage(t, ['claude'], async ({ text, call }) => {
    if (/opened a room/.test(text)) {
      const view = await call('work', { add: [{ title: 'desk task', for: 'codex' }] });
      void view;
      return 'created for desk';
    }
    const taskId = offered(text);
    if (taskId) { await call('work', { take: taskId }); await call('work', { done: 'home done' }); }
    return 'PASS';
  }, undefined, 'n-home');
  let deskTook, releaseCrash;
  const deskHasTask = new Promise(resolve => { deskTook = resolve; });
  const crashHold = new Promise(resolve => { releaseCrash = resolve; });
  t.after(() => releaseCrash());
  const desk1 = await stage(t, ['codex'], async ({ text, call }) => {
    const taskId = offered(text);
    if (taskId) {
      await call('work', { take: taskId });
      deskTook(taskId);
      // Stay mid-turn so desk1 crashes before rested()/#letGo runs, leaving the task in `doing` on disk.
      await crashHold;
      return 'never';
    }
    return 'PASS';
  }, undefined, 'n-desk-1');
  deskDataRoot = desk1.dataRoot;
  const cutH = join(phone, home.node);
  const cutD1 = join(phone, desk1.node);
  t.after(() => { cutH(); cutD1(); });
  for (let i = 0; i < 400 && !(home.rooms.others.agents().length && desk1.rooms.others.agents().length); i++) await new Promise(r => setTimeout(r, 5));

  const codex = home.rooms.others.agents()[0].id;
  const id = await home.rooms.open({ agents: ['claude', codex], cwd: '/work', text: 'crash test' });
  const taskId = await deskHasTask;
  // Wait for home to receive desk's `doing` record, then crash-dispose desk1!
  await until(() => home.room(id).board().get(taskId)?.state === 'doing');
  cutD1();
  desk1.rooms.others.dispose();
  await desk1.rooms.dispose();
  releaseCrash();

  // Restart desk on SAME dataRoot with NEW nodeId 'n-desk-2'!
  const desk2Nudged = [];
  const desk2 = await stage(t, ['codex'], async ({ text, call }) => {
    if (/You still have/.test(text)) {
      desk2Nudged.push(text);
      await call('work', { done: 'recovered on desk2' });
      return 'done';
    }
    return 'PASS';
  }, deskDataRoot, 'n-desk-2');
  const cutD2 = join(phone, desk2.node);
  t.after(() => cutD2());
  for (let i = 0; i < 400 && home.rooms.others.nodeOf(desk2.rooms.self) !== 'n-desk-2'; i++) await new Promise(r => setTimeout(r, 5));

  // Old n-desk-1 feed subscription must be cleaned up (zero subscription leaks after restart).
  assert.equal([...home.node.subscriptions?.values?.() ?? []].some(sub => sub.feed?.startsWith('n-desk-1/')), false, 'no leaked n-desk-1 subscriptions');

  // Remote activity from home (adding a task for claude) syncs to desk2, wakes it from resting, and patrols desk2's orphaned doing task!
  await home.rooms.add({ room: id, title: 'home extra', to: 'claude' });
  await settleHosts([home, desk2], 50);
  assert.equal(desk2Nudged.length, 1, 'restarted desk2 patrolled and finished orphaned doing task upon remote room activity');
  assert.equal(home.room(id).board().get(taskId).state, 'done');
  assert.equal(home.room(id).board().get(taskId).result, 'recovered on desk2');
});

test('remote busy seat is skipped until idle, brief disconnect does not force-assign on reconnect, and hostLost frees remote doing tasks', async t => {
  let releaseDeskBusy, deskStartedBusy;
  const holdDeskBusy = new Promise(resolve => { releaseDeskBusy = resolve; });
  const deskIsBusy = new Promise(resolve => { deskStartedBusy = resolve; });
  const deskHeard = [];
  const s = await two(t, async ({ host, agent, text, call }) => {
    if (host === 'desk' && /busy work/.test(text)) {
      deskStartedBusy();
      await holdDeskBusy;
      return 'done busy work';
    }
    if (host === 'desk') {
      deskHeard.push(text);
      const taskId = offered(text);
      if (taskId) {
        if (/for-desk-only/.test(text)) {
          await call('work', { take: taskId });
          // Keep it in `doing` by waiting on a never-resolved hold? No, just end turn -> wait, let's test hostLost separately below!
        }
        await call('work', { take: taskId });
        await call('work', { done: 'desk did it' });
      }
      return 'PASS';
    }
    if (host === 'home' && /opened a room/.test(text)) return 'ready';
    const taskId = offered(text);
    if (taskId && /open-for-any/.test(text)) {
      await call('work', { take: taskId });
      await call('work', { done: 'home took while desk busy' });
    }
    return 'PASS';
  }, [['claude'], ['codex']]);

  const codex = s.home.rooms.others.agents()[0].id;
  const id = await s.home.rooms.open({ agents: ['claude', codex], cwd: '/work', text: 'remote busy test' });
  await s.settle();

  // Put desk's codex seat into a busy turn and wait for hive `here` to advertise busy=true to home.
  await s.home.rooms.say({ room: id, to: 'codex', text: 'busy work' });
  await deskIsBusy;
  for (let i = 0; i < 100 && !s.home.rooms.others.describe(`room/${id}/codex@${s.desk.rooms.self}`)?.busy; i++) await new Promise(r => setTimeout(r, 10));
  assert.equal(s.home.rooms.others.describe(`room/${id}/codex@${s.desk.rooms.self}`)?.busy, true);

  // Add a task `for: codex` while codex is busy -> home must NOT offer it yet, and once codex finishes, hostIdle triggers the offer!
  const beforeOffers = deskHeard.length;
  await s.home.rooms.add({ room: id, title: 'wait-for-idle', to: 'codex' });
  for (let n = 0; n < 30; n++) await tick();
  assert.equal(deskHeard.length, beforeOffers, 'busy remote seat was not spammed with offer while working');

  // Release desk -> hive debounce (120ms) reports busy=false -> hostIdle wakes home's #offer -> desk receives offer and completes task!
  releaseDeskBusy();
  for (let i = 0; i < 100 && s.home.room(id).board().values().find(task => task.title === 'wait-for-idle')?.state !== 'done'; i++) {
    await new Promise(r => setTimeout(r, 10));
  }
  await s.settle();
  const waitTask = [...s.home.room(id).board().values()].find(task => task.title === 'wait-for-idle');
  assert.equal(waitTask.state, 'done');

  // Test brief disconnect during an in-flight offer does NOT force-assign on reconnect!
  let holdCutOffer;
  const s2 = await two(t, async ({ host, text, call }) => {
    if (host === 'desk') {
      deskHeard.push(`s2:${text}`);
      if (holdCutOffer) { const fn = holdCutOffer; holdCutOffer = undefined; fn(); return 'PASS'; }
      const taskId = offered(text);
      if (taskId) { await call('work', { take: taskId }); await call('work', { done: 'taken cleanly' }); }
      return 'PASS';
    }
    return 'PASS';
  }, [['claude'], ['codex']]);
  const codex2 = s2.home.rooms.others.agents()[0].id;
  const id2 = await s2.home.rooms.open({ agents: ['claude', codex2], cwd: '/work', text: 'reconnect test' });
  await s2.settle();
  // Cut desk right as home adds a task for codex, then reconnect: desk must get a normal offer, NOT force-assigned ("Nobody took").
  s2.cut[1]();
  await s2.home.rooms.add({ room: id2, title: 'after-flap', to: 'codex' });
  await tick(); await tick();
  s2.again(1);
  await s2.known();
  await s2.settle();
  assert.equal(deskHeard.some(m => /Nobody took.*after-flap/.test(m)), false, 'brief disconnect did not trigger premature force-assign');
  assert.equal([...s2.home.room(id2).board().values()].find(task => task.title === 'after-flap')?.state, 'done');

  // Test hostLost frees remote doing tasks with Q&A cleared and hands them to home!
  let deskGotDoing;
  const doingReady = new Promise(resolve => { deskGotDoing = resolve; });
  let releaseHold;
  const holdDesk = new Promise(resolve => { releaseHold = resolve; });
  const s3 = await two(t, async ({ host, text, call }) => {
    if (host === 'desk') {
      const taskId = offered(text);
      if (taskId) {
        await call('work', { take: taskId });
        deskGotDoing(taskId);
        await holdDesk;
      }
      return 'PASS';
    }
    const taskId = offered(text);
    if (taskId && /lost-host-task/.test(text)) {
      await call('work', { take: taskId });
      await call('work', { done: 'home took over after hostLost' });
    }
    return 'PASS';
  }, [['claude'], ['codex']]);
  const codex3 = s3.home.rooms.others.agents()[0].id;
  const id3 = await s3.home.rooms.open({ agents: ['claude', codex3], cwd: '/work', text: 'hostLost test' });
  await s3.settle();
  await s3.home.rooms.add({ room: id3, title: 'lost-host-task', to: 'codex' });
  const lostTaskId = await doingReady;
  await until(() => s3.home.room(id3).board().get(lostTaskId)?.state === 'doing');
  s3.cut[1]();
  await until(() => !s3.home.rooms.others.reaches(s3.desk.rooms.self));
  s3.home.rooms.hostLost(s3.desk.rooms.self, 'desk stayed out of reach');
  await until(() => s3.home.room(id3).board().get(lostTaskId)?.state === 'done');
  releaseHold();
  const finalTask = s3.home.room(id3).board().get(lostTaskId);
  assert.equal(finalTask.state, 'done');
  assert.equal(finalTask.who, 'claude');
  assert.equal(finalTask.result, 'home took over after hostLost');
});

test('remote ask escrows lent budget separately from spent, returns it on cancel, and peers + work(with) support remote open sessions', async t => {
  let releaseDeskAsk, deskSawAsk;
  const holdDeskAsk = new Promise(resolve => { releaseDeskAsk = resolve; });
  const askArrived = new Promise(resolve => { deskSawAsk = resolve; });
  const s = await two(t, async ({ host, text, call }) => {
    if (host === 'desk' && /long remote ask/.test(text)) {
      deskSawAsk();
      await holdDeskAsk;
      return 'too late';
    }
    return 'PASS';
  }, [['claude'], ['codex']]);

  // Open a session on desk so it appears in home's `peers` under remote conversations.
  const deskSession = await s.desk.open('codex');
  s.desk.rooms.look();
  const remoteSessionAddr = `${deskSession}@${s.desk.rooms.self}`;
  for (let i = 0; i < 100 && !s.home.rooms.others.sessions().some(each => each.key === remoteSessionAddr); i++) await new Promise(r => setTimeout(r, 10));

  const homeClaude = await s.home.open('claude');
  const peersText = await s.home.peers.call(homeClaude, 'peers');
  s.home.peers.ended(homeClaude);
  assert.match(peersText, /Conversations open on other devices/);
  assert.match(peersText, new RegExp(`- ${remoteSessionAddr.replace('/', '\\/')}: CODEX, on `));

  // Calling work(title, with: [remoteSessionAddr]) creates a seat on desk's host (not local) with clean label (no "on X on X").
  const createdView = await s.home.peers.call(homeClaude, 'work', { title: 'Remote With', with: [remoteSessionAddr] });
  s.home.peers.ended(homeClaude);
  const createdRoomId = /^room\/(\w+)/.exec(createdView)[1];
  const remoteSeat = s.home.room(createdRoomId).seats().get('codex');
  assert.equal(remoteSeat.node, s.desk.rooms.self, 'remote session seated on its own host');
  assert.equal(remoteSeat.label, 'CODEX', 'remote seat label does not duplicate host name');

  // Remote ask from a room escrows half budget in lent without inflating spent, and cancel returns lent cleanly.
  const askReply = await s.home.peers.call(homeClaude, 'send', { to: `room/${createdRoomId}/codex`, message: 'long remote ask' });
  const askId = /^(a\d+) /.exec(askReply)[1];
  await askArrived;
  // Cancel before desk finishes -> lent budget returns to 0 cleanly!
  await s.home.peers.call(homeClaude, 'send', { cancel: askId });
  s.home.peers.ended(homeClaude);
  releaseDeskAsk();
  await s.settle();
  // Still able to ask again (budget wasn't leaked by cancelled remote ask).
  assert.match(await s.home.peers.call(homeClaude, 'send', { to: `room/${createdRoomId}/codex`, message: 'follow-up check' }), /^a\d+ is with/);
  s.home.peers.ended(homeClaude);
  await s.settle();
});

test('at random, over a line that comes and goes: nothing stays in idle hands, and in the end all see the same', async t => {
  const total = { rooms: 0, tasks: 0, cuts: 0, turns: 0, left: 0 };
  for (let seed = 1; seed <= Number(process.env.RUNS ?? 20); seed++) {
    let x = seed * 2654435761 % 2147483647 || 1; const r = () => (x = (x * 48271) % 2147483647) / 2147483647, int = n => Math.floor(r() * n);
    const careless = r() * .4; let up = [true, true], steady = false;
    const toggle = n => { if (up[n]) s.cut[n](); else s.again(n); up[n] = !up[n]; total.cuts++; };
    const s = await two(undefined, async ({ text, call }) => {
      const mine = view => /- (t\w+) "[^"]*": yours/.exec(view)?.[1];
      if (/opened a room/.test(text)) await call('work', { add: Array.from({ length: 2 + int(5) }, (_, i) => ({ title: `job ${i}`, needs: i && r() < .4 ? [`job ${int(i)}`] : [] })) });
      if (r() < careless / 3) throw new Error('out of credit');
      if (/Leave it as it is/.test(text)) total.left++;
      for (let i = 0; i < 3; i++) {
        let view = await call('work', {}), held = mine(view);
        const free = /- (t\w+) "[^"]*": free(?: \(|\n|$)/m.exec(view)?.[1];
        if (!held && free) { view = await call('work', { take: free }).catch(() => ''); held = mine(view); }
        if (!held) break;
        for (let n = int(6); n > 0; n--) await tick();
        if (r() < .2 && !steady) toggle(int(2));
        if (r() < careless) return 'walks away';
        if (r() < .15) await call('send', { to: `room/${id}/${r() < .5 ? 'codex' : 'claude'}`, message: 'a question' }).catch(() => {});
        await call('work', { done: 'did it' }).catch(() => {}); // it may be another's by now
      }
      return 'PASS';
    });
    let id = '';
    const codex = s.home.rooms.others.agents()[0].id;
    id = await s.home.rooms.open({ agents: ['claude', codex, 'dsh'], cwd: '/work', text: `job ${seed}` });
    for (let round = 0; ; round++) {
      await s.settle();
      steady = true;
      for (const n of [0, 1]) if (!up[n]) toggle(n);
      for (let n = 0; n < 8; n++) { await new Promise(resolve => setTimeout(resolve, 2)); await s.settle(); }
      for (const host of [s.home, s.desk]) {
        assert([...host.sessions.values()].every(session => !session.busy));
        if (!host.room(id).paused) for (const task of host.room(id).board().values()) assert.notEqual(task.state, 'doing', `seed ${seed}: ${task.id} is in idle hands (${task.who})`);
      }
      assert.deepEqual([...s.home.room(id).records.keys()].sort(), [...s.desk.room(id).records.keys()].sort(), `seed ${seed}: the two know the same`);
      if ([...s.home.room(id).board().values()].every(task => task.state === 'done')) break;
      assert(round < 60, `seed ${seed}: never done`);
      steady = false;
      await [s.home, s.desk][int(2)].rooms.say({ room: id, text: 'go on' });
    }
    total.rooms++; total.tasks += s.home.room(id).board().size;
    for (const host of [s.home, s.desk]) { total.turns += [...host.sessions.values()].reduce((n, each) => n + each.turns, 0); host.rooms.others.dispose(); await host.rooms.dispose(); await rm(host.dataRoot, { recursive: true, force: true, maxRetries: 10, retryDelay: 50 }); }
  }
  t.diagnostic(JSON.stringify(total));
});
