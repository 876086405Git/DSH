// Actual 0.3 SessionData, SessionStore and projection modules. The final case
// also mounts the actual JSONL backend and closes/reopens its write handle.
// No AgentLoop, model request, HTTP route or format migration is exercised.
import assert from 'node:assert/strict';
import { createHash } from 'node:crypto';
import { mkdtemp, readFile, rm } from 'node:fs/promises';
import { tmpdir } from 'node:os';
import { join, resolve } from 'node:path';
import { pathToFileURL } from 'node:url';
import test from 'node:test';
import { createCompanionPhoneOwnership } from '../bridge/dsh-go-bridge/lib/companion/phone-ownership.js';

const prefix = process.env.DSH_COMPANION_PHONE_OWNERSHIP_PREFIX;
const integration = (name, run) => test(name, {
  skip: !prefix && 'Set DSH_COMPANION_PHONE_OWNERSHIP_PREFIX to the verified 0.3 companion prefix',
  concurrency: false, timeout: 15000,
}, run);
const recordType = 'plugin:dsh-go/companion-phone-ownership';
const phone = Object.freeze({ archiveId: 'phone-archive', controlRevision: 1, historyAfterSeq: 3 });

async function fixture(t) {
  const root = resolve(prefix), base = join(root, 'node_modules', '@deepseek-ai');
  const pins = JSON.parse(await readFile(new URL('../patches/pins.json', import.meta.url), 'utf8'));
  for (const name of ['dsh-llm', 'dsh-session-store', 'dsh-session-data-persisted']) {
    assert.equal(JSON.parse(await readFile(join(base, name, 'package.json'), 'utf8')).version, '0.3.0-rc.1');
    for (const [path, pin] of Object.entries(pins.patches['companion/' + name + '.diff']['0.3.0-rc.1'])) {
      assert.equal(createHash('sha256').update(await readFile(join(root, path))).digest('hex'), pin.after);
    }
  }
  const load = name => import(pathToFileURL(join(base, name, 'lib/index.js')).href);
  const [cordis, data, store, projections] = await Promise.all([
    load('cordis'), load('dsh-session-data-persisted'), load('dsh-session-store'), load('dsh-session-projection'),
  ]);
  const home = await mkdtemp(join(tmpdir(), 'companion-phone-owner-')), mounts = new Set();
  const previousHome = process.env.DSH_HOME;
  process.env.DSH_HOME = home;
  t.after(async () => {
    try { for (const mount of mounts) await mount.close(); }
    finally {
      if (previousHome === undefined) delete process.env.DSH_HOME;
      else process.env.DSH_HOME = previousHome;
      await rm(home, { recursive: true, force: true });
    }
  });
  async function start({ persistent = false } = {}) {
    const ctx = new cordis.Context(), sessions = [];
    let closing;
    const mounted = {
      ctx,
      close() {
        return closing ??= (async () => {
          try { for (const { value } of sessions) await value.close(); }
          finally {
            for (const { detach } of sessions) detach();
            await ctx.fiber.dispose();
          }
        })();
      },
    };
    mounts.add(mounted);
    ctx.provide('profileContext', { installAnchor: join(base, 'dsh-session/package.json') });
    for (const module of [data, store, projections]) await ctx.plugin(module.default);
    if (persistent) {
      const jsonl = await load('dsh-session-persistence-jsonl');
      await ctx.plugin(jsonl, { root: join(home, 'sessions'), compression: 'none', listConcurrency: 1 });
    }
    const ownership = await createCompanionPhoneOwnership(ctx);
    assert.equal(ownership.supported, true, 'the installed SessionStore record implementation is available');
    async function attach(id, mode = 'create') {
      const value = mode === 'create' ? await ctx.get('sessionData').create(id, { cwd: home })
        : await ctx.get('sessionData').open(id, { mode: 'write' });
      try {
        const session = ctx.get('sessions').prepare(value, { mode });
        await value.flush();
        const detach = ctx.get('sessions').enter(session);
        sessions.push({ value, detach });
        ctx.get('sessions').announce(session);
        return session;
      } catch (error) { await value.close(); throw error; }
    }
    return Object.assign(mounted, { ownership, attach });
  }
  return { start, store };
}

integration('0.3 phone ownership records stay off the message surface and refold from copied history', async t => {
  const f = await fixture(t), mounted = await f.start(), session = await mounted.attach('phone-fold');
  mounted.ownership.bind(session, phone);
  assert.deepEqual(mounted.ownership.read(session), phone);
  assert.deepEqual(session.deriveMessages(), []);
  const events = JSON.parse(JSON.stringify(session.snapshotEvents()));
  const records = events.filter(event => event.type === recordType);
  assert.equal(records.length, 1);
  assert.deepEqual(f.store.pluginRecordOf(records[0]).data, { v: 1, sessionId: session.id, ...phone });
  const copied = await mounted.ctx.get('sessionData').create(session.id, {}, { seed: events });
  try {
    const detached = f.store.Session.fromData(copied, { mode: 'create' });
    assert.deepEqual(mounted.ownership.read(detached), phone);
    assert.deepEqual(detached.deriveMessages(), []);
  } finally { await copied.close(); }
});

integration('0.3 phone ownership adopts monotonic controls once and rejects stale controls without appending', async t => {
  const f = await fixture(t), mounted = await f.start(), session = await mounted.attach('phone-adopt');
  mounted.ownership.bind(session, phone);
  const before = session.seq;
  mounted.ownership.bind(session, phone, { adopt: true });
  assert.equal(session.seq, before);
  assert.throws(() => mounted.ownership.bind(session, { ...phone, controlRevision: 0 }, { adopt: true }),
    { code: 'companion/memory-context-stale' });
  assert.equal(session.seq, before);
  const next = { ...phone, controlRevision: 2, historyAfterSeq: 5 };
  mounted.ownership.bind(session, next, { adopt: true });
  assert.equal(session.seq, before + 1);
  assert.deepEqual(mounted.ownership.read(session), next);
  assert.equal(f.store.pluginRecordOf(session.snapshotEvents().at(-1)).data.v, 2);
});

integration('0.3 phone ownership preserves cleanliness and rejects malformed persisted ownership', async t => {
  const f = await fixture(t), mounted = await f.start(), session = await mounted.attach('phone-active');
  session.append('turn/start', { turn: 1 });
  session.append('turn/end', { turn: 1, reason: { kind: 'completed' } });
  const before = session.seq;
  assert.throws(() => mounted.ownership.bind(session, phone), { code: 'companion/memory-context-stale' });
  assert.equal(session.seq, before);
  const invalid = await mounted.attach('phone-invalid');
  mounted.ownership.bind(invalid, phone);
  f.store.appendPluginRecord(invalid, recordType, { v: 99, sessionId: invalid.id, ...phone });
  assert.equal(mounted.ownership.read(invalid), undefined);
  assert.throws(() => mounted.ownership.bind(invalid, phone, { adopt: true }), { code: 'companion/memory-context-stale' });
});

integration('0.3 phone ownership flush uses the live Session checkpoint and preserves its failure', async t => {
  const f = await fixture(t), mounted = await f.start(), session = await mounted.attach('phone-flush');
  mounted.ownership.bind(session, phone);
  await assert.rejects(mounted.ownership.flush(session), { code: 'companion/phone-memory-unavailable' });
  let flushes = 0;
  const failure = new Error('synthetic checkpoint failure');
  let fail = false;
  mounted.ctx.on('session/flush', actual => {
    assert.equal(actual, session); flushes++;
    if (fail) throw failure;
  });
  await mounted.ownership.flush(session);
  assert.equal(flushes, 1);
  fail = true;
  await assert.rejects(mounted.ownership.flush(session), error => error === failure);
  assert.equal(flushes, 2);
});

integration('0.3 phone ownership survives an actual JSONL close and reopen without duplicate ownership', async t => {
  const f = await fixture(t), first = await f.start({ persistent: true }), session = await first.attach('phone-durable');
  first.ownership.bind(session, phone);
  await first.ownership.flush(session);
  await first.close();
  const second = await f.start({ persistent: true }), restored = await second.attach('phone-durable', 'restore');
  assert.deepEqual(second.ownership.read(restored), phone);
  assert.deepEqual(restored.deriveMessages(), []);
  const before = restored.seq;
  second.ownership.bind(restored, phone, { adopt: true });
  assert.equal(restored.seq, before);
  const next = { ...phone, controlRevision: 2, historyAfterSeq: 7 };
  second.ownership.bind(restored, next, { adopt: true });
  await second.ownership.flush(restored);
  const reader = await second.ctx.get('sessionPersistence').open(restored.id, 'read');
  try {
    const records = (await reader.read()).events.filter(event => event.type === recordType);
    assert.equal(records.length, 2);
    assert.deepEqual(f.store.pluginRecordOf(records.at(-1)).data, { v: 2, sessionId: restored.id, ...next });
  } finally { await reader.close(); }
});
