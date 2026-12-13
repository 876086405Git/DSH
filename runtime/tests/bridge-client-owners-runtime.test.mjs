import assert from 'node:assert/strict';
import { mkdir, mkdtemp, readFile, rm, writeFile } from 'node:fs/promises';
import { createRequire } from 'node:module';
import { tmpdir } from 'node:os';
import { join, resolve } from 'node:path';
import { fileURLToPath, pathToFileURL } from 'node:url';
import test from 'node:test';
import vm from 'node:vm';

const prefix = process.env.DSH_PREFIX;
const clientPath = process.env.DSH_BRIDGE_CLIENT_FILE
  || fileURLToPath(new URL('../bridge/dsh-go-bridge/lib/client.js', import.meta.url));

test('real slot owners remain distinct when the bridge loads after identically named plugins', {
  skip: !prefix && 'DSH_PREFIX must name the complete 0.3 runtime', timeout: 15000,
}, async t => {
  const modules = join(resolve(prefix), 'node_modules');
  const require = createRequire(join(modules, '@deepseek-ai/dsh/package.json'));
  // The browser bundles use workspace React dependencies, locked separately
  // from the runtime. Install with npm ci --prefix runtime/tests/fixtures/client-ui.
  const requireUi = createRequire(new URL('./fixtures/client-ui/package.json', import.meta.url));
  const { boot } = await import(pathToFileURL(require.resolve('@deepseek-ai/dsh-app-boot')));
  const cordis = await import(pathToFileURL(require.resolve('@deepseek-ai/cordis')));
  const dependencies = new Map([
    ['@deepseek-ai/cordis', cordis],
    ...['react', 'react-dom', 'react-dom/client', 'react/jsx-runtime'].map(name => [name, requireUi(name)]),
  ]);
  const posts = [];
  let pending;
  const window = {
    __DSH_BOOT__: { rev: 'fixture' },
    __ModuleLoader__: { load({ factory }) {
      pending = factory(name => {
        assert(dependencies.has(name), 'unexpected browser bundle dependency: ' + name);
        return dependencies.get(name);
      });
    } },
  };
  // The module-loader and page boundaries are controlled. Both official
  // bundles are evaluated whole; registrations use the real Cordis Loader.
  const page = vm.createContext({
    window, location: { hash: '' }, document: { baseURI: 'http://localhost/' },
    URL, console, queueMicrotask, setTimeout: () => 1, clearTimeout() {},
    fetch: async (_url, options) => {
      posts.push(JSON.parse(options.body));
      return { ok: true };
    },
  });
  async function loadBundle(path) {
    pending = undefined;
    vm.runInContext(await readFile(path, 'utf8'), page, { filename: path });
    assert(pending, 'the bundle registered its complete module factory');
    return await pending;
  }
  const slots = await loadBundle(join(modules, '@deepseek-ai/dsh-client-ui-slots/lib/client.js'));
  dependencies.set('@deepseek-ai/dsh-client-ui-slots/client', slots);
  const { SlotRegistry } = await loadBundle(join(modules, '@deepseek-ai/dsh-client-ui-renderer/lib/client.js'));
  assert.equal(typeof SlotRegistry, 'function');

  const root = await mkdtemp(join(tmpdir(), 'bridge-slot-owners-'));
  let ctx;
  t.after(async () => {
    await ctx?.fiber.dispose();
    await rm(root, { recursive: true, force: true });
  });
  async function fixture(name, entry, source) {
    const dir = join(root, 'node_modules', name);
    await mkdir(dir, { recursive: true });
    await writeFile(join(dir, 'package.json'), JSON.stringify({
      name, version: '1.0.0', type: 'module', exports: { [entry]: './entry.js' },
    }));
    await writeFile(join(dir, 'entry.js'), source);
  }
  const slot = 'fixture.slot';
  await fixture('fixture-owner', './client', [
    "export const name = 'fixture-owner';",
    "export function apply(ctx) {",
    "  ctx.slots.register({ name: 'root', children: { 'fixture.slot': { kind: 'list', scope: 'root' } } }, () => null);",
    "}",
  ].join('\n'));
  const owners = [
    { name: 'alpha-plugin', entry: './client', id: 'alpha', registrant: 'shared' },
    { name: 'beta-plugin', entry: './client', id: 'beta', registrant: 'shared' },
    { name: '@scope/client', entry: '.', id: 'scoped', registrant: 'scoped' },
  ];
  for (const owner of owners) {
    await fixture(owner.name, owner.entry,
      'export const name = ' + JSON.stringify(owner.registrant) + ';\n'
      + 'export function apply(ctx) { ctx.slots.inject(\'fixture.slot\', () => ctx.slots.register('
      + JSON.stringify({ name: slot, id: owner.id }) + ', () => '
      + JSON.stringify(owner.name) + ')); }\n');
  }
  const config = join(root, 'cordis.json');
  await writeFile(config, JSON.stringify([
    { id: 'owner', name: 'fixture-owner/client' },
    ...owners.map(owner => ({
      id: owner.id, name: owner.entry === '.' ? owner.name : owner.name + '/client',
    })),
  ]));
  ctx = await boot('dsh', config, [], async c => { new SlotRegistry(c); });
  const stored = Array.from(ctx.slots.entries(slot));
  assert.deepEqual(stored.map(entry => [entry.options.id, entry.module, entry.registrant]).sort((a, b) => a[0].localeCompare(b[0])), [
    ['alpha', 'alpha-plugin', 'shared'], ['beta', 'beta-plugin', 'shared'], ['scoped', '@scope/client', 'scoped'],
  ]);

  const bridge = await loadBundle(clientPath);
  const mounted = await ctx.plugin(bridge);
  const api = window.__dshGoBridge;
  assert(api, 'the bridge mounted after the real registrations');
  assert.deepEqual(Array.from(api.occupants(slot), entry => [entry.cell, entry.package]).sort((a, b) => a[0].localeCompare(b[0])), [
    ['alpha', 'alpha-plugin'], ['beta', 'beta-plugin'], ['scoped', '@scope/client'],
  ]);
  assert.equal(api.filter(slot, [{ package: 'alpha-plugin', cell: 'alpha' }]), true);
  const visible = () => Array.from(ctx.slots.entriesOfSlot(slot), entry => entry.component()).filter(Boolean).sort();
  assert.deepEqual(visible(), ['alpha-plugin']);
  await api.report();
  assert.equal(posts.at(-1).unresolved, 0);
  assert.deepEqual(posts.at(-1).slots[slot].map(entry => [entry.cell, entry.package]).sort((a, b) => a[0].localeCompare(b[0])), [
    ['alpha', 'alpha-plugin'], ['beta', 'beta-plugin'], ['scoped', '@scope/client'],
  ]);

  const alpha = [...ctx.loader.entries()].find(entry => entry.options.id === 'alpha');
  assert(alpha?.fiber, 'the loader owns the alpha registration');
  await alpha.fiber.dispose();
  assert.deepEqual(visible(), []);
  assert(!Array.from(api.occupants(slot)).some(entry => entry.package === 'alpha-plugin'));
  await mounted.dispose();
  assert.equal(window.__dshGoBridge, undefined);
  assert.deepEqual(visible(), ['@scope/client', 'beta-plugin']);
});
