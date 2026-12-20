import { randomBytes, timingSafeEqual } from 'node:crypto';
import { once } from 'node:events';
import { readFileSync } from 'node:fs';
import { mkdir } from 'node:fs/promises';
import { createServer } from 'node:http';
import { createDiagnosticLog } from './diagnostic-log.js';
import { createDsh } from './dsh.js';
import { Gateway } from './gateway/gateway.js';
import { RemoteManager } from './remote/manager.js';
import { claimHost, DEFAULT_DATA_ROOT, lastHost } from './instance.js';
import { readAutostart, setAutostart } from './service/autostart.js';
import { readInstalled, RUNNER } from './service/install.js';
import { AgentHub } from './agents/hub.js';
import { CliEnvironmentManager } from './agents/cli-env.js';
import { dshMcpServers } from './agents/dsh-ask.js';
import { AGENTS_CHANNEL_PATH, createAgentRoutes } from './agents/routes.js';

export const VERSION = JSON.parse(readFileSync(new URL('../package.json', import.meta.url), 'utf8')).version;
const SERVICE_PATH = '/dsh-go/v1/agent-host';
const GATEWAY_PATH = '/dsh-go/v1/gateway';
const REMOTE_ACCOUNT_PATH = '/dsh-go/v1/remote-account';
const DSH_PATH = '/dsh-go/v1/dsh';
const COOKIE = 'dsh-go-agents-auth';

function send(res, status, body) {
  const bytes = Buffer.from(JSON.stringify(body));
  res.writeHead(status, {
    'content-type': 'application/json; charset=utf-8',
    'content-length': bytes.length,
    'cache-control': 'no-store',
  });
  res.end(bytes);
}

async function readJson(req, maxBytes = 4096) {
  const chunks = [];
  let bytes = 0;
  for await (const chunk of req) {
    const buffer = Buffer.isBuffer(chunk) ? chunk : Buffer.from(chunk);
    if ((bytes += buffer.length) > maxBytes) return {};
    chunks.push(buffer);
  }
  try { return Object(JSON.parse(Buffer.concat(chunks).toString('utf8'))); } catch { return {}; }
}

function error(res, status, code, message) { send(res, status, { error: { code, message } }); }

/**
 * [build]: the installed version this is, when the runner (service/run.mjs) started it; [onRestart]
 * is then called once it has closed to let the installed version take over. [gateway] and [dsh] are for tests:
 * options of the Gateway (gateway/gateway.js) and of createDsh (dsh.js).
 */
export async function startAgentHost({ host = '127.0.0.1', port = 0, dataRoot = DEFAULT_DATA_ROOT, logger, build, onRestart, gateway: gatewayOptions, dsh: dshOptions, remote: remoteOptions, hub: hubOptions } = {}) {
  await mkdir(dataRoot, { recursive: true });
  const last = await lastHost(dataRoot), lastPort = Number(last?.url?.split(':').at(-1));
  const token = last?.token ?? randomBytes(32).toString('base64url');
  const expected = Buffer.from(token);
  const matches = value => {
    const actual = Buffer.from(value ?? '');
    return actual.length === expected.length && timingSafeEqual(actual, expected);
  };
  const authenticated = req => matches(req.headers.authorization?.match(/^Bearer (.+)$/i)?.[1])
    || (req.headers.cookie ?? '').split(';').some(part => {
      const cookie = part.trim();
      return cookie.startsWith(`${COOKIE}=`) && matches(cookie.slice(COOKIE.length + 1));
    });
  const diagnosticLog = createDiagnosticLog(dataRoot, logger);
  const cliEnv = new CliEnvironmentManager();
  const hub = new AgentHub({ dataRoot, logger: diagnosticLog, appVersion: VERSION, mcpServers: dshMcpServers, peers: [], cliEnv, ...hubOptions });
  const routes = createAgentRoutes({ send, getHub: () => hub });
  const startedAt = Date.now();
  let closing, release, restarting, gateway, remote, autostartReading;
  const dsh = createDsh({ dataRoot, cliEnv, ...dshOptions });

  const server = createServer((req, res) => {
    void handle(req, res).catch(() => {
      if (!res.headersSent) error(res, 500, 'failed', 'agent host request failed');
      else res.destroy();
    });
  });

  async function handle(req, res) {
    let url;
    try { url = new URL(req.url, 'http://localhost'); }
    catch { return error(res, 400, 'bad-request', 'invalid request URL'); }
    if (req.method === 'GET' && url.pathname === '/' && url.searchParams.has('token')) {
      if (!matches(url.searchParams.get('token'))) return error(res, 401, 'unauthorized', 'authentication required');
      res.writeHead(303, {
        location: '/',
        'set-cookie': `${COOKIE}=${token}; Path=/; HttpOnly; SameSite=Strict`,
        'cache-control': 'no-store',
        'referrer-policy': 'no-referrer',
      });
      res.end();
      return;
    }
    if (!authenticated(req)) return error(res, 401, 'unauthorized', 'authentication required');
    if (closing) return error(res, 503, 'disposed', 'agent host is closing');
    if (url.pathname === '/' && (req.method === 'GET' || req.method === 'HEAD')) {
      send(res, 200, { name: 'dsh-go-agent-host', version: VERSION });
      return;
    }
    if (url.pathname === SERVICE_PATH) return service(req, res, url);
    if (url.pathname === GATEWAY_PATH) return gateway.handle(req, res, url, { send, readJson, error });
    if (url.pathname === REMOTE_ACCOUNT_PATH) return remote.handle(req, res, url, { send, readJson: r => readJson(r, 16384), error });
    if (url.pathname === DSH_PATH) return dshRoute(req, res);
    if (!await routes.handle(req, res, url.pathname, url)) error(res, 404, 'not-found', 'no such route');
  }

  /** The host itself rather than its agents: what it is, whether it starts with the computer, ending and restarting it. */
  async function service(req, res, url) {
    let autostartChanged = false;
    if (req.method === 'POST') {
      const { action, autostart } = await readJson(req);
      // Asked for here: a signal would end the process on Windows before it could tidy up.
      if (action === 'stop') res.once('close', () => { void close().catch(() => {}); });
      else if (action === 'restart' && onRestart) res.once('close', restart);
      else if (action === 'restart-idle' && onRestart) restarting ??= setInterval(restartIfIdle, 2000);
      else if (typeof autostart === 'boolean' && build) {
        try {
          await setAutostart(autostart, RUNNER);
          autostartChanged = true;
          autostartReading = undefined;
        }
        catch (failure) { return error(res, 500, failure.code === 'unsupported' ? 'unsupported' : 'failed', failure.message); }
      } else return error(res, 400, 'bad-request', 'action must be stop, restart or restart-idle, or autostart a boolean; only an installed host restarts or starts by itself');
    } else if (req.method !== 'GET') return error(res, 405, 'method-not-allowed', 'method not allowed');
    else if (url.searchParams.get('ping') === '1') {
      // Liveness probes only check reachability: avoid spawning OS login-item tools (reg.exe on Windows).
      return send(res, 200, { v: 1, version: VERSION, build, program: process.execPath, startedAt, restarting: restarting !== undefined });
    }
    const readCurrentAutostart = () => {
      if (!build) return Promise.resolve({ supported: false, on: false });
      if (autostartChanged) return readAutostart();
      const pending = autostartReading ??= readAutostart().finally(() => {
        if (autostartReading === pending) autostartReading = undefined;
      });
      return pending;
    };
    const [installed, autostart] = await Promise.all([readInstalled(), readCurrentAutostart()]);
    send(res, 200, {
      v: 1, version: VERSION, build, program: process.execPath, startedAt, installed, restarting: restarting !== undefined,
      autostart,
    });
  }

  /** The person's own DSH, when there is one (dsh.js). */
  async function dshRoute(req, res) {
    if (req.method === 'GET') return send(res, 200, await dsh.status(undefined, { maxProbeMs: 2_000 }));
    if (req.method !== 'POST') return error(res, 405, 'method-not-allowed', 'method not allowed');
    const { action } = await readJson(req);
    if (action !== 'start' && action !== 'stop' && action !== 'restart' && action !== 'install') {
      return error(res, 400, 'bad-request', 'action must be start, stop, restart or install');
    }
    try {
      if (action === 'stop') {
        const { stopped } = await dsh.stop();
        return send(res, 200, { ...await dsh.status(), stopped });
      }
      send(res, 200, await dsh[action]());
    } catch (failure) {
      const status = failure.code === 'not-installed' || failure.code === 'stopped' ? 409 : 502;
      error(res, status, failure.code ?? 'failed', failure.message);
    }
  }

  const restart = () => { void close({ restart: true }).then(onRestart, onRestart); };
  const restartIfIdle = () => { if (hub.liveSessions().every(live => live.status === 'idle') && !hub.busy?.()) restart(); };

  server.on('upgrade', (req, socket, head) => {
    const reject = status => socket.end(`HTTP/1.1 ${status}\r\nConnection: close\r\nContent-Length: 0\r\n\r\n`);
    let url;
    try { url = new URL(req.url, 'http://localhost'); }
    catch { return reject('400 Bad Request'); }
    if (!authenticated(req)) return reject('401 Unauthorized');
    if (req.headers.origin !== undefined && req.headers.origin !== `http://${req.headers.host}`) return reject('403 Forbidden');
    if (url.pathname !== AGENTS_CHANNEL_PATH) return reject('404 Not Found');
    routes.upgrade(req, socket, head);
  });

  const listen = async at => { server.listen(at, host); await once(server, 'listening'); };
  // The port of the host before this one, unless something else took it.
  if (port === 0 && lastPort > 0) await listen(lastPort).catch(() => listen(0));
  else await listen(port);

  const close = ({ restart = false } = {}) => closing ??= (async () => {
    clearInterval(restarting);
    routes.dispose();
    remote?.close();
    gateway?.close();
    const stopped = new Promise((resolve, reject) => server.close(failure => failure ? reject(failure) : resolve()));
    server.closeIdleConnections?.();
    const forceClose = setTimeout(() => server.closeAllConnections?.(), 250);
    forceClose.unref?.();
    // Stop host-managed `dsh web` only when this host owned the dataRoot and is not handing over on hot-restart.
    const dshStopped = !restart && release ? dsh.stop() : undefined;
    try { await Promise.all([hub.dispose().finally(() => diagnosticLog.close()), stopped.finally(() => clearTimeout(forceClose)), dshStopped]); }
    // Left in place for the one that takes over.
    finally {
      if (dshStopped) await dshStopped.catch(() => {});
      if (!restart) await release?.();
    }
  })();

  const address = server.address();
  const hostname = address.family === 'IPv6' ? `[${address.address}]` : address.address;
  // Reached from this computer, where an address such as 0.0.0.0 is not one to connect to.
  const local = { '0.0.0.0': '127.0.0.1', '::': '[::1]' }[address.address] ?? hostname;
  try {
    release = await claimHost(dataRoot, { v: 1, url: `http://${local}:${address.port}`, token, pid: process.pid, version: VERSION, build, program: process.execPath });
    gateway = new Gateway({
      dataRoot, version: VERSION, token: () => token, node: () => hub.node, dsh, logger: diagnosticLog,
      target: () => ({ host: local.replace(/^\[|\]$/g, ''), port: address.port }),
      // DSH_GO_GATEWAY_HOST: where the gateway listens (default every interface); 127.0.0.1 for runs that must not meet a firewall.
      ...process.env.DSH_GO_GATEWAY_HOST ? { listen: { host: process.env.DSH_GO_GATEWAY_HOST } } : {}, ...gatewayOptions,
    });
    remote = new RemoteManager({
      dataRoot, hub, gateway, dsh, version: VERSION, logger: diagnosticLog, ...remoteOptions,
    });
  } catch (failure) {
    await close();
    throw failure;
  }
  return { url: `http://${hostname}:${address.port}/?token=${token}`, close, gateway, dsh, remote, hub };
}
