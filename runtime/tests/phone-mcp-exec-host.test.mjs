// Actual default switch-style host selection, tool pipeline, and managed MCP stdio client.
// The non-local handle uses the shipped daemon over local stdio; no SSH or phone is required.
// DSH_PREFIX=<prepared prefix> node --test runtime/tests/phone-mcp-exec-host.test.mjs
import test from 'node:test';
import assert from 'node:assert/strict';
import { copyFile, mkdtemp, readFile, rm } from 'node:fs/promises';
import { createRequire } from 'node:module';
import { tmpdir } from 'node:os';
import { join, resolve } from 'node:path';
import { fileURLToPath, pathToFileURL } from 'node:url';

if (!process.env.DSH_PREFIX) throw new Error('Set DSH_PREFIX to the prepared patched runtime');
const expectedVersion = '0.3.0-rc.2';
const require = createRequire(join(resolve(process.env.DSH_PREFIX), 'package.json'));
const load = name => import(pathToFileURL(require.resolve('@deepseek-ai/' + name)));
const version = JSON.parse(await readFile(require.resolve('@deepseek-ai/dsh-mcp-client/package.json'), 'utf8')).version;
assert.equal(version, expectedVersion);
const { Context } = await load('cordis');
const { ToolStep } = await import(pathToFileURL(require.resolve('@deepseek-ai/dsh-tools/pipeline')));

async function fixture(t, managed) {
  const directory = await mkdtemp(join(tmpdir(), 'phone-exec-host-'));
  const ctx = new Context(), stopped = [], policy = [], guards = [];
  let daemonWrites = 0;
  t.after(async () => {
    try { await ctx.fiber.dispose(); await Promise.all(stopped); }
    finally { await rm(directory, { recursive: true, force: true }); }
  });
  const daemon = join(directory, 'daemon.mjs');
  await copyFile(process.env.DSH_EXEC_HOST_DAEMON ?? require.resolve('@deepseek-ai/dsh-exec-host/daemon.js'), daemon);
  for (const name of ['dsh-session-data-persisted', 'dsh-session-store', 'dsh-session-projection',
    'dsh-agent', 'dsh-llm', 'dsh-tools', 'dsh-system-prompt', 'dsh-mcp-resources',
    'dsh-fs-local', 'dsh-subprocess-local']) await ctx.plugin((await load(name)).default);
  await ctx.plugin((await load('dsh-sandbox-local')).default, {});
  await ctx.plugin((await load('dsh-sandbox-policy')).default, { mode: 'danger-full-access' });
  await ctx.plugin((await load('dsh-exec-host')).default, {
    connectTimeoutMs: 10_000, cancelGraceMs: 1000, killGraceMs: 1000,
  });
  await ctx.plugin((await load('dsh-working-directory')).default, { defaultDirectory: directory });
  await ctx.plugin((await load('dsh-agent-loop')).AgentLoop);
  await ctx.plugin(await load('dsh-tool-registry-native'));
  // Omit style and allowHostSwitch: exercise the published switch/false defaults.
  await ctx.plugin(await load('dsh-tool-exec-host'), {});
  const host = ctx.execHosts.handle('fixture-nonlocal');
  ctx.execHosts.register({ handle: host, displayName: 'Local stdio execution-host fixture' }, {
    async open() {
      const child = ctx.subprocess.spawn({
        argv: [process.execPath, daemon, 'serve', '--stdio'], cwd: directory, graceMs: 1000,
        stdio: { stdin: 'pipe', stdout: 'pipe', stderr: { maxBytes: 4096 } },
      });
      // Observe real protocol writes without changing the bytes or their return value.
      const write = child.stdin.write.bind(child.stdin);
      child.stdin.write = (...args) => { daemonWrites++; return write(...args); };
      const ended = child.done.then(outcome => new Error('daemon exited ' + outcome.exitCode));
      stopped.push(ended);
      return {
        input: child.stdout, output: child.stdin, security: { kind: 'authenticated-transport' },
        ended, close: () => { child.terminate(); },
      };
    },
  });
  await ctx.plugin(await load('dsh-mcp-client'), {
    serverName: 'phone', transport: 'stdio', command: process.execPath,
    args: [fileURLToPath(new URL('./fixtures/phone-caller-mcp.mjs', import.meta.url)), 'supported'],
    ...(managed ? { dshGoPhoneCaller: true } : {}),
    failOnStartupError: true, reconnect: { enabled: false },
  });
  ctx.on('tools/pre-execute', (exec, next) => {
    policy.push({ callId: exec.callId, host: exec.host ?? null });
    return next();
  });
  ctx.tools.guard(exec => { guards.push({ callId: exec.callId, host: exec.host ?? null }); });
  const { agent } = await ctx.agents.create({
    sessionId: managed ? 'phone-host-managed' : 'phone-host-unmarked', meta: { cwd: directory },
  });
  const run = async (callId, args) => {
    const batch = await ctx.tools.execute({
      agent, toolStep: ToolStep.capture(ctx.tools, agent),
      calls: [{ id: callId, name: 'mcp__phone__screen', arguments: JSON.stringify(args) }],
      log: { turn: 1, step: 1 }, signal: new AbortController().signal,
    });
    return batch.results[0].result;
  };
  return { ctx, agent, directory, run, policy, guards, daemonWrites: () => daemonWrites };
}

for (const managed of [true, false]) {
  test(managed ? 'managed phone keeps its stdio endpoint under non-local host selection'
    : 'an unmarked phone-named MCP server keeps the local-only host contract', { timeout: 20_000 }, async t => {
    const f = await fixture(t, managed), { ctx, agent } = f;
    assert.equal(ctx.toolExecHosts.allowHostSwitch, false);
    assert.equal(ctx.tools.get('change_host', agent), undefined);
    assert.equal(ctx.toolExecHosts.selectionOf(agent.session), undefined);
    const args = { sessionId: 'forged-session', phoneCaller: { runId: 'forged-run' }, host: 'forged-host' };
    const local = await f.run('phone-local', args);
    assert.equal(local.isError, false, JSON.stringify(local));
    const localPeer = JSON.parse(local.value.content[0].text);
    assert.deepEqual(localPeer.args, args);
    if (managed) {
      assert.equal(localPeer.caller.sessionId, agent.session.id);
      assert.equal(localPeer.caller.callId, 'phone-local');
      assert.notEqual(localPeer.caller.runId, args.phoneCaller.runId);
    } else assert.equal(localPeer.caller, null);
    assert.equal(f.daemonWrites(), 0);

    // Public selection resolves the directory through the real daemon, then commits workspace-root/change.
    const target = { host: 'fixture-nonlocal', cwd: f.directory };
    assert.deepEqual(await ctx.toolExecHosts.set(agent.session, target), target);
    const selectedWrites = f.daemonWrites();
    assert.ok(selectedWrites > 0);
    const definition = ctx.tools.get('mcp__phone__screen', agent);
    const remote = await f.run('phone-selected', args);
    const remotePeer = remote.isError ? null : JSON.parse(remote.value.content[0].text);
    t.diagnostic(JSON.stringify({
      managed, definitionHost: definition.host ?? null,
      hasResolver: typeof definition.resolveHost === 'function',
      selected: ctx.toolExecHosts.selectionOf(agent.session),
      localCwdPreserved: ctx.workingDirectory.get(agent.session) === f.directory,
      selectedWrites, writesDuringPhone: f.daemonWrites() - selectedWrites,
      localPeer, remote, remotePeer, policy: f.policy, guards: f.guards,
    }));
    assert.deepEqual(ctx.toolExecHosts.selectionOf(agent.session), target);
    assert.equal(ctx.workingDirectory.get(agent.session), f.directory);
    assert.equal(f.daemonWrites(), selectedWrites, 'phone calls never enter the selected execution-host channel');
    if (managed) {
      assert.equal(remote.isError, false, JSON.stringify(remote));
      assert.equal(definition.host, 'independent');
      assert.equal(definition.resolveHost, undefined);
      assert.equal(remotePeer.pid, localPeer.pid, 'use the original MCP connection');
      assert.deepEqual(remotePeer.args, args);
      assert.equal(remotePeer.caller.sessionId, agent.session.id);
      assert.equal(remotePeer.caller.runId, localPeer.caller.runId);
      assert.equal(remotePeer.caller.callId, 'phone-selected');
      assert.deepEqual(f.policy, [{ callId: 'phone-local', host: null }, { callId: 'phone-selected', host: null }]);
    } else {
      assert.equal(definition.host, undefined);
      assert.equal(remote.isError, true);
      assert.equal(remote.error.info.code, 'HOST_UNSUPPORTED');
      assert.deepEqual(f.policy, [{ callId: 'phone-local', host: null }]);
    }
    assert.deepEqual(f.guards, f.policy, 'independent calls still pass policy and guards');
  });
}
