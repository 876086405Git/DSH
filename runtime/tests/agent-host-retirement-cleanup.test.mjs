// A session's staged images outlive a failed cleanup: the hub keeps them and
// removes them on a later dispose, without disposing the backend again.
//   node --test runtime/tests/agent-host-retirement-cleanup.test.mjs
import assert from 'node:assert/strict';
import { spawn } from 'node:child_process';
import { once } from 'node:events';
import { chmod, mkdtemp, readdir, rm, stat } from 'node:fs/promises';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { test } from 'node:test';

const PNG = 'iVBORw0KGgoAAAANSUhEUgAAAAIAAAADCAYAAAC56t6BAAAAFklEQVR4nGP8z8Dwn4GBgYGJAQrgDAAxOwIE7x6DkQAAAABJRU5ErkJggg==';
const limits = {
  mediaTypes: ['image/png'], maxImageBytes: 1024, maxImagesPerMessage: 1,
  maxMessageImageBytes: 1024, maxImageDimension: 10, maxImagePixels: 100,
};

// Make removing the directory fail until the returned function runs: Windows
// refuses to remove a process's working directory, Unix a read-only parent.
async function pin(directory) {
  if (process.platform === 'win32') {
    // The child holds its working directory once its script runs, not at spawn.
    const child = spawn(process.execPath, ['-e', 'process.stdout.write("ready"); setInterval(() => {}, 1000)'],
      { cwd: directory, stdio: ['ignore', 'pipe', 'ignore'] });
    await once(child.stdout, 'data');
    return async () => { child.kill(); await once(child, 'exit'); };
  }
  await chmod(directory, 0o500);
  return () => chmod(directory, 0o700);
}

const exists = path => stat(path).then(() => true, error => {
  if (error.code === 'ENOENT') return false;
  throw error;
});

for (const [name, path] of [
  ['host', '../agent-host/lib/agents/hub.js'],
  ['bridge', '../bridge/dsh-go-bridge/lib/agents/hub.js'],
]) {
  test(`${name}: images whose cleanup failed are removed by a later dispose`, {
    skip: process.platform !== 'win32' && process.getuid() === 0 ? 'root ignores directory permissions' : false,
  }, async t => {
    const { AgentHub } = await import(path);
    const root = await mkdtemp(join(tmpdir(), 'agent-retirement-cleanup-'));
    // os.tmpdir() reads these on every call, so staging lands in this test's root.
    const saved = { TMPDIR: process.env.TMPDIR, TMP: process.env.TMP, TEMP: process.env.TEMP };
    Object.assign(process.env, { TMPDIR: root, TMP: root, TEMP: root });
    let unpin;
    t.after(async () => {
      for (const [key, value] of Object.entries(saved)) value === undefined ? delete process.env[key] : process.env[key] = value;
      await unpin?.();
      await rm(root, { recursive: true, force: true });
    });
    let backendDisposals = 0;
    const warnings = [];
    const session = {
      ref: { backendId: 'codex', sessionId: 'owned' }, cwd: root, status: 'idle',
      capabilities: { images: { limits } },
      history: async () => [], subscribe: () => () => {},
      async submit() { return { accepted: true }; },
      async dispose() { backendDisposals++; session.status = 'disposed'; },
    };
    const hub = new AgentHub({
      dataRoot: join(root, 'hub-data'), logger: { warn: message => warnings.push(message) },
      load: async () => ({ claudeBackend: { id: 'claude' }, codexBackend: { id: 'codex', open: async () => session }, ACP_PRESETS: [] }),
    });
    const key = await hub.start({ backendId: 'codex', target: { kind: 'resume', sessionId: 'owned', cwd: root } });
    await hub.submit(key, { text: 'look', clientMessageId: 'once', images: [{ mediaType: 'image/png', base64: PNG }] });
    const [staged] = (await readdir(root)).filter(entry => entry.startsWith('dsh-agent-images-'));
    const directory = join(root, staged);

    unpin = await pin(directory);
    await hub.close(key);
    assert.equal(warnings.length, 1, 'the failed cleanup is reported');
    assert.equal(await exists(directory), true);

    await unpin();
    unpin = undefined;
    await hub.dispose();
    assert.equal(await exists(directory), false, 'dispose retries the cleanup');
    assert.equal(backendDisposals, 1, 'the backend is not disposed again');
  });
}
