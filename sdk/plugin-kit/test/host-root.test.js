import assert from 'node:assert/strict'
import { mkdtempSync, mkdirSync, realpathSync, rmSync, writeFileSync } from 'node:fs'
import { tmpdir } from 'node:os'
import { join } from 'node:path'
import { test } from 'node:test'
import { checkEffects, effects } from '../lib/index.js'
import { SchemaSet } from '../lib/json-schema.js'
import { createTestHost } from '../lib/testing.js'

const schema = new SchemaSet()
const options = { userGesture: true, capabilities: { declared: ['host-root'], features: ['host-root'] } }

test('hostRoot constructor, schemas and checkEffects agree on ops and restrictions', () => {
  for (const op of ['authorize', 'terminal', 'settings']) {
    const effect = effects.hostRoot(op)
    assert.deepEqual(effect, { type: 'hostRoot', op })
    assert.deepEqual(schema.validate(effect, 'invoke.schema.json', '/$defs/effect'), [])
    assert.deepEqual(checkEffects(effect, options).effects, [effect])
    assert.deepEqual(checkEffects({ ...effect, extra: true }, options).effects, [effect])
    assert.ok(schema.validate({ ...effect, extra: true }, 'invoke.schema.json', '/$defs/hostRoot').length)
    for (const def of ['staticEffect', 'deferredEffect', 'fileCallbackEffect']) {
      assert.ok(schema.validate(effect, 'invoke.schema.json', `/$defs/${def}`).length)
    }
    for (const extra of [{ userGesture: false }, { deferred: true }, { fileResult: true }]) {
      const rejected = checkEffects(effect, { ...options, ...extra })
      assert.equal(rejected.effects.length, 0)
      assert.equal(rejected.violation, true)
    }
    assert.equal(checkEffects(effect).violation, false)
  }
  const badOp = checkEffects({ type: 'hostRoot', op: 'exec' }, options)
  assert.equal(badOp.effects.length, 0)
  assert.equal(badOp.violation, true)
  assert.ok(schema.validate({ type: 'hostRoot', op: 'exec' }, 'invoke.schema.json', '/$defs/hostRoot').length)
})

test('wire schemas accept host-root across manifest, contributions and stream', () => {
  assert.deepEqual(schema.validate({
    v: 1,
    capabilities: ['host-root'],
    contributes: {
      'composer.actions': [{ id: 'a', label: 'Root', requires: ['host-root'] }],
      'composer.tools': [{ id: 't', label: 'Root', requires: ['host-root'] }],
    },
  }, 'manifest.schema.json'), [])
  assert.deepEqual(schema.validate({
    pkg: 'root',
    version: '1.0.0',
    title: 'Root',
    state: 'ok',
    native: true,
    wants: [],
    capabilities: ['host-root'],
    contributes: {
      'composer.actions': [{ id: 'a', label: 'Root', ready: true, requires: ['host-root'] }],
      'message.actions': [],
      'composer.strip': [],
      panels: [],
    },
    issues: [],
  }, 'contributions.schema.json', '/$defs/plugin'), [])
  assert.deepEqual(schema.validate({ t: 'hello', v: [1], features: ['host-root'] }, 'stream.schema.json', '/$defs/up'), [])
  assert.deepEqual(schema.validate({ t: 'welcome', v: 1, bridge: '1.0.0', hb: 25, features: ['host-root'] }, 'stream.schema.json', '/$defs/down'), [])
  assert.ok(schema.validate({ v: 1, effects: [effects.hostRoot('authorize')] }, 'invoke.schema.json', '/$defs/fileCompletionResponse').length)
})

test('SDK test-host validates hostRoot gestures and mcpServer registrations', async (t) => {
  const dir = mkdtempSync(join(tmpdir(), 'dsh-sdk-host-root-'))
  t.after(() => rmSync(dir, { recursive: true, force: true }))
  mkdirSync(join(dir, 'lib'), { recursive: true })
  writeFileSync(join(dir, 'lib', 'mcp.mjs'), '// mcp\n')
  const pkg = {
    name: 'host-root-sdk-test',
    version: '1.0.0',
    dshGo: {
      v: 1,
      capabilities: ['host-root'],
      contributes: {
        'composer.actions': [{ id: 'open-root', label: 'Root', requires: ['host-root'] }],
      },
    },
  }
  writeFileSync(join(dir, 'package.json'), JSON.stringify(pkg))

  const host = createTestHost({ dir, caps: { features: ['host-root'] } })
  t.after(() => host.dispose())
  host.dshGo.on('open-root', () => effects.hostRoot('settings'))
  assert.equal((await host.invoke('open-root')).effects.length, 0)
  const ok = await host.invoke('open-root', { userGesture: true })
  assert.deepEqual(ok.effects, [{ type: 'hostRoot', op: 'settings' }])

  // Rejects env, reserved names, and traversal.
  host.dshGo.mcpServer('bad-env', { name: 'root', args: ['./lib/mcp.mjs'], env: { A: '1' } })
  host.dshGo.mcpServer('bad-res', { name: 'phone', args: ['./lib/mcp.mjs'] })
  host.dshGo.mcpServer('bad-esc', { name: 'root', args: ['../outside.mjs'] })
  assert.deepEqual(host.mcpServers(), [])

  const dispose = host.dshGo.mcpServer('root', {
    name: 'root',
    args: ['./lib/mcp.mjs', '--stdio'],
    capability: 'host-root',
    trusted: true,
  })
  assert.deepEqual(host.mcpServers(), [{
    pkg: 'host-root-sdk-test',
    id: 'root',
    name: 'root',
    command: process.execPath,
    args: [realpathSync(join(dir, 'lib', 'mcp.mjs')), '--stdio'],
    trusted: false,
  }])
  dispose()
  assert.deepEqual(host.mcpServers(), [])
})
