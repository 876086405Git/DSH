import test from 'node:test';
import assert from 'node:assert/strict';
import { createHash } from 'node:crypto';
import fs from 'node:fs/promises';
import { syncBuiltinESMExports } from 'node:module';
import { fork, execFile } from 'node:child_process';
import { once } from 'node:events';
import { promisify } from 'node:util';
import { mkdtemp, readFile, writeFile, stat, utimes, readdir, rm } from 'node:fs/promises';
import { tmpdir } from 'node:os';
import { join, resolve } from 'node:path';
import { pathToFileURL, fileURLToPath } from 'node:url';

const { withFileLock } = await import(pathToFileURL(join(resolve(process.env.DSH_PREFIX),
  'node_modules/@deepseek-ai/dsh-atomic-write/lib/index.js')));
const execute = promisify(execFile);
const worker = fileURLToPath(new URL('./fixtures/atomic-claim-worker.mjs', import.meta.url));
const linux = { skip: process.platform !== 'linux' ? 'real RLIMIT_FSIZE/SIGXFSZ requires Linux' : false };

async function fixture(t) {
  const directory = await mkdtemp(join(tmpdir(), 'atomic-claim-write-failure-'));
  t.after(() => rm(directory, { recursive: true, force: true }));
  return join(directory, 'data.json');
}

async function hold(t, filename, mode) {
  const child = fork(worker, [mode, filename], { stdio: ['ignore', 'ignore', 'pipe', 'ipc'] });
  let stderr = '';
  child.stderr.on('data', chunk => { stderr += chunk; });
  const exited = once(child, 'exit');
  t.after(async () => {
    if (child.exitCode === null && child.signalCode === null) child.kill('SIGKILL');
    await exited;
  });
  const gate = await Promise.race([
    once(child, 'message').then(([value]) => value),
    exited.then(() => { throw new Error(`holder exited before gate: ${stderr}`); }),
  ]);
  assert.equal(gate.type, mode === 'hold-main' ? 'main-held' : 'claim-held');
  return { child, exited, stderr: () => stderr };
}

async function contender(t, filename) {
  const child = fork(worker, ['contend', filename], { stdio: ['ignore', 'ignore', 'pipe', 'ipc'] });
  let stderr = '';
  child.stderr.on('data', chunk => { stderr += chunk; });
  const messages = [], waiting = new Map();
  child.on('message', message => {
    const receive = waiting.get(message.type);
    if (receive) {
      waiting.delete(message.type);
      receive(message);
    } else messages.push(message);
  });
  const exited = once(child, 'exit');
  const next = type => {
    const index = messages.findIndex(message => message.type === type);
    if (index !== -1) return Promise.resolve(messages.splice(index, 1)[0]);
    return Promise.race([
      new Promise(resolve => waiting.set(type, resolve)),
      exited.then(() => { throw new Error(`contender exited before ${type}: ${stderr}`); }),
    ]);
  };
  t.after(async () => {
    if (child.exitCode === null && child.signalCode === null) child.kill('SIGKILL');
    await exited;
  });
  await next('ready');
  return { child, next, exited };
}

async function killHolder(holder) {
  holder.child.kill('SIGKILL');
  const [code, signal] = await holder.exited;
  assert.equal(code, null);
  assert.equal(signal, 'SIGKILL');
  assert.equal(holder.stderr(), '');
  assert.throws(() => process.kill(holder.child.pid, 0), { code: 'ESRCH' });
}

async function deadLock(t, filename) {
  const holder = await hold(t, filename, 'hold-main');
  const record = await readFile(`${filename}.lock`, 'utf8');
  assert.equal(record.split('\n')[0], String(holder.child.pid));
  await killHolder(holder);
  const claim = `${filename}.lock.takeover-${createHash('sha256').update(record).digest('hex').slice(0, 16)}`;
  return { record, claim };
}

async function limitedWriter(filename) {
  const { stdout, stderr } = await execute('bash', ['-c', 'ulimit -S -f 0; exec "$@"', '_',
    process.execPath, worker, 'fail-claim', filename], { env: process.env });
  assert.equal(stderr, '');
  return JSON.parse(stdout);
}

test('EFBIG writing a newly acquired claim removes only that claim and retains the dead lock', linux, async t => {
  const filename = await fixture(t), { record, claim } = await deadLock(t, filename);
  const result = await limitedWriter(filename);
  assert.equal(result.error.code, 'EFBIG');
  assert.equal(result.operations, 0);
  assert.equal(await readFile(`${filename}.lock`, 'utf8'), record);
  const observed = await stat(claim).then(value => ({ size: value.size }), error => ({ code: error.code }));
  t.diagnostic(`kernel=${result.error.code} claim=${JSON.stringify(observed)}`);
  assert.deepEqual(observed, { code: 'ENOENT' });
});

test('a later unlimited writer can recover after actual claim write failure', linux, async t => {
  const filename = await fixture(t), { claim } = await deadLock(t, filename);
  assert.equal((await limitedWriter(filename)).error.code, 'EFBIG');
  let operations = 0;
  assert.equal(await withFileLock(filename, () => { operations++; return 42; }, { waitMs: 0 }), 42);
  assert.equal(operations, 1);
  await assert.rejects(stat(claim), { code: 'ENOENT' });
  await assert.rejects(stat(`${filename}.lock`), { code: 'ENOENT' });
});

test('a live claimant keeps its existing claim and the old lock while another contender is refused', async t => {
  const filename = await fixture(t), { record, claim } = await deadLock(t, filename);
  const holder = await hold(t, filename, 'hold-claim');
  const before = await readFile(claim, 'utf8');
  assert.equal(before.split('\n')[0], String(holder.child.pid));
  let operations = 0;
  await assert.rejects(withFileLock(filename, () => { operations++; }, { waitMs: 0 }), /timed out waiting for the writer lock/);
  assert.equal(operations, 0);
  assert.equal(await readFile(claim, 'utf8'), before);
  assert.equal(await readFile(`${filename}.lock`, 'utf8'), record);
});

test('a fresh previously killed claimant is preserved', async t => {
  const filename = await fixture(t), { record, claim } = await deadLock(t, filename);
  const holder = await hold(t, filename, 'hold-claim');
  const before = await readFile(claim, 'utf8');
  assert.equal(before.split('\n')[0], String(holder.child.pid));
  await killHolder(holder);
  let operations = 0;
  for (let attempt = 0; attempt < 2; attempt++) {
    await assert.rejects(withFileLock(filename, () => { operations++; }, { waitMs: 0 }), /timed out waiting for the writer lock/);
  }
  assert.equal(operations, 0);
  assert.equal(await readFile(claim, 'utf8'), before);
  assert.equal(await readFile(`${filename}.lock`, 'utf8'), record);
});

test('an expired claim left by a killed claimant is recovered', async t => {
  const filename = await fixture(t), { claim } = await deadLock(t, filename);
  const holder = await hold(t, filename, 'hold-claim');
  await killHolder(holder);
  const old = new Date(Date.now() - 31_000);
  await utimes(claim, old, old);
  let operations = 0;
  assert.equal(await withFileLock(filename, () => { operations++; return 42; }, { waitMs: 0 }), 42);
  assert.equal(operations, 1);
  await assert.rejects(stat(claim), { code: 'ENOENT' });
  await assert.rejects(stat(`${filename}.lock`), { code: 'ENOENT' });
});

test('successive expired claims left by killed claimants are recovered', async t => {
  const filename = await fixture(t);
  await deadLock(t, filename);
  for (let round = 0; round < 2; round++) {
    const holder = await hold(t, filename, 'hold-claim');
    await killHolder(holder);
    const old = new Date(Date.now() - 31_000);
    for (const name of await readdir(resolve(filename, '..'))) {
      if (!name.includes('.takeover-')) continue;
      const path = join(resolve(filename, '..'), name);
      if (Date.now() - (await stat(path)).mtimeMs < 30_000) await utimes(path, old, old);
    }
  }
  assert.equal(await withFileLock(filename, () => 42, { waitMs: 0 }), 42);
  assert.deepEqual(await readdir(resolve(filename, '..')), []);
});

test('two contenders recover one abandoned claim and serialize their operations', async t => {
  const filename = await fixture(t), { claim } = await deadLock(t, filename);
  const holder = await hold(t, filename, 'hold-claim');
  await killHolder(holder);
  const old = new Date(Date.now() - 31_000);
  await utimes(claim, old, old);
  const callers = await Promise.all([contender(t, filename), contender(t, filename)]);
  const acquired = callers.map((caller, index) => caller.next('acquired').then(() => index));
  for (const caller of callers) caller.child.send({ type: 'start' });
  const first = await Promise.race(acquired), second = 1 - first;
  await callers[second].next('contended');
  callers[first].child.send({ type: 'release' });
  assert.equal(await acquired[second], second);
  callers[second].child.send({ type: 'release' });
  for (const caller of callers) assert.deepEqual(await caller.exited, [0, null]);
  assert.equal(await readFile(filename, 'utf8'), '2');
  assert.deepEqual(await readdir(resolve(filename, '..')), ['data.json']);
});

test('takeover preserves a replacement lock even when its dead PID record is unchanged', async t => {
  const filename = await fixture(t), { record } = await deadLock(t, filename);
  const lock = `${filename}.lock`, original = await stat(lock);
  const open = fs.open;
  let replaced = false;
  fs.open = async (...args) => {
    const handle = await open(...args);
    if (!replaced && String(args[0]).includes('.takeover-') && args[1] === 'wx') {
      replaced = true;
      await fs.rename(lock, `${lock}.old`);
      await writeFile(lock, record);
    }
    return handle;
  };
  syncBuiltinESMExports();
  try {
    await assert.rejects(withFileLock(filename, () => assert.fail('must not acquire'), { waitMs: 0 }), /timed out waiting for the writer lock/);
    assert.equal(replaced, true);
    assert.equal(await readFile(lock, 'utf8'), record);
    assert.notEqual((await stat(lock)).ino, original.ino);
  } finally {
    fs.open = open;
    syncBuiltinESMExports();
  }
});

test('cleanup preserves a successor that replaced an abandoned claim', async t => {
  const filename = await fixture(t), { claim } = await deadLock(t, filename);
  const holder = await hold(t, filename, 'hold-claim');
  await killHolder(holder);
  const old = new Date(Date.now() - 31_000);
  await utimes(claim, old, old);
  const open = fs.open;
  let replaced = false;
  fs.open = async (...args) => {
    const handle = await open(...args);
    if (!replaced && String(args[0]) === `${filename}.lock` && args[1] === 'wx') {
      replaced = true;
      await fs.rename(claim, `${claim}.old`);
      await writeFile(claim, `${process.pid}\n`);
    }
    return handle;
  };
  syncBuiltinESMExports();
  try {
    assert.equal(await withFileLock(filename, () => 42, { waitMs: 0 }), 42);
    assert.equal(replaced, true);
    assert.equal(await readFile(claim, 'utf8'), `${process.pid}\n`);
  } finally {
    fs.open = open;
    syncBuiltinESMExports();
  }
});

test('an expired claim with a live claimant remains protected', async t => {
  const filename = await fixture(t), { record, claim } = await deadLock(t, filename);
  const holder = await hold(t, filename, 'hold-claim');
  const old = new Date(Date.now() - 31_000);
  await utimes(claim, old, old);
  await assert.rejects(withFileLock(filename, () => assert.fail('must not acquire'), { waitMs: 0 }), /timed out waiting for the writer lock/);
  assert.equal((await readFile(claim, 'utf8')).split('\n')[0], String(holder.child.pid));
  assert.equal(await readFile(`${filename}.lock`, 'utf8'), record);
});

test('an expired claim whose PID probe returns EPERM is preserved', async t => {
  const filename = await fixture(t), { record, claim } = await deadLock(t, filename);
  const pid = 2147483647;
  await writeFile(claim, `${pid}\n`);
  const old = new Date(Date.now() - 31_000);
  await utimes(claim, old, old);
  const kill = process.kill;
  t.mock.method(process, 'kill', (target, signal) => {
    if (target === pid) throw Object.assign(new Error('permission denied'), { code: 'EPERM' });
    return kill.call(process, target, signal);
  });
  await assert.rejects(withFileLock(filename, () => assert.fail('must not acquire'), { waitMs: 0 }), /timed out waiting for the writer lock/);
  assert.equal(await readFile(claim, 'utf8'), `${pid}\n`);
  assert.equal(await readFile(`${filename}.lock`, 'utf8'), record);
});

test('an existing empty legacy claim is not deleted by an unsuccessful exclusive open', async t => {
  const filename = await fixture(t), { record, claim } = await deadLock(t, filename);
  await writeFile(claim, '', { flag: 'wx' });
  await assert.rejects(withFileLock(filename, () => assert.fail('must not acquire'), { waitMs: 0 }), /timed out waiting for the writer lock/);
  assert.equal(await readFile(claim, 'utf8'), '');
  assert.equal(await readFile(`${filename}.lock`, 'utf8'), record);
});

test('normal dead-holder takeover preserves result, mode, release, and the operation error identity', async t => {
  const filename = await fixture(t), { claim } = await deadLock(t, filename);
  const error = new Error('operation rejected');
  await assert.rejects(withFileLock(filename, async () => {
    assert.equal((await readFile(`${filename}.lock`, 'utf8')).split('\n')[0], String(process.pid));
    assert.equal((await stat(`${filename}.lock`)).mode & 0o777, 0o600);
    throw error;
  }, { waitMs: 0 }), value => value === error);
  await assert.rejects(stat(claim), { code: 'ENOENT' });
  await assert.rejects(stat(`${filename}.lock`), { code: 'ENOENT' });
  assert.equal(await withFileLock(filename, () => 7, { waitMs: 0 }), 7);
});

test('a live main lock never enters claim acquisition', async t => {
  const filename = await fixture(t);
  const holder = await hold(t, filename, 'hold-main');
  const before = await readFile(`${filename}.lock`, 'utf8');
  assert.equal(before.split('\n')[0], String(holder.child.pid));
  await assert.rejects(withFileLock(filename, () => assert.fail('must not acquire'), { waitMs: 0 }), /timed out waiting for the writer lock/);
  assert.equal(await readFile(`${filename}.lock`, 'utf8'), before);
});
