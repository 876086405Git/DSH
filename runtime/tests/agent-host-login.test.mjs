// Host login runs against fake Codex, agy and Claude Code CLIs: no network and no real credentials.
import assert from 'node:assert/strict';
import { chmodSync, existsSync, mkdirSync, mkdtempSync, readFileSync, rmSync, symlinkSync, watch, writeFileSync } from 'node:fs';
import { once } from 'node:events';
import { tmpdir } from 'node:os';
import { delimiter, join } from 'node:path';
import { test } from 'node:test';
import { setTimeout as delay } from 'node:timers/promises';
import { AgentLogin } from '../agent-host/lib/agents/login.js';
import { bundledClaude } from '../agent-host/lib/agents/claude-sdk.js';
import { AgentHub as HostHub } from '../agent-host/lib/agents/hub.js';
import { createAgentCommands as hostCommands } from '../agent-host/lib/agents/commands.js';
import { AgentHub as BridgeHub } from '../bridge/dsh-go-bridge/lib/agents/hub.js';
import { createAgentCommands as bridgeCommands } from '../bridge/dsh-go-bridge/lib/agents/commands.js';

// `login status` reads `signed-in`; `login --device-auth` prints the device prompt
// (with colour codes, as Codex does), waits for `finish`, then signs in.
const FAKE = `
const fs = require('node:fs'), path = require('node:path');
const root = process.env.FAKE_CODEX_ROOT, signedIn = path.join(root, 'signed-in');
const [, , command, flag] = process.argv;
fs.appendFileSync(path.join(root, 'calls'), JSON.stringify([command, flag]) + '\\n');
// A watcher sees a written file before its contents; renaming shows the pid whole.
const ready = name => {
  const file = path.join(root, name), partial = file + '.' + process.pid;
  fs.writeFileSync(partial, String(process.pid));
  fs.renameSync(partial, file);
};
if (command === 'login' && flag === 'status') {
  const answer = () => {
    if (fs.existsSync(signedIn)) { console.log('Logged in using ChatGPT'); process.exit(0); }
    console.log('Not logged in'); process.exit(1);
  };
  if (fs.existsSync(path.join(root, 'hold-status')) ||
      (fs.existsSync(path.join(root, 'hold-first-status')) && !fs.existsSync(path.join(root, 'status-ready')))) {
    const release = () => { if (fs.existsSync(path.join(root, 'release-status'))) answer(); };
    fs.watch(root, release);
    ready('status-ready');
    release();
  } else answer();
}
if (command === 'logout') {
  const logout = () => {
    const failure = path.join(root, 'fail-logout');
    if (fs.existsSync(failure)) {
      process.stderr.write(fs.readFileSync(failure), () => process.exit(17));
      return;
    }
    fs.rmSync(signedIn, {force:true});
    process.exit(0);
  };
  if (fs.existsSync(path.join(root, 'hold-logout'))) {
    const release = () => { if (fs.existsSync(path.join(root, 'release-logout'))) logout(); };
    fs.watch(root, release);
    ready('logout-ready');
    release();
  } else logout();
}
if (command === 'login' && flag === '--device-auth') {
  fs.writeFileSync(path.join(root, 'device-started'), '');
  const url = process.env.FAKE_CODEX_URL || 'https://auth.openai.com/codex/device';
  process.stdout.write('\\nFollow these steps to sign in with ChatGPT using device code authorization:\\n\\n');
  process.stdout.write('1. Open this link in your browser and sign in to your account\\n   \\x1b[94m' + url + '\\x1b[0m\\n\\n');
  process.stdout.write('2. Enter this one-time code \\x1b[90m(expires in 15 minutes)\\x1b[0m\\n   \\x1b[94mABCD-1234\\x1b[0m\\n');
  const timer = setInterval(() => {
    const failure = path.join(root, 'fail-device');
    if (fs.existsSync(failure)) {
      clearInterval(timer);
      process.stderr.write(fs.readFileSync(failure), () => process.exit(23));
      return;
    }
    if (!fs.existsSync(path.join(root, 'finish'))) return;
    fs.writeFileSync(signedIn, '');
    clearInterval(timer);
  }, 20);
}
`;

// `login --status` exits 0 once `agy-signed-in` exists; `login --no-browser` prints
// agy 1.5.30's prompt, reads one line and accepts AGY_CODE or a callback URL carrying it.
const AGY_CODE = '4/0AfixtureCode';
const AGY_URL = 'https://accounts.google.com/o/oauth2/auth?access_type=offline&client_id=fixture&code_challenge=c&code_challenge_method=S256&prompt=consent&redirect_uri=https://antigravity.google/oauth-callback&response_type=code&scope=https://www.googleapis.com/auth/flexible-api&state=s';
const FAKE_AGY = `
const fs = require('node:fs'), path = require('node:path');
const root = process.env.FAKE_AGY_ROOT, signedIn = path.join(root, 'agy-signed-in');
const [, , command, flag] = process.argv;
fs.appendFileSync(path.join(root, 'agy-calls'), JSON.stringify([command, flag]) + '\\n');
if (command === 'login' && flag === '--status') process.exit(fs.existsSync(signedIn) ? 0 : 1);
if (command === 'login' && flag === '--no-browser') {
  // The pid is whole (renamed into place) before the link that ends the host's wait.
  const ready = path.join(root, 'agy-ready'), partial = ready + '.' + process.pid;
  fs.writeFileSync(partial, String(process.pid));
  fs.renameSync(partial, ready);
  const url = process.env.FAKE_AGY_URL || ${JSON.stringify(AGY_URL)};
  process.stdout.write('Open this URL in a browser to sign in with Google:\\n\\n  ' + url + '\\n\\nPaste the authorization code (or full callback URL) and press Enter:\\n');
  let input = '';
  process.stdin.setEncoding('utf8').on('data', text => {
    input += text;
    if (!input.includes('\\n')) return;
    const line = input.slice(0, input.indexOf('\\n'));
    let code = line;
    if (line.startsWith('https://antigravity.google/oauth-callback?')) code = new URL(line).searchParams.get('code');
    if (code === ${JSON.stringify(AGY_CODE)}) { fs.writeFileSync(signedIn, ''); process.exit(0); }
    process.stderr.write('Error: invalid authorization code ' + code + '\\n', () => process.exit(1));
  });
}
`;

// `auth status` exits 0 once `claude-signed-in` exists; `auth login` prints Claude Code
// 2.1's prompt, reads one line and accepts CLAUDE_CODE.
const CLAUDE_CODE = 'fixtureCode#fixtureState';
const CLAUDE_URL = 'https://claude.com/cai/oauth/authorize?code=true&client_id=fixture&response_type=code&redirect_uri=https%3A%2F%2Fplatform.claude.com%2Foauth%2Fcode%2Fcallback&scope=user%3Aprofile+user%3Ainference&code_challenge=c&code_challenge_method=S256&state=s';
const FAKE_CLAUDE = `
const fs = require('node:fs'), path = require('node:path');
const signedIn = path.join(process.env.FAKE_CLAUDE_ROOT, 'claude-signed-in');
const [, , command, flag] = process.argv;
if (command === 'auth' && flag === 'status') {
  console.log(JSON.stringify({ loggedIn: fs.existsSync(signedIn) }));
  process.exit(fs.existsSync(signedIn) ? 0 : 1);
}
if (command === 'auth' && flag === 'login') {
  const url = process.env.FAKE_CLAUDE_URL || ${JSON.stringify(CLAUDE_URL)};
  process.stdout.write('Opening browser to sign in…\\nIf the browser didn\\'t open, visit: ' + url + '\\nPaste code here if prompted > ');
  let input = '';
  process.stdin.setEncoding('utf8').on('data', text => {
    input += text;
    if (!input.includes('\\n')) return;
    if (input.slice(0, input.indexOf('\\n')) === ${JSON.stringify(CLAUDE_CODE)}) { fs.writeFileSync(signedIn, ''); process.exit(0); }
    process.stderr.write('Login failed: Request failed with status code 400\\n', () => process.exit(1));
  });
}
`;

function fixture(t, { url, holdStatus = false, holdFirstStatus = false, impl, bundledClaude } = {}) {
  const root = mkdtempSync(join(tmpdir(), 'agent-login-'));
  if (holdStatus) writeFileSync(join(root, 'hold-status'), '');
  if (holdFirstStatus) writeFileSync(join(root, 'hold-first-status'), '');
  const bin = join(root, 'bin');
  mkdirSync(bin);
  if (process.platform === 'win32') {
    const entry = join(bin, 'node_modules', '@openai', 'codex', 'bin');
    mkdirSync(entry, { recursive: true });
    writeFileSync(join(entry, 'codex.js'), FAKE);
    writeFileSync(join(bin, 'codex.cmd'), '@exit /b 95\r\n');
  } else writeFileSync(join(bin, 'codex'), `#!${process.execPath}\n${FAKE}`, { mode: 0o755 });
  // Claude Code from npm: a shim over its JS entry on Windows.
  if (process.platform === 'win32') {
    const entry = join(bin, 'node_modules', '@anthropic-ai', 'claude-code');
    mkdirSync(entry, { recursive: true });
    writeFileSync(join(entry, 'cli.js'), FAKE_CLAUDE);
    writeFileSync(join(bin, 'claude.cmd'), '@exit /b 95\r\n');
  } else writeFileSync(join(bin, 'claude'), `#!${process.execPath}\n${FAKE_CLAUDE}`, { mode: 0o755 });
  // agy is a native binary: on Windows an `agy.exe` link to the script stands in for it.
  let agy = true;
  if (process.platform === 'win32') {
    writeFileSync(join(root, 'agy.cjs'), FAKE_AGY);
    try { symlinkSync(join(root, 'agy.cjs'), join(bin, 'agy.exe')); } catch { agy = false; }
  } else writeFileSync(join(bin, 'agy'), `#!${process.execPath}\n${FAKE_AGY}`, { mode: 0o755 });
  const saved = { PATH: process.env.PATH, FAKE_CODEX_ROOT: process.env.FAKE_CODEX_ROOT, FAKE_CODEX_URL: process.env.FAKE_CODEX_URL,
    FAKE_AGY_ROOT: process.env.FAKE_AGY_ROOT, FAKE_AGY_URL: process.env.FAKE_AGY_URL,
    FAKE_CLAUDE_ROOT: process.env.FAKE_CLAUDE_ROOT, FAKE_CLAUDE_URL: process.env.FAKE_CLAUDE_URL, OPENAI_API_KEY: process.env.OPENAI_API_KEY, CODEX_API_KEY: process.env.CODEX_API_KEY };
  Object.assign(process.env, { PATH: bin, FAKE_CODEX_ROOT: root, FAKE_AGY_ROOT: root, FAKE_CLAUDE_ROOT: root });
  delete process.env.FAKE_AGY_URL;
  delete process.env.FAKE_CLAUDE_URL;
  if (url) process.env.FAKE_CODEX_URL = url;
  delete process.env.OPENAI_API_KEY;
  delete process.env.CODEX_API_KEY;
  const completed = [];
  const login = impl
    ? new impl.Hub({ dataRoot: join(root, 'host'), load: async () => { throw new Error('host login must not load an agent'); } })
    : new AgentLogin({ onComplete: id => completed.push(id), bundledClaude });
  t.after(async () => {
    await login.dispose();
    for (const [name, value] of Object.entries(saved)) {
      if (value === undefined) delete process.env[name];
      else process.env[name] = value;
    }
    rmSync(root, { recursive: true, force: true });
  });
  // Windows without symlink rights cannot run the fake agy.
  const needsAgy = () => { if (!agy) t.skip('no symlink for the fake agy.exe'); return agy; };
  return { root, login, completed, auth: impl?.commands(login).auth, needsAgy,
    calls: () => existsSync(join(root, 'calls')) ? readFileSync(join(root, 'calls'), 'utf8').trim().split('\n').map(JSON.parse) : [],
    finish: () => writeFileSync(join(root, 'finish'), '') };
}

async function until(read, done) {
  for (let i = 0; i < 300; i++) {
    const value = await read();
    if (done(value)) return value;
    await delay(20);
  }
  assert.fail('the fake CLI did not get there');
}

async function appeared(root, name) {
  const changes = watch(root);
  const signal = AbortSignal.timeout(5000);
  try {
    while (!existsSync(join(root, name))) await once(changes, 'change', { signal });
  } finally { changes.close(); }
}

test('Codex signs in with a device code before any session', async t => {
  const { root, login, completed, finish } = fixture(t);
  assert.equal((await login.auth('codex', 'status')).auth, 'missing');
  const started = await login.auth('codex', 'login');
  assert.equal(started.state, 'starting');
  await assert.rejects(login.auth('codex', 'login'), { code: 'auth-busy' });
  const waiting = await until(() => login.auth('codex', 'status', started.loginId), view => view.state !== 'starting');
  assert.deepEqual([waiting.state, waiting.url, waiting.code], ['waiting', 'https://auth.openai.com/codex/device', 'ABCD-1234']);
  finish();
  const done = await until(() => login.auth('codex', 'status', started.loginId), view => view.state !== 'waiting');
  assert.equal(done.state, 'completed');
  assert.equal(done.code, undefined);
  assert.deepEqual(completed, ['codex']);
  assert.ok(existsSync(join(root, 'signed-in')));
  assert.equal((await login.auth('codex', 'status')).auth, 'ok');
  await assert.rejects(login.auth('codex', 'login'), { code: 'auth-already-signed-in' });
});

test('a login is cancelled only by its own id', async t => {
  const { login } = fixture(t);
  const started = await login.auth('codex', 'login');
  await assert.rejects(login.auth('codex', 'cancel', 'someone-else'), { code: 'auth-flow-not-found' });
  assert.equal((await login.auth('codex', 'cancel', started.loginId)).state, 'cancelled');
  const again = await login.auth('codex', 'login');
  assert.notEqual(again.loginId, started.loginId);
});

test('dispose waits out a pending sign-in check, and no device login starts after it', async t => {
  const { root, login, completed } = fixture(t, { holdStatus: true });
  let settled = false;
  const outcome = login.auth('codex', 'login').then(() => 'started', error => error.code).finally(() => { settled = true; });
  try {
    await appeared(root, 'status-ready');
    const pid = Number(readFileSync(join(root, 'status-ready'), 'utf8'));
    await login.dispose();
    assert.equal(settled, true);
    assert.throws(() => process.kill(pid, 0), { code: 'ESRCH' });
  } finally {
    writeFileSync(join(root, 'release-status'), '');
  }
  assert.equal(await outcome, 'disposed');
  assert.equal(existsSync(join(root, 'device-started')), false);
  assert.deepEqual(completed, []);
});

test('a device link other than the official page is never shown', async t => {
  const { login } = fixture(t, { url: 'https://example.com/codex/device' });
  const started = await login.auth('codex', 'login');
  const done = await until(() => login.auth('codex', 'status', started.loginId), view => view.state !== 'starting');
  assert.deepEqual([done.state, done.error, done.url], ['failed', 'auth-output-unsupported', undefined]);
});

test('a key in the environment counts as signed in; no CLI is not installed', async t => {
  const { login } = fixture(t);
  process.env.OPENAI_API_KEY = 'sk-test';
  assert.equal((await login.auth('codex', 'status')).auth, 'ok');
  process.env.PATH = '';
  await assert.rejects(login.auth('codex', 'status'), { code: 'not-installed' });
});

test('agy signs in with a pasted Google code and reports its sign-in from login --status', async t => {
  const { root, login, completed, needsAgy } = fixture(t);
  if (!needsAgy()) return;
  assert.deepEqual(await login.auth('acp:agy', 'status'),
    { backend: 'acp:agy', method: 'paste-code', command: 'agy acp --login', login: true, auth: 'missing' });
  const waiting = await login.auth('acp:agy', 'login');
  assert.deepEqual([waiting.state, waiting.url, waiting.input, 'code' in waiting], ['waiting', AGY_URL, 'code', false]);
  await assert.rejects(login.auth('acp:agy', 'login'), { code: 'auth-busy' });
  for (const code of ['', '  ', 'a\nb', 'x'.repeat(4096), 42]) {
    await assert.rejects(login.auth('acp:agy', 'submit', waiting.loginId, false, code), { code: 'bad-request' });
  }
  await assert.rejects(login.auth('acp:agy', 'submit', 'someone-else', false, AGY_CODE), { code: 'auth-flow-not-found' });
  const done = await login.auth('acp:agy', 'submit', waiting.loginId, false, `  ${AGY_CODE}\n`);
  assert.deepEqual([done.state, done.url, done.input, done.tail], ['completed', undefined, undefined, undefined]);
  assert.deepEqual(completed, ['acp:agy']);
  assert.equal((await login.auth('acp:agy', 'status')).auth, 'ok');
  assert.ok(existsSync(join(root, 'agy-signed-in')));
});

test('a wrong agy code fails with agy\'s cleaned last lines, without the code', async t => {
  const { login, completed, needsAgy } = fixture(t);
  if (!needsAgy()) return;
  const waiting = await login.auth('acp:agy', 'login');
  const failed = await login.auth('acp:agy', 'submit', waiting.loginId, false, 'https://antigravity.google/oauth-callback?code=4%2Fwrong&state=s');
  assert.deepEqual([failed.state, failed.error], ['failed', 'auth-command-failed']);
  assert.equal(failed.tail.at(-1), 'Error: invalid authorization code [redacted]');
  assert.ok(failed.tail.some(line => line.trim() === 'https://accounts.google.com'));
  assert.ok(!JSON.stringify(failed).includes('wrong'));
  assert.deepEqual(completed, []);
  assert.equal((await login.auth('acp:agy', 'submit', waiting.loginId, false, AGY_CODE)).state, 'failed');
});

test('agy\'s link must be Google\'s sign-in page', async t => {
  const { login, needsAgy } = fixture(t);
  if (!needsAgy()) return;
  process.env.FAKE_AGY_URL = 'https://example.com/o/oauth2/auth';
  const done = await login.auth('acp:agy', 'login');
  assert.deepEqual([done.state, done.error, done.url], ['failed', 'auth-output-unsupported', undefined]);
});

test('Claude Code signs in with a pasted code and reports its sign-in from auth status', async t => {
  const { login, completed } = fixture(t);
  assert.deepEqual(await login.auth('claude', 'status'),
    { backend: 'claude', method: 'paste-code', command: 'claude auth login', login: true, auth: 'missing' });
  const waiting = await login.auth('claude', 'login');
  assert.deepEqual([waiting.state, waiting.url, waiting.input], ['waiting', CLAUDE_URL, 'code']);
  const done = await login.auth('claude', 'submit', waiting.loginId, false, CLAUDE_CODE);
  assert.deepEqual([done.state, done.url, done.tail], ['completed', undefined, undefined]);
  assert.deepEqual(completed, ['claude']);
  assert.equal((await login.auth('claude', 'status')).auth, 'ok');
});

test('a wrong Claude code fails with its last line; its link must be Claude\'s own page', async t => {
  const { login, completed } = fixture(t);
  const waiting = await login.auth('claude', 'login');
  const failed = await login.auth('claude', 'submit', waiting.loginId, false, 'wrong#state');
  // Its error follows the prompt on the same line, as the real CLI's does.
  assert.deepEqual([failed.state, failed.error, failed.tail.at(-1)],
    ['failed', 'auth-command-failed', 'Paste code here if prompted > Login failed: Request failed with status code 400']);
  assert.deepEqual(completed, []);
  process.env.FAKE_CLAUDE_URL = 'https://claude.com.example.net/oauth/authorize';
  const refused = await login.auth('claude', 'login');
  assert.deepEqual([refused.state, refused.error, refused.url], ['failed', 'auth-output-unsupported', undefined]);
});

test('a host with no claude of its own signs in with the runtime its SDK carries', { skip: process.platform === 'win32' }, async t => {
  const dataRoot = mkdtempSync(join(tmpdir(), 'agent-login-sdk-'));
  t.after(() => rmSync(dataRoot, { recursive: true, force: true }));
  const carried = join(dataRoot, 'claude-sdk', 'node_modules', '@anthropic-ai', `claude-agent-sdk-${process.platform}-${process.arch}`);
  assert.equal(bundledClaude(dataRoot), undefined);
  const { root, login } = fixture(t, { bundledClaude: () => bundledClaude(dataRoot) });
  rmSync(join(root, 'bin', 'claude'));
  await assert.rejects(login.auth('claude', 'status'), { code: 'not-installed' });
  mkdirSync(carried, { recursive: true });
  writeFileSync(join(carried, 'claude'), `#!${process.execPath}\n${FAKE_CLAUDE}`, { mode: 0o755 });
  assert.equal((await login.auth('claude', 'status')).auth, 'missing');
});

// Both transport command entry points exercise their own Hub and login copy.
for (const [name, Hub, commands] of [['host', HostHub, hostCommands], ['bridge', BridgeHub, bridgeCommands]]) {
  const impl = { Hub, commands };

  test(`${name}: dispose waits for an independent status CLI to close`, async t => {
    const { root, login, auth } = fixture(t, { impl, holdStatus: true });
    let settled = false;
    const checking = auth({ backend: 'codex', action: 'status' }).finally(() => { settled = true; });
    try {
      await appeared(root, 'status-ready');
      const pid = Number(readFileSync(join(root, 'status-ready'), 'utf8'));
      await login.dispose();
      assert.equal(settled, true);
      assert.throws(() => process.kill(pid, 0), { code: 'ESRCH' });
    } finally {
      writeFileSync(join(root, 'release-status'), '');
      await checking;
    }
  });

  test(`${name}: Claude Code takes a pasted code through the channel`, async t => {
    const { auth } = fixture(t, { impl });
    assert.deepEqual(await auth({ backend: 'claude', action: 'status' }),
      { backend: 'claude', auth: 'missing', method: 'paste-code', command: 'claude auth login', login: true });
    const waiting = await auth({ backend: 'claude', action: 'login' });
    assert.equal((await auth({ backend: 'claude', action: 'submit', loginId: waiting.loginId, code: CLAUDE_CODE })).state, 'completed');
    assert.equal((await auth({ backend: 'claude', action: 'status' })).auth, 'ok');
  });

  test(`${name}: a reopened panel recovers and cancels its waiting login without another status CLI`, async t => {
    const { auth, calls } = fixture(t, { impl });
    const started = await auth({ backend: 'codex', action: 'login' });
    await until(() => auth({ backend: 'codex', action: 'status', loginId: started.loginId }), value => value.state === 'waiting');
    const recovered = await auth({ backend: 'codex', action: 'status' });
    assert.deepEqual([recovered.loginId, recovered.state, recovered.url, recovered.code],
      [started.loginId, 'waiting', 'https://auth.openai.com/codex/device', 'ABCD-1234']);
    assert.equal(calls().filter(([, flag]) => flag === 'status').length, 1);
    assert.equal((await auth({ backend: 'codex', action: 'cancel', loginId: recovered.loginId })).state, 'cancelled');
  });

  test(`${name}: a recovered starting login can cancel and wait for its held check`, async t => {
    const { root, login, auth } = fixture(t, { impl, holdStatus: true });
    const starting = auth({ backend: 'codex', action: 'login' });
    starting.catch(() => {});
    await appeared(root, 'status-ready');
    const pid = Number(readFileSync(join(root, 'status-ready'), 'utf8'));
    const status = auth({ backend: 'codex', action: 'status' });
    let timer;
    try {
      const recovered = await Promise.race([status, new Promise((_, reject) => {
        timer = setTimeout(() => reject(new Error('recovery waited for a new held CLI check')), 5000);
      })]);
      assert.equal(recovered.state, 'starting');
      assert.equal((await auth({ backend: 'codex', action: 'cancel', loginId: recovered.loginId })).state, 'cancelled');
      assert.equal((await starting).state, 'cancelled');
      assert.throws(() => process.kill(pid, 0), { code: 'ESRCH' });
      assert.equal(existsSync(join(root, 'device-started')), false);
    } finally {
      clearTimeout(timer);
      writeFileSync(join(root, 'release-status'), '');
      await Promise.allSettled([starting, status]);
      await login.dispose();
    }
  });

  test(`${name}: an earlier status check still recovers a login started while it waited`, async t => {
    const { root, auth } = fixture(t, { impl, holdFirstStatus: true });
    const status = auth({ backend: 'codex', action: 'status' });
    try {
      await appeared(root, 'status-ready');
      const started = await auth({ backend: 'codex', action: 'login' });
      await until(() => auth({ backend: 'codex', action: 'status', loginId: started.loginId }), value => value.state === 'waiting');
      writeFileSync(join(root, 'release-status'), '');
      const recovered = await status;
      assert.deepEqual([recovered.loginId, recovered.state, recovered.code], [started.loginId, 'waiting', 'ABCD-1234']);
      await auth({ backend: 'codex', action: 'cancel', loginId: recovered.loginId });
    } finally {
      writeFileSync(join(root, 'release-status'), '');
      await status;
    }
  });

  test(`${name}: only force true logs out before starting a replacement device login`, async t => {
    const { root, auth, calls } = fixture(t, { impl });
    writeFileSync(join(root, 'signed-in'), 'existing account');
    for (const force of [undefined, false, 'true']) {
      await assert.rejects(auth({ backend: 'codex', action: 'login', force }), { code: 'auth-already-signed-in' });
    }
    const started = await auth({ backend: 'codex', action: 'login', force: true });
    await until(() => auth({ backend: 'codex', action: 'status', loginId: started.loginId }), value => value.state === 'waiting');
    assert.equal(existsSync(join(root, 'signed-in')), false);
    assert.deepEqual(calls().filter(([command, flag]) => command === 'logout' || flag === '--device-auth'),
      [['logout', null], ['login', '--device-auth']]);
  });

  test(`${name}: a forced login checks for an available command before changing credentials`, async t => {
    const { root, auth, calls } = fixture(t, { impl });
    writeFileSync(join(root, 'signed-in'), 'existing account');
    process.env.OPENAI_API_KEY = 'sk-fixture-key';
    const bin = process.env.PATH;
    process.env.PATH = '';
    await assert.rejects(auth({ backend: 'codex', action: 'login', force: true }), { code: 'not-installed' });
    if (process.platform !== 'win32') {
      process.env.PATH = bin;
      chmodSync(join(bin, 'codex'), 0o644);
      await assert.rejects(auth({ backend: 'codex', action: 'login', force: true }), { code: 'not-installed' });
    }
    assert.deepEqual(calls(), []);
  });

  for (const stop of ['cancel', 'dispose']) test(`${name}: ${stop} waits for a forced logout and prevents its device flow`, async t => {
    const { root, login, auth } = fixture(t, { impl });
    writeFileSync(join(root, 'signed-in'), 'existing account');
    writeFileSync(join(root, 'hold-logout'), '');
    let outcome;
    const starting = auth({ backend: 'codex', action: 'login', force: true }).then(
      value => { outcome = { value }; }, error => { outcome = { error }; },
    );
    try {
      await until(() => existsSync(join(root, 'logout-ready')) || outcome, Boolean);
      if (outcome) throw outcome.error ?? new Error('login finished before the held logout');
      const pid = Number(readFileSync(join(root, 'logout-ready'), 'utf8'));
      if (stop === 'cancel') {
        const current = await auth({ backend: 'codex', action: 'status' });
        assert.equal((await auth({ backend: 'codex', action: 'cancel', loginId: current.loginId })).state, 'cancelled');
        await starting;
        assert.equal(outcome.value.state, 'cancelled');
      } else {
        await login.dispose();
        assert.equal(outcome?.error.code, 'disposed');
      }
      assert.throws(() => process.kill(pid, 0), { code: 'ESRCH' });
      assert.equal(existsSync(join(root, 'device-started')), false);
    } finally {
      writeFileSync(join(root, 'release-logout'), '');
      await starting;
      await login.dispose();
    }
  });

  test(`${name}: a failed device login keeps its error tail without the recognized one-time code`, async t => {
    const { root, auth } = fixture(t, { impl });
    const started = await auth({ backend: 'codex', action: 'login' });
    const waiting = await until(() => auth({ backend: 'codex', action: 'status', loginId: started.loginId }), value => value.state === 'waiting');
    assert.equal(waiting.code, 'ABCD-1234');
    writeFileSync(join(root, 'fail-device'), 'device authorization request failed\n');
    const failed = await until(() => auth({ backend: 'codex', action: 'status', loginId: started.loginId }), value => value.state !== 'waiting');
    assert.deepEqual([failed.state, failed.error, failed.code], ['failed', 'auth-command-failed', undefined]);
    assert.equal(failed.tail.at(-1), 'device authorization request failed');
    assert.equal(failed.tail.some(line => line.includes(waiting.code)), false);
    assert.ok(failed.tail.some(line => line.includes('[redacted]')));
  });

  test(`${name}: a nonzero device exit reports its last lines, including output after its challenge`, async t => {
    const { root, auth } = fixture(t, { impl });
    const started = await auth({ backend: 'codex', action: 'login' });
    await until(() => auth({ backend: 'codex', action: 'status', loginId: started.loginId }), value => value.state === 'waiting');
    const lines = Array.from({ length: 25 }, (_, i) => `earlier line ${i}`);
    lines.push('x'.repeat(5000), 'final failure detail');
    writeFileSync(join(root, 'fail-device'), lines.join('\n') + '\n');
    const failed = await until(() => auth({ backend: 'codex', action: 'status', loginId: started.loginId }), value => value.state !== 'waiting');
    assert.equal(failed.state, 'failed');
    assert.equal(failed.error, 'auth-command-failed');
    assert.equal(failed.tail.length, 20);
    assert.equal(failed.tail[0], 'earlier line 7');
    assert.equal(failed.tail.at(-1), 'final failure detail');
    assert.equal(failed.tail.at(-2), 'x'.repeat(5000));
  });

  test(`${name}: a failed logout reports its cleaned reason without starting a device flow`, async t => {
    const { root, auth } = fixture(t, { impl });
    writeFileSync(join(root, 'signed-in'), 'existing account');
    writeFileSync(join(root, 'fail-logout'), 'api_key=sk-fixture-secret\nlogout storage is unavailable\n');
    const failed = await auth({ backend: 'codex', action: 'login', force: true });
    assert.deepEqual([failed.state, failed.error, failed.tail],
      ['failed', 'auth-command-failed', ['api_key=[redacted]', 'logout storage is unavailable']]);
    assert.equal(existsSync(join(root, 'device-started')), false);
  });

  test(`${name}: a directory in PATH does not hide a later Codex command`, async t => {
    const { root, auth } = fixture(t, { impl });
    const first = join(root, 'first');
    mkdirSync(join(first, process.platform === 'win32' ? 'codex.exe' : 'codex'), { recursive: true });
    process.env.PATH = `${first}${delimiter}${process.env.PATH}`;
    assert.equal((await auth({ backend: 'codex', action: 'status' })).auth, 'missing');
  });

  test(`${name}: agy takes a pasted callback URL through the channel`, async t => {
    const { root, auth, needsAgy } = fixture(t, { impl });
    if (!needsAgy()) return;
    assert.equal((await auth({ backend: 'acp:agy', action: 'status' })).auth, 'missing');
    const waiting = await auth({ backend: 'acp:agy', action: 'login' });
    assert.deepEqual([waiting.state, waiting.url, waiting.input], ['waiting', AGY_URL, 'code']);
    const recovered = await auth({ backend: 'acp:agy', action: 'status' });
    assert.deepEqual([recovered.loginId, recovered.state, recovered.url, recovered.auth], [waiting.loginId, 'waiting', AGY_URL, 'unknown']);
    await assert.rejects(auth({ backend: 'acp:agy', action: 'submit', loginId: waiting.loginId }), { code: 'bad-request' });
    const done = await auth({ backend: 'acp:agy', action: 'submit', loginId: waiting.loginId,
      code: `https://antigravity.google/oauth-callback?code=${encodeURIComponent(AGY_CODE)}&state=s` });
    assert.equal(done.state, 'completed');
    assert.ok(existsSync(join(root, 'agy-signed-in')));
    assert.equal((await auth({ backend: 'acp:agy', action: 'status' })).auth, 'ok');
  });

  test(`${name}: a wrong agy code fails with its tail`, async t => {
    const { auth, needsAgy } = fixture(t, { impl });
    if (!needsAgy()) return;
    const waiting = await auth({ backend: 'acp:agy', action: 'login' });
    const failed = await auth({ backend: 'acp:agy', action: 'submit', loginId: waiting.loginId, code: '4/0Awrong' });
    assert.deepEqual([failed.state, failed.error, failed.tail.at(-1)], ['failed', 'auth-command-failed', 'Error: invalid authorization code [redacted]']);
  });

  for (const stop of ['cancel', 'dispose']) test(`${name}: ${stop} ends a waiting agy login and its process`, async t => {
    const { root, login, auth, needsAgy } = fixture(t, { impl });
    if (!needsAgy()) return;
    const waiting = await auth({ backend: 'acp:agy', action: 'login' });
    const pid = Number(readFileSync(join(root, 'agy-ready'), 'utf8'));
    if (stop === 'cancel') {
      assert.equal((await auth({ backend: 'acp:agy', action: 'cancel', loginId: waiting.loginId })).state, 'cancelled');
      await assert.rejects(auth({ backend: 'acp:agy', action: 'submit', loginId: 'gone', code: AGY_CODE }), { code: 'auth-flow-not-found' });
      assert.equal((await auth({ backend: 'acp:agy', action: 'submit', loginId: waiting.loginId, code: AGY_CODE })).state, 'cancelled');
    } else await login.dispose();
    assert.throws(() => process.kill(pid, 0), { code: 'ESRCH' });
    assert.equal(existsSync(join(root, 'agy-signed-in')), false);
  });

  test(`${name}: a JavaScript symlink still runs through Node`, { skip: process.platform === 'win32' }, async t => {
    const { root, auth } = fixture(t, { impl });
    const entry = join(root, 'codex.cjs'), command = join(root, 'bin', 'codex');
    writeFileSync(entry, FAKE, { mode: 0o755 });
    rmSync(command);
    symlinkSync(entry, command);
    assert.equal((await auth({ backend: 'codex', action: 'status' })).auth, 'missing');
  });
}
