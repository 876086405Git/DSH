// Live external-agent sessions on this host (Claude Code, Codex, ACP agents).
//
// A session belongs to the host, not to an App connection: it keeps running
// when the phone disconnects, and a reconnecting client attaches to the same
// one and receives its event log. Every session's events are kept as one log
// (the backend's history seed, then live events); stream deltas and live tool
// output are dropped from it once their message or result settles, so a
// reattach replays settled facts plus whatever is still streaming.
//
// Events leave the hub as JSON, so an image ref in an event becomes a
// descriptor ({id, width, height, mediaType?, name?}); the ref itself stays
// here (the newest MAX_IMAGES per session) for the image route to read.
// Images a client attaches to an input are staged as files the backend reads
// (image-input.js) and are described the same way in that input's echo.
//
// Nothing here retries: a submission the backend refused is reported as
// refused, and an input whose delivery is unknown is never sent again.
//
// A cancel names the turn the client saw ({instanceId, turnToken}); a stale
// target is skipped without calling the backend. From the cancel until the
// backend confirms it and the target's own turn.end arrives, new input is
// refused. Turns are tracked by the backend's turn number, so a number started
// again while still open is ambiguous: no later end can prove which one ended,
// and a cancellation of it stays fenced until the session is closed.
//
// Claude and Codex queue input sent while a turn runs; an ACP agent takes one
// prompt at a time, so the hub keeps that queue for it (#hold, #drain) and
// announces it with the same `pending.changed` events the native queues emit.
import { createHash, randomUUID } from 'node:crypto';
import { join } from 'node:path';
import { bundledClaude, useInstalledClaudeSdk } from './claude-sdk.js';
import { installationOf, installAgent } from './agent-install.js';
import { CustomAcpAgents, customAgentRow } from './custom-acp.js';
import { cleanAgentDiagnostic } from './diagnostics.js';
import { activeApiKey, agyApiKeyEnv, API_KEY_BACKENDS, listApiKeys, removeApiKey, saveApiKey, useApiKey } from './api-keys.js';
import { AgentError } from './errors.js';
import { createHandoff } from './handoff.js';
import { decodeImages, imageLimits, StagedImages } from './image-input.js';
import { AgentLogin } from './login.js';
import { CHANNEL_TARGETS, ModelChannels, listChannelModels } from './channels.js';
import { SessionCost } from './session-cost.js';
import { SessionSettings } from './session-settings.js';
import { FileUploads } from './file-upload.js';
import { readInstructionFile, writeInstructionFile } from './instruction-files.js';

export { AgentError };

const VENDOR = new URL('../vendor/agent-backends/agent-backends.mjs', import.meta.url);
const DETECT_TTL_MS = 30_000;
const DETECT_TIMEOUT_MS = 20_000;
const PHONE_ACP_DETECT_TIMEOUT_MS = 45_000;
const MAX_LOG = 20_000;
const MAX_IMAGES = 200;
// Messages an ACP session holds for after its turn; more than this is not a queue anyone reads.
const MAX_QUEUED = 20;
/** What changes the context's size or its window. */
const CONTEXT_MOVES = new Set(['turn.end', 'compaction.end', 'model.changed']);
const IMAGE_EVENTS = new Set(['user.message', 'assistant.message', 'tool.result']);
// Capabilities the App only needs to know exist.
const FLAGS = ['permissions', 'questions', 'compact', 'init', 'context', 'tasks', 'account', 'fork', 'rewind', 'goals', 'subagents', 'rename'];
// Optional methods of a capability, each its own flag: a session may have one without the other.
const METHODS = { subagentHistory: ['subagents', 'history'], mcpReconnect: ['mcp', 'reconnect'], mcpToggle: ['mcp', 'toggle'] };

const withTimeout = (promise, ms, fallback) => {
  let timer;
  return Promise.race([promise, new Promise(resolve => { timer = setTimeout(() => resolve(fallback), ms); })])
    .finally(() => clearTimeout(timer));
};

const kindOf = id => (id.startsWith('acp:') ? 'acp' : 'native');
const optional = (name, value) => (value === undefined ? {} : { [name]: value });
const levelOf = level => ({ id: level.id, label: level.label, ...optional('description', level.description) });
const commandOf = command => ({ name: command.name, ...optional('description', command.description), ...optional('argumentHint', command.argumentHint) });
const imageOf = ref => ({ id: ref.id, width: ref.width, height: ref.height, ...optional('mediaType', ref.mediaType), ...optional('name', ref.name) });
const commandsOf = async capabilities => (capabilities.commands === undefined ? [] : (await capabilities.commands.list().catch(() => [])).map(commandOf));

export class AgentHub {
  #dataRoot;
  #logger;
  #appVersion;
  #maxLive;
  #idleMs;
  #phone;
  #module;
  #vendor;
  #tokens;
  #custom;
  #settings;
  #detected = new Map();
  #detecting = new Set();
  #querying = new Set();
  #catalogs = new Map();
  #live = new Map();
  #opening = Promise.resolve();
  #closing = new Set();
  #uncleaned = new Set(); // StagedImages of retired sessions whose removal failed
  #installing = new Map();
  #stopInstall = new AbortController();
  #login = new AgentLogin({ onComplete: id => {
    this.#detected.delete(id);
    this.#catalogs.delete(id);
  }, bundledClaude: () => bundledClaude(this.#dataRoot) });
  #reaper;
  #load;
  #mcpServers;
  #mcpKeys = new Map(); // hub key -> the MCP key its reopened sessions keep
  #channels;
  #channelOps = Promise.resolve(); // one channel change at a time: each reads, then writes, several stores
  #disposed = false;

  /** `mcpServers(cwd, key)`: MCP servers a session opened in `cwd` gets (ask_dsh); `key` survives reopening it in this hub. */
  constructor({ dataRoot, logger, appVersion, maxLive, idleMs, load, mcpServers } = {}) {
    // Native phone launchers set these paths; an observer's platform cannot identify this host.
    this.#phone = Boolean(process.env.DSH_GO_RUNTIME_ROOT?.trim() || process.env.DSH_GO_OHOS_NATIVE_LIBRARY_DIR?.trim());
    // The phone runtime is PRoot's pretend root inside the app's own sandbox. Claude Code
    // refuses its bypass mode to root unless it is told it runs in one.
    if (this.#phone && process.getuid?.() === 0) process.env.IS_SANDBOX ??= '1';
    this.#dataRoot = dataRoot;
    this.#custom = new CustomAcpAgents(dataRoot);
    this.#logger = logger;
    this.#appVersion = appVersion;
    this.#maxLive = maxLive ?? (this.#phone ? 2 : 4);
    this.#idleMs = idleMs ?? (this.#phone ? 10 : 30) * 60_000;
    this.#settings = new SessionSettings(dataRoot, { idleMinutes: this.#idleMs / 60_000, maxLive: this.#maxLive });
    this.#load = load ?? (() => import(VENDOR.href));
    this.#mcpServers = mcpServers;
    this.#reaper = setInterval(() => this.#reap(), 60_000);
    this.#reaper.unref?.();
  }

  async #backends() {
    this.#module ??= this.#load().then(async module => {
      this.#vendor = module;
      useInstalledClaudeSdk(module, this.#dataRoot);
      const agyEnv = () => agyApiKeyEnv(module, this.#dataDir('acp:agy'), this.#debug);
      const specs = [...module.ACP_PRESETS.map(spec => spec.key !== 'agy' ? spec : {
        ...spec,
        env: {
          ...spec.env,
          // ACP catalogs retain this object; read the selected key when spawn copies it.
          get GEMINI_API_KEY() { return agyEnv().GEMINI_API_KEY ?? spec.env?.GEMINI_API_KEY ?? process.env.GEMINI_API_KEY; },
        },
      }), ...await this.#custom.list()];
      const backends = [module.claudeBackend, module.codexBackend, ...specs.map(spec => module.createAcpBackend(spec))];
      return { module, backends: new Map(backends.map(backend => [backend.id, backend])) };
    }).catch(error => {
      this.#module = undefined;
      throw error;
    });
    return this.#module;
  }

  #dataDir(backendId) {
    return join(this.#dataRoot, 'backends', backendId.replace(/[^A-Za-z0-9._-]/g, '-'));
  }

  #debug = message => this.#logger?.debug?.(`agents: ${cleanAgentDiagnostic(message)}`);

  #host(backendId, cwd, locale, mcpServers) {
    const logger = this.#logger;
    const hub = this;
    return {
      cwd,
      mcpServers,
      // proot has neither bubblewrap nor Landlock.
      ...(this.#phone ? { sandboxAvailable: false } : {}),
      dataDir: this.#dataDir(backendId),
      appVersion: this.#appVersion,
      locale: () => (locale === 'en' ? 'en' : 'zh'),
      // The DSH credential store, opened when a backend asks: Codex reads an API key's token (api-keys.js) here.
      get tokenStore() { return hub.#tokens ??= hub.#vendor.fileChannelTokens(undefined, hub.#debug); },
      debug: this.#debug,
      warn: message => logger?.warn?.(`agents: ${cleanAgentDiagnostic(message)}`),
      stderr: line => logger?.debug?.(`agents[${backendId}]: ${cleanAgentDiagnostic(line)}`),
    };
  }

  /** Every backend with what detection found on this host. */
  async list({ locale, refresh = false, cwd = process.cwd(), only } = {}) {
    if (only !== undefined && (!Array.isArray(only) || only.some(id => typeof id !== 'string' || !id || id.length > 128))) {
      throw new AgentError('bad-request', 'only must be an array of backend ids');
    }
    const { module, backends } = await this.#backends();
    const rows = await Promise.all([...backends.values()].map(async backend => {
      const host = this.#host(backend.id, cwd, locale);
      const cached = this.#detected.get(backend.id);
      const selected = only === undefined || only.includes(backend.id);
      let detection = cached?.detection;
      if (selected && (detection === undefined || refresh || cached.cwd !== cwd || cached.locale !== host.locale()
        || Date.now() - cached.at >= DETECT_TTL_MS)) {
        detection = await this.#detect(backend, host);
        this.#detected.set(backend.id, { at: Date.now(), cwd, locale: host.locale(), detection });
      }
      const install = detection?.installed === false && installationOf(backend.id, module);
      const apiKey = API_KEY_BACKENDS.has(backend.id) ? activeApiKey(this.#dataDir(backend.id), backend.id) : undefined;
      return {
        id: backend.id,
        label: backend.descriptor.label,
        kind: kindOf(backend.id),
        ...(backend.id.startsWith('acp:custom-') ? { custom: true } : {}),
        ...(detection ?? { unknown: true }),
        // Claude's in-session login needs a browser callback on the host and pi's a terminal,
        // which the App cannot give: it signs them in on the host (login.js).
        ...(backend.id === 'claude' || backend.id === 'acp:pi' ? { loginInSession: false } : {}),
        ...(install ? { install: { kind: install.kind, version: install.version } } : {}),
        // What new sessions run on instead of the account sign-in.
        ...(apiKey ? { apiKey } : {}),
        // ACP detection may clear its catalog while another list uses the previous result.
        resumable: kindOf(backend.id) === 'acp' ? detection?.installed === true : backend.catalog !== undefined,
      };
    }));
    return rows;
  }

  #detect(backend, host) {
    if (this.#disposed) throw new AgentError('disposed', 'agent hub is closed');
    const detecting = backend.detect(host).catch(() => ({ installed: false }))
      .finally(() => this.#detecting.delete(detecting));
    this.#detecting.add(detecting);
    return withTimeout(
      detecting,
      this.#phone && kindOf(backend.id) === 'acp' ? PHONE_ACP_DETECT_TIMEOUT_MS : DETECT_TIMEOUT_MS,
      { installed: false, hint: 'detection timed out' },
    );
  }

  /** Configuration queries never probe the configured commands. */
  async customAgents() { return (await this.#custom.list()).map(customAgentRow); }

  async addCustomAgent(raw) {
    const { module, backends } = await this.#backends();
    const spec = await this.#custom.add(raw);
    const backend = module.createAcpBackend(spec);
    backends.set(backend.id, backend);
    return customAgentRow(spec);
  }

  async removeCustomAgent(id) {
    const { backends } = await this.#backends();
    await this.#custom.remove(id);
    backends.delete(id);
    this.#detected.delete(id);
    this.#catalogs.delete(id);
  }

  /** The supported backend's host-managed keys (api-keys.js). */
  async apiKeys(backendId) {
    return listApiKeys((await this.#backends()).module, backendId, this.#dataDir(backendId), this.#debug);
  }

  async saveApiKey(backendId, raw) {
    return this.#changeApiKeys(backendId, (module, dir) => saveApiKey(module, backendId, dir, raw, this.#debug));
  }

  /** `id` null clears the host-managed key override. */
  async useApiKey(backendId, id) {
    return this.#changeApiKeys(backendId, (module, dir) => useApiKey(module, backendId, dir, id, this.#debug));
  }

  async removeApiKey(backendId, id) {
    return this.#changeApiKeys(backendId, (module, dir) => removeApiKey(module, backendId, dir, id, this.#debug));
  }

  async #changeApiKeys(backendId, change) {
    const result = change((await this.#backends()).module, this.#dataDir(backendId));
    // Detection read the route this change replaced.
    this.#detected.delete(backendId);
    this.#catalogs.delete(backendId);
    return result;
  }

  /** Model channels (channels.js) and the agents they can go to, as detection last saw them; nothing is started. */
  async channels() {
    return this.#channelOp(async (channels, backends) => ({
      channels: await channels.list(),
      targets: CHANNEL_TARGETS.map(id => {
        const detection = this.#detected.get(id)?.detection;
        return {
          backend: id, label: backends.get(id).descriptor.label, installed: detection?.installed ?? this.#login.installed(id),
          mode: id === 'acp:pi' ? 'many' : 'one', account: detection?.auth ?? 'unknown',
        };
      }),
    }));
  }

  saveChannel(raw) { return this.#changeChannels(channels => channels.save(raw)); }

  useChannel(id, backendId, on) { return this.#changeChannels(channels => channels.use(id, backendId, on)); }

  removeChannel(id) { return this.#changeChannels(channels => channels.remove(id)); }

  channelDsh(id, route) { return this.#channelOp(channels => channels.dsh(id, route)); }

  /** The models a service lists for an address and key; the request is not queued behind channel changes. */
  async channelModels(raw) {
    return { models: await listChannelModels(await this.#channelOp(channels => channels.modelSource(raw))) };
  }

  #channelOp(run) {
    const op = this.#channelOps.then(async () => {
      const { module, backends } = await this.#backends();
      this.#channels ??= new ModelChannels({
        module, file: join(this.#dataRoot, 'model-channels.json'), dirOf: id => this.#dataDir(id), debug: this.#debug, login: this.#login,
      });
      return run(this.#channels, backends);
    });
    this.#channelOps = op.catch(() => {});
    return op;
  }

  /** Detection read the routes a change may replace. */
  async #changeChannels(run) {
    try { return await this.#channelOp(run); }
    finally {
      for (const id of CHANNEL_TARGETS) {
        this.#detected.delete(id);
        this.#catalogs.delete(id);
      }
    }
  }

  /** Each backend owns one install job; joining callers share only that job's progress. */
  async install(backendId, onProgress) {
    const { module, backends } = await this.#backends();
    const backend = backends.get(backendId);
    if (!backend || !installationOf(backendId, module)) throw new AgentError('unsupported', `${backendId} has nothing to install`);
    if (this.#disposed) throw new AgentError('disposed', 'agent hub is closed');
    let job = this.#installing.get(backendId);
    if (!job) {
      job = { listeners: new Set(), progress: undefined };
      this.#installing.set(backendId, job);
      job.promise = this.#installBackend(backend, module, job).finally(() => {
        this.#detected.delete(backendId);
        this.#catalogs.delete(backendId);
        this.#installing.delete(backendId);
      });
    }
    if (onProgress) {
      job.listeners.add(onProgress);
      if (job.progress) onProgress(job.progress);
    }
    try { return await job.promise; }
    finally { job.listeners.delete(onProgress); }
  }

  async #installBackend(backend, module, job) {
    const result = await installAgent(backend.id, module, this.#dataRoot, {
      signal: this.#stopInstall.signal,
      verify: () => this.#detect(backend, this.#host(backend.id, process.cwd())),
      onProgress: progress => {
        if (progress.stage === 'output') this.#logger?.debug?.(`agents[${backend.id}] install: ${progress.text}`);
        job.progress = progress;
        for (const listener of job.listeners) listener(progress);
      },
    });
    if (result.ok && !this.#disposed && backend.id === 'claude') useInstalledClaudeSdk(module, this.#dataRoot);
    return result;
  }

  /** A saved session's recent history read from disk: no agent starts and nothing here is kept. */
  async preview(backendId, sessionId, { cwd, limit } = {}) {
    const backend = (await this.#backends()).backends.get(backendId);
    if (this.#disposed) throw new AgentError('disposed', 'agent hub is closed');
    if (backend === undefined) throw new AgentError('unknown-backend', `unknown backend ${backendId}`);
    if (backend.catalog?.preview === undefined) throw new AgentError('unsupported', `${backendId} cannot preview a saved session`);
    const preview = await backend.catalog.preview(sessionId, { cwd, limit });
    // null survives JSON; a session the backend cannot read is not an empty one.
    if (preview === undefined) return null;
    return {
      events: preview.events.map(event => (IMAGE_EVENTS.has(event.type) && event.images?.length ? { ...event, images: event.images.map(imageOf) } : event)),
      hasEarlier: preview.hasEarlier,
    };
  }

  /** The backend's own session catalog (resume picker), when it has one. */
  async sessions(backendId, { cwd, locale, cached = false, onRefresh, signal } = {}) {
    const backend = (await this.#backends()).backends.get(backendId);
    if (this.#disposed) throw new AgentError('disposed', 'agent hub is closed');
    if (backend === undefined) throw new AgentError('unknown-backend', `unknown backend ${backendId}`);
    const scope = cwd || null;
    let scopes = this.#catalogs.get(backendId);
    // Detection can temporarily clear the catalog without invalidating its successful rows.
    if (backend.catalog === undefined) return cached ? (scopes?.get(scope)?.rows ?? []) : [];
    if (!scopes) this.#catalogs.set(backendId, scopes = new Map());
    let entry = scopes.get(scope);
    if (!entry) scopes.set(scope, entry = { sequence: 0, committed: 0 });
    const current = () => this.#catalogs.get(backendId) === scopes;
    const query = async () => {
      const sequence = ++entry.sequence;
      const query = backend.catalog.list(cwd ? { cwd } : { allProjects: true });
      const querying = query.catch(() => {}).finally(() => this.#querying.delete(querying));
      this.#querying.add(querying);
      const rows = (await query).map(row => ({
        id: row.id,
        title: row.title?.text ?? '',
        cwd: row.cwd,
        createdAt: row.createdAt,
        updatedAt: row.updatedAt,
        model: row.model,
      }));
      if (current() && sequence > entry.committed) {
        entry.rows = rows;
        entry.committed = sequence;
      }
      return rows;
    };
    if (!cached) return query();
    const rows = entry.rows;
    let refresh = entry.refresh;
    if (!refresh) {
      refresh = { listeners: new Map() };
      entry.refresh = refresh;
      refresh.promise = query().then(result => {
        // A reentrant request starts a new refresh after this one has finished.
        if (entry.refresh === refresh) entry.refresh = undefined;
        if (current()) for (const receive of refresh.listeners.values()) receive(entry.rows);
        return result;
      }).finally(() => {
        if (entry.refresh === refresh) entry.refresh = undefined;
        for (const stop of refresh.listeners.keys()) stop();
      });
      // A hit has already returned; its background failure must remain observed.
      refresh.promise.catch(() => {});
    }
    if (rows === undefined) return refresh.promise;
    if (onRefresh && !signal?.aborted) {
      const stop = () => {
        refresh.listeners.delete(stop);
        signal?.removeEventListener('abort', stop);
      };
      refresh.listeners.set(stop, onRefresh);
      signal?.addEventListener('abort', stop, { once: true });
    }
    return rows;
  }

  /** Open a session (or find the live one) and return its key; attach to receive its events. */
  start(options) {
    // One start at a time: the capacity check, open and publish cannot interleave.
    const opening = this.#opening.then(() => this.#start(options));
    this.#opening = opening.catch(() => {});
    return opening;
  }

  async #start({ backendId, target, locale }) {
    // Removing a registration only prevents future processes, not reattachment.
    const requestedKey = target.kind === 'resume' ? `${backendId}/${target.sessionId}` : undefined;
    if (this.#live.has(requestedKey)) return requestedKey;
    await this.settings();
    const backend = (await this.#backends()).backends.get(backendId);
    if (backend === undefined) throw new AgentError('unknown-backend', `unknown backend ${backendId}`);
    // A closing process keeps its slot until its dispose resolves.
    for (;;) {
      if (this.#closing.size > 0) {
        await Promise.all(this.#closing);
        continue;
      }
      if (this.#live.size < this.#maxLive) break;
      const victim = [...this.#live.values()].filter(live => this.#idle(live)).sort((a, b) => a.lastActive - b.lastActive)[0];
      if (victim === undefined) throw new AgentError('too-many-sessions', `at most ${this.#maxLive} agent sessions can run on this host at once`);
      await this.close(victim.key);
    }
    if (this.#disposed) throw new AgentError('disposed', 'agent hub is closed');
    const cwd = target.kind === 'create' ? target.cwd : target.cwd ?? process.cwd();
    const mcpKey = this.#mcpKeys.get(requestedKey) ?? randomUUID();
    const session = await backend.open(target, this.#host(backendId, cwd, locale, await this.#mcpServers?.(cwd, mcpKey)));
    const key = `${backendId}/${session.ref.sessionId}`;
    if (this.#live.has(key)) {
      // The backend resolved the target to a session that is already live.
      await session.dispose().catch(() => {});
      return key;
    }
    const startedAt = Date.now();
    const live = {
      key, backendId, session, log: [], images: new Map(), submissions: new Map(), clients: new Set(), lastActive: startedAt, startedAt,
      staged: new StagedImages(), inputImages: new Map(), cost: new SessionCost(),
      instructionPaths: new Set(),
      queue: [], // ACP only: inputs waiting for the turn to end, oldest first ({input, staged, sent})
      model: null, title: null,
      instanceId: randomUUID(), turnToken: 0, activeTurn: null, openTurns: new Map(), cancellation: undefined,
      tellsContext: false, contextReads: 0,
    };
    // Events that arrive while the history loads wait for it; their seq
    // orders and deduplicates them against the seed.
    let buffered = [];
    let history;
    try {
      live.unsubscribe = session.subscribe(batch => (buffered ? buffered.push(batch) : this.#receive(live, batch)));
      history = await session.history();
      if (this.#disposed) throw new AgentError('disposed', 'agent hub is closed');
    } catch (error) {
      live.unsubscribe?.();
      await session.dispose().catch(() => {});
      throw error;
    }
    // Publish only a complete seed, then the buffered events past it.
    const watermark = history.reduce((max, event) => (event.seq === undefined ? max : Math.max(max, event.seq)), -Infinity);
    this.#updateTurns(live, history);
    this.#updateMetadata(live, history);
    live.cost.accept(history);
    live.log = this.#withContext(live, history).map(event => this.#relay(live, event));
    this.#live.set(key, live);
    this.#mcpKeys.set(key, mcpKey);
    for (const batch of buffered) {
      const fresh = batch.filter(event => event.seq === undefined || event.seq > watermark);
      if (fresh.length) this.#receive(live, fresh);
    }
    buffered = null;
    this.#readContext(live);
    if (this.#idleMs === 0) this.#reap();
    return key;
  }

  /** Attach to a live session: its log so far, then every later batch. */
  attach(key, listener) {
    const live = this.#require(key);
    live.clients.add(listener);
    live.lastActive = Date.now();
    return {
      key, events: [...live.log], submissions: [...live.submissions.values()].map(entry => entry.receipt),
      ...this.#describe(live), detach: () => {
        live.clients.delete(listener);
        live.lastActive = Date.now();
        if (this.#idleMs === 0) this.#reap();
      },
    };
  }

  // Capabilities can outlive their session. Fence the actual synchronous
  // attachment, after the caller resumes from discovery.
  async prepareAttachment(key) {
    const live = this.#require(key);
    const capabilities = await this.capabilities(key);
    return listener => {
      if (this.#live.get(key) !== live) throw new AgentError('not-live', 'this session is no longer running on the host');
      return { ...this.attach(key, listener), capabilities };
    };
  }

  async capabilities(key) {
    const { capabilities } = this.#require(key).session;
    return {
      ...Object.fromEntries(FLAGS.map(name => [name, capabilities[name] !== undefined])),
      ...Object.fromEntries(Object.entries(METHODS).map(([flag, [name, method]]) => [flag, typeof capabilities[name]?.[method] === 'function'])),
      // Input sent while a turn runs waits for it: Claude and Codex queue it themselves, ACP in this hub.
      queues: true,
      images: imageLimits(capabilities.images?.limits),
      models: capabilities.models === undefined ? null : {
        current: capabilities.models.current().model,
        options: await capabilities.models.list().catch(() => []),
      },
      modes: capabilities.modes === undefined ? null : { current: capabilities.modes.current(), options: capabilities.modes.list() },
      effort: capabilities.effort === undefined ? null : { current: capabilities.effort.current() ?? null, levels: capabilities.effort.levels().map(levelOf) },
      commands: await commandsOf(capabilities),
      auth: capabilities.auth === undefined ? null : { login: typeof capabilities.auth.login === 'function' },
    };
  }

  /** A remembered image of a live session (see the header). */
  image(key, id) {
    const ref = this.#require(key).images.get(id);
    if (ref === undefined) throw new AgentError('not-found', 'no such image in this session');
    return ref;
  }

  /** Live sessions, newest activity first. */
  liveSessions() {
    return [...this.#live.values()]
      .sort((a, b) => b.lastActive - a.lastActive)
      .map(live => ({ key: live.key, ...this.#describe(live),
        lastActive: live.lastActive, clients: live.clients.size, startedAt: live.startedAt }));
  }

  async settings(update) {
    const settings = await this.#settings.update(update);
    this.#idleMs = settings.idleMinutes * 60_000;
    this.#maxLive = settings.maxLive;
    if (this.#idleMs === 0) this.#reap();
    return { ...settings, phone: this.#phone };
  }

  async submit(key, input, placement = 'turn') {
    const live = this.#require(key);
    live.lastActive = Date.now();
    const fingerprint = createHash('sha256').update(JSON.stringify([placement, input.text, input.images])).digest('hex');
    const previous = live.submissions.get(input.clientMessageId);
    if (previous) {
      if (previous.fingerprint !== fingerprint) throw new AgentError('input-id-conflict', 'clientMessageId already belongs to a different input');
      return previous.promise;
    }
    // A malformed or oversized image is refused before the id is taken.
    const images = input.images === undefined ? [] : decodeImages(input.images, live.session.capabilities.images?.limits);
    const entry = { fingerprint };
    const record = (state, detail = {}) => {
      entry.receipt = { type: 'input.delivery', clientMessageId: input.clientMessageId, placement, state, time: Date.now(), ...detail };
      this.#publish(live, [entry.receipt]);
    };
    // Reserve the id before staging or invoking the backend, including synchronous callbacks.
    // Keep it for this live session even after the replay log is trimmed.
    entry.promise = Promise.resolve().then(() => this.#deliver(live, input, images, placement)).then(result => {
      record(result.accepted ? 'accepted' : 'refused', { result });
      return result;
    }, error => {
      const failure = new AgentError('submission-unknown', String(error?.message ?? error));
      record('unknown', { error: { code: failure.code, message: failure.message } });
      throw failure;
    });
    live.submissions.set(input.clientMessageId, entry);
    record('received');
    return entry.promise;
  }

  /** Stage the images, then hand the input to the backend unless the session closed or a cancel fences it. */
  async #deliver(live, input, images, placement) {
    const refuse = async (reason, staged) => {
      await staged?.release();
      return { accepted: false, dropped: true, reason };
    };
    let staged;
    try {
      if (images.length > 0) staged = await live.staged.stage(images);
    } catch (error) {
      return refuse(String(error?.message ?? error));
    }
    if (this.#live.get(live.key) !== live) return refuse('this session is no longer running on the host', staged);
    if (live.cancellation) return refuse('a cancellation is still unsettled for this session', staged);
    if (kindOf(live.backendId) === 'acp' && (placement === 'followup' || placement === 'steer')) {
      if (live.queue.length > 0 || live.session.status !== 'idle') {
        if (live.queue.length >= MAX_QUEUED) return refuse('too many messages are already waiting for this turn', staged);
        live.queue.push({ input, staged, sent: false });
        this.#publish(live, [this.#pending(live)]);
        return { accepted: true };
      }
      // ACP has no steering: with no turn left to join, it is the next turn.
      placement = 'followup';
    }
    return this.#send(live, input, staged, placement);
  }

  /** Hand one input to the backend; a definite refusal frees its staged images. */
  async #send(live, input, staged, placement) {
    if (staged) live.inputImages.set(input.clientMessageId, staged.refs);
    const result = await live.session.submit({ text: input.text, clientMessageId: input.clientMessageId,
      ...(staged ? { images: staged.refs } : {}) }, placement);
    if (result.accepted === false && result.dropped !== true) {
      throw new Error(result.reason ?? 'the backend did not confirm input delivery');
    }
    // Only a definite refusal frees the files now: a queued input may read them
    // later, and an exception does not prove the backend never took them.
    if (staged && result.accepted === false) {
      live.inputImages.delete(input.clientMessageId);
      await staged.release();
    }
    return result;
  }

  /** The queue as the native backends announce theirs: what still waits, and what just left it. */
  #pending(live, change = {}) {
    return { type: 'pending.changed', items: live.queue.map(({ input }) => ({ id: input.clientMessageId, text: input.text, placement: 'followup' })), ...change };
  }

  /** Once the session is idle and no cancellation is unsettled, the oldest waiting input runs as a turn. */
  #drain(live) {
    const next = live.queue[0];
    if (next === undefined || next.sent || live.cancellation || live.session.status !== 'idle' || this.#live.get(live.key) !== live) return;
    next.sent = true;
    const id = next.input.clientMessageId;
    // It stays queued until its user.message is published (#receive claims it).
    const leave = change => {
      const index = live.queue.indexOf(next);
      if (index === -1) return;
      live.queue.splice(index, 1);
      this.#publish(live, [this.#pending(live, change)]);
    };
    // Like the native queues: a refusal proves it never ran, so the client keeps
    // it (dropped); an unknown delivery is not held for sending again (discarded).
    this.#send(live, next.input, next.staged, 'turn').then(
      result => { if (!result.accepted) leave({ dropped: [id] }); },
      () => leave({ discarded: [id] }),
    ).finally(() => this.#drain(live));
  }

  /** An interrupt drops the queue with the turn (Codex does the same); one already sent is the backend's now. */
  #discardQueue(live) {
    const discarded = live.queue.filter(item => !item.sent);
    if (discarded.length === 0) return;
    live.queue = live.queue.filter(item => item.sent);
    // A failed removal leaves the files to the session's own cleanup at close.
    for (const { staged } of discarded) staged?.release().catch(() => {});
    this.#publish(live, [this.#pending(live, { discarded: discarded.map(({ input }) => input.clientMessageId) })]);
  }

  /** Structured facts from the retained log for another backend (docs/design/bridge-contract.md). */
  handoff(key) {
    const live = this.#require(key);
    return createHandoff(live.log, { key, backendId: live.backendId, sessionId: live.session.ref.sessionId });
  }

  submission(key, clientMessageId) {
    return this.#require(key).submissions.get(clientMessageId)?.receipt ?? null;
  }

  cancel(key, cause = 'user', target) {
    const live = this.#require(key);
    if (!target && (live.activeTurn || ['running', 'requires-action'].includes(live.session.status))) {
      throw new AgentError('cancel-target-required', 'cancel needs the instanceId and turnToken of the turn it stops');
    }
    const current = this.#targets(live, target);
    if (cause === 'interrupt') this.#discardQueue(live);
    if (current && live.cancellation) {
      const previous = live.cancellation;
      if (previous.target.turnToken !== target.turnToken) throw new AgentError('cancel-pending', 'a previous cancellation is still unsettled');
      if (previous.cause !== cause) throw new AgentError('cancel-conflict', 'this turn is already being cancelled with another cause');
      return previous.promise;
    }
    const record = {
      cancelId: randomUUID(), target: target ?? null, cause, ended: false,
      turn: current ? live.activeTurn.turn : undefined,
      turnState: current ? live.openTurns.get(live.activeTurn.turn) : undefined,
    };
    const request = { type: 'turn.cancel.request', cancelId: record.cancelId, target: record.target, cause, turn: record.turn, time: Date.now() };
    if (!current) {
      this.#publish(live, [request]);
      return Promise.resolve(this.#finishCancel(live, record, { outcome: 'skipped', reason: 'target-no-longer-active' }));
    }
    // Fence before notifying anyone; the turn may still end before the backend call.
    record.promise = Promise.resolve().then(async () => {
      if (!this.#targets(live, record.target)) return this.#finishCancel(live, record, { outcome: 'skipped', reason: 'target-no-longer-active' });
      const receipt = await live.session.cancel(cause).catch(() => (
        { outcome: 'unknown', error: { code: 'cancel-result-unknown', message: 'the backend did not return a cancellation receipt' } }));
      // A user stop keeps what waits in the hub's queue: it runs next, as Claude and Codex run theirs.
      const waiting = live.queue.filter(item => !item.sent).map(({ input }) => input.clientMessageId);
      return this.#finishCancel(live, record, waiting.length === 0 ? receipt : { ...receipt, stillQueued: [...(receipt.stillQueued ?? []), ...waiting] });
    });
    live.cancellation = record;
    this.#publish(live, [request]);
    return record.promise;
  }

  respondPermission(key, requestId, decision) {
    this.#capability(key, 'permissions', 'has no permission prompts').respond(requestId, decision);
  }

  answerQuestion(key, requestId, answers) {
    const questions = this.#capability(key, 'questions', 'has no questions');
    if (answers === null) questions.cancel(requestId);
    else questions.respond(requestId, answers);
  }

  async setModel(key, model) {
    return this.#capability(key, 'models', 'cannot switch models').set({ model });
  }

  async setMode(key, mode) {
    await this.#capability(key, 'modes', 'has no modes').set(mode);
  }

  async setEffort(key, effort) {
    return this.#capability(key, 'effort', 'has no effort levels').set(effort);
  }

  async compact(key) {
    await this.#capability(key, 'compact', 'cannot compact').run();
  }

  async init(key) {
    await this.#capability(key, 'init', 'cannot initialize project instructions').run();
  }

  /** `full` adds what the summary leaves out (Claude: prompt sections, files, skills, tools). */
  async contextUsage(key, detail = 'summary') {
    return this.#capability(key, 'context', 'does not report context usage').usage(detail);
  }

  /** `set` (with an objective and optional token budget), `pause`, `resume` or `clear`; the goal comes back as goal events. */
  async goal(key, action, objective, tokenBudget) {
    const goals = this.#capability(key, 'goals', 'has no goal');
    if (action === 'set') await goals.set(objective, tokenBudget === undefined ? undefined : { tokenBudget });
    else await goals[action]();
  }

  async stopSubagent(key, agentId) {
    return this.#capability(key, 'subagents', 'has no subagents').interrupt(agentId);
  }

  /** A page of one subagent's own transcript (the newest without a window); its images join the session's. */
  async subagentHistory(key, agentId, window) {
    const live = this.#require(key);
    const page = await this.#method(key, 'subagents', 'history', 'cannot read a subagent transcript').history(agentId, window);
    return { ...page, events: page.events.map(event => this.#relay(live, event)) };
  }

  async reconnectMcp(key, server) {
    await this.#method(key, 'mcp', 'reconnect', 'cannot reconnect MCP servers').reconnect(server);
  }

  async toggleMcp(key, server, enabled) {
    await this.#method(key, 'mcp', 'toggle', 'cannot turn MCP servers on or off').toggle(server, enabled);
  }

  /** The new title comes back as a session.title event. */
  async rename(key, title) {
    await this.#capability(key, 'rename', 'cannot be renamed').rename(title);
  }

  async stopTask(key, taskId) {
    return this.#capability(key, 'tasks', 'has no background tasks').stop(taskId);
  }

  async taskOutput(key, taskId) {
    return (await this.#capability(key, 'tasks', 'has no background tasks').readOutput?.(taskId)) ?? null;
  }

  async account(key) {
    return this.#capability(key, 'account', 'does not report its account').info();
  }

  async commands(key) {
    return commandsOf(this.#require(key).session.capabilities);
  }

  /** The session's MCP servers, skills, subagents and instruction files, from dsh-TUI. */
  async inventory(key) {
    const live = this.#require(key);
    const result = await this.#vendor.inventory(live.session);
    if (this.#live.get(key) !== live) throw new AgentError('not-live', 'this session is no longer running on the host');
    // Completion order is publication order; failure leaves the last list intact.
    live.instructionPaths = new Set(result.instructionFiles.map(file => file.path));
    return result;
  }

  instructionFile(key, path) {
    this.#listedInstruction(key, path);
    return { path, text: readInstructionFile(path) };
  }

  saveInstructionFile(key, path, text) {
    this.#listedInstruction(key, path);
    writeInstructionFile(path, text);
    return { path };
  }

  /** A file from the App, into the session's folder (file-upload.js). */
  putFile(key, chunk) {
    const live = this.#require(key);
    return (live.uploads ??= new FileUploads(live.session.cwd)).put(chunk);
  }

  /** Only a path the live session's latest inventory listed, spelled exactly as listed. */
  #listedInstruction(key, path) {
    if (!this.#require(key).instructionPaths.has(path)) throw new AgentError('bad-request', 'path is not listed by this session inventory');
  }

  /** Sign-in state, or start the backend's own login flow (its prompts arrive as questions). */
  async auth(key, action) {
    const auth = this.#capability(key, 'auth', 'reports no sign-in state');
    const login = typeof auth.login === 'function';
    // Claude signs in through a browser callback on the host itself.
    const onHost = !login && this.#require(key).backendId === 'claude';
    if (action === 'status') return { ...await auth.status(), login, ...(onHost ? { command: 'claude login' } : {}) };
    if (onHost) throw new AgentError('login-required', 'run claude login on the host, then close and resume this session');
    if (!login) throw new AgentError('unsupported', 'this session has no login flow');
    await auth.login();
    return {};
  }

  /** Signs a backend's CLI in on this host, before any session (login.js). */
  authBackend(backend, action, loginId, force = false, code = undefined, provider = undefined, type = undefined) {
    if (this.#disposed) throw new AgentError('disposed', 'agent hub is closed');
    return this.#login.auth(backend, action, loginId, force, code, provider, type);
  }

  async close(key) {
    const live = this.#live.get(key);
    if (live === undefined) return;
    this.#live.delete(key);
    live.unsubscribe?.();
    const closing = this.#retire(live, true);
    for (const client of live.clients) client({ op: 'closed', key, reason: 'closed' });
    await closing;
  }

  async closeAll(backendId) {
    const lives = [...this.#live.values()]
      .filter(live => backendId === undefined || live.backendId === backendId);
    await Promise.all(lives.map(async live => {
      await this.close(live.key);
      // Another close notification can retire this instance before its turn here.
      await live.closing;
    }));
    return { closed: lives.length };
  }

  async dispose() {
    this.#disposed = true;
    this.#catalogs.clear();
    clearInterval(this.#reaper);
    this.#stopInstall.abort();
    await Promise.all([this.#opening, this.#channelOps, this.#settings.pending, ...this.#detecting, ...this.#querying, ...[...this.#installing.values()].map(job => job.promise.catch(() => {})), this.#login.dispose(), ...[...this.#live.keys()].map(key => this.close(key))]);
    await Promise.all(this.#closing);
    await Promise.all([...this.#uncleaned].map(staged => staged.dispose()));
    const loaded = await this.#module?.catch(() => undefined);
    await loaded?.module.closeAllCodexHubs?.();
  }

  #describe(live) {
    return {
      backendId: live.backendId,
      sessionId: live.session.ref.sessionId,
      instanceId: live.instanceId,
      activeTurn: live.activeTurn,
      cost: live.cost.snapshot(),
      cwd: live.session.cwd,
      status: live.session.status,
      model: live.model,
      title: live.title,
    };
  }

  #receive(live, batch) {
    if (this.#live.get(live.key) !== live) return;
    this.#updateTurns(live, batch);
    this.#updateMetadata(live, batch);
    live.cost.accept(batch);
    const sent = live.queue[0]?.sent ? live.queue[0].input.clientMessageId : undefined;
    if (sent !== undefined && batch.some(event => event.type === 'user.message' && event.id === sent)) {
      // Claimed as its user row appears, as Claude claims an input when it starts.
      live.queue.shift();
      batch = batch.flatMap(event => (event.type === 'user.message' && event.id === sent ? [this.#pending(live, { claimed: [sent] }), event] : [event]));
    }
    if (live.session.status === 'disposed' && live.queue.length > 0) {
      // The agent is gone: nothing waiting ever ran, so the client keeps it.
      const dropped = live.queue.map(({ input }) => input.clientMessageId);
      live.queue = [];
      batch = [...batch, this.#pending(live, { dropped })];
    }
    this.#publish(live, this.#withContext(live, batch));
    if (batch.some(event => CONTEXT_MOVES.has(event.type))) this.#readContext(live);
    this.#drain(live);
    if (live.session.status === 'disposed' && this.#live.get(live.key) === live) {
      this.#live.delete(live.key);
      void this.#retire(live, false);
      live.unsubscribe?.();
      for (const client of live.clients) client({ op: 'closed', key: live.key, reason: 'ended' });
    }
  }

  /**
   * Claude reports what each response used, never the context as such: every
   * response of the main thread is followed by how full it left the context.
   * A backend that sends `context.usage` itself is left alone.
   */
  #withContext(live, batch) {
    return batch.flatMap(event => {
      if (event.type === 'context.usage') live.tellsContext = true;
      if (live.tellsContext || event.type !== 'assistant.message' || event.parentCallId !== undefined || !event.usage) return [event];
      const { input = 0, output = 0, cacheRead = 0, cacheWrite = 0 } = event.usage;
      const used = input + output + cacheRead + cacheWrite;
      if (used === 0) return [event];
      live.contextReads += 1; // a read asked before this response is older than it
      return [event, { type: 'context.usage', used }];
    });
  }

  /** Ask the backend for its own count and window size, for clients that only listen. */
  #readContext(live) {
    const context = live.session.capabilities?.context;
    if (!context || live.tellsContext || live.session.status === 'disposed') return;
    const read = ++live.contextReads;
    Promise.resolve().then(() => context.usage('summary')).then(({ used, max }) => {
      if (live.tellsContext || !(max > 0)) return;
      this.#publish(live, [read === live.contextReads ? { type: 'context.usage', used, max } : { type: 'context.capacity', contextWindow: max }]);
    }).catch(error => this.#logger?.debug?.(`agents: context usage failed (${error?.message ?? error})`));
  }

  /** A session leaving #live keeps its process slot until its backend and staged images are gone. */
  #retire(live, disposeBackend) {
    const closing = (async () => {
      if (disposeBackend) await live.session.dispose().catch(() => {});
      await live.staged.dispose().catch(error => {
        this.#logger?.warn?.(`agents: image cleanup failed (${error?.code ?? error})`);
        this.#uncleaned.add(live.staged);
      });
      live.uploads?.dispose();
    })().finally(() => this.#closing.delete(closing));
    live.closing = closing;
    this.#closing.add(closing);
    return closing;
  }

  /** Log events and push them, with the session's current turn, to its clients. */
  #publish(live, batch) {
    if (this.#live.get(live.key) !== live) return;
    live.lastActive = Date.now();
    const events = batch.map(event => this.#relay(live, event));
    for (const event of events) {
      if (event.type === 'assistant.attempt.end') {
        live.log = live.log.filter(e => !(e.type === 'assistant.delta' && e.attemptId === event.attemptId));
      } else if (event.type === 'tool.result') {
        live.log = live.log.filter(e => !(e.type === 'tool.output' && e.callId === event.callId && e.parentCallId === event.parentCallId));
      } else if (event.type === 'context.usage') {
        live.log = live.log.filter(e => e.type !== 'context.usage');
      }
      live.log.push(event);
    }
    if (live.log.length > MAX_LOG) live.log.splice(0, live.log.length - MAX_LOG);
    const message = { op: 'events', key: live.key, instanceId: live.instanceId, activeTurn: live.activeTurn, cost: live.cost.snapshot(), events };
    for (const client of live.clients) {
      if (this.#live.get(live.key) !== live) break;
      client(message);
    }
    // Prompt preparation may restore idle without a backend event; receipts observe it too.
    if (this.#idleMs === 0 && live.session.status === 'idle') this.#reap();
  }

  #updateMetadata(live, batch) {
    for (const event of batch) {
      if ((event.type === 'session.ready' || event.type === 'model.changed') && event.model !== undefined) live.model = event.model;
      if ((event.type === 'session.ready' || event.type === 'session.title') && event.title !== undefined) live.title = event.title;
    }
  }

  #updateTurns(live, batch) {
    for (const event of batch) {
      if (event.type === 'turn.start') {
        const previous = live.openTurns.get(event.turn);
        if (previous) previous.ambiguous = true;
        live.activeTurn = { turn: event.turn, turnToken: ++live.turnToken };
        live.openTurns.set(event.turn, { turnToken: live.turnToken, ambiguous: previous !== undefined });
      } else if (event.type === 'turn.end') {
        const ended = live.openTurns.get(event.turn);
        // An ambiguous number stays open: no later end can say which start it closes.
        if (!ended || ended.ambiguous) continue;
        live.openTurns.delete(event.turn);
        if (live.activeTurn?.turnToken === ended.turnToken) live.activeTurn = null;
        const cancellation = live.cancellation;
        if (cancellation?.target.turnToken === ended.turnToken && !cancellation.turnState?.ambiguous) {
          cancellation.ended = true;
          if (cancellation.receipt?.outcome === 'confirmed') live.cancellation = undefined;
        }
      }
    }
  }

  #targets(live, target) {
    return this.#live.get(live.key) === live && target?.instanceId === live.instanceId && target.turnToken === live.activeTurn?.turnToken;
  }

  #finishCancel(live, record, receipt) {
    const result = { ...receipt, cancelId: record.cancelId, target: record.target };
    record.receipt = result;
    const settled = result.outcome === 'skipped' || (result.outcome === 'confirmed' && record.ended && !record.turnState?.ambiguous);
    if (live.cancellation === record && settled) live.cancellation = undefined;
    this.#publish(live, [{ ...result, type: 'turn.cancel.receipt', time: Date.now() }]);
    this.#drain(live);
    return result;
  }

  /** The event as JSON can carry it: image refs become descriptors, the refs are remembered. */
  #relay(live, event) {
    let images = event.images;
    if (event.type === 'user.message' && live.inputImages.has(event.id)) {
      // An echo without images (ACP) still shows the ones its input carried.
      if (!images?.length) images = live.inputImages.get(event.id);
      live.inputImages.delete(event.id);
    }
    if (!IMAGE_EVENTS.has(event.type) || !images?.length) return event;
    return {
      ...event,
      images: images.map(ref => {
        live.images.delete(ref.id);
        live.images.set(ref.id, ref);
        if (live.images.size > MAX_IMAGES) live.images.delete(live.images.keys().next().value);
        return imageOf(ref);
      }),
    };
  }

  #require(key) {
    const live = this.#live.get(key);
    if (live === undefined) throw new AgentError('not-live', 'this session is no longer running on the host');
    return live;
  }

  #capability(key, name, lacks) {
    const capability = this.#require(key).session.capabilities[name];
    if (capability === undefined) throw new AgentError('unsupported', `this session ${lacks}`);
    return capability;
  }

  #method(key, name, method, lacks) {
    const capability = this.#require(key).session.capabilities[name];
    if (typeof capability?.[method] !== 'function') throw new AgentError('unsupported', `this session ${lacks}`);
    return capability;
  }

  #idle(live) {
    // Input still waiting in the hub's queue is work to do, not an idle session.
    return live.clients.size === 0 && live.queue.length === 0 && (live.session.status === 'idle' || live.session.status === 'disposed');
  }

  #reap() {
    const cutoff = Date.now() - this.#idleMs;
    for (const live of this.#live.values()) if (this.#idle(live) && (this.#idleMs === 0 || live.lastActive < cutoff)) void this.close(live.key);
  }
}
