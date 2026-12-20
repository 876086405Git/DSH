// Effect whitelist (docs/design/native-plugins-protocol.md §5): shorthand expansion, validation
// and normalization of what a handler returns, and of manifest static effects.
import { capabilityEffect, EFFECT_FEATURES, hostRootEffect, pickerEffect, PICKER_TYPES } from "./capabilities.js";
import { LIMITS } from "./limits.js";
import { chars, cleanBlock, cleanLine, isPlainObject, toJson, truncateChars } from "./util.js";

export const STATIC_TYPES = new Set(["insert", "command", "open", "link", "toast", "copy"]);
export const ALL_TYPES = new Set([...STATIC_TYPES, "refresh", "patch"]);
/** What a deferred result may carry (protocol §4.7): no command / open / link / refresh. */
export const DEFERRED_TYPES = new Set(["insert", "copy", "toast", "patch"]);
const SHORTHAND = ["insert", "command", "open", "link", "toast", "copy", "refresh", "patch"];
const COMMAND = /^[A-Za-z0-9][A-Za-z0-9._:-]{0,63}$/;
const PAGE = /^(?:panel:([A-Za-z0-9][A-Za-z0-9_.-]{0,39})|canvas:([A-Za-z0-9][A-Za-z0-9_.-]{0,39})|[a-z][a-z0-9-]{0,31})$/;
const ID = /^[A-Za-z0-9][A-Za-z0-9_.-]{0,39}$/;
const ACTION_ID = /^[A-Za-z0-9][A-Za-z0-9_.:-]{0,63}$/;
const FIELD_NAME = /^[A-Za-z0-9][A-Za-z0-9_.-]{0,31}$/;
const PARAM_KEY = /^[A-Za-z0-9_.-]{1,40}$/;
const FORBIDDEN_KEYS = new Set(["__proto__", "prototype", "constructor"]);
const CTRL = /[\u0000-\u001f\u007f]/;
const TERMINAL_FORBIDDEN = /[\u0000-\u0008\u000a-\u001f\u007f]/; // forbids \r, \n, \x03, \x04, \x1b, NUL, etc.
const STAGE_TOKEN = /^[A-Za-z0-9_-]{32}$/;
const MIME = /^[a-z0-9][a-z0-9!#$&^_.+-]{0,63}\/[a-z0-9][a-z0-9!#$&^_.+-]{0,63}$/i;
const ASSET_EXT = /\.(?:png|jpe?g|webp|gif)$/i;
const SESSION_DETAIL_TABS = new Set(["overview", "progress", "files", "subagents", "plugins"]);
const SETTINGS_SECTIONS = new Set(["ai", "abilities", "appearance", "general", "hosts", "help", "plugins"]);
const PROMPT_FIELD_TYPES = new Set(["text", "number", "toggle", "select"]);

/** Handler return value -> list of raw effect candidates. Returns undefined for a malformed shape. */
export function expand(result) {
  if (result === undefined || result === null) return [];
  const list = Array.isArray(result) ? result : [result];
  const out = [];
  for (const item of list) {
    if (!isPlainObject(item)) return undefined;
    if (typeof item.type === "string") { out.push(item); continue; }
    const keys = Object.keys(item).filter((k) => SHORTHAND.includes(k));
    if (keys.length === 0) return undefined;
    for (const k of keys) out.push(fromShorthand(k, item[k]));
  }
  return out;
}

function fromShorthand(key, v) {
  switch (key) {
    case "insert": case "toast": case "copy": return { type: key, text: v };
    case "link": return { type: "link", url: v };
    case "open": return isPlainObject(v)
      ? { type: "open", page: v.page, ...(v.params !== undefined ? { params: v.params } : {}) }
      : { type: "open", page: v };
    case "command": return isPlainObject(v) ? { type: "command", name: v.name, args: v.args } : { type: "command", name: v };
    case "refresh": return v === true ? { type: "refresh" } : { type: "refresh", id: v };
    case "patch": return { type: "patch", data: v };
  }
  return { type: key };
}

function safeRelPath(s) {
  if (typeof s !== "string" || s.length === 0 || s.length > 512 || s.startsWith("/") || s.includes("\\") || CTRL.test(s)) return false;
  return !s.split("/").some((seg) => seg === "" || seg === "." || seg === "..");
}

function validateOpenParams(page, raw) {
  if (!isPlainObject(raw)) return { error: "open.params must be an object" };
  const json = toJson(raw);
  if (json === undefined || json.bytes > LIMITS.openParamsBytes) return { error: `open.params exceeds ${LIMITS.openParamsBytes} bytes` };
  const out = {};
  const keys = Object.keys(raw);
  if (page === "terminal") {
    for (const k of keys) {
      if (k !== "cwd" && k !== "initialInput") return { error: `open(terminal) does not accept params.${k}` };
    }
    if (raw.cwd !== undefined) {
      if (typeof raw.cwd !== "string" || raw.cwd.length === 0 || raw.cwd.length > 512 || CTRL.test(raw.cwd)) {
        return { error: "open(terminal).params.cwd must be 1-512 printable characters" };
      }
      out.cwd = raw.cwd;
    }
    if (raw.initialInput !== undefined) {
      // Never permit newlines, ESC, Ctrl-C or Ctrl-D to auto-execute or inject into a PTY.
      if (typeof raw.initialInput !== "string" || raw.initialInput.length === 0 || chars(raw.initialInput) > LIMITS.terminalInputChars || TERMINAL_FORBIDDEN.test(raw.initialInput)) {
        return { error: `open(terminal).params.initialInput must be 1-${LIMITS.terminalInputChars} characters without newlines or control sequences` };
      }
      out.initialInput = raw.initialInput;
    }
  } else if (page === "session") {
    for (const k of keys) if (k !== "sessionId" && k !== "messageId") return { error: `open(session) does not accept params.${k}` };
    if (typeof raw.sessionId !== "string" || raw.sessionId.length === 0 || raw.sessionId.length > 256 || CTRL.test(raw.sessionId)) {
      return { error: "open(session).params.sessionId is required" };
    }
    out.sessionId = raw.sessionId;
    if (raw.messageId !== undefined) {
      if (typeof raw.messageId !== "string" || raw.messageId.length === 0 || raw.messageId.length > 256 || CTRL.test(raw.messageId)) {
        return { error: "open(session).params.messageId is invalid" };
      }
      out.messageId = raw.messageId;
    }
  } else if (page === "session-detail") {
    for (const k of keys) if (k !== "sessionId" && k !== "tab") return { error: `open(session-detail) does not accept params.${k}` };
    if (raw.sessionId !== undefined) {
      if (typeof raw.sessionId !== "string" || raw.sessionId.length === 0 || raw.sessionId.length > 256 || CTRL.test(raw.sessionId)) {
        return { error: "open(session-detail).params.sessionId is invalid" };
      }
      out.sessionId = raw.sessionId;
    }
    if (raw.tab !== undefined) {
      if (typeof raw.tab !== "string" || !SESSION_DETAIL_TABS.has(raw.tab)) return { error: "open(session-detail).params.tab is invalid" };
      out.tab = raw.tab;
    }
  } else if (page === "files" || page === "artifacts") {
    for (const k of keys) if (k !== "sessionId" && k !== "path") return { error: `open(${page}) does not accept params.${k}` };
    if (raw.sessionId !== undefined) {
      if (typeof raw.sessionId !== "string" || raw.sessionId.length === 0 || raw.sessionId.length > 256 || CTRL.test(raw.sessionId)) {
        return { error: `open(${page}).params.sessionId is invalid` };
      }
      out.sessionId = raw.sessionId;
    }
    if (raw.path !== undefined) {
      if (!safeRelPath(raw.path)) return { error: `open(${page}).params.path must be a safe relative path` };
      out.path = raw.path;
    }
  } else if (page === "settings") {
    for (const k of keys) if (k !== "section") return { error: `open(settings) does not accept params.${k}` };
    if (raw.section !== undefined) {
      if (typeof raw.section !== "string" || !SETTINGS_SECTIONS.has(raw.section)) return { error: "open(settings).params.section is invalid" };
      out.section = raw.section;
    }
  } else if (page.startsWith("panel:") || page.startsWith("canvas:")) {
    if (keys.length > LIMITS.openPanelParamsKeys) return { error: `open(${page}).params allows at most ${LIMITS.openPanelParamsKeys} keys` };
    if (json.bytes > LIMITS.openPanelParamsBytes) return { error: `open(${page}).params exceeds ${LIMITS.openPanelParamsBytes} bytes` };
    for (const k of keys) {
      if (!PARAM_KEY.test(k) || FORBIDDEN_KEYS.has(k)) return { error: `invalid open param key ${k}` };
      const v = raw[k];
      if (typeof v === "string") {
        if (v.length > 512 || v.includes("\0")) return { error: `open.params.${k} string is invalid` };
      } else if (typeof v === "number") {
        if (!Number.isFinite(v)) return { error: `open.params.${k} must be finite` };
      } else if (typeof v !== "boolean") {
        return { error: `open.params.${k} must be a scalar` };
      }
      out[k] = v;
    }
  } else {
    return { error: `open.params is not supported for page ${page}` };
  }
  return Object.keys(out).length > 0 ? { params: out } : {};
}

function attachEffect(e, opts) {
  const unknown = (message) => ({ issue: { code: "unknown-effect", message, violation: false } });
  const bad = (message) => ({ issue: { code: "bad-effect", message, violation: true } });
  if (!(opts.capabilities?.declared ?? []).includes("attach")) return unknown(`unknown effect type ${JSON.stringify(e.type)}`);
  if (opts.fileResult) return bad("attach is not allowed in a file selection callback");
  if (!opts.static && !(opts.capabilities?.features ?? []).includes("attach")) return unknown("attach is not supported by this app; dropped");
  if (typeof e.src !== "string") return bad("attach.src must be asset:<path> or stage:<token>");
  if (e.src.startsWith("stage:")) {
    if (opts.static) return bad("attach stage: cannot be used in a static manifest effect");
    if (!opts.deferred && opts.userGesture !== true) return bad("attach stage: needs an explicit user gesture");
    if (!STAGE_TOKEN.test(e.src.slice("stage:".length))) return bad("attach stage token is invalid");
  } else if (e.src.startsWith("asset:")) {
    const rel = e.src.slice("asset:".length);
    if (!safeRelPath(rel) || !ASSET_EXT.test(rel)) return bad("attach asset: must be a safe image path inside assets");
  } else {
    return bad("attach.src must start with asset: or stage:");
  }
  if (typeof e.name !== "string") return bad("attach.name must be a string");
  const name = truncateChars(cleanLine(e.name.split(/[\\/]/).at(-1) ?? "").replace(/[\u0000-\u001f\u007f]/g, ""), LIMITS.attachmentNameChars);
  if (!name) return bad("attach.name is empty");
  let mediaType;
  if (e.mediaType !== undefined) {
    if (typeof e.mediaType !== "string" || !MIME.test(e.mediaType)) return bad("attach.mediaType must be a valid MIME type");
    mediaType = e.mediaType;
  }
  return { effect: { type: "attach", src: e.src, name, ...(mediaType === undefined ? {} : { mediaType }) } };
}

function promptEffect(e, opts) {
  const unknown = (message) => ({ issue: { code: "unknown-effect", message, violation: false } });
  const bad = (message) => ({ issue: { code: "bad-effect", message, violation: true } });
  if (opts.static || opts.deferred || opts.fileResult || opts.promptResult) {
    return bad("prompt is only allowed in an immediate non-prompt invoke result");
  }
  if (opts.capabilities !== undefined && !(opts.capabilities.features ?? []).includes("prompt")) {
    return unknown("prompt is not supported by this app; dropped");
  }
  if (opts.userGesture !== true) return bad("prompt needs an explicit user gesture");
  if (typeof e.action !== "string" || !ACTION_ID.test(e.action)) return bad("prompt.action must be a 1-64 character callback action id");
  if (typeof e.title !== "string") return bad("prompt.title must be a string");
  const title = cleanLine(e.title);
  if (!title || chars(title) > LIMITS.textChars.promptTitle) return bad(`prompt.title must be 1-${LIMITS.textChars.promptTitle} characters`);
  const out = { type: "prompt", action: e.action, title };
  if (e.description !== undefined) {
    if (typeof e.description !== "string") return bad("prompt.description must be a string");
    const description = cleanLine(e.description);
    if (!description || chars(description) > LIMITS.textChars.promptDescription) return bad(`prompt.description must be 1-${LIMITS.textChars.promptDescription} characters`);
    out.description = description;
  }
  if (e.submitLabel !== undefined) {
    if (typeof e.submitLabel !== "string") return bad("prompt.submitLabel must be a string");
    const submitLabel = cleanLine(e.submitLabel);
    if (!submitLabel || chars(submitLabel) > LIMITS.textChars.promptSubmit) return bad(`prompt.submitLabel must be 1-${LIMITS.textChars.promptSubmit} characters`);
    out.submitLabel = submitLabel;
  }
  if (!Array.isArray(e.fields) || e.fields.length < 1 || e.fields.length > LIMITS.promptMaxFields) {
    return bad(`prompt.fields must have 1-${LIMITS.promptMaxFields} fields`);
  }
  const fields = [];
  const seenNames = new Set();
  for (const raw of e.fields) {
    if (!isPlainObject(raw)) return bad("prompt field must be an object");
    if (typeof raw.name !== "string" || !FIELD_NAME.test(raw.name) || FORBIDDEN_KEYS.has(raw.name) || seenNames.has(raw.name)) {
      return bad("prompt field name must be unique and match ^[A-Za-z0-9][A-Za-z0-9_.-]{0,31}$");
    }
    if (typeof raw.type !== "string" || !PROMPT_FIELD_TYPES.has(raw.type)) {
      return bad("prompt field type must be text, number, toggle or select");
    }
    if (typeof raw.label !== "string") return bad("prompt field label must be a string");
    const label = cleanLine(raw.label);
    if (!label || chars(label) > LIMITS.textChars.promptFieldLabel) return bad(`prompt field label must be 1-${LIMITS.textChars.promptFieldLabel} characters`);
    seenNames.add(raw.name);
    const field = { name: raw.name, type: raw.type, label };
    if (raw.required !== undefined) {
      if (typeof raw.required !== "boolean") return bad("prompt field required must be a boolean");
      if (raw.required) field.required = true;
    }
    if (raw.placeholder !== undefined) {
      if (raw.type !== "text" && raw.type !== "number") return bad("placeholder is only allowed on text/number fields");
      if (typeof raw.placeholder !== "string") return bad("placeholder must be a string");
      const ph = cleanLine(raw.placeholder);
      if (!ph || chars(ph) > LIMITS.textChars.promptPlaceholder) return bad(`placeholder must be 1-${LIMITS.textChars.promptPlaceholder} characters`);
      field.placeholder = ph;
    }
    if (raw.type === "text") {
      const maxLength = raw.maxLength === undefined ? LIMITS.promptTextMaxChars : raw.maxLength;
      if (!Number.isInteger(maxLength) || maxLength < 1 || maxLength > LIMITS.promptTextMaxChars) {
        return bad(`text field maxLength must be 1..${LIMITS.promptTextMaxChars}`);
      }
      if (raw.maxLength !== undefined) field.maxLength = maxLength;
      if (raw.default !== undefined) {
        if (typeof raw.default !== "string" || chars(raw.default) > maxLength) return bad("text field default exceeds maxLength");
        field.default = cleanBlock(raw.default);
      }
    } else if (raw.type === "number") {
      if (raw.min !== undefined) {
        if (typeof raw.min !== "number" || !Number.isFinite(raw.min)) return bad("number field min must be finite");
        field.min = raw.min;
      }
      if (raw.max !== undefined) {
        if (typeof raw.max !== "number" || !Number.isFinite(raw.max)) return bad("number field max must be finite");
        field.max = raw.max;
      }
      if (field.min !== undefined && field.max !== undefined && field.min > field.max) return bad("number field min must be <= max");
      if (raw.default !== undefined) {
        if (typeof raw.default !== "number" || !Number.isFinite(raw.default)
          || (field.min !== undefined && raw.default < field.min) || (field.max !== undefined && raw.default > field.max)) {
          return bad("number field default is out of range");
        }
        field.default = raw.default;
      }
    } else if (raw.type === "toggle") {
      if (raw.default !== undefined) {
        if (typeof raw.default !== "boolean") return bad("toggle field default must be a boolean");
        field.default = raw.default;
      }
    } else if (raw.type === "select") {
      if (!Array.isArray(raw.options) || raw.options.length < 1 || raw.options.length > LIMITS.promptOptionsMax) {
        return bad(`select field requires 1-${LIMITS.promptOptionsMax} options`);
      }
      const optsList = [];
      const seenOpt = new Set();
      for (const o of raw.options) {
        if (!isPlainObject(o) || typeof o.value !== "string" || o.value.length === 0 || o.value.length > 64 || seenOpt.has(o.value) || typeof o.label !== "string") {
          return bad("select option needs unique value (1-64 chars) and label");
        }
        const ol = cleanLine(o.label);
        if (!ol || chars(ol) > LIMITS.textChars.promptFieldLabel) return bad("select option label is invalid");
        seenOpt.add(o.value);
        optsList.push({ value: o.value, label: ol });
      }
      field.options = optsList;
      if (raw.default !== undefined) {
        if (typeof raw.default !== "string" || !seenOpt.has(raw.default)) return bad("select field default must match an option value");
        field.default = raw.default;
      }
    }
    fields.push(field);
  }
  out.fields = fields;
  const json = toJson(out);
  if (json === undefined || json.bytes > LIMITS.promptBytes) return bad(`prompt exceeds ${LIMITS.promptBytes} bytes`);
  return { effect: json.value };
}

/**
 * Validates one effect. `opts`: { panels: Set<panel id>, canvases?: Set<canvas id>,
 * canvasFallbacks?: Map<canvas id, panel id>, source?: view id the tap came from,
 * static?: true for manifest effects, deferred?: true, fileResult?: true, promptResult?: true }.
 * Returns { effect } | { issue: {code, message, violation} }.
 */
export function validate(e, opts) {
  const bad = (message) => ({ issue: { code: "bad-effect", message, violation: true } });
  if (!isPlainObject(e) || typeof e.type !== "string") return bad("effect must be an object with a string type");
  if (EFFECT_FEATURES.includes(e.type)) return capabilityEffect(e, opts);   // v1.2, optional
  if (PICKER_TYPES.includes(e.type)) return pickerEffect(e, opts);         // v1.3, optional
  if (e.type === "hostRoot") return hostRootEffect(e, opts);               // v1.4, optional
  if (e.type === "attach") return attachEffect(e, opts);                   // v1.5, optional
  if (e.type === "prompt") return promptEffect(e, opts);                   // v1.5, optional
  if (opts.fileResult && !["patch", "refresh", "toast"].includes(e.type)) return bad(`${e.type} is not allowed in a file selection callback`);
  const allowed = opts.static ? STATIC_TYPES : opts.deferred ? DEFERRED_TYPES : ALL_TYPES;
  if (!ALL_TYPES.has(e.type)) return { issue: { code: "unknown-effect", message: `unknown effect type ${JSON.stringify(e.type).slice(0, 40)}`, violation: false } };
  if (!allowed.has(e.type)) return bad(opts.deferred ? `${e.type} is not allowed in a deferred result (only insert, copy, toast, patch)` : `${e.type} is not allowed here`);
  const ownPanel = (id) => typeof id === "string" && ID.test(id) && opts.panels.has(id);
  switch (e.type) {
    case "insert": case "copy": {
      if (typeof e.text !== "string") return bad(`${e.type}.text must be a string`);
      const text = cleanBlock(e.text);
      const max = e.type === "insert" ? LIMITS.insertChars : LIMITS.copyChars;
      if (text === "" || chars(text) > max) return bad(`${e.type}.text must be 1-${max} characters`);
      return { effect: { type: e.type, text } };
    }
    case "toast": {
      if (typeof e.text !== "string") return bad("toast.text must be a string");
      const text = cleanLine(e.text);
      if (text === "") return bad("toast.text is empty");
      if (chars(text) > LIMITS.textChars.toast) {
        return { effect: { type: "toast", text: truncateChars(text, LIMITS.textChars.toast) },
          issue: { code: "too-long", message: `toast exceeds ${LIMITS.textChars.toast} characters; truncated`, violation: false } };
      }
      return { effect: { type: "toast", text } };
    }
    case "command": {
      // Permission selection belongs to the user, never to a native effect.
      if (e.name === "permission") return bad("native effects cannot select permission presets");
      if (typeof e.name !== "string" || !COMMAND.test(e.name)) return bad("command.name is not a command name (no leading /)");
      if (e.args !== undefined && (typeof e.args !== "string" || chars(e.args) > LIMITS.commandArgsChars)) return bad(`command.args must be a string of <= ${LIMITS.commandArgsChars} characters`);
      return { effect: e.args === undefined || e.args === "" ? { type: "command", name: e.name } : { type: "command", name: e.name, args: cleanBlock(e.args) } };
    }
    case "open": {
      const m = typeof e.page === "string" ? PAGE.exec(e.page) : null;
      if (!m) return bad("open.page must be an app page id, panel:<id> or canvas:<id>");
      let targetPage = e.page;
      if (m[1] !== undefined && !opts.panels.has(m[1])) return bad(`open.page names a panel this plugin does not declare: ${m[1]}`);
      if (m[2] !== undefined) {
        if (!(opts.canvases?.has(m[2]))) return bad(`open.page names a canvas this plugin does not declare: ${m[2]}`);
        if (!opts.static && opts.capabilities !== undefined && !(opts.capabilities.features ?? []).includes("canvas")) {
          const fallback = opts.canvasFallbacks?.get(m[2]);
          if (fallback !== undefined && opts.panels.has(fallback)) targetPage = `panel:${fallback}`;
          else return { issue: { code: "unknown-effect", message: "canvas is not supported by this app; dropped", violation: false } };
        }
      }
      if (e.params !== undefined) {
        const p = validateOpenParams(targetPage, e.params);
        if (p.error) return bad(p.error);
        if (p.params !== undefined) {
          if (!opts.static && opts.capabilities !== undefined && !(opts.capabilities.features ?? []).includes("open-params")) {
            if (targetPage === "session") {
              return { issue: { code: "unknown-effect", message: "open-params is not supported by this app; dropped", violation: false } };
            }
            return {
              effect: { type: "open", page: targetPage },
              issue: { code: "unknown-effect", message: "open-params is not supported by this app; params dropped", violation: false },
            };
          }
          return { effect: { type: "open", page: targetPage, params: p.params } };
        }
      }
      if (targetPage === "session") return bad("open(session).params.sessionId is required");
      return { effect: { type: "open", page: targetPage } };
    }
    case "link": {
      if (typeof e.url !== "string" || e.url.length > LIMITS.linkChars) return bad(`link.url must be a string of <= ${LIMITS.linkChars} characters`);
      let url;
      try { url = new URL(e.url); } catch { return bad("link.url is not a URL"); }
      if (url.protocol !== "https:") return bad("link.url must be https");
      if (url.username !== "" || url.password !== "") return bad("link.url must not carry credentials");
      if (url.href.length > LIMITS.linkChars) return bad(`link.url must be a string of <= ${LIMITS.linkChars} characters`);
      return { effect: { type: "link", url: url.href } };
    }
    case "refresh": {
      const id = e.id ?? opts.source;
      if (!ownPanel(id)) return bad("refresh needs one of this plugin's panels (id, or a tap from a panel)");
      return { effect: { type: "refresh", id } };
    }
    case "patch": {
      const id = e.id ?? opts.source;
      if (!ownPanel(id)) return bad("patch needs one of this plugin's panels (id, or a tap from a panel)");
      if (!isPlainObject(e.data)) return bad("patch.data must be an object (JSON Merge Patch)");
      const json = toJson(e.data);
      if (json === undefined || json.bytes > LIMITS.patchBytes) return bad(`patch.data must be JSON of <= ${LIMITS.patchBytes} bytes`);
      return { effect: { type: "patch", id, data: json.value } };
    }
  }
  return bad("unreachable");
}

/**
 * A handler result -> { effects, issues, violation }. Malformed results, structurally bad
 * effects and too many effects count as a violation; unknown types and toast truncation do not.
 */
export function normalize(result, opts) {
  const issues = [];
  const list = expand(result);
  if (list === undefined) {
    return { effects: [], issues: [{ path: "/runtime/effects", code: "bad-effect", severity: "warn", message: "handler returned neither an effect, an effect list nor a shorthand object" }], violation: true };
  }
  let violation = false;
  let promptSeen = false;
  const effects = [];
  for (const [i, raw] of list.entries()) {
    if (effects.length >= LIMITS.effectsPerInvoke) {
      issues.push({ path: `/runtime/effects/${i}`, code: "too-many", severity: "warn", message: `more than ${LIMITS.effectsPerInvoke} effects; the rest were dropped` });
      violation = true;
      break;
    }
    const r = validate(raw, opts);
    if (r.effect?.type === "prompt") {
      if (promptSeen) {
        issues.push({ path: `/runtime/effects/${i}`, code: "bad-effect", severity: "warn", message: "at most one prompt effect per invoke" });
        violation = true;
        continue;
      }
      promptSeen = true;
    }
    if (r.issue) {
      issues.push({ path: `/runtime/effects/${i}`, code: r.issue.code, severity: "warn", message: r.issue.message });
      if (r.issue.violation) violation = true;
    }
    if (r.effect) effects.push(r.effect);
  }
  return { effects, issues, violation };
}

/** SDK alias: handler return value -> { effects, issues, violation } (opts as for normalize). */
export const checkEffects = normalize;

/**
 * Deferred handler result (protocol §4.7): `{ pending: { label?, timeoutMs? } | true, result }`
 * where `result` is a Promise or `(signal) => value | Promise`. Returns undefined when `result`
 * is not a deferred request; otherwise { ok, label?, timeoutMs, work, issues, violation }.
 */
export function splitPending(result) {
  if (!isPlainObject(result) || result.pending === undefined) return undefined;
  const issues = [];
  const p = result.pending;
  const work = result.result;
  const bad = (message) => ({ ok: false, issues: [{ path: "/runtime/pending", code: "bad-effect", severity: "warn", message }], violation: true });
  if (p !== true && !isPlainObject(p)) return bad("pending must be true or { label?, timeoutMs? }");
  if (typeof work !== "function" && !(work !== null && typeof work === "object" && typeof work.then === "function")) {
    return bad("pending needs result: a Promise or (signal) => Promise");
  }
  const extra = Object.keys(result).filter((k) => k !== "pending" && k !== "result");
  if (extra.length > 0) issues.push({ path: "/runtime/pending", code: "bad-effect", severity: "warn", message: `ignored next to pending: ${extra.join(", ").slice(0, 80)}` });
  let label;
  if (isPlainObject(p) && typeof p.label === "string") {
    label = cleanLine(p.label);
    if (label === "") label = undefined;
    else if (chars(label) > LIMITS.pendingLabelChars) {
      label = truncateChars(label, LIMITS.pendingLabelChars);
      issues.push({ path: "/runtime/pending/label", code: "too-long", severity: "warn", message: `pending label exceeds ${LIMITS.pendingLabelChars} characters; truncated` });
    }
  }
  const raw = isPlainObject(p) ? p.timeoutMs : undefined;
  const timeoutMs = typeof raw === "number" && Number.isFinite(raw)
    ? Math.min(LIMITS.pendingMaxMs, Math.max(LIMITS.pendingMinMs, Math.round(raw)))
    : LIMITS.pendingDefaultMs;
  return { ok: true, label, timeoutMs, work, issues, violation: false };
}
