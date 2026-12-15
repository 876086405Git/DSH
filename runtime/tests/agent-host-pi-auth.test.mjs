// pi's host sign-in and endpoints run against a fake pi package on PATH: the
// helper imports its SDK, which signs nothing in anywhere. Keys are synthetic.
import assert from 'node:assert/strict';
import { EventEmitter, once } from 'node:events';
import { existsSync, mkdirSync, mkdtempSync, readdirSync, readFileSync, renameSync, rmSync, statSync, symlinkSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { test } from 'node:test';
import { AgentLogin } from '../agent-host/lib/agents/login.js';
import { AgentHub } from '../bridge/dsh-go-bridge/lib/agents/hub.js';
import { createAgentCommands, runAgentCommand } from '../bridge/dsh-go-bridge/lib/agents/commands.js';

const vendor = await import('../bridge/dsh-go-bridge/lib/vendor/agent-backends/agent-backends.mjs');

// Credentials live in <agent dir>/auth.json as { provider: type }. `calls` records
// what the SDK was asked; `<pid>.pid` appears once a login has started.
const FAKE_SDK = `
import { appendFileSync, existsSync, readFileSync, renameSync, watch, writeFileSync } from 'node:fs';
import { join } from 'node:path';
export const getAgentDir = () => process.env.PI_CODING_AGENT_DIR;
const file = name => join(getAgentDir(), name);
const stored = () => existsSync(file('auth.json')) ? JSON.parse(readFileSync(file('auth.json'), 'utf8')) : {};
const store = data => writeFileSync(file('auth.json'), JSON.stringify(data));
const call = (...args) => appendFileSync(file('calls'), JSON.stringify(args) + '\\n');
const appeared = (name, signal) => new Promise((resolve, reject) => {
  const watcher = watch(getAgentDir(), () => { if (existsSync(file(name))) { watcher.close(); resolve(); } });
  signal.addEventListener('abort', () => { watcher.close(); reject(new Error('Login cancelled')); }, { once: true });
  if (existsSync(file(name))) { watcher.close(); resolve(); }
});
const key = name => ({ name, async login(interaction) {
  const value = await interaction.prompt({ type: 'secret', message: 'Enter ' + name });
  if (value !== 'dsh-test-key-good') throw new Error('rejected key ' + value);
  return { type: 'api_key', key: value };
} });
const PROVIDERS = [
  { id: 'acme', name: 'Acme', auth: { apiKey: key('Acme API key'), oauth: { name: 'Acme (Pro)', loginLabel: 'Sign in with Acme', isSubscription: true,
    async login(interaction) {
      const ready = join(getAgentDir(), process.pid + '.pid');
      writeFileSync(ready + '.tmp', '');
      renameSync(ready + '.tmp', ready);
      const method = await interaction.prompt({ type: 'select', message: 'Select Acme login method:',
        options: [{ id: 'browser', label: 'Browser login (default)' }, { id: 'device', label: 'Device code login (headless)' }] });
      if (method === 'device') {
        interaction.notify({ type: 'device_code', userCode: 'WXYZ-1234', verificationUri: 'https://acme.example/device' });
        await appeared('approved', interaction.signal);
        return { type: 'oauth' };
      }
      interaction.notify({ type: 'auth_url', url: 'https://acme.example/authorize?state=s', instructions: 'Complete login in your browser.' });
      const callback = new AbortController();
      appeared('callback', interaction.signal).then(() => callback.abort(), () => {});
      const pasted = await interaction.prompt({ type: 'manual_code', message: 'Paste the redirect URL:', placeholder: 'http://localhost:1/cb', signal: callback.signal })
        .catch(error => { if (!callback.signal.aborted) throw error; });
      if (pasted !== undefined && pasted !== 'https://acme.example/cb?code=dsh-test-code') throw new Error('bad code dsh-test-code');
      interaction.notify({ type: 'progress', message: 'Exchanging authorization code for tokens...' });
      return { type: 'oauth' };
    } } } },
  { id: 'keyonly', name: 'Key Only', auth: { apiKey: key('Key Only API key') } },
  { id: 'ambient', name: 'Ambient', auth: { apiKey: { name: 'cloud credentials' } } },
  { id: 'dsh-go-relay', name: 'Relay', auth: { apiKey: key('API key') } },
];
export const SettingsManager = { create: () => ({ getGlobalSettings: () => ({}), getHttpIdleTimeoutMs: () => 0, getOrCreateDeviceId: () => 'device' }) };
export const ModelRuntime = { async create() { return {
  getProviders: () => PROVIDERS,
  getProviderAuthStatus(id) {
    if (stored()[id]) return { configured: true, source: 'stored' };
    if (id === 'keyonly' && process.env.KEYONLY_API_KEY) return { configured: true, source: 'environment', label: 'KEYONLY_API_KEY' };
    return { configured: id === 'dsh-go-relay' && existsSync(file('relay')), source: 'models_json_key' };
  },
  isUsingOAuth: id => stored()[id] === 'oauth',
  async login(id, type, interaction, options) {
    call('login', id, type, options.getDeviceId());
    const provider = PROVIDERS.find(each => each.id === id);
    const credential = await provider.auth[type === 'oauth' ? 'oauth' : 'apiKey'].login(interaction);
    store({ ...stored(), [id]: credential.type });
  },
  async refresh({ providers }) { call('refresh', ...providers); return { errors: new Map() }; },
  async settleCredentialWrites() {},
  async listCredentials() { return Object.entries(stored()).map(([providerId, type]) => ({ providerId, type })); },
  async logout(id) { call('logout', id); const data = stored(); delete data[id]; store(data); },
}; } };
`;

function fixture(t, { sdk = true } = {}) {
  const root = mkdtempSync(join(tmpdir(), 'pi-auth-'));
  const bin = join(root, 'bin');
  const agentDir = join(root, 'agent');
  mkdirSync(agentDir);
  // npm's global layout: the package beside the bin directory's shim (Windows) or symlink (POSIX).
  const pkg = join(bin, 'node_modules', '@earendil-works', 'pi-coding-agent');
  mkdirSync(join(pkg, 'dist', 'bundle'), { recursive: true });
  writeFileSync(join(pkg, 'package.json'), JSON.stringify({ name: '@earendil-works/pi-coding-agent', type: 'module', main: './dist/index.js' }));
  // npm marks a package's bin entry executable; the hub only takes a `pi` it may run.
  writeFileSync(join(pkg, 'dist', 'bundle', 'cli.js'), '', { mode: 0o755 });
  if (sdk) writeFileSync(join(pkg, 'dist', 'index.js'), FAKE_SDK);
  if (process.platform === 'win32') writeFileSync(join(bin, 'pi.cmd'), '@exit /b 95\r\n');
  else symlinkSync(join(pkg, 'dist', 'bundle', 'cli.js'), join(bin, 'pi'));
  const saved = { PATH: process.env.PATH, PI_CODING_AGENT_DIR: process.env.PI_CODING_AGENT_DIR, KEYONLY_API_KEY: process.env.KEYONLY_API_KEY };
  Object.assign(process.env, { PATH: bin, PI_CODING_AGENT_DIR: agentDir });
  delete process.env.KEYONLY_API_KEY;
  const events = new EventEmitter();
  const login = new AgentLogin({ onComplete: id => events.emit('complete', id) });
  t.after(async () => {
    await login.dispose();
    for (const [name, value] of Object.entries(saved)) {
      if (value === undefined) delete process.env[name];
      else process.env[name] = value;
    }
    rmSync(root, { recursive: true, force: true });
  });
  const auth = (action, fields = {}) => login.auth('acp:pi', action, fields.loginId, false, fields.code, fields.provider, fields.type);
  const signal = name => { writeFileSync(join(agentDir, `${name}.tmp`), ''); renameSync(join(agentDir, `${name}.tmp`), join(agentDir, name)); };
  const calls = () => (existsSync(join(agentDir, 'calls')) ? readFileSync(join(agentDir, 'calls'), 'utf8').trim().split('\n').map(line => JSON.parse(line)) : []);
  return { root, agentDir, auth, signal, calls, completed: () => once(events, 'complete') };
}

const row = (view, id) => view.providers.find(provider => provider.id === id);

test('pi lists the providers it can sign in to, without hub-owned endpoints', async t => {
  const { auth, signal } = fixture(t);
  process.env.KEYONLY_API_KEY = 'dsh-test-env-key';
  const view = await auth('status');
  assert.deepEqual(view, {
    backend: 'acp:pi', method: 'providers', command: 'pi auth login', login: true, auth: 'ready',
    providers: [
      { id: 'acme', name: 'Acme', signIn: 'Sign in with Acme', subscription: true, apiKey: 'Acme API key', state: 'missing' },
      { id: 'keyonly', name: 'Key Only', apiKey: 'Key Only API key', state: 'ready', via: 'api_key', source: 'KEYONLY_API_KEY' },
    ],
  });
  delete process.env.KEYONLY_API_KEY;
  assert.equal((await auth('status')).auth, 'missing');
  // A ready endpoint of the hub's own makes pi usable.
  signal('relay');
  assert.equal((await auth('status')).auth, 'ready');
});

test('a pi that is no SDK package reports unknown; no pi at all is not installed', async t => {
  const { root, auth } = fixture(t, { sdk: false });
  assert.deepEqual((await auth('status')).providers, []);
  assert.equal((await auth('status')).auth, 'unknown');
  await assert.rejects(auth('login', { provider: 'acme' }), { code: 'auth-command-failed' });
  rmSync(join(root, 'bin'), { recursive: true });
  await assert.rejects(auth('status'), { code: 'not-installed' });
});

test('an API key login asks for the key, keeps it out of a failure, then signs in and out', async t => {
  const { auth, calls, completed } = fixture(t);
  await assert.rejects(auth('login', { provider: 'nobody' }), { code: 'unknown-provider' });
  await assert.rejects(auth('login', { provider: 'keyonly', type: 'oauth' }), { code: 'bad-request' });
  let view = await auth('login', { provider: 'keyonly' });
  assert.equal(view.state, 'waiting');
  assert.deepEqual(view.prompt, { type: 'secret', message: 'Enter Key Only API key' });
  view = await auth('submit', { loginId: view.loginId, code: 'dsh-test-key-wrong' });
  assert.equal(view.state, 'failed');
  assert.equal(view.error, 'rejected key [redacted]');

  view = await auth('login', { provider: 'keyonly' });
  const signedIn = completed();
  view = await auth('submit', { loginId: view.loginId, code: 'dsh-test-key-good' });
  assert.deepEqual(await signedIn, ['acp:pi']);
  assert.equal(view.state, 'done');
  assert.equal(view.auth, 'ready');
  assert.deepEqual(row(view, 'keyonly'), { id: 'keyonly', name: 'Key Only', apiKey: 'Key Only API key', state: 'ready', via: 'api_key', source: 'stored' });
  // As `pi auth login`: the catalog refresh follows a sign-in.
  assert.deepEqual(calls().slice(-2), [['login', 'keyonly', 'api_key', 'device'], ['refresh', 'keyonly']]);

  view = await auth('logout', { provider: 'keyonly' });
  assert.equal(row(view, 'keyonly').state, 'missing');
  assert.equal(view.loginId, undefined);
});

test('a device-code sign-in shows the page and code, one login at a time, until cancelled', async t => {
  const { agentDir, auth } = fixture(t);
  let view = await auth('login', { provider: 'acme' });
  assert.deepEqual(view.prompt, { type: 'select', message: 'Select Acme login method:',
    options: [{ id: 'browser', label: 'Browser login (default)' }, { id: 'device', label: 'Device code login (headless)' }] });
  await assert.rejects(auth('submit', { loginId: view.loginId, code: 'nfc' }), { code: 'bad-request' });
  view = await auth('submit', { loginId: view.loginId, code: 'device' });
  assert.deepEqual({ url: view.url, code: view.code, prompt: view.prompt, state: view.state },
    { url: 'https://acme.example/device', code: 'WXYZ-1234', prompt: undefined, state: 'waiting' });
  await assert.rejects(auth('login', { provider: 'keyonly' }), { code: 'auth-busy' });
  // A reopened panel finds it.
  assert.equal((await auth('status')).loginId, view.loginId);

  const pid = Number(readdirSync(agentDir).find(name => name.endsWith('.pid')).slice(0, -'.pid'.length));
  const cancelled = await auth('cancel', { loginId: view.loginId });
  assert.equal(cancelled.state, 'cancelled');
  assert.equal(cancelled.url, undefined);
  assert.throws(() => process.kill(pid, 0), { code: 'ESRCH' });
});

test('a browser sign-in takes a pasted redirect URL, or ends when the callback arrives first', async t => {
  const { auth, signal, completed } = fixture(t);
  let view = await auth('login', { provider: 'acme', type: 'oauth' });
  view = await auth('submit', { loginId: view.loginId, code: 'browser' });
  assert.deepEqual({ url: view.url, message: view.message, prompt: view.prompt }, {
    url: 'https://acme.example/authorize?state=s', message: 'Complete login in your browser.',
    prompt: { type: 'code', message: 'Paste the redirect URL:', placeholder: 'http://localhost:1/cb' },
  });
  view = await auth('submit', { loginId: view.loginId, code: 'https://acme.example/cb?code=dsh-test-code' });
  assert.equal(view.state, 'done');
  assert.deepEqual(row(view, 'acme').via, 'oauth');
  await auth('logout', { provider: 'acme' });

  view = await auth('login', { provider: 'acme' });
  const { loginId } = await auth('submit', { loginId: view.loginId, code: 'browser' });
  const signedIn = completed();
  signal('callback');
  await signedIn;
  view = await auth('status', { loginId });
  assert.equal(view.state, 'done');
  assert.equal(view.prompt, undefined);
});

test('pi endpoints live in models.json under hub-owned ids, beside what the user keeps there', async t => {
  const root = mkdtempSync(join(tmpdir(), 'pi-endpoints-'));
  const saved = process.env.PI_CODING_AGENT_DIR;
  process.env.PI_CODING_AGENT_DIR = root;
  const hub = new AgentHub({ dataRoot: join(root, 'hub'), load: async () => ({ ...vendor, ACP_PRESETS: [], claudeBackend: { id: 'claude', descriptor: {} }, codexBackend: { id: 'codex', descriptor: {} } }) });
  t.after(async () => {
    await hub.dispose();
    if (saved === undefined) delete process.env.PI_CODING_AGENT_DIR;
    else process.env.PI_CODING_AGENT_DIR = saved;
    rmSync(root, { recursive: true, force: true });
  });
  const run = message => runAgentCommand(createAgentCommands(hub), { id: 1, backend: 'acp:pi', ...message });
  const file = join(root, 'models.json');
  const save = { op: 'api-key-save', name: 'My Relay', baseUrl: 'https://relay.example.com/v1/', key: 'dsh-test-$HOME!-wxyz', model: 'm1, m2' };

  // No file before: removing the endpoint leaves none.
  assert.equal((await run(save)).ok, true);
  assert.deepEqual((await run({ op: 'api-key-remove', keyId: 'my-relay' })).result, { backend: 'acp:pi', active: null, keys: [] });
  assert.equal(existsSync(file), false);

  // pi's own syntax: comments and trailing commas.
  writeFileSync(file, '// mine\n{ "providers": { "ollama": { "baseUrl": "http://localhost:11434/v1", "api": "openai-completions", "models": [{ "id": "q" },], }, }, }\n');
  const listed = await run({ ...save, api: 'anthropic-messages' });
  assert.deepEqual(listed.result, { backend: 'acp:pi', active: null,
    keys: [{ id: 'my-relay', name: 'My Relay', baseUrl: 'https://relay.example.com/v1', model: 'm1, m2', keyTail: 'wxyz', api: 'anthropic-messages' }] });
  const data = JSON.parse(readFileSync(file, 'utf8'));
  assert.deepEqual(data.providers.ollama, { baseUrl: 'http://localhost:11434/v1', api: 'openai-completions', models: [{ id: 'q' }] });
  // `$` and `!` would make pi read an environment variable or run a command.
  assert.deepEqual(data.providers['dsh-go-my-relay'], { name: 'My Relay', baseUrl: 'https://relay.example.com/v1', api: 'anthropic-messages',
    apiKey: 'dsh-test-$$HOME$!-wxyz', models: [{ id: 'm1' }, { id: 'm2' }] });
  if (process.platform !== 'win32') assert.equal(statSync(file).mode & 0o777, 0o600);

  assert.equal((await run({ ...save, api: 'bedrock-converse-stream' })).error.code, 'bad-request');
  assert.equal((await run({ ...save, model: ' , ' })).error.code, 'bad-request');
  assert.equal((await run({ op: 'api-key-use', keyId: 'my-relay' })).error.code, 'unsupported');
  assert.equal((await run({ op: 'api-key-remove', keyId: 'ollama' })).error.code, 'unknown-api-key');
  await run({ op: 'api-key-remove', keyId: 'my-relay' });
  assert.deepEqual(JSON.parse(readFileSync(file, 'utf8')), { providers: { ollama: data.providers.ollama } });
  writeFileSync(file, '{ not json');
  assert.equal((await run({ op: 'api-keys' })).error.code, 'api-key-store-failed');
});

test('pi is signed in on the host, not in its session', async () => {
  const root = mkdtempSync(join(tmpdir(), 'pi-row-'));
  const backend = id => ({ id, descriptor: { label: id }, detect: async () => ({ installed: true, auth: 'unknown', loginInSession: true }) });
  const hub = new AgentHub({ dataRoot: root, load: async () => ({
    claudeBackend: backend('claude'), codexBackend: backend('codex'), ACP_PRESETS: [{ key: 'pi' }, { key: 'agy' }],
    createAcpBackend: spec => backend(`acp:${spec.key}`), useClaudeSdkModule() {},
  }) });
  try {
    const rows = Object.fromEntries((await hub.list()).map(each => [each.id, each.loginInSession]));
    assert.deepEqual(rows, { claude: false, codex: true, 'acp:pi': false, 'acp:agy': true });
    const commands = createAgentCommands(hub);
    assert.equal((await runAgentCommand(commands, { op: 'auth', backend: 'acp:pi', action: 'login', type: 'token' })).error.code, 'bad-request');
    assert.equal((await runAgentCommand(commands, { op: 'auth', backend: 'codex', action: 'logout' })).error.code, 'unsupported');
  } finally {
    await hub.dispose();
    rmSync(root, { recursive: true, force: true });
  }
});
