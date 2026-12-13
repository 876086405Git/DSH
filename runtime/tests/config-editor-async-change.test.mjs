// Real published boot, Loader, ConfigEditor and temporary files; no HTTP or device.
import assert from 'node:assert/strict';
import { mkdir, mkdtemp, readFile, rm, symlink, writeFile, lstat } from 'node:fs/promises';
import { tmpdir } from 'node:os';
import { join, resolve } from 'node:path';
import { pathToFileURL } from 'node:url';
import { setImmediate as immediate } from 'node:timers/promises';
import { AsyncLocalStorage, createHook } from 'node:async_hooks';
import test from 'node:test';

const prefix = resolve(process.env.DSH_TEST_PREFIX ?? process.env.DSH_PREFIX);
const moduleFile = name => join(prefix, 'node_modules/@deepseek-ai', name, 'lib/index.js');
const { boot, readProfilePatches } = await import(pathToFileURL(moduleFile('dsh-app-boot')));

async function fixture(t, { relative = false, disabled = false, homeOverride, homeSymlink = false,
  homeDirectory, profileName = 'profile with space', homeOverrideAnyName = false, bundles = [] } = {}) {
  const root = await mkdtemp(join(tmpdir(), 'config-editor-change-'));
  const home = homeDirectory ?? join(root, 'home'), dir = join(home, 'profiles', profileName);
  await mkdir(dir, { recursive: true });
  const patchPath = join(dir, 'cordis.patch.yml'), main = join(dir, 'cordis.yml');
  const targetFile = join(dir, '插件 with space.mjs'), targetURL = pathToFileURL(targetFile).href;
  const homePatch = join(home, 'cordis.patch.yml'), sharedHome = join(root, 'shared-home.patch.yml');
  const symbol = 'config-editor-fixture:' + root;
  const events = globalThis[Symbol.for(symbol)] = [];
  let ctx;
  const pending = [];
  t.after(async () => {
    for (const operation of pending) operation.gate.resolve({ count: 1 });
    await Promise.allSettled(pending.map(operation => operation.result));
    await ctx?.fiber.dispose();
    delete globalThis[Symbol.for(symbol)];
    await rm(root, { recursive: true, force: true });
  });
  const schema = pathToFileURL(join(prefix, 'node_modules/@deepseek-ai/schemastery/lib/index.mjs')).href;
  await writeFile(targetFile, `
    import z from ${JSON.stringify(schema)};
    export const name = 'config-change-fixture';
    export const Config = z.object({ count: z.number().default(1), fail: z.boolean().default(false) });
    export function apply(ctx, config) {
      const events = globalThis[Symbol.for(${JSON.stringify(symbol)})];
      events.push({ event: 'start', count: config.count });
      ctx.effect(() => () => events.push({ event: 'stop', count: config.count }));
      if (config.fail) throw new Error('fixture activation rejected');
    }
  `);
  await writeFile(join(dir, 'package.json'), JSON.stringify({ name: 'profile', private: true, dsh: { profile: { bundles } } }));
  await writeFile(main, '[]\n');
  await writeFile(patchPath, JSON.stringify([{ insert: [
    { id: 'editor', name: pathToFileURL(moduleFile('dsh-config-editor')).href },
    { id: 'target', name: relative ? './插件 with space.mjs' : targetURL, config: { count: 1 }, ...(disabled ? { disabled: true } : {}) },
  ] }]));
  if (homeOverride !== undefined) {
    await writeFile(homeSymlink ? sharedHome : homePatch, JSON.stringify([{ id: 'target', ...(homeOverrideAnyName ? {} : { name: targetURL }), config: { count: homeOverride } }]));
    if (homeSymlink) await symlink(sharedHome, homePatch);
  }
  const profile = { dir, home, installAnchor: join(prefix, 'node_modules/@deepseek-ai/dsh/package.json'), patchPath, overlayPaths: [] };
  ctx = await boot('fixture', main, readProfilePatches('fixture', profile), context => context.provide('profileContext', profile));
  const editor = ctx.configEditor;
  const entry = editor.entries().find(row => row.options.id === 'target');
  assert(entry);
  const read = () => readFile(patchPath, 'utf8');
  const defer = (method = 'edit') => {
    const gate = Promise.withResolvers(), entered = Promise.withResolvers();
    gate.promise.catch(() => {}); // Observe the external peer even on an engine that does not await it.
    const result = editor[method](entry, (current, inherited) => {
      entered.resolve({ current, inherited });
      return gate.promise;
    }).then(() => ({ ok: true }), error => ({ ok: false, error }));
    const operation = { gate, entered: entered.promise, result };
    pending.push(operation);
    return operation;
  };
  return { root, ctx, editor, entry, events, patchPath, targetURL, homePatch, sharedHome, read, defer };
}

test('an asynchronous authorizer holds the actual edit until it returns a config', async t => {
  const f = await fixture(t), before = await f.read(), fiber = f.entry.fiber;
  const edit = f.defer();
  const args = await edit.entered;
  assert.equal(args.current.count, 1);
  await immediate();
  assert.equal(await f.read(), before);
  assert.equal(f.entry.fiber, fiber);
  assert.equal(f.events.length, 1);
  edit.gate.resolve({ count: 2 });
  const outcome = await edit.result;
  assert.equal(outcome.ok, true, outcome.error?.stack);
  assert.equal(f.editor.dshGoAsyncChange, true);
  assert.equal(f.entry.options.config.count, 2);
  assert.equal(f.entry.fiber.state, 2);
  assert.equal(f.entry.fiber.config.count, 2);
  assert.equal(f.editor.configuration().find(row => row.entry === f.entry).override.count, 2);
});

test('asynchronous rejection preserves the file, active fiber and rejection identity', async t => {
  const f = await fixture(t), before = await f.read(), fiber = f.entry.fiber;
  const reason = new Error('authorization declined');
  const edit = f.defer();
  await edit.entered;
  edit.gate.reject(reason);
  const outcome = await edit.result;
  assert.equal(outcome.ok, false);
  assert.equal(outcome.error, reason);
  assert.equal(await f.read(), before);
  assert.equal(f.entry.fiber, fiber);
  assert.equal(f.entry.fiber.state, 2);
  assert.equal(f.events.length, 1);
});

test('a row disabled and reactivated by the real Loader cannot receive a late config', async t => {
  const f = await fixture(t), before = await f.read(), fiber = f.entry.fiber;
  const edit = f.defer();
  await edit.entered;
  await f.entry.update({ disabled: true });
  await f.entry.update({ disabled: false, config: { count: 9 } });
  await f.ctx.loader.await();
  assert.notEqual(f.entry.fiber, fiber);
  edit.gate.resolve({ count: 2 });
  const outcome = await edit.result;
  assert.equal(outcome.ok, false);
  assert.match(outcome.error.message, /entry changed during the edit/);
  assert.equal(await f.read(), before);
  assert.equal(f.entry.options.config.count, 9);
  assert.equal(f.entry.fiber.state, 2);
});

test('an unrelated missing bundle permits a real profile-owned edit', async t => {
  const f = await fixture(t, { bundles: ['fixture-bundle-not-installed'] });
  assert.equal(f.editor.canWrite(f.entry), true);
  await f.editor.edit(f.entry, current => ({ ...current, count: 5 }));
  assert.equal(f.entry.options.config.count, 5);
  assert.equal(f.entry.fiber.config.count, 5);
  assert.equal(f.entry.fiber.state, 2);
  assert.equal(f.editor.configuration().find(row => row.entry === f.entry).override.count, 5);
});

test('failed activation after a relative-path write restores the actual profile file and live config', async t => {
  const f = await fixture(t, { relative: true }), before = await f.read();
  await assert.rejects(f.editor.edit(f.entry, async current => ({ ...current, fail: true })), /fixture activation rejected/);
  assert.equal(await f.read(), before);
  assert.equal(f.entry.options.config.count, 1);
  assert.equal(f.entry.options.config.fail, undefined);
  assert.equal(f.entry.fiber.config.count, 1);
  assert.equal(f.entry.fiber.state, 2);
  assert(f.events.some(event => event.event === 'stop'));
  assert.equal(f.events.at(-1).event, 'start');
});

test('two live profiles serialize edits through their actual shared home patch lock', async t => {
  const homeDirectory = await mkdtemp(join(tmpdir(), 'config-editor-shared-home-'));
  t.after(() => rm(homeDirectory, { recursive: true, force: true }));
  await t.test('the waiting profile reads the first edit after taking the lock', async t => {
    const a = await fixture(t, { homeDirectory, profileName: 'a', homeOverride: 10, homeOverrideAnyName: true });
    const b = await fixture(t, { homeDirectory, profileName: 'b' });
    assert.equal(a.homePatch, b.homePatch);
    const first = a.defer();
    assert.equal((await first.entered).current.count, 10);
    assert.equal((await readFile(a.homePatch + '.lock', 'utf8')).split('\n')[0], String(process.pid));
    const requests = new AsyncLocalStorage(), waiting = Promise.withResolvers();
    let observedWait = false, secondEntered = false;
    const hook = createHook({ init(_id, type) {
      if (requests.getStore() !== 'second-profile' || type !== 'Timeout' || observedWait) return;
      const stack = new Error().stack ?? '';
      if (!stack.includes('withFileLock') || !stack.includes('/dsh-atomic-write/')) return;
      observedWait = true;
      waiting.resolve();
    } });
    hook.enable();
    t.after(() => hook.disable());
    const second = requests.run('second-profile', () => b.defer());
    second.entered.then(() => { secondEntered = true; });
    await Promise.race([waiting.promise, second.result.then(outcome => { throw new Error('second edit settled before lock wait: ' + outcome.error?.message); })]);
    assert.equal(secondEntered, false);
    first.gate.resolve({ count: 11 });
    const firstOutcome = await first.result;
    assert.equal(firstOutcome.ok, true, firstOutcome.error?.stack);
    assert.equal((await second.entered).current.count, 11);
    second.gate.resolve({ count: 12 });
    const secondOutcome = await second.result;
    assert.equal(secondOutcome.ok, true, secondOutcome.error?.stack);
    assert.equal(b.entry.options.config.count, 12);
    assert.equal(b.entry.fiber.config.count, 12);
    assert.equal(b.editor.configuration().find(row => row.entry === b.entry).override.count, 12);
    await assert.rejects(readFile(a.homePatch + '.lock'), { code: 'ENOENT' });
  });
});

test('a row removed by the real Loader cannot be written by a late authorizer', async t => {
  const f = await fixture(t), before = await f.read();
  const edit = f.defer();
  await edit.entered;
  f.entry.parent.remove(f.entry.options.id);
  await f.ctx.loader.await();
  assert.equal(f.editor.entries().includes(f.entry), false);
  edit.gate.resolve({ count: 2 });
  const outcome = await edit.result;
  assert.equal(outcome.ok, false);
  assert.match(outcome.error.message, /entry changed during the edit/);
  assert.equal(await f.read(), before);
});

test('active rows still validate the awaited config before any file change', async t => {
  const f = await fixture(t), before = await f.read(), fiber = f.entry.fiber;
  const edit = f.defer();
  await edit.entered;
  edit.gate.resolve({ count: 'not-a-number' });
  const outcome = await edit.result;
  assert.equal(outcome.ok, false);
  assert.equal(await f.read(), before);
  assert.equal(f.entry.fiber, fiber);
  assert.equal(f.entry.options.config.count, 1);
});

test('editRow retains the inactive-row path for asynchronous authorizers', async t => {
  const f = await fixture(t, { disabled: true });
  assert.notEqual(f.entry.fiber?.state, 2);
  await assert.rejects(f.editor.edit(f.entry, current => current));
  const edit = f.defer('editRow');
  await edit.entered;
  edit.gate.resolve({ count: 3 });
  const outcome = await edit.result;
  assert.equal(outcome.ok, true, outcome.error?.stack);
  assert.equal(f.entry.options.disabled, true);
  assert.notEqual(f.entry.fiber?.state, 2);
  assert.equal(f.entry.options.config.count, 3);
  assert.equal(f.editor.configuration().find(row => row.entry === f.entry).override.count, 3);
});

test('editRow cannot overwrite a row activated while its authorizer was waiting', async t => {
  const f = await fixture(t, { disabled: true }), before = await f.read();
  assert.equal(f.entry.fiber, undefined);
  const edit = f.defer('editRow');
  await edit.entered;
  await f.entry.update({ disabled: false });
  await f.ctx.loader.await();
  assert.equal(f.entry.fiber.state, 2);
  edit.gate.resolve({ count: 7 });
  const outcome = await edit.result;
  const observed = { ok: outcome.ok, file: await f.read(), state: f.entry.fiber.state, count: f.entry.options.config.count };
  assert.deepEqual(observed, { ok: false, file: before, state: 2, count: 1 });
  assert.match(outcome.error.message, /entry changed during the edit/);
});

test('editing a relative unicode plugin path writes and reloads the correctly anchored row', async t => {
  const f = await fixture(t, { relative: true });
  assert.equal(f.entry.options.name, f.targetURL);
  await f.editor.edit(f.entry, current => ({ ...current, count: 4 }));
  assert.equal(f.entry.options.name, f.targetURL);
  assert.equal(f.entry.options.config.count, 4);
  assert.equal(f.entry.fiber.state, 2);
  assert.equal(f.editor.configuration().find(row => row.entry === f.entry).override.count, 4);
});

test('an awaited home-layer edit keeps the shared home symlink and the profile file', async t => {
  const f = await fixture(t, { homeOverride: 10, homeSymlink: true });
  const before = await f.read();
  const edit = f.defer();
  const args = await edit.entered;
  assert.equal(args.current.count, 10);
  edit.gate.resolve({ count: 11 });
  const outcome = await edit.result;
  assert.equal(outcome.ok, true, outcome.error?.stack);
  assert.equal(await f.read(), before);
  assert.equal((await lstat(f.homePatch)).isSymbolicLink(), true);
  assert.equal(await readFile(f.homePatch, 'utf8'), await readFile(f.sharedHome, 'utf8'));
  assert.equal(f.entry.options.config.count, 11);
  assert.equal(f.entry.fiber.state, 2);
});
