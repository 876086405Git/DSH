// Agents on one host doing a job together in a room: by hand, across a restart, then at random.
import assert from 'node:assert/strict';
import { appendFile, readdir, readFile, rm, writeFile } from 'node:fs/promises';
import { join } from 'node:path';
import { test } from 'node:test';
import { KINDS } from '../agent-host/lib/agents/room-names.js';
import { nextTaskId } from '../agent-host/lib/agents/rooms.js';
import { idOf, offered, stage, tick } from './fixtures/room-stage.mjs';

async function until(check, timeout = 3000) {
  const deadline = Date.now() + timeout;
  while (!check()) {
    assert.ok(Date.now() < deadline, `Timed out waiting for: ${check}`);
    await new Promise(resolve => setTimeout(resolve, 10));
  }
}

test('a person opens a room: one splits the job, the others are woken for the rest, the first sums up', async t => {
  const order = [];
  const s = await stage(t, ['claude', 'codex', 'dsh'], async ({ agent, text, call }) => {
    if (/opened a room/.test(text)) {
      assert.match(text, /fix the login/); assert.match(text, /codex and dsh will be woken/);
      const view = await call('work', { add: [{ title: 'find it', steps: ['read', 'try'] }, { title: 'lock it', needs: ['find it'] }, { title: 'timeouts' }] });
      await call('work', { take: idOf(view, 'find it') });
      assert.match(await call('work', { step: 1 }), /"find it": yours, 1 of 2 steps \(next: try\)/);
      await tick(); await tick();
      await call('work', { done: 'two requests on a double tap\nand more about it' });
      return 'Split in three; the first part is done.';
    }
    if (/Every task in/.test(text)) { order.push(`sum ${agent}`); return 'Login fixed: one request, however often it is tapped.'; }
    const id = offered(text); order.push(`${agent} ${/"([^"]+)"\. Take it/.exec(text)[1]}`);
    if (/lock it/.test(order.at(-1))) assert.match(text, /"find it": done by claude: two requests on a double tap \[all of it: read room\/\w+\/t\w+\]\n/);
    assert.match(await call('work', { take: id }), new RegExp(`${id} is yours`));
    await assert.rejects(call('work', { take: id }), /finish or drop/);
    return (await call('work', { done: `${agent} did it` })) && 'ok';
  });
  const id = await s.rooms.open({ title: '', agents: ['claude', 'codex', 'dsh'], cwd: '/work', text: 'fix the login\nso that it sends once' });
  await s.settle();
  assert.equal(s.room(id).about.title, 'fix the login');
  assert.deepEqual(s.tasks(id).map(line => line.split('\n')[0]), ['find it done claude two requests on a double tap', `lock it done ${order.find(o => o.endsWith('lock it')).split(' ')[0]} ${order.find(o => o.endsWith('lock it')).split(' ')[0]} did it`, `timeouts done ${order.find(o => o.endsWith('timeouts')).split(' ')[0]} ${order.find(o => o.endsWith('timeouts')).split(' ')[0]} did it`]);
  assert.deepEqual(order.filter(o => o.startsWith('sum')), ['sum claude']);
  assert.deepEqual(s.said(id), ['you: fix the login\nso that it sends once', 'claude: Split in three; the first part is done.', 'claude: Login fixed: one request, however often it is tapped.']);
});

test('who walks away is reminded once, then another gets it; a question waits for the person', async t => {
  const s = await stage(t, ['a', 'b'], async ({ agent, text, call }) => {
    if (/opened a room/.test(text)) { await call('work', { add: { title: 'the job', steps: ['x'] } }); await call('work', { take: idOf(await call('work', {}), 'the job') }); return 'on it'; }
    if (/You still have/.test(text)) return 'forgot again';
    if (offered(text)) { assert.equal(agent, 'b'); await call('work', { take: offered(text) }); return (await call('work', { ask: 'which key?', options: ['old', 'new'] })) && 'asked'; }
    if (/The answer: new/.test(text)) { assert.match(text, /"the job": yours, 0 of 1 steps \(next: x\)\. The person answered: new/); await call('work', { done: 'with the new key' }); return 'PASS'; }
    return 'PASS';
  });
  const id = await s.rooms.open({ agents: ['a', 'b'], cwd: '/work', text: 'do it' });
  await s.settle();
  assert.equal(s.sessions.get('a/1').turns, 2, 'once to split, once reminded');
  assert(s.sessions.get('a/1').heard[1].startsWith('You still have'));
  const [task] = s.room(id).board().values();
  assert.deepEqual([task.state, task.who, task.question, task.options], ['need', 'b', 'which key?', ['old', 'new']]);
  await s.rooms.answer({ room: id, task: task.id, text: 'new' }); await s.settle();
  assert.deepEqual(s.tasks(id), ['the job done b with the new key']);
  assert.deepEqual(s.said(id), ['you: do it', 'a: on it', 'you: new'], 'PASS is not repeated to people');
  await assert.rejects(s.rooms.answer({ room: id, task: task.id, text: 'old' }), /already decided/);
});

test('an agent opens a room itself; what they ask each other there is heard there, the rest in talk', async t => {
  const s = await stage(t, ['dsh', 'codex'], async ({ agent, text, call }) => {
    if (/together/.test(text)) {
      const view = await call('work', { title: 'both', with: ['codex'] }), room = /(room\/\w+) "both"/.exec(view)[1];
      assert.match(view, /You are dsh "(\w+)"\. Also here: codex "(?!\1)\w+", the person\. The names in quotes/);
      await call('send', { to: room, message: 'hello all' });
      await call('send', { to: `${room}/codex`, message: 'which branch?' });
      assert.match(await call('wait'), /answered a\d+:\n\nmain/);
      await assert.rejects(call('send', { to: `${room}/nobody`, message: 'x' }), /has no nobody; there are dsh, codex/);
      return 'done';
    }
    if (/alone/.test(text)) { await call('send', { to: 'codex', message: 'a word', expect_reply: false }); return 'told'; }
    assert.equal(agent, 'codex');
    return 'main';
  });
  await s.person('dsh', 'together'); await s.settle();
  const [id] = nodeRooms(s);
  assert.deepEqual(s.said(id), ['dsh: hello all', 'dsh: which branch?', 'codex: main']);
  assert.deepEqual(s.room(id).all().filter(r => r.kind).map(({ kind, to }) => [kind, ...to]), [['ask', 'codex'], ['answer', 'dsh']]);
  await s.person('dsh', 'alone'); await s.settle();
  assert.equal(nodeRooms(s).length, 1);
});
const nodeRooms = s => [...s.rooms.feedOf('hive').entries.values()].flatMap(([, body]) => (body.room ? [body.room] : []));

test('stopping holds everybody until the person speaks; a restart keeps the room and its sessions', async t => {
  let stop;
  const play = async ({ text, call }) => {
    if (/opened a room/.test(text)) { await call('work', { add: [{ title: 'one' }, { title: 'two' }] }); await call('work', { take: idOf(await call('work', {}), 'one') }); await stop(); await call('work', {}); return 'never said'; }
    if (/go on/.test(text)) { const held = /- (t\w+) "one": yours/.exec(text); if (held) await call('work', { done: 'one is done' }); return 'PASS'; }
    if (offered(text)) { await call('work', { take: offered(text) }); await call('work', { done: 'taken' }); return ''; }
    return 'all good';
  };
  const s = await stage(undefined, ['a', 'b'], play); let id;
  stop = async () => { await s.rooms.stop({ room: id }); };
  const opening = s.rooms.open({ agents: ['a', 'b'], cwd: '/work', text: 'two things' }); id = await opening;
  await s.settle();
  assert(s.room(id).paused);
  const before = s.tasks(id);
  assert.deepEqual(before, ['one doing a', 'two open']);
  await s.rooms.dispose();

  const again = await stage(t, ['a', 'b'], play, s.dataRoot);
  await again.settle();
  assert.deepEqual(again.tasks(id), before);
  assert.equal(again.sessions.size, 0, 'nothing runs before somebody speaks');
  await again.rooms.say({ room: id, text: 'go on' }); await again.settle();
  assert(again.sessions.get('a/1').resumed, 'it goes on in the session it had');
  assert.deepEqual(again.tasks(id).map(line => line.replace(/ [ab] taken/, '')), ['one done a one is done', 'two done']);
  assert(!again.room(id).paused);
});

test('what an agent told the room reaches a member with the next thing that does, and a member can read back', async t => {
  const s = await stage(t, ['a', 'b', 'c'], async ({ agent, text, call }) => {
    if (agent === 'b' && /tell them/.test(text)) {
      const [room] = /room\/\w+/.exec(text);
      assert.match(await call('send', { to: room, message: 'the plan is blue' }), /It wakes nobody/);
      await call('send', { to: `${room}/a`, message: 'did you see it?' });
      return `a says: ${/answered a\d+:\n\n(.*)/.exec(await call('wait'))[1]}`;
    }
    return /did you see it/.test(text) ? 'yes' : 'PASS';
  });
  const id = await s.rooms.open({ agents: ['a', 'b'], cwd: '/work', text: 'go' }); await s.settle();
  await s.rooms.say({ room: id, to: 'b', text: 'tell them' }); await s.settle();
  const asked = s.sessions.get('a/1').heard.find(text => /did you see it/.test(text));
  assert.match(asked, new RegExp(`Said in room/${id} since you last looked:\\n[^]*- b: the plan is blue`), 'an ask alone would come before what it is about');
  assert.deepEqual(s.said(id).slice(-3), ['b: the plan is blue', 'b: did you see it?', 'a: yes']);

  assert.match(await s.peers.call('a/1', 'read', { from: `room/${id}`, count: 10 }), /the person: go\n\n#\S+ the person to b: tell them\n\n#\S+ b: the plan is blue/);
  await assert.rejects(s.peers.call(await s.open('c'), 'read', { from: `room/${id}` }), /you are not in/);
});

test('those the person has start are woken at once: the first works out the parts, the rest read up', async t => {
  const heard = {};
  const s = await stage(t, ['a', 'b', 'c'], async ({ agent, text }) => { (heard[agent] ??= []).push(text); return 'PASS'; });
  await s.rooms.open({ agents: ['a', 'b', 'c'], first: ['c', 'a'], cwd: '/work', text: 'three things' }); await s.settle();
  assert.equal(heard.a.length, 1);
  assert.match(heard.a[0], /three things\n\nStart on it\..* b and c will be woken for the rest\. c starts on it with you /);
  assert.equal(heard.c.length, 1);
  assert.match(heard.c[0], /three things\n\na works out its parts and puts them on the list\. You start on it at the same time/);
  assert.equal(heard.b, undefined, 'who was not picked waits for a part');

  const alone = await stage(t, ['a', 'b'], async ({ agent, text }) => { (heard[`${agent}'`] ??= []).push(text); return 'PASS'; });
  await alone.rooms.open({ agents: ['a', 'b'], cwd: '/work', text: 'one thing' }); await alone.settle();
  assert.match(heard["a'"][0], /Start on it\./);
  assert.equal(heard["b'"], undefined, 'with nobody named it is the first member alone');
});

test('each member has a name of its own, of one kind in a room, in the language the room is opened in', async t => {
  const s = await stage(t, ['a', 'b', 'c'], async () => 'PASS');
  const names = async text => [...s.room(await s.rooms.open({ agents: ['a', 'b', 'c'], cwd: '/work', text })).seats().values()].map(({ name }) => name);
  const first = await names('把登录重做一下'), second = await names('再查一遍超时'), third = await names('fix the login');
  const kindOf = (names, lang) => KINDS.findIndex(kind => names.every(name => kind[lang].includes(name)));
  for (const name of [...first, ...second]) assert.match(name, /^[\u3400-\u9fff]{2}$/);
  for (const name of third) assert.match(name, /^[A-Z][a-z]+$/);
  assert.equal(new Set([...first, ...second, ...third]).size, 9);
  assert(kindOf(first, 'zh') >= 0 && kindOf(second, 'zh') >= 0 && kindOf(third, 'en') >= 0, 'the names of a room are of one kind');
  assert.notEqual(kindOf(first, 'zh'), kindOf(second, 'zh'), 'and another room is of another kind');
  for (const lang of ['zh', 'en']) {
    const all = KINDS.flatMap(kind => kind[lang]);
    assert.equal(new Set(all).size, all.length, 'a name tells its kind');
  }
  await s.settle();
});

test('a seat keeps its session while that one sleeps, and says so when it is lost', async t => {
  const play = async ({ text, agent }) => (/says to you/.test(text) ? `${agent} here` : 'PASS');
  const s = await stage(undefined, ['a', 'b'], play);
  const id = await s.rooms.open({ agents: ['a', 'b'], cwd: '/work', text: 'wait for me' }); await s.settle();
  await s.rooms.say({ room: id, to: 'b', text: 'remember the blue door' }); await s.settle();
  await s.rooms.dispose();

  const again = await stage(t, ['a', 'b'], play, s.dataRoot);
  const here = async sessions => {
    let last;
    for (let n = 0; n < 100; n++) {
      last = [...again.node.feed('hive').entries.values()].map(([, body]) => body.here).findLast(Boolean)?.sessions.map(({ key, busy, room, seat }) => `${key} ${busy ? 'busy' : 'idle'} ${room === id ? seat : '-'}`);
      if (String(last) === String(sessions)) return;
      await new Promise(resolve => setTimeout(resolve, 20));
    }
    assert.deepEqual(last, sessions);
  };
  await here(['a/1 idle a', 'b/2 idle b']);
  assert.equal(again.sessions.size, 0, 'none of them was opened for it');

  again.forgotten.add('b/2');
  await again.rooms.say({ room: id, to: 'b', text: 'which door?' }); await again.settle();
  const [heard] = again.sessions.get('b/1').heard;
  assert.match(heard, /^The session you worked in here could not be opened again/);
  assert.match(heard, /New:\n- the person: wait for me\n- the person: remember the blue door$/, 'what the room knows is told again, and what it is woken with once');
  assert.deepEqual(again.room(id).all().filter(record => record.afresh).map(({ by }) => by), ['b']);
  assert.equal(again.said(id).at(-1), 'b: b here');
  await here(['b/1 idle b', 'a/1 idle a']);
});

test('a record the host was cut off in costs only itself', async t => {
  const play = async ({ text, agent }) => (/says to you/.test(text) ? `${agent} here` : 'PASS');
  const s = await stage(undefined, ['a', 'b'], play);
  const id = await s.rooms.open({ agents: ['a', 'b'], cwd: '/work', text: 'wait for me' }); await s.settle();
  await s.rooms.dispose();
  await appendFile(join(s.dataRoot, 'hive', 'rooms.jsonl'), `{"room":"${id}","record":{"id":"9`);

  const again = await stage(undefined, ['a', 'b'], play, s.dataRoot);
  await again.settle();
  await again.rooms.say({ room: id, to: 'b', text: 'you there?' }); await again.settle();
  const said = again.said(id);
  assert.deepEqual(said.slice(-2), ['you: you there?', 'b: b here']);
  await again.rooms.dispose();

  const third = await stage(t, ['a', 'b'], play, s.dataRoot);
  await third.settle();
  assert.deepEqual(third.said(id), said, 'what was said after it is all there');
});

test('its own to-do list is how far a task is; particulars go to whoever does it', async t => {
  const s = await stage(t, ['a', 'b'], async ({ key, agent, text, call }) => {
    if (/opened a room/.test(text)) { const view = await call('work', { add: [{ title: '购物车', details: 'src/cart.js\nonly that file' }, { title: '优惠券', details: 'src/coupon.js' }] }); assert.doesNotMatch(view, /src\//); return 'PASS'; }
    if (!offered(text)) return 'PASS';
    assert.match(text, /"购物车": free[^\n]*\n  src\/cart\.js\n  only that file|"优惠券": free[^\n]*\n  src\/coupon\.js/);
    assert.equal(/src\/cart/.test(text) && /src\/coupon/.test(text), false, agent);
    await call('work', { take: offered(text) });
    s.peers.planned(key, [{ content: '写代码', status: 'completed' }, { content: '写测试', status: 'in_progress' }]);
    s.peers.planned(key, [{ content: 'alone', status: 'completed' }]);
    const [task] = [...s.room(id).board().values()].filter(each => each.who === agent);
    assert.deepEqual([task.steps, task.step], [['写代码', '写测试'], 1]);
    await call('work', { drop: task.id });
    return 'PASS';
  });
  const id = await s.rooms.open({ agents: ['a', 'b'], cwd: '/work', text: 'two things' }); await s.settle();
  assert([...s.room(id).board().values()].every(task => task.state === 'open' && task.why === ''));
});

test('who waits for the others is told what to do instead', async t => {
  let told;
  const s = await stage(t, ['a', 'b'], async ({ agent, text, call }) => {
    if (/opened a room/.test(text)) {
      const view = await call('work', { add: [{ title: 'one' }, { title: 'two', for: 'a' }] });
      await call('work', { take: idOf(view, 'one') });
      told = await call('wait', {});
      assert.match(await call('work', { done: 'ok' }), /one is done|is done\. Take what is free, or end your turn/);
      await call('work', { take: idOf(view, 'two') }); await call('work', { done: 'ok' });
      told += await call('wait', {});
    }
    return agent === 'b' ? 'PASS' : 'done';
  });
  await s.rooms.open({ agents: ['a', 'b'], cwd: '/work', text: 'two things' }); await s.settle();
  assert.match(told, /"one" is still yours: if your part is finished, say so.*"two" is free to take after that.*Do not wait for the others.*still open\. Do not wait for the others/);
});

test('what everybody lets go by is given to one of them, once; after that it waits for the person', async t => {
  const given = [];
  const s = await stage(t, ['a', 'b'], async ({ agent, text, call }) => {
    if (/opened a room/.test(text)) await call('work', { add: [{ title: 'dull' }] });
    const task = /Nobody took (t\w+)/.exec(text)?.[1];
    if (task) { given.push(agent); await call('work', { drop: 'cannot' }); }
    return 'PASS';
  });
  const id = await s.rooms.open({ agents: ['a', 'b'], cwd: '/work', text: 'a dull thing' }); await s.settle();
  assert.deepEqual(given, ['a']);
  assert.deepEqual(s.tasks(id), ['dull open']);
  assert.equal([...s.room(id).board().values()][0].why, 'cannot');
});

test('all answer the same on their own, then the first puts it together; who cannot is no hindrance', async t => {
  let sum;
  const s = await stage(t, ['a', 'b', 'c'], async ({ agent, text, call }) => {
    if (/has an answer of their own/.test(text)) { sum = text; return 'We agree.'; }
    if (agent === 'c') throw new Error('out of credit');
    assert.match(text, /each on their own/); assert.match(text, /\n  is this safe\?/);
    await tick(); await tick();
    const view = await call('work', { done: `${agent} says yes\nbecause` });
    assert.doesNotMatch(view, new RegExp(`${agent === 'a' ? 'b' : 'a'} says yes`));
    return 'PASS';
  });
  const id = await s.rooms.open({ agents: ['a', 'b', 'c'], cwd: '/work', each: true, text: 'is this safe?' }); await s.settle();
  assert.match(sum, /## A\na says yes\nbecause\n\n## B\nb says yes\nbecause\n\n## C\nout of credit/);
  assert.deepEqual(s.said(id), ['you: is this safe?', 'a: We agree.']);
  assert.deepEqual([...s.sessions.values()].map(each => each.turns), [2, 1, 1]);
});

test('a member asked by its plain name is the one in the room', async t => {
  const s = await stage(t, ['a', 'b'], async ({ key, text, call }) => {
    if (/opened a room/.test(text)) {
      assert.match(await call('send', { to: 'b', message: 'fine?' }), /is with B \(b\/2\)/);
      return `b says ${(await call('wait')).split('\n').at(-1)}`;
    }
    return `yes, from ${key}`;
  });
  const id = await s.rooms.open({ agents: ['a', 'b'], cwd: '/work', text: 'ask b' }); await s.settle();
  assert.deepEqual([...s.sessions.keys()], ['a/1', 'b/2']);
  assert.match(s.said(id).at(-1), /a: b says yes, from b\/2/);
});

test('a refused permission stops nobody: it is told, and goes on', async t => {
  const s = await stage(t, ['a'], async ({ text, call }) => {
    if (/opened a room/.test(text)) { await call('work', { add: { title: 'job' } }); await call('work', { take: idOf(await call('work', {}), 'job') }); throw Object.assign(new Error('not allowed'), { outcome: 'refused' }); }
    assert.match(text, /^The person did not allow what you wanted to do\. .*You still have/);
    await call('work', { done: 'another way' }); return 'PASS';
  });
  const id = await s.rooms.open({ agents: ['a'], cwd: '/work', text: 'do it' }); await s.settle();
  assert(!s.room(id).paused);
  assert.deepEqual(s.tasks(id), ['job done a another way']);
});

test('who cannot go on says why, and the next one takes over', async t => {
  const s = await stage(t, ['mute', 'sick', 'b'], async ({ agent, text, call }) => {
    if (agent === 'sick') throw new Error('out of credit\nand a long trace');
    if (/opened a room/.test(text)) { assert.doesNotMatch(text, /will be woken/); await call('work', { add: { title: 'all of it' } }); await call('work', { take: idOf(await call('work', {}), 'all of it') }); await call('work', { done: 'b did it' }); }
    return 'done';
  });
  const id = await s.rooms.open({ agents: ['mute', 'sick', 'b'], cwd: '/work', text: 'do it' }); await s.settle();
  assert.deepEqual(s.room(id).all().filter(record => record.trouble).map(({ by, trouble }) => [by, trouble]), [['mute', 'no model is chosen'], ['sick', 'out of credit']]);
  assert.deepEqual(s.tasks(id), ['all of it done b b did it']);
});

test('a room that only makes work for itself stops and asks', async t => {
  const s = await stage(t, ['a', 'b'], async ({ text, call }) => {
    if (/opened a room/.test(text)) { await call('work', { add: { title: 'round' } }); return 'PASS'; }
    if (offered(text)) { await call('work', { take: offered(text) }); await call('work', { done: 'and another', add: { title: 'round' } }); }
    return 'PASS';
  });
  const id = await s.rooms.open({ agents: ['a', 'b'], cwd: '/work', text: 'never ending' }); await s.settle();
  assert(s.room(id).paused);
  assert.match(s.said(id).at(-1), /back and forth 60 times/);
  assert.equal([...s.sessions.values()].reduce((n, each) => n + each.turns, 0), 60);
});

test('a person gives work out, adds some, and speaks to one; nobody else is woken', async t => {
  const s = await stage(t, ['a', 'b', 'c'], async ({ text, call, agent }) => {
    const given = /gives you (t\w+)/.exec(text);
    if (given) { assert.equal(agent, 'c'); await call('work', { done: 'c did it' }); return ''; }
    if (/says to you/.test(text)) return `${agent} here`;
    if (offered(text)) { await call('work', { drop: 'not mine' }).catch(() => {}); return ''; }
    return 'PASS';
  });
  const id = await s.rooms.open({ agents: ['a', 'b', 'c'], cwd: '/work', text: 'wait for me' }); await s.settle();
  await s.rooms.say({ room: id, to: 'b', text: 'you there?' }); await s.settle();
  assert.deepEqual([...s.sessions.keys()], ['a/1', 'b/2']);
  assert.deepEqual(s.said(id).slice(1), ['you: you there?', 'b: b here']);
  await s.rooms.add({ room: id, title: 'a chore' }); await s.settle();
  const [task] = s.room(id).board().values();
  assert.deepEqual([task.state, ...[...s.sessions.values()].map(each => each.turns)], ['open', 4, 2, 1], 'offered to each once, given to one, then left free');
  await s.rooms.assign({ room: id, task: task.id, to: 'c' }); await s.settle();
  assert.deepEqual(s.tasks(id), ['a chore done c c did it']);
});

test('unread overflow names omitted count, long say/done show read hints and cut counts, read(room/id/task) returns full text, and peers lists rooms with unread count', async t => {
  const longText = `first line\n${'z'.repeat(4200)}`;
  let bPeersBefore, bView, bTaskFull, aTaskId;
  const s = await stage(t, ['a', 'b'], async ({ agent, text, call }) => {
    if (agent === 'a' && /opened a room/.test(text)) {
      const view = await call('work', { add: [{ title: 'audit', details: 'check everything' }] });
      aTaskId = idOf(view, 'audit');
      assert.match(aTaskId, /^t[0-9a-z]{5}$/);
      await call('work', { take: aTaskId });
      await call('work', { done: longText });
      const room = `room/${id}`;
      for (let i = 1; i <= 14; i++) await call('send', { to: room, message: i === 14 ? `last line\nsecond line\n${'q'.repeat(4100)}` : `msg ${i}` });
      return 'PASS';
    }
    if (agent === 'b' && /check in/.test(text)) {
      bView = text;
      bTaskFull = await call('read', { from: `room/${id}/${aTaskId}` });
      return 'PASS';
    }
    return 'PASS';
  });
  const id = await s.rooms.open({ agents: ['a', 'b'], cwd: '/work', text: 'start here' });
  await s.settle();
  const aPeers = await s.peers.call('a/1', 'peers');
  assert.match(aPeers, new RegExp(`You are a/1, on the device ${s.rooms.self}\\.`));
  assert.match(aPeers, new RegExp(`Rooms you are in[\\s\\S]*- room/${id} "start here", as a: 0 unread`));
  await s.rooms.say({ room: id, to: 'b', text: 'check in' });
  await s.settle();
  assert.match(bView, new RegExp(`- \\(3 before these are not shown: read room/${id} to see them\\)`));
  assert.match(bView, new RegExp(`- a: last line \\[all of it: read room/${id}\\]`));
  assert.match(bView, new RegExp(`"audit": done by a: first line \\[all of it: read room/${id}/${aTaskId}\\]`));
  assert.match(bTaskFull, new RegExp(`^${aTaskId} "audit": done, a[\\s\\S]*check everything[\\s\\S]*Result:\\nfirst line\\n`));
  assert.match(bTaskFull, /\(cut here: it was 4211 characters\)/);
  const bKey = [...s.sessions.keys()].find(key => key.startsWith('b/'));
  bPeersBefore = await s.peers.call(bKey, 'peers');
  assert.match(bPeersBefore, new RegExp(`- room/${id} "start here", as b: 0 unread`));
});

test('refused delivery rolls back only the undelivered batch without replaying earlier read messages', async t => {
  const s = await stage(t, ['a', 'b'], async ({ agent, text, call }) => {
    if (agent === 'a' && /post batch 1/.test(text)) {
      await call('send', { to: `room/${id}`, message: 'old-1' });
      await call('send', { to: `room/${id}`, message: 'old-2' });
      return 'PASS';
    }
    if (agent === 'a' && /post batch 2/.test(text)) {
      await call('send', { to: `room/${id}`, message: 'fresh-3' });
      return 'PASS';
    }
    if (agent === 'a' && /ask b/.test(text)) {
      await call('send', { to: `room/${id}`, message: 'news-before-ask' });
      await call('send', { to: `room/${id}/b`, message: 'direct question' });
      return 'PASS';
    }
    return 'PASS';
  });
  const id = await s.rooms.open({ agents: ['a', 'b'], cwd: '/work', text: 'begin' });
  await s.settle();
  await s.rooms.say({ room: id, to: 'a', text: 'post batch 1' }); await s.settle();
  await s.rooms.say({ room: id, to: 'b', text: 'read batch 1' }); await s.settle();
  const bKey = [...s.sessions.keys()].find(key => key.startsWith('b/'));
  const bSession = s.sessions.get(bKey);
  assert.match(bSession.heard.at(-1), /- a: old-1\n- a: old-2/);

  // Now b refuses the next wake carrying post-batch-2 + fresh-3 + direct-4 (3 unread; old-1/old-2 stay read).
  await s.rooms.say({ room: id, to: 'a', text: 'post batch 2' }); await s.settle();
  bSession.refuses = true;
  await s.rooms.say({ room: id, to: 'b', text: 'direct-4' }); await s.settle();
  assert.match(await s.peers.call(bKey, 'peers'), new RegExp(`- room/${id} "begin", as b: 3 unread`), 'only the 3 undelivered messages are unread, not old-1/old-2');
  s.peers.ended(bKey);

  // Recover b: next wake shows fresh-3 and direct-4, and does NOT replay old-1 or old-2.
  bSession.refuses = false;
  await s.rooms.say({ room: id, to: 'b', text: 'recover-5' }); await s.settle();
  const recovered = bSession.heard.at(-1);
  assert.match(recovered, /- a: fresh-3/);
  assert.match(recovered, /- the person: direct-4/);
  assert.doesNotMatch(recovered, /old-1|old-2/);

  // Non-wake delivery (direct ask with room news) also rolls back room news when refused.
  bSession.refuses = true;
  await s.rooms.say({ room: id, to: 'a', text: 'ask b' }); await s.settle();
  assert.match(await s.peers.call(bKey, 'peers'), new RegExp(`- room/${id} "begin", as b: 2 unread`));
  s.peers.ended(bKey);
  bSession.refuses = false;
  await s.rooms.say({ room: id, to: 'b', text: 'after ask refusal' }); await s.settle();
  assert.match(bSession.heard.at(-1), /- a: news-before-ask/);
});

test('refused delivery after seat.lost rolls back both seat.lost and directId so the next wake delivers full history', async t => {
  const play = async ({ text, agent }) => (/says to you/.test(text) ? `${agent} ok` : 'PASS');
  const s = await stage(undefined, ['a', 'b'], play);
  const id = await s.rooms.open({ agents: ['a', 'b'], cwd: '/work', text: 'history-1' }); await s.settle();
  await s.rooms.say({ room: id, to: 'b', text: 'history-2' }); await s.settle();
  await s.rooms.dispose();

  // Restart with b's old session forgotten -> opening b triggers seat.lost, then refuse that first delivery!
  const again = await stage(t, ['a', 'b'], play, s.dataRoot);
  again.forgotten.add('b/2');
  let refuseNext = true;
  const origOpen = again.peers.open.bind(again.peers);
  again.peers.open = async (...args) => {
    const key = await origOpen(...args);
    if (refuseNext && key.startsWith('b/')) {
      refuseNext = false;
      again.sessions.get(key).refuses = true;
    }
    return key;
  };
  await again.rooms.say({ room: id, to: 'b', text: 'direct-lost-3' }); await again.settle();
  const bNewKey = [...again.sessions.keys()].find(key => key.startsWith('b/'));
  assert.equal(again.sessions.get(bNewKey).turns, 0, 'first delivery after seat.lost was refused');
  // Unblock and wake again: seat.lost notice AND history-1, history-2, AND rolled-back direct-lost-3 must all arrive!
  again.sessions.get(bNewKey).refuses = false;
  await again.rooms.say({ room: id, to: 'b', text: 'direct-recover-4' }); await again.settle();
  const [heard] = again.sessions.get(bNewKey).heard;
  assert.match(heard, /^The session you worked in here could not be opened again/);
  assert.match(heard, /- the person: history-1/);
  assert.match(heard, /- the person: history-2/);
  assert.match(heard, /- the person: direct-lost-3/);
});

test('task for ownership rejects other members while owner is healthy and opens automatically when owner is out', async t => {
  let bGate, aTakeForErr, aTakeDoingErr, aSawFor, bSawFor;
  const bHold = new Promise(resolve => { bGate = resolve; });
  const s = await stage(t, ['a', 'b'], async ({ agent, text, call }) => {
    if (agent === 'a' && /opened a room/.test(text)) {
      const view = await call('work', { add: [{ title: 'mine-only', for: 'b' }, { title: 'b-active', for: 'b' }] });
      aSawFor = view;
      const forB = idOf(view, 'mine-only');
      try { await call('work', { take: forB }); } catch (error) { aTakeForErr = error.message; }
      return 'PASS';
    }
    if (agent === 'b' && offered(text)) {
      const taskId = offered(text);
      bSawFor = text;
      await call('work', { take: taskId });
      await bHold;
      throw new Error('b crashed');
    }
    if (agent === 'a' && /try take active/.test(text)) {
      const doingTask = [...s.room(id).board().values()].find(task => task.state === 'doing');
      try { await call('work', { take: doingTask.id }); } catch (error) { aTakeDoingErr = error.message; }
      return 'PASS';
    }
    if (agent === 'a' && offered(text)) {
      await call('work', { take: offered(text) });
      await call('work', { done: 'a took over' });
      return 'PASS';
    }
    return 'PASS';
  });
  const id = await s.rooms.open({ agents: ['a', 'b'], cwd: '/work', text: 'split with for' });
  // Wait for b to claim one of its two tasks and pause on bHold.
  await until(() => [...s.room(id).board().values()].some(task => task.state === 'doing' && task.who === 'b'));
  assert.match(aSawFor, /"mine-only": free, for b/);
  assert.match(aTakeForErr, /is for b; leave it to it/);
  // While b is alive and busy on its task, a is NOT offered the other for:b task and gets distinct error on doing task.
  await s.rooms.say({ room: id, to: 'a', text: 'try take active' });
  await until(() => Boolean(aTakeDoingErr));
  assert.match(aTakeDoingErr, /is with b/);
  assert.equal([...s.room(id).board().values()].filter(task => task.state === 'open').length, 1);

  // Now b crashes (becomes out): both tasks open to a automatically!
  bGate();
  await s.settle();
  assert.match(bSawFor, /"b-active": free, for you/);
  assert.deepEqual(s.tasks(id), ['mine-only done a a took over', 'b-active done a a took over']);
});

test('finish review drops stale queued wakes when new tasks arrive, deduplicates per cycle, and falls back cleanly on refusal', async t => {
  let releaseA;
  const aBusy = new Promise(resolve => { releaseA = resolve; });
  const aFinishes = [];
  const s = await stage(t, ['a', 'b'], async ({ agent, text, call }) => {
    if (agent === 'a' && /opened a room/.test(text)) {
      const view = await call('work', { add: [{ title: 't1' }] });
      await call('work', { take: idOf(view, 't1') });
      await call('work', { done: 't1 ok' });
      // Stay busy while #finish queues a review wake and then a new task arrives!
      await aBusy;
      return 'PASS';
    }
    if (agent === 'a' && /Every task in/.test(text)) {
      aFinishes.push(text);
      return 'final summary after t2';
    }
    if (agent === 'b' && offered(text)) {
      await call('work', { take: offered(text) });
      await call('work', { done: 't2 ok' });
      return 'PASS';
    }
    return 'PASS';
  });
  const id = await s.rooms.open({ agents: ['a', 'b'], cwd: '/work', text: 'staged finish' });
  // Wait for t1 to finish and #finish to queue cycle 1 while a is still busy.
  await until(() => [...s.room(id).board().values()].some(task => task.state === 'done'));
  await tick(); await tick();
  // Before a finishes its turn, add t2 -> cycle 1 finish wake becomes stale!
  await s.rooms.add({ room: id, title: 't2' });
  // Let b finish t2 before a becomes idle, triggering cycle 2 finish wake while cycle 1 is still in a's inbox.
  await until(() => [...s.room(id).board().values()].filter(task => task.state === 'done').length >= 2);
  await tick(); await tick();
  releaseA();
  await s.settle();
  assert.equal(aFinishes.length, 1, 'stale cycle 1 wake was dropped; only cycle 2 was delivered once');
  assert.match(aFinishes[0], /"t2": done by b: t2 ok/);
  assert.equal(s.room(id).all().filter(record => record.finished).at(-1).finished, 2);

  // Fallback when first reviewer (mute) refuses delivery: no misleading finished record for mute; b takes over.
  const reviewedBy = [];
  const s2 = await stage(t, ['mute', 'b'], async ({ agent, text, call }) => {
    if (agent === 'b' && /opened a room/.test(text)) {
      const view = await call('work', { add: [{ title: 'solo' }] });
      await call('work', { take: idOf(view, 'solo') });
      await call('work', { done: 'solo done' });
      return 'PASS';
    }
    if (/Every task in/.test(text)) {
      reviewedBy.push(agent);
      return 'b reviewed it';
    }
    return 'PASS';
  });
  const id2 = await s2.rooms.open({ agents: ['mute', 'b'], cwd: '/work', text: 'fallback finish' });
  await s2.settle();
  assert.deepEqual(reviewedBy, ['b']);
  const finRecords = s2.room(id2).all().filter(record => record.finished);
  assert.deepEqual(finRecords.map(({ by, finished }) => [by, finished]), [['b', 1]]);
});

test('group message with @seat wakes only the mentioned member and ignores emails or expect_reply: false', async t => {
  const s = await stage(t, ['a', 'b', 'c'], async ({ agent, text, call }) => {
    if (agent === 'a' && /opened a room/.test(text)) {
      const room = `room/${id}`;
      assert.match(await call('send', { to: room, message: 'contact user@b.com or @b/pkg without waking' }), /It wakes nobody/);
      assert.match(await call('send', { to: room, message: '@b fyi only', expect_reply: false }), /It wakes nobody/);
      assert.match(await call('send', { to: room, message: 'Hey @b, please check auth.js' }), /Woke b/);
      return 'PASS';
    }
    return 'PASS';
  });
  const id = await s.rooms.open({ agents: ['a', 'b', 'c'], cwd: '/work', text: 'mention test' });
  await s.settle();
  const bKey = [...s.sessions.keys()].find(key => key.startsWith('b/'));
  const cKey = [...s.sessions.keys()].find(key => key.startsWith('c/'));
  assert.equal(cKey, undefined, 'unmentioned seat c is never woken');
  assert.equal(s.sessions.get(bKey).turns, 1, 'b is woken once for the explicit @b mention');
  assert.match(s.sessions.get(bKey).heard[0], /^a says to you in room\/\w+:\n\nHey @b, please check auth\.js/);
  // Unmentioned seat c still sees the @b message as unread and formatted as `- a to b:` on its next wake.
  await s.rooms.say({ room: id, to: 'c', text: 'catch up' });
  await s.settle();
  const cAfter = [...s.sessions.keys()].find(key => key.startsWith('c/'));
  assert.match(s.sessions.get(cAfter).heard[0], /- a to b: Hey @b, please check auth\.js/);
});

test('host restart persists room.told atomically without ghost unreads or stalled finish review', async t => {
  const reviews = [];
  const play = async ({ agent, text, call }) => {
    if (agent === 'a' && /opened a room/.test(text)) {
      const view = await call('work', { add: [{ title: 'item' }] });
      await call('work', { take: idOf(view, 'item') });
      await call('work', { done: 'item done' });
      await call('send', { to: `room/${id}`, message: 'seen before restart' });
      return 'PASS';
    }
    if (/Every task in/.test(text)) { reviews.push(agent); return 'summary ok'; }
    return 'PASS';
  };
  let id;
  const s = await stage(undefined, ['a', 'b'], play);
  id = await s.rooms.open({ agents: ['a', 'b'], cwd: '/work', text: 'persist test' });
  await s.settle();
  await s.rooms.say({ room: id, to: 'b', text: 'sync b before restart' });
  await s.settle();
  assert.deepEqual(reviews, ['a']);
  await s.rooms.dispose();

  // Atomic state.json exists with no leftover .new temp file.
  const files = await readdir(join(s.dataRoot, 'hive'));
  assert(files.includes('state.json'));
  assert(!files.some(name => name.endsWith('.new')));

  // Restart: b resumes with ZERO ghost unread messages, and resuming does NOT re-trigger completed finish review.
  const again = await stage(undefined, ['a', 'b'], play, s.dataRoot);
  await again.settle();
  await again.rooms.say({ room: id, to: 'b', text: 'after restart' });
  await again.settle();
  const bAfter = again.sessions.get('b/2').heard[0];
  assert.doesNotMatch(bAfter, /New:/, 'messages seen before restart do not reappear as New:');
  assert.deepEqual(reviews, ['a'], 'completed finish review is not re-run after restart');
  await again.rooms.dispose();

  // Simulate crash before `{ finished }` was persisted: strip finished record from rooms.jsonl and restart.
  const logFile = join(s.dataRoot, 'hive', 'rooms.jsonl');
  const keptRows = (await readFile(logFile, 'utf8')).split('\n').filter(Boolean).filter(line => !JSON.parse(line).record?.finished);
  await writeFile(logFile, `${keptRows.join('\n')}\n`);
  const third = await stage(t, ['a', 'b'], play, s.dataRoot);
  await third.settle();
  await third.rooms.say({ room: id, to: 'b', text: 'wake room' });
  await third.settle();
  assert.deepEqual(reviews, ['a', 'a'], 'unfinished review recovers cleanly on resume without stalling');
});

test('nextTaskId avoids board collisions and room.seats stays in deterministic RoomLog before() order', async t => {
  const scripted = ['dup01', 'dup01', 'ok123'];
  let idx = 0;
  const fresh = nextTaskId(new Map([['tdup01', {}]]), () => scripted[idx++]);
  assert.equal(fresh, 'tok123');

  // Deliver seat records in reverse order on one host and forward order on another: both converge on identical order.
  const rOpen = { id: '1.h1.a', at: [1, 'h1'], time: Date.now(), by: 'you', open: { title: 'order', cwd: '/work' } };
  const rSeatA = { id: '2.h1.b', at: [2, 'h1'], time: Date.now(), by: 'you', seat: { id: 'alpha', agent: 'a', node: 'h1', label: 'A' } };
  const rSeatB = { id: '3.h2.c', at: [3, 'h2'], time: Date.now(), by: 'you', seat: { id: 'beta', agent: 'b', node: 'h2', label: 'B' } };
  const host1 = await stage(t, ['a'], async () => 'PASS', undefined, 'n1');
  const host2 = await stage(t, ['b'], async () => 'PASS', undefined, 'n2');
  const r1 = host1.node.feed('t/sync1'), r2 = host2.node.feed('t/sync1');
  void r1; void r2;
  // Replay records via join in opposite orders.
  const f1 = host1.node.feed('t/rord'), f2 = host2.node.feed('t/rord');
  f1.append(rOpen); f1.append(rSeatA); f1.append(rSeatB);
  f2.append(rOpen); f2.append(rSeatB); f2.append(rSeatA);
  const w1 = host1.node.link(host2.node.id, frame => setImmediate(() => w2.receive(JSON.parse(JSON.stringify(frame)))));
  const w2 = host2.node.link(host1.node.id, frame => setImmediate(() => w1.receive(JSON.parse(JSON.stringify(frame)))));
  host1.rooms.join('rord', host2.node.id);
  host2.rooms.join('rord', host1.node.id);
  for (let n = 0; n < 30; n++) await tick();
  // Verify through labelOf/reach/RoomLog that both hosts hold seats in canonical before() order: ['alpha', 'beta'].
  assert.deepEqual([...host1.room('rord').seats().keys()], ['alpha', 'beta']);
  assert.deepEqual([...host2.room('rord').seats().keys()], ['alpha', 'beta']);
  // Verify #known seat order via error message listing room.seats.keys() in insertion order!
  await assert.rejects(host1.rooms.reach('room/rord/nobody'), /there are alpha, beta$/);
  await assert.rejects(host2.rooms.reach('room/rord/nobody'), /there are alpha, beta$/);
});

test('restarted host wakes orphaned doing seat via level-triggered patrol when another task is added', async t => {
  let root, releaseCrash;
  const crashHold = new Promise(resolve => { releaseCrash = resolve; });
  const s1 = await stage(t, ['a', 'b'], async ({ agent, text, call }) => {
    if (/opened a room/.test(text)) {
      const view = await call('work', { add: [{ title: 'orphan job', for: 'a' }] });
      await call('work', { take: idOf(view, 'orphan job') });
      // Stay mid-turn so host 1 crashes before rested()/#letGo runs, leaving the task in `doing` on disk.
      await crashHold;
      return 'never';
    }
    return 'PASS';
  });
  root = s1.dataRoot;
  const id = await s1.rooms.open({ agents: ['a', 'b'], cwd: '/work', text: 'start' });
  await until(() => s1.room(id).board().size > 0);
  const orphanId = [...s1.room(id).board().keys()][0];
  await until(() => s1.room(id).board().get(orphanId)?.state === 'doing');
  assert.equal(s1.room(id).board().get(orphanId).state, 'doing');
  await s1.rooms.dispose();
  t.after(() => releaseCrash());

  // Host 2 restarts on same dataRoot: room starts resting, then a new task for b clears resting and patrols a's orphaned doing task.
  const nudged = [];
  const s2 = await stage(t, ['a', 'b'], async ({ agent, text, call }) => {
    if (agent === 'a' && /You still have/.test(text)) {
      nudged.push(text);
      await call('work', { done: 'recovered after restart' });
      return 'done';
    }
    const offeredId = offered(text);
    if (offeredId) { await call('work', { take: offeredId }); await call('work', { done: `${agent} finished` }); }
    return 'PASS';
  }, root);
  await s2.rooms.add({ room: id, title: 'unrelated task for b', to: 'b' });
  await s2.settle();
  assert.equal(nudged.length, 1, 'level-triggered patrol woke orphaned seat a without direct message to a');
  assert.equal(s2.room(id).board().get(orphanId).state, 'done');
  assert.equal(s2.room(id).board().get(orphanId).result, 'recovered after restart');
});

test('dual-held tasks prefer doing over need and notify when either held task is taken away', async t => {
  let secondHeld, doneRes;
  const s = await stage(t, ['a', 'b'], async ({ agent, text, call }) => {
    if (agent === 'a' && /opened a room/.test(text)) {
      const view = await call('work', { add: [{ title: 'first need', for: 'a' }, { title: 'second doing', for: 'a' }] });
      await call('work', { take: idOf(view, 'first need') });
      await call('work', { ask: 'which option?' });
      secondHeld = idOf(view, 'second doing');
      return 'asked on first';
    }
    if (agent === 'a' && /finish your doing task/.test(text)) {
      doneRes = await call('work', { done: 'completed doing task' });
      return 'finished doing';
    }
    return 'PASS';
  });
  const id = await s.rooms.open({ agents: ['a', 'b'], cwd: '/work', text: 'dual hold' });
  await s.settle();
  const [t1, t2] = [...s.room(id).board().values()];
  assert.equal(t1.state, 'need');
  assert.equal(t2.id, secondHeld);

  // Inject a concurrent CRDT record giving `a` the second task (`doing`) while `a` still holds `t1` (`need`).
  const rExtra = { id: `99.remote.x`, at: [99, 'remote'], time: Date.now(), by: 'remote', task: t2.id, on: t2.rev, change: { state: 'doing', who: 'a' } };
  const otherNode = await stage(t, ['b'], async () => 'PASS', undefined, 'remote');
  otherNode.node.feed(`t/${id}`).append(rExtra);
  const w1 = s.node.link(otherNode.node.id, frame => setImmediate(() => w2.receive(JSON.parse(JSON.stringify(frame)))));
  const w2 = otherNode.node.link(s.node.id, frame => setImmediate(() => w1.receive(JSON.parse(JSON.stringify(frame)))));
  s.rooms.join(id, otherNode.node.id);
  for (let n = 0; n < 30 && s.room(id).board().get(t2.id)?.state !== 'doing'; n++) await tick();
  assert.equal(s.room(id).board().get(t2.id).state, 'doing');

  // Now `a` calls work(done): must target `t2` (doing), NOT `t1` (need)!
  await s.rooms.say({ room: id, to: 'a', text: 'finish your doing task' });
  await s.settle();
  assert.match(doneRes, new RegExp(`${t2.id} is done`));
  assert.equal(s.room(id).board().get(t2.id).state, 'done');
  assert.equal(s.room(id).board().get(t1.id).state, 'need', 'need task stays intact while doing task finishes');

  // Now give `a` a third doing task concurrently and have `b` take `t1`: `a` must be told "Leave it as it is." for `t1`.
  await s.rooms.add({ room: id, title: 'third doing', to: 'a' });
  await s.settle();
  const t3 = [...s.room(id).board().values()].find(t => t.title === 'third doing');
  const r3 = { id: `100.remote.y`, at: [100, 'remote'], time: Date.now(), by: 'remote', task: t3.id, on: t3.rev, change: { state: 'doing', who: 'a' } };
  otherNode.node.feed(`t/${id}`).append(r3);
  for (let n = 0; n < 30 && s.room(id).board().get(t3.id)?.state !== 'doing'; n++) await tick();
  const heardBefore = s.sessions.get('a/1').heard.length;
  const rTake1 = { id: `101.remote.z`, at: [101, 'remote'], time: Date.now(), by: 'b', task: t1.id, on: t1.rev, change: { state: 'doing', who: 'b' } };
  otherNode.node.feed(`t/${id}`).append(rTake1);
  await s.settle();
  assert.ok(s.sessions.get('a/1').heard.slice(heardBefore).some(m => m.includes(`${t1.id} "first need"`) && m.includes('Leave it as it is.')), 'notified about lost held task even while holding another task');
});

test('finish review summary is not swallowed when reviewer posts to room mid-turn, and batch work(add) supports forward needs and rejects cycles atomically', async t => {
  let batchErr, cycleErr, partialErr;
  const s = await stage(t, ['a', 'b'], async ({ agent, text, call }) => {
    if (/opened a room/.test(text)) {
      // Atomic failure: invalid second task must not leave first task on the board.
      try { await call('work', { add: [{ title: 'ShouldNotLand' }, { title: '' }] }); } catch (error) { partialErr = error; }
      // Cycle rejection: mutual forward dependency must throw and add zero tasks.
      try { await call('work', { add: [{ title: 'CycleA', needs: ['CycleB'] }, { title: 'CycleB', needs: ['CycleA'] }] }); } catch (error) { cycleErr = error; }
      // Self-cycle rejection.
      try { await call('work', { add: [{ title: 'SelfLoop', needs: ['SelfLoop'] }] }); } catch (error) { batchErr = error; }
      // Valid forward reference inside same batch: Deploy references Build listed after it.
      const view = await call('work', { add: [{ title: 'Deploy', needs: ['Build'] }, { title: 'Build' }] });
      await call('work', { take: idOf(view, 'Build') });
      await call('work', { done: 'built' });
      return 'started';
    }
    if (/Every task in/.test(text)) {
      // Post a status note to the room mid-turn (sets seat.spoke = true), then return final closing summary!
      await call('send', { to: `room/${id}`, message: 'Quick note before final summary.' });
      return 'All verified.\nBuild and deploy are green.';
    }
    const offeredId = offered(text);
    if (offeredId) { await call('work', { take: offeredId }); await call('work', { done: 'deployed' }); }
    return 'PASS';
  });
  const id = await s.rooms.open({ agents: ['a', 'b'], cwd: '/work', text: 'batch and finish' });
  await s.settle();
  assert.match(partialErr?.message ?? '', /needs a title/);
  assert.match(cycleErr?.message ?? '', /cycle/);
  assert.match(batchErr?.message ?? '', /cycle/);
  const board = [...s.room(id).board().values()];
  assert.deepEqual(board.map(t => t.title), ['Deploy', 'Build'], 'failed batches added zero tasks');
  assert.deepEqual(board[0].needs, [board[1].id], 'forward reference resolved to Build id');
  assert.ok(board.every(t => t.state === 'done'));
  const toPerson = s.room(id).all().filter(r => r.say && r.to?.includes('you'));
  assert.ok(toPerson.some(r => /All verified\.\nBuild and deploy are green\./.test(r.say)), 'finish closing summary reached the person despite mid-turn send to room');
});

test('seat display names work across send, for, @mention, and room commands; multi-room routing prefers active room and peers lists asleep seats', async t => {
  const bHeard = [], peersSeen = [];
  let seatBName = '', r1, r2;
  const s = await stage(t, ['a', 'b'], async ({ agent, text, call }) => {
    if (agent === 'a' && /opened a room/.test(text) && /中文房间/.test(text)) {
      const seatB = [...s.room(r1).seats().values()].find(seat => seat.id === 'b');
      seatBName = seatB.name;
      assert.ok(seatBName && /[^\x00-\x7f]/.test(seatBName), `expected Chinese seat name, got ${seatBName}`);
      // Use display name in work(add for), @mention in group post, and direct send(to: seatBName).
      await call('work', { add: [{ title: 'named task', for: seatBName }] });
      const postReply = await call('send', { to: `room/${r1}`, message: `@${seatBName} 请检查一下` });
      assert.match(postReply, /Woke b/);
      await call('send', { to: seatBName, message: 'direct by name' });
      assert.match(await call('wait'), /b replied by name/);
      return 'done r1';
    }
    if (agent === 'b' && /direct by name/.test(text)) return 'b replied by name';
    if (agent === 'b' && /says to you/.test(text)) { bHeard.push(text); return 'PASS'; }
    if (agent === 'b' && /named task/.test(text)) {
      const offeredId = offered(text);
      if (offeredId) { await call('work', { take: offeredId }); await call('work', { done: 'b done' }); }
      return 'PASS';
    }
    if (agent === 'a' && /ask in room 1/.test(text)) {
      await call('send', { to: 'b', message: 'routed to active room 1' });
      await call('wait');
      return 'asked in r1';
    }
    if (agent === 'a' && /check asleep/.test(text)) {
      peersSeen.push(await call('peers'));
      return 'checked';
    }
    if (agent === 'b' && /routed to active room 1/.test(text)) return 'reply in r1';
    return 'PASS';
  });
  r1 = await s.rooms.open({ title: '中文房间协作', agents: ['a', 'b'], cwd: '/work', text: '中文房间开工' });
  await s.settle();
  assert.ok(bHeard.some(m => m.includes(`@${seatBName}`)), 'Chinese @seat.name woke seat b');
  assert.equal([...s.room(r1).board().values()][0].for, 'b', 'work(add for: seat.name) canonicalized to seat.id');

  // Room command say() with seat display name works too.
  await s.rooms.say({ room: r1, to: seatBName, text: 'person speaks by name' });
  await s.settle();
  const aKey = [...s.sessions.keys()].find(k => k.startsWith('a/'));
  const bKey = [...s.sessions.keys()].find(k => k.startsWith('b/'));
  assert.ok(s.sessions.get(bKey).heard.some(m => /person speaks by name/.test(m)));

  // Second room sharing the SAME live seats (via agent work(title, with)): speaking in older r1 routes `send(to: 'b')` to r1 (active turn room), not newer r2!
  const r2View = await s.peers.call(aKey, 'work', { title: 'Second Room', with: [bKey] });
  s.peers.ended(aKey);
  r2 = /^room\/(\w+)/.exec(r2View)[1];
  await s.rooms.say({ room: r1, to: 'a', text: 'ask in room 1' });
  await s.settle();
  assert.ok(s.room(r1).all().some(r => r.say === 'routed to active room 1'), 'ask recorded in active room r1');
  assert.equal(s.room(r2).all().some(r => r.say === 'routed to active room 1'), false, 'ask did not leak into newer room r2');

  // Evict b's live session (`gone`): peers called by a lists b as asleep!
  s.sessions.delete(bKey);
  s.peers.gone(bKey);
  await s.rooms.say({ room: r1, to: 'a', text: 'check asleep' });
  await s.settle();
  assert.match(peersSeen[0], new RegExp(`- ${bKey}: .*asleep \\(room\\/`));
});

test('dropping a task clears prior question, options, and answer, and restart compacts duplicate rows in rooms.jsonl', async t => {
  const s1 = await stage(t, ['a', 'b'], async ({ agent, text, call }) => {
    if (/opened a room/.test(text)) {
      const view = await call('work', { add: [{ title: 'qa task', for: 'a' }] });
      await call('work', { take: idOf(view, 'qa task') });
      await call('work', { ask: 'Postgres or SQLite?', options: ['pg', 'sqlite'] });
      return 'waiting answer';
    }
    if (/The answer: pg/.test(text)) {
      await call('work', { drop: 'cannot reach db' });
      return 'dropped';
    }
    return 'PASS';
  });
  const id = await s1.rooms.open({ agents: ['a', 'b'], cwd: '/work', text: 'qa drop test' });
  await s1.settle();
  const taskId = [...s1.room(id).board().keys()][0];
  await s1.rooms.answer({ room: id, task: taskId, text: 'pg' });
  await s1.settle();
  const afterDrop = s1.room(id).board().get(taskId);
  assert.equal(afterDrop.state, 'open');
  assert.equal(afterDrop.question, null, 'drop cleared stale question');
  assert.deepEqual(afterDrop.options, [], 'drop cleared stale options');
  assert.equal(afterDrop.answer, null, 'drop cleared stale answer');
  await s1.rooms.dispose();

  // Append duplicate record rows + 6 redundant seat binding rows to rooms.jsonl and restart.
  const file = join(s1.dataRoot, 'hive', 'rooms.jsonl');
  const beforeText = await readFile(file, 'utf8');
  const firstRecordLine = beforeText.trim().split('\n').find(line => JSON.parse(line).record);
  const extra = [
    firstRecordLine,
    firstRecordLine,
    ...Array.from({ length: 6 }, (_, i) => JSON.stringify({ room: id, seat: 'a', handle: `a/${i + 10}`, cwd: `/work/${i}` })),
  ].join('\n') + '\n';
  await appendFile(file, extra, 'utf8');
  const bloatedLines = (await readFile(file, 'utf8')).trim().split('\n').length;

  const s2 = await stage(t, ['a', 'b'], async () => 'PASS', s1.dataRoot);
  await s2.rooms.ready;
  const compactedLines = (await readFile(file, 'utf8')).trim().split('\n').length;
  assert.ok(compactedLines < bloatedLines - 5, `expected compaction (${compactedLines} < ${bloatedLines - 5})`);
  // Latest binding (`a/15`, `/work/5`) is preserved in the compacted file.
  const compactedRows = (await readFile(file, 'utf8')).trim().split('\n').map(line => JSON.parse(line));
  const aBindings = compactedRows.filter(row => !row.record && row.seat === 'a');
  assert.deepEqual(aBindings, [{ room: id, seat: 'a', handle: 'a/15', cwd: '/work/5' }]);
});

test('at random: no task is left in idle hands, and nothing runs on for ever', async () => {
  const total = { rooms: 0, tasks: 0, done: 0, freed: 0, asked: 0, paused: 0, turns: 0 };
  for (let seed = 1; seed <= Number(process.env.RUNS ?? 150); seed++) {
    let x = seed * 2654435761 % 2147483647 || 1; const r = () => (x = (x * 48271) % 2147483647) / 2147483647, int = n => Math.floor(r() * n);
    const careless = r() * .5;
    const s = await stage(undefined, ['a', 'b', 'c'].slice(0, 1 + int(3)), async ({ key, text, call, agent }) => {
      const mine = view => /- (t\w+) "[^"]*": yours/.exec(view)?.[1];
      if (/opened a room/.test(text)) await call('work', { add: Array.from({ length: 1 + int(5) }, (_, i) => ({ title: `job ${i}`, steps: ['x', 'y'].slice(0, int(3)), needs: i && r() < .5 ? [`job ${int(i)}`] : [] })) });
      if (r() < careless / 3) throw new Error('out of credit');
      for (let i = 0; i < 4; i++) {
        let view = await call('work', {}), held = mine(view);
        const free = /- (t\w+) "[^"]*": free(?: \(|\n|$)/m.exec(view)?.[1];
        if (!held && free) { view = await call('work', { take: free }).catch(() => ''); held = mine(view); }
        if (!held) break;
        if (r() < careless) return 'walks away';
        if (r() < .1) { await call('work', { ask: 'sure?' }); total.asked++; return 'asked'; }
        if (r() < .1) { await call('work', { drop: 'too hard' }); continue; }
        if (r() < .15) { const other = ['a', 'b', 'c'].find(o => o !== agent && s.room(id()).seats().has(o)); if (other) { await call('send', { to: `room/${id()}/${other}`, message: 'a question' }); if (r() < .5) await call('wait'); } }
        await call('work', { done: `by ${key}` });
      }
      return r() < .3 ? 'PASS' : 'that is it';
    });
    let roomId; const id = () => roomId ?? nodeRooms(s)[0];
    roomId = await s.rooms.open({ agents: [...'abc'].slice(0, (await s.peers.around()).agents.length), cwd: '/work', text: `job ${seed}` });
    for (let round = 0; round < 60; round++) {
      await s.settle();
      const room = s.room(roomId), board = [...room.board().values()], seats = [...s.sessions.values()];
      assert(seats.every(session => !session.busy));
      if (!room.paused) for (const task of board) assert.notEqual(task.state, 'doing', `seed ${seed}: ${task.id} is in idle hands`);
      const question = board.find(task => task.state === 'need');
      if (question) { await s.rooms.answer({ room: roomId, task: question.id, text: 'yes' }); continue; }
      if (board.every(task => task.state === 'done')) break;
      total.paused += room.paused;
      await s.rooms.say({ room: roomId, text: 'go on' });
      assert(round < 59, `seed ${seed}: never done`);
    }
    const board = [...s.room(roomId).board().values()];
    total.rooms++; total.tasks += board.length; total.done += board.filter(task => task.state === 'done').length; total.turns += [...s.sessions.values()].reduce((n, each) => n + each.turns, 0);
    total.freed += s.room(roomId).all().filter(record => record.change?.state === 'open').length;
    await s.rooms.dispose(); await rm(s.dataRoot, { recursive: true, force: true });
  }
  assert.equal(total.done, total.tasks);
  console.log(JSON.stringify(total));
});
