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
}
