// dsh-go-bridge, host half (docs/design/plugin-seams.md §5.2, §9.2).
//
//   GET  /dsh-go/v1/inventory   wire format v1: release, packages with browser halves, the last
//                               slot occupancy report and `routeGuard`, measured on every
//                               read (see probeGuard)
//   POST /dsh-go/v1/occupancy   the browser half reports the live slot composition of its page
//   GET  /dsh-go/v1/capabilities protocol major and implemented route families (not permissions)
//
//   /dsh-go/v1/{contributions,views,invoke,assets} + WS /dsh-go/v1/stream
//                               native plugin protocol v1 (docs/design/native-plugins-protocol.md),
//                               backed by the `dshGo` service plugins get with ctx.inject(['dshGo'])
//
// Private bridge routes require the owner admitted by WebServer. Older hosts use
// Connection's Host/Origin and credential check; without the dsh-app route guard,
// the bridge also guards registered routes unless `guardRoutes: false`.
//
// Zero dependencies: the dsh-app runtime loads this file by absolute path, where no
// @deepseek-ai package resolves.
import { existsSync, mkdirSync, readFileSync, renameSync, writeFileSync } from "node:fs";
import { homedir } from "node:os";
import { join } from "node:path";
import { STATUS_CODES, get as httpGet } from "node:http";
import { get as httpsGet } from "node:https";
import { injectPromiseWithResolvers } from "./web-promise.js";
import { injectArrayCopies } from "./web-array.js";
import { requestAdmission } from "./companion/request-admission.js";
import { createUsage } from "./usage.js";
import { createPromptEnhanceRoutes } from "./prompt-enhance/routes.js";
import { createCompanionScreenLines } from "./companion/screen-lines.js";
import { createCompanionPromptContext, FULL_PRESET } from './companion/prompt-context.js';
import { mountCompanionPhoneOwnership } from './companion/phone-ownership.js';
import { createCompanionStore } from "./companion/store.js";
import { createRecallCoordinator } from "./companion/recall.js";
import { createRecallContexts } from "./companion/recall-context.js";
import { createCompanionSignals } from "./companion/signals.js";
import { NativeCore } from "./native/core.js";
import { effectiveLimits } from "./native/limits.js";
import { STREAM_PATH, createNativeRoutes } from "./native/routes.js";
import { EXEC_HOST_CHANNEL_PATH } from './exec-hosts/channel.js';
import { createExecHostRoutes } from './exec-hosts/routes.js';
import { AGENTS_CHANNEL_PATH, AGENTS_ROOT, createAgentRoutes } from './agents/routes.js';
import { mountAgentHost } from './agents/remote.js';
import { mountHostTerminals } from './terminals/mount.js';
import { createDshAsk } from './agents/dsh-ask.js';

export const name = "dsh-go-bridge";

const PREFIX = "/dsh-go";
/** Unauthenticated canary route: the guard self-test expects it to be refused without credentials. */
const CANARY = "/dsh-go-guard-canary";
const GUARD_PROBE_TTL_MS = 10000;
const VERSION = JSON.parse(readFileSync(new URL("../package.json", import.meta.url), "utf8")).version;
const CAPABILITIES = [
  "inventory", "occupancy", "native-ui", "native-stream", "native-media", "native-files",
  "native-mentions", "native-fences", "native-hooks", "native-storage", "native-canvas", "native-attachments",
  "plugin-config", "session-deletion", "companion", "companion-prompt-context", "companion-recall", "companion-signals",
  "speech", "exec-hosts", "agent-backends",
];
const ORIGINAL = Symbol.for("cordis.original");
const GUARDED = Symbol.for("dsh-go.guarded");
const DEFAULT_OPEN_ROUTES = ["exact /connect", "exact /oauth/callback"];
const MAX_BODY = 512 * 1024;
const MAX_SLOTS = 400;
const MAX_OCCUPANTS = 200;
const SLOT_KEY = /^[A-Za-z0-9_.:-]{1,128}$/;

const isObject = (v) => typeof v === "object" && v !== null && !Array.isArray(v);
const isOfficial = (pkg) => typeof pkg === "string" && pkg.startsWith("@deepseek-ai/");
const str = (v, max) => (typeof v === "string" && v.length <= max ? v : undefined);
const num = (v) => (typeof v === "number" && Number.isFinite(v) ? v : 0);
const int = (v) => Math.round(num(v));

const PLUGIN_CONFIG_BASE = `${PREFIX}/v1/plugin-config`;
const SESSIONS_ROOT = `${PREFIX}/v1/sessions`;
const SPEECH_ROOT = `${PREFIX}/v1/speech`;
const COMPANION_ROOT = `${PREFIX}/v1/companion`;
const COMPANION_TASKS_ROOT = `${COMPANION_ROOT}/tasks`;

// Keep 503 unavailable bodies lightweight so plugin-config.js and session-deletion.js
// can be lazily imported on their first matching request.
function sessionDeletionUnavailable(req) {
  try {
    const path = new URL(req.url ?? "/", "http://dsh-go.invalid").pathname;
    if (path === `${SESSIONS_ROOT}/deletion` || path === `${SESSIONS_ROOT}/delete`) {
      return { error: { code: "unavailable", message: "Safe session deletion is unavailable." } };
    }
  } catch {}
}

function pluginConfigUnavailable(req) {
  try {
    const path = new URL(req.url ?? "/", "http://dsh-go.invalid").pathname;
    if (path === PLUGIN_CONFIG_BASE || path.startsWith(`${PLUGIN_CONFIG_BASE}/`)) {
      return { v: 1, error: { code: "host-unavailable", message: "主机配置服务暂不可用，请稍后重试。" } };
    }
  } catch {}
}

function hasPersistedCompanionTasks(facility) {
  try {
    const raw = facility?.[ORIGINAL] ?? facility;
    const backendName = raw?.config?.routes?.companion_tasks ?? raw?.config?.backend;
    const backend = raw?.ctx?.storage?.backend?.get?.(backendName);
    const root = backend?.root;
    if (typeof root === "string" && root.length > 0) {
      return existsSync(join(root, "companion_tasks.json"));
    }
  } catch {}
  return typeof facility?.dshGoOpenCompanionTasks === "function";
}

/** `@scope/name/sub` -> `@scope/name`, `name/sub` -> `name`; paths and `cordis:` rows -> undefined. */
function packageOf(specifier) {
  if (typeof specifier !== "string" || specifier === "" || /^(\.|\/|file:|cordis:|[A-Za-z]:)/.test(specifier)) return undefined;
  const parts = specifier.split("/");
  return specifier.startsWith("@") ? (parts.length >= 2 ? `${parts[0]}/${parts[1]}` : undefined) : parts[0];
}

function cachePath() {
  const home = process.env.DSH_HOME?.trim() || join(homedir(), ".dsh");
  return join(home, "cache", "dsh-go-bridge", "occupancy.json");
}

/** A right pane tab type (`sidebar.right.pane.tab(.title)` occupants): what it is called, how it opens. */
function sanitizeTab(t) {
  if (!isObject(t)) return undefined;
  const id = str(t.id, 214);
  const kind = str(t.kind, 214);
  if (id === undefined || kind === undefined) return undefined;
  const guide = (Array.isArray(t.guide) ? t.guide.slice(0, 20) : []).filter(isObject).map((g) => {
    const entry = { id: str(g.id, 214) ?? "", order: int(g.order) };
    const title = str(g.title, 256);
    if (title !== undefined) entry.title = title;
    return entry;
  }).filter((g) => g.id !== "");
  const out = { id, kind, guide };
  const title = str(t.title, 256);
  if (title !== undefined) out.title = title;
  if (t.multiple === true) out.multiple = true;
  return out;
}

/** One occupant in wire format; entries the page could not attribute to a package are dropped. */
function sanitizeOccupant(o) {
  if (!isObject(o)) return undefined;
  const pkg = str(o.package, 214);
  if (pkg === undefined || pkg === "" || pkg === name) return undefined;
  const out = {
    package: pkg,
    cell: str(o.cell, 256) ?? "",
    order: int(o.order),
    official: isOfficial(pkg),
    priority: int(o.priority),
    active: o.active === true,
  };
  const label = str(o.label, 256);
  if (label !== undefined) out.label = label;
  const registrant = str(o.registrant, 214);
  if (registrant !== undefined) out.registrant = registrant;
  const tab = sanitizeTab(o.tab);
  if (tab !== undefined) out.tab = tab;
  return out;
}

/** Validated occupancy report, or a status code. */
function parseReport(body) {
  if (!isObject(body) || !isObject(body.slots)) return 400;
  const bootRev = str(body.bootRev, 128);
  if (bootRev === undefined) return 400;
  const keys = Object.keys(body.slots);
  if (keys.length > MAX_SLOTS) return 413;
  const slots = {};
  for (const key of keys) {
    const list = body.slots[key];
    if (!SLOT_KEY.test(key) || !Array.isArray(list) || list.length > MAX_OCCUPANTS) return 400;
    const occupants = list.map(sanitizeOccupant).filter((o) => o !== undefined);
    if (occupants.length > 0) slots[key] = occupants;
  }
  const report = { bootRev, reportedAt: Date.now(), slots };
  const attribution = str(body.attribution, 16);
  if (attribution !== undefined) report.attribution = attribution;
  if (typeof body.unresolved === "number") report.unresolved = int(body.unresolved);
  return report;
}

function readBody(req, limit) {
  return new Promise((resolve, reject) => {
    if (req.aborted || req.destroyed) return reject(new Error("request body was interrupted"));
    const chunks = [];
    let size = 0;
    let over = false;
    req.on("data", (chunk) => {
      size += chunk.length;
      if (size > limit) over = true;
      else if (!over) chunks.push(chunk);
    });
    req.on("end", () => (over ? reject(Object.assign(new Error("body too large"), { status: 413 })) : resolve(Buffer.concat(chunks))));
    req.on("error", reject);
  });
}

function send(res, status, body) {
  const headers = { "cache-control": "no-store", "x-content-type-options": "nosniff" };
  if (body === undefined) {
    res.writeHead(status, headers);
    res.end();
    return;
  }
  const text = typeof body === "string" ? `${body}\n` : JSON.stringify(body);
  headers["content-type"] = typeof body === "string" ? "text/plain; charset=utf-8" : "application/json; charset=utf-8";
  res.writeHead(status, headers);
  res.end(text);
}

/** Owner admission for bridge routes, retaining the legacy Connection verdict. */
function rejectionOf(ctx, req, peer) {
  const admission = requestAdmission(ctx, req, peer);
  if (admission !== undefined) {
    return admission.rejection ?? (admission.peer.principal.kind === "owner" ? undefined : 403);
  }
  const connection = ctx.get("connection");
  if (connection === undefined) return 503;
  return connection.requestRejection(req);
}

/**
 * Fallback guard for webservers without the dsh-app route-guard patch: wraps every route
 * already in the tables and every later registration. Returns the guard state.
 */
function installFallbackGuard(webCtx, open) {
  // New Connection hosts own route authentication in WebServer, including
  // anonymous resources and the Peer passed to HTTP/upgrade handlers.
  const nativeAdmission = connection => typeof connection?.admit === "function"
    && typeof connection.requestRejection !== "function";
  if (nativeAdmission(webCtx.get("connection"))) return () => "native";
  const raw = webCtx.webServer[ORIGINAL] ?? webCtx.webServer;
  if (typeof raw.dshGoRouteRejection === "function") return () => "patched";
  if (raw[GUARDED]) return () => "bridge";
  let mode = "bridge";
  let undo;
  const openSet = new Set(open);
  const wrapHttp = (route) => {
    if (route[GUARDED] || openSet.has(`${route.kind} ${route.path}`)) return route;
    return {
      ...route,
      [GUARDED]: route,
      handler: async (req, res, peer) => {
        const status = rejectionOf(webCtx, req);
        if (status !== undefined) {
          const unavailable = status === 503 && (sessionDeletionUnavailable(req) || pluginConfigUnavailable(req));
          res.writeHead(status, { "cache-control": "no-store", "content-type": unavailable ? "application/json; charset=utf-8" : "text/plain; charset=utf-8", "x-dsh-go-guard": "reject" });
          res.end(req.method === "HEAD" ? undefined : unavailable ? JSON.stringify(unavailable) : `${STATUS_CODES[status]}\n`);
          return;
        }
        return route.handler(req, res, peer);
      },
    };
  };
  const wrapUpgrade = (route) => {
    if (route[GUARDED] || openSet.has(`upgrade ${route.path}`)) return route;
    return {
      ...route,
      [GUARDED]: route,
      handler: (req, socket, head, peer) => {
        const status = rejectionOf(webCtx, req);
        if (status === undefined) return route.handler(req, socket, head, peer);
        socket.end(`HTTP/1.1 ${status} ${STATUS_CODES[status]}\r\nConnection: close\r\nContent-Length: 0\r\nX-Dsh-Go-Guard: reject\r\n\r\n`);
      },
    };
  };
  const rewrap = (table, wrap) => {
    for (const [path, route] of table) table.set(path, wrap(route));
  };
  const unwrap = (table) => {
    for (const [path, route] of table) if (route[GUARDED] && route[GUARDED] !== true) table.set(path, route[GUARDED]);
  };
  webCtx.effect(() => {
    rewrap(raw.exact, wrapHttp);
    rewrap(raw.prefixes, wrapHttp);
    rewrap(raw.upgrades, wrapUpgrade);
    const register = raw.register;
    const registerUpgrade = raw.registerUpgrade;
    raw.register = function (route) { return register.call(this, wrapHttp(route)); };
    raw.registerUpgrade = function (route) { return registerUpgrade.call(this, wrapUpgrade(route)); };
    raw[GUARDED] = true;
    let active = true;
    return undo = () => {
      if (!active) return;
      active = false;
      delete raw.register;
      delete raw.registerUpgrade;
      delete raw[GUARDED];
      unwrap(raw.exact);
      unwrap(raw.prefixes);
      unwrap(raw.upgrades);
    };
  }, "dsh-go-bridge: fallback route guard");
  webCtx.inject(["connection"], (connected) => {
    if (!nativeAdmission(connected.get("connection"))) return;
    undo();
    mode = "native";
  });
  return () => mode;
}

function packageList(ctx, graph) {
  const packages = new Map();
  for (const entry of graph?.entries ?? []) {
    if (typeof entry?.id === "string") packages.set(entry.id, { name: entry.id, hasClient: true, rev: entry.rev ?? null, official: isOfficial(entry.id) });
  }
  try {
    for (const entry of ctx.get("loader")?.entries() ?? []) {
      if (entry.disabled || entry.fiber === undefined) continue;
      const pkg = packageOf(entry.options?.name);
      if (pkg !== undefined && !packages.has(pkg)) packages.set(pkg, { name: pkg, hasClient: false, rev: null, official: isOfficial(pkg) });
    }
  } catch (error) {
    ctx.logger?.warn?.(error);
  }
  return [...packages.values()].sort((a, b) => a.name.localeCompare(b.name));
}

export function apply(ctx, config) {
  const options = isObject(config) ? config : {};
  const persist = options.persist !== false;
  const open = [...DEFAULT_OPEN_ROUTES, ...(Array.isArray(options.openRoutes) ? options.openRoutes.filter((r) => typeof r === "string") : [])];
  let occupancy;
  if (persist) {
    try {
      const stored = JSON.parse(readFileSync(cachePath(), "utf8"));
      const saved = parseReport(stored);
      if (typeof saved === "object") occupancy = { ...saved, reportedAt: num(stored.reportedAt) };
    } catch {}
  }
  const save = (value) => {
    if (!persist) return;
    try {
      const path = cachePath();
      mkdirSync(join(path, ".."), { recursive: true });
      writeFileSync(`${path}.tmp`, JSON.stringify(value));
      renameSync(`${path}.tmp`, path);
    } catch (error) {
      ctx.logger?.warn?.(error);
    }
  };

  // External agent sessions: one hub for the bridge's lifetime, served over HTTP/WS and Remote.
  // Its sessions and DSH's talk to each other (agents/peers.js); agent hosts elsewhere reach DSH through ask.json.
  const ask = createDshAsk(() => ctx.get('sessionController'));
  ctx.effect(() => () => ask.close(), 'dsh-go-bridge: ask_dsh');
  // Native plugin protocol: the service exists whenever the bridge runs (no cost without plugins).
  const native = new NativeCore(ctx, effectiveLimits(options.native), VERSION, {
    storageRoot: options.native?.storageRoot,
  });
  ctx.effect(() => () => native.dispose(), "dsh-go-bridge: native core");
  ctx.provide("dshGo", native.service);
  const agentHost = mountAgentHost(ctx, {
    skips: agent => isCompanion(agent),
    getPluginMcpServers: () => (typeof native.agentMcpServers === 'function' ? native.agentMcpServers() : []),
    onSessionEvent: (info, event) => native.hooks.observeAgentEvent(info, event),
  });
  const hostTerminals = mountHostTerminals(ctx);
  ctx.inject(['sessionController'], () => {
    void ask.publish().catch(error => ctx.logger?.warn?.(`ask_dsh discovery unavailable (${error?.code ?? 'failed'})`));
  });
  let companionRecall;
  const phoneOwnership = mountCompanionPhoneOwnership(ctx);
  const companionPrompt = createCompanionPromptContext({
    phoneOwnership,
    isCurrent: agent => ctx.get('agents')?.get(agent.id) === agent &&
      ctx.get('agentPresets')?.presetForSession(agent.session) === FULL_PRESET,
    allowMemory: agent => companionRecall?.allowsQueryContext(agent) === true,
  });
  ctx.provide('dshGoCompanionContext', companionPrompt);
  ctx.effect(() => () => companionPrompt.clear(), 'dsh-go-bridge: companion prompt context');
  const companionScreenLines = createCompanionScreenLines({ ctx });
  ctx.provide('dshGoCompanionScreenLines', companionScreenLines);
  ctx.effect(() => () => companionScreenLines.dispose(), 'dsh-go-bridge: companion screen lines');
  const isCompanion = agent => ctx.get('agentPresets')?.presetForSession(agent.session) === FULL_PRESET;
  ctx.on('agent/inbox/claimed', ({ agent, message, turn }) => {
    if (isCompanion(agent)) companionPrompt.claim(agent, message, turn);
  });
  ctx.on('agent/inbox/discarded', ({ agent, message }) => companionPrompt.discard(agent, message));
  const usage = createUsage();
  ctx.on('session/event', (session, event) => {
    usage.observe(event);
    native.hooks.observeDshEvent(session, event);
    if (event.type === 'user/message') companionPrompt.commit(session, event.data, event.time);
    if (event.type === 'turn/end') companionPrompt.end(session);
  });
  ctx.on('agent/disposed', ({ agent }) => companionPrompt.retire(agent));
  const companionSignals = createCompanionSignals(ctx);
  ctx.effect(() => () => companionSignals.dispose(), "dsh-go-bridge: companion signals");
  // HTTP writes and engine admission share exactly one store/coordinator per
  // bridge generation. Missing or incompatible engine modules keep recall off.
  const companionStore = createCompanionStore();
  const companionContexts = createRecallContexts();
  let recallDisposed = false;
  const loadRecallAdapter = () => {
    if (recallDisposed) return undefined;
    return import("./companion/recall-engine.js")
      .then((module) => recallDisposed ? undefined : module.createRecallEngineAdapter(ctx, { contexts: companionContexts }))
      .then((adapter) => {
        if (!recallDisposed && adapter) ctx.provide("dshGoCompanionRecallEngine", adapter);
        return recallDisposed ? undefined : adapter;
      }).catch(() => undefined);
  };
  companionRecall = createRecallCoordinator({ store: companionStore, adapter: loadRecallAdapter, promptContext: companionPrompt });
  companionRecall.registerContext = companionContexts.registerContext;
  ctx.provide("dshGoCompanionRecall", companionRecall);
  ctx.effect(() => () => {
    recallDisposed = true;
    companionRecall.dispose();
    companionContexts.dispose();
  }, "dsh-go-bridge: companion recall");
  ctx.on("internal/plugin", () => { native.markDirty(); native.scheduleStorageGc(); });
  let pluginConfig;
  ctx.on("internal/status", (fiber) => { native.markDirty(); pluginConfig?.statusChanged(fiber); });

  let activeTaskCtx;
  let taskMount;
  const ensureCompanionTasks = () => {
    if (!activeTaskCtx) return Promise.resolve();
    const targetCtx = activeTaskCtx;
    return taskMount ??= import("./companion/task-service.js")
      .then(({ activateCompanionTasks }) => activeTaskCtx === targetCtx ? activateCompanionTasks(targetCtx) : undefined)
      .catch(() => {});
  };
  ctx.inject(["storageDomain", "fs", "agents", "sessions", "sessionPersistence"], (taskCtx) => {
    activeTaskCtx = taskCtx;
    taskMount = undefined;
    taskCtx.effect(() => () => {
      if (activeTaskCtx === taskCtx) { activeTaskCtx = undefined; taskMount = undefined; }
    }, "dsh-go-bridge: companion tasks gate");
    if (hasPersistedCompanionTasks(taskCtx.get("storageDomain"))) {
      void ensureCompanionTasks();
    }
  });

  ctx.inject(["webServer"], (webCtx) => {
    webCtx.effect(() => webCtx.webServer.tapIndex(injectPromiseWithResolvers),
      "dsh-go-bridge: browser Promise.withResolvers");
    webCtx.effect(() => webCtx.webServer.tapIndex(injectArrayCopies),
      "dsh-go-bridge: browser array copies");
    const routeGuardMode = options.guardRoutes === false ? () => "off" : installFallbackGuard(webCtx, open);

    // Guard self-test: a credential-less request to an unauthenticated route registered like any
    // plugin route must be refused before its handler runs. Measured, never assumed, because the
    // app opens local web islands only when this holds.
    let canaryHits = 0;
    let guardProbe;   // { at, ok }
    webCtx.effect(() => webCtx.webServer.register({
      kind: "exact",
      path: CANARY,
      handler: (req, res) => {
        canaryHits++;
        send(res, 204);
      },
    }), "dsh-go-bridge: guard canary");
    const probeGuard = async () => {
      if (guardProbe !== undefined && Date.now() - guardProbe.at < GUARD_PROBE_TTL_MS) return guardProbe.ok;
      const before = canaryHits;
      let status = 0;
      try {
        const url = new URL(CANARY, webCtx.webServer.getOrigin());
        status = await new Promise((resolve) => {
          const fetchOwn = url.protocol === "https:" ? httpsGet : httpGet;
          const req = fetchOwn(url, { agent: false, timeout: 3000, rejectUnauthorized: false }, (res) => {
            res.resume();
            resolve(res.statusCode ?? 0);
          });
          req.on("timeout", () => req.destroy());
          req.on("error", () => resolve(0));
        });
      } catch (error) {
        webCtx.logger?.warn?.(error);
      }
      const ok = (status === 401 || status === 403) && canaryHits === before;
      guardProbe = { at: Date.now(), ok };
      return ok;
    };

    const inventory = async () => {
      let graph;
      try {
        graph = webCtx.get("clientModules")?.graph();
      } catch (error) {
        webCtx.logger?.warn?.(error);
      }
      const currentRev = typeof graph?.rev === "string" ? graph.rev : null;
      return {
        v: 1,
        bridge: VERSION,
        release: isObject(graph?.release) ? graph.release : null,
        // bootRev names the boot graph the occupancy table was taken from; currentRev is the
        // graph a page loaded now would boot (they differ after a plugin change -> probe).
        ...(occupancy === undefined ? {} : { bootRev: occupancy.bootRev }),
        currentRev,
        packages: packageList(webCtx, graph),
        slots: occupancy === undefined ? null : occupancy.slots,
        occupancy: occupancy === undefined ? null : {
          reportedAt: occupancy.reportedAt,
          stale: occupancy.bootRev !== currentRev,
          ...(occupancy.attribution === undefined ? {} : { attribution: occupancy.attribution }),
          ...(occupancy.unresolved === undefined ? {} : { unresolved: occupancy.unresolved }),
        },
        routeGuard: await probeGuard(),
        routeGuardMode: routeGuardMode(),
      };
    };

    const nativeRoutes = createNativeRoutes(native, { beginUsage: usage.beginPlugin });
    const execHostRoutes = createExecHostRoutes(webCtx, { enabled: options.appExecHosts === true, send });
    const agentRoutes = createAgentRoutes({ send, getHub: agentHost.getHub });
    let webDisposed = false;
    let pluginConfigPromise;
    let sessionDeletionPromise;
    let speechRoutes;
    let speechRoutesPromise;
    let companionRoutes;
    let companionRoutesPromise;
    const getPluginConfig = () => pluginConfigPromise ??= import("./plugin-config.js")
      .then(({ createPluginConfig }) => {
        const service = createPluginConfig(webCtx, { readBody, send });
        if (!webDisposed) pluginConfig = service;
        return service;
      })
      .catch((error) => { pluginConfigPromise = undefined; throw error; });
    const getSessionDeletion = () => sessionDeletionPromise ??= import("./session-deletion.js")
      .then(({ createSessionDeletion }) => createSessionDeletion(webCtx, {
        readBody,
        send,
        onSessionDeleted: async (sessionId) => {
          await agentHost.forgetDshSession(sessionId);
          await native.storage.forgetSession(sessionId);
        },
      }))
      .catch((error) => { sessionDeletionPromise = undefined; throw error; });
    const getSpeechRoutes = () => speechRoutesPromise ??= import("./speech.js")
      .then(({ createSpeechRoutes }) => {
        const routes = createSpeechRoutes(webCtx, { send, fetch: options.speech?.fetch, apiKeyEnv: options.speech?.apiKeyEnv });
        if (webDisposed) routes.dispose();
        else speechRoutes = routes;
        return routes;
      })
      .catch((error) => { speechRoutesPromise = undefined; throw error; });
    const getCompanionRoutes = () => companionRoutesPromise ??= import("./companion/routes.js")
      .then(({ createCompanionRoutes }) => {
        const routes = createCompanionRoutes({ send, store: companionStore, recall: companionRecall, signals: companionSignals, ctx: webCtx, promptContext: companionPrompt });
        if (webDisposed) routes.dispose();
        else companionRoutes = routes;
        return routes;
      })
      .catch((error) => { companionRoutesPromise = undefined; throw error; });
    webCtx.effect(() => () => {
      webDisposed = true;
      pluginConfig = undefined;
      speechRoutes?.dispose();
    }, "dsh-go-bridge: speech routes");
    webCtx.effect(() => () => { companionRoutes?.dispose(); }, 'dsh-go-bridge: companion auxiliary requests');
    const promptEnhance = createPromptEnhanceRoutes(webCtx, { readBody });
    webCtx.effect(() => () => nativeRoutes.dispose(), "dsh-go-bridge: native routes");
    webCtx.effect(() => () => execHostRoutes.dispose(), 'dsh-go-bridge: execution host channel');
    webCtx.effect(() => () => agentRoutes.dispose(), 'dsh-go-bridge: agent routes');
    webCtx.effect(() => webCtx.webServer.registerUpgrade({
      path: AGENTS_CHANNEL_PATH,
      handler: (req, socket, head, peer) => {
        const rejection = rejectionOf(webCtx, req, peer);
        if (rejection !== undefined) {
          socket.end(`HTTP/1.1 ${rejection} ${STATUS_CODES[rejection]}\r\nConnection: close\r\nContent-Length: 0\r\n\r\n`);
          return;
        }
        agentRoutes.upgrade(req, socket, head, requestAdmission(webCtx, req, peer)?.peer);
      },
    }), 'dsh-go-bridge: agent channel upgrade');
    webCtx.effect(() => webCtx.webServer.registerUpgrade({
      path: EXEC_HOST_CHANNEL_PATH,
      handler: (req, socket, head, peer) => {
        const rejection = rejectionOf(webCtx, req, peer);
        if (rejection !== undefined) {
          socket.end(`HTTP/1.1 ${rejection} ${STATUS_CODES[rejection]}\r\nConnection: close\r\nContent-Length: 0\r\n\r\n`);
          return;
        }
        execHostRoutes.upgrade(req, socket, head, requestAdmission(webCtx, req, peer)?.peer);
      },
    }), 'dsh-go-bridge: execution host upgrade');
    webCtx.effect(() => webCtx.webServer.registerUpgrade({
      path: STREAM_PATH,
      handler: (req, socket, head, peer) => {
        const rejection = rejectionOf(webCtx, req, peer);
        if (rejection !== undefined) {
          socket.end(`HTTP/1.1 ${rejection} ${STATUS_CODES[rejection]}\r\nConnection: close\r\nContent-Length: 0\r\n\r\n`);
          return;
        }
        nativeRoutes.upgrade(req, socket, head);
      },
    }), "dsh-go-bridge: native stream");

    const handler = async (req, res, peer) => {
      const rejection = rejectionOf(webCtx, req, peer);
      if (rejection !== undefined) return send(res, rejection, rejection === 503 && (sessionDeletionUnavailable(req) || pluginConfigUnavailable(req)) || STATUS_CODES[rejection]);
      const url = new URL(req.url ?? "/", "http://dsh-go.invalid");
      const path = url.pathname;
      if (execHostRoutes.handle(req, res, path)) return;
      if ((path === AGENTS_ROOT || path.startsWith(`${AGENTS_ROOT}/`)) && await agentRoutes.handle(req, res, path, url)) return;
      if (path === `${PREFIX}/v1/usage/collect`) {
        if (req.method !== "POST") return send(res, 405);
        if (!["127.0.0.1", "::1", "::ffff:127.0.0.1"].includes(req.socket.remoteAddress)) return send(res, 403);
        const body = await readBody(req, 16).catch(() => null);
        if (body?.toString() !== "on" && body?.toString() !== "off") return send(res, 400);
        return send(res, 200, usage.pull(body.toString() === "on"));
      }
      if (path === `${SESSIONS_ROOT}/deletion` || path === `${SESSIONS_ROOT}/delete`) {
        if (await (await getSessionDeletion()).handle(req, res, path)) return;
      }
      if (path === PLUGIN_CONFIG_BASE || path.startsWith(`${PLUGIN_CONFIG_BASE}/`)) {
        if (req.method === "POST" && (req.aborted || (req.destroyed && !req.complete))) return;
        if (await (await getPluginConfig()).handle(req, res, path)) return;
      }
      if (path === SPEECH_ROOT || path === `${SPEECH_ROOT}/tts` || path === `${SPEECH_ROOT}/asr`) {
        if (await (await getSpeechRoutes()).handle(req, res, path)) return;
      }
      if (path === COMPANION_ROOT || path.startsWith(`${COMPANION_ROOT}/`)) {
        if (path === COMPANION_TASKS_ROOT || path.startsWith(`${COMPANION_TASKS_ROOT}/`)) {
          await ensureCompanionTasks();
        }
        if (await (await getCompanionRoutes()).handle(req, res, path)) return;
      }
      if (await promptEnhance.handle(req, res, path)) return;
      if (path.startsWith(`${PREFIX}/v1/`) && await nativeRoutes.handle(req, res, path, url)) return;
      if (path === `${PREFIX}/v1/capabilities`) {
        if (req.method !== "GET" && req.method !== "HEAD") return send(res, 405, { error: { code: "method-not-allowed", message: "method not allowed" } });
        return send(res, 200, { v: 1, bridge: VERSION, capabilities: hostTerminals.available() ? [...CAPABILITIES, 'host-terminal'] : CAPABILITIES });
      }
      if (path === `${PREFIX}/v1/inventory`) {
        if (req.method !== "GET" && req.method !== "HEAD") return send(res, 405, { error: { code: "method-not-allowed", message: "method not allowed" } });
        return send(res, 200, await inventory());
      }
      if (path === `${PREFIX}/v1/occupancy`) {
        if (req.method !== "POST") return send(res, 405, { error: { code: "method-not-allowed", message: "method not allowed" } });
        if (String(req.headers["content-type"]).split(";", 1)[0].trim().toLowerCase() !== "application/json") {
          req.resume();
          return send(res, 415, { error: { code: "unsupported-media-type", message: "content-type must be application/json" } });
        }
        let report;
        try {
          report = parseReport(JSON.parse((await readBody(req, MAX_BODY)).toString("utf8")));
        } catch (error) {
          return send(res, error?.status ?? 400, { error: { code: error?.status === 413 ? "too-large" : "bad-request", message: error?.status === 413 ? "body too large" : "body is not JSON" } });
        }
        if (typeof report === "number") return send(res, report, { error: { code: report === 413 ? "too-large" : "bad-request", message: STATUS_CODES[report] } });
        // A page whose bridge started late (HMR) cannot attribute older entries; it does not
        // replace a better report of the same boot graph.
        const worse = occupancy !== undefined && occupancy.bootRev === report.bootRev
          && (report.unresolved ?? 0) > (occupancy.unresolved ?? 0);
        if (!worse) {
          occupancy = report;
          save(report);
        }
        return send(res, 204);
      }
      return send(res, 404, { error: { code: "route-not-found", message: "not found" } });
    };

    webCtx.effect(() => webCtx.webServer.register({ kind: "prefix", path: PREFIX, handler }), "dsh-go-bridge: /dsh-go routes");
  });
}
