// Phone ACP startup gets a longer probe window; native and desktop probes keep theirs.
import assert from 'node:assert/strict';
import { mkdtempSync, rmSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { test } from 'node:test';
import { AgentHub } from '../agent-host/lib/agents/hub.js';

const settle = () => new Promise(resolve => setImmediate(resolve));

function fixture(t, { marker, slow = 'acp:probe' } = {}) {
  const markers = ['DSH_GO_RUNTIME_ROOT', 'DSH_GO_OHOS_NATIVE_LIBRARY_DIR'];
  const saved = Object.fromEntries(markers.map(name => [name, process.env[name]]));
  for (const name of markers) {
    if (name === marker) process.env[name] = '/host/phone';
    else delete process.env[name];
  }
  t.mock.timers.enable({ apis: ['setTimeout', 'setInterval', 'Date'], now: 0 });
  const root = mkdtempSync(join(tmpdir(), 'agent-phone-probe-'));
  const started = Promise.withResolvers();
  const detection = Promise.withResolvers();
  const backend = id => ({ id, descriptor: { label: id }, detect() {
    if (id !== slow) return Promise.resolve({ installed: true });
    started.resolve();
    return detection.promise;
  } });
  const hub = new AgentHub({ dataRoot: root, load: async () => ({
    claudeBackend: backend('claude'), codexBackend: backend('codex'),
    ACP_PRESETS: [{}], createAcpBackend: () => backend('acp:probe'),
  }) });
  t.after(async () => {
    detection.resolve({ installed: true });
    await hub.dispose();
    rmSync(root, { recursive: true, force: true });
    for (const name of markers) {
      if (saved[name] === undefined) delete process.env[name];
      else process.env[name] = saved[name];
    }
  });
  let result;
  const listed = hub.list().then(rows => { result = rows.find(row => row.id === slow); return result; });
  return { started: started.promise, detection, listed, result: () => result };
}

test('both phone launch markers let ACP discovery finish after twenty seconds', async t => {
  for (const marker of ['DSH_GO_RUNTIME_ROOT', 'DSH_GO_OHOS_NATIVE_LIBRARY_DIR']) {
    await t.test(marker, async t => {
      const probe = fixture(t, { marker });
      await probe.started;
      t.mock.timers.tick(20_001);
      await settle();
      assert.equal(probe.result(), undefined);
      probe.detection.resolve({ installed: true, version: '1.2.3' });
      assert.equal((await probe.listed).version, '1.2.3');
    });
  }
});

test('phone ACP discovery is still bounded at forty-five seconds', async t => {
  const probe = fixture(t, { marker: 'DSH_GO_RUNTIME_ROOT' });
  await probe.started;
  t.mock.timers.tick(44_999);
  await settle();
  assert.equal(probe.result(), undefined);
  t.mock.timers.tick(1);
  assert.equal((await probe.listed).hint, 'detection timed out');
});

test('native phone probes and desktop ACP probes retain the twenty-second bound', async t => {
  for (const [marker, slow] of [
    ['DSH_GO_RUNTIME_ROOT', 'codex'],
    ['DSH_GO_RUNTIME_ROOT', 'claude'],
    [undefined, 'acp:probe'],
  ]) {
    await t.test(`${marker ?? 'desktop'} ${slow}`, async t => {
      const probe = fixture(t, { marker, slow });
      await probe.started;
      t.mock.timers.tick(19_999);
      await settle();
      assert.equal(probe.result(), undefined);
      t.mock.timers.tick(1);
      assert.equal((await probe.listed).hint, 'detection timed out');
    });
  }
});
