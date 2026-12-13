import test from 'node:test';
import assert from 'node:assert/strict';
import { resolve, join } from 'node:path';
import { pathToFileURL } from 'node:url';

async function fixture(t, cap) {
  const prefix = process.env.DSH_TEST_PREFIX ?? process.env.DSH_PREFIX;
  if (!prefix) { t.skip('set DSH_TEST_PREFIX or DSH_PREFIX to a prepared runtime'); return; }
  const load = name => import(pathToFileURL(join(resolve(prefix), 'node_modules/@deepseek-ai', name, 'lib/index.js')));
  const { Context } = await load('cordis');
  const { SessionStore } = await load('dsh-session-store');
  const { PersistedSessionDataService } = await load('dsh-session-data-persisted');
  const { SessionProjectionRegistry } = await load('dsh-session-projection');
  const { SqliteSessionQueryEngine } = await load('dsh-session-query-sqlite');
  const { createUserMessage } = await load('dsh-llm');
  const ctx = new Context();
  t.after(() => ctx.fiber.dispose());
  await ctx.plugin(SessionStore);
  await ctx.plugin(PersistedSessionDataService).await();
  await ctx.plugin(SessionProjectionRegistry).await();
  await ctx.plugin(SqliteSessionQueryEngine, { path: ':memory:', openAt: 'first-search', snippetChars: cap });
  return async (text, query = 'needleexact', afterFirstSearch) => {
    const data = await ctx.sessionData.create('snippet-control', { cwd: '/own-workspace', createdAt: 1 });
    const session = ctx.sessions.prepare(data, { mode: 'create' });
    ctx.sessions.enter(session);
    ctx.sessions.announce(session);
    session.append('user/message', createUserMessage({ content: [{ type: 'text', text }], source: { kind: 'user' } }), { surfaceOp: 'append' });
    const request = { sessionId: session.id, query, limit: 1 };
    const result = await ctx.sessionQuery.searchEvents(request);
    assert.equal(result.items.length, 1);
    const item = result.items[0];
    assert.equal(item.sessionId, session.id);
    assert.equal(item.seq, 0);
    assert.equal(item.type, 'user/message');
    assert.equal(item.surface, 'current');
    assert.ok(Array.from(item.snippet).length <= cap);
    if (afterFirstSearch) await afterFirstSearch(() => ctx.sessionQuery.searchEvents(request), result);
    return item.snippet;
  };
}
const texts = [
  'needleexact 中文🙂\t next ' + 'ordinary tail '.repeat(30),
  '前🙂 \n'.repeat(80) + ' needleexact ' + ' middle tail '.repeat(30),
  '前🙂 \n'.repeat(80) + ' needleexact \t\n',
];
const goldens = [
  {
    "cap": 1,
    "position": 0,
    "expected": "…"
  },
  {
    "cap": 1,
    "position": 1,
    "expected": "…"
  },
  {
    "cap": 1,
    "position": 2,
    "expected": "…"
  },
  {
    "cap": 2,
    "position": 0,
    "expected": "n…"
  },
  {
    "cap": 2,
    "position": 1,
    "expected": "…n"
  },
  {
    "cap": 2,
    "position": 2,
    "expected": "…n"
  },
  {
    "cap": 3,
    "position": 0,
    "expected": "ne…"
  },
  {
    "cap": 3,
    "position": 1,
    "expected": "…n…"
  },
  {
    "cap": 3,
    "position": 2,
    "expected": "…n…"
  },
  {
    "cap": 240,
    "position": 0,
    "expected": "needleexact 中文🙂 next ordinary tail ordinary tail ordinary tail ordinary tail ordinary tail ordinary tail ordinary tail ordinary tail ordinary tail ordinary tail ordinary tail ordinary tail ordinary tail ordinary tail ordinary tail ordinary…"
  },
  {
    "cap": 240,
    "position": 1,
    "expected": "…🙂 前🙂 前🙂 前🙂 前🙂 前🙂 前🙂 前🙂 前🙂 前🙂 前🙂 前🙂 前🙂 前🙂 前🙂 前🙂 前🙂 前🙂 前🙂 前🙂 前🙂 前🙂 前🙂 前🙂 前🙂 前🙂 前🙂 needleexact middle tail middle tail middle tail middle tail middle tail middle tail middle tail middle tail middle tail middle tail middle tail middle tail mi…"
  },
  {
    "cap": 240,
    "position": 2,
    "expected": "…前🙂 前🙂 前🙂 前🙂 前🙂 前🙂 前🙂 前🙂 前🙂 前🙂 前🙂 前🙂 前🙂 前🙂 前🙂 前🙂 前🙂 前🙂 前🙂 前🙂 前🙂 前🙂 前🙂 前🙂 前🙂 前🙂 前🙂 前🙂 前🙂 前🙂 前🙂 前🙂 前🙂 前🙂 前🙂 前🙂 前🙂 前🙂 前🙂 前🙂 前🙂 前🙂 前🙂 前🙂 前🙂 前🙂 前🙂 前🙂 前🙂 前🙂 前🙂 前🙂 前🙂 前🙂 前🙂 前🙂 前🙂 前🙂 前🙂 前🙂 前🙂 前🙂 前🙂 前🙂 前🙂 前🙂 前🙂 前🙂 前🙂 前🙂 前🙂 前🙂 前🙂 前🙂 前🙂 前🙂 needleexact"
  }
];
for (const { cap, position, expected } of goldens) {
  test(`original public snippet golden cap ${cap} position ${position}`, async t => {
    const search = await fixture(t, cap);
    if (search) assert.equal(await search(texts[position]), expected);
  });
}
for (const cap of [256, 2 ** 32, Number.MAX_SAFE_INTEGER, Number.MAX_VALUE]) {
  test(`short normalized content with large cap ${cap}`, async t => {
    const search = await fixture(t, cap);
    if (search) assert.equal(await search('  needleexact\t中文🙂\n  tail\u2003  '), 'needleexact 中文🙂 tail');
  });
}
test('cap one returns intact short content before ellipsis branch', async t => {
  const search = await fixture(t, 1);
  if (search) assert.equal(await search('  a  ', 'a'), 'a');
});
test('real trailing whitespace does not add an ellipsis to near-end text', async t => {
  const search = await fixture(t, 12);
  if (search) assert.equal(await search('前🙂 '.repeat(80) + 'needleexact\t\n\u2003'), '… 前🙂 needle…');
});

test('warm public snippet does not allocate a character array for the full document', async t => {
  const search = await fixture(t, 240);
  if (!search) return;
  const text = 'needleexact ' + 'ordinary 中文🙂 tail '.repeat(65536);
  await search(text, 'needleexact', async (again, first) => {
    const original = Array.from;
    let fullDocumentArrays = 0;
    Array.from = function (value, ...rest) {
      if (typeof value === 'string' && value.length > 1024 * 1024) fullDocumentArrays++;
      return Reflect.apply(original, this, [value, ...rest]);
    };
    let second;
    try { second = await again(); } finally { Array.from = original; }
    assert.deepEqual(second, first);
    t.diagnostic(`warm snippet full-document character arrays=${fullDocumentArrays}`);
    assert.equal(fullDocumentArrays, 0, 'the warm query has no indexing work; this measures snippet allocation');
  });
});
