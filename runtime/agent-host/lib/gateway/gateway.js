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
import { generateKey, NoiseSession, publicKeyOf } from './noise.js';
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
 * `addresses` ("ip:port"), and the `hello` ({name, platform, pair?, kind?}). Resolves `{ wire, reply, socket }`.
 */
export async function dialGateway({ addresses, ...options }) {
  let last;
  for (const address of addresses) {
    try { return await dial(address, options); }
    catch (failure) {
      if (refused(failure)) throw failure;
      last = failure;
    }
  }
  if (last instanceof GatewayError) throw last;
  throw new GatewayError('unreachable', 'no address answered');
}

async function dial(address, { hostKey, identity, hello, pingMs, connectMs = 3000, handshakeMs = 10_000 }) {
  const socket = net.connect(addressOf(address));
  let timer = setTimeout(() => socket.destroy(new Error('timeout')), connectMs);
  try {
    await once(socket, 'connect');
    clearTimeout(timer);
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
      socket.write(frame(session.writeHandshake(Buffer.from(JSON.stringify({ v: 1, ...hello })))));
    });
    if (reply.error) throw new GatewayError(reply.error);
    messages.max = 65535;
    const wire = new Wire({ socket, session, initiator: true, messages, pingMs });
    // The host takes this for a connection only once something decrypts in it, so a replayed handshake is not one.
    wire.send(PING, 0);
    return { wire, reply, socket };
  } catch (failure) {
    socket.destroy();
    throw failure;
  } finally { clearTimeout(timer); }
}

export function parseLink(link) {
  let url;
  try { url = new URL(link); } catch { throw new GatewayError('bad-link', 'not a pairing link'); }
  const k = url.searchParams.get('k'), s = url.searchParams.get('s'), a = url.searchParams.get('a');
  if (url.protocol !== 'dshgo:' || url.hostname !== 'pair' || url.searchParams.get('v') !== '1' || !k || !s || !a || Buffer.from(k, 'base64url').length !== 32) {
    throw new GatewayError('bad-link', 'not a pairing link');
  }
  return { publicKey: k, secret: s, name: url.searchParams.get('n') ?? '', addresses: a.split(',').filter(Boolean) };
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
  #devices = new Map(); // id -> { id, publicKey, name, platform, kind, lastSeen, addresses?, dial? }
  #connections = new Map(); // id -> { wire, dialed, since }
  #pending = new Set();
  #pairing = null;
  #pairTimer;
  #server;
  #udp;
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
  constructor({ dataRoot, version, token, target, node, dsh, name, listen = {}, firewall = firewallState, pingMs, backoff = {}, handshakeMs = 10_000, maxPending = 16, pairingMs = PAIRING_MS, renewMs = 60_000, discovery = {}, logger }) {
    super();
    Object.assign(this, { version, token, target, node, dsh, pingMs, handshakeMs, maxPending, pairingMs, renewMs, logger });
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

  state() {
    const addresses = this.addresses(), pairing = this.#pairing;
    const online = id => this.#connections.has(id);
    return {
      v: 1, id: this.id, name: this.name, listening: this.#server?.listening ?? false, port: this.#server?.address()?.port ?? null, addresses, firewall: this.#firewall,
      pairing: pairing?.link && pairing.expires > Date.now() ? { link: `${pairing.link}&a=${addresses.join(',')}`, expires: pairing.expires } : null,
      devices: [...this.#devices.values()].map(({ id, name, platform, kind, lastSeen }) => ({
        id, name, platform, kind, online: online(id), path: online(id) ? 'lan' : null, lastSeen: online(id) ? Date.now() : lastSeen ?? null,
      })),
    };
  }

  // ── the listener ───────────────────────────────────────────────────────────

  /** Listening exactly while a pairing is open or there is a device to hear from. */
  #sync() {
    const wanted = !this.#closed && (this.#pairing !== null || [...this.#devices.values()].length > 0);
    if (wanted && !this.#server) this.#listen();
    else if (wanted && this.#server.listening && !this.#udp) this.#discover(this.#server.address().port);
    else if (!wanted && this.#server) this.#unlisten();
  }

  #listen() {
    const server = this.#server = net.createServer(socket => this.#accept(socket));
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

  // ── pairing ────────────────────────────────────────────────────────────────

  async pair() {
    if (this.#pairing && this.#pairing.expires - Date.now() > this.renewMs) {
      this.#sync();
      return this.state();
    }
    const secret = randomBytes(16).toString('base64url');
    const expires = Date.now() + this.pairingMs;
    this.#pairing = { secret, expires, link: undefined };
    clearTimeout(this.#pairTimer);
    this.#pairTimer = setTimeout(() => this.cancel(), this.pairingMs);
    this.#pairTimer.unref();
    this.#sync();
    await this.#whenListening();
    if (this.#pairing?.secret !== secret) return this.state();
    const query = `v=1&k=${this.#identity.publicKey}&s=${secret}&n=${encodeURIComponent(this.name)}`;
    this.#pairing.link = `dshgo://pair?${query}`;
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

  #accept(socket) {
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
      const reply = this.#admit(session.remoteStatic, hello);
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
        if (this.#adopt(reply.device, wire, false)) wire.run(plain);
      };
    };
  }

  /** Who this is: a known device, or one that holds the pairing secret; otherwise why not. */
  #admit(publicKey, hello) {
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
    return { device, body: { v: 1, name: this.name, id: this.id, platform: process.platform, version: this.version, token: this.token() } };
  }

  /**
   * Takes a connection that passed the handshake. A device has one: a new connection of the same one
   * replaces it, and when two computers dialled each other the one dialled by the smaller key stays, on both ends.
   */
  #adopt(device, wire, dialed) {
    const held = this.#connections.get(device.id);
    if (held) {
      const theirs = Buffer.from(device.publicKey, 'base64url'), dialer = byUs => byUs ? this.key.publicKey : theirs;
      const keepNew = held.dialed === dialed || Buffer.compare(dialer(dialed), dialer(held.dialed)) < 0;
      if (!keepNew) { wire.close('duplicate'); return false; }
      held.wire.close('replaced');
    }
    this.#connections.set(device.id, { wire, dialed });
    wire.on('stream', stream => this.#serve(device, stream));
    wire.on('close', () => {
      if (this.#connections.get(device.id)?.wire !== wire) return;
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

  #serve(device, stream) {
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
    stream.destroy(new Error('no such service'));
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

  async join(link) {
    const { publicKey, secret, name, addresses } = parseLink(link);
    const hostKey = Buffer.from(publicKey, 'base64url');
    const { wire, reply } = await dialGateway({ addresses, hostKey, identity: this.key, pingMs: this.pingMs, hello: { name: this.name, platform: process.platform, kind: 'computer', pair: secret } });
    const id = fingerprint(hostKey);
    const device = this.#devices.get(id) ?? { id, publicKey };
    Object.assign(device, { name: text(reply.name, 64) || name || 'computer', platform: text(reply.platform, 32), kind: 'computer', addresses, dial: true, lastSeen: Date.now() });
    this.#add(device);
    this.#adopt(device, wire, true);
    return this.state();
  }

  #redial(device, wait) {
    const dial = this.#dials.get(device.id) ?? { wait: this.backoff.min };
    this.#dials.set(device.id, dial);
    clearTimeout(dial.timer);
    dial.wait = wait || dial.wait;
    dial.timer = setTimeout(async () => {
      if (this.#closed || !this.#devices.has(device.id) || this.#connections.has(device.id)) return;
      const connect = addresses => dialGateway({
        addresses, hostKey: Buffer.from(device.publicKey, 'base64url'), identity: this.key, pingMs: this.pingMs, handshakeMs: this.handshakeMs,
        hello: { name: this.name, platform: process.platform, kind: 'computer' },
      });
      try {
        let result;
        try { result = await connect(device.addresses); } catch (failure) {
          if (refused(failure)) throw failure;
          // Its address may have changed: ask the network, and believe the answer once the handshake there works.
          const found = (await this.#find(device)).filter(address => !device.addresses.includes(address));
          if (!found.length || this.#closed || !this.#devices.has(device.id)) throw failure;
          result = await connect(found);
          device.addresses = [...found, ...device.addresses].slice(0, 4);
          this.#saveDevices();
        }
        const { wire } = result;
        dial.wait = this.backoff.min;
        if (this.#closed || !this.#devices.has(device.id)) return wire.close('gone');
        this.#adopt(device, wire, true);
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
    const { action, link, name, id } = await readJson(req);
    try {
      if (action === 'pair') return send(res, 200, await this.pair());
      if (action === 'cancel') return send(res, 200, this.cancel());
      if (action === 'join') return send(res, 200, await this.join(link));
      if (action === 'rename') return send(res, 200, this.rename(name));
      if (action === 'remove') return send(res, 200, this.remove(id));
      if (action === 'firewall') return send(res, 200, await this.refreshFirewall());
    } catch (failure) {
      if (failure instanceof GatewayError) return error(res, failure.code === 'not-found' ? 404 : failure.code === 'bad-request' || failure.code === 'bad-link' ? 400 : 502, failure.code, failure.message);
      throw failure;
    }
    return error(res, 400, 'bad-request', 'action must be pair, cancel, join, rename, remove or firewall');
  }

  close() {
    this.#closed = true;
    this.#firewallEpoch++;
    clearTimeout(this.#pairTimer);
    for (const { timer } of this.#dials.values()) clearTimeout(timer);
    for (const { wire } of this.#connections.values()) wire.close('closing');
    // A watcher left open would keep the host's HTTP server from closing.
    for (const [res, done] of [...this.#watching]) { done(); res.end(); }
    this.#sync();
  }
}
