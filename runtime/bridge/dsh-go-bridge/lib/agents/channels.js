// Model channels: an API key entered once on the host and handed to every
// coding agent that can use it. The registry, model-channels.json in the
// hub's data root, keeps each channel's name, its address per protocol, its
// model ids and, for pi, the built-in provider it names; the key lives in the
// DSH credential store. Using a channel writes the agent's own store through
// api-keys.js and pi's own sign-in, and those stores are the only record of
// which agents use it: Claude Code, Codex and agy run on their active key,
// pi on every endpoint and provider key it holds.
//
// A native row the registry does not know (a key saved by an older App, or
// by hand) becomes a channel when channels are listed; rows of the same
// service and key under several agents become one. A channel remembers the
// native ids of such rows when they differ from its own.
import { readFileSync } from 'node:fs';
import { AgentError } from './errors.js';
import {
  apiKeyRows, checkedKey, checkedUrl, piFile, piKey, putApiKey, putPiEndpoint, readPiJson, removeApiKey, storeFailed, writeJson,
} from './api-keys.js';

const ONE_ROUTE = ['claude', 'codex', 'acp:agy'];
export const CHANNEL_TARGETS = [...ONE_ROUTE, 'acp:pi'];
// The address each one-route agent runs on; agy only on Google's own.
const ROUTE = { claude: 'anthropic', codex: 'responses', 'acp:agy': 'gemini' };
// pi's protocol per address, in the order a custom endpoint prefers them.
const PI_APIS = { openai: 'openai-completions', anthropic: 'anthropic-messages', responses: 'openai-responses', gemini: 'google-generative-ai' };
const PROTOCOL_OF = Object.fromEntries(Object.entries(PI_APIS).map(([protocol, api]) => [api, protocol]));
const PROTOCOLS = ['anthropic', 'openai', 'responses', 'gemini'];
// An empty Gemini address is Google's own, where pi's google provider points.
const GOOGLE = 'https://generativelanguage.googleapis.com/v1beta';

const bad = message => new AgentError('bad-request', message);
const text = (value, max) => (typeof value === 'string' && value.trim() && value.length <= max ? value.trim() : undefined);
const isObject = value => typeof value === 'object' && value !== null && !Array.isArray(value);
const nativeId = (channel, backend) => channel.native?.[backend] ?? channel.id;
const hostOf = address => (address === '' ? new URL(GOOGLE).host : URL.canParse(address) ? new URL(address).host : address);
const unique = (wanted, taken, separator) => {
  let value = wanted;
  for (let n = 2; taken.some(each => each.toLowerCase() === value.toLowerCase()); n += 1) value = `${wanted}${separator}${n}`;
  return value;
};

/** How pi takes the channel: its own provider's key login, a custom endpoint, or not at all. `offers` unknown trusts the provider. */
function piRoute(channel, offers) {
  if (channel.piProvider !== undefined && offers?.has(channel.piProvider) !== false) return 'provider';
  return Object.keys(channel.endpoints).length > 0 && channel.models.length > 0 ? 'endpoint' : undefined;
}

const fitsOf = (channel, offers) => [
  ...ONE_ROUTE.filter(backend => (backend === 'acp:agy' ? channel.endpoints.gemini === '' : channel.endpoints[ROUTE[backend]] !== undefined)),
  ...(piRoute(channel, offers) ? ['acp:pi'] : []),
];

const piSignedIn = (channel, key, auth) => channel.piProvider !== undefined
  && auth[channel.piProvider]?.type === 'api_key' && auth[channel.piProvider].key === piKey(key);

const usesOf = (channel, key, { rows, auth }) => CHANNEL_TARGETS.filter(backend => (backend === 'acp:pi'
  ? rows[backend].keys.some(row => row.id === nativeId(channel, backend)) || piSignedIn(channel, key, auth)
  : rows[backend].active === nativeId(channel, backend)));

/** The addresses the App sent, checked; an empty Gemini address stays empty. */
function endpointsOf(module, endpoints) {
  if (!isObject(endpoints) || Object.entries(endpoints).some(([protocol, address]) => !PROTOCOLS.includes(protocol)
    || typeof address !== 'string' || address.length > 2048)) {
    throw bad(`endpoints maps ${PROTOCOLS.join(', ')} to an address`);
  }
  return Object.fromEntries(PROTOCOLS.filter(protocol => endpoints[protocol] !== undefined).map(protocol => [protocol,
    protocol === 'gemini' && !endpoints.gemini.trim() ? '' : checkedUrl(module, endpoints[protocol]).replace(/\/$/, '')]));
}

/** The key as typed: absent is undefined, empty is refused. */
function keyOf(raw) {
  const key = raw.key === undefined ? undefined : text(raw.key, 8192);
  if (raw.key !== undefined && key === undefined) throw bad('key must not be empty');
  return key && checkedKey(key);
}

// Where each protocol lists its models and how it takes the key, in the
// order the addresses are asked. Anthropic's own takes x-api-key; services
// that speak its protocol often take a bearer instead.
const bearer = key => ({ authorization: `Bearer ${key}` });
const MODEL_LISTS = {
  openai: (base, key) => [`${base}/models`, [bearer(key)]],
  responses: (base, key) => [`${base}/models`, [bearer(key)]],
  anthropic: (base, key) => [`${base}${base.endsWith('/v1') ? '' : '/v1'}/models?limit=1000`,
    [{ 'x-api-key': key, 'anthropic-version': '2023-06-01' }, bearer(key)]],
  gemini: (base, key) => [`${base || GOOGLE}/models?pageSize=1000`, [{ 'x-goog-api-key': key }]],
};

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
export async function listChannelModels({ endpoints, key }, { timeoutMs = 15_000 } = {}) {
  let failure;
  for (const protocol of Object.keys(MODEL_LISTS).filter(each => endpoints[each] !== undefined)) {
    const [url, auths] = MODEL_LISTS[protocol](endpoints[protocol], key);
    for (const headers of auths) {
      try {
        const response = await fetch(url, { headers, redirect: 'manual', signal: AbortSignal.timeout(timeoutMs) });
        if (!response.ok) {
          failure ??= `HTTP ${response.status}`;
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
  return {
    key: keyOf(raw),
    fields: {
      name,
      endpoints: endpointsOf(module, raw.endpoints),
      models: [...new Set(models.map(model => model.trim()))],
      ...(piProvider === undefined ? {} : { piProvider }),
    },
  };
}

export class ModelChannels {
  #module;
  #file;
  #dirOf;
  #debug;
  #login;
  #tokens;

  /** `login`: the hub's AgentLogin, which signs pi in. */
  constructor({ module, file, dirOf, debug, login }) {
    this.#module = module;
    this.#file = file;
    this.#dirOf = dirOf;
    this.#debug = debug;
    this.#login = login;
    this.#tokens = module.fileChannelTokens(undefined, debug);
  }

  #read() {
    try {
      return JSON.parse(readFileSync(this.#file, 'utf8')).channels;
    } catch (error) {
      if (error.code === 'ENOENT') return [];
      throw storeFailed();
    }
  }

  #write(channels) { writeJson(this.#file, { channels }); }

  #ref(id) { return this.#module.channelTokenRef(`dsh-go-channel-${id}`); }

  #key(channel) { return this.#tokens.read(this.#ref(channel.id)); }

  #storeKey(id, key) {
    this.#tokens.write(this.#ref(id), key);
    if (this.#tokens.read(this.#ref(id)) !== key) throw storeFailed();
  }

  /** What the agents' own stores hold now: their key rows, and pi's credentials. */
  #natives() {
    return {
      rows: Object.fromEntries(CHANNEL_TARGETS.map(backend => [backend, apiKeyRows(this.#module, backend, this.#dirOf(backend), this.#debug)])),
      auth: readPiJson(piFile('auth.json')),
    };
  }

  /** Asks pi which providers take a key only when a channel names one. */
  #offers(channels) {
    return channels.some(channel => channel.piProvider !== undefined) ? this.#login.piKeyProviders() : undefined;
  }

  #find(channels, id) {
    const channel = channels.find(each => each.id === id);
    if (channel === undefined) throw new AgentError('unknown-channel', 'no such channel on this host');
    return channel;
  }

  #view(channel, natives, offers) {
    const key = this.#key(channel);
    return {
      id: channel.id, name: channel.name, endpoints: channel.endpoints, models: channel.models, keyTail: (key ?? '').slice(-4),
      ...(channel.piProvider === undefined ? {} : { piProvider: channel.piProvider }),
      ...(channel.dsh === undefined ? {} : { dsh: channel.dsh }),
      fits: fitsOf(channel, offers),
      uses: usesOf(channel, key, natives),
    };
  }

  async #answer(channel) {
    return { channel: this.#view(channel, this.#natives(), await this.#offers([channel])) };
  }

  /** Native rows no channel derives become channels, or join one of the same service and key. */
  #adopt(natives) {
    const channels = this.#read();
    let changed = false;
    for (const backend of CHANNEL_TARGETS) {
      const { keys } = natives.rows[backend];
      for (const row of keys) {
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
    if (changed) this.#write(channels);
    return channels;
  }

  /** What to ask for a model list: the addresses as sent, with the key typed or else the saved channel's. */
  modelSource(raw) {
    const endpoints = endpointsOf(this.#module, raw.endpoints);
    const key = keyOf(raw) ?? (raw.channelId === undefined ? undefined : this.#key(this.#find(this.#read(), raw.channelId)));
    if (!key) throw bad('listing models needs the key');
    return { endpoints, key };
  }

  async list() {
    const natives = this.#natives();
    const channels = this.#adopt(natives);
    const offers = await this.#offers(channels);
    return channels.map(channel => this.#view(channel, natives, offers));
  }

  async #apply(backend, channel, key, offers) {
    if (backend !== 'acp:pi') {
      putApiKey(this.#module, backend, this.#dirOf(backend), {
        id: nativeId(channel, backend), name: channel.name, key, url: channel.endpoints[ROUTE[backend]], model: channel.models[0],
      }, this.#debug);
    } else if (piRoute(channel, offers) === 'endpoint') {
      const protocol = Object.keys(PI_APIS).find(each => channel.endpoints[each] !== undefined);
      putPiEndpoint({
        id: nativeId(channel, backend), name: channel.name, key, url: channel.endpoints[protocol] || GOOGLE, api: PI_APIS[protocol], models: channel.models,
      });
    } else if (!await this.#login.piApiKey(channel.piProvider, piKey(key))) {
      throw new AgentError('channel-unfit', `pi's ${channel.piProvider} sign-in asks for more than a key`);
    }
  }

  /** Takes the channel out of the agent's store: its key row, and for pi also its provider key. */
  async #unapply(backend, channel, key, natives) {
    const id = nativeId(channel, backend);
    if (natives.rows[backend].keys.some(row => row.id === id)) removeApiKey(this.#module, backend, this.#dirOf(backend), id, this.#debug);
    if (backend === 'acp:pi' && piSignedIn(channel, key, natives.auth)) {
      await this.#login.auth('acp:pi', 'logout', undefined, false, undefined, channel.piProvider);
    }
  }

  /** Creates a channel, or edits one and applies it again wherever it is used. */
  async save(raw) {
    const { key, fields } = fieldsOf(this.#module, raw);
    const channels = this.#read();
    if (channels.some(channel => channel.id !== raw.channelId && channel.name.toLowerCase() === fields.name.toLowerCase())) {
      throw bad('another channel has this name');
    }
    if (raw.channelId === undefined) {
      if (key === undefined) throw bad('a new channel needs its key');
      const channel = { id: unique(this.#module.channelProfileSlug(fields.name), channels.map(each => each.id), '-'), ...fields };
      this.#storeKey(channel.id, key);
      this.#write([...channels, channel]);
      return this.#answer(channel);
    }
    const before = this.#find(channels, raw.channelId);
    const natives = this.#natives();
    const oldKey = this.#key(before);
    const used = usesOf(before, oldKey, natives);
    const after = {
      id: before.id, ...fields,
      ...(before.native === undefined ? {} : { native: before.native }), ...(before.dsh === undefined ? {} : { dsh: before.dsh }),
    };
    if (key !== undefined) this.#storeKey(after.id, key);
    this.#write(channels.map(channel => (channel === before ? after : channel)));
    const offers = await this.#offers([after]);
    const fits = fitsOf(after, offers);
    for (const backend of used) {
      // pi may have taken it another way: the provider, or the endpoint, it no longer names.
      if (backend === 'acp:pi' || !fits.includes(backend)) await this.#unapply(backend, before, oldKey, natives);
      if (fits.includes(backend)) await this.#apply(backend, after, key ?? oldKey, offers);
    }
    return this.#answer(after);
  }

  async use(id, backend, on) {
    if (!CHANNEL_TARGETS.includes(backend)) throw bad(`backend must be one of ${CHANNEL_TARGETS.join(', ')}`);
    const channel = this.#find(this.#read(), id);
    if (on) {
      const offers = await this.#offers([channel]);
      if (!fitsOf(channel, offers).includes(backend)) throw new AgentError('channel-unfit', `${backend} cannot use this channel`);
      await this.#apply(backend, channel, this.#key(channel), offers);
    } else await this.#unapply(backend, channel, this.#key(channel), this.#natives());
    return this.#answer(channel);
  }

  async remove(id) {
    const channels = this.#read();
    const channel = this.#find(channels, id);
    const key = this.#key(channel);
    const natives = this.#natives();
    for (const backend of CHANNEL_TARGETS) await this.#unapply(backend, channel, key, natives);
    this.#write(channels.filter(each => each !== channel));
    this.#tokens.erase(this.#ref(id));
    return {};
  }

  /** Which of the DSH engine's routes the App also gave this channel to; the engine keeps the route. */
  async dsh(id, route) {
    const channels = this.#read();
    const channel = this.#find(channels, id);
    if (route === null) delete channel.dsh;
    else channel.dsh = route;
    this.#write(channels);
    return this.#answer(channel);
  }
}
