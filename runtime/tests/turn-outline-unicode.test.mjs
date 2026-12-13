// Real 0.3 Agent/SessionData projections; legacy v2 state is read from actual JSON storage.
import test from 'node:test';
import assert from 'node:assert/strict';
import { readFile, readdir } from 'node:fs/promises';
import { join } from 'node:path';
import { fixture as nativeFixture, load } from './fixtures/projection-native-runtime.mjs';
const llm = await load('dsh-llm');
async function fixture(t) {
  const f = await nativeFixture(t, { plugins: ['dsh-session-turn-outline'] });
  const live = await f.open(), owner = await live.create();
  const { ctx } = live, session = owner.agent.session, projection = ctx.sessionProjections;
  const view = () => projection.getProjections(session, ['turnOutline']).values.turnOutline;
  function prompt(content) {
    session.append('turn/start', { turn: 1 });
    session.append('user/message', llm.createUserMessage({ content, source: { kind: 'user' } }), { surfaceOp: 'append' });
  }
  function response(value) {
    const stream = new llm.AssistantStreamAccumulator();
    stream.push({ time: 1, chunk: { type: 'text-delta', index: 0, text: value } });
    stream.push({ time: 2, chunk: { type: 'finish', reason: { kind: 'stop' } } });
    session.append('assistant/message', { turn: 1, step: 1,
      message: llm.createAssistantMessage({ source: { provider: 'own-fixture', model: 'own-model' },
        content: [{ type: 'text', text: value }] }), stream: stream.snapshot(),
    }, { surfaceOp: 'append' });
  }
  const end = () => session.append('turn/end', { turn: 1, reason: { kind: 'completed' } });
  return { ctx, session, projection, prompt, response, end, view };
}
const text = value => [{ type: 'text', text: value }];
for (const [name, prompt, response, expectedPrompt, expectedResponse] of [
  ['prompt final', 'a'.repeat(48) + '🙂tail', 'done', 'a'.repeat(48) + '…', 'done'],
  ['response final', 'hello', 'a'.repeat(118) + '🙂tail', 'hello', 'a'.repeat(118) + '…'],
  ['prompt inner', ' '.repeat(99) + '🙂tail', 'done', '…', 'done'],
  ['response inner', 'hello', ' '.repeat(239) + '🙂tail', 'hello', '…'],
  ['ASCII budgets', 'a'.repeat(60), 'b'.repeat(130), 'a'.repeat(49) + '…', 'b'.repeat(119) + '…'],
  ['short Unicode', '中文🙂', '回答🙂', '中文🙂', '回答🙂'],
  ['complete pair before cut', 'a'.repeat(47) + '🙂tail', 'b'.repeat(117) + '🙂tail', 'a'.repeat(47) + '🙂…', 'b'.repeat(117) + '🙂…'],
]) {
  test(`${name}: public turnOutline preserves scalar text and UTF16 budgets`, async t => {
    const f = await fixture(t);
    f.prompt(text(prompt));
    f.session.append('step/start', { turn: 1, step: 1 });
    f.response(response);
    f.session.append('step/end', { turn: 1, step: 1 });
    f.end();
    const [entry] = f.view();
    assert.equal(entry.prompt, expectedPrompt);
    assert.equal(entry.response, expectedResponse);
    assert.ok(entry.prompt.isWellFormed() && entry.response.isWellFormed());
    assert.ok(entry.prompt.length <= 50 && entry.response.length <= 120);
  });
}

test('multiblock whitespace and response commit preserve three wire changes', async t => {
  const f = await fixture(t);
  const changes = [];
  f.projection.onChanged((session, key, value) => {
    if (session === f.session && key === 'turnOutline') changes.push(value);
  });
  f.prompt([...text('  first\n'), ...text('\tsecond  '), ...text('🙂')]);
  const promptView = f.view();
  assert.equal(promptView[0].prompt, 'first second 🙂');
  assert.equal(changes.length, 2);
  f.session.append('step/start', { turn: 1, step: 1 });
  f.response('early answer');
  assert.deepEqual(f.view(), promptView);
  f.response('final answer 🙂');
  assert.deepEqual(f.view(), promptView);
  assert.equal(f.view()[0].response, '');
  assert.equal(changes.length, 2);
  f.session.append('step/end', { turn: 1, step: 1 });
  f.end();
  assert.equal(changes.length, 3);
  assert.equal(f.view()[0].response, 'final answer 🙂');
});

test('actual v2 checkpoint is ignored on native cold open and source files stay unchanged', async t => {
  const f = await nativeFixture(t, { plugins: ['dsh-session-turn-outline'], cache: true });
  const fixtureFile = new URL('./fixtures/turn-outline-v2-checkpoint.json', import.meta.url);
  const raw = await readFile(fixtureFile, 'utf8'), old = JSON.parse(raw);
  assert.equal(old.checkpoint.turnOutline.ver, 2);
  assert.equal(old.checkpoint.turnOutline.val.turns[0].prompt.isWellFormed(), false);
  // The captured rc.1 user envelope predates mandatory identified messages.
  // Keep the captured row, event seq/time and text; admit that one envelope with
  // the real 0.3 message constructor. This does not assert legacy log migration.
  const admittedEvents = structuredClone(old.events);
  const prompt = admittedEvents.find(event => event.type === 'user/message');
  prompt.data = llm.createUserMessage({ ...prompt.data, id: 'captured-outline-prompt' });
  assert.deepEqual(prompt.data.content, old.events[1].data.content);
  assert.deepEqual(prompt.data.source, old.events[1].data.source);
  const writer = await f.open();
  const data = await writer.ctx.sessionData.create(old.header, {
    seed: admittedEvents, inheritedEventCount: old.inheritedEventCount,
  });
  try { await data.flush(); } finally { await data.close(); }
  const table = writer.ctx.storageDomain.get('session_projcache').table('sessions');
  await table.put(old.header.id, { identity: {
    formatVersion: old.header.version, createdAt: old.header.createdAt,
    isSeeded: old.header.isSeeded, inheritedEventCount: old.inheritedEventCount,
  }, rows: old.checkpoint });
  await writer.close();
  const cacheFile = f.cacheFile(old.header.id), cacheBefore = await readFile(cacheFile);
  const logFiles = (await readdir(join(f.root, 'sessions'), { recursive: true })).filter(name => name.endsWith('.jsonl'));
  assert.equal(logFiles.length, 1);
  const logFile = join(f.root, 'sessions', logFiles[0]), logBefore = await readFile(logFile);
  const reader = await f.open();
  const cached = reader.ctx.sessionProjections.getProjectionsFromCache(old.header, ['turnOutline']);
  const cold = await reader.cold(old.header.id);
  const snapshot = reader.ctx.sessionProjections.getProjections(cold, ['turnOutline']);
  const events = await cold.readEvents();
  t.diagnostic(JSON.stringify({ cachedValuePresent: cached?.values.turnOutline !== undefined,
    coldStateVersion: snapshot.meta.turnOutline.stateVersion,
    coldPrompt: snapshot.values.turnOutline[0].prompt,
    coldPromptWellFormed: snapshot.values.turnOutline[0].prompt.isWellFormed(),
    eventCount: events.length }));
  assert.deepEqual(events, admittedEvents, 'Actual JSONL cold read retains the admitted source events');
  assert.deepEqual(await readFile(cacheFile), cacheBefore, 'Cold read does not rewrite the old checkpoint');
  assert.deepEqual(await readFile(logFile), logBefore, 'Cold read does not rewrite source JSONL');
  assert.equal(await readFile(fixtureFile, 'utf8'), raw, 'Captured legacy fixture stays byte-identical');
  assert.equal(cached?.values.turnOutline, undefined, 'Wrong-version row is not served by cache-only read');
  assert.equal(snapshot.meta.turnOutline.stateVersion, 3);
  assert.equal(snapshot.values.turnOutline[0].prompt, 'a'.repeat(48) + '…');
  assert.ok(snapshot.values.turnOutline[0].prompt.isWellFormed());
});
