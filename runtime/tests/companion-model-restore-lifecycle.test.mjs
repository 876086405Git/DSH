// Real 0.3 AgentModel, SessionData, LLM registry, Cordis and HTTP lifetime.
// Owner admission/controller and model metadata timing are controlled; no model request.
import assert from 'node:assert/strict';
import http from 'node:http';
import { once } from 'node:events';
import { mkdtemp, writeFile, rm } from 'node:fs/promises';
import { tmpdir } from 'node:os';
import { join, resolve } from 'node:path';
import { pathToFileURL } from 'node:url';
import test from 'node:test';
import { createCompanionRoutes } from '../bridge/dsh-go-bridge/lib/companion/routes.js';
import { createCompanionPromptContext } from '../bridge/dsh-go-bridge/lib/companion/prompt-context.js';

const preset = 'dsh-go-companion-full';
const endpoint = '/dsh-go/v1/companion/restore-model';
const initial = { provider: 'local-lifecycle', model: 'initial' };
const restored = { provider: 'local-lifecycle', model: 'restored' };

async function fixture(t, pauseModel) {
  const home = await mkdtemp(join(tmpdir(), 'companion-restore-lifecycle-'));
  const previousHome = process.env.DSH_HOME;
  process.env.DSH_HOME = home;
  const modelEntered = Promise.withResolvers(), modelRelease = Promise.withResolvers();
  let ctx, owner, server, routes, generation = 0, lookups = 0, modelCalls = 0;
  const requests = new Set();
  t.after(async () => {
    modelRelease.resolve();
    try {
      for (const request of requests) request.destroy();
      if (server) { server.closeAllConnections(); await new Promise(resolve => server.close(resolve)); }
      await owner?.dispose();
      await ctx?.fiber.dispose();
    } finally {
      if (previousHome === undefined) delete process.env.DSH_HOME;
      else process.env.DSH_HOME = previousHome;
      await rm(home, { recursive: true, force: true });
    }
  });
  const modules = join(resolve(process.env.DSH_PREFIX), 'node_modules', '@deepseek-ai');
  const modulePath = name => pathToFileURL(join(modules, name, 'lib/index.js')).href;
  const { boot } = await import(modulePath('dsh-app-boot'));
  const { LlmAdapter } = await import(modulePath('dsh-llm'));
  const main = join(home, 'main.json');
  await writeFile(main, JSON.stringify([
    'dsh-session-data-persisted', 'dsh-session-store', 'dsh-session-projection',
    'dsh-agent', 'dsh-agent-preset-registry', 'dsh-system-prompt', 'dsh-llm',
    'dsh-tools', 'dsh-tool-registry-native', 'dsh-agent-loop',
  ].map(name => ({ id: name, name: modulePath(name) }))));
  ctx = await boot('dsh', main, [], scope => {
    scope.provide('profileContext', { dir: home, home, installAnchor: join(modules, 'dsh-session/package.json') });
    scope.provide('connection', { admit: () => ({ peer: { principal: { kind: 'owner' } } }) });
  });
  ctx.llm.registerAdapter([initial.provider], new class extends LlmAdapter {
    async resolveModel(provider, model, signal) {
      lookups++;
      modelEntered.resolve();
      if (pauseModel) await modelRelease.promise;
      return super.resolveModel(provider, model, signal);
    }
    stream() { modelCalls++; throw new Error('Model execution is outside this lifecycle test'); }
  }());
  await ctx.agentPresets.register({ id: preset, plugins: [] });
  const { agent } = await ctx.agents.create({ sessionId: 'restore-lifecycle', agentOptions: initial,
    meta: { cwd: home, agentPreset: preset },
    setup: async scope => { await ctx.agentPresets.mount(scope, preset); },
  });
  ctx.provide('sessionController', { resolveAgent: async id => ({ agent: ctx.agents.get(id) }) });
  async function mount() {
    owner = ctx.plugin({ name: `restore-routes-${++generation}`, apply(scope) {
      const context = createCompanionPromptContext();
      routes = createCompanionRoutes({ ctx: scope, promptContext: context, send(res, status, body) {
        res.writeHead(status, { 'content-type': 'application/json' }); res.end(JSON.stringify(body));
      } });
      const ownRoutes = routes;
      scope.effect(() => () => { context.clear(); return ownRoutes.dispose(); });
    } });
    await owner.await();
  }
  await mount();
  const reading = Promise.withResolvers();
  server = http.createServer((req, res) => {
    const onReader = name => {
      if (name !== 'end') return;
      req.off('newListener', onReader);
      reading.resolve(req);
    };
    req.on('newListener', onReader);
    const work = routes.handle(req, res, req.url);
    work.catch(error => res.destroy(error));
  });
  server.listen(0, '127.0.0.1'); await once(server, 'listening');
  function restore(delayed = false) {
    const body = JSON.stringify({ sessionId: agent.id, model: restored });
    const received = Promise.withResolvers();
    const request = http.request({ hostname: '127.0.0.1', port: server.address().port,
      path: endpoint, method: 'POST', headers: { 'content-type': 'application/json', 'content-length': Buffer.byteLength(body) },
    }, response => {
      let text = '';
      response.setEncoding('utf8'); response.on('data', chunk => { text += chunk; });
      response.on('end', () => received.resolve({ status: response.statusCode, body: JSON.parse(text) }));
      response.on('error', received.reject);
    });
    requests.add(request); request.on('error', received.reject);
    if (delayed) request.write(body.slice(0, 1)); else request.end(body);
    return { response: received.promise, finish: () => request.end(body.slice(1)) };
  }
  return { ctx, agent, mount, restore, get owner() { return owner; }, reading: reading.promise,
    modelEntered: modelEntered.promise, release: () => modelRelease.resolve(),
    counts: () => ({ lookups, modelCalls }) };
}

for (const window of ['none', 'body', 'model']) {
  test(`model restoration respects route lifetime: ${window}`, { skip: !process.env.DSH_PREFIX, timeout: 15000 }, async t => {
    const f = await fixture(t, window === 'model');
    const seq = f.agent.session.seq;
    assert.deepEqual(f.agent.model.current(), initial);
    const pending = f.restore(window !== 'model');
    if (window === 'model') await f.modelEntered;
    else assert((await f.reading).listenerCount('end') > 0);
    if (window !== 'none') { await f.owner.dispose(); assert.notEqual(f.owner.state, 2); }
    if (window === 'model') f.release(); else pending.finish();
    const response = await pending.response;
    const observed = { window, status: response.status, beforeSeq: seq, afterSeq: f.agent.session.seq,
      selected: f.agent.model.current(), counts: f.counts() };
    console.log(JSON.stringify(observed));
    assert.equal(response.status, window === 'none' ? 200 : 409);
    if (window !== 'none') {
      assert.deepEqual(f.agent.model.current(), initial);
      assert.equal(f.agent.session.seq, seq);
      await f.mount();
      const fresh = await f.restore().response;
      assert.equal(fresh.status, 200);
    }
    assert.deepEqual(f.agent.model.current(), restored);
    assert.equal(f.agent.session.seq, seq + 1);
    assert.equal(f.agent.session.eventAt(seq).type, 'model/selection');
    assert.equal(f.counts().modelCalls, 0);
  });
}
