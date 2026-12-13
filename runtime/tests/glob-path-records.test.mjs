// Real native registry, local subprocess, packaged ripgrep and filesystem.
import assert from 'node:assert/strict';
import test from 'node:test';
import { mkdtemp, mkdir, writeFile, readdir, lstat, utimes, rm } from 'node:fs/promises';
import { tmpdir } from 'node:os';
import { join, resolve, dirname } from 'node:path';
import { pathToFileURL } from 'node:url';
import { spawnSync } from 'node:child_process';

assert.ok(process.env.DSH_PREFIX, 'Set DSH_PREFIX to the patched runtime');
const prefix = resolve(process.env.DSH_PREFIX);
const load = name => import(pathToFileURL(join(prefix, 'node_modules/@deepseek-ai', name, 'lib/index.js')));
const { Context } = await load('cordis');
const { LlmAdapter } = await load('dsh-llm');
const { applyGlobTool, resolveRgPath, presentGlobResult } = await load('dsh-tool-fs-search');
const plugins = await Promise.all([
  'dsh-session-data-persisted', 'dsh-session-store', 'dsh-session-projection',
  'dsh-system-prompt', 'dsh-tools', 'dsh-tool-registry-native', 'dsh-llm',
  'dsh-agent', 'dsh-agent-loop',
].map(load));

class LocalAdapter extends LlmAdapter {
  async resolveModel(provider, model) { return { provider, id: model, name: model }; }
  async *stream() { throw Error('A glob test must not request a model'); }
}

let serial = 0;
async function fixture(t, overrides = {}) {
  const root = await mkdtemp(join(tmpdir(), 'glob-path-records-'));
  const ctx = new Context();
  let owner;
  t.after(async () => {
    try { await owner?.dispose(); await ctx.fiber.dispose(); }
    finally { await rm(root, { recursive: true, force: true }); }
  });
  for (const plugin of plugins) await ctx.plugin(plugin.default ?? plugin, {}).await();
  async function mount(name, config = {}) {
    const plugin = await load(name);
    await ctx.plugin(plugin.default ?? plugin, config).await();
  }
  await mount('dsh-fs-local', { cwd: root });
  await mount('dsh-working-directory', { defaultDirectory: root });
  await mount('dsh-subprocess-local');
  applyGlobTool(ctx, {
    maxResults: 64, maxMetaBytes: 65536, sampleOverCapGlobResults: false,
    rawOutputMaxBytes: 65536, timeoutMs: 5000, graceMs: 100, stderrMaxBytes: 4096,
    ...overrides,
  });
  ctx.llm.registerAdapter(['glob-fixture'], new LocalAdapter());
  owner = await ctx.agents.create({ sessionId: `glob-paths-${++serial}`, meta: { cwd: root },
    agentOptions: { provider: 'glob-fixture', model: 'none' } });
  const signal = new AbortController().signal;
  return {
    root, ctx, signal,
    async file(path, text = 'needle unique file\n') {
      const absolute = join(root, path);
      await mkdir(dirname(absolute), { recursive: true });
      await writeFile(absolute, text);
      return absolute;
    },
    async execute(args) {
      const batch = await ctx.tools.execute({ agent: owner.agent, signal,
        calls: [{ id: `glob-${serial}`, name: 'glob', arguments: JSON.stringify(args) }] });
      const result = batch.results[0].result;
      assert.equal(result.isError, false, JSON.stringify(result));
      return result;
    },
    raw: args => ctx.tools.get('glob', owner.agent).execute(args, { agent: owner.agent, signal }),
    async readable(path) {
      const target = await ctx.fs.resolve(path);
      const status = await ctx.fs.stat(target, signal);
      assert.equal(status.type, 'file');
      return await ctx.fs.readText(target, signal);
    },
  };
}

test('one real LF filename stays one readable public path and card item', async t => {
  const f = await fixture(t), name = 'split\none.txt';
  await f.file(name);
  assert.deepEqual(await readdir(f.root), [name]);
  const result = await f.execute({ pattern: '*.txt' });
  assert.deepEqual(result.value.paths, [name]);
  assert.deepEqual(result.meta.paths, [name]);
  assert.equal(result.meta.total, 1);
  assert.equal(result.value.incomplete, undefined);
  assert.deepEqual(presentGlobResult({}, result).paths, [name]);
  assert.equal((await lstat(join(f.root, name))).size, Buffer.byteLength('needle unique file\n'));
  assert.equal(await f.readable(name), 'needle unique file\n');
  for (const fragment of ['split', 'one.txt']) {
    await assert.rejects(lstat(join(f.root, fragment)), { code: 'ENOENT' });
    await assert.rejects(async () => f.ctx.fs.readText(await f.ctx.fs.resolve(fragment), f.signal), error => error.code === 'FS_NOT_FOUND');
  }
});

test('UTF-8, CRLF and spaces inside filenames survive the native result', async t => {
  const f = await fixture(t);
  const names = ['雪\n🐋.txt', 'line\r\nbreak.txt', ' leading .txt', 'tail\n.txt', 'ordinary.txt'];
  for (const name of names) await f.file(name, name);
  const result = await f.execute({ pattern: '*.txt' });
  assert.deepEqual([...result.value.paths].sort(), [...names].sort());
  assert.deepEqual(result.meta.paths, result.value.paths);
  assert.equal(result.meta.total, names.length);
  for (const name of result.value.paths) assert.equal(await f.readable(name), name);
});

for (const absolute of [false, true]) {
  test(`an ${absolute ? 'absolute' : 'option-looking relative'} root keeps internal LF`, async t => {
    const f = await fixture(t), directory = '--directory\nname', name = directory + '/file\nname.txt';
    await f.file(name);
    const result = await f.execute({ pattern: '*.txt', path: absolute ? join(f.root, directory) : directory });
    assert.equal(result.value.root, directory);
    assert.deepEqual(result.value.paths, [name]);
    assert.deepEqual(result.meta.paths, [name]);
    assert.equal(await f.readable(name), 'needle unique file\n');
  });
}

test('mtime ordering and capped cards count filenames, including LF, once each', async t => {
  const f = await fixture(t, { maxResults: 2 });
  const names = ['first\nentry.txt', 'second.txt', 'third\nentry.txt', 'fourth.txt'];
  for (let index = 0; index < names.length; index++) {
    const file = await f.file(names[index]);
    await utimes(file, 1000000 + index * 10, 1000000 + index * 10);
  }
  const direct = spawnSync(await resolveRgPath(), ['--no-config', '--files', '--null', '--sort=modified',
    '--glob=*.txt', '--no-ignore', '--hidden'], { cwd: f.root, encoding: 'utf8' });
  assert.equal(direct.status, 0, direct.stderr);
  const expected = direct.stdout.split('\0').filter(Boolean);
  assert.equal(expected.length, names.length);
  const result = await f.execute({ pattern: '*.txt' });
  assert.deepEqual(result.value.paths, expected);
  assert.deepEqual(result.meta.paths, expected.slice(0, 2));
  assert.equal(result.meta.total, names.length);
  assert.equal(result.meta.truncated, true);
});

test('directory pruning, hidden files and VCS exclusions keep their existing scope', async t => {
  const f = await fixture(t);
  const visible = ['src/own.txt', 'src/nested/other.txt', 'src/.hidden.txt'];
  for (const path of [...visible, 'other/skip.txt', 'src/.git/secret.txt', 'src/.hg/secret.txt', 'src/.svn/secret.txt']) {
    await f.file(path);
  }
  const result = await f.execute({ pattern: 'src/**/*.txt' });
  assert.deepEqual([...result.value.paths].sort(), visible.sort());
  assert.equal(result.meta.total, visible.length);
});

test('no matches remains an empty successful public result', async t => {
  const f = await fixture(t);
  await f.file('ordinary.txt');
  const result = await f.execute({ pattern: '*.missing' });
  assert.deepEqual(result.value.paths, []);
  assert.deepEqual(result.meta.paths, []);
  assert.equal(result.meta.total, 0);
  assert.equal(result.value.incomplete, undefined);
});

test('raw stdout overflow rejects before any partial path can be published', async t => {
  const f = await fixture(t, { rawOutputMaxBytes: 32 });
  for (let index = 0; index < 8; index++) await f.file(`long-filename-${index}\npart.txt`);
  await assert.rejects(f.raw({ pattern: '*.txt' }), error => error.code === 'SEARCH_RAW_OUTPUT_OVERFLOW');
});

test('a real exit-2 traversal keeps complete path records and partial diagnostics', async t => {
  const f = await fixture(t), name = 'split\none.txt';
  await f.file(name);
  const spawn = f.ctx.subprocess.spawn.bind(f.ctx.subprocess);
  // Add a missing traversal root at the provider boundary. The actual packaged
  // rg produces both the valid directory's stdout and its exit-2 diagnostic.
  t.mock.method(f.ctx.subprocess, 'spawn', spec => spawn({
    ...spec, argv: [...spec.argv, 'synthetic-missing-traversal-root'],
  }));
  const result = await f.execute({ pattern: '*.txt', path: '.' });
  assert.deepEqual(result.value.paths, ['./' + name]);
  assert.deepEqual(result.meta.paths, ['./' + name]);
  assert.equal(result.meta.total, 1);
  assert.match(result.value.incomplete, /synthetic-missing-traversal-root/);
  assert.equal(await f.readable(result.value.paths[0]), 'needle unique file\n');
});
