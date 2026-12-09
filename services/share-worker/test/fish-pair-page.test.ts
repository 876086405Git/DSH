import { createHash } from 'node:crypto';
import { runInNewContext } from 'node:vm';
import { it, expect } from 'vitest';
import { makeEnv, serve, workerFirst } from './fakes';

const url = 'https://go.chimneys.ai/f';
const fragment = '#v1.' + ['f'.repeat(20), 'a'.repeat(43), 'b'.repeat(43), 'c'.repeat(22)].join('.');

it('serves the invitation before static assets, including HEAD', async () => {
  const { env } = makeEnv();
  expect(workerFirst('/f')).toBe(true);
  const get = await serve(new Request(url), env);
  const head = await serve(new Request(url, { method: 'HEAD' }), env);
  expect(get.status).toBe(200);
  expect(head.status).toBe(200);
  expect([...head.headers]).toEqual([...get.headers]);
  expect(await head.text()).toBe('');
  expect((await serve(new Request(url, { method: 'POST' }), env)).status).toBe(405);
  expect(get.headers.get('Referrer-Policy')).toBe('no-referrer');
  expect(get.headers.get('X-Frame-Options')).toBe('DENY');
  const html = await get.text();
  expect(html).toContain('href="/download"');
  expect(html).toContain('lang="en"');
  expect(html).toContain('prefers-color-scheme:dark');
  const script = html.match(/<script>([\s\S]*?)<\/script>/)![1]!;
  const hash = createHash('sha256').update(script).digest('base64');
  const csp = get.headers.get('Content-Security-Policy')!;
  expect(csp).toContain("default-src 'none'");
  expect(csp).toContain("script-src 'sha256-" + hash + "'");
  expect(csp).not.toMatch(/connect-src|script-src[^;]*unsafe/);

  const link = { href: '', hidden: true, removeAttribute() { this.href = ''; } };
  const missing = { hidden: false };
  const location = { hash: fragment };
  let update: () => void;
  runInNewContext(script, {
    location, document: { getElementById: (id: string) => id === 'open' ? link : missing },
    window: { addEventListener(event: string, callback: () => void) {
      expect(event).toBe('hashchange');
      update = callback;
    } },
  });
  expect(link.href).toBe('dshgo://go.chimneys.ai/f' + fragment);
  const next = fragment.replace('f'.repeat(20), '1'.repeat(20));
  for (const hash of [next, '', '#v0.invalid', fragment + '.extra', fragment]) {
    location.hash = hash;
    update!();
    const valid = hash === next || hash === fragment;
    expect(link.href).toBe(valid ? 'dshgo://go.chimneys.ai/f' + hash : '');
    expect(link.hidden).toBe(!valid);
    expect(missing.hidden).toBe(valid);
  }
});
