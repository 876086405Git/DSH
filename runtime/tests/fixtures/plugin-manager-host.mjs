import { readFile, writeFile } from 'node:fs/promises';
import { join } from 'node:path';
import { pathToFileURL } from 'node:url';

const prefix = process.env.TREE_FIXTURE_PREFIX;
const profile = join(process.env.DSH_HOME, 'profiles/web');
const load = name => import(pathToFileURL(join(prefix, 'node_modules/@deepseek-ai', name, 'lib/index.js')));
const { boot } = await load('dsh-app-boot');
const { CredentialProvider } = await load('dsh-credentials');
const { WebServer } = await load('dsh-host-webserver');
const Connection = await load('dsh-client-connection');
const Token = await load('dsh-host-authentication-token');
const { default: Registry } = await load('dsh-typert-registry');
const { default: Access } = await load('dsh-api-remote-access');
const { default: Gateway } = await load('dsh-api-gateway');

// Only credential persistence is a test peer. Token signing, authentication,
// route admission, generated Remote definitions and dispatch are published code.
class MemoryCredentials extends CredentialProvider {
  records = new Map();
  tail = Promise.resolve();
  readRecord(key) { return Promise.resolve(structuredClone(this.records.get(key))); }
  modifyRecord(key, mutate) {
    const result = this.tail.then(async () => {
      const next = await mutate(structuredClone(this.records.get(key)));
      if (next !== undefined) {
        if (next === null) this.records.delete(key);
        else this.records.set(key, structuredClone(next));
        this.notifyRecordUpdated(key);
      }
      return structuredClone(this.records.get(key));
    });
    this.tail = result.then(() => {}, () => {});
    return result;
  }
}

const patchPath = join(profile, 'cordis.patch.yml');
const previous = JSON.parse(await readFile(patchPath, 'utf8'));
const rows = [{ insert: [
  { id: 'plugin-manager', name: pathToFileURL(join(prefix, 'node_modules/@deepseek-ai/dsh-plugin-manager/lib/index.js')).href,
    config: previous.find(row => row.id === 'plugin-manager')?.config ?? {} },
  ...previous.flatMap(row => row.insert ?? []),
] }];
const main = join(profile, 'cordis.yml');
await writeFile(main, '[]\n');
await writeFile(patchPath, JSON.stringify(rows));
await writeFile(join(profile, 'package.json'), JSON.stringify({ name: 'process-tree-profile', private: true,
  dependencies: {}, dsh: { profile: { bundles: [] } } }));
const ctx = await boot('dsh', main, rows, context => context.provide('profileContext', {
  dir: profile, home: process.env.DSH_HOME, installAnchor: join(prefix, 'node_modules/@deepseek-ai/dsh/package.json'),
  patchPath, overlayPaths: [], startedBundles: [], telemetryDisabledEnv: '1',
  packageManager: { command: process.execPath, args: [process.env.TREE_FIXTURE_PM],
    env: { TREE_FIXTURE_CONTROL: process.env.TREE_FIXTURE_CONTROL, TREE_FIXTURE_CASE: process.env.TREE_FIXTURE_CASE } },
}));
await ctx.plugin(WebServer, { host: '127.0.0.1', port: Number(process.env.TREE_FIXTURE_PORT), compression: 'none' }).await();
await ctx.plugin(Connection, { trustedHosts: [] }).await();
await ctx.plugin(MemoryCredentials).await();
await ctx.plugin(Token, {}).await();
await ctx.plugin(Registry).await();
await ctx.plugin(Access).await();
await ctx.plugin(Gateway, {}).await();
const { TYPERT } = await import(pathToFileURL(join(prefix, 'node_modules/@deepseek-ai/dsh-plugin-manager/lib/typert.host.js')));
ctx.typert.register(TYPERT);
ctx.webServer.register({ kind: 'exact', path: '/', auth: 'anonymous', handler(_request, response) { response.end('manager-ready'); } });
const entries = [];
ctx.emit(ctx.webServer, 'webserver/entry-url', ctx.webServer.getOrigin() + '/', entries);
const launch = entries.find(entry => entry.label === 'dsh web');
if (!launch) throw new Error('Token plugin did not publish a launch URL');
// Captured only by the runner's private log; evidence never includes credentials.
console.log(launch.url);
const dispose = () => { void ctx.fiber.dispose().then(() => process.exit(0)); };
process.once('SIGTERM', dispose);
process.once('SIGINT', dispose);
