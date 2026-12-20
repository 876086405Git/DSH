// Cross-platform live CLI environment synthesis (Windows registry PATH + safe
// recursive %VAR% expansion + bundled Node injection; POSIX whitelisted login
// shell probe with -ilc -> -lc fallback and sentinel stripping).
import { execFile, spawn } from 'node:child_process';
import { randomBytes } from 'node:crypto';
import { existsSync as fsExistsSync } from 'node:fs';
import { homedir } from 'node:os';
import { basename, dirname, join, posix, win32 } from 'node:path';

const ALLOWED_POSIX_SHELLS = new Set(['zsh', 'bash', 'fish', 'sh', 'dash']);
const REG_USER_ENV = 'HKCU\\Environment';
const REG_SYSTEM_ENV = 'HKLM\\SYSTEM\\CurrentControlSet\\Control\\Session Manager\\Environment';
const REG_INHERITED_VARS = new Set([
  'PNPM_HOME', 'VOLTA_HOME', 'BUN_INSTALL', 'FNM_DIR', 'NVM_HOME', 'NVM_SYMLINK',
  'SCOOP', 'SCOOP_GLOBAL', 'MISE_DATA_DIR', 'CARGO_HOME', 'DENO_INSTALL',
  'CLAUDE_CONFIG_DIR', 'CODEX_HOME', 'DSH_HOME', 'PI_CODING_AGENT_DIR',
  'CLAUDE_CODE_EXECUTABLE', 'CODEX_EXECUTABLE',
]);
const VOLATILE_SHELL_KEYS = new Set([
  'PWD', 'OLDPWD', 'SHLVL', '_', 'DSH_GO_ENV_MARK', 'DSH_GO_SHELL_PROBE',
]);
const SHELL_MAX_STDOUT = 256 * 1024;
const REG_TIMEOUT_MS = 3_000;
const SHELL_TIMEOUT_MS = 5_000;
const WIN_TTL_MS = 15_000;
const POSIX_TTL_MS = 60_000;

/** Splits a PATH string, trimming whitespace and matching surrounding quotes. */
export function splitPathEnv(value, platform = process.platform) {
  if (typeof value !== 'string' || !value) return [];
  const sep = platform === 'win32' ? ';' : ':';
  const result = [];
  for (const raw of value.split(sep)) {
    let entry = raw.trim();
    if ((entry.startsWith('"') && entry.endsWith('"')) || (entry.startsWith("'") && entry.endsWith("'"))) {
      entry = entry.slice(1, -1).trim();
    }
    if (entry) result.push(entry);
  }
  return result;
}

/** Canonical PATH key name present in `env` (`Path` on Windows when present, else `PATH`). */
export function pathKeyOf(env = {}, platform = process.platform) {
  if (platform === 'win32') {
    for (const key of Object.keys(env)) {
      if (key.toUpperCase() === 'PATH') return key;
    }
  }
  return 'PATH';
}

/** Case-insensitive on Windows, exact on POSIX, preserving first-seen order. */
export function dedupePathEntries(entries, platform = process.platform) {
  const isWin = platform === 'win32';
  const seen = new Set();
  const kept = [];
  for (const raw of entries) {
    if (typeof raw !== 'string') continue;
    let entry = raw.trim();
    if ((entry.startsWith('"') && entry.endsWith('"')) || (entry.startsWith("'") && entry.endsWith("'"))) {
      entry = entry.slice(1, -1).trim();
    }
    if (!entry) continue;
    let key = isWin ? entry.replace(/\//g, '\\') : entry;
    // Strip trailing slashes except drive roots (`C:\`) or POSIX root (`/`).
    if (isWin) {
      if (!/^[a-zA-Z]:\\$/.test(key)) key = key.replace(/\\+$/, '');
      key = key.toLowerCase();
    } else if (key.length > 1) {
      key = key.replace(/\/+$/, '');
    }
    if (seen.has(key)) continue;
    seen.add(key);
    kept.push(entry);
  }
  return kept;
}

/**
 * Merges `baseEnv` and `overrides` into a clean record. On Windows, matching
 * keys are reconciled case-insensitively so `{ ...process.env, PATH: ... }`
 * never leaves both `Path` and `PATH`. `undefined` override values unset keys.
 */
export function normalizeEnv(baseEnv = {}, overrides = {}, platform = process.platform) {
  const isWin = platform === 'win32';
  const result = {};
  const keyIndex = isWin ? new Map() : undefined;
  const assign = (key, value) => {
    if (isWin) {
      const upper = key.toUpperCase();
      const existing = keyIndex.get(upper);
      if (value === undefined) {
        if (existing !== undefined) {
          delete result[existing];
          keyIndex.delete(upper);
        }
        return;
      }
      if (existing !== undefined && existing !== key) delete result[existing];
      keyIndex.set(upper, key);
      result[key] = String(value);
    } else if (value === undefined) {
      delete result[key];
    } else {
      result[key] = String(value);
    }
  };
  for (const [key, value] of Object.entries(baseEnv ?? {})) {
    if (value !== undefined) assign(key, value);
  }
  for (const [key, value] of Object.entries(overrides ?? {})) {
    assign(key, value);
  }
  return result;
}

/** Ensures the running Node executable's directory is present on PATH (appended if absent). */
export function injectNodeDir(env, execPath = process.execPath, platform = process.platform) {
  const nodeDir = execPath ? (platform === 'win32' ? win32.dirname(execPath) : posix.dirname(execPath)) : '';
  if (!nodeDir) return normalizeEnv(env, {}, platform);
  const sep = platform === 'win32' ? ';' : ':';
  const normalized = normalizeEnv(env, {}, platform);
  const key = pathKeyOf(normalized, platform);
  const current = splitPathEnv(normalized[key] ?? '', platform);
  const merged = dedupePathEntries([...current, nodeDir], platform);
  normalized[key] = merged.join(sep);
  return normalized;
}

/**
 * Recursively expands Windows `%VAR%` placeholders up to `maxDepth` levels
 * with cycle detection. Unknown or cyclic variables stay literal.
 */
export function expandWindowsEnvVars(value, lookup, maxDepth = 32) {
  if (typeof value !== 'string' || !value.includes('%')) return value ?? '';
  const expand = (text, depth, stack) => {
    if (depth >= maxDepth || !text.includes('%')) return text;
    return text.replace(/%([^%\r\n]+)%/g, (match, rawName) => {
      const upper = rawName.toUpperCase();
      if (stack.has(upper)) return match;
      const resolved = lookup(upper);
      if (resolved === undefined) return match;
      const nextStack = new Set(stack);
      nextStack.add(upper);
      return expand(String(resolved), depth + 1, nextStack);
    });
  };
  return expand(value, 0, new Set());
}

/** Parses `reg.exe query <key>` stdout into `{ [upperName]: { name, type, value } }`. */
export function parseRegQueryValues(stdout) {
  const values = {};
  for (const line of String(stdout ?? '').split(/\r?\n/)) {
    const match = /^\s{4}(.+?)\s{4}(REG_[A-Z0-9_]+)\s{4}(.*)$/.exec(line);
    if (!match) continue;
    const [, rawName, type, value] = match;
    const name = rawName.trim();
    if (!name || name === '(Default)') continue;
    values[name.toUpperCase()] = { name, type, value };
  }
  return values;
}

function defaultRunReg(args) {
  const systemRoot = process.env.SystemRoot || process.env.SYSTEMROOT || 'C:\\Windows';
  const regPath = win32.join(systemRoot, 'System32', 'reg.exe');
  const command = fsExistsSync(regPath) ? regPath : 'reg.exe';
  return new Promise(resolve => {
    try {
      execFile(command, args, { timeout: REG_TIMEOUT_MS, killSignal: 'SIGKILL', windowsHide: true, maxBuffer: 512 * 1024 }, (error, stdout) => {
        if (error && !stdout) return resolve('');
        resolve(String(stdout ?? ''));
      });
    } catch {
      resolve('');
    }
  });
}

function getCaseInsensitive(env, upperName) {
  for (const [key, value] of Object.entries(env ?? {})) {
    if (key.toUpperCase() === upperName && typeof value === 'string' && value !== '') return value;
  }
  return undefined;
}

/** Finds Windows fnm `aliases\\default` directories (never written to the registry by `fnm env`). */
export function resolveWindowsFnmDefaultDirs({ env = process.env, home = homedir(), existsSync = fsExistsSync } = {}) {
  const roots = [
    getCaseInsensitive(env, 'FNM_DIR'),
    getCaseInsensitive(env, 'APPDATA') ? win32.join(getCaseInsensitive(env, 'APPDATA'), 'fnm') : undefined,
    getCaseInsensitive(env, 'LOCALAPPDATA') ? win32.join(getCaseInsensitive(env, 'LOCALAPPDATA'), 'fnm') : undefined,
    home ? win32.join(home, '.fnm') : undefined,
  ].filter(Boolean);
  const dirs = [];
  for (const root of dedupePathEntries(roots, 'win32')) {
    const alias = win32.join(root, 'aliases', 'default');
    const nested = win32.join(alias, 'installation');
    if (existsSync(nested)) dirs.push(nested);
    else if (existsSync(alias)) dirs.push(alias);
  }
  return dedupePathEntries(dirs, 'win32');
}

/** Reads Windows HKCU + HKLM Environment registry keys and expands PATH safely. */
export async function readWindowsRegistryEnvironment({
  baseEnv = process.env,
  home = homedir(),
  runReg = defaultRunReg,
  existsSync = fsExistsSync,
} = {}) {
  const [userOut, systemOut] = await Promise.all([
    runReg(['query', REG_USER_ENV]).catch(() => ''),
    runReg(['query', REG_SYSTEM_ENV]).catch(() => ''),
  ]);
  const userMap = parseRegQueryValues(userOut);
  const systemMap = parseRegQueryValues(systemOut);

  const procUpper = new Map();
  for (const [key, value] of Object.entries(baseEnv ?? {})) {
    if (typeof value === 'string') procUpper.set(key.toUpperCase(), value);
  }
  // Lookup priority: process -> user registry -> system registry.
  const lookup = upper => {
    if (procUpper.has(upper)) return procUpper.get(upper);
    if (userMap[upper] !== undefined) return userMap[upper].value;
    if (systemMap[upper] !== undefined) return systemMap[upper].value;
    return undefined;
  };

  const userPathRaw = userMap.PATH?.value ?? '';
  const systemPathRaw = systemMap.PATH?.value ?? '';
  const userPath = expandWindowsEnvVars(userPathRaw, lookup, 32);
  const systemPath = expandWindowsEnvVars(systemPathRaw, lookup, 32);

  // Pull selected non-PATH tool env vars from registry when missing in baseEnv.
  const extraVars = {};
  for (const upper of REG_INHERITED_VARS) {
    if (procUpper.has(upper)) continue;
    const entry = userMap[upper] ?? systemMap[upper];
    if (!entry?.value) continue;
    const expanded = entry.type === 'REG_EXPAND_SZ' || entry.value.includes('%')
      ? expandWindowsEnvVars(entry.value, lookup, 32)
      : entry.value;
    if (expanded) extraVars[entry.name] = expanded;
  }

  const fnmEnv = normalizeEnv(baseEnv, extraVars, 'win32');
  const fnmDirs = resolveWindowsFnmDefaultDirs({ env: fnmEnv, home, existsSync });
  const userEntries = splitPathEnv(userPath, 'win32');
  const systemEntries = splitPathEnv(systemPath, 'win32');
  const terminalEntries = dedupePathEntries([...userEntries, ...systemEntries, ...fnmDirs], 'win32');

  return {
    userEntries,
    systemEntries,
    fnmDirs,
    terminalPath: terminalEntries.join(';'),
    extraVars,
  };
}

function shellSingleQuote(value) {
  return `'${String(value).replace(/'/g, "'\\''")}'`;
}

function probePosixShell(shell, args, { env, cwd, mark, spawnImpl = spawn, timeoutMs = SHELL_TIMEOUT_MS }) {
  return new Promise(resolve => {
    let child;
    try {
      child = spawnImpl(shell, args, {
        cwd,
        env: { ...env, DSH_GO_ENV_MARK: mark, DSH_GO_SHELL_PROBE: '1' },
        stdio: ['ignore', 'pipe', 'ignore'],
        detached: true,
      });
    } catch {
      return resolve(undefined);
    }
    let text = '';
    let bytes = 0;
    let settled = false;
    const finish = result => {
      if (settled) return;
      settled = true;
      clearTimeout(timer);
      resolve(result);
    };
    const killGroup = () => {
      if (!child.pid) return;
      try { process.kill(-child.pid, 'SIGKILL'); } catch {
        try { child.kill('SIGKILL'); } catch { /* already ended */ }
      }
    };
    const timer = setTimeout(() => {
      killGroup();
      finish(undefined);
    }, timeoutMs);
    timer.unref?.();
    child.stdout?.on('data', chunk => {
      const piece = Buffer.isBuffer(chunk) ? chunk : Buffer.from(String(chunk));
      if (bytes >= SHELL_MAX_STDOUT) return;
      const room = SHELL_MAX_STDOUT - bytes;
      text += piece.subarray(0, room).toString('utf8');
      bytes += Math.min(piece.length, room);
    });
    child.once('error', () => finish(undefined));
    child.once('close', () => {
      const parts = text.split(mark);
      // Use the last sentinel pair so profile banners/MOTD before it are ignored.
      if (parts.length < 3) return finish(undefined);
      const rawJson = parts[parts.length - 2];
      try {
        const parsed = JSON.parse(rawJson);
        if (!parsed || typeof parsed !== 'object' || Array.isArray(parsed)) return finish(undefined);
        const clean = {};
        for (const [key, value] of Object.entries(parsed)) {
          if (VOLATILE_SHELL_KEYS.has(key) || typeof value !== 'string') continue;
          clean[key] = value;
        }
        finish(clean);
      } catch {
        finish(undefined);
      }
    });
  });
}

/** Whitelisted POSIX login-shell environment probe (-ilc with -lc fallback). */
export async function readPosixLoginShellEnv({
  baseEnv = process.env,
  home = homedir(),
  execPath = process.execPath,
  platform = process.platform,
  spawnImpl = spawn,
  timeoutMs = SHELL_TIMEOUT_MS,
} = {}) {
  const rawShell = typeof baseEnv.SHELL === 'string' ? baseEnv.SHELL.trim() : '';
  const name = rawShell ? basename(rawShell).toLowerCase() : '';
  const shell = ALLOWED_POSIX_SHELLS.has(name) ? rawShell : (platform === 'darwin' ? '/bin/zsh' : '/bin/sh');
  const shellName = basename(shell).toLowerCase();
  const mark = `__dsh_go_env_${randomBytes(6).toString('hex')}__`;
  const script = `${shellSingleQuote(execPath)} -e 'process.stdout.write(process.env.DSH_GO_ENV_MARK+JSON.stringify(process.env)+process.env.DSH_GO_ENV_MARK)'`;

  const attempts = (shellName === 'zsh' || shellName === 'bash')
    ? [['-i', '-l', '-c', script], ['-l', '-c', script]]
    : shellName === 'fish'
      ? [['-l', '-c', script]]
      : [['-l', '-c', script], ['-c', script]];

  for (const args of attempts) {
    const probed = await probePosixShell(shell, args, { env: baseEnv, cwd: home, mark, spawnImpl, timeoutMs });
    if (probed && Object.keys(probed).length > 0) return probed;
  }
  return undefined;
}

/**
 * Synthesizes a fresh CLI discovery & spawn environment for the host platform,
 * always keeping bundled Node on PATH so `.cmd`/`.js` shims work without global Node.
 */
export async function resolveCliEnvironment({
  baseEnv = process.env,
  platform = process.platform,
  home = homedir(),
  execPath = process.execPath,
  runReg = defaultRunReg,
  spawnImpl = spawn,
  existsSync = fsExistsSync,
} = {}) {
  const isWin = platform === 'win32';
  const sep = isWin ? ';' : ':';
  const normalizedBase = normalizeEnv(baseEnv, {}, platform);
  const pathKey = pathKeyOf(normalizedBase, platform);
  const basePathEntries = splitPathEnv(normalizedBase[pathKey] ?? '', platform);
  const nodeDir = execPath ? (isWin ? win32.dirname(execPath) : posix.dirname(execPath)) : '';

  const noProbe = getCaseInsensitive(normalizedBase, 'DSH_GO_NO_HOST_ENV_PROBE')?.trim().toLowerCase();
  if (noProbe === '1' || noProbe === 'true') {
    const env = injectNodeDir(normalizedBase, execPath, platform);
    const pKey = pathKeyOf(env, platform);
    return {
      env,
      delta: { [pKey]: env[pKey] },
      loginPath: basePathEntries.join(sep),
      refreshedAt: Date.now(),
    };
  }

  if (isWin) {
    const reg = await readWindowsRegistryEnvironment({ baseEnv: normalizedBase, home, runReg, existsSync });
    const env = normalizeEnv(normalizedBase, reg.extraVars, 'win32');
    const mergedPath = dedupePathEntries([
      ...basePathEntries,
      ...reg.userEntries,
      ...reg.systemEntries,
      ...reg.fnmDirs,
      nodeDir,
    ], 'win32');
    const pathKeyWin = pathKeyOf(env, 'win32');
    env[pathKeyWin] = mergedPath.join(sep);
    return {
      env,
      delta: { ...reg.extraVars, [pathKeyWin]: env[pathKeyWin] },
      loginPath: reg.terminalPath || basePathEntries.join(sep),
      refreshedAt: Date.now(),
    };
  }

  const probed = await readPosixLoginShellEnv({ baseEnv: normalizedBase, home, execPath, platform, spawnImpl });
  if (!probed) {
    const env = injectNodeDir(normalizedBase, execPath, platform);
    return {
      env,
      delta: { PATH: env.PATH },
      loginPath: basePathEntries.join(sep),
      refreshedAt: Date.now(),
    };
  }
  const merged = { ...probed, ...normalizedBase };
  const shellEntries = splitPathEnv(probed.PATH ?? '', platform);
  const mergedPath = dedupePathEntries([...shellEntries, ...basePathEntries, nodeDir], platform);
  merged.PATH = mergedPath.join(sep);
  const extraVars = {};
  for (const key of REG_INHERITED_VARS) {
    if (!Object.hasOwn(normalizedBase, key) && typeof probed[key] === 'string' && probed[key]) {
      extraVars[key] = probed[key];
    }
  }
  return {
    env: merged,
    delta: { ...extraVars, PATH: merged.PATH },
    loginPath: shellEntries.length > 0 ? dedupePathEntries(shellEntries, platform).join(sep) : basePathEntries.join(sep),
    refreshedAt: Date.now(),
  };
}

/** Cached cross-platform environment resolver with short TTL and forced refresh support. */
export class CliEnvironmentManager {
  #platform;
  #home;
  #execPath;
  #ttlMs;
  #runReg;
  #spawnImpl;
  #existsSync;
  #cached;
  #pending;
  #generation = 0;

  constructor({
    platform = process.platform,
    home,
    execPath = process.execPath,
    ttlMs,
    runReg = defaultRunReg,
    spawnImpl = spawn,
    existsSync = fsExistsSync,
  } = {}) {
    this.#platform = platform;
    this.#home = home;
    this.#execPath = execPath;
    this.#ttlMs = ttlMs ?? (platform === 'win32' ? WIN_TTL_MS : POSIX_TTL_MS);
    this.#runReg = runReg;
    this.#spawnImpl = spawnImpl;
    this.#existsSync = existsSync;
  }

  invalidate() {
    this.#cached = undefined;
    this.#pending = undefined;
    this.#generation += 1;
  }

  get lastResolvedAt() {
    return this.#cached?.at ?? 0;
  }

  /** Synchronous best-effort snapshot (uses last resolved env or baseEnv + bundled Node). */
  cachedEnv(baseEnv = process.env) {
    const basePath = baseEnv[pathKeyOf(baseEnv, this.#platform)] ?? '';
    if (this.#cached && this.#cached.basePath === basePath) {
      return normalizeEnv(this.#cached.result.env, {}, this.#platform);
    }
    return injectNodeDir(normalizeEnv(baseEnv, {}, this.#platform), this.#execPath, this.#platform);
  }

  /** Returns only synthesized PATH + discovered tool vars (never copying unrelated process.env keys). */
  cachedDelta(baseEnv = process.env) {
    const basePath = baseEnv[pathKeyOf(baseEnv, this.#platform)] ?? '';
    if (this.#cached && this.#cached.basePath === basePath && this.#cached.result.delta) {
      return { ...this.#cached.result.delta };
    }
    return {};
  }

  async resolve({ baseEnv = process.env, refresh = false } = {}) {
    const basePath = baseEnv[pathKeyOf(baseEnv, this.#platform)] ?? '';
    if (!refresh && this.#cached && this.#cached.basePath === basePath
      && Date.now() - this.#cached.at < this.#ttlMs) {
      return this.#cached.result;
    }
    if (!refresh && this.#pending && this.#pending.basePath === basePath) {
      return this.#pending.promise;
    }
    if (refresh) this.#generation += 1;
    const gen = this.#generation;
    const home = this.#home ?? (this.#platform === 'win32'
      ? (getCaseInsensitive(baseEnv, 'USERPROFILE') || getCaseInsensitive(baseEnv, 'HOME') || homedir())
      : (baseEnv.HOME || homedir()));
    const promise = resolveCliEnvironment({
      baseEnv,
      platform: this.#platform,
      home,
      execPath: this.#execPath,
      runReg: this.#runReg,
      spawnImpl: this.#spawnImpl,
      existsSync: this.#existsSync,
    }).then(result => {
      if (this.#generation === gen) {
        this.#cached = { at: Date.now(), basePath, result };
      }
      return result;
    }).finally(() => {
      if (this.#pending?.promise === promise) this.#pending = undefined;
    });
    this.#pending = { basePath, promise };
    return promise;
  }
}

/**
 * Lightweight fallback locator used only when a unit test supplies a mock
 * backend module without upstream `locateExecutable` / `discoverExecutable`.
 */
export function fallbackLocateExecutable(command, { env = process.env, executableOverride, platform = process.platform, existsSync = fsExistsSync } = {}) {
  const target = (typeof executableOverride === 'string' && executableOverride.trim()) ? executableOverride : command;
  if (!target || typeof target !== 'string') return undefined;
  const isWin = platform === 'win32';
  const cleaned = target.trim().replace(/^"(.*)"$/, '$1');
  if (!cleaned) return undefined;
  const exts = isWin ? ['.exe', '.cmd', '.bat'] : [''];
  const hasExt = isWin && /\.(?:exe|cmd|bat|ps1)$/i.test(cleaned);
  if (cleaned.includes('/') || cleaned.includes('\\') || /^[a-zA-Z]:/.test(cleaned)) {
    const candidates = hasExt ? [cleaned] : [cleaned, ...exts.map(ext => `${cleaned}${ext}`)];
    for (const file of candidates) {
      if (existsSync(file)) return { executablePath: file, source: executableOverride ? 'override' : 'path', offPath: false };
    }
    return undefined;
  }
  if (executableOverride) return undefined;
  const pathKey = pathKeyOf(env, platform);
  const dirs = splitPathEnv(env[pathKey] ?? '', platform);
  const names = hasExt ? [cleaned] : (isWin ? [`${cleaned}.exe`, `${cleaned}.cmd`, `${cleaned}.bat`] : [cleaned]);
  for (const dir of dirs) {
    for (const name of names) {
      const file = isWin ? win32.join(dir, name) : posix.join(dir, name);
      if (existsSync(file)) return { executablePath: file, source: 'path', offPath: false };
    }
  }
  return undefined;
}
