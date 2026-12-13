import { setImmediate as nextTurn } from 'node:timers/promises';
import { runInNewContext } from 'node:vm';
import { expect, it, vi } from 'vitest';
import { PAGE_SCRIPT, releaseCard } from '../src/download-page';

it.each([
  { failure: 'a request failure', message: 'offline' as const,
    respond: () => Promise.reject(new TypeError('synthetic offline')) },
  { failure: 'an interrupted 200 response body', message: 'offline' as const,
    respond: () => Promise.resolve(new Response(new ReadableStream({
      start(controller) { controller.error(new TypeError('synthetic interrupted response')); },
    }), { status: 200, headers: { 'Content-Type': 'application/json' } })) },
  { failure: 'HTTP 403', message: 'invalid' as const,
    respond: () => Promise.resolve(Response.json({ error: 'invalid_key' }, { status: 403 })) },
  { failure: 'HTTP 404', message: 'none' as const,
    respond: () => Promise.resolve(Response.json({ error: 'no_release' }, { status: 404 })) },
  { failure: 'HTTP 429', message: 'busy' as const,
    respond: () => Promise.resolve(Response.json({ error: 'too_many_attempts' }, { status: 429 })) },
])('shows $failure during an expired-link refresh and lets the same key retry', async ({ respond, message }) => {
  // Run the delivered script with only its used DOM members. This checks
  // interaction state; it does not emulate browser rendering or networking.
  let now = 1_800_000_000_000;
  let submit!: (event: { preventDefault(): void }) => void;
  let click!: (event: { preventDefault(): void; target: unknown }) => void;
  const attributes = new Map<string, string>();
  const link = {
    href: '/beta/1.0.0/app.apk?old', focus() {},
    getAttribute: (name: string) => attributes.get(name) ?? null,
    setAttribute: (name: string, value: string) => attributes.set(name, value),
    removeAttribute: (name: string) => attributes.delete(name),
  };
  const form = {
    dataset: { lang: 'en', busy: 'Busy', none: 'No release', invalid: 'Invalid key',
      offline: 'Network unavailable', empty: 'Enter key', checking: 'Checking', unlock: 'Unlock' },
    addEventListener: (_event: string, callback: typeof submit) => { submit = callback; },
  };
  const input = { value: 'dsh-k7m3x9qp', focus() {}, select() {}, setAttribute() {}, addEventListener() {} };
  const error = { textContent: '', hidden: true };
  const button = { disabled: false, textContent: 'Unlock' };
  const lock = { hidden: false };
  const release = {
    hidden: true, innerHTML: '',
    querySelector: (selector: string) => selector.startsWith('input[') ? null : link,
    addEventListener: (_event: string, callback: typeof click) => { click = callback; },
  };
  const elements: Record<string, unknown> = { form, key: input, error, submit: button, lock, release };
  const location = { href: '' };
  const freshUrl = '/beta/1.0.0/app.apk?fresh';
  const freshCard = releaseCard('en', {
    build: { version: '1.0.0', build: null, name: 'app.apk', size: 1234, sha256: 'ab'.repeat(32),
      publishedAt: null, notes: { zh: '', en: '' }, routeIds: ['global'], onDl: false },
    routes: [{ id: 'global', url: freshUrl }], selected: 'global',
  });
  const fetch = vi.fn()
    .mockResolvedValueOnce(Response.json({ card: '<p>Original release</p>', expiresAt: now + 600_000 }))
    .mockImplementationOnce(respond)
    .mockResolvedValueOnce(Response.json({ card: '<p>Retry release</p>', expiresAt: now + 1_200_000 }))
    .mockResolvedValueOnce(Response.json({ card: freshCard, url: freshUrl, expiresAt: now + 1_800_000 }));
  // A sleeping device's steady clock stands still; its wall clock runs out.
  runInNewContext(PAGE_SCRIPT, { document: { getElementById: (id: string) => elements[id] },
    fetch, location, performance: { now: () => 0 }, Date: { now: () => now } });

  submit({ preventDefault() {} });
  await nextTurn();
  expect(lock.hidden).toBe(true);
  expect(release.hidden).toBe(false);
  expect(button.disabled).toBe(false);

  now += 600_001;
  const preventDefault = vi.fn();
  click({ preventDefault, target: { closest: () => link } });
  await nextTurn();
  expect(preventDefault).toHaveBeenCalledOnce();
  expect(error.textContent).toBe(form.dataset[message]);
  expect(error.hidden).toBe(false);
  expect(lock.hidden).toBe(false);
  expect(release.hidden).toBe(true);
  expect(location.href).toBe('');
  expect(link.getAttribute('aria-disabled')).toBeNull();

  submit({ preventDefault() {} });
  await nextTurn();
  expect(error.hidden).toBe(true);
  expect(lock.hidden).toBe(true);
  expect(release.hidden).toBe(false);
  expect(release.innerHTML).toBe('<p>Retry release</p>');
  expect(button.disabled).toBe(false);
  expect(fetch.mock.calls.map(([path, init]) => [path, JSON.parse(init.body)])).toEqual(
    Array.from({ length: 3 }, () => ['/beta/api/unlock', { key: input.value, lang: 'en' }]),
  );

  now += 600_000;
  click({ preventDefault() {}, target: { closest: () => link } });
  await nextTurn();
  expect(location.href).toBe('/beta/1.0.0/app.apk?fresh');
  expect(link.href).toBe(location.href);
  expect(link.getAttribute('aria-disabled')).toBeNull();
});
