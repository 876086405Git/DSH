import test from 'node:test';
import assert from 'node:assert/strict';
import { createRequire } from 'node:module';
import { resolve } from 'node:path';
import { pathToFileURL } from 'node:url';

const prefix = process.env.DSH_TEST_PREFIX ?? process.env.DSH_PREFIX;
const options = { skip: !prefix && 'prepared DSH prefix required' };
let modulePromise;
function api() {
  if (!modulePromise) {
    const require = createRequire(resolve(prefix, 'package.json'));
    modulePromise = import(pathToFileURL(require.resolve('@deepseek-ai/dsh-fs-patch')));
  }
  return modulePromise;
}
async function check(before, body, after) {
  const { parsePatch, applyHunks } = await api();
  const [operation] = parsePatch(`*** Begin Patch\n*** Update File: own.txt\n${body}\n*** End Patch`);
  const saved = structuredClone(operation.hunks);
  assert.deepEqual(applyHunks(before, operation.hunks), { ok: true, after });
  assert.deepEqual(operation.hunks, saved);
}

test('equal width replacement preserves Unicode content', options, async () => {
  await check('a\n中文🙂\nc\n', '-中文🙂\n+新🙂', 'a\n新🙂\nc\n');
});
test('several separated equal width hunks retain intervening lines', options, async () => {
  await check('a\nb\nc\nd\ne\n', '-a\n+A\n@@\n-c\n+C\n@@\n-e\n+E', 'A\nb\nC\nd\nE\n');
});
test('unequal insertion and equal replacement preserve offsets', options, async () => {
  await check('a\nb\nc\nd\n', '-a\n+A\n+A2\n@@\n-c\n+C', 'A\nA2\nb\nC\nd\n');
});
test('unequal deletion and equal replacement preserve offsets', options, async () => {
  await check('a\nb\nc\nd\n', '-a\n-b\n+A\n@@\n-d\n+D', 'A\nc\nD\n');
});
test('EOF overlap shortens the tail before equal width refill', options, async () => {
  await check('a\nb\nc\nd\n', '-b\n-c\n-d\n+B\n+C\n+D\n*** End of File\n@@\n-c\n-d\n+X\n*** End of File', 'a\nB\nC\nD\n');
});
test('same start EOF deletion then equal refill keeps stable reverse order', options, async () => {
  await check('a\nb\nc\nd\n', '-b\n-c\n-d\n+B\n+C\n+D\n*** End of File\n@@\n-b\n-c\n-d\n+X\n*** End of File', 'a\nB\nC\nD\n');
});
test('same position empty-old insertions retain patch order', options, async () => {
  await check('a\n', '+first\n@@\n+second', 'a\nfirst\nsecond\n');
});
test('trailing empty pattern retry uses trimmed actual replacement lengths', options, async () => {
  await check('a\nb\n', '-b\n+B\n ', 'a\nB\n');
});
test('EOF backtracking and ordinary later hunk preserve reverse reconstruction', options, async () => {
  await check('a\nb\nc\n', '-c\n+C\n@@\n-b\n-c\n+B\n+C2\n*** End of File', 'a\nB\nC2\n');
});
test('empty and no-hunk reconstruction keeps original terminal LF rules', options, async () => {
  const { applyHunks } = await api();
  for (const [before, after] of [['', ''], ['a', 'a\n'], ['a\n', 'a\n'], ['a\n\n', 'a\n']]) {
    assert.deepEqual(applyHunks(before, []), { ok: true, after });
  }
});
test('unmatched hunk reports structured failure without changing caller inputs', options, async () => {
  const { parsePatch, applyHunks } = await api();
  const [operation] = parsePatch('*** Begin Patch\n*** Update File: own.txt\n-missing\n+new\n*** End Patch');
  const saved = structuredClone(operation.hunks);
  assert.deepEqual(applyHunks('a\n', operation.hunks), {
    ok: false,
    failure: { hunkLineNumber: 3, stage: 'oldLines', searchStart: 0, pattern: ['missing'] },
  });
  assert.deepEqual(operation.hunks, saved);
});

test('many equal-width hunks do not copy untouched file lines', options, async t => {
  const { applyHunks } = await api();
  const lines = Array.from({ length: 10000 }, (_, index) => `line-${index}`);
  const hunks = Array.from({ length: 1000 }, (_, index) => ({
    lineNumber: index + 1, oldLines: [lines[1 + index * 9]],
    newLines: [`edited-${index}`], isEndOfFile: false,
  }));
  const expected = lines.map((line, index) => index >= 1 && (index - 1) % 9 === 0 && index <= 8992
    ? `edited-${(index - 1) / 9}` : line).join('\n') + '\n';
  const slice = Array.prototype.slice;
  let copied = 0;
  Array.prototype.slice = function(...args) {
    const result = Reflect.apply(slice, this, args);
    if (this.length === 10000 && this[0] === 'line-0') copied += result.length;
    return result;
  };
  let result;
  try { result = applyHunks(lines.join('\n') + '\n', hunks); }
  finally { Array.prototype.slice = slice; }
  assert.deepEqual(result, { ok: true, after: expected });
  t.diagnostic(JSON.stringify({ lines: lines.length, hunks: hunks.length, copied }));
  assert.equal(copied, 0);
});
