import { execFile } from 'node:child_process';
import { mkdtempSync, readFileSync, rmSync, writeFileSync } from 'node:fs';
import { createServer } from 'node:http';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { expect, it } from 'vitest';

const script = readFileSync(new URL('../scripts/publish-release.sh', import.meta.url), 'utf8');
const start = script.indexOf('if [[ $GITHUB == 1 && $LATEST == 1 ]]; then\n  # Public now:');
const end = script.indexOf('\nif [[ $DL_ON == 1 ]]; then', start);
if (start < 0 || end <= start) throw new Error('GitHub public download probe not found');
const probe = script.slice(start, end);
const die = script.split('\n').find(line => line.startsWith('die() '));
if (!die) throw new Error('publish failure handler not found');

it.each(['complete', 'truncated'])('checks an actual curl %s Range response', async mode => {
  const dir = mkdtempSync(join(tmpdir(), 'dshgo-publish-probe-'));
  const requests: { method: string | undefined; path: string | undefined; range: string | undefined }[] = [];
  const server = createServer((request, response) => {
    requests.push({ method: request.method, path: request.url, range: request.headers.range });
    response.writeHead(206, { 'Content-Length': '1', 'Content-Range': 'bytes 0-0/3', Connection: 'close' });
    if (mode === 'complete') response.end('a');
    else { response.flushHeaders(); response.socket!.end(); }
  });
  try {
    writeFileSync(join(dir, '.curlrc'), '');
    await new Promise<void>(done => server.listen(0, '127.0.0.1', done));
    const origin = `http://127.0.0.1:${(server.address() as { port: number }).port}`;
    const clean = Object.fromEntries(Object.entries(process.env).filter(([key]) =>
      !/proxy/i.test(key) && !/^BASH_FUNC_/.test(key) && !['BASH_ENV', 'ENV'].includes(key)));
    // Execute the real post-publication block without publishing. Only retry waits are skipped.
    const command = `set -euo pipefail\n${die}\nsleep() { :; }\n` +
      'GITHUB=1 LATEST=1 DRY=0\nGITHUB_DOWNLOAD_BASE="$1"\nTAG=v0.0.0\nARM64=fixture.apk\n' +
      'declare -A SIZE=([fixture.apk]=3)\n' + probe;
    const result = await new Promise<{ code: number | null; signal: string | null; stdout: string; stderr: string }>(done => {
      execFile('bash', ['-c', command, 'publish-probe', origin], {
        timeout: 10_000, killSignal: 'SIGKILL', env: { ...clean, CURL_HOME: dir },
      }, (error, stdout, stderr) => done({
        code: error ? (typeof error.code === 'number' ? error.code : null) : 0,
        signal: error?.signal ?? null, stdout, stderr,
      }));
    });
    const failed = mode === 'truncated';
    expect({ code: result.code, signal: result.signal, requests }, result.stdout + result.stderr).toEqual({
      code: failed ? 1 : 0, signal: null,
      requests: Array.from({ length: failed ? 6 : 1 }, () => ({ method: 'GET', path: '/v0.0.0/fixture.apk', range: 'bytes=0-0' })),
    });
    if (failed) {
      expect(result.stderr).toContain('curl: (18)');
      expect(result.stderr).toContain('answers 000 (-)');
      expect(result.stdout).not.toContain('ok - GitHub public download');
    } else {
      expect(result.stderr).toBe('');
      expect(result.stdout).toContain('ok - GitHub public download: 3 bytes');
    }
  } finally {
    server.closeAllConnections();
    if (server.listening) await new Promise<void>(done => server.close(() => done()));
    rmSync(dir, { recursive: true, force: true });
  }
});
