// WebRTC peer factory resolution and ICE server configuration for Gateway P2P upgrades.
// Three-tier factory lookup (injected -> optional native @roamhq/wrtc -> vendored werift-dc.mjs)
// keeps runtime/agent-host free of npm runtime dependencies.
import { existsSync } from 'node:fs';
import { createRequire } from 'node:module';

export const DEFAULT_STUN_URLS = Object.freeze([
  'stun:stun.cloudflare.com:3478',
  'stun:stun.l.google.com:19302',
]);

const WERIFT_VENDOR = new URL('../vendor/werift/werift-dc.mjs', import.meta.url);
const MAX_ICE_SERVERS = 16;
const MAX_URL_LENGTH = 512;
const MAX_CRED_LENGTH = 512;
const ICE_URL_RE = /^(?:stuns?|turns?):/i;
const STUN_URL_RE = /^stuns?:/i;

const localRequire = createRequire(import.meta.url);

let nativeProbe;
let weriftProbe;
let nativeModulePromise;
let weriftModulePromise;

export function isP2pDisabled(env = process.env) {
  return env?.DSH_GO_P2P === '0';
}

/** Validates and normalizes an `iceServers` array into `[{ urls: string[], username?, credential? }]`. */
export function normalizeIceServers(raw) {
  if (!Array.isArray(raw)) return [];
  const out = [];
  for (const entry of raw) {
    if (out.length >= MAX_ICE_SERVERS) break;
    if (!entry || typeof entry !== 'object') continue;
    const rawUrls = typeof entry.urls === 'string'
      ? [entry.urls]
      : Array.isArray(entry.urls)
        ? entry.urls
        : [];
    const urls = [];
    for (const item of rawUrls) {
      if (typeof item !== 'string') continue;
      const trimmed = item.trim();
      if (!trimmed || trimmed.length > MAX_URL_LENGTH || !ICE_URL_RE.test(trimmed)) continue;
      if (!urls.includes(trimmed)) urls.push(trimmed);
    }
    if (!urls.length) continue;
    const server = { urls };
    if (typeof entry.username === 'string' && entry.username.length > 0 && entry.username.length <= MAX_CRED_LENGTH) {
      server.username = entry.username;
    }
    if (typeof entry.credential === 'string' && entry.credential.length > 0 && entry.credential.length <= MAX_CRED_LENGTH) {
      server.credential = entry.credential;
    }
    out.push(server);
  }
  return out;
}

/**
 * Parses `DSH_GO_STUN_URLS` (comma-separated). Unset returns `DEFAULT_STUN_URLS`;
 * explicitly set to `""` returns `[]` (no default STUN).
 */
export function parseStunUrls(env = process.env) {
  if (env?.DSH_GO_STUN_URLS === undefined) return [...DEFAULT_STUN_URLS];
  if (typeof env.DSH_GO_STUN_URLS !== 'string') return [];
  const urls = [];
  for (const part of env.DSH_GO_STUN_URLS.split(',')) {
    const trimmed = part.trim();
    if (!trimmed || trimmed.length > MAX_URL_LENGTH || !STUN_URL_RE.test(trimmed)) continue;
    if (!urls.includes(trimmed)) urls.push(trimmed);
  }
  return urls;
}

/** STUN entries explicitly configured via `DSH_GO_STUN_URLS` (empty when unset or `""`). */
export function explicitStunIceServers(env = process.env) {
  if (typeof env?.DSH_GO_STUN_URLS !== 'string') return [];
  const urls = parseStunUrls(env);
  return urls.length ? [{ urls }] : [];
}

/** STUN entries for local `RTCPeerConnection` creation (includes defaults unless `DSH_GO_STUN_URLS=""`). */
export function defaultStunIceServers(env = process.env) {
  const urls = parseStunUrls(env);
  return urls.length ? [{ urls }] : [];
}

/** Merges multiple `iceServers` lists in order, deduplicating URLs per `(username, credential)` pair. */
export function mergeIceServers(...lists) {
  const out = [];
  const seen = new Set();
  for (const list of lists) {
    for (const entry of normalizeIceServers(list)) {
      if (out.length >= MAX_ICE_SERVERS) return out;
      const credKey = `${entry.username ?? ''}\0${entry.credential ?? ''}`;
      const urls = [];
      for (const url of entry.urls) {
        const key = `${url}\0${credKey}`;
        if (seen.has(key)) continue;
        seen.add(key);
        urls.push(url);
      }
      if (!urls.length) continue;
      const server = { urls };
      if (entry.username) server.username = entry.username;
      if (entry.credential) server.credential = entry.credential;
      out.push(server);
    }
  }
  return out;
}

function canResolvePackage(name) {
  try {
    localRequire.resolve(name);
    return true;
  } catch {
    return false;
  }
}

/**
 * Synchronous capability check used during Noise IK handshake to decide whether to advertise `caps: ['p2p']`.
 * Does not eagerly load the WebRTC stack.
 */
export function hasRtcFactory({ rtcFactory, env = process.env } = {}) {
  if (isP2pDisabled(env)) return false;
  if (rtcFactory !== undefined) {
    return typeof rtcFactory === 'function' || typeof rtcFactory?.createPeerConnection === 'function';
  }
  if (existsSync(WERIFT_VENDOR)) return true;
  if (env?.DSH_GO_DISABLE_NATIVE_RTC !== '1') {
    nativeProbe ??= canResolvePackage('@roamhq/wrtc');
    if (nativeProbe) return true;
  }
  weriftProbe ??= canResolvePackage('werift');
  return weriftProbe;
}

async function loadNativeWrtc() {
  nativeModulePromise ??= import('@roamhq/wrtc').then(mod => {
    const RTCPeerConnection = mod.RTCPeerConnection ?? mod.default?.RTCPeerConnection;
    return typeof RTCPeerConnection === 'function' ? RTCPeerConnection : null;
  }).catch(() => null);
  return nativeModulePromise;
}

async function loadWerift() {
  weriftModulePromise ??= (async () => {
    if (existsSync(WERIFT_VENDOR)) {
      try {
        const mod = await import(WERIFT_VENDOR.href);
        const RTCPeerConnection = mod.RTCPeerConnection ?? mod.default?.RTCPeerConnection;
        if (typeof RTCPeerConnection === 'function') return RTCPeerConnection;
      } catch { /* fall back to package import */ }
    }
    try {
      const mod = await import('werift');
      const RTCPeerConnection = mod.RTCPeerConnection ?? mod.default?.RTCPeerConnection;
      if (typeof RTCPeerConnection === 'function') return RTCPeerConnection;
    } catch { /* unavailable */ }
    return null;
  })();
  return weriftModulePromise;
}

/**
 * Lazily resolves an `RTCPeerConnection` factory `(config) => pc | Promise<pc>`:
 * 1. Injectable `rtcFactory` option.
 * 2. Optional native `@roamhq/wrtc` (unless `DSH_GO_DISABLE_NATIVE_RTC=1`).
 * 3. Vendored pure-JS ESM `werift-dc.mjs` (or dynamic `werift` fallback).
 */
export async function resolveRtcFactory({ rtcFactory, env = process.env } = {}) {
  if (isP2pDisabled(env)) return null;
  if (rtcFactory !== undefined) {
    if (typeof rtcFactory === 'function') return rtcFactory;
    if (typeof rtcFactory?.createPeerConnection === 'function') {
      return config => rtcFactory.createPeerConnection(config);
    }
    return null;
  }
  if (env?.DSH_GO_DISABLE_NATIVE_RTC !== '1') {
    const NativePC = await loadNativeWrtc();
    if (NativePC) return config => new NativePC(config);
  }
  const WeriftPC = await loadWerift();
  if (WeriftPC) {
    // Standard W3C trickle ICE (non-blocking setLocalDescription) and explicit iceServers control
    // so `DSH_GO_STUN_URLS=""` never falls back to werift's built-in Google STUN default.
    return config => new WeriftPC({
      ...config,
      compatibility: 'standard',
      iceUseDefaultStunServer: false,
    });
  }
  return null;
}
