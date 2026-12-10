import { execFileSync, spawnSync } from 'node:child_process';
import { existsSync, mkdtempSync, readFileSync, readdirSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { basename, dirname, join } from 'node:path';
import { fileURLToPath } from 'node:url';
import { afterEach, describe, expect, it } from 'vitest';
import { parseJsonc } from '../scripts/workshop-e2e-support.mjs';

const worker = fileURLToPath(new URL('..', import.meta.url));
const cli = fileURLToPath(new URL('../scripts/wrangler-config.mjs', import.meta.url));
const directories: string[] = [];
const original = {
  name: 'local-config-test', account_id: '1'.repeat(32), main: 'src/index.ts',
  routes: [{ pattern: 'first.example', custom_domain: true }, { pattern: 'second.example', custom_domain: true }],
  build: { command: 'node scripts/build-site.mjs' }, assets: { directory: './public', binding: 'ASSETS' },
  kv_namespaces: [{ binding: 'OTHER', id: '2'.repeat(32) }, { binding: 'QUOTA', id: '3'.repeat(32), preview_id: '4'.repeat(32) }],
  durable_objects: { bindings: [{ name: 'BLIND_MAILBOX', class_name: 'BlindMailbox' }] },
  migrations: [{ tag: 'v5', new_sqlite_classes: ['BlindMailbox', 'FishMailQuota'] }],
  analytics_engine_datasets: [{ binding: 'USAGE_V4', dataset: 'local_usage_v4' }],
  vars: { WINDOWS_PATH: 'C:\\Users\\名字\\folder with spaces\\,}file', URL: 'https://example.test/a/*literal*/,]' },
};

function fixture() {
  const directory = mkdtempSync(join(tmpdir(), 'wrangler config '));
  directories.push(directory);
  const config = join(directory, 'wrangler.jsonc');
  const source = '// Windows line endings\r\n' + JSON.stringify(original, null, 2).replace(/\n/g, '\r\n');
  writeFileSync(config, source);
  // The direct Node entry must work without a shell, jq, python, or mktemp on PATH.
  const env = { ...process.env, PATH: '', CF_ACCOUNT_ID: '', CF_KV_QUOTA_ID: '', ANALYTICS: '',
    CF_ACCOUNT_ID_FILE: join(directory, 'missing-account'), CF_KV_QUOTA_ID_FILE: join(directory, 'missing-quota') };
  return { directory, config, source, env };
}

function generate(f: ReturnType<typeof fixture>, extra: Record<string, string> = {}, args: string[] = ['--config', f.config]) {
  const output = execFileSync(process.execPath, [cli, ...args], { cwd: f.directory, env: { ...f.env, ...extra }, encoding: 'utf8' });
  const path = output.trim();
  expect(dirname(path)).toBe(f.directory);
  expect(basename(path)).toMatch(/^\.wrangler-[\w-]+\.json$/);
  expect(readFileSync(f.config, 'utf8')).toBe(f.source);
  return { path, value: JSON.parse(readFileSync(path, 'utf8')) };
}

afterEach(() => { for (const path of directories.splice(0)) rmSync(path, { recursive: true, force: true }); });

describe('shared JSONC parser', () => {
  it('keeps escaped Windows paths and comma/comment-like strings with CRLF and block comments', () => {
    const source = '{/* config */\r\n"value":' + JSON.stringify(original.vars) + ', // retain string bytes\r\n"list":[1,],}';
    expect(parseJsonc(source)).toEqual({ value: original.vars, list: [1] });
  });

  it('does not turn comment-separated tokens into one valid token', () => {
    for (const source of ['[1/* gap */2]', '[tru/* gap */e]', '{"a":1 2}']) {
      expect(() => parseJsonc(source)).toThrow();
    }
  });
});

describe('Node Wrangler configuration', () => {
  it('uses environment IDs and preserves every other field, including both routes and bindings', () => {
    const f = fixture();
    writeFileSync(f.env.CF_ACCOUNT_ID_FILE, '5'.repeat(32));
    writeFileSync(f.env.CF_KV_QUOTA_ID_FILE, '6'.repeat(32));
    const result = generate(f, { CF_ACCOUNT_ID: '7'.repeat(32), CF_KV_QUOTA_ID: '8'.repeat(32) }).value;
    expect(result).toEqual({ ...original, account_id: '7'.repeat(32), kv_namespaces: [original.kv_namespaces[0],
      { ...original.kv_namespaces[1], id: '8'.repeat(32) }] });
  });

  it('reads external files with spaces in their paths and strips CRLF and other whitespace', () => {
    const f = fixture(), account = join(f.directory, 'account id.txt'), quota = join(f.directory, 'quota id.txt');
    writeFileSync(account, ' \t' + '9'.repeat(16) + '\r\n' + '9'.repeat(16) + '\r\n');
    writeFileSync(quota, '\n' + 'a'.repeat(32) + ' \t\r\n');
    const result = generate(f, { CF_ACCOUNT_ID_FILE: account, CF_KV_QUOTA_ID_FILE: quota }).value;
    expect(result.account_id).toBe('9'.repeat(32));
    expect(result.kv_namespaces[1].id).toBe('a'.repeat(32));
  });

  it('falls back to the config when environment values are empty and files are missing', () => {
    expect(generate(fixture()).value).toEqual(original);
  });

  it('retains the legacy readable-empty-file priority over config values', () => {
    const f = fixture();
    writeFileSync(f.env.CF_ACCOUNT_ID_FILE, ' \r\n');
    writeFileSync(f.env.CF_KV_QUOTA_ID_FILE, '');
    const result = generate(f).value;
    expect(result.account_id).toBe('');
    expect(result.kv_namespaces[1].id).toBe('');
  });

  it('keeps nonempty environment values verbatim, as the shell helper does', () => {
    const result = generate(fixture(), { CF_ACCOUNT_ID: ' account ', CF_KV_QUOTA_ID: ' quota ' }).value;
    expect(result.account_id).toBe(' account ');
    expect(result.kv_namespaces[1].id).toBe(' quota ');
  });

  it('removes only analytics datasets for ANALYTICS=0', () => {
    const { analytics_engine_datasets: _, ...expected } = original;
    expect(generate(fixture(), { ANALYTICS: '0' }).value).toEqual(expected);
  });

  it.each(['', '1', 'false', '00'])('keeps analytics for ANALYTICS=%j', analytics => {
    expect(generate(fixture(), { ANALYTICS: analytics }).value).toEqual(original);
  });

  it.each(['', 'first.example', 'second.example', 'chosen.example'])('preserves the explicit legacy HOST=%j rule', host => {
    const f = fixture(), result = generate(f, {}, ['--config', f.config, '--host', host]).value;
    expect(result).toEqual({ ...original, routes: !host || host === 'first.example' ? original.routes : [{ pattern: host, custom_domain: true }] });
  });

  it('uses wrangler.jsonc in the current directory by default and creates distinct outputs', () => {
    const f = fixture(), first = generate(f, {}, []), second = generate(f, {}, []);
    expect(first.value).toEqual(original);
    expect(second.value).toEqual(original);
    expect(first.path).not.toBe(second.path);
  });

  it('rejects invalid JSON before creating an output file', () => {
    const f = fixture();
    writeFileSync(f.config, '{"name":"broken"');
    const result = spawnSync(process.execPath, [cli, '--config', f.config], { cwd: f.directory, env: f.env, encoding: 'utf8' });
    expect(result.status).not.toBe(0);
    expect(result.stdout).toBe('');
    expect(readdirSync(f.directory)).toEqual(['wrangler.jsonc']);
  });

  it.skipIf(process.platform === 'win32')('passes source-time ID overrides from the existing shell caller and cleans up on exit', () => {
    const f = fixture();
    const output = execFileSync('bash', ['-c', 'set -e\nsource "$1"\nACCOUNT="$2"\nKV_ID="$3"\nANALYTICS=0\nwrangler_config\nprintf "%s\\n" "$WRANGLER_CONFIG"\n"$4" -e \'process.stdout.write(require("node:fs").readFileSync(process.argv[1], "utf8"))\' "$WRANGLER_CONFIG"',
      'config-test', join(worker, 'scripts/cloudflare.sh'), 'b'.repeat(32), 'c'.repeat(32), process.execPath],
    { cwd: worker, env: { ...f.env, PATH: process.env.PATH, CF_ACCOUNT_ID: 'd'.repeat(32), CF_KV_QUOTA_ID: 'e'.repeat(32) }, encoding: 'utf8' });
    const newline = output.indexOf('\n'), path = output.slice(0, newline), result = JSON.parse(output.slice(newline + 1));
    expect(result.account_id).toBe('b'.repeat(32));
    expect(result.kv_namespaces.find((entry: { binding: string }) => entry.binding === 'QUOTA').id).toBe('c'.repeat(32));
    expect(result.routes).toEqual([{ pattern: 'go.chimneys.ai', custom_domain: true }, { pattern: 'go.dshtui.com', custom_domain: true }]);
    expect(result).not.toHaveProperty('analytics_engine_datasets');
    expect(existsSync(path)).toBe(false);
  });
});
