// Manages this agent-host's built-in ds-harness-remote account:
// - chmod-0600 persistence in <dataRoot>/remote/account.json (zero secret exposure over HTTP)
// - Same-key identity unification: host uses gateway.key by default, auto-rotating only on 409/revocation
// - Companion role:'client' enrollment via register-owned-role (gracefully skipped on hostOnly pairing)
// - HostTunnel + multi-host ClientHivePool + /dsh-go/v1/remote-account REST & SSE route.
import { EventEmitter } from 'node:events';
import { chmodSync, mkdirSync, readFileSync, renameSync, writeFileSync } from 'node:fs';
import { join } from 'node:path';
import { setTimeout as delay } from 'node:timers/promises';
import { generateKey } from '../gateway/noise.js';
import { ClientHivePool } from './client-hive.js';
import { HostTunnel } from './host-tunnel.js';
import {
  formatFingerprint, fromBase64Url, identityFingerprint, IDENTITY_KEY_RE,
  pairingFingerprint, remoteClientVersion, toBase64Url, uuidV7,
} from './protocol.js';
import {
  DEFAULT_REMOTE_SERVER, DEVICE_PAIRING_QR_FORMAT, normalizeServerUrl, parseTokenPair,
  RemoteApiError, RemoteServerApi,
} from './server-api.js';

const ROTATE_ON_CODES = new Set(['DEVICE_REVOKED', 'PEER_IDENTITY_MISMATCH', 'DEVICE_OWNERSHIP_REQUIRED']);
const HOST_ONLY_FALLBACK_CODES = new Set([
  'METHOD_NOT_FOUND', 'NOT_FOUND', 'FORBIDDEN', 'PERMISSION_DENIED',
  'PAIRING_RESTRICTED', 'CAPABILITY_NOT_SUPPORTED', 'AUTH_REQUIRED',
]);

function readJsonFile(path) {
  try { return JSON.parse(readFileSync(path, 'utf8')); } catch { return null; }
}

function saveJsonFile(path, value) {
  const temp = `${path}.${process.pid}.tmp`;
  writeFileSync(temp, JSON.stringify(value, null, 2), { mode: 0o600 });
  renameSync(temp, path);
  chmodSync(path, 0o600);
}

function hostPlatform() {
  const raw = String(process.platform || 'linux').toLowerCase().replace(/[^a-z0-9._-]/g, '');
  return raw || 'linux';
}

function httpStatusForError(err) {
  const code = err?.code;
  if (code === 'INVALID_ARGUMENT' || code === 'bad-request') return 400;
  if (code === 'AUTH_INVALID' || code === 'TOKEN_EXPIRED' || code === 'ACCOUNT_AUTH_REQUIRED') return 401;
  if (code === 'AUTH_REQUIRED' || code === 'FORBIDDEN' || code === 'PERMISSION_DENIED' || code === 'DEVICE_REVOKED') return 403;
  if (code === 'DEVICE_NOT_FOUND' || code === 'PAIRING_NOT_FOUND' || code === 'NOT_FOUND' || code === 'not-found') return 404;
  if (code === 'PEER_IDENTITY_MISMATCH' || code === 'DEVICE_OWNERSHIP_REQUIRED'
    || code === 'PAIRING_CLOSED' || code === 'PAIRING_ACCOUNT_CONFLICT'
    || code === 'PAIRING_UNSUPPORTED' || code === 'OAUTH_PROVIDER_UNAVAILABLE'
    || code === 'HOST_ONLY') return 409;
  if (code === 'RATE_LIMITED') return 429;
  if (Number.isInteger(err?.status) && err.status >= 400 && err.status < 600) return err.status;
  return 502;
}

export class RemoteManager extends EventEmitter {
  #dir;
  #file;
  #hub;
  #gateway;
  #dsh;
  #version;
  #env;
  #rtcFactory;
  #fetchImpl;
  #oauthPollMs;
  #pairingPollMs;
  #logger;

  #store;
  #api;
  #hostTunnel = null;
  #peerPool = new ClientHivePool();
  #refreshPromises = new Map(); // role ('host'|'client') -> Promise<string>
  #hosts = [];
  #authGen = 0;
  #oauthSeq = 0;
  #oauthPending = null; // AbortController while startOAuthQr is in-flight
  #oauth = null; // { providerId, loginUrl, expiresAt, abort, gen, api }
  #pairingSeq = 0;
  #pairingPending = null; // AbortController while startPairing session creation is in-flight
  #pairing = null; // { session, api, gen, fingerprint, status, mobileName, expiresAt, abort }
  #managerError = null;
  #watching = new Map(); // res -> cleanup
  #changed = false;
  #closed = false;

  constructor({
    dataRoot, hub, gateway, dsh, version = '0.1.0', env = process.env, rtcFactory,
    fetchImpl = globalThis.fetch, oauthPollMs = 2000, pairingPollMs = 2500, logger,
  }) {
    super();
    this.#hub = hub;
    this.#gateway = gateway;
    this.#dsh = dsh;
    this.#version = remoteClientVersion(version);
    this.#env = env;
    this.#rtcFactory = rtcFactory;
    this.#fetchImpl = fetchImpl;
    this.#oauthPollMs = oauthPollMs;
    this.#pairingPollMs = pairingPollMs;
    this.#logger = logger;

    this.#dir = join(dataRoot, 'remote');
    mkdirSync(this.#dir, { recursive: true, mode: 0o700 });
    this.#file = join(this.#dir, 'account.json');
    this.#store = this.#loadStore();
    this.#api = new RemoteServerApi(this.#store.serverUrl, { fetchImpl: this.#fetchImpl });

    this.#peerPool.on('change', () => this.#changedSoon());
    if (this.#store.signedIn && this.#store.host?.tokens?.accessToken) {
      this.#startHostTunnel();
    }
  }

  #loadStore() {
    const raw = readJsonFile(this.#file);
    let serverUrl = DEFAULT_REMOTE_SERVER;
    if (typeof raw?.serverUrl === 'string') {
      try { serverUrl = normalizeServerUrl(raw.serverUrl); } catch { /* default */ }
    }
    const host = raw?.host && typeof raw.host === 'object' ? raw.host : {};
    const client = raw?.client && typeof raw.client === 'object' ? raw.client : {};
    const store = {
      v: 1,
      serverUrl,
      signedIn: raw?.signedIn === true,
      account: typeof raw?.account === 'string' ? raw.account : null,
      provider: typeof raw?.provider === 'string' ? raw.provider : null,
      hostOnly: raw?.hostOnly === true,
      host: {
        deviceId: typeof host.deviceId === 'string' && host.deviceId ? host.deviceId : uuidV7(),
        useGatewayKey: host.useGatewayKey !== false,
        privateKey: typeof host.privateKey === 'string' ? host.privateKey : null,
        publicKey: typeof host.publicKey === 'string' ? host.publicKey : null,
        tokens: host.tokens && typeof host.tokens === 'object' ? host.tokens : null,
      },
      client: {
        deviceId: typeof client.deviceId === 'string' && client.deviceId ? client.deviceId : uuidV7(),
        privateKey: typeof client.privateKey === 'string' ? client.privateKey : null,
        publicKey: typeof client.publicKey === 'string' ? client.publicKey : null,
        tokens: client.tokens && typeof client.tokens === 'object' ? client.tokens : null,
      },
      pins: raw?.pins && typeof raw.pins === 'object' && !Array.isArray(raw.pins) ? raw.pins : {},
    };
    if (!store.host.useGatewayKey && (!store.host.privateKey || !store.host.publicKey)) {
      store.host.useGatewayKey = true;
      store.host.privateKey = null;
      store.host.publicKey = null;
    }
    if (!store.client.privateKey || !store.client.publicKey) {
      const k = generateKey();
      store.client.privateKey = toBase64Url(k.privateKey);
      store.client.publicKey = toBase64Url(k.publicKey);
    }
    if (!raw) saveJsonFile(this.#file, store);
    else { try { chmodSync(this.#file, 0o600); } catch { /* ignore */ } }
    return store;
  }

  #saveStore() {
    saveJsonFile(this.#file, this.#store);
  }

  #changedSoon() {
    if (this.#changed || this.#closed) return;
    this.#changed = true;
    queueMicrotask(() => {
      this.#changed = false;
      if (!this.#closed) this.emit('change');
    });
  }

  #apiFor(serverUrl) {
    if (!serverUrl) return this.#api;
    const canonical = normalizeServerUrl(serverUrl);
    if (canonical === this.#api.serverUrl) return this.#api;
    return new RemoteServerApi(canonical, { fetchImpl: this.#fetchImpl });
  }

  // ── Identities & Descriptors ──────────────────────────────────────────────

  #hostKey() {
    if (this.#store.host.useGatewayKey) return this.#gateway.key;
    return {
      privateKey: fromBase64Url(this.#store.host.privateKey),
      publicKey: fromBase64Url(this.#store.host.publicKey),
    };
  }

  #hostPublicKey() {
    return toBase64Url(this.#hostKey().publicKey);
  }

  #rotateHostIdentity() {
    const k = generateKey();
    this.#store.host = {
      deviceId: uuidV7(),
      useGatewayKey: false,
      privateKey: toBase64Url(k.privateKey),
      publicKey: toBase64Url(k.publicKey),
      tokens: null,
    };
    this.#saveStore();
  }

  #clientKey() {
    return {
      privateKey: fromBase64Url(this.#store.client.privateKey),
      publicKey: fromBase64Url(this.#store.client.publicKey),
    };
  }

  #rotateClientIdentity() {
    const k = generateKey();
    this.#store.client = {
      deviceId: uuidV7(),
      privateKey: toBase64Url(k.privateKey),
      publicKey: toBase64Url(k.publicKey),
      tokens: null,
    };
    this.#saveStore();
  }

  async #hostDescriptor() {
    let harnessVersion;
    try {
      const ep = await this.#dsh?.endpoint?.();
      if (ep) harnessVersion = (await this.#dsh.status())?.version ?? undefined;
    } catch { /* ignore */ }
    return {
      deviceId: this.#store.host.deviceId,
      name: this.#gateway.name || 'dsh-go-host',
      role: 'host',
      platform: hostPlatform(),
      identityKey: this.#hostPublicKey(),
      clientVersion: this.#version,
      ...(harnessVersion ? { harnessVersion } : {}),
    };
  }

  #clientDescriptor() {
    return {
      deviceId: this.#store.client.deviceId,
      name: `${this.#gateway.name || 'dsh-go-host'} (Hive)`,
      role: 'client',
      platform: hostPlatform(),
      identityKey: this.#store.client.publicKey,
      clientVersion: this.#version,
    };
  }

  // ── Public State (strictly zero secrets) ──────────────────────────────────

  #status() {
    if (!this.#store.signedIn) return this.#managerError ? 'error' : 'off';
    return this.#hostTunnel?.status ?? (this.#managerError ? 'error' : 'off');
  }

  #error() {
    return this.#hostTunnel?.lastError ?? this.#managerError ?? null;
  }

  state() {
    const connectedIds = this.#peerPool.connectedHostIds;
    const connectedSet = new Set(connectedIds);
    return {
      v: 1,
      serverUrl: this.#store.serverUrl,
      signedIn: this.#store.signedIn,
      account: this.#store.signedIn ? this.#store.account : null,
      provider: this.#store.signedIn ? this.#store.provider : null,
      hostOnly: this.#store.signedIn ? this.#store.hostOnly : false,
      hostDeviceId: this.#store.host.deviceId,
      hostIdentityKey: this.#hostPublicKey(),
      gatewayId: this.#gateway.id,
      status: this.#status(),
      error: this.#error(),
      pairing: this.#pairing ? {
        sessionId: this.#pairing.session.sessionId,
        qrText: this.#pairing.session.qrText,
        fingerprint: this.#pairing.fingerprint,
        status: this.#pairing.status,
        mobileName: this.#pairing.mobileName,
        expiresAt: this.#pairing.expiresAt,
      } : null,
      oauth: this.#oauth ? {
        providerId: this.#oauth.providerId,
        loginUrl: this.#oauth.loginUrl,
        expiresAt: this.#oauth.expiresAt,
      } : null,
      hosts: this.#hosts.map(h => ({ ...h, connected: connectedSet.has(h.id) })),
      connectedHostId: connectedIds[0] ?? null,
      connectedHostIds: connectedIds,
    };
  }

  // ── Token Refresh (single-flight per role) ────────────────────────────────

  #getRoleAccessToken(role, forceRefresh = false) {
    const bucket = role === 'host' ? this.#store.host : this.#store.client;
    const tokens = bucket?.tokens;
    if (!this.#store.signedIn || !tokens?.accessToken) {
      return Promise.reject(new RemoteApiError('ACCOUNT_AUTH_REQUIRED', 'Not signed in to Remote server.'));
    }
    if (!forceRefresh && tokens.accessTokenExpiresAt > Date.now() + 60_000) {
      return Promise.resolve(tokens.accessToken);
    }
    const existing = this.#refreshPromises.get(role);
    if (existing) return existing;

    const gen = this.#authGen;
    const api = this.#api;
    const pending = (async () => {
      if (!tokens.refreshToken || tokens.refreshTokenExpiresAt <= Date.now()) {
        throw new RemoteApiError('ACCOUNT_AUTH_REQUIRED', 'Device refresh token expired; sign in again.');
      }
      const next = await api.refreshTokens(bucket.deviceId, tokens.refreshToken);
      if (this.#closed || gen !== this.#authGen || !this.#store.signedIn || this.#store[role].deviceId !== bucket.deviceId) {
        throw new RemoteApiError('ACCOUNT_AUTH_REQUIRED', 'Sign-in changed during token refresh.');
      }
      this.#store[role].tokens = next;
      this.#saveStore();
      return next.accessToken;
    })().finally(() => {
      if (this.#refreshPromises.get(role) === pending) this.#refreshPromises.delete(role);
    });
    this.#refreshPromises.set(role, pending);
    return pending;
  }

  // ── Host Tunnel Lifecycle ─────────────────────────────────────────────────

  #startHostTunnel() {
    this.#stopHostTunnel();
    if (this.#closed || !this.#store.signedIn || !this.#store.host.tokens?.accessToken) return;
    const tunnel = this.#hostTunnel = new HostTunnel({
      api: this.#api,
      deviceId: this.#store.host.deviceId,
      key: this.#hostKey(),
      getAccessToken: force => this.#getRoleAccessToken('host', force),
      hub: this.#hub,
      gateway: this.#gateway,
      dsh: this.#dsh,
      version: this.#version,
      rtcFactory: this.#rtcFactory,
      env: this.#env,
      logger: this.#logger,
    });
    tunnel.on('status', () => {
      if (this.#hostTunnel === tunnel) this.#changedSoon();
    });
    tunnel.on('terminal', ({ code }) => {
      if (this.#hostTunnel !== tunnel) return;
      this.#managerError = code;
      this.#changedSoon();
    });
    tunnel.start();
  }

  #stopHostTunnel() {
    if (!this.#hostTunnel) return;
    const tunnel = this.#hostTunnel;
    this.#hostTunnel = null;
    tunnel.stop();
  }

  // ── Account Operations ────────────────────────────────────────────────────

  async providers({ serverUrl } = {}) {
    const api = this.#apiFor(serverUrl);
    const { providers, supportsPairing } = await api.loginProviders();
    return {
      providers: providers.map(({ id, displayName, supportsQrLogin }) => ({ id, displayName, supportsQrLogin })),
      supportsPairing,
    };
  }

  async setServer(serverUrl) {
    const canonical = normalizeServerUrl(serverUrl);
    if (canonical === this.#store.serverUrl) return this.state();
    this.#authGen++;
    this.#cancelOAuthInternal();
    this.#cancelPairingInternal(false);
    if (this.#store.signedIn) await this.logout();
    if (this.#closed) return this.state();
    this.#authGen++;
    this.#cancelOAuthInternal();
    this.#cancelPairingInternal(false);
    this.#store.serverUrl = canonical;
    this.#api = new RemoteServerApi(canonical, { fetchImpl: this.#fetchImpl });
    this.#managerError = null;
    this.#saveStore();
    this.#changedSoon();
    return this.state();
  }

  async #applyOptionalServer(serverUrl) {
    if (!serverUrl) return;
    const canonical = normalizeServerUrl(serverUrl);
    if (canonical !== this.#store.serverUrl) {
      this.#authGen++;
      this.#cancelOAuthInternal();
      this.#cancelPairingInternal(false);
      if (this.#store.signedIn) await this.logout();
      if (this.#closed) return;
      this.#authGen++;
      this.#cancelOAuthInternal();
      this.#cancelPairingInternal(false);
      this.#store.serverUrl = canonical;
      this.#api = new RemoteServerApi(canonical, { fetchImpl: this.#fetchImpl });
      this.#saveStore();
    }
  }

  async #completeAccountLogin(accountToken, account, provider, { gen = this.#authGen, api = this.#api } = {}) {
    if (this.#closed || gen !== this.#authGen) return this.state();
    this.#cancelOAuthInternal();
    this.#cancelPairingInternal(false);
    this.#stopHostTunnel();
    this.#peerPool.disconnect();

    // 1. Register role:'host' using gateway.key by default; rotate on 409 / DEVICE_REVOKED / PEER_IDENTITY_MISMATCH.
    let hostTokens;
    const hostDesc = await this.#hostDescriptor();
    if (this.#closed || gen !== this.#authGen) return this.state();
    try {
      hostTokens = await api.registerDevice(accountToken, hostDesc);
    } catch (err) {
      if (this.#closed || gen !== this.#authGen) return this.state();
      if (!(err instanceof RemoteApiError) || (err.status !== 409 && !ROTATE_ON_CODES.has(err.code))) throw err;
      this.#rotateHostIdentity();
      const rotatedDesc = await this.#hostDescriptor();
      if (this.#closed || gen !== this.#authGen) return this.state();
      hostTokens = await api.registerDevice(accountToken, rotatedDesc);
    }
    if (this.#closed || gen !== this.#authGen) return this.state();

    // 2. Enroll companion role:'client' via register-owned-role (graceful fallback to hostOnly if unsupported).
    let clientTokens = null;
    let hostOnly = false;
    try {
      clientTokens = await api.registerOwnedRole(hostTokens.accessToken, this.#clientDescriptor());
    } catch (err) {
      if (this.#closed || gen !== this.#authGen) return this.state();
      if (err instanceof RemoteApiError && (err.status === 409 || ROTATE_ON_CODES.has(err.code))) {
        this.#rotateClientIdentity();
        try {
          clientTokens = await api.registerOwnedRole(hostTokens.accessToken, this.#clientDescriptor());
        } catch (retryErr) {
          if (this.#closed || gen !== this.#authGen) return this.state();
          if (retryErr instanceof RemoteApiError && (retryErr.status === 403 || retryErr.status === 404 || HOST_ONLY_FALLBACK_CODES.has(retryErr.code))) {
            hostOnly = true;
          } else {
            throw retryErr;
          }
        }
      } else if (err instanceof RemoteApiError && (err.status === 403 || err.status === 404 || HOST_ONLY_FALLBACK_CODES.has(err.code))) {
        hostOnly = true;
      } else {
        throw err;
      }
    }
    if (this.#closed || gen !== this.#authGen) return this.state();

    this.#store.signedIn = true;
    this.#store.account = account;
    this.#store.provider = provider;
    this.#store.hostOnly = hostOnly;
    this.#store.host.tokens = hostTokens;
    this.#store.client.tokens = clientTokens;
    this.#managerError = null;
    this.#hosts = [];
    this.#saveStore();
    this.#startHostTunnel();
    this.#changedSoon();
    return this.state();
  }

  async loginWithPassword({ email, password, serverUrl } = {}) {
    if (typeof email !== 'string' || !email.trim() || typeof password !== 'string' || !password) {
      throw new RemoteApiError('INVALID_ARGUMENT', 'email and password are required.');
    }
    await this.#applyOptionalServer(serverUrl);
    if (this.#closed) return this.state();
    const gen = this.#authGen;
    const api = this.#api;
    const res = await api.loginWithPassword(email, password);
    if (this.#closed || gen !== this.#authGen) return this.state();
    if (res.kind === '2fa') {
      return { needs2fa: true, challengeToken: res.challengeToken, message: res.message };
    }
    return this.#completeAccountLogin(res.token, res.account, 'password', { gen, api });
  }

  async login2fa({ challengeToken, code } = {}) {
    if (typeof challengeToken !== 'string' || !challengeToken || typeof code !== 'string' || !code.trim()) {
      throw new RemoteApiError('INVALID_ARGUMENT', 'challengeToken and code are required.');
    }
    const gen = this.#authGen;
    const api = this.#api;
    const res = await api.verify2fa(challengeToken, code);
    if (this.#closed || gen !== this.#authGen) return this.state();
    return this.#completeAccountLogin(res.token, res.account, 'password', { gen, api });
  }

  // ── OAuth QR Sign-In ──────────────────────────────────────────────────────

  async startOAuth({ providerId, serverUrl } = {}) {
    await this.#applyOptionalServer(serverUrl);
    if (this.#closed) return this.state();
    this.#cancelOAuthInternal();
    const gen = this.#authGen;
    const seq = ++this.#oauthSeq;
    const api = this.#api;
    const ac = new AbortController();
    this.#oauthPending = ac;
    const aborted = () => this.#closed || ac.signal.aborted || gen !== this.#authGen || seq !== this.#oauthSeq;
    let session;
    try {
      session = await api.startOAuthQr(providerId);
    } catch (err) {
      if (aborted()) return this.state();
      throw err;
    } finally {
      if (this.#oauthPending === ac) this.#oauthPending = null;
    }
    if (aborted()) return this.state();
    const entry = this.#oauth = {
      providerId: session.provider,
      loginUrl: session.scanUrl,
      expiresAt: session.expiresAt,
      abort: ac,
      gen,
      api,
    };
    this.#managerError = null;
    this.#changedSoon();
    void this.#pollOAuth(entry, session.qrId);
    return this.state();
  }

  async #pollOAuth(entry, qrId) {
    while (!this.#closed && !entry.abort.signal.aborted && this.#oauth === entry && entry.gen === this.#authGen) {
      if (Date.now() >= entry.expiresAt) {
        if (this.#oauth === entry && entry.gen === this.#authGen) {
          this.#oauth = null;
          this.#managerError = 'LOGIN_EXPIRED';
          this.#changedSoon();
        }
        return;
      }
      try {
        const res = await entry.api.pollOAuthQr(qrId);
        if (this.#closed || entry.abort.signal.aborted || this.#oauth !== entry || entry.gen !== this.#authGen) return;
        if (res.status === 'complete') {
          this.#oauth = null;
          this.#changedSoon();
          try {
            const { account } = await entry.api.me(res.token);
            if (this.#closed || entry.abort.signal.aborted || entry.gen !== this.#authGen) return;
            await this.#completeAccountLogin(res.token, account, entry.providerId, { gen: entry.gen, api: entry.api });
          } catch (err) {
            if (this.#closed || entry.abort.signal.aborted || entry.gen !== this.#authGen) return;
            this.#managerError = err?.code || 'LOGIN_FAILED';
            this.#changedSoon();
          }
          return;
        }
        if (res.status === 'expired') {
          this.#oauth = null;
          this.#managerError = 'LOGIN_EXPIRED';
          this.#changedSoon();
          return;
        }
      } catch (err) {
        if (this.#closed || entry.abort.signal.aborted || this.#oauth !== entry || entry.gen !== this.#authGen) return;
        if (!(err instanceof RemoteApiError) || !err.retryable) {
          this.#oauth = null;
          this.#managerError = err?.code || 'LOGIN_FAILED';
          this.#changedSoon();
          return;
        }
      }
      await delay(this.#oauthPollMs, undefined, { signal: entry.abort.signal }).catch(() => {});
    }
  }

  #cancelOAuthInternal() {
    this.#oauthSeq++;
    if (this.#oauthPending) {
      const pending = this.#oauthPending;
      this.#oauthPending = null;
      pending.abort();
    }
    if (!this.#oauth) return;
    const prev = this.#oauth;
    this.#oauth = null;
    prev.abort.abort();
  }

  cancelOAuth() {
    this.#cancelOAuthInternal();
    this.#changedSoon();
    return this.state();
  }

  // ── dsh-pairing-v1 Host-Side Pairing ──────────────────────────────────────

  async startPairing({ serverUrl } = {}) {
    await this.#applyOptionalServer(serverUrl);
    if (this.#closed) return this.state();
    this.#cancelPairingInternal(true);
    const gen = this.#authGen;
    const seq = ++this.#pairingSeq;
    const api = this.#api;
    const ac = new AbortController();
    this.#pairingPending = ac;
    const aborted = () => this.#closed || ac.signal.aborted || gen !== this.#authGen || seq !== this.#pairingSeq;
    let descriptor;
    let hostKey;
    let session;
    try {
      const { capabilities, supportsPairing } = await api.loginProviders();
      if (aborted()) return this.state();
      if (!supportsPairing) {
        throw new RemoteApiError('PAIRING_UNSUPPORTED', 'This Server does not support dsh-pairing-v1.');
      }
      const supportsShortQr = capabilities.devicePairingQr === DEVICE_PAIRING_QR_FORMAT;
      descriptor = await this.#hostDescriptor();
      hostKey = this.#hostKey();
      if (aborted()) return this.state();
      session = await api.createPairingSession(descriptor, { supportsShortQr });
    } catch (err) {
      if (aborted()) return this.state();
      throw err;
    } finally {
      if (this.#pairingPending === ac) this.#pairingPending = null;
    }
    if (aborted()) {
      if (session) void api.cancelPairing(session, hostKey.privateKey).catch(() => {});
      return this.state();
    }
    const entry = this.#pairing = {
      session,
      api,
      gen,
      hostKey,
      hostDeviceId: descriptor.deviceId,
      hostIdentityKey: descriptor.identityKey,
      fingerprint: pairingFingerprint(descriptor.identityKey),
      status: 'created',
      mobileName: null,
      expiresAt: session.expiresAt,
      pendingConfirm: null,
      commitPromise: null,
      abort: ac,
    };
    this.#managerError = null;
    this.#changedSoon();
    void this.#pollPairing(entry);
    return this.state();
  }

  async #commitPairingResult(entry, body) {
    if (entry.commitPromise) return entry.commitPromise;
    if (this.#closed || entry.gen !== this.#authGen) return;
    const creds = body?.credentials;
    if (!creds || typeof creds !== 'object') {
      throw new RemoteApiError('PAIRING_FAILED', 'Completed pairing carried no credentials.');
    }
    const dev = creds.device;
    if (!dev || dev.deviceId !== entry.hostDeviceId || dev.identityKey !== entry.hostIdentityKey || dev.role !== 'host') {
      throw new RemoteApiError('PAIRING_IDENTITY_MISMATCH', 'Pairing credentials do not match this Host identity.');
    }
    const tokens = parseTokenPair(creds.tokens);
    const account = typeof creds.account === 'string' && creds.account ? creds.account : null;
    if (!account) throw new RemoteApiError('PAIRING_FAILED', 'Pairing credentials missing account.');
    const restricted = creds.pairingRestricted !== false || creds.inboundOnly === true || creds.accountKind === 'device_only';

    this.#cancelPairingInternal(false);
    this.#stopHostTunnel();
    this.#peerPool.disconnect();

    const commit = (async () => {
      let clientTokens = null;
      let hostOnly = restricted;
      if (!hostOnly) {
        try {
          clientTokens = await entry.api.registerOwnedRole(tokens.accessToken, this.#clientDescriptor());
        } catch {
          hostOnly = true;
        }
      }
      if (this.#closed || entry.gen !== this.#authGen) return;

      this.#store.signedIn = true;
      this.#store.account = account;
      this.#store.provider = 'pairing';
      this.#store.hostOnly = hostOnly;
      this.#store.host.tokens = tokens;
      this.#store.client.tokens = clientTokens;
      this.#managerError = null;
      this.#hosts = [];
      this.#saveStore();
      this.#startHostTunnel();
      this.#changedSoon();
    })();
    entry.commitPromise = commit;
    return commit;
  }

  async #applyPairingStatus(entry, body) {
    if (this.#closed || entry.gen !== this.#authGen) return true;
    if (!body || typeof body !== 'object') return false;
    if (body.sessionId && body.sessionId !== entry.session.sessionId) {
      throw new RemoteApiError('PAIRING_IDENTITY_MISMATCH', 'Pairing status session mismatch.');
    }
    if (body.host && (body.host.deviceId !== entry.hostDeviceId || body.host.identityKey !== entry.hostIdentityKey)) {
      throw new RemoteApiError('PAIRING_IDENTITY_MISMATCH', 'Pairing status host mismatch.');
    }
    const nextState = typeof body.state === 'string' ? body.state : entry.status;
    const mobileName = typeof body.mobile?.name === 'string' ? body.mobile.name : entry.mobileName;
    if (nextState !== entry.status || mobileName !== entry.mobileName) {
      entry.status = nextState;
      entry.mobileName = mobileName;
      this.#changedSoon();
    }
    if (nextState === 'completed') {
      await this.#commitPairingResult(entry, body);
      return true;
    }
    if (nextState === 'failed' || nextState === 'cancelled' || nextState === 'expired') {
      entry.abort.abort();
      this.#managerError = body.failureReason || `PAIRING_${nextState.toUpperCase()}`;
      this.#changedSoon();
      return true;
    }
    return false;
  }

  async #pollPairing(entry) {
    let waitMs = this.#pairingPollMs;
    while (!this.#closed && !entry.abort.signal.aborted && this.#pairing === entry && entry.gen === this.#authGen) {
      await delay(waitMs, undefined, { signal: entry.abort.signal }).catch(() => {});
      if (this.#closed || entry.abort.signal.aborted || this.#pairing !== entry || entry.gen !== this.#authGen) return;
      try {
        const res = await entry.api.pollPairingStatus(entry.session, entry.hostKey.privateKey);
        waitMs = this.#pairingPollMs;
        if (this.#closed || entry.abort.signal.aborted || this.#pairing !== entry || entry.gen !== this.#authGen) return;
        const done = await this.#applyPairingStatus(entry, res);
        if (done) return;
      } catch (err) {
        if (this.#closed || entry.abort.signal.aborted || this.#pairing !== entry || entry.gen !== this.#authGen) return;
        if (err instanceof RemoteApiError && (err.retryable || err.status === 429 || err.status === 503)) {
          waitMs = Math.min(waitMs * 2, 15_000);
          continue;
        }
        entry.status = err?.code === 'PAIRING_NOT_FOUND' ? 'expired' : 'failed';
        entry.abort.abort();
        this.#managerError = err?.code || 'PAIRING_FAILED';
        this.#changedSoon();
        return;
      }
    }
  }

  async confirmPairing({ code } = {}) {
    const entry = this.#pairing;
    if (!entry) throw new RemoteApiError('PAIRING_NOT_FOUND', 'No active pairing session.');
    const clean = String(code ?? '').trim();
    if (!/^[0-9]{8}$/.test(clean)) {
      throw new RemoteApiError('INVALID_ARGUMENT', 'Verification code must be exactly 8 ASCII digits.');
    }
    if (!entry.pendingConfirm || entry.pendingConfirm.code !== clean) {
      entry.pendingConfirm = { code: clean, submissionId: uuidV7() };
    }
    const res = await entry.api.confirmPairing(
      entry.session,
      entry.hostKey.privateKey,
      clean,
      entry.pendingConfirm.submissionId,
    );
    if (this.#closed || entry.gen !== this.#authGen || this.#pairing !== entry || entry.abort.signal.aborted) {
      if (entry.commitPromise) await entry.commitPromise.catch(() => {});
      return this.state();
    }
    if (res && typeof res === 'object') {
      await this.#applyPairingStatus(entry, res);
      if (!this.#closed && entry.gen === this.#authGen && this.#pairing === entry && !entry.abort.signal.aborted && entry.status !== 'completed') {
        try {
          const polled = await entry.api.pollPairingStatus(entry.session, entry.hostKey.privateKey);
          if (!this.#closed && entry.gen === this.#authGen && this.#pairing === entry && !entry.abort.signal.aborted) {
            await this.#applyPairingStatus(entry, polled);
          } else if (entry.commitPromise) {
            await entry.commitPromise.catch(() => {});
          }
        } catch { /* background poll continues */ }
      }
    }
    return this.state();
  }

  #cancelPairingInternal(notifyServer) {
    this.#pairingSeq++;
    if (this.#pairingPending) {
      const pending = this.#pairingPending;
      this.#pairingPending = null;
      pending.abort();
    }
    const entry = this.#pairing;
    if (!entry) return;
    this.#pairing = null;
    entry.abort.abort();
    if (notifyServer) {
      void entry.api.cancelPairing(entry.session, entry.hostKey.privateKey).catch(() => {});
    }
  }

  async cancelPairing() {
    this.#pairingSeq++;
    if (this.#pairingPending) {
      const pending = this.#pairingPending;
      this.#pairingPending = null;
      pending.abort();
    }
    const entry = this.#pairing;
    this.#pairing = null;
    if (entry) {
      entry.abort.abort();
      await entry.api.cancelPairing(entry.session, entry.hostKey.privateKey).catch(() => {});
    }
    this.#changedSoon();
    return this.state();
  }

  // ── Sibling Hosts & Multi-Host Hive Connections ───────────────────────────

  async #withClientToken(fn) {
    let token = await this.#getRoleAccessToken('client', false);
    try {
      return await fn(token);
    } catch (err) {
      if (!(err instanceof RemoteApiError) || err.status === 403 || !err.isAuthFailure) throw err;
      token = await this.#getRoleAccessToken('client', true);
      return fn(token);
    }
  }

  async refreshHosts() {
    if (!this.#store.signedIn || this.#store.hostOnly || !this.#store.client.tokens?.accessToken) {
      this.#hosts = [];
      this.#changedSoon();
      return this.state();
    }
    const gen = this.#authGen;
    const api = this.#api;
    const listed = await this.#withClientToken(token => api.listDevices(token));
    if (this.#closed || gen !== this.#authGen) return this.state();
    const others = listed.filter(item => item.deviceId !== this.#store.host.deviceId);
    const detailed = await Promise.all(others.map(async item => {
      try {
        const desc = await this.#withClientToken(token => api.getDeviceDescriptor(token, item.deviceId));
        const key = desc.role === 'host' && IDENTITY_KEY_RE.test(desc.identityKey) ? desc.identityKey : null;
        return {
          id: item.deviceId,
          name: desc.name || item.name,
          platform: desc.platform || item.platform,
          online: desc.online ?? item.online,
          identityKey: key,
          fingerprint: key ? formatFingerprint(identityFingerprint(key)) : null,
          harnessVersion: desc.harnessVersion ?? item.harnessVersion ?? null,
        };
      } catch {
        return {
          id: item.deviceId,
          name: item.name,
          platform: item.platform,
          online: item.online,
          identityKey: null,
          fingerprint: null,
          harnessVersion: item.harnessVersion ?? null,
        };
      }
    }));
    if (this.#closed || gen !== this.#authGen) return this.state();
    this.#hosts = detailed;
    this.#changedSoon();
    return this.state();
  }

  async connectHost(hostId) {
    if (typeof hostId !== 'string' || !hostId.trim()) {
      throw new RemoteApiError('INVALID_ARGUMENT', 'hostId is required.');
    }
    if (!this.#store.signedIn) {
      throw new RemoteApiError('ACCOUNT_AUTH_REQUIRED', 'Sign in to Remote server first.');
    }
    if (this.#store.hostOnly || !this.#store.client.tokens?.accessToken) {
      throw new RemoteApiError('HOST_ONLY', 'Pairing-restricted login cannot connect to sibling hosts.');
    }
    if (hostId === this.#store.host.deviceId) {
      throw new RemoteApiError('INVALID_ARGUMENT', 'Cannot connect to this host itself.');
    }
    const pinned = this.#store.pins[hostId]?.identityKey ?? null;
    const expectedServer = this.#store.serverUrl;
    const expectedAccount = this.#store.account;
    const expectedClientId = this.#store.client.deviceId;
    await this.#peerPool.connect({
      api: this.#api,
      clientIdentity: { deviceId: expectedClientId, ...this.#clientKey() },
      getClientAccessToken: force => this.#getRoleAccessToken('client', force),
      hub: this.#hub,
      hostId,
      pinnedKey: pinned,
      onPin: (id, identityKey, name) => {
        if (this.#closed || !this.#store.signedIn
          || this.#store.serverUrl !== expectedServer
          || this.#store.account !== expectedAccount
          || this.#store.client.deviceId !== expectedClientId) {
          return;
        }
        this.#store.pins[id] = { identityKey, name: name || '', pinnedAt: Date.now() };
        this.#saveStore();
      },
      clientVersion: this.#version,
      logger: this.#logger,
    });
    this.#changedSoon();
    return this.state();
  }

  disconnectHost(hostId) {
    this.#peerPool.disconnect(hostId || undefined);
    this.#changedSoon();
    return this.state();
  }

  async removeHost(hostId) {
    if (typeof hostId !== 'string' || !hostId.trim()) {
      throw new RemoteApiError('INVALID_ARGUMENT', 'hostId is required.');
    }
    if (!this.#store.signedIn) {
      throw new RemoteApiError('ACCOUNT_AUTH_REQUIRED', 'Sign in to Remote server first.');
    }
    if (this.#store.hostOnly || !this.#store.client.tokens?.accessToken) {
      throw new RemoteApiError('HOST_ONLY', 'Pairing-restricted login cannot manage sibling hosts.');
    }
    const id = hostId.trim();
    if (id === this.#store.host.deviceId) {
      throw new RemoteApiError('INVALID_ARGUMENT', 'Cannot remove this host itself.');
    }
    const gen = this.#authGen;
    const api = this.#api;
    await this.#withClientToken(token => api.revokeMembership(token, id));
    if (this.#closed || gen !== this.#authGen) return this.state();
    this.#peerPool.disconnect(id);
    if (this.#store.pins[id]) {
      delete this.#store.pins[id];
      this.#saveStore();
    }
    this.#hosts = this.#hosts.filter(h => h.id !== id);
    this.#changedSoon();
    return this.state();
  }

  async logout() {
    this.#authGen++;
    this.#cancelOAuthInternal();
    this.#cancelPairingInternal(true);
    this.#peerPool.disconnect();
    this.#stopHostTunnel();

    const api = this.#api;
    const revoke = async role => {
      try {
        const token = await this.#getRoleAccessToken(role, false);
        await api.revokeSelf(token);
      } catch { /* best-effort */ }
    };
    if (this.#store.signedIn) {
      await Promise.all([
        revoke('host'),
        this.#store.client?.tokens?.accessToken ? revoke('client') : Promise.resolve(),
      ]);
    }
    if (this.#closed) return this.state();

    this.#store.signedIn = false;
    this.#store.account = null;
    this.#store.provider = null;
    this.#store.hostOnly = false;
    // Fresh deviceId on next sign-in so a revoked id does not collide, while preserving gateway.key unification.
    this.#store.host = {
      deviceId: uuidV7(),
      useGatewayKey: true,
      privateKey: null,
      publicKey: null,
      tokens: null,
    };
    const nextClientKey = generateKey();
    this.#store.client = {
      deviceId: uuidV7(),
      privateKey: toBase64Url(nextClientKey.privateKey),
      publicKey: toBase64Url(nextClientKey.publicKey),
      tokens: null,
    };
    this.#hosts = [];
    this.#managerError = null;
    this.#saveStore();
    this.#changedSoon();
    return this.state();
  }

  // ── HTTP & SSE Route (`/dsh-go/v1/remote-account`) ────────────────────────

  async handle(req, res, url, { send, readJson, error }) {
    if (req.method === 'GET') {
      if (!url.searchParams.has('watch')) return send(res, 200, this.state());
      res.writeHead(200, {
        'content-type': 'text/event-stream',
        'cache-control': 'no-store',
        connection: 'keep-alive',
      });
      const push = () => {
        if (!res.writableEnded && !res.destroyed) res.write(`data: ${JSON.stringify(this.state())}\n\n`);
      };
      const beat = setInterval(() => {
        if (!res.writableEnded && !res.destroyed) res.write(': \n\n');
      }, 15_000);
      beat.unref?.();
      const done = () => {
        clearInterval(beat);
        this.off('change', push);
        this.#watching.delete(res);
      };
      this.on('change', push);
      this.#watching.set(res, done);
      res.on('close', done);
      return push();
    }
    if (req.method !== 'POST') return error(res, 405, 'method-not-allowed', 'method not allowed');

    const body = await readJson(req);
    const { action } = body;
    try {
      if (action === 'providers') return send(res, 200, await this.providers({ serverUrl: body.serverUrl }));
      if (action === 'set-server') return send(res, 200, await this.setServer(body.serverUrl));
      if (action === 'oauth-start') return send(res, 200, await this.startOAuth({ providerId: body.providerId, serverUrl: body.serverUrl }));
      if (action === 'oauth-cancel') return send(res, 200, this.cancelOAuth());
      if (action === 'login-password') return send(res, 200, await this.loginWithPassword({ email: body.email, password: body.password, serverUrl: body.serverUrl }));
      if (action === 'login-2fa') return send(res, 200, await this.login2fa({ challengeToken: body.challengeToken, code: body.code }));
      if (action === 'pair-start') return send(res, 200, await this.startPairing({ serverUrl: body.serverUrl }));
      if (action === 'pair-confirm') return send(res, 200, await this.confirmPairing({ code: body.code }));
      if (action === 'pair-cancel') return send(res, 200, await this.cancelPairing());
      if (action === 'refresh-hosts') return send(res, 200, await this.refreshHosts());
      if (action === 'connect-host') return send(res, 200, await this.connectHost(body.hostId));
      if (action === 'disconnect-host') return send(res, 200, this.disconnectHost(body.hostId));
      if (action === 'remove-host') return send(res, 200, await this.removeHost(body.hostId));
      if (action === 'logout') return send(res, 200, await this.logout());
      return error(res, 400, 'bad-request', 'unknown remote-account action');
    } catch (failure) {
      const status = httpStatusForError(failure);
      return error(res, status, failure?.code || 'failed', failure?.message || 'remote account request failed');
    }
  }

  close() {
    if (this.#closed) return;
    this.#closed = true;
    this.#authGen++;
    this.#cancelOAuthInternal();
    this.#cancelPairingInternal(false);
    this.#peerPool.close();
    this.#stopHostTunnel();
    for (const [res, done] of [...this.#watching]) {
      done();
      res.end();
    }
  }
}
