import assert from 'node:assert/strict';
import { mkdtemp, mkdir, rm, writeFile } from 'node:fs/promises';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import test from 'node:test';
import { createFileSearch } from '../tools/file-reference-fixture.mjs';

test('bare file completion keeps intermediate candidate copies within the result budget', {
  skip: !process.env.DSH_PREFIX && 'requires a prepared DSH_PREFIX',
}, async t => {
  const root = await mkdtemp(join(tmpdir(), 'file-reference-filter-'));
  t.after(() => rm(root, { recursive: true, force: true }));
  const names = Array.from({ length: 2048 }, (_, i) => `file-${String(i).padStart(4, '0')}.txt`);
  const directories = ['.hidden', 'src', 'src/.cache'];
  const extras = ['.file.txt', '.hidden/file.txt', 'src/.cache/file.txt', 'src/file.txt', 'src/mid.file'];
  for (const path of directories) await mkdir(join(root, path), { recursive: true });
  const files = [...names, ...extras];
  for (let index = 0; index < files.length; index += 64) {
    await Promise.all(files.slice(index, index + 64).map(path => writeFile(join(root, path), '')));
  }
  const paths = new Set([...directories, ...files]);
  const maxResults = 20;
  const search = await createFileSearch(root, { maxResults, maxEntries: 50_000, excludedDirectories: [] });
  t.after(() => search.dispose());
  const signal = new AbortController().signal;
  await search.list('warm-index', signal);

  // Count copied references from the actual cached index, without replacing
  // its traversal, predicate, ranking or returned candidates.
  const filter = Array.prototype.filter;
  const copies = [];
  Array.prototype.filter = function (predicate, thisArg) {
    const isIndex = this.length === paths.size && this.every(row => paths.has(row?.path));
    if (!isIndex) return filter.call(this, predicate, thisArg);
    let visited = 0;
    const result = filter.call(this, function (...args) {
      visited++;
      return predicate.apply(this, args);
    }, thisArg);
    copies.push({ visited, copied: result.length });
    return result;
  };
  let prefix, full;
  try {
    prefix = await search.list('fi', signal);
    full = await search.list('file', signal);
  } finally {
    Array.prototype.filter = filter;
  }
  const expected = ['src/file.txt', ...names.slice(0, maxResults - 1)];
  assert.deepEqual(prefix.map(row => row.path), expected);
  assert.deepEqual(full.map(row => row.path), expected);
  assert.deepEqual(full.map(row => row.kind), Array(maxResults).fill('file'));
  for (let i = 0; i < maxResults; i++) assert.equal(prefix[i], full[i]);

  // Explicit dot and directory requests keep their existing visibility rules.
  const dotted = (await search.list('.file', signal)).map(row => row.path);
  assert.equal(dotted[0], '.file.txt');
  assert.ok(dotted.includes('.hidden/file.txt'));
  assert.ok(dotted.includes('src/.cache/file.txt'));
  assert.deepEqual(await search.list('src/.cache/file', signal), [{ path: 'src/.cache/file.txt', kind: 'file' }]);
  assert.deepEqual(await search.list('src\\.cache\\file', signal), [{ path: 'src/.cache/file.txt', kind: 'file' }]);
  const copied = copies.reduce((sum, item) => sum + item.copied, 0);
  t.diagnostic(JSON.stringify({ indexed: paths.size, queries: 2, maxResults, copies, copied,
    resultPaths: full.map(row => row.path) }));
  assert.ok(copied <= 2 * maxResults, `intermediate index copies ${copied} exceed the two result pages`);
});
