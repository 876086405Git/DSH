import assert from 'node:assert/strict';
import test from 'node:test';
import { createUsage } from '../bridge/dsh-go-bridge/lib/usage.js';

test('background settlement counts only reported fields and opt-out clears the lease', t => {
  let now = Date.parse('2026-11-20T14:00:00Z');
  const start = now;
  t.mock.method(performance, 'now', () => now - start);
  const usage = createUsage(() => now);
  const event = { type: 'assistant/message', data: { usage: {
    inputTokens: 99, outputTokens: 0, reported: { inputTokens: 99 },
  } } };
  usage.observe(event);
  assert.equal(usage.pull(true).days['2026-11-20'].counts[0], 0);
  usage.observe(event);
  usage.observe({ type: 'assistant/attempt', data: { stream: [{ type: 'chunk', chunk: {
    type: 'usage', usage: { reported: { outputTokens: 8 } },
  } }] } });
  const plugin = usage.beginPlugin();
  plugin(1);
  plugin(1);
  const snapshot = usage.pull(true);
  const day = snapshot.days['2026-11-20'];
  assert.deepEqual(day.counts, [2, 1, 0, 0, 1, 0, 0, 0, 1, 1, 0, 0, 0]);
  assert.equal(day.values[1], 0);
  assert.equal(day.values[9], 8);
  assert.equal(day.plugins[0], 1);
  now += 180001;
  usage.observe(event);
  assert.equal(usage.pull(true).days['2026-11-20'].counts[0], 2);
  const old = usage.beginPlugin();
  assert.deepEqual(usage.pull(false).days, {});
  assert.notEqual(usage.pull(true).epoch, snapshot.epoch);
  old(1);
  assert.equal(usage.pull(true).days['2026-11-20'].plugins[0], 0);
});

const message = { type: 'assistant/message', data: { usage: { reported: { inputTokens: 7, outputTokens: 2 } } } };

test('a wall-clock correction changes the settlement day during an active collection lease', t => {
  let wall = Date.parse('2026-12-07T15:59:56Z'), elapsed = 1000;
  t.mock.method(performance, 'now', () => elapsed);
  const usage = createUsage(() => wall);
  usage.pull(true);
  wall += 10 * 60_000;
  elapsed += 100;
  usage.observe(message);
  const plugin = usage.beginPlugin();
  plugin(1);
  const { days } = usage.pull(true);
  assert.deepEqual(days['2026-12-07'].values.slice(0, 2), [0, 0]);
  assert.deepEqual(days['2026-12-08'].values.slice(0, 2), [7, 2]);
  assert.equal(days['2026-12-08'].plugins[0], 1);
});

test('a backwards clock correction preserves the elapsed deadline and the next renewal', t => {
  let wall = Date.parse('2026-12-07T16:00:02Z'), elapsed = 1000;
  t.mock.method(performance, 'now', () => elapsed);
  const usage = createUsage(() => wall);
  usage.pull(true);
  wall -= 60 * 60_000;
  elapsed += 180_000 - 1;
  usage.observe(message);
  const finishing = usage.beginPlugin();
  elapsed++;
  usage.observe(message);
  finishing(1);
  const expired = usage.beginPlugin();
  usage.pull(true);
  expired(1);
  usage.observe(message);
  const { days } = usage.pull(true);
  assert.deepEqual(days['2026-12-07'].values.slice(0, 2), [14, 4]);
  assert.equal(days['2026-12-07'].counts[0], 2);
  assert.equal(days['2026-12-07'].plugins[0], 0);
  assert.equal(days['2026-12-08'].counts[0], 0);
});
