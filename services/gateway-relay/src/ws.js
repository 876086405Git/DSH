// Dependency-free RFC 6455 WebSocket server supporting text (0x01) and binary (0x02) frames,
// fragmentation, masking, ping/pong, close codes, maxPayload, and socket backpressure visibility.
import { createHash } from 'node:crypto';
import { EventEmitter } from 'node:events';

const GUID = '258EAFA5-E914-47DA-95CA-C5AB0DC85B11';
const DEFAULT_MAX_PAYLOAD = 131_072; // 128 KiB
const utf8 = new TextDecoder('utf-8', { fatal: true });

function encodeFrame(opcode, payload) {
  const body = typeof payload === 'string'
    ? Buffer.from(payload, 'utf8')
    : Buffer.isBuffer(payload) ? payload : Buffer.from(payload.buffer, payload.byteOffset, payload.byteLength);
  const len = body.length;
  let headLen = 2;
  if (len >= 126 && len < 65536) headLen = 4;
  else if (len >= 65536) headLen = 10;

  const frame = Buffer.allocUnsafe(headLen + len);
  frame[0] = 0x80 | opcode;
  if (len < 126) {
    frame[1] = len;
  } else if (len < 65536) {
    frame[1] = 126;
    frame.writeUInt16BE(len, 2);
  } else {
    frame[1] = 127;
    frame.writeUInt32BE(Math.floor(len / 0x100000000), 2);
    frame.writeUInt32BE(len >>> 0, 6);
  }
  body.copy(frame, headLen);
  return frame;
}

function hasUpgradeToken(connectionHeader) {
  return String(connectionHeader ?? '')
    .toLowerCase()
    .split(',')
    .some((part) => part.trim() === 'upgrade');
}

/**
 * Completes a WebSocket upgrade handshake. Returns a WsConnection, or undefined after
 * answering 400 on an invalid RFC 6455 version-13 upgrade request.
 */
export function acceptUpgrade(req, socket, head, { maxPayload = DEFAULT_MAX_PAYLOAD } = {}) {
  if (socket.destroyed || socket.readableEnded) {
    socket.destroy();
    return undefined;
  }
  socket.on('error', () => {});
  const key = req.headers['sec-websocket-key'];
  const upgrade = String(req.headers.upgrade ?? '').toLowerCase();
  const valid = req.method === 'GET'
    && upgrade === 'websocket'
    && hasUpgradeToken(req.headers.connection)
    && req.headers['sec-websocket-version'] === '13'
    && typeof key === 'string'
    && key.length === 24
    && Buffer.from(key, 'base64').length === 16;
  if (!valid) {
    socket.end('HTTP/1.1 400 Bad Request\r\nConnection: close\r\nContent-Length: 0\r\n\r\n');
    return undefined;
  }
  const accept = createHash('sha1').update(key + GUID).digest('base64');
  socket.write(
    'HTTP/1.1 101 Switching Protocols\r\n'
    + 'Upgrade: websocket\r\n'
    + 'Connection: Upgrade\r\n'
    + `Sec-WebSocket-Accept: ${accept}\r\n`
    + 'Cache-Control: no-store\r\n\r\n',
  );
  socket.setNoDelay?.(true);
  socket.setTimeout?.(0);
  return new WsConnection(socket, head, maxPayload);
}

export class WsConnection extends EventEmitter {
  closed = false;
  #socket;
  #maxPayload;
  #buf = Buffer.alloc(0);
  #storage;
  #fragmentOpcode = 0;
  #fragments = [];
  #fragmentBytes = 0;
  #closeTimer;

  constructor(socket, head, maxPayload = DEFAULT_MAX_PAYLOAD) {
    super();
    this.#socket = socket;
    this.#maxPayload = maxPayload;
    // Pause until the microtask flushes `head` so nextTick stream flowing can never overtake `head`,
    // and callers have attached message/close listeners synchronously before data arrives.
    socket.pause();
    socket.on('close', () => {
      clearTimeout(this.#closeTimer);
      this.#finish(1006);
    });
    // Release owners immediately on half-close instead of leaking an upgraded socket.
    socket.on('end', () => {
      socket.end();
      this.#armDestroy();
      this.#finish(1006);
    });
    socket.on('error', () => this.#finish(1006));
    queueMicrotask(() => {
      if (this.closed) return;
      if (head && head.length > 0) this.#onData(head);
      if (this.closed) return;
      socket.on('data', (chunk) => this.#onData(chunk));
      socket.resume();
    });
  }

  get writableLength() {
    if (this.closed || this.#socket.destroyed) return 0;
    return this.#socket.writableLength;
  }

  sendText(text) {
    if (this.closed) return false;
    return this.#socket.write(encodeFrame(0x1, String(text)));
  }

  sendBinary(data) {
    if (this.closed) return false;
    return this.#socket.write(encodeFrame(0x2, data));
  }

  ping(payload = Buffer.alloc(0)) {
    if (this.closed) return false;
    return this.#socket.write(encodeFrame(0x9, payload));
  }

  close(code = 1000, reason = '') {
    if (this.closed) return;
    const reasonBuf = Buffer.from(String(reason), 'utf8').subarray(0, 123);
    const payload = Buffer.allocUnsafe(2 + reasonBuf.length);
    payload.writeUInt16BE(code, 0);
    reasonBuf.copy(payload, 2);
    try { this.#socket.write(encodeFrame(0x8, payload)); } catch {}
    this.#socket.end();
    this.#armDestroy();
    this.#finish(code);
  }

  #armDestroy() {
    this.#closeTimer ??= setTimeout(() => this.#socket.destroy(), 1000);
    this.#closeTimer.unref?.();
  }

  #finish(code) {
    if (this.closed) return;
    this.closed = true;
    this.#storage = undefined;
    this.#buf = Buffer.alloc(0);
    this.#fragments = [];
    this.#fragmentOpcode = 0;
    this.#fragmentBytes = 0;
    this.emit('close', code);
  }

  #onData(chunk) {
    if (this.closed || chunk.length === 0) return;
    const previous = this.#buf;
    const size = previous.length + chunk.length;
    const capacity = this.#maxPayload + 14;
    if (previous.length === 0) {
      this.#buf = chunk;
    } else if (size > capacity) {
      this.#buf = Buffer.concat([previous, chunk]);
    } else {
      let storage = this.#storage;
      if (!storage || storage.length < size) {
        storage = Buffer.alloc(Math.min(capacity, Math.max(size, (storage?.length ?? 64) * 2)));
      }
      if (previous.buffer !== storage.buffer || previous.byteOffset !== storage.byteOffset) {
        previous.copy(storage, 0);
      }
      chunk.copy(storage, previous.length);
      this.#storage = storage;
      this.#buf = storage.subarray(0, size);
    }

    while (!this.closed) {
      const b = this.#buf;
      if (b.length < 2) break;
      const fin = (b[0] & 0x80) !== 0;
      const rsv = b[0] & 0x70;
      const opcode = b[0] & 0x0f;
      const masked = (b[1] & 0x80) !== 0;
      let len = b[1] & 0x7f;
      let off = 2;
      if (len === 126) {
        if (b.length < 4) break;
        len = b.readUInt16BE(2);
        off = 4;
      } else if (len === 127) {
        if (b.length < 10) break;
        const hi = b.readUInt32BE(2);
        if ((hi & 0x80000000) !== 0) return this.close(1002, 'protocol error');
        len = hi !== 0 ? Infinity : b.readUInt32BE(6);
        off = 10;
      }
      if (rsv !== 0 || !masked) return this.close(1002, 'protocol error');
      if (opcode >= 0x8 && (!fin || len > 125)) return this.close(1002, 'bad control frame');
      if (len > this.#maxPayload) return this.close(1009, 'message too big');
      if (b.length < off + 4 + len) break;

      const key = b.subarray(off, off + 4);
      const payload = Buffer.allocUnsafe(len);
      for (let i = 0; i < len; i++) payload[i] = b[off + 4 + i] ^ key[i & 3];
      this.#buf = b.subarray(off + 4 + len);
      this.#frame(fin, opcode, payload);
    }

    if (!this.closed && this.#buf.length === 0) {
      this.#buf = Buffer.alloc(0);
    }
  }

  #frame(fin, opcode, payload) {
    switch (opcode) {
      case 0x1:
      case 0x2: {
        if (this.#fragmentOpcode !== 0) return this.close(1002, 'unexpected data frame');
        if (fin) {
          this.#deliver(opcode, payload);
          return;
        }
        this.#fragmentOpcode = opcode;
        this.#fragments = payload.length > 0 ? [payload] : [];
        this.#fragmentBytes = payload.length;
        return;
      }
      case 0x0: {
        if (this.#fragmentOpcode === 0) return this.close(1002, 'unexpected continuation');
        this.#fragmentBytes += payload.length;
        if (this.#fragmentBytes > this.#maxPayload) return this.close(1009, 'message too big');
        if (payload.length > 0) this.#fragments.push(payload);
        if (!fin) return;
        const op = this.#fragmentOpcode;
        const whole = this.#fragments.length === 0
          ? Buffer.alloc(0)
          : this.#fragments.length === 1 ? this.#fragments[0] : Buffer.concat(this.#fragments);
        this.#fragmentOpcode = 0;
        this.#fragments = [];
        this.#fragmentBytes = 0;
        this.#deliver(op, whole);
        return;
      }
      case 0x8: {
        if (payload.length === 1) return this.close(1002, 'invalid close frame');
        let code = 1005;
        if (payload.length >= 2) {
          code = payload.readUInt16BE(0);
          if (payload.length > 2) {
            try { utf8.decode(payload.subarray(2)); } catch { return this.close(1007, 'invalid utf-8'); }
          }
        }
        if (!this.closed) {
          const echo = payload.length >= 2 ? payload.subarray(0, 2) : Buffer.alloc(0);
          try { this.#socket.write(encodeFrame(0x8, echo)); } catch {}
          this.#socket.end();
          this.#armDestroy();
        }
        this.#finish(code);
        return;
      }
      case 0x9:
        if (!this.closed) this.#socket.write(encodeFrame(0xa, payload));
        return;
      case 0xa:
        this.emit('pong', payload);
        return;
      default:
        return this.close(1002, 'unknown opcode');
    }
  }

  #deliver(opcode, payload) {
    if (opcode === 0x2) {
      this.emit('message', payload, true);
      return;
    }
    let text;
    try { text = utf8.decode(payload); } catch { return this.close(1007, 'invalid utf-8'); }
    this.emit('message', text, false);
  }
}
