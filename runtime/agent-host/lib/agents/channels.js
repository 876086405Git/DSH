// Model channels: an API key entered once on the host and handed to every
// coding agent that can use it (Claude Code, Codex, Antigravity, Pi, Gemini
// CLI, OpenCode, Qwen Code, and custom ACP agents).
//
// The registry, model-channels.json in the hub's data root, keeps each
// channel's name, addresses per protocol, models, optional modelSlots,
// authHeader, headers, extraEnv, transport ('direct' | 'gateway'), fallbackIds,
// note, piProvider, dsh route tag, and ACP backend bindings. Keys live in the
// DSH credential store under dataRoot-scoped refs (reading legacy refs for
// backward compatibility).
//
// A native row the registry does not know (a key saved by an older App, or by
// hand) becomes a channel when channels are listed; rows of the same service
// and key under several agents become one.
import { readFileSync } from 'node:fs';
import { dirname } from 'node:path';
import { AgentError } from './errors.js';
import {
  activeApiKey, apiKeyRows, backupPiOAuth, checkedKey, checkedUrl, credentialScopeOf,
  deactivateApiKey, piFile, piHasOAuth, piKey, putApiKey, putPiEndpoint, readPiJson,
  removeApiKey, restorePiOAuth, storeFailed, writeJson,
} from './api-keys.js';
import { syncAcpChannelFiles } from './acp-env.js';

const ONE_ROUTE_NATIVE = ['claude', 'codex', 'acp:agy'];
const ACP_BOUND_BUILTIN = ['acp:gemini', 'acp:opencode', 'acp:qwen'];
export const CHANNEL_TARGETS = [...ONE_ROUTE_NATIVE, 'acp:pi', ...ACP_BOUND_BUILTIN];

// Native direct protocol each single-protocol agent speaks without the gateway.
const ROUTE = { claude: 'anthropic', codex: 'responses', 'acp:agy': 'gemini', 'acp:gemini': 'gemini', 'acp:qwen': 'openai' };
// pi's protocol per address, in the order a custom endpoint prefers them.
const PI_APIS = { openai: 'openai-completions', anthropic: 'anthropic-messages', responses: 'openai-responses', gemini: 'google-generative-ai' };
const PROTOCOL_OF = Object.fromEntries(Object.entries(PI_APIS).map(([protocol, api]) => [api, protocol]));
export const PROTOCOLS = ['anthropic', 'openai', 'responses', 'gemini'];
const MODEL_SLOTS = ['default', 'opus', 'sonnet', 'haiku', 'fast', 'subagent'];
const AUTH_HEADERS = new Set(['auto', 'bearer', 'x-api-key', 'x-goog-api-key']);
const TRANSPORTS = new Set(['gateway', 'direct']);
const HEADER_NAME = /^[A-Za-z0-9-]{1,128}$/;
const HEADER_VALUE = /^[\x20-\x7e]{0,2048}$/;
const ENV_NAME = /^[A-Za-z_][A-Za-z0-9_]{0,127}$/;
// Empty address defaults per protocol.
const OFFICIAL_BASE = {
  anthropic: 'https://api.anthropic.com',
  openai: 'https://api.openai.com/v1',
  responses: 'https://api.openai.com/v1',
  gemini: 'https://generativelanguage.googleapis.com/v1beta',
};
const GOOGLE = OFFICIAL_BASE.gemini;

const bad = message => new AgentError('bad-request', message);
const text = (value, max) => (typeof value === 'string' && value.trim() && value.length <= max ? value.trim() : undefined);
const isObject = value => typeof value === 'object' && value !== null && !Array.isArray(value);
const nativeId = (channel, backend) => channel.native?.[backend] ?? channel.id;
const isGatewayUrl = url => typeof url === 'string' && /^http:\/\/127\.0\.0\.1:\d+\/gw\//.test(url);
const hostOf = address => {
  if (address === '') return new URL(GOOGLE).host;
  return URL.canParse(address) ? new URL(address).host : address;
};
const hostForProtocol = (protocol, address) => {
  const effective = address === '' ? OFFICIAL_BASE[protocol] : address;
  return effective && URL.canParse(effective) ? new URL(effective).host : (effective ?? null);
};
const unique = (wanted, taken, separator) => {
  let value = wanted;
  for (let n = 2; taken.some(each => each.toLowerCase() === value.toLowerCase()); n += 1) value = `${wanted}${separator}${n}`;
  return value;
};

/** Ordered list of channel-capable backend ids currently registered in the hub. */
export function targetIdsOf(backends) {
  if (!backends) return [...CHANNEL_TARGETS];
  const builtin = CHANNEL_TARGETS.filter(id => backends.has(id));
  const custom = [...backends.keys()].filter(id => id.startsWith('acp:custom-')).sort();
  return [...builtin, ...custom];
}

const isNativeBacked = backend => ONE_ROUTE_NATIVE.includes(backend);
const isAcpBound = backend => ACP_BOUND_BUILTIN.includes(backend) || backend.startsWith('acp:custom-');
const primaryModelOf = channel => channel.modelSlots?.default || channel.models?.[0];

/** How pi takes the channel: its own provider's key login, a custom endpoint, or not at all. */
function piRoute(channel, offers, auth) {
  const hasModels = channel.models.length > 0 || Boolean(channel.modelSlots?.default);
  const hasEndpoint = Object.keys(channel.endpoints).length > 0 && hasModels;
  if (channel.transport === 'gateway') return hasEndpoint ? 'endpoint' : undefined;
  if (channel.piProvider !== undefined && offers?.has(channel.piProvider) !== false) {
    // Preserve an existing OAuth login in auth.json by routing via models.json when possible.
    if (auth && piHasOAuth(auth, channel.piProvider) && hasEndpoint) return 'endpoint';
    return 'provider';
  }
  return hasEndpoint ? 'endpoint' : undefined;
}

function fitsOf(channel, offers, targetIds, auth) {
  const hasEndpoints = Object.keys(channel.endpoints).length > 0;
  const isGateway = channel.transport === 'gateway';
  return targetIds.filter(backend => {
    if (backend === 'acp:pi') return piRoute(channel, offers, auth) !== undefined;
    if (isGateway) return hasEndpoints;
    if (backend === 'claude') return channel.endpoints.anthropic !== undefined;
    if (backend === 'codex') return channel.endpoints.responses !== undefined;
    if (backend === 'acp:agy') return channel.endpoints.gemini !== undefined;
    if (backend === 'acp:gemini') return channel.endpoints.gemini !== undefined;
    if (backend === 'acp:qwen') return channel.endpoints.openai !== undefined;
    if (backend === 'acp:opencode' || backend.startsWith('acp:custom-')) return hasEndpoints;
    return false;
  });
}

const piSignedIn = (channel, key, auth) => channel.piProvider !== undefined && Boolean(key)
  && auth[channel.piProvider]?.type === 'api_key' && auth[channel.piProvider].key === piKey(key);

function usesOf(channel, key, { rows, auth, bindings }, targetIds) {
  return targetIds.filter(backend => {
    if (backend === 'acp:pi') {
      return rows[backend]?.keys.some(row => row.id === nativeId(channel, backend)) || piSignedIn(channel, key, auth);
    }
    if (isNativeBacked(backend)) return rows[backend]?.active === nativeId(channel, backend);
    return bindings[backend] === channel.id;
  });
}

/** The addresses the App sent, checked; an empty Gemini address (or any empty address in gateway mode) stays empty. */
function endpointsOf(module, endpoints, { allowEmpty = false, allowLanHttp = false } = {}) {
  if (!isObject(endpoints) || Object.entries(endpoints).some(([protocol, address]) => !PROTOCOLS.includes(protocol)
    || typeof address !== 'string' || address.length > 2048)) {
    throw bad(`endpoints maps ${PROTOCOLS.join(', ')} to an address`);
  }
  return Object.fromEntries(PROTOCOLS.filter(protocol => endpoints[protocol] !== undefined).map(protocol => [protocol,
    (protocol === 'gemini' || allowEmpty) && !endpoints[protocol].trim()
      ? ''
      : checkedUrl(module, endpoints[protocol], { allowLanHttp }).replace(/\/$/, '')]));
}

/** The key as typed: absent is undefined, empty is refused. */
function keyOf(raw) {
  const key = raw.key === undefined ? undefined : text(raw.key, 8192);
  if (raw.key !== undefined && key === undefined) throw bad('key must not be empty');
  return key && checkedKey(key);
}

function modelSlotsOf(raw) {
  if (raw === undefined) return undefined;
  if (!isObject(raw)) throw bad('modelSlots must be an object');
  const out = {};
  for (const [slot, value] of Object.entries(raw)) {
    if (!MODEL_SLOTS.includes(slot)) throw bad(`modelSlots keys must be one of ${MODEL_SLOTS.join(', ')}`);
    if (value === undefined || value === null || value === '') continue;
    const cleaned = text(value, 256);
    if (!cleaned) throw bad(`modelSlots.${slot} must be a non-empty model id`);
    out[slot] = cleaned;
  }
  return Object.keys(out).length > 0 ? out : undefined;
}

function headersOf(raw) {
  if (raw === undefined) return undefined;
  if (!isObject(raw)) throw bad('headers must be an object');
  const entries = Object.entries(raw);
  if (entries.length > 32) throw bad('headers may have at most 32 entries');
  const out = {};
  for (const [name, value] of entries) {
    if (!HEADER_NAME.test(name) || typeof value !== 'string' || !HEADER_VALUE.test(value)) {
      throw bad('headers must map valid header names to printable ASCII values');
    }
    out[name] = value;
  }
  return Object.keys(out).length > 0 ? out : undefined;
}

function extraEnvOf(raw) {
  if (raw === undefined) return undefined;
  if (!isObject(raw)) throw bad('extraEnv must be an object');
  const entries = Object.entries(raw);
  if (entries.length > 32) throw bad('extraEnv may have at most 32 entries');
  const out = {};
  for (const [name, value] of entries) {
    if (!ENV_NAME.test(name) || typeof value !== 'string' || value.length > 4096 || value.includes('\0')) {
      throw bad('extraEnv must map valid environment variable names to strings');
    }
    out[name] = value;
  }
  return Object.keys(out).length > 0 ? out : undefined;
}

function authHeaderOf(raw) {
  if (raw === undefined) return undefined;
  if (typeof raw !== 'string' || !AUTH_HEADERS.has(raw)) {
    throw bad(`authHeader must be one of ${[...AUTH_HEADERS].join(', ')}`);
  }
  return raw === 'auto' ? undefined : raw;
}

function transportOf(raw) {
  if (raw === undefined) return undefined;
  if (typeof raw !== 'string' || !TRANSPORTS.has(raw)) {
    throw bad(`transport must be one of ${[...TRANSPORTS].join(', ')}`);
  }
  return raw === 'direct' ? undefined : raw;
}

function fallbackIdsOf(raw, selfId) {
  if (raw === undefined) return undefined;
  if (!Array.isArray(raw) || raw.length > 8 || !raw.every(id => text(id, 128))) {
    throw bad('fallbackIds must be an array of up to 8 channel ids');
  }
  const deduped = [...new Set(raw.map(id => id.trim()))].filter(id => id !== selfId);
  return deduped.length > 0 ? deduped : undefined;
}

function noteOf(raw) {
  if (raw === undefined || raw === null) return undefined;
  if (typeof raw !== 'string' || raw.length > 500) throw bad('note must be a string up to 500 characters');
  const trimmed = raw.trim();
  return trimmed || undefined;
}

// Where each protocol lists its models and how it takes the key, in the
// order the addresses are asked. Anthropic's own takes x-api-key; services
// that speak its protocol often take a bearer instead.
const bearer = key => ({ authorization: `Bearer ${key}` });
const MODEL_LISTS = {
  openai: (base, key) => [[`${base || OFFICIAL_BASE.openai}/models`], [bearer(key)]],
  responses: (base, key) => [[`${base || OFFICIAL_BASE.responses}/models`], [bearer(key)]],
  anthropic: (base, key) => {
    const root = base || OFFICIAL_BASE.anthropic;
    return [[`${root}${root.endsWith('/v1') ? '' : '/v1'}/models?limit=1000`],
      [{ 'x-api-key': key, 'anthropic-version': '2023-06-01' }, bearer(key)]];
  },
  gemini: (base, key) => {
    if (!base) return [[`${GOOGLE}/models?pageSize=1000`], [{ 'x-goog-api-key': key }]];
    const urls = /\/v1(?:beta)?$/i.test(base)
      ? [`${base}/models?pageSize=1000`]
      : [`${base}/v1beta/models?pageSize=1000`, `${base}/models?pageSize=1000`];
    return [urls, [{ 'x-goog-api-key': key }]];
  },
};

function authCandidates(protocol, defaultAuths, key, authHeader) {
  if (!authHeader || authHeader === 'auto') return defaultAuths;
  if (authHeader === 'bearer') return [bearer(key)];
  if (authHeader === 'x-api-key') {
    return [{ 'x-api-key': key, ...(protocol === 'anthropic' ? { 'anthropic-version': '2023-06-01' } : {}) }];
  }
  if (authHeader === 'x-goog-api-key') return [{ 'x-goog-api-key': key }];
  return defaultAuths;
}

/** The model ids in a list answer: OpenAI's and Anthropic's `data`, Gemini's `models`, or a bare list. */
function modelIds(body) {
  const rows = [body, body?.data, body?.models].find(Array.isArray);
  if (rows === undefined) return [];
  const ids = rows
    // Gemini also lists what cannot chat (embeddings and the like).
    .filter(row => !Array.isArray(row?.supportedGenerationMethods) || row.supportedGenerationMethods.includes('generateContent'))
    .map(row => (typeof row === 'string' ? row : row?.id ?? row?.name))
    .filter(id => text(id, 256))
    .map(id => id.trim().replace(/^models\//, ''));
  return [...new Set(ids)].sort();
}

/**
 * Asks the service which models it serves: the first address that answers
 * with a list wins. A redirect is not followed, since the key would go with it.
 */
export async function listChannelModels({ endpoints, key, authHeader, headers: extraHeaders }, { timeoutMs = 15_000 } = {}) {
  let failure;
  for (const protocol of Object.keys(MODEL_LISTS).filter(each => endpoints[each] !== undefined)) {
    const [urls, defaultAuths] = MODEL_LISTS[protocol](endpoints[protocol], key);
    const auths = authCandidates(protocol, defaultAuths, key, authHeader);
    for (const url of urls) {
      let tryNextUrl = false;
      for (const auth of auths) {
        const headers = extraHeaders ? { ...extraHeaders, ...auth } : auth;
        try {
          const response = await fetch(url, { headers, redirect: 'manual', signal: AbortSignal.timeout(timeoutMs) });
          if (!response.ok) {
            failure ??= `HTTP ${response.status}`;
            if (response.status === 404 || response.status === 405) tryNextUrl = true;
            continue;
          }
          const ids = modelIds(await response.json());
          if (ids.length > 0) return ids.slice(0, 1000);
          failure ??= 'no model list';
        } catch (error) {
          failure ??= error.name === 'TimeoutError' ? 'timeout' : error.name === 'SyntaxError' ? 'no model list' : 'unreachable';
        }
        break;
      }
      if (!tryNextUrl) break;
    }
  }
  throw new AgentError('models-unavailable', failure ?? 'no address to ask');
}

/** A channel from the App: checked addresses, models and key; an absent key is undefined. */
function fieldsOf(module, raw) {
  const name = text(raw.name, 128);
  if (!name) throw bad('a channel needs a name');
  const models = raw.models ?? [];
  if (!Array.isArray(models) || models.length > 1000 || !models.every(model => text(model, 256))) throw bad('models is a list of model ids');
  const piProvider = raw.piProvider ?? undefined;
  if (piProvider !== undefined && !/^[a-z0-9][a-z0-9.-]{0,63}$/.test(piProvider)) throw bad('piProvider is a pi provider id');
  const transport = transportOf(raw.transport);
  const isGateway = transport === 'gateway';
  const note = noteOf(raw.note);
  const modelSlots = modelSlotsOf(raw.modelSlots);
  const authHeader = authHeaderOf(raw.authHeader);
  const headers = headersOf(raw.headers);
  const extraEnv = extraEnvOf(raw.extraEnv);
  const fallbackIds = fallbackIdsOf(raw.fallbackIds, raw.channelId);
  return {
    key: keyOf(raw),
    fields: {
      name,
      endpoints: endpointsOf(module, raw.endpoints, { allowEmpty: isGateway, allowLanHttp: isGateway }),
      models: [...new Set(models.map(model => model.trim()))],
      ...(piProvider === undefined ? {} : { piProvider }),
      ...(note === undefined ? {} : { note }),
      ...(modelSlots === undefined ? {} : { modelSlots }),
      ...(authHeader === undefined ? {} : { authHeader }),
      ...(headers === undefined ? {} : { headers }),
      ...(extraEnv === undefined ? {} : { extraEnv }),
      ...(transport === undefined ? {} : { transport }),
      ...(fallbackIds === undefined ? {} : { fallbackIds }),
    },
  };
}

function chosenProtocolOf(channel, backendId) {
  const preferred = ROUTE[backendId];
  if (preferred && channel.endpoints[preferred] !== undefined) return preferred;
  return PROTOCOLS.find(p => channel.endpoints[p] !== undefined);
}

/** Read-only summary of the active channel for `hub.list()`, without opening the credential store. */
export function activeChannelSummary(file, dirOf, backendId) {
  let store;
  try {
    const parsed = JSON.parse(readFileSync(file, 'utf8'));
    store = {
      channels: Array.isArray(parsed?.channels) ? parsed.channels : [],
      bindings: isObject(parsed?.bindings) ? parsed.bindings : {},
    };
  } catch {
    store = { channels: [], bindings: {} };
  }
  let channel;
  let fallback;
  if (isNativeBacked(backendId)) {
    const active = activeApiKey(dirOf(backendId), backendId);
    if (!active) return null;
    channel = store.channels.find(ch => nativeId(ch, backendId) === active.id);
    if (!channel) fallback = active;
  } else if (backendId === 'acp:pi') {
    const providers = (() => {
      try { return readPiJson(piFile('models.json')).providers ?? {}; } catch { return {}; }
    })();
    const owned = Object.keys(providers).filter(id => id.startsWith('dsh-go-')).map(id => id.slice('dsh-go-'.length));
    channel = store.channels.find(ch => owned.includes(nativeId(ch, 'acp:pi')));
    if (!channel) return null;
  } else if (isAcpBound(backendId)) {
    const id = store.bindings[backendId];
    if (!id) return null;
    channel = store.channels.find(ch => ch.id === id);
    if (!channel) return null;
  } else {
    return null;
  }
  if (!channel) {
    return { id: fallback.id, name: fallback.name, transport: 'direct', protocol: ROUTE[backendId] ?? null, host: null };
  }
  const protocol = chosenProtocolOf(channel, backendId) ?? null;
  const host = protocol ? hostForProtocol(protocol, channel.endpoints[protocol]) : null;
  return {
    id: channel.id,
    name: channel.name,
    transport: channel.transport ?? 'direct',
    protocol,
    host,
  };
}

export class ModelChannels {
  #module;
  #file;
  #dataRoot;
  #dirOf;
  #debug;
  #login;
  #tokens;
  #scope;

  /** `login`: the hub's AgentLogin, which signs pi in. */
  constructor({ module, file, dataRoot, dirOf, debug, login }) {
    this.#module = module;
    this.#file = file;
    this.#dataRoot = dataRoot ?? dirname(file);
    this.#dirOf = dirOf;
    this.#debug = debug;
    this.#login = login;
    this.#tokens = module.fileChannelTokens(undefined, debug);
    this.#scope = credentialScopeOf(this.#dataRoot);
  }

  #readStore() {
    try {
      const parsed = JSON.parse(readFileSync(this.#file, 'utf8'));
      return {
        channels: Array.isArray(parsed?.channels) ? parsed.channels : [],
        bindings: isObject(parsed?.bindings) ? { ...parsed.bindings } : {},
      };
    } catch (error) {
      if (error.code === 'ENOENT') return { channels: [], bindings: {} };
      throw storeFailed();
    }
  }

  #writeStore({ channels, bindings }) {
    const cleanBindings = Object.fromEntries(
      Object.entries(bindings ?? {}).filter(([, channelId]) => channels.some(ch => ch.id === channelId)),
    );
    writeJson(this.#file, {
      channels,
      ...(Object.keys(cleanBindings).length > 0 ? { bindings: cleanBindings } : {}),
    });
  }

  #scopedRef(id) { return this.#module.channelTokenRef(`dsh-go-ch-${this.#scope}-${id}`); }

  #legacyRef(id) { return this.#module.channelTokenRef(`dsh-go-channel-${id}`); }

  #key(channel) {
    return this.#tokens.read(this.#scopedRef(channel.id)) ?? this.#tokens.read(this.#legacyRef(channel.id));
  }

  #storeKey(id, key) {
    const ref = this.#scopedRef(id);
    this.#tokens.write(ref, key);
    if (this.#tokens.read(ref) !== key) throw storeFailed();
  }

  /** What the agents' own stores hold now: native key rows, pi credentials, and ACP bindings. */
  #natives(bindings) {
    const storedBindings = bindings ?? this.#readStore().bindings;
    const nativeBackends = [...ONE_ROUTE_NATIVE, 'acp:pi'];
    return {
      rows: Object.fromEntries(nativeBackends.map(backend => [
        backend,
        apiKeyRows(this.#module, backend, this.#dirOf(backend), this.#debug, { scope: this.#scope }),
      ])),
      auth: readPiJson(piFile('auth.json')),
      bindings: storedBindings,
    };
  }

  /** Asks pi which providers take a key only when a channel names one (in direct mode). */
  #offers(channels) {
    return channels.some(channel => channel.piProvider !== undefined && channel.transport !== 'gateway')
      ? this.#login.piKeyProviders()
      : undefined;
  }

  #find(channels, id) {
    const channel = channels.find(each => each.id === id);
    if (channel === undefined) throw new AgentError('unknown-channel', 'no such channel on this host');
    return channel;
  }

  #view(channel, natives, offers, targetIds) {
    const key = this.#key(channel);
    const transport = channel.transport ?? 'direct';
    return {
      id: channel.id,
      name: channel.name,
      endpoints: channel.endpoints,
      models: channel.models,
      keyTail: (key ?? '').slice(-4),
      ...(channel.piProvider === undefined ? {} : { piProvider: channel.piProvider }),
      ...(channel.dsh === undefined ? {} : { dsh: channel.dsh }),
      ...(channel.note === undefined ? {} : { note: channel.note }),
      ...(channel.modelSlots === undefined ? {} : { modelSlots: channel.modelSlots }),
      ...(channel.authHeader === undefined ? {} : { authHeader: channel.authHeader }),
      ...(channel.headers === undefined ? {} : { headers: channel.headers }),
      ...(channel.extraEnv === undefined ? {} : { extraEnv: channel.extraEnv }),
      ...(transport === 'direct' ? {} : { transport }),
      ...(channel.fallbackIds === undefined ? {} : { fallbackIds: channel.fallbackIds }),
      ...(key ? {} : { hasKey: false }),
      fits: fitsOf(channel, offers, targetIds, natives.auth),
      uses: usesOf(channel, key, natives, targetIds),
    };
  }

  async #answer(channel, targetIds) {
    const store = this.#readStore();
    const natives = this.#natives(store.bindings);
    return { channel: this.#view(channel, natives, await this.#offers([channel]), targetIds) };
  }

  /** Native rows no channel derives become channels, or join one of the same service and key. */
  #adopt(store, natives) {
    const { channels } = store;
    let changed = false;
    for (const backend of [...ONE_ROUTE_NATIVE, 'acp:pi']) {
      const { keys } = natives.rows[backend];
      for (const row of keys) {
        if (isGatewayUrl(row.baseUrl)) continue;
        const protocol = backend === 'acp:pi' ? PROTOCOL_OF[row.api] : ROUTE[backend];
        const address = backend === 'acp:agy' ? '' : row.baseUrl;
        if (!row.key || protocol === undefined || typeof address !== 'string'
          || channels.some(channel => nativeId(channel, backend) === row.id)) continue;
        const models = backend === 'acp:pi' ? row.models : row.model ? [row.model] : [];
        const same = channels.find(channel => (channel.endpoints[protocol] ?? address) === address
          && Object.values(channel.endpoints).some(each => hostOf(each) === hostOf(address))
          && !keys.some(other => other.id === nativeId(channel, backend)) && this.#key(channel) === row.key);
        if (same) {
          same.endpoints = Object.fromEntries(PROTOCOLS.filter(each => each === protocol || same.endpoints[each] !== undefined)
            .map(each => [each, same.endpoints[each] ?? address]));
          same.models = [...new Set([...same.models, ...models])];
          if (row.id !== same.id) same.native = { ...same.native, [backend]: row.id };
        } else {
          const id = unique(row.id, channels.map(channel => channel.id), '-');
          this.#storeKey(id, row.key);
          channels.push({
            id, name: unique(row.name, channels.map(channel => channel.name), ' '), endpoints: { [protocol]: address }, models,
            ...(id === row.id ? {} : { native: { [backend]: row.id } }),
          });
        }
        changed = true;
      }
    }
    if (changed) this.#writeStore(store);
    return store;
  }

  /** What to ask for a model list: the addresses as sent (or saved channel's), with the typed or saved key. */
  modelSource(raw) {
    const saved = raw.channelId === undefined ? undefined : this.#find(this.#readStore().channels, raw.channelId);
    const hasRawEndpoints = raw.endpoints !== undefined && (!isObject(raw.endpoints) || Object.keys(raw.endpoints).length > 0);
    const endpoints = hasRawEndpoints
      ? endpointsOf(this.#module, raw.endpoints, { allowEmpty: true, allowLanHttp: true })
      : (saved?.endpoints ?? (raw.endpoints !== undefined ? endpointsOf(this.#module, raw.endpoints, { allowEmpty: true, allowLanHttp: true }) : undefined));
    if (!endpoints) throw bad('endpoints or channelId is required');
    const key = keyOf(raw) ?? (saved ? this.#key(saved) : undefined);
    if (!key) throw bad('listing models needs the key');
    const authHeader = raw.authHeader !== undefined ? authHeaderOf(raw.authHeader) : saved?.authHeader;
    const headers = raw.headers !== undefined ? headersOf(raw.headers) : saved?.headers;
    return { endpoints, key, ...(authHeader ? { authHeader } : {}), ...(headers ? { headers } : {}) };
  }

  /** Resolves probe inputs for `channel-test` without exposing the saved API key. */
  testSource(raw) {
    const saved = raw.channelId === undefined ? undefined : this.#find(this.#readStore().channels, raw.channelId);
    const probe = raw.probe ?? 'auto';
    if (!['auto', 'models', 'chat'].includes(probe)) throw bad('probe must be auto, models or chat');
    const protocol = raw.protocol ?? (saved ? PROTOCOLS.find(p => saved.endpoints[p] !== undefined) : undefined);
    if (!protocol || !PROTOCOLS.includes(protocol)) throw bad(`protocol must be one of ${PROTOCOLS.join(', ')}`);
    let baseUrl;
    if (raw.baseUrl !== undefined) {
      if (typeof raw.baseUrl !== 'string' || raw.baseUrl.length > 2048) throw bad('baseUrl must be a string');
      baseUrl = raw.baseUrl.trim() ? checkedUrl(this.#module, raw.baseUrl, { allowLanHttp: true }).replace(/\/$/, '') : '';
    } else if (saved && saved.endpoints[protocol] !== undefined) {
      baseUrl = saved.endpoints[protocol];
    } else {
      baseUrl = '';
    }
    const apiKey = keyOf(raw) ?? (saved ? this.#key(saved) : undefined);
    if (!apiKey) throw bad('testing a channel needs the key');
    const model = raw.model !== undefined ? text(raw.model, 256) : (saved ? primaryModelOf(saved) : undefined);
    const authHeader = raw.authHeader !== undefined ? (authHeaderOf(raw.authHeader) ?? 'auto') : (saved?.authHeader ?? 'auto');
    const headers = raw.headers !== undefined ? (headersOf(raw.headers) ?? {}) : (saved?.headers ?? {});
    return { protocol, baseUrl, apiKey, ...(model ? { model } : {}), authHeader, headers, probe };
  }

  async list(targetIds = CHANNEL_TARGETS) {
    const store = this.#readStore();
    const natives = this.#natives(store.bindings);
    this.#adopt(store, natives);
    const offers = await this.#offers(store.channels);
    return store.channels.map(channel => this.#view(channel, natives, offers, targetIds));
  }

  /** Snapshot of `{ channels, activeByBackend, gatewayByBackend }` for `hub.channels()`. */
  async snapshot(targetIds = CHANNEL_TARGETS) {
    const store = this.#readStore();
    const natives = this.#natives(store.bindings);
    this.#adopt(store, natives);
    const offers = await this.#offers(store.channels);
    const views = store.channels.map(channel => this.#view(channel, natives, offers, targetIds));
    const activeByBackend = {};
    const gatewayByBackend = {};
    for (const backend of targetIds) {
      const using = store.channels.filter((ch, i) => views[i].uses.includes(backend));
      if (backend === 'acp:pi') {
        activeByBackend[backend] = using[0]?.id ?? null;
        gatewayByBackend[backend] = using.some(ch => ch.transport === 'gateway');
      } else {
        const active = using[0];
        activeByBackend[backend] = active?.id ?? (isNativeBacked(backend) ? (natives.rows[backend]?.active ?? null) : null);
        gatewayByBackend[backend] = active?.transport === 'gateway';
      }
    }
    return { channels: views, activeByBackend, gatewayByBackend };
  }

  /** Synchronously resolves the active channel + real API key + fallbacks for `backendId`. */
  resolveForBackend(backendId) {
    const store = this.#readStore();
    let channel;
    if (isNativeBacked(backendId)) {
      const active = activeApiKey(this.#dirOf(backendId), backendId);
      if (!active) return null;
      channel = store.channels.find(ch => nativeId(ch, backendId) === active.id);
    } else if (backendId === 'acp:pi') {
      const providers = (() => {
        try { return readPiJson(piFile('models.json')).providers ?? {}; } catch { return {}; }
      })();
      const owned = Object.keys(providers).filter(id => id.startsWith('dsh-go-')).map(id => id.slice('dsh-go-'.length));
      channel = store.channels.find(ch => owned.includes(nativeId(ch, 'acp:pi')));
    } else if (isAcpBound(backendId)) {
      const id = store.bindings[backendId];
      if (id) channel = store.channels.find(ch => ch.id === id);
    }
    if (!channel) return null;
    const key = this.#key(channel);
    if (!key) return null;
    return this.#resolvedEntry(channel, key, store.channels);
  }

  /** Resolves a per-channel Pi gateway route when Pi has multiple gateway providers in models.json. */
  resolvePiBySlug(slug, slugOf) {
    const store = this.#readStore();
    const providers = (() => {
      try { return readPiJson(piFile('models.json')).providers ?? {}; } catch { return {}; }
    })();
    for (const channel of store.channels) {
      if (channel.transport !== 'gateway') continue;
      if (!Object.hasOwn(providers, `dsh-go-${nativeId(channel, 'acp:pi')}`)) continue;
      if (slugOf(`acp:pi:${channel.id}`) !== slug) continue;
      const key = this.#key(channel);
      if (!key) return null;
      return this.#resolvedEntry(channel, key, store.channels);
    }
    return null;
  }

  #normalizeForGateway(channel) {
    return {
      ...channel,
      authHeader: channel.authHeader ?? 'auto',
      headers: channel.headers ?? {},
      modelSlots: channel.modelSlots ?? {},
      transport: channel.transport ?? 'direct',
    };
  }

  #resolvedEntry(channel, key, channels) {
    const fallbacks = [];
    for (const fbId of channel.fallbackIds ?? []) {
      const fb = channels.find(ch => ch.id === fbId);
      if (!fb || fb.id === channel.id) continue;
      const fbKey = this.#key(fb);
      if (!fbKey) continue;
      fallbacks.push({ channel: this.#normalizeForGateway(fb), token: fbKey });
    }
    return { channel: this.#normalizeForGateway(channel), token: key, fallbacks };
  }

  isBackendGatewayActive(backendId) {
    if (backendId === 'acp:pi') {
      const store = this.#readStore();
      const providers = (() => {
        try { return readPiJson(piFile('models.json')).providers ?? {}; } catch { return {}; }
      })();
      return store.channels.some(ch => ch.transport === 'gateway' && Object.hasOwn(providers, `dsh-go-${nativeId(ch, 'acp:pi')}`));
    }
    const resolved = this.resolveForBackend(backendId);
    return resolved?.channel.transport === 'gateway';
  }

  /**
   * Ensures a gateway-backed backend's on-disk store (`channels.json`, `api-keys.json`,
   * `models.json`, or `channel-homes/`) points to the current loopback port and token.
   */
  async syncGatewayForBackend(backendId, ensureGateway) {
    if (!this.isBackendGatewayActive(backendId)) return false;
    const store = this.#readStore();
    const natives = this.#natives(store.bindings);
    if (backendId === 'acp:pi') {
      const providers = readPiJson(piFile('models.json')).providers ?? {};
      for (const ch of store.channels) {
        if (ch.transport !== 'gateway') continue;
        if (!Object.hasOwn(providers, `dsh-go-${nativeId(ch, 'acp:pi')}`)) continue;
        const key = this.#key(ch);
        if (!key) continue;
        await this.#apply('acp:pi', ch, key, undefined, natives, store, { ensureGateway });
      }
      return true;
    }
    const resolved = this.resolveForBackend(backendId);
    if (!resolved || resolved.channel.transport !== 'gateway') return false;
    await this.#apply(backendId, resolved.channel, resolved.token, undefined, natives, store, { ensureGateway });
    return true;
  }

  async #apply(backend, channel, key, offers, natives, store, { ensureGateway } = {}) {
    if (typeof key !== 'string' || !key) {
      throw new AgentError('missing-key', 'this channel has no saved API key on this host; save a key first');
    }
    const isGateway = channel.transport === 'gateway';
    const gw = isGateway ? await ensureGateway?.(backend === 'acp:pi' ? `acp:pi:${channel.id}` : backend) : undefined;
    if (isGateway && !gw) throw new AgentError('gateway-unavailable', 'local channel gateway is not available');

    if (isNativeBacked(backend)) {
      const targetId = nativeId(channel, backend);
      // Clean up stale managed channel rows on this one-route backend before switching.
      for (const row of natives.rows[backend]?.keys ?? []) {
        if (row.id === targetId) continue;
        if (store.channels.some(ch => nativeId(ch, backend) === row.id)) {
          removeApiKey(this.#module, backend, this.#dirOf(backend), row.id, this.#debug, { scope: this.#scope });
        }
      }
      const effectiveKey = isGateway ? gw.token : key;
      const url = isGateway
        ? (backend === 'codex' ? gw.v1Url : gw.rootUrl)
        : (backend === 'acp:agy' ? channel.endpoints.gemini : (channel.endpoints[ROUTE[backend]] || OFFICIAL_BASE[ROUTE[backend]]));
      putApiKey(this.#module, backend, this.#dirOf(backend), {
        id: targetId,
        name: channel.name,
        key: effectiveKey,
        url,
        model: primaryModelOf(channel),
        models: channel.models,
        modelSlots: channel.modelSlots,
        headers: channel.headers,
        extraEnv: channel.extraEnv,
        gateway: isGateway,
      }, this.#debug, { scope: this.#scope });
      return;
    }

    if (backend === 'acp:pi') {
      const route = piRoute(channel, offers, natives.auth);
      if (route === 'endpoint') {
        const protocol = Object.keys(PI_APIS).find(each => channel.endpoints[each] !== undefined) ?? 'openai';
        const modelsList = channel.models.length > 0 ? channel.models : (channel.modelSlots?.default ? [channel.modelSlots.default] : []);
        const url = isGateway
          ? (protocol === 'anthropic' ? gw.rootUrl : protocol === 'gemini' ? `${gw.rootUrl}/v1beta` : gw.v1Url)
          : (channel.endpoints[protocol] || OFFICIAL_BASE[protocol]);
        putPiEndpoint({
          id: nativeId(channel, backend),
          name: channel.name,
          // Gateway mode never writes the real upstream API key into models.json.
          key: isGateway ? gw.token : key,
          url,
          api: PI_APIS[protocol],
          models: modelsList,
        });
      } else {
        const hadOAuth = piHasOAuth(natives.auth, channel.piProvider);
        const backupOpts = { tokens: this.#tokens, scope: this.#scope };
        if (hadOAuth) backupPiOAuth(this.#dirOf('acp:pi'), channel.piProvider, natives.auth[channel.piProvider], backupOpts);
        const ok = await this.#login.piApiKey(channel.piProvider, piKey(key));
        if (!ok) {
          if (hadOAuth) restorePiOAuth(this.#dirOf('acp:pi'), channel.piProvider, backupOpts);
          throw new AgentError('channel-unfit', `pi's ${channel.piProvider} sign-in asks for more than a key`);
        }
      }
      return;
    }

    if (isAcpBound(backend)) {
      store.bindings[backend] = channel.id;
      this.#writeStore(store);
      syncAcpChannelFiles(this.#dataRoot, backend, channel, { gatewayEndpoint: gw });
    }
  }

  /** Takes the channel out of the agent's store: native row, pi provider/endpoint, or ACP binding. */
  async #unapply(backend, channel, key, natives, store) {
    if (isNativeBacked(backend)) {
      const id = nativeId(channel, backend);
      if (natives.rows[backend]?.keys.some(row => row.id === id)) {
        removeApiKey(this.#module, backend, this.#dirOf(backend), id, this.#debug, { scope: this.#scope });
      }
      return;
    }
    if (backend === 'acp:pi') {
      const id = nativeId(channel, backend);
      if (natives.rows[backend]?.keys.some(row => row.id === id)) {
        removeApiKey(this.#module, backend, this.#dirOf(backend), id, this.#debug, { scope: this.#scope });
      }
      if (piSignedIn(channel, key, natives.auth)) {
        await this.#login.auth('acp:pi', 'logout', undefined, false, undefined, channel.piProvider);
        restorePiOAuth(this.#dirOf('acp:pi'), channel.piProvider, { tokens: this.#tokens, scope: this.#scope });
      }
      return;
    }
    if (isAcpBound(backend) && store.bindings[backend] === channel.id) {
      delete store.bindings[backend];
      this.#writeStore(store);
      syncAcpChannelFiles(this.#dataRoot, backend, null);
    }
  }

  /** Creates a channel, or edits one and applies it again wherever it is used. */
  async save(raw, { targetIds = CHANNEL_TARGETS, ensureGateway } = {}) {
    const { key, fields } = fieldsOf(this.#module, raw);
    const store = this.#readStore();
    const { channels } = store;
    if (channels.some(channel => channel.id !== raw.channelId && channel.name.toLowerCase() === fields.name.toLowerCase())) {
      throw bad('another channel has this name');
    }
    if (raw.channelId === undefined) {
      if (key === undefined) throw bad('a new channel needs its key');
      const channel = { id: unique(this.#module.channelProfileSlug(fields.name), channels.map(each => each.id), '-'), ...fields };
      this.#storeKey(channel.id, key);
      store.channels = [...channels, channel];
      this.#writeStore(store);
      return this.#answer(channel, targetIds);
    }
    const before = this.#find(channels, raw.channelId);
    const natives = this.#natives(store.bindings);
    const oldKey = this.#key(before);
    const allTargets = [...new Set([...targetIds, ...Object.keys(store.bindings)])];
    const used = usesOf(before, oldKey, natives, allTargets);
    const after = {
      id: before.id,
      ...fields,
      ...(before.native === undefined ? {} : { native: before.native }),
      ...(before.dsh === undefined ? {} : { dsh: before.dsh }),
    };
    if (key !== undefined) this.#storeKey(after.id, key);
    store.channels = channels.map(channel => (channel === before ? after : channel));
    this.#writeStore(store);
    const offers = await this.#offers([after]);
    const fits = fitsOf(after, offers, allTargets, natives.auth);
    for (const backend of used) {
      if (backend === 'acp:pi' || !fits.includes(backend)) {
        await this.#unapply(backend, before, oldKey, natives, store);
      }
      if (fits.includes(backend)) {
        await this.#apply(backend, after, key ?? oldKey, offers, this.#natives(store.bindings), store, { ensureGateway });
      }
    }
    return this.#answer(after, targetIds);
  }

  async use(id, backend, on, { targetIds = CHANNEL_TARGETS, ensureGateway } = {}) {
    if (!targetIds.includes(backend)) throw bad(`backend must be one of ${targetIds.join(', ')}`);
    const store = this.#readStore();
    const natives = this.#natives(store.bindings);
    if (id === null) {
      // Return this backend to official OAuth / CLI default environment.
      for (const ch of store.channels) {
        const key = this.#key(ch);
        if (usesOf(ch, key, natives, [backend]).includes(backend)) {
          await this.#unapply(backend, ch, key, natives, store);
        }
      }
      if (isNativeBacked(backend)) {
        deactivateApiKey(this.#module, backend, this.#dirOf(backend), this.#debug);
      } else if (isAcpBound(backend)) {
        delete store.bindings[backend];
        this.#writeStore(store);
        syncAcpChannelFiles(this.#dataRoot, backend, null);
      }
      return { channel: null };
    }
    const channel = this.#find(store.channels, id);
    if (on) {
      const key = this.#key(channel);
      if (typeof key !== 'string' || !key) {
        throw new AgentError('missing-key', 'this channel has no saved API key on this host; save a key first');
      }
      // Adopt unadopted native rows before switching a one-route backend so nothing is lost.
      if (isNativeBacked(backend)) this.#adopt(store, natives);
      const offers = await this.#offers([channel]);
      if (!fitsOf(channel, offers, targetIds, natives.auth).includes(backend)) {
        throw new AgentError('channel-unfit', `${backend} cannot use this channel`);
      }
      await this.#apply(backend, channel, key, offers, natives, store, { ensureGateway });
    } else {
      await this.#unapply(backend, channel, this.#key(channel), natives, store);
    }
    return this.#answer(channel, targetIds);
  }

  async remove(id, { targetIds = CHANNEL_TARGETS } = {}) {
    const store = this.#readStore();
    const channel = this.#find(store.channels, id);
    const key = this.#key(channel);
    const natives = this.#natives(store.bindings);
    const allTargets = [...new Set([...targetIds, ...Object.keys(store.bindings)])];
    for (const backend of allTargets) await this.#unapply(backend, channel, key, natives, store);
    store.channels = store.channels.filter(each => each !== channel).map(each => {
      if (!each.fallbackIds?.includes(id)) return each;
      const next = each.fallbackIds.filter(fb => fb !== id);
      if (next.length > 0) return { ...each, fallbackIds: next };
      const { fallbackIds: _dropped, ...rest } = each;
      return rest;
    });
    for (const [backend, boundId] of Object.entries(store.bindings)) {
      if (boundId === id) {
        delete store.bindings[backend];
        syncAcpChannelFiles(this.#dataRoot, backend, null);
      }
    }
    this.#writeStore(store);
    const hadScoped = this.#tokens.read(this.#scopedRef(id)) !== undefined;
    this.#tokens.erase(this.#scopedRef(id));
    if (!hadScoped) this.#tokens.erase(this.#legacyRef(id));
    return {};
  }

  /** Which of the DSH engine's routes the App also gave this channel to; the engine keeps the route. */
  async dsh(id, route, { targetIds = CHANNEL_TARGETS } = {}) {
    const store = this.#readStore();
    const channel = this.#find(store.channels, id);
    if (route === null) delete channel.dsh;
    else channel.dsh = route;
    this.#writeStore(store);
    return this.#answer(channel, targetIds);
  }
}
