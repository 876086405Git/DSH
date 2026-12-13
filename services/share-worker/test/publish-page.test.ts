import { execFile } from 'node:child_process';
import { mkdtempSync, readFileSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { expect, it } from 'vitest';
import { resetBetaCache } from '../src/beta';
import { download } from '../src/download';
import type { Env } from '../src/env';
import type { Ctx } from '../src/files';

const script = readFileSync(new URL('../scripts/publish-release.sh', import.meta.url), 'utf8');
const start = script.indexOf('if [[ $MODE == public ]]; then\n  for attempt');
const end = script.indexOf('\nelse\n', start);
if (start < 0 || end <= start) throw new Error('public page verification not found');
const probe = script.slice(start, end) + '\nfi';
const die = script.split('\n').find(line => line.startsWith('die() '));
if (!die) throw new Error('publish failure handler not found');

it.each([true, false])('verifies the rendered public page with China configured=%s', async china => {
  const dir = mkdtempSync(join(tmpdir(), 'dshgo-publish-page-'));
  const origin = 'https://download.example', version = '0.9.8', name = `dsh-go-${version}-arm64.apk`;
  const sha = 'cd'.repeat(32), global = `https://dl.example/download/${version}/${name}`;
  const manifest = { version: `${version}+10301000`, routes: ['global', 'dl', 'cn', 'github'],
    assets: { arm64: { name, size: 6000, sha256: sha } }, notesByLocale: { zh: '说明', en: 'Notes' } };
  const env = { DOWNLOAD_ACCESS: 'public', CN_BASE_URL: china ? 'https://cn.example/' : '', DL_BASE_URL: 'https://dl.example/',
    BUCKET: { get: async () => ({ text: async () => JSON.stringify(manifest) }) } } as unknown as Env;
  const tasks: Promise<unknown>[] = [];
  const ctx = { waitUntil: (task: Promise<unknown>) => { tasks.push(task); } } as Ctx;
  resetBetaCache();
  try {
    const page = await download(new Request(`${origin}/download?lang=zh`), env, ctx);
    const html = await page.text();
    expect(page.status).toBe(200);
    expect(html).toContain(sha);
    expect(html.includes('data-route="cn"')).toBe(china);
    writeFileSync(join(dir, 'rendered.html'), html);
    for (const route of ['global', 'cn', 'github']) {
      const response = await download(new Request(`${origin}/download/get?via=${route}&v=${version}`, { method: 'HEAD' }), env, ctx);
      writeFileSync(join(dir, `${route}.location`), response.headers.get('Location')!);
    }
    await Promise.all(tasks);
    writeFileSync(join(dir, 'requests'), '');
    writeFileSync(join(dir, 'checks'), '');
    // The unmodified post-publish block consumes the actual renderer's output.
    // curl/check only return the saved responses; no publishing or network runs.
    const command = `set -euo pipefail\n${die}\n` + String.raw`
declare -A SHA
SHA["$ARM64"]="$APK_SHA"
ROUTES=(global dl cn github)
curl() {
  if [[ $# == 2 && "$1" == -fsS && "$2" == "$ORIGIN/download?lang=zh" ]]; then
    printf 'GET\n' >>"$TMP/requests"
    cat "$TMP/rendered.html"
  elif [[ $# == 7 && "$1 $2 $3 $4 $5 $6" == '-sS -o /dev/null -I -w %header{location}' ]]; then
    local route
    for route in global cn github; do
      if [[ "$7" == "$ORIGIN/download/get?via=$route&v=$VERSION" ]]; then
        printf 'HEAD %s\n' "$route" >>"$TMP/requests"
        cat "$TMP/$route.location"
        return
      fi
    done
    return 97
  else return 97
  fi
}
check() { printf '%s\n' "$*" >>"$TMP/checks"; }
` + probe;
    const result = await new Promise<{ code: number | null; signal: string | null; stdout: string; stderr: string }>(done => {
      execFile('bash', ['-c', command], { timeout: 5000, killSignal: 'SIGKILL', env: {
        PATH: process.env.PATH, TMP: dir, MODE: 'public', ORIGIN: origin, VERSION: version, ARM64: name, APK_SHA: sha,
        CN_URL: `https://cn.example/${version}/${name}`, GLOBAL_URL: global,
        GH_URL: `https://github.com/ccch1mneyyy/dsh-go/releases/download/v${version}/${name}`,
      } }, (error, stdout, stderr) => done({ code: error ? (typeof error.code === 'number' ? error.code : null) : 0,
        signal: error?.signal ?? null, stdout, stderr }));
    });
    expect({ code: result.code, signal: result.signal,
      requests: readFileSync(join(dir, 'requests'), 'utf8'), checks: readFileSync(join(dir, 'checks'), 'utf8'),
      stderr: result.stderr }, result.stdout + result.stderr).toEqual({
      code: china ? 0 : 1, signal: null,
      requests: china ? 'GET\nHEAD global\nHEAD cn\nHEAD github\n' : 'GET\nHEAD global\n',
      checks: china ? `page (Global) ${name} ${global}\n` : '',
      stderr: china ? '' : `publish: the page has no cn button for ${version}\n`,
    });
  } finally { rmSync(dir, { recursive: true, force: true }); }
});
