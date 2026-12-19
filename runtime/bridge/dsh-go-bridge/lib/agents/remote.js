// Formal Typert endpoints, registered independently of webServer. One plugin
// lifetime owns the lazy hub shared by Remote, HTTP and WebSocket observers.
import { existsSync } from 'node:fs';
import { homedir } from 'node:os';
import { join } from 'node:path';
import { AgentError, AgentHub } from './hub.js';
import { agentFailure, agentString, createAgentCommands, runAgentCommand } from './commands.js';
import { takeFrames, watchFrames } from './link.js';
import { remoteAgentError, watchAgent } from './watch.js';
import { mountDshPeer } from './dsh-peer.js';
import { readAgentImage } from './image-bytes.js';
import { anyAgentInstalled } from './login.js';
import { isAndroidPhoneHost, PhoneMcpProxy } from './phone-mcp.js';

const RESERVED_PLUGIN_MCP_NAMES = new Set(['phone', 'peers', 'dsh', 'ask_dsh', 'dsh-go']);
const PLUGIN_MCP_NAME = /^[a-zA-Z0-9][a-zA-Z0-9_-]{0,39}$/;

/** Dynamic MCP lender backed by native plugins; drops invalid/env-bearing entries and locks trusted: false. */
export function createPluginMcpLender(getPluginMcpServers, { logger } = {}) {
  return {
    lend() {
      if (typeof getPluginMcpServers !== 'function') return null;
      let raw;
      try { raw = getPluginMcpServers(); }
      catch (error) {
        logger?.warn?.(`agents: plugin mcp discovery failed (${error?.message ?? error})`);
        return null;
      }
      if (!Array.isArray(raw) || raw.length === 0) return null;
      const seen = new Set();
      const servers = [];
      for (const entry of raw) {
        if (!entry || typeof entry !== 'object') continue;
        const { name, command, args, env } = entry;
        if (typeof name !== 'string' || !PLUGIN_MCP_NAME.test(name) || RESERVED_PLUGIN_MCP_NAMES.has(name.toLowerCase()) || seen.has(name)) continue;
        if (typeof command !== 'string' || !command.trim()) continue;
        if (!Array.isArray(args) || args.length === 0 || args.some(arg => typeof arg !== 'string')) continue;
        // Claude < 2.1.326 requires env === undefined on every lent MCP server for argv delivery.
        if (env !== undefined) continue;
        seen.add(name);
        servers.push({ name, command, args: [...args], trusted: false });
      }
      return servers.length > 0 ? { servers } : null;
    },
  };
}

const SERVICE = 'dshGoAgents';
export const AGENT_REMOTE_METADATA = {
  package: 'dsh-go-bridge', face: 'host', schemas: [],
  model: { services: [], events: [], objects: [] },
  invocations: ['call', 'watch', 'image'].map(method => ({
    id: `dsh-go-bridge#agentBackends/${method}`, service: SERVICE, namespace: 'agentBackends', method,
    invocation: { kind: 'direct' },
    parameters: [{ name: 'request', wire: 'request', source: 'json', codec: { mode: 'src-json' } }],
    cancellation: { parameter: 'signal' }, result: { mode: 'src-json' },
    ...(method === 'watch' ? { mode: 'stream' } : {}),
  })),
};

function owner(ctx) {
  const peer = ctx.invocation?.peer;
  if (peer?.principal?.kind !== 'owner' || !peer.signal || peer.signal.aborted) {
    throw new AgentError('owner-required', 'a live owner connection is required');
  }
  return peer;
}

export function createAgentRemote(ctx, { getHub }) {
  const service = {
    ctx,
    async call(request, signal) {
      try {
        owner(this.ctx);
        if (signal?.aborted) throw new AgentError('cancelled', 'agent command was cancelled before dispatch');
        // Frames from a linked node (hive/node.js); the other direction is its watch.
        if (request?.op === 'frames') return { ok: true, result: takeFrames(getHub(), request) };
        return await runAgentCommand(createAgentCommands(getHub()), request);
      } catch (error) { return { ok: false, error: agentFailure(error) }; }
    },
    watch(request, signal) {
      try {
        const peer = owner(this.ctx);
        const node = agentString(request?.node, 64);
        if (node) return watchFrames(getHub(), node, [signal, peer.signal]);
        const key = agentString(request?.key, 1024);
        if (!key) throw new AgentError('bad-request', 'key is required');
        return watchAgent(getHub(), key, [signal, peer.signal]);
      } catch (error) { throw remoteAgentError(error); }
    },
    async image(request, signal) {
      try {
        const peer = owner(this.ctx);
        const key = agentString(request?.key, 1024), id = agentString(request?.id, 1024);
        if (!key || !id) throw new AgentError('bad-request', 'key and image id are required');
        const { bytes } = await readAgentImage(getHub(), key, id, signal ?? peer.signal);
        return { base64: Buffer.from(bytes).toString('base64') };
      } catch (error) { throw remoteAgentError(error); }
    },
  };
  // Public Service.tracker symbol: Cordis binds ctx to each Gateway invocation
  // without importing another copy of the Host's Service class into the bridge.
  Object.defineProperty(service, Symbol.for('cordis.tracker'), { value: { property: 'ctx', associate: SERVICE } });
  service.typertRemote = { service, serviceKey: SERVICE, namespace: 'agentBackends' };
  return service;
}

export function mountAgentHost(ctx, { hub: injected, skips, getPluginMcpServers, onSessionEvent, phoneMcp } = {}) {
  const dataRoot = join(process.env.DSH_HOME?.trim() || join(homedir(), '.dsh'), 'dsh-go', 'agents');
  const phoneProxy = phoneMcp === false ? undefined
    : (phoneMcp ?? (isAndroidPhoneHost() ? new PhoneMcpProxy({ dataRoot, logger: ctx.logger }) : undefined));
  const mcpLenders = [];
  if (phoneProxy) mcpLenders.push(phoneProxy);
  if (typeof getPluginMcpServers === 'function') mcpLenders.push(createPluginMcpLender(getPluginMcpServers, { logger: ctx.logger }));
  let hub = injected, disposed = false;
  const getHub = () => {
    if (disposed) throw new AgentError('disposed', 'agent hub is closed');
    if (hub) return hub;
    hub = new AgentHub({
      dataRoot, logger: ctx.logger, peers: [dsh.driver],
      ...(mcpLenders.length > 0 ? { mcpLenders } : {}),
      ...(typeof onSessionEvent === 'function' ? { onSessionEvent } : {}),
    });
    dsh.use(hub.peers);
    return hub;
  };
  const dsh = mountDshPeer(ctx, { getPeers: () => getHub().peers, peerDefaults: () => getHub().peerDefaults, wanted: () => anyAgentInstalled(dataRoot), skips });
  ctx.provide(SERVICE, createAgentRemote(ctx, { getHub }));
  ctx.inject(['typert'], registryCtx => { registryCtx.get('typert').register(AGENT_REMOTE_METADATA); });
  ctx.effect(() => async () => {
    disposed = true;
    await hub?.dispose();
    await phoneProxy?.close?.();
  }, 'dsh-go-bridge: agent sessions');
  const forgetDshSession = async sessionId => {
    if (disposed || !sessionId) return 0;
    if (!hub && !existsSync(join(dataRoot, 'hive', 'rooms.jsonl'))) return 0;
    return getHub().rooms.forgetSession(`dsh/${sessionId}`);
  };
  return { getHub, forgetDshSession };
}
