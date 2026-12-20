// Optional STUN / coturn REST ephemeral TURN credential builder for dsh-go-relay/1.
// TURN_SECRET is never sent to clients; only time-bounded HMAC-SHA1 credentials are emitted.
import { createHmac } from 'node:crypto';

export const DEFAULT_TURN_TTL_SEC = 3600;
export const MIN_TURN_TTL_SEC = 60;
export const MAX_TURN_TTL_SEC = 86_400;

export const STUN_URL_RE = /^stuns?:[^\s\u0000-\u001f\u007f]+$/i;
export const TURN_URL_RE = /^turns?:[^\s\u0000-\u001f\u007f]+$/i;

export function parseIceUrls(input, schemeRe, { strict = false, name = 'ICE_URLS' } = {}) {
  const rawItems = Array.isArray(input)
    ? input
    : typeof input === 'string'
      ? input.split(',')
      : [];
  const urls = [];
  for (const raw of rawItems) {
    if (typeof raw !== 'string') {
      if (strict) throw new Error(`Invalid ${name}: expected string URL`);
      continue;
    }
    const item = raw.trim();
    if (!item) continue;
    if (!schemeRe.test(item)) {
      if (strict) throw new Error(`Invalid ${name} entry: ${item}`);
      continue;
    }
    urls.push(item);
  }
  return urls;
}

export function parseStunUrls(input, options) {
  return parseIceUrls(input, STUN_URL_RE, { name: 'STUN_URLS', ...options });
}

export function parseTurnUrls(input, options) {
  return parseIceUrls(input, TURN_URL_RE, { name: 'TURN_URLS', ...options });
}

export function clampTurnTtlSec(value) {
  if (value === undefined || value === null || value === '') return DEFAULT_TURN_TTL_SEC;
  const n = Number(value);
  if (!Number.isInteger(n) || n <= 0) return DEFAULT_TURN_TTL_SEC;
  return Math.min(MAX_TURN_TTL_SEC, Math.max(MIN_TURN_TTL_SEC, n));
}

export function parseIceConfig(env = {}, { strict = false } = {}) {
  const stunUrls = parseStunUrls(env.STUN_URLS, { strict });
  const turnUrls = parseTurnUrls(env.TURN_URLS, { strict });
  const turnSecret = typeof env.TURN_SECRET === 'string' && env.TURN_SECRET.length > 0
    ? env.TURN_SECRET
    : null;
  const rawTtl = env.TURN_TTL_SEC;
  if (strict && rawTtl !== undefined && rawTtl !== '') {
    const n = Number(rawTtl);
    if (!Number.isInteger(n) || n <= 0) {
      throw new Error(`Invalid TURN_TTL_SEC: ${rawTtl}`);
    }
  }
  const turnTtlSec = clampTurnTtlSec(rawTtl);
  return { stunUrls, turnUrls, turnSecret, turnTtlSec };
}

/**
 * Builds WebRTC RTCIceServer entries from optional STUN and coturn `use-auth-secret` TURN config.
 * Returns `[]` when neither STUN nor TURN+secret is configured.
 */
export function buildIceServers({
  stunUrls,
  turnUrls,
  turnSecret,
  turnTtlSec,
  subject,
  nowMs,
} = {}) {
  const servers = [];
  const stun = parseStunUrls(stunUrls);
  if (stun.length > 0) {
    servers.push({ urls: stun });
  }
  const turn = parseTurnUrls(turnUrls);
  const secret = typeof turnSecret === 'string' && turnSecret.length > 0 ? turnSecret : null;
  if (turn.length > 0 && secret) {
    const ttlSec = clampTurnTtlSec(turnTtlSec);
    const now = Number.isFinite(nowMs) ? nowMs : Date.now();
    const expiry = Math.floor(now / 1000) + ttlSec;
    const safeSubject = String(subject ?? '').replace(/[^A-Za-z0-9_-]/g, '').slice(0, 12) || 'relay';
    const username = `${expiry}:${safeSubject}`;
    const credential = createHmac('sha1', secret).update(username).digest('base64');
    servers.push({ urls: turn, username, credential });
  }
  return servers;
}
