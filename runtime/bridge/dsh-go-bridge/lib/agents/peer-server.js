// Lends every session a small stdio MCP server (peers-mcp.js) with the tools for
// talking to the other agents. The server forwards each call to a loopback endpoint
// here; its token says which session is calling, so no agent can speak for another. The
// token goes by a private file: older Claude Code takes servers on its command line,
// which everybody on the machine can read.
import { randomBytes } from 'node:crypto';
import { mkdir, rm, writeFile } from 'node:fs/promises';
import { createServer } from 'node:http';
import { join } from 'node:path';
import { fileURLToPath } from 'node:url';
import { PeerError } from './peers.js';

const MCP_SCRIPT = fileURLToPath(new URL('./peers-mcp.js', import.meta.url));
const MAX_BODY = 512 * 1024;

export class PeerServer {
  #peers;
  #server = createServer((req, res) => void this.#handle(req, res));
  #callers = new Map(); // token -> { key, lifetime }, the key once its session is open
  #listening;
  #dir;

  constructor(peers, dataRoot) {
    this.#peers = peers;
    this.#dir = join(dataRoot, 'peers');
  }

  /** The server for a session about to open; `bind` names the session, `end` takes it back. */
  async lend() {
    this.#listening ??= (async () => {
      // What an earlier run left behind opens nothing any more.
      await rm(this.#dir, { recursive: true, force: true });
      await mkdir(this.#dir, { recursive: true, mode: 0o700 });
      return new Promise((resolve, reject) => {
        this.#server.once('error', reject).listen(0, '127.0.0.1', () => resolve(`http://127.0.0.1:${this.#server.address().port}/`));
      });
    })();
    const url = await this.#listening, token = randomBytes(24).toString('base64url'), caller = { lifetime: new AbortController() };
    const file = join(this.#dir, `${randomBytes(8).toString('hex')}.json`);
    await writeFile(file, JSON.stringify({ url, token }), { mode: 0o600, flag: 'wx' });
    this.#callers.set(token, caller);
    return {
      server: { name: 'peers', command: process.execPath, args: [MCP_SCRIPT, file], trusted: true },
      bind: key => { caller.key = key; },
      end: () => {
        this.#callers.delete(token);
        caller.lifetime.abort(new PeerError('the session ended'));
        void rm(file, { force: true }).catch(() => {});
      },
    };
  }

  async #handle(req, res) {
    const reply = (status, body) => res.writeHead(status, { 'content-type': 'application/json' }).end(JSON.stringify(body));
    const caller = this.#callers.get(req.headers.authorization?.slice('Bearer '.length));
    if (req.method !== 'POST' || !caller?.key) return reply(404, { error: 'not found' });
    const abort = new AbortController();
    res.on('close', () => { if (!res.writableEnded) abort.abort(new PeerError('the call was given up')); });
    try {
      const chunks = [];
      let bytes = 0;
      for await (const chunk of req) {
        bytes += chunk.length;
        if (bytes > MAX_BODY) return reply(413, { error: 'the message is too long' });
        chunks.push(chunk);
      }
      const { tool, args } = JSON.parse(Buffer.concat(chunks, bytes).toString('utf8'));
      const signal = AbortSignal.any([abort.signal, caller.lifetime.signal]);
      reply(200, { text: await this.#peers.call(caller.key, tool, args, signal) });
    } catch (error) {
      if (!abort.signal.aborted) reply(400, { error: String(error?.message ?? error) });
    }
  }

  async close() {
    if (!this.#listening) return;
    await this.#listening.catch(() => {});
    await new Promise(resolve => { this.#server.close(resolve); this.#server.closeAllConnections(); });
  }
}
