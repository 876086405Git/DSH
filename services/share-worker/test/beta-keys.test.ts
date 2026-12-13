// Exercise the complete CLI with synthetic credentials and a local Wrangler
// stand-in. Generator failure must happen before an existing secret is opened.
import { createHash } from 'node:crypto';
import { spawnSync } from 'node:child_process';
import { copyFileSync, existsSync, mkdirSync, mkdtempSync, readFileSync, readdirSync, rmSync, statSync, symlinkSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { isAbsolute, join, resolve } from 'node:path';
import { afterEach, describe, expect, it } from 'vitest';

const worker = resolve(__dirname, '..');
const directories: string[] = [];
const previous = 'A'.repeat(43);
const commands = ['bash', 'python3', 'cat', 'dirname', 'mkdir', 'chmod', 'stat', 'uname', 'rm', 'date'];
const clean = Object.fromEntries(Object.entries(process.env).filter(([name]) =>
  ['PATH', 'HOME', 'SystemRoot', 'WINDIR'].includes(name)));

function fixture(generator: 'real' | 'missing' | 'failed' = 'real', existing = false) {
  const located = spawnSync('bash', ['--noprofile', '--norc', '-c',
    'for cmd in ' + commands.join(' ') + '; do type -P "$cmd" || exit 1; done'],
  { env: clean, encoding: 'utf8', timeout: 5_000 });
  const paths = (located.stdout ?? '').trim().split(/\r?\n/);
  if (located.error || located.status !== 0 || paths.length !== commands.length ||
      paths.some(path => !isAbsolute(path) || !existsSync(path))) {
    throw new Error('Bash, Python and the beta CLI filesystem commands are required');
  }
  const directory = mkdtempSync(join(tmpdir(), 'dshgo-beta-keys-'));
  directories.push(directory);
  const bin = join(directory, 'bin'), localWorker = join(directory, 'worker');
  mkdirSync(bin); mkdirSync(join(localWorker, 'scripts'), { recursive: true });
  for (const name of ['beta-keys.sh', 'cloudflare.sh', 'wrangler-config.mjs', 'jsonc.mjs']) {
    copyFileSync(join(worker, 'scripts', name), join(localWorker, 'scripts', name));
  }
  copyFileSync(join(worker, 'wrangler.jsonc'), join(localWorker, 'wrangler.jsonc'));
  commands.forEach((name, i) => {
    if (name !== 'python3' || generator === 'real') symlinkSync(paths[i]!, join(bin, name));
  });
  symlinkSync(process.execPath, join(bin, 'node'));
  if (generator === 'failed') {
    writeFileSync(join(bin, 'python3'), '#!/usr/bin/env bash\nprintf partial-generated-value\nexit 23\n', { mode: 0o755 });
  }
  writeFileSync(join(bin, 'npx'), [
    '#!/usr/bin/env node',
    'const fs = require("node:fs"), args = process.argv.slice(2);',
    'if (args[0] !== "wrangler") process.exit(97);',
    'fs.writeFileSync(process.env.TEST_CALL, JSON.stringify(args));',
    'if (args.slice(1, 4).join(" ") === "secret put BETA_SECRET")',
    '  fs.writeFileSync(process.env.TEST_UPLOAD, fs.readFileSync(0), { mode: 0o600 });',
    'else if (args.slice(1, 4).join(" ") !== "kv key put") process.exit(97);',
  ].join('\n'), { mode: 0o755 });
  const secret = join(directory, 'secret'), token = join(directory, 'channel');
  const call = join(directory, 'call.json'), upload = join(directory, 'uploaded');
  writeFileSync(join(directory, 'cf-token'), 'synthetic-cloudflare-token', { mode: 0o600 });
  if (existing) writeFileSync(secret, previous, { mode: 0o600 });
  const run = (args: string[]) => spawnSync(paths[0]!, ['--noprofile', '--norc',
    join(localWorker, 'scripts/beta-keys.sh'), ...args], {
    cwd: directory, encoding: 'utf8', timeout: 10_000, env: {
      ...clean, PATH: bin, CF_ACCOUNT_ID: '1'.repeat(32), CF_KV_QUOTA_ID: '2'.repeat(32),
      CF_ACCOUNT_ID_FILE: join(directory, 'missing-account'), CF_KV_QUOTA_ID_FILE: join(directory, 'missing-quota'),
      CF_TOKEN_FILE: join(directory, 'cf-token'), BETA_SECRET_FILE: secret, BETA_TOKEN_FILE: token,
      TEST_CALL: call, TEST_UPLOAD: upload,
    },
  });
  return { run, secret, token, call, upload, localWorker };
}

afterEach(() => { for (const path of directories.splice(0)) rmSync(path, { recursive: true, force: true }); });

describe.skipIf(process.platform === 'win32')('beta key generation', () => {
  it.each([['missing', 127], ['failed', 23]] as const)('preserves the old secret when Python is %s', (generator, status) => {
    const f = fixture(generator, true);
    const result = f.run(['init', '--rotate']);
    expect(result.error).toBeUndefined();
    expect(result.status, result.stderr).toBe(status);
    expect(readFileSync(f.secret, 'utf8')).toBe(previous);
    expect(statSync(f.secret).mode & 0o777).toBe(0o600);
    expect(existsSync(f.call)).toBe(false);
    expect(result.stdout + result.stderr).not.toContain(previous);
    expect(result.stdout + result.stderr).not.toContain('partial-generated-value');
    expect(readdirSync(f.localWorker).filter(name => name.startsWith('.wrangler-'))).toEqual([]);
  });

  it.each(['init', 'rotate', 'channel'] as const)('keeps %s generation private and registers the generated value', mode => {
    const f = fixture('real', mode === 'rotate');
    const result = f.run(mode === 'channel' ? ['channel-add', 'local-test'] : ['init', ...(mode === 'rotate' ? ['--rotate'] : [])]);
    expect(result.error).toBeUndefined();
    expect(result.status, result.stderr).toBe(0);
    const file = mode === 'channel' ? f.token : f.secret;
    const value = readFileSync(file, 'utf8');
    expect(value).toMatch(mode === 'channel' ? /^dshc_[A-Za-z0-9_-]{43}$/ : /^[A-Za-z0-9_-]{43}$/);
    expect(value).not.toBe(previous);
    expect(statSync(file).mode & 0o777).toBe(0o600);
    expect(result.stdout + result.stderr).not.toContain(value);
    const call = JSON.parse(readFileSync(f.call, 'utf8')) as string[];
    if (mode === 'channel') {
      expect(call.slice(0, 5)).toEqual(['wrangler', 'kv', 'key', 'put', 'beta:chan:' + createHash('sha256').update(value).digest('hex')]);
      expect(call).toContain('--remote');
      expect(call).not.toContain(value);
    } else {
      expect(call.slice(0, 4)).toEqual(['wrangler', 'secret', 'put', 'BETA_SECRET']);
      expect(readFileSync(f.upload, 'utf8')).toBe(value);
    }
    expect(readdirSync(f.localWorker).filter(name => name.startsWith('.wrangler-'))).toEqual([]);
  });
});
