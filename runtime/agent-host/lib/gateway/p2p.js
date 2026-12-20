// Encrypted in-band WebRTC P2P upgrade (`open('p2p')` -> `dsh-gw` DataChannel -> Duplex)
// and `RTCH` 8 KiB chunking codec matching packages/dsh_remote/lib/src/transport/rtc_chunking.dart
// byte for byte.
import { Duplex } from 'node:stream';
import { mergeIceServers, normalizeIceServers } from './rtc.js';

export const P2P_CHANNEL_LABEL = 'dsh-gw';
export const P2P_MAX_LINE_BYTES = 128 * 1024;
export const P2P_MAX_ICE_CANDIDATES = 64;
export const P2P_NEGOTIATION_TIMEOUT_MS = 15_000;

export const RTCH_HEADER_BYTES = 12;
export const RTCH_PAYLOAD_BYTES = 8 * 1024;
export const RTCH_MAX_MESSAGE_BYTES = 4 * 1024 * 1024;
const RTCH_MAX_TOTAL = RTCH_MAX_MESSAGE_BYTES / RTCH_PAYLOAD_BYTES;
const RTCH_MAX_IN_FLIGHT = 8;
const RTCH_MAX_ASSEMBLY_AGE_MS = 30_000;
const RTCH_MAGIC = Buffer.from([0x52, 0x54, 0x43, 0x48]); // "RTCH"
const RTC_HIGH_WATER = 256 * 1024;

export class RtcChunkError extends Error {
  constructor(message) {
    super(message);
    this.name = 'RtcChunkError';
    this.code = 'rtc-chunk';
  }
}

function asBuffer(data) {
  if (Buffer.isBuffer(data)) return data;
  if (data instanceof ArrayBuffer) return Buffer.from(data);
  if (ArrayBuffer.isView(data)) return Buffer.from(data.buffer, data.byteOffset, data.byteLength);
  if (typeof data === 'string') return Buffer.from(data, 'utf8');
  return Buffer.alloc(0);
}

/**
 * `RTCH` framing: `magic(4 = "RTCH") | messageId(u32 BE) | index(u16 BE) | total(u16 BE) | payload`.
 * Messages up to 8 KiB travel unchanged; larger messages up to 4 MiB split into 8 KiB chunks.
 */
export class RtcChunkCodec {
  #nextId = 1;
  #assemblies = new Map();

  encode(data) {
    const buf = asBuffer(data);
    if (buf.length <= RTCH_PAYLOAD_BYTES) return [buf];
    if (buf.length > RTCH_MAX_MESSAGE_BYTES) {
      throw new RtcChunkError('WebRTC transport message exceeds the reassembly limit.');
    }
    const id = this.#nextId;
    this.#nextId = id === 0xffffffff ? 1 : id + 1;
    const total = Math.ceil(buf.length / RTCH_PAYLOAD_BYTES);
    const frames = [];
    for (let index = 0; index < total; index++) {
      const start = index * RTCH_PAYLOAD_BYTES;
      const length = Math.min(RTCH_PAYLOAD_BYTES, buf.length - start);
      const frame = Buffer.allocUnsafe(RTCH_HEADER_BYTES + length);
      RTCH_MAGIC.copy(frame, 0);
      frame.writeUInt32BE(id, 4);
      frame.writeUInt16BE(index, 8);
      frame.writeUInt16BE(total, 10);
      buf.copy(frame, RTCH_HEADER_BYTES, start, start + length);
      frames.push(frame);
    }
    return frames;
  }

  /** Returns the complete message once `frame` finishes one, else `null`. Throws `RtcChunkError` on invalid input. */
  decode(frame, now = Date.now()) {
    const buf = asBuffer(frame);
    if (!RtcChunkCodec.#isChunk(buf)) {
      if (buf.length > RTCH_MAX_MESSAGE_BYTES) {
        throw new RtcChunkError('WebRTC transport message exceeds the reassembly limit.');
      }
      return buf;
    }
    if (buf.length < RTCH_HEADER_BYTES) {
      throw new RtcChunkError('WebRTC transport chunk header is invalid.');
    }
    const id = buf.readUInt32BE(4);
    const index = buf.readUInt16BE(8);
    const total = buf.readUInt16BE(10);
    if (id === 0 || total < 2 || total > RTCH_MAX_TOTAL || index >= total) {
      throw new RtcChunkError('WebRTC transport chunk metadata is invalid.');
    }
    const chunk = buf.subarray(RTCH_HEADER_BYTES);
    if (
      chunk.length > RTCH_PAYLOAD_BYTES
      || (index < total - 1 && chunk.length !== RTCH_PAYLOAD_BYTES)
      || (index === total - 1 && chunk.length === 0)
    ) {
      throw new RtcChunkError('WebRTC transport chunk length is invalid.');
    }
    for (const [key, entry] of this.#assemblies) {
      if (now - entry.updatedAt > RTCH_MAX_ASSEMBLY_AGE_MS) this.#assemblies.delete(key);
    }
    let assembly = this.#assemblies.get(id);
    if (!assembly) {
      if (index !== 0 || this.#assemblies.size >= RTCH_MAX_IN_FLIGHT) {
        throw new RtcChunkError('WebRTC transport chunk sequence is invalid.');
      }
      assembly = { total, chunks: [], bytes: 0, updatedAt: now };
      this.#assemblies.set(id, assembly);
    }
    if (assembly.total !== total || index !== assembly.chunks.length) {
      this.#assemblies.delete(id);
      throw new RtcChunkError('WebRTC transport chunk sequence is invalid.');
    }
    assembly.chunks.push(Buffer.from(chunk));
    assembly.bytes += chunk.length;
    assembly.updatedAt = now;
    if (assembly.chunks.length < total) return null;
    this.#assemblies.delete(id);
    return Buffer.concat(assembly.chunks, assembly.bytes);
  }

  reset() {
    this.#nextId = 1;
    this.#assemblies.clear();
  }

  static #isChunk(buf) {
    return buf.length >= 4
      && buf[0] === RTCH_MAGIC[0]
      && buf[1] === RTCH_MAGIC[1]
      && buf[2] === RTCH_MAGIC[2]
      && buf[3] === RTCH_MAGIC[3];
  }
}

function listen(target, event, handler) {
  if (!target) return () => {};
  if (typeof target.addEventListener === 'function') {
    target.addEventListener(event, handler);
    return () => target.removeEventListener(event, handler);
  }
  const prop = `on${event}`;
  target[prop] = handler;
  return () => { if (target[prop] === handler) target[prop] = null; };
}

function safeCloseDc(dc) {
  if (!dc) return;
  try {
    if (dc.readyState !== 'closed') dc.close();
  } catch { /* already closed */ }
}

function safeClosePc(pc) {
  if (!pc) return;
  try {
    const out = pc.close();
    if (out && typeof out.catch === 'function') out.catch(() => {});
  } catch { /* already closed */ }
}

/**
 * Wraps an `RTCPeerConnection` and its ordered `dsh-gw` DataChannel in a Node `Duplex`
 * carrying `RTCH`-chunked binary payloads for Noise IK + `Wire`.
 */
export function rtcToDuplex(pc, dc, initialMessages = []) {
  try { if ('binaryType' in dc) dc.binaryType = 'arraybuffer'; } catch { /* read-only in some stacks */ }
  const outgoing = new RtcChunkCodec();
  const incoming = new RtcChunkCodec();
  let closed = dc.readyState === 'closed' || dc.readyState === 'closing';
  let drainTimer = null;
  let pendingWrite = null;
  let waitingOpen = null;
  const unsubs = [];

  const finishWrite = err => {
    clearTimeout(drainTimer);
    drainTimer = null;
    const cb = pendingWrite;
    pendingWrite = null;
    cb?.(err);
  };

  const sendChunk = (buf, callback) => {
    if (closed || dc.readyState !== 'open') {
      return callback(new Error('p2p data channel is closed'));
    }
    let frames;
    try {
      frames = outgoing.encode(buf);
      for (const item of frames) {
        dc.send(new Uint8Array(item.buffer, item.byteOffset, item.byteLength));
      }
    } catch (failure) {
      return callback(failure);
    }
    if (typeof dc.bufferedAmount !== 'number' || dc.bufferedAmount <= RTC_HIGH_WATER) return callback();
    pendingWrite = callback;
    const poll = () => {
      if (closed || dc.readyState !== 'open' || duplex.destroyed) {
        return finishWrite(new Error('p2p data channel closed while draining'));
      }
      if (dc.bufferedAmount <= RTC_HIGH_WATER) return finishWrite();
      drainTimer = setTimeout(poll, 5);
      drainTimer.unref();
    };
    drainTimer = setTimeout(poll, 5);
    drainTimer.unref();
  };

  const duplex = new Duplex({
    allowHalfOpen: false,
    read() {},
    write(chunk, _encoding, callback) {
      if (closed || dc.readyState === 'closing' || dc.readyState === 'closed') {
        return callback(new Error('p2p data channel is closed'));
      }
      const buf = asBuffer(chunk);
      if (dc.readyState === 'connecting') {
        waitingOpen = { buf, callback };
        return;
      }
      sendChunk(buf, callback);
    },
    final(callback) {
      if (!closed && dc.readyState === 'open') {
        setImmediate(() => safeCloseDc(dc));
      }
      callback();
    },
    destroy(error, callback) {
      closed = true;
      for (const unsub of unsubs.splice(0)) unsub();
      const queued = waitingOpen;
      waitingOpen = null;
      queued?.callback(error || new Error('p2p data channel destroyed'));
      finishWrite(error || new Error('p2p data channel destroyed'));
      safeCloseDc(dc);
      safeClosePc(pc);
      callback(error);
    },
  });

  const handleClose = () => {
    if (closed) return;
    closed = true;
    const queued = waitingOpen;
    waitingOpen = null;
    queued?.callback(new Error('p2p data channel closed'));
    finishWrite(new Error('p2p data channel closed'));
    if (duplex.destroyed) return;
    duplex.push(null);
    if (duplex.readableLength === 0) duplex.destroy();
    else duplex.once('end', () => duplex.destroy());
  };

  const handleMessage = event => {
    if (duplex.destroyed || closed) return;
    const raw = asBuffer(event?.data ?? event);
    let assembled;
    try {
      assembled = incoming.decode(raw);
    } catch (failure) {
      closed = true;
      safeCloseDc(dc);
      safeClosePc(pc);
      duplex.destroy(failure);
      return;
    }
    if (assembled && assembled.length > 0) duplex.push(assembled);
  };

  const handleOpen = () => {
    if (closed || duplex.destroyed || !waitingOpen) return;
    const { buf, callback } = waitingOpen;
    waitingOpen = null;
    sendChunk(buf, callback);
  };

  const handleState = () => {
    const conn = pc?.connectionState;
    const ice = pc?.iceConnectionState;
    if (conn === 'failed' || conn === 'closed' || ice === 'failed' || ice === 'closed') {
      handleClose();
    }
  };

  unsubs.push(
    listen(dc, 'message', handleMessage),
    listen(dc, 'open', handleOpen),
    listen(dc, 'close', handleClose),
    listen(dc, 'error', () => {
      if (!duplex.destroyed) duplex.destroy(new Error('p2p data channel error'));
    }),
    listen(pc, 'connectionstatechange', handleState),
    listen(pc, 'iceconnectionstatechange', handleState),
  );

  if (closed) {
    duplex.push(null);
    duplex.destroy();
  } else {
    for (const msg of initialMessages) handleMessage(msg);
  }
  return duplex;
}

// ── newline-delimited JSON signaling over `open('p2p')` ──────────────────────

function sendSignal(stream, msg) {
  if (stream.destroyed || stream.writableEnded) return;
  try { stream.write(`${JSON.stringify(msg)}\n`); } catch { /* stream closing */ }
}

function endSignal(stream, abortReason) {
  if (stream.destroyed) return;
  if (abortReason) sendSignal(stream, { type: 'abort', reason: abortReason });
  if (!stream.writableEnded) {
    try { stream.end(); } catch { stream.destroy(); }
  }
}

function attachLineReader(stream, onMessage, onError) {
  let buf = Buffer.alloc(0);
  const onData = chunk => {
    const part = asBuffer(chunk);
    buf = buf.length ? Buffer.concat([buf, part]) : part;
    for (;;) {
      const nl = buf.indexOf(0x0a);
      if (nl < 0) {
        if (buf.length > P2P_MAX_LINE_BYTES) return onError('line-too-large');
        return;
      }
      if (nl > P2P_MAX_LINE_BYTES) return onError('line-too-large');
      const raw = buf.subarray(0, nl).toString('utf8').replace(/\r$/, '');
      buf = buf.subarray(nl + 1);
      if (!raw) continue;
      let msg;
      try { msg = JSON.parse(raw); } catch { return onError('bad-json'); }
      if (!msg || typeof msg !== 'object' || Array.isArray(msg)) return onError('bad-message');
      onMessage(msg);
    }
  };
  stream.on('data', onData);
  return () => stream.off('data', onData);
}

function serializeCandidate(cand) {
  if (!cand || typeof cand.candidate !== 'string' || !cand.candidate) return null;
  return {
    candidate: cand.candidate,
    sdpMid: cand.sdpMid ?? null,
    sdpMLineIndex: Number.isInteger(cand.sdpMLineIndex) ? cand.sdpMLineIndex : null,
  };
}

function parseRemoteCandidate(raw) {
  if (!raw || typeof raw !== 'object' || typeof raw.candidate !== 'string') return undefined;
  // Empty string marks end-of-candidates in some WebRTC stacks; ignore without failing.
  if (!raw.candidate) return null;
  const init = { candidate: raw.candidate };
  if (raw.sdpMid !== undefined && raw.sdpMid !== null) init.sdpMid = String(raw.sdpMid);
  if (Number.isInteger(raw.sdpMLineIndex)) init.sdpMLineIndex = raw.sdpMLineIndex;
  return init;
}

/**
 * Host side (answerer) of the in-band `p2p` stream.
 * Resolves to an open `rtcToDuplex(pc, dc)` ready for `Gateway.#accept(duplex, { path: 'p2p' })`,
 * or `null` on abort/failure/timeout without ever disturbing the underlying relay wire.
 */
export function answerP2pStream({
  stream,
  rtcFactory,
  iceServers = [],
  timeoutMs = P2P_NEGOTIATION_TIMEOUT_MS,
  signal,
  logger,
}) {
  return new Promise(resolve => {
    let settled = false;
    let handedOver = false;
    let offerReceived = false;
    let dcAttached = false;
    let answerSent = false;
    let remoteSet = false;
    let sentCandidates = 0;
    let receivedCandidates = 0;
    let pc = null;
    const localIceQueue = [];
    const remoteIceQueue = [];
    const sigUnsubs = [];

    const detachSignaling = () => {
      clearTimeout(timer);
      stopReader();
      stream.off('close', onStreamClose);
      stream.off('end', onStreamEnd);
      signal?.removeEventListener('abort', onExternalAbort);
      for (const unsub of sigUnsubs.splice(0)) unsub();
    };

    const fail = (reason, sendAbort) => {
      if (settled) return;
      settled = true;
      detachSignaling();
      logger?.debug?.(`p2p answer aborted (${reason})`);
      endSignal(stream, sendAbort ? reason : null);
      safeClosePc(pc);
      resolve(null);
    };

    const succeed = (dc, earlyMessages = []) => {
      if (settled) return;
      settled = true;
      handedOver = true;
      detachSignaling();
      const duplex = rtcToDuplex(pc, dc, earlyMessages);
      endSignal(stream, null);
      resolve(duplex);
    };

    const onExternalAbort = () => fail('closing', true);
    signal?.addEventListener('abort', onExternalAbort, { once: true });

    const onStreamClose = () => {
      if (settled || handedOver) return;
      fail('stream-closed', false);
    };
    const onStreamEnd = () => {
      if (settled || handedOver || offerReceived) return;
      fail('stream-ended', false);
    };
    stream.on('close', onStreamClose);
    stream.on('end', onStreamEnd);
    stream.on('error', () => fail('stream-error', false));

    const timer = setTimeout(() => fail('timeout', true), timeoutMs);
    timer.unref();

    const flushLocalIce = () => {
      while (localIceQueue.length && !settled) {
        sendSignal(stream, { type: 'ice', candidate: localIceQueue.shift() });
      }
    };

    const addCandidate = init => {
      if (!pc || settled) return;
      Promise.resolve(pc.addIceCandidate(init)).catch(() => {});
    };

    const handleOffer = async msg => {
      if (offerReceived) return fail('unexpected-offer', true);
      if (typeof msg.sdp !== 'string' || !msg.sdp) return fail('invalid-offer', true);
      offerReceived = true;
      const mergedIce = mergeIceServers(normalizeIceServers(msg.iceServers), iceServers);
      try {
        pc = await rtcFactory({ iceServers: mergedIce });
      } catch {
        return fail('rtc-init-failed', true);
      }
      if (settled) return safeClosePc(pc);

      try {
        sigUnsubs.push(
          listen(pc, 'icecandidate', ev => {
            if (settled || handedOver) return;
            const payload = serializeCandidate(ev?.candidate ?? ev);
            if (!payload || sentCandidates >= P2P_MAX_ICE_CANDIDATES) return;
            sentCandidates++;
            if (answerSent) sendSignal(stream, { type: 'ice', candidate: payload });
            else localIceQueue.push(payload);
          }),
          listen(pc, 'connectionstatechange', () => {
            if (settled || handedOver) return;
            if (pc.connectionState === 'failed' || pc.connectionState === 'closed') fail('ice-failed', true);
          }),
          listen(pc, 'iceconnectionstatechange', () => {
            if (settled || handedOver) return;
            if (pc.iceConnectionState === 'failed' || pc.iceConnectionState === 'closed') fail('ice-failed', true);
          }),
          listen(pc, 'datachannel', ev => {
            if (settled || handedOver || dcAttached) return;
            const dc = ev?.channel ?? ev;
            if (!dc || dc.label !== P2P_CHANNEL_LABEL) {
              safeCloseDc(dc);
              return;
            }
            dcAttached = true;
            if (dc.readyState === 'open') return succeed(dc);
            const earlyMessages = [];
            sigUnsubs.push(
              listen(dc, 'message', msgEv => { earlyMessages.push(msgEv); }),
              listen(dc, 'open', () => succeed(dc, earlyMessages)),
              listen(dc, 'close', () => { if (!handedOver) fail('channel-closed', true); }),
              listen(dc, 'error', () => { if (!handedOver) fail('channel-error', true); }),
            );
          }),
        );

        await pc.setRemoteDescription({ type: 'offer', sdp: msg.sdp });
        if (settled) return;
        remoteSet = true;
        for (const cand of remoteIceQueue.splice(0)) addCandidate(cand);
        const answer = await pc.createAnswer();
        if (settled) return;
        await pc.setLocalDescription(answer);
        if (settled) return;
        sendSignal(stream, { type: 'answer', sdp: answer.sdp });
        answerSent = true;
        flushLocalIce();
      } catch {
        fail('negotiation-failed', true);
      }
    };

    const stopReader = attachLineReader(stream, msg => {
      if (settled) return;
      if (msg.type === 'abort') return fail(typeof msg.reason === 'string' ? msg.reason : 'remote-abort', false);
      if (msg.type === 'offer') return void handleOffer(msg);
      if (msg.type === 'ice') {
        if (!offerReceived) return fail('unexpected-ice', true);
        receivedCandidates++;
        if (receivedCandidates > P2P_MAX_ICE_CANDIDATES) return fail('too-many-candidates', true);
        const init = parseRemoteCandidate(msg.candidate);
        if (init === undefined) return fail('invalid-ice', true);
        if (init === null) return;
        if (remoteSet) addCandidate(init);
        else remoteIceQueue.push(init);
        return;
      }
      fail('unknown-message', true);
    }, reason => fail(reason, true));
  });
}

/**
 * Initiator / dialing computer side (offerer) of the in-band `p2p` stream.
 * Opens `wire.open('p2p')`, negotiates WebRTC offer/answer/trickle ICE, and resolves to an open
 * `rtcToDuplex(pc, dc)` ready for `dialGateway({ socket: duplex, path: 'p2p', ... })`, or `null`.
 */
export function initiateP2pUpgrade({
  wire,
  rtcFactory,
  iceServers = [],
  offerIceServers = [],
  timeoutMs = P2P_NEGOTIATION_TIMEOUT_MS,
  signal,
  logger,
}) {
  if (!wire || wire.closed) return Promise.resolve(null);
  return new Promise(resolve => {
    const stream = wire.open('p2p');
    let settled = false;
    let handedOver = false;
    let offerSent = false;
    let answerReceived = false;
    let remoteSet = false;
    let sentCandidates = 0;
    let receivedCandidates = 0;
    let pc = null;
    let dc = null;
    const localIceQueue = [];
    const remoteIceQueue = [];
    const sigUnsubs = [];

    const detachSignaling = () => {
      clearTimeout(timer);
      stopReader();
      stream.off('close', onStreamClose);
      stream.off('end', onStreamEnd);
      signal?.removeEventListener('abort', onExternalAbort);
      for (const unsub of sigUnsubs.splice(0)) unsub();
    };

    const fail = (reason, sendAbort) => {
      if (settled) return;
      settled = true;
      detachSignaling();
      logger?.debug?.(`p2p initiate aborted (${reason})`);
      endSignal(stream, sendAbort ? reason : null);
      safeCloseDc(dc);
      safeClosePc(pc);
      resolve(null);
    };

    const succeed = dc => {
      if (settled) return;
      settled = true;
      handedOver = true;
      detachSignaling();
      const duplex = rtcToDuplex(pc, dc);
      endSignal(stream, null);
      resolve(duplex);
    };

    const onExternalAbort = () => fail('closing', true);
    signal?.addEventListener('abort', onExternalAbort, { once: true });

    const onStreamClose = () => {
      if (settled || handedOver) return;
      fail(stream.resetReason ? 'stream-reset' : 'stream-closed', false);
    };
    const onStreamEnd = () => {
      if (settled || handedOver || answerReceived) return;
      fail('stream-ended', false);
    };
    stream.on('close', onStreamClose);
    stream.on('end', onStreamEnd);
    stream.on('error', () => fail('stream-error', false));

    const timer = setTimeout(() => fail('timeout', true), timeoutMs);
    timer.unref();

    const flushLocalIce = () => {
      while (localIceQueue.length && !settled) {
        sendSignal(stream, { type: 'ice', candidate: localIceQueue.shift() });
      }
    };

    const addCandidate = init => {
      if (!pc || settled) return;
      Promise.resolve(pc.addIceCandidate(init)).catch(() => {});
    };

    const handleAnswer = async msg => {
      if (answerReceived) return fail('unexpected-answer', true);
      if (typeof msg.sdp !== 'string' || !msg.sdp) return fail('invalid-answer', true);
      answerReceived = true;
      try {
        await pc.setRemoteDescription({ type: 'answer', sdp: msg.sdp });
        if (settled) return;
        remoteSet = true;
        for (const cand of remoteIceQueue.splice(0)) addCandidate(cand);
      } catch {
        fail('invalid-answer', true);
      }
    };

    const stopReader = attachLineReader(stream, msg => {
      if (settled) return;
      if (msg.type === 'abort') return fail(typeof msg.reason === 'string' ? msg.reason : 'remote-abort', false);
      if (msg.type === 'answer') return void handleAnswer(msg);
      if (msg.type === 'ice') {
        receivedCandidates++;
        if (receivedCandidates > P2P_MAX_ICE_CANDIDATES) return fail('too-many-candidates', true);
        const init = parseRemoteCandidate(msg.candidate);
        if (init === undefined) return fail('invalid-ice', true);
        if (init === null) return;
        if (remoteSet) addCandidate(init);
        else remoteIceQueue.push(init);
        return;
      }
      fail('unknown-message', true);
    }, reason => fail(reason, true));

    void (async () => {
      try {
        pc = await rtcFactory({ iceServers: normalizeIceServers(iceServers) });
      } catch {
        return fail('rtc-init-failed', true);
      }
      if (settled) return safeClosePc(pc);

      try {
        dc = pc.createDataChannel(P2P_CHANNEL_LABEL, { ordered: true });
        sigUnsubs.push(
          listen(pc, 'icecandidate', ev => {
            if (settled || handedOver) return;
            const payload = serializeCandidate(ev?.candidate ?? ev);
            if (!payload || sentCandidates >= P2P_MAX_ICE_CANDIDATES) return;
            sentCandidates++;
            if (offerSent) sendSignal(stream, { type: 'ice', candidate: payload });
            else localIceQueue.push(payload);
          }),
          listen(pc, 'connectionstatechange', () => {
            if (settled || handedOver) return;
            if (pc.connectionState === 'failed' || pc.connectionState === 'closed') fail('ice-failed', true);
          }),
          listen(pc, 'iceconnectionstatechange', () => {
            if (settled || handedOver) return;
            if (pc.iceConnectionState === 'failed' || pc.iceConnectionState === 'closed') fail('ice-failed', true);
          }),
          listen(dc, 'open', () => succeed(dc)),
          listen(dc, 'close', () => { if (!handedOver) fail('channel-closed', true); }),
          listen(dc, 'error', () => { if (!handedOver) fail('channel-error', true); }),
        );

        const offer = await pc.createOffer();
        if (settled) return;
        await pc.setLocalDescription(offer);
        if (settled) return;
        const normalizedOfferIce = normalizeIceServers(offerIceServers);
        const payload = { type: 'offer', sdp: offer.sdp };
        if (normalizedOfferIce.length) payload.iceServers = normalizedOfferIce;
        sendSignal(stream, payload);
        offerSent = true;
        flushLocalIce();
      } catch {
        fail('offer-failed', true);
      }
    })();
  });
}
