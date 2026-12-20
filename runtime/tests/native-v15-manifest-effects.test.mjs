// NA v1.5 manifest, theme, canvas declaration, backends filter and effects unit tests.
//   node --test runtime/tests/native-v15-manifest-effects.test.mjs
import assert from "node:assert/strict";
import { mkdtempSync, mkdirSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { test } from "node:test";
import { FEATURES } from "../bridge/dsh-go-bridge/lib/native/capabilities.js";
import { normalize as normalizeEffects } from "../bridge/dsh-go-bridge/lib/native/effects.js";
import { LIMITS, SCOPE_KEYS, SURFACES, WANTS } from "../bridge/dsh-go-bridge/lib/native/limits.js";
import { checkManifest, parseManifest, renderPlugin } from "../bridge/dsh-go-bridge/lib/native/manifest.js";
import { matchesBackend, normalizeScope } from "../bridge/dsh-go-bridge/lib/native/util.js";

function makeTempPkg(t, files = {}) {
  const dir = mkdtempSync(join(tmpdir(), "dsh-v15-manifest-"));
  t.after(() => rmSync(dir, { recursive: true, force: true }));
  for (const [rel, content] of Object.entries(files)) {
    const full = join(dir, rel);
    mkdirSync(join(full, ".."), { recursive: true });
    writeFileSync(full, content);
  }
  return dir;
}

test("legacy v1 plugin keeps byte-stable contributions row with zero v1.5 drift", (t) => {
  const dir = makeTempPkg(t);
  const pkg = {
    name: "legacy-plugin",
    version: "1.0.0",
    dshGo: {
      v: 1,
      title: { en: "Legacy", zh: "旧插件" },
      contributes: {
        "composer.actions": [{ id: "go", label: "Go", effect: { type: "toast", text: "ok" } }],
        panels: [{ id: "main", title: "Main" }],
      },
    },
  };
  const parsed = parseManifest(pkg, dir);
  assert.equal(parsed.valid, true);
  assert.equal(parsed.capabilities, undefined);
  assert.deepEqual(parsed.issues, []);
  const row = renderPlugin(parsed, { versions: [1], app: "1.0.0", locale: "en", surfaces: [] }, {
    panels: new Map([["main", { data: false }]]),
    strips: new Set(),
    notes: new Set(),
    handlers: new Set(),
    degraded: false,
    runtimeIssues: [],
  });
  assert.deepEqual(Object.keys(row.contributes).sort(), ["composer.actions", "composer.strip", "message.actions", "panels"]);
  assert.equal("capabilities" in row, false);
  assert.equal("backends" in row.contributes["composer.actions"][0], false);
  assert.equal("backends" in row.contributes.panels[0], false);
  assert.equal(LIMITS.manifestBytes, 16384);
  for (const s of SURFACES) assert.equal(typeof LIMITS.perPlugin[s], "number", s);
});

test("extended SCOPE_KEYS, WANTS and backends matching rules", () => {
  for (const k of ["path", "artifactId", "hunk", "cwd", "backend"]) assert.ok(SCOPE_KEYS.includes(k), k);
  assert.ok(WANTS.includes("diff"));
  for (const f of ["canvas", "hooks", "before-send", "attach", "prompt", "open-params"]) assert.ok(FEATURES.includes(f), f);

  const ok = normalizeScope({
    sessionId: "s1",
    path: "src/main.dart",
    artifactId: "3:src/main.dart",
    hunk: "10:4,10:6",
    cwd: "/workspace/repo",
    backend: "acp:agy",
  });
  assert.ok(ok);
  assert.equal(ok.scope.backend, "acp:agy");
  assert.equal(normalizeScope({ backend: "INVALID SPACE" }), undefined);
  assert.equal(normalizeScope({ path: "a\x00b" }), undefined);
  assert.equal(normalizeScope({ hunk: "x".repeat(65) }), undefined);

  assert.equal(matchesBackend(undefined, "dsh"), true);
  assert.equal(matchesBackend(undefined, "claude"), false);
  assert.equal(matchesBackend(["external"], "dsh"), false);
  assert.equal(matchesBackend(["external"], "claude"), true);
  assert.equal(matchesBackend(["external"], "acp:agy"), true);
  assert.equal(matchesBackend(["claude"], "claude"), true);
  assert.equal(matchesBackend(["claude"], "codex"), false);
  assert.equal(matchesBackend(["*"], "dsh"), true);
  assert.equal(matchesBackend(["*"], "codex"), true);
});

test("full NA v1.5 manifest parses and renders all 17 new surfaces cleanly", (t) => {
  const dir = makeTempPkg(t, {
    "views/card.json": JSON.stringify({ type: "text", text: "Summary" }),
    "views/dock.json": JSON.stringify({ type: "text", text: "Dock" }),
    "canvas/index.html": "<!doctype html><html><body>Hi</body></html>",
    "assets/icon.png": Buffer.from([137, 80, 78, 71]),
  });
  const pkg = {
    name: "@acme/v15-full",
    version: "1.5.0",
    dshGo: {
      v: 1,
      capabilities: ["canvas", "hooks", "before-send", "attach"],
      wants: ["draft", "diff"],
      assets: "assets",
      contributes: {
        panels: [{ id: "fallback", title: "Fallback", backends: ["*"] }],
        "settings.items": [
          { id: "set-on", group: "tools".replace("tools", "general"), kind: "toggle", label: "Auto", defaultValue: true },
          { id: "set-sel", group: "appearance", kind: "select", label: "Mode", options: [{ value: "a", label: "A" }, { value: "b", label: "B" }], defaultValue: "a" },
          { id: "set-act", group: "plugins", kind: "action", label: "Sync", effect: { type: "toast", text: "Synced" } },
          { id: "set-pan", group: "ai", kind: "panel", label: "Open", panel: "fallback" },
        ],
        "chat.header.actions": [{ id: "hdr", label: "Pin", icon: "pin", backends: ["*"] }],
        "emptyState.starters": [{ id: "start1", title: "Review PR", subtitle: "Check diff", effect: { type: "insert", text: "Review" }, backends: ["dsh", "external"] }],
        "quickPanel.entries": [{ id: "qp1", label: "Tasks", subtitle: "View all", panel: "fallback" }],
        "drawer.shortcuts": [{ id: "ds1", label: "Notes", panel: "fallback" }],
        "drawer.sessionBadge": [{ id: "badge1", backends: ["*"] }],
        "overview.cards": [{ id: "card1", title: "Stats", view: "views/card.json", backends: ["*"] }],
        "files.actions": [{ id: "fa1", label: "Format", extensions: [".dart", ".js"], backends: ["*"] }],
        "diff.actions": [{ id: "da1", label: "Explain", backends: ["*"] }],
        "artifacts.actions": [{ id: "aa1", label: "Export", extensions: [".json"] }],
        "terminal.toolbar": [{ id: "tt1", label: "Status", effect: { type: "insert", text: "git status" } }],
        "composer.commands": [{ id: "cmd1", name: "lint-fix", label: "Lint", description: "Run linter", hint: "[path]", backends: ["*"] }],
        "composer.mentions": [{ id: "m1", prefix: "issue", label: "Issues", backends: ["*"] }],
        "message.fences": [{ id: "f1", languages: ["chart", "plot-v2"], label: "Chart", backends: ["*"] }],
        "composer.docks": [{ id: "dock1", title: "Queue", view: "views/dock.json", collapsible: true, defaultCollapsed: false }],
        themes: [{
          id: "nord-frost",
          label: { en: "Nord Frost", zh: "北欧冰霜" },
          extends: "paper",
          seed: "#5e81ac",
          tintHue: 213,
          tintChroma: 0.75,
          glowOpacity: 0.8,
          light: { surface: "#ECEFF4", cardFill: "#CCECEFF4" },
          dark: { surface: "#2E3440", chromeFill: "#B32E3440" },
          surface: { preset: "glass", pattern: "grain", patternOpacity: 0.05, backdropGradient: "vertical", glowLayout: "corners" },
          bubble: { userStyle: "soft", assistantStyle: "card", corners: 18, cornerStyle: "squircle", bubbleCorners: "tail", headerStyle: "glass", composerStyle: "floatingGlass", sendButtonStyle: "primary", sendButtonShape: "circle", codeBlockStyle: "well", turnDivider: "hairline" },
        }],
        canvases: [{ id: "board", title: "Board", root: "canvas", entry: "index.html", placement: ["session.tab", "plugin"], presentation: "sheet", fallbackPanel: "fallback", backends: ["*"] }],
      },
    },
  };
  const checked = checkManifest(pkg, dir, { features: FEATURES });
  assert.equal(checked.state, "ok");
  assert.deepEqual(checked.issues, []);
  const c = checked.plugin.contributes;
  assert.equal(c["settings.items"].length, 4);
  assert.equal(c["chat.header.actions"][0].ready, true);
  assert.deepEqual(c["chat.header.actions"][0].backends, ["*"]);
  assert.equal(c["emptyState.starters"][0].title, "Review PR");
  assert.equal(c["quickPanel.entries"][0].effect[0].page, "panel:fallback");
  assert.equal(c["drawer.shortcuts"][0].effect[0].page, "panel:fallback");
  assert.equal(c["drawer.sessionBadge"][0].ready, true);
  assert.equal(c["overview.cards"][0].ready, true);
  assert.deepEqual(c["files.actions"][0].extensions, [".dart", ".js"]);
  assert.equal(c["composer.commands"][0].name, "lint-fix");
  assert.equal(c["composer.mentions"][0].prefix, "issue");
  assert.deepEqual(c["message.fences"][0].languages, ["chart", "plot-v2"]);
  assert.equal(c["composer.docks"][0].collapsible, true);
  assert.equal(c.themes[0].seed, "#5E81AC");
  assert.equal(c.themes[0].light.cardFill, "#CCECEFF4");
  assert.equal(c.canvases[0].fallbackPanel, "fallback");
  assert.equal(c.canvases[0].ready, true);
});

test("manifest security negatives: reserved names, theme alpha/asset injection, canvas escape", (t) => {
  const dir = makeTempPkg(t, {
    "index.html": "<html></html>",
    "sub/ok.html": "<html></html>",
    ".hidden/index.html": "<html></html>",
  });
  const parsed = parseManifest({
    name: "bad-v15",
    version: "1.0.0",
    dshGo: {
      v: 1,
      capabilities: ["canvas"],
      contributes: {
        "composer.commands": [
          { id: "c1", name: "permission", label: "P", description: "Reserved" },
          { id: "c2", name: "new", label: "N", description: "Reserved" },
        ],
        "composer.mentions": [{ id: "m1", prefix: "file", label: "Files" }],
        "message.fences": [{ id: "f1", languages: ["mermaid", "diff", "js"], label: "Bad" }],
        themes: [{
          id: "evil-theme",
          label: "Evil",
          light: { surface: "#00FFFFFF", onSurface: "#11223344", cardFill: "#80FFFFFF" },
          surface: { preset: "frosted", pattern: "paperGrain" },
          backdropImage: "evil.png",
        }],
        canvases: [
          { id: "c-dot", title: "Root", root: ".", entry: "index.html" },
          { id: "c-esc", title: "Esc", root: "../outside", entry: "index.html" },
          { id: "c-hid", title: "Hid", root: ".hidden", entry: "index.html" },
          { id: "c-ext", title: "Ext", root: "sub", entry: "ok.js" },
        ],
      },
    },
  }, dir);
  assert.equal(parsed.items["composer.commands"].length, 0);
  assert.equal(parsed.items["composer.mentions"].length, 0);
  assert.equal(parsed.items["message.fences"].length, 0);
  assert.equal(parsed.items.canvases.length, 0);
  // Theme kept cardFill (#80FFFFFF allowed) and rejected opaque-only alpha tokens & unsupported fields.
  assert.equal(parsed.items.themes[0].light.surface, undefined);
  assert.equal(parsed.items.themes[0].light.onSurface, undefined);
  assert.equal(parsed.items.themes[0].light.cardFill, "#80FFFFFF");
  assert.ok(parsed.issues.some((i) => i.path.includes("backdropImage")));
  assert.ok(parsed.issues.some((i) => i.path.includes("surface/preset")));
});

test("effects v1.5: open params anti-injection, canvas fallback, attach and prompt validation", () => {
  const panels = new Set(["p1"]);
  const canvases = new Set(["c1"]);
  const canvasFallbacks = new Map([["c1", "p1"]]);
  const fullCaps = { declared: ["attach", "canvas"], features: ["attach", "canvas", "prompt", "open-params"] };

  // Parameterized open: valid cases
  const okTerm = normalizeEffects({ open: { page: "terminal", params: { cwd: "/repo", initialInput: "git status" } } }, { panels, capabilities: fullCaps });
  assert.equal(okTerm.violation, false);
  assert.deepEqual(okTerm.effects, [{ type: "open", page: "terminal", params: { cwd: "/repo", initialInput: "git status" } }]);

  const okSess = normalizeEffects({ type: "open", page: "session", params: { sessionId: "s1", messageId: "m1" } }, { panels, capabilities: fullCaps });
  assert.equal(okSess.violation, false);
  assert.deepEqual(okSess.effects[0].params, { sessionId: "s1", messageId: "m1" });

  // Terminal anti-injection: reject \n, \r, Ctrl-C (\x03), Ctrl-D (\x04), ESC (\x1b)
  for (const bad of ["ls\n", "ls\r", "ls\x03", "ls\x04", "\x1b[31mhi"]) {
    const r = normalizeEffects({ type: "open", page: "terminal", params: { initialInput: bad } }, { panels });
    assert.equal(r.violation, true, JSON.stringify(bad));
    assert.equal(r.effects.length, 0);
  }
  // Path traversal rejected on files open
  assert.equal(normalizeEffects({ type: "open", page: "files", params: { path: "../etc/passwd" } }, { panels }).violation, true);
  // Canvas open degrades cleanly to fallbackPanel when app lacks canvas feature
  const degraded = normalizeEffects({ type: "open", page: "canvas:c1", params: { tab: "a" } }, {
    panels, canvases, canvasFallbacks, capabilities: { declared: ["canvas"], features: ["open-params"] },
  });
  assert.equal(degraded.violation, false);
  assert.deepEqual(degraded.effects, [{ type: "open", page: "panel:p1", params: { tab: "a" } }]);
  // Canvas without fallback drops as unknown-effect (no violation) when unnegotiated
  const dropped = normalizeEffects({ type: "open", page: "canvas:c1" }, {
    panels, canvases, capabilities: { declared: ["canvas"], features: [] },
  });
  assert.equal(dropped.violation, false);
  assert.equal(dropped.effects.length, 0);
  assert.equal(dropped.issues[0].code, "unknown-effect");

  // Attach validation
  const tok = "a".repeat(32);
  const okAttach = normalizeEffects({ type: "attach", src: `stage:${tok}`, name: "../dir/report.pdf", mediaType: "application/pdf" }, {
    panels, capabilities: fullCaps, userGesture: true,
  });
  assert.equal(okAttach.violation, false);
  assert.deepEqual(okAttach.effects, [{ type: "attach", src: `stage:${tok}`, name: "report.pdf", mediaType: "application/pdf" }]);
  assert.equal(normalizeEffects({ type: "attach", src: `stage:${tok}`, name: "a.txt" }, { panels, capabilities: fullCaps, userGesture: false }).violation, true);
  assert.equal(normalizeEffects({ type: "attach", src: "asset:../secret.png", name: "s.png" }, { panels, capabilities: fullCaps, userGesture: true }).violation, true);
  assert.equal(normalizeEffects({ type: "attach", src: `stage:${tok}`, name: "a.txt" }, { panels, capabilities: { declared: [], features: ["attach"] }, userGesture: true }).violation, false);

  // Prompt validation
  const promptEff = {
    type: "prompt",
    action: "apply",
    title: "Create tag",
    fields: [
      { name: "tag", type: "text", label: "Tag", required: true, maxLength: 32 },
      { name: "push", type: "toggle", label: "Push", default: false },
      { name: "kind", type: "select", label: "Kind", options: [{ value: "rel", label: "Release" }], default: "rel" },
    ],
  };
  const okPrompt = normalizeEffects(promptEff, { panels, capabilities: fullCaps, userGesture: true });
  assert.equal(okPrompt.violation, false);
  assert.equal(okPrompt.effects.length, 1);
  // Password type forbidden, recursive promptResult forbidden, >1 prompt forbidden, missing gesture forbidden
  assert.equal(normalizeEffects({ ...promptEff, fields: [{ name: "pw", type: "password", label: "PW" }] }, { panels, capabilities: fullCaps, userGesture: true }).violation, true);
  assert.equal(normalizeEffects(promptEff, { panels, capabilities: fullCaps, userGesture: true, promptResult: true }).violation, true);
  assert.equal(normalizeEffects([promptEff, promptEff], { panels, capabilities: fullCaps, userGesture: true }).violation, true);
  assert.equal(normalizeEffects(promptEff, { panels, capabilities: fullCaps, userGesture: false }).violation, true);

  // open.params requires negotiated `open-params` feature: stripped on other pages, drops `session` whole (no violation).
  const noOpenParamsCaps = { declared: ["canvas"], features: ["canvas"] };
  const strippedTerm = normalizeEffects({ type: "open", page: "terminal", params: { cwd: "/repo" } }, { panels, capabilities: noOpenParamsCaps });
  assert.equal(strippedTerm.violation, false);
  assert.deepEqual(strippedTerm.effects, [{ type: "open", page: "terminal" }]);
  assert.equal(strippedTerm.issues[0].code, "unknown-effect");

  const droppedSession = normalizeEffects({ type: "open", page: "session", params: { sessionId: "s1" } }, { panels, capabilities: noOpenParamsCaps });
  assert.equal(droppedSession.violation, false);
  assert.deepEqual(droppedSession.effects, []);
  assert.equal(droppedSession.issues[0].code, "unknown-effect");

  // Bare open(session) without params.sessionId is rejected as bad-effect.
  const bareSession = normalizeEffects({ type: "open", page: "session" }, { panels, capabilities: fullCaps });
  assert.equal(bareSession.violation, true);
  assert.deepEqual(bareSession.effects, []);
  assert.equal(bareSession.issues[0].code, "bad-effect");

  const fallbackNoParams = normalizeEffects({ type: "open", page: "canvas:c1", params: { tab: "a" } }, {
    panels, canvases, canvasFallbacks, capabilities: { declared: ["canvas"], features: [] },
  });
  assert.equal(fallbackNoParams.violation, false);
  assert.deepEqual(fallbackNoParams.effects, [{ type: "open", page: "panel:p1" }]);
  assert.equal(fallbackNoParams.issues[0].code, "unknown-effect");
});

test("canvas fallbackPanel readiness without WebView, app features in requires, and reserved settings.items id", (t) => {
  const dir = makeTempPkg(t, {
    "views/fb.json": JSON.stringify({ type: "text", text: "Fallback" }),
    "ui/index.html": "<!doctype html><html></html>",
  });

  // 1. Canvas with ready fallbackPanel stays ready when app lacks `canvas` feature; without fallbackPanel it is unready.
  const canvasPkg = {
    name: "canvas-fb",
    version: "1.0.0",
    dshGo: {
      v: 1,
      capabilities: ["canvas"],
      contributes: {
        panels: [{ id: "fb", title: "Fallback", view: "views/fb.json" }],
        canvases: [
          { id: "with-fb", title: "With FB", root: "ui", entry: "index.html", fallbackPanel: "fb" },
          { id: "no-fb", title: "No FB", root: "ui", entry: "index.html" },
        ],
      },
    },
  };
  const noCanvasRow = checkManifest(canvasPkg, dir, { features: [] });
  assert.equal(noCanvasRow.state, "ok");
  assert.equal(noCanvasRow.plugin.contributes.canvases.find((c) => c.id === "with-fb").ready, true);
  assert.equal(noCanvasRow.plugin.contributes.canvases.find((c) => c.id === "no-fb").ready, false);

  // Canvas requiring an extra unmet feature stays unready even with fallbackPanel.
  const extraReqPkg = {
    name: "canvas-req",
    version: "1.0.0",
    dshGo: {
      v: 1,
      capabilities: ["canvas"],
      contributes: {
        panels: [{ id: "fb", title: "Fallback", view: "views/fb.json" }],
        canvases: [{ id: "need-prompt", title: "Prompt", root: "ui", entry: "index.html", fallbackPanel: "fb", requires: ["canvas", "prompt"] }],
      },
    },
  };
  assert.equal(checkManifest(extraReqPkg, dir, { features: [] }).plugin.contributes.canvases[0].ready, false);
  assert.equal(checkManifest(extraReqPkg, dir, { features: ["prompt"] }).plugin.contributes.canvases[0].ready, true);

  // 2. App-negotiated features (`prompt`, `open-params`) work in `requires` without declaring `manifest.capabilities`.
  const appFeatPkg = {
    name: "app-feat-only",
    version: "1.0.0",
    dshGo: {
      v: 1,
      contributes: {
        "composer.actions": [{ id: "ask", label: "Ask", requires: ["prompt", "open-params"] }],
      },
    },
  };
  const parsedAppFeat = parseManifest(appFeatPkg, dir);
  assert.deepEqual(parsedAppFeat.issues, []);
  assert.equal(parsedAppFeat.capabilities, undefined);
  assert.deepEqual(parsedAppFeat.items["composer.actions"][0].requires, ["prompt", "open-params"]);
  assert.equal(checkManifest(appFeatPkg, dir, { features: [] }).plugin.contributes["composer.actions"][0].ready, false);
  assert.equal(checkManifest(appFeatPkg, dir, { features: ["prompt", "open-params"] }).plugin.contributes["composer.actions"][0].ready, true);

  // Putting app-only feature in manifest.capabilities emits warning and excludes it from declared capabilities.
  const warnCaps = parseManifest({ name: "warn-caps", version: "1.0.0", dshGo: { v: 1, capabilities: ["prompt", "attach"], contributes: {} } }, dir);
  assert.deepEqual(warnCaps.capabilities, ["attach"]);
  assert.ok(warnCaps.issues.some((i) => i.path === "/dshGo/capabilities/0" && i.severity === "warn"));

  // 3. Reserved contribution id "settings.items" is rejected across surfaces.
  const reserved = parseManifest({
    name: "reserved-id",
    version: "1.0.0",
    dshGo: {
      v: 1,
      capabilities: ["canvas"],
      contributes: {
        panels: [{ id: "settings.items", title: "Clash" }],
        "composer.actions": [{ id: "settings.items", label: "Clash" }],
        "settings.items": [{ id: "settings.items", group: "general", kind: "action", label: "Clash" }],
        canvases: [{ id: "settings.items", title: "Clash", root: "ui", entry: "index.html" }],
      },
    },
  }, dir);
  assert.equal(reserved.items.panels.length, 0);
  assert.equal(reserved.items["composer.actions"].length, 0);
  assert.equal(reserved.items["settings.items"].length, 0);
  assert.equal(reserved.items.canvases.length, 0);
  assert.equal(reserved.issues.filter((i) => i.code === "invalid-field" && i.message.includes("reserved")).length, 4);
});
