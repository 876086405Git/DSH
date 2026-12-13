import test from 'node:test';
import assert from 'node:assert/strict';
import { mkdir, stat, symlink } from 'node:fs/promises';
import { join } from 'node:path';
import { directSessionHarness as harness } from './fixtures/direct-session-runtime.mjs';

test('Session creation makes the Direct directory and persists its canonical header', async (t) => {
  const { guest, paths, ctx, controller } = await harness(t);
  const cwd = `${guest}/nested/project`;
  const created = await controller.create({ cwd });
  const agent = ctx.agents.get(created.sessionId);
  assert.ok(agent);
  assert.equal(agent.session.header.cwd, paths.toHost(cwd));
  assert.ok((await stat(paths.toHost(cwd))).isDirectory());
  await assert.rejects(stat(guest), { code: 'ENOENT' });
  await ctx.sessions.flush(agent.session);
  const stored = await ctx.sessionPersistence.open(created.sessionId, 'read');
  try { assert.equal(stored.header.cwd, paths.toHost(cwd)); }
  finally { await stored.close(); }
  const reused = await controller.create({ cwd, sessionId: created.sessionId });
  assert.equal(reused.sessionId, created.sessionId);
});

test('Session creation follows the physical parent of an existing directory symlink', async (t) => {
  const { guest, paths, ctx, controller } = await harness(t);
  const physical = paths.toHost(guest);
  await mkdir(join(physical, 'actual/sub'), { recursive: true });
  await symlink('actual/sub', join(physical, 'link'));
  const created = await controller.create({ cwd: `${guest}/link/../new` });
  assert.equal(ctx.agents.get(created.sessionId).session.header.cwd, join(physical, 'actual/new'));
  assert.ok((await stat(join(physical, 'actual/new'))).isDirectory());
  await assert.rejects(stat(guest), { code: 'ENOENT' });
});

test('Session creation rejects an outside physical symlink before mkdir', async (t) => {
  const { root, rootfs, controller } = await harness(t);
  const outside = join(root, 'outside');
  await mkdir(outside);
  await symlink(outside, join(rootfs, 'escape'));
  await assert.rejects(controller.create({ cwd: join(rootfs, 'escape/new') }), /compatible launch/);
  await assert.rejects(stat(join(outside, 'new')), { code: 'ENOENT' });
});

test('Session creation rejects an L2S alias before creating a project', async (t) => {
  const { rootfs, guest, paths, controller } = await harness(t);
  const l2s = join(rootfs, 'root/.l2s');
  await mkdir(l2s, { recursive: true });
  await mkdir(paths.toHost(guest), { recursive: true });
  await symlink(l2s, join(paths.toHost(guest), 'l2s'));
  await assert.rejects(controller.create({ cwd: `${guest}/l2s/new` }), /compatible launch/);
  await assert.rejects(stat(join(l2s, 'new')), { code: 'ENOENT' });
  await assert.rejects(stat(guest), { code: 'ENOENT' });
});

test('Session creation without Direct retains the native physical directory', async (t) => {
  const { rootfs, ctx, controller } = await harness(t, { direct: false });
  const cwd = join(rootfs, 'native-project');
  const created = await controller.create({ cwd });
  assert.equal(ctx.agents.get(created.sessionId).session.header.cwd, cwd);
  assert.ok((await stat(cwd)).isDirectory());
});

for (const recorded of ['guest', 'physical']) for (const requested of ['guest', 'physical']) {
  test(`Session reuse compares ${recorded} headers with ${requested} requests in one directory identity`, async (t) => {
    const f = await harness(t, { seed: async input => {
      await mkdir(input.paths.toHost(input.guest), { recursive: true });
      const cwd = recorded === 'guest' ? input.guest : input.paths.toHost(input.guest);
      const data = await input.ctx.sessionData.create('legacy-blank', { cwd });
      await data.flush();
      await input.ctx.sessionPersistence.flush();
      await data.close();
    } });
    const cwd = requested === 'guest' ? f.guest : f.paths.toHost(f.guest);
    const cold = await f.controller.create({ sessionId: 'legacy-blank', cwd });
    assert.equal(cold.sessionId, 'legacy-blank');
    const opposite = requested === 'guest' ? f.paths.toHost(f.guest) : f.guest;
    const live = await f.controller.create({ sessionId: 'legacy-blank', cwd: opposite });
    assert.equal(live.sessionId, 'legacy-blank');
    const different = `${f.guest}/different`;
    await mkdir(f.paths.toHost(different));
    await assert.rejects(f.controller.create({ sessionId: 'legacy-blank', cwd: different }),
      error => error.code === 'session/conflict');
  });
}
