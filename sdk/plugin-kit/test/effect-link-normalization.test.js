import assert from 'node:assert/strict'
import { test } from 'node:test'
import { checkEffects, effects } from '../lib/index.js'
import { SchemaSet } from '../lib/check.js'

const schemas = new SchemaSet()
const prefix = 'https://example.com/'

function observe(t, url) {
  const effect = effects.link(url)
  assert.deepEqual(schemas.validate(effect, 'invoke.schema.json', '/$defs/link'), [])
  const result = checkEffects(effect)
  const wireErrors = schemas.validate({ v: 1, effects: result.effects }, 'invoke.schema.json', '/$defs/response')
  t.diagnostic(JSON.stringify({
    inputLength: url.length,
    normalizedLength: result.effects[0]?.url.length ?? null,
    issues: result.issues,
    violation: result.violation,
    wireErrors,
  }))
  return { result, wireErrors }
}

test('link normalization preserves a short canonical URL', (t) => {
  const { result, wireErrors } = observe(t, 'https://EXAMPLE.com')
  assert.deepEqual(result, {
    effects: [{ type: 'link', url: prefix }], issues: [], violation: false,
  })
  assert.deepEqual(wireErrors, [])
})

test('link normalization keeps an encoded URL within the wire limit', (t) => {
  const url = prefix + '中'.repeat(225)
  const canonical = prefix + '%E4%B8%AD'.repeat(225)
  assert.equal(url.length, 245)
  assert.equal(canonical.length, 2045)
  const { result, wireErrors } = observe(t, url)
  assert.deepEqual(result, {
    effects: [{ type: 'link', url: canonical }], issues: [], violation: false,
  })
  assert.deepEqual(wireErrors, [])
})

test('link normalization rejects an encoded URL exceeding the wire limit', (t) => {
  const url = prefix + '中'.repeat(226)
  assert.equal(url.length, 246)
  assert.equal((prefix + '%E4%B8%AD'.repeat(226)).length, 2054)
  const { result, wireErrors } = observe(t, url)
  assert.deepEqual(result.effects, [])
  assert.equal(result.violation, true)
  assert.equal(result.issues.length, 1)
  assert.equal(result.issues[0].code, 'bad-effect')
  assert.match(result.issues[0].message, /link\.url.*2048/)
  assert.deepEqual(wireErrors, [])
})
