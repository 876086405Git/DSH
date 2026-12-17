// Non-invasive per-ACP-backend channel injection:
// - Dynamic `spec.env` Proxy so `createAcpBackend` reads the active channel
//   at spawn time without mutating user OAuth files, and can unset conflicting
//   parent environment variables via `undefined` values.
// - Isolated channel homes under `<dataRoot>/channel-homes/<slug>/` (0700)
//   for CLI config files (`acp:gemini`, `acp:opencode`).
// - Non-enumerable `env` getter for `acp:custom-*` so `Object.keys(spec)` stays
//   strictly `['args', 'command', 'key', 'label']`.
import { createHash } from 'node:crypto';
import { mkdirSync, rmSync } from 'node:fs';
import { join } from 'node:path';
import { writeJson } from './api-keys.js';

const GOOGLE_GEMINI_DEFAULT = 'https://generativelanguage.googleapis.com/v1beta';
const OPENAI_DEFAULT = 'https://api.openai.com/v1';
const ANTHROPIC_DEFAULT = 'https://api.anthropic.com';
const OPENCODE_PROTOCOLS = ['openai', 'anthropic', 'gemini', 'responses'];

const BUILTIN_SLUGS = {
  claude: 'claude',
  codex: 'codex',
  'acp:agy': 'agy',
  'acp:pi': 'pi',
  'acp:gemini': 'gemini',
  'acp:opencode': 'opencode',
  'acp:qwen': 'qwen',
};

/** Deterministic short slug (<16 chars), matching gateway.js's `backendSlugFor`. */
export function channelHomeSlug(backendId) {
  return BUILTIN_SLUGS[backendId] ?? `c-${createHash('sha256').update(String(backendId)).digest('hex').slice(0, 8)}`;
}

/**
 * Wraps a dynamic resolver in a Proxy compatible with `{ ...process.env, ...spec.env }`.
 * A key whose resolved value is `undefined` stays enumerable so object spread
 * writes `undefined` over any inherited parent value, which `child_process.spawn`
 * omits from the child environment.
 */
export function createDynamicEnv(resolver, baseEnv = undefined) {
  const snapshot = () => {
    const resolved = resolver() ?? {};
    return baseEnv ? { ...baseEnv, ...resolved } : resolved;
  };
  return new Proxy({}, {
    ownKeys() {
      return Reflect.ownKeys(snapshot());
    },
    getOwnPropertyDescriptor(_target, prop) {
      const current = snapshot();
      if (!Object.hasOwn(current, prop)) return undefined;
      return { configurable: true, enumerable: true, writable: true, value: current[prop] };
    },
    get(_target, prop) {
      return snapshot()[prop];
    },
    has(_target, prop) {
      return Object.hasOwn(snapshot(), prop);
    },
  });
}

/** Attaches a non-enumerable `env` property onto a custom ACP spec. */
export function attachCustomAcpEnv(spec, resolver) {
  const wrapped = { ...spec };
  const proxy = createDynamicEnv(resolver);
  Object.defineProperty(wrapped, 'env', {
    enumerable: false,
    configurable: true,
    get() { return proxy; },
  });
  return wrapped;
}

/** Wraps a built-in ACP preset spec with dynamic `env` (and dynamic `args` for `acp:qwen`). */
export function attachPresetAcpChannel(spec, { resolveEnv, resolveArgs } = {}) {
  const wrapped = { ...spec };
  if (resolveEnv) {
    wrapped.env = createDynamicEnv(resolveEnv, spec.env);
  }
  if (resolveArgs) {
    const baseArgs = [...(spec.args ?? [])];
    Object.defineProperty(wrapped, 'args', {
      enumerable: true,
      configurable: true,
      get() { return resolveArgs(baseArgs); },
    });
  }
  return wrapped;
}

export function channelHomeDir(dataRoot, backendId) {
  return join(dataRoot, 'channel-homes', channelHomeSlug(backendId));
}

export function cleanChannelHome(dataRoot, backendId) {
  try {
    rmSync(channelHomeDir(dataRoot, backendId), { recursive: true, force: true });
  } catch { /* best-effort cleanup */ }
}

function primaryModelOf(channel) {
  return channel.modelSlots?.default || channel.models?.[0];
}

function ensureGeminiHome(dataRoot) {
  const dir = channelHomeDir(dataRoot, 'acp:gemini');
  mkdirSync(join(dir, '.gemini'), { recursive: true, mode: 0o700 });
  writeJson(join(dir, '.gemini', 'settings.json'), {
    security: { auth: { selectedType: 'gemini-api-key' } },
  });
  return dir;
}

function opencodeDirectTarget(channel) {
  const protocol = OPENCODE_PROTOCOLS.find(each => channel.endpoints?.[each] !== undefined);
  if (protocol === undefined) return undefined;
  const rawUrl = channel.endpoints[protocol];
  if (protocol === 'anthropic') {
    const base = rawUrl || ANTHROPIC_DEFAULT;
    return { npm: '@ai-sdk/anthropic', baseURL: base.endsWith('/v1') ? base : `${base}/v1` };
  }
  if (protocol === 'gemini') {
    return { npm: '@ai-sdk/google', baseURL: rawUrl || GOOGLE_GEMINI_DEFAULT };
  }
  return { npm: '@ai-sdk/openai-compatible', baseURL: rawUrl || OPENAI_DEFAULT };
}

function ensureOpenCodeConfig(dataRoot, channel, gatewayEndpoint) {
  const dir = channelHomeDir(dataRoot, 'acp:opencode');
  mkdirSync(dir, { recursive: true, mode: 0o700 });
  const providerId = `dsh-go-${channel.id}`;
  const isGateway = Boolean(gatewayEndpoint);
  const target = isGateway
    ? { npm: '@ai-sdk/openai-compatible', baseURL: gatewayEndpoint.v1Url }
    : opencodeDirectTarget(channel);
  if (!target) return undefined;
  const primaryModel = primaryModelOf(channel);
  const modelList = channel.models?.length ? channel.models : (primaryModel ? [primaryModel] : []);
  const models = Object.fromEntries(modelList.map(id => [id, { name: id }]));
  const options = {
    baseURL: target.baseURL,
    // Keep the credential in child env rather than plaintext on disk.
    apiKey: '{env:DSH_GO_OPENCODE_API_KEY}',
    ...(!isGateway && channel.headers && Object.keys(channel.headers).length > 0 ? { headers: channel.headers } : {}),
  };
  const config = {
    $schema: 'https://opencode.ai/config.json',
    provider: {
      [providerId]: {
        npm: target.npm,
        name: channel.name,
        options,
        models,
      },
    },
    ...(primaryModel ? { model: `${providerId}/${primaryModel}` } : {}),
  };
  const file = join(dir, 'opencode.json');
  writeJson(file, config);
  return file;
}

/** Prepares/refreshes any isolated on-disk config needed by an ACP backend channel binding. */
export function syncAcpChannelFiles(dataRoot, backendId, channel, { gatewayEndpoint } = {}) {
  if (!channel) {
    if (backendId === 'acp:gemini' || backendId === 'acp:opencode') cleanChannelHome(dataRoot, backendId);
    return;
  }
  // Never rewrite isolated configs into direct mode while a gateway channel awaits gateway startup.
  if (channel.transport === 'gateway' && !gatewayEndpoint) return;
  if (backendId === 'acp:gemini') ensureGeminiHome(dataRoot);
  else if (backendId === 'acp:opencode') ensureOpenCodeConfig(dataRoot, channel, gatewayEndpoint);
}

/** Resolves dynamic spawn `args` for `acp:qwen` without touching user `~/.qwen/settings.json`. */
export function resolveQwenArgs(baseArgs, channel) {
  if (!channel) return [...baseArgs];
  const args = [...baseArgs];
  if (!args.includes('--auth-type')) args.push('--auth-type', 'openai');
  const model = primaryModelOf(channel);
  if (model && !args.includes('--model')) args.push('--model', model);
  return args;
}

/**
 * Resolves the child environment overrides for a bound ACP backend.
 * Returns `{}` when no channel is active so the CLI uses its own OAuth/env.
 * Never falls back to direct mode (or injects a real upstream key) when a
 * gateway-mode channel has no running gateway endpoint yet.
 */
export function resolveAcpChannelEnv({ dataRoot, backendId, channel, key, gatewayEndpoint }) {
  if (!channel) return {};
  const isGateway = Boolean(gatewayEndpoint);
  if (channel.transport === 'gateway' && !isGateway) return {};
  const effectiveKey = isGateway ? gatewayEndpoint.token : key;
  if (!effectiveKey) return {};
  const primaryModel = primaryModelOf(channel);
  const extra = channel.extraEnv ?? {};

  if (backendId === 'acp:agy') {
    const baseUrl = isGateway ? gatewayEndpoint.rootUrl : (channel.endpoints?.gemini || undefined);
    return {
      ...extra,
      GEMINI_API_KEY: effectiveKey,
      ...(baseUrl ? { GOOGLE_GEMINI_BASE_URL: baseUrl } : {}),
    };
  }

  if (backendId === 'acp:gemini') {
    const home = ensureGeminiHome(dataRoot);
    const baseUrl = isGateway ? gatewayEndpoint.rootUrl : (channel.endpoints?.gemini || undefined);
    return {
      // Unset conflicting Google auth env vars before applying channel settings.
      GOOGLE_API_KEY: undefined,
      GOOGLE_GENAI_USE_VERTEXAI: undefined,
      GOOGLE_GEMINI_BASE_URL: baseUrl,
      ...extra,
      GEMINI_CLI_HOME: home,
      GEMINI_API_KEY: effectiveKey,
      ...(primaryModel ? { GEMINI_MODEL: primaryModel } : {}),
    };
  }

  if (backendId === 'acp:opencode') {
    const configFile = ensureOpenCodeConfig(dataRoot, channel, gatewayEndpoint);
    if (!configFile) return {};
    return {
      ...extra,
      OPENCODE_CONFIG: configFile,
      DSH_GO_OPENCODE_API_KEY: effectiveKey,
    };
  }

  if (backendId === 'acp:qwen') {
    const baseUrl = isGateway ? gatewayEndpoint.v1Url : (channel.endpoints?.openai || OPENAI_DEFAULT);
    return {
      ...extra,
      OPENAI_BASE_URL: baseUrl,
      OPENAI_API_KEY: effectiveKey,
      ...(primaryModel ? { OPENAI_MODEL: primaryModel, QWEN_MODEL: primaryModel } : {}),
    };
  }

  if (backendId.startsWith('acp:custom-')) {
    if (isGateway) {
      return {
        OPENAI_BASE_URL: gatewayEndpoint.v1Url,
        OPENAI_API_KEY: effectiveKey,
        ANTHROPIC_BASE_URL: gatewayEndpoint.rootUrl,
        ANTHROPIC_AUTH_TOKEN: effectiveKey,
        ANTHROPIC_API_KEY: effectiveKey,
        GEMINI_API_KEY: effectiveKey,
        GOOGLE_GEMINI_BASE_URL: gatewayEndpoint.rootUrl,
        ...(primaryModel ? { OPENAI_MODEL: primaryModel, ANTHROPIC_MODEL: primaryModel, GEMINI_MODEL: primaryModel } : {}),
        ...extra,
      };
    }
    const env = {};
    const endpoints = channel.endpoints ?? {};
    if (endpoints.openai !== undefined || endpoints.responses !== undefined) {
      env.OPENAI_BASE_URL = endpoints.openai || endpoints.responses || OPENAI_DEFAULT;
      env.OPENAI_API_KEY = effectiveKey;
      if (primaryModel) env.OPENAI_MODEL = primaryModel;
    }
    if (endpoints.anthropic !== undefined) {
      env.ANTHROPIC_BASE_URL = endpoints.anthropic || ANTHROPIC_DEFAULT;
      if (channel.authHeader === 'x-api-key') {
        env.ANTHROPIC_API_KEY = effectiveKey;
        env.ANTHROPIC_AUTH_TOKEN = undefined;
      } else {
        env.ANTHROPIC_AUTH_TOKEN = effectiveKey;
        env.ANTHROPIC_API_KEY = undefined;
      }
      if (primaryModel) env.ANTHROPIC_MODEL = primaryModel;
    }
    if (endpoints.gemini !== undefined) {
      env.GEMINI_API_KEY = effectiveKey;
      if (endpoints.gemini) env.GOOGLE_GEMINI_BASE_URL = endpoints.gemini;
      if (primaryModel) env.GEMINI_MODEL = primaryModel;
    }
    return { ...env, ...extra };
  }

  return {};
}
