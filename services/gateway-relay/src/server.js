// HTTP + WebSocket server wiring for dsh-go-relay/1 with optional BASE_PATH subpath support.
import http from 'node:http';
import { PROTOCOL } from './crypto.js';
import { DEFAULT_MAX_FRAME_BYTES, RelayHub } from './hub.js';
import { acceptUpgrade } from './ws.js';

const HEALTHZ_BODY = JSON.stringify({ ok: true, protocol: PROTOCOL });
const NOT_FOUND_BODY = JSON.stringify({ error: 'not-found' });

export function normalizeBasePath(input) {
  const raw = String(input ?? '').trim();
  if (!raw || raw === '/') return '';
  const stripped = raw.replace(/^\/+|\/+$/g, '');
  return stripped ? `/${stripped}` : '';
}

export function stripBasePath(pathname, basePath) {
  if (!basePath) return pathname;
  if (pathname === basePath) return '/';
  if (pathname.startsWith(`${basePath}/`)) return pathname.slice(basePath.length);
  return null;
}

function parseUrl(req) {
  try {
    return new URL(req.url ?? '/', 'http://localhost');
  } catch {
    return null;
  }
}

export function createRelayServer(options = {}) {
  const host = options.host ?? '0.0.0.0';
  const port = options.port ?? 8787;
  const basePath = normalizeBasePath(options.basePath);
  const maxFrameBytes = options.maxFrameBytes ?? DEFAULT_MAX_FRAME_BYTES;

  const hub = new RelayHub({
    relayToken: options.relayToken,
    heartbeatMs: options.heartbeatMs,
    ticketTtlMs: options.ticketTtlMs,
    handshakeTimeoutMs: options.handshakeTimeoutMs,
    maxStreamsPerHost: options.maxStreamsPerHost,
    maxTotalStreams: options.maxTotalStreams,
    maxFrameBytes,
    maxBackpressureBytes: options.maxBackpressureBytes,
    stunUrls: options.stunUrls,
    turnUrls: options.turnUrls,
    turnSecret: options.turnSecret,
    turnTtlSec: options.turnTtlSec,
    now: options.now,
  });

  const server = http.createServer((req, res) => {
    const url = parseUrl(req);
    const route = url ? stripBasePath(url.pathname, basePath) : null;
    if (route === '/healthz' && (req.method === 'GET' || req.method === 'HEAD')) {
      res.writeHead(200, {
        'content-type': 'application/json; charset=utf-8',
        'cache-control': 'no-store',
        'content-length': Buffer.byteLength(HEALTHZ_BODY),
      });
      res.end(req.method === 'HEAD' ? undefined : HEALTHZ_BODY);
      return;
    }
    res.writeHead(404, {
      'content-type': 'application/json; charset=utf-8',
      'cache-control': 'no-store',
      'content-length': Buffer.byteLength(NOT_FOUND_BODY),
    });
    res.end(req.method === 'HEAD' ? undefined : NOT_FOUND_BODY);
  });

  server.on('upgrade', (req, socket, head) => {
    const url = parseUrl(req);
    const route = url ? stripBasePath(url.pathname, basePath) : null;
    if (route !== '/v1/host' && route !== '/v1/dial' && route !== '/v1/attach') {
      socket.on('error', () => {});
      socket.end('HTTP/1.1 404 Not Found\r\nConnection: close\r\nContent-Length: 0\r\n\r\n');
      return;
    }
    const ws = acceptUpgrade(req, socket, head, { maxPayload: maxFrameBytes });
    if (!ws) return;
    const queryId = url.searchParams.get('id') || undefined;
    if (route === '/v1/host') hub.handleHost(ws, queryId);
    else if (route === '/v1/dial') hub.handleDial(ws, queryId);
    else hub.handleAttach(ws, queryId);
  });

  let closed = false;

  return {
    server,
    hub,
    basePath,
    get address() {
      return server.address();
    },
    start() {
      return new Promise((resolve, reject) => {
        const onError = (err) => reject(err);
        server.once('error', onError);
        server.listen({ host, port }, () => {
          server.off('error', onError);
          const addr = server.address();
          const listenHost = typeof addr === 'object' && addr ? addr.address : host;
          const listenPort = typeof addr === 'object' && addr ? addr.port : port;
          const displayHost = listenHost.includes(':') ? `[${listenHost}]` : listenHost;
          resolve({
            host: listenHost,
            port: listenPort,
            basePath,
            httpUrl: `http://${displayHost}:${listenPort}${basePath}`,
            wsUrl: `ws://${displayHost}:${listenPort}${basePath}`,
          });
        });
      });
    },
    close() {
      if (closed) return Promise.resolve();
      closed = true;
      hub.close();
      return new Promise((resolve) => {
        if (!server.listening) return resolve();
        server.close(() => resolve());
        server.closeAllConnections?.();
      });
    },
  };
}
