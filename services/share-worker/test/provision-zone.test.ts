import { execFile, spawnSync } from 'node:child_process';
import { existsSync, mkdirSync, mkdtempSync, readFileSync, rmSync, symlinkSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { isAbsolute, join, resolve } from 'node:path';
import { expect, it } from 'vitest';

const worker = resolve(__dirname, '..');
const account = '0123456789abcdef0123456789abcdef';
const zone = 'b'.repeat(32), other = 'a'.repeat(32);
const token = 'dshc_' + 'A'.repeat(43);
const api = 'https://cloudflare.invalid/client/v4';

const curl = `#!/usr/bin/env bash
set -eu
deny() { printf '%s\\n' 'unexpected curl invocation' >>"$FAKE_CURL_UNKNOWN"; exit 97; }
[[ $# == 8 && "$1" == -sS && "$2" == -X && "$3" == GET && "$5" == -H && "$7" == -H ]] || deny
[[ "$6" == "Authorization: Bearer $TEST_TOKEN" && "$8" == 'Content-Type: application/json' ]] || deny
[[ "$4" == "$CF_API/"* ]] || deny
path=\${4#"$CF_API"}
printf 'GET %s\\n' "$path" >>"$FAKE_CURL_LOG"
case "$path" in
  "/zones?name=chimneys.ai") file=unfiltered.json ;;
  "/zones?name=chimneys.ai&account.id=$CF_ACCOUNT_ID") file=filtered.json ;;
  "/accounts/$CF_ACCOUNT_ID/workers/scripts"|"/accounts/$CF_ACCOUNT_ID/workers/domains?zone_id=$TEST_ZONE"|"/zones/$TEST_ZONE/workers/routes") file=empty.json ;;
  "/zones/$TEST_ZONE/dns_records?name=go.chimneys.ai"|"/zones/$TEST_ZONE/dns_records?name=s.chimneys.ai"|"/zones/$TEST_ZONE/dns_records?name=*.chimneys.ai") file=empty.json ;;
  "/accounts/$CF_ACCOUNT_ID/r2/buckets/dshgo-share") file=bucket.json ;;
  "/accounts/$CF_ACCOUNT_ID/storage/kv/namespaces?per_page=100"|"/accounts/$CF_ACCOUNT_ID/storage/kv/namespaces?per_page=100&page=1") file=kv.json ;;
  *) deny ;;
esac
cat "$TEST_RESPONSES/$file"
`;

it.each(['multiple accounts', 'wrong account response', 'single account'])(
  'looks up the configured account with %s', async scenario => {
    const clean = Object.fromEntries(Object.entries(process.env).filter(([name]) =>
      ['PATH', 'HOME', 'SystemRoot', 'WINDIR'].includes(name)));
    const commands = ['bash', 'jq', 'cat', 'dirname', 'basename'];
    const located = spawnSync('bash', ['--noprofile', '--norc', '-c',
      'for cmd in bash jq cat dirname basename; do type -P "$cmd" || exit 1; done'], {
      cwd: worker, env: clean, encoding: 'utf8', timeout: 5_000,
    });
    const paths = (located.stdout ?? '').trim().split(/\r?\n/);
    if (located.error || located.status !== 0 || paths.length !== commands.length
      || paths.some(path => !isAbsolute(path) || !existsSync(path))) {
      throw new Error('bash, jq, cat, dirname and basename are required');
    }
    const dir = mkdtempSync(join(tmpdir(), 'dshgo-provision-zone-'));
    try {
      const bin = join(dir, 'bin'), responses = join(dir, 'responses');
      mkdirSync(bin); mkdirSync(responses);
      commands.forEach((name, i) => symlinkSync(paths[i], join(bin, name)));
      for (const name of ['npx', 'wrangler', 'node', 'python3', 'openssl', 'rclone', 'gh', 'ossutil', 'coscli']) {
        symlinkSync(join(worker, 'test/publish-fakes/forbidden'), join(bin, name));
      }
      writeFileSync(join(bin, 'curl'), curl, { mode: 0o755 });
      writeFileSync(join(dir, 'token'), token, { mode: 0o600 });
      for (const name of ['curl.log', 'unknown.log', 'forbidden.log']) writeFileSync(join(dir, name), '');
      const response = (name: string, result: unknown) =>
        writeFileSync(join(responses, name + '.json'), JSON.stringify({ success: true, result }));
      const expected = { id: zone, name: 'chimneys.ai', account: { id: account } };
      const wrong = { id: other, name: 'chimneys.ai', account: { id: other } };
      response('unfiltered', scenario === 'multiple accounts' ? [wrong, expected]
        : scenario === 'wrong account response' ? [wrong] : [expected]);
      response('filtered', scenario === 'wrong account response' ? [wrong] : [expected]);
      response('empty', []);
      response('bucket', { name: 'dshgo-share' });
      response('kv', [{ id: account, title: 'dshgo-share-quota' }]);
      const result = await new Promise<{ code: number | null; signal: string | null; stdout: string; stderr: string }>(done => {
        execFile(paths[0], ['--noprofile', '--norc', join(worker, 'scripts/provision.sh'), 'check'], {
          cwd: worker, timeout: 10_000, killSignal: 'SIGKILL', env: {
            ...clean, PATH: bin, CF_API: api, ZONE_NAME: 'chimneys.ai',
            CF_ACCOUNT_ID: account, CF_KV_QUOTA_ID: account, CF_TOKEN_FILE: join(dir, 'token'),
            CF_ACCOUNT_ID_FILE: join(dir, 'absent-account'), CF_KV_QUOTA_ID_FILE: join(dir, 'absent-kv'),
            ADMIN_FILE: join(dir, 'unused-admin'), TEST_TOKEN: token, TEST_ZONE: zone, TEST_RESPONSES: responses,
            FAKE_CURL_LOG: join(dir, 'curl.log'), FAKE_CURL_UNKNOWN: join(dir, 'unknown.log'),
            FAKE_LOG: join(dir, 'forbidden.log'),
          },
        }, (error, stdout, stderr) => done({
          code: error ? (typeof error.code === 'number' ? error.code : null) : 0,
          signal: error?.signal ?? null, stdout, stderr,
        }));
      });
      const detail = result.stdout + '\n' + result.stderr;
      expect(readFileSync(join(dir, 'unknown.log'), 'utf8'), detail).toBe('');
      expect(readFileSync(join(dir, 'forbidden.log'), 'utf8'), detail).toBe('');
      expect(result.signal, detail).toBeNull();
      expect(result.code, detail).toBe(scenario === 'wrong account response' ? 1 : 0);
      if (scenario === 'wrong account response') {
        expect(result.stderr).toContain('is on another account');
        expect(readFileSync(join(dir, 'curl.log'), 'utf8').trim().split('\n')).toHaveLength(1);
      } else {
        expect(result.stdout).toContain(`zone chimneys.ai: ${zone} (account ${account})`);
        expect(result.stdout).toContain('domain: go.chimneys.ai');
      }
    } finally {
      rmSync(dir, { recursive: true, force: true });
    }
  }, 20_000,
);
