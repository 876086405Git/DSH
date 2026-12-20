// Zero-dependency REST + dsh-pairing-v1 client for ds-harness-remote servers (/api/v1/*).
// Uses Node 22 built-in fetch and node:crypto, matching packages/dsh_remote/lib/src/server/server_api.dart
// and pairing/device_pairing.dart byte for byte.
import { createHash, createHmac, hkdfSync } from 'node:crypto';
import { isIPv4, isIPv6 } from 'node:net';
import { dh } from '../gateway/noise.js';
import { normalizeIceServers } from '../gateway/rtc.js';
import { fromBase64Url, IDENTITY_KEY_RE, uuidV7 } from './protocol.js';

export const DEFAULT_REMOTE_SERVER = 'https://dsh.r2049.cn';
export const DEVICE_PAIRING_PROTOCOL = 'dsh-pairing-v1';
export const DEVICE_PAIRING_QR_FORMAT = 'fragment-ticket-v1';

const UUID_RE = /^[0-9a-f]{8}-[0-9a-f]{4}-[1-8][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/i;
const ULID_RE = /^[0-9A-HJKMNP-TV-Z]{26}$/i;
const PLATFORM_RE = /^[a-z0-9][a-z0-9._-]*$/;
const PROVIDER_ID_RE = /^[a-zA-Z0-9][a-zA-Z0-9_-]{0,127}$/;
const EIGHT_DIGITS_RE = /^[0-9]{8}$/;

export class RemoteApiError extends Error {
  constructor(code, message, { status = null, retryable = false } = {}) {
    super(message || code);
    this.name = 'RemoteApiError';
    this.code = code;
    this.status = status;
    this.retryable = retryable;
  }

  get isAuthFailure() {
    return this.code === 'AUTH_INVALID' || this.code === 'TOKEN_EXPIRED'
      || this.code === 'AUTH_REQUIRED' || this.code === 'ACCOUNT_AUTH_REQUIRED';
  }
}

// ── Server URL normalization (matches server_api.dart) ──────────────────────

function isPrivateIPv4(a, b) {
  return a === 10 || a === 127
    || (a === 172 && b >= 16 && b <= 31)
    || (a === 192 && b === 168)
    || (a === 169 && b === 254)
    || (a === 100 && b >= 64 && b <= 127);
}

function parseIPv6Groups(address) {
  const bare = address.toLowerCase();
  const split = bare.split('::');
  if (split.length > 2) return null;
  const expand = part => {
    if (!part) return [];
    const out = [];
    for (const item of part.split(':')) {
      if (item.includes('.')) {
        if (!isIPv4(item)) return null;
        const octets = item.split('.').map(Number);
        out.push((octets[0] << 8) | octets[1], (octets[2] << 8) | octets[3]);
      } else {
        const v = Number.parseInt(item, 16);
        if (!/^[0-9a-f]{1,4}$/.test(item) || Number.isNaN(v)) return null;
        out.push(v);
      }
    }
    return out;
  };
  const left = expand(split[0]);
  const right = split.length === 2 ? expand(split[1]) : [];
  if (!left || !right) return null;
  const missing = 8 - left.length - right.length;
  if (split.length === 1 ? missing !== 0 : missing < 1) return null;
  return [...left, ...new Array(missing).fill(0), ...right];
}

function isPrivateHost(hostname) {
  const host = hostname.toLowerCase();
  const bare = host.startsWith('[') && host.endsWith(']') ? host.slice(1, -1) : host;
  if (isIPv4(bare)) {
    const [a, b] = bare.split('.').map(Number);
    return isPrivateIPv4(a, b);
  }
  if (isIPv6(bare)) {
    const g = parseIPv6Groups(bare);
    if (!g) return false;
    const zeroPrefix = g.slice(0, 5).every(x => x === 0);
    if (zeroPrefix && g[5] === 0 && g[6] === 0 && g[7] === 1) return true; // ::1
    if ((g[0] & 0xfe00) === 0xfc00) return true; // fc00::/7
    if ((g[0] & 0xffc0) === 0xfe80) return true; // fe80::/10
    if (zeroPrefix && g[5] === 0xffff) return isPrivateIPv4(g[6] >> 8, g[6] & 0xff);
    return false;
  }
  return host === 'localhost' || host.endsWith('.local') || host.endsWith('.test') || host.endsWith('.localhost');
}

/** Normalizes a server URL to a bare origin without trailing slash. */
export function normalizeServerUrl(input = DEFAULT_REMOTE_SERVER) {
  let text = String(input ?? '').trim();
  while (text.endsWith('/')) text = text.slice(0, -1);
  if (!text) throw new RemoteApiError('INVALID_ARGUMENT', 'serverUrl is empty');
  if (!/^[a-z][a-z\d+.-]*:\/\//i.test(text)) text = `https://${text}`;
  let url;
  try { url = new URL(text); }
  catch { throw new RemoteApiError('INVALID_ARGUMENT', 'invalid serverUrl'); }
  if (url.username || url.password || url.search || url.hash || (url.pathname && url.pathname !== '/')) {
    throw new RemoteApiError('INVALID_ARGUMENT', 'serverUrl must be a bare origin');
  }
  const scheme = url.protocol.toLowerCase();
  if (scheme !== 'https:' && !(scheme === 'http:' && isPrivateHost(url.hostname))) {
    throw new RemoteApiError('INVALID_ARGUMENT', 'serverUrl must use HTTPS (HTTP only for local/private hosts)');
  }
  if (!url.hostname) throw new RemoteApiError('INVALID_ARGUMENT', 'serverUrl must include a host');
  return url.origin;
}

export function controlSocketUrl(origin) {
  const canonical = normalizeServerUrl(origin);
  return `${canonical.replace(/^http/, 'ws')}/ws/v1/connect`;
}

export function isAuthEntryPath(value) {
  if (typeof value !== 'string' || !value.startsWith('/api/v1/auth/') || /[\u0000-\u001f\u007f\s\\#]/.test(value)) {
    return false;
  }
  return !value.split('?')[0].split('/').some(seg => seg === '.' || seg === '..' || seg.includes('%'));
}

// ── dsh-pairing-v1 Proof (verified against fixtures/pairing/proof_v1.json) ──

function keyBuffer(value) {
  const buf = typeof value === 'string' ? fromBase64Url(value) : Buffer.from(value);
  if (buf.length !== 32) throw new RemoteApiError('INVALID_KEY', 'X25519 key must be 32 bytes.');
  return buf;
}

export function computePairingProofKey(privateKey, serverPublicKey, sessionId, side = 'host') {
  if (side !== 'host' && side !== 'mobile') throw new RemoteApiError('INVALID_ARGUMENT', 'side must be host or mobile');
  if (typeof sessionId !== 'string' || !sessionId) throw new RemoteApiError('INVALID_ARGUMENT', 'sessionId is required');
  const shared = dh(keyBuffer(privateKey), keyBuffer(serverPublicKey));
  try {
    return Buffer.from(hkdfSync(
      'sha256',
      shared,
      Buffer.from(sessionId, 'utf8'),
      Buffer.from(`dsh-pairing-v1/${side}`, 'utf8'),
      32,
    ));
  } finally {
    shared.fill(0);
  }
}

export function computePairingProof(privateKey, serverPublicKey, sessionId, path, rawBody, side = 'host') {
  const key = computePairingProofKey(privateKey, serverPublicKey, sessionId, side);
  const bodyHash = createHash('sha256').update(Buffer.from(rawBody, 'utf8')).digest('hex');
  return createHmac('sha256', key)
    .update(`POST\n${path}\n${bodyHash}`, 'utf8')
    .digest('base64url');
}

// ── Validation helpers ──────────────────────────────────────────────────────

function parseTokenPair(input) {
  if (!input || typeof input !== 'object' || Array.isArray(input)) {
    throw new RemoteApiError('INVALID_MESSAGE', 'The server returned invalid device credentials.');
  }
  const okToken = v => typeof v === 'string' && Buffer.byteLength(v, 'utf8') >= 16 && Buffer.byteLength(v, 'utf8') <= 8192;
  const okExpiry = v => Number.isSafeInteger(v) && v > 0;
  if (!okToken(input.accessToken) || !okToken(input.refreshToken)
    || !okExpiry(input.accessTokenExpiresAt) || !okExpiry(input.refreshTokenExpiresAt)) {
    throw new RemoteApiError('INVALID_MESSAGE', 'The server returned invalid device credentials.');
  }
  return {
    accessToken: input.accessToken,
    accessTokenExpiresAt: input.accessTokenExpiresAt,
    refreshToken: input.refreshToken,
    refreshTokenExpiresAt: input.refreshTokenExpiresAt,
  };
}

export function validateDescriptor(d) {
  if (!d || typeof d !== 'object') throw new RemoteApiError('INVALID_ARGUMENT', 'descriptor is required');
  if (typeof d.deviceId !== 'string' || (!UUID_RE.test(d.deviceId) && !ULID_RE.test(d.deviceId))) {
    throw new RemoteApiError('INVALID_ARGUMENT', 'deviceId must be a UUID or ULID');
  }
  if (typeof d.name !== 'string' || !d.name.trim() || Buffer.byteLength(d.name, 'utf8') > 128) {
    throw new RemoteApiError('INVALID_ARGUMENT', 'name must be 1..128 bytes');
  }
  if (d.role !== 'host' && d.role !== 'client') throw new RemoteApiError('INVALID_ARGUMENT', 'role must be host or client');
  if (typeof d.platform !== 'string' || d.platform.length > 64 || !PLATFORM_RE.test(d.platform)) {
    throw new RemoteApiError('INVALID_ARGUMENT', 'platform is invalid');
  }
  if (typeof d.identityKey !== 'string' || !IDENTITY_KEY_RE.test(d.identityKey)) {
    throw new RemoteApiError('INVALID_ARGUMENT', 'identityKey is invalid');
  }
  if (d.clientVersion !== undefined && d.clientVersion !== null) {
    if (typeof d.clientVersion !== 'string' || !d.clientVersion || Buffer.byteLength(d.clientVersion, 'utf8') > 64) {
      throw new RemoteApiError('INVALID_ARGUMENT', 'clientVersion is invalid');
    }
  }
}

function gatewayOrigin(serverOrigin, value) {
  if (typeof value !== 'string') return null;
  let uri;
  try { uri = new URL(value); } catch { return null; }
  if (!uri.hostname || uri.hostname.includes('%')) return null;
  if (uri.protocol !== 'https:' && !(uri.protocol === 'http:' && uri.origin === serverOrigin)) return null;
  return uri.origin === value ? uri.origin : null;
}

function parseHostGateway(serverOrigin, body) {
  const invalid = () => new RemoteApiError('INVALID_MESSAGE', 'The Server returned an invalid Host gateway.');
  if (!body || typeof body !== 'object' || (body.lane !== 'standard' && body.lane !== 'pro')) throw invalid();
  const standard = body.lane === 'standard';
  if (Object.hasOwn(body, 'gatewayId') && body.gatewayId !== undefined) {
    if (!standard || typeof body.gatewayId !== 'string' || !body.gatewayId.trim()) throw invalid();
  } else if (standard && !Object.hasOwn(body, 'deviceWsUrl')
    && (!Object.hasOwn(body, 'apiBaseUrl') || body.apiBaseUrl === serverOrigin)) {
    return serverOrigin;
  }
  const origin = gatewayOrigin(serverOrigin, body.apiBaseUrl);
  if (!origin || body.deviceWsUrl !== controlSocketUrl(origin)) throw invalid();
  return origin;
}

function statusFallbackCode(status) {
  if (status === 401) return 'AUTH_INVALID';
  if (status === 403) return 'AUTH_REQUIRED';
  if (status === 404) return 'DEVICE_NOT_FOUND';
  if (status === 409) return 'DEVICE_OWNERSHIP_REQUIRED';
  return status >= 500 ? 'CONNECTION_FAILED' : 'INVALID_MESSAGE';
}

// ── RemoteServerApi ─────────────────────────────────────────────────────────

export class RemoteServerApi {
  #refreshInFlight = new Map(); // deviceId -> Promise<tokens>

  constructor(serverUrl = DEFAULT_REMOTE_SERVER, { timeoutMs = 10_000, fetchImpl = globalThis.fetch } = {}) {
    this.serverUrl = normalizeServerUrl(serverUrl);
    this.timeoutMs = timeoutMs;
    this.fetch = fetchImpl;
  }

  async #request(method, path, { body, rawJson, headers = {}, bearer, gateway } = {}) {
    const base = gateway ?? this.serverUrl;
    let url;
    try { url = new URL(path, base); }
    catch { throw new RemoteApiError('INVALID_MESSAGE', 'Invalid server request path.'); }
    if (url.origin !== base) {
      throw new RemoteApiError('INVALID_MESSAGE', 'Refusing a cross-origin Server request.');
    }
    const reqHeaders = { accept: 'application/json', ...headers };
    if (bearer) reqHeaders.authorization = `Bearer ${bearer}`;
    let payload;
    if (rawJson !== undefined) {
      payload = rawJson;
      reqHeaders['content-type'] = 'application/json';
    } else if (body !== undefined) {
      payload = JSON.stringify(body);
      reqHeaders['content-type'] = 'application/json';
    }
    let response;
    try {
      response = await this.fetch(url, {
        method,
        headers: reqHeaders,
        body: payload,
        redirect: 'manual',
        signal: AbortSignal.timeout(this.timeoutMs),
      });
    } catch (err) {
      throw new RemoteApiError('CONNECTION_FAILED', `Server request failed: ${err?.message ?? err}`, { retryable: true });
    }
    const text = await response.text().catch(() => '');
    let decoded = null;
    if (text) {
      try { decoded = JSON.parse(text); }
      catch {
        if (response.status >= 200 && response.status < 300) {
          throw new RemoteApiError('INVALID_MESSAGE', 'The server returned invalid JSON.', { status: response.status });
        }
      }
    }
    if (response.status >= 200 && response.status < 300) return decoded;
    const errObj = decoded && typeof decoded.error === 'object' ? decoded.error : null;
    const serverCode = (typeof errObj?.code === 'string' && errObj.code)
      || (typeof decoded?.code === 'string' && decoded.code)
      || null;
    let code;
    if (response.status === 429) code = 'RATE_LIMITED';
    else if (response.status === 405) code = 'METHOD_NOT_FOUND';
    else if (response.status === 404
      && (path.startsWith('/api/v1/routing/hosts/') || path.startsWith('/api/v1/device-memberships/'))
      && !serverCode) code = 'NOT_FOUND';
    else code = serverCode ?? statusFallbackCode(response.status);
    const message = (typeof errObj?.message === 'string' && errObj.message)
      || (typeof decoded?.detail === 'string' && decoded.detail)
      || (typeof decoded?.message === 'string' && decoded.message)
      || `The server rejected the request (HTTP ${response.status}).`;
    throw new RemoteApiError(code, message, {
      status: response.status,
      retryable: errObj?.retryable === true || response.status >= 500 || response.status === 429,
    });
  }

  /** `GET /api/v1/auth/oauth/providers` (with legacy 404 fallback). */
  async loginProviders() {
    let body;
    try {
      body = await this.#request('GET', '/api/v1/auth/oauth/providers');
    } catch (err) {
      if (!(err instanceof RemoteApiError) || err.status !== 404) throw err;
      const legacy = [];
      for (const [id, displayName, statusPath, startUrl] of [
        ['zhihu', '知乎', '/api/v1/auth/oauth/status', '/api/v1/auth/oauth/start'],
        ['github', 'GitHub', '/api/v1/auth/oauth/github/status', '/api/v1/auth/oauth/github/start'],
      ]) {
        try {
          const res = await this.#request('GET', statusPath);
          if (res?.configured === true) {
            legacy.push({
              id, displayName, startUrl,
              qrStartUrl: `/api/v1/auth/oauth/qr/start?provider=${id}`,
              supportsQrLogin: true,
            });
          }
        } catch (inner) {
          if (inner instanceof RemoteApiError && inner.status === 404) continue;
          throw inner;
        }
      }
      return {
        providers: legacy,
        capabilities: { devicePairing: null, devicePairingQr: null },
        supportsPairing: false,
      };
    }
    if (!body || !Array.isArray(body.items)) {
      throw new RemoteApiError('INVALID_MESSAGE', 'The server returned invalid OAuth providers.');
    }
    const seen = new Set();
    const providers = body.items.map(item => {
      if (!item || typeof item !== 'object'
        || typeof item.id !== 'string' || !PROVIDER_ID_RE.test(item.id) || seen.has(item.id)
        || typeof item.displayName !== 'string' || !item.displayName.trim() || item.displayName.length > 128
        || !isAuthEntryPath(item.startUrl)
        || (item.qrStartUrl != null && !isAuthEntryPath(item.qrStartUrl))) {
        throw new RemoteApiError('INVALID_MESSAGE', 'The server returned invalid OAuth providers.');
      }
      seen.add(item.id);
      return {
        id: item.id,
        displayName: item.displayName,
        startUrl: item.startUrl,
        qrStartUrl: item.qrStartUrl ?? null,
        supportsQrLogin: item.qrStartUrl != null,
      };
    });
    const rawCaps = body.capabilities;
    if (rawCaps != null && (typeof rawCaps !== 'object' || Array.isArray(rawCaps))) {
      throw new RemoteApiError('INVALID_MESSAGE', 'The server returned invalid sign-in capabilities.');
    }
    const capabilities = {
      devicePairing: typeof rawCaps?.devicePairing === 'string' ? rawCaps.devicePairing : null,
      devicePairingQr: typeof rawCaps?.devicePairingQr === 'string' ? rawCaps.devicePairingQr : null,
    };
    return {
      providers,
      capabilities,
      supportsPairing: capabilities.devicePairing === DEVICE_PAIRING_PROTOCOL,
    };
  }

  /** `POST <qrStartUrl>` -> `{ qrId, scanUrl, expiresIn, expiresAt, provider }`. */
  async startOAuthQr(provider) {
    let target = provider;
    if (typeof provider === 'string' || !provider) {
      const { providers } = await this.loginProviders();
      const qrCapable = providers.filter(p => p.supportsQrLogin);
      target = provider ? qrCapable.find(p => p.id === provider) : qrCapable[0];
      if (!target) {
        throw new RemoteApiError('OAUTH_PROVIDER_UNAVAILABLE', 'No QR sign-in provider is available on this Server.');
      }
    }
    if (!target.qrStartUrl || !isAuthEntryPath(target.qrStartUrl)) {
      throw new RemoteApiError('INVALID_MESSAGE', 'This provider does not support QR sign-in.');
    }
    const body = await this.#request('POST', target.qrStartUrl, { body: {} });
    const qrId = body?.qrId;
    const expiresIn = body?.expiresIn;
    const scanUrl = body?.scanUrl;
    let parsedScan;
    try { parsedScan = typeof scanUrl === 'string' && !/[\u0000-\u001f\u007f]/.test(scanUrl) ? new URL(scanUrl) : null; }
    catch { parsedScan = null; }
    if (typeof qrId !== 'string' || qrId.length < 20
      || !Number.isSafeInteger(expiresIn) || expiresIn <= 0
      || !parsedScan || parsedScan.origin !== this.serverUrl
      || (body.provider != null && body.provider !== target.id)) {
      throw new RemoteApiError('INVALID_MESSAGE', 'The server returned an invalid QR sign-in session.');
    }
    return {
      qrId,
      scanUrl: parsedScan.toString(),
      expiresIn,
      expiresAt: Date.now() + expiresIn * 1000,
      provider: target.id,
    };
  }

  /** `GET /api/v1/auth/oauth/qr/<qrId>`. */
  async pollOAuthQr(qrId) {
    const body = await this.#request('GET', `/api/v1/auth/oauth/qr/${encodeURIComponent(qrId)}`);
    if (body?.status === 'pending') return { status: 'pending' };
    if (body?.status === 'expired') return { status: 'expired' };
    if (body?.status === 'complete' && typeof body.token === 'string' && body.token.length >= 16) {
      return { status: 'complete', token: body.token };
    }
    throw new RemoteApiError('INVALID_MESSAGE', 'The server returned an invalid QR sign-in status.');
  }

  /**
   * `POST /api/v1/auth/login`.
   * Returns `{ kind: 'ok', token, account, expiresAt }` or `{ kind: '2fa', challengeToken, message }`.
   */
  async loginWithPassword(email, password) {
    const body = await this.#request('POST', '/api/v1/auth/login', {
      body: { email: String(email ?? '').trim(), password: String(password ?? '') },
    });
    const challenge = (typeof body?.challenge === 'string' && body.challenge)
      || (typeof body?.challengeToken === 'string' && body.challengeToken)
      || '';
    if (body && typeof body === 'object' && !body.token && challenge) {
      return {
        kind: '2fa',
        challengeToken: challenge,
        message: typeof body.message === 'string' && body.message ? body.message : 'Two-factor authentication required.',
      };
    }
    if (body?.requires2fa === true || body?.needs2fa === true || body?.twoFactorRequired === true || body?.status === '2fa_required') {
      if (!challenge) {
        throw new RemoteApiError('INVALID_MESSAGE', 'The server returned an invalid 2FA challenge.');
      }
      return {
        kind: '2fa',
        challengeToken: challenge,
        message: typeof body.message === 'string' && body.message ? body.message : 'Two-factor authentication required.',
      };
    }
    if (typeof body?.token !== 'string' || body.token.length < 16 || typeof body?.account !== 'string' || !body.account) {
      throw new RemoteApiError('INVALID_MESSAGE', 'The server returned an invalid account login.');
    }
    return {
      kind: 'ok',
      token: body.token,
      account: body.account,
      expiresAt: Number.isSafeInteger(body.expiresAt) ? body.expiresAt : null,
    };
  }

  /** `POST /api/v1/auth/2fa/verify`. */
  async verify2fa(challengeToken, code) {
    const body = await this.#request('POST', '/api/v1/auth/2fa/verify', {
      body: { challenge: String(challengeToken ?? ''), code: String(code ?? '').trim() },
    });
    if (typeof body?.token !== 'string' || body.token.length < 16 || typeof body?.account !== 'string' || !body.account) {
      throw new RemoteApiError('INVALID_MESSAGE', 'The server returned an invalid 2FA verification response.');
    }
    return {
      token: body.token,
      account: body.account,
      expiresAt: Number.isSafeInteger(body.expiresAt) ? body.expiresAt : null,
    };
  }

  /** `GET /api/v1/auth/me`. */
  async me(accountToken) {
    const body = await this.#request('GET', '/api/v1/auth/me', { bearer: accountToken });
    if (typeof body?.account !== 'string' || !body.account) {
      throw new RemoteApiError('INVALID_MESSAGE', 'The server returned an invalid account profile.');
    }
    return { account: body.account };
  }

  /** `POST /api/v1/devices/register`. */
  async registerDevice(accountToken, descriptor) {
    validateDescriptor(descriptor);
    const body = await this.#request('POST', '/api/v1/devices/register', {
      bearer: accountToken,
      body: { v: 1, device: descriptor },
    });
    return parseTokenPair(body);
  }

  /** `POST /api/v1/devices/register-owned-role`. */
  async registerOwnedRole(deviceAccessToken, descriptor) {
    validateDescriptor(descriptor);
    const body = await this.#request('POST', '/api/v1/devices/register-owned-role', {
      bearer: deviceAccessToken,
      body: { v: 1, device: descriptor },
    });
    return parseTokenPair(body);
  }

  /** `POST /api/v1/auth/refresh`, single-flight per `deviceId` (refresh tokens rotate!). */
  refreshTokens(deviceId, refreshToken) {
    const existing = this.#refreshInFlight.get(deviceId);
    if (existing) return existing;
    const pending = this.#request('POST', '/api/v1/auth/refresh', {
      body: { deviceId, refreshToken },
    }).then(parseTokenPair).finally(() => {
      if (this.#refreshInFlight.get(deviceId) === pending) this.#refreshInFlight.delete(deviceId);
    });
    this.#refreshInFlight.set(deviceId, pending);
    return pending;
  }

  /** `GET /api/v1/devices`. */
  async listDevices(clientAccessToken) {
    const body = await this.#request('GET', '/api/v1/devices', { bearer: clientAccessToken });
    if (!body || !Array.isArray(body.items)) {
      throw new RemoteApiError('INVALID_MESSAGE', 'The server returned an invalid device list.');
    }
    return body.items
      .filter(item => item && typeof item === 'object' && item.role === 'host'
        && typeof item.deviceId === 'string' && typeof item.name === 'string'
        && typeof item.platform === 'string' && typeof item.membershipId === 'string' && item.membershipId)
      .map(item => ({
        deviceId: item.deviceId,
        name: item.name,
        platform: item.platform,
        membershipId: item.membershipId,
        online: item.online === true,
        clientVersion: typeof item.clientVersion === 'string' ? item.clientVersion : null,
        harnessVersion: typeof item.harnessVersion === 'string' ? item.harnessVersion : null,
        lastSeenAt: Number.isSafeInteger(item.lastSeenAt) && item.lastSeenAt > 0 ? item.lastSeenAt : null,
      }));
  }

  /** `GET /api/v1/devices/<id>` (with `/presence` fallback when `online` is omitted). */
  async getDeviceDescriptor(accessToken, deviceId) {
    const encoded = encodeURIComponent(deviceId);
    const item = await this.#request('GET', `/api/v1/devices/${encoded}`, { bearer: accessToken });
    if (!item || typeof item !== 'object'
      || (item.role !== 'host' && item.role !== 'client')
      || typeof item.deviceId !== 'string' || !item.deviceId
      || typeof item.name !== 'string' || !item.name
      || typeof item.platform !== 'string'
      || typeof item.identityKey !== 'string' || !item.identityKey
      || typeof item.membershipId !== 'string' || !item.membershipId) {
      throw new RemoteApiError('INVALID_MESSAGE', 'The server returned an invalid peer descriptor.');
    }
    let presence = item;
    if (typeof item.online !== 'boolean') {
      const p = await this.#request('GET', `/api/v1/devices/${encoded}/presence`, { bearer: accessToken });
      if (!p || typeof p.online !== 'boolean' || (p.deviceId != null && p.deviceId !== deviceId)) {
        throw new RemoteApiError('INVALID_MESSAGE', 'The server returned invalid device presence.');
      }
      presence = p;
    }
    return {
      deviceId: item.deviceId,
      name: item.name,
      role: item.role,
      platform: item.platform,
      identityKey: item.identityKey,
      membershipId: item.membershipId,
      online: presence.online,
      lastSeenAt: Number.isSafeInteger(presence.lastSeenAt) && presence.lastSeenAt > 0 ? presence.lastSeenAt : null,
      clientVersion: typeof item.clientVersion === 'string' ? item.clientVersion : null,
      harnessVersion: typeof item.harnessVersion === 'string' ? item.harnessVersion : null,
    };
  }

  /** `GET /api/v1/routing/hosts/<hostId>`, returning configured server on legacy 404/no-endpoint. */
  async discoverHostGateway(accessToken, hostId) {
    try {
      const body = await this.#request('GET', `/api/v1/routing/hosts/${encodeURIComponent(hostId)}`, {
        bearer: accessToken,
        headers: { 'cache-control': 'no-store' },
      });
      return parseHostGateway(this.serverUrl, body);
    } catch (err) {
      if (err instanceof RemoteApiError && err.status === 404
        && ['METHOD_NOT_FOUND', 'NOT_FOUND', 'REQUEST_FAILED', 'INVALID_MESSAGE'].includes(err.code)) {
        return this.serverUrl;
      }
      throw err;
    }
  }

  /** `GET /api/v1/turn/credentials?connection_id=<id>`. */
  async getTurnCredentials(accessToken, connectionId, { gateway } = {}) {
    if (gateway && !gatewayOrigin(this.serverUrl, gateway)) {
      throw new RemoteApiError('INVALID_MESSAGE', 'Invalid TURN gateway origin.');
    }
    const body = await this.#request('GET', `/api/v1/turn/credentials?connection_id=${encodeURIComponent(connectionId)}`, {
      bearer: accessToken,
      gateway,
    });
    return normalizeIceServers(body?.iceServers);
  }

  /** `DELETE /api/v1/devices/self`. */
  async revokeSelf(deviceAccessToken) {
    await this.#request('DELETE', '/api/v1/devices/self', { bearer: deviceAccessToken });
  }

  /** `DELETE /api/v1/device-memberships/<peerDeviceId>` (device-pairing-v1 §6). */
  async revokeMembership(deviceAccessToken, peerDeviceId) {
    await this.#request('DELETE', `/api/v1/device-memberships/${encodeURIComponent(peerDeviceId)}`, {
      bearer: deviceAccessToken,
    });
  }

  // ── dsh-pairing-v1 Host-Side Pairing ──────────────────────────────────────

  async createPairingSession(hostDescriptor, { supportsShortQr = true } = {}) {
    validateDescriptor(hostDescriptor);
    const body = await this.#request('POST', '/api/v1/device-pairing/sessions', {
      body: { v: 1, device: hostDescriptor },
    });
    if (!body || typeof body !== 'object'
      || (body.v !== undefined && body.v !== 1)
      || typeof body.sessionId !== 'string' || !UUID_RE.test(body.sessionId)
      || typeof body.serverPublicKey !== 'string' || !IDENTITY_KEY_RE.test(body.serverPublicKey)
      || typeof body.scanSecret !== 'string' || !IDENTITY_KEY_RE.test(body.scanSecret)
      || !Number.isSafeInteger(body.expiresAt)) {
      throw new RemoteApiError('PAIRING_FAILED', 'The Server returned an invalid pairing session.');
    }
    if (body.host && (body.host.deviceId !== hostDescriptor.deviceId || body.host.identityKey !== hostDescriptor.identityKey)) {
      throw new RemoteApiError('PAIRING_IDENTITY_MISMATCH', 'Pairing session host descriptor mismatch.');
    }
    const hostObj = body.host ?? hostDescriptor;
    const qrText = typeof body.qrText === 'string' && body.qrText
      ? body.qrText
      : supportsShortQr
        ? `${this.serverUrl}/pair#v1.${body.scanSecret}`
        : JSON.stringify({
            type: 'dsh.remote.pairing',
            serverUrl: this.serverUrl,
            v: 1,
            sessionId: body.sessionId,
            expiresAt: body.expiresAt,
            serverPublicKey: body.serverPublicKey,
            scanSecret: body.scanSecret,
            host: hostObj,
          });
    return {
      sessionId: body.sessionId,
      expiresAt: body.expiresAt,
      serverPublicKey: body.serverPublicKey,
      scanSecret: body.scanSecret,
      host: hostObj,
      qrText,
    };
  }

  async #pairingHostPost(session, privateKey, operation, rawJson) {
    const path = `/api/v1/device-pairing/sessions/${session.sessionId}/${operation}`;
    const proof = computePairingProof(privateKey, session.serverPublicKey, session.sessionId, path, rawJson, 'host');
    return this.#request('POST', path, {
      rawJson,
      headers: { 'X-DSH-Pairing-Proof': proof },
    });
  }

  async pollPairingStatus(session, privateKey) {
    return this.#pairingHostPost(session, privateKey, 'host/status', '{}');
  }

  async confirmPairing(session, privateKey, code, submissionId = uuidV7()) {
    const clean = String(code ?? '').trim();
    if (!EIGHT_DIGITS_RE.test(clean)) {
      throw new RemoteApiError('INVALID_ARGUMENT', 'Verification code must be exactly 8 ASCII digits.');
    }
    // Exact key order matching fixtures/pairing/proof_v1.json vector 3.
    const rawJson = JSON.stringify({ submissionId, verificationCode: clean });
    return this.#pairingHostPost(session, privateKey, 'host/confirm', rawJson);
  }

  async cancelPairing(session, privateKey) {
    return this.#pairingHostPost(session, privateKey, 'host/cancel', '{}');
  }
}

export { parseTokenPair };
