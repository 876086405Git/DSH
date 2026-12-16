// A cancelled install also ends what its package manager leaves running in
// its process group. Real Linux process groups; the manager is a fake.
import assert from 'node:assert/strict';
import { mkdtempSync, readFileSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { test } from 'node:test';
import { setTimeout as delay } from 'node:timers/promises';
import { runManager } from '../agent-host/lib/agents/package-install.js';

const linux = { skip: process.platform !== 'linux' };
const MANAGER = String.raw`
const { spawn } = require('node:child_process');
if (process.argv[2] === 'leave') {
  // Same group, ignores SIGTERM, and does not hold the manager's output open.
  const child = spawn(process.execPath, ['-e', "process.on('SIGTERM', () => {}); process.send('ready'); setInterval(() => {}, 1000)"], { stdio: ['ignore', 'ignore', 'ignore', 'ipc'] });
  child.once('message', () => console.log(child.pid));
} else console.log(0);
setInterval(() => {}, 1000);
`;

const running = pid => {
  try {
    const stat = readFileSync(`/proc/${pid}/stat`, 'utf8');
    return stat[stat.lastIndexOf(')') + 2] !== 'Z';
  } catch (error) {
    if (error.code === 'ENOENT' || error.code === 'ESRCH') return false;
    throw error;
  }
};

async function cancel(t, mode) {
  const root = mkdtempSync(join(tmpdir(), 'agent-install-group-')), manager = join(root, 'manager.cjs');
  writeFileSync(manager, MANAGER);
  const kill = process.kill, signals = [];
  t.mock.method(process, 'kill', (pid, signal) => {
    if (signal) signals.push(signal);
    return kill.call(process, pid, signal);
  });
  let left;
  t.after(() => {
    if (left && running(left)) kill.call(process, left, 'SIGKILL');
    rmSync(root, { recursive: true, force: true });
  });
  const controller = new AbortController();
  const result = await runManager({ file: process.execPath, args: [manager] }, [mode], {
    signal: controller.signal, onLine: line => { left = Number(line); controller.abort(); },
  });
  assert.equal(result.code, null);
  return { left, signals };
}

test('cancelling an install kills what its manager leaves in the group', linux, async t => {
  const { left, signals } = await cancel(t, 'leave');
  assert.deepEqual(signals, ['SIGTERM', 'SIGKILL']);
  for (let i = 0; i < 100 && running(left); i++) await delay(20);
  assert.equal(running(left), false);
});

test('a cancelled install whose group is already gone settles without a kill', linux, async t => {
  assert.deepEqual((await cancel(t, 'alone')).signals, ['SIGTERM']);
});
