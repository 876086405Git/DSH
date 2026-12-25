/**
 * HTTP(S) file downloader with measured progress and optional Range-based
 * parallel connections. Pure Node: the Host tool owns job/UI integration.
 */
import { open, rename, unlink } from 'node:fs/promises'
import { checkpoint, loadResume, prepareCheckpoint, publishExclusive, reopenPartial, strongTag, verifyFile } from './transfer.js'
import { resolve } from 'node:path'
import { setTimeout as sleep } from 'node:timers/promises'

const SPEED_WINDOW_MS = 8000
const SPEED_SAMPLE_MIN_MS = 250
const PROGRESS_THROTTLE_MS = 450
const MIN_MULTI_BYTES = 4 * 1024 * 1024
const MIN_CHUNK_BYTES = 256 * 1024
const MAX_CONNECTIONS = 256
const RETRY_DELAYS_MS = [400, 1200, 2400]
const RANGE_ATTEMPTS = RETRY_DELAYS_MS.length + 1
const activePaths = new Set()

/** A download that failed for a user-visible reason (network, HTTP, disk, protocol). */
export class DownloadError extends Error {
  constructor(message) {
    super(message)
    this.name = 'DownloadError'
  }
}

/** Cancellation requested by the tool/job, not a failed download. */
export class DownloadAbortError extends Error {
  constructor(message = 'download aborted') {
    super(message)
    this.name = 'AbortError'
  }
}

/** Clamp the requested connection count to the supported range. */
export function clampConnections(value) {
  const number = Number.isFinite(value) ? Math.floor(value) : 1
  return Math.max(1, Math.min(MAX_CONNECTIONS, number))
}

function roundOne(value) {
  return Math.round(value * 10) / 10
}

/** Compact byte count for a progress line. */
export function formatBytes(bytes) {
  const value = Math.max(0, Number(bytes) || 0)
  if (value < 1024) return `${Math.round(value)} B`
  if (value < 1024 ** 2) return `${roundOne(value / 1024)} KB`
  if (value < 1024 ** 3) return `${roundOne(value / 1024 ** 2)} MB`
  return `${roundOne(value / 1024 ** 3)} GB`
}

/** Transfer rate for a progress line. */
export function formatRate(bytesPerSecond) {
  const value = Number(bytesPerSecond)
  if (!Number.isFinite(value) || value <= 0) return '0 B/s'
  return `${formatBytes(value)}/s`
}

/** m:ss or h:mm:ss with fractional seconds floored. */
export function formatClock(seconds) {
  const total = Math.max(0, Math.floor(Number.isFinite(Number(seconds)) ? Number(seconds) : 0))
  const hours = Math.floor(total / 3600)
  const minutes = Math.floor((total % 3600) / 60)
  const secs = total % 60
  if (hours > 0) return `${hours}:${String(minutes).padStart(2, '0')}:${String(secs).padStart(2, '0')}`
  return `${minutes}:${String(secs).padStart(2, '0')}`
}

export class SpeedWindow {
  constructor() {
    this.samples = []
    this.latest = undefined
  }

  reset(bytes, now) {
    this.samples = [{ t: now, bytes }]
    this.latest = { t: now, bytes }
  }

  add(bytes, now) {
    // `latest` always carries the freshest count; snapshots are appended at a
    // bounded cadence. Keeping them separate is important: rewriting the last
    // snapshot's timestamp on every chunk (as this used to do) collapses the
    // whole window to one sample during fast transfers, so rate() returned 0.
    this.latest = { t: now, bytes }
    const last = this.samples[this.samples.length - 1]
    if (last === undefined || now - last.t >= SPEED_SAMPLE_MIN_MS) {
      this.samples.push({ t: now, bytes })
    }
    this.prune(now)
  }

  prune(now) {
    const cutoff = now - SPEED_WINDOW_MS
    // Keep at most the newest sample when everything is stale. A single remaining
    // sample makes rate() return 0, so a stalled transfer stops showing its old
    // speed and ETA instead of those values sticking forever.
    while (this.samples.length > 1 && this.samples[0].t < cutoff) this.samples.shift()
  }

  rate(now) {
    this.prune(now)
    const latest = this.latest
    const anchor = this.samples[0]
    if (latest === undefined || anchor === undefined) return 0
    if (now - latest.t >= SPEED_WINDOW_MS) return 0
    // Include idle time between chunks in the displayed throughput and ETA.
    const seconds = (now - anchor.t) / 1000
    if (seconds <= 0) return 0
    const value = (latest.bytes - anchor.bytes) / seconds
    return Number.isFinite(value) && value > 0 ? value : 0
  }
}

/** Parse `Content-Range: bytes start-end/total`; `total` is undefined for `*`. */
export function parseContentRange(value) {
  if (typeof value !== 'string') return undefined
  const match = /^bytes\s+(\d+)-(\d+)\/(\d+|\*)\s*$/i.exec(value.trim())
  if (match === null) return undefined
  const start = Number(match[1])
  const end = Number(match[2])
  const total = match[3] === '*' ? undefined : Number(match[3])
  if (!Number.isSafeInteger(start) || !Number.isSafeInteger(end) || start > end) return undefined
  if (total !== undefined && (!Number.isSafeInteger(total) || end >= total)) return undefined
  return { start, end, total }
}

/** Split [0,total) into near-equal connected ranges, bounded by the useful chunk floor. */
export function splitRanges(total, connections) {
  const count = Math.max(1, Math.min(clampConnections(connections), Math.max(1, Math.floor(total / MIN_CHUNK_BYTES))))
  if (count <= 1) return [{ start: 0, end: total - 1 }]
  const chunk = Math.ceil(total / count)
  const ranges = []
  for (let start = 0; start < total; start += chunk) {
    ranges.push({ start, end: Math.min(total - 1, start + chunk - 1) })
  }
  return ranges
}

function checkCancelled(signal) {
  if (signal.aborted) throw new DownloadAbortError()
}

function pathKey(path) {
  const absolute = resolve(path)
  return process.platform === 'win32' ? absolute.toLowerCase() : absolute
}

async function openPartial(path, overwrite, signal) {
  checkCancelled(signal)
  await prepareCheckpoint(path, overwrite)
  checkCancelled(signal)
  if (overwrite) {
    // Never truncate an existing link's target through the temporary name.
    try {
      await unlink(path)
    } catch (error) {
      if (error.code !== 'ENOENT') throw error
    }
    checkCancelled(signal)
  }
  return open(path, 'wx')
}

/** Keep a request's header timeout separate from its caller's cancellation. */
function linkSignal(parent, timeoutMs) {
  const controller = new AbortController()
  let timedOut = false
  let disposed = false
  const abortFromParent = () => {
    try {
      controller.abort(parent.reason)
    } catch {}
  }
  if (parent.aborted) abortFromParent()
  else parent.addEventListener('abort', abortFromParent, { once: true })
  const timer = setTimeout(() => {
    timedOut = true
    try {
      controller.abort(new Error('connect timeout'))
    } catch {}
  }, Math.max(1, timeoutMs))
  return {
    controller,
    get timedOut() {
      return timedOut
    },
    clearHeaderTimeout() {
      clearTimeout(timer)
    },
    dispose() {
      if (disposed) return
      disposed = true
      clearTimeout(timer)
      parent.removeEventListener('abort', abortFromParent)
    },
  }
}

function describeNetworkFailure(error) {
  const cause = error !== null && typeof error === 'object' && error.cause !== undefined ? error.cause : undefined
  const code = (cause !== null && typeof cause === 'object' ? cause.code : undefined)
    ?? (error !== null && typeof error === 'object' ? error.code : undefined)
  switch (code) {
    case 'ENOTFOUND':
      return 'DNS lookup failed'
    case 'ECONNREFUSED':
      return 'connection refused'
    case 'ETIMEDOUT':
    case 'UND_ERR_CONNECT_TIMEOUT':
      return 'connection timed out'
    case 'ECONNRESET':
      return 'connection reset'
    case 'UND_ERR_SOCKET':
      return 'connection closed unexpectedly'
    default:
      break
  }
  const message = error !== null && typeof error === 'object' && error.message !== undefined
    ? String(error.message)
    : 'network error'
  return code !== undefined ? `${message} (${code})` : message
}

async function cancelBody(response) {
  try {
    const body = response?.body
    if (body !== null && body !== undefined && typeof body.cancel === 'function') await body.cancel()
  } catch {}
}

async function requestHeaders(url, init, headers, parentSignal, timeoutMs, fetchImpl) {
  const linked = linkSignal(parentSignal, timeoutMs)
  let response
  try {
    response = await fetchImpl(url, { ...init, headers, signal: linked.controller.signal })
  } catch (error) {
    const timedOut = linked.timedOut
    linked.dispose()
    if (parentSignal.aborted) throw new DownloadAbortError()
    if (timedOut) {
      throw new DownloadError(`connect timeout after ${Math.max(1, Math.ceil(timeoutMs / 1000))}s (no response; check network or proxy)`)
    }
    throw new DownloadError(describeNetworkFailure(error))
  }
  linked.clearHeaderTimeout()
  return { response, linked }
}

async function writeAllAt(handle, chunk, position) {
  let offset = 0
  while (offset < chunk.byteLength) {
    const { bytesWritten } = await handle.write(chunk, offset, chunk.byteLength - offset, position + offset)
    if (!bytesWritten) throw new DownloadError('could not write downloaded bytes to disk')
    offset += bytesWritten
  }
}

function renderProgressLine(state, options, now) {
  if (state.phase === 'verifying') return 'Verifying SHA-256…'
  if (state.phase === 'publishing') return 'Saving…'
  const { estimateSeconds, stallAfterMs } = options
  const stalled = now - state.lastDataAt >= stallAfterMs
  const stalledSeconds = stalled ? Math.floor((now - state.lastDataAt) / 1000) : 0
  if (state.phase === 'connecting') {
    const parts = ['Connecting…']
    if (estimateSeconds > 0) parts.push(`est. total ${formatClock(estimateSeconds)}`)
    if (stalled) parts.push(`no data ${stalledSeconds}s`)
    return parts.join(' · ')
  }
  const total = state.total
  const knownTotal = Number.isFinite(total) && total > 0
  const rate = state.speed.rate(now)
  const parts = []
  if (knownTotal) {
    const percent = Math.max(0, Math.min(100, Math.floor(state.bytes / total * 100)))
    parts.push(`${percent}%`, `${formatBytes(state.bytes)}/${formatBytes(total)}`)
  } else {
    parts.push(formatBytes(state.bytes))
  }
  parts.push(formatRate(rate))
  if (knownTotal && rate > 0) {
    parts.push(`ETA ${formatClock(Math.ceil(Math.max(0, total - state.bytes) / rate))}`)
  }
  if (!knownTotal && estimateSeconds > 0) parts.push(`est. total ${formatClock(estimateSeconds)}`)
  if (state.connectionCount > 0) parts.push(`${state.connectionCount} conn`)
  if (stalled) parts.push(`no data ${stalledSeconds}s`)
  return parts.join(' · ')
}

/**
 * Download one URL into `finalPath` through `partPath`, then publish on success.
 * Failures and cancellation leave `partPath` in place for inspection/retry.
 * @param {object} options
 * @param {string} options.url
 * @param {string} options.partPath
 * @param {string} options.finalPath
 * @param {boolean} [options.overwrite] Host passes false by default. Direct callers retain replacement semantics.
 * @param {boolean} [options.resume]
 * @param {string} [options.sha256]
 * @param {ReturnType<import('./transfer.js').createPauseControl>} [options.control]
 * @param {AbortSignal} [options.signal]
 * @param {number} [options.estimateSeconds]
 * @param {number} [options.connections]
 * @param {number} [options.connectTimeoutMs]
 * @param {number} [options.stallAfterMs]
 * @param {unknown} [options.dispatcher]
 * @param {typeof fetch} [options.fetchImpl] fetch implementation to pair with a custom dispatcher
 * @param {(line: string) => void} [options.onProgress]
 * @param {(text: string) => void} [options.log]
 */
export async function downloadFile(options) {
  // Protect both names, including an explicit overwrite racing another job.
  const paths = [options.partPath, options.finalPath, options.partPath + '.resume.json'].map(pathKey)
  if (new Set(paths).size !== paths.length || paths.some(path => activePaths.has(path))) {
    throw new DownloadError('download paths conflict with each other or another active download')
  }
  for (const path of paths) activePaths.add(path)
  try {
    return await runDownload(options)
  } finally {
    for (const path of paths) activePaths.delete(path)
  }
}

async function runDownload(options) {
  const {
    url, partPath, finalPath, signal, resume = false, overwrite = !resume, control,
    estimateSeconds: estimate, connections = 1,
    connectTimeoutMs = 30000, stallAfterMs = 15000,
    dispatcher, onProgress, log: writeLog,
    fetchImpl = globalThis.fetch,
  } = options
  if (signal?.aborted) throw new DownloadAbortError()
  if (resume && overwrite) throw new DownloadError('resume and overwrite cannot be combined')
  if (options.sha256 !== undefined && (typeof options.sha256 !== 'string' || !/^[a-f0-9]{64}$/i.test(options.sha256))) {
    throw new DownloadError('sha256 must be 64 hexadecimal digits')
  }
  const sha256 = options.sha256?.toLowerCase()

  const wanted = clampConnections(connections)
  const estimateSeconds = estimate > 0 ? Math.ceil(estimate) : undefined
  const mainSignal = signal ?? new AbortController().signal
  const startedAt = Date.now()
  const state = {
    phase: 'connecting',
    total: undefined,
    bytes: 0,
    lastDataAt: startedAt,
    connectionCount: 0,
    speed: new SpeedWindow(),
    lastEmitAt: 0,
  }
  const log = (text) => {
    try {
      writeLog?.(text)
    } catch {}
  }
  const emit = (force = false) => {
    const now = Date.now()
    if (!force && now - state.lastEmitAt < PROGRESS_THROTTLE_MS) return
    state.lastEmitAt = now
    try {
      const line = renderProgressLine(state, { estimateSeconds, stallAfterMs }, now)
      onProgress?.(control?.paused && state.phase === 'downloading' ? 'Paused · ' + line.split(' · 0 B/s')[0] : line)
    } catch {}
  }
  const ticker = setInterval(() => emit(true), 1000)
  const init = { redirect: 'follow' }
  if (dispatcher !== undefined) init.dispatcher = dispatcher
  const baseHeaders = { 'Accept-Encoding': 'identity', Accept: '*/*' }
  let handle, closeCheckpoint
  let published = false
  const activeRanges = new Set()
  control?.listen(() => {
    state.lastDataAt = Date.now()
    state.speed.reset(state.bytes, state.lastDataAt)
    if (control.paused && closeCheckpoint) {
      for (const request of activeRanges) {
        request.paused = true
        request.controller.abort()
      }
    }
    emit(true)
  })
  const record = (range, chunk) => {
    if (range?.hasher) {
      range.hasher.update(chunk)
      range.next += chunk.byteLength
    }
    state.bytes += chunk.byteLength
    state.lastDataAt = Date.now()
    state.speed.add(state.bytes, state.lastDataAt)
    emit()
  }
  const finish = async () => {
    if (control?.paused) await control.wait(mainSignal)
    await handle.close()
    handle = undefined
    if (control?.paused) await control.wait(mainSignal)
    checkCancelled(mainSignal)
    if (sha256) {
      state.phase = 'verifying'
      emit(true)
      await verifyFile(partPath, sha256, mainSignal)
      log(`SHA-256 verified: ${sha256}\n`)
    }
    state.phase = 'publishing'
    emit(true)
    // Publication is the commit point. Do not report cancellation after it.
    checkCancelled(mainSignal)
    if (overwrite) {
      await rename(partPath, finalPath)
    } else {
      await publishExclusive(partPath, finalPath, log)
    }
    published = true
    return { path: finalPath, bytes: state.bytes, total: state.total, elapsedMs: Date.now() - startedAt, connections: state.connectionCount }
  }

  try {
    emit(true)
    let single
    let total
    let etag
    let modified
    const saved = resume ? await loadResume(partPath, url, sha256, mainSignal) : undefined
    const track = async ranges => {
      if (!strongTag(etag) && !sha256) return
      closeCheckpoint = await checkpoint({ part: partPath, url, sha256, etag, total: state.total, ranges, saved, log })
    }

    if (wanted > 1 || saved) {
      const probe = await requestHeaders(url, init, { ...baseHeaders, Range: 'bytes=0-0' }, mainSignal, connectTimeoutMs, fetchImpl)
      const { response, linked } = probe
      if (response.status === 200) {
        if (saved) {
          await cancelBody(response)
          linked.dispose()
          throw new DownloadError('Server does not support resuming with Range')
        }
        single = probe
        log('Server did not honor the Range request; using 1 connection\n')
      } else if (response.status === 206) {
        const info = parseContentRange(response.headers.get('content-range'))
        const encoding = (response.headers.get('content-encoding') ?? '').toLowerCase()
        await cancelBody(response)
        linked.dispose()
        const valid = info !== undefined && info.start === 0 && info.end === 0 && info.total !== undefined
          && (encoding === '' || encoding === 'identity')
        if (valid && (saved || info.total >= MIN_MULTI_BYTES)) {
          total = info.total
          etag = response.headers.get('etag')
          modified = response.headers.get('last-modified')
        } else {
          log(valid
            ? 'File is below the segmented-download threshold; using 1 connection\n'
            : 'Range probe was unusable; using 1 connection\n')
        }
      } else {
        await cancelBody(response)
        linked.dispose()
        log(`Range probe answered HTTP ${response.status}; retrying without ranges\n`)
      }
    }

    if (saved && (saved.total !== total || (saved.etag && saved.etag !== etag))) {
      throw new DownloadError('Cannot resume: remote file changed or range probe failed')
    }
    if (single === undefined && total === undefined) {
      single = await requestHeaders(url, init, baseHeaders, mainSignal, connectTimeoutMs, fetchImpl)
    }

    if (single !== undefined) {
      const { response, linked } = single
      try {
        if (response.status !== 200) {
          throw new DownloadError(`HTTP ${response.status}${response.statusText ? ` ${response.statusText}` : ''}`)
        }
        const encoding = (response.headers.get('content-encoding') ?? '').toLowerCase()
        const lengthHeader = response.headers.get('content-length')
        const contentLength = lengthHeader !== null && /^\d+$/.test(lengthHeader.trim()) ? Number(lengthHeader) : undefined
        const knownTotal = (encoding === '' || encoding === 'identity') && contentLength !== undefined && contentLength > 0
          ? contentLength
          : undefined
        if (response.body === null || response.body === undefined) throw new DownloadError('response has no readable body')
        handle = await openPartial(partPath, overwrite, mainSignal)
        state.phase = 'downloading'
        state.total = knownTotal
        state.bytes = 0
        state.connectionCount = 1
        state.lastDataAt = Date.now()
        state.speed.reset(0, state.lastDataAt)
        const segment = { start: 0, end: knownTotal - 1 }
        etag = response.headers.get('etag')
        if (Number.isSafeInteger(knownTotal)) await track([segment])
        emit(true)
        const reader = response.body.getReader()
        try {
          for (;;) {
            if (control?.paused) await control.wait(mainSignal)
            checkCancelled(mainSignal)
            const { done, value } = await reader.read()
            if (done) break
            if (value === undefined || value.byteLength === 0) continue
            if (control?.paused) await control.wait(mainSignal)
            await writeAllAt(handle, value, state.bytes)
            record(segment, value)
          }
        } catch (error) {
          if (mainSignal.aborted) throw new DownloadAbortError()
          throw new DownloadError(describeNetworkFailure(error))
        } finally {
          try {
            await reader.cancel()
          } catch {}
        }
        if (knownTotal !== undefined && state.bytes !== knownTotal) {
          throw new DownloadError(`incomplete download: received ${state.bytes} of ${knownTotal} bytes`)
        }
        return await finish()
      } finally {
        // openPartial may fail before a reader exists. Release the response
        // before the Host waits for the proxy dispatcher to close.
        if (!response.body?.locked) await cancelBody(response)
        linked.dispose()
      }
    }

    if (!Number.isFinite(total) || total <= 0) throw new DownloadError('segmented download requires a finite file size')
    const ranges = saved?.ranges ?? splitRanges(total, wanted)
    state.phase = 'downloading'
    state.total = total
    state.bytes = ranges.reduce((n, r) => n + (r.next ?? r.start) - r.start, 0)
    state.connectionCount = Math.min(wanted, ranges.length)
    state.lastDataAt = Date.now()
    state.speed.reset(state.bytes, state.lastDataAt)
    handle = saved ? await reopenPartial(partPath, saved) : await openPartial(partPath, overwrite, mainSignal)
    checkCancelled(mainSignal)
    await handle.truncate(total)
    await track(ranges)
    if (saved) log(`Resumed ${state.bytes} verified bytes\n`)
    log(`Using ${state.connectionCount} connections for ${formatBytes(total)}\n`)
    emit(true)

    const group = new AbortController()
    const abortGroupFromMain = () => {
      try {
        group.abort(mainSignal.reason)
      } catch {}
    }
    if (mainSignal.aborted) abortGroupFromMain()
    else mainSignal.addEventListener('abort', abortGroupFromMain, { once: true })
    let failure

    const downloadRange = async (range) => {
      let offset = range.next ?? range.start
      let lastError
      let attempts = 0
      const backoff = async (attempt) => {
        const delay = RETRY_DELAYS_MS[attempt - 1]
        await sleep(delay + Math.floor(Math.random() * 150), undefined, { signal: group.signal })
      }
      while (offset <= range.end) {
        if (control?.paused) await control.wait(group.signal)
        if (group.signal.aborted) throw new DownloadAbortError('download stopped')
        if (attempts >= RANGE_ATTEMPTS) {
          throw new DownloadError(`download failed for bytes ${offset}-${range.end} after ${RANGE_ATTEMPTS} attempts${lastError ? `: ${lastError}` : ''}`)
        }
        attempts += 1
        const headers = { ...baseHeaders, Range: `bytes=${offset}-${range.end}` }
        if (etag?.startsWith('"')) headers['If-Range'] = etag
        else if (!etag && modified) headers['If-Range'] = modified
        const linked = linkSignal(group.signal, connectTimeoutMs)
        activeRanges.add(linked)
        const dispose = () => {
          activeRanges.delete(linked)
          linked.dispose()
        }
        let response
        try {
          response = await fetchImpl(url, { ...init, headers, signal: linked.controller.signal })
          linked.clearHeaderTimeout()
        } catch (error) {
          const timedOut = linked.timedOut
          dispose()
          if (mainSignal.aborted) throw new DownloadAbortError()
          if (group.signal.aborted) throw new DownloadAbortError('download stopped')
          if (linked.paused) {
            attempts--
            continue
          }
          lastError = timedOut
            ? `connect timeout after ${Math.max(1, Math.ceil(connectTimeoutMs / 1000))}s`
            : describeNetworkFailure(error)
          if (attempts < RANGE_ATTEMPTS) await backoff(attempts)
          continue
        }
        if (response.status === 206) {
          const info = parseContentRange(response.headers.get('content-range'))
          const encoding = (response.headers.get('content-encoding') ?? '').toLowerCase()
          // Some origins omit validators on the probe. Compare any values
          // supplied by later workers, including resumed requests.
          const responseTag = response.headers.get('etag')
          const responseModified = response.headers.get('last-modified')
          etag ??= responseTag
          modified ??= responseModified
          if ((responseTag && responseTag !== etag) || (responseModified && responseModified !== modified)) {
            await cancelBody(response)
            dispose()
            throw new DownloadError('remote file changed during segmented download')
          }
          const length = response.headers.get('content-length')
          if (info === undefined || info.start !== offset || info.end !== range.end || info.total !== total
            || (length !== null && Number(length) !== range.end - offset + 1)) {
            await cancelBody(response)
            dispose()
            throw new DownloadError(`unexpected range response while fetching bytes ${offset}-${range.end}`)
          }
          if (encoding !== '' && encoding !== 'identity') {
            await cancelBody(response)
            dispose()
            throw new DownloadError('server compressed a range response; segmented download cannot continue')
          }
          if (response.body === null || response.body === undefined) {
            dispose()
            lastError = 'range response had no body'
            if (attempts < RANGE_ATTEMPTS) await backoff(attempts)
            continue
          }
          const reader = response.body.getReader()
          let readError
          try {
            for (;;) {
              if (linked.paused) break
              if (control?.paused) await control.wait(group.signal)
              checkCancelled(group.signal)
              let next
              try {
                next = await reader.read()
              } catch (error) {
                readError = error
                break
              }
              const { done, value } = next
              if (done || linked.paused) break
              if (value === undefined || value.byteLength === 0) continue
              if (value.byteLength > range.end - offset + 1) {
                throw new DownloadError('range body exceeds its declared end')
              }
              if (control?.paused) await control.wait(group.signal)
              await writeAllAt(handle, value, offset)
              offset += value.byteLength
              record(range, value)
            }
          } finally {
            try {
              await reader.cancel()
            } catch {}
            dispose()
          }
          if (mainSignal.aborted) throw new DownloadAbortError()
          if (group.signal.aborted) throw new DownloadAbortError('download stopped')
          if (linked.paused) {
            attempts--
            continue
          }
          if (readError !== undefined && offset > range.end) throw new DownloadError(describeNetworkFailure(readError))
          if (readError !== undefined) lastError = describeNetworkFailure(readError)
          else if (offset <= range.end) lastError = 'range response ended early'
          if (offset <= range.end && attempts < RANGE_ATTEMPTS) await backoff(attempts)
          continue
        }
        const status = response.status
        const statusText = response.statusText
        await cancelBody(response)
        dispose()
        if (mainSignal.aborted) throw new DownloadAbortError()
        if (group.signal.aborted) throw new DownloadAbortError('download stopped')
        if (status === 200) throw new DownloadError('server stopped honoring Range requests; cannot continue segmented download')
        if ([408, 429, 500, 502, 503, 504].includes(status)) {
          lastError = `HTTP ${status}`
          if (attempts < RANGE_ATTEMPTS) await backoff(attempts)
          continue
        }
        throw new DownloadError(`HTTP ${status}${statusText ? ` ${statusText}` : ''} while fetching bytes ${offset}-${range.end}`)
      }
    }

    const queue = ranges.values()
    const work = async () => {
      for (const range of queue) await downloadRange(range)
    }
    const workers = Array.from({ length: state.connectionCount }, () => work().catch((error) => {
      if (failure === undefined) {
        failure = error
        try {
          group.abort(error)
        } catch {}
      }
    }))
    try {
      await Promise.all(workers)
    } finally {
      mainSignal.removeEventListener('abort', abortGroupFromMain)
    }
    if (mainSignal.aborted) throw new DownloadAbortError()
    if (failure !== undefined) throw failure
    if (state.bytes !== total) throw new DownloadError(`incomplete download: received ${state.bytes} of ${total} bytes`)
    return await finish()
  } catch (error) {
    if (mainSignal.aborted && error?.name !== 'AbortError') throw new DownloadAbortError()
    throw error
  } finally {
    clearInterval(ticker)
    control?.listen(undefined)
    if (handle !== undefined) {
      try {
        await handle.close()
      } catch {}
    }
    await closeCheckpoint?.(published)
  }
}
