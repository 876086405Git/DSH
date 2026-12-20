// Multi-host Companion-Client Hive adapter over ds-harness-remote v1.
// Uses the companion `role: 'client'` credentials to open up to 12 concurrent Noise IK tunnels
// to sibling hosts, linking their Hive nodes over `agentBackends/watch` + `agentBackends/call`
// (`op: 'frames'`) with the strict `allowedFeed` fence (never leaking private chats).
import { timingSafeEqual } from 'node:crypto';
import { EventEmitter } from 'node:events';
import { NoiseSession } from '../gateway/noise.js';
import { allowedFeed } from './host-tunnel.js';
import {
  acceptNegotiatedCapabilities, createControlFrame, createNoisePrologue, createRemoteMessage,
  decodeControlFrame, decodeRelayDataFrame, decodeRemoteMessage, DshfCodec, encodeControlFrame,
  encodeRelayDataFrame, encodeRemoteMessage, fromBase64Url, IDENTITY_KEY_RE,
  MAX_CONTROL_FRAME_BYTES, MAX_RELAY_FRAME_BYTES, ProtocolError, remoteClientVersion, toBase64Url, uuidV7,
} from './protocol.js';
import { controlSocketUrl, RemoteApiError } from './server-api.js';

export const MAX_CONCURRENT_PEER_TUNNELS = 12;

function safeCloseWs(ws, code = 1000) {
  if (!ws) return;
  try {
    if (ws.readyState === WebSocket.OPEN || ws.readyState === WebSocket.CONNECTING) ws.close(code);
  } catch { /* ignore */ }
}

/** One Noise IK tunnel from this host's companion `client` device to one sibling `hostId`. */
export class PeerHiveTunnel extends EventEmitter {
  #api;
  #clientIdentity;
  #getClientAccessToken;
  #hub;
  #hostId;
  #pinnedKey;
  #onPin;
  #clientVersion;
  #timeoutMs;
  #logger;

  #ws = null;
  #dataWs = null;
  #dataReady = false;
  #limits = { maxControlFrameBytes: MAX_CONTROL_FRAME_BYTES, maxRelayFrameBytes: MAX_RELAY_FRAME_BYTES };
  #connectionId = null;
  #noise = null;
  #dshfIn = new DshfCodec();
  #dshfOut = new DshfCodec();
  #sendChain = Promise.resolve();
  #pendingRpcs = new Map(); // requestId -> { resolve, reject, timer }
  #watchStreamId = null;
  #remoteNodeId = null;
  #link = null;
  #earlyFrames = [];
  #outgoingFrames = [];
  #pumpingFrames = false;
  #closed = false;
  #describe = null;
  #hostIdentityKey = null;
  #watchdog = null;
  #lastHeard = 0;

  constructor({
    api, clientIdentity, getClientAccessToken, hub, hostId, pinnedKey = null, onPin,
    clientVersion, timeoutMs = 15_000, logger,
  }) {
    super();
    this.#api = api;
    this.#clientIdentity = clientIdentity;
    this.#getClientAccessToken = getClientAccessToken;
    this.#hub = hub;
    this.#hostId = hostId;
    this.#pinnedKey = pinnedKey;
    this.#onPin = onPin;
    this.#clientVersion = remoteClientVersion(clientVersion);
    this.#timeoutMs = timeoutMs;
    this.#logger = logger;
  }

  get hostId() { return this.#hostId; }
  get hostIdentityKey() { return this.#hostIdentityKey; }
  get describe() { return this.#describe; }
  get remoteNodeId() { return this.#remoteNodeId; }
  get closed() { return this.#closed; }

  #assertOpen() {
    if (this.#closed) throw new RemoteApiError('TRANSPORT_CLOSED', 'Peer tunnel closed.');
  }

  async connect() {
    try {
      this.#assertOpen();
      let token = await this.#getClientAccessToken(false);
      this.#assertOpen();
      let peer;
      try {
        peer = await this.#api.getDeviceDescriptor(token, this.#hostId);
      } catch (err) {
        this.#assertOpen();
        if (err instanceof RemoteApiError && err.status !== 403 && err.isAuthFailure) {
          token = await this.#getClientAccessToken(true);
          this.#assertOpen();
          peer = await this.#api.getDeviceDescriptor(token, this.#hostId);
        } else {
          throw err;
        }
      }
      this.#assertOpen();
      if (peer.role !== 'host' || peer.deviceId !== this.#hostId || !IDENTITY_KEY_RE.test(peer.identityKey)) {
        throw new RemoteApiError('INVALID_MESSAGE', 'The Server returned an invalid Host descriptor.');
      }
      if (peer.online === false) {
        throw new RemoteApiError('HOST_OFFLINE', 'The target Host is offline.', { retryable: true });
      }
      if (this.#pinnedKey) {
        const expected = Buffer.from(this.#pinnedKey, 'utf8');
        const actual = Buffer.from(peer.identityKey, 'utf8');
        if (expected.length !== actual.length || !timingSafeEqual(expected, actual)) {
          throw new RemoteApiError('PEER_IDENTITY_MISMATCH', 'Target Host identity key changed; refusing to connect.');
        }
      }
      this.#hostIdentityKey = peer.identityKey;
      const gateway = await this.#api.discoverHostGateway(token, this.#hostId);
      this.#assertOpen();

      await this.#openControlAndNoise(gateway, token, peer.identityKey);
      this.#assertOpen();
      if (!this.#pinnedKey) this.#onPin?.(this.#hostId, peer.identityKey, peer.name);
      await this.#probeAndLinkHive();
      this.#assertOpen();
      return this;
    } catch (err) {
      this.close('connect-failed');
      throw err;
    }
  }

  async #openControlAndNoise(gateway, token, hostIdentityKey) {
    this.#assertOpen();
    const offered = ['transport.relay', 'transport.relay.attach'];
    const ws = new WebSocket(controlSocketUrl(gateway));
    this.#ws = ws;

    let handshakeResolve, handshakeReject;
    let acceptResolve, acceptReject;
    const accepted = new Promise((res, rej) => { acceptResolve = res; acceptReject = rej; });
    const handshaked = new Promise((res, rej) => { handshakeResolve = res; handshakeReject = rej; });
    // Attach no-op rejection handlers upfront so a failure before `await handshaked` never triggers UnhandledPromiseRejection.
    accepted.catch(() => {});
    handshaked.catch(() => {});
    const rejectBoth = err => {
      acceptReject(err);
      handshakeReject(err);
    };
    const onTunnelClose = reason => {
      rejectBoth(new RemoteApiError('TRANSPORT_CLOSED', `Peer tunnel closed (${reason}).`));
    };
    this.once('close', onTunnelClose);

    const deadline = setTimeout(() => {
      const err = new RemoteApiError('CONNECTION_FAILED', 'Remote peer connect timed out.', { retryable: true });
      rejectBoth(err);
      this.close('timeout');
    }, this.#timeoutMs);
    deadline.unref?.();

    let acked = false;
    let assignment = null;

    ws.addEventListener('open', () => {
      if (this.#closed || this.#ws !== ws) return;
      try {
        this.#sendControl('hello', {
          role: 'client',
          deviceId: this.#clientIdentity.deviceId,
          accessToken: token,
          protocols: [1],
          capabilities: offered,
          ...(this.#clientVersion ? { clientVersion: this.#clientVersion } : {}),
        });
      } catch (err) {
        acceptReject(err);
      }
    });

    ws.addEventListener('message', event => {
      if (this.#closed || this.#ws !== ws) return;
      if (typeof event.data !== 'string') {
        const err = new ProtocolError('Control frame must be text JSON.');
        acceptReject(err);
        handshakeReject(err);
        this.close('protocol-error');
        return;
      }
      let frame;
      try { frame = decodeControlFrame(event.data, this.#limits); }
      catch (err) {
        acceptReject(err);
        handshakeReject(err);
        this.close('protocol-error');
        return;
      }
      this.#lastHeard = Date.now();
      const p = frame.payload;
      if (frame.type === 'ping') {
        try { this.#sendControl('pong', { nonce: p.nonce }); } catch { this.close('send-failed'); }
        return;
      }
      if (frame.type === 'error') {
        const err = new RemoteApiError(p.code, p.message, { retryable: p.retryable === true });
        acceptReject(err);
        handshakeReject(err);
        this.close(p.code);
        return;
      }
      if (frame.type === 'hello.ack') {
        if (acked) return this.close('protocol-error');
        try {
          const negotiated = acceptNegotiatedCapabilities(offered, p.capabilities);
          if (!negotiated.includes('transport.relay')) {
            throw new RemoteApiError('CAPABILITY_NOT_SUPPORTED', 'Server did not negotiate relay transport.');
          }
        } catch (err) {
          acceptReject(err);
          return this.close('capability-error');
        }
        acked = true;
        this.#limits = {
          maxControlFrameBytes: p.maxControlFrameBytes,
          maxRelayFrameBytes: p.maxRelayFrameBytes,
        };
        const heartbeatMs = p.heartbeatIntervalMs;
        const watchTimeout = Math.max(15_000, heartbeatMs * 3);
        this.#watchdog = setInterval(() => {
          if (this.#closed) return;
          if (Date.now() - this.#lastHeard >= watchTimeout) this.close('heartbeat-timeout');
        }, Math.max(1000, Math.min(heartbeatMs, 15_000)));
        this.#watchdog.unref?.();
        try {
          this.#sendControl('connect.request', {
            hostDeviceId: this.#hostId,
            preferredTransports: ['relay'],
          });
        } catch (err) {
          acceptReject(err);
        }
        return;
      }
      if (frame.type === 'connect.rejected') {
        const err = new RemoteApiError(p.code || 'CONNECTION_REJECTED', p.message || 'Host rejected connection.');
        acceptReject(err);
        this.close(err.code);
        return;
      }
      if (frame.type === 'connect.accepted') {
        this.#connectionId = p.connectionId;
        if (p.relayEndpoint && p.relayTicket) {
          assignment = { endpoint: p.relayEndpoint, ticket: p.relayTicket, epoch: p.relayEpoch ?? null };
        }
        acceptResolve();
        return;
      }
      if (frame.type === 'secure.handshake') {
        if (p.connectionId !== this.#connectionId || p.targetDeviceId !== this.#clientIdentity.deviceId || p.step !== 2) {
          const err = new ProtocolError('Invalid secure.handshake response.');
          handshakeReject(err);
          return this.close('handshake-failed');
        }
        try {
          this.#noise.readHandshake(fromBase64Url(p.data));
          if (!this.#noise.complete) throw new ProtocolError('Noise handshake incomplete.');
          handshakeResolve();
        } catch (err) {
          handshakeReject(err);
          this.close('handshake-failed');
        }
        return;
      }
      if (frame.type === 'relay') {
        if (this.#dataWs) return; // ciphertext belongs on data WS
        if (p.connectionId !== this.#connectionId || p.targetDeviceId !== this.#clientIdentity.deviceId) {
          return this.close('protocol-error');
        }
        this.#handleCiphertext(fromBase64Url(p.ciphertext), p.counter);
      }
    });

    ws.addEventListener('error', () => {
      if (this.#closed || this.#ws !== ws) return;
      const err = new RemoteApiError('CONNECTION_FAILED', 'Control WS failed.', { retryable: true });
      rejectBoth(err);
      this.close('socket-error');
    });
    ws.addEventListener('close', () => {
      if (this.#closed || this.#ws !== ws) return;
      const err = new RemoteApiError('CONNECTION_FAILED', 'Control WS closed.', { retryable: true });
      rejectBoth(err);
      this.close('socket-closed');
    });

    try {
      await accepted;
      this.#assertOpen();
      if (assignment) {
        await this.#attachDataSocket(assignment);
        this.#assertOpen();
      }
      this.#sendControl('transport.selected', {
        connectionId: this.#connectionId,
        targetDeviceId: this.#hostId,
        transport: 'relay',
      });
      this.#noise = new NoiseSession({
        initiator: true,
        privateKey: this.#clientIdentity.privateKey,
        remotePublicKey: fromBase64Url(hostIdentityKey),
        prologue: createNoisePrologue(this.#connectionId, this.#hostId, this.#clientIdentity.deviceId),
      });
      const step1 = this.#noise.writeHandshake(Buffer.alloc(0));
      this.#sendControl('secure.handshake', {
        connectionId: this.#connectionId,
        targetDeviceId: this.#hostId,
        step: 1,
        data: toBase64Url(step1),
      });
      await handshaked;
      this.#assertOpen();
    } finally {
      clearTimeout(deadline);
      this.off('close', onTunnelClose);
    }
  }

  #attachDataSocket({ endpoint, ticket, epoch }) {
    if (this.#closed) return Promise.reject(new RemoteApiError('TRANSPORT_CLOSED', 'Peer tunnel closed.'));
    return new Promise((resolve, reject) => {
      let ws;
      try { ws = new WebSocket(endpoint); }
      catch (err) { return reject(err); }
      this.#dataWs = ws;
      let settled = false;
      let timer;
      const onTunnelClose = reason => fail(new RemoteApiError('TRANSPORT_CLOSED', `Peer tunnel closed (${reason}).`));
      const fail = err => {
        clearTimeout(timer);
        this.off('close', onTunnelClose);
        if (!settled) { settled = true; reject(err); }
        this.close('relay-closed');
      };
      this.once('close', onTunnelClose);
      timer = setTimeout(() => {
        if (settled) return;
        settled = true;
        this.off('close', onTunnelClose);
        reject(new RemoteApiError('CONNECTION_FAILED', 'Relay data attach timed out.', { retryable: true }));
        this.close('relay-timeout');
      }, this.#timeoutMs);
      timer.unref?.();

      ws.addEventListener('open', () => {
        if (this.#closed || this.#dataWs !== ws) return safeCloseWs(ws, 1000);
        try {
          ws.send(encodeRelayDataFrame(createControlFrame('relay.attach', {
            connectionId: this.#connectionId,
            deviceId: this.#clientIdentity.deviceId,
            peerDeviceId: this.#hostId,
            ticket,
          }), this.#limits));
        } catch (err) {
          fail(err);
        }
      });

      ws.addEventListener('message', ev => {
        if (this.#closed || this.#dataWs !== ws) return;
        if (typeof ev.data !== 'string') return fail(new ProtocolError('Relay data frame must be text JSON.'));
        let frame;
        try { frame = decodeRelayDataFrame(ev.data, this.#limits); }
        catch (err) { return fail(err); }
        const p = frame.payload;
        if (frame.type === 'relay.ready') {
          if (p.connectionId !== this.#connectionId || (epoch != null && p.epoch !== epoch)) {
            return fail(new ProtocolError('Relay data attach mismatch.'));
          }
          this.#dataReady = true;
          clearTimeout(timer);
          this.off('close', onTunnelClose);
          if (!settled) { settled = true; resolve(); }
          return;
        }
        if (frame.type === 'ping') {
          try { ws.send(encodeRelayDataFrame(createControlFrame('pong', p), this.#limits)); }
          catch { fail(new Error('Relay pong failed')); }
          return;
        }
        if (frame.type === 'relay.detach') {
          this.close('relay-detached');
          return;
        }
        if (frame.type === 'relay') {
          if (!this.#dataReady || p.connectionId !== this.#connectionId || p.targetDeviceId !== this.#clientIdentity.deviceId) {
            return fail(new ProtocolError('Invalid relay data frame.'));
          }
          this.#handleCiphertext(fromBase64Url(p.ciphertext), p.counter);
        }
      });

      ws.addEventListener('error', () => {
        if (this.#closed || this.#dataWs !== ws) return;
        fail(new RemoteApiError('CONNECTION_FAILED', 'Relay data WS error.'));
      });
      ws.addEventListener('close', () => {
        if (this.#closed || this.#dataWs !== ws) return;
        fail(new RemoteApiError('CONNECTION_FAILED', 'Relay data WS closed.'));
      });
    });
  }

  #sendControl(type, payload) {
    if (!this.#ws || this.#ws.readyState !== WebSocket.OPEN) {
      throw new RemoteApiError('CONNECTION_FAILED', 'Control WS is not open.');
    }
    this.#ws.send(encodeControlFrame(createControlFrame(type, payload), this.#limits));
  }

  #sendRemote(msg) {
    if (this.#closed || !this.#noise?.complete) return Promise.reject(new Error('Tunnel closed'));
    const run = this.#sendChain.then(() => {
      if (this.#closed || !this.#noise?.complete) throw new Error('Tunnel closed');
      const plain = encodeRemoteMessage(msg);
      for (const fragment of this.#dshfOut.encode(plain)) {
        const counter = this.#noise.counters.sending;
        const sealed = this.#noise.encrypt(fragment);
        const payload = {
          connectionId: this.#connectionId,
          targetDeviceId: this.#hostId,
          counter,
          ciphertext: toBase64Url(sealed),
        };
        if (this.#dataWs) {
          if (this.#dataWs.readyState !== WebSocket.OPEN) throw new Error('Relay data WS closed');
          this.#dataWs.send(encodeRelayDataFrame(createControlFrame('relay', payload), this.#limits));
        } else {
          this.#sendControl('relay', payload);
        }
      }
    });
    this.#sendChain = run.catch(() => {});
    return run;
  }

  #handleCiphertext(ciphertext, counter) {
    if (this.#closed) return;
    try {
      if (!this.#noise?.complete) throw new ProtocolError('Ciphertext before handshake complete.');
      if (counter !== this.#noise.counters.receiving) {
        throw new ProtocolError('Relay counter mismatch.');
      }
      const plain = this.#noise.decrypt(ciphertext);
      const assembled = this.#dshfIn.decode(plain);
      if (!assembled) return;
      const msg = decodeRemoteMessage(assembled);
      this.#onRemoteMessage(msg);
    } catch {
      this.close('secure-channel-failed');
    }
  }

  #rpcCall(method, params, timeoutMs = 20_000) {
    if (this.#closed) return Promise.reject(new RemoteApiError('TRANSPORT_CLOSED', 'Peer tunnel is closed.'));
    const msg = createRemoteMessage('rpc.request', { method, params });
    return new Promise((resolve, reject) => {
      const timer = setTimeout(() => {
        this.#pendingRpcs.delete(msg.id);
        reject(new RemoteApiError('RPC_TIMEOUT', `RPC ${method} timed out.`, { retryable: true }));
      }, timeoutMs);
      timer.unref?.();
      this.#pendingRpcs.set(msg.id, { resolve, reject, timer });
      this.#sendRemote(msg).catch(err => {
        const pending = this.#pendingRpcs.get(msg.id);
        if (!pending) return;
        clearTimeout(pending.timer);
        this.#pendingRpcs.delete(msg.id);
        pending.reject(err);
      });
    });
  }

  #onRemoteMessage(msg) {
    if (msg.type === 'rpc.response') {
      const pending = this.#pendingRpcs.get(msg.payload?.requestId);
      if (!pending) return;
      clearTimeout(pending.timer);
      this.#pendingRpcs.delete(msg.payload.requestId);
      pending.resolve(msg.payload.result);
      return;
    }
    if (msg.type === 'rpc.error') {
      const pending = this.#pendingRpcs.get(msg.payload?.requestId);
      if (!pending) return;
      clearTimeout(pending.timer);
      this.#pendingRpcs.delete(msg.payload.requestId);
      pending.reject(new RemoteApiError(
        msg.payload.code || 'RPC_ERROR',
        msg.payload.message || 'Remote RPC failed.',
        { retryable: msg.payload.retryable === true },
      ));
      return;
    }
    if (msg.type === 'event') {
      const name = msg.payload?.event;
      const data = msg.payload?.data;
      if (data?.streamId !== this.#watchStreamId) return;
      if (name === 'harness.remote.frame' && data.hasValue === true) {
        this.#onWatchItem(data.value);
      } else if (name === 'harness.remote.stream.closed') {
        this.close('watch-closed');
      }
    }
  }

  #helloResolve = null;

  async #probeAndLinkHive() {
    this.#assertOpen();
    const desc = await this.#rpcCall('harness.transport.describe', {});
    this.#assertOpen();
    const caps = Array.isArray(desc?.capabilities) ? desc.capabilities : [];
    if (!caps.includes('harness.remote.v3') && !caps.includes('agent.backends.v1') && !caps.includes('dsh.go.agents.v1')) {
      throw new RemoteApiError('HARNESS_VERSION_INCOMPATIBLE', 'Target Host does not support agent backends over Remote.');
    }
    this.#describe = desc;

    const streamId = uuidV7();
    this.#watchStreamId = streamId;
    let helloTimer;
    let onClose;
    const cleanupHello = () => {
      clearTimeout(helloTimer);
      this.#helloResolve = null;
      if (onClose) this.off('close', onClose);
    };
    const helloReady = new Promise((resolve, reject) => {
      helloTimer = setTimeout(() => {
        cleanupHello();
        reject(new RemoteApiError('RPC_TIMEOUT', 'Hive link hello timed out.'));
      }, this.#timeoutMs);
      helloTimer.unref?.();
      onClose = () => {
        cleanupHello();
        reject(new RemoteApiError('TRANSPORT_CLOSED', 'Peer tunnel closed before Hive ready.'));
      };
      this.#helloResolve = nodeId => {
        cleanupHello();
        resolve(nodeId);
      };
      this.once('close', onClose);
    });
    helloReady.catch(() => {});

    const openWatch = payload => this.#rpcCall('harness.remote.stream.open', {
      streamId,
      endpoint: 'agentBackends/watch',
      payload,
    });
    let remoteNodeId;
    try {
      try {
        await openWatch({ args: { request: { node: this.#hub.node.id, hiveOnly: true } } });
      } catch (err) {
        const msg = String(err?.message ?? '');
        // Unmodified upstream plugin Hosts enforce `.strict()` on `{ node }` and reject `hiveOnly`;
        // fall back to `{ node }` while keeping our local `allowedFeed` fence in `#deliverInboundFrame`.
        const strictRejected = err instanceof RemoteApiError && (
          err.code === 'INVALID_PARAMS'
          || err.code === 'INVALID_MESSAGE'
          || err.code === 'BAD_REQUEST'
          || err.code === 'VALIDATION_ERROR'
          || err.status === 400
          || /unrecognized_keys|hiveOnly/i.test(msg)
        );
        if (!strictRejected || this.#closed) throw err;
        await openWatch({ args: { request: { node: this.#hub.node.id } } });
      }

      this.#assertOpen();
      remoteNodeId = await helloReady;
      this.#assertOpen();
    } finally {
      cleanupHello();
    }
    this.#remoteNodeId = remoteNodeId;
    this.#link = this.#hub.node.link(remoteNodeId, frame => this.#queueOutgoing(frame));
    for (const frame of this.#earlyFrames.splice(0)) this.#deliverInboundFrame(frame);
  }

  #deliverInboundFrame(frame) {
    if (!Array.isArray(frame) || typeof frame[0] !== 'string' || !this.#link) return;
    // Exact gateway.js fence: never expose private session feeds (`s/*`) to a peer computer.
    if (frame[0] === 'open' && !allowedFeed(frame[2])) {
      this.#queueOutgoing(['data', frame[1], null]);
      return;
    }
    this.#link.receive(frame);
  }

  #onWatchItem(item) {
    if (!item || typeof item !== 'object') return;
    if (!this.#remoteNodeId && typeof item.node === 'string' && item.node) {
      const resolve = this.#helloResolve;
      this.#helloResolve = null;
      resolve?.(item.node);
      return;
    }
    if (!Array.isArray(item.frames)) return;
    for (const frame of item.frames) {
      if (!this.#link) this.#earlyFrames.push(frame);
      else this.#deliverInboundFrame(frame);
    }
  }

  #queueOutgoing(frame) {
    if (this.#closed) return;
    this.#outgoingFrames.push(frame);
    if (this.#pumpingFrames) return;
    this.#pumpingFrames = true;
    const hasError = err => err != null
      && (typeof err === 'string' ? err.length > 0 : typeof err === 'object' ? Object.keys(err).length > 0 : Boolean(err));
    void (async () => {
      try {
        while (!this.#closed && this.#outgoingFrames.length > 0) {
          const batch = this.#outgoingFrames;
          this.#outgoingFrames = [];
          const res = await this.#rpcCall('harness.remote.call', {
            endpoint: 'agentBackends/call',
            payload: { args: { request: { op: 'frames', node: this.#hub.node.id, frames: batch } } },
          }, 30_000);
          if (!res || typeof res !== 'object' || res.ok === false || hasError(res.error)) {
            const err = res?.error;
            throw new RemoteApiError(
              (typeof err === 'object' && err?.code) || 'RPC_ERROR',
              (typeof err === 'object' ? err?.message : String(err || '')) || 'Remote Hive call failed.',
            );
          }
          const inner = res.value;
          if (inner && typeof inner === 'object' && (inner.ok === false || hasError(inner.error))) {
            const err = inner.error;
            throw new RemoteApiError(
              (typeof err === 'object' && err?.code) || 'RPC_ERROR',
              (typeof err === 'object' ? err?.message : String(err || '')) || 'Remote Hive frame batch failed.',
            );
          }
        }
      } catch (err) {
        this.#logger?.debug?.(`remote peer hive send failed (${this.#hostId}): ${err?.message ?? err}`);
        this.close('frames-send-failed');
      } finally {
        this.#pumpingFrames = false;
      }
    })();
  }

  close(reason = 'closed') {
    if (this.#closed) return;
    this.#closed = true;
    clearInterval(this.#watchdog);
    this.#watchdog = null;
    this.#link?.down();
    this.#link = null;
    this.#outgoingFrames = [];
    for (const { reject, timer } of this.#pendingRpcs.values()) {
      clearTimeout(timer);
      reject(new RemoteApiError('TRANSPORT_CLOSED', `Peer tunnel closed (${reason}).`));
    }
    this.#pendingRpcs.clear();
    safeCloseWs(this.#dataWs, 1000);
    safeCloseWs(this.#ws, 1000);
    this.#dataWs = null;
    this.#ws = null;
    this.#dshfIn.reset();
    this.#dshfOut.reset();
    this.emit('close', reason);
  }
}

/** Manages concurrent peer Hive tunnels (up to 12 sibling hosts simultaneously). */
export class ClientHivePool extends EventEmitter {
  #tunnels = new Map(); // hostId -> PeerHiveTunnel
  #connecting = new Map(); // hostId -> { tunnel, promise, cancelled }
  #closed = false;

  get connectedHostIds() {
    return [...this.#tunnels.keys()];
  }

  has(hostId) {
    return this.#tunnels.has(hostId);
  }

  get(hostId) {
    return this.#tunnels.get(hostId);
  }

  async connect(options) {
    if (this.#closed) {
      throw new RemoteApiError('TRANSPORT_CLOSED', 'Peer hive pool is closed.');
    }
    const { hostId } = options;
    const inflight = this.#connecting.get(hostId);
    if (inflight && !inflight.cancelled) return inflight.promise;
    if (!this.#tunnels.has(hostId) && this.#tunnels.size + this.#connecting.size >= MAX_CONCURRENT_PEER_TUNNELS) {
      throw new RemoteApiError('RATE_LIMITED', `Maximum of ${MAX_CONCURRENT_PEER_TUNNELS} concurrent peer hosts reached.`);
    }
    // Reconnecting the same host replaces only that host's tunnel; sibling hosts stay live.
    const previous = this.#tunnels.get(hostId);
    if (previous) {
      this.#tunnels.delete(hostId);
      previous.close('replaced');
    }
    const entry = { tunnel: null, promise: null, cancelled: false };
    const tunnel = new PeerHiveTunnel({
      ...options,
      onPin: options.onPin
        ? (...args) => {
          if (entry.cancelled || this.#closed) return;
          options.onPin(...args);
        }
        : undefined,
    });
    entry.tunnel = tunnel;
    const pending = tunnel.connect().then(() => {
      if (entry.cancelled || this.#closed || tunnel.closed) {
        tunnel.close('disconnected');
        throw new RemoteApiError('TRANSPORT_CLOSED', 'Peer tunnel disconnected.');
      }
      this.#tunnels.set(hostId, tunnel);
      tunnel.once('close', reason => {
        if (this.#tunnels.get(hostId) === tunnel) {
          this.#tunnels.delete(hostId);
          this.emit('change', { hostId, connected: false, reason });
        }
      });
      this.emit('change', { hostId, connected: true });
      return tunnel;
    }).finally(() => {
      if (this.#connecting.get(hostId) === entry) this.#connecting.delete(hostId);
    });
    entry.promise = pending;
    this.#connecting.set(hostId, entry);
    return pending;
  }

  disconnect(hostId) {
    if (hostId !== undefined && hostId !== null) {
      let any = false;
      const inflight = this.#connecting.get(hostId);
      if (inflight) {
        inflight.cancelled = true;
        this.#connecting.delete(hostId);
        inflight.tunnel.close('disconnected');
        any = true;
      }
      const tunnel = this.#tunnels.get(hostId);
      if (tunnel) {
        this.#tunnels.delete(hostId);
        tunnel.close('disconnected');
        any = true;
      }
      if (any) this.emit('change', { hostId, connected: false, reason: 'disconnected' });
      return any;
    }
    let any = false;
    for (const [id, inflight] of [...this.#connecting]) {
      inflight.cancelled = true;
      this.#connecting.delete(id);
      inflight.tunnel.close('disconnected');
      any = true;
    }
    for (const [id, tunnel] of [...this.#tunnels]) {
      this.#tunnels.delete(id);
      tunnel.close('disconnected');
      any = true;
    }
    if (any) this.emit('change', { hostId: null, connected: false, reason: 'disconnected' });
    return any;
  }

  close() {
    if (this.#closed) return;
    this.#closed = true;
    this.disconnect();
  }
}
