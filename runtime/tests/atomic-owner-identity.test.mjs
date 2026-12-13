import test from 'node:test';
import assert from 'node:assert/strict';
import { createHash } from 'node:crypto';
import fs from 'node:fs/promises';
import { syncBuiltinESMExports } from 'node:module';
import { tmpdir } from 'node:os';
import { join, resolve } from 'node:path';
import { pathToFileURL } from 'node:url';

const { withFileLock } = await import(pathToFileURL(join(resolve(process.env.DSH_PREFIX),
  'node_modules/@deepseek-ai/dsh-atomic-write/lib/index.js')));
const linux = { skip: process.platform !== 'linux' ? 'process birth identity requires Linux procfs' : false };

async function fixture(t) {
  const directory = await fs.mkdtemp(join(tmpdir(), 'atomic-owner-identity-'));
  t.after(() => fs.rm(directory, { recursive: true, force: true }));
  return join(directory, 'data.json');
}

async function identity() {
  const boot = (await fs.readFile('/proc/sys/kernel/random/boot_id', 'utf8')).trim();
  const stat = await fs.readFile('/proc/self/stat', 'utf8');
  // The command name may contain spaces or ')'; starttime is field 22.
  const start = stat.slice(stat.lastIndexOf(')') + 2).split(' ')[19];
  assert.match(boot, /^[a-f0-9-]{36}$/);
  assert.match(start, /^\d+$/);
  return { boot, start };
}

const record = ({ boot, start }) => `${process.pid}\n${boot}:${start}\n`;

async function age(path) {
  const old = new Date(Date.now() - 61_000);
  await fs.utimes(path, old, old);
}

async function waits(filename) {
  const lock = `${filename}.lock`, before = await fs.readFile(lock, 'utf8');
  let operations = 0;
  await assert.rejects(withFileLock(filename, () => { operations++; }, { waitMs: 0 }),
    error => error.code === 'FILE_LOCK_TIMEOUT');
  assert.equal(operations, 0);
  assert.equal(await fs.readFile(lock, 'utf8'), before);
}

test('a live PID with a different recorded process birth is recovered', linux, async t => {
  const filename = await fixture(t), current = await identity();
  // This is a synthetic predecessor identity, not forced kernel PID recycling.
  const previous = { ...current, start: String(BigInt(current.start) - 1n) };
  await fs.writeFile(`${filename}.lock`, record(previous));
  process.kill(process.pid, 0);
  let operations = 0;
  assert.equal(await withFileLock(filename, () => { operations++; return 'recovered'; }, { waitMs: 0 }), 'recovered');
  assert.equal(operations, 1);
  process.kill(process.pid, 0);
  await assert.rejects(fs.stat(`${filename}.lock`), { code: 'ENOENT' });
});

test('a recorded prior boot recovers without an accessible PID identity or signal probe', linux, async t => {
  const filename = await fixture(t), current = await identity();
  const boot = current.boot === '00000000-0000-0000-0000-000000000000'
    ? '11111111-1111-1111-1111-111111111111' : '00000000-0000-0000-0000-000000000000';
  await fs.writeFile(`${filename}.lock`, record({ ...current, boot }));
  const readFile = fs.readFile, kill = process.kill;
  let statReads = 0, probes = 0;
  fs.readFile = async (...args) => {
    if (String(args[0]) === `/proc/${process.pid}/stat`) {
      statReads++;
      throw Object.assign(new Error('synthetic procfs denial'), { code: 'EACCES' });
    }
    return readFile(...args);
  };
  t.mock.method(process, 'kill', (target, signal) => {
    if (target === process.pid) {
      probes++;
      throw Object.assign(new Error('synthetic signal denial'), { code: 'EPERM' });
    }
    return kill.call(process, target, signal);
  });
  syncBuiltinESMExports();
  try { assert.equal(await withFileLock(filename, () => 42, { waitMs: 0 }), 42); }
  finally { fs.readFile = readFile; syncBuiltinESMExports(); }
  assert.ok(statReads > 0, 'procfs birth reads were denied');
  assert.equal(probes, 0, 'a changed boot proves retirement without probing the current PID');
  await assert.rejects(fs.stat(`${filename}.lock`), { code: 'ENOENT' });
});

test('a fresh legacy PID record still waits for its live holder', async t => {
  const filename = await fixture(t);
  await fs.writeFile(`${filename}.lock`, `${process.pid}\n`);
  await waits(filename);
});

test('an expired legacy PID record can recover despite an existing PID', async t => {
  const filename = await fixture(t), lock = `${filename}.lock`;
  await fs.writeFile(lock, `${process.pid}\n`);
  await age(lock);
  assert.equal(await withFileLock(filename, () => 42, { waitMs: 0 }), 42);
  await assert.rejects(fs.stat(lock), { code: 'ENOENT' });
});

test('a real matching owner remains protected beyond the legacy recovery age', linux, async t => {
  const filename = await fixture(t), expected = record(await identity());
  await withFileLock(filename, async () => {
    assert.equal(await fs.readFile(`${filename}.lock`, 'utf8'), expected);
    await age(`${filename}.lock`);
    await waits(filename);
  });
});

test('an unreadable process identity does not make an identified live owner stale', linux, async t => {
  const filename = await fixture(t), lock = `${filename}.lock`;
  await fs.writeFile(lock, record(await identity()));
  await age(lock);
  const readFile = fs.readFile;
  fs.readFile = async (...args) => {
    if (String(args[0]) === `/proc/${process.pid}/stat`)
      throw Object.assign(new Error('synthetic procfs denial'), { code: 'EACCES' });
    return readFile(...args);
  };
  syncBuiltinESMExports();
  try { await waits(filename); }
  finally { fs.readFile = readFile; syncBuiltinESMExports(); }
});

test('an expired legacy PID recovers without requiring a permission probe', async t => {
  const filename = await fixture(t), lock = `${filename}.lock`, pid = 2147483647;
  await fs.writeFile(lock, `${pid}\n`);
  await age(lock);
  const kill = process.kill;
  let probes = 0;
  t.mock.method(process, 'kill', (target, signal) => {
    if (target === pid) {
      probes++;
      throw Object.assign(new Error('synthetic signal denial'), { code: 'EPERM' });
    }
    return kill.call(process, target, signal);
  });
  assert.equal(await withFileLock(filename, () => 42, { waitMs: 0 }), 42);
  assert.equal(probes, 0, 'legacy recovery uses age, not a claim that EPERM means dead');
  await assert.rejects(fs.stat(lock), { code: 'ENOENT' });
});

test('an identified owner with unreadable birth and an EPERM probe remains protected', linux, async t => {
  const filename = await fixture(t), lock = `${filename}.lock`, current = await identity();
  await fs.writeFile(lock, record(current));
  await age(lock);
  const kill = process.kill, readFile = fs.readFile;
  let probes = 0;
  fs.readFile = async (...args) => {
    if (String(args[0]) === `/proc/${process.pid}/stat`)
      throw Object.assign(new Error('synthetic procfs denial'), { code: 'EACCES' });
    return readFile(...args);
  };
  t.mock.method(process, 'kill', (target, signal) => {
    if (target === process.pid) {
      probes++;
      throw Object.assign(new Error('synthetic signal denial'), { code: 'EPERM' });
    }
    return kill.call(process, target, signal);
  });
  syncBuiltinESMExports();
  try { await waits(filename); }
  finally { fs.readFile = readFile; syncBuiltinESMExports(); }
  assert.ok(probes > 0, 'the unresolved identity reaches the EPERM boundary');
});

test('a new owner without procfs identity has no legacy age lease', async t => {
  const filename = await fixture(t), lock = `${filename}.lock`;
  await fs.writeFile(lock, `${process.pid}\n-\n`);
  await age(lock);
  await waits(filename);
});

for (const denied of [false, true]) test(`an expired legacy claim recovers ${denied ? 'without requiring a permission probe' : 'with a live PID'}`, async t => {
  const filename = await fixture(t), lock = `${filename}.lock`, deadPid = 2147483647;
  assert.throws(() => process.kill(deadPid, 0), { code: 'ESRCH' });
  const dead = `${deadPid}\n`;
  await fs.writeFile(lock, dead);
  const claim = `${lock}.takeover-${createHash('sha256').update(dead).digest('hex').slice(0, 16)}`;
  await fs.writeFile(claim, `${process.pid}\n`);
  await age(claim);
  let probes = 0;
  if (denied) {
    const kill = process.kill;
    t.mock.method(process, 'kill', (target, signal) => {
      if (target === process.pid) {
        probes++;
        throw Object.assign(new Error('synthetic signal denial'), { code: 'EPERM' });
      }
      return kill.call(process, target, signal);
    });
  }
  assert.equal(await withFileLock(filename, () => 42, { waitMs: 0 }), 42);
  assert.equal(probes, 0);
  assert.deepEqual(await fs.readdir(resolve(filename, '..')), []);
});
