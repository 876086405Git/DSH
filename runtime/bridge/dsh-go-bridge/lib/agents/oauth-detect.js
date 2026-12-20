// Read-only local official OAuth probe per external agent backend.
// Inspects only each CLI's own local credential store without spawning
// processes or letting an active third-party channel mask sign-in state.
import { createHash } from 'node:crypto';
import { readFileSync } from 'node:fs';
import { homedir } from 'node:os';
import { dirname, join, resolve } from 'node:path';

const NATIVE_PROTOCOL = {
  claude: 'anthropic',
  codex: 'responses',
  'acp:agy': 'gemini',
  'acp:gemini': 'gemini',
  'acp:qwen': 'openai',
};

/** The native wire protocol a backend speaks before any gateway translation. */
export function nativeProtocolOf(backendId) {
  return NATIVE_PROTOCOL[backendId] ?? 'multi';
}

const isRecord = value => typeof value === 'object' && value !== null && !Array.isArray(value);

function resolveHome(env, home) {
  if (home) return home;
  if (env === process.env) return homedir();
  return env.HOME || env.USERPROFILE || homedir();
}

function expandTilde(path, home) {
  if (path === '~') return home;
  if (path?.startsWith('~/')) return join(home, path.slice(2));
  return path;
}

function readJsonQuiet(file, { jsonc = false } = {}) {
  let source;
  try {
    source = readFileSync(file, 'utf8');
  } catch {
    return undefined;
  }
  const text = jsonc
    ? source.replace(/^\uFEFF/, '')
      .replace(/"(?:\\.|[^"\\])*"|\/\/[^\n]*/g, match => (match[0] === '"' ? match : ''))
      .replace(/"(?:\\.|[^"\\])*"|,(\s*[}\]])/g, (match, tail) => tail ?? match)
    : source.replace(/^\uFEFF/, '');
  try {
    const parsed = JSON.parse(text);
    return isRecord(parsed) ? parsed : undefined;
  } catch {
    return undefined;
  }
}

function readTextQuiet(file) {
  try { return readFileSync(file, 'utf8'); } catch { return undefined; }
}

function detectClaude(env, home, platform) {
  if (env.CLAUDE_CODE_OAUTH_TOKEN?.trim()) return { status: 'ok', detail: 'oauth-env' };
  const configDir = expandTilde(env.CLAUDE_CONFIG_DIR?.trim(), home) || join(home, '.claude');
  const creds = readJsonQuiet(join(configDir, '.credentials.json'));
  if (creds && Object.keys(creds).length > 0) return { status: 'ok', detail: 'credentials-file' };
  if (platform === 'darwin') return { status: 'unknown', detail: 'keychain' };
  return { status: 'missing' };
}

function detectCodex(env, home) {
  const codexHome = expandTilde(env.CODEX_HOME?.trim(), home) || join(home, '.codex');
  const auth = readJsonQuiet(join(codexHome, 'auth.json'));
  if (auth && Object.keys(auth).length > 0) {
    return { status: 'ok', detail: isRecord(auth.tokens) ? 'oauth-file' : 'auth-file' };
  }
  const config = readTextQuiet(join(codexHome, 'config.toml'));
  if (config && /^\s*cli_auth_credentials_store\s*=\s*["'](?:keyring|auto)["']/mu.test(config)) {
    return { status: 'unknown', detail: 'keyring' };
  }
  return { status: 'missing' };
}

function detectPiBackedUpProviders(env, home, dataDir) {
  if (!dataDir) return [];
  const dshHome = expandTilde(env.DSH_HOME?.trim(), home) || join(home, '.dsh');
  const credsText = readTextQuiet(join(dshHome, '.credentials.yaml'));
  if (!credsText) return [];
  const scope = createHash('sha256').update(resolve(dirname(dirname(dataDir)))).digest('hex').slice(0, 8).toUpperCase();
  const re = new RegExp(`^[ \\t]+["']?CHANNEL_DSH_GO_${scope}_PI_OAUTH_BACKUP_([A-Z0-9_]+)_TOKEN["']?[ \\t]*:[ \\t]*\\S`, 'gm');
  const providers = [];
  for (const match of credsText.matchAll(re)) providers.push(match[1].toLowerCase());
  return providers;
}

function detectPi(env, home, dataDir) {
  const configured = expandTilde(env.PI_CODING_AGENT_DIR?.trim(), home);
  const agentDir = configured || join(home, '.pi', 'agent');
  const auth = readJsonQuiet(join(agentDir, 'auth.json'), { jsonc: true }) ?? {};
  const legacyBackup = dataDir ? (readJsonQuiet(join(dataDir, 'oauth-backup.json')) ?? {}) : {};
  const providers = new Set(detectPiBackedUpProviders(env, home, dataDir));
  for (const source of [auth, legacyBackup]) {
    for (const [provider, entry] of Object.entries(source)) {
      if (entry === 'oauth' || (isRecord(entry) && entry.type === 'oauth')) providers.add(provider);
    }
  }
  if (providers.size > 0) return { status: 'ok', detail: [...providers].sort().join(',') };
  return { status: 'missing' };
}

function detectGemini(home) {
  const creds = readJsonQuiet(join(home, '.gemini', 'oauth_creds.json'));
  if (creds && Object.keys(creds).length > 0) return { status: 'ok', detail: 'oauth-file' };
  return { status: 'missing' };
}

function detectQwen(home) {
  const creds = readJsonQuiet(join(home, '.qwen', 'oauth_creds.json'));
  if (creds && Object.keys(creds).length > 0) return { status: 'ok', detail: 'oauth-file' };
  return { status: 'missing' };
}

function detectOpenCode(env, home, platform) {
  const candidates = [
    join(expandTilde(env.XDG_DATA_HOME?.trim(), home) || join(home, '.local', 'share'), 'opencode', 'auth.json'),
  ];
  if (platform === 'win32' && env.LOCALAPPDATA?.trim()) {
    candidates.push(join(env.LOCALAPPDATA.trim(), 'opencode', 'auth.json'));
  }
  for (const file of candidates) {
    const auth = readJsonQuiet(file);
    if (!auth) continue;
    const providers = Object.entries(auth)
      .filter(([, entry]) => isRecord(entry) && (entry.type === 'oauth' || Boolean(entry.refresh || entry.access)))
      .map(([provider]) => provider);
    if (providers.length > 0) return { status: 'ok', detail: providers.sort().join(',') };
  }
  return { status: 'missing' };
}

/**
 * Independent local OAuth status for a backend.
 * Returns `{ status: 'ok'|'missing'|'unknown', detail?: string }`.
 */
export function detectOAuth(backendId, { env = process.env, home, platform = process.platform, dataDir, cachedStatus } = {}) {
  const resolvedHome = resolveHome(env, home);
  switch (backendId) {
    case 'claude': return detectClaude(env, resolvedHome, platform);
    case 'codex': return detectCodex(env, resolvedHome);
    case 'acp:agy':
      if (cachedStatus === 'ok' || cachedStatus === 'missing') return { status: cachedStatus, detail: 'cli-status' };
      return { status: 'unknown' };
    case 'acp:pi': return detectPi(env, resolvedHome, dataDir);
    case 'acp:gemini': return detectGemini(resolvedHome);
    case 'acp:qwen': return detectQwen(resolvedHome);
    case 'acp:opencode': return detectOpenCode(env, resolvedHome, platform);
    default: return { status: 'unknown' };
  }
}
