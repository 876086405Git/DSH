// Actual boot, Loader, resolution service and HMR, with a private HTTP registry
// and the caller's real pnpm executable. No package/update method is replaced.
import assert from 'node:assert/strict';
import { createHash } from 'node:crypto';
import { execFile } from 'node:child_process';
import { once } from 'node:events';
import { mkdir, mkdtemp, readFile, rm, writeFile } from 'node:fs/promises';
import { createServer } from 'node:http';
import { tmpdir } from 'node:os';
import { join, resolve } from 'node:path';
import { pathToFileURL } from 'node:url';
import { promisify } from 'node:util';

const exec = promisify(execFile);

export async function openUpdateRuntime({ scenario, initialEnabled = true, holdCheck = true }) {
  const prefix = resolve(process.env.DSH_PREFIX);
  const pnpm = resolve(process.env.PNPM_BIN);
  const moduleFile = name => join(prefix, 'node_modules/@deepseek-ai', name, 'lib/index.js');
  const boot = await import(pathToFileURL(moduleFile('dsh-app-boot')));
  const { PluginManager } = await import(pathToFileURL(moduleFile('dsh-plugin-manager')));
  const { default: Hmr } = await import(pathToFileURL(moduleFile('dsh-hmr')));
  const root = await mkdtemp(join(tmpdir(), 'plugin-update-runtime-'));
  const home = join(root, 'home'), dir = join(home, 'profiles/web');
  const name = 'own-selection-bundle', rowId = 'update-subject';
  const traceKey = 'plugin-update-runtime:' + root;
  const lifecycle = globalThis[Symbol.for(traceKey)] = [];
  const requests = [], operationEvents = [], warnings = [];
  const entered = Promise.withResolvers(), release = Promise.withResolvers();
  let ctx, server, watchdog, closed = false;
  const original = value => value?.[Symbol.for('cordis.original')] ?? value;
  const pending = new Set();
  const track = promise => {
    pending.add(promise);
    promise.then(() => pending.delete(promise), () => pending.delete(promise));
    return promise;
  };
  const dispose = async () => {
    if (closed) return;
    closed = true;
    clearTimeout(watchdog);
    release.resolve();
    try {
      await ctx?.fiber.dispose();
      await Promise.allSettled([...pending]);
    } finally {
      if (server) {
        server.closeAllConnections();
        await new Promise(done => server.close(done));
      }
      delete globalThis[Symbol.for(traceKey)];
      await rm(root, { recursive: true, force: true });
    }
  };
  try {
    await mkdir(dir, { recursive: true });
    const archives = new Map(), manifests = {};
    for (const version of ['1.0.0', '2.0.0', '3.0.0']) {
      const base = join(root, version), pkg = join(base, 'package');
      await mkdir(pkg, { recursive: true });
      const manifest = {
        name, version, type: 'module',
        exports: { '.': './index.mjs', './package.json': './package.json' },
        dsh: { bundle: { patch: './cordis.patch.yml' } },
      };
      manifests[version] = manifest;
      await writeFile(join(pkg, 'package.json'), JSON.stringify(manifest));
      await writeFile(join(pkg, 'index.mjs'), `
        export const name = 'update-subject';
        export function apply(ctx) {
          const events = globalThis[Symbol.for(${JSON.stringify(traceKey)})];
          events.push({ event: 'start', version: ${JSON.stringify(version)} });
          ctx.provide('updateFixtureVersion', ${JSON.stringify(version)});
          ctx.effect(() => () => events.push({ event: 'stop', version: ${JSON.stringify(version)} }));
        }
      `);
      await writeFile(join(pkg, 'cordis.patch.yml'),
        scenario === 'restore-disabled' && version === '2.0.0'
          ? ': [broken'
          : JSON.stringify([{ insert: [{ id: rowId, name }] }]));
      const archive = join(base, 'package.tgz');
      await exec('tar', ['-czf', archive, '-C', base, 'package']);
      archives.set(version, await readFile(archive));
    }
    let held = !holdCheck, origin;
    server = createServer(async (request, response) => {
      requests.push(request.url);
      if (request.url.startsWith('/tar/')) {
        const bytes = archives.get(request.url.slice(5));
        if (!bytes) { response.writeHead(404).end(); return; }
        response.writeHead(200, { 'content-type': 'application/octet-stream', 'content-length': bytes.length });
        response.end(bytes);
        return;
      }
      if (request.url !== '/' + name) { response.writeHead(404).end(); return; }
      if (!held) {
        held = true;
        entered.resolve();
        await release.promise;
      }
      const versions = Object.fromEntries(Object.entries(manifests).map(([version, manifest]) => [version, {
        ...manifest,
        dist: {
          tarball: origin + '/tar/' + version,
          integrity: 'sha512-' + createHash('sha512').update(archives.get(version)).digest('base64'),
        },
      }]));
      response.setHeader('content-type', 'application/json');
      response.end(JSON.stringify({ name, 'dist-tags': { latest: '3.0.0' }, versions,
        time: Object.fromEntries(Object.keys(versions).map(version => [version, '2025-01-01T00:00:00.000Z'])),
      }));
    });
    server.listen(0, '127.0.0.1');
    await once(server, 'listening');
    origin = `http://127.0.0.1:${server.address().port}`;
    const installed = join(dir, 'node_modules', name);
    await mkdir(installed, { recursive: true });
    for (const file of ['package.json', 'index.mjs', 'cordis.patch.yml']) {
      await writeFile(join(installed, file), await readFile(join(root, '1.0.0/package', file)));
    }
    await writeFile(join(dir, 'package.json'), JSON.stringify({ name: 'update-runtime-profile', private: true,
      dependencies: { [name]: '1.0.0' }, dsh: { profile: { bundles: initialEnabled ? [name] : [] } },
    }));
    const patchPath = join(dir, 'cordis.patch.yml'), main = join(dir, 'cordis.yml');
    const rows = [{ insert: [
      { id: 'timer', name: pathToFileURL(moduleFile('cordis-plugin-timer')).href },
      { id: 'hmr', name: pathToFileURL(moduleFile('dsh-hmr')).href, config: { root: [] } },
      { id: 'manager', name: pathToFileURL(moduleFile('dsh-plugin-manager')).href,
        config: { pnpmCommand: pnpm, inspectTimeoutMs: 30000, registry: origin, fallbackRegistries: [] } },
    ] }];
    await writeFile(main, '[]\n');
    await writeFile(patchPath, JSON.stringify(rows));
    const profile = {
      dir, home, installAnchor: join(prefix, 'node_modules/@deepseek-ai/dsh/package.json'), patchPath,
      overlayPaths: [], startedBundles: initialEnabled ? [name] : [], telemetryDisabledEnv: '1',
      packageManager: { command: pnpm,
        args: ['--config.store-dir=' + join(root, 'store')],
        env: { HOME: home, CI: 'true', PNPM_MAX_WORKERS: '1' } },
    };
    const loaded = boot.loadProfileDirectory('fixture', dir, profile.installAnchor);
    const resolution = await boot.createRuntimeResolution({ installAnchor: profile.installAnchor, profile: loaded, home });
    const ready = new Set();
    ctx = await boot.boot('fixture', main, boot.readProfilePatches('fixture', profile, loaded), async context => {
      context.provide('profileContext', profile);
      context.provide('appReady', { onReady(callback) { ready.add(callback); return () => ready.delete(callback); } });
      context.logger.exporter({ levels: { default: 2 }, export: event => {
        if (event.type === 'warn' || event.type === 'error') warnings.push({ type: event.type, args: event.args.map(String) });
      } });
      await context.plugin(boot.PluginPackages, { resolution });
    });
    const manager = ctx.pluginManager, hmr = original(ctx.hmr);
    assert.equal(Object.getPrototypeOf(original(manager)), PluginManager.prototype);
    assert.equal(Object.getPrototypeOf(hmr), Hmr.prototype);
    assert.equal(original(original(manager).ownerContext.get('hmr')), hmr);
    for (const callback of ready) callback();
    await hmr.applicationReady;
    // Initial file-watch notifications can still be queued after readiness.
    // Let their real reconciliation finish before the scenario or disposal.
    await hmr.runExclusive(async () => {});
    ctx.on('plugin-manager/update-state', state => operationEvents.push({ type: 'update', ...state }));
    ctx.on('plugin-manager/install-state', state => operationEvents.push({ type: 'install', ...state }));
    const activeVersion = () => ctx.get('updateFixtureVersion');
    assert.equal(activeVersion(), initialEnabled ? '1.0.0' : undefined);
    watchdog = setTimeout(() => {
      release.resolve();
      void ctx.fiber.dispose();
      server.closeAllConnections();
    }, 50000);
    return { root, dir, name, origin, manager, ctx, hmr, requests, lifecycle, warnings, operationEvents,
      activeVersion, track, dispose,
      inventory: async () => (await manager.listBundles()).find(row => row.name === name),
      enterCheck: update => Promise.race([entered.promise, update.then(value => {
        throw new Error('Update settled before the registry gate: ' + JSON.stringify(value));
      })]),
      releaseCheck: () => release.resolve(),
      snapshotFiles: () => Promise.all(['package.json', 'pnpm-lock.yaml', 'pnpm-workspace.yaml'].map(async file => {
        try { return await readFile(join(dir, file), 'utf8'); }
        catch (error) { if (error.code === 'ENOENT') return null; throw error; }
      })),
    };
  } catch (error) {
    await dispose();
    throw error;
  }
}
