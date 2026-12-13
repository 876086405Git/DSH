// Actual 0.3 engine modules and SessionData-backed projection registration.
// No loop is mounted: this checks adapter loading and its unavailable result,
// not model admission, tool execution, or a complete recall composition.
import assert from 'node:assert/strict';
import { createHash } from 'node:crypto';
import { readFile } from 'node:fs/promises';
import { join, resolve } from 'node:path';
import { pathToFileURL } from 'node:url';
import test from 'node:test';
import { createRecallEngineAdapter } from '../bridge/dsh-go-bridge/lib/companion/recall-engine.js';
import { createRecallContexts } from '../bridge/dsh-go-bridge/lib/companion/recall-context.js';

const prefix = process.env.DSH_COMPANION_RECALL_PREFIX;

test('0.3 recall adapter loads before its loop is mounted and reports the missing capability', {
  skip: !prefix && 'Set DSH_COMPANION_RECALL_PREFIX to the verified 0.3 companion prefix',
  timeout: 15000,
}, async t => {
  const root = resolve(prefix), base = join(root, 'node_modules', '@deepseek-ai');
  const pins = JSON.parse(await readFile(new URL('../patches/pins.json', import.meta.url), 'utf8'));
  for (const name of ['dsh-llm', 'dsh-llm-deepseek', 'dsh-session-store',
    'dsh-session-data-persisted', 'dsh-tools', 'dsh-subagent', 'dsh-session-title-llm', 'dsh-compaction-basic']) {
    assert.equal(JSON.parse(await readFile(join(base, name, 'package.json'), 'utf8')).version, '0.3.0-rc.1');
    for (const [path, pin] of Object.entries(pins.patches[`companion/${name}.diff`]['0.3.0-rc.1'])) {
      assert.equal(createHash('sha256').update(await readFile(join(root, path))).digest('hex'), pin.after);
    }
  }
  const load = name => import(pathToFileURL(join(base, name, 'lib/index.js')).href);
  const [cordis, data, store, projections] = await Promise.all([
    load('cordis'), load('dsh-session-data-persisted'), load('dsh-session-store'), load('dsh-session-projection'),
  ]);
  const ctx = new cordis.Context(), contexts = createRecallContexts();
  t.after(async () => { contexts.dispose(); await ctx.fiber.dispose(); });
  ctx.provide('profileContext', { installAnchor: join(base, 'dsh-session/package.json') });
  for (const module of [data, store, projections]) await ctx.plugin(module.default);
  const adapter = await createRecallEngineAdapter(ctx, { contexts });
  assert.deepEqual(adapter.capability(), { supported: false, reason: 'engine-unpatched' });
  await ctx.fiber.dispose();
  assert.deepEqual(adapter.capability(), { supported: false, reason: 'adapter-unavailable' });
});
