// Real temporary files and the host logger; no agent, package download or credentials.
import assert from 'node:assert/strict';
import { mkdtemp, readFile, readdir, rm, stat, writeFile } from 'node:fs/promises';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { test } from 'node:test';
import { createDiagnosticLog } from '../agent-host/lib/diagnostic-log.js';

const LIMIT = 2 * 1024 * 1024;

async function directory(t) {
  const root = await mkdtemp(join(tmpdir(), 'agent-host-log-'));
  t.after(() => rm(root, { recursive: true, force: true }));
  return root;
}

const silent = { debug() {}, warn() {} };

test('close flushes diagnostics to a private UTF-8 log and preserves stderr', async t => {
  const root = await directory(t);
  const stderr = [];
  const log = createDiagnosticLog(root, { debug: line => stderr.push(line), warn: line => stderr.push(line) });
  log.debug('安装失败');
  log.warn('last diagnostic');
  await log.close();
  await log.close();
  const text = await readFile(join(root, 'logs', 'agent-host.log'), 'utf8');
  assert.match(text, /^\S+ debug: 安装失败\n\S+ warn: last diagnostic\n$/);
  assert.deepEqual(stderr, ['安装失败', 'last diagnostic']);
  if (process.platform !== 'win32') {
    assert.equal((await stat(join(root, 'logs'))).mode & 0o777, 0o700);
    assert.equal((await stat(join(root, 'logs', 'agent-host.log'))).mode & 0o777, 0o600);
  }
});

test('rotation across sequential lifetimes keeps only the current file and one complete backup', async t => {
  const root = await directory(t);
  const body = '界'.repeat(400_000);
  for (const label of ['first', 'second', 'third']) {
    const log = createDiagnosticLog(root, silent);
    log.debug(`${label}:${body}`);
    await log.close();
  }
  const names = (await readdir(join(root, 'logs'))).sort();
  assert.deepEqual(names, ['agent-host.log', 'agent-host.log.1']);
  const current = await readFile(join(root, 'logs', names[0]));
  const previous = await readFile(join(root, 'logs', names[1]));
  assert.match(new TextDecoder('utf-8', { fatal: true }).decode(current), /third:/);
  assert.match(new TextDecoder('utf-8', { fatal: true }).decode(previous), /second:/);
  assert.ok(current.toString().endsWith(body + '\n'));
  assert.ok(previous.toString().endsWith(body + '\n'));
  assert.ok(current.length <= LIMIT && previous.length <= LIMIT);
  if (process.platform !== 'win32') {
    for (const name of names) assert.equal((await stat(join(root, 'logs', name))).mode & 0o777, 0o600);
  }
});

test('a synchronous burst has a bounded queue and counts whole oversized UTF-8 records as dropped', async t => {
  const root = await directory(t);
  const log = createDiagnosticLog(root, silent);
  const body = 'é'.repeat(256 * 1024);
  for (let index = 0; index < 8; index += 1) log.debug(`burst-${index}:${body}`);
  log.warn('oversized-record:' + '界'.repeat(800_000));
  await log.close();
  const files = await readdir(join(root, 'logs'));
  const parts = await Promise.all(files.map(name => readFile(join(root, 'logs', name))));
  assert.ok(parts.every(part => part.length <= LIMIT));
  const text = parts.map(part => new TextDecoder('utf-8', { fatal: true }).decode(part)).join('');
  const retained = [...text.matchAll(/burst-\d+:/g)].length;
  const dropped = [...text.matchAll(/dropped (\d+) diagnostic records/g)].reduce((sum, match) => sum + Number(match[1]), 0);
  assert.ok(retained > 0 && retained < 8);
  assert.equal(dropped, 9 - retained);
  assert.equal(text.includes('oversized-record:'), false);
});

test('file failure preserves stderr, reports only one error code and never rejects close', async t => {
  const root = await directory(t);
  await writeFile(join(root, 'logs'), 'a file prevents creating the log directory');
  const stderr = [];
  const log = createDiagnosticLog(root, { debug: line => stderr.push(line), warn: line => stderr.push(line) });
  log.debug('first diagnostic');
  log.warn('second diagnostic');
  await log.close();
  log.debug('after file failure');
  await log.close();
  const failures = stderr.filter(line => line.includes('diagnostic log disabled'));
  assert.equal(failures.length, 1);
  assert.match(failures[0], /^agent-host: diagnostic log disabled \([A-Z0-9_]+\)$/);
  assert.equal(stderr.join('\n').includes(root), false);
  assert.ok(stderr.includes('first diagnostic'));
  assert.ok(stderr.includes('second diagnostic'));
  assert.ok(stderr.includes('after file failure'));
  assert.equal(await readFile(join(root, 'logs'), 'utf8'), 'a file prevents creating the log directory');
});
