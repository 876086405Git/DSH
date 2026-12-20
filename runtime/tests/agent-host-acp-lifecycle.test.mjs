// ACP process-tree teardown on Windows, unanswered session/cancel timeout
// recovery, and byte-identity of the vendored agent-backends bundle across
// agent-host and bridge.
//   node --test runtime/tests/agent-host-acp-lifecycle.test.mjs
import assert from 'node:assert/strict';
import { existsSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from 'node:fs';
import fs from 'node:fs/promises';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { test } from 'node:test';
import { setTimeout as delay } from 'node:timers/promises';
import { AgentHub } from '../agent-host/lib/agents/hub.js';

function directory() {
  const root = mkdtempSync(join(tmpdir(), 'dsh-acp-lifecycle-'));
  return {
    root,
    remove: () => fs.rm(root, { recursive: true, force: true, maxRetries: 10, retryDelay: 100 }),
  };
}

function alive(pid) {
  try {
    process.kill(pid, 0);
    return true;
  } catch (error) {
    if (error.code !== 'ESRCH') throw error;
    return false;
  }
}

async function until(check, timeout = 3000) {
  const deadline = Date.now() + timeout;
  while (!check()) {
    assert.ok(Date.now() < deadline, `Timed out: ${check}`);
    await delay(10);
  }
}

async function startHeldAcp(t, wrapper = false) {
  const { root, remove } = directory();
  const hub = new AgentHub({ dataRoot: root });
  const agent = join(root, 'agent.cjs');
  const script = join(root, 'agent.cmd');
  const pidFile = join(root, 'pids');
  t.after(async () => {
    await hub.dispose();
    // Release fixture processes even when the tree-reaping assertion fails.
    rmSync(agent, { force: true });
    await remove();
  });
  writeFileSync(agent, String.raw`
    const pids = [process.pid];
    const hold = 'setInterval(() => { if (!require("node:fs").existsSync("agent.cjs")) process.exit(); }, 50)';
    if (process.argv[2] === 'tree') {
      const worker = require('node:child_process').spawn(process.execPath, ['-e', hold], { stdio: 'ignore', windowsHide: true });
      pids.push(worker.pid);
    }
    require('node:fs').writeFileSync('pids', JSON.stringify(pids));
    setInterval(() => { if (!require('node:fs').existsSync('agent.cjs')) process.exit(); }, 50);
    require('node:readline').createInterface({ input: process.stdin }).on('line', line => {
      const { id, method } = JSON.parse(line);
      if (method === 'session/cancel') require('node:fs').writeFileSync('cancelled', 'yes');
      const result = method === 'initialize' ? { protocolVersion: 1, agentCapabilities: {} } : method === 'session/new' ? { sessionId: 'held' } : null;
      if (result) process.stdout.write(JSON.stringify({ jsonrpc: '2.0', id, result }) + '\n');
    });
  `);
  if (wrapper) writeFileSync(script, `@echo off\r\n"${process.execPath}" "${agent}" tree\r\n`);
  const { id } = await hub.addCustomAgent({
    label: 'Held',
    command: wrapper ? script : process.execPath,
    args: wrapper ? [] : [agent],
  });
  const open = () => hub.start({ backendId: id, target: { kind: 'create', cwd: root } });
  const key = await open();
  const pids = JSON.parse(readFileSync(pidFile, 'utf8'));
  return { hub, root, key, pids, open };
}

test('vendored agent-backends bundle matches byte for byte between agent-host and bridge', () => {
  const host = new URL('../agent-host/lib/vendor/agent-backends/', import.meta.url);
  const bridge = new URL('../bridge/dsh-go-bridge/lib/vendor/agent-backends/', import.meta.url);
  for (const file of ['agent-backends.mjs', 'manifest.json']) {
    assert.ok(readFileSync(new URL(file, host)).equals(readFileSync(new URL(file, bridge))), file);
  }
});

test('Windows cmd wrapper, real ACP agent, and worker child terminate together on close', { skip: process.platform !== 'win32' }, async t => {
  const { hub, key, pids } = await startHeldAcp(t, true);
  assert.equal(pids.length, 2);
  assert.ok(pids.every(alive));
  await hub.close(key);
  await until(() => !pids.some(alive));
});

test('ignored ACP session/cancel times out, ends the turn, terminates the stuck agent, and allows reopening', { timeout: 25000 }, async t => {
  const { hub, root, key, pids, open } = await startHeldAcp(t);
  const events = [];
  assert.equal((await hub.submit(key, { text: 'hold', clientMessageId: 'a' })).accepted, true);
  const { instanceId, activeTurn } = hub.attach(key, message => events.push(...message.events ?? []));
  assert.equal((await hub.cancel(key, 'user', { instanceId, turnToken: activeTurn.turnToken })).outcome, 'confirmed');
  await until(() => existsSync(join(root, 'cancelled')));
  assert.ok(alive(pids[0]));
  await until(() => !hub.liveSessions().length, 20000);
  await until(() => !alive(pids[0]), 3000);
  assert.equal(alive(pids[0]), false);
  assert.equal(events.filter(event => event.type === 'turn.end').length, 1);
  assert.equal(await open(), key);
  assert.equal((await hub.submit(key, { text: 'new', clientMessageId: 'b' })).accepted, true);
});
