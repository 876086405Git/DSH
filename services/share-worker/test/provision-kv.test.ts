import { execFile, spawnSync } from 'node:child_process';
import { existsSync, mkdirSync, mkdtempSync, readFileSync, rmSync, symlinkSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { isAbsolute, join, resolve } from 'node:path';
import { describe, expect, it } from 'vitest';

const worker = resolve(__dirname, '..');
const forbidden = join(worker, 'test/publish-fakes/forbidden');
// Reuse the fixed account/KV and beta token fixtures; no live credentials.
const account = '0123456789abcdef0123456789abcdef';
const token = 'dshc_' + 'A'.repeat(43);
const zoneName = 'chimneys.ai';
const api = 'http://127.0.0.1/client/v4';

const curl = `#!/usr/bin/env bash
set -eu
deny() {
  printf '%s\\n' 'unexpected curl invocation' >>"$FAKE_CURL_UNKNOWN"
  exit 97
}
[[ $# == 8 ]] || deny
[[ "$1" == -sS && "$2" == -X && "$3" == GET && "$5" == -H && "$7" == -H ]] || deny
[[ "$6" == "Authorization: Bearer $TEST_TOKEN" && "$8" == 'Content-Type: application/json' ]] || deny
[[ "$4" == "$CF_API/"* ]] || deny
path=\${4#"$CF_API"}
printf 'GET %s\\n' "$path" >>"$FAKE_CURL_LOG"
namespace="/accounts/$CF_ACCOUNT_ID/storage/kv/namespaces"
if [[ "$path" == "$namespace?"* ]]; then
  query=\${path#"$namespace?"}
  [[ -n "$query" && "$query" != '&'* && "$query" != *'&' && "$query" != *'&&'* ]] || deny
  page=1
  have_page=0
  have_size=0
  IFS='&' read -r -a parts <<<"$query"
  for part in "\${parts[@]}"; do
    [[ "$part" == *=* ]] || deny
    name=\${part%%=*}
    value=\${part#*=}
    case "$name" in
      per_page)
        [[ $have_size == 0 && "$value" == 100 ]] || deny
        have_size=1
        ;;
      page)
        [[ $have_page == 0 && "$value" =~ ^[1-9][0-9]*$ ]] || deny
        have_page=1
        page=$value
        ;;
      *) deny ;;
    esac
  done
  [[ $have_size == 1 ]] || deny
  cat "$TEST_RESPONSES/kv-$page.json"
  exit 0
fi
case "$path" in
  "/zones?name=$ZONE_NAME"|"/zones?name=$ZONE_NAME&account.id=$CF_ACCOUNT_ID") file=zone.json ;;
  "/accounts/$CF_ACCOUNT_ID/workers/scripts"|"/accounts/$CF_ACCOUNT_ID/workers/domains?zone_id=$TEST_ZONE"|"/zones/$TEST_ZONE/workers/routes") file=empty-list.json ;;
  "/zones/$TEST_ZONE/dns_records?name=go.$ZONE_NAME"|"/zones/$TEST_ZONE/dns_records?name=s.$ZONE_NAME"|"/zones/$TEST_ZONE/dns_records?name=*.$ZONE_NAME") file=empty-list.json ;;
  "/accounts/$CF_ACCOUNT_ID/r2/buckets/dshgo-share") file=bucket.json ;;
  *) deny ;;
esac
cat "$TEST_RESPONSES/$file"
`;

describe('provision.sh check', () => {
  it.each(['later page', 'first page', 'missing', 'failed page', 'omitted metadata'])(
    'handles quota discovery with %s', async scenario => {
    // The locator is clean too: Bash must not read a caller's BASH_ENV.
    const clean = Object.fromEntries(Object.entries(process.env).filter(([name]) =>
      ['PATH', 'HOME', 'SystemRoot', 'WINDIR'].includes(name)));
    const commands = ['bash', 'jq', 'cat', 'dirname', 'basename'];
    const located = spawnSync('bash', ['--noprofile', '--norc', '-c',
      'for cmd in bash jq cat dirname basename; do type -P "$cmd" || exit 1; done'], {
      cwd: worker, env: clean, encoding: 'utf8', timeout: 5_000,
    });
    const paths = (located.stdout ?? '').trim().split(/\r?\n/);
    if (located.error || located.status !== 0 || paths.length !== commands.length
      || paths.some(path => !isAbsolute(path) || !existsSync(path))
      || !existsSync('/usr/bin/env') || !existsSync('/bin/sh')) {
      throw new Error(`SETUP_FAILED: bash, jq, cat, dirname, basename and POSIX env/sh interpreters are required.\n${located.stderr ?? ''}`);
    }

    const dir = mkdtempSync(join(tmpdir(), 'dshgo-provision-kv-'));
    const bin = join(dir, 'bin'), responses = join(dir, 'responses');
    try {
      mkdirSync(bin);
      mkdirSync(responses);
      for (let i = 0; i < commands.length; i++) symlinkSync(paths[i], join(bin, commands[i]));
      for (const name of ['npx', 'wrangler', 'node', 'python3', 'openssl', 'rclone', 'gh', 'ossutil', 'coscli']) {
        symlinkSync(forbidden, join(bin, name));
      }
      writeFileSync(join(bin, 'curl'), curl, { mode: 0o755 });
      writeFileSync(join(dir, 'token'), token + '\n', { mode: 0o600 });
      for (const name of ['curl.log', 'unknown.log', 'forbidden.log']) writeFileSync(join(dir, name), '');
      const response = (name: string, value: unknown) =>
        writeFileSync(join(responses, name), JSON.stringify(value) + '\n');
      response('zone.json', { success: true, result: [{ id: account, account: { id: account } }] });
      response('empty-list.json', { success: true, result: [] });
      response('bucket.json', { success: true, result: { name: 'dshgo-share' } });
      // A full first page avoids relying on a short non-final API page.
      const earlier = Array.from({ length: 100 }, (_, i) => ({
        id: (i + 1).toString(16).padStart(32, '0'),
        title: `a-${String(i + 1).padStart(3, '0')}`,
        supports_url_encoding: true,
      }));
      const target = { id: account, title: 'dshgo-share-quota', supports_url_encoding: true };
      const page = (number: number, result: unknown[]) => ({ success: true, result,
        ...(scenario === 'omitted metadata' ? {} : {
          result_info: { count: result.length, page: number, per_page: 100, total_count: 101 },
        }),
      });
      response('kv-1.json', page(1, scenario === 'first page' ? [target] : earlier));
      response('kv-2.json', scenario === 'failed page' ? { success: false, errors: [{ code: 10000, message: 'unavailable' }] }
        : page(2, scenario === 'later page' ? [target] : [{ id: 'f'.repeat(32), title: 'unrelated' }]));
      response('kv-3.json', page(3, []));

      const result = await new Promise<{ code: number | null; signal: string | null; stdout: string; stderr: string }>(done => {
        execFile(paths[0], ['--noprofile', '--norc', join(worker, 'scripts/provision.sh'), 'check'], {
          cwd: worker, timeout: 10_000, killSignal: 'SIGKILL', env: {
            ...clean, PATH: bin,
            CF_ACCOUNT_ID: account, CF_KV_QUOTA_ID: account, CF_TOKEN_FILE: join(dir, 'token'),
            CF_ACCOUNT_ID_FILE: join(dir, 'absent-account'), CF_KV_QUOTA_ID_FILE: join(dir, 'absent-kv'),
            CF_API: api, ZONE_NAME: zoneName, ADMIN_FILE: join(dir, 'unused-admin'),
            TEST_ZONE: account, TEST_TOKEN: token, TEST_RESPONSES: responses,
            FAKE_CURL_LOG: join(dir, 'curl.log'), FAKE_CURL_UNKNOWN: join(dir, 'unknown.log'),
            FAKE_LOG: join(dir, 'forbidden.log'),
          },
        }, (error, stdout, stderr) => done({
          code: error ? (typeof error.code === 'number' ? error.code : null) : 0,
          signal: error?.signal ?? null, stdout, stderr,
        }));
      });
      const lines = (name: string) => readFileSync(join(dir, name), 'utf8').split('\n').filter(Boolean);
      // Collect every observation before the first assertion, including on RED.
      const requests = lines('curl.log');
      const observed = {
        code: result.code, signal: result.signal,
        forbidden: lines('forbidden.log'), unknown: lines('unknown.log'),
        kv: result.stdout.split('\n').filter(line => line.startsWith('kv dshgo-share-quota: ')),
        pages: requests.filter(line => line.startsWith(`GET /accounts/${account}/storage/kv/namespaces?`))
          .map(line => Number(new URL(line.slice(4), api).searchParams.get('page') ?? '1')),
      };
      const detail = `${result.stdout}\n${result.stderr}\nFake curl calls: ${JSON.stringify(requests)}`;
      expect({ code: observed.code, signal: observed.signal, forbidden: observed.forbidden, unknown: observed.unknown }, detail)
        .toEqual({ code: scenario === 'failed page' ? 1 : 0, signal: null, forbidden: [], unknown: [] });
      const found = scenario === 'first page' || scenario === 'later page';
      expect(observed.kv, detail).toEqual(scenario === 'failed page' ? [] : [`kv dshgo-share-quota: ${found ? account : 'missing'}`]);
      expect(observed.pages, detail).toEqual(scenario === 'first page' ? [1]
        : scenario === 'omitted metadata' ? [1, 2, 3] : [1, 2]);
      if (scenario === 'failed page') expect(result.stderr).toContain('listing KV namespaces failed');
    } finally {
      rmSync(dir, { recursive: true, force: true });
    }
  }, 20_000);
});
