// Real 0.3 registry, pluginEvents service and files; only the poll clock is controlled.
import assert from 'node:assert/strict';
import fs from 'node:fs/promises';
import { createRequire } from 'node:module';
import { tmpdir } from 'node:os';
import { join, resolve } from 'node:path';
import { pathToFileURL } from 'node:url';

const prefix = process.env.DSH_TEST_PREFIX ?? process.env.DSH_PREFIX;
if (!prefix) throw new Error('Set DSH_TEST_PREFIX or DSH_PREFIX to the pinned runtime');
const require = createRequire(join(resolve(prefix), 'package.json'));
const load = name => import(pathToFileURL(require.resolve('@deepseek-ai/' + name)));
const [{ Context }, { ClientModuleRegistry }, hmr] = await Promise.all([
  load('cordis'), load('dsh-client-modules'), load('dsh-client-hmr'),
]);

export async function fixture(t) {
  const root = await fs.mkdtemp(join(tmpdir(), 'client-hmr-follow-'));
  const ctx = new Context();
  const controllers = new Set(), intervals = new Set();
  let fired = 0, created = 0, disposed = false;
  t.mock.timers.enable({ apis: ['setInterval'] });
  const set = globalThis.setInterval, clear = globalThis.clearInterval;
  t.mock.method(globalThis, 'setInterval', (callback, ms, ...args) => {
    const timer = set(() => { if (ms === 500) fired++; callback(...args); }, ms);
    if (ms === 500) { intervals.add(timer); created++; }
    return timer;
  });
  t.mock.method(globalThis, 'clearInterval', timer => {
    intervals.delete(timer);
    return clear(timer);
  });
  t.after(async () => {
    for (const controller of controllers) controller.abort();
    try { await ctx.fiber.dispose(); }
    finally {
      t.mock.restoreAll(); t.mock.timers.reset();
      await fs.rm(root, { recursive: true, force: true });
    }
  });
  const id = 'client-hmr-follow-fixture';
  await fs.writeFile(join(root, 'package.json'), JSON.stringify({
    name: id, dsh: { client: { platform: 'web' } }, exports: { './client': './client.js' },
  }));
  await fs.writeFile(join(root, 'index.js'), '');
  const client = join(root, 'client.js');
  await fs.writeFile(client, 'globalThis.__clientHmrFollow = true;');
  const entry = {
    options: { name: pathToFileURL(join(root, 'index.js')).href }, fiber: { ctx },
    parent: { tree: { ctx: { baseUrl: pathToFileURL(root + '/').href } } },
  };
  ctx.provide('loader', { entries: () => [entry] });
  await ctx.plugin(ClientModuleRegistry).await();
  const hmrFiber = ctx.plugin(hmr, { pollIntervalMs: 500 });
  await hmrFiber.await();
  const service = ctx.pluginEvents;
  assert.equal(typeof service.follow, 'function');
  const open = async () => {
    const controller = new AbortController();
    controllers.add(controller);
    const stream = service.follow(controller.signal);
    const baseline = await stream.next();
    assert.equal(baseline.done, false);
    assert.equal(baseline.value.type, 'baseline');
    return { controller, stream, baseline: baseline.value,
      abort() { controller.abort(); controllers.delete(controller); },
    };
  };
  return {
    ctx, id, service, open,
    fired: () => fired,
    created: () => created,
    intervals: () => intervals.size,
    tick: ms => t.mock.timers.tick(ms),
    change: () => fs.appendFile(client, '\n// next build generation\n'),
    async disposeHmr() {
      if (disposed) return;
      disposed = true;
      await hmrFiber.dispose();
    },
  };
}
