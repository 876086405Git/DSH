import test from 'node:test';
import assert from 'node:assert/strict';
import * as fs from 'node:fs/promises';
import { join } from 'node:path';
import { createHash } from 'node:crypto';
import { fixture, createGitFs } from './git-owned-fixture.mjs';

const sha = bytes => createHash('sha256').update(bytes).digest('hex');

async function observedFile(filename) {
  const value = await fs.lstat(filename);
  const exact = await fs.lstat(filename, { bigint: true });
  const bytes = await fs.readFile(filename);
  return { dev: value.dev, ino: value.ino, mode: value.mode, size: value.size,
    mtimeMs: value.mtimeMs, mtimeDateMs: value.mtime.getTime(), mtimeNs: String(exact.mtimeNs),
    ctimeMs: value.ctimeMs, ctimeDateMs: value.ctime.getTime(), ctimeNs: String(exact.ctimeNs),
    contentBytes: bytes.length, contentSha256: sha(bytes) };
}

function observedIndex(bytes) {
  assert.equal(bytes.toString('ascii', 0, 4), 'DIRC');
  assert.ok([2, 3].includes(bytes.readUInt32BE(4)));
  assert.equal(bytes.readUInt32BE(8), 1, 'fixture has exactly one tracked file');
  const start = 12, flags = bytes.readUInt16BE(start + 60);
  const nameStart = start + 62 + ((flags & 0x4000) ? 2 : 0);
  assert.equal(bytes.toString('utf8', nameStart, bytes.indexOf(0, nameStart)), 'tracked.txt');
  return { bytes: bytes.length, sha256: sha(bytes),
    ctimeSeconds: bytes.readUInt32BE(start), ctimeNanoseconds: bytes.readUInt32BE(start + 4),
    mtimeSeconds: bytes.readUInt32BE(start + 8), mtimeNanoseconds: bytes.readUInt32BE(start + 12),
    ino: bytes.readUInt32BE(start + 20), mode: bytes.readUInt32BE(start + 24),
    size: bytes.readUInt32BE(start + 36), oid: bytes.toString('hex', start + 40, start + 60) };
}

test('git status detects a same-size edit within one Date millisecond without rewriting the index', async t => {
  // Controlled file mtimes establish one reachable precision boundary. They do
  // not measure how often a real editor or device naturally reaches it.
  const requestedTimes = [1700000000.000125, 1700000000.000375];
  const original = Buffer.from('original-A\n'), changed = Buffer.from('modified-B\n');
  assert.equal(original.length, changed.length);
  const report = { requestedTimes, phase: 'setup', commands: [] };
  let f;
  try {
    f = await fixture(t);
    report.fixtureRoot = f.root;
    const filename = join(f.dir, 'tracked.txt'), indexFile = join(f.dir, '.git/index');
    const run = async args => {
      const result = await f.run(args);
      report.commands.push({ args, ...result });
      return result;
    };
    await run(['init', '-b', 'main']);
    await fs.writeFile(filename, original);
    await fs.utimes(filename, requestedTimes[0], requestedTimes[0]);
    report.original = await observedFile(filename);
    const physicalBefore = await f.ctx.fs.lstat(filename);
    assert.equal(physicalBefore.mtimeMs, report.original.mtimeMs, 'numeric mtimeMs must reach the filesystem consumer');
    const gitfs = createGitFs(f.ctx, { gitdir: join(f.dir, '.git') });
    const adapterBefore = await gitfs.promises.lstat(filename);
    report.adapterBefore = { mtimeMs: adapterBefore.mtimeMs, ctimeMs: adapterBefore.ctimeMs };
    await run(['add', '--', 'tracked.txt']);
    await run(['commit', '-m', 'precision fixture']);
    const indexBeforeClean = await fs.readFile(indexFile);
    report.indexBeforeClean = observedIndex(indexBeforeClean);
    report.clean = await run(['status', '--porcelain', '-z']);
    const indexAfterClean = await fs.readFile(indexFile);
    report.indexAfterClean = observedIndex(indexAfterClean);
    assert.equal(report.clean.stdout, '');
    assert.equal(report.clean.stderr, '');
    assert.deepEqual(indexAfterClean, indexBeforeClean, 'clean status must not rewrite the index');

    await fs.writeFile(filename, changed);
    await fs.utimes(filename, requestedTimes[1], requestedTimes[1]);
    report.changed = await observedFile(filename);
    for (const key of ['dev', 'ino', 'mode', 'size', 'mtimeDateMs']) {
      assert.equal(report.changed[key], report.original[key], `fixture must keep ${key}`);
    }
    assert.ok(report.changed.mtimeMs > report.original.mtimeMs, 'fixture requires distinct real fractional millisecond timestamps');
    assert.notEqual(report.changed.contentSha256, report.original.contentSha256);
    const physicalAfter = await f.ctx.fs.lstat(filename);
    assert.equal(physicalAfter.mtimeMs, report.changed.mtimeMs, 'the filesystem must preserve the changed numeric mtimeMs');
    const adapterAfter = await gitfs.promises.lstat(filename);
    report.adapterAfter = { mtimeMs: adapterAfter.mtimeMs, ctimeMs: adapterAfter.ctimeMs };
    const indexBeforeChanged = await fs.readFile(indexFile);
    report.indexBeforeChanged = observedIndex(indexBeforeChanged);
    assert.deepEqual(indexBeforeChanged, indexBeforeClean, 'editing the work file must leave the index unchanged');
    report.phase = 'changed-status';
    report.status = await run(['status', '--porcelain', '-z']);
    const indexAfterChanged = await fs.readFile(indexFile);
    report.indexAfterChanged = observedIndex(indexAfterChanged);
    report.ledgerEntries = (await f.records()).length;
    assert.deepEqual(indexAfterChanged, indexBeforeChanged, 'modified status must not rewrite the index');
    assert.equal(report.ledgerEntries, 0);
    assert.equal(report.status.stderr, '');
    report.phase = 'assert-status';
    assert.equal(report.status.stdout, ' M tracked.txt\0');
    report.phase = 'complete';
  } catch (error) {
    report.error = { name: error.name, code: error.code, message: error.message };
    throw error;
  } finally {
    t.diagnostic(JSON.stringify(report));
  }
});
