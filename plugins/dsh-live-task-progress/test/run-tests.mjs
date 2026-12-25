import { spawnSync } from 'node:child_process'
import path from 'node:path'
import { fileURLToPath } from 'node:url'

const here = path.dirname(fileURLToPath(import.meta.url))
const files = [
  'test-downloader.mjs',
  'test-transfer.mjs',
  'test-client.mjs',
  'test-proxy.mjs',
  'test-proxy-runtime.mjs',
  'test-host.mjs',
]
let failed = 0
for (const file of files) {
  console.log(`\n===== ${file} =====`)
  const result = spawnSync(process.execPath, [path.join(here, file)], { stdio: 'inherit' })
  if (result.status !== 0) {
    failed += 1
    console.error(`\n${file} failed${result.signal ? ` (${result.signal})` : ''}`)
  }
}
if (failed > 0) {
  console.error(`\n${failed} of ${files.length} test files failed.`)
  process.exit(1)
}
console.log(`\nAll ${files.length} test files passed.`)
