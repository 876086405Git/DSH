import test from 'node:test';
import assert from 'node:assert/strict';
import { mkdir, mkdtemp, readFile, rm, stat } from 'node:fs/promises';
import { tmpdir } from 'node:os';
import { dirname, join, resolve } from 'node:path';
import { DatabaseSync } from 'node:sqlite';
import { pathToFileURL } from 'node:url';
import { createPaths } from '../direct/paths.mjs';

const base = join(resolve(process.env.DSH_PREFIX), 'node_modules/@deepseek-ai');
const load = (name, file = 'index') => import(pathToFileURL(join(base, name, 'lib', file + '.js')));
const { parseEntryYaml } = await load('cordis-plugin-include');
const { interpolate } = await load('cordis-plugin-loader');
const { dshHomePath } = await load('dsh-home-paths');
const source = await readFile(new URL('../../app/android/app/src/main/kotlin/io/github/ccch1mneyyy/dsh_app/runtime/SessionSearchGuest.kt', import.meta.url), 'utf8');
// writeFiles writes this raw constant unchanged; reject Kotlin interpolation in this extraction.
const templates = [...source.matchAll(/\bval PATCH_YAML = """([\s\S]*?)"""/gu)];
assert.equal(templates.length, 1);
assert.doesNotMatch(templates[0][1], /\$/u);
const patch = parseEntryYaml(templates[0][1]);

test('Android search overlay keeps the guest path and follows the physical Direct home', { timeout: 5000 }, async (t) => {
  const rootfs = await mkdtemp(join(tmpdir(), 'android-search-home-'));
  const directKey = Symbol.for('dsh.go.direct');
  const previousDirect = globalThis[directKey];
  const previousHome = process.env.DSH_HOME;
  t.after(async () => {
    if (previousDirect === undefined) delete globalThis[directKey];
    else globalThis[directKey] = previousDirect;
    if (previousHome === undefined) delete process.env.DSH_HOME;
    else process.env.DSH_HOME = previousHome;
    await rm(rootfs, { recursive: true, force: true });
  });
  assert.equal(patch.length, 1);
  assert.equal(patch[0].id, 'session-query-sqlite');

  delete globalThis[directKey];
  process.env.DSH_HOME = '/root/.dsh';
  const guest = interpolate({ dshHomePath }, patch[0].config);
  assert.deepEqual(guest, { path: '/root/.dsh/session-search.sqlite', openAt: 'first-search' });
  t.diagnostic('guest path and first-search control passed');

  const paths = createPaths(rootfs);
  globalThis[directKey] = paths;
  process.env.DSH_HOME = join(rootfs, 'root/.dsh');
  const expected = join(process.env.DSH_HOME, 'session-search.sqlite');
  assert.equal(paths.toHost(expected), expected);
  const direct = interpolate({ dshHomePath }, patch[0].config);
  t.diagnostic(JSON.stringify({ home: process.env.DSH_HOME, path: direct.path, expected }));
  // Check the contract before opening a database: the old guest literal must never touch /root.
  assert.deepEqual(direct, { path: expected, openAt: 'first-search' });

  await mkdir(dirname(direct.path), { recursive: true });
  const db = new DatabaseSync(direct.path);
  try {
    assert.equal(db.prepare('PRAGMA database_list').all().find((row) => row.name === 'main').file, expected);
    assert.ok((await stat(expected)).isFile());
  } finally {
    db.close();
  }
});
