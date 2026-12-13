// Test-only HTTP host. Authentication and dispatch use the installed public
// services; the route owner is separate so its disposal can finish a live read.
import assert from 'node:assert/strict';
import { createRequire } from 'node:module';
import { join } from 'node:path';
import { pathToFileURL } from 'node:url';

export async function createHostAuthFixture({ directory, prefix, onRequest, login, registerRoutes }) {
  const require = prefix ? createRequire(join(prefix, 'package.json')) : createRequire(import.meta.url);
  const load = name => import(pathToFileURL(require.resolve('@deepseek-ai/' + name)));
  const { Context } = await load('cordis');
  const host = new Context();
  const mount = async (name, config) => {
    const plugin = await load(name), fiber = host.plugin(plugin.default ?? plugin, config);
    await fiber.await(); return fiber;
  };
  try {
    await mount('dsh-credentials-local', { path: join(directory, 'http-credentials.yaml'), watch: false });
    await mount('dsh-host-webserver', { host: '127.0.0.1', port: 0, compression: 'none' });
    await mount('dsh-client-connection', {});
    // Register before Token's root exchange so fault controls can hold/reject
    // the actual login request. Every other request continues to WebServer.
    host.on('webserver/request', async (req, res, next) => {
      onRequest?.(req, res);
      if (new URL(req.url, 'http://localhost').pathname === '/' && await login?.(req, res) === false) return;
      await next();
    });
    await mount('dsh-host-authentication-token', {});
    let ctx;
    const owner = host.plugin({ name: 'host-auth-fixture-route-owner', inject: ['webServer'],
      apply(routeCtx) { ctx = routeCtx; registerRoutes(routeCtx); } });
    await owner.await();
    const origin = host.webServer.getOrigin(), entries = [];
    host.emit(host.webServer, 'webserver/entry-url', origin, entries);
    const authenticated = entries.filter(entry => entry.label === 'dsh web');
    assert.equal(authenticated.length, 1, 'one official Token entry URL is required');
    const entryUrl = authenticated[0].url, url = new URL(entryUrl);
    assert.equal(url.origin, new URL(origin).origin);
    assert.equal(url.searchParams.getAll('token').length, 1);
    const launchToken = url.searchParams.get('token'); assert(launchToken);
    return { ctx, host, connection: host.connection, origin, entryUrl, auth: { launchToken },
      close: () => host.fiber.dispose() };
  } catch (error) {
    await host.fiber.dispose(); throw error;
  }
}
