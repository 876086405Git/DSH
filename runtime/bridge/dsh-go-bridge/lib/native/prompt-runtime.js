// NA v1.5 lightweight prompt runtime: single-use promptId tokens bound to an exact invocation
// snapshot, stream and callback registration; enforces value validation and forbids prompt loops.
import { randomBytes } from "node:crypto";
import { LIMITS } from "./limits.js";
import { chars, cleanBlock, isPlainObject } from "./util.js";

const TOKEN = /^[A-Za-z0-9_-]{32}$/;

export class PromptRuntime {
  constructor(core, { fail }) {
    this.core = core;
    this.fail = fail;
    this.requests = new Map(); // promptId -> entry
    this.off = core.onChanged(() => {
      for (const e of [...this.requests.values()]) if (!this.alive(e)) this.revoke(e);
    });
  }

  /** Captures plugin/registration tokens and own callback functions before user code runs. */
  captureInvocation(rec, { kind, registration, viewReg, handler }) {
    const actions = viewReg?.def.actions;
    return {
      origin: { uid: rec.uid, stamp: rec.stamp, kind, token: registration.token },
      viewReg: viewReg && {
        kind: viewReg.kind,
        token: viewReg.token,
        actions: new Map(Object.getOwnPropertyNames(actions ?? {}).map((k) => [k, actions[k]])),
      },
      handler: handler && { token: handler.token, fn: handler.def },
    };
  }

  originAlive(pkg, id, origin) {
    const rec = this.core.plugin(pkg);
    return origin && rec && this.core.stateOf(rec) === "ok"
      && rec.uid === origin.uid && rec.stamp === origin.stamp
      && this.core.registration(pkg, origin.kind, id)?.token === origin.token;
  }

  alive(e) {
    return this.requests.get(e.promptId) === e
      && e.conn.helloed && !e.conn.ws.closed && e.conn.features?.includes("prompt")
      && this.originAlive(e.pkg, e.id, e.origin)
      && this.core.registration(e.pkg, e.kind, e.id)?.token === e.token;
  }

  /** Binds `prompt` effects to a single-use server-issued promptId on the calling stream. */
  bind(effects, rec, conn, scope, locale, source, issues, invocation) {
    const L = this.core.limits;
    return effects.filter((effect) => {
      if (effect.type !== "prompt") return true;
      const reject = (message) => {
        issues.push({ path: "/runtime/effects", code: "bad-effect", severity: "warn", message });
        return false;
      };
      if (!this.originAlive(rec.pkg, source.id, invocation?.origin)) return reject("prompt invocation registration was unloaded or changed");
      if (!conn?.helloed || conn.ws.closed || !conn.features?.includes("prompt")) return reject("prompt needs a live prompt stream");
      if (this.requests.size >= L.promptRequests || [...this.requests.values()].some((e) => e.conn === conn)) {
        return reject("a prompt is already active or the host is busy");
      }
      let kind = invocation.viewReg?.kind ?? "panels";
      let reg = invocation.viewReg;
      let fn = reg?.actions.get(effect.action);
      if (typeof fn !== "function") { kind = "handlers"; reg = invocation.handler; fn = reg?.fn; }
      if (typeof fn !== "function") return reject("prompt callback was not registered at invocation");
      if (this.core.registration(rec.pkg, kind, source.id)?.token !== reg.token) return reject("prompt callback registration was unloaded or changed");

      const promptId = randomBytes(24).toString("base64url");
      const entry = {
        promptId,
        pkg: rec.pkg,
        origin: invocation.origin,
        conn,
        scope,
        locale,
        surface: source.surface,
        id: source.id,
        action: effect.action,
        fields: effect.fields,
        kind,
        token: reg.token,
        fn,
        timer: undefined,
      };
      this.requests.set(promptId, entry);
      if (!this.alive(entry)) { this.revoke(entry); return reject("prompt callback was unloaded"); }
      entry.timer = setTimeout(() => this.revoke(entry), L.promptRequestMs);
      entry.timer.unref?.();
      effect.promptId = promptId;
      return true;
    });
  }

  /** Validates and consumes a promptId on POST /dsh-go/v1/invoke continuation. */
  consume(promptId, body, conn) {
    if (typeof promptId !== "string" || !TOKEN.test(promptId)) this.fail(400, "bad-request", "invalid promptId");
    const entry = this.requests.get(promptId);
    if (!entry || entry.conn !== conn || entry.pkg !== body.pkg || entry.id !== body.id
      || entry.surface !== body.surface || entry.action !== body.action) {
      this.fail(404, "not-found", "no active prompt");
    }
    if (!this.alive(entry)) {
      this.revoke(entry);
      this.fail(410, "cancelled", "prompt expired");
    }
    const val = body.value;
    if (!isPlainObject(val) || typeof val.submitted !== "boolean") {
      this.fail(400, "bad-request", "prompt value must be { submitted: boolean, values? }");
    }
    let cleanValue;
    if (!val.submitted) {
      cleanValue = { submitted: false };
    } else {
      if (!isPlainObject(val.values)) this.fail(400, "bad-request", "submitted prompt requires values object");
      const values = {};
      for (const field of entry.fields) {
        const raw = val.values[field.name];
        if (field.type === "text") {
          if (raw === undefined || raw === null) {
            if (field.required) this.fail(400, "bad-request", `prompt field ${field.name} is required`);
            continue;
          }
          if (typeof raw !== "string") this.fail(400, "bad-request", `prompt field ${field.name} must be a string`);
          const text = cleanBlock(raw);
          if (text.trim() === "") {
            if (field.required) this.fail(400, "bad-request", `prompt field ${field.name} is required`);
            continue;
          }
          const max = field.maxLength ?? LIMITS.promptTextMaxChars;
          if (chars(text) > max) this.fail(400, "bad-request", `prompt field ${field.name} exceeds ${max} characters`);
          values[field.name] = text;
          continue;
        }
        if (raw === undefined || raw === null || raw === "") {
          if (field.required) this.fail(400, "bad-request", `prompt field ${field.name} is required`);
          continue;
        }
        if (field.type === "number") {
          if (typeof raw !== "number" || !Number.isFinite(raw)) this.fail(400, "bad-request", `prompt field ${field.name} must be a finite number`);
          if (field.min !== undefined && raw < field.min) this.fail(400, "bad-request", `prompt field ${field.name} is below min`);
          if (field.max !== undefined && raw > field.max) this.fail(400, "bad-request", `prompt field ${field.name} is above max`);
          values[field.name] = raw;
        } else if (field.type === "toggle") {
          if (typeof raw !== "boolean") this.fail(400, "bad-request", `prompt field ${field.name} must be a boolean`);
          values[field.name] = raw;
        } else if (field.type === "select") {
          if (typeof raw !== "string" || !field.options.some((o) => o.value === raw)) {
            this.fail(400, "bad-request", `prompt field ${field.name} must match an option`);
          }
          values[field.name] = raw;
        }
      }
      cleanValue = { submitted: true, values };
    }
    this.revoke(entry);
    return {
      fn: entry.fn,
      kind: entry.kind,
      token: entry.token,
      origin: entry.origin,
      scope: entry.scope,
      locale: entry.locale,
      value: cleanValue,
    };
  }

  revoke(entry) {
    if (this.requests.get(entry.promptId) !== entry) return;
    this.requests.delete(entry.promptId);
    clearTimeout(entry.timer);
  }

  drop(conn) {
    for (const e of [...this.requests.values()]) if (e.conn === conn) this.revoke(e);
  }

  dispose() {
    this.off();
    for (const e of [...this.requests.values()]) this.revoke(e);
  }
}
