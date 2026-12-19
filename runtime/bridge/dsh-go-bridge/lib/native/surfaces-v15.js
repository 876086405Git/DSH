// NA v1.5 manifest surfaces (Directions A, C, E canvases): pure parsing and per-request rendering.
// Kept separate from manifest.js so legacy v1-v1.4 logic remains small and byte-stable.
import { statSync } from "node:fs";
import { validate as validateEffect } from "./effects.js";
import {
  COMMAND_NAME, FENCE_LANGUAGE, FILE_EXTENSION, ICON, ID, LIMITS, MENTION_PREFIX,
  NEGOTIATED_PLACEMENTS, PLACEMENTS, PRESENTATIONS, RESERVED_COMMANDS, RESERVED_CONTRIBUTION_IDS,
  RESERVED_FENCE_LANGUAGES, RESERVED_MENTION_PREFIXES, SETTINGS_GROUPS, SETTINGS_KINDS,
} from "./limits.js";
import { chars, isPlainObject, parseBackends, parseText, resolveText, truncateChars } from "./util.js";

export const V15_ACTION_SURFACES = [
  "chat.header.actions", "emptyState.starters", "quickPanel.entries", "drawer.shortcuts",
  "files.actions", "diff.actions", "artifacts.actions", "terminal.toolbar", "composer.commands",
];

export const V15_VIEW_SURFACES = ["overview.cards", "composer.docks"];

export const V15_SURFACES = [
  "settings.items",
  ...V15_ACTION_SURFACES,
  "drawer.sessionBadge",
  ...V15_VIEW_SURFACES,
  "composer.mentions",
  "message.fences",
  "canvases",
];

const V15_ITEM_KEYS = {
  "settings.items": new Set(["id", "group", "kind", "label", "subtitle", "icon", "options", "panel", "effect", "defaultValue", "requires", "backends"]),
  "chat.header.actions": new Set(["id", "label", "icon", "effect", "panel", "requires", "backends"]),
  "emptyState.starters": new Set(["id", "title", "subtitle", "icon", "effect", "panel", "requires", "backends"]),
  "quickPanel.entries": new Set(["id", "label", "subtitle", "icon", "effect", "panel", "requires", "backends"]),
  "drawer.shortcuts": new Set(["id", "label", "icon", "effect", "panel", "requires", "backends"]),
  "drawer.sessionBadge": new Set(["id", "requires", "backends"]),
  "overview.cards": new Set(["id", "title", "icon", "view", "requires", "backends"]),
  "files.actions": new Set(["id", "label", "icon", "extensions", "effect", "panel", "requires", "backends"]),
  "diff.actions": new Set(["id", "label", "icon", "effect", "panel", "requires", "backends"]),
  "artifacts.actions": new Set(["id", "label", "icon", "extensions", "effect", "panel", "requires", "backends"]),
  "terminal.toolbar": new Set(["id", "label", "icon", "effect", "panel", "requires", "backends"]),
  "composer.commands": new Set(["id", "name", "label", "description", "hint", "icon", "effect", "panel", "requires", "backends"]),
  "composer.mentions": new Set(["id", "prefix", "label", "icon", "requires", "backends"]),
  "message.fences": new Set(["id", "languages", "label", "icon", "requires", "backends"]),
  "composer.docks": new Set(["id", "title", "icon", "view", "collapsible", "defaultCollapsed", "requires", "backends"]),
  canvases: new Set(["id", "title", "icon", "root", "entry", "placement", "presentation", "fallbackPanel", "requires", "backends"]),
};

const ACTION_LABEL_LIMIT = {
  "chat.header.actions": LIMITS.textChars.headerAction,
  "quickPanel.entries": LIMITS.textChars.quickPanelLabel,
  "drawer.shortcuts": LIMITS.textChars.drawerShortcut,
  "files.actions": LIMITS.textChars.fileAction,
  "diff.actions": LIMITS.textChars.diffAction,
  "artifacts.actions": LIMITS.textChars.artifactAction,
  "terminal.toolbar": LIMITS.textChars.terminalAction,
  "composer.commands": LIMITS.textChars.commandLabel,
};

function parseStaticEffects(rawEffect, panelIds, canvasIds, declaredCaps, at, push) {
  const list = Array.isArray(rawEffect) ? rawEffect : [rawEffect];
  const effects = [];
  let ok = list.length >= 1 && list.length <= LIMITS.effectsPerInvoke;
  if (ok) {
    list.forEach((e, j) => {
      const r = validateEffect(e, { panels: panelIds, canvases: canvasIds, static: true, capabilities: { declared: declaredCaps } });
      if (r.effect) effects.push(r.effect);
      if (r.issue && r.issue.code !== "too-long") {
        ok = false;
        push(at("effect", ...(Array.isArray(rawEffect) ? [j] : [])), "invalid-field", "error", r.issue.message);
      }
    });
  } else {
    push(at("effect"), "invalid-field", "error", `effect must be one effect or 1-${LIMITS.effectsPerInvoke} effects`);
  }
  return ok ? effects : undefined;
}

function parseExtensions(raw, at, push) {
  if (raw === undefined) return undefined;
  if (!Array.isArray(raw) || raw.length === 0 || raw.length > 16) {
    push(at("extensions"), "invalid-field", "error", "extensions must be 1-16 lowercase .ext strings");
    return undefined;
  }
  const out = [];
  raw.forEach((x, j) => {
    if (typeof x === "string" && FILE_EXTENSION.test(x)) { if (!out.includes(x)) out.push(x); }
    else push(at("extensions", j), "invalid-field", "error", "extension must match ^\\.[a-z0-9]{1,12}$");
  });
  return out.length > 0 ? out : undefined;
}

function safeRelSegments(rel) {
  if (typeof rel !== "string" || rel === "" || rel.startsWith("/") || rel.includes("\\") || rel.includes("\0")) return undefined;
  const segs = rel.split("/");
  if (segs.some((s) => s === "" || s === "." || s === ".." || s.startsWith("."))) return undefined;
  return segs;
}

function parseViewFile(pkgDir, rawView, maxBytes, insidePackage, at, push) {
  const file = insidePackage(pkgDir, rawView);
  let st;
  try { st = file === undefined ? undefined : statSync(file); } catch {}
  if (st === undefined || !st.isFile() || !file.endsWith(".json")) {
    push(at("view"), "view-file", "error", "view must be a .json file inside the package");
    return undefined;
  }
  if (st.size > maxBytes) {
    push(at("view"), "view-file", "error", `view file exceeds ${maxBytes} bytes`);
    return undefined;
  }
  return file;
}

function placementFor(placement, caps) {
  const known = placement.filter((p) => !NEGOTIATED_PLACEMENTS.includes(p) || caps.surfaces?.includes(p));
  return known.length > 0 ? known : ["session.tab"];
}

/** Parses one NA v1.5 surface list into `out.items[surface]`. */
export function parseV15Surface(surface, list, ctx) {
  const { m, pkgDir, out, panelIds, canvasIds, declaredCaps, insidePackage, ptr } = ctx;
  const push = (path, code, severity, message) => out.issues.push({ path, code, severity, message });

  if (surface === "canvases") {
    if (m.capabilities === undefined) {
      push(ptr("contributes", "canvases"), "unknown-surface", "warn", "unknown surface canvases; declare dshGo.capabilities to use it");
      return;
    }
    if (!declaredCaps.includes("canvas")) {
      out.items.canvases = [];
      push(ptr("contributes", "canvases"), "invalid-field", "error", "canvases needs the canvas capability");
      return;
    }
  }
  if (!Array.isArray(list)) {
    push(ptr("contributes", surface), "invalid-field", "error", `${surface} must be an array`);
    return;
  }
  out.items[surface] ??= [];
  const cap = LIMITS.perPlugin[surface];
  const seenCommands = new Set();
  const seenPrefixes = new Set();
  const seenLanguages = new Set();

  list.forEach((raw, i) => {
    const at = (...p) => ptr("contributes", surface, i, ...p);
    if (!isPlainObject(raw)) { push(at(), "invalid-field", "error", "entry must be an object"); return; }
    for (const k of Object.keys(raw)) {
      if (!V15_ITEM_KEYS[surface].has(k)) push(at(k), "unknown-field", "warn", `unknown key ${k}`);
    }
    if (typeof raw.id !== "string" || !ID.test(raw.id)) {
      push(at("id"), raw.id === undefined ? "missing-field" : "invalid-field", "error", "id must match ^[A-Za-z0-9][A-Za-z0-9_.-]{0,39}$");
      return;
    }
    if (RESERVED_CONTRIBUTION_IDS.has(raw.id)) {
      push(at("id"), "invalid-field", "error", `id ${raw.id} is reserved`);
      return;
    }
    if (out.ids.has(raw.id)) { push(at("id"), "duplicate-id", "error", `id ${raw.id} is already used by ${out.ids.get(raw.id)}`); return; }
    if (out.items[surface].length >= cap) {
      if (out.items[surface].length === cap) push(at(), "too-many", "warn", `${surface} allows ${cap} per plugin; the rest are ignored`);
      out.items[surface].push(null);
      return;
    }

    const item = { id: raw.id };
    if (raw.icon !== undefined) {
      if (typeof raw.icon === "string" && ICON.test(raw.icon)) item.icon = raw.icon;
      else push(at("icon"), "invalid-field", "error", "icon must match ^[a-z][a-z0-9-]{0,31}$");
    }
    const backends = parseBackends(raw.backends, push, at);
    if (backends !== undefined) item.backends = backends;

    if (surface === "settings.items") {
      if (!SETTINGS_GROUPS.includes(raw.group)) { push(at("group"), "invalid-field", "error", `group must be one of ${SETTINGS_GROUPS.join(", ")}`); return; }
      if (!SETTINGS_KINDS.includes(raw.kind)) { push(at("kind"), "invalid-field", "error", `kind must be one of ${SETTINGS_KINDS.join(", ")}`); return; }
      const label = parseText(raw.label);
      if (label === undefined) { push(at("label"), raw.label === undefined ? "missing-field" : "invalid-field", "error", "label must be a non-empty string or locale map"); return; }
      item.group = raw.group;
      item.kind = raw.kind;
      item.label = label;
      if (raw.subtitle !== undefined) {
        const sub = parseText(raw.subtitle);
        if (sub !== undefined) item.subtitle = sub;
        else push(at("subtitle"), "invalid-field", "error", "subtitle must be a non-empty string or locale map");
      }
      if (raw.kind === "select") {
        if (!Array.isArray(raw.options) || raw.options.length === 0 || raw.options.length > LIMITS.settingsOptionsMax) {
          push(at("options"), "invalid-field", "error", `select requires 1-${LIMITS.settingsOptionsMax} options`);
          return;
        }
        const opts = [];
        const seen = new Set();
        for (let j = 0; j < raw.options.length; j++) {
          const o = raw.options[j];
          const ol = isPlainObject(o) ? parseText(o.label) : undefined;
          if (!isPlainObject(o) || typeof o.value !== "string" || o.value === "" || o.value.length > 64 || seen.has(o.value) || ol === undefined) {
            push(at("options", j), "invalid-field", "error", "option needs unique value (1-64 chars) and label");
            return;
          }
          seen.add(o.value);
          opts.push({ value: o.value, label: ol });
        }
        item.options = opts;
        if (raw.defaultValue !== undefined) {
          if (typeof raw.defaultValue === "string" && seen.has(raw.defaultValue)) item.defaultValue = raw.defaultValue;
          else push(at("defaultValue"), "invalid-field", "error", "defaultValue must match one of options[].value");
        }
      } else if (raw.kind === "toggle") {
        if (raw.defaultValue !== undefined) {
          if (typeof raw.defaultValue === "boolean") item.defaultValue = raw.defaultValue;
          else push(at("defaultValue"), "invalid-field", "error", "toggle defaultValue must be a boolean");
        }
      } else if (raw.kind === "panel") {
        if (raw.effect !== undefined) { push(at("effect"), "invalid-field", "error", "panel settings item cannot also set effect"); return; }
        if (typeof raw.panel !== "string" || !panelIds.has(raw.panel)) {
          push(at("panel"), "invalid-field", "error", "panel must be one of this plugin's panel ids");
          return;
        }
        item.panel = raw.panel;
      } else if (raw.kind === "action") {
        if (raw.panel !== undefined) push(at("panel"), "invalid-field", "error", "use kind: \"panel\" instead of panel on action");
        if (raw.effect !== undefined) {
          const eff = parseStaticEffects(raw.effect, panelIds, canvasIds, declaredCaps, at, push);
          if (eff !== undefined) item.effect = eff;
        }
      }
    } else if (V15_ACTION_SURFACES.includes(surface)) {
      if (surface === "emptyState.starters") {
        const title = parseText(raw.title);
        if (title === undefined) { push(at("title"), raw.title === undefined ? "missing-field" : "invalid-field", "error", "title must be a non-empty string or locale map"); return; }
        item.title = title;
        if (raw.subtitle !== undefined) {
          const sub = parseText(raw.subtitle);
          if (sub !== undefined) item.subtitle = sub;
          else push(at("subtitle"), "invalid-field", "error", "subtitle must be a non-empty string or locale map");
        }
      } else {
        const label = parseText(raw.label);
        if (label === undefined) { push(at("label"), raw.label === undefined ? "missing-field" : "invalid-field", "error", "label must be a non-empty string or locale map"); return; }
        item.label = label;
        if (surface === "chat.header.actions" && item.icon === undefined) {
          push(at("icon"), "missing-field", "error", "chat.header.actions requires an icon");
          return;
        }
        if (surface === "quickPanel.entries" && raw.subtitle !== undefined) {
          const sub = parseText(raw.subtitle);
          if (sub !== undefined) item.subtitle = sub;
          else push(at("subtitle"), "invalid-field", "error", "subtitle must be a non-empty string or locale map");
        }
        if ((surface === "files.actions" || surface === "artifacts.actions") && raw.extensions !== undefined) {
          const exts = parseExtensions(raw.extensions, at, push);
          if (exts !== undefined) item.extensions = exts;
        }
        if (surface === "composer.commands") {
          if (typeof raw.name !== "string" || !COMMAND_NAME.test(raw.name) || RESERVED_COMMANDS.has(raw.name)) {
            push(at("name"), "invalid-field", "error", "command name must match ^[a-z0-9][a-z0-9_-]{0,31}$ and must not use a built-in command name");
            return;
          }
          if (seenCommands.has(raw.name)) { push(at("name"), "duplicate-id", "error", `duplicate command name ${raw.name}`); return; }
          const description = parseText(raw.description);
          if (description === undefined) { push(at("description"), raw.description === undefined ? "missing-field" : "invalid-field", "error", "description must be a non-empty string or locale map"); return; }
          seenCommands.add(raw.name);
          item.name = raw.name;
          item.description = description;
          if (raw.hint !== undefined) {
            const hint = parseText(raw.hint);
            if (hint !== undefined) item.hint = hint;
            else push(at("hint"), "invalid-field", "error", "hint must be a non-empty string or locale map");
          }
        }
      }
      if (raw.effect !== undefined) {
        const eff = parseStaticEffects(raw.effect, panelIds, canvasIds, declaredCaps, at, push);
        if (eff !== undefined) item.effect = eff;
      }
      if (raw.panel !== undefined) {
        if (raw.effect !== undefined) push(at("panel"), "invalid-field", "error", "write panel or effect, not both");
        else if (typeof raw.panel !== "string" || !panelIds.has(raw.panel)) push(at("panel"), "invalid-field", "error", "panel must be one of this plugin's panel ids");
        else item.effect = [validateEffect({ type: "open", page: `panel:${raw.panel}` }, { panels: panelIds, static: true }).effect];
      }
    } else if (surface === "drawer.sessionBadge") {
      // Live feed keyed by sessionId; no extra manifest fields required.
    } else if (V15_VIEW_SURFACES.includes(surface)) {
      const title = parseText(raw.title);
      if (title === undefined) { push(at("title"), raw.title === undefined ? "missing-field" : "invalid-field", "error", "title must be a non-empty string or locale map"); return; }
      item.title = title;
      if (raw.view !== undefined) {
        const maxBytes = surface === "overview.cards" ? LIMITS.cardBytes : LIMITS.dockBytes;
        const file = parseViewFile(pkgDir, raw.view, maxBytes, insidePackage, at, push);
        if (file !== undefined) item.viewFile = file;
      }
      if (surface === "composer.docks") {
        if (raw.collapsible !== undefined) {
          if (typeof raw.collapsible === "boolean") item.collapsible = raw.collapsible;
          else push(at("collapsible"), "invalid-field", "error", "collapsible must be a boolean");
        }
        if (raw.defaultCollapsed !== undefined) {
          if (typeof raw.defaultCollapsed === "boolean") item.defaultCollapsed = raw.defaultCollapsed;
          else push(at("defaultCollapsed"), "invalid-field", "error", "defaultCollapsed must be a boolean");
        }
      }
    } else if (surface === "composer.mentions") {
      if (typeof raw.prefix !== "string" || !MENTION_PREFIX.test(raw.prefix) || RESERVED_MENTION_PREFIXES.has(raw.prefix)) {
        push(at("prefix"), "invalid-field", "error", "prefix must match ^[a-z][a-z0-9_-]{0,15}$ and must not use a reserved mention prefix");
        return;
      }
      if (seenPrefixes.has(raw.prefix)) { push(at("prefix"), "duplicate-id", "error", `duplicate mention prefix ${raw.prefix}`); return; }
      const label = parseText(raw.label);
      if (label === undefined) { push(at("label"), raw.label === undefined ? "missing-field" : "invalid-field", "error", "label must be a non-empty string or locale map"); return; }
      seenPrefixes.add(raw.prefix);
      item.prefix = raw.prefix;
      item.label = label;
    } else if (surface === "message.fences") {
      if (!Array.isArray(raw.languages) || raw.languages.length === 0 || raw.languages.length > 4) {
        push(at("languages"), "invalid-field", "error", "languages must be 1-4 custom fence language tags");
        return;
      }
      const langs = [];
      for (let j = 0; j < raw.languages.length; j++) {
        const lang = raw.languages[j];
        if (typeof lang !== "string" || !FENCE_LANGUAGE.test(lang) || RESERVED_FENCE_LANGUAGES.has(lang)) {
          push(at("languages", j), "invalid-field", "error", `invalid or reserved fence language ${String(lang).slice(0, 32)}`);
          continue;
        }
        if (seenLanguages.has(lang)) { push(at("languages", j), "duplicate-id", "error", `duplicate fence language ${lang}`); continue; }
        seenLanguages.add(lang);
        langs.push(lang);
      }
      if (langs.length === 0) return;
      const label = parseText(raw.label);
      if (label === undefined) { push(at("label"), raw.label === undefined ? "missing-field" : "invalid-field", "error", "label must be a non-empty string or locale map"); return; }
      item.languages = langs;
      item.label = label;
    } else if (surface === "canvases") {
      const title = parseText(raw.title);
      if (title === undefined) { push(at("title"), raw.title === undefined ? "missing-field" : "invalid-field", "error", "title must be a non-empty string or locale map"); return; }
      item.title = title;
      const rootSegs = safeRelSegments(raw.root);
      const rootDir = rootSegs !== undefined ? insidePackage(pkgDir, rootSegs.join("/")) : undefined;
      let rootOk = false;
      try { rootOk = rootDir !== undefined && statSync(rootDir).isDirectory(); } catch {}
      if (!rootOk) {
        push(at("root"), "invalid-field", "error", "canvas root must be a non-root subdirectory inside the package");
        return;
      }
      const entryRel = raw.entry === undefined ? "index.html" : raw.entry;
      const entrySegs = safeRelSegments(entryRel);
      const lowerEntry = typeof entryRel === "string" ? entryRel.toLowerCase() : "";
      const entryFile = entrySegs !== undefined && (lowerEntry.endsWith(".html") || lowerEntry.endsWith(".htm"))
        ? insidePackage(rootDir, entrySegs.join("/")) : undefined;
      let entryOk = false;
      try { entryOk = entryFile !== undefined && statSync(entryFile).isFile(); } catch {}
      if (!entryOk) {
        push(at("entry"), "invalid-field", "error", "canvas entry must be an existing .html/.htm file inside root");
        return;
      }
      item.root = rootSegs.join("/");
      item.rootDir = rootDir;
      item.entry = entrySegs.join("/");
      item.placement = [];
      if (raw.placement === undefined) item.placement.push("session.tab");
      else if (!Array.isArray(raw.placement)) push(at("placement"), "invalid-field", "error", "placement must be an array");
      else raw.placement.forEach((p, j) => {
        if (PLACEMENTS.includes(p)) { if (!item.placement.includes(p)) item.placement.push(p); }
        else push(at("placement", j), "invalid-field", "error", `unknown placement ${String(p).slice(0, 40)}`);
      });
      if (item.placement.length === 0) item.placement.push("session.tab");
      if (raw.presentation !== undefined) {
        if (PRESENTATIONS.includes(raw.presentation)) item.presentation = raw.presentation;
        else push(at("presentation"), "invalid-field", "error", "presentation must be page or sheet");
      }
      if (raw.fallbackPanel !== undefined) {
        if (typeof raw.fallbackPanel === "string" && panelIds.has(raw.fallbackPanel)) item.fallbackPanel = raw.fallbackPanel;
        else push(at("fallbackPanel"), "invalid-field", "error", "fallbackPanel must be one of this plugin's panel ids");
      }
    }

    out.ids.set(raw.id, surface);
    out.rawIndex.set(raw.id, i);
    out.items[surface].push(item);
  });
  out.items[surface] = out.items[surface].filter((x) => x !== null);
}

/** Cleans references to rejected panels or rejected canvases across v1.5 surfaces. */
export function dropRejectedRefsV15(out, keptPanels, ptr) {
  const keptCanvases = new Set((out.items.canvases ?? []).map((c) => c.id));
  const opensRejected = (e) => e.type === "open"
    && ((e.page.startsWith("panel:") && !keptPanels.has(e.page.slice("panel:".length)))
      || (e.page.startsWith("canvas:") && !keptCanvases.has(e.page.slice("canvas:".length))));
  const report = (surface, id, msg) => {
    out.issues.push({ path: ptr("contributes", surface, out.rawIndex.get(id)), code: "invalid-field", severity: "error", message: msg });
  };
  for (const surface of [...V15_ACTION_SURFACES, "settings.items"]) {
    for (const item of out.items[surface] ?? []) {
      if (item.effect?.some(opensRejected)) {
        delete item.effect;
        report(surface, item.id, "opens a panel or canvas that was rejected");
      }
      if (surface === "settings.items" && item.panel !== undefined && !keptPanels.has(item.panel)) {
        delete item.panel;
        report("settings.items", item.id, "opens a panel that was rejected");
      }
    }
  }
  for (const item of out.items.canvases ?? []) {
    if (item.fallbackPanel !== undefined && !keptPanels.has(item.fallbackPanel)) {
      delete item.fallbackPanel;
      report("canvases", item.id, "fallbackPanel names a panel that was rejected");
    }
  }
}

/** Renders all declared NA v1.5 surfaces into `row.contributes`. */
export function renderV15Surfaces(parsed, caps, live, row, issues, ptr) {
  const itemPtr = (surface, it, ...rest) => ptr("contributes", surface, parsed.rawIndex.get(it.id), ...rest);
  const text = (t, max, path) => {
    const s = resolveText(t, caps.locale);
    if (s === undefined) return undefined;
    if (chars(s) <= max) return s;
    issues.push({ path, code: "too-long", severity: "warn", message: `exceeds ${max} characters for locale ${caps.locale || "default"}; truncated` });
    return truncateChars(s, max);
  };
  const features = caps.features ?? [];
  const supports = (it) => (it.requires ?? []).every((x) => features.includes(x));
  const commonOpt = (it) => ({
    ...(it.icon === undefined ? {} : { icon: it.icon }),
    ...(it.requires === undefined ? {} : { requires: it.requires }),
    ...(it.backends === undefined ? {} : { backends: [...it.backends] }),
  });

  if (parsed.items["settings.items"] !== undefined) {
    row.contributes["settings.items"] = parsed.items["settings.items"].map((it) => {
      const handled = it.kind === "panel" ? it.panel !== undefined
        : it.kind === "action" ? (it.effect !== undefined || live.handlers.has(it.id))
        : live.handlers.has(it.id);
      const ready = handled && supports(it);
      if (!handled) issues.push({ path: itemPtr("settings.items", it), code: "no-handler", severity: "warn", message: `${it.id} has no handler or target` });
      return {
        id: it.id,
        group: it.group,
        kind: it.kind,
        label: text(it.label, LIMITS.textChars.settingsLabel, itemPtr("settings.items", it, "label")),
        ...(it.subtitle === undefined ? {} : { subtitle: text(it.subtitle, LIMITS.textChars.settingsSubtitle, itemPtr("settings.items", it, "subtitle")) }),
        ...(it.options === undefined ? {} : {
          options: it.options.map((o, j) => ({
            value: o.value,
            label: text(o.label, LIMITS.textChars.settingsOption, itemPtr("settings.items", it, "options", j, "label")),
          })),
        }),
        ...(it.panel === undefined ? {} : { panel: it.panel }),
        ...(it.effect === undefined ? {} : { effect: it.effect }),
        ...(it.defaultValue === undefined ? {} : { defaultValue: it.defaultValue }),
        ...commonOpt(it),
        live: live.settings === true && (it.kind === "toggle" || it.kind === "select"),
        ready,
      };
    });
  }

  for (const surface of V15_ACTION_SURFACES) {
    if (parsed.items[surface] === undefined) continue;
    row.contributes[surface] = parsed.items[surface].map((it) => {
      const handled = it.effect !== undefined || live.handlers.has(it.id);
      const ready = handled && supports(it);
      if (!handled) issues.push({ path: itemPtr(surface, it), code: "no-handler", severity: "warn", message: `${it.id} has no effect and no on("${it.id}") handler` });
      const base = {
        id: it.id,
        ...commonOpt(it),
        ...(it.effect === undefined ? {} : { effect: it.effect }),
        ready,
      };
      if (surface === "emptyState.starters") {
        base.title = text(it.title, LIMITS.textChars.starterTitle, itemPtr(surface, it, "title"));
        if (it.subtitle !== undefined) base.subtitle = text(it.subtitle, LIMITS.textChars.starterSubtitle, itemPtr(surface, it, "subtitle"));
      } else {
        base.label = text(it.label, ACTION_LABEL_LIMIT[surface], itemPtr(surface, it, "label"));
        if (surface === "quickPanel.entries" && it.subtitle !== undefined) {
          base.subtitle = text(it.subtitle, LIMITS.textChars.quickPanelSubtitle, itemPtr(surface, it, "subtitle"));
        }
        if ((surface === "files.actions" || surface === "artifacts.actions") && it.extensions !== undefined) {
          base.extensions = [...it.extensions];
        }
        if (surface === "composer.commands") {
          base.name = it.name;
          base.description = text(it.description, LIMITS.textChars.commandDescription, itemPtr(surface, it, "description"));
          if (it.hint !== undefined) base.hint = text(it.hint, LIMITS.textChars.commandHint, itemPtr(surface, it, "hint"));
        }
      }
      return base;
    });
  }

  if (parsed.items["drawer.sessionBadge"] !== undefined) {
    row.contributes["drawer.sessionBadge"] = parsed.items["drawer.sessionBadge"].map((it) => {
      const registered = live.sessionBadges?.has(it.id) === true;
      const ready = registered && supports(it);
      if (!registered) issues.push({ path: itemPtr("drawer.sessionBadge", it), code: "no-handler", severity: "warn", message: `${it.id} has no sessionBadge("${it.id}") registration` });
      return { id: it.id, ...commonOpt(it), ready };
    });
  }

  for (const surface of V15_VIEW_SURFACES) {
    if (parsed.items[surface] === undefined) continue;
    const isCard = surface === "overview.cards";
    const regMap = isCard ? live.overviewCards : live.docks;
    const titleMax = isCard ? LIMITS.textChars.overviewCardTitle : LIMITS.textChars.dockTitle;
    row.contributes[surface] = parsed.items[surface].map((it) => {
      const reg = regMap?.get(it.id);
      const handled = reg !== undefined || it.viewFile !== undefined;
      const ready = handled && supports(it);
      if (!handled) issues.push({ path: itemPtr(surface, it), code: "no-handler", severity: "warn", message: `${it.id} has no view file and no ${isCard ? "overviewCard" : "dock"}("${it.id}") registration` });
      return {
        id: it.id,
        title: text(it.title, titleMax, itemPtr(surface, it, "title")),
        ...(isCard ? {} : {
          collapsible: it.collapsible ?? true,
          defaultCollapsed: it.defaultCollapsed ?? false,
        }),
        ...commonOpt(it),
        ready,
        live: reg?.data === true,
      };
    });
  }

  if (parsed.items["composer.mentions"] !== undefined) {
    row.contributes["composer.mentions"] = parsed.items["composer.mentions"].map((it) => {
      const registered = live.mentions?.has(it.id) === true;
      const ready = registered && supports(it);
      if (!registered) issues.push({ path: itemPtr("composer.mentions", it), code: "no-handler", severity: "warn", message: `${it.id} has no mention("${it.id}") registration` });
      return {
        id: it.id,
        prefix: it.prefix,
        label: text(it.label, LIMITS.textChars.mentionLabel, itemPtr("composer.mentions", it, "label")),
        ...commonOpt(it),
        ready,
      };
    });
  }

  if (parsed.items["message.fences"] !== undefined) {
    row.contributes["message.fences"] = parsed.items["message.fences"].map((it) => {
      const registered = live.fences?.has(it.id) === true;
      const ready = registered && supports(it);
      if (!registered) issues.push({ path: itemPtr("message.fences", it), code: "no-handler", severity: "warn", message: `${it.id} has no fence("${it.id}") registration` });
      return {
        id: it.id,
        languages: [...it.languages],
        label: text(it.label, LIMITS.textChars.fenceLabel, itemPtr("message.fences", it, "label")),
        ...commonOpt(it),
        ready,
      };
    });
  }

  if (parsed.items.canvases !== undefined) {
    const canvasSupported = features.includes("canvas");
    const readyPanels = new Set(row.contributes.panels.filter((p) => p.ready).map((p) => p.id));
    row.contributes.canvases = parsed.items.canvases.map((it) => {
      const reg = live.canvases?.get(it.id);
      const fallbackReady = it.fallbackPanel !== undefined && readyPanels.has(it.fallbackPanel);
      const otherRequiresOk = (it.requires ?? []).filter((x) => x !== "canvas").every((x) => features.includes(x));
      const ready = (canvasSupported && supports(it)) || (fallbackReady && otherRequiresOk);
      return {
        id: it.id,
        title: text(it.title, LIMITS.textChars.canvasTitle, itemPtr("canvases", it, "title")),
        entry: it.entry,
        placement: placementFor(it.placement, caps),
        ...(it.presentation === undefined ? {} : { presentation: it.presentation }),
        ...(it.fallbackPanel === undefined ? {} : { fallbackPanel: it.fallbackPanel }),
        ...commonOpt(it),
        ready,
        live: reg?.data === true,
      };
    });
  }
}
