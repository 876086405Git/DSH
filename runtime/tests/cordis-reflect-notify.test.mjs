import test from 'node:test';
import assert from 'node:assert/strict';
import { resolve, join } from 'node:path';
import { pathToFileURL } from 'node:url';

const prefix = resolve(process.env.DSH_TEST_PREFIX ?? process.env.DSH_PREFIX);
const { Context } = await import(pathToFileURL(join(prefix, 'node_modules/@deepseek-ai/cordis/lib/index.js')));

// Loader context updates can leave the service diff empty. Work must then be
// independent of the number of registered plugins.
test('an empty service change does not enumerate the plugin registry', async t => {
  const ctx = new Context();
  t.after(() => ctx.fiber.dispose());
  const values = t.mock.method(ctx.registry, 'values');
  const events = [];
  ctx.on('internal/service', name => events.push(name));
  ctx.reflect.notify([]);
  assert.equal(values.mock.callCount(), 0);
  assert.deepEqual(events, []);
  ctx.reflect.notify(['fixture']);
  assert.equal(values.mock.callCount(), 1);
  assert.deepEqual(events, ['fixture']);
});
