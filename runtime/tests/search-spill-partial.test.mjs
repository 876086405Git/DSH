// A formatted recovery file must retain the search's partial-result provenance.
// Inject canonical values at execute; exercise registered output/post-execute and real spill files.
import assert from 'node:assert/strict';
import test from 'node:test';
import { mkdtemp, readFile, rm } from 'node:fs/promises';
import { tmpdir } from 'node:os';
import { join, resolve } from 'node:path';
import { pathToFileURL } from 'node:url';

assert.ok(process.env.DSH_PREFIX, 'Set DSH_PREFIX to the patched runtime');
const base = join(resolve(process.env.DSH_PREFIX), 'node_modules/@deepseek-ai');
const load = name => import(pathToFileURL(join(base, name, 'lib/index.js')));
const { Context } = await load('cordis');
const { ToolExecutionPipeline } = await import(pathToFileURL(join(base, 'dsh-tools/lib/pipeline.js')));
const { applyGlobTool, applyGrepTool } = await load('dsh-tool-fs-search');
const partialNote = '(Incomplete result: ripgrep reported an error for part of this search, so some results are missing.)';

async function fixture(t, name) {
  const root = await mkdtemp(join(tmpdir(), 'search-spill-partial-'));
  const ctx = new Context();
  t.after(async () => {
    try { await ctx.fiber.dispose(); }
    finally { await rm(root, { recursive: true, force: true }); }
  });
  for (const name of ['dsh-session-data-persisted', 'dsh-session-projection',
    'dsh-system-prompt', 'dsh-tools', 'dsh-tool-registry-native']) {
    const plugin = await load(name);
    await ctx.plugin(plugin.default ?? plugin, {}).await();
  }
  const spill = await load('dsh-spill-local');
  await ctx.plugin(spill.LocalSpillStore, { root, cleanupPeriodDays: 0 }).await();
  const caps = { maxMetaBytes: 65536, rawOutputMaxBytes: 65536,
    timeoutMs: 5000, graceMs: 100, stderrMaxBytes: 4096 };
  if (name === 'grep') applyGrepTool(ctx, { ...caps, maxMatches: 1, maxLineBytes: 128 });
  else applyGlobTool(ctx, { ...caps, maxResults: 1, sampleOverCapGlobResults: false });
  return ctx;
}

for (const name of ['grep', 'glob']) {
  for (const [state, incomplete] of [['diagnostic', 'rg: blocked.txt: Permission denied'],
    ['empty diagnostic', ''], ['complete', undefined]]) {
    test(`${name} recovery file preserves ${state} search semantics`, async t => {
      const ctx = await fixture(t, name);
      const value = name === 'grep' ? {
        matches: [
          { path: 'fixture.txt', lineNumber: 1, line: 'needle-one' },
          { path: 'fixture.txt', lineNumber: 2, line: 'needle-two' },
        ],
      } : { root: '.', paths: ['first.txt', 'second.txt'] };
      if (incomplete !== undefined) value.incomplete = incomplete;
      const body = name === 'grep'
        ? 'Found 2 matches\n\nfixture.txt\nLine 1: needle-one\nLine 2: needle-two'
        : 'first.txt\nsecond.txt';
      const expected = incomplete === undefined ? body
        : incomplete === '' ? `${body}\n\n${partialNote}`
        : `${body}\n\n${incomplete}\n\n${partialNote}`;
      const definition = ctx.tools.get(name);
      t.mock.method(definition, 'execute', () => value);
      const saves = [];
      const saveText = ctx.spillStore.saveText.bind(ctx.spillStore);
      t.mock.method(ctx.spillStore, 'saveText', async input => {
        const ref = await saveText(input);
        saves.push({ input, ref });
        return ref;
      });
      const pipeline = new ToolExecutionPipeline(ctx, { get: name => ctx.tools.get(name) });
      const prepared = await pipeline.prepare({
        name, arguments: { pattern: name === 'grep' ? 'needle' : '*.txt' },
        callId: 'search-spill-call', signal: new AbortController().signal,
        agent: { session: { header: { id: 'search-spill-session' } } },
      });
      assert.equal(prepared.kind, 'dispatch');
      const result = await pipeline.complete(prepared.exec, await pipeline.dispatch(prepared.exec));
      assert.equal(result.isError, false, JSON.stringify(result));
      assert.deepEqual(result.value, value, 'spill projection preserves the canonical result');
      assert.equal(saves.length, 1);
      assert.equal(saves[0].input.suggestedName, `${name}-results.txt`);
      assert.equal(await readFile(saves[0].ref.locator, 'utf8'), expected);
      assert.equal(saves[0].input.content, expected);
      const inline = result.content.map(block => block.text ?? '').join('');
      assert.ok(inline.includes(saves[0].ref.locator));
      if (incomplete !== undefined) assert.ok(inline.endsWith(partialNote));
      else assert.ok(!inline.includes(partialNote));
    });
  }
}
