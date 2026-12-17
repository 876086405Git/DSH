// Accidents that a random network does not produce by itself.
import assert from 'node:assert/strict';
import { test } from 'node:test';
import { Node } from '../agent-host/lib/hive/node.js';

const tick = () => new Promise(resolve => setImmediate(resolve));
const settle = async () => { for (let i = 0; i < 40; i++) await tick(); };
function wire(a, b) {
  let x, y;
  x = a.link(b.id, f => { const t = JSON.stringify(f); setImmediate(() => y.receive(JSON.parse(t))); });
  y = b.link(a.id, f => { const t = JSON.stringify(f); setImmediate(() => x.receive(JSON.parse(t))); });
  return () => { x.down(); y.down(); };
}
const acted = journal => journal.flat().filter(row => row.act).map(row => row.effect);
let time = 0; const clock = () => ++time, echo = (from, body) => body;

for (const relayed of [false, true]) for (const extra of [1, 2, 3, 9]) {
  test(`a sender restored from an old backup loses nothing new and repeats nothing (${extra} since, ${relayed ? 'relayed' : 'direct'})`, async () => {
    const A = [], B = [], R = [];
    let a = new Node('A', { journal: A, clock }); const b = new Node('B', { journal: B, clock, onMessage: echo }), r = new Node('R', { journal: R, clock });
    const join = () => { const cuts = relayed ? [wire(a, r), wire(r, b)] : [wire(a, b)]; return () => cuts.forEach(cut => cut()); };
    b.listen('A');
    for (const m of ['1', '2', '3']) a.send('B', m);
    let cut = join(); await settle();
    const backup = structuredClone(A);
    for (const m of ['4', '5', '6']) a.send('B', m);
    await settle(); cut();
    a = new Node('A', { journal: backup, clock }); // the phone came back from yesterday's backup
    const fresh = Array.from({ length: extra }, (_, i) => `new ${i + 1}`);
    for (const m of fresh) a.send('B', m);
    cut = join(); await settle();
    a.send('B', 'last'); await settle();
    assert.deepEqual(acted(B), ['1', '2', '3', '4', '5', '6', ...fresh, 'last']);
    cut(); a = new Node('A', { journal: backup, clock }); a.send('B', 'again'); join(); await settle();
    assert.deepEqual(acted(B).slice(6), [...fresh, 'last', 'again'], 'and once more after a restart');
  });
}

test('two nodes with one name: one notices and stops, the other goes on', async () => {
  const rivals = [], make = tag => new Node('A', { clock, onRival: () => rivals.push(tag) });
  const one = make('one'), two = make('two'), m = new Node('M', { clock }), n = new Node('N', { clock });
  wire(m, n); wire(one, m); wire(two, n); await settle();
  assert.equal(rivals.length, 1);
  const seq = n.cards.get('A').seq; await settle();
  assert.equal(n.cards.get('A').seq, seq, 'they do not keep outbidding each other');
});

test('what a message makes a node write is stored with the message, or not at all', async () => {
  const journal = []; let die = true;
  const onMessage = (from, body, me) => { me.append('t/room', { text: body }); if (die) throw new Error('died'); };
  let b = new Node('B', { journal, clock, onMessage }); const a = new Node('A', { clock });
  a.send('B', 'hello');
  assert.throws(() => { const s = b.subscribe('A/to/B', {}, () => {}); s.close(); journal.push([{ from: 'A', epoch: a.feed('to/B').epoch, pos: 1, body: 'hello', notes: { b: 'run' } }]); new Node('B', { journal, clock, onMessage }); }, /died/);
  die = false; b = new Node('B', { journal, clock, onMessage });
  assert.deepEqual([...b.feed('t/room').entries.values()].map(([, body]) => body.text), ['hello']);
  b = new Node('B', { journal, clock, onMessage });
  assert.equal(b.feed('t/room').head, 1);
});

test('unknown frames and unknown notes are left alone', async () => {
  const a = new Node('A', { clock }), b = new Node('B', { clock }), got = [];
  let x, y; x = a.link('B', f => { const t = JSON.stringify(f); setImmediate(() => y.receive(JSON.parse(t))); }); y = b.link('A', f => setImmediate(() => x.receive(f)));
  y.receive(['something-new', 1, 2]); b.subscribe('A/s', {}, e => got.push(...e));
  a.feed('s').append({ text: 'hi' }, { later: 1 }); await settle();
  assert.deepEqual(got, [[1, { text: 'hi' }, { later: 1 }]]);
});

test('an acknowledgement still on its way when the sender starts a new life frees nothing', async () => {
  const A = [], B = [], held = []; let hold = false;
  let a = new Node('A', { journal: A, clock }); const r = new Node('R', { clock }), b = new Node('B', { journal: B, clock, onMessage: echo });
  let x, y; x = r.link('B', f => { const t = JSON.stringify(f); setImmediate(() => y.receive(JSON.parse(t))); });
  y = b.link('R', f => { const t = JSON.stringify(f), go = () => x.receive(JSON.parse(t)); if (hold) held.push(go); else setImmediate(go); });
  b.listen('A'); let cut = wire(a, r); await settle();
  const backup = structuredClone(A); hold = true;
  for (const m of ['1', '2', '3']) a.send('B', m);
  await settle(); cut();
  // The same phone, reinstalled: nothing of its past is left, so its feed is a new one.
  a = new Node('A', { journal: backup, clock }); for (const m of ['x', 'y', 'z']) a.send('B', m);
  const r2 = []; wire(a, r); hold = 'drop'; held[0](); // the old "done up to 1" arrives now
  await settle(); void r2;
  assert.equal(a.feed('to/B').entries.size, 3, 'still owed');
});

test('a relay does not answer before it knows the feed', async () => {
  const a = new Node('A', { clock }), r = new Node('R', { clock }), b = new Node('B', { clock }); let resets = 0;
  a.feed('s').append('hi'); wire(r, b); b.subscribe('A/s', {}, (entries, { reset }) => { resets += reset; });
  wire(a, r); await settle();
  assert.equal(resets, 1);
});

test('restored again and again, with messages written offline in between', async () => {
  const A = [], B = [], expected = []; let a = new Node('A', { journal: A, clock }), n = 0, journal = A, backup;
  const b = new Node('B', { journal: B, clock, onMessage: echo }); b.listen('A');
  const say = () => { const m = `m${++n}`; a.send('B', m); expected.push(m); };
  say(); say(); let cut = wire(a, b); await settle(); backup = structuredClone(journal); say(); say(); say(); await settle(); cut();
  for (let round = 0; round < 4; round++) {
    journal = structuredClone(backup); a = new Node('A', { journal, clock }); say(); // written before anyone hears of the restore
    a = new Node('A', { journal, clock }); say(); // and again after another restart
    cut = wire(a, b); await settle(); say(); await settle(); cut();
  }
  assert.deepEqual(acted(B), expected);
});

test('the first answer says how far there is to go, even when there is nothing new', async () => {
  const a = new Node('A', { clock }), b = new Node('B', { clock }), heads = [];
  for (const m of [1, 2, 3]) a.feed('s').append(m);
  wire(a, b); await settle(); const sub = b.subscribe('A/s', {}, (entries, { head }) => heads.push([entries.length, head])); await settle();
  b.subscribe('A/s', { epoch: sub.epoch, after: 3 }, (entries, { head }) => heads.push([entries.length, head])); await settle();
  assert.deepEqual(heads, [[3, 3], [0, 3]]);
});

test('a feed that is not there is said to be gone, through a relay too', async () => {
  const a = new Node('A', { clock }), r = new Node('R', { clock }), b = new Node('B', { clock }), gone = [];
  wire(a, r); wire(r, b); await settle();
  b.subscribe('A/s/none', {}, () => {}, { onGone: () => gone.push('b') }); r.subscribe('A/s/none', {}, () => {}, { onGone: () => gone.push('r') });
  await settle();
  assert.deepEqual(gone.sort(), ['b', 'r']);
  assert.equal(r.copies.size, 0);
});

test('a node out of reach is no longer told about after a while', async () => {
  let at = 0; const now = () => at, a = new Node('A', { clock, now }), b = new Node('B', { clock, now }), c = new Node('C', { clock, now });
  const cut = wire(b, c); wire(a, b); await settle(); cut(); await settle();
  assert(a.cards.has('C'));
  at = 11 * 60_000; wire(a, new Node('D', { clock, now })); await settle();
  assert(!a.cards.has('C'));
});
