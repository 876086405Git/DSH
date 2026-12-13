import { randomUUID } from 'node:crypto';
import { EventEmitter } from 'node:events';
import { PassThrough, Writable } from 'node:stream';

export const EXEC_HOST_CHANNEL_PATH = '/dsh-go/v1/exec-hosts/channel';
export const EXEC_HOST_CHUNK_BYTES = 32 * 1024;
export const EXEC_HOST_MESSAGE_BYTES = 256 * 1024;

const messages = {
  EXEC_HOST_APP_OFFLINE: 'The app execution channel is not connected.',
  EXEC_HOST_SSH_CONNECT_FAILED: 'The SSH host could not be reached.',
  EXEC_HOST_SSH_AUTH_FAILED: 'SSH authentication failed.',
  EXEC_HOST_SSH_HOST_KEY_UNTRUSTED: 'Confirm the host key in the app before connecting.',
  EXEC_HOST_SSH_HOST_KEY_CHANGED: 'The SSH host key does not match the saved fingerprint.',
  EXEC_HOST_SSH_CHANNEL_CLOSED: 'The SSH execution channel closed.',
  EXEC_HOST_SSH_HOST_REMOVED: 'The saved SSH host changed or was removed.',
};

export function execHostError(code) {
  return Object.assign(new Error(messages[code] ?? messages.EXEC_HOST_SSH_CHANNEL_CLOSED), { code });
}

function pending() {
  let resolve, reject;
  const promise = new Promise((yes, no) => { resolve = yes; reject = no; });
  // Setup may fail before a consumer has received its channel.
  promise.catch(() => {});
  return { promise, resolve, reject };
}

function hostsOf(raw) {
  if (!Array.isArray(raw)) throw new Error('invalid hosts');
  const hosts = new Map();
  for (const value of raw) {
    if (!value || typeof value !== 'object' || Array.isArray(value)) throw new Error('invalid host');
    const host = {};
    for (const key of ['id', 'name', 'host', 'user']) {
      if (typeof value[key] !== 'string' || !value[key] || /[\0\r\n]/.test(value[key])) throw new Error('invalid host');
      host[key] = value[key];
    }
    if (!Number.isInteger(value.port) || value.port < 1 || value.port > 65535 || hosts.has(host.id)) throw new Error('invalid host');
    host.port = value.port;
    for (const key of ['hostKeyType', 'hostKeyFingerprint']) {
      if (value[key] != null && (typeof value[key] !== 'string' || !value[key] || /[\0\r\n]/.test(value[key]))) throw new Error('invalid host key');
      host[key] = value[key] ?? null;
    }
    hosts.set(host.id, Object.freeze(host));
  }
  return hosts;
}

const identity = host => JSON.stringify([host.host, host.port, host.user, host.hostKeyType, host.hostKeyFingerprint]);

/** One app connection owns its host registrations and every byte channel opened through it. */
export class AppExecHostBroker extends EventEmitter {
  #socket;
  #hosts = new Map();
  #channels = new Map();
  #states = new Map();
  #disposed = false;

  get hosts() { return [...this.#hosts.values()]; }
  get connected() { return this.#socket !== undefined && !this.#socket.closed; }

  snapshot() {
    return { v: 1, connected: this.connected, hosts: this.hosts.map(host => ({
      ...host, handle: `app-ssh-${host.id}`, ...(this.#states.get(host.id) ?? {}),
    })) };
  }

  status(hostId, phase, error) {
    if (!this.#hosts.has(hostId) || this.#disposed) return;
    const state = { phase };
    if (error) state.error = { code: error.code ?? 'EXEC_HOST_SSH_CHANNEL_CLOSED', message: messages[error.code] ?? 'The execution environment could not be prepared.' };
    this.#states.set(hostId, state);
    this.#send({ type: 'status', hostId, ...state });
  }

  attach(socket) {
    if (this.#disposed) { socket.close(1001, 'bridge disposed'); return; }
    this.#detach();
    this.#socket = socket;
    socket.on('message', text => {
      if (this.#socket !== socket) return;
      try { this.#receive(JSON.parse(text)); }
      catch { socket.close(1002, 'invalid execution channel message'); }
    });
    socket.on('close', () => { if (this.#socket === socket) this.#detach(); });
    this.#send({ v: 1, type: 'ready' });
  }

  #send(message) {
    return this.connected && this.#socket.send(JSON.stringify(message));
  }

  #detach() {
    const socket = this.#socket;
    this.#socket = undefined;
    for (const request of [...this.#channels.values()]) this.#finish(request, execHostError('EXEC_HOST_APP_OFFLINE'));
    this.#hosts.clear();
    this.#states.clear();
    this.emit('hosts', []);
    socket?.close(1001, 'execution channel replaced');
  }

  #receive(message) {
    if (!message || typeof message !== 'object' || Array.isArray(message)) throw new Error('invalid message');
    if (message.type === 'hosts') {
      if (message.v !== 1) throw new Error('invalid version');
      const hosts = hostsOf(message.hosts);
      for (const request of [...this.#channels.values()]) {
        const host = hosts.get(request.hostId);
        if (!host || identity(host) !== request.identity) this.#cancel(request, execHostError('EXEC_HOST_SSH_HOST_REMOVED'));
      }
      for (const [id, host] of this.#hosts) {
        if (!hosts.has(id) || identity(hosts.get(id)) !== identity(host)) this.#states.delete(id);
      }
      this.#hosts = hosts;
      this.emit('hosts', this.hosts);
      return;
    }
    if (typeof message.id !== 'string') throw new Error('invalid channel id');
    const request = this.#channels.get(message.id);
    // A cancelled request can still have frames in flight; ids are never reused.
    if (!request) return;
    if (message.type === 'opened') {
      if (request.opened || request.cancelled) return;
      request.opened = true;
      request.open.resolve(request.channel);
    } else if (message.type === 'stdout' || message.type === 'stderr') {
      const stream = message.type;
      if ((!request.opened && !request.cancelled) || typeof message.data !== 'string' || !Number.isSafeInteger(message.seq) || message.seq !== request.sequences[stream] || request.writing[stream]) throw new Error('invalid output');
      const bytes = Buffer.from(message.data, 'base64');
      if (bytes.length > EXEC_HOST_CHUNK_BYTES || bytes.toString('base64') !== message.data) throw new Error('invalid output bytes');
      request.sequences[stream]++;
      if (request.cancelled) {
        this.#send({ type: 'ack', id: request.id, stream, seq: message.seq });
        return;
      }
      request.writing[stream] = true;
      request.channel[stream].write(bytes, () => {
        request.writing[stream] = false;
        if (this.#channels.get(request.id) === request) this.#send({ type: 'ack', id: request.id, stream, seq: message.seq });
      });
    } else if (message.type === 'ack') {
      if (request.cancelled) return;
      if (message.stream !== 'stdin' || !request.input || message.seq !== request.input.seq) throw new Error('invalid input acknowledgement');
      const input = request.input;
      request.input = undefined;
      input.resolve();
    } else if (message.type === 'exit') {
      if ((message.code !== null && !Number.isInteger(message.code)) || (message.signal !== null && typeof message.signal !== 'string')) throw new Error('invalid exit');
      if (!request.opened && !request.cancelled) throw new Error('channel exited before opening');
      this.#finish(request, request.cancelled, { exitCode: message.code, signal: message.signal });
    } else if (message.type === 'error') {
      const code = Object.hasOwn(messages, message.code) ? message.code : 'EXEC_HOST_SSH_CHANNEL_CLOSED';
      if (!request.cancelled) this.status(request.hostId, 'error', execHostError(code));
      this.#finish(request, request.cancelled ?? execHostError(code));
    } else throw new Error('invalid channel message');
  }

  async open(hostId, command, { signal } = {}) {
    signal?.throwIfAborted();
    if (this.#disposed || !this.connected) throw execHostError('EXEC_HOST_APP_OFFLINE');
    const host = this.#hosts.get(hostId);
    if (!host) throw execHostError('EXEC_HOST_SSH_HOST_REMOVED');
    const id = randomUUID();
    const request = {
      id, hostId, identity: identity(host), open: pending(), completion: pending(),
      opened: false, cancelled: undefined, sequences: { stdin: 0, stdout: 0, stderr: 0 },
      writing: { stdout: false, stderr: false },
    };
    const write = async bytes => {
      for (let offset = 0; offset < bytes.length; offset += EXEC_HOST_CHUNK_BYTES) {
        if (request.cancelled || this.#channels.get(id) !== request) throw request.cancelled ?? execHostError('EXEC_HOST_SSH_CHANNEL_CLOSED');
        const ack = pending(), seq = request.sequences.stdin++;
        request.input = { ...ack, seq };
        this.#send({ type: 'stdin', id, seq, data: bytes.subarray(offset, offset + EXEC_HOST_CHUNK_BYTES).toString('base64') });
        await ack.promise;
      }
    };
    const stdin = new Writable({
      highWaterMark: EXEC_HOST_CHUNK_BYTES,
      write: (bytes, _encoding, done) => { write(bytes).then(() => done(), done); },
      final: done => { this.#send({ type: 'eof', id }); done(); },
    });
    const stdout = new PassThrough({ highWaterMark: EXEC_HOST_CHUNK_BYTES });
    const stderr = new PassThrough({ highWaterMark: EXEC_HOST_CHUNK_BYTES });
    for (const stream of [stdin, stdout, stderr]) stream.on('error', () => {});
    request.channel = { stdin, stdout, stderr, done: request.completion.promise, close: () => this.#cancel(request, execHostError('EXEC_HOST_SSH_CHANNEL_CLOSED')) };
    const abort = () => this.#cancel(request, signal.reason ?? execHostError('EXEC_HOST_SSH_CHANNEL_CLOSED'));
    signal?.addEventListener('abort', abort, { once: true });
    request.unlisten = () => signal?.removeEventListener('abort', abort);
    this.#channels.set(id, request);
    this.#send({ type: 'open', id, hostId, command });
    return request.open.promise;
  }

  #cancel(request, error) {
    if (this.#channels.get(request.id) !== request || request.cancelled) return;
    request.cancelled = error;
    request.open.reject(error);
    request.input?.reject(error);
    request.channel.stdin.destroy(error);
    this.#send({ type: 'cancel', id: request.id });
    // done waits for the app's terminal reply; disconnect is an error, never an invented exit.
  }

  #finish(request, error, outcome) {
    if (!this.#channels.delete(request.id)) return;
    request.unlisten();
    request.input?.reject(error ?? execHostError('EXEC_HOST_SSH_CHANNEL_CLOSED'));
    request.channel.stdin.destroy();
    if (error) {
      request.channel.stdout.destroy(error);
      request.channel.stderr.destroy(error);
      request.open.reject(error);
      request.completion.reject(error);
    } else {
      request.channel.stdout.end();
      request.channel.stderr.end();
      request.completion.resolve(outcome);
    }
  }

  dispose() {
    if (this.#disposed) return;
    this.#disposed = true;
    this.#detach();
    this.removeAllListeners();
  }
}
