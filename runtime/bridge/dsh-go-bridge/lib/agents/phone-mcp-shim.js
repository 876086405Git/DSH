// Stdio MCP shim lent to external agent sessions on Android phone hosts (phone-mcp.js).
// Reads the loopback proxy URL and Bearer token from a 0600 file passed on argv (zero env),
// posts directly over node:http (avoiding undici's 300s headersTimeout on 11-min handoff
// and ignoring HTTP_PROXY / NODE_USE_ENV_PROXY), preserves text/image blocks, and emits
// progress heartbeats.
import { readFileSync } from 'node:fs';
import { request as httpRequest } from 'node:http';
import { createInterface } from 'node:readline';

const { url, token, progressIntervalMs } = JSON.parse(readFileSync(process.argv[2], 'utf8'));
const endpoint = new URL(url);
const PROGRESS_INTERVAL_MS = Number.isInteger(progressIntervalMs) && progressIntervalMs > 0 ? progressIntervalMs : 30_000;
const calls = new Map();

process.stdout.on('error', error => { process.exit(error?.code === 'EPIPE' ? 0 : 1); });
const send = message => process.stdout.write(`${JSON.stringify({ jsonrpc: '2.0', ...message })}\n`);

function postJson(payload, signal) {
  return new Promise((resolve, reject) => {
    if (signal.aborted) {
      reject(signal.reason ?? new Error('aborted'));
      return;
    }
    const body = Buffer.from(JSON.stringify(payload), 'utf8');
    let settled = false;
    const done = (ok, value) => {
      if (settled) return;
      settled = true;
      signal.removeEventListener('abort', onAbort);
      if (ok) resolve(value);
      else reject(value);
    };
    const req = httpRequest({
      protocol: endpoint.protocol,
      hostname: endpoint.hostname,
      port: endpoint.port,
      path: `${endpoint.pathname}${endpoint.search}`,
      method: 'POST',
      agent: false,
      timeout: 0,
      headers: {
        authorization: `Bearer ${token}`,
        'content-type': 'application/json',
        'content-length': body.length,
        connection: 'close',
      },
    }, res => {
      const chunks = [];
      res.on('data', chunk => chunks.push(chunk));
      res.on('end', () => {
        try {
          done(true, JSON.parse(Buffer.concat(chunks).toString('utf8')));
        } catch (error) {
          done(false, error);
        }
      });
      res.on('error', error => done(false, error));
      res.on('close', () => {
        if (!res.complete) done(false, new Error('connection closed before response completed'));
      });
    });
    const onAbort = () => {
      req.destroy();
      done(false, signal.reason ?? new Error('aborted'));
    };
    signal.addEventListener('abort', onAbort, { once: true });
    req.on('error', error => done(false, error));
    // Disable client socket idle timeout so 11-minute handoff waits are never cut off.
    req.setTimeout(0);
    req.end(body);
  });
}

async function forward(id, method, params, progressToken) {
  const abort = new AbortController();
  calls.set(id, abort);
  let progress = 0;
  // Keeps long native waits (e.g. handoff) from looking stalled to MCP clients.
  const timer = progressToken === undefined ? undefined : setInterval(() => {
    send({ method: 'notifications/progress', params: { progressToken, progress: ++progress } });
  }, PROGRESS_INTERVAL_MS);
  try {
    const body = await postJson({ method, params }, abort.signal);
    if (body && typeof body === 'object' && 'error' in body) {
      send({ id, error: body.error });
    } else if (body && typeof body === 'object' && 'result' in body) {
      send({ id, result: body.result });
    } else if (method === 'tools/call') {
      send({ id, result: { content: [{ type: 'text', text: 'Phone bridge returned an invalid response.' }], isError: true } });
    } else {
      send({ id, error: { code: -32603, message: 'Phone bridge returned an invalid response.' } });
    }
  } catch (error) {
    // A cancelled call gets no reply.
    if (!abort.signal.aborted) {
      if (method === 'tools/call') {
        send({ id, result: { content: [{ type: 'text', text: `Phone bridge unavailable: ${error?.message ?? error}` }], isError: true } });
      } else {
        send({ id, error: { code: -32603, message: `Phone bridge unavailable: ${error?.message ?? error}` } });
      }
    }
  } finally {
    clearInterval(timer);
    calls.delete(id);
  }
}

createInterface({ input: process.stdin }).on('line', line => {
  let message;
  try { message = JSON.parse(line); } catch { return; }
  const { id, method, params } = message;
  if (method === 'notifications/cancelled') {
    calls.get(params?.requestId)?.abort();
    return;
  }
  if (id === undefined) return;
  if (method === 'ping') send({ id, result: {} });
  else if (method === 'initialize' || method === 'tools/list') void forward(id, method, params);
  else if (method === 'tools/call') void forward(id, method, params, params?._meta?.progressToken);
  else send({ id, error: { code: -32601, message: `method not found: ${method}` } });
}).on('close', () => {
  for (const abort of calls.values()) abort.abort();
});
