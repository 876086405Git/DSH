// The stdio MCP server an agent session gets for talking to the other agents on this
// host (peer-server.js). Newline-delimited JSON-RPC, no dependencies.
import { readFileSync } from 'node:fs';
import { createInterface } from 'node:readline';
import { PEER_ABOUT, PEER_TOOLS } from './peer-tools.js';

const { url, token } = JSON.parse(readFileSync(process.argv[2], 'utf8'));
const PROGRESS_INTERVAL_MS = 30_000;
const calls = new Map();
const send = message => process.stdout.write(`${JSON.stringify({ jsonrpc: '2.0', ...message })}\n`);

async function call(id, { name, arguments: args, _meta }) {
  const abort = new AbortController();
  calls.set(id, abort);
  // Keeps a long wait from looking stalled; counts updates, not work done.
  let progress = 0;
  const timer = _meta?.progressToken === undefined ? undefined : setInterval(() => {
    send({ method: 'notifications/progress', params: { progressToken: _meta.progressToken, progress: ++progress } });
  }, PROGRESS_INTERVAL_MS);
  try {
    const response = await fetch(url, {
      method: 'POST', headers: { authorization: `Bearer ${token}`, 'content-type': 'application/json' },
      body: JSON.stringify({ tool: name, args }), signal: abort.signal,
    });
    const { text, error } = await response.json();
    send({ id, result: { content: [{ type: 'text', text: text ?? error }], ...(response.ok ? {} : { isError: true }) } });
  } catch (error) {
    // A cancelled call gets no reply.
    if (!abort.signal.aborted) send({ id, result: { content: [{ type: 'text', text: `The host does not answer: ${error.message}` }], isError: true } });
  } finally {
    clearInterval(timer);
    calls.delete(id);
  }
}

createInterface({ input: process.stdin }).on('line', line => {
  let message;
  try { message = JSON.parse(line); } catch { return; }
  const { id, method, params } = message;
  if (method === 'initialize') {
    send({ id, result: { protocolVersion: params.protocolVersion, capabilities: { tools: {} }, instructions: PEER_ABOUT,
      serverInfo: { name: 'peers', title: 'Other agents', version: '1.0.0', description: PEER_ABOUT } } });
  } else if (method === 'tools/list') send({ id, result: { tools: PEER_TOOLS } });
  else if (method === 'tools/call') {
    if (PEER_TOOLS.some(tool => tool.name === params.name)) void call(id, params);
    else send({ id, error: { code: -32602, message: `unknown tool ${params.name}` } });
  } else if (method === 'notifications/cancelled') calls.get(params.requestId)?.abort();
  else if (method === 'ping') send({ id, result: {} });
  else if (id !== undefined) send({ id, error: { code: -32601, message: `method not found: ${method}` } });
}).on('close', () => { for (const abort of calls.values()) abort.abort(); });
