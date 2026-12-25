import { createHash, randomUUID } from 'node:crypto'
import { constants } from 'node:fs'
import { copyFile, link, lstat, open, readFile, rename, unlink, writeFile } from 'node:fs/promises'

export function createPauseControl() {
  let paused = false
  const waiters = new Set()
  let changed
  return {
    get paused() { return paused },
    listen(fn) { changed = fn },
    setPaused(value) {
      if (value === paused) return
      paused = value
      if (!paused) for (const wake of waiters) wake()
      changed?.()
    },
    async wait(signal) {
      while (paused) {
        signal.throwIfAborted()
        await new Promise(resolve => {
          const wake = () => {
            signal.removeEventListener('abort', wake)
            waiters.delete(wake)
            resolve()
          }
          waiters.add(wake)
          signal.addEventListener('abort', wake, { once: true })
        })
        signal.throwIfAborted()
      }
    },
  }
}

export async function publishExclusive(part, target, log, operations = { link, copyFile }) {
  try {
    await operations.link(part, target)
  } catch (error) {
    if (!['ENOTSUP', 'EOPNOTSUPP', 'ENOSYS', 'EXDEV', 'EPERM', 'EACCES', 'EINVAL', 'UNKNOWN'].includes(error.code)) throw error
    log('Hard links unavailable. Copying exclusively to the destination.\n')
    await operations.copyFile(part, target, constants.COPYFILE_EXCL)
  }
  try {
    await unlink(part)
  } catch (error) {
    log(`Could not remove temporary file ${part}: ${error.message}\n`)
  }
}

const hash = () => createHash('sha256')
const digest = value => hash().update(value).digest('hex')

async function hashRange(file, start, end, signal) {
  const hasher = hash()
  const buffer = Buffer.allocUnsafe(Math.min(1024 * 1024, end - start))
  while (start < end) {
    signal.throwIfAborted()
    const { bytesRead } = await file.read(buffer, 0, Math.min(buffer.length, end - start), start)
    if (!bytesRead) throw new Error('partial file ended unexpectedly')
    hasher.update(buffer.subarray(0, bytesRead))
    start += bytesRead
  }
  return hasher
}

export async function verifyFile(path, expected, signal) {
  const file = await open(path, 'r')
  try {
    const actual = (await hashRange(file, 0, (await file.stat()).size, signal)).digest('hex')
    if (actual !== expected) throw new Error(`SHA-256 mismatch: expected ${expected}, received ${actual}`)
  } finally {
    await file.close()
  }
}

async function statIfPresent(path) {
  try {
    return await lstat(path)
  } catch (error) {
    if (error.code !== 'ENOENT') throw error
  }
}

// Only the URL fingerprint is stored. A preallocated .part length never
// implies completion. Validate the ordered partition and each prefix.
export async function loadResume(part, url, sha256, signal) {
  const stat = await statIfPresent(part)
  if (!stat) return
  const meta = part + '.resume.json'
  const record = await statIfPresent(meta)
  if (!stat.isFile() || stat.nlink !== 1 || !record?.isFile() || record.nlink !== 1 || record.size > 131072) {
    throw new Error('Cannot resume without a regular partial file and its checkpoint')
  }
  const saved = JSON.parse(await readFile(meta, 'utf8'))
  const { ranges, total, etag } = saved
  if (saved.format !== 'dsh-live-task-progress/v1' || saved.urlHash !== digest(url) || saved.sha256 !== sha256
      || (!sha256 && !strongTag(etag)) || !Number.isSafeInteger(total) || total < 1
      || stat.size > total || !Array.isArray(ranges) || ranges.length < 1 || ranges.length > 256) {
    throw new Error('Resume metadata does not match this download')
  }
  const file = await open(part, 'r')
  try {
    let cursor = 0
    for (const range of ranges) {
      const { start, end, next, checksum } = range
      if (start !== cursor || !Number.isSafeInteger(end) || end < start || end >= total
          || !Number.isSafeInteger(next) || next < start || next > end + 1 || next > stat.size) {
        throw new Error('Invalid resume range')
      }
      range.hasher = await hashRange(file, start, next, signal)
      if (range.hasher.copy().digest('hex') !== checksum) throw new Error('Partial file changed since checkpoint')
      cursor = end + 1
    }
    if (cursor !== total) throw new Error('Incomplete resume map')
    return { ranges, total, etag, stat }
  } finally {
    await file.close()
  }
}

export function strongTag(value) {
  return typeof value === 'string' && /^"[^"\r\n]*"$/.test(value) ? value : undefined
}

export async function reopenPartial(part, saved) {
  const handle = await open(part, 'r+')
  try {
    const current = await handle.stat()
    if (current.dev !== saved.stat.dev || current.ino !== saved.stat.ino || current.nlink !== 1
        || current.size !== saved.stat.size || current.mtimeMs !== saved.stat.mtimeMs) {
      throw new Error('Partial file changed while resuming')
    }
    return handle
  } catch (error) {
    await handle.close()
    throw error
  }
}

export async function prepareCheckpoint(part, overwrite) {
  const path = part + '.resume.json'
  const previous = await statIfPresent(path)
  if (!previous) return
  if (!overwrite || !previous.isFile() || previous.size > 131072) throw new Error('Checkpoint already exists')
  const old = JSON.parse(await readFile(path, 'utf8'))
  if (old.format !== 'dsh-live-task-progress/v1') throw new Error('Unknown checkpoint file')
  await unlink(path)
}

export async function checkpoint({ part, url, sha256, etag, total, ranges, saved, log }) {
  const path = part + '.resume.json'
  const base = { format: 'dsh-live-task-progress/v1', urlHash: digest(url), sha256, etag: strongTag(etag), total }
  for (const range of ranges) {
    range.next ??= range.start
    range.hasher ??= hash()
  }
  function snapshot() {
    return JSON.stringify({ ...base, ranges: ranges.map(({ start, end, next, hasher }) =>
      ({ start, end, next, checksum: hasher.copy().digest('hex') })) })
  }
  if (!saved) {
    await writeFile(path, snapshot(), { flag: 'wx', mode: 0o600 })
  }
  async function save() {
    const temp = path + '.' + randomUUID()
    try {
      await writeFile(temp, snapshot(), { flag: 'wx', mode: 0o600 })
      await rename(temp, path)
    } catch (error) {
      await unlink(temp).catch(() => {})
      log(`Cannot update resume checkpoint: ${error.message}\n`)
    }
  }
  let active
  const timer = setInterval(() => {
    if (!active) active = save().finally(() => { active = undefined })
  }, 5000)
  return async completed => {
    clearInterval(timer)
    await active
    if (completed) await unlink(path).catch(error => log(`Checkpoint cleanup failed: ${error.message}\n`))
    else await save()
  }
}
