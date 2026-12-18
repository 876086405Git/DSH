// Agents on one host asking each other: the exchanges by hand, then at random.
import assert from 'node:assert/strict';
import { test } from 'node:test';
import { Peers } from '../agent-host/lib/agents/peers.js';

const tick = () => new Promise(resolve => setImmediate(resolve));
const settle = async () => { for (let i = 0; i < 20; i++) await tick(); };

/** Sessions run by `play(turn)`: what each agent does with an input is up to the test. */
function stage(agents, play) {
  const sessions = new Map(); let peers, opened = 0;
  const run = async (key, id, text) => {
    const session = sessions.get(key);
    session.busy = true; session.heard.push(text); session.turns += 1;
    peers.started(key); if (id) peers.took(key, id);
    await tick();
    const call = (tool, args, signal) => peers.call(key, tool, args, signal);
    let outcome = 'completed', last;
    try { last = await play({ key, agent: session.agent, text, n: session.turns, call }); } catch (error) { outcome = error.outcome ?? 'failed'; last = error.message; }
    if (outcome === 'completed') peers.said(key, last ?? '');
    session.busy = false; session.said.push(last);
    peers.ended(key, outcome, last);
  };
  const open = agent => { const key = `${agent}/${++opened}`; sessions.set(key, { agent, cwd: '/work', busy: false, heard: [], said: [], turns: 0 }); return key; };
  peers = new Peers([{
    owns: () => true, agents: async () => agents.map(id => ({ id, label: id.toUpperCase() })), open: async agent => open(agent),
    deliver: async (key, id, text) => { if (sessions.get(key).refuses) return { accepted: false, reason: 'no more room' }; void run(key, id, text); return { accepted: true }; },
    stop: async key => { sessions.get(key).stopped = true; }, idle: key => sessions.has(key) && !sessions.get(key).busy,
    describe: key => sessions.has(key) ? { key, label: sessions.get(key).agent.toUpperCase(), cwd: '/work', busy: sessions.get(key).busy } : undefined,
    sessions: () => [...sessions].map(([key, { agent, busy }]) => ({ key, label: agent.toUpperCase(), title: null, cwd: '/work', busy })),
    read: key => sessions.get(key)?.heard.map((text, i) => ({ id: `m${i}`, who: 'asked', text })),
  }]);
  return { peers, sessions, open, person: (key, text) => run(key, undefined, text) };
}
const idOf = text => /\b(a\d+) from/.exec(text)[1];

test('who waits is told what the one it waits for is at', async () => {
  let done;
  const s = stage(['a', 'b'], async ({ key, agent, call }) => {
    if (agent === 'b') { s.peers.doing(key, 'Bash', '{"command":"make test"}', 'make test'); await new Promise(resolve => { done = resolve; }); return 'ok'; }
    await call('send', { to: 'b', message: 'does it build?' });
    const waited = await call('wait', { seconds: 1 });
    done();
    return waited;
  });
  // The wait's own clock does not keep a process alive.
  const a = s.open('a'), alive = setInterval(() => {}, 50);
  await s.person(a, 'ask b');
  clearInterval(alive);
  assert.match(s.sessions.get(a).said[0], /^Still waiting for a\d+ \(B \(b\/2\): working, now at make test\)\. Call wait again/);
});

test('one asks, the other asks back, and the answer comes home, all in one turn', async () => {
  const s = stage(['dsh', 'codex'], async ({ agent, text, call }) => {
    if (agent === 'codex') {
      const ask = await call('send', { to: /send\(to: "(.+?)"\)/.exec(text)[1], message: 'which branch?' });
      assert.match(ask, /^a2 is with DSH/);
      assert.match(await call('wait'), /DSH \(dsh\/1\) answered a2:\n\nthe hive one/);
      return 'two problems: x and y';
    }
    await call('send', { to: 'codex', message: 'review what I changed' });
    const question = await call('wait');
    assert.match(question, /While you wait, you are asked:\n\na2 from CODEX/);
    assert.match(await call('wait'), /You have not answered this yet/);
    await call('send', { reply_to: 'a2', message: 'the hive one' });
    return `codex says: ${/answered a1:\n\n(.*)/.exec(await call('wait'))[1]}`;
  });
  const dsh = s.open('dsh');
  await s.person(dsh, 'have codex review this'); await settle();
  assert.deepEqual(s.sessions.get(dsh).said, ['codex says: two problems: x and y']);
  assert(!s.peers.expects(dsh) && !s.peers.expects('codex/2'));
});

test('the same without waiting: each ends its turn and is woken for what it put aside', async () => {
  const s = stage(['dsh', 'codex'], async ({ agent, text, n, call }) => {
    if (agent === 'codex') {
      if (n === 1) { await call('send', { to: 'dsh/1', message: 'which branch?' }); return 'I asked which branch'; }
      assert.match(text, /answered a2:\n\nthe hive one/); return 'two problems';
    }
    if (n === 1) { await call('send', { to: 'codex', message: 'review' }); return 'asked codex'; }
    if (n === 2) { assert.match(text, /a2 from CODEX/); return 'the hive one'; }
    assert.match(text, /answered a1:\n\ntwo problems/); return 'done';
  });
  const dsh = s.open('dsh');
  await s.person(dsh, 'go'); await settle();
  assert.deepEqual(s.sessions.get(dsh).said, ['asked codex', 'the hive one', 'done']);
});

test('an ask its receiver forgets comes back unanswered; a refusal and a failure say why', async () => {
  const s = stage(['a', 'b'], async ({ key, agent, call, n, text }) => {
    if (key === 'b/2') { await call('send', { to: 'a/1', message: 'and you?' }); await call('wait'); return 'b done'; }
    if (agent === 'b') throw new Error('out of credit');
    if (n > 1) return text;
    await call('send', { to: 'b/2', message: 'hi' }); await call('wait');
    return 'a forgets to answer';
  });
  const a = s.open('a'); s.open('b');
  await s.person(a, 'go'); await settle();
  assert.match(s.sessions.get('b/2').said[0], /b done/);
  assert.match(s.sessions.get(a).said.at(-1), /answered a1:\n\nb done/);
  const c = s.open('a'); s.open('b'); s.sessions.get(c).turns = 1;
  await s.peers.call(c, 'send', { to: 'b/4', message: 'x' }); s.peers.ended(c); await settle();
  assert.match(s.sessions.get(c).said.at(-1), /could not answer a\d+: out of credit/);
  s.sessions.get('b/4').refuses = true;
  await s.peers.call(c, 'send', { to: 'b/4', message: 'x' }); s.peers.ended(c); await settle();
  assert.match(s.sessions.get(c).said.at(-1), /could not answer a\d+: no more room/);
});

test('a note wakes nobody and comes with the next thing that does', async () => {
  const s = stage(['a', 'b'], async ({ text }) => text), a = s.open('a'), b = s.open('b');
  await s.peers.call(a, 'send', { to: b, message: 'the API changed', expect_reply: false }); await settle();
  assert.equal(s.sessions.get(b).turns, 0); assert(!s.peers.expects(b));
  await s.peers.call(a, 'send', { to: b, message: 'fix the caller' }); await settle();
  assert.match(s.sessions.get(b).heard[0], /A note from A \(a\/1\):\nthe API changed\n\na1 from A/);
});

test('stopping an agent takes back what it set going, all the way down', async () => {
  const s = stage(['a', 'b', 'c'], async ({ agent, call }) => {
    if (agent !== 'c') await call('send', { to: agent === 'a' ? 'b' : 'c', message: 'go on' });
    await call('wait'); if (agent !== 'a') await new Promise(() => {});
    throw Object.assign(new Error('stopped'), { outcome: 'stopped' });
  });
  const a = s.open('a'), turn = s.person(a, 'go'); await settle();
  s.peers.ended(a, 'stopped'); await turn.catch(() => {}); await settle();
  assert(s.sessions.get('b/2').stopped && s.sessions.get('c/3').stopped);
  for (const key of s.sessions.keys()) assert(!s.peers.expects(key), key);
});

test('a request that has led to enough asks is brought back to the person', async () => {
  let refused; const s = stage(['a', 'b'], async ({ key, call }) => { for (let i = 0; i < 30; i++) try { await call('send', { to: key === 'a/1' ? 'b/2' : 'a/1', message: 'ping' }); } catch (error) { refused = error.message; break; } return 'enough'; });
  s.open('a'); s.open('b'); await s.person('a/1', 'go'); await settle();
  assert.match(refused, /already led to 20 asks/);
});

test('who may do what: nobody answers for another, or talks to itself or to nobody', async () => {
  const s = stage(['a', 'b'], async () => 'ok'), a = s.open('a'), b = s.open('b'), c = s.open('b'); s.sessions.get(b).busy = true;
  await s.peers.call(a, 'send', { to: b, message: 'x' });
  await assert.rejects(s.peers.call(c, 'send', { reply_to: 'a1', message: 'me!' }), /nobody asked you a1/);
  await assert.rejects(s.peers.call(c, 'send', { cancel: 'a1' }), /you have no ask a1/);
  await assert.rejects(s.peers.call(a, 'send', { to: a, message: 'x' }), /that is you/);
  await assert.rejects(s.peers.call(a, 'send', { to: 'gemini', message: 'x' }), /there is no gemini/);
  await assert.rejects(s.peers.call(a, 'send', { message: 'x' }), /say whom it is for/);
  assert.match(await s.peers.call(a, 'peers'), /You are a\/1[\s\S]*- b\/2: B, in \/work, working/);
});

test('reading another conversation cuts long messages, and one alone comes whole', async () => {
  const s = stage(['a'], async () => 'ok'), a = s.open('a'), b = s.open('a'); s.sessions.get(b).heard.push('short', 'x'.repeat(5000));
  assert.match(await s.peers.call(a, 'read', { from: b }), /^#m0 asked: short\n\n#m1 asked: x{2000}… \(5000 characters\)$/);
  assert.equal((await s.peers.call(a, 'read', { from: b, count: 1 })).length, '#m1 asked: '.length + 5000);
  assert.equal(await s.peers.call(a, 'read', { from: b, before: 'm1' }), '#m0 asked: short');
});

test('a long answer comes cut at a line, and whole when asked for', async () => {
  const whole = `Two problems.\n${'x'.repeat(99)}\n`.repeat(60).trim();
  const s = stage(['dsh', 'codex'], async ({ agent, text, call }) => {
    if (agent === 'codex') { assert.match(text, /begin with its point in one line/); return whole; }
    await call('send', { to: 'codex', message: 'review' });
    const got = await call('wait');
    const [, start, all] = /answered a1:\n\n([^]*)\n\n… \(cut; read\(from: "a1"\) gives all (\d+) characters\)$/.exec(got);
    assert(start.length <= 4000 && start.length > 3800 && whole.startsWith(`${start}\n`));
    assert.equal(Number(all), whole.length);
    assert.equal(await call('read', { from: 'a1' }), whole);
    return 'done';
  });
  const dsh = s.open('dsh');
  await s.person(dsh, 'go'); await settle();
  assert.deepEqual(s.sessions.get(dsh).said, ['done']);
});

test('an ask that had its answer says how to add to it; what an agent does right now is told', async () => {
  let told;
  const s = stage(['dsh', 'codex'], async ({ key, agent, call }) => {
    if (agent === 'codex') {
      s.peers.doing(key, 'Edit', JSON.stringify({ file_path: 'src/a.js', old_string: 'x'.repeat(500) }));
      s.peers.doing(key, 'mcp__peers__send', '{"to":"dsh"}');
      told = (await s.peers.around()).sessions.find(session => session.key === key).doing;
      await call('send', { reply_to: 'a1', message: 'yes' });
      await tick(); await tick(); await tick();
      await assert.rejects(call('send', { reply_to: 'a1', message: 'and also' }), /a1 has had its answer\. To add something, send to "dsh\/1" with expect_reply: false/);
      return 'ok';
    }
    await call('send', { to: 'codex', message: 'fine?' });
    await call('wait'); await settle();
    return 'done';
  });
  const dsh = s.open('dsh');
  await s.person(dsh, 'go'); await settle();
  assert.deepEqual(told, { name: 'Edit', args: { file_path: 'src/a.js' } });
  assert.equal((await s.peers.around()).sessions.some(session => session.doing), false, 'nothing once the turn is over');
  assert.deepEqual(s.sessions.get(dsh).said, ['done']);
});

test('read(askId) reports clear ask state instead of no conversation', async () => {
  const { promise: hold, resolve: release } = Promise.withResolvers();
  const s = stage(['dsh', 'codex'], async ({ agent, call }) => {
    if (agent === 'codex') {
      await hold;
      return 'short answer';
    }
    await call('send', { to: 'codex', message: 'quick question' });
    await assert.rejects(call('read', { from: 'a1' }), /a1 has not been answered yet/);
    release();
    assert.match(await call('wait'), /answered a1:\n\nshort answer/);
    await assert.rejects(call('read', { from: 'a1' }), /a1 was not cut/);
    await assert.rejects(call('read', { from: 'a99' }), /no cut answer for a99/);
    return 'done';
  });
  const dsh = s.open('dsh');
  await s.person(dsh, 'go'); await settle();
  assert.deepEqual(s.sessions.get(dsh).said, ['done']);
});

test('send resumes an evicted <agent>/<sessionId> address and read awaits async driver read', async () => {
  const live = new Map(), closed = new Map([['acp:agy/u-1', [{ id: 'm1', who: 'said', text: 'saved history' }]]]);
  const resumed = [], delivered = [];
  const peers = new Peers([{
    owns: () => true,
    agents: async () => [{ id: 'acp:agy', label: 'Antigravity' }, { id: 'acp:dsh', label: 'DSH' }],
    open: async agent => { const key = `${agent}/new`; live.set(key, { agent, busy: false }); return key; },
    resume: async key => {
      if (key !== 'acp:agy/u-1') return undefined;
      resumed.push(key);
      live.set(key, { agent: 'acp:agy', busy: false });
      return key;
    },
    deliver: async (key, id, text) => { delivered.push([key, text]); peers.started(key); peers.took(key, id); peers.said(key, 'resumed ok'); peers.ended(key, 'completed'); return { accepted: true }; },
    stop: async () => {},
    idle: key => live.has(key) && !live.get(key).busy,
    describe: key => (live.has(key) ? { key, label: live.get(key).agent, cwd: '/work', busy: false } : undefined),
    sessions: () => [...live.keys()].map(key => ({ key, label: live.get(key).agent, title: null, cwd: '/work', busy: false })),
    read: async key => (live.has(key) ? [] : closed.get(key)),
  }]);
  live.set('acp:dsh/s1', { agent: 'acp:dsh', busy: false });
  assert.equal(await peers.call('acp:dsh/s1', 'read', { from: 'acp:agy/u-1' }), '#m1 said: saved history');
  assert.match(await peers.call('acp:dsh/s1', 'send', { to: 'acp:agy/u-1', message: 'follow up' }), /a1 is with .*acp:agy\/u-1/);
  await settle();
  assert.deepEqual(resumed, ['acp:agy/u-1']);
  assert.equal(delivered.length, 1);
  assert.match(await peers.call('acp:dsh/s1', 'wait'), /answered a1:\n\nresumed ok/);
  await assert.rejects(peers.call('acp:dsh/s1', 'send', { to: 'acp:agy/missing', message: 'x' }), /there is no acp:agy\/missing/);
});

test('at random: every ask ends, nobody is left waiting', async () => {
  const total = { asks: 0, waits: 0, forgotten: 0, parked: 0 };
  for (let seed = 0; seed < Number(process.env.RUNS ?? 300); seed++) {
    let x = (seed * 2654435761 + 97) % 2147483646 + 1; const r = () => (x = (x * 48271) % 2147483647) / 2147483647, int = n => Math.floor(r() * n);
    const keys = [];
    const s = stage(['p'], async ({ key, call }) => {
      const answer = async text => { for (let q; (q = /(?:asked:|yet:|now:)\n\n(a\d+) from/.exec(text));) { if (r() < .25) { total.forgotten++; return false; } await call('send', { reply_to: q[1], message: 'here' }); return true; } return true; };
      for (let k = int(3); k > 0; k--) {
        const others = keys.filter(other => other !== key);
        try { await call('send', { to: others[int(others.length)], message: 'q' }); total.asks++; } catch (error) { assert.match(error.message, /already led to/); break; }
        for (let i = int(2); i < int(5); i++) await tick();
        if (r() < .6) for (let i = 0; i < 12; i++) { total.waits++; const text = await call('wait'); if (/Nothing you asked/.test(text)) break; if (!await answer(text)) break; } else total.parked++;
      }
      return 'done';
    });
    for (let i = 2 + int(4); i > 0; i--) keys.push(s.open('p'));
    const people = Array.from({ length: 1 + int(3) }, () => keys[int(keys.length)]);
    for (const key of new Set(people)) void s.person(key, 'go');
    for (let quiet = 0, n = 0; quiet < 15; n++) { assert(n < 20000, `seed ${seed} goes on and on`); await tick(); quiet = [...s.sessions.values()].some(({ busy }) => busy) ? 0 : quiet + 1; if (n > 5000 && n % 5000 === 1) assert.fail(`seed ${seed}: somebody is left waiting`); }
    for (const key of keys) assert(!s.peers.expects(key), `seed ${seed}: ${key} still owes or is owed`);
  }
  console.log(JSON.stringify(total));
});

test('nested causal stack (A -> B -> A(waiting) -> C) routes sub-ask replies to held ask with or without wait()', async () => {
  // Case 1: A stays in wait() while handling B's ask2 by delegating ask3 to C.
  const events1 = [];
  let a1, b1, c1;
  const s1 = stage(['a', 'b', 'c'], async ({ key, text, call }) => {
    if (key === a1) {
      await call('send', { to: b1, message: 'top question' });
      const held = await call('wait');
      const ask2 = /\n(a\d+) from/.exec(held)?.[1];
      assert.ok(ask2, `expected ask2 from B, got: ${held}`);
      await call('send', { to: c1, message: 'sub question for ask2' });
      const subReply = await call('wait');
      assert.doesNotMatch(subReply, /You have not answered this yet/);
      assert.match(subReply, /from C/);
      events1.push('A-got-C');
      await call('send', { reply_to: ask2, message: 'A combined C' });
      const topReply = await call('wait');
      assert.match(topReply, /B combined A combined C/);
      events1.push('A-got-B');
      return 'all done';
    }
    if (key === b1) {
      assert.match(text, new RegExp(`only call send\\(to: "${a1}"\\) when asking a question back`));
      await call('send', { to: a1, message: 'need info from A' });
      const reply = await call('wait');
      assert.match(reply, /A combined C/);
      return 'B combined A combined C';
    }
    return 'from C';
  });
  a1 = s1.open('a'); b1 = s1.open('b'); c1 = s1.open('c');
  await s1.person(a1, 'start');
  for (let n = 0; n < 40 && [...s1.sessions.values()].some(s => s.busy); n++) await tick();
  assert.deepEqual(events1, ['A-got-C', 'A-got-B']);
  assert.equal(s1.peers.expects(a1), false);

  // Case 2: A ends its turn after delegating ask3 to C instead of calling wait() — ask2 stays open until C replies.
  const events2 = [];
  let a2, b2, c2;
  const s2 = stage(['a', 'b', 'c'], async ({ key, text, call }) => {
    if (key === a2 && text === 'start') {
      await call('send', { to: b2, message: 'top question' });
      const held = await call('wait');
      const ask2 = /\n(a\d+) from/.exec(held)?.[1];
      assert.ok(ask2);
      await call('send', { to: c2, message: 'deferred sub question' });
      events2.push('A-parked-ask2');
      return 'ending turn to wait for C asynchronously';
    }
    if (key === a2 && /from C async/.test(text)) {
      events2.push('A-woke-for-C');
      return 'A answered ask2 asynchronously';
    }
    if (key === a2 && /B got async answer/.test(text)) {
      events2.push('A-got-final-B');
      return 'finished';
    }
    if (key === b2) {
      await call('send', { to: a2, message: 'ask back' });
      const reply = await call('wait');
      assert.match(reply, /A answered ask2 asynchronously/);
      return 'B got async answer';
    }
    if (key === c2) {
      await tick(); await tick();
      return 'from C async';
    }
    return 'ok';
  });
  a2 = s2.open('a'); b2 = s2.open('b'); c2 = s2.open('c');
  await s2.person(a2, 'start');
  for (let n = 0; n < 80 && ([...s2.sessions.values()].some(s => s.busy) || s2.peers.expects(a2)); n++) await tick();
  assert.deepEqual(events2, ['A-parked-ask2', 'A-woke-for-C', 'A-got-final-B']);
  assert.equal(s2.peers.expects(a2), false);
});

test('parallel sub-asks batch replies into one wake, and wake immediately on sibling failure or cancel', async () => {
  let releaseC, a, b, c;
  const holdC = new Promise(resolve => { releaseC = resolve; });
  const aHeard = [];
  const s = stage(['a', 'b', 'c'], async ({ key, text, call }) => {
    if (key === a && text === 'go') {
      await call('send', { to: b, message: 'ask b' });
      await call('send', { to: c, message: 'ask c' });
      return 'waiting offline';
    }
    if (key === a) {
      aHeard.push(text);
      return 'combined';
    }
    if (key === b) return 'reply-B';
    if (key === c) { await holdC; return 'reply-C'; }
    return 'ok';
  });
  a = s.open('a'); b = s.open('b'); c = s.open('c');
  await s.person(a, 'go');
  for (let n = 0; n < 20; n++) await tick();
  // B answered, C still running -> A must NOT wake prematurely.
  assert.equal(aHeard.length, 0, 'A stays asleep until all parallel siblings answer');
  releaseC();
  for (let n = 0; n < 40 && ([...s.sessions.values()].some(each => each.busy) || aHeard.length === 0); n++) await tick();
  assert.equal(aHeard.length, 1, 'A wakes once with both replies batched');
  assert.match(aHeard[0], /reply-B/);
  assert.match(aHeard[0], /reply-C/);

  // Sibling failure wakes A immediately with the failure and lists what is still open.
  let releaseC2, a2, b2, c2;
  const holdC2 = new Promise(resolve => { releaseC2 = resolve; });
  const aHeard2 = [];
  const s2 = stage(['a', 'b', 'c'], async ({ key, text, call }) => {
    if (key === a2 && text === 'go') {
      await call('send', { to: b2, message: 'will fail' });
      await call('send', { to: c2, message: 'slow' });
      return 'waiting offline';
    }
    if (key === a2) { aHeard2.push(text); return 'handled'; }
    if (key === b2) throw new Error('boom');
    if (key === c2) { await holdC2; return 'late-C'; }
    return 'ok';
  });
  a2 = s2.open('a'); b2 = s2.open('b'); c2 = s2.open('c');
  await s2.person(a2, 'go');
  for (let n = 0; n < 40 && aHeard2.length === 0; n++) await tick();
  assert.equal(aHeard2.length, 1, 'failure wakes A immediately without waiting for slow sibling');
  assert.match(aHeard2[0], /could not answer.*boom/);
  assert.match(aHeard2[0], /Still open: a2/);
  releaseC2();
  for (let n = 0; n < 40 && ([...s2.sessions.values()].some(each => each.busy) || s2.peers.expects(a2)); n++) await tick();
  assert.equal(aHeard2.length, 2);
  assert.match(aHeard2[1], /late-C/);
});
