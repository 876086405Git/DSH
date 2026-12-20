#!/usr/bin/env node
import { resolve } from 'node:path';
import { parseArgs } from 'node:util';
import { cleanAgentDiagnostic } from '../lib/agents/diagnostics.js';
import { createDsh } from '../lib/dsh.js';
import { fingerprint, parseLink } from '../lib/gateway/gateway.js';
import { DEFAULT_DATA_ROOT, findHost } from '../lib/instance.js';
import { startAgentHost, VERSION } from '../lib/server.js';
import { setAutostart } from '../lib/service/autostart.js';
import { contentHash, install, readInstalled, RUNNER, start, stop, uninstall } from '../lib/service/install.js';

const USAGE = `usage: dsh-go-agents <command> [--data <dir>]
  start              run in the background, unless it already is [--host 127.0.0.1] [--port 0]
  status             say whether it is running; exits 1 when not
  stop               end it and the agents it runs
  autostart on|off   start it with this computer
  update             make this package the version to run
  uninstall          take it off this computer; its data stays
  serve              run here until interrupted [--host] [--port]
  pair               create a pairing link [--relay <url>] [--relay-token <tok>] [--json]
  join <link>        join another computer [--relay-token <tok>] [--json]
  relay              status | set <url> [--token <tok>] | on | off [--json]
  devices            list paired devices [--json]
  remote             status | login [--server <url>] [--email <e> --password <p>] [--provider <id>] |
                     pair [--server <url>] | confirm <code> | hosts | connect <hostId> |
                     disconnect [<hostId>] | logout [--json]`;
// What the runner goes by (lib/service/run.mjs).
const ALREADY_RUNNING = 3, RESTART = 75;
const log = message => console.error(cleanAgentDiagnostic(String(message)));

async function hostApiRequest(dataRoot, path, body, timeoutMs = 20_000) {
  const running = await findHost(dataRoot);
  if (!running) {
    throw new Error('agent host is not running; start it with `dsh-go-agents start` or `dsh-go-agents serve`');
  }
  const response = await fetch(new URL(path, running.url), {
    method: body ? 'POST' : 'GET',
    headers: {
      authorization: `Bearer ${running.token}`,
      ...body ? { 'content-type': 'application/json' } : {},
    },
    body: body ? JSON.stringify(body) : undefined,
    signal: AbortSignal.timeout(timeoutMs),
  });
  const payload = await response.json().catch(() => ({}));
  if (!response.ok) {
    const detail = payload?.error?.message || payload?.error?.code || `HTTP ${response.status}`;
    throw new Error(detail);
  }
  return payload;
}

const gatewayRequest = (dataRoot, body, timeoutMs = 20_000) => hostApiRequest(dataRoot, '/dsh-go/v1/gateway', body, timeoutMs);
const remoteRequest = (dataRoot, body, timeoutMs = 25_000) => hostApiRequest(dataRoot, '/dsh-go/v1/remote-account', body, timeoutMs);

function formatRelay(relay) {
  if (!relay) return 'relay: off';
  const parts = [`relay: ${relay.enabled ? relay.status : 'off'}`];
  if (relay.url) parts.push(`url=${relay.url}`);
  if (relay.hasToken) parts.push('token=set');
  if (relay.error) parts.push(`error=${relay.error}`);
  return parts.join(' ');
}

const commands = {
  async serve({ host, port, dataRoot }) {
    const supervised = process.env.DSH_GO_HOST_SUPERVISED === '1';
    delete process.env.DSH_GO_HOST_SUPERVISED; // not for the agents it starts
    const service = await startAgentHost({
      host, port, dataRoot, logger: { debug: log, warn: log },
      ...supervised ? { build: await contentHash(), onRestart: () => process.exit(RESTART) } : {},
    });
    const end = () => { service.close().catch(failure => { log(failure.message); process.exitCode = 1; }); };
    process.on('SIGTERM', end);
    process.on('SIGINT', end);
    if (!supervised) console.log(service.url);
  },

  async start({ args, dataRoot, id, json }) {
    if (!await readInstalled()) await install({ id, dataRoot });
    const running = await start(dataRoot, args);
    console.log(json ? JSON.stringify(running) : `${running.url}/?token=${running.token}`);
  },

  async status({ dataRoot }) {
    const running = await findHost(dataRoot);
    console.log(running ? `running: ${running.url} (pid ${running.pid}, version ${running.version})` : 'not running');
    if (!running) process.exitCode = 1;
  },

  async stop({ dataRoot }) {
    const hostStopped = await stop(dataRoot);
    const { stopped: dshStopped } = await createDsh({ dataRoot: dataRoot ?? DEFAULT_DATA_ROOT }).stop();
    console.log(hostStopped || dshStopped ? 'stopped' : 'not running');
  },

  async autostart({ rest: [value], dataRoot, id }) {
    if (value !== 'on' && value !== 'off') throw new Error(USAGE);
    if (dataRoot) throw new Error('what starts with the computer uses the default data directory');
    if (value === 'on' && !await readInstalled()) await install({ id, dataRoot });
    const { on, needsLogin } = await setAutostart(value === 'on', RUNNER);
    console.log(on ? `on${needsLogin ? ', from when you sign in until you sign out' : ''}` : 'off');
  },

  async update({ dataRoot, id }) { console.log((await install({ id, dataRoot })).id); },

  async uninstall({ dataRoot }) { await uninstall(dataRoot); console.log('removed'); },

  async pair({ dataRoot, relay, relayToken, json }) {
    if (relay !== undefined || relayToken !== undefined) {
      const body = { action: 'relay' };
      if (relay !== undefined) {
        body.url = relay;
        body.enabled = relay !== '';
      }
      if (relayToken !== undefined) body.token = relayToken;
      await gatewayRequest(dataRoot, body);
    }
    const state = await gatewayRequest(dataRoot, { action: 'pair' });
    if (json) return console.log(JSON.stringify(state));
    if (state.pairing?.link) {
      console.log(`link: ${state.pairing.link}`);
      console.log(`expires: ${new Date(state.pairing.expires).toISOString()}`);
    }
    console.log(formatRelay(state.relay));
  },

  async join({ dataRoot, rest: [link], relayToken, json }) {
    if (!link) throw new Error(USAGE);
    const body = { action: 'join', link };
    if (relayToken !== undefined) body.relayToken = relayToken;
    const state = await gatewayRequest(dataRoot, body, 25_000);
    if (json) return console.log(JSON.stringify(state));
    let targetId;
    try { targetId = fingerprint(Buffer.from(parseLink(link).publicKey, 'base64url')); } catch { /* fallback below */ }
    const device = (targetId && state.devices.find(entry => entry.id === targetId)) ?? state.devices.at(-1);
    if (device) console.log(`joined: ${device.name} (${device.id}, ${device.online ? device.path : 'offline'})`);
    else console.log('joined');
  },

  async relay({ dataRoot, rest, token, relayToken, json }) {
    const [sub = 'status', url] = rest;
    let state;
    if (sub === 'status' && rest.length <= 1) {
      state = await gatewayRequest(dataRoot);
    } else if (sub === 'set' && rest.length === 2) {
      const body = { action: 'relay', enabled: true, url };
      const auth = token ?? relayToken;
      if (auth !== undefined) body.token = auth;
      state = await gatewayRequest(dataRoot, body);
    } else if (sub === 'on' && rest.length === 1) {
      state = await gatewayRequest(dataRoot, { action: 'relay', enabled: true });
    } else if (sub === 'off' && rest.length === 1) {
      state = await gatewayRequest(dataRoot, { action: 'relay', enabled: false });
    } else {
      throw new Error(USAGE);
    }
    if (json) return console.log(JSON.stringify(state.relay));
    console.log(formatRelay(state.relay));
  },

  async devices({ dataRoot, json }) {
    const state = await gatewayRequest(dataRoot);
    if (json) return console.log(JSON.stringify(state.devices));
    if (!state.devices.length) return console.log('no paired devices');
    for (const device of state.devices) {
      console.log(`${device.id}  ${device.name}  ${device.kind}  ${device.online ? `online (${device.path})` : 'offline'}`);
    }
  },

  async remote({ dataRoot, rest, server, email, password, provider, json }) {
    const [sub = 'status', arg] = rest;
    if (sub === 'status' && rest.length <= 1) {
      const state = await remoteRequest(dataRoot);
      if (json) return console.log(JSON.stringify(state));
      const parts = [`remote: ${state.signedIn ? state.status : 'signed-out'}`, `server=${state.serverUrl}`];
      if (state.account) parts.push(`account=${state.account}`);
      if (state.hostOnly) parts.push('mode=host-only');
      if (state.connectedHostIds?.length) parts.push(`connected=${state.connectedHostIds.join(',')}`);
      if (state.error) parts.push(`error=${state.error}`);
      console.log(parts.join(' '));
      return;
    }
    if (sub === 'login' && rest.length === 1) {
      let result;
      if (email !== undefined || password !== undefined) {
        if (!email || !password) throw new Error('--email and --password are both required for password login');
        result = await remoteRequest(dataRoot, {
          action: 'login-password', email, password, ...(server ? { serverUrl: server } : {}),
        });
      } else {
        result = await remoteRequest(dataRoot, {
          action: 'oauth-start', ...(provider ? { providerId: provider } : {}), ...(server ? { serverUrl: server } : {}),
        });
      }
      if (json) return console.log(JSON.stringify(result));
      if (result.needs2fa) {
        console.log(`2fa required: ${result.message}`);
      } else if (result.oauth) {
        console.log(`loginUrl: ${result.oauth.loginUrl}`);
        console.log(`provider: ${result.oauth.providerId}`);
        console.log(`expires: ${new Date(result.oauth.expiresAt).toISOString()}`);
      } else {
        console.log(`signed in: ${result.account} (${result.status})`);
      }
      return;
    }
    if (sub === 'pair' && rest.length === 1) {
      const state = await remoteRequest(dataRoot, {
        action: 'pair-start', ...(server ? { serverUrl: server } : {}),
      });
      if (json) return console.log(JSON.stringify(state));
      if (state.pairing) {
        console.log(`qr: ${state.pairing.qrText}`);
        console.log(`fingerprint: ${state.pairing.fingerprint}`);
        console.log(`expires: ${new Date(state.pairing.expiresAt).toISOString()}`);
      }
      return;
    }
    if (sub === 'confirm' && rest.length === 2) {
      const state = await remoteRequest(dataRoot, { action: 'pair-confirm', code: arg });
      if (json) return console.log(JSON.stringify(state));
      console.log(state.signedIn ? `paired: ${state.account} (${state.status})` : `pairing: ${state.pairing?.status ?? 'pending'}`);
      return;
    }
    if (sub === 'hosts' && rest.length === 1) {
      const state = await remoteRequest(dataRoot, { action: 'refresh-hosts' });
      if (json) return console.log(JSON.stringify(state.hosts));
      if (!state.hosts.length) return console.log('no sibling hosts');
      for (const h of state.hosts) {
        console.log(`${h.id}  ${h.name}  ${h.platform}  ${h.online ? 'online' : 'offline'}${h.connected ? '  [connected]' : ''}`);
      }
      return;
    }
    if (sub === 'connect' && rest.length === 2) {
      const state = await remoteRequest(dataRoot, { action: 'connect-host', hostId: arg });
      if (json) return console.log(JSON.stringify(state));
      console.log(`connected: ${arg}`);
      return;
    }
    if (sub === 'disconnect' && rest.length <= 2) {
      const state = await remoteRequest(dataRoot, { action: 'disconnect-host', ...(arg ? { hostId: arg } : {}) });
      if (json) return console.log(JSON.stringify(state));
      console.log(arg ? `disconnected: ${arg}` : 'disconnected all');
      return;
    }
    if (sub === 'logout' && rest.length === 1) {
      const state = await remoteRequest(dataRoot, { action: 'logout' });
      if (json) return console.log(JSON.stringify(state));
      console.log('signed out');
      return;
    }
    throw new Error(USAGE);
  },
};

const MAX_POSITIONALS = { autostart: 1, join: 1, relay: 2, remote: 2 };

try {
  const { values, positionals: [command, ...rest] } = parseArgs({
    allowPositionals: true,
    options: {
      host: { type: 'string' }, port: { type: 'string', default: '0' }, data: { type: 'string' },
      id: { type: 'string', default: VERSION }, json: { type: 'boolean' }, version: { type: 'boolean' },
      relay: { type: 'string' }, 'relay-token': { type: 'string' }, token: { type: 'string' },
      server: { type: 'string' }, email: { type: 'string' }, password: { type: 'string' }, provider: { type: 'string' },
    },
  });
  if (values.version) {
    console.log(VERSION);
  } else {
    if (!Object.hasOwn(commands, command ?? '') || rest.length > (MAX_POSITIONALS[command] ?? 0)) throw new Error(USAGE);
    const port = Number(values.port);
    if (!/^\d+$/.test(values.port) || port > 65535) throw new Error('--port must be an integer from 0 to 65535');
    if (values.host === '' || values.data === '') throw new Error('--host and --data must not be empty');
    const dataRoot = values.data && resolve(values.data);
    const args = ['--port', values.port, ...values.host ? ['--host', values.host] : [], ...dataRoot ? ['--data', dataRoot] : []];
    await commands[command]({
      host: values.host, port, dataRoot, args, rest, id: values.id, json: values.json,
      relay: values.relay, relayToken: values['relay-token'], token: values.token,
      server: values.server, email: values.email, password: values.password, provider: values.provider,
    });
  }
} catch (failure) {
  log(failure.message);
  process.exitCode = failure.code === 'already-running' ? ALREADY_RUNNING : 1;
}
