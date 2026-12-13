import { setImmediate as nextTurn } from 'node:timers/promises';
import { runInNewContext } from 'node:vm';
import { afterEach, expect, it, vi } from 'vitest';
import worker from '../src/index';
import { resetBetaCache } from '../src/beta';
import { KEY_PREFIX, keyId } from '../src/beta-auth';
import { PAGE_SCRIPT } from '../src/download-page';
import { makeCtx, makeEnv } from './fakes';

afterEach(() => { resetBetaCache(); vi.restoreAllMocks(); });

it.each([
  { from: 'multiple routes', initialRoutes: ['cn', 'global', 'github'], nextRoutes: ['cn', 'global', 'github'], offset: 0, delay: 0 },
  { from: 'Global alone', initialRoutes: ['global'], nextRoutes: ['cn', 'global'], offset: 0, delay: 0 },
  { from: 'a slow browser clock', initialRoutes: ['global'], nextRoutes: ['cn', 'global'], offset: -120_000, delay: 0 },
  { from: 'a fast browser clock', initialRoutes: ['global'], nextRoutes: ['cn', 'global'], offset: 120_000, delay: 0 },
  { from: 'a delayed unlock response', initialRoutes: ['global'], nextRoutes: ['cn', 'global'], offset: 0, delay: 120_000 },
])('refreshes release details and retains Global when starting from $from', async ({ initialRoutes, nextRoutes, offset, delay }) => {
  const start = 1_800_000_000_000;
  let now = start;
  vi.spyOn(Date, 'now').mockImplementation(() => now);
  vi.spyOn(console, 'log').mockImplementation(() => {});
  resetBetaCache();
  const secret = 'synthetic-beta-secret-0123456789abcdef', key = 'dsh-k7m3x9qp';
  const { env, bucket, kv } = makeEnv({ BETA_SECRET: secret, CN_BASE_URL: 'https://synthetic.invalid/' });
  kv.values.set(KEY_PREFIX + await keyId(secret, key), JSON.stringify({ label: 'synthetic' }));
  const publish = (version: string, sha: string, routes: string[]) => bucket.objects.set('beta/update.json', {
    bytes: new TextEncoder().encode(JSON.stringify({ version, routes,
      assets: { arm64: { name: `dsh-go-${version}-arm64.apk`, size: 1234, sha256: sha } } })),
    uploaded: new Date(now), customMetadata: {},
  });
  publish('1.0.0', 'ab'.repeat(32), initialRoutes);

  // Only the DOM members used by the delivered script are supplied. Reset
  // radio state from the real response markup when it replaces the card.
  let submit!: (event: { preventDefault(): void }) => void;
  let click!: (event: { preventDefault(): void; target: unknown }) => void;
  let markup = '', selected: string | undefined, focused: string | undefined;
  const routes = ['cn', 'global', 'github'];
  let radios: { id: string; value: string; checked: boolean }[] = [];
  const buttons = routes.map(value => {
    const attributes = new Map<string, string>();
    return { href: '', focus() { focused = value; },
      getAttribute: (name: string) => attributes.get(name) ?? null,
      setAttribute: (name: string, text: string) => attributes.set(name, text),
      removeAttribute: (name: string) => attributes.delete(name) };
  });
  const release = {
    hidden: true,
    get innerHTML() { return markup; },
    set innerHTML(value: string) {
      markup = value;
      selected = /value="([a-z]+)" checked/.exec(value)?.[1];
      radios = Array.from(value.matchAll(/id="(via-\d+)" value="([a-z]+)"/g), ([, id, route]) => ({
        id: id!, value: route!, get checked() { return selected === route; },
        set checked(on: boolean) { if (on) selected = route; },
      }));
    },
    querySelector(selector: string) {
      if (selector.includes(':checked')) return radios.find(radio => radio.checked) ?? null;
      const value = /\[value="([a-z]+)"\]/.exec(selector)?.[1];
      if (value) return radios.find(radio => radio.value === value) ?? null;
      const index = /\.p([0-9]+)/.exec(selector)?.[1];
      const panes = Array.from(markup.matchAll(/data-route="([a-z]+)"/g), match => match[1]);
      return buttons[routes.indexOf(panes[Number(index ?? 0)]!)] ?? null;
    },
    addEventListener: (_event: string, callback: typeof click) => { click = callback; },
  };
  const elements: Record<string, unknown> = {
    form: { dataset: { lang: 'en' }, addEventListener: (_event: string, callback: typeof submit) => { submit = callback; } },
    key: { value: key, focus() {}, select() {}, setAttribute() {}, addEventListener() {} },
    error: { textContent: '', hidden: true }, submit: { disabled: false }, lock: { hidden: false }, release,
  };
  type Unlocked = { version: string; sha256: string; card: string; url: string };
  const replies: Unlocked[] = [], location = { href: '' };
  let pending!: Promise<Response>;
  const fetch = (path: string, init: RequestInit) => pending = (async () => {
    const request = new Request('https://go.dshtui.com' + path, init);
    Object.defineProperty(request, 'cf', { value: { country: 'CN' } });
    const response = await worker.fetch(request, env, makeCtx().ctx);
    expect(response.status).toBe(200);
    replies.push(await response.clone().json() as Unlocked);
    if (replies.length === 1) now += delay;
    return response;
  })();
  // Keep the browser's clock separate from the server's, including time spent
  // waiting for the response. No actual wait is needed for these boundaries.
  // Its wall clock is an hour behind and never moves: only the steady clock counts.
  runInNewContext(PAGE_SCRIPT, { document: { getElementById: (id: string) => elements[id] },
    fetch, location, performance: { now: () => now + offset }, Date: { now: () => start - 3_600_000 } });

  submit({ preventDefault() {} });
  await pending; await nextTurn();
  expect(release.innerHTML).toBe(replies[0]!.card);
  expect(radios).toHaveLength(initialRoutes.length > 1 ? initialRoutes.length : 0);
  expect(selected).toBe(initialRoutes.length > 1 ? 'cn' : undefined);
  expect(focused).toBe(initialRoutes.length > 1 ? 'cn' : 'global');
  const globalRadio = radios.find(radio => radio.value === 'global');
  if (globalRadio) globalRadio.checked = true; // Choose Global over the country default when a choice exists.

  now = start + 300_000;
  const normalClick = vi.fn();
  click({ preventDefault: normalClick, target: { closest: () => buttons[1] } });
  await nextTurn();
  expect(normalClick).not.toHaveBeenCalled();
  expect(replies).toHaveLength(1);

  publish('1.0.1', 'cd'.repeat(32), nextRoutes);
  now = start + 600_001;
  click({ preventDefault() {}, target: { closest: () => buttons[1] } });
  await pending; await nextTurn();

  expect(replies).toHaveLength(2);
  expect(replies[1]).toMatchObject({ version: '1.0.1', sha256: 'cd'.repeat(32) });
  expect(location.href).toBe(replies[1]!.url);
  expect(location.href).toContain('/beta/1.0.1/');
  expect(release.hidden).toBe(false);
  expect(release.innerHTML).toBe(replies[1]!.card);
  expect(release.innerHTML).not.toContain('ab'.repeat(32));
  expect(selected).toBe('global');
  expect(focused).toBe('global');
});
