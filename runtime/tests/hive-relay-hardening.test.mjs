import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { test } from 'node:test';
import { Node } from '../agent-host/lib/hive/node.js';

const copy = value => JSON.parse(JSON.stringify(value));
const tick = () => new Promise(resolve => setImmediate(resolve));
const settle = async () => { for (let i = 0; i < 12; i++) await tick(); };

function wire(x, y) {
  const w = { up: true };
  w.x = x.link(y.id, frame => w.up && queueMicrotask(() => w.up && w.y.receive(copy(frame))));
  w.y = y.link(x.id, frame => w.up && queueMicrotask(() => w.up && w.x.receive(copy(frame))));
  w.cut = () => { w.up = false; w.x.down(); w.y.down(); };
  return w;
}

test('closing a full subscription frees the link for a waiting reader without another frame', async () => {
  const node = new Node('A'), sent = [], link = node.link('B', frame => sent.push(copy(frame)));
  node.feed('first').append('x'.repeat(20000));
  node.feed('second').append('next');
  link.receive(['open', 1, 'A/first']);
  link.receive(['open', 2, 'A/second']);
  await tick();
  const second = () => sent.filter(([op, ch]) => op === 'data' && ch === 2).flatMap(frame => frame[2]);
  assert.deepEqual(second(), []);
  link.receive(['close', 1]);
  await tick();
  assert.deepEqual(second(), [[1, 'next']]);
});

test('a relay withholds upstream acks and retains addressed entries until the slowest reader finishes', async () => {
  const a = new Node('A'), relay = new Node('R');
  a.send('B', 'first');
  a.send('B', 'second');
  wire(a, relay);
  const down = relay.link('B', () => {});
  await settle();
  down.receive(['open', 1, 'A/to/B']);
  down.receive(['open', 2, 'A/to/B']);
  await settle();
  const epoch = a.feed('to/B').epoch;
  const { feed } = relay.copies.get('A/to/B');

  // Fast reader finishes both entries; slow reader has not acknowledged yet.
  down.receive(['ack', 1, epoch, 2]);
  await settle();
  assert.equal(a.feed('to/B').floor, 0);
  assert.equal(feed.entries.size, 2);

  // Slow reader advances to 1: upstream and relay trim 1 and keep 2.
  down.receive(['ack', 2, epoch, 1]);
  await settle();
  assert.equal(a.feed('to/B').floor, 1);
  assert.deepEqual([...feed.entries.keys()], [2]);

  // Slow reader closes: remaining reader already finished 2, so upstream and relay trim 2.
  down.receive(['close', 2]);
  await settle();
  assert.equal(a.feed('to/B').floor, 2);
  assert.equal(feed.entries.size, 0);

  // A late reader opening the same relayed feed sees nothing already acknowledged.
  const late = [];
  const other = relay.link('C', frame => late.push(copy(frame)));
  other.receive(['open', 3, 'A/to/B']);
  await settle();
  assert.deepEqual(late.find(([op]) => op === 'data')[2], []);
});

test('stale acks and closes during an epoch reset cannot trim or acknowledge new entries', async () => {
  const relay = new Node('R'), sent = [];
  const upstream = relay.link('A', frame => sent.push(copy(frame)));
  const down = relay.link('B', () => {}), name = 'A/to/B';
  down.receive(['open', 1, name]);
  const { sub, feed } = relay.copies.get(name);

  upstream.receive(['data', sub.ch, [[1, 'old-1'], [2, 'old-2'], [3, 'old-3']], { head: 3, epoch: 'e1', floor: 0 }]);
  await tick();
  down.receive(['ack', 1, 'e1', 3]);
  assert.deepEqual(sent.at(-1), ['ack', sub.ch, 'e1', 3]);
  assert.equal(feed.floor, 3);

  // Second reader joins at the old watermark; then upstream resets to a new epoch.
  down.receive(['open', 2, name, { epoch: 'e1', after: 3, done: 3 }]);
  upstream.receive(['data', sub.ch, [[1, 'new-1']], { head: 1, epoch: 'e2', floor: 0 }]);

  // Before the scheduled pump runs, both a stale ack and closing reader 2 must be ignored.
  down.receive(['ack', 1, 'e1', 3]);
  down.receive(['close', 2]);
  await tick();
  assert.deepEqual(sent.filter(([op, , ep]) => op === 'ack' && ep === 'e2'), []);
  assert.deepEqual(feed.after(0), [[1, 'new-1']]);

  // Only an ack for the new epoch advances upstream and trims the copy.
  down.receive(['ack', 1, 'e1', 1]);
  assert.deepEqual(sent.filter(([op, , ep]) => op === 'ack' && ep === 'e2'), []);
  down.receive(['ack', 1, 'e2', 1]);
  assert.deepEqual(sent.at(-1), ['ack', sub.ch, 'e2', 1]);
  assert.equal(feed.entries.size, 0);
});

test('epoch reset with non-zero floor aligns reader done to floor and still waits for slowest reader', async () => {
  const relay = new Node('R'), sent = [];
  const upstream = relay.link('A', frame => sent.push(copy(frame)));
  const down1 = relay.link('B1', () => {});
  const down2 = relay.link('B2', () => {});
  down1.receive(['open', 1, 'A/to/B']);
  down2.receive(['open', 1, 'A/to/B']);
  const { sub, feed } = relay.copies.get('A/to/B');

  upstream.receive(['data', sub.ch, [[6, 'sixth']], { head: 6, epoch: 'e2', floor: 5 }]);
  await tick();

  // Fast reader acks 6 while slow reader is still at floor 5: entry 6 stays untrimmed.
  down1.receive(['ack', 1, 'e2', 6]);
  assert.deepEqual(sent.filter(([op, , ep, pos]) => op === 'ack' && ep === 'e2' && pos >= 6), []);
  assert.deepEqual([...feed.entries.keys()], [6]);

  // Slow reader acks 6: upstream receives ack 6 and relay trims it.
  down2.receive(['ack', 1, 'e2', 6]);
  assert.deepEqual(sent.at(-1), ['ack', sub.ch, 'e2', 6]);
  assert.equal(feed.entries.size, 0);
});

test('agent-host and bridge hive node.js remain byte-identical', () => {
  const agentHost = readFileSync(new URL('../agent-host/lib/hive/node.js', import.meta.url));
  const bridge = readFileSync(new URL('../bridge/dsh-go-bridge/lib/hive/node.js', import.meta.url));
  assert.equal(Buffer.compare(agentHost, bridge), 0);
});
