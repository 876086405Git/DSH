// Real 0.3 native Agent/tool registry/Loop/SessionData; model output alone is deterministic.
import test from 'node:test';
import assert from 'node:assert/strict';
import { fixture, load } from './fixtures/projection-native-runtime.mjs';
let loaded;
async function api() {
  return loaded ??= Promise.all(['dsh-compaction-tool-result-pruner', 'dsh-llm', 'dsh-tools'].map(load))
    .then(parts => Object.assign({}, ...parts));
}
async function withService(config, run) {
  const a = await api();
  const f = await fixture(undefined, { plugins: ['dsh-token-meter', ['dsh-compaction-tool-result-pruner', config]] });
  try { const live = await f.open(); await run(live.ctx, a, { f, live }); }
  finally { await f.close(); }
}
function materializations(text, action) {
  const original = Array.from, lengths = [], stringLengths = [];
  Array.from = function (input, ...rest) {
    const result = Reflect.apply(original, this, [input, ...rest]);
    if (input === text) lengths.push(result.length);
    if (typeof input === 'string') stringLengths.push(result.length);
    return result;
  };
  try { return { result: action(), lengths, stringLengths }; }
  finally { Array.from = original; }
}
test('public count preserves code points including unpaired UTF16 units', async () => {
  const { codePointLength } = await api();
  for (const text of ['', 'ASCII', '中文', '🙂', 'a🙂b', '\ud800', '\udfff',
    '\ud800a\udfff', '\ud800\ud800\udfff', '\udfff\ud800\udfff', 'e\u0301', '👩‍💻']) {
    assert.equal(codePointLength(text), Array.from(text).length, JSON.stringify(text));
  }
});

test('within-threshold and exact-threshold content remains unchanged', async () => {
  await withService({ thresholdChars: 64, headChars: 4, tailChars: 3 }, ctx => {
    for (const text of ['', '中文🙂', '🙂'.repeat(64)]) {
      const content = [{ type: 'text', text }];
      const before = structuredClone(content);
      assert.equal(ctx.toolResultPruner.pruneContent(content), null);
      assert.deepEqual(content, before);
    }
  });
});

test('rich block order and cross-block head/tail remain exact', async () => {
  await withService({ thresholdChars: 64, headChars: 4, tailChars: 3 }, (ctx, { PRUNE_MARKER }) => {
    const rich = { type: 'reasoning', text: 'non-text block preserved' };
    const content = [
      { type: 'text', text: 'ab🙂' }, rich,
      { type: 'text', text: 'c' + 'x'.repeat(80) },
      { type: 'text', text: '中🙂尾' },
    ];
    const before = structuredClone(content);
    assert.deepEqual(ctx.toolResultPruner.pruneContent(content), [
      { type: 'text', text: 'ab🙂' }, rich,
      { type: 'text', text: 'c' + PRUNE_MARKER },
      { type: 'text', text: '中🙂尾' },
    ]);
    assert.deepEqual(content, before);
  });
});

test('zero retained head and tail still emits the original marker', async () => {
  const { PRUNE_MARKER } = await api();
  await withService({ thresholdChars: Array.from(PRUNE_MARKER).length, headChars: 0, tailChars: 0 }, ctx => {
    assert.deepEqual(ctx.toolResultPruner.pruneContent([{ type: 'text', text: '🙂'.repeat(100) }]),
      [{ type: 'text', text: PRUNE_MARKER }]);
  });
});

test('actual below-threshold service avoids a full code-point array just to count', async t => {
  await withService({ thresholdChars: 64, headChars: 4, tailChars: 3 }, ctx => {
    const text = '🙂'.repeat(64);
    const observed = materializations(text, () => ctx.toolResultPruner.pruneContent([{ type: 'text', text }]));
    assert.equal(observed.result, null);
    t.diagnostic(JSON.stringify({ codePoints: 64, arrayLengths: observed.lengths }));
    assert.deepEqual(observed.lengths, []);
  });
});

test('over-threshold pruning preserves code-point edges without a full slicing array', async t => {
  await withService({ thresholdChars: 64, headChars: 4, tailChars: 3 }, (ctx, { PRUNE_MARKER }) => {
    const text = '🙂'.repeat(100);
    const observed = materializations(text, () => ctx.toolResultPruner.pruneContent([{ type: 'text', text }]));
    assert.deepEqual(observed.result, [{ type: 'text', text: '🙂'.repeat(4) + PRUNE_MARKER + '🙂'.repeat(3) }]);
    t.diagnostic(JSON.stringify({ codePoints: 100, fullArrayLengths: observed.lengths,
      copiedCodePoints: observed.stringLengths.reduce((sum, count) => sum + count, 0) }));
    assert.deepEqual(observed.lengths, []);
    assert.equal(observed.stringLengths.reduce((sum, count) => sum + count, 0), 7);
  });
});

test('pruning keeps unpaired units and rich-block boundaries at both retained edges', async () => {
  await withService({ thresholdChars: 64, headChars: 4, tailChars: 3 }, (ctx, { PRUNE_MARKER }) => {
    const rich = { type: 'reasoning', text: 'kept in place' };
    const content = [
      { type: 'text', text: '' },
      { type: 'text', text: 'a\ud800' }, rich,
      { type: 'text', text: 'b🙂' + 'x'.repeat(80) + '\udfff' },
      { type: 'text', text: 'c🙂' },
      { type: 'text', text: '' },
    ];
    const before = structuredClone(content);
    assert.deepEqual(ctx.toolResultPruner.pruneContent(content), [
      { type: 'text', text: 'a\ud800' }, rich,
      { type: 'text', text: 'b🙂' + PRUNE_MARKER + '\udfff' },
      { type: 'text', text: 'c🙂' },
    ]);
    assert.deepEqual(content, before);
  });
});

test('native tool result pruning preserves durable log, shadow price and cold replay convergence', async t => {
  await withService({}, async (ctx, a, { f, live }) => {
    const text = 'ordinary 中文🙂 '.repeat(1000);
    const points = Array.from(text);
    const kept = points.slice(0, 4096).join('') + a.PRUNE_MARKER + points.slice(-1024).join('');
    ctx.tools.register(a.defineTool({ name: 'own_prune', description: 'Controlled local pruning input',
      parameters: {},
      output: { schema: { type: 'object', additionalProperties: false, properties: { text: { type: 'string', required: true } } },
        render: (_args, value) => [{ type: 'text', text: value.text }] },
      execute: () => ({ text }),
    }));
    class Adapter extends a.LlmAdapter {
      requests = 0;
      async resolveModel(provider, id) { return { provider, id, name: id }; }
      async *stream(options) {
        assert.ok(options.tools.some(tool => tool.name === 'own_prune'));
        if (++this.requests === 1) {
          yield { type: 'block-start', index: 0, blockType: 'tool-call' };
          yield { type: 'tool-call-delta', index: 0, id: 'own-call', name: 'own_prune', argumentsDelta: '{}' };
          yield { type: 'block-end', index: 0, block: { type: 'tool-call', id: 'own-call', name: 'own_prune', arguments: '{}' } };
          yield { type: 'finish', reason: { kind: 'tool-calls' } };
        } else {
          assert.equal(this.requests, 2);
          assert.ok(options.messages.some(message => message.role === 'tool' && message.content[0].text === kept),
            'Next actual model step sees the pruned surface');
          yield { type: 'block-start', index: 0, blockType: 'text' };
          yield { type: 'text-delta', index: 0, text: 'done' };
          yield { type: 'block-end', index: 0, block: { type: 'text', text: 'done' } };
          yield { type: 'finish', reason: { kind: 'stop' } };
        }
      }
    }
    const adapter = new Adapter();
    ctx.llm.registerAdapter(['pruner-fixture'], adapter);
    const owner = await live.create(f.id, { provider: 'pruner-fixture', model: 'deterministic' });
    const agent = owner.agent, session = agent.session;
    let pruning;
    // Compaction-basic invokes the pruner at an active turn's pre-step boundary.
    // Keep that native lifecycle boundary; do not append a replacement after turn/end.
    ctx.on('agent/pre-step', ({ agent }, next) => {
      const before = agent.session.snapshotEvents();
      const results = before.filter(event => event.type === 'tool/result');
      if (pruning === undefined && results.length > 0) {
        const pruneSeq = agent.session.seq;
        const allocation = materializations(results[0].data.message.content[0].text,
          () => ctx.toolResultPruner.pruneSession(agent.session));
        const result = allocation.result;
        const after = agent.session.snapshotEvents();
        const repeated = ctx.toolResultPruner.pruneSession(agent.session);
        assert.deepEqual(agent.session.snapshotEvents(), after);
        pruning = { before, after, original: results[0], pruneSeq, result, repeated,
          arrayLengths: allocation.lengths, stringLengths: allocation.stringLengths };
      }
      return next();
    });
    agent.followup(a.createUserMessage({ content: [{ type: 'text', text: 'Use own_prune and finish.' }], source: { kind: 'user' } }));
    await agent.whenIdle();
    assert.equal(adapter.requests, 2);
    assert.ok(pruning, 'The real second pre-step performed pruning');
    const { before, after, original, pruneSeq, result, repeated } = pruning;
    assert.equal(before.filter(event => event.type === 'tool/result').length, 1);
    const message = original.data.message;
    assert.equal(message.isError, false);
    assert.equal(message.content[0].text, text);
    const charsAfter = Array.from(kept).length;
    assert.deepEqual(result, {
      pruned: [{ originalSeq: original.seq, replacementSeq: pruneSeq + 1,
        callId: 'own-call', charsBefore: points.length, charsAfter }],
      charsRemoved: points.length - charsAfter,
    });
    assert.deepEqual(after.slice(0, before.length), before, 'Original real tool log remains immutable');
    assert.deepEqual(after[pruneSeq].data, {
      shadowedRange: { start: original.seq, end: original.seq }, shadowedSeqs: [original.seq],
      shadowedTokenCount: ctx.tokenMeter.estimateMessage(message),
    });
    const replacement = after[pruneSeq + 1];
    assert.equal(replacement.type, 'tool/result');
    assert.deepEqual(replacement.sourceEventSeqs, [original.seq]);
    assert.deepEqual(replacement.data.message.content, [{ type: 'text', text: kept }]);
    assert.deepEqual(repeated, { pruned: [], charsRemoved: 0 });
    const completed = await session.readEvents();
    assert.deepEqual(completed.slice(0, after.length), after);
    assert.deepEqual(ctx.toolResultPruner.pruneSession(session), { pruned: [], charsRemoved: 0 });
    assert.deepEqual(await session.readEvents(), completed);
    await ctx.sessions.flush(session);
    await live.retire(owner);
    const cold = await live.cold();
    assert.deepEqual(await cold.readEvents(), completed, 'Native JSONL validates and reads the actual prune history');
    const resumed = await live.resume();
    const resumedBefore = await resumed.agent.session.readEvents();
    assert.deepEqual(ctx.toolResultPruner.pruneSession(resumed.agent.session), { pruned: [], charsRemoved: 0 });
    assert.deepEqual(await resumed.agent.session.readEvents(), resumedBefore);
    assert.ok(resumed.agent.session.deriveMessages().some(value => value.role === 'tool' && value.content[0].text === kept));
    t.diagnostic(JSON.stringify({ originalSeq: original.seq, replacementSeq: replacement.seq,
      charsBefore: points.length, charsAfter, shadowedTokenCount: after[pruneSeq].data.shadowedTokenCount,
      durableEventCount: completed.length, coldReplayConverged: true, fullArrayLengths: pruning.arrayLengths,
      copiedCodePoints: pruning.stringLengths.reduce((sum, count) => sum + count, 0) }));
    assert.deepEqual(pruning.arrayLengths, []);
    assert.equal(pruning.stringLengths.reduce((sum, count) => sum + count, 0), 5120);
  });
});
