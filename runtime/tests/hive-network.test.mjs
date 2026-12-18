// Random networks: links appear, break with frames in flight, and nodes restart.
// When things calm down, every reader must hold what the writer holds, and every
// message must have been acted on exactly once, in order.
import assert from 'node:assert/strict';
import { test } from 'node:test';
import { Feed } from '../agent-host/lib/hive/feed.js';
import { Node } from '../agent-host/lib/hive/node.js';

const RUNS = Number(process.env.RUNS ?? 60);
const MAX = Number(process.env.NODES ?? 5);
const tick = () => new Promise(resolve => setImmediate(resolve));
const random = seed => { let s = (seed * 2654435761 + 97) % 2147483646 + 1; const r = () => (s = (s * 48271) % 2147483647) / 2147483647; return { r, int: n => Math.floor(r() * n) }; };

/** A wire between two nodes: ordered, fast or slow; cutting it loses what is on it. */
function connect(world, a, b) {
  const wire = { a: a.id, b: b.id, queues: [[], []], up: true };
  const ends = [a.link(b.id, f => wire.queues[0].push(JSON.stringify(f))), b.link(a.id, f => wire.queues[1].push(JSON.stringify(f)))];
  wire.step = side => { const f = wire.queues[side].shift(); if (f) { world.frames++; ends[1 - side].receive(JSON.parse(f)); } };
  wire.cut = () => { wire.up = false; wire.queues = [[], []]; ends[0].down(); ends[1].down(); world.wires.delete(wire); };
  wire.pace = world.pace();
  world.wires.add(wire);
  return wire;
}

async function run(seed, { crash }) {
  const { r, int } = random(seed), world = { wires: new Set(), frames: 0, pace: () => [2, 3, 5, 12][int(4)] }, names = [..."ABCDEFGH"].slice(0, 3 + int(MAX - 2));
  const acted = new Map(), sent = new Map(), journals = new Map(names.map(n => [n, []])), nodes = new Map(), states = new Map();
  let backup, restored = 0, time = 0, switches = 0, crashes = 0, midway = 0, armed = true;
  const down = n => { for (const w of [...world.wires]) if (w.a === n || w.b === n) w.cut(); boot(n); crashes++; };
  const boot = name => {
    const node = new Node(name, { journal: journals.get(name), clock: () => ++time, onMessage: (from, body) => { if (crash && armed && r() < .004) throw Object.assign(new Error('died'), { died: name }); return body; } });
    node.listeners = names.filter(n => n !== name).map(n => node.listen(n));
    nodes.set(name, node);
    const s = node.feed('s', { maxEntries: seed % 3 === 0 ? 20 : Infinity }); s.append({ born: 1 });
    for (const other of names) if (other !== name) {
      const held = new Feed(); states.set(`${name}<${other}`, held);
      node.subscribe(`${other}/s`, {}, (entries, c) => { if (c.reset) { held.restart(c.epoch); held.resets = (held.resets ?? 0) + 1; } held.accept(entries); });
    }
  };
  names.forEach(boot);
  const wired = (x, y) => [...world.wires].some(w => (w.a === x && w.b === y) || (w.a === y && w.b === x));
  const pair = () => { const x = int(names.length); let y = int(names.length); if (x === y) y = (y + 1) % names.length; return [names[x], names[y]]; };
  for (let step = 0; step < 900; step++) try {
    const what = r();
    if (what < .55) { const ws = [...world.wires]; if (ws.length) { const w = ws[int(ws.length)]; for (let k = int(w.pace); k > 0; k--) { w.step(int(2)); if (k % 3 === 0) await tick(); } } }
    else if (what < .78) {
      const s = nodes.get(names[int(names.length)]).feed('s'), k = `d${int(4)}`;
      if (r() < .75) s.append({ t: 'delta', step }, { k }); else s.append({ t: 'final', step }, r() < .5 ? { x: k } : { k: 'status', x: 'status' });
    } else if (what < .9) { let [x, y] = pair(); if (crash === 'restore' && y === 'A') [x, y] = ['A', x]; const body = `${x}>${y}#${(sent.get(x + y) ?? 0) + 1}`; sent.set(x + y, (sent.get(x + y) ?? 0) + 1); nodes.get(x).send(y, body); }
    else if (what < .95) { const [x, y] = pair(); if (!wired(x, y)) connect(world, nodes.get(x), nodes.get(y)); }
    else if (what < .975) { const ws = [...world.wires]; if (ws.length) { ws[int(ws.length)].cut(); switches++; } }
    else if (crash === 'restore' && what < .982) {
      // A only sends; now and then its disk goes back to an earlier day.
      if (r() < .4) backup = structuredClone(journals.get('A'));
      else if (backup) { journals.set('A', structuredClone(backup)); down('A'); restored++; }
    } else if (crash && what < .985) down(names[int(names.length)]);
    if (r() < .3) await tick();
  } catch (error) {
    if (!error.died) throw error;
    armed = false; midway++; down(error.died); armed = true; // stored, then the process died before acting
  }
  armed = false;
  // Calm: a chain, so most pairs are several hops apart.
  for (const w of [...world.wires]) w.cut();
  for (let i = 1; i < names.length; i++) connect(world, nodes.get(names[i - 1]), nodes.get(names[i]));
  for (let quiet = 0, n = 0; quiet < 6; n++) {
    assert(n < 20000, `seed ${seed} never settles`);
    await tick();
    let moved = false;
    for (const w of world.wires) for (const side of [0, 1]) if (w.queues[side].length) { w.step(side); moved = true; }
    quiet = moved ? 0 : quiet + 1;
  }
  for (const [who, held] of states) {
    const writer = nodes.get(who.split('<')[1]).feed('s');
    const live = feed => [...feed.entries.values()].filter(([pos]) => pos > writer.floor).map(([pos, body]) => [pos, body]);
    assert.equal(held.epoch, writer.epoch, `seed ${seed} ${who} epoch`);
    assert.deepEqual(live(held), live(writer), `seed ${seed} ${who}`);
  }
  for (const name of names) for (const row of journals.get(name).flat()) if (row.act) { const k = row.act + name; acted.set(k, [...(acted.get(k) ?? []), row.effect]); }
  for (const [k, count] of sent) if (restored && k[0] === 'A') {
    // What was lost with the disk may be missing; nothing is told twice or out of order,
    // and everything the disk still has arrived.
    const got = (acted.get(k) ?? []).map(m => +m.split('#')[1]), has = journals.get('A').flat().filter(row => row.feed === `to/${k[1]}`).map(row => +row.body.split('#')[1]);
    assert.deepEqual(got, [...new Set(got)].sort((a, b) => a - b), `seed ${seed} messages ${k} once, in order`);
    for (const n of has) assert(got.includes(n), `seed ${seed} messages ${k}: #${n} arrived`);
  } else assert.deepEqual(acted.get(k) ?? [], Array.from({ length: count }, (_, i) => `${k[0]}>${k[1]}#${i + 1}`), `seed ${seed} messages ${k}`);
  const outbox = [...nodes.values()].flatMap(n => [...n.feeds].filter(([f]) => f.startsWith('to/')).map(([, f]) => f.entries.size)).reduce((a, b) => a + b, 0);
  assert.equal(outbox, 0, `seed ${seed}: acknowledged messages are let go`);
  return { frames: world.frames, nodes: names.length, switches, crashes, midway, restored, messages: [...sent.values()].reduce((a, b) => a + b, 0) };
}

for (const crash of [false, true, 'restore']) test(`random networks${crash ? crash === true ? ' with restarts' : ' with old backups' : ''}`, async () => {
  const total = {};
  for (let seed = 0; seed < RUNS; seed++) for (const [k, v] of Object.entries(await run(seed, { crash }))) total[k] = (total[k] ?? 0) + v;
  console.log(crash ? crash === true ? 'restarts' : 'old backups' : 'no restarts', RUNS, 'networks', JSON.stringify(total));
});
