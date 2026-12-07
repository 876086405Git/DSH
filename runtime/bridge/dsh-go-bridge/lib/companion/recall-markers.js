import * as fs from 'node:fs';
import * as promises from 'node:fs/promises';
import { createHash, randomUUID } from 'node:crypto';
import { homedir } from 'node:os';
import { join, resolve } from 'node:path';
import { fields } from './schema.js';
import { canonicalUuid, recallError, validRecallSessionId } from './recall-schema.js';
import { RECALL_SELECTOR } from './recall-selector.js';

export const RECALL_MARKER_SCHEMA = 'dsh-go/companion-recall-session';
const MAX_BYTES = 4096;
const MAX_CACHE = 2048;
const UTF8_DECODER = new TextDecoder('utf-8', { fatal: true });
const unavailable = () => recallError(503, 'tag-unavailable', 'Companion recall session marker is unavailable');

export function createRecallMarkers({ directory, io = promises, syncIO = fs } = {}) {
  const home = process.env.DSH_HOME?.trim() || join(homedir(), '.dsh');
  const root = resolve(directory ?? join(home, 'companion', 'recall-sessions'));
  const canCache = syncIO === fs;
  let probe;
  let rootMissing = false;
  const pathCache = new Map();
  const validated = new Map();
  const cacheSet = (map, key, value) => {
    if (map.size >= MAX_CACHE && !map.has(key)) map.delete(map.keys().next().value);
    map.set(key, value);
  };
  const pathFor = (sessionId) => {
    if (typeof sessionId !== 'string') throw unavailable();
    let cached = pathCache.get(sessionId);
    if (cached === undefined) {
      cached = join(root, `${createHash('sha256').update(sessionId, 'utf8').digest('hex')}.json`);
      cacheSet(pathCache, sessionId, cached);
    }
    return cached;
  };
  function readSync(sessionId) {
    if (typeof sessionId !== 'string') throw unavailable();
    if (canCache && rootMissing) {
      try {
        const dir = syncIO.lstatSync(root);
        if (!dir.isDirectory()) throw unavailable();
        rootMissing = false;
      } catch (error) {
        if (error?.code === 'ENOENT') return null;
        throw unavailable();
      }
    }
    let fd;
    let observed = false;
    let path;
    try {
      path = pathFor(sessionId);
      // A symlink, directory, malformed document or read failure is never
      // absence. The fixed engine fallback also denies any existing marker.
      const entry = canCache ? syncIO.lstatSync(path, { bigint: true }) : syncIO.lstatSync(path);
      observed = true;
      if (!entry.isFile()) { validated.delete(path); throw unavailable(); }
      if (canCache && entry.ino !== 0n) {
        const hit = validated.get(path);
        if (hit && hit.dev === entry.dev && hit.ino === entry.ino && hit.size === entry.size
          && hit.mtimeNs === entry.mtimeNs && hit.ctimeNs === entry.ctimeNs) {
          return { ...hit.doc };
        }
      }
      fd = syncIO.openSync(path, fs.constants.O_RDONLY | (fs.constants.O_NOFOLLOW ?? 0));
      const info = canCache ? syncIO.fstatSync(fd, { bigint: true }) : syncIO.fstatSync(fd);
      const byteSize = typeof info.size === 'bigint' ? Number(info.size) : info.size;
      if (!info.isFile() || byteSize > MAX_BYTES) { validated.delete(path); throw unavailable(); }
      const data = Buffer.alloc(MAX_BYTES + 1);
      let size = 0;
      while (size < data.length) {
        const count = syncIO.readSync(fd, data, size, data.length - size, size);
        if (count === 0) break;
        size += count;
      }
      if (size > MAX_BYTES) { validated.delete(path); throw unavailable(); }
      const doc = JSON.parse(UTF8_DECODER.decode(data.subarray(0, size)));
      if (!fields(doc, ['schema', 'v', 'sessionId', 'storeId', 'protocol']) || doc.schema !== RECALL_MARKER_SCHEMA
        || doc.v !== 1 || doc.sessionId !== sessionId || !validRecallSessionId(doc.sessionId)
        || !canonicalUuid(doc.storeId) || doc.protocol !== RECALL_SELECTOR) {
        validated.delete(path);
        throw unavailable();
      }
      if (canCache && info.ino !== 0n) {
        cacheSet(validated, path, {
          dev: info.dev, ino: info.ino, size: info.size,
          mtimeNs: info.mtimeNs, ctimeNs: info.ctimeNs, doc: { ...doc },
        });
      }
      return doc;
    } catch (error) {
      if (!observed && error?.code === 'ENOENT') {
        if (path !== undefined) validated.delete(path);
        if (canCache) {
          try {
            const dir = syncIO.lstatSync(root);
            if (dir.isSymbolicLink()) {
              if (!syncIO.statSync(root).isDirectory()) throw unavailable();
            } else if (!dir.isDirectory()) {
              throw unavailable();
            }
          } catch (dirError) {
            if (dirError?.code === 'ENOENT') rootMissing = true;
            else throw unavailable();
          }
        }
        return null;
      }
      if (path !== undefined) validated.delete(path);
      throw unavailable();
    } finally {
      if (fd !== undefined) try { syncIO.closeSync(fd); } catch {}
    }
  }
  async function syncDirectory() {
    const handle = await io.open(root, 'r');
    try { await handle.sync(); } finally { await handle.close(); }
  }
  async function publish(path, data) {
    rootMissing = false;
    validated.delete(path);
    const temporary = join(root, `.recall-${randomUUID()}.tmp`);
    let handle;
    try {
      await io.mkdir(root, { recursive: true, mode: 0o700 });
      handle = await io.open(temporary, 'wx', 0o600);
      await handle.writeFile(data, 'utf8');
      await handle.sync();
      await handle.close(); handle = undefined;
      // Markers are immutable: atomic link publication cannot overwrite a
      // marker that appeared concurrently. Temp and destination share a dir.
      await io.link(temporary, path);
      await syncDirectory();
    } catch { throw unavailable(); }
    finally {
      if (handle !== undefined) await handle.close().catch(() => {});
      await io.unlink(temporary).catch(() => {});
    }
  }
  return {
    readSync,
    async available() {
      if (probe !== undefined) return probe;
      const attempt = (async () => {
        const target = join(root, `.probe-${randomUUID()}.tmp`);
        try { await publish(target, '{}'); return true; }
        catch { return false; }
        finally { await io.unlink(target).catch(() => {}); }
      })();
      probe = attempt;
      const available = await attempt;
      // Share an in-flight probe and retain successful capability evidence,
      // but a temporary storage failure cannot disable recall for this epoch.
      if (!available && probe === attempt) probe = undefined;
      return available;
    },
    async write(sessionId, storeId) {
      if (!validRecallSessionId(sessionId) || !canonicalUuid(storeId)) throw unavailable();
      if (readSync(sessionId) !== null) throw recallError(409, 'session-not-clean', 'Use a new clean session for automatic recall');
      const data = JSON.stringify({ schema: RECALL_MARKER_SCHEMA, v: 1, sessionId, storeId, protocol: RECALL_SELECTOR });
      if (Buffer.byteLength(data) > MAX_BYTES) throw unavailable();
      const target = pathFor(sessionId);
      await publish(target, data);
      validated.delete(target);
      const stored = readSync(sessionId);
      if (stored?.storeId !== storeId) throw unavailable();
    },
  };
}
