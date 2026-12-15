// Lets an external agent ask DSH on this host. Its stdio MCP server
// (dsh-ask-mcp.js, one tool: ask_dsh) forwards each call to a loopback endpoint
// here, which runs one turn of an ordinary DSH session and answers with DSH's
// reply; anything it needs approved is approved in DSH Go, under the host's
// default preset and policy. It finds the
// endpoint through ask.json, for the bridge's own hub and for an agent host elsewhere. Calls with
// the same key keep talking to the same DSH session unless they name one.
import { randomBytes, randomUUID, timingSafeEqual } from 'node:crypto';
import { mkdir, readFile, rename, unlink, writeFile } from 'node:fs/promises';
import { createServer } from 'node:http';
import { homedir } from 'node:os';
import { dirname, join } from 'node:path';
import { setTimeout as delay } from 'node:timers/promises';
import { fileURLToPath } from 'node:url';

const MCP_SCRIPT = fileURLToPath(new URL('./dsh-ask-mcp.js', import.meta.url));
const WAIT_SLICE_MS = 30_000;
const ASK_TIMEOUT_MS = 150_000;
const MAX_BODY = 256 * 1024;

const failure = (code, message) => Object.assign(new Error(message), { code });

/**
 * Runs one DSH turn and returns its final reply; with no prompt it only waits on `sessionId`.
 * `reason` is the wait's (`idle`, `input-required`), `failed` when the turn ended in an error, or
 * `still-running` when `maxWaitMs` ran out first: DSH keeps going, and a call with `pending` (the
 * unfinished question `onPending` reported) picks up where this one left off.
 */
export async function askDsh(controller, { prompt, sessionId, cwd }, signal, { maxWaitMs = ASK_TIMEOUT_MS, pending, onPending } = {}) {
  const deadline = performance.now() + maxWaitMs;
  const id = sessionId ?? (await controller.create({ cwd })).sessionId;
  let requestId = prompt ? undefined : pending?.requestId;
  try {
    const state = await controller.state({ sessionId: id }, signal);
    // A reply is only ours if nothing else is running or waiting in the session.
    if (prompt && (state.running || state.queue?.length || state.pendingInput?.length)) {
      throw failure('dsh-session-busy', 'DSH is still busy in this session; call again with an empty prompt to wait for it.');
    }
    const cursor = pending?.cursor ?? state.cursor;
    if (prompt) requestId = randomUUID();
    onPending?.({ sessionId: id, cursor, requestId });
    if (prompt) await controller.prompt({ requestId, sessionId: id, mode: 'queue', content: [{ type: 'text', text: prompt }] }, signal);
    for (;;) {
      const remaining = deadline - performance.now();
      if (remaining <= 0) return { sessionId: id, reason: 'still-running', text: '' };
      const { reason, state: cut, output } = await controller.wait({ sessionId: id, afterSeq: cursor, timeoutMs: Math.min(WAIT_SLICE_MS, Math.ceil(remaining)) }, signal);
      if (reason === 'timeout') continue;
      const message = output.records[0]?.event.data.message;
      const text = (message?.content ?? []).filter(part => part.type === 'text').map(part => part.text).join('');
      if (reason === 'idle' && requestId) {
        const ended = await turnEnd(controller, id, cursor, cut.cursor, signal);
        // The queued prompt has not started a turn yet.
        if (ended === undefined) {
          await delay(Math.min(250, Math.max(0, deadline - performance.now())), undefined, { signal });
          continue;
        }
        if (ended.kind !== 'completed') return { sessionId: id, reason: 'failed', text: ended.error?.message ?? ended.kind };
      }
      return { sessionId: id, reason, text };
    }
  } catch (error) {
    // The asking agent gave up: withdraw its prompt while still queued, else stop its turn.
    if (signal.aborted && requestId) await withdraw(controller, id, requestId).catch(() => {});
    throw error;
  }
}

async function withdraw(controller, sessionId, requestId) {
  const { queue } = await controller.state({ sessionId }, AbortSignal.timeout(5000));
  const item = queue?.find(row => row.rpcId === requestId);
  if (item) await controller.updateQueue({ sessionId, itemId: item.id, action: { kind: 'remove' } });
  else await controller.cancel({ sessionId });
}

/** The reason of the last turn that ended after `cursor`, up to the wait's cut. */
async function turnEnd(controller, sessionId, cursor, throughSeq, signal) {
  const page = await controller.events({ address: { kind: 'session', sessionId }, throughSeq }, signal);
  return page.records.map(record => record.event).findLast(event => event.type === 'turn/end' && event.seq > cursor)?.data.reason;
}

/** The loopback endpoint: lent to this bridge's hub, and published for agent hosts elsewhere. */
export function createDshAsk(getController, { maxWaitMs = ASK_TIMEOUT_MS } = {}) {
  const token = randomBytes(24).toString('hex');
  const server = createServer((req, res) => void handle(req, res));
  const sessions = new Map(); // MCP key -> the DSH session it talks to
  const pending = new Map(); // MCP key -> unfinished { sessionId, cursor, requestId }
  const queues = new Map(); // MCP key -> its calls, one after another
  let listening, published, closing;

  const listen = () => {
    if (closing) throw failure('disposed', 'ask_dsh is closed');
    return listening ??= new Promise((resolve, reject) => {
      server.once('error', reject).listen(0, '127.0.0.1', () => resolve(`http://127.0.0.1:${server.address().port}/ask`));
    });
  };

  function serial(key, run) {
    const pending = (queues.get(key) ?? Promise.resolve()).then(run, run);
    const settled = pending.catch(() => {});
    queues.set(key, settled);
    void settled.then(() => { if (queues.get(key) === settled) queues.delete(key); });
    return pending;
  }

  async function handle(req, res) {
    const reply = (status, body) => res.writeHead(status, { 'content-type': 'application/json' }).end(JSON.stringify(body));
    const offered = Buffer.from(req.headers.authorization ?? '');
    const expected = Buffer.from(`Bearer ${token}`);
    if (req.method !== 'POST' || req.url !== '/ask' || offered.length !== expected.length || !timingSafeEqual(offered, expected)) {
      return reply(404, { error: { code: 'not-found' } });
    }
    const abort = new AbortController();
    res.on('close', () => { if (!res.writableEnded) abort.abort(); });
    try {
      let body = '';
      for await (const chunk of req) {
        body += chunk;
        if (body.length > MAX_BODY) return reply(413, { error: { code: 'too-large' } });
      }
      const { prompt, sessionId, key, cwd } = JSON.parse(body);
      if (typeof prompt !== 'string' || typeof key !== 'string' || !key || typeof cwd !== 'string'
        || (sessionId !== undefined && typeof sessionId !== 'string')) {
        return reply(400, { error: { code: 'bad-request', message: 'prompt, key, cwd and session_id must be strings' } });
      }
      const controller = getController();
      if (controller === undefined) return reply(503, { error: { code: 'unavailable', message: 'DSH sessions are not available' } });
      reply(200, await serial(key, async () => {
        const target = sessionId || sessions.get(key);
        const text = prompt.trim(), previous = pending.get(key);
        if (!target && !text) throw failure('bad-request', 'prompt is required');
        const result = await askDsh(controller, { prompt: text, sessionId: target, cwd }, abort.signal, {
          maxWaitMs,
          pending: !text && previous?.sessionId === target ? previous : undefined,
          onPending: question => pending.set(key, question),
        });
        sessions.set(key, result.sessionId);
        if (result.reason === 'idle' || result.reason === 'failed') pending.delete(key);
        return result;
      }));
    } catch (error) {
      if (!abort.signal.aborted) {
        const status = { 'bad-request': 400, 'dsh-session-busy': 409 }[error?.code] ?? 500;
        reply(status, { error: { code: error?.code ?? 'failed', message: String(error?.message ?? error) } });
      }
    }
  }

  return {
    /** The stdio MCP server for a session the bridge's hub opens in `cwd`; `key` is its MCP key. */
    async server(cwd, key) {
      return { name: 'dsh', command: process.execPath, args: [MCP_SCRIPT, (await this.publish()).file, key, cwd] };
    },
    /** Writes `{url,token}` to `$DSH_HOME/dsh-go/ask.json` (0600) for agent hosts in other processes. */
    publish() {
      return published ??= (async () => {
        const file = join(process.env.DSH_HOME?.trim() || join(homedir(), '.dsh'), 'dsh-go', 'ask.json');
        const temporary = `${file}.${randomUUID()}.tmp`, body = `${JSON.stringify({ url: await listen(), token })}\n`;
        await mkdir(dirname(file), { recursive: true });
        try {
          await writeFile(temporary, body, { flag: 'wx', mode: 0o600 });
          await rename(temporary, file);
        } catch (error) {
          await unlink(temporary).catch(() => {});
          throw error;
        }
        return { file, body };
      })();
    },
    close() {
      return closing ??= (async () => {
        await listening?.catch(() => {});
        await new Promise(resolve => { server.close(resolve); server.closeAllConnections(); });
        const own = await published?.catch(() => {});
        // Another DSH process may have published its own endpoint since.
        if (own && await readFile(own.file, 'utf8').catch(() => '') === own.body) await unlink(own.file).catch(() => {});
      })();
    },
  };
}
