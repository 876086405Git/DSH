// Read-only Windows WSL Agent CLI discovery with three-layer anti-cold-start protection:
//   Layer 1: HKCU\...\Lxss registry gate (0 distros or disabled -> zero wsl.exe calls)
//   Layer 2: `wsl.exe -l --running -q` with UTF-16LE/UTF-8 decoding, 3s cache, circuit breaker,
//            docker-desktop filtering, and asleep snapshot reuse (never wakes stopped distros)
//   Layer 3: Single batch `wsl.exe -d <distro> --exec sh -lc <script>` per running distro
//            with sentinel framing, inner `timeout`, and strict Windows mount exclusion.
import { execFile } from 'node:child_process';
import { randomBytes, randomUUID } from 'node:crypto';
import { existsSync } from 'node:fs';
import { mkdir, readFile, rename, rm, writeFile } from 'node:fs/promises';
import { dirname, join, win32 } from 'node:path';

const REG_LXSS = 'HKCU\\Software\\Microsoft\\Windows\\CurrentVersion\\Lxss';
const DOCKER_DISTRO = /^docker-desktop(?:-data)?$/i;
const WINDOWS_MNT = /^\/mnt\/[a-zA-Z](?:\/|$)/;
const REG_TIMEOUT_MS = 3_000;
const RUNNING_TIMEOUT_MS = 5_000;
const RUNNING_TTL_MS = 3_000;
const LXSS_TTL_MS = 15_000;
const DISTRO_TTL_MS = 30_000;
const PROBE_TIMEOUT_MS = 12_000;
const CIRCUIT_FAIL_ELAPSED_MS = 5_000;
const CIRCUIT_COOLDOWN_MS = 30_000;
const MAX_CONCURRENCY = 3;

export const WSL_CLI_TARGETS = [
  { backendId: 'claude', command: 'claude' },
  { backendId: 'codex', command: 'codex' },
  { backendId: 'acp:opencode', command: 'opencode' },
  { backendId: 'acp:gemini', command: 'gemini' },
  { backendId: 'acp:qwen', command: 'qwen' },
  { backendId: 'acp:pi', command: 'pi-acp' },
  { backendId: 'acp:agy', command: 'agy' },
  { backendId: 'acp:dsh', command: 'dsh' },
];

/** Decodes `wsl.exe` stdout safely across UTF-16LE (with/without BOM) and UTF-8. */
export function decodeWslOutput(raw) {
  if (typeof raw === 'string') {
    return raw.replace(/^\uFEFF/, '').replace(/\0/g, '');
  }
  const buf = Buffer.isBuffer(raw) ? raw : Buffer.from(raw ?? '');
  if (buf.length === 0) return '';
  if (buf.length >= 2 && buf[0] === 0xff && buf[1] === 0xfe) {
    return buf.subarray(2).toString('utf16le').replace(/\0/g, '');
  }
  if (buf.length >= 3 && buf[0] === 0xef && buf[1] === 0xbb && buf[2] === 0xbf) {
    return buf.subarray(3).toString('utf8').replace(/\0/g, '');
  }
  // Heuristic for BOM-less UTF-16LE (common from wsl.exe without WSL_UTF8=1):
  // significant NUL bytes in odd positions alongside non-NUL even bytes.
  if (buf.length >= 2) {
    const sample = Math.min(buf.length, 256);
    let oddNuls = 0;
    let evenNonNuls = 0;
    const pairs = Math.floor(sample / 2);
    for (let i = 0; i < pairs; i += 1) {
      if (buf[i * 2] !== 0) evenNonNuls += 1;
      if (buf[i * 2 + 1] === 0) oddNuls += 1;
    }
    if (pairs > 0 && oddNuls / pairs >= 0.4 && evenNonNuls / pairs >= 0.4) {
      return buf.toString('utf16le').replace(/^\uFEFF/, '').replace(/\0/g, '');
    }
  }
  return buf.toString('utf8').replace(/^\uFEFF/, '').replace(/\0/g, '');
}

/** Parses `reg.exe query HKCU\...\Lxss /s /v DistributionName` output. */
export function parseLxssDistros(stdout) {
  const seen = new Set();
  const distros = [];
  for (const line of String(stdout ?? '').split(/\r?\n/)) {
    const match = /^\s{4}DistributionName\s{4}REG_SZ\s{4}(.+?)\s*$/i.exec(line);
    if (!match) continue;
    const name = match[1].trim();
    if (!name || DOCKER_DISTRO.test(name)) continue;
    const key = name.toLowerCase();
    if (seen.has(key)) continue;
    seen.add(key);
    distros.push(name);
  }
  return distros;
}

/** Parses `wsl.exe -l --running -q` buffer/text into filtered distro names. */
export function parseRunningDistros(raw) {
  const text = decodeWslOutput(raw);
  const seen = new Set();
  const running = [];
  for (const line of text.split(/\r?\n/)) {
    const name = line.trim();
    if (!name || DOCKER_DISTRO.test(name)) continue;
    const key = name.toLowerCase();
    if (seen.has(key)) continue;
    seen.add(key);
    running.push(name);
  }
  return running;
}

/** Returns true if a POSIX path inside WSL resides on a mounted Windows drive. */
export function isWindowsMountedPath(filePath, extraMounts = []) {
  if (typeof filePath !== 'string' || !filePath.startsWith('/')) return false;
  if (WINDOWS_MNT.test(filePath)) return true;
  for (const mount of extraMounts) {
    if (!mount || mount === '/') continue;
    const prefix = mount.endsWith('/') ? mount : `${mount}/`;
    if (filePath === mount || filePath.startsWith(prefix)) return true;
  }
  return false;
}

/** Classifies Linux CLI installation source from its path inside WSL. */
export function classifyWslSource(filePath) {
  if (typeof filePath !== 'string') return 'other';
  if (/\/\.nvm\//i.test(filePath)) return 'nvm';
  if (/\/\.fnm\/|\/fnm\//i.test(filePath)) return 'fnm';
  if (/\/\.volta\//i.test(filePath)) return 'volta';
  if (/\/\.bun\//i.test(filePath)) return 'bun';
  if (/\/pnpm\//i.test(filePath)) return 'pnpm';
  if (/\/\.npm-global\/|\/\.npm\//i.test(filePath)) return 'npm';
  if (/\/\.yarn\//i.test(filePath)) return 'yarn';
  if (/\/mise\//i.test(filePath)) return 'mise';
  if (/\/\.asdf\//i.test(filePath)) return 'asdf';
  if (/\/\.cargo\//i.test(filePath)) return 'cargo';
  if (/\/\.deno\//i.test(filePath)) return 'deno';
  if (/\/linuxbrew\/|\/homebrew\//i.test(filePath)) return 'homebrew';
  if (/\/\.local\/bin\//i.test(filePath)) return 'local-bin';
  if (/^\/(?:usr\/local\/bin|usr\/bin|bin)\//.test(filePath)) return 'path';
  return 'other';
}

/** Builds the single POSIX `sh -lc` batch probe script run inside a running WSL distro. */
export function buildWslProbeScript(nonce, targets = WSL_CLI_TARGETS) {
  const begin = `__DSH_WSL_BEGIN_${nonce}__`;
  const end = `__DSH_WSL_END_${nonce}__`;
  const pairs = targets.map(t => `${t.backendId}=${t.command}`).join(' ');
  return [
    'set +e',
    `printf '\\n%s\\n' '${begin}'`,
    // Emit Windows 9p/drvfs mounts so both guest and host exclude Windows-hosted binaries.
    `_def_ifs="$IFS"`,
    `_nl='`,
    `'`,
    `WMNTS=""`,
    `if [ -r /proc/mounts ]; then`,
    `  WMNTS=$(awk '$3 == "9p" || $3 == "drvfs" { gsub(/\\\\040/, " ", $2); print $2 }' /proc/mounts 2>/dev/null)`,
    `fi`,
    `IFS="$_nl"`,
    `for m in $WMNTS; do`,
    `  [ -n "$m" ] && printf 'MOUNT\\t%s\\n' "$m"`,
    `done`,
    `IFS="$_def_ifs"`,
    `is_win_path() {`,
    `  p="$1"`,
    `  case "$p" in /mnt/[a-zA-Z]|/mnt/[a-zA-Z]/*) return 0 ;; esac`,
    `  _win_ifs="$IFS"; IFS="$_nl"`,
    `  for m in $WMNTS; do`,
    `    [ -z "$m" ] || [ "$m" = "/" ] && continue`,
    `    case "$p" in "$m"|"$m"/*) IFS="$_win_ifs"; return 0 ;; esac`,
    `  done`,
    `  IFS="$_win_ifs"`,
    `  return 1`,
    `}`,
    // Build colon-separated search directories: $PATH + common Linux tool/version-manager bins.
    `DIRS="$PATH"`,
    `add_dir() { [ -d "$1" ] && DIRS="$DIRS:$1"; }`,
    `add_dir "$HOME/.local/bin"`,
    `add_dir "$HOME/.bun/bin"`,
    `add_dir "$HOME/.volta/bin"`,
    `add_dir "$HOME/.local/share/pnpm"`,
    `add_dir "$HOME/.npm-global/bin"`,
    `add_dir "$HOME/.npm/bin"`,
    `add_dir "$HOME/.yarn/bin"`,
    `add_dir "$HOME/.cargo/bin"`,
    `add_dir "$HOME/.deno/bin"`,
    `add_dir "$HOME/.local/share/mise/shims"`,
    `add_dir "$HOME/.asdf/shims"`,
    `add_dir "$HOME/.opencode/bin"`,
    `add_dir "$HOME/.pi/agent/bin"`,
    `add_dir "/usr/local/bin"`,
    `add_dir "/home/linuxbrew/.linuxbrew/bin"`,
    `add_dir "$HOME/.local/share/fnm/aliases/default/bin"`,
    `add_dir "$HOME/.fnm/aliases/default/bin"`,
    `if [ -d "$HOME/.nvm/versions/node" ]; then`,
    `  for d in $(ls -1 "$HOME/.nvm/versions/node" 2>/dev/null | (sort -rV 2>/dev/null || sort -r)); do add_dir "$HOME/.nvm/versions/node/$d/bin"; done`,
    `fi`,
    `if [ -d "$HOME/.local/share/fnm/node-versions" ]; then`,
    `  for d in $(ls -1 "$HOME/.local/share/fnm/node-versions" 2>/dev/null | (sort -rV 2>/dev/null || sort -r)); do add_dir "$HOME/.local/share/fnm/node-versions/$d/installation/bin"; done`,
    `fi`,
    `if [ -d "$HOME/.fnm/node-versions" ]; then`,
    `  for d in $(ls -1 "$HOME/.fnm/node-versions" 2>/dev/null | (sort -rV 2>/dev/null || sort -r)); do add_dir "$HOME/.fnm/node-versions/$d/installation/bin"; done`,
    `fi`,
    `if [ -d "$HOME/.local/share/mise/installs/node" ]; then`,
    `  for d in $(ls -1 "$HOME/.local/share/mise/installs/node" 2>/dev/null | (sort -rV 2>/dev/null || sort -r)); do add_dir "$HOME/.local/share/mise/installs/node/$d/bin"; done`,
    `fi`,
    `HAS_TIMEOUT=0; command -v timeout >/dev/null 2>&1 && HAS_TIMEOUT=1`,
    `HAS_READLINK=0; command -v readlink >/dev/null 2>&1 && HAS_READLINK=1`,
    `for pair in ${pairs}; do`,
    `  bid="\${pair%%=*}"`,
    `  cmd="\${pair#*=}"`,
    `  found=""`,
    `  found_real=""`,
    `  _dir_ifs="$IFS"; IFS=':'`,
    `  for dir in $DIRS; do`,
    `    [ -z "$dir" ] && continue`,
    `    cand="$dir/$cmd"`,
    `    [ -f "$cand" ] && [ -x "$cand" ] || continue`,
    `    if is_win_path "$cand"; then continue; fi`,
    `    real="$cand"`,
    `    if [ "$HAS_READLINK" = "1" ]; then r=$(readlink -f "$cand" 2>/dev/null); [ -n "$r" ] && real="$r"; fi`,
    `    if is_win_path "$real"; then continue; fi`,
    `    found="$cand"; found_real="$real"; break`,
    `  done`,
    `  IFS="$_dir_ifs"`,
    `  [ -z "$found" ] && continue`,
    `  ver=""`,
    `  if [ "$HAS_TIMEOUT" = "1" ]; then`,
    `    ver=$(timeout 3 "$found" --version 2>/dev/null | head -n 3 | tr '\\r\\n\\t' '   ')`,
    `  else`,
    `    ver=$("$found" --version 2>/dev/null | head -n 3 | tr '\\r\\n\\t' '   ')`,
    `  fi`,
    `  printf 'CLI\\t%s\\t%s\\t%s\\t%s\\t%s\\n' "$bid" "$cmd" "$found" "$found_real" "$ver"`,
    `done`,
    `printf '%s\\n' '${end}'`,
  ].join('\n');
}

function parseWslBatchFrame(raw, nonce) {
  const text = decodeWslOutput(raw);
  const begin = `__DSH_WSL_BEGIN_${nonce}__`;
  const end = `__DSH_WSL_END_${nonce}__`;
  const startIdx = text.lastIndexOf(begin);
  if (startIdx < 0) return { complete: false, clis: [] };
  const afterBegin = text.slice(startIdx + begin.length);
  const endIdx = afterBegin.indexOf(end);
  if (endIdx < 0) return { complete: false, clis: [] };
  const body = afterBegin.slice(0, endIdx);

  const mounts = [];
  const rawClis = [];
  for (const line of body.split(/\r?\n/)) {
    if (line.startsWith('MOUNT\t')) {
      const mount = line.slice(6).trim();
      if (mount) mounts.push(mount);
    } else if (line.startsWith('CLI\t')) {
      const parts = line.split('\t');
      if (parts.length < 4) continue;
      const [, backendId, command, executablePath, realPath = '', versionRaw = ''] = parts;
      if (!backendId || !command || !executablePath) continue;
      rawClis.push({ backendId, command, executablePath, realPath, versionRaw });
    }
  }

  const seen = new Set();
  const clis = [];
  for (const item of rawClis) {
    if (seen.has(item.backendId)) continue;
    if (isWindowsMountedPath(item.executablePath, mounts)) continue;
    if (item.realPath && isWindowsMountedPath(item.realPath, mounts)) continue;
    seen.add(item.backendId);
    const version = /\d+\.\d+(?:\.\d+)?(?:[-+][\w.]+)?/.exec(item.versionRaw)?.[0];
    clis.push({
      backendId: item.backendId,
      command: item.command,
      executablePath: item.executablePath,
      ...(version ? { version } : {}),
      source: classifyWslSource(item.executablePath),
    });
  }
  return { complete: true, clis };
}

/** Extracts detected WSL CLIs from sentinel-framed batch stdout with host-side Windows-mount filtering. */
export function parseWslBatchOutput(raw, nonce) {
  return parseWslBatchFrame(raw, nonce).clis;
}

/** Builds a backendId -> wslMatches[] lookup map from a WSL scan snapshot. */
export function indexWslMatches(wslSnapshot) {
  const map = new Map();
  for (const distro of wslSnapshot?.distros ?? []) {
    for (const cli of distro.clis ?? []) {
      let list = map.get(cli.backendId);
      if (!list) map.set(cli.backendId, list = []);
      list.push({
        distro: distro.name,
        executablePath: cli.executablePath,
        ...(cli.version ? { version: cli.version } : {}),
        source: cli.source,
        state: distro.state,
      });
    }
  }
  return map;
}

function defaultRunReg(args) {
  const sysRoot = process.env.SystemRoot || process.env.SYSTEMROOT || 'C:\\Windows';
  const regPath = win32.join(sysRoot, 'System32', 'reg.exe');
  return new Promise(resolve => {
    try {
      execFile(existsSync(regPath) ? regPath : 'reg.exe', args, { timeout: REG_TIMEOUT_MS, killSignal: 'SIGKILL', windowsHide: true, maxBuffer: 512 * 1024 }, (error, stdout) => {
        if (error && !stdout) return resolve('');
        resolve(String(stdout ?? ''));
      });
    } catch {
      resolve('');
    }
  });
}

function defaultRunWsl(args, { timeoutMs = PROBE_TIMEOUT_MS } = {}) {
  const sysRoot = process.env.SystemRoot || process.env.SYSTEMROOT || 'C:\\Windows';
  const wslPath = win32.join(sysRoot, 'System32', 'wsl.exe');
  const command = existsSync(wslPath) ? wslPath : 'wsl.exe';
  const started = Date.now();
  return new Promise(resolve => {
    try {
      execFile(command, args, {
        timeout: timeoutMs,
        killSignal: 'SIGKILL',
        windowsHide: true,
        encoding: 'buffer',
        maxBuffer: 256 * 1024,
        env: { ...process.env, WSL_UTF8: '1' },
      }, (error, stdout) => {
        resolve({
          ok: !error,
          stdout: Buffer.isBuffer(stdout) ? stdout : Buffer.from(stdout ?? ''),
          elapsedMs: Date.now() - started,
          timedOut: Boolean(error?.killed || error?.code === 'ETIMEDOUT'),
        });
      });
    } catch {
      resolve({ ok: false, stdout: Buffer.alloc(0), elapsedMs: Date.now() - started, timedOut: false });
    }
  });
}

async function mapLimit(items, limit, fn) {
  const results = new Array(items.length);
  let next = 0;
  const worker = async () => {
    while (next < items.length) {
      const index = next++;
      results[index] = await fn(items[index], index);
    }
  };
  await Promise.all(Array.from({ length: Math.min(limit, items.length) }, worker));
  return results;
}

export class WslScanner {
  #dataRoot;
  #cacheFile;
  #platform;
  #runReg;
  #runWsl;
  #now;
  #nonce;
  #lxssCache; // { at, distros }
  #runningCache; // { at, names: Set<string> }
  #distroCache = new Map(); // lowerName -> { at, probedAt, clis }
  #diskCache; // { distros: { [name]: { probedAt, clis } } }
  #circuitUntil = 0;
  #pending;

  constructor({
    dataRoot,
    platform = process.platform,
    runReg = defaultRunReg,
    runWsl = defaultRunWsl,
    now = () => Date.now(),
    nonce = () => randomBytes(6).toString('hex'),
  } = {}) {
    this.#dataRoot = dataRoot;
    this.#cacheFile = dataRoot ? join(dataRoot, 'wsl-scan-cache.json') : undefined;
    this.#platform = platform;
    this.#runReg = runReg;
    this.#runWsl = runWsl;
    this.#now = now;
    this.#nonce = nonce;
  }

  invalidate() {
    this.#lxssCache = undefined;
    this.#runningCache = undefined;
    this.#distroCache.clear();
    this.#circuitUntil = 0;
  }

  async #listRegistered(refresh) {
    if (!refresh && this.#lxssCache && this.#now() - this.#lxssCache.at < LXSS_TTL_MS) {
      return this.#lxssCache.distros;
    }
    const regOut = await this.#runReg(['query', REG_LXSS, '/s', '/v', 'DistributionName']).catch(() => '');
    const distros = parseLxssDistros(regOut);
    this.#lxssCache = { at: this.#now(), distros };
    return distros;
  }

  async #readDiskCache() {
    if (this.#diskCache !== undefined) return this.#diskCache;
    if (!this.#cacheFile) return (this.#diskCache = { distros: {} });
    try {
      const parsed = JSON.parse(await readFile(this.#cacheFile, 'utf8'));
      const distros = parsed && typeof parsed.distros === 'object' && !Array.isArray(parsed.distros) ? parsed.distros : {};
      this.#diskCache = { distros };
    } catch {
      this.#diskCache = { distros: {} };
    }
    return this.#diskCache;
  }

  async #writeDiskCache(cache) {
    this.#diskCache = cache;
    if (!this.#cacheFile) return;
    const tmp = `${this.#cacheFile}.${randomUUID()}.tmp`;
    try {
      await mkdir(dirname(this.#cacheFile), { recursive: true });
      await writeFile(tmp, `${JSON.stringify({ version: 1, distros: cache.distros }, null, 2)}\n`, { mode: 0o600 });
      await rename(tmp, this.#cacheFile);
    } catch {
      await rm(tmp, { force: true }).catch(() => {});
    }
  }

  async #listRunning(refresh) {
    const now = this.#now();
    if (!refresh && now < this.#circuitUntil) {
      return new Set();
    }
    if (!refresh && this.#runningCache && now - this.#runningCache.at < RUNNING_TTL_MS) {
      return this.#runningCache.names;
    }
    const res = await this.#runWsl(['-l', '--running', '-q'], { timeoutMs: RUNNING_TIMEOUT_MS });
    if (!res.ok) {
      if (res.timedOut || res.elapsedMs >= CIRCUIT_FAIL_ELAPSED_MS) {
        this.#circuitUntil = this.#now() + CIRCUIT_COOLDOWN_MS;
      } else {
        this.#runningCache = { at: this.#now(), names: new Set() };
      }
      return new Set();
    }
    const names = new Set(parseRunningDistros(res.stdout).map(n => n.toLowerCase()));
    this.#runningCache = { at: this.#now(), names };
    return names;
  }

  async #probeDistro(name, refresh) {
    const key = name.toLowerCase();
    const cached = this.#distroCache.get(key);
    if (!refresh && cached && this.#now() - cached.at < DISTRO_TTL_MS) {
      return { probedAt: cached.probedAt, clis: cached.clis };
    }
    const nonce = this.#nonce();
    const script = buildWslProbeScript(nonce);
    const res = await this.#runWsl(['-d', name, '--exec', 'sh', '-lc', script], { timeoutMs: PROBE_TIMEOUT_MS });
    if (res.timedOut || (!res.ok && res.stdout.length === 0)) {
      return undefined;
    }
    const frame = parseWslBatchFrame(res.stdout, nonce);
    if (!frame.complete) {
      return undefined;
    }
    const probedAt = this.#now();
    this.#distroCache.set(key, { at: probedAt, probedAt, clis: frame.clis });
    return { probedAt, clis: frame.clis };
  }

  async scan({ enabled = true, refresh = false, fast = false } = {}) {
    if (this.#platform !== 'win32') {
      return { available: false, enabled: Boolean(enabled), distros: [] };
    }
    if (!refresh && !fast && this.#pending && this.#pending.enabled === Boolean(enabled)) {
      return this.#pending.promise;
    }
    const promise = this.#scanImpl({ enabled: Boolean(enabled), refresh, fast }).finally(() => {
      if (this.#pending?.promise === promise) this.#pending = undefined;
    });
    if (!fast) this.#pending = { enabled: Boolean(enabled), promise };
    return promise;
  }

  async #scanImpl({ enabled, refresh, fast }) {
    if (refresh && !fast) this.invalidate();

    // Layer 1: Registry hard gate — zero wsl.exe invocations when 0 distros or disabled.
    // Fast mode reuses cached registry/disk state to skip reg.exe, querying when cold,
    // after an empty cache exceeds LXSS_TTL_MS, or on rescan after an empty result so
    // Phase 2 WSL probing still triggers.
    const disk = await this.#readDiskCache();
    const emptyExpired = this.#lxssCache?.distros.length === 0
      && this.#now() - this.#lxssCache.at >= LXSS_TTL_MS;
    const cachedDistros = emptyExpired
      ? undefined
      : (this.#lxssCache?.distros ?? (Object.keys(disk.distros).length > 0 ? Object.keys(disk.distros) : undefined));
    const useFastCache = fast && cachedDistros !== undefined && !(refresh && cachedDistros.length === 0);
    const registered = useFastCache ? cachedDistros : await this.#listRegistered(refresh);
    if (registered.length === 0) {
      return { available: false, enabled, distros: [] };
    }
    if (!enabled) {
      return { available: true, enabled: false, distros: [] };
    }

    // Fast mode returns cached disk/memory snapshots immediately without spawning wsl.exe probes.
    if (fast) {
      const distros = registered.map(name => {
        const mem = this.#distroCache.get(name.toLowerCase());
        const saved = mem ?? disk.distros[name];
        const isRunning = this.#runningCache?.names.has(name.toLowerCase()) ?? false;
        return {
          name,
          state: isRunning ? 'running' : 'asleep',
          probedAt: saved?.probedAt ?? null,
          clis: Array.isArray(saved?.clis) ? saved.clis : [],
        };
      });
      return { available: true, enabled: true, distros };
    }

    // Layer 2: Running distros check (never wakes asleep distros).
    const runningSet = await this.#listRunning(refresh);
    let cacheDirty = false;
    const nextDiskDistros = { ...disk.distros };

    const distros = await mapLimit(registered, MAX_CONCURRENCY, async name => {
      const isRunning = runningSet.has(name.toLowerCase());
      if (!isRunning) {
        const saved = nextDiskDistros[name];
        return {
          name,
          state: 'asleep',
          probedAt: saved?.probedAt ?? null,
          clis: Array.isArray(saved?.clis) ? saved.clis : [],
        };
      }
      // Layer 3: Single batch probe per running distro.
      const probed = await this.#probeDistro(name, refresh);
      if (probed) {
        nextDiskDistros[name] = { probedAt: probed.probedAt, clis: probed.clis };
        cacheDirty = true;
        return { name, state: 'running', probedAt: probed.probedAt, clis: probed.clis };
      }
      const fallback = nextDiskDistros[name];
      return {
        name,
        state: 'running',
        probedAt: fallback?.probedAt ?? null,
        clis: Array.isArray(fallback?.clis) ? fallback.clis : [],
      };
    });

    if (cacheDirty) {
      await this.#writeDiskCache({ distros: nextDiskDistros });
    }
    return { available: true, enabled: true, distros };
  }
}
