// Keys configured from DSH Go live in the DSH credential store. Claude Code
// and Codex use dsh-TUI relay channels; agy keeps its own key metadata and
// receives GEMINI_API_KEY at spawn. Existing processes keep their route.
// With no active key, the CLI keeps its own environment and sign-in.
// A key never leaves the host: views carry its last four characters.
//
// Token refs are DSH Go's own (CHANNEL_DSH_GO_<BACKEND>_<ID>_TOKEN): dsh-TUI
// keeps its channels elsewhere but shares the credential store, and removing
// a key here must not erase a token one of its channels still uses.
//
// pi keeps compatible endpoints in its own models.json, key included; DSH Go's
// live there under provider ids it owns (`dsh-go-<id>`), the rest of the file
// is the user's. pi picks a model per session, so none is active.
import { randomUUID } from 'node:crypto';
import { mkdirSync, readFileSync, renameSync, rmSync, writeFileSync } from 'node:fs';
import { homedir } from 'node:os';
import { basename, dirname, join } from 'node:path';
import { AgentError } from './errors.js';

export const API_KEY_BACKENDS = new Set(['claude', 'codex', 'acp:agy']);
// Claude Code picks its model from these; one model serves every slot, as
// the vendors' Claude Code guides set them.
const CLAUDE_MODEL_ENV = ['ANTHROPIC_MODEL', 'ANTHROPIC_DEFAULT_OPUS_MODEL', 'ANTHROPIC_DEFAULT_SONNET_MODEL',
  'ANTHROPIC_DEFAULT_HAIKU_MODEL', 'ANTHROPIC_DEFAULT_FABLE_MODEL', 'CLAUDE_CODE_SUBAGENT_MODEL'];

// The protocols models-configuration.md names for a compatible endpoint.
export const PI_APIS = new Set(['openai-completions', 'openai-responses', 'anthropic-messages', 'google-generative-ai']);
const PI_OWNED = 'dsh-go-';

const text = (value, max) => (typeof value === 'string' && value.trim() && value.length <= max ? value.trim() : undefined);
export const storeFailed = () => new AgentError('api-key-store-failed', 'the API key could not be read or saved on this host');

/** Replaces `file` whole, readable only by this user. */
export function writeJson(file, data) {
  const temporary = `${file}.${randomUUID()}.tmp`;
  try {
    mkdirSync(dirname(file), { recursive: true, mode: 0o700 });
    writeFileSync(temporary, `${JSON.stringify(data, null, 2)}\n`, { mode: 0o600, flag: 'wx' });
    renameSync(temporary, file);
  } catch {
    try { rmSync(temporary, { force: true }); } catch {}
    throw storeFailed();
  }
}

// agy takes an official Gemini key, not a Claude/Codex relay URL or model.
function agyMetadata(dir) {
  const file = join(dir, 'api-keys.json');
  const read = () => {
    try { return JSON.parse(readFileSync(file, 'utf8')); }
    catch (error) {
      if (error.code === 'ENOENT') return { active: null, keys: [] };
      throw storeFailed();
    }
  };
  const update = change => {
    const data = read();
    change(data);
    writeJson(file, data);
  };
  return {
    read() { const data = read(); return { active: data.active, channels: data.keys }; },
    save(row) {
      update(data => {
        const index = data.keys.findIndex(key => key.id === row.id);
        if (index < 0) data.keys.push(row);
        else data.keys[index] = row;
      });
    },
    setActive(id) { update(data => { data.active = id; }); },
    remove(id) {
      update(data => {
        data.keys = data.keys.filter(key => key.id !== id);
        if (data.active === id) data.active = null;
      });
    },
  };
}

/** Backend metadata shares only the credential store, not relay semantics. */
function storesOf(module, backend, dir, debug) {
  if (!API_KEY_BACKENDS.has(backend)) throw new AgentError('unsupported', `${backend} takes no API key here`);
  const claude = backend === 'claude';
  const agy = backend === 'acp:agy';
  return {
    backend, dir,
    channels: agy ? agyMetadata(dir) : claude ? module.fileClaudeChannels(dir, debug) : module.fileCodexChannels(dir, debug),
    prefs: agy ? undefined : claude ? module.fileClaudePrefs(dir, debug) : module.fileCodexPrefs(dir, debug),
    tokens: module.fileChannelTokens(undefined, debug),
    ref: id => module.channelTokenRef(`dsh-go-${backend}-${id}`),
  };
}

const modelOf = (backend, channel) => (backend === 'claude' ? channel.env?.ANTHROPIC_MODEL
  : backend === 'codex' ? Object.keys(channel.models ?? {})[0] : undefined);

/** Rows with their keys: for channels.js, never for a reply. */
function rowsOf(stores) {
  const data = stores.channels.read();
  return {
    active: data.active ?? null,
    keys: data.channels.map(channel => {
      const model = modelOf(stores.backend, channel);
      return {
        id: channel.id, name: channel.name,
        ...(channel.baseUrl === undefined ? {} : { baseUrl: channel.baseUrl }),
        ...(model === undefined ? {} : { model }),
        key: channel.tokenRef === undefined ? undefined : stores.tokens.read(channel.tokenRef),
      };
    }),
  };
}

/** A view carries a key's last four characters, never the key. */
const tailed = ({ key, ...row }) => ({ ...row, ...(key === undefined ? {} : { keyTail: key.slice(-4) }) });

function view(stores) {
  const { active, keys } = rowsOf(stores);
  return { backend: stores.backend, active, keys: keys.map(tailed) };
}

/**
 * The new route's own default model for the next session: the model a
 * previous route remembered may not exist on this one. Claude Code takes a
 * key's model from the channel env, Codex only from the remembered pick.
 */
function resetModel(stores, model) {
  if (stores.backend === 'acp:agy') return;
  stores.prefs.write({ model: stores.backend === 'codex' ? model ?? null : null });
}

function activate(stores, id) {
  stores.channels.setActive(id);
  const data = stores.channels.read();
  if (data.active !== id) throw storeFailed();
  resetModel(stores, modelOf(stores.backend, data.channels.find(channel => channel.id === id)));
}

/** Drop the managed override while retaining the saved key. */
function deactivate(stores) {
  if (stores.backend === 'acp:agy') {
    stores.channels.setActive(null);
    return;
  }
  const file = join(stores.dir, 'channels.json');
  let data;
  try {
    data = JSON.parse(readFileSync(file, 'utf8'));
  } catch (error) {
    if (error.code === 'ENOENT') return;
    throw storeFailed();
  }
  if (data?.active === undefined) return;
  delete data.active;
  writeJson(file, data);
  resetModel(stores);
}

/** The active key as the backend list names it; listing never opens the credential store. */
export function activeApiKey(dir, backend) {
  const agy = backend === 'acp:agy';
  let data;
  try {
    data = JSON.parse(readFileSync(join(dir, agy ? 'api-keys.json' : 'channels.json'), 'utf8'));
  } catch {
    return undefined;
  }
  const rows = agy ? data?.keys : data?.channels;
  const channel = typeof data?.active === 'string' && Array.isArray(rows)
    ? rows.find(row => row?.id === data.active) : undefined;
  return channel === undefined ? undefined : { id: channel.id, name: channel.name || channel.id };
}

/** A missing selected credential is an error, never an account/key fallback. */
export function agyApiKeyEnv(module, dir, debug) {
  const stores = storesOf(module, 'acp:agy', dir, debug);
  const data = stores.channels.read();
  if (data.active === null) return {};
  const channel = data.channels.find(row => row.id === data.active);
  const key = channel && stores.tokens.read(channel.tokenRef);
  if (!key) throw storeFailed();
  return { GEMINI_API_KEY: key };
}

export function listApiKeys(module, backend, dir, debug) {
  if (backend === 'acp:pi') return piView();
  return view(storesOf(module, backend, dir, debug));
}

/** A key as it may go into a request header. */
export function checkedKey(key) {
  if (!/^[\x21-\x7e]+$/.test(key)) throw new AgentError('api-key-invalid', 'an API key is printable ASCII without spaces');
  return key;
}

/** A base URL as the adapters accept it. */
export function checkedUrl(module, url) {
  try {
    return module.validateCodexBaseUrl(url);
  } catch {
    throw new AgentError('api-key-url-invalid', 'the base URL must be https (http only for localhost), without credentials, query or fragment');
  }
}

/** A key's name, the key and, when the backend takes one, its validated base URL. */
function keyFields(module, raw, withUrl) {
  const name = text(raw?.name, 128);
  const key = text(raw?.key, 8192);
  const baseUrl = text(raw?.baseUrl, 2048);
  if (!name || !key || (withUrl && !baseUrl)) throw new AgentError('bad-request', withUrl
    ? 'an API key needs a name, a base URL and the key' : 'an API key needs a name and the key');
  checkedKey(key);
  return withUrl ? { name, key, url: checkedUrl(module, baseUrl) } : { name, key };
}

/** A file in pi's agent directory: PI_CODING_AGENT_DIR, else ~/.pi/agent, as pi resolves it. */
export function piFile(name) {
  const dir = process.env.PI_CODING_AGENT_DIR;
  const agentDir = dir === '~' ? homedir() : dir?.startsWith('~/') ? join(homedir(), dir.slice(2)) : dir;
  return join(agentDir || join(homedir(), '.pi', 'agent'), name);
}
const piModelsFile = () => piFile('models.json');

const isObject = value => typeof value === 'object' && value !== null && !Array.isArray(value);

/** A file as pi reads it: a BOM, `//` comments and trailing commas allowed. */
export function readPiJson(file) {
  let source;
  try {
    source = readFileSync(file, 'utf8');
  } catch (error) {
    if (error.code === 'ENOENT') return {};
    throw storeFailed();
  }
  const json = source.replace(/^\uFEFF/, '')
    .replace(/"(?:\\.|[^"\\])*"|\/\/[^\n]*/g, match => (match[0] === '"' ? match : ''))
    .replace(/"(?:\\.|[^"\\])*"|,(\s*[}\]])/g, (match, tail) => tail ?? match);
  let data;
  try { data = JSON.parse(json); } catch { /* Reported below. */ }
  if (!isObject(data) || !(data.providers === undefined || isObject(data.providers))) {
    throw new AgentError('api-key-store-failed', `pi's ${basename(file)} is not valid; fix it on this host first`);
  }
  return data;
}

// `$` and `!` start pi's environment and command references; `$$` and `$!` are themselves.
export const piKey = key => key.replace(/[$!]/g, '$$$&');

function piRows() {
  const providers = readPiJson(piModelsFile()).providers ?? {};
  return Object.entries(providers).filter(([id, row]) => id.startsWith(PI_OWNED) && isObject(row)).map(([id, row]) => ({
    id: id.slice(PI_OWNED.length), name: row.name ?? id, baseUrl: row.baseUrl, api: row.api,
    models: (Array.isArray(row.models) ? row.models : []).map(model => model?.id),
    key: String(row.apiKey ?? '').replace(/\$([$!])/g, '$1'),
  }));
}

function piView() {
  return { backend: 'acp:pi', active: null, keys: piRows().map(({ models, ...row }) => tailed({ ...row, model: models.join(', ') })) };
}

/** Adds or replaces the hub-owned provider `dsh-go-<id>`. */
export function putPiEndpoint({ id, name, key, url, api, models }) {
  const file = piModelsFile();
  const data = readPiJson(file);
  data.providers = { ...data.providers, [PI_OWNED + id]: {
    name, baseUrl: url.replace(/\/$/, ''), api, apiKey: piKey(key), models: models.map(model => ({ id: model })),
  } };
  writeJson(file, data);
  return piView();
}

function savePiEndpoint(module, raw) {
  const { name, key, url } = keyFields(module, raw, true);
  const models = text(raw?.model, 4096)?.split(',').map(model => model.trim()).filter(Boolean);
  if (!models?.length) throw new AgentError('bad-request', 'a pi endpoint needs at least one model id');
  const api = raw?.api ?? 'openai-completions';
  if (!PI_APIS.has(api)) throw new AgentError('bad-request', `api must be one of ${[...PI_APIS].join(', ')}`);
  return putPiEndpoint({ id: module.channelProfileSlug(name), name, key, url, api, models });
}

function removePiEndpoint(id) {
  const file = piModelsFile();
  const data = readPiJson(file);
  if (!Object.hasOwn(data.providers ?? {}, PI_OWNED + id)) throw new AgentError('unknown-api-key', 'no such API key on this host');
  delete data.providers[PI_OWNED + id];
  // What this hub added leaves nothing behind.
  if (Object.keys(data.providers).length === 0) delete data.providers;
  if (Object.keys(data).length === 0) {
    try { rmSync(file); } catch { throw storeFailed(); }
  } else writeJson(file, data);
  return piView();
}

/** The backend's keys with the keys themselves: for channels.js, never for a reply. */
export function apiKeyRows(module, backend, dir, debug) {
  return backend === 'acp:pi' ? { active: null, keys: piRows() } : rowsOf(storesOf(module, backend, dir, debug));
}

/** Saves a key under its name; Claude/Codex also require baseUrl and accept model, pi requires both. */
export function saveApiKey(module, backend, dir, raw, debug) {
  if (backend === 'acp:pi') return savePiEndpoint(module, raw);
  const { name, key, url } = keyFields(module, raw, backend !== 'acp:agy');
  return putApiKey(module, backend, dir, { id: module.channelProfileSlug(name), name, key, url, model: text(raw?.model, 256) }, debug);
}

/** Stores a checked key under `id` and makes it the backend's active one. */
export function putApiKey(module, backend, dir, { id, name, key, url, model }, debug) {
  const stores = storesOf(module, backend, dir, debug);
  const tokenRef = stores.ref(id);
  stores.tokens.write(tokenRef, key);
  if (stores.tokens.read(tokenRef) !== key) throw storeFailed();
  stores.channels.save(backend === 'acp:agy' ? { id, name, tokenRef } : backend === 'claude'
    // The vendors document their base URLs without the trailing slash URL parsing adds to a bare host.
    ? { id, name, baseUrl: url.replace(/\/$/, ''), tokenRef, ...(model ? { env: Object.fromEntries(CLAUDE_MODEL_ENV.map(env => [env, model])) } : {}) }
    // A mapped model joins the session's model list.
    : { id, name, baseUrl: url, tokenRef, ...(model ? { models: { [model]: model } } : {}) });
  activate(stores, id);
  return view(stores);
}

/** `id` null leaves the CLI's own environment and sign-in in charge. */
export function useApiKey(module, backend, dir, id, debug) {
  const stores = storesOf(module, backend, dir, debug);
  if (id === null) deactivate(stores);
  else if (stores.channels.read().channels.some(channel => channel.id === id)) activate(stores, id);
  else throw new AgentError('unknown-api-key', 'no such API key on this host');
  return view(stores);
}

export function removeApiKey(module, backend, dir, id, debug) {
  if (backend === 'acp:pi') return removePiEndpoint(id);
  const stores = storesOf(module, backend, dir, debug);
  const before = stores.channels.read();
  const channel = before.channels.find(row => row.id === id);
  if (channel === undefined) throw new AgentError('unknown-api-key', 'no such API key on this host');
  stores.channels.remove(id);
  if (stores.channels.read().channels.some(row => row.id === id)) throw storeFailed();
  // A ref this host did not make (a hand edit) may belong to someone else.
  if (channel.tokenRef === stores.ref(id)) stores.tokens.erase(channel.tokenRef);
  if (before.active === id) resetModel(stores);
  return view(stores);
}
