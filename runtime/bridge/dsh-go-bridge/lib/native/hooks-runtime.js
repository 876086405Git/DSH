// NA v1.5 declarative lifecycle hooks (`ctx.dshGo.onEvent` / `ctx.dshGo.onBeforeSend`):
// read-only asynchronous events with isolation + opt-in beforeSend with 300ms fail-open timeout.
import { AsyncLocalStorage } from "node:async_hooks";
import { performance } from "node:perf_hooks";
import { APP_LIFECYCLE_EVENTS, LIFECYCLE_EVENTS, LIMITS, PKG, PROTOCOL } from "./limits.js";
import { call, chars, cleanBlock, cleanLine, errorText, isPlainObject, matchesBackend, normalizeScope, truncateChars, utf8Bytes, withTimeout } from "./util.js";

const MAX_TOOL_NAMES = 256;
const RESOURCE_SURFACES = new Set(["media", "micro", "overlays", "themes"]);

/** Whether a plugin's declared contribution `backends` allow running hooks for `backend`. */
export function pluginSupportsBackend(parsed, backend) {
  const target = typeof backend === "string" && backend !== "" ? backend : "dsh";
  let hasEntries = false;
  for (const [surface, list] of Object.entries(parsed.items ?? {})) {
    if (RESOURCE_SURFACES.has(surface) || !Array.isArray(list)) continue;
    for (const item of list) {
      if (!item) continue;
      hasEntries = true;
      if (matchesBackend(item.backends, target)) return true;
    }
  }
  return !hasEntries && matchesBackend(undefined, target);
}

export class HooksRuntime {
  constructor(core) {
    this.core = core;
    this.inHook = new AsyncLocalStorage();
    this.eventBuckets = new Map();     // pkg -> { tokens, at, inflight }
    this.appEventBuckets = new Map();  // sourceKey -> { tokens, at }
    this.toolNames = new Map();        // callId -> toolName (bounded FIFO)
    this.disposed = false;
  }

  #admitPluginEvent(pkg) {
    const L = this.core.limits;
    const now = performance.now();
    let b = this.eventBuckets.get(pkg);
    if (b === undefined) {
      b = { tokens: L.eventRatePerSecond, at: now, inflight: 0 };
      this.eventBuckets.set(pkg, b);
    }
    b.tokens = Math.min(L.eventRatePerSecond, b.tokens + ((now - b.at) / 1000) * L.eventRatePerSecond);
    b.at = now;
    if (b.tokens < 1 || b.inflight >= L.eventConcurrentPerPlugin) return undefined;
    b.tokens -= 1;
    b.inflight++;
    let released = false;
    return () => {
      if (!released) {
        released = true;
        b.inflight--;
      }
    };
  }

  admitAppEvent(sourceKey) {
    const L = this.core.limits;
    const now = performance.now();
    let b = this.appEventBuckets.get(sourceKey);
    if (b === undefined) {
      b = { tokens: L.appEventBurst, at: now };
      this.appEventBuckets.set(sourceKey, b);
    }
    b.tokens = Math.min(L.appEventBurst, b.tokens + ((now - b.at) / 1000) * L.appEventPerSecond);
    b.at = now;
    if (b.tokens < 1) return false;
    b.tokens -= 1;
    return true;
  }

  dropSource(sourceKey) {
    this.appEventBuckets.delete(sourceKey);
  }

  /** Dispatches a read-only lifecycle event to every eligible plugin listener asynchronously. */
  emitEvent(eventName, payload) {
    if (this.disposed || !LIFECYCLE_EVENTS.includes(eventName)) return;
    // Prevent hook handlers from re-triggering lifecycle events in a loop.
    if (this.inHook.getStore()) return;
    const s = this.core.scan();
    const targets = [];
    for (const [pkg, rec] of s.plugins) {
      if (this.core.stateOf(rec) !== "ok") continue;
      if (!rec.parsed.capabilities?.includes("hooks")) continue;
      const regs = this.core.regs.get(pkg)?.events;
      if (!regs || regs.size === 0) continue;
      for (const { def, token } of regs.values()) {
        if (def.event !== eventName) continue;
        targets.push({ pkg, uid: rec.uid, stamp: rec.stamp, token, fn: def.fn, regId: def.id });
      }
    }
    if (targets.length === 0) return;
    const frozenPayload = Object.freeze({ ...payload, type: eventName, at: payload.at ?? Date.now() });
    setImmediate(() => {
      if (this.disposed) return;
      for (const target of targets) void this.#deliverOne(target, frozenPayload);
    });
  }

  async #deliverOne(target, payload) {
    const release = this.#admitPluginEvent(target.pkg);
    if (release === undefined) return;
    const isAlive = () => {
      const now = this.core.plugin(target.pkg);
      return !this.disposed && now !== undefined && this.core.stateOf(now) === "ok"
        && now.uid === target.uid && now.stamp === target.stamp
        && this.core.registration(target.pkg, "events", target.regId)?.token === target.token;
    };
    if (!isAlive()) { release(); return; }
    const controller = new AbortController();
    const L = this.core.limits;
    try {
      await withTimeout(
        this.inHook.run({ pkg: target.pkg, event: payload.type }, () =>
          call(target.fn, { ...payload, scope: payload.scope ? { ...payload.scope } : {} }, { signal: controller.signal })),
        L.eventTimeoutMs,
      );
      if (isAlive()) this.core.success(target.pkg);
    } catch (error) {
      controller.abort();
      if (isAlive()) {
        this.core.violation(target.pkg, error?.timeout ? "timeout" : "plugin-error", `onEvent(${payload.type}): ${errorText(error)}`);
      }
    } finally {
      release();
    }
  }

  /** Accepts an App-originated lifecycle event (session.opened / app.foreground). */
  emitAppEvent(sourceKey, eventName, rawScope) {
    if (!APP_LIFECYCLE_EVENTS.includes(eventName)) return { ok: false, code: "bad-request", message: "unsupported app lifecycle event" };
    const scope = normalizeScope(rawScope);
    if (scope === undefined) return { ok: false, code: "bad-request", message: "invalid scope" };
    if (eventName === "session.opened" && scope.scope.sessionId === undefined) {
      return { ok: false, code: "bad-request", message: "session.opened requires scope.sessionId" };
    }
    if (!this.admitAppEvent(sourceKey)) return { ok: false, code: "rate-limited", message: "too many lifecycle events" };
    this.emitEvent(eventName, { scope: scope.scope });
    return { ok: true };
  }

  /** Tracks DSH engine session/event stream and emits turn.completed / agent.toolDone. */
  observeDshEvent(session, event) {
    if (!event || typeof event.type !== "string") return;
    const sessionId = typeof session?.id === "string" ? session.id : (typeof session === "string" ? session : undefined);
    if (!sessionId) return;
    if (event.type === "tool/call") {
      const callId = event.data?.id ?? event.data?.callId;
      const toolName = event.data?.name ?? event.data?.tool;
      if (typeof callId === "string" && typeof toolName === "string") this.#rememberTool(callId, toolName);
      return;
    }
    if (event.type === "turn/end") {
      const rawReason = event.data?.reason ?? event.data?.status;
      const reason = rawReason === "stopped" || rawReason === "interrupted" ? "stopped"
        : rawReason === "failed" || rawReason === "error" ? "failed"
        : rawReason === "refused" ? "refused" : "completed";
      const scope = { sessionId, backend: "dsh" };
      if (typeof event.turn === "string" || typeof event.turn === "number") scope.turnId = String(event.turn);
      const usage = isPlainObject(event.data?.usage) ? {
        ...(typeof event.data.usage.inputTokens === "number" ? { inputTokens: event.data.usage.inputTokens } : {}),
        ...(typeof event.data.usage.outputTokens === "number" ? { outputTokens: event.data.usage.outputTokens } : {}),
      } : undefined;
      this.emitEvent("turn.completed", { scope, reason, ...(usage && Object.keys(usage).length > 0 ? { usage } : {}) });
      return;
    }
    if (event.type === "tool/result") {
      if (event.data?.isSurfaceReplacement === true) return;
      const callId = event.data?.callId ?? event.data?.id;
      const toolName = typeof event.data?.name === "string" ? event.data.name : (typeof callId === "string" ? this.toolNames.get(callId) : undefined) ?? "unknown";
      const scope = { sessionId, backend: "dsh" };
      if (typeof callId === "string" && callId.length > 0 && callId.length <= 256) scope.callId = callId;
      if (typeof event.turn === "string" || typeof event.turn === "number") scope.turnId = String(event.turn);
      this.emitEvent("agent.toolDone", { scope, toolName: cleanLine(toolName).slice(0, 64), isError: event.data?.isError === true });
    }
  }

  /** Tracks external AgentHub live session events and emits turn.completed / agent.toolDone. */
  observeAgentEvent(info, event) {
    if (!event || typeof event.type !== "string" || event.parentCallId !== undefined) return;
    const sessionId = typeof info?.key === "string" ? info.key : undefined;
    const backend = typeof info?.backendId === "string" ? info.backendId : "external";
    if (!sessionId) return;
    if (event.type === "tool.call") {
      if (typeof event.callId === "string" && typeof event.name === "string") this.#rememberTool(event.callId, event.name);
      return;
    }
    if (event.type === "turn.end") {
      const kind = event.reason?.kind;
      const reason = kind === "completed" ? "completed"
        : kind === "interrupted" || kind === "aborted" ? "stopped"
        : kind === "refused" ? "refused" : "failed";
      const scope = { sessionId, backend };
      if (event.turn !== undefined && event.turn !== null) scope.turnId = String(event.turn);
      if (typeof info?.cwd === "string" && info.cwd.length > 0 && info.cwd.length <= 512) scope.cwd = info.cwd;
      this.emitEvent("turn.completed", { scope, reason });
      return;
    }
    if (event.type === "tool.result") {
      const callId = typeof event.callId === "string" ? event.callId : undefined;
      const toolName = typeof event.name === "string" ? event.name : (callId ? this.toolNames.get(callId) : undefined) ?? "unknown";
      const scope = { sessionId, backend };
      if (callId && callId.length <= 256) scope.callId = callId;
      if (event.turn !== undefined && event.turn !== null) scope.turnId = String(event.turn);
      this.emitEvent("agent.toolDone", { scope, toolName: cleanLine(toolName).slice(0, 64), isError: event.isError === true });
    }
  }

  #rememberTool(callId, name) {
    if (this.toolNames.size >= MAX_TOOL_NAMES) this.toolNames.delete(this.toolNames.keys().next().value);
    this.toolNames.set(callId, name);
  }

  /**
   * Executes opt-in `composer.beforeSend` hooks sequentially (1 round) within a hard total deadline.
   * Always fails open on timeout, error, degraded plugin or malformed return.
   */
  async runBeforeSend({ plugins, scope, text, attachments = [], locale = "" }) {
    const L = this.core.limits;
    const deadline = performance.now() + L.beforeSendTimeoutMs;
    const originalStartsWithSlash = text.trimStart().startsWith("/");
    let currentText = text;
    let modified = false;
    let lastWarning;
    let byPkg;
    const timedOut = [];

    for (const pkg of plugins) {
      const startedAt = performance.now();
      const remaining = deadline - startedAt;
      // Total budget already exhausted by an earlier hook: fail-open without blaming unrun plugins.
      if (remaining <= 0) break;
      const rec = this.core.plugin(pkg);
      if (!rec || this.core.stateOf(rec) !== "ok") continue;
      if (!rec.parsed.capabilities?.includes("before-send")) continue;
      if (!pluginSupportsBackend(rec.parsed, scope?.backend)) continue;
      const reg = this.core.registration(pkg, "beforeSend", "default");
      if (!reg) continue;
      const origin = { uid: rec.uid, stamp: rec.stamp, token: reg.token };
      const stillCurrent = () => {
        const now = this.core.plugin(pkg);
        return !this.disposed && now !== undefined && this.core.stateOf(now) === "ok"
          && now.uid === origin.uid && now.stamp === origin.stamp
          && this.core.registration(pkg, "beforeSend", "default")?.token === origin.token;
      };
      const controller = new AbortController();
      let res;
      try {
        res = await withTimeout(
          this.inHook.run({ pkg, event: "composer.beforeSend" }, () =>
            call(reg.def, {
              text: currentText,
              scope: { ...scope },
              attachments: attachments.map((a) => ({ ...a })),
              locale,
            }, { signal: controller.signal })),
          Math.max(1, Math.ceil(remaining)),
        );
      } catch (error) {
        controller.abort();
        if (error?.timeout) timedOut.push(pkg);
        if (stillCurrent()) {
          this.core.violation(pkg, error?.timeout ? "timeout" : "plugin-error", `onBeforeSend: ${errorText(error)}`);
        }
        continue;
      }
      // Synchronous blocking inside `call()` resolves before `withTimeout` arms its timer;
      // measure real elapsed time so the blocking plugin itself is blamed and fails open.
      const elapsed = performance.now() - startedAt;
      if (elapsed > remaining) {
        controller.abort();
        timedOut.push(pkg);
        if (stillCurrent()) {
          this.core.violation(pkg, "timeout", `onBeforeSend: timed out (${Math.round(elapsed)}ms)`);
        }
        break;
      }
      if (!stillCurrent()) continue;
      if (res === undefined || res === null) {
        this.core.success(pkg);
        continue;
      }
      const parsed = validateBeforeSendResult(res, originalStartsWithSlash, L);
      if (parsed.error) {
        this.core.violation(pkg, "bad-hook", `onBeforeSend: ${parsed.error}`);
        continue;
      }
      this.core.success(pkg);
      if (parsed.warning !== undefined) {
        lastWarning = parsed.warning;
        byPkg = pkg;
      }
      if (parsed.allow === false) {
        return {
          v: PROTOCOL,
          allow: false,
          ...(parsed.warning !== undefined ? { warning: parsed.warning } : {}),
          byPkg: pkg,
          ...(timedOut.length > 0 ? { timedOut } : {}),
        };
      }
      if (parsed.modifiedText !== undefined && parsed.modifiedText !== currentText) {
        currentText = parsed.modifiedText;
        modified = true;
        byPkg = pkg;
      }
      if (parsed.confirmPrompt !== undefined) {
        return {
          v: PROTOCOL,
          allow: true,
          ...(modified ? { modifiedText: currentText } : {}),
          ...(parsed.warning !== undefined ? { warning: parsed.warning } : lastWarning !== undefined ? { warning: lastWarning } : {}),
          confirmPrompt: parsed.confirmPrompt,
          byPkg: pkg,
          ...(timedOut.length > 0 ? { timedOut } : {}),
        };
      }
    }

    return {
      v: PROTOCOL,
      allow: true,
      ...(modified ? { modifiedText: currentText } : {}),
      ...(lastWarning !== undefined ? { warning: lastWarning } : {}),
      ...(byPkg !== undefined ? { byPkg } : {}),
      ...(timedOut.length > 0 ? { timedOut } : {}),
    };
  }

  dispose() {
    this.disposed = true;
    this.eventBuckets.clear();
    this.appEventBuckets.clear();
    this.toolNames.clear();
    this.inHook.disable();
  }
}

function validateBeforeSendResult(res, originalStartsWithSlash, L) {
  if (!isPlainObject(res) || typeof res.allow !== "boolean") {
    return { error: "result must be an object with boolean allow" };
  }
  const out = { allow: res.allow };
  if (res.modifiedText !== undefined) {
    if (typeof res.modifiedText !== "string") return { error: "modifiedText must be a string" };
    const cleaned = cleanBlock(res.modifiedText);
    if (cleaned === "" || utf8Bytes(cleaned) > L.beforeSendTextBytes) {
      return { error: `modifiedText must be 1..${L.beforeSendTextBytes} bytes` };
    }
    if (!originalStartsWithSlash && cleaned.trimStart().startsWith("/")) {
      return { error: "beforeSend cannot rewrite plain text into a slash command" };
    }
    out.modifiedText = cleaned;
  }
  if (res.warning !== undefined) {
    if (typeof res.warning !== "string") return { error: "warning must be a string" };
    const w = cleanLine(res.warning);
    if (w !== "") out.warning = chars(w) > L.beforeSendWarningChars ? truncateChars(w, L.beforeSendWarningChars) : w;
  }
  if (res.confirmPrompt !== undefined) {
    if (typeof res.confirmPrompt !== "string") return { error: "confirmPrompt must be a string" };
    const c = cleanLine(res.confirmPrompt);
    if (c !== "") out.confirmPrompt = chars(c) > L.beforeSendConfirmChars ? truncateChars(c, L.beforeSendConfirmChars) : c;
  }
  return out;
}

/** Validates request body of POST /dsh-go/v1/hooks/before-send. */
export function parseBeforeSendBody(body, L = LIMITS) {
  if (!isPlainObject(body)) return { error: "body must be an object" };
  if (body.v !== PROTOCOL) return { error: `v must be ${PROTOCOL}`, code: Number.isInteger(body.v) ? "unsupported-version" : "bad-request" };
  if (!Array.isArray(body.plugins) || body.plugins.length > L.beforeSendPluginsMax) {
    return { error: `plugins must be an array of at most ${L.beforeSendPluginsMax} package names` };
  }
  const plugins = [];
  for (const p of body.plugins) {
    if (typeof p !== "string" || !PKG.test(p)) return { error: "invalid package name in plugins" };
    if (!plugins.includes(p)) plugins.push(p);
  }
  const scope = normalizeScope(body.scope);
  if (scope === undefined) return { error: "invalid scope" };
  if (typeof body.text !== "string") return { error: "text must be a string" };
  if (utf8Bytes(body.text) > L.beforeSendTextBytes) return { error: `text exceeds ${L.beforeSendTextBytes} bytes`, status: 413, code: "too-large" };
  const attachments = [];
  if (body.attachments !== undefined) {
    if (!Array.isArray(body.attachments) || body.attachments.length > 16) return { error: "attachments must be an array of at most 16 descriptors" };
    for (const a of body.attachments) {
      if (!isPlainObject(a) || typeof a.name !== "string") return { error: "attachment descriptor requires name" };
      const item = { name: truncateChars(cleanLine(a.name), 128) };
      if (typeof a.mediaType === "string" && a.mediaType.length <= 128) item.mediaType = a.mediaType;
      if (typeof a.bytes === "number" && Number.isSafeInteger(a.bytes) && a.bytes >= 0) item.bytes = a.bytes;
      attachments.push(item);
    }
  }
  const locale = typeof body.locale === "string" && body.locale.length <= 35 ? body.locale : "";
  return { plugins, scope: scope.scope, text: body.text, attachments, locale };
}
