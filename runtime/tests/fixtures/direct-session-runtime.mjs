import assert from 'node:assert/strict';
import { mkdtemp, mkdir, rm } from 'node:fs/promises';
import { basename, join, resolve } from 'node:path';
import { tmpdir } from 'node:os';
import { createPaths } from '../../direct/paths.mjs';
import { directRuntimeImports } from './direct-runtime-imports.mjs';

assert.ok(process.env.DSH_PREFIX, 'DSH_PREFIX must name the complete runtime prefix');
const prefix = resolve(process.env.DSH_PREFIX);
export const loadRuntimeModule = directRuntimeImports(prefix);
const load = loadRuntimeModule;
const { Context, Service } = await load('cordis');
const key = Symbol.for('dsh.go.direct');

export async function directSessionHarness(t, { direct = true, seed } = {}) {
  const root = await mkdtemp(join(tmpdir(), 'direct-session-create-'));
  const rootfs = join(root, 'rootfs');
  const guest = join(tmpdir(), `guest-${basename(root)}`);
  const paths = createPaths(rootfs);
  await mkdir(rootfs);
  const previous = globalThis[key];
  if (direct) globalThis[key] = paths;
  else delete globalThis[key];
  const ctx = new Context();
  t.after(async () => {
    try { await ctx.fiber.dispose(); }
    finally {
      if (previous === undefined) delete globalThis[key];
      else globalThis[key] = previous;
      await rm(root, { recursive: true, force: true });
      await rm(guest, { recursive: true, force: true });
    }
  });
  async function mount(name, config = {}) {
    const module = await load(name);
    return await ctx.plugin(module.default ?? module, config);
  }
  await mount('dsh-fs-local', { cwd: rootfs, diffBasisMaxBytes: 1048576 });
  await mount('dsh-llm');
  for (const name of ['dsh-session-store', 'dsh-session-data-persisted', 'dsh-session-projection',
    'dsh-system-prompt', 'dsh-tools', 'dsh-tool-registry-native', 'dsh-agent', 'dsh-agent-loop']) await mount(name);
  await mount('dsh-agent-default-model', { provider: 'local-fixture', model: 'fixture-model' });
  await mount('dsh-session-persistence-jsonl', { root: join(rootfs, 'sessions'), compression: 'none' });
  await mount('dsh-session-query');
  await mount('dsh-storage');
  await mount('dsh-storage-json', { root: join(rootfs, 'storage') });
  await mount('dsh-storage-domain', { backend: 'json' });
  const seeded = seed ? await seed({ root, rootfs, guest, paths, ctx }) : undefined;
  const workspaceFiber = await mount('dsh-workspace');
  await mount('dsh-typert-registry');
  await mount('dsh-attachment-local', { dshHome: rootfs });
  const { RemoteAccessService } = await load('dsh-api-remote-access');
  new RemoteAccessService(ctx);
  // There is no upload request; only this unused registration boundary is a peer.
  ctx.provide('fileUploads', { registerAgentResolver: () => () => {} });
  const { SessionController } = await load('dsh-api-session-controller');
  const controller = new SessionController(ctx, {});
  // Exercise the public controller methods without installing an HTTP carrier.
  await controller[Service.init]();
  return { root, rootfs, guest, paths, ctx, controller, workspaceFiber, seeded };
}

