// Actual unmodified 0.3 SystemPrompt/Cordis/scope services. The recall proof
// callback is a controlled boundary here; coordinator ownership is tested in
// companion-recall.test.mjs and full model admission in the engine suites.
// Run only against a separately verified prefix; no model or network is used.
import assert from 'node:assert/strict';
import { readFile } from 'node:fs/promises';
import { join, resolve } from 'node:path';
import test from 'node:test';
import { pathToFileURL } from 'node:url';
import * as fullContext from '../bridge/dsh-go-bridge/lib/companion/full-context.js';

const prefix = process.env.DSH_SYSTEM_PROMPT_PREFIX;
const integration = (name, run) => test(name, {
  skip: !prefix && 'Set DSH_SYSTEM_PROMPT_PREFIX to the verified 0.3.0-rc.1 runtime prefix',
  concurrency: false, timeout: 15000,
}, run);
const section = { name: 'dsh-go:confirmed-memory', order: 100,
  text: 'CONFIRMED_LITERAL_{{not_a_variable}}', interpolate: false };

async function fixture(t) {
  const base = join(resolve(prefix), 'node_modules', '@deepseek-ai');
  const manifest = JSON.parse(await readFile(join(base, 'dsh-system-prompt', 'package.json'), 'utf8'));
  assert.equal(manifest.version, '0.3.0-rc.1');
  const load = (name) => import(pathToFileURL(join(base, name, 'lib/index.js')).href);
  const [cordis, scopes, prompt, data, projections] = await Promise.all([
    load('cordis'), load('dsh-scope'), load('dsh-system-prompt'),
    load('dsh-session-data-persisted'), load('dsh-session-projection'),
  ]);
  const ctx = new cordis.Context();
  t.after(() => ctx.fiber.dispose());
  await ctx.plugin(data.default);
  await ctx.plugin(projections.default);
  await ctx.plugin(prompt.default);
  const proofs = new WeakMap(), retired = [];
  const service = {
    registerContext: () => () => {},
    sectionForAssembly: (context) => proofs.get(context),
    retireAgent: (...args) => retired.push(args),
  };
  const removeRecall = ctx.provide('dshGoCompanionRecall', service);
  let scope;
  await ctx.plugin(Object.assign((inner) => {
    scope = scopes.createScope(inner, { name: 'companion-recall-prompt-test' });
  }, { inject: ['systemPrompt'] }));
  await scope.ctx.plugin(fullContext);
  const key = scopes.scopeOf(scope.ctx);
  assert(key);
  const context = { scope: key, agent: {}, signal: new AbortController().signal };
  return { ctx, scope, context, proofs, retired, removeRecall, render: prompt.renderPrompt };
}

integration('actual 0.3 SystemPrompt confines recall presentation to its proven scoped assembly', async (t) => {
  const f = await fixture(t);
  f.proofs.set(f.context, section);
  const accepted = await f.ctx.systemPrompt.assemble(f.context);
  assert.deepEqual(accepted.sections.filter(value => value.name === section.name), [section]);
  assert(f.render(accepted).includes(section.text), 'memory is literal, not a prompt variable');
  const diagnostic = await f.ctx.systemPrompt.assemble({ ...f.context });
  assert.equal(diagnostic.sections.some(value => value.name === section.name), false);
  const global = await f.ctx.systemPrompt.assemble();
  assert.equal(global.sections.some(value => value.name === section.name), false);
  f.proofs.delete(f.context);
  assert.equal((await f.ctx.systemPrompt.assemble(f.context)).sections.some(value => value.name === section.name), false);
});

integration('actual 0.3 complete prompts override waterfall recall and require the loop final check', async (t) => {
  const f = await fixture(t);
  f.proofs.set(f.context, section);
  f.scope.ctx.systemPrompt.section({
    name: 'test:complete', order: 0, text: 'COMPLETE_ONLY', interpolate: false, complete: true,
  });
  const assembled = await f.ctx.systemPrompt.assemble(f.context);
  assert.deepEqual(assembled.sections.map(value => value.name), ['test:complete']);
  assert.equal(f.render(assembled), 'COMPLETE_ONLY');
  // This suite establishes the upstream override. It does not claim that a
  // model request was admitted; the retained loop verifyAssembly must reject.
});

integration('actual 0.3 full-context disposal and recall replacement stop presentation from its old owner', async (t) => {
  const f = await fixture(t);
  f.proofs.set(f.context, section);
  assert((await f.ctx.systemPrompt.assemble(f.context)).sections.some(value => value.name === section.name));
  await f.removeRecall();
  assert.equal(f.scope.ctx.fiber.state, 2, 'the full context scope survives recall replacement');
  f.ctx.provide('dshGoCompanionRecall', {
    registerContext: () => () => {},
    sectionForAssembly: () => undefined,
  });
  assert.equal((await f.ctx.systemPrompt.assemble(f.context)).sections.some(value => value.name === section.name), false);
  await f.scope.dispose();
  assert.equal((await f.ctx.systemPrompt.assemble(f.context)).sections.some(value => value.name === section.name), false);
});
