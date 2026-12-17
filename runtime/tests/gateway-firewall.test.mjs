// Windows firewall status detection (lib/gateway/firewall.js) and on-demand refresh via
// `/dsh-go/v1/gateway` (`action: "firewall"`). Never binds non-loopback sockets and never mutates
// host firewall rules.
import assert from 'node:assert/strict';
import { mkdtempSync, rmSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { test } from 'node:test';
import {
  FIREWALL_QUERY_SCRIPT,
  firewallState,
  normalizeFirewallProgram,
  parseFirewallState,
} from '../agent-host/lib/gateway/firewall.js';
import { startAgentHost } from '../agent-host/lib/server.js';

function cleanup(t) {
  const undo = [];
  t.after(async () => { for (const run of undo.reverse()) await run(); });
  return run => undo.push(run);
}

test('firewall: normalizeFirewallProgram converts slashes and preserves spaces, brackets and Unicode', () => {
  assert.equal(normalizeFirewallProgram('C:/Program Files/DSH Go/data/node/node.exe'), 'C:\\Program Files\\DSH Go\\data\\node\\node.exe');
  assert.equal(normalizeFirewallProgram('  D:/Apps/[2026]/中文目录/node.exe  '), 'D:\\Apps\\[2026]\\中文目录\\node.exe');
  assert.equal(normalizeFirewallProgram(''), null);
  assert.equal(normalizeFirewallProgram('   '), null);
  assert.equal(normalizeFirewallProgram(null), null);
});

test('firewall: parseFirewallState accepts only allowed, blocked or missing without error', () => {
  assert.equal(parseFirewallState('allowed\r\n'), 'allowed');
  assert.equal(parseFirewallState('  blocked  \n'), 'blocked');
  assert.equal(parseFirewallState('missing'), 'missing');
  assert.equal(parseFirewallState('allowed', new Error('killed')), null);
  assert.equal(parseFirewallState(''), null);
  assert.equal(parseFirewallState('unknown-value'), null);
  assert.equal(parseFirewallState('allowed\nblocked'), null);
});

test('firewall: firewallState skips non-Windows and passes normalized program only via env', async () => {
  let called = 0;
  const nonWin = await firewallState('C:/node.exe', { platform: 'linux', run: () => { called++; } });
  assert.equal(nonWin, null);
  assert.equal(called, 0);

  const empty = await firewallState('   ', { platform: 'win32', run: () => { called++; } });
  assert.equal(empty, null);
  assert.equal(called, 0);

  const tricky = "C:/Users/张三/DSH Go [1]/'; Remove-NetFirewallRule; '/node.exe";
  let seen;
  const state = await firewallState(tricky, {
    platform: 'win32',
    timeoutMs: 4321,
    run(file, args, options, cb) {
      seen = { file, args, options };
      cb(null, 'blocked\r\n');
    },
  });
  assert.equal(state, 'blocked');
  assert.equal(seen.file, 'powershell.exe');
  assert.deepEqual(seen.args.slice(0, 3), ['-NoProfile', '-NonInteractive', '-Command']);
  assert.equal(seen.args[3], FIREWALL_QUERY_SCRIPT);
  assert.ok(seen.args[3].includes('[WildcardPattern]::Escape($env:DSH_GO_PROGRAM)'));
  assert.ok(!seen.args[3].includes('Remove-NetFirewallRule'), 'program path must never be interpolated into script');
  assert.equal(seen.options.env.DSH_GO_PROGRAM, tricky.replaceAll('/', '\\'));
  assert.equal(seen.options.timeout, 4321);
  assert.equal(seen.options.windowsHide, true);

  const failed = await firewallState('C:\\data\\node\\node.exe', {
    platform: 'win32',
    run(_file, _args, _options, cb) { cb(new Error('timeout'), 'allowed'); },
  });
  assert.equal(failed, null);
});

test('gateway: action firewall refreshes state and notifies SSE watchers without probing loopback', async t => {
  const undo = cleanup(t);

  // 1. Loopback gateway never probes Windows firewall even on explicit refresh.
  const loopRoot = mkdtempSync(join(tmpdir(), 'gw-fw-loop-'));
  let loopChecks = 0;
  const loopHost = await startAgentHost({
    host: '127.0.0.1',
    dataRoot: loopRoot,
    gateway: {
      name: 'loop',
      listen: { host: '127.0.0.1', port: 0, discoveryPort: null },
      firewall: () => { loopChecks++; return 'missing'; },
    },
    dsh: { home: loopRoot, env: { PATH: '' } },
  });
  undo(async () => { await loopHost.close(); rmSync(loopRoot, { recursive: true, force: true }); });
  const loopUrl = new URL(loopHost.url), loopToken = loopUrl.searchParams.get('token');
  const loopRes = await fetch(`${loopUrl.origin}/dsh-go/v1/gateway`, {
    method: 'POST',
    headers: { authorization: `Bearer ${loopToken}` },
    body: JSON.stringify({ action: 'firewall' }),
  });
  assert.equal(loopRes.status, 200);
  assert.equal((await loopRes.json()).firewall, null);
  assert.equal(loopChecks, 0);

  // 2. Non-loopback gateway (idle, no socket bound) transitions missing -> blocked -> allowed and pushes SSE.
  const lanRoot = mkdtempSync(join(tmpdir(), 'gw-fw-lan-'));
  const answers = ['missing', 'blocked', 'allowed'];
  let idx = 0;
  const lanHost = await startAgentHost({
    host: '127.0.0.1',
    dataRoot: lanRoot,
    gateway: {
      name: 'lan',
      listen: { host: '0.0.0.0', port: 0, discoveryPort: null },
      firewall: () => answers[Math.min(idx++, answers.length - 1)],
    },
    dsh: { home: lanRoot, env: { PATH: '' } },
  });
  undo(async () => { await lanHost.close(); rmSync(lanRoot, { recursive: true, force: true }); });
  const lanUrl = new URL(lanHost.url), lanToken = lanUrl.searchParams.get('token');
  const post = body => fetch(`${lanUrl.origin}/dsh-go/v1/gateway`, {
    method: 'POST',
    headers: { authorization: `Bearer ${lanToken}` },
    body: JSON.stringify(body),
  }).then(async r => ({ status: r.status, body: await r.json() }));

  // Watch SSE stream while refreshing firewall state.
  const watch = await fetch(`${lanUrl.origin}/dsh-go/v1/gateway?watch=1`, {
    headers: { authorization: `Bearer ${lanToken}` },
  });
  const reader = watch.body.getReader(), decoder = new TextDecoder(), seen = [];
  let pending = '';
  const pump = (async () => {
    for (;;) {
      const { done, value } = await reader.read().catch(() => ({ done: true }));
      if (done) return;
      pending += decoder.decode(value);
      for (let end; (end = pending.indexOf('\n\n')) >= 0;) {
        const block = pending.slice(0, end);
        pending = pending.slice(end + 2);
        if (block.startsWith('data: ')) seen.push(JSON.parse(block.slice(6)));
      }
    }
  })();
  undo(async () => { await reader.cancel().catch(() => {}); await pump; });

  const first = await post({ action: 'firewall' });
  assert.equal(first.status, 200);
  assert.equal(first.body.listening, false);
  assert.equal(first.body.firewall, 'missing');

  const second = await post({ action: 'firewall' });
  assert.equal(second.body.firewall, 'blocked');

  const third = await post({ action: 'firewall' });
  assert.equal(third.body.firewall, 'allowed');

  // Wait briefly for SSE flush and verify every transition arrived.
  for (let i = 0; i < 50 && seen.at(-1)?.firewall !== 'allowed'; i++) {
    await new Promise(r => setTimeout(r, 20));
  }
  assert.equal(seen.at(-1)?.firewall, 'allowed');
});

test('gateway: closing immediately after a state change does not write to ended SSE watchers', async t => {
  const undo = cleanup(t);
  const root = mkdtempSync(join(tmpdir(), 'gw-sse-close-'));
  const host = await startAgentHost({
    host: '127.0.0.1',
    dataRoot: root,
    gateway: { name: 'close-race', listen: { host: '127.0.0.1', port: 0, discoveryPort: null } },
    dsh: { home: root, env: { PATH: '' } },
  });
  undo(() => rmSync(root, { recursive: true, force: true }));
  const url = new URL(host.url), token = url.searchParams.get('token');
  const watch = await fetch(`${url.origin}/dsh-go/v1/gateway?watch=1`, {
    headers: { authorization: `Bearer ${token}` },
  });
  const reader = watch.body.getReader();
  await reader.read(); // initial snapshot
  // Trigger a microtask-batched change, then immediately close the host.
  host.gateway.rename('closing-now');
  await host.close();
  await reader.cancel().catch(() => {});
});
