// Local loopback HTTP gateway for model channels:
// - Authenticates every request with a per-instance random hex loopback token (timingSafeEqual).
// - Routes /gw/<slug>/* across Anthropic Messages, OpenAI Responses, OpenAI Chat, and Gemini.
// - Fast-path zero-copy passthrough when inbound and upstream share the same protocol.
// - Bidirectional Canonical IR translation + SSE streaming when protocols differ.
// - Magpie-style First-Byte Commit Gate & bounded failover with per-candidate cooldowns.
import { createHash, randomBytes, timingSafeEqual } from 'node:crypto';
import { createServer } from 'node:http';
import {
  TranslateError,
  createLruCache,
  createStreamTranslator,
  estimateAnthropicInputTokens,
  translateRequest,
  translateResponse,
} from './gateway-translate.js';

const MAX_BODY_BYTES = 32 * 1024 * 1024;
const DEFAULT_TTFB_TIMEOUT_MS = 25_000;
const MAX_FAILOVER_ATTEMPTS = 3;
const MAX_COOLDOWN_MS = 5 * 60 * 1000;
const BASE_COOLDOWN_MS = 15_000;
const AUTH_COOLDOWN_MS = 3 * 60 * 1000;
const QUOTA_400_COOLDOWN_MS = 60_000;

const KNOWN_SLUGS = {
  claude: 'claude',
  codex: 'codex',
  'acp:agy': 'agy',
  'acp:pi': 'pi',
  'acp:gemini': 'gemini',
  'acp:opencode': 'opencode',
  'acp:qwen': 'qwen',
};

const OFFICIAL_DEFAULTS = {
  anthropic: 'https://api.anthropic.com',
  openai: 'https://api.openai.com/v1',
  responses: 'https://api.openai.com/v1',
  gemini: 'https://generativelanguage.googleapis.com',
};

const FALLBACK_PROTOCOL_ORDER = {
  responses: ['openai', 'anthropic', 'gemini'],
  openai: ['responses', 'anthropic', 'gemini'],
  anthropic: ['openai', 'responses', 'gemini'],
  gemini: ['openai', 'anthropic', 'responses'],
};

const HOP_BY_HOP_HEADERS = new Set([
  'connection', 'keep-alive', 'proxy-authenticate', 'proxy-authorization',
  'te', 'trailer', 'transfer-encoding', 'upgrade', 'host', 'content-length',
  'accept-encoding',
]);

const RETRYABLE_STATUSES = new Set([401, 403, 408, 429, 500, 502, 503, 504, 529]);

const NON_RETRYABLE_400_RE = /context_length_exceeded|maximum context length|prompt is too long|too many tokens|invalid_request_error.*schema|json schema|content_policy|safety|blocked|previous_response_not_found/i;
const RETRYABLE_400_RE = /insufficient_quota|quota exceeded|exceeded your current quota|insufficient[ _-]?balance|balance is not enough|out of credits|credit balance|billing|rate[ _-]?limit|concurrency limit|too many concurrent|model_not_found|model .* (?:deprecated|decommissioned|not available|does not exist)|余额不足|额度耗尽|额度不足|并发超限|模型已下线/i;
const RETRYABLE_SSE_ERROR_RE = /rate[ _-]?limit|quota|overloaded|insufficient[ _-]?balance|temporarily unavailable|server_error|internal error|503|529|429/i;

/** Deterministic short lowercase slug (< 16 chars, safe for Codex validateCodexBaseUrl). */
export function backendSlugFor(backendId) {
  const key = String(backendId ?? '');
  if (Object.hasOwn(KNOWN_SLUGS, key)) return KNOWN_SLUGS[key];
  return `c-${createHash('sha256').update(key).digest('hex').slice(0, 8)}`;
}

function tokensEqual(presented, expected) {
  if (typeof presented !== 'string' || typeof expected !== 'string' || !expected) return false;
  const a = Buffer.from(presented, 'utf8');
  const b = Buffer.from(expected, 'utf8');
  if (a.length !== b.length) {
    timingSafeEqual(b, b);
    return false;
  }
  return timingSafeEqual(a, b);
}

function extractInboundToken(req, url) {
  const auth = req.headers.authorization;
  if (typeof auth === 'string') {
    const match = /^bearer\s+(.+)$/i.exec(auth.trim());
    if (match) return match[1].trim();
  }
  if (typeof req.headers['x-api-key'] === 'string' && req.headers['x-api-key'].trim()) {
    return req.headers['x-api-key'].trim();
  }
  if (typeof req.headers['x-goog-api-key'] === 'string' && req.headers['x-goog-api-key'].trim()) {
    return req.headers['x-goog-api-key'].trim();
  }
  const queryKey = url.searchParams.get('key');
  if (queryKey && queryKey.trim()) return queryKey.trim();
  return null;
}

function secretNeedlesOf(secrets) {
  const out = [];
  const seen = new Set();
  for (const secret of secrets) {
    if (typeof secret !== 'string' || secret.length < 4) continue;
    if (!seen.has(secret)) {
      seen.add(secret);
      out.push(secret);
    }
    const escaped = JSON.stringify(secret).slice(1, -1);
    if (escaped !== secret && !seen.has(escaped)) {
      seen.add(escaped);
      out.push(escaped);
    }
  }
  return out;
}

function redactSecrets(text, secrets) {
  let out = String(text ?? '');
  for (const needle of secretNeedlesOf(secrets)) {
    if (out.includes(needle)) out = out.split(needle).join('[REDACTED]');
  }
  return out;
}

function redactBuffer(buf, secrets) {
  const needles = secretNeedlesOf(secrets);
  if (needles.length === 0 || buf.length === 0) return buf;
  if (!needles.some(needle => buf.includes(needle))) return buf;
  return Buffer.from(redactSecrets(buf.toString('utf8'), needles), 'utf8');
}

function createStreamSecretRedactor(secrets) {
  const needles = secretNeedlesOf(secrets);
  const needleBufs = needles.map(needle => Buffer.from(needle, 'utf8'));
  let pending = Buffer.alloc(0);

  const suffixPrefixOverlap = buf => {
    let maxOverlap = 0;
    for (const needle of needleBufs) {
      const maxLen = Math.min(buf.length, needle.length - 1);
      for (let len = maxLen; len > maxOverlap; len -= 1) {
        if (buf.subarray(buf.length - len).equals(needle.subarray(0, len))) {
          maxOverlap = len;
          break;
        }
      }
    }
    return maxOverlap;
  };

  return {
    push(chunk) {
      if (needles.length === 0) return chunk;
      const raw = Buffer.isBuffer(chunk) ? chunk : Buffer.from(chunk);
      const combined = pending.length > 0 ? Buffer.concat([pending, raw]) : raw;
      pending = Buffer.alloc(0);
      const redacted = redactBuffer(combined, needles);
      const overlap = suffixPrefixOverlap(redacted);
      if (overlap > 0) {
        pending = Buffer.from(redacted.subarray(redacted.length - overlap));
        return redacted.subarray(0, redacted.length - overlap);
      }
      return redacted;
    },
    flush() {
      if (pending.length === 0) return Buffer.alloc(0);
      const tail = redactBuffer(pending, needles);
      pending = Buffer.alloc(0);
      return tail;
    },
  };
}

function normalizeBaseUrl(protocol, raw) {
  if (raw === undefined || raw === null) return null;
  const trimmed = String(raw).trim();
  if (trimmed === '') return OFFICIAL_DEFAULTS[protocol] ?? null;
  return trimmed.replace(/\/+$/, '');
}

function upstreamInferenceUrl(protocol, baseUrl, model, stream) {
  const base = normalizeBaseUrl(protocol, baseUrl);
  if (!base) return null;
  if (protocol === 'anthropic') {
    if (base.endsWith('/messages')) return base;
    return base.endsWith('/v1') ? `${base}/messages` : `${base}/v1/messages`;
  }
  if (protocol === 'responses') {
    return base.endsWith('/responses') ? base : `${base}/responses`;
  }
  if (protocol === 'openai') {
    return base.endsWith('/chat/completions') ? base : `${base}/chat/completions`;
  }
  if (protocol === 'gemini') {
    const root = /\/v1(?:beta)?$/i.test(base) ? base : `${base}/v1beta`;
    const action = stream ? 'streamGenerateContent?alt=sse' : 'generateContent';
    return `${root}/models/${encodeURIComponent(model || 'gemini-2.5-flash')}:${action}`;
  }
  return null;
}

function upstreamCountTokensUrl(baseUrl) {
  const base = normalizeBaseUrl('anthropic', baseUrl);
  if (!base) return null;
  if (base.endsWith('/messages/count_tokens')) return base;
  if (base.endsWith('/messages')) return `${base}/count_tokens`;
  return base.endsWith('/v1') ? `${base}/messages/count_tokens` : `${base}/v1/messages/count_tokens`;
}

function upstreamModelsUrl(protocol, baseUrl) {
  const base = normalizeBaseUrl(protocol, baseUrl);
  if (!base) return null;
  if (protocol === 'anthropic') {
    const clean = base.replace(/\/messages$/, '');
    return clean.endsWith('/v1') ? `${clean}/models?limit=1000` : `${clean}/v1/models?limit=1000`;
  }
  if (protocol === 'gemini') {
    const root = /\/v1(?:beta)?$/i.test(base) ? base : `${base}/v1beta`;
    return `${root}/models?pageSize=1000`;
  }
  const clean = base.replace(/\/(?:chat\/completions|responses)$/, '');
  return `${clean}/models`;
}

function selectUpstreamProtocol(inboundProtocol, channel) {
  const endpoints = channel?.endpoints;
  if (!endpoints || typeof endpoints !== 'object') return null;
  const has = p => typeof endpoints[p] === 'string';
  if (has(inboundProtocol)) {
    return { protocol: inboundProtocol, baseUrl: endpoints[inboundProtocol], translated: false };
  }
  for (const proto of FALLBACK_PROTOCOL_ORDER[inboundProtocol] ?? ['openai', 'anthropic', 'responses', 'gemini']) {
    if (has(proto)) {
      return { protocol: proto, baseUrl: endpoints[proto], translated: true };
    }
  }
  return null;
}

function resolveTargetModel(requestedModel, channel, translated, { routeChanged = false } = {}) {
  const reqModel = typeof requestedModel === 'string' ? requestedModel.trim() : '';
  const slots = channel?.modelSlots && typeof channel.modelSlots === 'object' ? channel.modelSlots : null;
  const models = Array.isArray(channel?.models) ? channel.models : [];

  if (slots) {
    if (reqModel && typeof slots[reqModel] === 'string' && slots[reqModel].trim()) {
      return slots[reqModel].trim();
    }
    if (reqModel) {
      if (/opus/i.test(reqModel) && typeof slots.opus === 'string' && slots.opus.trim()) return slots.opus.trim();
      if (/sonnet/i.test(reqModel) && typeof slots.sonnet === 'string' && slots.sonnet.trim()) return slots.sonnet.trim();
      if (/haiku/i.test(reqModel) && typeof slots.haiku === 'string' && slots.haiku.trim()) return slots.haiku.trim();
      if (/(?:fable|fast)/i.test(reqModel) && typeof slots.fast === 'string' && slots.fast.trim()) return slots.fast.trim();
      if (/subagent/i.test(reqModel) && typeof slots.subagent === 'string' && slots.subagent.trim()) return slots.subagent.trim();
    }
  }

  if (reqModel && models.includes(reqModel)) return reqModel;
  if (slots && typeof slots.default === 'string' && slots.default.trim()) return slots.default.trim();
  if ((!reqModel || translated || routeChanged) && models.length > 0) return models[0];
  return reqModel;
}

function buildAuthHeaders(protocol, token, authHeader = 'auto') {
  const out = {};
  if (protocol === 'anthropic') out['anthropic-version'] = '2023-06-01';
  if (!token) return out;
  const mode = authHeader || 'auto';
  if (mode === 'bearer') {
    out.authorization = `Bearer ${token}`;
  } else if (mode === 'x-api-key') {
    out['x-api-key'] = token;
  } else if (mode === 'x-goog-api-key') {
    out['x-goog-api-key'] = token;
  } else {
    if (protocol === 'anthropic') out['x-api-key'] = token;
    else if (protocol === 'gemini') out['x-goog-api-key'] = token;
    else out.authorization = `Bearer ${token}`;
  }
  return out;
}

function buildUpstreamHeaders(protocol, token, channel, inboundHeaders, translated, isPost) {
  const headers = {};
  if (isPost) headers['content-type'] = 'application/json';

  if (!translated && protocol === 'anthropic' && inboundHeaders) {
    if (typeof inboundHeaders['anthropic-version'] === 'string') {
      headers['anthropic-version'] = inboundHeaders['anthropic-version'];
    }
    if (typeof inboundHeaders['anthropic-beta'] === 'string') {
      headers['anthropic-beta'] = inboundHeaders['anthropic-beta'];
    }
  }

  Object.assign(headers, buildAuthHeaders(protocol, token, channel?.authHeader));

  if (channel?.headers && typeof channel.headers === 'object') {
    for (const [k, v] of Object.entries(channel.headers)) {
      if (typeof v !== 'string') continue;
      const lower = k.toLowerCase();
      if (HOP_BY_HOP_HEADERS.has(lower)) continue;
      if (translated && protocol !== 'anthropic' && (lower === 'anthropic-beta' || lower === 'anthropic-version')) continue;
      headers[lower] = v;
    }
  }
  return headers;
}

function parseInboundRoute(method, url) {
  const match = /^\/gw\/([a-z0-9-]+)(\/.*)?$/.exec(url.pathname);
  if (!match) return null;
  const slug = match[1];
  const subpath = (match[2] || '/').replace(/\/+$/, '') || '/';

  if (method === 'GET') {
    if (subpath === '/v1/models' || subpath === '/models') return { slug, kind: 'models', protocol: 'openai' };
    if (subpath === '/v1beta/models') return { slug, kind: 'models', protocol: 'gemini' };
    return { slug, kind: 'unknown' };
  }

  if (method === 'POST') {
    if (subpath === '/v1/messages/count_tokens' || subpath === '/messages/count_tokens') {
      return { slug, kind: 'count_tokens', protocol: 'anthropic' };
    }
    if (subpath === '/v1/messages' || subpath === '/messages') {
      return { slug, kind: 'inference', protocol: 'anthropic' };
    }
    if (subpath === '/v1/responses' || subpath === '/responses') {
      return { slug, kind: 'inference', protocol: 'responses' };
    }
    if (subpath === '/v1/chat/completions' || subpath === '/chat/completions') {
      return { slug, kind: 'inference', protocol: 'openai' };
    }
    const geminiMatch = /^\/(?:(?:v1beta|v1)\/)?models\/(.+?):(generateContent|streamGenerateContent)$/.exec(subpath);
    if (geminiMatch) {
      let decodedModel;
      try {
        decodedModel = decodeURIComponent(geminiMatch[1]).replace(/^models\//, '');
      } catch {
        return { slug, kind: 'bad_request', protocol: 'gemini', error: 'malformed percent-encoding in model path' };
      }
      return {
        slug,
        kind: 'inference',
        protocol: 'gemini',
        geminiModel: decodedModel,
        geminiStream: geminiMatch[2] === 'streamGenerateContent',
      };
    }
  }

  return { slug, kind: 'unknown' };
}

function isRetryable400(bodyText) {
  if (!bodyText || NON_RETRYABLE_400_RE.test(bodyText)) return false;
  return RETRYABLE_400_RE.test(bodyText);
}

function parseRetryAfterMs(headerValue) {
  if (!headerValue) return null;
  const trimmed = String(headerValue).trim();
  if (/^\d+$/.test(trimmed)) {
    return Math.min(MAX_COOLDOWN_MS, Math.max(1000, Number(trimmed) * 1000));
  }
  const dateMs = Date.parse(trimmed);
  if (!Number.isNaN(dateMs)) {
    const delta = dateMs - Date.now();
    if (delta > 0) return Math.min(MAX_COOLDOWN_MS, Math.max(1000, delta));
  }
  return null;
}

function parseModelIds(body) {
  const rows = [body, body?.data, body?.models].find(Array.isArray);
  if (!rows) return [];
  const ids = rows
    .filter(row => !Array.isArray(row?.supportedGenerationMethods) || row.supportedGenerationMethods.includes('generateContent'))
    .map(row => (typeof row === 'string' ? row : row?.id ?? row?.name))
    .filter(id => typeof id === 'string' && id.trim().length > 0 && id.length <= 256)
    .map(id => id.trim().replace(/^models\//, ''));
  return [...new Set(ids)].sort();
}

function formatModelList(protocol, ids, owner = 'channel') {
  if (protocol === 'gemini') {
    return {
      models: ids.map(id => ({ name: `models/${id}`, supportedGenerationMethods: ['generateContent'] })),
    };
  }
  return {
    object: 'list',
    data: ids.map(id => ({ id, object: 'model', created: 0, owned_by: owner })),
  };
}

function sendJson(res, status, payload) {
  if (res.headersSent) {
    if (!res.writableEnded) res.end();
    return;
  }
  res.writeHead(status, { 'content-type': 'application/json; charset=utf-8' });
  res.end(JSON.stringify(payload));
}

function formatProtocolError(protocol, status, code, message) {
  if (protocol === 'anthropic') {
    return { type: 'error', error: { type: code || 'api_error', message } };
  }
  if (protocol === 'gemini') {
    return { error: { code: status, message, status: code || 'INTERNAL' } };
  }
  return { error: { message, type: code || 'api_error', code: code || 'api_error' } };
}

function copyPassthroughHeaders(upstreamHeaders, fallbackContentType) {
  const out = {};
  upstreamHeaders.forEach((value, key) => {
    const lower = key.toLowerCase();
    if (HOP_BY_HOP_HEADERS.has(lower) || lower === 'content-encoding' || lower === 'set-cookie') return;
    out[lower] = value;
  });
  if (!out['content-type'] && fallbackContentType) out['content-type'] = fallbackContentType;
  return out;
}

async function readBodyBuffer(req, maxBytes) {
  const cl = Number(req.headers['content-length']);
  if (Number.isFinite(cl) && cl > maxBytes) {
    throw new TranslateError(413, 'payload_too_large', `request body exceeds ${maxBytes} bytes`);
  }
  const chunks = [];
  let total = 0;
  for await (const chunk of req) {
    const buf = typeof chunk === 'string' ? Buffer.from(chunk) : chunk;
    total += buf.length;
    if (total > maxBytes) {
      throw new TranslateError(413, 'payload_too_large', `request body exceeds ${maxBytes} bytes`);
    }
    chunks.push(buf);
  }
  return Buffer.concat(chunks);
}

/** Creates an idempotent local loopback multi-protocol channel gateway. */
export function createChannelGateway({
  resolveRoute,
  log,
  fetchImpl = globalThis.fetch,
  ttfbTimeoutMs = DEFAULT_TTFB_TIMEOUT_MS,
} = {}) {
  let server = null;
  let starting = null;
  let running = false;
  let host = null;
  let port = null;
  let loopbackToken = null;

  const responseStore = createLruCache(500);
  const thoughtSignatureStore = createLruCache(1000);
  const cooldowns = new Map(); // `${backendKey}::${candidateId}` -> { until, failures, lastFailureAt }
  const routeStats = new Map(); // backendId -> stats object
  const slugToBackend = new Map();
  const lastChannelByBackend = new Map(); // backendKey -> last committed primary channelId
  const switchedBackends = new Set(); // backendKeys notified of a route change since their last request
  const remappedModelsByBackend = new Map(); // backendKey -> { channelId, models: Set<string> }

  const routeChangeState = (backendKey, cand, route, idx, requestedModel) => {
    const isFailover = idx > 0 || cand.channel !== route.channel;
    if (isFailover) return { isFailover: true, routeChanged: true };
    const prevChannelId = lastChannelByBackend.get(backendKey);
    const candChannelId = cand.channel?.id ?? null;
    const remapped = remappedModelsByBackend.get(backendKey);
    const isStaleModel = Boolean(
      requestedModel
      && remapped
      && remapped.channelId === candChannelId
      && remapped.models.has(requestedModel),
    );
    const switched = (prevChannelId !== undefined && prevChannelId !== candChannelId)
      || switchedBackends.has(backendKey)
      || isStaleModel;
    return { isFailover: false, routeChanged: switched };
  };

  const recordCommittedRoute = (backendKey, cand, isFailover, requestedModel, targetModel) => {
    if (isFailover) return;
    const prevId = lastChannelByBackend.get(backendKey);
    const curId = cand.channel?.id ?? null;
    const wasSwitched = (prevId !== undefined && prevId !== curId) || switchedBackends.has(backendKey);
    lastChannelByBackend.set(backendKey, curId);
    switchedBackends.delete(backendKey);
    if (wasSwitched) {
      if (requestedModel && targetModel && targetModel !== requestedModel) {
        const existing = remappedModelsByBackend.get(backendKey);
        const models = existing?.channelId === curId ? existing.models : new Set();
        models.add(requestedModel);
        remappedModelsByBackend.set(backendKey, { channelId: curId, models });
      } else {
        remappedModelsByBackend.delete(backendKey);
      }
    } else if (remappedModelsByBackend.get(backendKey)?.channelId !== curId) {
      remappedModelsByBackend.delete(backendKey);
    }
  };

  const safeLog = (msg, meta) => {
    if (typeof log !== 'function') return;
    try { log(msg, meta); } catch {}
  };

  const statFor = (backendId, channel, upstreamProtocol, translated) => {
    let entry = routeStats.get(backendId);
    if (!entry) {
      entry = {
        backend: backendId,
        channelId: channel?.id ?? null,
        channelName: channel?.name ?? null,
        upstreamProtocol: upstreamProtocol ?? null,
        translated: Boolean(translated),
        requests: 0,
        failovers: 0,
        lastError: null,
        lastLatencyMs: null,
      };
      routeStats.set(backendId, entry);
    } else {
      if (channel?.id !== undefined) entry.channelId = channel.id;
      if (channel?.name !== undefined) entry.channelName = channel.name;
      if (upstreamProtocol !== undefined) entry.upstreamProtocol = upstreamProtocol;
      if (translated !== undefined) entry.translated = Boolean(translated);
    }
    return entry;
  };

  const cooldownKey = (backendKey, candidate, idx) => `${backendKey}::${candidate.channel?.id ?? `cand-${idx}`}`;

  const recordCooldown = (key, status, retryAfterHeader) => {
    const now = Date.now();
    const prev = cooldowns.get(key);
    const failures = (prev?.failures ?? 0) + 1;
    let durationMs;
    if (status === 401 || status === 403) {
      durationMs = AUTH_COOLDOWN_MS;
    } else if (status === 400) {
      durationMs = Math.min(MAX_COOLDOWN_MS, QUOTA_400_COOLDOWN_MS * (2 ** Math.min(failures - 1, 3)));
    } else {
      const retryAfter = parseRetryAfterMs(retryAfterHeader);
      durationMs = retryAfter ?? Math.min(MAX_COOLDOWN_MS, BASE_COOLDOWN_MS * (2 ** Math.min(failures - 1, 5)));
    }
    cooldowns.set(key, { until: now + durationMs, failures, lastFailureAt: now });
  };

  const selectCandidates = (backendKey, rawCandidates) => {
    const now = Date.now();
    const ready = [];
    const cooling = [];
    rawCandidates.forEach((cand, idx) => {
      const key = cooldownKey(backendKey, cand, idx);
      const state = cooldowns.get(key);
      if (state && state.until > now) cooling.push({ cand, key, lastFailureAt: state.lastFailureAt });
      else ready.push({ cand, key });
    });
    if (ready.length > 0) {
      return ready.slice(0, Math.min(rawCandidates.length, MAX_FAILOVER_ATTEMPTS));
    }
    if (cooling.length > 0) {
      // Every candidate is cooling: probe the single candidate that failed longest ago to avoid deadlock.
      cooling.sort((a, b) => a.lastFailureAt - b.lastFailureAt);
      return [{ cand: cooling[0].cand, key: cooling[0].key }];
    }
    return [];
  };

  const allSecretsOf = route => {
    const secrets = [loopbackToken];
    if (route?.token) secrets.push(route.token);
    for (const fb of route?.fallbacks ?? []) {
      if (fb?.token) secrets.push(fb.token);
    }
    return secrets;
  };

  const fetchWithTtfb = (url, init, downstreamSignal) => {
    const ttfbController = new AbortController();
    let timedOut = false;
    const timer = setTimeout(() => {
      timedOut = true;
      ttfbController.abort(new Error('ttfb_timeout'));
    }, ttfbTimeoutMs);
    const signal = AbortSignal.any([downstreamSignal, ttfbController.signal]);
    const clearTtfb = () => clearTimeout(timer);
    return {
      promise: fetchImpl(url, { ...init, signal, redirect: 'manual' }),
      clearTtfb,
      didTimeout: () => timedOut,
    };
  };

  async function handleModelsRequest(req, res, parsed, route, downstreamSignal) {
    const backendKey = route.backendId || parsed.slug;
    const candidates = selectCandidates(backendKey, [
      { channel: route.channel, token: route.token },
      ...(route.fallbacks ?? []),
    ]);
    const secrets = allSecretsOf(route);
    const stat = statFor(backendKey, route.channel);
    stat.requests += 1;

    for (let i = 0; i < candidates.length; i += 1) {
      if (downstreamSignal.aborted) return;
      const { cand, key } = candidates[i];
      const chosen = selectUpstreamProtocol(parsed.protocol, cand.channel);
      if (!chosen) continue;
      const url = upstreamModelsUrl(chosen.protocol, chosen.baseUrl);
      if (!url) continue;
      const headers = buildUpstreamHeaders(chosen.protocol, cand.token, cand.channel, req.headers, chosen.translated, false);
      const t0 = performance.now();
      const { promise, clearTtfb } = fetchWithTtfb(url, { method: 'GET', headers }, downstreamSignal);
      try {
        const upRes = await promise;
        const text = await upRes.text();
        clearTtfb();
        if (upRes.ok) {
          cooldowns.delete(key);
          stat.lastLatencyMs = Math.max(0, Math.round(performance.now() - t0));
          stat.lastError = null;
          let json;
          try { json = JSON.parse(text); } catch { json = null; }
          if (json !== null) {
            if (!chosen.translated && parsed.protocol === chosen.protocol) {
              res.writeHead(200, { 'content-type': 'application/json; charset=utf-8' });
              res.end(text);
              return;
            }
            const ids = parseModelIds(json);
            sendJson(res, 200, formatModelList(parsed.protocol, ids, cand.channel?.name));
            return;
          }
        }
        if (RETRYABLE_STATUSES.has(upRes.status) && i + 1 < candidates.length) {
          recordCooldown(key, upRes.status, upRes.headers.get('retry-after'));
          stat.failovers += 1;
          continue;
        }
      } catch (err) {
        clearTtfb();
        if (downstreamSignal.aborted) return;
        stat.lastError = redactSecrets(err?.message || 'models fetch failed', secrets);
        recordCooldown(key, 503, null);
        if (i + 1 < candidates.length) {
          stat.failovers += 1;
          continue;
        }
      }
    }

    // Fallback to configured channel models when upstream does not expose /models.
    const configured = Array.isArray(route.channel?.models) ? route.channel.models : [];
    sendJson(res, 200, formatModelList(parsed.protocol, configured, route.channel?.name));
  }

  async function handleCountTokens(req, res, parsed, route, rawBody, downstreamSignal) {
    let body;
    try {
      body = JSON.parse(rawBody.toString('utf8'));
    } catch {
      return sendJson(res, 400, formatProtocolError('anthropic', 400, 'invalid_request_error', 'invalid JSON request body'));
    }

    const backendKey = route.backendId || parsed.slug;
    const candidates = selectCandidates(backendKey, [
      { channel: route.channel, token: route.token },
      ...(route.fallbacks ?? []),
    ]);
    const secrets = allSecretsOf(route);
    const stat = statFor(backendKey, route.channel);
    stat.requests += 1;

    for (let i = 0; i < candidates.length; i += 1) {
      if (downstreamSignal.aborted) return;
      const { cand, key } = candidates[i];
      const chosen = selectUpstreamProtocol('anthropic', cand.channel);
      if (!chosen) continue;

      if (chosen.protocol !== 'anthropic') {
        return sendJson(res, 200, { input_tokens: estimateAnthropicInputTokens(body) });
      }

      const url = upstreamCountTokensUrl(chosen.baseUrl);
      if (!url) return sendJson(res, 200, { input_tokens: estimateAnthropicInputTokens(body) });

      const { routeChanged } = routeChangeState(backendKey, cand, route, i, body.model);
      const targetModel = resolveTargetModel(body.model, cand.channel, false, { routeChanged });
      const outBody = targetModel && targetModel !== body.model ? JSON.stringify({ ...body, model: targetModel }) : rawBody;
      const headers = buildUpstreamHeaders('anthropic', cand.token, cand.channel, req.headers, false, true);
      const t0 = performance.now();
      const { promise, clearTtfb } = fetchWithTtfb(url, { method: 'POST', headers, body: outBody }, downstreamSignal);

      try {
        const upRes = await promise;
        const text = await upRes.text();
        clearTtfb();
        if (upRes.ok) {
          cooldowns.delete(key);
          stat.lastLatencyMs = Math.max(0, Math.round(performance.now() - t0));
          stat.lastError = null;
          res.writeHead(200, { 'content-type': 'application/json; charset=utf-8' });
          res.end(text);
          return;
        }
        if (upRes.status === 404 || upRes.status === 405 || upRes.status === 501) {
          return sendJson(res, 200, { input_tokens: estimateAnthropicInputTokens(body) });
        }
        if (RETRYABLE_STATUSES.has(upRes.status) && i + 1 < candidates.length) {
          recordCooldown(key, upRes.status, upRes.headers.get('retry-after'));
          stat.failovers += 1;
          continue;
        }
        res.writeHead(upRes.status, { 'content-type': upRes.headers.get('content-type') || 'application/json' });
        res.end(redactSecrets(text, secrets));
        return;
      } catch (err) {
        clearTtfb();
        if (downstreamSignal.aborted) return;
        stat.lastError = redactSecrets(err?.message || 'count_tokens failed', secrets);
        recordCooldown(key, 503, null);
        if (i + 1 < candidates.length) {
          stat.failovers += 1;
          continue;
        }
        return sendJson(res, 200, { input_tokens: estimateAnthropicInputTokens(body) });
      }
    }

    return sendJson(res, 200, { input_tokens: estimateAnthropicInputTokens(body) });
  }

  async function handleInference(req, res, parsed, route, rawBody, downstreamSignal) {
    let parsedJson;
    try {
      parsedJson = JSON.parse(rawBody.toString('utf8'));
    } catch {
      return sendJson(res, 400, formatProtocolError(parsed.protocol, 400, 'invalid_request_error', 'invalid JSON request body'));
    }

    const inboundProtocol = parsed.protocol;
    const requestedModel = inboundProtocol === 'gemini' ? parsed.geminiModel : (parsedJson.model ?? '');
    const isStream = inboundProtocol === 'gemini' ? Boolean(parsed.geminiStream) : Boolean(parsedJson.stream);
    const backendKey = route.backendId || parsed.slug;
    const secrets = allSecretsOf(route);
    const rawCandidates = [
      { channel: route.channel, token: route.token },
      ...(route.fallbacks ?? []),
    ];
    const candidates = selectCandidates(backendKey, rawCandidates);
    const stat = statFor(backendKey, route.channel);
    stat.requests += 1;

    if (candidates.length === 0) {
      stat.lastError = 'no upstream channel configured';
      return sendJson(res, 502, formatProtocolError(inboundProtocol, 502, 'no_upstream', 'no upstream channel configured'));
    }

    let committed = false;
    let lastStatus = 502;
    let lastErrorBody = null;
    let lastErrorContentType = 'application/json; charset=utf-8';

    for (let i = 0; i < candidates.length; i += 1) {
      if (downstreamSignal.aborted || committed) return;
      const { cand, key } = candidates[i];
      const chosen = selectUpstreamProtocol(inboundProtocol, cand.channel);
      if (!chosen) continue;

      const { protocol: upstreamProtocol, baseUrl, translated } = chosen;
      const { isFailover, routeChanged } = routeChangeState(backendKey, cand, route, i, requestedModel);
      const targetModel = resolveTargetModel(requestedModel, cand.channel, translated, { routeChanged });
      statFor(backendKey, cand.channel, upstreamProtocol, translated);

      const url = upstreamInferenceUrl(upstreamProtocol, baseUrl, targetModel, isStream);
      if (!url) continue;

      let omitStreamOptions = false;
      let legacyMaxTokens = false;

      // Inner loop allows a single same-candidate compatibility downgrade (e.g. dropping stream_options)
      // before counting as a candidate failure.
      for (let compatRetry = 0; compatRetry < 2; compatRetry += 1) {
        if (downstreamSignal.aborted || committed) return;

        let ir = null;
        let outgoingBody;
        if (!translated) {
          if (inboundProtocol !== 'gemini' && targetModel && targetModel !== parsedJson.model) {
            outgoingBody = JSON.stringify({ ...parsedJson, model: targetModel });
          } else {
            outgoingBody = rawBody;
          }
        } else {
          try {
            const resObj = translateRequest(inboundProtocol, upstreamProtocol, parsedJson, {
              model: targetModel,
              stream: isStream,
              responseStore,
              thoughtSignatureStore,
              omitStreamOptions,
              legacyMaxTokens,
              passReasoningEffort: Boolean(cand.channel?.passReasoningEffort),
            });
            ir = resObj.ir;
            outgoingBody = JSON.stringify(resObj.body);
          } catch (err) {
            if (err instanceof TranslateError) {
              stat.lastError = err.message;
              return sendJson(res, err.status, formatProtocolError(inboundProtocol, err.status, err.code, err.message));
            }
            throw err;
          }
        }

        const headers = buildUpstreamHeaders(upstreamProtocol, cand.token, cand.channel, req.headers, translated, true);
        const t0 = performance.now();
        const { promise, clearTtfb, didTimeout } = fetchWithTtfb(url, { method: 'POST', headers, body: outgoingBody }, downstreamSignal);

        let upRes;
        try {
          upRes = await promise;
        } catch (err) {
          clearTtfb();
          if (downstreamSignal.aborted) return;
          const msg = didTimeout() ? `upstream TTFB timeout after ${ttfbTimeoutMs}ms` : redactSecrets(err?.message || 'upstream network error', secrets);
          stat.lastError = msg;
          lastStatus = didTimeout() ? 504 : 502;
          lastErrorBody = JSON.stringify(formatProtocolError(inboundProtocol, lastStatus, didTimeout() ? 'timeout' : 'upstream_unreachable', msg));
          recordCooldown(key, lastStatus, null);
          safeLog('gateway upstream transport failure', { backend: backendKey, channelId: cand.channel?.id, reason: msg });
          if (i + 1 < candidates.length) stat.failovers += 1;
          break;
        }

        if (!upRes.ok) {
          let errText = '';
          try { errText = await upRes.text(); } catch {}
          clearTtfb();
          if (downstreamSignal.aborted) return;

          // Same-candidate compatibility downgrade for older OpenAI-compatible proxies.
          if (translated && upstreamProtocol === 'openai' && upRes.status === 400 && compatRetry === 0) {
            if (!omitStreamOptions && isStream && /stream_options|include_usage/i.test(errText)) {
              omitStreamOptions = true;
              continue;
            }
            if (!legacyMaxTokens && /max_completion_tokens/i.test(errText)) {
              legacyMaxTokens = true;
              continue;
            }
          }

          const safeErrText = redactSecrets(errText, secrets);
          const retryable = RETRYABLE_STATUSES.has(upRes.status) || (upRes.status === 400 && isRetryable400(safeErrText));
          stat.lastError = `HTTP ${upRes.status}`;
          lastStatus = upRes.status;
          lastErrorBody = safeErrText || JSON.stringify(formatProtocolError(inboundProtocol, upRes.status, 'upstream_error', `upstream HTTP ${upRes.status}`));
          lastErrorContentType = upRes.headers.get('content-type') || 'application/json; charset=utf-8';

          if (retryable && i + 1 < candidates.length) {
            recordCooldown(key, upRes.status, upRes.headers.get('retry-after'));
            stat.failovers += 1;
            safeLog('gateway failover on upstream status', { backend: backendKey, channelId: cand.channel?.id, status: upRes.status });
            break;
          }
          if (retryable) recordCooldown(key, upRes.status, upRes.headers.get('retry-after'));
          committed = true;
          res.writeHead(lastStatus, { 'content-type': lastErrorContentType });
          res.end(lastErrorBody);
          return;
        }

        // HTTP 2xx: enforce First-Byte Commit Gate.
        const onResponsesCompleted = ir?._responsesHistory
          ? ({ responseId, outputItems }) => {
              responseStore.set(responseId, {
                instructions: ir._responsesHistory.instructions,
                items: [...ir._responsesHistory.items, ...outputItems],
              });
            }
          : undefined;

        if (!isStream) {
          let bodyBuf;
          try {
            bodyBuf = Buffer.from(await upRes.arrayBuffer());
            clearTtfb();
          } catch (err) {
            clearTtfb();
            if (downstreamSignal.aborted) return;
            const msg = didTimeout() ? `upstream TTFB timeout after ${ttfbTimeoutMs}ms` : redactSecrets(err?.message || 'upstream body read failed', secrets);
            stat.lastError = msg;
            lastStatus = didTimeout() ? 504 : 502;
            lastErrorBody = JSON.stringify(formatProtocolError(inboundProtocol, lastStatus, 'upstream_error', msg));
            recordCooldown(key, lastStatus, null);
            if (i + 1 < candidates.length) stat.failovers += 1;
            break;
          }

          cooldowns.delete(key);
          recordCommittedRoute(backendKey, cand, isFailover, requestedModel, targetModel);
          stat.lastLatencyMs = Math.max(0, Math.round(performance.now() - t0));
          stat.lastError = null;
          committed = true;

          if (!translated) {
            res.writeHead(upRes.status, copyPassthroughHeaders(upRes.headers, 'application/json; charset=utf-8'));
            res.end(redactBuffer(bodyBuf, secrets));
            return;
          }

          let upJson;
          try {
            upJson = JSON.parse(bodyBuf.toString('utf8'));
          } catch {
            return sendJson(res, 502, formatProtocolError(inboundProtocol, 502, 'invalid_upstream_json', 'upstream returned non-JSON response'));
          }
          const translatedResp = translateResponse(upstreamProtocol, inboundProtocol, upJson, {
            model: requestedModel || targetModel,
            thoughtSignatureStore,
            onResponsesCompleted,
          });
          return sendJson(res, 200, translatedResp);
        }

        // Streaming SSE path with strict First-Byte Commit Gate.
        if (!upRes.body) {
          clearTtfb();
          stat.lastError = 'upstream returned empty stream body';
          lastStatus = 502;
          lastErrorBody = JSON.stringify(formatProtocolError(inboundProtocol, 502, 'empty_stream', 'upstream returned empty stream body'));
          recordCooldown(key, 502, null);
          if (i + 1 < candidates.length) stat.failovers += 1;
          break;
        }

        const reader = upRes.body.getReader();
        const textDecoder = translated ? new TextDecoder() : null;
        const streamRedactor = translated ? null : createStreamSecretRedactor(secrets);
        const translator = translated
          ? createStreamTranslator(upstreamProtocol, inboundProtocol, {
              model: requestedModel || targetModel,
              thoughtSignatureStore,
              onResponsesCompleted,
              redactError: msg => redactSecrets(msg, secrets),
            })
          : null;

        const commitStream = firstPayload => {
          clearTtfb();
          committed = true;
          cooldowns.delete(key);
          recordCommittedRoute(backendKey, cand, isFailover, requestedModel, targetModel);
          stat.lastLatencyMs = Math.max(0, Math.round(performance.now() - t0));
          stat.lastError = null;
          const resHeaders = translated
            ? { 'content-type': 'text/event-stream; charset=utf-8', 'cache-control': 'no-cache', connection: 'keep-alive' }
            : copyPassthroughHeaders(upRes.headers, 'text/event-stream; charset=utf-8');
          res.writeHead(200, resHeaders);
          if (firstPayload && firstPayload.length > 0) res.write(firstPayload);
        };

        const failoverOnSseError = async (error, cancelReader) => {
          clearTtfb();
          if (cancelReader) await reader.cancel().catch(() => {});
          stat.lastError = redactSecrets(error.message || 'upstream stream error', secrets);
          lastStatus = 502;
          lastErrorBody = JSON.stringify(formatProtocolError(inboundProtocol, 502, error.code || 'upstream_error', stat.lastError));
          recordCooldown(key, 502, null);
          stat.failovers += 1;
        };

        const flushTranslatedFrames = (frames, error) => {
          if (frames.length === 0) return;
          const joined = frames.join('');
          const payload = error ? redactSecrets(joined, secrets) : joined;
          if (!committed) commitStream(payload);
          else if (!res.writableEnded) res.write(payload);
        };

        let shouldFailover = false;
        let receivedUpstreamEvent = false;
        try {
          while (true) {
            const { value, done } = await reader.read();
            if (done) break;
            if (!value || value.byteLength === 0) continue;

            if (!translated) {
              const safeChunk = streamRedactor.push(value);
              if (safeChunk.byteLength > 0) {
                if (!committed) commitStream(safeChunk);
                else if (!res.writableEnded) res.write(safeChunk);
              }
            } else {
              const chunkStr = textDecoder.decode(value, { stream: true });
              const { frames, error, receivedUpstreamEvent: hasEvent } = translator.push(chunkStr);
              if (hasEvent) receivedUpstreamEvent = true;
              if (!committed && error && RETRYABLE_SSE_ERROR_RE.test(error.message || '') && i + 1 < candidates.length) {
                // Retryable in-band error before any byte was flushed downstream.
                await failoverOnSseError(error, true);
                shouldFailover = true;
                break;
              }
              flushTranslatedFrames(frames, error);
            }
          }

          if (shouldFailover) break;

          if (!translated) {
            const tailBuf = streamRedactor.flush();
            if (tailBuf.byteLength > 0) {
              if (!committed) commitStream(tailBuf);
              else if (!res.writableEnded) res.write(tailBuf);
            }
          } else {
            const tail = textDecoder.decode();
            if (tail) {
              const { frames, error, receivedUpstreamEvent: hasEvent } = translator.push(tail);
              if (hasEvent) receivedUpstreamEvent = true;
              if (!committed && error && RETRYABLE_SSE_ERROR_RE.test(error.message || '') && i + 1 < candidates.length) {
                await failoverOnSseError(error, false);
                shouldFailover = true;
              } else {
                flushTranslatedFrames(frames, error);
              }
            }
            if (!shouldFailover) {
              // Flush buffered SSE text; translator.finish() never synthesizes completion frames without a real upstream event.
              const { frames: endFrames, error: endError, receivedUpstreamEvent: hasEndEvent } = translator.finish();
              if (hasEndEvent) receivedUpstreamEvent = true;
              if (!committed && endError && RETRYABLE_SSE_ERROR_RE.test(endError.message || '') && i + 1 < candidates.length) {
                await failoverOnSseError(endError, false);
                shouldFailover = true;
              } else if (receivedUpstreamEvent) {
                flushTranslatedFrames(endFrames, endError);
              }
            }
          }

          if (shouldFailover) break;

          clearTtfb();
          if (!committed) {
            // Upstream sent HTTP 200 and closed with 0 bytes -> safe pre-commit failover.
            stat.lastError = 'upstream closed stream before first byte';
            lastStatus = 502;
            lastErrorBody = JSON.stringify(formatProtocolError(inboundProtocol, 502, 'empty_stream', stat.lastError));
            recordCooldown(key, 502, null);
            if (i + 1 < candidates.length) stat.failovers += 1;
            break;
          }
          if (!res.writableEnded) res.end();
          return;
        } catch (err) {
          clearTtfb();
          await reader.cancel().catch(() => {});
          if (downstreamSignal.aborted) {
            if (!res.writableEnded) res.end();
            return;
          }
          const msg = didTimeout() ? `upstream TTFB timeout after ${ttfbTimeoutMs}ms` : redactSecrets(err?.message || 'stream read failed', secrets);
          stat.lastError = msg;

          if (!committed) {
            lastStatus = didTimeout() ? 504 : 502;
            lastErrorBody = JSON.stringify(formatProtocolError(inboundProtocol, lastStatus, didTimeout() ? 'timeout' : 'stream_error', msg));
            recordCooldown(key, lastStatus, null);
            if (i + 1 < candidates.length) stat.failovers += 1;
            break;
          }

          // First byte already committed: NEVER retry/failover; emit native SSE error & close cleanly.
          if (translated && !res.writableEnded) {
            const errFrames = translator.encodeError(msg, 'stream_interrupted');
            if (errFrames.length > 0) res.write(errFrames.join(''));
          }
          if (!res.writableEnded) res.end();
          return;
        }
      }
    }

    if (!committed && !downstreamSignal.aborted) {
      res.writeHead(lastStatus, { 'content-type': lastErrorContentType });
      res.end(lastErrorBody ?? JSON.stringify(formatProtocolError(inboundProtocol, lastStatus, 'upstream_failed', 'all upstream candidates failed')));
    }
  }

  async function handleRequest(req, res) {
    let route = null;
    let parsed = null;
    let downstreamAbort = null;
    let onClose = null;

    try {
      let url;
      try {
        url = new URL(req.url || '/', 'http://127.0.0.1');
      } catch {
        return sendJson(res, 400, { error: { type: 'invalid_request_error', message: 'malformed request URL' } });
      }

      if (!/^\/gw\/[a-z0-9-]+(?:\/|$)/.test(url.pathname)) {
        return sendJson(res, 404, { error: { type: 'not_found', message: 'not found' } });
      }

      // Authenticate before parsing subpath segments so malformed unauthenticated requests always 401.
      const presented = extractInboundToken(req, url);
      if (!tokensEqual(presented, loopbackToken)) {
        return sendJson(res, 401, { error: { type: 'authentication_error', message: 'invalid gateway token' } });
      }

      parsed = parseInboundRoute(req.method, url);
      if (!parsed) {
        return sendJson(res, 404, { error: { type: 'not_found', message: 'not found' } });
      }
      if (parsed.kind === 'bad_request') {
        return sendJson(res, 400, formatProtocolError(parsed.protocol, 400, 'invalid_request_error', parsed.error));
      }
      if (parsed.kind === 'unknown') {
        return sendJson(res, 404, { error: { type: 'not_found', message: 'unsupported gateway endpoint' } });
      }

      route = typeof resolveRoute === 'function' ? await resolveRoute(parsed.slug) : null;
      if (!route || !route.channel) {
        return sendJson(res, 404, { error: { type: 'route_not_found', message: `no active route for ${parsed.slug}` } });
      }
      if (route.backendId) slugToBackend.set(parsed.slug, route.backendId);

      downstreamAbort = new AbortController();
      onClose = () => {
        if (!res.writableEnded) downstreamAbort.abort(new Error('client_disconnected'));
      };
      res.on('close', onClose);
      req.on('aborted', onClose);

      if (parsed.kind === 'models') {
        await handleModelsRequest(req, res, parsed, route, downstreamAbort.signal);
        return;
      }

      const rawBody = await readBodyBuffer(req, MAX_BODY_BYTES);
      if (downstreamAbort.signal.aborted) return;

      if (parsed.kind === 'count_tokens') {
        await handleCountTokens(req, res, parsed, route, rawBody, downstreamAbort.signal);
        return;
      }

      await handleInference(req, res, parsed, route, rawBody, downstreamAbort.signal);
    } catch (err) {
      if (downstreamAbort?.signal.aborted) return;
      if (err instanceof TranslateError) {
        sendJson(res, err.status, formatProtocolError(parsed?.protocol, err.status, err.code, err.message));
      } else {
        const msg = redactSecrets(err?.message || 'internal gateway error', allSecretsOf(route));
        safeLog('gateway unhandled request error', { slug: parsed?.slug ?? null, error: msg });
        sendJson(res, 500, formatProtocolError(parsed?.protocol, 500, 'internal_error', msg));
      }
    } finally {
      if (onClose) {
        res.off('close', onClose);
        req.off('aborted', onClose);
      }
    }
  }

  return {
    async ensureStarted() {
      if (running && server) return { host, port, token: loopbackToken };
      starting ??= new Promise((resolve, reject) => {
        const srv = createServer((req, res) => {
          handleRequest(req, res).catch(() => {
            if (!res.writableEnded) {
              try { res.writeHead(500).end(); } catch {}
            }
          });
        });
        const tok = randomBytes(16).toString('hex');
        srv.once('error', err => {
          starting = null;
          reject(err);
        });
        srv.listen(0, '127.0.0.1', () => {
          const addr = srv.address();
          server = srv;
          host = '127.0.0.1';
          port = addr.port;
          loopbackToken = tok;
          running = true;
          resolve({ host, port, token: loopbackToken });
        });
      });
      return starting;
    },

    endpointFor(backendId) {
      if (!running || port === null || !loopbackToken) return null;
      const slug = backendSlugFor(backendId);
      slugToBackend.set(slug, backendId);
      const rootUrl = `http://127.0.0.1:${port}/gw/${slug}`;
      return { slug, token: loopbackToken, rootUrl, v1Url: `${rootUrl}/v1` };
    },

    status() {
      return {
        running,
        host,
        port,
        routes: [...routeStats.values()].map(r => ({ ...r })),
      };
    },

    notifyRouteChange(backendId) {
      if (!backendId) {
        cooldowns.clear();
        for (const key of lastChannelByBackend.keys()) switchedBackends.add(key);
        return;
      }
      const slug = backendSlugFor(backendId);
      const prefixes = [`${backendId}::`, `${slug}::`];
      for (const k of [...cooldowns.keys()]) {
        if (prefixes.some(p => k.startsWith(p))) cooldowns.delete(k);
      }
      for (const key of [backendId, slug]) {
        if (lastChannelByBackend.has(key)) switchedBackends.add(key);
      }
    },

    async close() {
      const srv = server;
      server = null;
      starting = null;
      running = false;
      host = null;
      port = null;
      loopbackToken = null;
      if (!srv) return;
      await new Promise(resolve => {
        srv.close(() => resolve());
        srv.closeAllConnections?.();
      });
    },
  };
}

// ---------------------------------------------------------------------------
// Channel connectivity & protocol probe
// ---------------------------------------------------------------------------

function hintForFailure(status, protocol, authHeader, errName) {
  if (errName === 'TimeoutError' || errName === 'AbortError') {
    return 'Request timed out. Verify baseUrl reachability and upstream latency.';
  }
  if (status === 0) {
    return 'Could not connect to upstream. Check baseUrl, DNS, TLS, and proxy settings.';
  }
  if (status >= 300 && status < 400) {
    return 'Upstream returned a redirect (blocked to protect API key). Use the final endpoint URL.';
  }
  if (status === 401 || status === 403) {
    if (protocol === 'anthropic' && (!authHeader || authHeader === 'auto')) {
      return 'Authentication failed. Check API key or switch authHeader between x-api-key and bearer.';
    }
    return 'Authentication failed. Verify the API key, permissions, and authHeader mode.';
  }
  if (status === 404) {
    return 'Endpoint not found. Check whether baseUrl should include /v1 or specify a model for chat probe.';
  }
  if (status === 429) {
    return 'Rate limit or quota exceeded on this channel.';
  }
  if (status >= 500) {
    return 'Upstream server error. Try again later or configure a fallback channel.';
  }
  return null;
}

function buildProbeChatPayload(protocol, model) {
  if (protocol === 'anthropic') {
    return { model, messages: [{ role: 'user', content: 'hi' }], max_tokens: 1, stream: false };
  }
  if (protocol === 'responses') {
    return { model, input: 'hi', max_output_tokens: 16, stream: false };
  }
  if (protocol === 'gemini') {
    return { contents: [{ role: 'user', parts: [{ text: 'hi' }] }], generationConfig: { maxOutputTokens: 1 } };
  }
  return { model, messages: [{ role: 'user', content: 'hi' }], max_tokens: 1, stream: false };
}

function summarizeErrorText(rawText, status) {
  const trimmed = String(rawText || '').trim();
  if (!trimmed) return `HTTP ${status}`;
  try {
    const json = JSON.parse(trimmed);
    const msg = json?.error?.message ?? json?.message ?? json?.detail;
    if (typeof msg === 'string' && msg.trim()) return msg.trim().slice(0, 300);
  } catch {}
  return trimmed.slice(0, 300);
}

/** Probes a channel via /models and/or lightweight 1-token chat inference without leaking apiKey. */
export async function probeChannel({
  protocol = 'openai',
  baseUrl = '',
  apiKey = '',
  model,
  authHeader = 'auto',
  headers,
  probe = 'auto',
  fetchImpl = globalThis.fetch,
  timeoutMs = 15_000,
} = {}) {
  const t0 = performance.now();
  const secrets = apiKey ? [apiKey] : [];
  const elapsed = () => Math.max(0, Math.round(performance.now() - t0));
  const clean = text => redactSecrets(text, secrets);

  const makeHeaders = (mode, isPost) => {
    const out = {};
    if (isPost) out['content-type'] = 'application/json';
    Object.assign(out, buildAuthHeaders(protocol, apiKey, mode));
    if (headers && typeof headers === 'object') {
      for (const [k, v] of Object.entries(headers)) {
        if (typeof v !== 'string') continue;
        const lower = k.toLowerCase();
        if (!HOP_BY_HOP_HEADERS.has(lower)) out[lower] = v;
      }
    }
    return out;
  };

  const runModelsProbe = async () => {
    const url = upstreamModelsUrl(protocol, baseUrl);
    if (!url) {
      return {
        ok: false, status: 0, latencyMs: elapsed(), method: 'models', protocol,
        modelCount: 0, models: [], error: 'invalid baseUrl or protocol', hint: 'Check protocol and baseUrl.',
      };
    }
    const authModes = protocol === 'anthropic' && (!authHeader || authHeader === 'auto')
      ? ['x-api-key', 'bearer']
      : [authHeader || 'auto'];

    let lastStatus = 0;
    let lastError = 'models probe failed';
    for (const mode of authModes) {
      try {
        const res = await fetchImpl(url, {
          method: 'GET',
          headers: makeHeaders(mode, false),
          redirect: 'manual',
          signal: AbortSignal.timeout(timeoutMs),
        });
        const text = await res.text();
        if (res.ok) {
          let json;
          try { json = JSON.parse(text); } catch { json = null; }
          const models = json ? parseModelIds(json).slice(0, 1000) : [];
          return {
            ok: true, status: res.status, latencyMs: elapsed(), method: 'models', protocol,
            modelCount: models.length, models, error: null, hint: null,
          };
        }
        lastStatus = res.status;
        lastError = clean(summarizeErrorText(text, res.status));
        if ((res.status === 401 || res.status === 403) && authModes.length > 1) continue;
        break;
      } catch (err) {
        const errName = err?.name;
        return {
          ok: false, status: 0, latencyMs: elapsed(), method: 'models', protocol,
          modelCount: 0, models: [],
          error: clean(err?.message || 'network error'),
          hint: hintForFailure(0, protocol, authHeader, errName),
        };
      }
    }
    return {
      ok: false, status: lastStatus, latencyMs: elapsed(), method: 'models', protocol,
      modelCount: 0, models: [], error: lastError, hint: hintForFailure(lastStatus, protocol, authHeader),
    };
  };

  const runChatProbe = async () => {
    const targetModel = typeof model === 'string' ? model.trim() : '';
    if (!targetModel) {
      return {
        ok: false, status: 0, latencyMs: elapsed(), method: 'chat', protocol,
        modelCount: 0, models: [],
        error: 'model is required for chat probe',
        hint: 'Provide a model id to run a lightweight inference probe.',
      };
    }
    const url = upstreamInferenceUrl(protocol, baseUrl, targetModel, false);
    if (!url) {
      return {
        ok: false, status: 0, latencyMs: elapsed(), method: 'chat', protocol,
        modelCount: 0, models: [], error: 'invalid baseUrl or protocol', hint: 'Check protocol and baseUrl.',
      };
    }
    const authModes = protocol === 'anthropic' && (!authHeader || authHeader === 'auto')
      ? ['x-api-key', 'bearer']
      : [authHeader || 'auto'];

    let lastStatus = 0;
    let lastError = 'chat probe failed';
    const body = JSON.stringify(buildProbeChatPayload(protocol, targetModel));
    for (const mode of authModes) {
      try {
        const res = await fetchImpl(url, {
          method: 'POST',
          headers: makeHeaders(mode, true),
          body,
          redirect: 'manual',
          signal: AbortSignal.timeout(timeoutMs),
        });
        const text = await res.text();
        if (res.ok) {
          return {
            ok: true, status: res.status, latencyMs: elapsed(), method: 'chat', protocol,
            modelCount: 0, models: [], error: null, hint: null,
          };
        }
        lastStatus = res.status;
        lastError = clean(summarizeErrorText(text, res.status));
        if ((res.status === 401 || res.status === 403) && authModes.length > 1) continue;
        break;
      } catch (err) {
        const errName = err?.name;
        return {
          ok: false, status: 0, latencyMs: elapsed(), method: 'chat', protocol,
          modelCount: 0, models: [],
          error: clean(err?.message || 'network error'),
          hint: hintForFailure(0, protocol, authHeader, errName),
        };
      }
    }
    return {
      ok: false, status: lastStatus, latencyMs: elapsed(), method: 'chat', protocol,
      modelCount: 0, models: [], error: lastError, hint: hintForFailure(lastStatus, protocol, authHeader),
    };
  };

  if (probe === 'chat') return runChatProbe();
  if (probe === 'models') return runModelsProbe();

  const modelsResult = await runModelsProbe();
  if (modelsResult.ok) return modelsResult;
  if ([404, 405, 501].includes(modelsResult.status) && typeof model === 'string' && model.trim()) {
    return runChatProbe();
  }
  return modelsResult;
}
