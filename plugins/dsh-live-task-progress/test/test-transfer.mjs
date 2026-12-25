import assert from 'node:assert/strict'
import { createHash } from 'node:crypto'
import { copyFile, mkdtemp, readFile, stat, writeFile, rm } from 'node:fs/promises'
import { join } from 'node:path'
import { tmpdir } from 'node:os'
import { downloadFile } from '../lib/downloader.js'
import { createPauseControl, publishExclusive } from '../lib/transfer.js'

const root = await mkdtemp(join(tmpdir(), 'tp-transfer-'))
const payload = Buffer.alloc(4 * 1024 * 1024 + 71)
for (let i = 0; i < payload.length; i++) payload[i] = (i * 17 + (i >> 13)) & 255
const sha256 = createHash('sha256').update(payload).digest('hex')
const file = name => ({ finalPath: join(root, name), partPath: join(root, name + '.part') })
const url = 'https://example.invalid/model?token=private'
const missing = path => assert.rejects(stat(path), { code: 'ENOENT' })
let count = 0
async function test(label, run) {
  await run()
  count++
  console.log('PASS', label)
}

function response(start, end, body, tag = '"1"') {
  return new Response(body, { status: 206, headers: {
    'Content-Range': `bytes ${start}-${end}/${payload.length}`, ETag: tag,
  } })
}
function serve(handler, tag) {
  return async (_url, { headers, signal }) => {
    const [start, end] = headers.Range.slice(6).split('-').map(Number)
    if (end !== 0) {
      const custom = handler?.(start, end, signal, headers)
      if (custom) return custom
    }
    return response(start, end, payload.subarray(start, end + 1), tag)
  }
}

try {
  await test('SHA-256 supports uppercase digests and checks bytes before publication', async () => {
    const paths = file('ok')
    await downloadFile({ ...paths, url, sha256: sha256.toUpperCase(), fetchImpl: async () => new Response(payload) })
    assert.deepEqual(await readFile(paths.finalPath), payload)
  })
  await test('wrong checksum preserves existing target and partial', async () => {
    const paths = file('mismatch')
    await writeFile(paths.finalPath, 'keep')
    await assert.rejects(downloadFile({ ...paths, url, sha256: '0'.repeat(64), fetchImpl: async () => new Response(payload) }), /mismatch/)
    assert.equal(await readFile(paths.finalPath, 'utf8'), 'keep')
    assert.deepEqual(await readFile(paths.partPath), payload)
  })
  await test('invalid checksum and conflicting flags fail before any request', async () => {
    const opts = { ...file('args'), url, fetchImpl: () => assert.fail('unexpected network') }
    await assert.rejects(downloadFile({ ...opts, sha256: 'xyz' }), /hexadecimal/)
    await assert.rejects(downloadFile({ ...opts, resume: true, overwrite: true }), /cannot be combined/)
  })

  const paths = file('resume')
  const meta = paths.partPath + '.resume.json'
  const opts = { ...paths, url, connections: 2, overwrite: false }
  const controller = new AbortController()
  const stopAfter = 100003
  await test('cancellation saves two independent offsets without leaking URL tokens', async () => {
    let drained = 0
    const fetchImpl = serve((start, end, signal) => response(start, end, new ReadableStream({
      start(stream) {
        stream.enqueue(payload.subarray(start, start + stopAfter))
        signal.addEventListener('abort', () => stream.error(new Error('cancelled')), { once: true })
      },
      pull() { if (++drained === 2) controller.abort() },
    }, { highWaterMark: 0 })))
    await assert.rejects(downloadFile({ ...opts, fetchImpl, signal: controller.signal }), { name: 'AbortError' })
    const text = await readFile(meta, 'utf8')
    assert.ok(!text.includes('private'))
    const ranges = JSON.parse(text).ranges
    assert.deepEqual(ranges.map(r => r.next - r.start), [stopAfter, stopAfter])
    await missing(paths.finalPath)
  })
  const resume = { ...opts, resume: true, fetchImpl: serve() }
  await test('resume rejects changed URL, ETag, corrupted bytes and bad offsets', async () => {
    await assert.rejects(downloadFile({ ...resume, url: url + '2' }), /metadata/)
    await assert.rejects(downloadFile({ ...resume, fetchImpl: serve(null, '"2"') }), /remote file changed/)
    const original = await readFile(paths.partPath)
    const damaged = Buffer.from(original)
    damaged[5] ^= 1
    await writeFile(paths.partPath, damaged)
    await assert.rejects(downloadFile(resume), /Partial file changed/)
    await writeFile(paths.partPath, original)
    const saved = JSON.parse(await readFile(meta, 'utf8'))
    const bad = structuredClone(saved)
    bad.ranges[0].next = payload.length
    await writeFile(meta, JSON.stringify(bad))
    await assert.rejects(downloadFile(resume), /Invalid resume range/)
    await writeFile(meta, JSON.stringify(saved))
    await missing(paths.finalPath)
  })
  await test('resume requests only missing bytes, honors new connection limit and removes checkpoint', async () => {
    const starts = []
    const result = await downloadFile({ ...resume, connections: 1, fetchImpl: serve((a, b, signal, headers) => {
      assert.equal(headers['If-Range'], '"1"')
      starts.push(a)
    }) })
    assert.deepEqual(starts, [stopAfter, Math.ceil(payload.length / 2) + stopAfter])
    assert.equal(result.connections, 1)
    assert.deepEqual(await readFile(paths.finalPath), payload)
    await missing(meta)
    await missing(paths.partPath)
  })
  await test('single-stream checkpoint resumes using a trusted digest without ETag', async () => {
    const paths = file('single')
    const options = { ...paths, url, sha256, overwrite: false }
    await assert.rejects(downloadFile({ ...options, fetchImpl: async () =>
      new Response(payload.subarray(0, 103), { headers: { 'Content-Length': payload.length } }) }), /incomplete/)
    const starts = []
    await downloadFile({ ...options, resume: true, fetchImpl: serve(a => { starts.push(a) }) })
    assert.deepEqual(starts, [103])
    assert.deepEqual(await readFile(paths.finalPath), payload)
  })
  await test('pause blocks reads and cancel releases the gate', async () => {
    const control = createPauseControl()
    const signal = new AbortController()
    const paths = file('paused')
    let reads = 0
    control.setPaused(true)
    await assert.rejects(downloadFile({
      ...paths, url, control, signal: signal.signal,
      fetchImpl: async () => new Response(new ReadableStream({ pull() { reads++ } }, { highWaterMark: 0 })),
      onProgress(line) { if (line.startsWith('Paused')) setTimeout(() => signal.abort(), 20) },
    }), { name: 'AbortError' })
    assert.equal(reads, 0)
    await missing(paths.finalPath)
  })
  await test('pause closes range connections and resume does not consume retry budget', async () => {
    const control = createPauseControl()
    const paths = file('pauses')
    let pauses = 0, aborted = 0
    const fetchImpl = serve((start, end, signal) => {
      if (start === 0 && pauses < 5) {
        pauses++
        signal.addEventListener('abort', () => aborted++, { once: true })
        control.setPaused(true)
        setTimeout(() => control.setPaused(false), 10)
      }
    })
    await downloadFile({ ...paths, url, connections: 2, control, fetchImpl })
    assert.equal(aborted, 5)
    assert.deepEqual(await readFile(paths.finalPath), payload)
  })

  const unsupported = { link: async () => { throw Object.assign(new Error(), { code: 'ENOTSUP' }) }, copyFile }
  await test('exclusive copy fallback works without hard links', async () => {
    const { partPath, finalPath } = file('copy')
    await writeFile(partPath, payload)
    await publishExclusive(partPath, finalPath, () => {}, unsupported)
    assert.deepEqual(await readFile(finalPath), payload)
    await missing(partPath)
  })
  await test('exclusive copy never replaces a concurrently created destination', async () => {
    const { partPath, finalPath } = file('conflict')
    await writeFile(partPath, 'new')
    await writeFile(finalPath, 'keep')
    await assert.rejects(publishExclusive(partPath, finalPath, () => {}, unsupported), { code: 'EEXIST' })
    assert.equal(await readFile(finalPath, 'utf8'), 'keep')
    assert.equal(await readFile(partPath, 'utf8'), 'new')
  })
  console.log(`${count}/${count} checks passed`)
} finally {
  await rm(root, { recursive: true, force: true })
}
