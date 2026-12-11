// Native local Cache API/R2; the wrapper only observes reads and settles warm-up.
import { mkdtempSync, rmSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { fileURLToPath } from 'node:url';
import { build } from 'esbuild';
import { Miniflare, convertV4MiniflareOptions } from 'miniflare';
import { expect, it } from 'vitest';

it('keeps If-None-Match ahead of If-Modified-Since on a native cache hit', async () => {
  const bundle = await build({ stdin: {
    contents: `
      import { download } from './src/download';
      export default { async fetch(request, env, nativeCtx) {
        const pending = [], bucket = env.BUCKET;
        let reads = 0;
        const observed = {
          get(key, options) { reads++; return bucket.get(key, options); },
          head(key) { reads++; return bucket.head(key); },
        };
        const response = await download(request, { ...env, BUCKET: observed }, {
          waitUntil(p) { pending.push(p); nativeCtx.waitUntil(p); },
        });
        await Promise.all(pending);
        response.headers.set('X-Test-R2-Reads', String(reads));
        return response;
      } };
    `,
    loader: 'ts', resolveDir: fileURLToPath(new URL('../', import.meta.url)),
  }, bundle: true, write: false, format: 'esm', platform: 'browser', target: 'es2022' });
  const persistence = mkdtempSync(join(tmpdir(), 'cache-validators-'));
  const runtime = new Miniflare(convertV4MiniflareOptions({
    name: 'cache-validators', resourcePersistencePath: persistence, cf: false,
    modules: true, compatibilityDate: '2026-10-01', script: bundle.outputFiles[0]!.text,
    r2Buckets: ['BUCKET'], bindings: { DOWNLOAD_ACCESS: 'public' },
  }));
  try {
    const bytes = Uint8Array.from({ length: 32 }, (_, i) => i);
    const bucket = await runtime.getR2Bucket('BUCKET', 'cache-validators');
    await bucket.put('beta/0.9.8/dsh-go-0.9.8-arm64.apk', bytes);
    const url = 'https://cache-validators.invalid/download/0.9.8/dsh-go-0.9.8-arm64.apk';
    const full = await runtime.dispatchFetch(url);
    expect(new Uint8Array(await full.arrayBuffer())).toEqual(bytes);
    expect(full.status).toBe(200);
    expect(full.headers.get('x-cache')).toBe('MISS');
    const future = new Date(Date.parse(full.headers.get('last-modified')!) + 60_000).toUTCString();
    const response = await runtime.dispatchFetch(url, { headers: {
      Range: 'bytes=2-5', 'If-None-Match': '"different"', 'If-Modified-Since': future,
    } });
    const body = new Uint8Array(await response.arrayBuffer());
    expect(response.headers.get('x-cache')).toBe('HIT');
    expect(response.headers.get('x-test-r2-reads')).toBe('0');
    expect(response.status).toBe(206);
    expect(response.headers.get('content-range')).toBe('bytes 2-5/32');
    expect(body).toEqual(bytes.slice(2, 6));

    const past = new Date(Date.parse(full.headers.get('last-modified')!) - 60_000).toUTCString();
    const controls: { name: string; headers: Record<string, string>; status: number; bytes: Uint8Array }[] = [
      { name: 'matching tag precedes date', headers: { Range: 'bytes=2-5', 'If-None-Match': full.headers.get('etag')!, 'If-Modified-Since': past }, status: 304, bytes: new Uint8Array() },
      { name: 'date alone', headers: { Range: 'bytes=2-5', 'If-Modified-Since': future }, status: 304, bytes: new Uint8Array() },
      { name: 'ordinary range', headers: { Range: 'bytes=2-5' }, status: 206, bytes: bytes.slice(2, 6) },
      { name: 'unsatisfiable cached range', headers: { Range: 'bytes=32-' }, status: 416, bytes: new Uint8Array() },
      { name: 'ordinary full hit', headers: {}, status: 200, bytes },
      { name: 'invalid tag does not fall back to date', headers: { Range: 'bytes=2-5', 'If-None-Match': 'invalid-tag', 'If-Modified-Since': future }, status: 206, bytes: bytes.slice(2, 6) },
    ];
    for (const control of controls) {
      const response = await runtime.dispatchFetch(url, { headers: control.headers });
      const body = new Uint8Array(await response.arrayBuffer());
      expect(response.headers.get('x-cache'), control.name).toBe('HIT');
      expect(response.headers.get('x-test-r2-reads'), control.name).toBe('0');
      expect(response.status, control.name).toBe(control.status);
      expect(response.headers.get('content-range'), control.name).toBe(control.status === 206 ? 'bytes 2-5/32' : control.status === 416 ? 'bytes */32' : null);
      expect(response.headers.get('cache-control'), control.name).toBe(control.status === 416 ? 'no-store' : 'public, max-age=31536000, immutable');
      expect(body, control.name).toEqual(control.bytes);
    }
  } finally {
    await runtime.dispose();
    rmSync(persistence, { recursive: true, force: true });
  }
}, 30_000);
