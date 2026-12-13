// Actual Agent/Session/JSONL/Approval/Gateway services. Remote principals and the
// inherited controller/permission selection remain explicit fixture peers.
import assert from 'node:assert/strict';
import { mkdtemp, mkdir, open, realpath, writeFile, utimes } from 'node:fs/promises';
import { createRequire } from 'node:module';
import { join } from 'node:path';
import { pathToFileURL } from 'node:url';
import { createFixture } from './companion-recall-engine.mjs';
import { openCompanionTaskStore } from '../../bridge/dsh-go-bridge/lib/companion/task-store.js';
import { createNotesExecutionOwner } from '../../bridge/dsh-go-bridge/lib/companion/task-execution.js';
import { createNotesToTodosRunner } from '../../bridge/dsh-go-bridge/lib/companion/notes-to-todos.js';

export const tick = () => new Promise(resolve => setImmediate(resolve));
const deferred = () => Promise.withResolvers();
export async function waitFor(read, message = 'expected real runtime event') {
  const deadline = Date.now() + 5000;
  for (;;) { const value = read(); if (value) return value;
    assert(Date.now() < deadline, message); await tick(); }
}

export async function createTaskEngine(t, { model = false, home, keepHome = false, persistence = true,
  policy = 'ask', transport, resume = false } = {}) {
  const f = await createFixture({ prefix: process.env.DSH_PREFIX, withRecall: false, home, keepHome, transport });
  const clients = [], owned = [];
  t.after(async () => {
    for (const client of clients) client.abort.abort();
    await Promise.allSettled(clients.map(client => client.finished));
    for (const dispose of owned.reverse()) await dispose();
    await f.dispose();
  });
  const mount = async (name, config = {}) => {
    const id = await f.ctx.loader.create({ id: 'task-' + name,
      name: pathToFileURL(join(f.engine.base, name, 'lib/index.js')).href, config });
    const entry = f.ctx.loader.resolve(id);
    await entry.fiber.await();
    return entry;
  };
  if (persistence) await mount('dsh-session-persistence-jsonl', { root: join(f.home, 'sessions'), compression: 'none' });
  await mount('dsh-typert-registry');
  await mount('dsh-api-remote-access');
  await mount('dsh-user-approval', { policy });
  await mount('dsh-api-gateway');
  await mount('dsh-api-remotes');
  const { agent } = resume
    ? await f.ctx.agents.resume({ resumeSessionId: 'task-approval-real', agentOptions: model ? f.route : {},
      setup: async scope => { await f.ctx.agentPresets.mount(scope, 'ordinary'); } })
    : await f.createAgent('task-approval-real', { preset: 'ordinary', options: model ? f.route : {} });
  const gateway = f.ctx.get('typertGateway'), approval = agent.ctx.get('approval');
  const require = createRequire(new URL('../../bridge/dsh-go-bridge/lib/companion/task-execution.js', import.meta.url));
  const gatewayPath = require.resolve('@deepseek-ai/dsh-api-gateway');
  assert.equal(await realpath(gatewayPath), await realpath(join(f.engine.base, 'dsh-api-gateway/lib/index.js')));
  const { dshGoBindTaskDelivery } = await import(pathToFileURL(gatewayPath));
  const bindingFile = join(f.home, 'task-binding.json');
  async function persist(binding) {
    const handle = await open(bindingFile, 'w', 0o600);
    try { await handle.writeFile(JSON.stringify(binding)); await handle.sync(); }
    finally { await handle.close(); }
  }
  async function client(kind = 'owner') {
    const abort = new AbortController();
    const peer = { ctx: f.ctx, signal: abort.signal, principal: { kind }, interactions: 'answer' };
    const source = await gateway.wireStream.open('$events', { args: {} }, undefined, peer, abort.signal);
    const iterator = source[Symbol.asyncIterator]();
    const first = await iterator.next();
    assert.equal(first.value.type, 'ready');
    const c = { abort, peer, id: first.value.clientId, frames: [], iterator, firstFrame: deferred() };
    c.finished = (async () => { for (;;) {
      const next = await iterator.next();
      if (next.done) return;
      c.frames.push(next.value);
      c.firstFrame.resolve(next.value);
    } })();
    clients.push(c); return c;
  }
  async function answer(c, eventId, outcome = 'allowed-once') {
    return gateway.dispatchRpc('$events/result', { args: { clientId: c.id, eventId,
      outcome: { kind: 'result', value: outcome } } }, c.abort.signal, c.peer);
  }
  return { ...f, agent, gateway, approval, dshGoBindTaskDelivery, gatewayPath,
    bindingFile, persist, client, answer, mount, cleanup: dispose => owned.push(dispose) };
}

export async function createTaskFixture(t, { full = false, approvalPolicy = 'ask',
  receipts = false, pause = false, realRunner = false, model = true } = {}) {
  const home = await mkdtemp(join(process.env.DSH_TASK_FS_ROOT ?? process.cwd(), 'task-execution-real-'));
  const f = await createTaskEngine(t, { home, policy: approvalPolicy });
  await f.mount('dsh-storage');
  await f.mount('dsh-storage-json', { root: join(home, 'storage') });
  await f.mount('dsh-storage-domain', { backend: 'json' });
  const policyEntry = await f.mount('dsh-sandbox-policy', { mode: 'read-only', workspaceRoot: home });
  await f.mount('dsh-fs-sandbox', { cwd: home });
  let modelEntry;
  if (model) modelEntry = await f.mount('dsh-agent-default-model', f.route);
  const source = full ? await f.createAgent('source-session', { options: model ? f.route : {} }) : undefined;
  if (source) f.cleanup(() => source.dispose());
  const origin = source?.agent;
  const facility = f.ctx.get('storageDomain'), fs = f.ctx.get('fs');
  let store = await openCompanionTaskStore({ facility, fs });
  f.cleanup(() => store.close());
  const notes = join(home, 'notes');
  await mkdir(notes);
  const identity = { v: 1, hostStoreId: store.hostStoreId };
  const { folderRef } = await store.bindFolder({ ...identity, path: notes });
  const inputs = [];
  for (let index = 0; index < (receipts ? 4 : 1); index++) {
    const name = receipts ? `receipt-${index}.txt` : 'one.md';
    const path = join(notes, name);
    await writeFile(path, receipts ? 'Synthetic receipt\nTotal: 1.00\n' : 'TODO: bring notes\n');
    await utimes(path, new Date('2026-11-20T12:00:00Z'), new Date('2026-11-20T12:00:00Z'));
    if (receipts) {
      const input = await store.bindInput({ ...identity, kind: 'host.receipts_to_sheet', folderRef, name });
      inputs.push({ sourceRef: input.sourceRef, version: input.version });
    }
  }
  await store.create({ ...identity, taskId: 'task-1', taskRev: 1,
    kind: receipts ? 'host.receipts_to_sheet' : 'host.notes_to_todo',
    origin: { sourceSessionId: full ? 'full:phone-room' : 'light:phone-room', messageId: 'message-1', itemNo: 0 },
    hostSessionId: origin?.id ?? null, deadlineAtMs: null,
    afterExit: pause ? 'pause' : 'continue', allowQueue: true,
    args: receipts ? { inputs, outputDirRef: folderRef, outputName: 'receipts.xlsx', writeMode: 'createNew' }
      : { folderRef, outputDirRef: folderRef, localDate: '2026-11-20', timeZone: 'Asia/Shanghai',
        dateBy: 'modified', outputName: 'todo.md', writeMode: 'createNew' } });
  let foreground = false, execution = createNotesExecutionOwner(f.ctx, store), runner;
  const agents = f.ctx.get('agents'), creates = [], resumes = [];
  for (const [method, seen, key] of [['create', creates, 'sessionId'], ['resume', resumes, 'resumeSessionId']]) {
    const actual = agents[method].bind(agents);
    t.mock.method(agents, method, options => {
      assert.equal(store.read('task-1').execution.agentId, options[key], 'reserve the original ID before the real factory');
      seen.push({ id: options[key], meta: options.meta, agentOptions: options.agentOptions });
      return actual(options);
    });
  }
  const attach = () => {
    if (realRunner) {
      runner = createNotesToTodosRunner({ ctx: f.ctx, store, execution });
      store.attachRunner({ wake: id => runner.wake(id), foreground: (...args) => runner.foreground(...args),
        foregroundActive: (...args) => runner.foregroundActive(...args),
        async stop() { await runner.stop(); await execution.close(); } });
    } else if (pause) store.attachRunner({ wake() {}, async stop() {},
      foreground() { assert.fail('foreground HTTP ownership is outside this fixture'); },
      foregroundActive: (id, rev) => foreground && id === 'task-1' && rev === 1 });
  };
  attach();
  f.cleanup(async () => { await runner?.stop(); await execution.close(); });
  const client = await f.client();
  return { ...f, origin, source, notes, fs, client, creates, resumes,
    get store() { return store; }, get execution() { return execution; },
    async card(index = 0) { return waitFor(() => client.frames.filter(frame => frame.type === 'waterfall')[index]); },
    reply: (card, outcome = 'allowed-once') => f.answer(client, card.eventId, outcome),
    setForeground: value => { foreground = value; },
    async setModel(value) {
      if (origin) origin.model.select(value);
      else if (modelEntry) await modelEntry.update({ config: value });
      else modelEntry = await f.mount('dsh-agent-default-model', value);
    },
    async setPolicy(value) {
      if (origin) (await f.engine.load('dsh-sandbox-policy')).setSandboxMode(origin.session, value);
      else await policyEntry.update({ config: { mode: value, workspaceRoot: home } });
    },
    async reopen() { await execution.close(); execution = createNotesExecutionOwner(f.ctx, store); return execution; },
    async restartStore() {
      await store.close();
      store = await openCompanionTaskStore({ facility, fs });
      execution = createNotesExecutionOwner(f.ctx, store); attach();
      for (const id of store.runnable()) store.wake(id);
    },
  };
}
