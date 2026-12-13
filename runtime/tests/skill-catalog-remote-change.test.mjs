import assert from 'node:assert/strict';
import { mkdtemp, rm, writeFile } from 'node:fs/promises';
import { createRequire } from 'node:module';
import { tmpdir } from 'node:os';
import { join, resolve } from 'node:path';
import { setImmediate } from 'node:timers/promises';
import test from 'node:test';
import { pathToFileURL } from 'node:url';

// Exercise the pinned registry, filesystem watcher and registered Remote source.
// DSH_TEST_PREFIX=/prepared/prefix node --test runtime/tests/skill-catalog-remote-change.test.mjs
const prefix = process.env.DSH_TEST_PREFIX ?? process.env.DSH_PREFIX;

test('a new local skill invalidates the catalog across the registered Remote event source', {
  skip: !prefix && '缺少引擎前缀',
  timeout: 10000,
}, async t => {
  const require = createRequire(join(resolve(prefix), 'package.json'));
  const load = name => import(pathToFileURL(require.resolve('@deepseek-ai/' + name)));
  const { Context } = await load('cordis');
  const { SkillRegistry } = await load('dsh-skill');
  const filesystem = await load('dsh-skill-filesystem');
  const remotes = await load('dsh-api-remotes');
  const ctx = new Context();
  const root = await mkdtemp(join(tmpdir(), 'skill-remote-change-'));
  const abort = new AbortController();
  let pump;
  t.after(async () => {
    abort.abort();
    await pump;
    await ctx.fiber.dispose();
    await rm(root, { recursive: true, force: true });
  });
  const skill = name => `---\nname: ${name}\ndescription: Local skill ${name}\n---\nInstructions.\n`;
  await writeFile(join(root, 'existing.md'), skill('existing'));
  await ctx.plugin(SkillRegistry);
  await ctx.plugin(filesystem, { includeDefaultRoots: false, customSkillDirs: [root] });
  assert.deepEqual((await ctx.skills.list()).map(s => s.name), ['existing']);

  let source;
  // Only the Gateway registration seat is captured; the event selection,
  // listeners, queue and cancellation all run in the published remotes module.
  ctx.provide('typertGateway', {
    registerRemoteEvents(value) {
      source = value;
      return () => {};
    },
  });
  await ctx.plugin(remotes);
  const frames = [];
  pump = (async () => {
    for await (const frame of source(abort.signal)) frames.push(frame);
  })();

  let localChanges = 0;
  const changed = new Promise(resolve => ctx.on('skills/change', () => {
    localChanges++;
    resolve();
  }));
  // A real file addition, after the first catalog read has opened its watcher.
  await writeFile(join(root, 'added.md'), skill('added'));
  await changed;
  await setImmediate();
  const names = (await ctx.skills.list()).map(s => s.name).sort();
  const forwarded = frames.filter(frame => frame.event === 'skills/change');
  t.diagnostic(JSON.stringify({ localChanges, catalog: names, forwarded: forwarded.length }));
  assert.deepEqual(names, ['added', 'existing'], 'the real registry observed the file addition');
  assert.ok(forwarded.length > 0, 'catalog invalidation must reach Remote consumers');
  assert.ok(forwarded.every(frame => frame.args.length === 0), 'the change notification carries no catalog or paths');
});
