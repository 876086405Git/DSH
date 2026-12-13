// Real files and the public store calls; the counter observes copies, not elapsed time.
import assert from 'node:assert/strict';
import { test } from 'node:test';
import * as fs from 'node:fs/promises';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { createCompanionStore } from '../bridge/dsh-go-bridge/lib/companion/store.js';

const NOW = 1_700_000_000_000;
const version = (value) => ({ storeId: value.storeId, expectedRevision: value.revision });

async function fixture(t) {
  const root = await fs.mkdtemp(join(process.env.DSH_GO_TEST_TMP || tmpdir(), 'dsh-go-snapshot-'));
  t.after(() => fs.rm(root, { recursive: true, force: true }));
  const filePath = join(root, 'state.json');
  const store = createCompanionStore({ filePath, now: () => NOW });
  let current = await store.getSnapshot();
  for (let n = 1; n <= 2; n++) {
    current = await store.upsertMemory({ ...version(current), memory: {
      id: `00000000-0000-4000-8000-00000000000${n}`,
      kind: 'fact', text: `Synthetic saved preference ${n}.`, keywords: ['saved', `preference${n}`],
      pinned: true, source: { kind: 'manual' }, expiresAt: null,
    } });
  }
  const snapshot = await store.getSnapshot();
  const document = JSON.parse(await fs.readFile(filePath, 'utf8'));
  return { filePath, store, snapshot, document };
}

function copyCounter(t, memories) {
  const ids = new Set(memories.map((memory) => memory.id));
  const nativeMap = Array.prototype.map;
  const descriptor = Object.getOwnPropertyDescriptor(Array.prototype, 'map');
  t.after(() => Object.defineProperty(Array.prototype, 'map', descriptor));
  const copies = { arrays: 0, records: 0, keywords: 0, sources: 0 };
  Object.defineProperty(Array.prototype, 'map', { ...descriptor, value: function (callback, thisArg) {
    const result = Reflect.apply(nativeMap, this, [callback, thisArg]);
    if (this.length === ids.size && this.every((memory) => ids.has(memory?.id))) {
      copies.arrays += Number(result !== this);
      for (let n = 0; n < this.length; n++) {
        copies.records += Number(result[n] !== this[n]);
        copies.keywords += Number(result[n]?.keywords !== this[n].keywords);
        copies.sources += Number(result[n]?.source !== this[n].source);
      }
    }
    return result;
  } });
  return copies;
}

test('warm state snapshots omit memory copies and expose only detached values', async (t) => {
  const f = await fixture(t);
  const before = await fs.readFile(f.filePath);
  const expected = JSON.stringify(f.snapshot);
  const copies = copyCounter(t, f.document.memories);
  const first = await f.store.getSnapshot();
  const second = await f.store.getSnapshot();
  const snapshotCopies = { ...copies };
  assert.equal(JSON.stringify(first), expected);
  assert.equal(JSON.stringify(second), expected);
  assert.equal(Object.hasOwn(first, 'memories'), false);
  assert.notEqual(first, second);
  assert.notEqual(first.state, second.state);
  assert.notEqual(first.capabilities, second.capabilities);
  first.state.closeness = 0.99;
  first.capabilities.persistence = 'changed response';
  assert.equal(JSON.stringify(second), expected);
  assert.equal(JSON.stringify(await f.store.getSnapshot()), expected);
  assert.deepEqual(await fs.readFile(f.filePath), before);

  // A memory-returning read is a positive control: the same observer must see its copies.
  const prior = { ...copies };
  const list = await f.store.getMemories();
  const listCopies = Object.fromEntries(Object.keys(copies).map((key) => [key, copies[key] - prior[key]]));
  assert.deepEqual(listCopies, { arrays: 1, records: 2, keywords: 2, sources: 2 });
  list.memories[0].text = 'Changed response';
  list.memories[0].keywords.push('changed');
  list.memories[0].source.kind = 'user-confirmed';
  assert.deepEqual((await f.store.getMemories()).memories, f.document.memories);
  t.diagnostic(JSON.stringify({ warmSnapshots: 2, memories: 2, snapshotCopies, listCopies }));
  assert.deepEqual(snapshotCopies, { arrays: 0, records: 0, keywords: 0, sources: 0 });
});

test('state snapshots still observe replaced files and preserve authoritative read failures', async (t) => {
  const f = await fixture(t);
  const peer = createCompanionStore({ filePath: f.filePath, now: () => NOW });
  const updated = await peer.event({ ...version(f.snapshot), type: 'pet' });
  const bytes = await fs.readFile(f.filePath);
  const expected = JSON.stringify(await peer.getSnapshot());
  const fresh = await f.store.getSnapshot();
  const warm = await f.store.getSnapshot();
  assert.equal(fresh.revision, updated.revision);
  assert.equal(JSON.stringify(fresh), expected);
  assert.equal(JSON.stringify(warm), expected);
  assert.deepEqual(await fs.readFile(f.filePath), bytes);
  assert.deepEqual((await f.store.getMemories()).memories, f.document.memories);

  const invalid = Buffer.from('{invalid-json');
  await fs.writeFile(f.filePath, invalid);
  await assert.rejects(f.store.getSnapshot(), { status: 503, code: 'companion/corrupt-store' });
  assert.deepEqual(await fs.readFile(f.filePath), invalid);
});
