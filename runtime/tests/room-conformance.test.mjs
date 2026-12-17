// The host's and the App's reading of a room must agree on any records, also when two
// members changed the same task without having heard of each other. `UPDATE_ROOM_CONFORMANCE=1`
// writes the recordings the Dart side is checked against (packages/dsh_client/test/room_test.dart).
import assert from 'node:assert/strict';
import { readFileSync, writeFileSync } from 'node:fs';
import { test } from 'node:test';
import { RoomLog } from '../agent-host/lib/hive/room.js';

const FIXTURE = new URL('../../packages/dsh_client/test/fixtures/room_conformance.json', import.meta.url);

/** Two or three members who hear of each other only now and then. */
function record(seed) {
  let x = seed * 48271 % 2147483647; const r = () => (x = (x * 48271) % 2147483647) / 2147483647, int = n => Math.floor(r() * n);
  const logs = Array.from({ length: 2 + int(2) }, (_, i) => new RoomLog('abc'[i])), all = []; let n = 0;
  const put = (log, body) => { const at = [log.clock + 1, log.node], entry = { id: `${at[0]}.${log.node}.${(++n).toString(36)}`, at, time: 1000 * n, ...body }; log.know(entry); all.push(entry); return entry; };
  put(logs[0], { by: 'you', open: { title: `room ${seed}`, cwd: '/work' } });
  for (const log of logs) put(log, { by: 'you', seat: { id: r() < .2 ? 'same' : log.node, agent: `agent-${log.node}`, node: log.node, label: log.node.toUpperCase() } });
  for (let step = 0; step < 30; step++) {
    const log = logs[int(logs.length)], me = log.node, tasks = [...log.board().values()], what = r();
    if (what < .15) for (const entry of all) if (r() < .6) log.know(entry); else;
    else if (what < .35 || tasks.length === 0) put(log, { by: me, add: { id: r() < .1 ? 't0' : `t${n}`, title: `do ${n}`, ...(r() < .5 ? { details: `how ${n}` } : {}), steps: ['x', 'y', 'z'].slice(0, int(4)), needs: tasks.length && r() < .4 ? [tasks[int(tasks.length)].id] : [] } });
    else if (what < .45) put(log, { by: me, say: `words ${n}`, to: r() < .5 ? [] : ['a'], ...(r() < .3 ? { kind: 'ask', ask: `a${n}` } : {}) });
    else if (what < .48) put(log, { by: 'you', paused: r() < .5 });
    else { const task = tasks[int(tasks.length)]; put(log, { by: me, task: task.id, on: task.rev, change: [{ state: 'doing', who: me }, r() < .5 ? { step: 1 + int(3) } : { steps: ['p', 'q'], step: int(3) }, { state: 'done', result: `${me} did it`, step: 3 }, { state: 'open', who: null, why: 'too hard' }, { state: 'need', question: 'which?', options: ['p', 'q'] }, { state: 'doing', answer: 'p' }][int(6)] }); }
  }
  const order = all.map(entry => [r(), entry]).sort((a, b) => a[0] - b[0]).map(([, entry]) => entry), last = new RoomLog('z');
  for (const entry of order) last.know(entry);
  const board = [...last.board().values()].map(({ id, title, details, steps, needs, by, state, who, step, result, question, options, answer, why, since, rev, time, others }) => ({ id, title, details: details ?? null, steps, needs, by, state, who, step, result: result ?? null, question: question ?? null, options: options ?? [], answer: answer ?? null, why: why ?? null, since: since ?? null, rev, time, others }));
  return { records: order, title: last.about.title, paused: last.paused, seats: [...last.seats().values()], order: last.all().map(({ id }) => id), board };
}

test('the recordings the App is checked against are what this side says', () => {
  const recordings = Array.from({ length: 24 }, (_, i) => record(i + 1));
  if (process.env.UPDATE_ROOM_CONFORMANCE) writeFileSync(FIXTURE, `${JSON.stringify(recordings)}\n`);
  assert(recordings.some(({ board }) => board.some(task => task.others.length > 0)), 'some work was done twice');
  assert.deepEqual(JSON.parse(readFileSync(FIXTURE, 'utf8')), recordings);
});
