// Catalog queries own transient processes even when no session or HTTP response does.
import assert from 'node:assert/strict';
import { mkdirSync, mkdtempSync, readFileSync, readdirSync, renameSync, rmSync, watch, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { test } from 'node:test';
import { setImmediate as turn } from 'node:timers/promises';
import { fileURLToPath } from 'node:url';
import { AgentHub as HostHub } from '../agent-host/lib/agents/hub.js';
import { AgentHub as BridgeHub } from '../bridge/dsh-go-bridge/lib/agents/hub.js';

const implementations = [
  ['host', HostHub, await import('../agent-host/lib/vendor/agent-backends/agent-backends.mjs')],
  ['bridge', BridgeHub, await import('../bridge/dsh-go-bridge/lib/vendor/agent-backends/agent-backends.mjs')],
];
const pending = () => { let resolve; const promise = new Promise(yes => { resolve = yes; }); return { promise, resolve }; };
const atomic = (path, value) => { writeFileSync(`${path}.tmp`, JSON.stringify(value)); renameSync(`${path}.tmp`, path); };
const ended = pid => { assert.ok(Number.isSafeInteger(pid) && pid > 0); assert.throws(() => process.kill(pid, 0), { code: 'ESRCH' }); };

function fixture(t, [, Hub, vendor], { native = false, holdLoad = false } = {}) {
  const root = mkdtempSync(join(tmpdir(), 'agent-catalog-life-')), records = join(root, 'records');
  mkdirSync(records);
  const saved = Object.fromEntries(['HOME', 'USERPROFILE', 'DSH_HOME'].map(key => [key, process.env[key]]));
  Object.assign(process.env, { HOME: root, USERPROFILE: root, DSH_HOME: join(root, 'dsh') });
  const entered = pending(), loadRelease = pending(), requests = [];
  if (!holdLoad) loadRelease.resolve();
  let nativeCalls = 0, sharedCloses = 0;
  const backend = id => ({ id, descriptor: { label: id }, detect: async () => ({ installed: false }) });
  const codexBackend = backend('codex');
  if (native) codexBackend.catalog = { async list() { nativeCalls++; return []; } };
  const hub = new Hub({ dataRoot: join(root, 'agents'), load: async () => {
    entered.resolve(); await loadRelease.promise;
    return { ...vendor, codexBackend, claudeBackend: backend('claude'),
      ACP_PRESETS: native ? [] : [{ key: 'catalog-fixture', label: 'Local catalog fixture', command: process.execPath,
        args: [fileURLToPath(new URL('./fixtures/agent-host-catalog.cjs', import.meta.url)), records] }],
      async closeAllCodexHubs() { sharedCloses++; await vendor.closeAllCodexHubs(); },
    };
  } });
  const rows = () => readdirSync(records).filter(file => /^\d+\.(initialize|listing)\.json$/.test(file)).map(file => JSON.parse(readFileSync(join(records, file), 'utf8')));
  const release = (pid, error) => atomic(join(records, `${pid}.release.json`), error ? { error } : {});
  const query = cwd => {
    const request = hub.sessions(native ? 'codex' : 'acp:catalog-fixture', { cwd });
    requests.push(request); request.catch(() => {});
    return request;
  };
  t.after(async () => {
    loadRelease.resolve();
    for (const row of rows()) if (row.phase === 'listing') release(row.pid);
    await Promise.allSettled(requests);
    try { await hub.dispose(); }
    finally {
      for (const [key, value] of Object.entries(saved)) {
        if (value === undefined) delete process.env[key]; else process.env[key] = value;
      }
      rmSync(root, { recursive: true, force: true });
    }
  });
  return { root, hub, query, entered, loadRelease, release,
    get nativeCalls() { return nativeCalls; }, get sharedCloses() { return sharedCloses; },
    // Resolves when the fixture records session/list for `cwd`; fails if `query` settles first.
    listing(cwd, query) {
      return new Promise((resolve, reject) => {
        const check = () => {
          const row = rows().find(row => row.phase === 'listing' && row.cwd === cwd);
          if (row) { watcher.close(); resolve(row); }
        };
        const watcher = watch(records, check);
        query.then(value => reject(new Error(`catalog query settled before session/list: ${JSON.stringify(value)}`)), reject)
          .finally(() => watcher.close());
        check();
      });
    },
    async prepare() {
      const row = (await hub.list()).find(row => row.id === 'acp:catalog-fixture');
      assert.equal(row?.resumable, true, 'real detect must establish the catalog before querying it');
    },
  };
}

for (const implementation of implementations) {
  const [name] = implementation;
  test(`${name}: dispose waits for an ACP catalog query and its process close`, { timeout: 15_000 }, async t => {
    const f = fixture(t, implementation);
    await f.prepare();
    const cwd = join(f.root, 'one');
    const query = f.query(cwd), row = await f.listing(cwd, query);
    let outcome;
    // No HTTP response is keeping the host alive for this query.
    const disposal = f.hub.dispose().then(() => { outcome = 'closed'; }, error => { outcome = error; });
    await turn();
    assert.equal(outcome, undefined);
    f.release(row.pid);
    await disposal;
    assert.equal(outcome, 'closed');
    ended(row.pid);
    assert.deepEqual(await query, []);
  });

  test(`${name}: one failed catalog query does not release another query or skip shared cleanup`, { timeout: 15_000 }, async t => {
    const f = fixture(t, implementation);
    await f.prepare();
    const a = join(f.root, 'failed'), b = join(f.root, 'pending');
    const failing = f.query(a), second = f.query(b);
    const first = failing.then(value => ({ value }), error => ({ error }));
    const [one, two] = await Promise.all([f.listing(a, failing), f.listing(b, second)]);
    let outcome;
    const disposal = f.hub.dispose().then(() => { outcome = 'closed'; }, error => { outcome = error; });
    f.release(one.pid, 'fixture session/list failed');
    assert.equal((await first).error?.message, 'fixture session/list failed');
    ended(one.pid);
    await turn();
    assert.equal(outcome, undefined);
    assert.equal(f.sharedCloses, 0);
    f.release(two.pid);
    await disposal;
    assert.equal(outcome, 'closed');
    ended(two.pid);
    assert.deepEqual(await second, []);
    assert.equal(f.sharedCloses, 1);
  });

  test(`${name}: a catalog waiting for cold load cannot start after disposal begins`, { timeout: 5000 }, async t => {
    const f = fixture(t, implementation, { native: true, holdLoad: true });
    const query = f.query(f.root).then(value => ({ value }), error => ({ error }));
    await f.entered.promise;
    const disposal = f.hub.dispose();
    f.loadRelease.resolve();
    const result = await query;
    await disposal;
    assert.equal(result.error?.code, 'disposed');
    assert.equal(f.nativeCalls, 0);
  });
}
