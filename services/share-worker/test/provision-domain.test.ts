import { execFile, spawnSync } from 'node:child_process';
import { existsSync, mkdirSync, mkdtempSync, readFileSync, rmSync, symlinkSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { isAbsolute, join, resolve } from 'node:path';
import { expect, it } from 'vitest';

const worker = resolve(__dirname, '..');
const account = '0123456789abcdef0123456789abcdef';
const token = 'dshc_' + 'A'.repeat(43);
const api = 'https://cloudflare.invalid/client/v4';
const go = 'go.chimneys.ai', fallback = 's.chimneys.ai';

const curl = `#!/usr/bin/env bash
set -eu
deny() { printf '%s\\n' 'unexpected curl invocation' >>"$FAKE_CURL_UNKNOWN"; exit 97; }
[[ ( $# == 8 || $# == 10 ) && "$1" == -sS && "$2" == -X && "$5" == -H && "$7" == -H ]] || deny
[[ "$6" == "Authorization: Bearer $TEST_TOKEN" && "$8" == 'Content-Type: application/json' ]] || deny
[[ "$4" == "$CF_API/"* ]] || deny
path=\${4#"$CF_API"}
printf '%s %s\\n' "$3" "$path" >>"$FAKE_CURL_LOG"
# Stop at the first intended write, without deploying or mutating any state.
if [[ "$3" == PUT && "$path" == "/accounts/$CF_ACCOUNT_ID/r2/buckets/dshgo-share/lifecycle" && $# == 10 && "$9" == --data ]]; then
  printf '%s\\n' '{"success":false,"errors":[{"message":"mock lifecycle boundary"}]}'
  exit 0
fi
[[ "$3" == GET && $# == 8 ]] || deny
case "$path" in
  "/zones?name=chimneys.ai"|"/zones?name=chimneys.ai&account.id=$CF_ACCOUNT_ID") file=zone.json ;;
  "/accounts/$CF_ACCOUNT_ID/workers/scripts") file=scripts.json ;;
  "/accounts/$CF_ACCOUNT_ID/workers/domains?zone_id=$CF_ACCOUNT_ID") file=domains.json ;;
  "/zones/$CF_ACCOUNT_ID/workers/routes") file=routes.json ;;
  "/zones/$CF_ACCOUNT_ID/dns_records?name=go.chimneys.ai"|"/zones/$CF_ACCOUNT_ID/dns_records?name=s.chimneys.ai") file=empty.json ;;
  "/zones/$CF_ACCOUNT_ID/dns_records?name=*.chimneys.ai") file=wildcard.json ;;
  "/accounts/$CF_ACCOUNT_ID/r2/buckets/dshgo-share") file=bucket.json ;;
  "/accounts/$CF_ACCOUNT_ID/storage/kv/namespaces?per_page=100"|"/accounts/$CF_ACCOUNT_ID/storage/kv/namespaces?per_page=100&page=1") file=kv.json ;;
  *) deny ;;
esac
cat "$TEST_RESPONSES/$file"
`;

const cases = [
  { name: 'our fallback domain in check', mode: 'check', domains: [fallback], chosen: fallback, workerExists: true, write: false, code: 0 },
  { name: 'our fallback domain in apply', mode: 'apply', domains: [fallback], chosen: fallback, workerExists: true, write: true, code: 1 },
  { name: 'the first of two owned domains', mode: 'check', domains: [go, fallback], chosen: go, workerExists: true, write: false, code: 0 },
  { name: 'the first free domain for a new Worker', mode: 'check', domains: [], chosen: go, workerExists: false, write: false, code: 0 },
  { name: 'an existing Worker with no owned domain', mode: 'apply', domains: [], chosen: go, workerExists: true, write: false, code: 1 },
];

it.each(cases)('preserves domain ownership with $name', async scenario => {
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
  const dir = mkdtempSync(join(tmpdir(), 'dshgo-provision-domain-'));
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
    response('zone', [{ id: account, account: { id: account } }]);
    response('scripts', scenario.workerExists ? [{ id: 'dshgo-share' }] : []);
    response('domains', scenario.domains.map(hostname => ({ hostname, service: 'dshgo-share' })));
    response('routes', []);
    response('empty', []);
    response('wildcard', []);
    response('bucket', { name: 'dshgo-share' });
    response('kv', [{ id: account, title: 'dshgo-share-quota' }]);
    const result = await new Promise<{ code: number | null; signal: string | null; stdout: string; stderr: string }>(done => {
      execFile(paths[0], ['--noprofile', '--norc', join(worker, 'scripts/provision.sh'), scenario.mode], {
        cwd: worker, timeout: 10_000, killSignal: 'SIGKILL', env: {
          ...clean, PATH: bin, CF_API: api, ZONE_NAME: 'chimneys.ai',
          CF_ACCOUNT_ID: account, CF_KV_QUOTA_ID: account, CF_TOKEN_FILE: join(dir, 'token'),
          CF_ACCOUNT_ID_FILE: join(dir, 'absent-account'), CF_KV_QUOTA_ID_FILE: join(dir, 'absent-kv'),
          ADMIN_FILE: join(dir, 'unused-admin'), TEST_TOKEN: token, TEST_RESPONSES: responses,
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
    expect(result.code, detail).toBe(scenario.code);
    expect(result.stdout.split('\n').filter(line => line.startsWith('domain: ')), detail)
      .toEqual(scenario.chosen ? [`domain: ${scenario.chosen}`] : []);
    const requests = readFileSync(join(dir, 'curl.log'), 'utf8').trim().split('\n');
    expect(requests.filter(request => !request.startsWith('GET ')), detail).toEqual(
      scenario.write ? ['PUT /accounts/' + account + '/r2/buckets/dshgo-share/lifecycle'] : [],
    );
    if (scenario.mode === 'apply') {
      expect(result.stderr, detail).toContain(scenario.write
        ? 'setting lifecycle failed'
        : "a Worker named dshgo-share already exists and isn't on go.chimneys.ai; not touching it");
    }
  } finally {
    rmSync(dir, { recursive: true, force: true });
  }
}, 20_000);
