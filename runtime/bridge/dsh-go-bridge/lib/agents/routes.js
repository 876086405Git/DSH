// /dsh-go/v1/agent-backends: external agent backends on this host (docs/architecture.md,
// docs/design/bridge-contract.md).
//
//   GET  /dsh-go/v1/agent-backends        backends with detection (?lang=en|zh, ?refresh=1, ?only=[...], ?mode=fast, ?wsl=0|1)
//   GET  /dsh-go/v1/agent-backends/sessions  a backend's saved sessions (?backend=, ?cwd=)
//   GET  /dsh-go/v1/agent-backends/image     the bytes of an image an event described (?key=, ?id=)
//   WS   /dsh-go/v1/agent-backends/channel   open/attach sessions, their events, input and decisions
//
// Channel frames are JSON. Client requests carry an `id` and get one reply
// `{id, ok, result | error}`; the host pushes `{op: 'events' | 'closed', key, ...}`,
// and `{op: 'install-progress', requestId, stage, ...}` while an install it asked for runs.
// After `link` the same socket also carries frames between the two nodes (hive/node.js):
// they are arrays, so the two never mix.
//
// The hub belongs to the plugin (remote.js), which also serves it over Remote;
// these routes borrow it, and closing them only closes their sockets.
import { acceptUpgrade } from '../native/ws.js';
import { AgentError } from './hub.js';
import { agentString as str, createAgentCommands } from './commands.js';
import { readAgentImage } from './image-bytes.js';

export const AGENTS_ROOT = '/dsh-go/v1/agent-backends';
export const AGENTS_CHANNEL_PATH = `${AGENTS_ROOT}/channel`;
const SESSIONS_PATH = `${AGENTS_ROOT}/sessions`;
const IMAGE_PATH = `${AGENTS_ROOT}/image`;
const MAX_MESSAGE = 4 * 1024 * 1024;
const STATUS = new Map([['bad-request', 400], ['unknown-backend', 404], ['not-live', 404], ['not-found', 404], ['too-large', 413]]);

const SNAPSHOT = Symbol('snapshot');

export function createAgentRoutes({ send, getHub }) {
  const connections = new Set();
  let disposed = false;

  async function handle(req, res, path, url) {
    if (path !== AGENTS_ROOT && path !== SESSIONS_PATH && path !== IMAGE_PATH) return false;
    if (req.method !== 'GET' && req.method !== 'HEAD') {
      send(res, 405, { error: { code: 'method-not-allowed', message: 'method not allowed' } });
      return true;
    }
    const locale = url.searchParams.get('lang') === 'en' ? 'en' : 'zh';
    try {
      if (path === AGENTS_ROOT) {
        let only;
        if (url.searchParams.has('only')) {
          try { only = JSON.parse(url.searchParams.get('only')); }
          catch { throw new AgentError('bad-request', 'only must be a JSON array of backend ids'); }
        }
        const mode = url.searchParams.get('mode') ?? undefined;
        let wsl;
        if (url.searchParams.has('wsl')) {
          const raw = url.searchParams.get('wsl');
          if (raw === '1' || raw === 'true') wsl = true;
          else if (raw === '0' || raw === 'false') wsl = false;
          else throw new AgentError('bad-request', 'wsl must be 0 or 1');
        }
        const hub = getHub();
        const listOpts = {
          locale,
          refresh: url.searchParams.get('refresh') === '1',
          only,
          mode,
          wsl,
        };
        const snapshot = typeof hub.listSnapshot === 'function'
          ? await hub.listSnapshot(listOpts)
          : { backends: await hub.list(listOpts) };
        send(res, 200, {
          v: 1,
          backends: snapshot.backends,
          live: hub.liveSessions(),
          ...(snapshot.wsl ? { wsl: snapshot.wsl } : {}),
        });
      } else if (path === SESSIONS_PATH) {
        const backend = url.searchParams.get('backend') ?? '';
        const sessions = await getHub().sessions(backend, { cwd: url.searchParams.get('cwd') || undefined, locale });
        send(res, 200, { v: 1, sessions });
      } else {
        const { ref, bytes } = await readAgentImage(getHub(), url.searchParams.get('key') ?? '', url.searchParams.get('id') ?? '');
        res.writeHead(200, {
          'content-type': ref.mediaType ?? 'application/octet-stream',
          'content-length': bytes.byteLength,
          'cache-control': 'private, max-age=3600',
          'x-content-type-options': 'nosniff',
        });
        res.end(req.method === 'HEAD' ? undefined : bytes);
      }
    } catch (error) {
      send(res, (error instanceof AgentError && STATUS.get(error.code)) || 500, {
        error: { code: error instanceof AgentError ? error.code : 'agents-unavailable', message: String(error?.message ?? error) },
      });
    }
    return true;
  }

  function upgrade(req, socket, head, peer) {
    if (disposed || peer?.signal?.aborted) {
      socket.end('HTTP/1.1 503 Service Unavailable\r\nConnection: close\r\nContent-Length: 0\r\n\r\n');
      return;
    }
    const connection = acceptUpgrade(req, socket, head, { maxMessage: MAX_MESSAGE });
    if (!connection) return;
    connections.add(connection);
    connection.once('close', () => connections.delete(connection));
    const revoked = () => connection.close(1008, 'owner connection closed');
    peer?.signal?.addEventListener('abort', revoked, { once: true });
    serve(connection, getHub());
    connection.once('close', () => peer?.signal?.removeEventListener('abort', revoked));
  }

  return {
    handle,
    upgrade,
    dispose() {
      disposed = true;
      for (const connection of connections) connection.close(1001, 'agent routes closed');
    },
  };
}

/** One client's channel: its attachments end with the socket, the sessions do not. */
export function serve(connection, hub) {
  const attached = new Map();
  const catalogStop = new AbortController();
  // Per key, the newest attach still waiting for capabilities: a later
  // attach, detach or close supersedes it.
  const attaching = new Map();
  let closed = false;
  let link;
  const push = message => { if (!closed) connection.send(JSON.stringify(message)); };
  const cancelled = () => new AgentError('attachment-cancelled', 'the attachment was cancelled or replaced');
  const attach = async key => {
    const pending = {};
    attaching.set(key, pending);
    try {
      const prepared = await hub.prepareAttachment(key);
      if (closed || attaching.get(key) !== pending) throw cancelled();
      // This attachment's own listener holds events until the reply carrying
      // the log so far has gone out (see the message handler).
      let held = [];
      let attachment;
      const current = () => !closed && attached.get(key) === attachment;
      const deliver = message => {
        push(message);
        // A held terminal must follow its snapshot before releasing this attachment.
        if (message.op === 'closed') {
          attached.delete(key);
          attachment.detach();
        }
      };
      attached.get(key)?.detach();
      attachment = prepared(message => {
        if (!current()) return;
        if (held === null) deliver(message);
        else held.push(message);
      });
      attached.set(key, attachment);
      const { detach, ...view } = attachment;
      // Iterating the array itself: an event held during the flush is flushed too.
      const release = () => { for (const message of held) deliver(message); held = null; };
      return { ...view, [SNAPSHOT]: { current, release } };
    } finally {
      if (attaching.get(key) === pending) attaching.delete(key);
    }
  };

  const catalog = async (backend, { cwd, locale, cached }) => {
    if (!cached) return { sessions: await hub.sessions(backend, { cwd, locale }) };
    let held = [];
    const sessions = await hub.sessions(backend, { cwd, locale, cached: true, signal: catalogStop.signal,
      onRefresh: sessions => {
        const frame = { op: 'sessions', backend, cwd: cwd || null, sessions };
        if (held === null) push(frame); else held.push(frame);
      },
    });
    return { sessions, [SNAPSHOT]: {
      current: () => !closed,
      release() { for (const frame of held) push(frame); held = null; },
    } };
  };

  const ops = {
    ...createAgentCommands(hub, { attach, push, catalog }),
    link(message) {
      const peer = str(message.node, 64);
      if (!peer) throw new AgentError('bad-request', 'node is required');
      // The reply names this node before its first frame goes out.
      return { v: 1, node: hub.node.id, [SNAPSHOT]: { current: () => !closed, release() { link?.down(); link = hub.node.link(peer, push); } } };
    },
    detach(message) {
      const key = str(message.key, 1024) ?? '';
      attaching.delete(key);
      attached.get(key)?.detach();
      attached.delete(key);
      return {};
    },
    async close(message) {
      const key = str(message.key, 1024) ?? '';
      attaching.delete(key);
      attached.delete(key);
      await hub.close(key);
      return {};
    },
  };

  connection.on('message', async text => {
    let message;
    try {
      message = JSON.parse(text);
    } catch {
      connection.close(1002, 'invalid agents channel message');
      return;
    }
    if (Array.isArray(message)) return void link?.receive(message);
    const id = message?.id;
    const op = Object.hasOwn(ops, message?.op) ? ops[message.op] : undefined;
    if (op === undefined) {
      push({ id, ok: false, error: { code: 'unknown-op', message: `unknown op ${String(message?.op)}` } });
      return;
    }
    try {
      const result = await op(message);
      const snapshot = result?.[SNAPSHOT];
      if (snapshot && !snapshot.current()) throw cancelled();
      push({ id, ok: true, result });
      snapshot?.release();
    } catch (error) {
      push({ id, ok: false, error: { code: error instanceof AgentError ? error.code : 'failed', message: String(error?.message ?? error) } });
    }
  });
  connection.once('close', () => {
    closed = true;
    link?.down();
    catalogStop.abort();
    for (const attachment of attached.values()) attachment.detach();
    attached.clear();
  });
  push({ op: 'ready', v: 1 });
}
