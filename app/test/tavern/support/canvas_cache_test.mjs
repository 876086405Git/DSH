// Exercise synchronous public getters and count the page's real bridge calls.
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import test from 'node:test';
import vm from 'node:vm';

const html = readFileSync(process.env.DSH_CANVAS_PAGE, 'utf8');
const script = html.match(/<script nonce="n0nce">([\s\S]*)<\/script><\/body>/)[1];
const ref = (nodeId) => ({ chatId: 'chat', nodeId });
const message = (messageId, nodeId, value = nodeId) => ({
  messageId, ref: ref(nodeId), message: nodeId, role: 'assistant', data: { stat_data: { value } },
});
const variable = (m) => ({
  target: { scope: 'message', messageRef: m.ref }, value: m.data, version: 'v-' + m.data.stat_data.value,
});

function page() {
  const calls = [];
  const chat = { addEventListener() {} };
  const w = {
    setTimeout, clearTimeout,
    document: { getElementById: () => chat },
    IntersectionObserver: class {},
    customElements: { get: () => true },
    DshTavern: { postMessage: (json) => {
      const envelope = JSON.parse(json);
      if (envelope.type === 'call') calls.push(envelope);
    } },
  };
  w.window = w;
  vm.runInNewContext(script, w);
  const messages = [message(0, 'opening')];
  const answer = (id, result) => w.dsh.answer({ id, ok: true, result });
  const snapshot = (seq, rev, rows = messages) => {
    const call = calls.at(-1);
    assert.equal(call.method, 'snapshot');
    answer(call.id, {
      lastSeq: seq, pathRevision: rev, messages: structuredClone(rows),
      variables: rows.length ? [structuredClone(variable(rows.at(-1)))] : [],
    });
  };
  const deliver = (seq, delta) => w.dsh.scripts.deliver({ kind: 'cache', seq, delta: structuredClone(delta) });
  const value = (message_id) => w.getVariables({ type: 'message', message_id }).stat_data?.value;
  return { w, calls, messages, answer, snapshot, deliver, value, chat };
}

test('five appends update numbered and latest getters without another snapshot', async () => {
  const { w, calls, messages, snapshot, deliver, value } = page();
  const ready = w.dsh.scripts.ready();
  snapshot(0, 'r0');
  await ready;
  for (let id = 1; id <= 5; id++) {
    // A caller can have looked up tomorrow's floor while waiting for it.
    assert.equal(value(id), undefined);
    const row = message(id, 'node-' + id);
    messages.push(row);
    const before = calls.length;
    deliver(id, {
      baseRevision: 'r' + (id - 1), newRevision: 'r' + id,
      upsertMessages: [row], indexChanges: { [id]: row.ref }, variables: [variable(row)],
    });
    // On the old implementation, finish each extra reload so its count can be measured.
    if (calls.length > before) {
      snapshot(id, 'r' + id);
      await w.dsh.scripts.ready();
    }
    assert.equal(w.getLastMessageId(), id);
    assert.equal(w.getChatMessages(id)[0].message, row.message);
    assert.equal(value(id), row.message);
    assert.equal(value('latest'), row.message);
    assert.equal(value(id - 1), messages[id - 1].message);
  }
  assert.equal(calls.filter((c) => c.method === 'snapshot').length, 1);
});

test('an old latest write settles on its original floor across a batched append', async () => {
  const { w, calls, snapshot, answer, deliver, value } = page();
  const ready = w.dsh.scripts.ready();
  snapshot(0, 'r0');
  await ready;
  const write = w.replaceVariables({ stat_data: { value: 'pending' } }, { type: 'message' });
  const call = calls.at(-1);
  assert.deepEqual(call.params.target.messageRef, ref('opening'));
  assert.equal(value('latest'), 'pending');
  const a = message(1, 'a'), b = message(2, 'b'), edited = message(0, 'opening', 'edited');
  deliver(1, {
    baseRevision: 'r0', newRevision: 'r1', upsertMessages: [edited, a, b],
    indexChanges: { 1: a.ref, 2: b.ref }, variables: [variable(b)],
  });
  answer(call.id, { value: { stat_data: { value: 'confirmed' } }, version: 'v3' });
  await write;
  assert.equal(value('latest'), 'b');
  assert.equal(value(0), 'edited');
  assert.equal(value(1), 'a');
  assert.equal(calls.filter((c) => c.method === 'snapshot').length, 1);
});

test('a reordered or deleted floor and a missed revision read the authoritative snapshot', async () => {
  const { w, calls, snapshot, deliver, value } = page();
  const ready = w.dsh.scripts.ready();
  const first = message(0, 'opening'), second = message(1, 'b');
  snapshot(0, 'r0', [first, second]);
  await ready;
  const reordered = [message(0, 'b'), message(1, 'opening')];
  deliver(1, { baseRevision: 'r0', newRevision: 'r1', upsertMessages: reordered,
    indexChanges: { 0: second.ref, 1: first.ref } });
  snapshot(1, 'r1', reordered);
  await w.dsh.scripts.ready();
  assert.equal(value(0), 'b');
  deliver(2, { baseRevision: 'r1', newRevision: 'r2', removedRefs: [first.ref], indexChanges: { 1: null } });
  snapshot(2, 'r2', [message(0, 'b')]);
  await w.dsh.scripts.ready();
  assert.equal(w.getLastMessageId(), 0);
  deliver(4, { baseRevision: 'missed', newRevision: 'r4', upsertMessages: [message(0, 'b', 'changed')] });
  snapshot(4, 'r4', [message(0, 'b', 'authoritative')]);
  await w.dsh.scripts.ready();
  assert.equal(value('latest'), 'authoritative');
  assert.equal(calls.filter((c) => c.method === 'snapshot').length, 4);
});

test('an append held behind a path change is replayed against the replacement snapshot', async () => {
  const { w, calls, snapshot, deliver, value } = page();
  const firstReady = w.dsh.scripts.ready();
  const b = message(0, 'branch'), tail = message(1, 'tail');
  deliver(1, { baseRevision: 'r0', newRevision: 'r1', removedRefs: [ref('opening')],
    upsertMessages: [b], indexChanges: { 0: b.ref } });
  deliver(2, { baseRevision: 'r1', newRevision: 'r2', upsertMessages: [tail], indexChanges: { 1: tail.ref },
    variables: [variable(tail)] });
  snapshot(0, 'r0');
  await new Promise(setImmediate);
  snapshot(1, 'r1', [b]);
  await firstReady;
  assert.equal(value(0), 'branch');
  assert.equal(value('latest'), 'tail');
  assert.equal(calls.filter((c) => c.method === 'snapshot').length, 2);
});

function visibleRow(chat, node, windowIndex) {
  const attrs = new Map([['mesid', String(windowIndex)]]);
  const row = {
    dataset: { node },
    getAttribute: (name) => attrs.get(name),
    setAttribute: (name, value) => attrs.set(name, value),
    querySelectorAll: () => [],
  };
  chat.firstElementChild = row;
  return row;
}

test('a floor drawn with its window index before delivery receives its absolute number', async () => {
  const { w, chat, snapshot, deliver } = page();
  const ready = w.dsh.scripts.ready();
  const history = Array.from({ length: 100 }, (_, i) => message(i, 'node-' + i));
  snapshot(0, 'r0', history);
  await ready;
  // The chat draws only the end of this path: a floor new to its cache still
  // has the local index from render until an engine row supplies its number.
  const visible = visibleRow(chat, 'new-swipe', 19);
  const row = { ...message(100, 'new'), swipes: [{ ref: ref('new-swipe') }] };
  deliver(1, { baseRevision: 'r0', newRevision: 'r1', upsertMessages: [row],
    indexChanges: { 100: row.ref }, variables: [variable(row)] });
  assert.equal(visible.getAttribute('mesid'), '100');
});

test('a new swipe on an old floor receives its absolute number with or without an append', async () => {
  for (const append of [false, true]) {
    const { w, chat, calls, snapshot, deliver } = page();
    const ready = w.dsh.scripts.ready();
    const history = Array.from({ length: 100 }, (_, i) => message(i, 'node-' + i));
    snapshot(0, 'r0', history);
    await ready;

    const updated = { ...history[85], swipes: [{ ref: ref('new-swipe') }] };
    const tail = message(100, 'new-tail');
    const visible = visibleRow(chat, 'new-swipe', 5);
    deliver(1, {
      baseRevision: 'r0', newRevision: 'r1',
      upsertMessages: append ? [updated, tail] : [updated],
      indexChanges: append ? { 100: tail.ref } : {},
    });
    assert.equal(visible.getAttribute('mesid'), '85', 'append=' + append);
    assert.equal(calls.filter((c) => c.method === 'snapshot').length, 1);
  }
});

test('a floor range reads only the requested slice of the current path', async () => {
  const { w, calls, answer, deliver, snapshot } = page();
  const rows = Array.from({ length: 500 }, (_, i) => ({
    ...message(i, 'node-' + i), role: i % 2 ? 'user' : 'assistant', hidden: i % 3 === 0,
    swipes: [{ text: 'variant-' + i, data: { i } }],
  }));
  let visits = 0;
  const counted = new Proxy(rows, { get(target, key, receiver) {
    if (typeof key === 'string' && /^\d+$/.test(key)) visits++;
    return Reflect.get(target, key, receiver);
  } });
  const ready = w.dsh.scripts.ready();
  answer(calls.at(-1).id, { lastSeq: 0, pathRevision: 'r0', messages: counted, variables: [] });
  await ready;

  visits = 0;
  const selected = w.getChatMessages('-4-{{lastMessageId}}', { role: 'user', hide_state: 'unhidden', include_swipes: true });
  assert.deepEqual(Array.from(selected, row => [row.message_id, row.swipes[0]]), [[497, 'variant-497'], [499, 'variant-499']]);
  assert.ok(visits <= 4, 'a four-floor range visited ' + visits + ' rows');
  assert.equal(w.getChatMessages(-2, { hide_state: 'hidden' })[0].message_id, 498);
  assert.deepEqual(Array.from(w.getChatMessages('-501-1'), row => row.message_id), [0, 1]);
  assert.equal(w.getChatMessages('3-1').length, 0);
  assert.equal(w.getChatMessages(500).length, 0);

  deliver(1, {baseRevision: 'r0', newRevision: 'r1', removedRefs: [rows.at(-1).ref]});
  snapshot(1, 'r1', [message(0, 'new-opening'), message(1, 'new-tail')]);
  await w.dsh.scripts.ready();
  assert.equal(w.getChatMessages(-1)[0].message, 'new-tail');
  assert.equal(w.getChatMessages(499).length, 0);
});
