// Declarative plugin theme packs (`contributes.themes`): zero-code, zero-asset ThemePack token
// subset aligned 1:1 with app/lib/themes/theme_pack.dart. Pure; node built-ins only.
import { LIMITS, THEME_ID } from "./limits.js";
import { chars, isPlainObject, parseText, resolveText, toJson, truncateChars } from "./util.js";

export const THEME_BUILTINS = ["paper", "bamboo-celadon", "terminal-noir", "sakura-card", "amber-cafe"];

/** Exact 48 semantic color keys matching ThemeColorOverrides.tokenKeys in theme_pack.dart. */
export const THEME_COLOR_KEYS = new Set([
  "backdropTop", "backdropBottom", "glowPrimary", "glowSecondary", "surface", "onSurface",
  "onSurfaceVariant", "outline", "outlineVariant", "primary", "onPrimary", "primaryContainer",
  "onPrimaryContainer", "userBubble", "onUserBubble", "assistantBubble", "onAssistantBubble",
  "codeWellBg", "codeWellHeader", "codeWellFg", "codeWellBorder", "link", "heading", "rule",
  "userBubbleBorder", "assistantBorder", "composerFill", "composerBorder", "sendButton",
  "onSendButton", "inlineCodeBg", "inlineCodeFg", "patternInk", "cardFill", "chromeFill",
  "sheetFill", "hairline", "textTertiary", "success", "warning", "danger", "info",
  "syntaxKeyword", "syntaxString", "syntaxNumber", "syntaxComment", "syntaxFunction", "syntaxType",
]);

/** Only translucent container fills allow #AARRGGBB; all other 45 keys require opaque #RRGGBB. */
export const THEME_ALPHA_KEYS = new Set(["cardFill", "chromeFill", "sheetFill"]);

const HEX6 = /^#[0-9a-fA-F]{6}$/;
const HEX8 = /^#[0-9a-fA-F]{8}$/;

export const THEME_SURFACE_ENUMS = Object.freeze({
  preset: new Set(["glass", "paper", "flat", "outlined", "elevated"]),
  pattern: new Set(["none", "dots", "grid", "lines", "diagonal", "grain", "cross", "waves"]),
  backdropGradient: new Set(["vertical", "diagonal", "horizontal", "radial"]),
  glowLayout: new Set(["corners", "top", "bottom", "center"]),
});

export const THEME_BUBBLE_ENUMS = Object.freeze({
  userStyle: new Set(["soft", "outlined", "accent", "minimal", "gradient"]),
  assistantStyle: new Set(["plain", "card", "leftRule", "quote", "glass"]),
  cornerStyle: new Set(["squircle", "round", "bevel"]),
  bubbleCorners: new Set(["uniform", "tail", "leaf"]),
  headerStyle: new Set(["glass", "ghost", "outlined", "minimal"]),
  composerStyle: new Set(["floatingGlass", "solidPaper", "outlined"]),
  sendButtonStyle: new Set(["primary", "ink", "tonal", "outlined"]),
  sendButtonShape: new Set(["circle", "squircle", "square"]),
  codeBlockStyle: new Set(["well", "outlined", "card"]),
  turnDivider: new Set(["none", "hairline", "dashed", "dots", "fade"]),
});

const THEME_KEYS = new Set([
  "id", "label", "description", "extends", "seed", "seedDark",
  "tintHue", "tintChroma", "glowOpacity", "light", "dark", "surface", "bubble",
]);
const SURFACE_KEYS = new Set(["preset", "pattern", "patternOpacity", "backdropGradient", "glowLayout"]);
const BUBBLE_KEYS = new Set([...Object.keys(THEME_BUBBLE_ENUMS), "corners"]);

function parseColorMap(raw, at, push) {
  if (!isPlainObject(raw)) {
    push(at(), "invalid-field", "error", "color overrides must be an object");
    return undefined;
  }
  const out = {};
  for (const [k, v] of Object.entries(raw)) {
    if (!THEME_COLOR_KEYS.has(k)) {
      push(at(k), "invalid-field", "error", `unsupported color token ${k}`);
      continue;
    }
    const allowAlpha = THEME_ALPHA_KEYS.has(k);
    if (typeof v !== "string" || !(HEX6.test(v) || (allowAlpha && HEX8.test(v)))) {
      push(at(k), "invalid-field", "error", allowAlpha ? `${k} must be #RRGGBB or #AARRGGBB` : `${k} must be opaque #RRGGBB`);
      continue;
    }
    out[k] = v.toUpperCase();
  }
  return Object.keys(out).length > 0 ? out : undefined;
}

function parseSurface(raw, at, push) {
  if (!isPlainObject(raw)) {
    push(at(), "invalid-field", "error", "surface must be an object");
    return undefined;
  }
  const out = {};
  for (const [k, v] of Object.entries(raw)) {
    if (!SURFACE_KEYS.has(k)) {
      push(at(k), "invalid-field", "error", `unsupported surface key ${k}`);
      continue;
    }
    if (k === "patternOpacity") {
      if (typeof v !== "number" || !Number.isFinite(v) || v < 0 || v > 0.15) {
        push(at(k), "invalid-field", "error", "surface.patternOpacity must be between 0 and 0.15");
      } else out.patternOpacity = v;
      continue;
    }
    if (typeof v !== "string" || !THEME_SURFACE_ENUMS[k].has(v)) {
      push(at(k), "invalid-field", "error", `invalid surface.${k} value`);
      continue;
    }
    out[k] = v;
  }
  return Object.keys(out).length > 0 ? out : undefined;
}

function parseBubble(raw, at, push) {
  if (!isPlainObject(raw)) {
    push(at(), "invalid-field", "error", "bubble must be an object");
    return undefined;
  }
  const out = {};
  for (const [k, v] of Object.entries(raw)) {
    if (!BUBBLE_KEYS.has(k)) {
      push(at(k), "invalid-field", "error", `unsupported bubble key ${k}`);
      continue;
    }
    if (k === "corners") {
      if (typeof v !== "number" || !Number.isFinite(v) || v < 0 || v > 36) {
        push(at(k), "invalid-field", "error", "bubble.corners must be between 0 and 36");
      } else out.corners = v;
      continue;
    }
    if (typeof v !== "string" || !THEME_BUBBLE_ENUMS[k].has(v)) {
      push(at(k), "invalid-field", "error", `invalid bubble.${k} value`);
      continue;
    }
    out[k] = v;
  }
  return Object.keys(out).length > 0 ? out : undefined;
}

/** Parses `contributes.themes` into `out.items.themes`. */
export function parseThemes(list, out, ptr) {
  const push = (path, code, severity, message) => out.issues.push({ path, code, severity, message });
  if (!Array.isArray(list)) {
    push(ptr("contributes", "themes"), "invalid-field", "error", "themes must be an array");
    return;
  }
  out.items.themes = [];
  const cap = LIMITS.perPlugin.themes;
  list.forEach((raw, i) => {
    const at = (...p) => ptr("contributes", "themes", i, ...p);
    if (!isPlainObject(raw)) { push(at(), "invalid-field", "error", "theme entry must be an object"); return; }
    const json = toJson(raw);
    if (json === undefined || json.bytes > LIMITS.themeBytes) {
      push(at(), "invalid-field", "error", `theme exceeds ${LIMITS.themeBytes} bytes`);
      return;
    }
    for (const k of Object.keys(raw)) {
      if (!THEME_KEYS.has(k)) push(at(k), "invalid-field", "error", `unsupported theme field ${k}`);
    }
    if (typeof raw.id !== "string" || !THEME_ID.test(raw.id)) {
      push(at("id"), raw.id === undefined ? "missing-field" : "invalid-field", "error", "theme id must match ^[a-z0-9][a-z0-9_-]{0,31}$");
      return;
    }
    if (out.ids.has(raw.id)) { push(at("id"), "duplicate-id", "error", `id ${raw.id} is already used by ${out.ids.get(raw.id)}`); return; }
    if (out.items.themes.length >= cap) {
      if (out.items.themes.length === cap) push(at(), "too-many", "warn", `themes allows ${cap} per plugin; the rest are ignored`);
      out.items.themes.push(null);
      return;
    }
    const label = parseText(raw.label);
    if (label === undefined) {
      push(at("label"), raw.label === undefined ? "missing-field" : "invalid-field", "error", "label must be a non-empty string or locale map");
      return;
    }
    const item = { id: raw.id, label };
    if (raw.description !== undefined) {
      const desc = parseText(raw.description);
      if (desc !== undefined) item.description = desc;
      else push(at("description"), "invalid-field", "error", "description must be a non-empty string or locale map");
    }
    if (raw.extends !== undefined) {
      if (typeof raw.extends === "string" && THEME_BUILTINS.includes(raw.extends)) item.extends = raw.extends;
      else push(at("extends"), "invalid-field", "error", `extends must be one of ${THEME_BUILTINS.join(", ")}`);
    }
    for (const key of ["seed", "seedDark"]) {
      if (raw[key] !== undefined) {
        if (typeof raw[key] === "string" && HEX6.test(raw[key])) item[key] = raw[key].toUpperCase();
        else push(at(key), "invalid-field", "error", `${key} must be #RRGGBB`);
      }
    }
    const numBounds = { tintHue: [0, 360], tintChroma: [0, 2], glowOpacity: [0, 1] };
    for (const [key, [min, max]] of Object.entries(numBounds)) {
      if (raw[key] !== undefined) {
        const v = raw[key];
        if (typeof v === "number" && Number.isFinite(v) && v >= min && v <= max) item[key] = v;
        else push(at(key), "invalid-field", "error", `${key} must be between ${min} and ${max}`);
      }
    }
    if (raw.light !== undefined) {
      const m = parseColorMap(raw.light, (...p) => at("light", ...p), push);
      if (m !== undefined) item.light = m;
    }
    if (raw.dark !== undefined) {
      const m = parseColorMap(raw.dark, (...p) => at("dark", ...p), push);
      if (m !== undefined) item.dark = m;
    }
    if (raw.surface !== undefined) {
      const s = parseSurface(raw.surface, (...p) => at("surface", ...p), push);
      if (s !== undefined) item.surface = s;
    }
    if (raw.bubble !== undefined) {
      const b = parseBubble(raw.bubble, (...p) => at("bubble", ...p), push);
      if (b !== undefined) item.bubble = b;
    }
    out.ids.set(raw.id, "themes");
    out.rawIndex.set(raw.id, i);
    out.items.themes.push(item);
  });
  out.items.themes = out.items.themes.filter((x) => x !== null);
}

/** Renders `contributes.themes` for one locale. */
export function renderThemes(parsed, caps, issues, ptr) {
  const list = parsed.items.themes;
  if (list === undefined) return undefined;
  const text = (t, max, path) => {
    const s = resolveText(t, caps.locale);
    if (s === undefined) return undefined;
    if (chars(s) <= max) return s;
    issues.push({ path, code: "too-long", severity: "warn", message: `exceeds ${max} characters for locale ${caps.locale || "default"}; truncated` });
    return truncateChars(s, max);
  };
  return list.map((it) => {
    const idx = parsed.rawIndex.get(it.id);
    const out = {
      id: it.id,
      label: text(it.label, LIMITS.textChars.themeLabel, ptr("contributes", "themes", idx, "label")),
      ...(it.description === undefined ? {} : { description: text(it.description, LIMITS.textChars.themeDescription, ptr("contributes", "themes", idx, "description")) }),
      ...(it.extends === undefined ? {} : { extends: it.extends }),
      ...(it.seed === undefined ? {} : { seed: it.seed }),
      ...(it.seedDark === undefined ? {} : { seedDark: it.seedDark }),
      ...(it.tintHue === undefined ? {} : { tintHue: it.tintHue }),
      ...(it.tintChroma === undefined ? {} : { tintChroma: it.tintChroma }),
      ...(it.glowOpacity === undefined ? {} : { glowOpacity: it.glowOpacity }),
      ...(it.light === undefined ? {} : { light: { ...it.light } }),
      ...(it.dark === undefined ? {} : { dark: { ...it.dark } }),
      ...(it.surface === undefined ? {} : { surface: { ...it.surface } }),
      ...(it.bubble === undefined ? {} : { bubble: { ...it.bubble } }),
      ready: true,
    };
    return out;
  });
}
