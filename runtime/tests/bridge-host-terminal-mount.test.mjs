// Actual Host manager and the installed engine's screen helpers; dependency
// transitions are controlled public Context callbacks, not a complete Cordis
// engine or a native PTY.
import assert from 'node:assert/strict';
import { tmpdir } from 'node:os';
import { join, resolve } from 'node:path';
import { test } from 'node:test';
import { loadTerminalEngine } from '../bridge/dsh-go-bridge/lib/terminals/engine.js';
import { mountHostTerminals } from '../bridge/dsh-go-bridge/lib/terminals/mount.js';

const prefix = process.env.DSH_PREFIX;
const installAnchor = prefix && join(prefix, 'node_modules/@deepseek-ai/dsh/package.json');
const fixtureAnchor = resolve(import.meta.dirname, 'fixtures/host-terminal-engine/package.json');

const policy = {
  shell: {path: 'controlled-shell', name: 'controlled shell', args: []}, shellCandidates: [],
  maxTerminals: 1, maxCols: 120, maxRows: 60, scrollback: 100,
  maxInputBytes: 4096, maxBufferedBytes: 65536, disposeGraceMs: 50,
  unattendedTimeoutMs: 0, activityPollIntervalMs: 5, cleanupRetryMs: 10000,
};
async function until(check) {
  const end = performance.now() + 5000;
  while (!check()) {
    assert.ok(performance.now() < end, 'Host terminals did not settle');
    await new Promise(resolve => setTimeout(resolve, 2));
  }
}

function fixture(t) {
  const services = {}, scopes = [], handles = [];
  let injectOwner;
  const root = {
    invocation: {peer: {principal: {kind: 'owner'}, signal: new AbortController().signal}},
    logger: {error() {}},
    get(name) { if (name === 'profileContext') return {installAnchor}; },
    provide(name, value) { services[name] = value; },
    effect() {},
    inject(names, callback) { if (names.includes('terminalController')) injectOwner = callback; },
  };
  mountHostTerminals(root);
  t.after(async () => {
    for (const handle of handles) { handle.failure = undefined; handle.release?.(); }
    for (const scope of scopes.reverse()) await scope.stop();
  });
  return {
    remote: services.dshGoHostTerminals, handles,
    activate() {
      const controller = {}, stops = [], spawned = [];
      const fiber = {state: 2, effectiveConfig: policy, provisions: new Set([{name: 'terminalController', value: controller}])};
      fiber.ctx = {fiber};
      const subprocess = {
        async resolveExecutable(path) { return path; },
        async terminalEnvironment() { return {platform: 'posix'}; },
        async spawnTerminal(spec) {
          const end = Promise.withResolvers();
          const handle = {
            pid: 100 + handles.length,
            output: {async *[Symbol.asyncIterator]() { await end.promise; }},
            done: end.promise.then(() => ({exitCode: 0, signal: null})),
            async write() {}, async resize() {},
            async inspectActivity() { return {state: 'busy', revision: 1}; },
            async terminate() {
              if (this.failure) throw this.failure;
              await this.termination;
              end.resolve();
            },
          };
          handles.push(handle); spawned.push(spec);
          return handle;
        },
      };
      const dependencies = {
        terminalController: controller, loader: {entries: () => [{fiber}]}, subprocess,
        workingDirectory: {defaultDirectory: '/controlled'},
        fs: {async resolve(path) { return path; }, async stat() { return {type: 'directory'}; }, processPath(path) { return path; }},
      };
      const scope = {
        get(name) { return dependencies[name]; },
        effect(start) { stops.push(start()); },
        async stop() { for (const stop of stops) await stop(); },
        spawned,
      };
      scopes.push(scope);
      injectOwner(scope);
      return scope;
    },
  };
}

test('the engine loader transpiles the install\'s public terminal sources, or yields nothing', async () => {
  const engine = await loadTerminalEngine(fixtureAnchor);
  assert.deepEqual(Object.keys(engine).sort(), ['BrowserTerminal', 'TerminalRetention', 'discoverShells', 'resolveShell']);
  assert.equal(new engine.TerminalRetention({unattendedTimeoutMs: 0}).policy.unattendedTimeoutMs, 0);
  assert.equal(await loadTerminalEngine(join(tmpdir(), 'no-engine', 'package.json')), undefined);
});

test('dependency replacement joins failed cleanup and retains closed Host identities', {
  skip: !prefix && 'requires the installed 0.3 runtime at DSH_PREFIX',
}, async t => {
  const f = fixture(t), first = f.activate();
  await until(() => f.remote.capabilities().hostTerminal);
  const create = id => f.remote.create({id, cols: 80, rows: 24});
  await create('original');
  const old = f.handles[0];
  old.failure = new Error('controlled terminate failure');
  await assert.rejects(first.stop(), /Host terminal cleanup failed/);
  assert.equal(f.remote.capabilities().hostTerminal, false);

  const cleanup = Promise.withResolvers();
  old.failure = undefined; old.termination = cleanup.promise; old.release = cleanup.resolve;
  const withdrawn = f.activate();
  await assert.rejects(create('too-early'), {code: 'terminal/unavailable'});
  const stopped = withdrawn.stop();
  cleanup.resolve();
  await stopped;
  assert.equal(withdrawn.spawned.length, 0, 'an activation retired during cleanup cannot publish a pool');
  assert.equal(f.remote.capabilities().hostTerminal, false);

  const replacement = f.activate();
  await until(() => f.remote.capabilities().hostTerminal);
  assert.equal(f.remote.capabilities().hostTerminal, true);
  await assert.rejects(create('original'), {code: 'terminal/unavailable'});
  assert.equal(replacement.spawned.length, 0, 'retrying an old identity cannot allocate in the replacement pool');
  await create('fresh');
  assert.equal(replacement.spawned.length, 1);
});
