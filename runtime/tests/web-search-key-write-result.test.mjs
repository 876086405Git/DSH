// Use the shipped Web Search factory, its public slot actions, and the real
// bundled SettingsFormModel. Snapshot stores, scopes, RPC replies and the
// effect/slot boundary are adapters; no React, Host, credentials or network run.
// DSH_PREFIX=<patched prefix> node --test runtime/tests/web-search-key-write-result.test.mjs
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { join, resolve } from 'node:path';
import test from 'node:test';
import { setImmediate as settle } from 'node:timers/promises';
import { runInNewContext } from 'node:vm';
import { settingsFormFixture } from './support/web-settings-form-fixture.mjs';

if (!process.env.DSH_PREFIX) throw Error('Set DSH_PREFIX to the pinned test prefix');
const packages = join(resolve(process.env.DSH_PREFIX), 'node_modules/@deepseek-ai');
const pagePath = join(packages, 'dsh-client-ui-settings-web-search/lib/client.js');
const primitives = settingsFormFixture(packages);

function peer(name) {
  switch (name) {
    case '@deepseek-ai/dsh-client-store': return primitives.store;
    case '@deepseek-ai/dsh-client-ui-primitives/client': return primitives;
    // The factory registers its component, but this fixture does not render it.
    case 'react':
    case 'react/jsx-runtime': return {};
    default: throw Error(`Unexpected browser peer: ${name}`);
  }
}

let api;
runInNewContext(readFileSync(pagePath, 'utf8'), {
  queueMicrotask,
  window: { __ModuleLoader__: { load(entry) {
    assert.equal(entry.id, '@deepseek-ai/dsh-client-ui-settings-web-search');
    api = entry.factory(peer);
  } } },
}, { filename: pagePath });
assert.equal(typeof api?.apply, 'function');

const REF = 'DEEPSEEK_API_KEY';
const NEXT_REF = 'FIXTURE_NEXT_API_KEY';
const DRAFT = 'fixture-replacement-not-a-real-key';
const ok = value => ({ ok: true, value });
const refused = () => ({
  ok: false,
  error: { code: 'credential/rejected', message: 'fixture publication refused' },
});
const described = configured => ok({ [REF]: { configured, writable: true } });

async function fixture(t, { configured = true, writes, readback } = {}) {
  const disposers = [];
  const waiters = new Set();
  const registrations = new Map();
  const writeReplies = [...writes];
  const calls = [];
  const configuredRefs = new Map([[REF, configured]]);
  const reads = [];
  let closed = false;
  const scope = (value) => ({
    ...primitives.store.createSnapshotStore({
      status: 'ready', writable: true, revision: 1, base: value, value, user: {},
    }),
    mutate() { throw Error('A key-only edit must use credentials, not settings.mutate'); },
  });
  const scopes = new Map([
    ['web', scope({ searchProvider: 'deepseek-official', fetchProvider: 'http' })],
    ['web-search-deepseek', scope({ apiKeyEnv: REF, baseURL: '', maxUses: 5 })],
    ['web-deepseek-api', scope({ apiKeyEnv: REF, baseURL: '', count: 10 })],
  ]);
  function close() {
    if (closed) return;
    closed = true;
    // Every RPC adapter settles immediately. Release only test-side listeners
    // if an assertion or the bounded test timeout interrupts an awaiting save.
    for (const waiter of waiters) {
      waiter.off();
      waiter.resolve();
    }
    waiters.clear();
    for (const dispose of disposers.reverse()) dispose?.();
  }
  t.after(close);
  const ctx = {
    on: () => () => {},
    effect(setup) {
      const dispose = setup();
      disposers.push(dispose);
      return dispose;
    },
    locale: { register: () => () => {}, bind: () => key => key },
    slots: {
      inject(name, mount) {
        assert.equal(name, 'plugins.item');
        return mount();
      },
      register(options, component) {
        assert.equal(options.name, 'plugins.item');
        assert.equal(registrations.has(options.id), false);
        const entry = { options, component };
        registrations.set(options.id, entry);
        return () => { registrations.delete(options.id); };
      },
    },
    configForms: {
      get(namespace) {
        assert(scopes.has(namespace), `Unexpected settings scope: ${namespace}`);
        return scopes.get(namespace);
      },
      whileServed(namespaces, mount) {
        assert.deepEqual([...namespaces], ['web']);
        return mount();
      },
    },
    remote: {
      $on: () => () => {},
      web: { async listProviders() { return ok({ search: [{ id: 'deepseek-official' }], fetch: [{ id: 'http' }] }); } },
      credentials: {
        async describe(refs) {
          for (const ref of refs) assert([REF, NEXT_REF].includes(ref));
          reads.push([...refs]);
          if (calls.length > 0 && readback) return readback();
          return ok(Object.fromEntries([...refs].map(ref => [ref,
            { configured: configuredRefs.get(ref) ?? false, writable: true }])));
        },
        async set(ref, value) {
          calls.push({ ref, value });
          const result = await writeReplies.shift();
          assert(result, 'Unexpected extra credential write');
          if (result.ok) configuredRefs.set(ref, true);
          return result;
        },
      },
    },
  };
  api.apply(ctx);
  const registration = registrations.get('web-search');
  assert(registration, 'apply must register the actual Web Search page');
  const actions = registration.options.inject();
  const store = actions.hooks.webSearchCard;
  // Drain the constructor's already-scheduled credential read, including the
  // cross-realm Promise continuation. This is an event turn, not a timed sleep.
  await settle();
  assert.equal(store.getSnapshot().legacyKey.configured, configured);
  assert.equal(store.getSnapshot().legacyKey.writable, true);
  return {
    calls,
    reads,
    state: () => store.getSnapshot(),
    edit: () => actions.edit('legacyApiKey', DRAFT),
    changeReference() {
      const legacy = scopes.get('web-search-deepseek');
      const current = legacy.getSnapshot();
      legacy.set({ ...current, revision: 2,
        base: { ...current.base, apiKeyEnv: NEXT_REF },
        value: { ...current.value, apiKeyEnv: NEXT_REF } });
    },
    async save() {
      assert.equal(store.getSnapshot().saving, false);
      const completion = Promise.withResolvers();
      let started = false;
      const off = store.subscribe(() => {
        if (store.getSnapshot().saving) started = true;
        else if (started) completion.resolve();
      });
      const waiter = { off, resolve: completion.resolve };
      waiters.add(waiter);
      try {
        // Use the same fire-and-forget action injected into the real Save button.
        actions.save();
        assert.equal(started, true, 'The existing Save action must start a write');
        await completion.promise;
      } finally {
        off();
        waiters.delete(waiter);
      }
    },
  };
}

function retained(f) {
  assert.equal(f.state().legacyKey.text, DRAFT);
  assert.equal(f.state().dirty, true);
  assert.equal(f.state().failed, true);
  assert.equal(f.state().saving, false);
}

function cleared(f) {
  assert.equal(f.state().legacyKey.text, '');
  assert.equal(f.state().dirty, false);
  assert.equal(f.state().failed, false);
  assert.equal(f.state().saving, false);
}

function submitted(f, count) {
  assert.deepEqual(f.calls, Array.from({ length: count }, () => ({ ref: REF, value: DRAFT })));
}

test('a refused key replacement preserves its draft despite an already configured key and retries without retyping',
{ timeout: 10000 }, async t => {
  const f = await fixture(t, { writes: [refused(), ok(undefined)] });
  f.edit();
  await f.save();
  submitted(f, 1);
  assert.equal(f.state().legacyKey.configured, true);
  retained(f);
  await f.save();
  submitted(f, 2);
  cleared(f);
});

test('an acknowledged key write with a configured readback clears the staged value',
{ timeout: 10000 }, async t => {
  const f = await fixture(t, { writes: [ok(undefined)] });
  f.edit();
  await f.save();
  submitted(f, 1);
  assert.equal(f.state().legacyKey.configured, true);
  cleared(f);
});

test('an acknowledged write still retains its draft when the readback is unconfigured',
{ timeout: 10000 }, async t => {
  const f = await fixture(t, {
    writes: [ok(undefined)], readback: () => described(false),
  });
  f.edit();
  await f.save();
  submitted(f, 1);
  assert.equal(f.state().legacyKey.configured, false);
  retained(f);
});

test('a failed readback retains the draft and releases saving for both a remote refusal and a local throw',
{ timeout: 10000 }, async t => {
  // Ordinary transport/business failures resolve RemoteResult. The throw is a
  // separate local-interface boundary, not a claim about the network contract.
  for (const readback of [
    () => ({ ok: false, error: { code: 'gateway/internal', message: 'fixture read unavailable' } }),
    () => { throw Error('fixture local read assembly fault'); },
  ]) {
    const f = await fixture(t, { writes: [ok(undefined)], readback });
    f.edit();
    await f.save();
    submitted(f, 1);
    assert.equal(f.state().legacyKey.configured, true);
    retained(f);
  }
});

test('an initially unconfigured key stays staged after refusal and the next explicit save can configure it',
{ timeout: 10000 }, async t => {
  const f = await fixture(t, { configured: false, writes: [refused(), ok(undefined)] });
  f.edit();
  await f.save();
  submitted(f, 1);
  assert.equal(f.state().legacyKey.configured, false);
  retained(f);
  await f.save();
  submitted(f, 2);
  assert.equal(f.state().legacyKey.configured, true);
  cleared(f);
});

test('an in-flight write keeps its captured reference when the visible reference changes',
{ timeout: 10000 }, async t => {
  const write = Promise.withResolvers();
  const f = await fixture(t, { writes: [write.promise] });
  f.edit();
  const saving = f.save();
  await settle();
  submitted(f, 1);
  f.changeReference();
  await settle();
  assert.equal(f.state().legacyKey.ref, NEXT_REF);
  assert.equal(f.state().legacyKey.configured, false);
  assert.equal(f.state().legacyKey.text, '');
  write.resolve(ok(undefined));
  await saving;
  submitted(f, 1);
  assert.equal(f.state().legacyKey.ref, NEXT_REF);
  assert.equal(f.state().legacyKey.configured, false,
    'the successful old-reference readback must not mark the new reference configured');
  assert(f.reads.some(refs => refs.includes(REF) && refs.includes(NEXT_REF)),
    'the real readback asks about both the visible and written references');
});
