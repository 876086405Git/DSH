// A later command error cannot erase the last successful queued plan choice.
import test from 'node:test';
import { createRequire } from 'node:module';
import assert from 'node:assert/strict';
import { join } from 'node:path';
import { fixture as runtimeFixture, prefix, begin, end, boundary } from './fixtures/plan-runtime.mjs';
const sharp = createRequire(join(prefix, 'package.json'))('sharp');
const fixture = (t, options = {}) => runtimeFixture(t, { attachments: true, ...options });

async function rejectedOffWithImage(t, f) {
  const png = await sharp({ create: { width: 2, height: 2, channels: 3, background: { r: 100, g: 120, b: 140 } } }).png().toBuffer();
  const saved = [];
  const original = f.ctx.attachments.saveImages.bind(f.ctx.attachments);
  // Observe actual successful storage; never replace admission or file I/O.
  const spy = t.mock.method(f.ctx.attachments, 'saveImages', async inputs => {
    const refs = await original(inputs); saved.push(...refs); return refs;
  });
  let result;
  try {
    result = await f.command('/plan off', [{ type: 'image', mediaType: 'image/png', data: png.toString('base64'), name: 'synthetic.png' }]);
  } finally { spy.mock.restore(); }
  assert.equal(result.result.kind, 'error');
  assert.equal(result.result.text, 'Attachments cannot accompany /plan off.');
  assert.equal(saved.length, 1, 'valid image reached the real attachment store before the handler rejection');
  assert.deepEqual(Buffer.from((await f.ctx.attachments.readImage(saved[0])).data), png);
  return result;
}

for (const active of [false, true]) test(`failed later command preserves successful queued ${!active} through reopen`, async t => {
  const f = await fixture(t); const first = await f.open(); begin(first, active);
  assert.equal((await first.command(active ? '/plan off' : '/plan')).result.kind, 'success');
  assert.equal(first.ctx.planMode.planState(first.agent.session).wanted, !active);
  await rejectedOffWithImage(t, first);
  assert.deepEqual(first.ctx.planMode.get(first.agent), { active, pending: !active });
  assert.equal(first.ctx.planMode.planState(first.agent.session).wanted, !active);
  assert.equal(first.ctx.planMode.planState(first.agent.session).running, null);
  end(first); await first.flush(); await first.close();
  const second = await f.open(true);
  assert.deepEqual(second.ctx.planMode.get(second.agent), { active, pending: !active });
  await boundary(second);
  assert.deepEqual(second.ctx.planMode.get(second.agent), { active: !active });
});

test('failure without prior wanted stays empty; a successful opposite selection still clears wanted', async t => {
  const f = await fixture(t); const first = await f.open(); begin(first, false);
  await rejectedOffWithImage(t, first);
  assert.equal(first.ctx.planMode.planState(first.agent.session).wanted, null);
  assert.deepEqual(first.ctx.planMode.get(first.agent), { active: false });
  await first.command('/plan');
  assert.equal(first.ctx.planMode.planState(first.agent.session).wanted, true);
  assert.equal((await first.command('/plan off')).result.kind, 'success');
  assert.equal(first.ctx.planMode.planState(first.agent.session).wanted, null);
  await boundary(first);
  assert.deepEqual(first.ctx.planMode.get(first.agent), { active: false });
  end(first);
});

test('version 5 cached wrong result is discarded and the real state map refolds the JSONL', async t => {
  const f = await fixture(t, { cache: true });
  const first = await f.open(); begin(first, false);
  await first.command('/plan'); await rejectedOffWithImage(t, first); end(first);
  await first.ctx.sessionProjectionCache.write(first.agent.session);
  const header = first.agent.session.header;
  await first.flush(); await first.close();
  const second = await f.open(true, { beforeAgent: async ctx => {
    const table = ctx.storageDomain.get('session_projcache').table('sessions');
    const old = structuredClone(table.get(f.id));
    // Exact 0.3 version-5 fold result at this cut, in a detached cache record.
    old.rows.plan = { ...old.rows.plan, ver: 5, val: { ...old.rows.plan.val, wanted: null } };
    await table.put(f.id, old);
    const rows = ctx.sessionProjectionCache.checkpointRowsForHeader(header);
    assert.equal(rows.plan.ver, 5);
    assert.equal(rows.plan.val.wanted, null);
    // 0.3 seeds checkpoints only on a read open; writable resume refolds independently.
    const cold = await ctx.sessionData.open(f.id, { mode: 'read' });
    try { assert.equal(cold.getState('plan').value.wanted, true); }
    finally { await cold.close(); }
  } });
  assert.equal(second.ctx.planMode.planState(second.agent.session).wanted, true);
  assert.deepEqual(second.ctx.planMode.get(second.agent), { active: false, pending: true });
  await second.ctx.sessionProjectionCache.write(second.agent.session);
  const row = second.ctx.sessionProjectionCache.checkpointRowsForHeader(header).plan;
  assert.equal(row.ver, 6);
  assert.equal(row.val.wanted, true);
});
