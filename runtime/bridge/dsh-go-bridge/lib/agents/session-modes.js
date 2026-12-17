// Persistent per-session permission modes and bypass helpers.
// Remembers each session's chosen permission mode across eviction, close and resume,
// and defines which modes enable hub-side auto-approval fallback.
import { mkdir, readFile, rename, writeFile } from 'node:fs/promises';
import { dirname, join } from 'node:path';

const MAX_ENTRIES = 200;
const BYPASS_MODES = new Set(['bypassPermissions', 'full-access', 'danger-full-access']);
const INTERACTIVE_TOOLS = new Set(['ExitPlanMode', 'AskUserQuestion']);

export const DEFAULT_MODE_OPTION = Object.freeze({ id: 'default', label: 'Default' });
export const SYNTHETIC_BYPASS_OPTION = Object.freeze({ id: 'bypassPermissions', label: 'Bypass permissions' });

export const isBypassMode = mode => typeof mode === 'string' && BYPASS_MODES.has(mode);

/** True only for regular tool permission prompts (never questions or plan approvals). */
export function isAutoApprovablePermission(request) {
  if (!request || typeof request.requestId !== 'string' || !request.requestId) return false;
  if (request.kind === 'plan' || request.kind === 'question') return false;
  if (INTERACTIVE_TOOLS.has(request.toolName) || INTERACTIVE_TOOLS.has(request.displayName)) return false;
  return true;
}

export class SessionModes {
  #file;
  #loaded;
  #writing = Promise.resolve();
  #seq = 0;

  constructor(dataRoot) {
    this.#file = dataRoot ? join(dataRoot, 'session-modes.json') : undefined;
  }

  #read() {
    return this.#loaded ??= (this.#file
      ? readFile(this.#file, 'utf8').then(text => parse(JSON.parse(text))).catch(() => new Map())
      : Promise.resolve(new Map()));
  }

  async get(key) {
    return (await this.#read()).get(key)?.mode;
  }

  async set(key, mode) {
    if (typeof key !== 'string' || !key || typeof mode !== 'string' || !mode) return;
    const entries = await this.#read();
    entries.delete(key);
    entries.set(key, { mode });
    while (entries.size > MAX_ENTRIES) entries.delete(entries.keys().next().value);
    if (!this.#file) return;
    const snapshot = JSON.stringify(Object.fromEntries(entries));
    const op = this.#writing.then(async () => {
      await mkdir(dirname(this.#file), { recursive: true, mode: 0o700 });
      const tmp = `${this.#file}.${process.pid}.${++this.#seq}.tmp`;
      await writeFile(tmp, snapshot, { mode: 0o600 });
      await rename(tmp, this.#file);
    });
    this.#writing = op.catch(() => {});
    await op;
  }

  get pending() {
    return this.#writing;
  }
}

function parse(raw) {
  const map = new Map();
  if (!raw || typeof raw !== 'object' || Array.isArray(raw)) return map;
  for (const [key, entry] of Object.entries(raw)) {
    const mode = typeof entry === 'string' ? entry : entry?.mode;
    if (typeof mode === 'string' && mode && mode.length <= 256) map.set(key, { mode });
  }
  while (map.size > MAX_ENTRIES) map.delete(map.keys().next().value);
  return map;
}
