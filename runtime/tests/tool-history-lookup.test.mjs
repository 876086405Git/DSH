// 0.3 pooled tool history; admission and restore use the real Session.
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { createSession, createDeveloperMessage } from './fixtures/session-header-runtime.mjs';
const tools = n => Array.from({ length: n }, (_, i) => ({ name: `tool_${i}`, description: `Tool ${i}`, parameters: { type: 'object', properties: {} } }));
async function setup(t, definitions, addedNames = definitions.map(x => x.name)) {
  const { s, restore } = await createSession(t);
  s.append('request/header', { reason: 'initial', header: { config: { provider: 'p', model: 'm' }, ...(definitions.some(x => !addedNames.includes(x.name)) ? { tools: definitions.filter(x => !addedNames.includes(x.name)) } : {}) } });
  s.toolHistory();
  const headerSeq = s.append('request/header', { reason: 'change', header: { config: { provider: 'p', model: 'm' }, ...(definitions.length ? { tools: definitions } : {}) } }).seq;
  s.toolHistory();
  return { s, headerSeq, restore };
}
function message(s, headerSeq, blocks) {
  const m = createDeveloperMessage({ source: { kind: 'tool-registry' }, content: blocks });
  s.append('developer/message', { turn: 0, step: 1, message: m, ...(blocks.some(x => x.type === 'tool-addition') ? { headerSeq } : {}) }, { surfaceOp: 'append' });
  return m;
}
const additions = names => names.map(toolName => ({ type: 'tool-addition', toolName }));
function comparisons(t, action) {
  const original = Array.prototype.find;
  let comparisons = 0;
  Array.prototype.find = function(predicate, thisArg) {
    return Reflect.apply(original, this, [function(value, index, array) { comparisons++; return Reflect.apply(predicate, thisArg, [value, index, array]); }]);
  };
  let value;
  try { value = action(); } finally { Array.prototype.find = original; }
  return { value, comparisons };
}

test('one message resolves many additions without repeated linear searches', async t => {
  const defs = tools(64), names = defs.map(x => x.name);
  const { s, headerSeq } = await setup(t, defs);
  const m = message(s, headerSeq, additions(names));
  const result = comparisons(t, () => s.toolHistory());
  assert.deepEqual(result.value.updates.at(-1), { messageId: m.id, additions: defs });
  assert.equal(result.comparisons, 0, 'multi-addition lookup no longer repeats Array.find predicates');
});

test('single first/last addition and text/removal-only keep exact history', async t => {
  for (const name of ['tool_0', 'tool_63']) {
    const defs = tools(64), { s, headerSeq } = await setup(t, defs, [name]);
    const m = message(s, headerSeq, [{ type: 'text', text: 'context' }, ...additions([name])]);
    const result = comparisons(t, () => s.toolHistory());
    assert.deepEqual(result.value.updates.at(-1), { messageId: m.id, additions: [defs.find(x => x.name === name)] });
    assert.equal(result.comparisons, name === 'tool_0' ? 1 : 64);
    message(s, headerSeq, [{ type: 'text', text: 'context' }, { type: 'tool-removal', toolName: name }]);
    const removal = comparisons(t, () => s.toolHistory());
    assert.equal(removal.comparisons, 0);
    assert.deepEqual(removal.value.tools, defs); // existing fallback while active/available disagree.
  }
});

test('repeated additions preserve content order and do not mutate prior snapshots', async t => {
  const defs = tools(3), { s, headerSeq } = await setup(t, defs);
  message(s, headerSeq, additions(['tool_2','tool_0','tool_2','tool_1']));
  const first = s.toolHistory();
  assert.deepEqual(first.updates.at(-1).additions, [defs[2],defs[0],defs[2],defs[1]]);
  message(s, headerSeq, additions(['tool_0']));
  const second = s.toolHistory();
  assert.equal(first.updates.length, 1);
  assert.equal(second.updates.length, 2);
  assert.ok(Object.isFrozen(first.updates[0].additions));
});

test('historical headers retain their own definitions across later replacement', async t => {
  const defs = tools(2), { s, headerSeq } = await setup(t, defs);
  message(s, headerSeq, additions(defs.map(x => x.name)));
  s.toolHistory();
  const changed = defs.map(x => ({ ...x, description: 'replacement' }));
  s.append('request/header', { reason: 'change', header: { config: { provider: 'p', model: 'm' }, tools: changed } });
  s.toolHistory();
  message(s, headerSeq, additions(['tool_1']));
  assert.equal(s.toolHistory().updates.at(-1).additions[0].description, 'Tool 1');
});

test('missing and duplicate definitions are rejected by real Session admission', async t => {
  for (const defs of [[], [...tools(1), ...tools(1)]]) {
    const { s, headerSeq } = await setup(t, defs);
    const seq = s.seq, before = s.toolHistory();
    assert.throws(() => message(s, headerSeq, additions(['tool_0'])), /exactly one tool/);
    assert.equal(s.seq, seq);
    assert.deepEqual(s.toolHistory(), before);
  }
});

test('restored multiple messages and empty content retain the same fold', async t => {
  const defs = tools(4), { s, headerSeq, restore } = await setup(t, defs);
  message(s, headerSeq, additions(['tool_0','tool_1']));
  message(s, headerSeq, additions(['tool_3','tool_2']));
  message(s, headerSeq, []);
  const expected = s.toolHistory();
  const restored = await restore(JSON.parse(JSON.stringify(s.snapshotEvents())), JSON.parse(JSON.stringify(s.header)));
  assert.deepEqual(restored.toolHistory(), expected);
  assert.equal(expected.updates.length, 3);
  assert.deepEqual(expected.updates.at(-1).additions, []);
});
