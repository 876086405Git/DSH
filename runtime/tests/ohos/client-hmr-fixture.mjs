// Real HMR, registry, generated Remote descriptor and Gateway; only interval time is controlled.
// Loader entries and admitted owner Peers are fixtures, not authentication or Loader tests.
import assert from 'node:assert/strict';
import fs from 'node:fs/promises';
import { createRequire } from 'node:module';
import { join, resolve } from 'node:path';
import { pathToFileURL } from 'node:url';
import { tmpdir } from 'node:os';

const prefix = process.env.DSH_TEST_PREFIX ?? process.env.DSH_PREFIX;
if (!prefix) throw new Error('Set DSH_TEST_PREFIX or DSH_PREFIX to the pinned patched runtime');
const require = createRequire(join(resolve(prefix), 'package.json'));
const load = name => import(pathToFileURL(require.resolve('@deepseek-ai/' + name)));
const [{ Context }, { ClientModuleRegistry }, hmr, { TYPERT }, { TypertRegistry },
  { TypertGatewayService }, { RemoteAccessService }, { Peer }] = await Promise.all([
  load('cordis'), load('dsh-client-modules'), load('dsh-client-hmr'), load('dsh-client-hmr/typert'),
  load('dsh-typert-registry'), load('dsh-api-gateway'), load('dsh-api-remote-access'), load('dsh-client-connection'),
]);

export async function until(predicate, message) {
  const deadline = performance.now() + 2000;
  while (!predicate()) {
    if (performance.now() >= deadline) throw new Error(message);
    await new Promise(resolve => setTimeout(resolve, 5));
  }
}

export async function fixture(t) {
  const root = await fs.mkdtemp(join(tmpdir(), 'ohos-hmr-'));
  const ctx = new Context(), clients = new Set(), intervals = new Set();
  let fired = 0, disposed = false;
  t.mock.timers.enable({ apis: ['setInterval'] });
  const set = globalThis.setInterval, clear = globalThis.clearInterval;
  t.mock.method(globalThis, 'setInterval', (callback, ms, ...args) => {
    const timer = set(() => { if (ms === 500) fired++; callback(...args); }, ms);
    if (ms === 500) intervals.add(timer);
    return timer;
  });
  t.mock.method(globalThis, 'clearInterval', timer => {
    intervals.delete(timer);
    return clear(timer);
  });
  const dispose = async () => {
    if (disposed) return;
    disposed = true;
    await Promise.all([...clients].map(client => client.close()));
    await ctx.fiber.dispose();
  };
  t.after(async () => {
    try { await dispose(); }
    finally { t.mock.restoreAll(); t.mock.timers.reset(); await fs.rm(root, { recursive: true, force: true }); }
  });
  await fs.writeFile(join(root, 'package.json'), JSON.stringify({
    name: 'ohos-hmr-fixture', dsh: { client: { platform: 'web' } }, exports: { './client': './client.js' },
  }));
  await fs.writeFile(join(root, 'index.js'), '');
  const clientPath = join(root, 'client.js');
  await fs.writeFile(clientPath, 'globalThis.__ohosHmr = true;');
  const entryFiber = ctx.plugin(function clientEntry() {});
  await entryFiber.await();
  const entry = { options: { name: pathToFileURL(join(root, 'index.js')).href }, fiber: entryFiber,
    parent: { tree: { ctx: { baseUrl: pathToFileURL(root + '/').href } } } };
  ctx.provide('loader', { entries: () => [entry] });
  await ctx.plugin(ClientModuleRegistry).await();
  await ctx.plugin(TypertRegistry).await();
  ctx.typert.register(TYPERT);
  await ctx.plugin(RemoteAccessService).await();
  await ctx.plugin(TypertGatewayService).await();
  const hmrFiber = ctx.plugin(hmr, { pollIntervalMs: 500 });
  await hmrFiber.await();
  await until(() => ctx.get('pluginEvents') !== undefined, 'HMR Remote service not mounted');

  async function prepare() {
    const peer = new Peer(ctx, { principal: { kind: 'owner' } });
    const control = new AbortController();
    let source;
    try {
      source = await ctx.typertGateway.stream({ namespace: 'pluginEvents', method: 'follow',
        args: {}, peer, signal: control.signal });
    } catch (error) {
      await peer.dispose();
      throw error;
    }
    const iterator = source[Symbol.asyncIterator]();
    const client = {
      iterator, peer, frames: [], settled: false, error: undefined, done: undefined,
      async close() {
        control.abort();
        if (client.done) await client.done;
        await iterator.return();
        await peer.dispose();
        assert.equal(peer.signal.aborted, true);
        clients.delete(client);
      },
      start() {
        client.done = (async () => {
          try {
            for await (const frame of iterator) client.frames.push(frame);
          } catch (error) {
            if (!(error.code === 'gateway/cancelled' && (control.signal.aborted || peer.signal.aborted))) {
              client.error = error;
            }
          } finally { client.settled = true; }
        })();
      },
    };
    clients.add(client);
    return client;
  }

  return {
    ctx, dispose, prepare, retireHmr: () => hmrFiber.dispose(),
    fired: () => fired, intervals: () => intervals.size, clients: () => clients.size,
    tick: ms => t.mock.timers.tick(ms),
    change: () => fs.appendFile(clientPath, '\n// next build generation\n'),
    async open() {
      const client = await prepare();
      client.start();
      await until(() => client.frames.length > 0 || client.settled, 'initial baseline missing');
      if (client.error) throw client.error;
      assert.equal(client.frames[0]?.type, 'baseline');
      return client;
    },
  };
}
