// The gateway of docs/design/desktop.md: who may reach this host from outside, and how. Devices (phones,
// other computers) hold a key that the host knows; a Noise IK handshake over TCP proves it, and inside
// that connection streams carry the host's own HTTP port (`agents`), the DSH on this computer (`dsh`)
// and the hive between two computers (`hive`). Nothing listens until the first pairing.
import { firewallState } from './firewall.js';
import { createHash, randomBytes, timingSafeEqual } from 'node:crypto';
import { EventEmitter, once } from 'node:events';
import dgram from 'node:dgram';
import { chmodSync, existsSync, mkdirSync, readFileSync, renameSync, writeFileSync } from 'node:fs';
import net from 'node:net';
import { hostname, networkInterfaces } from 'node:os';
import { join } from 'node:path';
import { generateKey, NoiseSession } from './noise.js';
import { answerP2pStream, initiateP2pUpgrade, P2P_NEGOTIATION_TIMEOUT_MS } from './p2p.js';
import { dialRelay, normalizeRelayUrl, RelayClient } from './relay.js';
import {
  defaultStunIceServers, explicitStunIceServers, hasRtcFactory, mergeIceServers,
  normalizeIceServers, resolveRtcFactory,
} from './rtc.js';
import { frame, Messages, PING, Wire } from './wire.js';

export const DISCOVERY_PORT = 47115;
const PROLOGUE = Buffer.from('dsh-go-gateway/1');
const PAIRING_MS = 5 * 60_000;
const HIVE_LINE = 8 * 1024 * 1024;
const text = (value, size) => typeof value === 'string' ? value.slice(0, size) : '';

export class GatewayError extends Error {
  constructor(code, message = code) { super(message); this.code = code; }
}

export const fingerprint = publicKey => createHash('sha256').update(publicKey).digest('hex').slice(0, 16);

const same = (a, b) => timingSafeEqual(createHash('sha256').update(a).digest(), createHash('sha256').update(b).digest());

function addressOf(entry) {
  const at = entry.lastIndexOf(':');
  return { host: entry.slice(0, at).replace(/^\[|\]$/g, ''), port: Number(entry.slice(at + 1)) };
}

/** What the HTTP and WebSocket side of a host, or a computer's DSH, sees of a stream: a TCP connection. */
function tunnel(stream, socket) {
  const end = () => { stream.destroy(); socket.destroy(); };
  socket.on('error', end);
  stream.on('error', end);
  // Normal EOF leaves pipe responsible for draining queued writes before END.
  socket.on('close', () => { if (!socket.readableEnded) stream.destroy(); });
  stream.on('close', () => socket.destroy());
  stream.pipe(socket);
  socket.pipe(stream);
}

/** A hive feed of this host that a neighbouring computer may read: what a phone lets through too. */
function allowedFeed(name) {
  if (typeof name !== 'string') return false;
  const own = name.slice(name.indexOf('/') + 1);
  return own === 'hive' || own === 'talk' || own.startsWith('t/') || own.startsWith('to/');
}

function closeUdp(udp) {
  // A failed bind may already have closed the handle.
  try { udp.close(); } catch (failure) {
    if (failure.code !== 'ERR_SOCKET_DGRAM_NOT_RUNNING') throw failure;
  }
}

const refused = failure => failure instanceof GatewayError && ['unknown', 'expired', 'version'].includes(failure.code);

/**
 * The dialling side: `identity` {privateKey, publicKey}, the host's `hostKey` (public, Buffer), tried
 * `addresses` ("ip:port"), optional `relay`/`relayToken`, and `hello` ({name, platform, pair?, kind?}).
 * Resolves `{ wire, reply, socket, path, iceServers }`.
 */
export async function dialGateway({
  addresses = [], relay, relayToken, socket: givenSocket, path: givenPath,
  relayTimeoutMs = 15_000, ...options
}) {
  if (givenSocket) {
    return dialSocket(givenSocket, givenPath ?? 'lan', options);
  }
  let last;
  for (const address of addresses) {
    try { return await dial(address, options); }
    catch (failure) {
      if (refused(failure)) throw failure;
      last = failure;
    }
  }
  if (relay) {
    let socket;
    try {
      socket = await dialRelay({ relayUrl: relay, targetPublicKey: options.hostKey, auth: relayToken, timeoutMs: relayTimeoutMs });
    } catch (failure) {
      throw new GatewayError(failure.code || 'unreachable', failure.message);
    }
    return dialSocket(socket, 'relay', options);
  }
  if (last instanceof GatewayError) throw last;
  throw new GatewayError('unreachable', 'no address answered');
}

async function dial(address, { connectMs = 3000, ...options }) {
  const socket = net.connect(addressOf(address));
  const timer = setTimeout(() => socket.destroy(new Error('timeout')), connectMs);
  try {
    await once(socket, 'connect');
  } catch (failure) {
    clearTimeout(timer);
    socket.destroy();
    throw failure;
  }
  clearTimeout(timer);
  return dialSocket(socket, 'lan', options);
}

async function dialSocket(socket, path, { hostKey, identity, hello, pingMs, handshakeMs = 10_000, rtcFactory, env = process.env }) {
  let timer;
  try {
    const iceServers = path === 'relay' && Array.isArray(socket?.iceServers) ? socket.iceServers : [];
    const helloBody = { v: 1, ...hello };
    if (hello?.caps === undefined && hasRtcFactory({ rtcFactory, env })) {
      helloBody.caps = ['p2p'];
    } else if (Array.isArray(helloBody.caps) && helloBody.caps.length === 0) {
      delete helloBody.caps;
    }
    const session = new NoiseSession({ initiator: true, privateKey: identity.privateKey, remotePublicKey: hostKey, prologue: PROLOGUE });
    const messages = new Messages(socket, { max: 4096 });
    const reply = await new Promise((resolve, reject) => {
      timer = setTimeout(() => reject(new GatewayError('timeout', 'the handshake took too long')), handshakeMs);
      socket.once('close', () => reject(new GatewayError('closed', 'closed during the handshake')));
      socket.once('error', reject);
      messages.handler = message => {
        messages.handler = undefined; // what follows is for the wire
        try { resolve(JSON.parse(session.readHandshake(message))); } catch (failure) { reject(failure); }
      };
      socket.write(frame(session.writeHandshake(Buffer.from(JSON.stringify(helloBody)))));
    });
    if (reply.error) throw new GatewayError(reply.error);
    messages.max = 65535;
    const wire = new Wire({ socket, session, initiator: true, messages, pingMs });
    // The host takes this for a connection only once something decrypts in it, so a replayed handshake is not one.
    wire.send(PING, 0);
    return { wire, reply, socket, path, iceServers };
  } catch (failure) {
    socket.destroy();
    throw failure;
  } finally { clearTimeout(timer); }
}

export function parseLink(link) {
  let url;
  try { url = new URL(link); } catch { throw new GatewayError('bad-link', 'not a pairing link'); }
  const k = url.searchParams.get('k'), s = url.searchParams.get('s'), a = url.searchParams.get('a'), r = url.searchParams.get('r');
  if (url.protocol !== 'dshgo:' || url.hostname !== 'pair' || url.searchParams.get('v') !== '1' || !k || !s || Buffer.from(k, 'base64url').length !== 32) {
    throw new GatewayError('bad-link', 'not a pairing link');
  }
  const addresses = a ? a.split(',').filter(Boolean) : [];
  let relay = null;
  if (r !== null && r !== '') {
    try { relay = normalizeRelayUrl(r); }
    catch (failure) { throw new GatewayError('bad-link', failure.message); }
  }
  if (!addresses.length && !relay) {
    throw new GatewayError('bad-link', 'not a pairing link');
  }
  return { publicKey: k, secret: s, name: url.searchParams.get('n') ?? '', addresses, relay };
}

/** Broadcast addresses of this computer's networks, and the general one. */
function broadcasts() {
  const found = new Set(['255.255.255.255']);
  for (const entry of Object.values(networkInterfaces()).flat()) {
    if (!entry || entry.family !== 'IPv4' || entry.internal) continue;
    const address = entry.address.split('.').map(Number), mask = entry.netmask.split('.').map(Number);
    found.add(address.map((part, i) => part | (~mask[i] & 255)).join('.'));
  }
  return [...found];
}

function readJson(path, fallback) {
  try { return JSON.parse(readFileSync(path, 'utf8')); } catch { return fallback; }
}

/** Written whole or not at all, readable by this person only. */
function saveJson(path, value) {
  const temp = `${path}.${process.pid}.tmp`;
  writeFileSync(temp, JSON.stringify(value, null, 2), { mode: 0o600 });
  renameSync(temp, path);
}

export class Gateway extends EventEmitter {
  #dir;
  #identity;
  #devices = new Map(); // id -> { id, publicKey, name, platform, kind, lastSeen, addresses?, relay?, relayToken?, dial? }
  #connections = new Map(); // id -> { wire, dialed, path, iceServers }
  #pending = new Set();
  #pairing = null;
  #pairTimer;
  #server;
  #udp;
  #relayClient;
  #relayRuntime = { enabled: false, url: false, token: false };
  #relayEnvError = null;
  #env;
  #rtcFactory;
  #p2pTimeoutMs;
  #activeP2p = new Map(); // id -> AbortController
  #dials = new Map(); // id -> { timer, wait }
  #firewall = null;
  #firewallEpoch = 0;
  #checkFirewall;
  #watching = new Map(); // response -> cleanup fn of open `?watch` streams
  #closed = false;
  #changed = false;

  /**
   * `dataRoot`; `version`; `token()`: the host's HTTP token, given to devices inside the encrypted connection;
   * `target()`: `{host, port}` of the host's HTTP server; `node()`: the hive node; `dsh`: from createDsh.
   * `listen`: `{host, port, discoveryPort}` (a `discoveryPort` of null is none); `name`; `pingMs`;
   * `backoff` `{min, max}`; `handshakeMs`; `maxPending`.
   */
  constructor({ dataRoot, version, token, target, node, dsh, name, listen = {}, firewall = firewallState, pingMs, backoff = {}, handshakeMs = 10_000, maxPending = 16, pairingMs = PAIRING_MS, renewMs = 60_000, relayConnectMs = 3000, relayTimeoutMs = 15_000, p2pTimeoutMs = P2P_NEGOTIATION_TIMEOUT_MS, rtcFactory, discovery = {}, env = process.env, logger }) {
    super();
    Object.assign(this, { version, token, target, node, dsh, pingMs, handshakeMs, maxPending, pairingMs, renewMs, relayConnectMs, relayTimeoutMs, logger });
    this.#env = env;
    this.#rtcFactory = rtcFactory;
    this.#p2pTimeoutMs = p2pTimeoutMs;
    // Where a computer that was out of reach asks for the other (docs/design/desktop.md, "Finding it again").
    this.discovery = { port: DISCOVERY_PORT, targets: undefined, ...discovery };
    this.#checkFirewall = firewall;
    this.listenOptions = { host: '0.0.0.0', port: 0, discoveryPort: DISCOVERY_PORT, ...listen };
    this.backoff = { min: 1000, max: 60_000, ...backoff };
    this.#dir = join(dataRoot, 'gateway');
    mkdirSync(this.#dir, { recursive: true, mode: 0o700 });
    const file = join(this.#dir, 'identity.json');
    let identity = readJson(file, undefined);
    if (!identity?.privateKey) {
      const { privateKey, publicKey } = generateKey();
      identity = { v: 1, privateKey: privateKey.toString('base64url'), publicKey: publicKey.toString('base64url'), name: name ?? hostname(), port: 0 };
      saveJson(file, identity);
    } else if (name && name !== identity.name) {
      identity.name = name;
      saveJson(file, identity);
    }
    chmodSync(file, 0o600);
    this.#identity = identity;
    this.key = { privateKey: Buffer.from(identity.privateKey, 'base64url'), publicKey: Buffer.from(identity.publicKey, 'base64url') };
    this.id = fingerprint(this.key.publicKey);
    for (const device of readJson(join(this.#dir, 'devices.json'), [])) this.#devices.set(device.id, device);
    this.#sync();
    for (const device of this.#devices.values()) if (device.dial) this.#redial(device, 0);
  }

  get name() { return this.#identity.name; }

  // ── what is persisted ──────────────────────────────────────────────────────

  #saveIdentity() { saveJson(join(this.#dir, 'identity.json'), this.#identity); }
  #saveDevices() { saveJson(join(this.#dir, 'devices.json'), [...this.#devices.values()]); }

  #changedSoon() {
    if (this.#changed) return;
    this.#changed = true;
    queueMicrotask(() => { this.#changed = false; this.emit('change'); });
  }

  // ── state ──────────────────────────────────────────────────────────────────

  addresses() {
    const port = this.#server?.address()?.port;
    if (!port) return [];
    const { host } = this.listenOptions;
    if (host !== '0.0.0.0' && host !== '::') return [`${host}:${port}`];
    const found = Object.values(networkInterfaces()).flat().filter(entry => entry && entry.family === 'IPv4' && !entry.internal).map(entry => `${entry.address}:${port}`);
    return found.length ? found : [`127.0.0.1:${port}`];
  }

  #relayConfig() {
    const saved = this.#identity.relay;
    let enabled = Boolean(saved?.enabled);
    let url = null;
    let token = typeof saved?.token === 'string' && saved.token ? saved.token : null;
    this.#relayEnvError = null;
    if (typeof saved?.url === 'string' && saved.url) {
      try { url = normalizeRelayUrl(saved.url); }
      catch (failure) { enabled = false; this.#relayEnvError = failure.message; }
    }
    const envUrl = this.#env?.DSH_GO_RELAY_URL?.trim();
    if (envUrl && !this.#relayRuntime.url) {
      try {
        url = normalizeRelayUrl(envUrl);
        this.#relayEnvError = null;
        if (!this.#relayRuntime.enabled) enabled = true;
      } catch (failure) {
        url = null;
        enabled = false;
        this.#relayEnvError = failure.message;
      }
    }
    const envToken = this.#env?.DSH_GO_RELAY_TOKEN;
    if (typeof envToken === 'string' && envToken.length > 0 && !this.#relayRuntime.token) {
      token = envToken;
    }
    return { enabled: Boolean(enabled && url), url, token };
  }

  #relayState() {
    const cfg = this.#relayConfig();
    return {
      enabled: cfg.enabled,
      url: cfg.url,
      hasToken: Boolean(cfg.token),
      status: this.#relayClient?.status ?? (this.#relayEnvError ? 'error' : 'off'),
      error: this.#relayClient?.lastError ?? this.#relayEnvError ?? null,
    };
  }

  state() {
    const addresses = this.addresses(), pairing = this.#pairing;
    return {
      v: 1, id: this.id, name: this.name, listening: this.#server?.listening ?? false, port: this.#server?.address()?.port ?? null, addresses, firewall: this.#firewall,
      relay: this.#relayState(),
      pairing: pairing?.link && pairing.expires > Date.now() ? { link: this.#buildPairingLink(pairing.secret, addresses), expires: pairing.expires } : null,
      devices: [...this.#devices.values()].map(({ id, name, platform, kind, lastSeen }) => {
        const connection = this.#connections.get(id);
        const online = connection !== undefined;
        return { id, name, platform, kind, online, path: connection?.path ?? null, lastSeen: online ? Date.now() : lastSeen ?? null };
      }),
    };
  }

  // ── the listener ───────────────────────────────────────────────────────────

  /** Listening (and maintaining relay control socket if enabled) exactly while a pairing is open or a device is paired. */
  #sync() {
    const wanted = !this.#closed && (this.#pairing !== null || this.#devices.size > 0);
    if (wanted && !this.#server) this.#listen();
    else if (wanted && this.#server.listening && !this.#udp) this.#discover(this.#server.address().port);
    else if (!wanted && this.#server) this.#unlisten();
    this.#syncRelay(wanted);
  }

  #syncRelay(wanted) {
    const cfg = this.#relayConfig();
    const wantRelay = wanted && cfg.enabled && Boolean(cfg.url);
    if (!wantRelay) {
      if (this.#relayClient) {
        this.#relayClient.stop();
        this.#relayClient = undefined;
        this.#changedSoon();
      }
      return;
    }
    if (this.#relayClient && this.#relayClient.url === cfg.url && this.#relayClient.token === cfg.token) {
      return;
    }
    this.#relayClient?.stop();
    const client = this.#relayClient = new RelayClient({
      url: cfg.url,
      token: cfg.token,
      key: this.key,
      backoff: this.backoff,
      maxPending: this.maxPending,
      logger: this.logger,
      onStream: (duplex, meta) => this.#accept(duplex, { path: 'relay', iceServers: meta?.iceServers ?? [] }),
    });
    client.on('status', () => {
      if (this.#relayClient === client) this.#changedSoon();
    });
    client.start();
  }

  #listen() {
    const server = this.#server = net.createServer(socket => this.#accept(socket, { path: 'lan' }));
    const { host, port } = this.listenOptions;
    const bind = at => server.listen(at, host);
    // The port of last time, unless something else took it.
    let again = Boolean(this.#identity.port);
    server.on('error', failure => { if (again && (failure.code === 'EADDRINUSE' || failure.code === 'EACCES')) { again = false; bind(port); } });
    server.once('listening', () => {
      const bound = server.address().port;
      if (bound !== this.#identity.port) { this.#identity.port = bound; this.#saveIdentity(); }
      this.#discover(bound);
      this.#changedSoon();
      this.#lookAtFirewall(server);
    });
    bind(this.#identity.port || port);
  }

  #isLoopback() {
    const { host } = this.listenOptions;
    return host === '127.0.0.1' || host === '::1' || host === 'localhost';
  }

  /** Only where something outside can reach the listener: on the loopback there is nothing to ask. */
  #lookAtFirewall(server) {
    if (this.#isLoopback()) return;
    const epoch = ++this.#firewallEpoch;
    void Promise.resolve(this.#checkFirewall()).catch(() => null).then(state => {
      if (this.#closed || this.#firewallEpoch !== epoch || this.#server !== server || state === this.#firewall) return;
      this.#firewall = state;
      this.#changedSoon();
    });
  }

  /** Re-reads Windows firewall state (e.g. right after UAC elevation) and notifies watchers on change. */
  async refreshFirewall() {
    if (this.#closed || this.#isLoopback()) return this.state();
    const epoch = ++this.#firewallEpoch;
    const server = this.#server;
    const next = await Promise.resolve(this.#checkFirewall()).catch(() => null);
    if (this.#closed || this.#firewallEpoch !== epoch || this.#server !== server) return this.state();
    if (next !== this.#firewall) {
      this.#firewall = next;
      this.#changedSoon();
    }
    return this.state();
  }

  #unlisten() {
    this.#firewallEpoch++;
    this.#firewall = null;
    this.#server.close();
    this.#server = undefined;
    for (const socket of this.#pending) socket.destroy();
    if (this.#udp) {
      closeUdp(this.#udp);
      this.#udp = undefined;
    }
  }

  #discover(port) {
    const { discoveryPort, host } = this.listenOptions;
    if (discoveryPort === null || discoveryPort === undefined) return;
    const udp = this.#udp = dgram.createSocket({ type: 'udp4', reuseAddr: true });
    udp.on('error', () => {
      if (this.#udp !== udp) return;
      this.#udp = undefined;
      closeUdp(udp);
    });
    udp.on('message', (message, from) => {
      if (message.length > 256) return;
      let find;
      try { find = JSON.parse(message).find; } catch { return; }
      if (find === this.id) udp.send(JSON.stringify({ dshgo: 1, here: this.id, port }), from.port, from.address);
    });
    udp.bind(discoveryPort, host === '::' ? '0.0.0.0' : host);
  }

  // ── pairing & relay ────────────────────────────────────────────────────────

  #buildPairingLink(secret, addresses = this.addresses()) {
    const cfg = this.#relayConfig();
    let query = `v=1&k=${this.#identity.publicKey}&s=${secret}&n=${encodeURIComponent(this.name)}&a=${addresses.join(',')}`;
    if (cfg.enabled && cfg.url) query += `&r=${encodeURIComponent(cfg.url)}`;
    return `dshgo://pair?${query}`;
  }

  configureRelay({ enabled, url, token } = {}) {
    const cur = this.#relayConfig();
    const saved = this.#identity.relay ?? { enabled: false, url: null, token: null };
    const prevUrl = cur.url;
    let nextUrl = prevUrl;
    if (url !== undefined) {
      if (url === null || url === '') nextUrl = null;
      else {
        try { nextUrl = normalizeRelayUrl(url); }
        catch (failure) { throw new GatewayError('bad-request', failure.message); }
      }
    }
    const urlChangedOrCleared = nextUrl !== prevUrl || !nextUrl;
    let nextToken = saved.token ?? null;
    if (token !== undefined) {
      if (token === null || token === '') nextToken = null;
      else if (typeof token === 'string') nextToken = token;
      else throw new GatewayError('bad-request', 'relay token must be a string');
    } else if (urlChangedOrCleared) {
      // Never carry a relay token across relay servers or leave it dangling after clearing the URL.
      nextToken = null;
    }
    let nextEnabled;
    if (enabled !== undefined) {
      if (typeof enabled !== 'boolean') throw new GatewayError('bad-request', 'enabled must be a boolean');
      if (enabled && !nextUrl) throw new GatewayError('bad-request', 'relay url is required');
      nextEnabled = enabled;
    } else {
      nextEnabled = nextUrl ? cur.enabled : false;
    }
    if (url !== undefined) this.#relayRuntime.url = true;
    if (token !== undefined || urlChangedOrCleared) this.#relayRuntime.token = true;
    if (enabled !== undefined || url === null || url === '') this.#relayRuntime.enabled = true;
    this.#identity.relay = { enabled: nextEnabled, url: nextUrl, token: nextToken };
    this.#saveIdentity();
    if (this.#pairing?.link) this.#pairing.link = this.#buildPairingLink(this.#pairing.secret);
    this.#sync();
    this.#changedSoon();
    return this.state();
  }

  async pair() {
    if (this.#pairing && this.#pairing.expires - Date.now() > this.renewMs) {
      this.#sync();
      await Promise.all([
        this.#whenListening(),
        this.#relayClient ? this.#relayClient.waitConnected(this.relayConnectMs) : Promise.resolve(),
      ]);
      if (this.#pairing) {
        const updated = this.#buildPairingLink(this.#pairing.secret);
        if (updated !== this.#pairing.link) {
          this.#pairing.link = updated;
          this.#changedSoon();
        }
      }
      return this.state();
    }
    const secret = randomBytes(16).toString('base64url');
    const expires = Date.now() + this.pairingMs;
    this.#pairing = { secret, expires, link: undefined };
    clearTimeout(this.#pairTimer);
    this.#pairTimer = setTimeout(() => this.cancel(), this.pairingMs);
    this.#pairTimer.unref();
    this.#sync();
    await Promise.all([
      this.#whenListening(),
      this.#relayClient ? this.#relayClient.waitConnected(this.relayConnectMs) : Promise.resolve(),
    ]);
    if (this.#pairing?.secret !== secret) return this.state();
    this.#pairing.link = this.#buildPairingLink(secret);
    this.#changedSoon();
    return this.state();
  }

  #whenListening() {
    const server = this.#server;
    if (!server || server.listening) return Promise.resolve();
    return new Promise(resolve => { server.once('listening', resolve); server.once('error', resolve); });
  }

  cancel() {
    clearTimeout(this.#pairTimer);
    this.#pairing = null;
    this.#sync();
    this.#changedSoon();
    return this.state();
  }

  /** The one-time secret, if `given` is it and it is still good; consumed either way it is right. */
  #takeSecret(given) {
    const pairing = this.#pairing;
    if (!pairing || pairing.expires <= Date.now() || typeof given !== 'string' || !same(given, pairing.secret)) return false;
    clearTimeout(this.#pairTimer);
    this.#pairing = null;
    this.#changedSoon();
    return true;
  }

  // ── devices ────────────────────────────────────────────────────────────────

  #add(device) {
    this.#devices.set(device.id, device);
    this.#saveDevices();
    this.#sync();
    this.#changedSoon();
  }

  remove(id) {
    const device = this.#devices.get(id);
    if (!device) throw new GatewayError('not-found', 'no such device');
    this.#devices.delete(id);
    this.#saveDevices();
    const dial = this.#dials.get(id);
    if (dial) { clearTimeout(dial.timer); this.#dials.delete(id); }
    this.#activeP2p.get(id)?.abort();
    this.#activeP2p.delete(id);
    this.#connections.get(id)?.wire.close('removed');
    this.#sync();
    this.#changedSoon();
    return this.state();
  }

  rename(name) {
    const clean = text(name, 64).trim();
    if (!clean) throw new GatewayError('bad-request', 'a name is needed');
    this.#identity.name = clean;
    this.#saveIdentity();
    this.#changedSoon();
    return this.state();
  }

  // ── the host side of a connection ──────────────────────────────────────────

  #p2pEnabled() {
    return hasRtcFactory({ rtcFactory: this.#rtcFactory, env: this.#env });
  }

  #accept(socket, { path = 'lan', iceServers = [] } = {}) {
    socket.on('error', () => {});
    if (this.#pending.size >= this.maxPending) return void socket.destroy();
    this.#pending.add(socket);
    socket.once('close', () => { clearTimeout(timer); this.#pending.delete(socket); });
    // Until the first message that decrypts: a stranger that keeps its side open is dropped too.
    const timer = setTimeout(() => socket.destroy(), this.handshakeMs);
    const session = new NoiseSession({ initiator: false, privateKey: this.key.privateKey, prologue: PROLOGUE });
    const messages = new Messages(socket, { max: 1024 });
    messages.handler = message => {
      messages.handler = undefined;
      let hello;
      try { hello = JSON.parse(session.readHandshake(message)); } catch { return socket.destroy(); }
      if (!hello || typeof hello !== 'object') return socket.destroy();
      const reply = this.#admit(session.remoteStatic, hello, { path, iceServers });
      const sealed = frame(session.writeHandshake(Buffer.from(JSON.stringify(reply.body))));
      if (!reply.device) {
        messages.handler = () => {}; // nothing more is wanted from it
        return void socket.end(sealed);
      }
      socket.write(sealed);
      messages.handler = first => {
        let plain;
        try { plain = session.decrypt(first); } catch { return socket.destroy(); }
        if (this.#devices.get(reply.device.id) !== reply.device) return socket.destroy(); // removed meanwhile
        clearTimeout(timer);
        this.#pending.delete(socket);
        messages.max = 65535; // the limit was for strangers
        const wire = new Wire({ socket, session, initiator: false, messages, pingMs: this.pingMs, autostart: false });
        if (this.#adopt(reply.device, wire, false, path, { iceServers })) wire.run(plain);
      };
    };
  }

  /** Who this is: a known device, or one that holds the pairing secret; otherwise why not. */
  #admit(publicKey, hello, { path = 'lan', iceServers = [] } = {}) {
    if (hello.v !== 1) return { body: { v: 1, error: 'version' } };
    const id = fingerprint(publicKey);
    let device = this.#devices.get(id);
    if (device && device.publicKey !== publicKey.toString('base64url')) return { body: { v: 1, error: 'unknown' } };
    // A known device that pairs again (two computers joining each other) uses the secret up too.
    const paired = hello.pair !== undefined && this.#takeSecret(hello.pair);
    if (!device) {
      if (hello.pair === undefined) return { body: { v: 1, error: 'unknown' } };
      if (!paired) return { body: { v: 1, error: 'expired' } };
      device = { id, publicKey: publicKey.toString('base64url'), name: text(hello.name, 64) || 'device', platform: text(hello.platform, 32), kind: hello.kind === 'computer' ? 'computer' : 'app', lastSeen: Date.now() };
      this.#add(device);
    }
    const body = { v: 1, name: this.name, id: this.id, platform: process.platform, version: this.version, token: this.token() };
    if (this.#p2pEnabled()) {
      body.caps = ['p2p'];
      // Only attach ICE/TURN servers on relay paths to avoid bloating LAN/P2P handshakes.
      if (path === 'relay') {
        const replyIce = mergeIceServers(iceServers, this.#relayClient?.iceServers ?? [], explicitStunIceServers(this.#env));
        if (replyIce.length) body.iceServers = replyIce;
      }
    }
    return { device, body };
  }

  /**
   * Takes a connection that passed the handshake. A device has one: a new connection of the same one
   * replaces it, direct paths (`lan`/`p2p`) beat `relay`, and when two computers dialled each other
   * on the same tier the one dialled by the smaller key stays, on both ends.
   */
  #adopt(device, wire, dialed, path = 'lan', { iceServers = [] } = {}) {
    const held = this.#connections.get(device.id);
    if (held) {
      const direct = p => p === 'lan' || p === 'p2p';
      let keepNew;
      if (held.path === 'relay' && direct(path)) {
        keepNew = true;
      } else if (direct(held.path) && path === 'relay' && held.dialed !== dialed) {
        keepNew = false;
      } else {
        const theirs = Buffer.from(device.publicKey, 'base64url'), dialer = byUs => byUs ? this.key.publicKey : theirs;
        keepNew = held.dialed === dialed || Buffer.compare(dialer(dialed), dialer(held.dialed)) < 0;
      }
      if (!keepNew) { wire.close('duplicate'); return false; }
    }
    const conn = { wire, dialed, path, iceServers };
    // Swap map entry before closing the replaced wire so its synchronous close event never clears
    // the new connection or triggers a spurious #redial.
    this.#connections.set(device.id, conn);
    const dial = this.#dials.get(device.id);
    if (dial) { clearTimeout(dial.timer); this.#dials.delete(device.id); }
    if (held) held.wire.close('replaced');
    wire.on('stream', stream => this.#serve(device, stream, conn));
    wire.on('close', reason => {
      if (reason === 'replaced' || this.#connections.get(device.id)?.wire !== wire) return;
      this.#connections.delete(device.id);
      if (this.#devices.has(device.id)) {
        device.lastSeen = Date.now();
        this.#saveDevices();
        if (device.dial) this.#redial(device, this.backoff.min);
      }
      this.#changedSoon();
    });
    device.lastSeen = Date.now();
    this.#saveDevices();
    this.#changedSoon();
    if (dialed && device.kind === 'computer') this.#hive(device, wire.open('hive'));
    return true;
  }

  // ── what a device asks for ─────────────────────────────────────────────────

  #serve(device, stream, conn) {
    if (stream.service === 'agents') {
      const { host, port } = this.target();
      return tunnel(stream, net.connect({ host, port }));
    }
    if (stream.service === 'dsh') {
      return void this.dsh.endpoint().then(found => {
        if (stream.destroyed) return;
        if (!found) return stream.destroy(new Error('DSH is not running'));
        tunnel(stream, net.connect({ host: '127.0.0.1', port: found.port }));
      }, () => stream.destroy());
    }
    if (stream.service === 'hive') return this.#hive(device, stream);
    if (stream.service === 'p2p') {
      if (conn?.path !== 'relay' || !this.#p2pEnabled()) {
        return stream.destroy(new Error('p2p unavailable'));
      }
      return void this.#serveP2p(device, stream, conn);
    }
    stream.destroy(new Error('no such service'));
  }

  async #serveP2p(device, stream, conn) {
    if (this.#closed || this.#activeP2p.has(device.id)) {
      return stream.destroy(new Error('p2p busy'));
    }
    const controller = new AbortController();
    this.#activeP2p.set(device.id, controller);
    try {
      const factory = await resolveRtcFactory({ rtcFactory: this.#rtcFactory, env: this.#env });
      if (!factory || this.#closed || stream.destroyed) {
        if (!stream.destroyed) stream.destroy(new Error('p2p unavailable'));
        return;
      }
      const iceServers = mergeIceServers(
        conn.iceServers,
        this.#relayClient?.iceServers ?? [],
        defaultStunIceServers(this.#env),
      );
      const duplex = await answerP2pStream({
        stream,
        rtcFactory: factory,
        iceServers,
        timeoutMs: this.#p2pTimeoutMs,
        signal: controller.signal,
        logger: this.logger,
      });
      if (!duplex) return;
      if (this.#closed || !this.#devices.has(device.id)) {
        duplex.destroy();
        return;
      }
      this.#accept(duplex, { path: 'p2p' });
    } finally {
      if (this.#activeP2p.get(device.id) === controller) this.#activeP2p.delete(device.id);
    }
  }

  async #upgradeRelayToP2p(device, relayWire, reply, relayIceServers = []) {
    if (this.#closed || relayWire.closed || this.#connections.get(device.id)?.wire !== relayWire) return;
    if (this.#activeP2p.has(device.id)) return;
    const controller = new AbortController();
    this.#activeP2p.set(device.id, controller);
    try {
      const factory = await resolveRtcFactory({ rtcFactory: this.#rtcFactory, env: this.#env });
      if (!factory || this.#closed || relayWire.closed || this.#connections.get(device.id)?.wire !== relayWire) return;
      const replyIce = normalizeIceServers(reply?.iceServers);
      const localIce = mergeIceServers(relayIceServers, replyIce, defaultStunIceServers(this.#env));
      const offerIce = mergeIceServers(relayIceServers, explicitStunIceServers(this.#env));
      const duplex = await initiateP2pUpgrade({
        wire: relayWire,
        rtcFactory: factory,
        iceServers: localIce,
        offerIceServers: offerIce,
        timeoutMs: this.#p2pTimeoutMs,
        signal: controller.signal,
        logger: this.logger,
      });
      if (!duplex) return;
      const beforeDial = this.#connections.get(device.id);
      if (this.#closed || !this.#devices.has(device.id) || (beforeDial && beforeDial.wire !== relayWire)) {
        duplex.destroy();
        return;
      }
      let upgraded;
      try {
        upgraded = await dialGateway({
          socket: duplex,
          path: 'p2p',
          hostKey: Buffer.from(device.publicKey, 'base64url'),
          identity: this.key,
          pingMs: this.pingMs,
          handshakeMs: this.handshakeMs,
          rtcFactory: this.#rtcFactory,
          env: this.#env,
          hello: { name: this.name, platform: process.platform, kind: 'computer' },
        });
      } catch (failure) {
        this.logger?.debug?.(`p2p handshake failed (${failure.code || failure.message})`);
        duplex.destroy();
        return;
      }
      const afterDial = this.#connections.get(device.id);
      if (this.#closed || !this.#devices.has(device.id) || (afterDial && afterDial.wire !== relayWire)) {
        upgraded.wire.close('stale');
        return;
      }
      this.#adopt(device, upgraded.wire, true, 'p2p');
    } finally {
      if (this.#activeP2p.get(device.id) === controller) this.#activeP2p.delete(device.id);
    }
  }

  /** Lines of JSON: `{node}` first, then the hive node's frames, linked to this host's node. */
  #hive(device, stream) {
    const node = this.node();
    let link, buffer = '';
    const write = value => { if (!stream.destroyed) stream.write(`${JSON.stringify(value)}\n`); };
    const line = raw => {
      let value;
      try { value = JSON.parse(raw); } catch { return stream.destroy(); }
      if (!link) {
        if (typeof value?.node !== 'string' || !value.node || value.node.length > 100 || value.node === node.id) return stream.destroy();
        link = node.link(value.node, write);
        return;
      }
      if (!Array.isArray(value) || typeof value[0] !== 'string') return stream.destroy();
      // The same as a phone lets through: nothing of the person's conversations.
      if (value[0] === 'open' && !allowedFeed(value[2])) return write(['data', value[1], null]);
      link.receive(value);
    };
    stream.setEncoding('utf8');
    stream.on('data', chunk => {
      buffer += chunk;
      if (buffer.length > HIVE_LINE) return stream.destroy();
      for (let end; (end = buffer.indexOf('\n')) >= 0;) {
        const raw = buffer.slice(0, end);
        buffer = buffer.slice(end + 1);
        if (raw) line(raw);
      }
    });
    stream.on('close', () => link?.down());
    stream.on('error', () => {});
    write({ node: node.id });
  }

  // ── another computer ───────────────────────────────────────────────────────

  async join(link, { relayToken } = {}) {
    const { publicKey, secret, name, addresses, relay } = parseLink(link);
    const hostKey = Buffer.from(publicKey, 'base64url');
    const cfg = this.#relayConfig();
    const effectiveToken = relayToken !== undefined
      ? (typeof relayToken === 'string' && relayToken ? relayToken : undefined)
      : (relay && cfg.url === relay ? cfg.token ?? undefined : undefined);
    const { wire, reply, path, iceServers } = await dialGateway({
      addresses,
      relay,
      relayToken: effectiveToken,
      hostKey,
      identity: this.key,
      pingMs: this.pingMs,
      handshakeMs: this.handshakeMs,
      relayTimeoutMs: this.relayTimeoutMs,
      rtcFactory: this.#rtcFactory,
      env: this.#env,
      hello: { name: this.name, platform: process.platform, kind: 'computer', pair: secret },
    });
    const id = fingerprint(hostKey);
    const device = this.#devices.get(id) ?? { id, publicKey };
    Object.assign(device, {
      name: text(reply.name, 64) || name || 'computer',
      platform: text(reply.platform, 32),
      kind: 'computer',
      addresses,
      dial: true,
      lastSeen: Date.now(),
    });
    if (relay) device.relay = relay;
    else delete device.relay;
    if (relay && typeof relayToken === 'string' && relayToken) device.relayToken = relayToken;
    else delete device.relayToken;
    this.#add(device);
    if (this.#adopt(device, wire, true, path, { iceServers }) && path === 'relay' && Array.isArray(reply?.caps) && reply.caps.includes('p2p') && this.#p2pEnabled()) {
      void this.#upgradeRelayToP2p(device, wire, reply, iceServers);
    }
    return this.state();
  }

  #redial(device, wait) {
    const dial = this.#dials.get(device.id) ?? { wait: this.backoff.min };
    this.#dials.set(device.id, dial);
    clearTimeout(dial.timer);
    dial.wait = wait || dial.wait;
    dial.timer = setTimeout(async () => {
      if (this.#closed || !this.#devices.has(device.id) || this.#connections.has(device.id)) return;
      const hostKey = Buffer.from(device.publicKey, 'base64url');
      const hello = { name: this.name, platform: process.platform, kind: 'computer' };
      const addresses = Array.isArray(device.addresses) ? device.addresses : [];
      const relay = device.relay ?? null;
      const cfg = this.#relayConfig();
      const relayToken = device.relayToken ?? (relay && cfg.url === relay ? cfg.token ?? undefined : undefined);
      const connectLan = list => dialGateway({
        addresses: list, hostKey, identity: this.key, pingMs: this.pingMs, handshakeMs: this.handshakeMs,
        rtcFactory: this.#rtcFactory, env: this.#env, hello,
      });
      const connectRelay = () => dialGateway({
        addresses: [], relay, relayToken, hostKey, identity: this.key, pingMs: this.pingMs, handshakeMs: this.handshakeMs, relayTimeoutMs: this.relayTimeoutMs,
        rtcFactory: this.#rtcFactory, env: this.#env, hello,
      });
      try {
        let result;
        if (addresses.length) {
          try { result = await connectLan(addresses); } catch (failure) {
            if (refused(failure)) throw failure;
            // Its address may have changed: ask the network, and believe the answer once the handshake there works.
            const found = (await this.#find(device)).filter(address => !addresses.includes(address));
            if (found.length && !this.#closed && this.#devices.has(device.id)) {
              try {
                result = await connectLan(found);
                device.addresses = [...found, ...addresses].slice(0, 4);
                this.#saveDevices();
              } catch (lanFailure) {
                if (!relay || refused(lanFailure)) throw lanFailure;
              }
            }
            if (!result) {
              if (!relay || this.#closed || !this.#devices.has(device.id)) throw failure;
              result = await connectRelay();
            }
          }
        } else if (relay) {
          result = await connectRelay();
        } else {
          throw new GatewayError('unreachable', 'no address answered');
        }
        const { wire, reply, path, iceServers } = result;
        dial.wait = this.backoff.min;
        if (this.#closed || !this.#devices.has(device.id)) return wire.close('gone');
        if (this.#adopt(device, wire, true, path, { iceServers }) && path === 'relay' && Array.isArray(reply?.caps) && reply.caps.includes('p2p') && this.#p2pEnabled()) {
          void this.#upgradeRelayToP2p(device, wire, reply, iceServers);
        }
      } catch (failure) {
        if (failure.code === 'unknown' && this.#devices.has(device.id)) return void this.remove(device.id); // the other side removed this computer
        dial.wait = Math.min(dial.wait * 2, this.backoff.max);
        if (!this.#closed && this.#devices.has(device.id)) this.#redial(device, dial.wait);
      }
    }, wait).unref();
  }

  /** The addresses at which a computer with this key says it is: asked of the whole network, UDP 47115. */
  #find(device) {
    const { port, targets = broadcasts() } = this.discovery;
    return new Promise(resolve => {
      const udp = dgram.createSocket('udp4'), found = new Set();
      const finish = () => {
        if (!timer) return;
        clearTimeout(timer);
        timer = undefined;
        closeUdp(udp);
        resolve([...found]);
      };
      let timer = setTimeout(finish, 800);
      udp.on('error', finish);
      udp.on('message', (message, from) => {
        try {
          const answer = JSON.parse(message);
          if (answer.here === device.id && Number.isInteger(answer.port)) found.add(`${from.address}:${answer.port}`);
        } catch { /* not an answer */ }
      });
      udp.bind(0, () => {
        if (!timer) return;
        udp.setBroadcast(true);
        const question = JSON.stringify({ dshgo: 1, find: device.id });
        for (const target of targets) udp.send(question, port, target, () => {});
      });
    });
  }

  // ── HTTP ───────────────────────────────────────────────────────────────────

  /** `/dsh-go/v1/gateway`; `io`: { send, readJson, error } of server.js. */
  async handle(req, res, url, { send, readJson, error }) {
    if (req.method === 'GET') {
      if (!url.searchParams.has('watch')) return send(res, 200, this.state());
      res.writeHead(200, { 'content-type': 'text/event-stream', 'cache-control': 'no-store', connection: 'keep-alive' });
      const push = () => { if (!res.writableEnded && !res.destroyed) res.write(`data: ${JSON.stringify(this.state())}\n\n`); };
      const beat = setInterval(() => { if (!res.writableEnded && !res.destroyed) res.write(': \n\n'); }, 15_000);
      const done = () => { clearInterval(beat); this.off('change', push); this.#watching.delete(res); };
      this.on('change', push);
      this.#watching.set(res, done);
      res.on('close', done);
      return push();
    }
    if (req.method !== 'POST') return error(res, 405, 'method-not-allowed', 'method not allowed');
    const { action, link, name, id, enabled, url: relayUrl, token, relayToken } = await readJson(req);
    try {
      if (action === 'pair') return send(res, 200, await this.pair());
      if (action === 'cancel') return send(res, 200, this.cancel());
      if (action === 'join') return send(res, 200, await this.join(link, { relayToken }));
      if (action === 'rename') return send(res, 200, this.rename(name));
      if (action === 'remove') return send(res, 200, this.remove(id));
      if (action === 'firewall') return send(res, 200, await this.refreshFirewall());
      if (action === 'relay') return send(res, 200, this.configureRelay({ enabled, url: relayUrl, token }));
    } catch (failure) {
      if (failure instanceof GatewayError) return error(res, failure.code === 'not-found' ? 404 : failure.code === 'bad-request' || failure.code === 'bad-link' ? 400 : 502, failure.code, failure.message);
      throw failure;
    }
    return error(res, 400, 'bad-request', 'action must be pair, cancel, join, rename, remove, firewall or relay');
  }

  close() {
    this.#closed = true;
    this.#firewallEpoch++;
    clearTimeout(this.#pairTimer);
    for (const controller of this.#activeP2p.values()) controller.abort();
    this.#activeP2p.clear();
    for (const { timer } of this.#dials.values()) clearTimeout(timer);
    for (const { wire } of this.#connections.values()) wire.close('closing');
    // A watcher left open would keep the host's HTTP server from closing.
    for (const [res, done] of [...this.#watching]) { done(); res.end(); }
    this.#sync();
  }
}
