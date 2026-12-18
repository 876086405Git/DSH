// Detection belongs to the hub until the vendor Promise settles, even after a timeout.
import assert from 'node:assert/strict';
import { mkdtempSync, rmSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { test } from 'node:test';
import { AgentHub as HostHub } from '../agent-host/lib/agents/hub.js';
import { AgentHub as BridgeHub } from '../bridge/dsh-go-bridge/lib/agents/hub.js';

const tick = () => new Promise(resolve => setImmediate(resolve));

function fixture(t, Hub, hooks = {}) {
  const root = mkdtempSync(join(tmpdir(), 'agent-detection-lifecycle-'));
  const calls = [];
  const backend = id => ({
    id, descriptor: { label: id },
    detect(host) {
      calls.push(id);
      return id === 'codex' && hooks.detect ? hooks.detect(host) : Promise.resolve({ installed: true });
    },
  });
  const module = { claudeBackend: backend('claude'), codexBackend: backend('codex'), ACP_PRESETS: [] };
  const hub = new Hub({ dataRoot: root, load: async () => { await hooks.load?.(); return module; } });
  t.after(async () => {
    hooks.release?.();
    await hub.dispose();
    rmSync(root, { recursive: true, force: true });
  });
  return { hub, calls };
}

for (const [name, Hub] of [['host', HostHub], ['bridge', BridgeHub]]) {
  test(`${name} dispose waits for raw detection after the list timeout result`, async t => {
    const entered = Promise.withResolvers(), release = Promise.withResolvers();
    const { hub } = fixture(t, Hub, {
      detect: () => { entered.resolve(); return release.promise; },
      release: () => release.resolve({ installed: true }),
    });
    t.mock.timers.enable({ apis: ['setTimeout'] });
    const listing = hub.list();
    await entered.promise;
    await tick();
    t.mock.timers.runAll();
    const rows = await listing;
    assert.equal(rows.find(row => row.id === 'codex').hint, 'detection timed out');
    let settled = false;
    const stopping = hub.dispose().then(() => { settled = true; });
    await tick();
    const stoppedBeforeVendor = settled;
    release.resolve({ installed: true });
    await stopping;
    assert.equal(stoppedBeforeVendor, false, 'a timeout result does not finish the vendor detection');
  });

  test(`${name} a list waiting for its module cannot start detection after disposal`, async t => {
    const entered = Promise.withResolvers(), release = Promise.withResolvers();
    const { hub, calls } = fixture(t, Hub, {
      load: () => { entered.resolve(); return release.promise; },
      release: () => release.resolve(),
    });
    const listing = hub.list().then(rows => ({ rows }), error => ({ error }));
    await entered.promise;
    const stopping = hub.dispose();
    release.resolve();
    const result = await listing;
    await stopping;
    assert.deepEqual(calls, [], 'shutdown must not launch detections when module loading completes');
    assert.equal(result.error?.code, 'disposed');
  });

  test(`${name} concurrent non-refresh lists coalesce in-flight detection for the same context`, async t => {
    const entered = Promise.withResolvers(), release = Promise.withResolvers();
    let codexCalls = 0;
    const { hub } = fixture(t, Hub, {
      detect: () => {
        codexCalls++;
        entered.resolve();
        return release.promise;
      },
      release: () => release.resolve({ installed: true, version: '1.0.0' }),
    });
    const first = hub.list({ cwd: '/work', locale: 'zh', only: ['codex'] });
    await entered.promise;
    const second = hub.list({ cwd: '/work', locale: 'zh', only: ['codex'] });
    await tick();
    assert.equal(codexCalls, 1, 'concurrent callers with identical context should share one detect call');
    release.resolve({ installed: true, version: '1.0.0' });
    const [a, b] = await Promise.all([first, second]);
    assert.equal(a.find(row => row.id === 'codex').version, '1.0.0');
    assert.equal(b.find(row => row.id === 'codex').version, '1.0.0');
  });

  test(`${name} refresh starts a fresh detection and prevents a slower stale probe from overwriting cache`, async t => {
    const firstEntered = Promise.withResolvers();
    const firstRelease = Promise.withResolvers();
    const secondRelease = Promise.withResolvers();
    let codexCalls = 0;
    const { hub } = fixture(t, Hub, {
      detect: () => {
        codexCalls++;
        if (codexCalls === 1) {
          firstEntered.resolve();
          return firstRelease.promise;
        }
        return secondRelease.promise;
      },
      release: () => {
        firstRelease.resolve({ installed: false });
        secondRelease.resolve({ installed: true, version: '2.0.0' });
      },
    });
    const first = hub.list({ cwd: '/work', locale: 'zh', only: ['codex'] });
    await firstEntered.promise;
    const refreshed = hub.list({ cwd: '/work', locale: 'zh', only: ['codex'], refresh: true });
    await tick();
    assert.equal(codexCalls, 2, 'explicit refresh must not reuse an older in-flight detection');
    secondRelease.resolve({ installed: true, version: '2.0.0' });
    const freshRows = await refreshed;
    assert.equal(freshRows.find(row => row.id === 'codex').version, '2.0.0');
    // Stale first probe finishes later and must not clobber the newer cached detection.
    firstRelease.resolve({ installed: false });
    await first;
    const cachedRows = await hub.list({ cwd: '/work', locale: 'zh', only: ['codex'] });
    assert.equal(codexCalls, 2);
    assert.equal(cachedRows.find(row => row.id === 'codex').installed, true);
    assert.equal(cachedRows.find(row => row.id === 'codex').version, '2.0.0');
  });
}
