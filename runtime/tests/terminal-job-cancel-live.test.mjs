// Real Agent, Jobs, tool registry and Bash backend; the process-handle adapter uses actual Node pipes/SIGINT.
// Foreground inspection is reported by that child; this does not exercise a native PTY provider.
import assert from 'node:assert/strict';
import { spawn } from 'node:child_process';
import { once } from 'node:events';
import { resolve, join } from 'node:path';
import { setImmediate as nextTurn } from 'node:timers/promises';
import test from 'node:test';
import { fileURLToPath, pathToFileURL } from 'node:url';

const prefix = resolve(process.env.DSH_PREFIX);
const load = name => import(pathToFileURL(join(prefix, 'node_modules/@deepseek-ai', name, 'lib/index.js')));
const { Context } = await load('cordis');
const { NativeToolRegistry } = await import(pathToFileURL(join(prefix, 'node_modules/@deepseek-ai/dsh-tools/lib/pipeline.js')));
const { BashTerminalBackend } = await load('dsh-terminal-bash');

async function processHandle() {
  const child = spawn(process.execPath, [fileURLToPath(new URL('./fixtures/terminal-node-peer.mjs', import.meta.url))],
    { stdio: ['pipe', 'pipe', 'pipe', 'ipc'] });
  const closed = once(child, 'close').then(([exitCode, signal]) => ({ exitCode, signal }));
  const ready = Promise.withResolvers();
  const commands = [];
  const waiters = [];
  const signalWaiters = [];
  const requests = new Map();
  const pendingSignals = new Set();
  let serial = 0, signals = 0, terminating;
  child.on('message', message => {
    if (message.type === 'ready') ready.resolve();
    if (message.type === 'command') {
      commands.push(message.text);
      for (const resolve of waiters.splice(0)) resolve();
    }
    if (message.type === 'signal') {
      signals = message.count;
      for (const waiter of [...signalWaiters]) if (signals >= waiter.count) {
        signalWaiters.splice(signalWaiters.indexOf(waiter), 1); waiter.resolve();
      }
    }
    if (message.type === 'reply') {
      const pending = requests.get(message.request);
      requests.delete(message.request);
      pending.resolve(message);
    }
  });
  const query = type => new Promise((resolve, reject) => {
    const request = ++serial;
    requests.set(request, { resolve, reject });
    child.send({ type, request });
  });
  const waitSignal = count => signals >= count ? Promise.resolve() : new Promise(resolve => signalWaiters.push({ count, resolve }));
  const handle = {
    pid: child.pid, output: child.stdout, done: closed,
    async inspectForeground() {
      const state = await query('inspect');
      return { processGroupId: state.pid, inputWaiting: state.phase === 'idle' };
    },
    write(data) { return new Promise((resolve, reject) => child.stdin.write(data, error => error ? reject(error) : resolve())); },
    signalForeground(signal) {
      const ack = waitSignal(signals + 1);
      assert.equal(signal, 'SIGINT');
      assert.equal(child.kill(signal), true);
      const pending = ack.then(() => child.pid);
      pendingSignals.add(pending);
      pending.finally(() => pendingSignals.delete(pending));
      return pending;
    },
    terminate() {
      return terminating ??= (async () => {
        if (child.exitCode === null && child.signalCode === null) child.kill('SIGTERM');
        await closed;
      })();
    },
  };
  await ready.promise;
  setImmediate(() => child.send({ type: 'open' }));
  return {
    handle, query, waitSignal,
    async waitCommand(text) { if (commands.length === 0) await new Promise(resolve => waiters.push(resolve)); assert.equal(commands[0], text); await nextTurn(); },
    async drainSignals() { await nextTurn(); await Promise.all([...pendingSignals]); },
  };
}

test('real Jobs and terminal backend forward a background cancellation only once', { timeout: 10000 }, async t => {
  const ctx = new Context();
  let peer;
  t.after(async () => { await peer?.handle.terminate(); await ctx.fiber.dispose(); });
  for (const name of ['dsh-session-data-persisted', 'dsh-session-store', 'dsh-session-projection',
    'dsh-agent', 'dsh-llm', 'dsh-tools', 'dsh-system-prompt', 'dsh-jobs-local', 'dsh-terminal']) {
    await ctx.plugin((await load(name)).default);
  }
  await ctx.plugin((await load('dsh-agent-loop')).AgentLoop);
  await ctx.plugin((await load('dsh-sandbox-policy')).default, { mode: 'danger-full-access' });
  ctx.tools.setRoot(new NativeToolRegistry());
  (await load('dsh-tool-terminal')).apply(ctx);
  ctx.jobs.attachController('native-terminal');
  const owner = (await ctx.agents.create({ sessionId: 'native-terminal-cancel' })).agent;
  const config = {
    backendType: 'shell', shellDialect: 'bash', shellPath: process.execPath, shellArgs: [],
    rows: 40, cols: 160, scrollbackLines: 1000, scrollbackMaxBytes: 1048576,
    maxReadBytes: 65536, pollIntervalMs: 10, exactProbeAfterMs: 30,
    idleSilenceMs: 3000, handoffGraceMs: 50, promptTailGraceMs: 0,
    timeoutMs: 5000, disposeGraceMs: 1000,
  };
  ctx.terminals.registerBackend(new BashTerminalBackend(ctx, config, async () => {
    peer = await processHandle();
    return peer.handle;
  }));
  const opened = await ctx.terminals.spawn(owner, { type: 'shell', cwd: process.cwd() });
  const tool = ctx.tools.get('terminal_send', owner);
  const ack = await tool.execute({ sessionId: opened.sessionId, text: 'wait for cancellation', run_in_background: true }, {
    agent: owner, callId: 'native-cancel', rootCallId: 'native-cancel', signal: new AbortController().signal,
  });
  assert.equal(ack.kind, 'background');
  await peer.waitCommand('wait for cancellation');
  assert.equal(ctx.jobs.kill(ack.jobId, owner.id, 'user'), 'requested');
  await peer.waitSignal(1);
  assert.equal(ctx.jobs.kill(ack.jobId, owner.id, 'again'), 'requested');
  await peer.drainSignals();
  const state = await peer.query('inspect');
  t.diagnostic(JSON.stringify({ nativePid: state.pid, signalCount: state.signals, status: ctx.jobs.get(ack.jobId, owner.id).status }));
  assert.equal(state.signals, 1, 'the real child must receive only one SIGINT while its job is stopping');
  await peer.query('release');
  assert.equal((await ctx.jobs.wait(ack.jobId, 2000, owner.id)).status, 'killed');
  assert.equal(ctx.jobs.kill(ack.jobId, owner.id), 'already-finished');
});
