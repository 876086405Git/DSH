// What the recorded runs (hive-conformance) and the random ones (hive-network) let through
// when the kernel was broken on purpose, one line at a time: the order and the measure of
// what goes on a link, who may read through another node, and which record a room takes
// when two say the same thing.
import assert from 'node:assert/strict';
import { test } from 'node:test';
import { Feed, sizeOf } from '../agent-host/lib/hive/feed.js';
import { Node } from '../agent-host/lib/hive/node.js';
import { RoomLog } from '../agent-host/lib/hive/room.js';

const copy = value => JSON.parse(JSON.stringify(value));
const tick = () => new Promise(resolve => setImmediate(resolve));
const settle = async () => { for (let i = 0; i < 12; i++) await tick(); };
/** One node and what it puts on its link to B. */
const probe = options => {
  const node = new Node('A', options), frames = [], link = node.link('B', frame => frames.push(copy(frame)));
  return { node, link, data: () => frames.filter(([kind]) => kind === 'data') };
};
const bytes = frames => frames.reduce((sum, frame) => sum + (frame[2] ?? []).reduce((each, entry) => each + sizeOf(entry), 0), 0);
function wire(x, y) {
  const w = { up: true };
  w.x = x.link(y.id, frame => w.up && queueMicrotask(() => w.up && w.y.receive(copy(frame))));
  w.y = y.link(x.id, frame => w.up && queueMicrotask(() => w.up && w.x.receive(copy(frame))));
  w.cut = () => { w.up = false; w.x.down(); w.y.down(); };
  return w;
}

test('a position is what was first stored there; a measure of bytes stops at the entry that fills it', () => {
  const feed = new Feed();
  feed.accept([[1, 'a'], [2, 'b']]); feed.accept([[2, 'another']]);
  assert.equal(feed.entries.get(2)[1], 'b');
  const first = [1, 'x'.repeat(20)], other = new Feed();
  other.accept([first, [2, 'y'], [3, 'z']]);
  assert.deepEqual(other.after(0, sizeOf(first)).map(([pos]) => pos), [1]);
});

test('what is for somebody goes first, then what is live, then files', async () => {
  const { node, link, data } = probe();
  node.feed('s').append(1); node.feed('b/f').append(1); node.send('B', 'm');
  link.receive(['open', 1, 'A/b/f', {}]); link.receive(['open', 2, 'A/s', {}]); link.receive(['open', 3, 'A/to/B', {}]);
  await tick();
  assert.deepEqual(data().map(([, channel]) => channel), [3, 2, 1]);
});

test('who may not read a feed does not get it through another node either', async () => {
  const a = new Node('A'), b = new Node('B', { may: peer => peer !== 'C' }), c = new Node('C');
  a.feed('s').append('not for C');
  wire(a, b); wire(b, c); await settle();
  const got = []; let gone = false;
  c.subscribe('A/s', {}, entries => got.push(...entries), { onGone: () => { gone = true; } });
  await settle();
  assert.deepEqual(got, []);
  assert(gone, 'to C there is no such feed');
});

test('a link carries a measure at a time: no more under way, freed when it lands, less when it is slow', async () => {
  const big = 'x'.repeat(1000);
  const files = probe();
  for (let i = 0; i < 200; i++) files.node.feed('b/f').append(big);
  files.link.receive(['open', 1, 'A/b/f', {}]); await tick();
  assert(bytes(files.data()) < 40_000);

  const messages = probe();
  for (let i = 0; i < 300; i++) messages.node.send('B', big);
  messages.link.receive(['open', 1, 'A/to/B', {}]); await tick();
  assert(bytes(messages.data()) < 70_000);

  const landing = probe(), live = landing.node.feed('s');
  landing.link.receive(['open', 1, 'A/s', {}]); await tick();
  for (let i = 0; i < 40; i++) {
    const sent = landing.data().length;
    live.append('y'.repeat(1000)); await tick();
    assert.equal(landing.data().length, sent + 1);
    landing.link.receive(['ack', 1, live.epoch, live.head]);
  }
  assert.equal(landing.link.flight, 0);

  let clock = 0;
  const slow = probe({ now: () => clock }), feed = slow.node.feed('s');
  slow.link.receive(['open', 1, 'A/s', {}]); await tick();
  for (let i = 0; i < 14; i++) {
    feed.append('z'.repeat(1000)); await tick();
    if (i) clock += 1000;
    slow.link.receive(['ack', 1, feed.epoch, feed.head]);
  }
  const before = bytes(slow.data());
  for (let i = 0; i < 20; i++) feed.append('z'.repeat(1000));
  await tick();
  assert(bytes(slow.data()) - before < 5_000);
});

test('a room is what it was first opened as, a seat whose it first was, in whatever order they arrive', () => {
  const record = (at, id, more) => ({ id, at, time: 0, by: 'x', ...more }), log = new RoomLog('a');
  log.know(record([2, 'b'], '2.b', { open: { title: 'second' } }));
  log.know(record([1, 'a'], '1.a', { open: { title: 'first' } }));
  log.know(record([4, 'b'], '4.b', { seat: { id: 's', agent: 'two' } }));
  log.know(record([3, 'a'], '3.a', { seat: { id: 's', agent: 'one' } }));
  assert.equal(log.about.title, 'first');
  assert.equal(log.seats().get('s').agent, 'one');
});

test('a writer back from an older copy of its disk starts its feed anew', async () => {
  const journal = [], a = new Node('A', { journal }), b = new Node('B', { onMessage: () => {} });
  a.send('B', 'one');
  const old = structuredClone(journal);
  a.send('B', 'two');
  const epoch = a.feed('to/B').epoch, w = wire(a, b);
  b.listen('A'); await settle(); w.cut();

  const back = new Node('A', { journal: old });
  back.send('B', 'three');
  assert.equal(back.feed('to/B').epoch, epoch);
  wire(back, b); await settle();
  assert.notEqual(back.feed('to/B').epoch, epoch);
});

test('clock rollback and same-seq boot tie lift a node card seq above the stale card seen on the network', async () => {
  // Case 1: clock rolled back strictly below the seq B already remembers.
  let aClock = 5000, bClock = 5000;
  const a = new Node('A', { clock: () => ++aClock });
  const b = new Node('B', { clock: () => ++bClock });
  const w1 = wire(a, b);
  await settle();
  const initialSeq = b.cards.get('A').seq;
  assert(initialSeq >= 5000 && initialSeq < 6000, `expected deterministic clock seq, got ${initialSeq}`);
  w1.cut();

  let rolledClock = 1000;
  const aBack = new Node('A', { clock: () => ++rolledClock });
  const w2 = wire(aBack, b);
  await settle();
  assert(b.cards.get('A').seq > initialSeq, `expected card seq > ${initialSeq}, got ${b.cards.get('A').seq}`);
  assert.equal(b.cards.get('A').boot, aBack.boot);
  assert.equal(b.reaches('A'), true);
  w2.cut();

  // Case 2: same-tick tie (seq === selfSeq, different boot) also lifts seq above the stale card.
  const tiedSeq = b.cards.get('A').seq;
  const aTie = new Node('A', { clock: () => tiedSeq });
  wire(aTie, b);
  await settle();
  assert(b.cards.get('A').seq > tiedSeq, `expected tied-seq restart to lift seq > ${tiedSeq}, got ${b.cards.get('A').seq}`);
  assert.equal(b.cards.get('A').boot, aTie.boot);
  assert.equal(b.reaches('A'), true);
});

test('unknown frame types on an active channel do not trim the to/ feed', async () => {
  const { node, link } = probe();
  node.send('B', 'first');
  node.send('B', 'second');
  const feed = node.feed('to/B');
  link.receive(['open', 1, 'A/to/B', {}]);
  await tick();
  assert.equal(feed.entries.size, 2);

  // Inject an unknown frame carrying the active channel/epoch/head: must be ignored, never treated as ack.
  link.receive(['future-frame', 1, feed.epoch, feed.head]);
  await tick();
  assert.equal(feed.entries.size, 2, 'unknown frame must not trim unacked entries');

  // Genuine ack still trims normally.
  link.receive(['ack', 1, feed.epoch, feed.head]);
  await tick();
  assert.equal(feed.entries.size, 0);
});

test('RoomLog handles corrupt on-cycles without overflowing and ignores unknown change.state', () => {
  const log = new RoomLog('a');
  log.know({ id: '1.a', at: [1, 'a'], time: 1, by: 'you', open: { title: 'edges' } });
  log.know({ id: '2.a', at: [2, 'a'], time: 2, by: 'you', add: { id: 't1', title: 'task 1', steps: ['s1', 's2'], needs: [] } });
  // Mutually cyclic `on` links must not stack-overflow follow().
  log.know({ id: '3.a', at: [3, 'a'], time: 3, by: 'c', task: 't1', on: '4.a', change: { step: 1 } });
  log.know({ id: '4.a', at: [4, 'a'], time: 4, by: 'c', task: 't1', on: '3.a', change: { step: 2 } });
  const cyclic = log.board().get('t1');
  assert.equal(cyclic.state, 'open');

  // Unknown future state is ignored while valid fields in the same change still apply.
  const log2 = new RoomLog('a');
  log2.know({ id: '1.a', at: [1, 'a'], time: 1, by: 'you', add: { id: 't2', title: 'task 2', steps: ['s1', 's2'], needs: [] } });
  log2.know({ id: '2.a', at: [2, 'a'], time: 2, by: 'c', task: 't2', on: '1.a', change: { state: 'doing', who: 'c' } });
  log2.know({ id: '3.a', at: [3, 'a'], time: 3, by: 'c', task: 't2', on: '2.a', change: { state: 'reviewing', step: 2 } });
  const task = log2.board().get('t2');
  assert.equal(task.state, 'doing', 'unknown state preserves previous valid state');
  assert.equal(task.step, 2, 'valid fields in the same change still apply');
});
