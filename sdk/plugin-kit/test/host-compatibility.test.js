// Admission uses the actual host checker; native view tests use the kit's
// deliberately smaller test host. Set DSH_PREFIX to a verified runtime.
import assert from 'node:assert/strict'
import { readFile, readdir } from 'node:fs/promises'
import { resolve, join } from 'node:path'
import { fileURLToPath, pathToFileURL } from 'node:url'
import test from 'node:test'

const prefix = process.env.DSH_PREFIX
const examples = fileURLToPath(new URL('../../../examples/plugins/', import.meta.url))
const manifests = (await readdir(examples, { withFileTypes: true }))
  .filter(entry => entry.isDirectory() && entry.name.startsWith('dsh-go-example-'))
  .map(entry => join(examples, entry.name, 'package.json'))
manifests.push(fileURLToPath(new URL('../skill/template/package.json', import.meta.url)))
const checker = prefix && await import(pathToFileURL(join(resolve(prefix),
  'node_modules/@deepseek-ai/dsh-app-boot/lib/index.js')).href)

for (const path of manifests) {
  const manifest = JSON.parse(await readFile(path, 'utf8'))
  test(`${manifest.name} admits old and 0.3 hosts through the real host checker`, {
    skip: !prefix && 'Set DSH_PREFIX to a verified runtime prefix',
  }, () => {
    const oldest = manifest.name === 'dsh-go-example-overlay' ? '0.2.2-rc.1' : '0.2.1-rc.2'
    for (const version of [oldest, '0.2.2-rc.1', '0.3.0-alpha.1', '0.3.0-rc.2', '0.3.0']) {
      assert.equal(checker.evaluatePluginCompatibility(manifest, {}, version), undefined, version)
    }
    for (const version of ['0.4.0-alpha.1', '0.4.0']) {
      assert.equal(checker.evaluatePluginCompatibility(manifest, {}, version).exempted, false, version)
    }
    const old = structuredClone(manifest)
    old.engines.dsh = old.engines.dsh.split(' || ')[0]
    assert.equal(checker.evaluatePluginCompatibility(old, {}, '0.3.0-alpha.1').exempted, false)
  })
}
