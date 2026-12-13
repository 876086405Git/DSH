import assert from 'node:assert/strict';
import test from 'node:test';
import { createRecallContexts } from '../bridge/dsh-go-bridge/lib/companion/recall-context.js';
import { apply as applyFullContext } from '../bridge/dsh-go-bridge/lib/companion/full-context.js';

test('a late old disposer cannot remove a successor in the same actual scope', () => {
  const registry = createRecallContexts(), scope = {}, systemPrompt = {};
  const ctx = { fiber: { state: 2, uid: 1 }, get: () => systemPrompt };
  const current = (owner = systemPrompt) => registry.current([scope], () => scope, owner, (value) => value);
  const oldDispose = registry.registerContext(ctx), old = current();
  assert(old);
  oldDispose();
  const newDispose = registry.registerContext(ctx), next = current();
  assert(next && next !== old);
  oldDispose();
  assert.equal(current(), next);
  assert.equal(current({}), undefined, 'a different actual prompt service is not this mount');
  newDispose();
  assert.equal(current(), undefined);
});

test('registry retirement and a non-live fiber cannot authorize another mount', () => {
  const registry = createRecallContexts(), scope = {}, owner = {};
  const ctx = { fiber: { state: 1, uid: 7 }, get: () => owner };
  registry.registerContext(ctx);
  const current = () => registry.current([scope], () => scope, owner, (value) => value);
  assert.equal(current(), undefined);
  ctx.fiber.state = 2;
  assert(current());
  registry.dispose();
  registry.registerContext(ctx);
  assert.equal(current(), undefined);
});

test('the existing full context still mounts without an available recall service', () => {
  const sections = [], contexts = [];
  applyFullContext({
    get: () => undefined,
    systemPrompt: {
      section: (value) => sections.push(value), context: (value) => contexts.push(value),
      getSectionOrder: () => 100, getContextOrder: () => 100,
    },
  });
  assert.deepEqual(sections.map(section => section.name), [
    'deployment:persona-prefix', 'deployment:persona-suffix', 'app:web-surface',
  ]);
  assert(sections[0].text().includes('鲸鱼女孩'));
  assert(sections[1].text.includes('应用固定规则'));
  assert.equal(contexts.length, 1);
  assert.equal(contexts[0].name, 'app:web-surface');
});

// These tests exercise the production full-context listener with controlled
// public waterfall/recall boundaries; the prefix suite loads actual SystemPrompt.
function assemblyMount(recall, nativeVersion) {
  const state = { recall, listener: undefined };
  applyFullContext({
    get: (name) => name === 'dshGoCompanionRecall' ? state.recall : undefined,
    on: (name, listener) => { if (name === 'system-prompt/assemble') state.listener = listener; },
    systemPrompt: {
      dshGoRecallVersion: nativeVersion,
      section() {}, context() {}, getSectionOrder: () => 100, getContextOrder: () => 100,
    },
  });
  assert.equal(typeof state.listener, 'function');
  return state;
}

const recalledSection = { name: 'dsh-go:confirmed-memory', text: 'Literal {{memory}}', interpolate: false, order: 100 };
const presentation = (sections = []) => ({ sections, contexts: [], variables: {} });

test('full context adds authorized recall to the downstream presentation through the public waterfall', async () => {
  const context = {}, result = presentation();
  const f = assemblyMount({ sectionForAssembly: (value) => value === context ? recalledSection : undefined });
  const assembled = await f.listener(presentation([{ name: 'discarded', text: '' }]), context, async () => result);
  assert.deepEqual(assembled.sections, [recalledSection]);
  assert.deepEqual(result.sections, [], 'the downstream value is not mutated in place');
  assert.equal(await f.listener(result, { ...context }, async () => result), result);
  f.recall = undefined;
  assert.equal(await f.listener(result, context, async () => result), result);
});

test('only an already patched Host may supply the identical native recall section', async () => {
  const agent = {}, retired = [];
  const recall = { sectionForAssembly: () => recalledSection,
    retireAgent: (...args) => retired.push(args) };
  const old = assemblyMount(recall, 1), current = assemblyMount(recall);
  const identical = presentation([{ ...recalledSection }]);
  assert.equal(await old.listener(identical, { agent }, async () => identical), identical);
  await assert.rejects(current.listener(identical, { agent }, async () => identical), /already registered/);
  for (const sections of [
    [{ ...recalledSection, text: 'other memory' }],
    [{ ...recalledSection, interpolate: true }],
    [{ ...recalledSection, complete: true }],
    [{ ...recalledSection, retire: true }],
    [{ ...recalledSection }, { ...recalledSection }],
  ]) {
    const value = presentation(sections);
    await assert.rejects(old.listener(value, { agent }, async () => value), /already registered/);
  }
  assert.equal(retired.length, 6);
  assert(retired.every(([actual, reason]) => actual === agent && reason === 'adapter-unavailable'));
});

test('full context resolves the current recall owner after downstream assembly has yielded', async () => {
  const release = Promise.withResolvers(), result = presentation();
  const f = assemblyMount({ sectionForAssembly: () => recalledSection });
  const pending = f.listener(result, {}, () => release.promise);
  f.recall = { sectionForAssembly: () => undefined };
  release.resolve(result);
  assert.equal(await pending, result);
  const failure = new Error('retired while downstream was pending');
  f.recall = { sectionForAssembly: () => { throw failure; } };
  await assert.rejects(f.listener(result, {}, async () => result), (error) => error === failure);
});
