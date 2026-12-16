// Host-only SDK installation with fake package managers; no network or real agent.
//   node --test runtime/tests/agent-host-claude-install.test.mjs
import assert from 'node:assert/strict';
import { execFile } from 'node:child_process';
import { EventEmitter } from 'node:events';
import { mkdtempSync, mkdirSync, readFileSync, rmSync, symlinkSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { promisify } from 'node:util';
import { test } from 'node:test';
import { AgentHub } from '../agent-host/lib/agents/hub.js';
import { serve } from '../agent-host/lib/agents/routes.js';

const run = promisify(execFile);
const installer = new URL('../agent-host/lib/agents/claude-sdk.js', import.meta.url).href;
const hubModule = new URL('../agent-host/lib/agents/hub.js', import.meta.url).href;
const VERSION = '0.3.287';
const WINDOWS = process.platform === 'win32';

const managerSource = `
const fs = require('node:fs');
const path = require('node:path');
const args = process.argv.slice(2);
const name = process.env.FAKE_MANAGER || path.basename(process.argv[1]).split('.')[0];
fs.appendFileSync(process.env.CALLS, JSON.stringify({name, args}) + '\\n');
if (args[0] === 'config') {
  console.log(args.at(-1) === 'registry' ? process.env.REGISTRY || 'https://registry.npmjs.org/' : process.env.SCOPE_REGISTRY || 'undefined');
  process.exit(0);
}
if (process.env.STUBBORN) {
  process.on('SIGTERM', () => {});
  fs.writeFileSync(process.env.PID_FILE, String(process.pid));
  console.log('installer-ready');
  setInterval(() => {}, 1000);
  return;
}
console.log('downloading SDK');
if (process.env.EXTRA_OUTPUT) console.log(process.env.EXTRA_OUTPUT);
const failure = process.env.FAILURE;
if (failure && !args.some(arg => arg.includes('registry.npmmirror.com'))) {
  console.error(args[0] === 'add' ? 'ERR_PNPM_META_FETCH_FAIL request failed: ' + failure : 'npm error code ' + failure);
  if (process.env.LIFECYCLE) console.error('npm error command sh -c install.js');
  console.error('request to https://registry.npmjs.org/@anthropic-ai/claude-agent-sdk failed');
  process.exit(1);
}
const root = process.cwd();
const target = path.join(root, 'node_modules/@anthropic-ai/claude-agent-sdk');
fs.mkdirSync(target, {recursive:true});
fs.writeFileSync(path.join(target, 'package.json'), JSON.stringify({name:'@anthropic-ai/claude-agent-sdk', version:process.env.INSTALLED_VERSION || '${VERSION}', type:'module', exports:'./index.js'}));
fs.writeFileSync(path.join(target, 'index.js'), 'export const installed = true;');
`;

async function installFixture(options = {}) {
  const root = mkdtempSync(join(tmpdir(), 'claude-install-'));
  try {
    writeFileSync(join(root, 'calls.jsonl'), '');
    const bin = join(root, 'node', 'bin');
    mkdirSync(bin, { recursive: true });
    const node = join(bin, WINDOWS ? 'node.exe' : 'node');
    symlinkSync(process.execPath, node);
    if (options.npm !== false) {
      const cli = join(root, 'node', 'lib', 'node_modules', 'npm', 'bin');
      mkdirSync(cli, { recursive: true });
      writeFileSync(join(cli, 'npm-cli.js'), managerSource);
    }
    if (options.pnpm && WINDOWS) {
      // Windows runs no shebang scripts: a PATH entry resolving to a .cjs file runs with node.
      writeFileSync(join(bin, 'pnpm.cjs'), managerSource);
      symlinkSync(join(bin, 'pnpm.cjs'), join(bin, 'pnpm'));
    } else if (options.pnpm) writeFileSync(join(bin, 'pnpm'), `#!${process.execPath}\n${managerSource}`, { mode: 0o755 });
    const body = options.disposeProbe ? `
      const {AgentHub} = await import(${JSON.stringify(hubModule)});
      const {readFileSync} = await import('node:fs');
      const backend = {id:'claude', descriptor:{label:'Claude'}};
      const hub = new AgentHub({dataRoot:root, load:async () => ({CLAUDE_SDK_VERSION:version, claudeBackend:backend, codexBackend:{...backend,id:'codex'}, ACP_PRESETS:[], useClaudeSdkModule() {}})});
      let ready, settled = false;
      const started = new Promise(resolve => { ready = resolve; });
      const installing = hub.install('claude', event => { if (event.text === 'installer-ready') ready(); });
      installing.then(() => { settled = true; }, () => { settled = true; });
      await started;
      await hub.dispose();
      const settledAtDispose = settled;
      const pid = Number(readFileSync(process.env.PID_FILE, 'utf8'));
      let childAlive = true;
      try { process.kill(pid, 0); } catch (error) { if (error.code === 'ESRCH') childAlive = false; else throw error; }
      // Clean up the intentionally failing baseline without hiding the observation.
      if (childAlive) process.kill(pid, 'SIGKILL');
      await installing;
      console.log(JSON.stringify({settledAtDispose, childAlive}));
    ` : options.hub ? `
      const {AgentHub} = await import(${JSON.stringify(hubModule)});
      let sdkUrl, bindings = 0;
      const backend = {id:'claude', descriptor:{label:'Claude'}, detect:async () => ({installed:sdkUrl ? (await import(sdkUrl)).installed : false})};
      const hub = new AgentHub({dataRoot:root, load:async () => ({CLAUDE_SDK_VERSION:version, claudeBackend:backend, codexBackend:{...backend,id:'codex'}, ACP_PRESETS:[], useClaudeSdkModule(url) { sdkUrl = url; bindings += 1; }})});
      const before = (await hub.list())[0].installed;
      const progress2 = [];
      const first = hub.install('claude', event => {progress.push(event); if (${options.dispose === true} && event.stage === 'output') void hub.dispose();});
      const second = hub.install('claude', event => progress2.push(event));
      const results = await Promise.all([first, second]);
      const after = await hub.list().then(rows => rows[0].installed, error => error.code);
      await hub.dispose();
      console.log(JSON.stringify({result:results[0], progress, progress2, before, after, bindings}));
    ` : `
      const controller = new AbortController();
      const result = await installClaudeSdk(root, version, {signal:controller.signal, onProgress:event => {progress.push(event); if (event.stage === ${JSON.stringify(options.abort)}) controller.abort();}});
      console.log(JSON.stringify({result, progress}));
    `;
    const script = `
      process.execPath = ${JSON.stringify(node)};
      const {installClaudeSdk} = await import(${JSON.stringify(installer)});
      const root = ${JSON.stringify(root)}, version = ${JSON.stringify(VERSION)};
      const progress = [];
      ${body}
    `;
    const { stdout } = await run(process.execPath, ['--input-type=module', '-e', script], {
      // Only the fake managers are on PATH (Windows spells the variable Path).
      env: { ...Object.fromEntries(Object.entries(process.env).filter(([name]) => name.toUpperCase() !== 'PATH')), PATH: bin, CALLS: join(root, 'calls.jsonl'), REGISTRY: options.registry ?? '', SCOPE_REGISTRY: options.scope ?? '', FAILURE: options.failure ?? '', LIFECYCLE: options.lifecycle ? '1' : '', INSTALLED_VERSION: options.version ?? '', EXTRA_OUTPUT: options.output ?? '', STUBBORN: options.disposeProbe ? '1' : '', PID_FILE: join(root, 'installer.pid') },
    });
    const calls = readFileSync(join(root, 'calls.jsonl'), 'utf8').trim().split('\n').filter(Boolean).map(line => JSON.parse(line));
    return { ...JSON.parse(stdout.trim()), calls: calls.filter(call => call.args[0] !== 'config') };
  } finally { rmSync(root, { recursive: true, force: true }); }
}

test('SDK install finds bundled npm without PATH npm and publishes real progress', async () => {
  const { result, progress, calls } = await installFixture();
  assert.equal(result.ok, true);
  assert.equal(calls.length, 1);
  assert.equal(progress[0].stage, 'starting');
  assert.ok(progress.some(event => event.stage === 'output' && event.text.includes('downloading')));
  assert.equal(progress.at(-1).stage, 'complete');
});

test('SDK install uses pnpm only when npm is absent', async () => {
  const { result, calls } = await installFixture({ npm: false, pnpm: true });
  assert.equal(result.ok, true);
  assert.equal(calls.length, 1);
  assert.equal(calls[0].args[0], 'add');
  assert.ok(calls[0].args.includes('--prod'));
  assert.ok(!calls[0].args.includes('--omit=dev'));
});

test('a public registry download failure gets one mirror attempt', async () => {
  for (const options of [{}, { npm: false, pnpm: true }]) {
    const { result, progress, calls } = await installFixture({ ...options, failure: 'ETIMEDOUT' });
    assert.equal(result.ok, true);
    assert.equal(calls.length, 2);
    assert.ok(calls[1].args.some(arg => arg.includes('registry.npmmirror.com')));
    assert.equal(progress.filter(event => event.stage === 'retrying').length, 1);
  }
});

test('auth errors, private registries and an existing mirror do not trigger fallback', async () => {
  for (const options of [
    { failure: 'E401', pnpm: true },
    { failure: 'E401', npm: false, pnpm: true },
    { failure: 'ETIMEDOUT', lifecycle: true },
    { failure: 'ETIMEDOUT', registry: 'https://packages.example.test/' },
    { failure: 'ETIMEDOUT', scope: 'https://packages.example.test/' },
    { failure: 'ETIMEDOUT', registry: 'https://registry.npmmirror.com/' },
  ]) {
    const { result, calls } = await installFixture(options);
    assert.equal(result.ok, false);
    assert.equal(calls.length, 1);
  }
});

test('SDK install does not report a different installed version as success', async () => {
  const { result } = await installFixture({ version: '0.0.1' });
  assert.equal(result.ok, false);
});

test('concurrent installs share one process and load the SDK without restarting', async () => {
  const result = await installFixture({ hub: true });
  assert.equal(result.calls.length, 1);
  assert.equal(result.result.ok, true);
  assert.equal(result.before, false);
  assert.equal(result.after, true);
  assert.equal(result.bindings, 1);
  assert.equal(result.progress.at(-1).stage, 'complete');
  assert.equal(result.progress2[0].stage, 'starting');
  assert.equal(result.progress2.at(-1).stage, 'complete');
});

test('install output is bounded and removes credentials before channel progress', async () => {
  const output = 'Bearer fake-secret\n"_authToken": "fake-token"\nhttps://user:fake-password@registry.example.test/pkg?token=fake-query\n' + 'x'.repeat(9000);
  const { progress } = await installFixture({ output });
  const lines = progress.filter(event => event.stage === 'output').map(event => event.text);
  assert.ok(lines.every(line => line.length <= 4096));
  assert.doesNotMatch(lines.join('\n'), /fake-secret|fake-token|fake-password|fake-query/);
});

test('an aborted installation does not start another command or report success', async () => {
  for (const abort of ['starting', 'output']) {
    const { result, progress, calls } = await installFixture({ abort });
    assert.equal(result.ok, false);
    assert.match(result.tail.join('\n'), /cancelled/);
    assert.equal(progress.at(-1).stage, 'failed');
    assert.equal(calls.length, abort === 'starting' ? 0 : 1);
  }
});

test('disposing the hub aborts its installation and does not activate the SDK', async () => {
  const result = await installFixture({ hub: true, dispose: true });
  assert.equal(result.calls.length, 1);
  assert.equal(result.result.ok, false);
  assert.equal(result.after, 'disposed', 'a closed hub starts no detection');
  assert.equal(result.bindings, 0);
  assert.equal(result.progress2.at(-1).stage, 'failed');
});

test('awaiting dispose settles installation and reaps a child that ignores SIGTERM', async () => {
  const result = await installFixture({ disposeProbe: true });
  assert.equal(result.settledAtDispose, true);
  assert.equal(result.childAlive, false);
});

class Socket extends EventEmitter {
  sent = [];
  send(value) { this.sent.push(JSON.parse(value)); this.emit('sent'); }
  close() { this.emit('close'); }
  request(message) {
    return new Promise(resolve => {
      const check = () => {
        const reply = this.sent.find(value => value.id === message.id && typeof value.ok === 'boolean');
        if (reply) { this.off('sent', check); resolve(reply); }
      };
      this.on('sent', check);
      this.emit('message', JSON.stringify(message));
      check();
    });
  }
}

test('install progress is correlated separately from the final response and stops on disconnect', async () => {
  let report, finish;
  const installing = new Promise(resolve => { finish = resolve; });
  const hub = { install: (_backend, onProgress) => { report = onProgress; return installing; } };
  const socket = new Socket();
  serve(socket, hub);
  const pending = socket.request({ id: 'install-1', op: 'install', backend: 'claude' });
  report({ stage: 'starting', manager: 'npm' });
  const progress = socket.sent.at(-1);
  assert.equal(progress.op, 'install-progress');
  assert.equal(progress.requestId, 'install-1');
  assert.equal(progress.id, undefined);
  socket.close();
  const sent = socket.sent.length;
  report({ stage: 'output', text: 'still installing on host' });
  finish({ ok: true });
  await new Promise(resolve => setImmediate(resolve));
  assert.equal(socket.sent.length, sent);
  void pending;
});

test('Claude auth reports the host login requirement instead of advertising a missing login flow', async () => {
  const root = mkdtempSync(join(tmpdir(), 'claude-auth-'));
  const session = {
    ref: { backendId: 'claude', sessionId: 's1' }, cwd: '/w', status: 'idle',
    capabilities: { auth: { status: async () => ({ lines: ['not logged in'] }), reconnect: async () => {} } },
    history: async () => [], subscribe: () => () => {}, dispose: async () => {},
  };
  const backend = { id: 'claude', descriptor: { label: 'Claude' }, detect: async () => ({ installed: true, auth: 'missing', loginInSession: true }), open: async () => session };
  const hub = new AgentHub({ dataRoot: root, load: async () => ({ claudeBackend: backend, codexBackend: { ...backend, id: 'codex' }, ACP_PRESETS: [], useClaudeSdkModule() {} }) });
  try {
    assert.equal((await hub.list())[0].loginInSession, false);
    const key = await hub.start({ backendId: 'claude', target: { kind: 'create', cwd: '/w' } });
    const socket = new Socket();
    serve(socket, hub);
    const status = await socket.request({ id: 1, op: 'auth', key, action: 'status' });
    assert.equal(status.ok, true);
    assert.deepEqual(status.result.lines, ['not logged in']);
    assert.equal(status.result.command, 'claude login');
    const login = await socket.request({ id: 2, op: 'auth', key, action: 'login' });
    assert.equal(login.ok, false);
    assert.equal(login.error.code, 'login-required');
    assert.match(login.error.message, /claude login/);
    socket.close();
  } finally { await hub.dispose(); rmSync(root, { recursive: true, force: true }); }
});
