// Cloudflare Worker entry for dsh-go-relay/1.
// Routes `/healthz` at the edge and forwards `/v1/{host,dial,attach}?id=<keyHash>` to the per-host RelayRoom DO.
import { PROTOCOL, isKeyHash } from './crypto.js';
import { RelayRoom, normalizeBasePath, stripBasePath } from './relay-do.js';

export { RelayRoom };

const JSON_HEADERS = {
  'content-type': 'application/json; charset=utf-8',
  'cache-control': 'no-store',
};

const HEALTHZ_BODY = JSON.stringify({ ok: true, protocol: PROTOCOL });
const NOT_FOUND_BODY = JSON.stringify({ error: 'not-found' });
const INVALID_ID_BODY = JSON.stringify({ error: 'invalid-id' });

export default {
  async fetch(request, env) {
    const url = new URL(request.url);
    const route = stripBasePath(url.pathname, normalizeBasePath(env?.BASE_PATH));

    if (route === '/healthz' && (request.method === 'GET' || request.method === 'HEAD')) {
      return new Response(request.method === 'HEAD' ? null : HEALTHZ_BODY, {
        status: 200,
        headers: JSON_HEADERS,
      });
    }

    if (route === '/v1/host' || route === '/v1/dial' || route === '/v1/attach') {
      if (request.method !== 'GET' || request.headers.get('upgrade')?.toLowerCase() !== 'websocket') {
        return new Response('Expected WebSocket upgrade', {
          status: 426,
          headers: { 'cache-control': 'no-store' },
        });
      }
      const id = url.searchParams.get('id');
      if (!isKeyHash(id)) {
        return new Response(INVALID_ID_BODY, {
          status: 400,
          headers: JSON_HEADERS,
        });
      }
      const stub = env.RELAY_ROOM.get(env.RELAY_ROOM.idFromName(id));
      return stub.fetch(request);
    }

    return new Response(request.method === 'HEAD' ? null : NOT_FOUND_BODY, {
      status: 404,
      headers: JSON_HEADERS,
    });
  },
};
