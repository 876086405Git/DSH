import { execFile } from 'node:child_process';
import { createHash } from 'node:crypto';
import { existsSync, mkdirSync, mkdtempSync, readFileSync, rmSync, statSync, symlinkSync, utimesSync, writeFileSync } from 'node:fs';
import { createServer } from 'node:http';
import { tmpdir } from 'node:os';
import { dirname, join, resolve } from 'node:path';
import { describe, expect, it } from 'vitest';

const worker = resolve(__dirname, '..');
const fakes = join(worker, 'test/publish-fakes');
// Existing text fixtures stand in for APK bytes; no build or generated keys.
const payload = readFileSync(join(fakes, 'forbidden'));
const previous = readFileSync(join(fakes, 'static_server.py'));
const digest = createHash('sha256').update(payload).digest('hex');
const account = '0123456789abcdef0123456789abcdef';
const TOKEN = 'dshc_' + 'A'.repeat(43); // The existing public fixture in beta.test.ts.

// Only the ordinary mode's preceding beta uploads are stubbed. DL uses real install.
const npx = String.raw`#!/usr/bin/env bash
set -eu
[[ $# == 13 && "$1 $2 $3 $4 $5" == '--no-update-notifier wrangler r2 object put' ]] || exit 97
shift 5
[[ "$2" == --file && -f "$3" && "$4" == --content-type && "$6" == --local && "$7" == --persist-to && "$8" == "$R2_LOCAL_PERSIST" ]] || exit 97
case "$1" in
  dshgo-share/beta/0.0.0/"$TEST_APK"|dshgo-share/beta/0.0.0/SHA256SUMS|dshgo-share/beta/0.0.0/update.json) ;;
  *) exit 97 ;;
esac
printf '%s\n' "$1" >>"$FAKE_NPX_LOG"
`;
// CLI failure control only: stdout can contain a status even when curl fails.
const failedCurl = String.raw`#!/usr/bin/env bash
set -eu
if [[ $# == 12 ]]; then
  [[ "$1 $2 $3 $4 $5 $6 $7 $8" == '-sS --retry 5 --retry-all-errors -o /dev/null -I -H' && "$9" == "@$TMPDIR/"* ]] || exit 97
  (
    shift 9
    [[ "$1" == -w && "$2" == '%{http_code} %header{content-length}\n' ]] || exit 97
    case "$3" in
      "$BETA_ORIGIN/beta/0.0.0/$TEST_APK"|"$BETA_ORIGIN/beta/0.0.0/SHA256SUMS") ;;
      *) exit 97 ;;
    esac
  ) || exit 97
  PATH="$TEST_CURL_PATH" exec curl "$@"
fi
[[ $# == 10 && "$1 $2 $3 $4 $5 $6 $7 $8" == '-sS --retry 5 --retry-all-errors -o /dev/null -I -w' ]] || exit 97
shift 8
[[ "$1" == '%{http_code} %header{content-length}\n' && "$2" == "$DL_BASE_URL$TEST_PREFIX/$TEST_APK?publish="* ]] || exit 97
printf '%s\n' "$2" >>"$FAKE_CURL_LOG"
printf '404 0\n'
exit 7
`;

describe.each(['ordinary', 'run'])('publish-release.sh %s preflight', (mode) => {
  const cases = [401, 404, 200, 'curl-failure', ...(mode === 'ordinary' ? ['missing-token', 'dry-missing-token'] : [])];
  it.each(cases)('checks %s before replacing a file', async (status) => {
    const dir = mkdtempSync(join(tmpdir(), 'dshgo-publish-preflight-'));
    const dist = join(dir, 'dist'), dl = join(dir, 'dl'), bin = join(dir, 'bin');
    const prefix = `${mode === 'run' ? 'run' : 'download'}/0.0.0`;
    const name = `dsh-${mode === 'run' ? 'run' : 'go'}-0.0.0-arm64.apk`;
    const betaPaths = [`/beta/0.0.0/${name}`, '/beta/0.0.0/SHA256SUMS'];
    const target = join(dl, prefix, name);
    const tokenCase = status === 'missing-token' || status === 'dry-missing-token';
    const dry = status === 'dry-missing-token';
    const hasToken = mode === 'ordinary' && !tokenCase;
    const tokenFile = join(dir, hasToken ? 'channel.token' : 'absent-beta-token');
    const blocked = status === 401 || status === 'curl-failure' || status === 'missing-token';
    const existing = !tokenCase && status !== 404;
    const seen: string[] = [];
    const authorization: (string | null)[] = [];
    const server = createServer((req, res) => {
      seen.push(`${req.method} ${req.url}`);
      authorization.push(req.headers.authorization ?? null);
      const path = new URL(req.url!, 'http://127.0.0.1').pathname;
      const code = betaPaths.includes(path) ? (req.headers.authorization === `Bearer ${TOKEN}` ? 404 : 401)
        : path === `/${prefix}/${name}` && typeof status === 'number' ? status : 404;
      res.writeHead(code, { 'Content-Length': code === 200 ? payload.length : 0 }).end();
    });
    try {
      for (const path of [dist, bin, dirname(target), join(dir, 'curl'), join(dir, 'tmp'), join(dir, 'persist')]) mkdirSync(path, { recursive: true });
      for (const file of ['npx.log', 'curl.log', 'forbidden.log', 'curl/.curlrc']) writeFileSync(join(dir, file), '');
      if (hasToken) writeFileSync(tokenFile, TOKEN + '\n', { mode: 0o600 });
      writeFileSync(join(dist, name), payload);
      writeFileSync(join(dist, 'SHA256SUMS'), `${digest}  ${name}\n`);
      writeFileSync(join(dist, 'update.json'), JSON.stringify({
        version: '0.0.0', channel: mode === 'run' ? 'run' : 'release', notes: 'Local preflight fixture',
        assets: { arm64: { name, size: payload.length, sha256: digest } },
      }));
      writeFileSync(join(dir, 'changelog.md'), '## 0.0.0\n### 中文\n本地夹具\n### English\nLocal fixture\n');
      if (existing) {
        writeFileSync(target, status === 200 ? payload : previous);
        utimesSync(target, 1, 1); // A same-size 200 must reuse, not copy identical bytes again.
      }
      writeFileSync(join(bin, 'npx'), npx, { mode: 0o755 });
      for (const cmd of ['wrangler', 'rclone', 'gh', 'ossutil', 'coscli']) symlinkSync(join(fakes, 'forbidden'), join(bin, cmd));
      if (status === 'curl-failure') writeFileSync(join(bin, 'curl'), failedCurl, { mode: 0o755 });
      await new Promise<void>((done, reject) => { server.once('error', reject); server.listen(0, '127.0.0.1', done); });
      const origin = `http://127.0.0.1:${(server.address() as { port: number }).port}`;
      const clean = Object.fromEntries(Object.entries(process.env).filter(([k]) =>
        !/^(CF_|CLOUDFLARE|CN_|DL_|GH_|GITHUB_|BETA_|R2_|WRANGLER_|FAKE_|CURL_|TEST_|BASH_FUNC_)/i.test(k)
        && !/proxy/i.test(k) && !['BASH_ENV', 'ENV'].includes(k)));
      const result = await new Promise<{ code: number | null; signal: string | null; out: string }>((done) => {
        execFile('bash', [join(worker, 'scripts/publish-release.sh'), dist, ...(mode === 'run' ? ['--run'] : []), ...(dry ? ['--dry-run'] : []), '--no-latest', '--skip-verify'], {
          cwd: worker, timeout: 10_000, killSignal: 'SIGKILL', env: {
            ...clean, PATH: `${bin}:${process.env.PATH}`, TMPDIR: join(dir, 'tmp'), CURL_HOME: join(dir, 'curl'),
            CF_ACCOUNT_ID: account, CF_KV_QUOTA_ID: account,
            CF_ACCOUNT_ID_FILE: join(dir, 'absent-account'), CF_KV_QUOTA_ID_FILE: join(dir, 'absent-kv'),
            CF_TOKEN_FILE: join(dir, 'absent-cf-token'), BETA_TOKEN_FILE: tokenFile,
            BETA_ORIGIN: origin, DL_BASE_URL: `${origin}/`, GITHUB_DOWNLOAD_BASE: `${origin}/github`, CN_BASE_URL: '',
            DL_BUCKET: 'dshgo-dl', DL_LOCAL_ROOT: dl, R2_LOCAL_PERSIST: join(dir, 'persist'), CHANGELOG: join(dir, 'changelog.md'),
            TEST_APK: name, TEST_PREFIX: prefix, TEST_CURL_PATH: process.env.PATH,
            FAKE_NPX_LOG: join(dir, 'npx.log'), FAKE_CURL_LOG: join(dir, 'curl.log'), FAKE_LOG: join(dir, 'forbidden.log'),
          },
        }, (error, stdout, stderr) => done({
          code: error ? (typeof error.code === 'number' ? error.code : null) : 0, signal: error?.signal ?? null, out: stdout + stderr,
        }));
      });
      const lines = (file: string) => readFileSync(join(dir, file), 'utf8').split('\n').filter(Boolean);
      // Collect all observations before asserting, including writes before a refusal.
      const observed = {
        code: result.code, signal: result.signal, bytes: existsSync(target) ? readFileSync(target).toString('hex') : null,
        reused: existsSync(target) && statSync(target).mtimeMs === 1000,
        requests: seen.map((request) => request.split('?')[0]), authorization,
        curlCalls: lines('curl.log').map((url) => new URL(url).pathname), betaWrites: lines('npx.log'), forbidden: lines('forbidden.log'),
        manifest: existsSync(join(dl, prefix, 'update.json')), latest: existsSync(join(dl, 'update.json')) || existsSync(join(dl, 'run/update.json')),
        missingTokenError: result.out.includes('no channel token'), dryPlan: result.out.includes('dry run done:'),
      };
      const betaHeads = hasToken ? betaPaths : [];
      const dlHeads = tokenCase || status === 'curl-failure' ? [] : [`/${prefix}/${name}`, ...(!blocked ? [`/${prefix}/SHA256SUMS`] : [])];
      expect(observed, `${result.out}\nHTTP requests: ${JSON.stringify(seen)}`).toEqual({
        code: blocked ? 1 : 0, signal: null, bytes: tokenCase ? null : (blocked ? previous : payload).toString('hex'), reused: existing,
        requests: [...betaHeads, ...dlHeads].map((path) => `HEAD ${path}`), authorization: [...betaHeads.map(() => `Bearer ${TOKEN}`), ...dlHeads.map(() => null)],
        curlCalls: status === 'curl-failure' ? [`/${prefix}/${name}`] : [],
        betaWrites: mode === 'run' || tokenCase ? [] : [name, 'SHA256SUMS', ...(!blocked ? ['update.json'] : [])].map((file) => `dshgo-share/beta/0.0.0/${file}`),
        forbidden: [], manifest: !tokenCase && !blocked, latest: false,
        missingTokenError: status === 'missing-token', dryPlan: dry,
      });
    } finally {
      server.closeAllConnections();
      if (server.listening) await new Promise<void>((done) => server.close(() => done()));
      rmSync(dir, { recursive: true, force: true });
    }
  }, 15_000);
});
