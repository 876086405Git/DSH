// Plugin private lightweight KV storage (`ctx.dshGo.storage`): global + per-session JSON files
// stored under $DSH_HOME/dsh-go/plugin-storage/<safe-pkg>/, physically isolated from plugin-config.
import { createHash, randomUUID } from "node:crypto";
import { mkdir, open, readdir, readFile, rename, rm, stat, unlink } from "node:fs/promises";
import { homedir } from "node:os";
import { join } from "node:path";
import { LIMITS, PKG } from "./limits.js";
import { toJson } from "./util.js";

const KV_KEY = /^[A-Za-z0-9][A-Za-z0-9._:/-]{0,127}$/;
const SESSION_ID = /^[^\u0000-\u001f\u007f]{1,256}$/;
const FORBIDDEN_KEYS = new Set(["__proto__", "prototype", "constructor"]);
const HASH_FILE = /^[0-9a-f]{64}\.json$/;

export class StorageError extends Error {
  constructor(code, message) {
    super(message);
    this.code = code;
  }
}

const PKG_DECODE_MAP = { "%25": "%", "%5f": "_", "%2e": "." };

function encodePkgPart(part) {
  return part.replace(/%/g, "%25").replace(/_/g, "%5f").replace(/\.+$/, (dots) => "%2e".repeat(dots.length));
}

function decodePkgPart(part) {
  if (part === "" || part.includes("_") || part.includes("/") || part.includes("\\")) return undefined;
  if (/%(?!(?:25|5f|2e))/.test(part)) return undefined;
  return part.replace(/%(?:25|5f|2e)/g, (m) => PKG_DECODE_MAP[m]);
}

/**
 * Strictly bijective directory encoding for valid PKG names.
 * Escapes `%` and `_` before mapping scoped `/` to `__`, prefixes unscoped packages with `_`
 * (avoiding Windows reserved device names), and percent-encodes trailing dots (preventing
 * Windows NTFS trailing-dot aliasing such as `foo.` vs `foo`).
 */
export function safePkgDirName(pkg) {
  if (typeof pkg !== "string" || !PKG.test(pkg)) throw new StorageError("invalid-package", "invalid package name");
  if (pkg.startsWith("@")) {
    const slash = pkg.indexOf("/");
    const scope = pkg.slice(0, slash).replace(/%/g, "%25").replace(/_/g, "%5f");
    const name = encodePkgPart(pkg.slice(slash + 1));
    return `${scope}__${name}`;
  }
  return `_${encodePkgPart(pkg)}`;
}

export function decodePkgDirName(dirName) {
  if (typeof dirName !== "string" || dirName === "") return undefined;
  let pkg;
  if (dirName.startsWith("@")) {
    const parts = dirName.split("__");
    if (parts.length !== 2) return undefined;
    const scope = decodePkgPart(parts[0]);
    const name = decodePkgPart(parts[1]);
    if (scope === undefined || name === undefined) return undefined;
    pkg = `${scope}/${name}`;
  } else if (dirName.startsWith("_")) {
    const name = decodePkgPart(dirName.slice(1));
    if (name === undefined || name.startsWith("@")) return undefined;
    pkg = name;
  } else {
    return undefined;
  }
  return PKG.test(pkg) && safePkgDirName(pkg) === dirName ? pkg : undefined;
}

const sessionHash = (sessionId) => createHash("sha256").update(sessionId).digest("hex");

function validateKey(key) {
  if (typeof key !== "string" || !KV_KEY.test(key) || FORBIDDEN_KEYS.has(key)) {
    throw new StorageError("invalid-key", "storage key must match ^[A-Za-z0-9][A-Za-z0-9._:/-]{0,127}$");
  }
}

function validateSessionId(sessionId) {
  if (typeof sessionId !== "string" || !SESSION_ID.test(sessionId)) {
    throw new StorageError("invalid-session", "sessionId must be a 1-256 character string");
  }
}

function emptyStore(pkg) {
  return { v: 1, pkg, entries: Object.create(null) };
}

async function readStore(filePath, pkg) {
  let raw;
  try {
    raw = await readFile(filePath, "utf8");
  } catch (error) {
    if (error?.code === "ENOENT") return { store: emptyStore(pkg), exists: false };
    throw error;
  }
  try {
    const parsed = JSON.parse(raw);
    const entries = Object.create(null);
    if (parsed && typeof parsed === "object" && parsed.entries && typeof parsed.entries === "object" && !Array.isArray(parsed.entries)) {
      for (const [k, v] of Object.entries(parsed.entries)) {
        if (!FORBIDDEN_KEYS.has(k)) entries[k] = v;
      }
    }
    return { store: { v: 1, pkg, entries }, exists: true };
  } catch {
    return { store: emptyStore(pkg), exists: true };
  }
}

async function atomicWrite(filePath, text) {
  const dir = join(filePath, "..");
  await mkdir(dir, { recursive: true, mode: 0o700 });
  const tmp = join(dir, `.kv-${randomUUID()}.tmp`);
  let fh;
  try {
    fh = await open(tmp, "wx", 0o600);
    await fh.writeFile(text, "utf8");
    await fh.sync();
    await fh.close();
    fh = undefined;
    await rename(tmp, filePath);
  } catch (error) {
    try { await fh?.close(); } catch {}
    try { await unlink(tmp); } catch {}
    throw error;
  }
}

export class PluginStorage {
  constructor({ rootDir, limits = LIMITS, logger } = {}) {
    this.rootDir = rootDir;
    this.limits = limits;
    this.logger = logger;
    this.queues = new Map();
  }

  baseDir() {
    if (this.rootDir) return this.rootDir;
    const home = process.env.DSH_HOME?.trim() || join(homedir(), ".dsh");
    return join(home, "dsh-go", "plugin-storage");
  }

  pkgDir(pkg) {
    return join(this.baseDir(), safePkgDirName(pkg));
  }

  #serialized(pkg, fn) {
    const key = safePkgDirName(pkg);
    const prev = this.queues.get(key) ?? Promise.resolve();
    const next = prev.then(fn, fn);
    const tail = next.then(() => {}, () => {});
    this.queues.set(key, tail);
    tail.finally(() => { if (this.queues.get(key) === tail) this.queues.delete(key); });
    return next;
  }

  async #measureUsage(pkgPath, replacePath, newBytes, isNewSession) {
    let total = 0;
    const globalFile = join(pkgPath, "global.json");
    if (globalFile === replacePath) {
      total += newBytes;
    } else {
      try { total += (await stat(globalFile)).size; } catch {}
    }
    const sessionsDir = join(pkgPath, "sessions");
    let entries = [];
    try { entries = await readdir(sessionsDir); } catch {}
    const sessionFiles = [];
    for (const name of entries) {
      if (!HASH_FILE.test(name)) continue;
      const full = join(sessionsDir, name);
      if (full === replacePath) {
        total += newBytes;
        sessionFiles.push({ path: full, size: newBytes, mtimeMs: Date.now(), replacing: true });
        continue;
      }
      try {
        const st = await stat(full);
        if (!st.isFile()) continue;
        total += st.size;
        sessionFiles.push({ path: full, size: st.size, mtimeMs: st.mtimeMs, replacing: false });
      } catch {}
    }
    if (isNewSession && !sessionFiles.some((f) => f.replacing)) {
      total += newBytes;
      sessionFiles.push({ path: replacePath, size: newBytes, mtimeMs: Date.now(), replacing: true });
    }
    return { total, sessionFiles };
  }

  #scopeHandle(pkg, sessionId) {
    const isSession = sessionId !== undefined;
    const targetPath = () => {
      const dir = this.pkgDir(pkg);
      return isSession ? join(dir, "sessions", `${sessionHash(sessionId)}.json`) : join(dir, "global.json");
    };
    return {
      get: (key) => {
        validateKey(key);
        return this.#serialized(pkg, async () => {
          const { store } = await readStore(targetPath(), pkg);
          if (!Object.hasOwn(store.entries, key)) return undefined;
          return JSON.parse(JSON.stringify(store.entries[key]));
        });
      },
      set: (key, value) => {
        validateKey(key);
        const json = toJson(value);
        if (json === undefined) throw new StorageError("invalid-value", "storage value must be JSON-serializable");
        if (json.bytes > this.limits.storageValueBytes) {
          throw new StorageError("value-too-large", `storage value exceeds ${this.limits.storageValueBytes} bytes`);
        }
        return this.#serialized(pkg, async () => {
          const pkgPath = this.pkgDir(pkg);
          const filePath = targetPath();
          const { store, exists } = await readStore(filePath, pkg);
          const keys = Object.keys(store.entries);
          if (!Object.hasOwn(store.entries, key) && keys.length >= this.limits.storageKeysPerScope) {
            throw new StorageError("quota-exceeded", `scope exceeds ${this.limits.storageKeysPerScope} keys`);
          }
          store.entries[key] = json.value;
          const serialized = JSON.stringify({ v: 1, pkg, entries: store.entries });
          const nextBytes = Buffer.byteLength(serialized, "utf8");
          const usage = await this.#measureUsage(pkgPath, filePath, nextBytes, isSession && !exists);
          const evictCandidates = usage.sessionFiles
            .filter((f) => !f.replacing)
            .sort((a, b) => a.mtimeMs - b.mtimeMs);
          let total = usage.total;
          let sessionCount = usage.sessionFiles.length;
          const toEvict = [];
          while (sessionCount > this.limits.storageSessionsPerPlugin && evictCandidates.length > 0) {
            const victim = evictCandidates.shift();
            toEvict.push(victim.path);
            total -= victim.size;
            sessionCount--;
          }
          if (total > this.limits.storagePluginBytes) {
            throw new StorageError("quota-exceeded", `plugin storage exceeds ${this.limits.storagePluginBytes} bytes`);
          }
          for (const victimPath of toEvict) {
            try { await unlink(victimPath); } catch {}
          }
          await atomicWrite(filePath, serialized);
        });
      },
      delete: (key) => {
        validateKey(key);
        return this.#serialized(pkg, async () => {
          const filePath = targetPath();
          const { store, exists } = await readStore(filePath, pkg);
          if (!exists || !Object.hasOwn(store.entries, key)) return false;
          delete store.entries[key];
          if (Object.keys(store.entries).length === 0) {
            try { await unlink(filePath); } catch {}
          } else {
            await atomicWrite(filePath, JSON.stringify({ v: 1, pkg, entries: store.entries }));
          }
          return true;
        });
      },
      list: (prefix = "") => {
        if (typeof prefix !== "string" || prefix.length > 128) {
          throw new StorageError("invalid-key", "list prefix must be a string up to 128 characters");
        }
        return this.#serialized(pkg, async () => {
          const { store } = await readStore(targetPath(), pkg);
          return Object.keys(store.entries).filter((k) => k.startsWith(prefix)).sort();
        });
      },
      clear: () => this.#serialized(pkg, async () => {
        try { await unlink(targetPath()); } catch (error) {
          if (error?.code !== "ENOENT") throw error;
        }
      }),
    };
  }

  /** Returns the scoped storage API bound strictly to `pkg`. */
  forPlugin(pkg) {
    safePkgDirName(pkg);
    const root = this.#scopeHandle(pkg, undefined);
    return {
      ...root,
      session: (sessionId) => {
        validateSessionId(sessionId);
        return this.#scopeHandle(pkg, sessionId);
      },
    };
  }

  /** Removes per-session storage files across all plugins when a session is deleted. */
  async forgetSession(sessionId) {
    if (typeof sessionId !== "string" || !SESSION_ID.test(sessionId)) return 0;
    const base = this.baseDir();
    let dirs;
    try { dirs = await readdir(base); } catch { return 0; }
    const fileName = `${sessionHash(sessionId)}.json`;
    let removed = 0;
    for (const dir of dirs) {
      const pkg = decodePkgDirName(dir);
      if (pkg === undefined) continue;
      await this.#serialized(pkg, async () => {
        try {
          await unlink(join(base, dir, "sessions", fileName));
          removed++;
        } catch (error) {
          if (error?.code !== "ENOENT") this.logger?.warn?.(error);
        }
      });
    }
    return removed;
  }

  /** Deletes all storage for one plugin package. */
  async deletePlugin(pkg) {
    const dir = this.pkgDir(pkg);
    return this.#serialized(pkg, async () => {
      let existed = false;
      try {
        await stat(dir);
        existed = true;
      } catch {}
      if (existed) await rm(dir, { recursive: true, force: true });
      return existed;
    });
  }

  /**
   * Garbage-collects storage directories for uninstalled plugins only.
   * `knownInstalled` MUST include disabled plugins so disabling never erases user data.
   */
  async gcUninstalled(knownInstalled) {
    if (!(knownInstalled instanceof Set)) return 0;
    const base = this.baseDir();
    let dirs;
    try { dirs = await readdir(base); } catch { return 0; }
    let removed = 0;
    for (const dir of dirs) {
      const pkg = decodePkgDirName(dir);
      if (pkg === undefined || knownInstalled.has(pkg)) continue;
      if (await this.deletePlugin(pkg)) removed++;
    }
    return removed;
  }
}
