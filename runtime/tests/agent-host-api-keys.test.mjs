// API keys for Claude Code and Codex go through the vendored dsh-TUI stores
// into a temporary home: no real CLI, credential file, key or network.
import assert from 'node:assert/strict';
import { mkdirSync, mkdtempSync, readFileSync, rmSync, statSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { test } from 'node:test';
import { createAgentCommands, runAgentCommand } from '../agent-host/lib/agents/commands.js';
import { AgentHub } from '../agent-host/lib/agents/hub.js';

const vendor = await import('../agent-host/lib/vendor/agent-backends/agent-backends.mjs');
const KEY = 'sk-test-0000000000000000wxyz';

function fixture(t, { realCodex = false } = {}) {
  const root = mkdtempSync(join(tmpdir(), 'agent-api-keys-'));
  const names = ['HOME', 'USERPROFILE', 'DSH_HOME', 'CODEX_HOME', 'CODEX_EXECUTABLE', 'OPENAI_API_KEY', 'CODEX_API_KEY'];
  const saved = Object.fromEntries(names.map(name => [name, process.env[name]]));
  Object.assign(process.env, { HOME: join(root, 'home'), USERPROFILE: join(root, 'home'), DSH_HOME: join(root, 'dsh'), CODEX_HOME: join(root, 'codex') });
  delete process.env.OPENAI_API_KEY;
  delete process.env.CODEX_API_KEY;
  if (realCodex) {
    // A codex that only answers --version: detection never starts its app-server.
    mkdirSync(join(root, 'bin'));
    const windows = process.platform === 'win32';
    process.env.CODEX_EXECUTABLE = join(root, 'bin', windows ? 'codex.cmd' : 'codex');
    writeFileSync(process.env.CODEX_EXECUTABLE, windows ? '@echo codex-cli 0.177.4\r\n' : '#!/bin/sh\necho codex-cli 0.177.4\n', { mode: 0o755 });
  }
  const detections = { claude: 0, codex: 0 };
  const hosts = {};
  const backend = (id, label) => ({
    id,
    descriptor: { label },
    async detect(host) {
      detections[id] += 1;
      hosts[id] = host;
      return { installed: true, auth: 'missing' };
    },
  });
  const dataRoot = join(root, 'agents');
  const hub = new AgentHub({
    dataRoot,
    load: async () => ({ ...vendor, claudeBackend: backend('claude', 'Claude Code'), ...(realCodex ? {} : { codexBackend: backend('codex', 'Codex') }), ACP_PRESETS: [] }),
  });
  const commands = createAgentCommands(hub);
  t.after(async () => {
    await hub.dispose();
    for (const [name, value] of Object.entries(saved)) {
      if (value === undefined) delete process.env[name];
      else process.env[name] = value;
    }
    rmSync(root, { recursive: true, force: true });
  });
  const dir = id => join(dataRoot, 'backends', id);
  return {
    detections,
    hosts,
    dir,
    credentials: () => readFileSync(join(root, 'dsh', '.credentials.yaml'), 'utf8'),
    channels: id => JSON.parse(readFileSync(join(dir(id), 'channels.json'), 'utf8')),
    prefs: id => JSON.parse(readFileSync(join(dir(id), 'prefs.json'), 'utf8')),
    seedPrefs: (id, prefs) => {
      mkdirSync(dir(id), { recursive: true });
      writeFileSync(join(dir(id), 'prefs.json'), JSON.stringify(prefs));
    },
    run: message => runAgentCommand(commands, { id: 1, ...message }),
    row: async id => (await hub.list({ locale: 'zh' })).find(row => row.id === id),
  };
}

test('a Claude Code key becomes the active channel the backend reads, and only its tail comes back', async t => {
  const f = fixture(t);
  f.seedPrefs('claude', { model: 'claude-opus-5-5', effort: 'high' });
  const reply = await f.run({ op: 'api-key-save', backend: 'claude', name: 'DeepSeek', baseUrl: 'https://api.deepseek.com/anthropic', key: ` ${KEY}\n`, model: 'deepseek-flash[1m]' });
  assert.equal(reply.ok, true);
  assert.deepEqual(reply.result, {
    backend: 'claude', active: 'deepseek',
    keys: [{ id: 'deepseek', name: 'DeepSeek', baseUrl: 'https://api.deepseek.com/anthropic', model: 'deepseek-flash[1m]', keyTail: 'wxyz' }],
  });
  assert.doesNotMatch(JSON.stringify(reply), /sk-test/);

  const channels = f.channels('claude');
  assert.equal(channels.active, 'deepseek');
  assert.equal(channels.channels[0].tokenRef, 'CHANNEL_DSH_GO_CLAUDE_DEEPSEEK_TOKEN');
  assert.equal(channels.channels[0].env.ANTHROPIC_MODEL, 'deepseek-flash[1m]');
  assert.equal(channels.channels[0].env.ANTHROPIC_DEFAULT_HAIKU_MODEL, 'deepseek-flash[1m]');
  assert.doesNotMatch(readFileSync(join(f.dir('claude'), 'channels.json'), 'utf8'), /sk-test/);
  // What the Claude backend resolves at spawn: the active channel and its token.
  const tokens = vendor.fileChannelTokens();
  assert.equal(tokens.read(channels.channels[0].tokenRef), KEY);
  if (process.platform !== 'win32') assert.equal(statSync(join(process.env.DSH_HOME, '.credentials.yaml')).mode & 0o777, 0o600);
  // The account's remembered model does not follow the session onto the relay.
  assert.deepEqual(f.prefs('claude'), { effort: 'high' });
  assert.deepEqual((await f.row('claude')).apiKey, { id: 'deepseek', name: 'DeepSeek' });
});

test('an official Codex key is a channel whose model the next session starts on; account sign-in drops back to the CLI login', async t => {
  const f = fixture(t);
  const saved = await f.run({ op: 'api-key-save', backend: 'codex', name: 'OpenAI', baseUrl: 'https://api.openai.com/v1', key: KEY, model: 'gpt-5.5' });
  assert.equal(saved.result.active, 'openai');
  const channel = f.channels('codex').channels[0];
  assert.deepEqual([channel.baseUrl, channel.tokenRef, channel.models], ['https://api.openai.com/v1', 'CHANNEL_DSH_GO_CODEX_OPENAI_TOKEN', { 'gpt-5.5': 'gpt-5.5' }]);
  assert.equal(f.prefs('codex').model, 'gpt-5.5');
  // Codex reads the channel token through the host the hub hands it.
  await f.row('codex');
  assert.equal(f.hosts.codex.tokenStore.read(channel.tokenRef), KEY);

  const account = await f.run({ op: 'api-key-use', backend: 'codex', keyId: null });
  assert.equal(account.result.active, null);
  assert.equal(account.result.keys[0].keyTail, 'wxyz');
  assert.equal(f.channels('codex').active, undefined);
  assert.equal(f.prefs('codex').model, undefined);
  assert.equal((await f.row('codex')).apiKey, undefined);

  const back = await f.run({ op: 'api-key-use', backend: 'codex', keyId: 'openai' });
  assert.equal(back.result.active, 'openai');
  assert.equal(f.prefs('codex').model, 'gpt-5.5');
});

test('the real Codex detection takes the key as its credential, and drops it back on the account', async t => {
  const f = fixture(t, { realCodex: true });
  assert.equal((await f.row('codex')).auth, 'missing');
  await f.run({ op: 'api-key-save', backend: 'codex', name: 'OpenAI', baseUrl: 'https://api.openai.com/v1', key: KEY });
  assert.equal((await f.row('codex')).auth, 'ok');
  await f.run({ op: 'api-key-use', backend: 'codex', keyId: null });
  assert.equal((await f.row('codex')).auth, 'missing');
});

test('removing a key erases its token and nothing another channel stored', async t => {
  const f = fixture(t);
  mkdirSync(process.env.DSH_HOME, { recursive: true });
  // dsh-TUI's own Claude channel of the same name shares the credential store.
  writeFileSync(join(process.env.DSH_HOME, '.credentials.yaml'), 'refs:\n  CHANNEL_KIMI_TOKEN: tui-token\n');
  await f.run({ op: 'api-key-save', backend: 'claude', name: 'Kimi', baseUrl: 'https://api.moonshot.cn/anthropic', key: KEY });
  await f.run({ op: 'api-key-save', backend: 'claude', name: 'api.example.com', baseUrl: 'https://api.example.com', key: 'sk-other-key-1234' });
  assert.equal(f.channels('claude').channels[1].baseUrl, 'https://api.example.com');
  const removed = await f.run({ op: 'api-key-remove', backend: 'claude', keyId: 'kimi' });
  assert.deepEqual(removed.result.keys.map(key => key.id), ['api-example-com']);
  assert.equal(removed.result.active, 'api-example-com');
  const store = f.credentials();
  assert.match(store, /CHANNEL_KIMI_TOKEN: tui-token/);
  assert.doesNotMatch(store, /CHANNEL_DSH_GO_CLAUDE_KIMI_TOKEN/);
  assert.match(store, /CHANNEL_DSH_GO_CLAUDE_API_EXAMPLE_COM_TOKEN/);
});

test('a change re-detects the backend; a plain list uses the cached detection', async t => {
  const f = fixture(t);
  await f.row('codex');
  await f.row('codex');
  assert.equal(f.detections.codex, 1);
  await f.run({ op: 'api-key-save', backend: 'codex', name: 'OpenAI', baseUrl: 'https://api.openai.com/v1', key: KEY });
  assert.deepEqual((await f.row('codex')).apiKey, { id: 'openai', name: 'OpenAI' });
  assert.equal(f.detections.codex, 2);
  assert.equal(f.detections.claude, 1);
});

test('input is checked at the edge: URLs as the adapters accept them, printable keys, known backends and ids', async t => {
  const f = fixture(t);
  const save = (fields, backend = 'claude') => f.run({ op: 'api-key-save', backend, name: 'Relay', baseUrl: 'https://relay.example.com', key: KEY, ...fields });
  for (const baseUrl of ['http://relay.example.com', 'https://relay.example.com/?k=1', 'https://user:pw@relay.example.com', 'https://relay.example.com/sk-abcdefghijklmnop']) {
    assert.equal((await save({ baseUrl })).error.code, 'api-key-url-invalid', baseUrl);
  }
  assert.equal((await save({ baseUrl: 'http://localhost:8080' })).ok, true);
  assert.equal((await save({ key: 'two words' })).error.code, 'api-key-invalid');
  assert.equal((await save({ key: '' })).error.code, 'bad-request');
  assert.equal((await save({}, 'acp:opencode')).error.code, 'unsupported');
  assert.equal((await f.run({ op: 'api-key-use', backend: 'claude', keyId: 'nope' })).error.code, 'unknown-api-key');
  assert.equal((await f.run({ op: 'api-key-use', backend: 'claude' })).error.code, 'bad-request');
  assert.equal((await f.run({ op: 'api-key-remove', backend: 'codex', keyId: 'nope' })).error.code, 'unknown-api-key');
  assert.deepEqual((await f.run({ op: 'api-keys', backend: 'codex' })).result, { backend: 'codex', active: null, keys: [] });
});
