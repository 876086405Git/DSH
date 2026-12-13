// Use DSH_PREFIX (or OHOS_TEST_DSH_PREFIX) for an actual composed engine tree.
// Use the product node-worker-preload import; strict simulation adds platform restrictions.
// Real Cordis, MCP SDK, HTTP sockets and CommandRouter Workers are exercised;
// session data uses the explicit in-memory test seam, not persistence claims.
import test, { after } from 'node:test';
import assert from 'node:assert/strict';
import { createRequire } from 'node:module';
import { mkdtemp, writeFile, rm } from 'node:fs/promises';
import { join, resolve } from 'node:path';
import { tmpdir } from 'node:os';
import { pathToFileURL } from 'node:url';
import { bootstrapDshNetwork } from '../../ohos/net/bootstrap.mjs';
import { startOwnedMcpFixture } from './add13/mcp-http-server.mjs';
const configuredPrefix = process.env.DSH_PREFIX ?? process.env.OHOS_TEST_DSH_PREFIX;
assert.equal(typeof configuredPrefix, 'string', 'An explicit composed DSH prefix is required');
const prefix = resolve(configuredPrefix);
const originalPlatform = Object.getOwnPropertyDescriptor(process, 'platform');
const changedPlatform = process.platform !== 'openharmony';
if (changedPlatform) Object.defineProperty(process, 'platform', { value: 'openharmony' });
after(() => { if (changedPlatform) Object.defineProperty(process, 'platform', originalPlatform); });
const network = bootstrapDshNetwork(join(prefix, 'node_modules/@deepseek-ai/dsh/lib/bin.js'));
const require = createRequire(join(prefix, 'package.json'));
const load = name => import(pathToFileURL(require.resolve('@deepseek-ai/' + name)));
async function installMemorySessions(ctx, load) {
  const [{ SessionDataService, ArraySessionData }, { checkSessionLog }, { SessionStore }] = await Promise.all([
    load('dsh-session-data'), load('dsh-session'), load('dsh-session-store'),
  ]);
  class MemorySessionDataService extends SessionDataService {
    async createData(header, options) {
      return new ArraySessionData(checkSessionLog(
        header.id, header, options.seed, options.inheritedEventCount, 'snapshot',
      ), this);
    }
  }
  await ctx.plugin(MemorySessionDataService);
  await ctx.plugin(SessionStore);
}

async function context(t) {
  const [{ Context }, { SystemPrompt }, { ToolRuntime }, mcp] = await Promise.all([
    'cordis', 'dsh-system-prompt', 'dsh-tools', 'dsh-mcp-client',
  ].map(load));
  const ctx = new Context();
  t.after(() => ctx.fiber.dispose());
  await installMemorySessions(ctx, load);
  await ctx.plugin((await load('dsh-session-projection')).SessionProjectionRegistry);
  await ctx.plugin(SystemPrompt, {});
  await ctx.plugin(ToolRuntime, {});
  await ctx.plugin(await load('dsh-tool-registry-native'));
  await ctx.plugin(mcp.McpClientHost);
  return { ctx, mcp };
}
const stdioConfig = (ctx, extra = {}) => ctx.mcpClientHost.validate({
  transport: 'stdio', serverName: 'stdio', command: 'node', args: [], env: {},
  reconnect: { enabled: false }, failOnStartupError: true, startupTimeoutMs: 1500,
  closeTimeoutMs: 1500, toolCallTimeoutMs: 2000, ...extra,
}, ['stdio']);

test('HTTP probe and mount complete without a subprocess service, and the real tool retires on disposal', { timeout: 8000 }, async t => {
  const output = await mkdtemp(join(tmpdir(), 'ohos-mcp-http-boundary-'));
  const server = await startOwnedMcpFixture({ output: join(output, 'server') });
  t.after(async () => { await network.dispatcher.destroy(); await server.close(); await rm(output, { recursive: true, force: true }); });
  const { ctx } = await context(t);
  assert.equal(ctx.get('subprocess'), undefined);
  const config = ctx.mcpClientHost.validate({ transport: 'streamable-http', serverName: 'no-process', url: server.url,
    reconnect: { enabled: false }, failOnStartupError: true, startupTimeoutMs: 1500, closeTimeoutMs: 1000,
  }, ['http']);
  const probe = await ctx.mcpClientHost.probe(config, { timeoutMs: 2000 });
  assert.equal(probe.ok, true, JSON.stringify(probe));
  assert.equal(probe.closeConfirmed, true);
  const mount = ctx.mcpClientHost.mount(config);
  t.after(() => mount.dispose());
  await mount.ready;
  const tool = ctx.tools.get('mcp__no-process__echo');
  assert(tool);
  const result = await tool.execute({ message: 'HTTP does not need command admission' }, { signal: new AbortController().signal });
  assert.equal(result.structuredContent.received, 'HTTP does not need command admission');
  assert.equal(ctx.get('subprocess'), undefined);
  const closure = await mount.dispose();
  assert.equal(closure.closeConfirmed, true);
  assert.equal(ctx.tools.get('mcp__no-process__echo'), undefined);
  assert.deepEqual(server.events.filter(x => x.type === 'rpc').map(x => x.method),
    ['server/discover', 'tools/list', 'server/discover', 'tools/list', 'tools/call']);
  assert.equal(server.events.filter(x => x.type === 'fixture-error').length, 0);
  console.log('MCP_HTTP_ADMISSION', JSON.stringify({ probeOK: true, mountOK: true, echo: result.structuredContent,
    subprocessService: 'absent throughout', rpcCount: 5, closeConfirmed: true, toolWithdrawn: true }));
});

async function rejectUnadmitted(ctx, config) {
  const probe = await ctx.mcpClientHost.probe(config, { timeoutMs: 1000 });
  assert.equal(probe.ok, false);
  assert.equal(probe.stage, 'connect');
  assert.equal(probe.closeConfirmed, true);
  assert.match(probe.message, /ERR_OHOS_NO_SPAWN/);
  const mount = ctx.mcpClientHost.mount(config);
  try { await assert.rejects(mount.ready, { code: 'ERR_OHOS_NO_SPAWN' }); }
  finally { await mount.dispose(); }
  assert.equal(ctx.tools.get('mcp__stdio__echo'), undefined);
  return probe;
}
test('stdio without a provider fails through the existing admission error in probe and mount', async t => {
  const { ctx } = await context(t);
  const probe = await rejectUnadmitted(ctx, stdioConfig(ctx));
  console.log('MCP_STDIO_NO_PROVIDER', JSON.stringify(probe));
});
test('a service without the admitted spawn capability cannot make stdio reach system spawn', async t => {
  const { ctx } = await context(t);
  ctx.provide('subprocess', { pluginProcess: {} });
  const probe = await rejectUnadmitted(ctx, stdioConfig(ctx));
  console.log('MCP_STDIO_NO_CAPABILITY', JSON.stringify(probe));
});
const server = `import {createInterface} from 'node:readline';
const rl=createInterface({input:process.stdin});
rl.on('line',line=>{const m=JSON.parse(line);if(m.id===undefined)return;
 const reply=value=>process.stdout.write(JSON.stringify({jsonrpc:'2.0',id:m.id,...value})+'\\n');
 if(m.method==='server/discover'){reply({error:{code:-32601,message:'legacy fixture'}});return;}
 let result={};
 if(m.method==='initialize')result={protocolVersion:m.params.protocolVersion,capabilities:{tools:{}},serverInfo:{name:'owned-worker',version:'1'}};
 if(m.method==='tools/list')result={tools:[{name:'echo',inputSchema:{type:'object',properties:{text:{type:'string'}}}}]};
 if(m.method==='tools/call')result={content:[{type:'text',text:m.params.arguments.text}]};
 reply({result});
});`;
test('explicit remount after admission uses the actual CommandRouter Worker and retires its live jobs', { timeout: 15000 }, async t => {
  const { ctx } = await context(t);
  const root = await mkdtemp(join(tmpdir(), 'ohos-mcp-worker-'));
  await writeFile(join(root, 'server.mjs'), server);
  const config = stdioConfig(ctx, { cwd: root, args: ['server.mjs'] });
  await rejectUnadmitted(ctx, config);
  const [{ CommandRouter }, { createChildProcessFacade }] = await Promise.all([
    'command-router.mjs', 'plugin-process.mjs',
  ].map(name => import(new URL('../../ohos/process/' + name, import.meta.url))));
  const router = new CommandRouter({ workspaceRoots: [root] });
  const facade = createChildProcessFacade(spec => router.spawnPlugin(spec));
  t.after(async () => { await router.dispose(); await rm(root, { recursive: true, force: true }); });
  ctx.provide('subprocess', { pluginProcess: facade });
  const mount = ctx.mcpClientHost.mount(config);
  t.after(() => mount.dispose());
  await mount.ready;
  const tool = ctx.tools.get('mcp__stdio__echo');assert(tool);
  const result = await tool.execute({ text: 'actual Worker after explicit admission' }, { signal: new AbortController().signal });
  assert.equal(result.content[0].text, 'actual Worker after explicit admission');
  const closure = await mount.dispose();
  assert.equal(closure.closeConfirmed, true);
  assert.equal(ctx.tools.get('mcp__stdio__echo'), undefined);
  await router.dispose();assert.equal(router.pluginNode.live.size, 0);assert.equal(router.live.size, 0);
  console.log('MCP_STDIO_WORKER_FACTS', JSON.stringify({ priorAbsentRejected: true, explicitRemount: true,
    capability: 'production createChildProcessFacade + CommandRouter', echo: result.content[0].text,
    closeConfirmed: closure.closeConfirmed, liveJobs: router.live.size, toolWithdrawn: true }));
});
