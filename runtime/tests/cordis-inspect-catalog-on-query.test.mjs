import assert from 'node:assert/strict';
import { registerHooks } from 'node:module';
import { join, resolve } from 'node:path';
import test from 'node:test';
import { pathToFileURL } from 'node:url';

const prefix = process.env.DSH_TEST_PREFIX ?? process.env.DSH_PREFIX;
test('真实 Host runner 先列 provider，首次目录查询才构造生成数组', {
  skip: !prefix && '请设置 DSH_PREFIX 指向已准备的 0.3 引擎',
}, async () => {
  const key = Symbol.for('dsh-test-cordis-catalog-evaluations');
  globalThis[key] = 0;
  let probes = 0;
  const hook = registerHooks({
    load(url, context, next) {
      const loaded = next(url, context);
      if (!url.endsWith('/dsh-cordis-host-runner/lib/index.js')) return loaded;
      const source = typeof loaded.source === 'string' ? loaded.source : Buffer.from(loaded.source).toString();
      const anchor = 'const SERVICE_API = [';
      assert.equal(source.split(anchor).length, 2, 'one actual generated array declaration');
      probes++;
      return { ...loaded, source: source.replace(anchor,
        `globalThis[Symbol.for('dsh-test-cordis-catalog-evaluations')]++;\n${anchor}`) };
    },
  });
  let ctx;
  try {
    const packages = join(resolve(prefix), 'node_modules/@deepseek-ai');
    const load = name => import(pathToFileURL(join(packages, name, 'lib/index.js')));
    const [{ Context }, { DynamicCordisRunnerService }] = await Promise.all([
      load('cordis'), load('dsh-cordis-host-runner'),
    ]);
    assert.equal(probes, 1);
    ctx = new Context();
    ctx.provide('tools', { getAll: () => [] });
    new DynamicCordisRunnerService(ctx, DynamicCordisRunnerService.Config({}));
    const registry = ctx.cordisInspect;
    assert.deepEqual(registry.list().map(provider => provider.id), ['Service', 'Event', 'Config', 'Runtime', 'Tool']);
    const signal = new AbortController().signal;
    const tools = await registry.query('host', 'Tool', 'listTools', {}, undefined, signal);
    assert.deepEqual(tools, { tools: [] });
    assert.equal(globalThis[key], 0, 'listing providers and tools does not allocate the static catalogs');
    const value = await registry.query('host', 'Service', 'listService', { service: 'tools' }, undefined, signal);
    assert.equal(value.service.key, 'tools');
    assert.ok(value.service.methods.length > 0);
    assert.equal(globalThis[key], 1);
    const events = await registry.query('host', 'Event', 'listEvents', {}, undefined, signal);
    assert.ok(events.events.length > 0);
    assert.ok(events.events.every(event => !event.name.startsWith('cordis/')));
    const repeated = await registry.query('host', 'Service', 'listService', { service: 'tools' }, undefined, signal);
    assert.deepEqual(repeated, value);
    assert.equal(globalThis[key], 1, 'repeated queries reuse the same immutable catalog initialization');
  } finally {
    await ctx?.fiber.dispose();
    hook.deregister();
    delete globalThis[key];
  }
});

test('未打包的 provider 入口也在查询时才导入目录，并保留原返回值', {
  skip: !prefix && '请设置 DSH_PREFIX 指向已准备的 0.3 引擎',
}, async () => {
  let catalogs = 0;
  const hook = registerHooks({
    load(url, context, next) {
      const loaded = next(url, context);
      if (url.endsWith('/dsh-cordis-host-runner/lib/types/api-catalog.js')) catalogs++;
      return loaded;
    },
  });
  try {
    const base = join(resolve(prefix), 'node_modules/@deepseek-ai/dsh-cordis-host-runner/lib/types');
    const { hostInspectProviders } = await import(pathToFileURL(join(base, 'inspect-providers.js')));
    const providers = hostInspectProviders({});
    assert.equal(catalogs, 0);
    const service = providers.find(provider => provider.manifest.id === 'Service');
    const events = providers.find(provider => provider.manifest.id === 'Event');
    const value = await service.query('listService', { service: 'tools' });
    assert.equal(catalogs, 1);
    const catalog = await import(pathToFileURL(join(base, 'api-catalog.js')));
    assert.deepEqual(value, catalog.queryServiceApi('tools'));
    assert.deepEqual(await events.query('listEvents', {}),
      catalog.queryEventApi(undefined, catalog.EVENT_API.filter(event => !event.name.startsWith('cordis/'))));
    assert.equal(catalogs, 1);
  } finally {
    hook.deregister();
  }
});
