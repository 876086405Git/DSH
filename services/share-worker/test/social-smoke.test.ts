import { spawn } from 'node:child_process';
import { createHash } from 'node:crypto';
import { readFileSync } from 'node:fs';
import { createServer } from 'node:http';
import { fileURLToPath } from 'node:url';
import { expect, it } from 'vitest';

const cli = fileURLToPath(new URL('../scripts/social-smoke.mjs', import.meta.url));
const fishId = '00000000000000000000';
const islandKey = readFileSync(new URL('../../../app/lib/companion/social/social_card_codec.dart', import.meta.url), 'utf8')
  .match(/socialIslandPublicKey = '([A-Za-z0-9_-]{43})'/)![1];
const script = 'document.body.dataset.ready = "yes";';
const hash = createHash('sha256').update(script).digest('base64');
const paths = ['/api/workshop/v1/capabilities', '/api/ocean/v1/pulse',
  `/api/fish/v1/${fishId}/card`, `/api/fish/v1/${fishId}/mail`,
  '/api/island/v1/attest-key', '/api/github/stars', '/f'];

async function run(mode: 'healthy' | 'failed' | 'bad-json-and-redirect') {
  const requests: { method: string | undefined; path: string; authorization: boolean; body: number }[] = [];
  const visits = new Map<string, number>();
  const server = createServer(async (request, response) => {
    const path = request.url!, round = visits.get(path) ?? 0;
    visits.set(path, round + 1);
    let body = 0;
    for await (const chunk of request) body += chunk.length;
    requests.push({ method: request.method, path, body,
      authorization: Object.keys(request.headers).some(key => key === 'authorization' || key.startsWith('x-fish-')) });
    response.setHeader('Content-Type', 'application/json');
    if (mode === 'bad-json-and-redirect' && path === paths[0]) {
      if (round === 0) response.end('{PRIVATE_RESPONSE');
      else response.writeHead(302, { Location: '/must-not-follow' }).end();
      return;
    }
    if (mode === 'failed' && round === 0 && path === '/api/github/stars') {
      response.writeHead(503).end(JSON.stringify({ error: 'PRIVATE_RESPONSE' }));
      return;
    }
    if (path === '/f') {
      response.writeHead(200, {
        'Content-Type': 'text/html; charset=utf-8', 'Cache-Control': 'no-store',
        'Referrer-Policy': 'no-referrer', 'X-Content-Type-Options': 'nosniff',
        'X-Frame-Options': 'DENY', 'Cross-Origin-Opener-Policy': 'same-origin',
        'Strict-Transport-Security': 'max-age=31536000',
        'Permissions-Policy': 'camera=(), microphone=(), geolocation=(), payment=(), usb=()',
        'Content-Security-Policy': `default-src 'none'; base-uri 'none'; form-action 'none'; frame-ancestors 'none'; script-src 'sha256-${mode === 'failed' && round === 0 ? 'wrong' : hash}'`,
      }).end(`<html><body><script>${script}</script></body></html>`);
      return;
    }
    const value = path === paths[0] ? { schema: 1, features: { uploads: true, companion: true } }
      : path === paths[1] ? { online: 1, today: 2, at: 1800000000000 }
      : path === paths[2] ? round === 0 ? { error: 'not_found' } : { schema: 'dsh.fish.card.v2', fishId }
      : path === paths[3] ? { error: 'bad_signature' }
      : path === paths[4] ? { keyId: 'island-v1', publicKey: mode === 'failed' && round === 0 ? Buffer.alloc(32, 1).toString('base64url') : islandKey }
      : path === paths[5] ? { stars: 123 }
      : { error: 'unexpected' };
    if (path === paths[1]) response.setHeader('Cache-Control', 'public, max-age=15');
    response.statusCode = path === paths[2] && round === 0 ? 404 : path === paths[3] ? 401 : 200;
    response.end(JSON.stringify(value));
  });
  await new Promise<void>(resolve => server.listen(0, '127.0.0.1', resolve));
  try {
    const origin = `http://127.0.0.1:${(server.address() as { port: number }).port}`;
    // Two origins are exercised even when the first round has a failing check.
    const child = spawn(process.execPath, [cli, origin, origin], { stdio: ['ignore', 'pipe', 'pipe'] });
    let stdout = '', stderr = '';
    child.stdout.on('data', chunk => { stdout += chunk; });
    child.stderr.on('data', chunk => { stderr += chunk; });
    const code = await new Promise<number | null>((resolve, reject) => {
      child.once('error', reject); child.once('close', resolve);
    });
    return { code, stdout, stderr, requests };
  } finally {
    server.closeAllConnections();
    await new Promise<void>(resolve => server.close(() => resolve()));
  }
}

it('checks both origins with only unsigned GETs and accepts missing or present cards', async () => {
  const result = await run('healthy');
  expect(result.code, result.stderr).toBe(0);
  expect(result.stderr).toBe('');
  expect(result.stdout).toContain('social smoke: 0/14 checks failed');
  expect(result.requests).toEqual([...paths, ...paths].map(path => ({ path, method: 'GET', authorization: false, body: 0 })));
});

it('reports an unavailable star count, a rotated island key and a mismatched CSP script without hiding later checks', async () => {
  const result = await run('failed');
  expect(result.code).toBe(1);
  expect(result.stdout).toContain('social smoke: 3/14 checks failed');
  expect(result.stderr).toContain('island public key differs from the one pinned in the app');
  expect(result.requests.map(request => request.path)).toEqual([...paths, ...paths]);
  expect(result.stderr).toContain('expected HTTP 200, got 503');
  expect(result.stderr).toContain('invitation script does not match CSP hash');
  expect(result.stdout + result.stderr).not.toContain('PRIVATE_RESPONSE');
});

it('does not follow redirects or echo a malformed response body', async () => {
  const result = await run('bad-json-and-redirect');
  expect(result.code).toBe(1);
  expect(result.stdout).toContain('social smoke: 2/14 checks failed');
  expect(result.requests.map(request => request.path)).toEqual([...paths, ...paths]);
  expect(result.stderr).toContain('invalid JSON response');
  expect(result.stderr).toContain('expected HTTP 200, got 302');
  expect(result.stdout + result.stderr).not.toContain('PRIVATE_RESPONSE');
});
