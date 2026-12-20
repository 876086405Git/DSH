import test from 'node:test';
import assert from 'node:assert/strict';
import http from 'node:http';
import net from 'node:net';
import { randomBytes } from 'node:crypto';
import { acceptUpgrade } from '../src/ws.js';

function maskFrame({ fin = true, opcode, payload = Buffer.alloc(0), masked = true, rsv = 0 }) {
  const body = Buffer.isBuffer(payload) ? payload : Buffer.from(payload);
  const len = body.length;
  const head = [(fin ? 0x80 : 0) | rsv | opcode];
  const maskBit = masked ? 0x80 : 0;
  if (len < 126) {
    head.push(maskBit | len);
  } else if (len < 65536) {
    head.push(maskBit | 126, (len >> 8) & 0xff, len & 0xff);
  } else {
    head.push(
      maskBit | 127,
      0, 0, 0, 0,
      (len >>> 24) & 0xff, (len >>> 16) & 0xff, (len >>> 8) & 0xff, len & 0xff,
    );
  }
  if (!masked) return Buffer.concat([Buffer.from(head), body]);
  const key = randomBytes(4);
  const out = Buffer.allocUnsafe(body.length);
  for (let i = 0; i < body.length; i++) out[i] = body[i] ^ key[i & 3];
  return Buffer.concat([Buffer.from(head), key, out]);
}

function readServerFrame(buf) {
  if (buf.length < 2) return null;
  const opcode = buf[0] & 0x0f;
  let len = buf[1] & 0x7f;
  let off = 2;
  if (len === 126) {
    if (buf.length < 4) return null;
    len = buf.readUInt16BE(2);
    off = 4;
  } else if (len === 127) {
    if (buf.length < 10) return null;
    len = buf.readUInt32BE(6);
    off = 10;
  }
  if (buf.length < off + len) return null;
  return {
    opcode,
    payload: buf.subarray(off, off + len),
    rest: buf.subarray(off + len),
  };
}

async function rawUpgrade(port, extraHeaders = '') {
  const socket = net.connect({ host: '127.0.0.1', port });
  await new Promise((resolve, reject) => {
    socket.once('connect', resolve);
    socket.once('error', reject);
  });
  const key = randomBytes(16).toString('base64');
  socket.write(
    'GET / HTTP/1.1\r\n'
    + `Host: 127.0.0.1:${port}\r\n`
    + 'Upgrade: websocket\r\n'
    + 'Connection: keep-alive, Upgrade\r\n'
    + `Sec-WebSocket-Key: ${key}\r\n`
    + 'Sec-WebSocket-Version: 13\r\n'
    + extraHeaders
    + '\r\n',
  );
  let buf = Buffer.alloc(0);
  const headerEnd = await new Promise((resolve, reject) => {
    const onData = (chunk) => {
      buf = Buffer.concat([buf, chunk]);
      const idx = buf.indexOf('\r\n\r\n');
      if (idx !== -1) {
        socket.off('data', onData);
        resolve(idx);
      }
    };
    socket.on('data', onData);
    socket.once('error', reject);
  });
  const statusLine = buf.subarray(0, headerEnd).toString('utf8').split('\r\n')[0];
  let incoming = buf.subarray(headerEnd + 4);
  const waiters = [];
  socket.on('data', (chunk) => {
    incoming = Buffer.concat([incoming, chunk]);
    while (waiters.length) {
      const parsed = readServerFrame(incoming);
      if (!parsed) break;
      incoming = parsed.rest;
      waiters.shift()(parsed);
    }
  });
  const nextFrame = () => {
    const parsed = readServerFrame(incoming);
    if (parsed) {
      incoming = parsed.rest;
      return Promise.resolve(parsed);
    }
    return new Promise((resolve) => waiters.push(resolve));
  };
  return { socket, statusLine, nextFrame };
}

test('RFC 6455 fragmentation, interleaved ping/pong, binary & text echo, and error codes', async (t) => {
  const server = http.createServer();
  server.on('upgrade', (req, socket, head) => {
    const ws = acceptUpgrade(req, socket, head, { maxPayload: 1024 });
    if (!ws) return;
    ws.on('message', (data, isBinary) => {
      if (isBinary) ws.sendBinary(data);
      else ws.sendText(data);
    });
  });
  await new Promise((resolve) => server.listen(0, '127.0.0.1', resolve));
  const { port } = server.address();
  t.after(() => new Promise((resolve) => {
    server.close(() => resolve());
    server.closeAllConnections?.();
  }));

  // 1. Fragmented binary message with an interleaved ping frame split across TCP writes.
  const c1 = await rawUpgrade(port);
  assert.ok(c1.statusLine.includes('101'));
  const part1 = Buffer.from([1, 2, 3, 4]);
  const part2 = Buffer.from([5, 6, 7, 8, 9]);
  const f1 = maskFrame({ fin: false, opcode: 0x2, payload: part1 });
  const ping = maskFrame({ fin: true, opcode: 0x9, payload: Buffer.from('hi') });
  const f2 = maskFrame({ fin: true, opcode: 0x0, payload: part2 });
  // Feed byte-by-byte across chunks to exercise partial header/payload buffering.
  const combined = Buffer.concat([f1, ping, f2]);
  c1.socket.write(combined.subarray(0, 5));
  await new Promise((r) => setTimeout(r, 10));
  c1.socket.write(combined.subarray(5));

  const pong = await c1.nextFrame();
  assert.equal(pong.opcode, 0xa);
  assert.equal(pong.payload.toString('utf8'), 'hi');

  const echoed = await c1.nextFrame();
  assert.equal(echoed.opcode, 0x2);
  assert.deepEqual(echoed.payload, Buffer.concat([part1, part2]));
  c1.socket.destroy();

  // 2. Fragmented UTF-8 text message + empty binary frame.
  const c2 = await rawUpgrade(port);
  c2.socket.write(Buffer.concat([
    maskFrame({ fin: false, opcode: 0x1, payload: Buffer.from('hello ') }),
    maskFrame({ fin: true, opcode: 0x0, payload: Buffer.from('中继') }),
    maskFrame({ fin: true, opcode: 0x2, payload: Buffer.alloc(0) }),
  ]));
  const txt = await c2.nextFrame();
  assert.equal(txt.opcode, 0x1);
  assert.equal(txt.payload.toString('utf8'), 'hello 中继');
  const emptyBin = await c2.nextFrame();
  assert.equal(emptyBin.opcode, 0x2);
  assert.equal(emptyBin.payload.length, 0);
  c2.socket.destroy();

  // 3. Unmasked client frame -> 1002.
  const c3 = await rawUpgrade(port);
  c3.socket.write(maskFrame({ fin: true, opcode: 0x1, payload: Buffer.from('bad'), masked: false }));
  const close3 = await c3.nextFrame();
  assert.equal(close3.opcode, 0x8);
  assert.equal(close3.payload.readUInt16BE(0), 1002);
  c3.socket.destroy();

  // 4. Invalid UTF-8 in text frame -> 1007.
  const c4 = await rawUpgrade(port);
  c4.socket.write(maskFrame({ fin: true, opcode: 0x1, payload: Buffer.from([0xff, 0xfe]) }));
  const close4 = await c4.nextFrame();
  assert.equal(close4.opcode, 0x8);
  assert.equal(close4.payload.readUInt16BE(0), 1007);
  c4.socket.destroy();

  // 5. Fragmented message exceeding maxPayload (1024) -> 1009.
  const c5 = await rawUpgrade(port);
  c5.socket.write(Buffer.concat([
    maskFrame({ fin: false, opcode: 0x2, payload: Buffer.alloc(600, 1) }),
    maskFrame({ fin: true, opcode: 0x0, payload: Buffer.alloc(600, 2) }),
  ]));
  const close5 = await c5.nextFrame();
  assert.equal(close5.opcode, 0x8);
  assert.equal(close5.payload.readUInt16BE(0), 1009);
  c5.socket.destroy();

  // 6. Invalid upgrade request (wrong version) -> HTTP 400.
  const badSock = net.connect({ host: '127.0.0.1', port });
  await new Promise((r) => badSock.once('connect', r));
  badSock.write(
    `GET / HTTP/1.1\r\nHost: 127.0.0.1:${port}\r\nUpgrade: websocket\r\nConnection: Upgrade\r\nSec-WebSocket-Version: 12\r\n\r\n`,
  );
  const badResp = await new Promise((resolve) => {
    let text = '';
    badSock.on('data', (d) => { text += d.toString('utf8'); });
    badSock.once('close', () => resolve(text));
  });
  assert.ok(badResp.startsWith('HTTP/1.1 400'));
});
