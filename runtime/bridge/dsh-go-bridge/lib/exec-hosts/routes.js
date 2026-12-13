import { acceptUpgrade } from '../native/ws.js';
import { AppExecHostBroker, EXEC_HOST_MESSAGE_BYTES } from './channel.js';

const ROOT = '/dsh-go/v1/exec-hosts';
const loopback = request => ['127.0.0.1', '::1', '::ffff:127.0.0.1'].includes(request.socket?.remoteAddress);

export function createExecHostRoutes(ctx, { enabled, send }) {
  const broker = new AppExecHostBroker();
  let disposed = false;
  if (enabled) {
    ctx.provide('dshGoExecHosts', broker);
    ctx.inject(['execHosts'], hostCtx => {
      let stopped = false;
      let manager;
      const loading = import('./provider.js').then(({ createAppExecHostProviders }) => {
        if (!stopped) manager = createAppExecHostProviders(hostCtx, broker);
      });
      // A failed sync is retried by the next roster.
      const sync = hosts => {
        void loading.then(() => stopped ? undefined : manager?.syncHosts(hosts)).catch(() => {
          if (!stopped) for (const host of hosts) broker.status(host.id, 'error', { code: 'EXEC_HOST_APP_UNAVAILABLE' });
        });
      };
      sync(broker.hosts);
      broker.on('hosts', sync);
      hostCtx.effect(() => async () => {
        stopped = true;
        broker.off('hosts', sync);
        await loading.catch(() => {});
        await manager?.dispose();
      }, 'dsh-go-bridge: execution host providers');
    });
  }
  return {
    handle(req, res, path) {
      if (path !== ROOT) return false;
      if (req.method !== 'GET' && req.method !== 'HEAD') {
        send(res, 405, { error: { code: 'method-not-allowed', message: 'method not allowed' } });
      } else send(res, 200, { ...broker.snapshot(), enabled, available: enabled && Boolean(ctx.get('execHosts')) });
      return true;
    },
    upgrade(req, socket, head, peer) {
      // WebServer can retain this callback while authentication awaits a service.
      // Off, the channel is not there; on, only this device's App may hold it.
      if (disposed || !enabled || !loopback(req) || peer?.signal?.aborted) {
        const status = disposed ? '503 Service Unavailable' : enabled ? '403 Forbidden' : '404 Not Found';
        socket.end(`HTTP/1.1 ${status}\r\nConnection: close\r\nContent-Length: 0\r\n\r\n`);
        return;
      }
      const connection = acceptUpgrade(req, socket, head, { maxMessage: EXEC_HOST_MESSAGE_BYTES });
      if (!connection) return;
      const revoked = () => connection.close(1008, 'owner connection closed');
      peer?.signal?.addEventListener('abort', revoked, { once: true });
      connection.once('close', () => peer?.signal?.removeEventListener('abort', revoked));
      broker.attach(connection);
    },
    dispose() { disposed = true; broker.dispose(); },
  };
}
