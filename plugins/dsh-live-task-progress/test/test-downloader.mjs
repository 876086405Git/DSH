import http from 'node:http'
import { mkdir, readFile, stat, writeFile } from 'node:fs/promises'
import { randomUUID } from 'node:crypto'
import { fileURLToPath } from 'node:url'
import path from 'node:path'
import { downloadFile, splitRanges, parseContentRange, formatClock, SpeedWindow } from '../lib/downloader.js'

const here = path.dirname(fileURLToPath(import.meta.url))
const work = path.join(here, 'test-run')
await mkdir(work, { recursive: true })
const runId = randomUUID()

function pattern(size) {
  const buffer = Buffer.allocUnsafe(size)
  for (let i = 0; i < size; i++) buffer[i] = (i * 31 + 7) & 0xff
  return buffer
}

const big = pattern(6 * 1024 * 1024)
const small = pattern(1024 * 1024)
let rangeConcurrent = 0
let rangeMaxConcurrent = 0

function sendRange(req, res, data) {
  const header = req.headers.range
  if (!header) {
    res.writeHead(200, { 'Content-Length': data.length, 'Accept-Ranges': 'bytes', 'Content-Type': 'application/octet-stream' })
    res.end(data)
    return
  }
  const match = /^bytes=(\d+)-(\d*)$/.exec(header)
  if (!match) {
    res.writeHead(416, { 'Content-Range': `bytes */${data.length}` })
    res.end()
    return
  }
  const start = Number(match[1])
  const end = match[2] === '' ? data.length - 1 : Math.min(Number(match[2]), data.length - 1)
  if (start >= data.length || start > end) {
    res.writeHead(416, { 'Content-Range': `bytes */${data.length}` })
    res.end()
    return
  }
  res.writeHead(206, {
    'Content-Length': end - start + 1,
    'Content-Range': `bytes ${start}-${end}/${data.length}`,
    'Accept-Ranges': 'bytes',
    'Content-Type': 'application/octet-stream',
  })
  rangeConcurrent += 1
  rangeMaxConcurrent = Math.max(rangeMaxConcurrent, rangeConcurrent)
  let position = start
  const step = 64 * 1024
  const pump = () => {
    if (res.destroyed) {
      rangeConcurrent -= 1
      return
    }
    if (position > end) {
      rangeConcurrent -= 1
      res.end()
      return
    }
    const next = Math.min(end + 1, position + step)
    res.write(data.subarray(position, next))
    position = next
    setTimeout(pump, 8)
  }
  pump()
}

const server = http.createServer((req, res) => {
  const url = new URL(req.url, 'http://127.0.0.1')
  if (url.pathname === '/ranges') {
    const data = url.searchParams.has('small') ? small : big
    sendRange(req, res, data)
    return
  }
  if (url.pathname === '/norange') {
    res.writeHead(200, { 'Content-Length': big.length, 'Content-Type': 'application/octet-stream' })
    res.end(big)
    return
  }
  if (url.pathname === '/chunked') {
    res.writeHead(200, { 'Content-Type': 'application/octet-stream' })
    let sent = 0
    const pump = () => {
      if (sent >= small.length) {
        res.end()
        return
      }
      res.write(small.subarray(sent, sent + 64 * 1024))
      sent += 64 * 1024
      setTimeout(pump, 5)
    }
    pump()
    return
  }
  if (url.pathname === '/slow') {
    res.writeHead(200, { 'Content-Length': 200000, 'Content-Type': 'application/octet-stream' })
    res.write(small.subarray(0, 100000))
    let sent = 100000
    const timer = setInterval(() => {
      if (res.destroyed) {
        clearInterval(timer)
        return
      }
      if (sent >= 200000) {
        clearInterval(timer)
        res.end()
        return
      }
      res.write(small.subarray(sent, sent + 1000))
      sent += 1000
    }, 800)
    res.on('close', () => clearInterval(timer))
    return
  }
  if (url.pathname === '/hang') {
    // Accept the socket and never send headers.
    return
  }
  if (url.pathname === '/404') {
    res.writeHead(404, { 'Content-Type': 'text/plain' })
    res.end('missing')
    return
  }
  res.writeHead(404)
  res.end()
})

await new Promise(resolve => server.listen(0, '127.0.0.1', resolve))
const port = server.address().port
const base = `http://127.0.0.1:${port}`

const results = []
function check(name, condition, detail = '') {
  results.push({ name, ok: Boolean(condition), detail })
  console.log(`${condition ? 'PASS' : 'FAIL'} ${name}${detail ? ` — ${detail}` : ''}`)
}

async function runDownload(name, urlPath, extra = {}) {
  const finalPath = path.join(work, `${name}.bin`)
  const partPath = `${finalPath}.part`
  const progress = []
  const logs = []
  let result
  let error
  try {
    result = await downloadFile({
      url: `${base}${urlPath}`,
      partPath,
      finalPath,
      connections: 1,
      connectTimeoutMs: 5000,
      stallAfterMs: 5000,
      ...extra,
      onProgress: line => progress.push(line),
      log: text => logs.push(text),
    })
  } catch (caught) {
    error = caught
  }
  return { finalPath, partPath, progress, logs, result, error }
}

async function diskOf(out) {
  if (out.result === undefined) {
    console.log(`  download error for ${path.basename(out.finalPath)}: ${out.error?.stack ?? out.error}`)
    console.log(`  progress: ${out.progress.join(' | ')}`)
    return Buffer.alloc(0)
  }
  return readFile(out.finalPath)
}

// 1. Segmented multi-connection download.
{
  rangeMaxConcurrent = 0
  const out = await runDownload('multi', '/ranges', { connections: 8 })
  const disk = await diskOf(out)
  check('multi: completes', out.result?.connections === 8, JSON.stringify(out.result ?? out.error?.message))
  check('multi: bytes match', Buffer.compare(disk, big) === 0, `${disk.length} bytes`)
  check('multi: server saw parallel range requests', rangeMaxConcurrent >= 2, `max concurrent ${rangeMaxConcurrent}`)
  check('multi: progress names the connection count', out.progress.some(line => /\b8 conn\b/.test(line)), out.progress.at(-1) ?? '')
  check('multi: progress reports percent and speed', out.progress.some(line => /%/.test(line) && /\/s/.test(line)), out.progress.at(-1) ?? '')
  check('multi: .part moved away', await stat(out.partPath).then(() => false, () => true))
}

// 2. Server that ignores Range falls back to one connection, reusing the probe response.
{
  const out = await runDownload('norange', '/norange', { connections: 8 })
  const disk = await diskOf(out)
  check('norange: completes with one connection', out.result?.connections === 1, JSON.stringify(out.result ?? out.error?.message))
  check('norange: bytes match', Buffer.compare(disk, big) === 0, `${disk.length} bytes`)
  check('norange: progress says 1 conn', out.progress.some(line => /\b1 conn\b/.test(line)), out.progress.at(-1) ?? '')
  check('norange: log explains the fallback', out.logs.some(line => /did not honor/.test(line)), out.logs.join('').trim())
}

// 3. Small file on a Range-capable server falls back to single and still completes.
{
  const out = await runDownload('small-range', '/ranges?small=1', { connections: 8 })
  const disk = await diskOf(out)
  check('small-range: falls back to one connection', out.result?.connections === 1, JSON.stringify(out.result ?? out.error?.message))
  check('small-range: bytes match', Buffer.compare(disk, small) === 0, `${disk.length} bytes`)
}

// 4. Unknown length remains indeterminate in the progress line.
{
  const out = await runDownload('chunked', '/chunked', { connections: 1 })
  const disk = await diskOf(out)
  check('chunked: completes', out.result?.bytes === small.length, JSON.stringify(out.result ?? out.error?.message))
  check('chunked: bytes match', Buffer.compare(disk, small) === 0, `${disk.length} bytes`)
  check('chunked: no invented percent', out.progress.filter(line => !line.startsWith('Connecting')).every(line => !/%/.test(line)), out.progress.at(-1) ?? '')
}

// 5. A stalled body shows the no-data warning and cancellation keeps the .part file.
{
  const finalPath = path.join(work, 'slow.bin')
  const partPath = `${finalPath}.part`
  const progress = []
  const controller = new AbortController()
  let caught
  const download = downloadFile({
    url: `${base}/slow`,
    partPath,
    finalPath,
    signal: controller.signal,
    connections: 1,
    connectTimeoutMs: 5000,
    stallAfterMs: 600,
    onProgress: line => progress.push(line),
  }).catch(error => { caught = error })
  const started = Date.now()
  while (!progress.some(line => /no data \d+s/.test(line)) && Date.now() - started < 5000) {
    await new Promise(resolve => setTimeout(resolve, 100))
  }
  check('slow: reports no data while the body stalls', progress.some(line => /no data \d+s/.test(line)), progress.at(-1) ?? '')
  controller.abort()
  await download
  check('slow: cancellation reports AbortError', caught?.name === 'AbortError', caught?.name ?? 'no error')
  check('slow: keeps .part, no final file', await stat(partPath).then(() => true, () => false) && await stat(finalPath).then(() => false, () => true))
}

// 6. Header hang times out on the connect budget.
{
  const out = await runDownload('hang', '/hang', { connections: 1, connectTimeoutMs: 250 })
  check('hang: connect timeout is reported', out.error instanceof Error && /connect timeout/.test(out.error.message), out.error?.message ?? 'no error')
}

// 7. HTTP errors are reported, not written to disk.
{
  const out = await runDownload('notfound', '/404', { connections: 1 })
  check('404: reports the HTTP status', out.error instanceof Error && /HTTP 404/.test(out.error.message), out.error?.message ?? 'no error')
  check('404: creates no final file', await stat(out.finalPath).then(() => false, () => true))
}

// Controlled HTTP responses with real disk writes and irregular offsets.
function partial(start, end, body, tag = '"v1"') {
  return new Response(body, {
    status: 206,
    headers: { 'Content-Range': `bytes ${start}-${end}/${big.length}`, ETag: tag },
  })
}

function ranges(handler) {
  return async (_url, { headers }) => {
    const [start, end] = headers.Range.slice(6).split('-').map(Number)
    if (end === 0) return partial(0, 0, big.subarray(0, 1))
    return handler(start, end, headers) ?? partial(start, end, big.subarray(start, end + 1))
  }
}

{
  const starts = []
  const validators = []
  const out = await runDownload('retry-offset', '/', {
    connections: 2,
    fetchImpl: ranges((start, end, headers) => {
      validators.push(headers['If-Range'])
      if (start >= big.length / 2) return
      starts.push(start)
      if (starts.length === 1) return partial(start, end, big.subarray(0, 100003))
      if (starts.length === 2) return new Response(null, { status: 502 })
      if (starts.length === 3) return new Response(null, { status: 429 })
    }),
  })
  check('retry: three retries resume at the next unwritten byte', starts.join() === '0,100003,100003,100003')
  check('retry: all requests pin the probe validator', validators.length === 5 && validators.every(v => v === '"v1"'))
  check('retry: exact bytes on disk after recovery', (await diskOf(out)).equals(big))
}

for (const [name, handler, expected] of [
  ['changed', (a, b) => a > 0 ? partial(a, b, Buffer.alloc(b - a + 1), '"v2"') : undefined, /remote file changed/],
  ['wrong-end', (a, b) => partial(a, b - 1, big.subarray(a, b + 1)), /unexpected range/],
  ['overflow', (a, b) => partial(a, b, Buffer.alloc(b - a + 2)), /exceeds/],
]) {
  const out = await runDownload(`${name}-${runId}`, '/', { connections: 2, fetchImpl: ranges(handler) })
  check(`range: ${name} does not publish`, expected.test(out.error?.message) && !(await stat(out.finalPath).catch(() => null)))
}

{
  const out = await runDownload('unsolicited-' + runId, '/', {
    fetchImpl: async () => partial(103, 105, 'abc'),
  })
  check('single: rejects unsolicited 206', /HTTP 206/.test(out.error?.message) && !(await stat(out.finalPath).catch(() => null)))
}

{
  const controller = new AbortController()
  let requests = 0
  const out = await runDownload('backoff-' + runId, '/', {
    connections: 2,
    signal: controller.signal,
    fetchImpl: ranges((a) => {
      if (a !== 0) return
      requests++
      setTimeout(() => controller.abort(), 20)
      return new Response(null, { status: 503 })
    }),
  })
  check('retry: abort stops retries and keeps part', out.error?.name === 'AbortError' && requests === 1
    && (await stat(out.partPath)).isFile() && !(await stat(out.finalPath).catch(() => null)))
}

{
  const name = 'protected-' + runId
  const finalPath = path.join(work, name + '.bin')
  await writeFile(finalPath, 'original', { flag: 'wx' })
  const out = await runDownload(name, '/', { overwrite: false, fetchImpl: async () => new Response('new') })
  check('publish: existing target survives, part retained', out.error?.code === 'EEXIST'
    && await readFile(finalPath, 'utf8') === 'original' && await readFile(out.partPath, 'utf8') === 'new')
  let cancelled = false
  const retry = await runDownload(name, '/', {
    overwrite: false,
    fetchImpl: async () => new Response(new ReadableStream({ cancel() { cancelled = true } })),
  })
  check('open failure: partial survives and HTTP body is cancelled', retry.error?.code === 'EEXIST'
    && cancelled && await readFile(out.partPath, 'utf8') === 'new')
}

{
  const controller = new AbortController()
  const out = await runDownload('late-cancel-' + runId, '/', {
    signal: controller.signal,
    fetchImpl: async () => new Response(new ReadableStream({
      start(stream) { stream.enqueue(new Uint8Array([42])) },
      pull(stream) { controller.abort(); stream.close() },
    }, { highWaterMark: 0 })),
  })
  check('single: cancellation before publication keeps part', out.error?.name === 'AbortError'
    && (await readFile(out.partPath)).equals(Buffer.from([42])) && !(await stat(out.finalPath).catch(() => null)))
}

// Pure helpers.
check('helpers: splitRanges caps by chunk floor', splitRanges(6 * 1024 * 1024, 500).length === 24)
check('helpers: parseContentRange', parseContentRange('bytes 0-99/200')?.total === 200)
check('helpers: formatClock', formatClock(3661) === '1:01:01')
{
  const speed = new SpeedWindow()
  speed.reset(0, 0)
  speed.add(1000, 1000)
  check('helpers: speed uses a recent sample window', Math.abs(speed.rate(1000) - 1000) < 0.001)
  check('helpers: idle time counts towards ETA', speed.rate(4000) === 250)
  check('helpers: speed decays to zero after a stall', speed.rate(12000) === 0)
  const fast = new SpeedWindow()
  fast.reset(0, 0)
  for (let t = 100; t <= 2000; t += 100) fast.add(t * 10, t)
  check('helpers: fast chunks keep distinct snapshots', fast.samples.length > 1)
  check('helpers: fast chunks still report a positive rate', Math.abs(fast.rate(2000) - 10000) < 0.001, String(fast.samples.length))
  check('helpers: fast stream rate decays after a stall', fast.rate(20000) === 0)
}

server.close()
server.closeAllConnections()
const failed = results.filter(result => !result.ok)
console.log(`\n${results.length - failed.length}/${results.length} checks passed`)
process.exitCode = failed.length === 0 ? 0 : 1
