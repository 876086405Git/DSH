// DSH_PREFIX=/absolute/prepared-prefix node --test runtime/tests/skill-root-discovery.test.mjs
// A finite native stat failure must not become a cached claim that the project
// has no skills. The real filesystem, registry, provider and default watchers run.
import assert from 'node:assert/strict';
import fs from 'node:fs/promises';
import { syncBuiltinESMExports } from 'node:module';
import { tmpdir } from 'node:os';
import { join, resolve } from 'node:path';
import test from 'node:test';
import { pathToFileURL } from 'node:url';

const prefix = process.env.DSH_TEST_PREFIX ?? process.env.DSH_PREFIX;
let modules;
async function runtime() {
  modules ??= (async () => {
    const load = name => import(pathToFileURL(join(resolve(prefix), 'node_modules/@deepseek-ai', name, 'lib/index.js')));
    const [{ Context }, { LocalFileSystem }, { SkillRegistry }, filesystem] = await Promise.all([
      load('cordis'), load('dsh-fs-local'), load('dsh-skill'), load('dsh-skill-filesystem'),
    ]);
    return { Context, LocalFileSystem, SkillRegistry, filesystem };
  })();
  return modules;
}

async function publish(root, name) {
  await fs.mkdir(root, { recursive: true });
  await fs.writeFile(join(root, name + '.md'), `---\nname: ${name}\ndescription: Local fixture\n---\nOrdinary fixture body.\n`);
}

async function fixture(t, gitMarker) {
  if (!prefix) {
    t.skip('Set DSH_TEST_PREFIX or DSH_PREFIX to a prepared runtime prefix.');
    return undefined;
  }
  const { Context, LocalFileSystem, SkillRegistry, filesystem } = await runtime();
  const directory = await fs.realpath(await fs.mkdtemp(join(tmpdir(), 'dsh-skill-root-discovery-')));
  const repo = join(directory, 'repo'), cwd = join(repo, 'nested');
  const custom = join(directory, 'custom'), dshHome = join(directory, 'home');
  await fs.mkdir(cwd, { recursive: true });
  if (gitMarker) await fs.mkdir(join(repo, '.git'));
  await publish(join(repo, '.dsh', 'skills'), 'project-example');
  await publish(custom, 'custom-example');
  await publish(join(dshHome, 'skills'), 'home-example');
  const ctx = new Context();
  t.after(async () => {
    try { await ctx.fiber.dispose(); }
    finally { await fs.rm(directory, { recursive: true, force: true }); }
  });
  await ctx.plugin(LocalFileSystem, { cwd });
  await ctx.plugin(SkillRegistry);
  await ctx.plugin(filesystem, {
    dshHome, agentsHome: join(directory, 'agents'), customSkillDirs: [custom],
    bundledSkillDir: join(directory, 'bundled'),
  }).await();
  return { ctx, cwd, repo, snapshot: () => ctx.skills.snapshot({ cwd }) };
}

const summary = snapshot => ({ complete: snapshot.complete, names: snapshot.skills.map(skill => skill.name).sort() });

test('one project-marker stat failure stays incomplete and the next lookup recovers without invalidation', async t => {
  const f = await fixture(t, true);
  if (!f) return;
  const marker = join(f.repo, '.git'), stat = fs.stat;
  let injected = 0, markerCalls = 0;
  fs.stat = async function (path, ...args) {
    if (path === marker) {
      markerCalls += 1;
      if (injected === 0) {
        injected += 1;
        throw Object.assign(new Error('finite fixture stat EIO'), { code: 'EIO', syscall: 'stat', path });
      }
    }
    return Reflect.apply(stat, this, [path, ...args]);
  };
  syncBuiltinESMExports();
  let first, next;
  try {
    first = await f.snapshot();
    next = await f.snapshot();
  } finally {
    fs.stat = stat;
    syncBuiltinESMExports();
  }
  t.diagnostic(JSON.stringify({ injected, markerCalls, first: summary(first), next: summary(next) }));
  assert.equal(injected, 1, 'the owned project marker failed exactly once');
  assert.deepEqual([summary(first), summary(next)], [
    { complete: false, names: ['custom-example', 'home-example'] },
    { complete: true, names: ['custom-example', 'home-example', 'project-example'] },
  ]);
});

test('confirmed missing git markers still use cwd without adopting ancestor skills', async t => {
  const f = await fixture(t, false);
  if (!f) return;
  await publish(join(f.cwd, '.dsh', 'skills'), 'cwd-example');
  assert.deepEqual(summary(await f.snapshot()), {
    complete: true, names: ['custom-example', 'cwd-example', 'home-example'],
  });
});
