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
[[ $# == 8 && "$1" == -sS && "$2" == -X && "$3" == GET && "$5" == -H && "$7" == -H ]] || deny
[[ "$6" == "Authorization: Bearer $TEST_TOKEN" && "$8" == 'Content-Type: application/json' ]] || deny
[[ "$4" == "$CF_API/"* ]] || deny
path=\${4#"$CF_API"}
printf 'GET %s\\n' "$path" >>"$FAKE_CURL_LOG"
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
  { name: 'HTTPS route', pattern: `https://${go}/*`, routeOwner: 'other', domainOwner: '', chosen: fallback },
  { name: 'HTTP route', pattern: `http://${go}/*`, routeOwner: 'other', domainOwner: '', chosen: fallback },
  { name: 'HTTPS wildcard route', pattern: 'https://*.chimneys.ai/*', routeOwner: 'other', domainOwner: '', chosen: '' },
  { name: 'scheme-free route', pattern: `${go}/*`, routeOwner: 'other', domainOwner: '', chosen: fallback },
  { name: 'our route without a Custom Domain', pattern: `https://${go}/*`, routeOwner: 'dshgo-share', domainOwner: '', chosen: fallback },
  { name: 'our existing Custom Domain', pattern: 'https://*.chimneys.ai/*', routeOwner: 'other', domainOwner: 'dshgo-share', chosen: go },
  { name: 'another Custom Domain', pattern: '', routeOwner: '', domainOwner: 'other', chosen: fallback },
  { name: 'an unrelated HTTPS route', pattern: 'https://else.chimneys.ai/*', routeOwner: 'other', domainOwner: '', chosen: go },
];

it.each(cases)('keeps domain selection safe with $name', async scenario => {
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
  const dir = mkdtempSync(join(tmpdir(), 'dshgo-provision-routes-'));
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
    response('scripts', [{ id: 'dshgo-share' }]);
    response('domains', scenario.domainOwner ? [{ hostname: go, service: scenario.domainOwner }] : []);
    response('routes', scenario.pattern ? [{ pattern: scenario.pattern, script: scenario.routeOwner }] : []);
    response('empty', []);
    // The hosts can already serve another Worker via wildcard DNS without
    // having their own exact-name DNS records.
    response('wildcard', [{ name: '*.chimneys.ai', type: 'A', content: '192.0.2.20', proxied: true }]);
    response('bucket', { name: 'dshgo-share' });
    response('kv', [{ id: account, title: 'dshgo-share-quota' }]);
    const result = await new Promise<{ code: number | null; signal: string | null; stdout: string; stderr: string }>(done => {
      execFile(paths[0], ['--noprofile', '--norc', join(worker, 'scripts/provision.sh'), 'check'], {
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
    expect(result.code, detail).toBe(scenario.chosen ? 0 : 1);
    expect(result.stdout.split('\n').filter(line => line.startsWith('domain: ')), detail)
      .toEqual(scenario.chosen ? [`domain: ${scenario.chosen}`] : []);
    if (scenario.domainOwner) {
      expect(result.stdout).toContain(`  ${go}: ${scenario.domainOwner === 'dshgo-share' ? 'ours' : 'taken (custom domain of other)'}`);
    } else if (scenario.chosen !== go) {
      expect(result.stdout).toContain(`  ${go}: taken (route ${scenario.pattern})`);
    }
    if (!scenario.chosen) expect(result.stderr).toContain('neither go.chimneys.ai s.chimneys.ai is free; stopping');
  } finally {
    rmSync(dir, { recursive: true, force: true });
  }
}, 20_000);
