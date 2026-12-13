// Real model selection and LLM dispatch; the native test host and provider stream are controlled.
import assert from 'node:assert/strict'
import { join, resolve } from 'node:path'
import { fileURLToPath, pathToFileURL } from 'node:url'
import test from 'node:test'
import { createTestHost } from '../../../../sdk/plugin-kit/lib/testing.js'
import { apply } from '../lib/index.js'

const prefix = process.env.DSH_PREFIX
const dir = fileURLToPath(new URL('..', import.meta.url))
const runtime = { skip: !prefix && 'DSH_PREFIX must name the 0.3 runtime', timeout: 15000 }

async function fixture(t, reasoningEffort) {
  const load = name => import(pathToFileURL(join(resolve(prefix), 'node_modules/@deepseek-ai', name, 'lib/index.js')))
  const [{ Context }, { LlmRuntime, LlmAdapter }, { default: AgentDefaultModel }] = await Promise.all([
    load('cordis'), load('dsh-llm'), load('dsh-agent-default-model'),
  ])
  const ctx = new Context()
  t.after(() => ctx.fiber.dispose())
  await ctx.plugin(LlmRuntime)
  const selection = { provider: 'fixture', model: 'translation-model' }
  if (reasoningEffort !== undefined) selection.reasoningEffort = reasoningEffort
  await ctx.plugin(AgentDefaultModel, selection)
  const calls = []
  class Adapter extends LlmAdapter {
    async resolveModel(provider, id) {
      return { provider, id, name: id, reasoning: {
        efforts: [{ id: 'low', name: 'Low' }, { id: 'high', name: 'High' }], defaultEffort: 'high',
      } }
    }
    async *stream(options) {
      calls.push(options)
      yield { type: 'block-start', index: 0, blockType: 'text' }
      yield { type: 'text-delta', index: 0, text: 'The weather is nice today.' }
      yield { type: 'block-end', index: 0, block: { type: 'text', text: 'The weather is nice today.' } }
      yield { type: 'finish', reason: { kind: 'stop' } }
    }
  }
  await ctx.plugin({ name: 'translation-provider', inject: ['llm'], apply(c) {
    c.llm.registerAdapter(['fixture'], new Adapter())
  } })
  const host = createTestHost({ dir, services: {
    llm: ctx.get('llm'), agentDefaultModel: ctx.get('agentDefaultModel'),
  } })
  apply(host.ctx)
  t.after(() => host.dispose())
  const translate = async () => {
    const result = await host.invoke('translate', { context: { clipboard: '今天天气不错' } })
    assert.equal(result.pending.timeoutMs, 60000)
    assert.deepEqual(await result.settled, {
      t: 'done', effects: [{ type: 'insert', text: 'The weather is nice today.' }],
    })
    return calls.at(-1)
  }
  return { calls, translate }
}

test('translation keeps the selected reasoning effort instead of the provider default', runtime, async t => {
  const f = await fixture(t, 'low')
  const first = await f.translate()
  assert.equal(first.reasoningEffort, 'low', 'the chosen effort must reach the provider instead of its high default')
  assert.equal(first.maxTokens, 2048)
  assert.equal(f.calls.length, 1)
})

test('a default selection without an optional reasoning effort still translates', runtime, async t => {
  const f = await fixture(t)
  const call = await f.translate()
  assert.equal(call.reasoningEffort, 'high')
  assert.equal(f.calls.length, 1)
})
