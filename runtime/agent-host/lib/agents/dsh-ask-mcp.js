// The stdio MCP server the agent hub lends its sessions (dsh-ask.js): one
// tool, ask_dsh, forwarded to DSH's loopback endpoint. Newline-delimited
// JSON-RPC, no dependencies.
import { readFileSync } from 'node:fs';
import { createInterface } from 'node:readline';

// The endpoint and its token stay in ask.json: command lines can be read by others.
const [, , file, key, cwd] = process.argv;
const { url, token } = JSON.parse(readFileSync(file, 'utf8'));
const PROGRESS_INTERVAL_MS = 30_000;
const calls = new Map();

const TOOL = {
  name: 'ask_dsh',
  title: 'Ask DSH',
  description: 'Ask DSH, the DeepSeek coding agent on this device, to answer a question or carry out a task in this '
    + 'project, and get its final reply. Later calls from this agent continue the same DSH conversation by default. '
    + 'Pass session_id to choose a conversation explicitly; with an empty prompt, waits for its current work. '
    + 'Each call waits up to 150 seconds. If DSH is still working, call again with that session_id and an empty prompt; do not resubmit the task.',
  inputSchema: {
    type: 'object',
    properties: {
      prompt: { type: 'string', description: 'What to ask DSH.' },
      session_id: { type: 'string', description: 'A DSH session to continue, from an earlier reply.' },
    },
    required: ['prompt'],
  },
};

const send = message => process.stdout.write(`${JSON.stringify({ jsonrpc: '2.0', ...message })}\n`);

async function ask(id, { prompt = '', session_id: sessionId } = {}, progressToken) {
  const abort = new AbortController();
  calls.set(id, abort);
  // Keeps a long DSH turn from looking stalled; counts updates, not work done.
  let progress = 0;
  const timer = progressToken === undefined ? undefined : setInterval(() => {
    send({ method: 'notifications/progress', params: { progressToken, progress: ++progress, message: 'Waiting for DSH' } });
  }, PROGRESS_INTERVAL_MS);
  try {
    const response = await fetch(url, {
      method: 'POST',
      headers: { authorization: `Bearer ${token}`, 'content-type': 'application/json' },
      body: JSON.stringify({ prompt, sessionId, key, cwd }),
      signal: abort.signal,
    });
    const body = await response.json();
    if (!response.ok) return { content: [{ type: 'text', text: `DSH failed: ${body.error?.message ?? body.error?.code}` }], isError: true };
    if (body.reason === 'failed') return { content: [{ type: 'text', text: `DSH could not finish (session_id ${body.sessionId}): ${body.text}` }], isError: true };
    const again = `Call ask_dsh again with session_id ${body.sessionId} and an empty prompt to wait for it to finish.`;
    const note = body.reason === 'still-running' ? `DSH is still working. ${again}`
      : body.reason === 'input-required' ? `DSH is waiting for the user to approve or answer something in DSH Go. ${again}`
        : `(DSH session_id: ${body.sessionId})`;
    return { content: [{ type: 'text', text: body.text ? `${body.text}\n\n${note}` : note }] };
  } catch (error) {
    // A cancelled call gets no reply.
    return abort.signal.aborted ? undefined : { content: [{ type: 'text', text: `DSH failed: ${error.message}` }], isError: true };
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
    send({ id, result: { protocolVersion: params.protocolVersion, capabilities: { tools: {} }, serverInfo: { name: 'dsh', version: '1.0.0' } } });
  } else if (method === 'tools/list') {
    send({ id, result: { tools: [TOOL] } });
  } else if (method === 'tools/call') {
    if (params.name !== TOOL.name) return send({ id, error: { code: -32602, message: `unknown tool ${params.name}` } });
    void ask(id, params.arguments, params._meta?.progressToken).then(result => result && send({ id, result }));
  } else if (method === 'notifications/cancelled') {
    calls.get(params.requestId)?.abort();
  } else if (method === 'ping') {
    send({ id, result: {} });
  } else if (id !== undefined) {
    send({ id, error: { code: -32601, message: `method not found: ${method}` } });
  }
}).on('close', () => {
  // The agent went away: drop its calls, which withdraws their DSH work.
  for (const abort of calls.values()) abort.abort();
});
