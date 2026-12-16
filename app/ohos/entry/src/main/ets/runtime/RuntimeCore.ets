// Pure runtime-channel logic shared with Linux unit tests.
export class RuntimeChannelError extends Error {
  code: string;

  constructor(code: string, message: string) {
    super(message);
    this.code = code;
  }
}

export interface RuntimeFile {
  path: string;
  size: number;
  sha256: string;
}

export interface RuntimeManifest {
  schema: number;
  runtimeVersion: string;
  dshVersion: string;
  nodeVersion: string;
  files: RuntimeFile[];
}

export function validPayloadPath(path: string): boolean {
  return typeof path === 'string' && path.length > 0 && !path.includes('\\') && !path.includes('\0') &&
    !path.split('/').some((part: string) => part === '' || part === '.' || part === '..') && !/(?:\.node|\.so(?:\.\d+)*)$/i.test(path);
}

export function validateManifest(manifest: RuntimeManifest): RuntimeManifest {
  if (manifest.schema !== 1 || typeof manifest.runtimeVersion !== 'string' ||
      manifest.runtimeVersion.length === 0 || typeof manifest.dshVersion !== 'string' ||
      manifest.nodeVersion !== '24.22.1' || !Array.isArray(manifest.files) || manifest.files.length === 0) {
    throw new RuntimeChannelError('ohos_manifest_invalid', '运行时清单的版本或文件列表无效。');
  }
  const paths = new Set<string>();
  for (const file of manifest.files) {
    if (!validPayloadPath(file.path) || !Number.isSafeInteger(file.size) || file.size < 0 ||
        typeof file.sha256 !== 'string' || !/^[a-f0-9]{64}$/.test(file.sha256) || paths.has(file.path)) {
      throw new RuntimeChannelError('ohos_manifest_invalid', '运行时清单含无效路径、原生文件或校验字段。');
    }
    paths.add(file.path);
  }
  for (const path of paths) {
    let parent = path;
    while (parent.includes('/')) {
      parent = parent.substring(0, parent.lastIndexOf('/'));
      if (paths.has(parent)) throw new RuntimeChannelError('ohos_manifest_invalid', '运行时清单的文件与目录路径冲突。');
    }
  }
  for (const entry of ['node_modules/@deepseek-ai/dsh/lib/bin.js', 'runtime/ohos/preload.mjs',
    'runtime/ohos/process/index.mjs', 'runtime/ohos/process/sandbox.mjs',
    'runtime/ohos/lifecycle/index.mjs', 'runtime/ohos/phone/index.mjs',
    'runtime/ohos/capabilities/index.mjs',
    'runtime/bridge/dsh-go-bridge/lib/index.js', 'runtime/ohos/process/child-process.mjs']) {
    if (!paths.has(entry)) throw new RuntimeChannelError('ohos_manifest_invalid', '运行时缺少固定启动入口。');
  }
  return manifest;
}

export function validateEnvironment(env: Map<string, Object> | null): Record<string, string> {
  const result: Record<string, string> = {};
  if (env === null) return result;
  const reserved = ['NODE_OPTIONS', 'NODE_PATH', 'LD_PRELOAD', 'LD_LIBRARY_PATH', 'DSH_HOME', 'DSH_AGENTS_HOME',
    'NODE_COMPILE_CACHE', 'HOME', 'TMPDIR'];
  env.forEach((value: Object, key: string) => {
    if (!/^[A-Za-z_][A-Za-z0-9_]*$/.test(key) || typeof value !== 'string' || value.includes('\0') ||
        reserved.includes(key) || key.startsWith('DSH_GO_OHOS_')) {
      throw new RuntimeChannelError('ohos_invalid_env', '环境变量无效或试图覆盖鸿蒙宿主的固定配置。');
    }
    result[key] = value as string;
  });
  return result;
}

export function validateStartOptions(phoneStorage: boolean, mode: string | null): void {
  if (phoneStorage) throw new RuntimeChannelError('ohos_unsupported', '鸿蒙不提供 /sdcard 全盘挂载，请用系统文件选择器导入或导出。');
  if (mode !== null && mode !== 'normal' && mode !== 'safe') {
    throw new RuntimeChannelError('ohos_unsupported', '启动模式无效；仅支持正常模式或安全模式。');
  }
}

// Both values come from this application's public Context, never the channel env.
export function resolveNativeLibraryDir(bundleCodeDir: string, nativeLibraryPath: string): string {
  const root = bundleCodeDir.replace(/\/+$/, '');
  let relative = nativeLibraryPath.endsWith('/') ? nativeLibraryPath.slice(0, -1) : nativeLibraryPath;
  // HarmonyOS 7.0.0.111 reports the absolute sandbox path here, already under bundleCodeDir.
  if (root !== '' && relative.startsWith(root + '/')) relative = relative.substring(root.length + 1);
  if (!root.startsWith('/') || root === '' || root.includes('\0') || relative.includes('\0') ||
      relative.split('/').some((part: string) => part === '' || part === '.' || part === '..')) {
    throw new RuntimeChannelError('ohos_native_library_path', '系统原生库目录无效，请检查 HAP 的解压与库隔离配置。');
  }
  return root + '/' + relative;
}

export class RuntimeLogEntry {
  seq: number;
  line: string;
  stream: string;

  constructor(seq: number, line: string, stream: string) {
    this.seq = seq;
    this.line = line;
    this.stream = stream;
  }

  toMap(): Map<string, Object | null> {
    return new Map<string, Object | null>([['seq', this.seq], ['line', this.line], ['stream', this.stream]]);
  }
}

export class RuntimeLogSnapshot {
  entries: RuntimeLogEntry[];
  throughSeq: number;

  constructor(entries: RuntimeLogEntry[], throughSeq: number) {
    this.entries = entries;
    this.throughSeq = throughSeq;
  }

  toMap(): Map<string, Object | null> {
    return new Map<string, Object | null>([
      ['entries', this.entries.map((entry: RuntimeLogEntry) => entry.toMap())], ['throughSeq', this.throughSeq]
    ]);
  }
}

export class RuntimeLogs {
  private sequence: number = 0;
  private entries: RuntimeLogEntry[] = [];
  private secrets: string[] = [];

  rememberSecret(value: string): void {
    if (value.length > 0 && !this.secrets.includes(value)) this.secrets.push(value);
  }

  append(line: string, stream: string): RuntimeLogEntry {
    let safe = line.replace(/([?&](?:token|key|api_key)=)[^\s&#]+/gi, '$1[REDACTED]')
      .replace(/(authorization\s*[:=]\s*(?:bearer\s+)?)[^\s,;]+/gi, '$1[REDACTED]')
      .replace(/((?:api[_-]?key|access[_-]?token|refresh[_-]?token)\s*[:=]\s*)[^\s,;]+/gi, '$1[REDACTED]');
    for (const secret of this.secrets) safe = safe.split(secret).join('[REDACTED]');
    if (safe.length > 8192) safe = safe.substring(0, 8192) + ' [日志行已截断]';
    const entry = new RuntimeLogEntry(++this.sequence, safe, stream);
    this.entries.push(entry);
    if (this.entries.length > 2000) this.entries.shift();
    return entry;
  }

  snapshot(lines: number): RuntimeLogSnapshot {
    const count = Number.isFinite(lines) ? Math.max(0, Math.min(2000, Math.trunc(lines))) : 0;
    return new RuntimeLogSnapshot(count === 0 ? [] : this.entries.slice(-count), this.sequence);
  }
}

export interface RuntimeStorage {
  withInstallFiles(base: string, ownedPaths: string[], work: () => Promise<void>): Promise<void>;
  exists(path: string): Promise<boolean>;
  readText(path: string): Promise<string>;
  writeTextAtomic(path: string, content: string): Promise<void>;
  ensureDirectory(path: string): Promise<void>;
  matches(path: string, file: RuntimeFile): Promise<boolean>;
  copyRawFile(asset: string, target: string, file: RuntimeFile): Promise<void>;
  rename(from: string, to: string): Promise<void>;
  removeFile(path: string, keepDirectory?: boolean): Promise<void>;
  removeEmptyParents(path: string, boundary: string): Promise<void>;
}

export interface InstallProgress {
  step: string;
  done: number;
  total: number;
}

interface InstallJournal {
  schema: number;
  runtimeVersion: string;
  ownedPaths: string[];
  stagingHashes: string[];
}

const EXTRACT_LANES = 8;

export class RuntimeInstaller {
  private storage: RuntimeStorage;
  readonly base: string;
  readonly root: string;
  private installing: boolean = false;

  constructor(storage: RuntimeStorage, base: string) {
    this.storage = storage;
    this.base = base;
    this.root = base + '/tree';
  }

  async installed(): Promise<RuntimeManifest | null> {
    if (await this.storage.exists(this.base + '/installing.json')) return null;
    if (!await this.storage.exists(this.base + '/installed.json')) return null;
    return this.readInstalled();
  }

  private async readInstalled(): Promise<RuntimeManifest> {
    const text = await this.storage.readText(this.base + '/installed.json');
    try {
      return validateManifest(JSON.parse(text) as RuntimeManifest);
    } catch (_) {
      throw new RuntimeChannelError('ohos_install_record_invalid',
        '运行时安装记录已损坏，无法安全重试安装。请先备份需要保留的数据，再选择“重置运行环境”并重新打开应用。');
    }
  }

  async install(manifest: RuntimeManifest, progress: (event: InstallProgress) => void): Promise<void> {
    if (this.installing) throw new RuntimeChannelError('install_busy', '运行时正在安装。');
    validateManifest(manifest);
    this.installing = true;
    try {
      await this.storage.ensureDirectory(this.base);
      await this.storage.ensureDirectory(this.root);
      await this.storage.ensureDirectory(this.base + '/staging');
      let previous: RuntimeManifest | null = null;
      if (await this.storage.exists(this.base + '/installed.json')) {
        previous = await this.readInstalled();
      }
      const owned = new Set<string>(previous === null ? [] : previous.files.map((file: RuntimeFile) => file.path));
      const staged = new Set<string>();
      const resumed = await this.storage.exists(this.base + '/installing.json');
      if (resumed) {
        const journal = JSON.parse(await this.storage.readText(this.base + '/installing.json')) as InstallJournal;
        if (journal.schema !== 1 || !Array.isArray(journal.ownedPaths) || !Array.isArray(journal.stagingHashes) ||
            !journal.ownedPaths.every((path: string) => validPayloadPath(path)) ||
            !journal.stagingHashes.every((hash: string) => typeof hash === 'string' && /^[a-f0-9]{64}$/.test(hash))) {
          throw new RuntimeChannelError('ohos_install_journal_invalid', '安装归属记录损坏，未按猜测的路径删除文件。');
        }
        journal.ownedPaths.forEach((path: string) => owned.add(path));
        journal.stagingHashes.forEach((hash: string) => staged.add(hash));
      }
      manifest.files.forEach((file: RuntimeFile) => { owned.add(file.path); staged.add(file.sha256); });
      const journal: InstallJournal = {
        schema: 1, runtimeVersion: manifest.runtimeVersion,
        ownedPaths: Array.from(owned), stagingHashes: Array.from(staged)
      };
      await this.storage.writeTextAtomic(this.base + '/installing.json', JSON.stringify(journal));
      await this.storage.withInstallFiles(this.base, Array.from(owned), async (): Promise<void> => {
        const current = new Set<string>(manifest.files.map((file: RuntimeFile) => file.path));
        const directories = new Set<string>();
        for (const file of manifest.files) {
          let parent = file.path;
          while (parent.includes('/')) {
            parent = parent.substring(0, parent.lastIndexOf('/'));
            directories.add(parent);
          }
        }
        for (const path of Array.from(owned).sort((a: string, b: string) => b.length - a.length)) {
          if (!current.has(path)) {
            await this.storage.removeFile(this.root + '/' + path, directories.has(path));
            await this.storage.removeEmptyParents(this.root + '/' + path, this.root);
          }
        }
        let changed: RuntimeFile[] = [];
        if (previous === null && !resumed) {
          // Nothing installed and nothing half-installed: there is nothing to reuse,
          // and checking each of ~12k missing files took the phone minutes.
          changed = manifest.files;
        } else {
          let checked = 0;
          for (const file of manifest.files) {
            if (!await this.storage.matches(this.root + '/' + file.path, file)) changed.push(file);
            progress({step: 'verify', done: ++checked, total: manifest.files.length});
          }
        }
        let total = 0;
        for (const file of changed) total += file.size;
        const renamed = new Set<string>();
        let done = 0;
        progress({step: 'extract', done: done, total: total});
        // Each file waits on flash for its fsync, so several are written at once. Files
        // with the same content share a staging name and stay in one lane.
        const lanes = new Map<string, RuntimeFile[]>();
        for (const file of changed) {
          const lane = lanes.get(file.sha256);
          if (lane === undefined) lanes.set(file.sha256, [file]);
          else lane.push(file);
        }
        const queue: RuntimeFile[][] = Array.from(lanes.values());
        let failure: Error | null = null;
        const work = async (): Promise<void> => {
          while (failure === null && queue.length > 0) {
            for (const file of queue.shift() as RuntimeFile[]) {
              if (failure !== null) return;
              const target = this.root + '/' + file.path;
              const staging = this.base + '/staging/' + file.sha256 + '.tmp';
              await this.storage.ensureDirectory(target.substring(0, target.lastIndexOf('/')));
              await this.storage.copyRawFile('dsh-runtime/files/' + file.path, staging, file);
              if (!await this.storage.matches(staging, file)) {
                throw new RuntimeChannelError('ohos_checksum_failed', '随包运行时文件校验失败，安装未提交。');
              }
              await this.storage.rename(staging, target);
              renamed.add(file.sha256);
              done += file.size;
              progress({step: 'extract', done: done, total: total});
            }
          }
        };
        const workers: Promise<void>[] = [];
        for (let i = 0; i < EXTRACT_LANES; i++) {
          workers.push(work().catch((error: Error): void => { if (failure === null) failure = error; }));
        }
        await Promise.all(workers);
        if (failure !== null) throw failure as Error;
        progress({step: 'configure', done: 0, total: 1});
        // A staging file renamed into place above is already gone; only leftovers of an
        // interrupted run can remain.
        const leftovers = Array.from(staged).filter((hash: string) => !renamed.has(hash));
        for (let i = 0; i < leftovers.length; i += EXTRACT_LANES) {
          await Promise.all(leftovers.slice(i, i + EXTRACT_LANES).map((hash: string): Promise<void> =>
            this.storage.removeFile(this.base + '/staging/' + hash + '.tmp')));
        }
      });
      await this.storage.writeTextAtomic(this.base + '/installed.json', JSON.stringify(manifest));
      await this.storage.removeFile(this.base + '/installing.json');
      progress({step: 'configure', done: 1, total: 1});
    } finally {
      this.installing = false;
    }
  }
}

export class ProfilePatchMigrationResult {
  readonly text: string;
  readonly removed: string[];

  constructor(text: string, removed: string[]) {
    this.text = text;
    this.removed = removed;
  }

  get changed(): boolean {
    return this.removed.length > 0;
  }
}

class LineRange {
  readonly start: number;
  readonly end: number;

  constructor(start: number, end: number) {
    this.start = start;
    this.end = end;
  }
}

class KeyValuePair {
  readonly key: string;
  readonly rest: string;

  constructor(key: string, rest: string) {
    this.key = key;
    this.rest = rest;
  }
}

class ChildKeyStart {
  readonly line: number;
  readonly key: string;

  constructor(line: number, key: string) {
    this.line = line;
    this.key = key;
  }
}

// Keys removed (`z.never()`) or deprecated (`agent-loop.agents`) in DSH 0.3.0-rc.2 across dsh-base / dsh-web-app rows.
const REMOVED_PATCH_KEYS: Map<string, Set<string>> = new Map<string, Set<string>>([
  ['agent-loop', new Set<string>(['agents'])],
  ['tools', new Set<string>(['mode', 'maxParallelSubCalls'])],
  ['api-session-controller', new Set<string>(['nativeOpen'])]
]);

const BLOCK_SCALAR_HEADER: RegExp = /^[|>](?:[+-]?[1-9]?|[1-9][+-]?)(?:\s+#.*)?$/;

function indentOfLine(line: string): number {
  let n = 0;
  while (n < line.length && line.charAt(n) === ' ') n++;
  return n;
}

function isBlankOrCommentLine(line: string): boolean {
  const trimmed = line.trim();
  return trimmed.length === 0 || trimmed.startsWith('#');
}

function unquoteYamlScalar(value: string): string {
  const t = value.trim();
  if (t.length >= 2 && ((t.startsWith('"') && t.endsWith('"')) || (t.startsWith("'") && t.endsWith("'")))) {
    return t.substring(1, t.length - 1);
  }
  return t;
}

function stripYamlComment(value: string): string {
  let quote = '';
  let i = 0;
  while (i < value.length) {
    const c = value.charAt(i);
    if (quote.length > 0) {
      if (c === '\\' && quote === '"' && i + 1 < value.length) { i += 2; continue; }
      if (c === quote) quote = '';
    } else if (c === "'" || c === '"') {
      quote = c;
    } else if (c === '#' && (i === 0 || value.charAt(i - 1) === ' ' || value.charAt(i - 1) === '\t')) {
      return value.substring(0, i);
    }
    i++;
  }
  return value;
}

function parseYamlMappingLine(content: string): KeyValuePair | null {
  if (content.length === 0 || content.startsWith('#')) return null;
  let quote = '';
  let i = 0;
  while (i < content.length) {
    const c = content.charAt(i);
    if (quote.length > 0) {
      if (c === '\\' && quote === '"' && i + 1 < content.length) { i += 2; continue; }
      if (c === quote) quote = '';
    } else if (c === "'" || c === '"') {
      quote = c;
    } else if (c === '#' && (i === 0 || content.charAt(i - 1) === ' ')) {
      return null;
    } else if (c === ':' && (i + 1 === content.length || content.charAt(i + 1) === ' ' || content.charAt(i + 1) === '\t')) {
      if (i <= 0) return null;
      return new KeyValuePair(content.substring(0, i).trim(), content.substring(i + 1));
    }
    i++;
  }
  return null;
}

function blockScalarAnchorOf(line: string, ind: number): number | null {
  const trimmed = line.substring(ind);
  if (trimmed.startsWith('#')) return null;
  let content = trimmed;
  let anchor = ind;
  if (trimmed.startsWith('- ')) {
    let offset = 1;
    while (offset < trimmed.length && trimmed.charAt(offset) === ' ') offset++;
    if (offset >= trimmed.length) return null;
    content = trimmed.substring(offset);
    anchor = ind + offset;
  }
  const parsed = parseYamlMappingLine(content);
  if (parsed === null) return null;
  return BLOCK_SCALAR_HEADER.test(parsed.rest.trim()) ? anchor : null;
}

function findMatchingBraceIndex(line: string, open: number): number {
  if (open < 0) return -1;
  let depth = 0;
  let quote = '';
  let i = open;
  while (i < line.length) {
    const c = line.charAt(i);
    if (quote.length > 0) {
      if (c === '\\' && quote === '"' && i + 1 < line.length) { i += 2; continue; }
      if (c === quote) quote = '';
    } else if (c === "'" || c === '"') {
      quote = c;
    } else if (c === '{') {
      depth++;
    } else if (c === '}') {
      depth--;
      if (depth === 0) return i;
    }
    i++;
  }
  return -1;
}

function splitYamlFlowEntries(inner: string): string[] | null {
  const out: string[] = [];
  let brace = 0;
  let bracket = 0;
  let quote = '';
  let start = 0;
  let i = 0;
  while (i < inner.length) {
    const c = inner.charAt(i);
    if (quote.length > 0) {
      if (c === '\\' && quote === '"' && i + 1 < inner.length) { i += 2; continue; }
      if (c === quote) quote = '';
    } else if (c === "'" || c === '"') {
      quote = c;
    } else if (c === '{') {
      brace++;
    } else if (c === '}') {
      brace--;
      if (brace < 0) return null;
    } else if (c === '[') {
      bracket++;
    } else if (c === ']') {
      bracket--;
      if (bracket < 0) return null;
    } else if (c === ',' && brace === 0 && bracket === 0) {
      const part = inner.substring(start, i).trim();
      if (part.length > 0) out.push(part);
      start = i + 1;
    }
    i++;
  }
  if (quote.length > 0 || brace !== 0 || bracket !== 0) return null;
  const tail = inner.substring(start).trim();
  if (tail.length > 0) out.push(tail);
  return out;
}

function findTopLevelColonIndex(entry: string): number {
  let brace = 0;
  let bracket = 0;
  let quote = '';
  let i = 0;
  while (i < entry.length) {
    const c = entry.charAt(i);
    if (quote.length > 0) {
      if (c === '\\' && quote === '"' && i + 1 < entry.length) { i += 2; continue; }
      if (c === quote) quote = '';
    } else if (c === "'" || c === '"') {
      quote = c;
    } else if (c === '{') {
      brace++;
    } else if (c === '}') {
      brace--;
    } else if (c === '[') {
      bracket++;
    } else if (c === ']') {
      bracket--;
    } else if (c === ':' && brace === 0 && bracket === 0) {
      return i;
    }
    i++;
  }
  return -1;
}

function migrateJsonProfilePatch(text: string): ProfilePatchMigrationResult | null {
  let parsed: Object;
  try {
    parsed = JSON.parse(text) as Object;
  } catch (_) {
    return null;
  }
  if (!Array.isArray(parsed)) return null;
  const rows = parsed as Object[];
  const removed: string[] = [];
  const nextRows: Object[] = [];
  for (let i = 0; i < rows.length; i++) {
    const raw = rows[i];
    if (raw === null || typeof raw !== 'object' || Array.isArray(raw)) {
      nextRows.push(raw);
      continue;
    }
    const item = raw as Record<string, Object>;
    const idValue = item['id'];
    const configValue = item['config'];
    if (item['insert'] !== undefined || typeof idValue !== 'string' ||
        configValue === undefined || configValue === null || typeof configValue !== 'object' || Array.isArray(configValue)) {
      nextRows.push(raw);
      continue;
    }
    const id = idValue as string;
    const drop = REMOVED_PATCH_KEYS.get(id);
    if (drop === undefined) {
      nextRows.push(raw);
      continue;
    }
    const config = configValue as Record<string, Object>;
    const configKeys = Object.keys(config);
    const nextConfig: Record<string, Object> = {};
    let rowChanged = false;
    for (let k = 0; k < configKeys.length; k++) {
      const key = configKeys[k];
      if (drop.has(key)) {
        removed.push(id + '.' + key);
        rowChanged = true;
      } else {
        nextConfig[key] = config[key];
      }
    }
    if (!rowChanged) {
      nextRows.push(raw);
      continue;
    }
    const nextItem: Record<string, Object> = {};
    const itemKeys = Object.keys(item);
    const keepConfig = Object.keys(nextConfig).length > 0;
    for (let k = 0; k < itemKeys.length; k++) {
      const key = itemKeys[k];
      if (key === 'config') {
        if (keepConfig) nextItem['config'] = nextConfig;
      } else {
        nextItem[key] = item[key];
      }
    }
    nextRows.push(nextItem);
  }
  if (removed.length === 0) return new ProfilePatchMigrationResult(text, []);
  const eol = text.includes('\r\n') ? '\r\n' : '\n';
  const serialized = JSON.stringify(nextRows, null, 2).split('\n').join(eol) + (text.endsWith('\n') ? eol : '');
  return new ProfilePatchMigrationResult(serialized, removed);
}

/** Strips legacy DSH 0.2.x config keys removed (`z.never()`) or deprecated (`agent-loop.agents`) in DSH 0.3.0-rc.2 while keeping comments and `!!js`. */
export function migrateLegacyProfilePatch(text: string): ProfilePatchMigrationResult {
  let mentionsTarget = false;
  REMOVED_PATCH_KEYS.forEach((_keys: Set<string>, id: string): void => {
    if (text.includes(id)) mentionsTarget = true;
  });
  if (!mentionsTarget) return new ProfilePatchMigrationResult(text, []);
  if (text.trim().startsWith('[')) {
    const jsonResult = migrateJsonProfilePatch(text);
    if (jsonResult !== null) return jsonResult;
  }

  const eol = text.includes('\r\n') ? '\r\n' : '\n';
  const trailingNewline = text.endsWith('\n');
  const rawLines = text.split('\n');
  const lines: string[] = [];
  const rawCount = trailingNewline && rawLines.length > 0 && rawLines[rawLines.length - 1] === ''
    ? rawLines.length - 1 : rawLines.length;
  for (let i = 0; i < rawCount; i++) {
    const line = rawLines[i];
    lines.push(line.endsWith('\r') ? line.substring(0, line.length - 1) : line);
  }

  let firstItem = -1;
  for (let i = 0; i < lines.length; i++) {
    const t = lines[i].trim();
    if (t.length > 0 && !t.startsWith('#') && t !== '---') {
      firstItem = i;
      break;
    }
  }
  if (firstItem < 0) return new ProfilePatchMigrationResult(text, []);
  const firstTrimmed = lines[firstItem].trimStart();
  if (firstTrimmed !== '-' && !firstTrimmed.startsWith('- ')) return new ProfilePatchMigrationResult(text, []);
  const seqIndent = indentOfLine(lines[firstItem]);

  const items: LineRange[] = [];
  let itemStart = firstItem;
  let blockScalarIndent: number | null = null;
  for (let i = firstItem; i < lines.length; i++) {
    const line = lines[i];
    if (line.trim().length === 0) continue;
    const ind = indentOfLine(line);
    const trimmed = line.substring(ind);
    if (blockScalarIndent !== null) {
      if (ind > blockScalarIndent) continue;
      blockScalarIndent = null;
    }
    if (i > firstItem && ind === seqIndent && (trimmed === '-' || trimmed.startsWith('- '))) {
      items.push(new LineRange(itemStart, i));
      itemStart = i;
    } else if (i > firstItem && ind < seqIndent && !trimmed.startsWith('#')) {
      items.push(new LineRange(itemStart, i));
      itemStart = -1;
      break;
    }
    const anchor = blockScalarAnchorOf(line, ind);
    if (anchor !== null) blockScalarIndent = anchor;
  }
  if (itemStart >= 0) items.push(new LineRange(itemStart, lines.length));

  const deleteLines: boolean[] = [];
  for (let i = 0; i < lines.length; i++) deleteLines.push(false);
  const replacements: Map<number, string> = new Map<number, string>();
  const removed: string[] = [];

  for (let r = 0; r < items.length; r++) {
    const range = items[r];
    const start = range.start;
    const end = range.end;
    const afterDash = lines[start].substring(seqIndent + 1);
    let inlineSpaces = 0;
    while (inlineSpaces < afterDash.length && afterDash.charAt(inlineSpaces) === ' ') inlineSpaces++;
    const hasInline = inlineSpaces < afterDash.length && !afterDash.substring(inlineSpaces).startsWith('#');
    let keyIndent = -1;
    if (hasInline) {
      keyIndent = seqIndent + 1 + inlineSpaces;
    } else {
      for (let i = start + 1; i < end; i++) {
        if (!isBlankOrCommentLine(lines[i])) {
          const ind = indentOfLine(lines[i]);
          if (ind > seqIndent) keyIndent = ind;
          break;
        }
      }
    }
    if (keyIndent < 0) continue;

    let rowId: string | null = null;
    let hasInsert = false;
    let configLine = -1;
    let configRest = '';
    let configOnDash = false;
    let itemBlockScalar: number | null = null;

    for (let i = start; i < end; i++) {
      const line = lines[i];
      if (line.trim().length === 0) continue;
      const isDash = i === start && hasInline;
      const ind = isDash ? keyIndent : indentOfLine(line);
      if (itemBlockScalar !== null) {
        if (ind > itemBlockScalar) continue;
        itemBlockScalar = null;
      }
      if (i === start && !hasInline) continue;
      const content = line.substring(ind);
      if (ind === keyIndent && !content.startsWith('#')) {
        const parsed = parseYamlMappingLine(content);
        if (parsed !== null) {
          const key = unquoteYamlScalar(parsed.key);
          if (key === 'insert') hasInsert = true;
          else if (key === 'id') rowId = unquoteYamlScalar(stripYamlComment(parsed.rest));
          else if (key === 'config') {
            configLine = i;
            configRest = parsed.rest;
            configOnDash = isDash;
          }
          if (BLOCK_SCALAR_HEADER.test(parsed.rest.trim())) itemBlockScalar = ind;
        }
      } else {
        const anchor = blockScalarAnchorOf(line, ind);
        if (anchor !== null) itemBlockScalar = anchor;
      }
    }

    if (hasInsert || rowId === null || configLine < 0) continue;
    const drop = REMOVED_PATCH_KEYS.get(rowId);
    if (drop === undefined) continue;

    const restValue = stripYamlComment(configRest).trim();
    if (restValue.length === 0) {
      let configEnd = end;
      let cfgScalar: number | null = null;
      for (let i = configLine + 1; i < end; i++) {
        const line = lines[i];
        if (line.trim().length === 0) continue;
        const ind = indentOfLine(line);
        if (cfgScalar !== null) {
          if (ind > cfgScalar) continue;
          cfgScalar = null;
        }
        if (ind <= keyIndent && !line.substring(ind).startsWith('#')) {
          configEnd = i;
          break;
        }
        const anchor = blockScalarAnchorOf(line, ind);
        if (anchor !== null) cfgScalar = anchor;
      }

      let childIndent = -1;
      for (let i = configLine + 1; i < configEnd; i++) {
        if (!isBlankOrCommentLine(lines[i])) {
          const ind = indentOfLine(lines[i]);
          if (ind > keyIndent) childIndent = ind;
          break;
        }
      }
      if (childIndent < 0) continue;

      const childStarts: ChildKeyStart[] = [];
      let childScalar: number | null = null;
      for (let i = configLine + 1; i < configEnd; i++) {
        const line = lines[i];
        if (line.trim().length === 0) continue;
        const ind = indentOfLine(line);
        if (childScalar !== null) {
          if (ind > childScalar) continue;
          childScalar = null;
        }
        const content = line.substring(ind);
        if (ind === childIndent && !content.startsWith('#') && content !== '-' && !content.startsWith('- ')) {
          const parsed = parseYamlMappingLine(content);
          if (parsed !== null) {
            childStarts.push(new ChildKeyStart(i, unquoteYamlScalar(parsed.key)));
            if (BLOCK_SCALAR_HEADER.test(parsed.rest.trim())) childScalar = ind;
          }
        }
      }

      let configModified = false;
      for (let idx = 0; idx < childStarts.length; idx++) {
        const entry = childStarts[idx];
        if (!drop.has(entry.key)) continue;
        const limit = idx + 1 < childStarts.length ? childStarts[idx + 1].line : configEnd;
        let removeEnd = entry.line + 1;
        const parsed = parseYamlMappingLine(lines[entry.line].substring(childIndent));
        const inlineValue = parsed !== null ? stripYamlComment(parsed.rest).trim() : '';
        if (inlineValue.startsWith('&')) continue;
        const isScalar = parsed !== null && BLOCK_SCALAR_HEADER.test(parsed.rest.trim());
        for (let j = entry.line + 1; j < limit; j++) {
          const line = lines[j];
          if (line.trim().length === 0) continue;
          const ind = indentOfLine(line);
          const content = line.substring(ind);
          if (isScalar) {
            if (ind > childIndent) removeEnd = j + 1;
            else break;
          } else if (ind > childIndent) {
            removeEnd = j + 1;
          } else if (inlineValue.length === 0 && ind === childIndent && (content === '-' || content.startsWith('- '))) {
            removeEnd = j + 1;
          } else if (!content.startsWith('#')) {
            break;
          }
        }
        for (let j = entry.line; j < removeEnd; j++) deleteLines[j] = true;
        removed.push(rowId + '.' + entry.key);
        configModified = true;
      }

      if (configModified) {
        let anyRemaining = false;
        for (let i = configLine + 1; i < configEnd; i++) {
          if (!deleteLines[i] && !isBlankOrCommentLine(lines[i])) {
            anyRemaining = true;
            break;
          }
        }
        if (!anyRemaining) {
          if (!configOnDash) deleteLines[configLine] = true;
          else replacements.set(configLine, ' '.repeat(seqIndent) + '-');
        }
      }
    } else if (restValue.startsWith('{') && restValue.endsWith('}')) {
      const line = lines[configLine];
      const open = line.indexOf('{');
      const close = findMatchingBraceIndex(line, open);
      if (open < 0 || close < 0) continue;
      const inner = line.substring(open + 1, close);
      if (inner.includes('!!js') || inner.includes('&') || inner.includes('*')) continue;
      const entries = splitYamlFlowEntries(inner);
      if (entries === null) continue;
      const keptEntries: string[] = [];
      let modified = false;
      let valid = true;
      for (let e = 0; e < entries.length; e++) {
        const entry = entries[e];
        const colon = findTopLevelColonIndex(entry);
        if (colon < 0) { valid = false; break; }
        const key = unquoteYamlScalar(entry.substring(0, colon));
        if (drop.has(key)) {
          removed.push(rowId + '.' + key);
          modified = true;
        } else {
          keptEntries.push(entry.trim());
        }
      }
      if (!valid || !modified) continue;
      if (keptEntries.length === 0) {
        if (!configOnDash) deleteLines[configLine] = true;
        else replacements.set(configLine, ' '.repeat(seqIndent) + '-');
      } else {
        replacements.set(configLine, line.substring(0, open + 1) + ' ' + keptEntries.join(', ') + ' ' + line.substring(close));
      }
    }
  }

  if (removed.length === 0) return new ProfilePatchMigrationResult(text, []);
  const keptLines: string[] = [];
  for (let i = 0; i < lines.length; i++) {
    if (deleteLines[i]) continue;
    const replacement = replacements.get(i);
    keptLines.push(replacement !== undefined ? replacement : lines[i]);
  }
  const out = keptLines.join(eol) + (trailingNewline && keptLines.length > 0 ? eol : '');
  return new ProfilePatchMigrationResult(out, removed);
}

export class ThirdPartyDisableResult {
  readonly text: string;
  readonly disabled: string[];

  constructor(text: string, disabled: string[]) {
    this.text = text;
    this.disabled = disabled;
  }

  get changed(): boolean {
    return this.disabled.length > 0;
  }
}

const CORE_BUNDLES: Set<string> = new Set<string>([
  '@deepseek-ai/dsh-base',
  '@deepseek-ai/dsh-web-app',
  '@deepseek-ai/dsh-client-ui-exec-host',
]);

function isThirdPartyBundle(name: string, deps: Set<string>): boolean {
  if (CORE_BUNDLES.has(name)) return false;
  return deps.has(name) || !name.startsWith('@deepseek-ai/');
}

/** Enabled third-party bundle names in `profiles/web/package.json`. */
export function findThirdPartyBundles(packageText: string): string[] {
  let raw: Object;
  try { raw = JSON.parse(packageText) as Object; } catch (_) { return []; }
  if (raw === null || typeof raw !== 'object' || Array.isArray(raw)) return [];
  const pkg = raw as Record<string, Object>;
  const dsh = pkg['dsh'] as Record<string, Object> | undefined;
  if (dsh === undefined || dsh === null || typeof dsh !== 'object' || Array.isArray(dsh)) return [];
  const profile = dsh['profile'] as Record<string, Object> | undefined;
  if (profile === undefined || profile === null || typeof profile !== 'object' || Array.isArray(profile)) return [];
  const bundlesRaw = profile['bundles'];
  if (!Array.isArray(bundlesRaw)) return [];
  const deps = new Set<string>();
  const depsRaw = pkg['dependencies'];
  if (depsRaw !== undefined && depsRaw !== null && typeof depsRaw === 'object' && !Array.isArray(depsRaw)) {
    const depKeys = Object.keys(depsRaw as Record<string, Object>);
    for (let i = 0; i < depKeys.length; i++) deps.add(depKeys[i]);
  }
  const seen = new Set<string>();
  const out: string[] = [];
  const bundles = bundlesRaw as Object[];
  for (let i = 0; i < bundles.length; i++) {
    const item = bundles[i];
    if (typeof item !== 'string' || item.length === 0) continue;
    if (isThirdPartyBundle(item, deps) && !seen.has(item)) {
      seen.add(item);
      out.push(item);
    }
  }
  return out;
}

/** Removes enabled third-party bundles from `dsh.profile.bundles` without touching `dependencies`. */
export function disableThirdPartyBundlesInManifest(packageText: string): ThirdPartyDisableResult {
  const disabled = findThirdPartyBundles(packageText);
  if (disabled.length === 0) return new ThirdPartyDisableResult(packageText, []);
  const pkg = JSON.parse(packageText) as Record<string, Object>;
  const dsh = pkg['dsh'] as Record<string, Object>;
  const profile = dsh['profile'] as Record<string, Object>;
  const bundles = profile['bundles'] as Object[];
  const disabledSet = new Set<string>(disabled);
  const kept: Object[] = [];
  for (let i = 0; i < bundles.length; i++) {
    const item = bundles[i];
    if (typeof item === 'string' && disabledSet.has(item)) continue;
    kept.push(item);
  }
  profile['bundles'] = kept;
  return new ThirdPartyDisableResult(JSON.stringify(pkg, null, 2) + '\n', disabled);
}
