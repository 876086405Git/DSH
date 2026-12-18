// Per-backend custom CLI executable overrides persisted in cli-paths.json.
// Writes are serialized and atomic; empty or null path clears the override.
import { randomUUID } from 'node:crypto';
import { readFileSync } from 'node:fs';
import { mkdir, readFile, rename, rm, writeFile } from 'node:fs/promises';
import { dirname, join } from 'node:path';
import { AgentError } from './errors.js';

const CONTROL_CHARS = /[\x00-\x1f\x7f]/;
const MAX_PATH_LENGTH = 4096;

/** Validates and normalizes an override path; returns `null` to clear. */
export function normalizeOverridePath(raw) {
  if (raw === null || raw === undefined) return null;
  if (typeof raw !== 'string') throw new AgentError('bad-request', 'path must be a string or null');
  if (CONTROL_CHARS.test(raw)) throw new AgentError('bad-request', 'path must not contain control characters');
  let cleaned = raw.trim();
  if ((cleaned.startsWith('"') && cleaned.endsWith('"')) || (cleaned.startsWith("'") && cleaned.endsWith("'"))) {
    cleaned = cleaned.slice(1, -1).trim();
  }
  if (!cleaned) return null;
  if (cleaned.length > MAX_PATH_LENGTH) throw new AgentError('bad-request', `path must be at most ${MAX_PATH_LENGTH} characters`);
  return cleaned;
}

function parseStoredMap(text) {
  const parsed = JSON.parse(text);
  if (!parsed || typeof parsed !== 'object' || Array.isArray(parsed)) {
    throw new Error('cli-paths must be a JSON object');
  }
  const clean = {};
  for (const [id, value] of Object.entries(parsed)) {
    if (typeof id !== 'string' || !id || id.length > 128 || CONTROL_CHARS.test(id)) {
      throw new Error('invalid backend id in cli-paths');
    }
    const normalized = normalizeOverridePath(value);
    if (normalized) clean[id] = normalized;
  }
  return clean;
}

export class CliPaths {
  #file;
  #entries;
  #pending = Promise.resolve();

  constructor(dataRoot) {
    this.#file = join(dataRoot, 'cli-paths.json');
  }

  get pending() { return this.#pending; }

  async #read() {
    if (this.#entries === undefined) {
      try {
        this.#entries = parseStoredMap(await readFile(this.#file, 'utf8'));
      } catch (error) {
        if (error.code !== 'ENOENT') throw new AgentError('cli-paths-invalid', 'custom CLI path settings could not be read');
        this.#entries = {};
      }
    }
    return this.#entries;
  }

  /** Synchronous read for spawn/login hot paths; falls back to `{}` on ENOENT or unreadable disk. */
  getSync(backendId) {
    if (this.#entries === undefined) {
      try {
        this.#entries = parseStoredMap(readFileSync(this.#file, 'utf8'));
      } catch (error) {
        if (error.code === 'ENOENT') this.#entries = {};
        else return undefined;
      }
    }
    return this.#entries[backendId];
  }

  async all() {
    return this.#run(async () => ({ ...(await this.#read()) }));
  }

  async get(backendId) {
    return (await this.all())[backendId];
  }

  set(backendId, rawPath) {
    if (typeof backendId !== 'string' || !backendId || backendId.length > 128 || CONTROL_CHARS.test(backendId)) {
      throw new AgentError('bad-request', 'invalid backend id');
    }
    const normalized = normalizeOverridePath(rawPath);
    return this.#run(async () => {
      const current = await this.#read();
      const next = { ...current };
      if (normalized === null) delete next[backendId];
      else next[backendId] = normalized;
      await mkdir(dirname(this.#file), { recursive: true });
      const temporary = `${this.#file}.${randomUUID()}.tmp`;
      try {
        await writeFile(temporary, `${JSON.stringify(next, null, 2)}\n`, { mode: 0o600 });
        await rename(temporary, this.#file);
      } catch (error) {
        await rm(temporary, { force: true }).catch(() => {});
        throw error;
      }
      this.#entries = next;
      return normalized;
    });
  }

  #run(operation) {
    const result = this.#pending.then(operation);
    this.#pending = result.catch(() => {});
    return result;
  }
}
