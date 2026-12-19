// NA v1.5 HTTP + WebSocket integration tests through bridge apply():
// mentions/query, fence/render, views/sub for cards/docks/settings/sessionBadge,
// single-use staged attachments, prompt round-trip, before-send/event routes, and canvas security jail.
//   node --test runtime/tests/native-v15-routes-canvas.test.mjs
import assert from "node:assert/strict";
import { once } from "node:events";
import { mkdtempSync, mkdirSync, rmSync, symlinkSync, writeFileSync } from "node:fs";
import { createServer } from "node:http";
import { connect } from "node:net";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { setTimeout as delay } from "node:timers/promises";
import { test } from "node:test";
import { pathToFileURL } from "node:url";
import { apply } from "../bridge/dsh-go-bridge/lib/index.js";
import { encodeFrame } from "../bridge/dsh-go-bridge/lib/native/ws.js";

async function startFixture(t, pluginSpecs, { guardReject = false, nativeLimits = {} } = {}) {
  const root = mkdtempSync(join(tmpdir(), "dsh-v15-routes-"));
  const storageRoot = join(root, "plugin-storage");
  t.after(() => rmSync(root, { recursive: true, force: true }));

  const entries = pluginSpecs.map((spec, idx) => {
    const dir = join(root, `p-${idx}`);
    mkdirSync(dir, { recursive: true });
    for (const [rel, content] of Object.entries(spec.files ?? {})) {
      const full = join(dir, rel);
      mkdirSync(join(full, ".."), { recursive: true });
      writeFileSync(full, content);
    }
    const pkgJsonPath = join(dir, "package.json");
    writeFileSync(pkgJsonPath, JSON.stringify({ name: spec.name, version: "1.0.0", dshGo: spec.dshGo }));
    const fiber = { uid: idx + 1, effects: [] };
    const entry = {
      options: { name: spec.name },
      disabled: false,
      fiber,
      dir,
      pkgJsonPath,
      parent: { tree: { ctx: { baseUrl: pathToFileURL(join(root, "package.json")).href } } },
    };
    fiber.entry = entry;
    return entry;
  });

  const exact = new Map();
  const prefixes = new Map();
  const upgrades = new Map();
  const webServer = {
    exact, prefixes, upgrades,
    tapIndex: () => () => {},
    getOrigin: () => `http://127.0.0.1:${port}`,
    register(route) {
      const table = route.kind === "exact" ? exact : prefixes;
      table.set(route.path, route);
      return () => table.delete(route.path);
    },
    registerUpgrade(route) {
      upgrades.set(route.path, route);
      return () => upgrades.delete(route.path);
    },
  };
  let rejection = guardReject ? 401 : undefined;
  const services = {
    webServer,
    connection: { requestRejection: () => rejection },
    loader: { entries: () => entries },
    pluginPackages: { packageOf: (name) => {
      const e = entries.find((x) => x.options.name === name);
      return e ? { name: e.options.name, manifestPath: e.pkgJsonPath, dir: e.dir } : undefined;
    } },
  };
  const listeners = new Map();
  const disposers = [];
  const ctx = {
    logger: { warn() {} },
    webServer,
    get: (k) => services[k],
    provide: (k, v) => { services[k] = v; },
    on: (ev, fn) => {
      if (!listeners.has(ev)) listeners.set(ev, new Set());
      listeners.get(ev).add(fn);
      return () => listeners.get(ev).delete(fn);
    },
    emit: (ev, ...args) => { for (const fn of listeners.get(ev) ?? []) fn(...args); },
    effect: (fn) => { const d = fn(); if (typeof d === "function") disposers.push(d); return d; },
    inject: (deps, fn) => { if (deps.every((d) => services[d] !== undefined)) fn(ctx); },
  };
  const server = createServer((req, res) => {
    const pathname = new URL(req.url ?? "/", "http://127.0.0.1").pathname;
    const hit = exact.get(pathname) ?? [...prefixes.entries()].find(([p]) => pathname === p || pathname.startsWith(`${p}/`))?.[1];
    if (!hit) { res.writeHead(404); res.end(); return; }
    Promise.resolve(hit.handler(req, res)).catch(() => { if (!res.headersSent) { res.writeHead(500); res.end(); } });
  });
  server.on("upgrade", (req, socket, head) => {
    const pathname = new URL(req.url ?? "/", "http://127.0.0.1").pathname;
    const hit = upgrades.get(pathname);
    if (!hit) { socket.destroy(); return; }
    hit.handler(req, socket, head);
  });
  server.listen(0, "127.0.0.1");
  await once(server, "listening");
  const { port } = server.address();
  apply(ctx, { persist: false, guardRoutes: false, native: { storageRoot, ...nativeLimits } });
  t.after(async () => {
    for (const d of disposers.reverse()) await Promise.resolve(d()).catch(() => {});
    server.close();
  });

  const callerOf = (i) => ({
    fiber: entries[i].fiber,
    effect(fn) { const d = fn(); entries[i].fiber.effects.push(d); return d; },
  });
  const serviceOf = (i) => Object.create(services.dshGo, { ctx: { value: callerOf(i) } });

  async function req(path, { method = "GET", body, headers = {} } = {}) {
    const res = await fetch(`http://127.0.0.1:${port}${path}`, {
      method,
      headers: body !== undefined ? { "content-type": "application/json", ...headers } : headers,
      body: body !== undefined ? JSON.stringify(body) : undefined,
    });
    const ct = res.headers.get("content-type") ?? "";
    const buf = Buffer.from(await res.arrayBuffer());
    return {
      status: res.status,
      headers: res.headers,
      buf,
      json: ct.includes("application/json") && buf.length > 0 ? JSON.parse(buf.toString("utf8")) : undefined,
    };
  }

  async function openWs(features = ["canvas", "hooks", "before-send", "attach", "prompt", "open-params"]) {
    const socket = connect(port, "127.0.0.1");
    await once(socket, "connect");
    socket.write(
      `GET /dsh-go/v1/stream HTTP/1.1\r\nHost: 127.0.0.1:${port}\r\nUpgrade: websocket\r\nConnection: Upgrade\r\nSec-WebSocket-Key: dGhlIHNhbXBsZSBub25jZQ==\r\nSec-WebSocket-Version: 13\r\n\r\n`,
    );
    let buf = Buffer.alloc(0);
    let upgraded = false;
    const msgs = [];
    const waiters = [];
    const push = (m) => { if (waiters.length) waiters.shift()(m); else msgs.push(m); };
    socket.on("data", (chunk) => {
      buf = Buffer.concat([buf, chunk]);
      if (!upgraded) {
        const i = buf.indexOf("\r\n\r\n");
        if (i === -1) return;
        upgraded = true;
        buf = buf.subarray(i + 4);
      }
      while (buf.length >= 2) {
        const op = buf[0] & 0x0f;
        let len = buf[1] & 0x7f;
        let off = 2;
        if (len === 126) { if (buf.length < 4) return; len = buf.readUInt16BE(2); off = 4; }
        else if (len === 127) { if (buf.length < 10) return; len = Number(buf.readBigUInt64BE(2)); off = 10; }
        if (buf.length < off + len) return;
        const payload = buf.subarray(off, off + len);
        buf = buf.subarray(off + len);
        if (op === 1) push(JSON.parse(payload.toString("utf8")));
      }
    });
    const send = (obj) => {
      const payload = Buffer.from(JSON.stringify(obj), "utf8");
      const mask = Buffer.from([1, 2, 3, 4]);
      const masked = Buffer.allocUnsafe(payload.length);
      for (let i = 0; i < payload.length; i++) masked[i] = payload[i] ^ mask[i & 3];
      let header;
      if (payload.length < 126) header = Buffer.from([0x81, 0x80 | payload.length]);
      else { header = Buffer.alloc(4); header[0] = 0x81; header[1] = 0x80 | 126; header.writeUInt16BE(payload.length, 2); }
      socket.write(Buffer.concat([header, mask, masked]));
    };
    const next = () => (msgs.length ? Promise.resolve(msgs.shift()) : new Promise((r) => waiters.push(r)));
    await delay(20);
    send({ t: "hello", v: [1], features, locale: "en" });
    const welcome = await next();
    assert.equal(welcome.t, "welcome");
    t.after(() => socket.destroy());
    return { socket, send, next, conn: welcome.conn, welcome };
  }

  return { root, entries, ctx, req, openWs, serviceOf, setRejection: (r) => { rejection = r; }, encodeFrame };
}

test("mentions/query, fence/render with LRU cache, views + WS feeds for cards/docks/settings/sessionBadge", async (t) => {
  const f = await startFixture(t, [
    {
      name: "alpha",
      dshGo: {
        v: 1,
        capabilities: ["hooks"],
        contributes: {
          "settings.items": [{ id: "auto", group: "general", kind: "toggle", label: "Auto", defaultValue: false }],
          "drawer.sessionBadge": [{ id: "badge" }],
          "overview.cards": [{ id: "card", title: "Metrics", backends: ["*"] }],
          "composer.docks": [{ id: "dock", title: "Tasks", backends: ["*"] }],
          "composer.mentions": [{ id: "m-dsh", prefix: "doc", label: "Docs", backends: ["dsh"] }, { id: "m-ext", prefix: "pr", label: "PRs", backends: ["external"] }],
          "message.fences": [{ id: "f-chart", languages: ["chart"], label: "Chart", backends: ["*"] }],
        },
      },
    },
  ]);
  const svc = f.serviceOf(0);
  svc.settings((_s, emit) => { emit({ auto: { checked: true, subtitle: "Enabled" } }); });
  svc.sessionBadge("badge", (_s, emit) => { emit({ s1: { text: "3 tasks", tone: "info" } }); });
  svc.overviewCard("card", { view: { type: "text", text: "Card body" }, data: (_s, emit) => { emit({ count: 7 }); } });
  svc.dock("dock", { view: { type: "text", text: "Dock body" }, data: (_s, emit) => { emit({ open: true }); } });
  svc.mention("m-dsh", (q) => [{ label: `Doc ${q}`, detail: "DSH only", insertText: `@doc:${q}` }]);
  svc.mention("m-ext", (q) => [{ label: `PR ${q}`, detail: "Ext only", insertText: `@pr:${q}` }]);
  let fenceCalls = 0;
  svc.fence("f-chart", ({ content }) => {
    fenceCalls++;
    return { view: { type: "text", text: `Rendered:${content}` }, data: { len: content.length } };
  });

  // Capabilities includes v1.5 families
  const capsRes = await f.req("/dsh-go/v1/capabilities");
  assert.equal(capsRes.status, 200);
  for (const cap of ["native-mentions", "native-fences", "native-hooks", "native-storage", "native-canvas", "native-attachments"]) {
    assert.ok(capsRes.json.capabilities.includes(cap), cap);
  }

  // Mentions respects backends filter
  const mDsh = await f.req("/dsh-go/v1/mentions/query", { method: "POST", body: { v: 1, query: "api", scope: { sessionId: "s1", backend: "dsh" } } });
  assert.equal(mDsh.status, 200);
  assert.equal(mDsh.json.items.length, 1);
  assert.equal(mDsh.json.items[0].prefix, "doc");
  const mExt = await f.req("/dsh-go/v1/mentions/query", { method: "POST", body: { v: 1, query: "42", scope: { sessionId: "claude/1", backend: "claude" } } });
  assert.equal(mExt.json.items.length, 1);
  assert.equal(mExt.json.items[0].prefix, "pr");

  // Fence render + LRU cache
  const fr1 = await f.req("/dsh-go/v1/fence/render", { method: "POST", body: { v: 1, pkg: "alpha", id: "f-chart", language: "chart", content: "a=1", scope: { sessionId: "s1", backend: "claude" } } });
  const fr2 = await f.req("/dsh-go/v1/fence/render", { method: "POST", body: { v: 1, pkg: "alpha", id: "f-chart", language: "chart", content: "a=1", scope: { sessionId: "s1", backend: "claude" } } });
  assert.equal(fr1.status, 200);
  assert.equal(fr1.json.view.text, "Rendered:a=1");
  assert.deepEqual(fr1.json.data, { len: 3 });
  assert.equal(fr2.status, 200);
  assert.equal(fenceCalls, 1, "second identical fence render served from LRU cache");

  // Views route serves overview.cards & composer.docks
  const cardRes = await f.req("/dsh-go/v1/views/alpha/card?v=1&sessionId=s1");
  assert.equal(cardRes.status, 200);
  assert.equal(cardRes.json.title, "Metrics");
  assert.deepEqual(cardRes.json.data, { count: 7 });
  const dockRes = await f.req("/dsh-go/v1/views/alpha/dock?v=1&sessionId=s1");
  assert.equal(dockRes.status, 200);
  assert.deepEqual(dockRes.json.data, { open: true });

  // WS subscriptions for settings.items & drawer.sessionBadge
  const ws = await f.openWs();
  ws.send({ t: "sub", sub: "set", pkg: "alpha", id: "settings.items", scope: {} });
  const setMsg = await ws.next();
  assert.equal(setMsg.t, "data");
  assert.equal(setMsg.data.auto.checked, true);

  ws.send({ t: "sub", sub: "bdg", pkg: "alpha", id: "badge", scope: {} });
  const bdgMsg = await ws.next();
  assert.equal(bdgMsg.t, "data");
  assert.equal(bdgMsg.data.s1.text, "3 tasks");
});

test("attach single-use download + disconnect revocation, and prompt round-trip forbids recursion", async (t) => {
  const f = await startFixture(t, [
    {
      name: "helper",
      dshGo: {
        v: 1,
        capabilities: ["attach"],
        contributes: {
          "composer.actions": [{ id: "go", label: "Go" }, { id: "ask", label: "Ask" }],
        },
      },
    },
  ]);
  const svc = f.serviceOf(0);
  svc.on("go", () => {
    const src = svc.stageAttachment({ name: "summary.txt", body: Buffer.from("hello-attach"), mediaType: "text/plain" });
    return { type: "attach", src, name: "summary.txt" };
  });
  svc.on("ask", (_scope, ev) => {
    if (ev.action === "submit") {
      if (ev.value.values?.loop === true) {
        return { type: "prompt", action: "submit", title: "Loop", fields: [{ name: "x", type: "text", label: "X" }] };
      }
      return { type: "insert", text: `Tag:${ev.value.values.tag}` };
    }
    return {
      type: "prompt",
      action: "submit",
      title: "Tag",
      fields: [
        { name: "tag", type: "text", label: "Tag", required: true },
        { name: "loop", type: "toggle", label: "Loop" },
      ],
    };
  });

  const ws = await f.openWs();
  // 1. Attach single-use flow
  const inv1 = await f.req("/dsh-go/v1/invoke", {
    method: "POST",
    body: { v: 1, pkg: "helper", id: "go", surface: "composer.actions", stream: ws.conn, userGesture: true, scope: { sessionId: "s1" } },
  });
  assert.equal(inv1.status, 200);
  const eff = inv1.json.effects[0];
  assert.equal(eff.type, "attach");
  assert.equal(eff.bytes, 12);
  const tok = eff.src.slice("stage:".length);
  const dl1 = await f.req(`/dsh-go/v1/attachments/helper/${tok}?stream=${ws.conn}`);
  assert.equal(dl1.status, 200);
  assert.equal(dl1.buf.toString("utf8"), "hello-attach");
  assert.equal(dl1.headers.get("cache-control"), "no-store");
  assert.equal(dl1.headers.get("x-content-type-options"), "nosniff");
  // Single-use: second read is 404
  const dl2 = await f.req(`/dsh-go/v1/attachments/helper/${tok}?stream=${ws.conn}`);
  assert.equal(dl2.status, 404);

  // 2. Prompt round-trip + replay rejected + recursive prompt blocked
  const p1 = await f.req("/dsh-go/v1/invoke", {
    method: "POST",
    body: { v: 1, pkg: "helper", id: "ask", surface: "composer.actions", stream: ws.conn, userGesture: true, scope: { sessionId: "s1" } },
  });
  assert.equal(p1.status, 200);
  const promptId = p1.json.effects[0].promptId;
  assert.equal(promptId.length, 32);
  // Whitespace-only or control-only text fails required check after cleanBlock + trim (400 bad-request).
  const blankPrompt = await f.req("/dsh-go/v1/invoke", {
    method: "POST",
    body: { v: 1, pkg: "helper", id: "ask", surface: "composer.actions", action: "submit", promptId, stream: ws.conn, userGesture: true, scope: { sessionId: "s1" }, value: { submitted: true, values: { tag: "   \t\n  " } } },
  });
  assert.equal(blankPrompt.status, 400);
  const ctrlPrompt = await f.req("/dsh-go/v1/invoke", {
    method: "POST",
    body: { v: 1, pkg: "helper", id: "ask", surface: "composer.actions", action: "submit", promptId, stream: ws.conn, userGesture: true, scope: { sessionId: "s1" }, value: { submitted: true, values: { tag: "\x00\x01\x02" } } },
  });
  assert.equal(ctrlPrompt.status, 400);
  const p2 = await f.req("/dsh-go/v1/invoke", {
    method: "POST",
    body: { v: 1, pkg: "helper", id: "ask", surface: "composer.actions", action: "submit", promptId, stream: ws.conn, userGesture: true, scope: { sessionId: "s1" }, value: { submitted: true, values: { tag: "v1.5" } } },
  });
  assert.equal(p2.status, 200);
  assert.deepEqual(p2.json.effects, [{ type: "insert", text: "Tag:v1.5" }]);
  // Replay consumed promptId -> 404
  const replay = await f.req("/dsh-go/v1/invoke", {
    method: "POST",
    body: { v: 1, pkg: "helper", id: "ask", surface: "composer.actions", action: "submit", promptId, stream: ws.conn, userGesture: true, scope: { sessionId: "s1" }, value: { submitted: false } },
  });
  assert.equal(replay.status, 404);

  // Recursive prompt inside prompt callback is rejected as bad-effect
  const p3 = await f.req("/dsh-go/v1/invoke", {
    method: "POST",
    body: { v: 1, pkg: "helper", id: "ask", surface: "composer.actions", stream: ws.conn, userGesture: true, scope: { sessionId: "s1" } },
  });
  const p4 = await f.req("/dsh-go/v1/invoke", {
    method: "POST",
    body: { v: 1, pkg: "helper", id: "ask", surface: "composer.actions", action: "submit", promptId: p3.json.effects[0].promptId, stream: ws.conn, userGesture: true, scope: { sessionId: "s1" }, value: { submitted: true, values: { tag: "x", loop: true } } },
  });
  assert.equal(p4.status, 200);
  assert.equal(p4.json.effects.length, 0);
  assert.equal(p4.json.issues[0].code, "bad-effect");

  // 3. Disconnect revokes staged attachment
  const inv2 = await f.req("/dsh-go/v1/invoke", {
    method: "POST",
    body: { v: 1, pkg: "helper", id: "go", surface: "composer.actions", stream: ws.conn, userGesture: true, scope: { sessionId: "s1" } },
  });
  const tok2 = inv2.json.effects[0].src.slice("stage:".length);
  ws.socket.destroy();
  await delay(30);
  assert.equal((await f.req(`/dsh-go/v1/attachments/helper/${tok2}?stream=${ws.conn}`)).status, 404);
});

test("canvas static route enforces auth guard, realpath jail, symlink escape, dotfile, extension and budget caps", async (t) => {
  const f = await startFixture(t, [
    {
      name: "viz",
      dshGo: {
        v: 1,
        capabilities: ["canvas"],
        contributes: {
          canvases: [{ id: "board", title: "Board", root: "ui", entry: "index.html" }],
        },
      },
      files: {
        "ui/index.html": "<!doctype html><script src=\"app.js\"></script>",
        "ui/app.js": "console.log('ok');",
        "ui/.env": "SECRET=1",
        "ui/.hidden/secret.js": "console.log('hidden');",
        "ui/shell.sh": "echo no",
        "ui/mod.wasm": Buffer.from([0x00, 0x61, 0x73, 0x6d]),
        "outside.js": "console.log('escaped');",
      },
    },
  ]);

  // Auth guard runs before canvas route
  f.setRejection(401);
  assert.equal((await f.req("/dsh-go/v1/canvas/viz/board/_manifest")).status, 401);
  f.setRejection(undefined);

  // Valid _manifest and asset reads with strict headers (.wasm excluded)
  const man = await f.req("/dsh-go/v1/canvas/viz/board/_manifest");
  assert.equal(man.status, 200);
  assert.equal(man.json.entry, "index.html");
  assert.deepEqual(man.json.files.map((x) => x.path), ["app.js", "index.html"]);
  assert.equal(man.headers.get("cache-control"), "no-store");
  assert.equal(man.headers.get("x-content-type-options"), "nosniff");
  assert.equal(man.headers.get("referrer-policy"), "no-referrer");

  const js = await f.req("/dsh-go/v1/canvas/viz/board/app.js");
  assert.equal(js.status, 200);
  assert.equal(js.buf.toString("utf8"), "console.log('ok');");
  assert.equal(js.headers.get("referrer-policy"), "no-referrer");

  // Dotfile, disallowed extension (including .wasm), and traversal blocked
  assert.equal((await f.req("/dsh-go/v1/canvas/viz/board/.env")).status, 404);
  assert.equal((await f.req("/dsh-go/v1/canvas/viz/board/shell.sh")).status, 404);
  assert.equal((await f.req("/dsh-go/v1/canvas/viz/board/mod.wasm")).status, 404);
  assert.equal((await f.req("/dsh-go/v1/canvas/viz/board/..%2Foutside.js")).status, 404);

  // Symlink escaping root and root-internal symlinks to hidden/non-whitelisted targets blocked
  const pkgDir = f.entries[0].dir;
  let symlinkCreated = false;
  try {
    symlinkSync(join(pkgDir, "outside.js"), join(pkgDir, "ui", "escape.js"));
    symlinkCreated = true;
  } catch {}
  if (symlinkCreated) {
    assert.equal((await f.req("/dsh-go/v1/canvas/viz/board/escape.js")).status, 404);
    assert.equal((await f.req("/dsh-go/v1/canvas/viz/board/_manifest")).status, 403);
    rmSync(join(pkgDir, "ui", "escape.js"));

    // Root-internal symlink to dotfile (ui/leak.js -> ui/.env)
    symlinkSync(join(pkgDir, "ui", ".env"), join(pkgDir, "ui", "leak.js"));
    assert.equal((await f.req("/dsh-go/v1/canvas/viz/board/leak.js")).status, 404);
    assert.equal((await f.req("/dsh-go/v1/canvas/viz/board/_manifest")).status, 403);
    rmSync(join(pkgDir, "ui", "leak.js"));

    // Root-internal symlink to non-whitelisted extension (ui/leak.json -> ui/shell.sh)
    symlinkSync(join(pkgDir, "ui", "shell.sh"), join(pkgDir, "ui", "leak.json"));
    assert.equal((await f.req("/dsh-go/v1/canvas/viz/board/leak.json")).status, 404);
    assert.equal((await f.req("/dsh-go/v1/canvas/viz/board/_manifest")).status, 403);
    rmSync(join(pkgDir, "ui", "leak.json"));
  }
  // Directory symlink inside root (ui/pub -> ui/.hidden) blocked even via Windows junction
  let dirLinkCreated = false;
  try {
    symlinkSync(join(pkgDir, "ui", ".hidden"), join(pkgDir, "ui", "pub"), process.platform === "win32" ? "junction" : "dir");
    dirLinkCreated = true;
  } catch {}
  if (dirLinkCreated) {
    assert.equal((await f.req("/dsh-go/v1/canvas/viz/board/pub/secret.js")).status, 404);
    assert.equal((await f.req("/dsh-go/v1/canvas/viz/board/_manifest")).status, 403);
    rmSync(join(pkgDir, "ui", "pub"), { recursive: true, force: true });
  }

  // Deep directory (>8 levels) -> 413 on _manifest and 404 on direct GET
  const deepDir = join(pkgDir, "ui", "d1", "d2", "d3", "d4", "d5", "d6", "d7", "d8", "d9");
  mkdirSync(deepDir, { recursive: true });
  writeFileSync(join(deepDir, "deep.js"), "1");
  assert.equal((await f.req("/dsh-go/v1/canvas/viz/board/_manifest")).status, 413);
  assert.equal((await f.req("/dsh-go/v1/canvas/viz/board/d1/d2/d3/d4/d5/d6/d7/d8/d9/deep.js")).status, 404);
  rmSync(join(pkgDir, "ui", "d1"), { recursive: true, force: true });

  // Too many non-whitelisted entries (>500) -> 413 even when whitelisted count <= 50
  mkdirSync(join(pkgDir, "ui", "junk"), { recursive: true });
  for (let i = 0; i < 505; i++) writeFileSync(join(pkgDir, "ui", "junk", `n${i}.txt`), "x");
  assert.equal((await f.req("/dsh-go/v1/canvas/viz/board/_manifest")).status, 413);
  rmSync(join(pkgDir, "ui", "junk"), { recursive: true, force: true });

  // Over-file-count budget (>50 files) -> 413
  for (let i = 0; i < 50; i++) writeFileSync(join(pkgDir, "ui", `f${i}.js`), "1");
  assert.equal((await f.req("/dsh-go/v1/canvas/viz/board/_manifest")).status, 413);
});

test("mentions/query enforces aggregated 16 KiB response byte cap across multiple sources", async (t) => {
  const specs = Array.from({ length: 6 }, (_, i) => ({
    name: `mention-p${i}`,
    dshGo: {
      v: 1,
      contributes: {
        "composer.mentions": [
          { id: `m${i}a`, prefix: `p${i}a`, label: `P${i}A`, backends: ["*"] },
          { id: `m${i}b`, prefix: `p${i}b`, label: `P${i}B`, backends: ["*"] },
        ],
      },
    },
  }));
  const f = await startFixture(t, specs);
  for (let i = 0; i < specs.length; i++) {
    const svc = f.serviceOf(i);
    for (const suffix of ["a", "b"]) {
      svc.mention(`m${i}${suffix}`, () => Array.from({ length: 10 }, (_, j) => ({
        label: `Item ${i}${suffix}-${j}`.padEnd(40, "x"),
        detail: "d".repeat(60),
        insertText: `@p${i}${suffix}:${j}:` + "z".repeat(230),
      })));
    }
  }
  const res = await f.req("/dsh-go/v1/mentions/query", {
    method: "POST",
    body: { v: 1, query: "x", scope: { sessionId: "s1", backend: "dsh" } },
  });
  assert.equal(res.status, 200);
  assert.ok(res.json.items.length > 0);
  assert.ok(res.json.items.length < 120, "aggregated response must truncate before all 120 items");
  assert.ok(res.buf.length <= 16384, `expected <= 16384 bytes, got ${res.buf.length}`);
});

test("HTTP hooks/before-send, hooks/event and DELETE storage/<pkg> routes work end-to-end", async (t) => {
  const f = await startFixture(t, [
    { name: "hooked", dshGo: { v: 1, capabilities: ["hooks", "before-send"], contributes: {} } },
  ]);
  const svc = f.serviceOf(0);
  const events = [];
  svc.onEvent("session.opened", (e) => events.push(e));
  svc.onBeforeSend(({ text }) => ({ allow: true, warning: `checked:${text.length}` }));
  await svc.storage.set("k", "v");

  const evRes = await f.req("/dsh-go/v1/hooks/event", { method: "POST", body: { v: 1, event: "session.opened", scope: { sessionId: "s9", backend: "dsh" } } });
  assert.equal(evRes.status, 204);
  await delay(30);
  assert.equal(events.length, 1);
  assert.equal(events[0].scope.sessionId, "s9");

  const bsRes = await f.req("/dsh-go/v1/hooks/before-send", {
    method: "POST",
    body: { v: 1, plugins: ["hooked"], scope: { sessionId: "s9", backend: "dsh" }, text: "hello" },
  });
  assert.equal(bsRes.status, 200);
  assert.equal(bsRes.json.allow, true);
  assert.equal(bsRes.json.warning, "checked:5");
  assert.equal(bsRes.json.byPkg, "hooked");

  // Full 32 KiB of JSON-escaped characters stays within envelope; 32 KiB + 1 still rejects with 413.
  const maxEscaped = await f.req("/dsh-go/v1/hooks/before-send", {
    method: "POST",
    body: { v: 1, plugins: ["hooked"], scope: { sessionId: "s9", backend: "dsh" }, text: '"'.repeat(32768) },
  });
  assert.equal(maxEscaped.status, 200);
  assert.equal(maxEscaped.json.warning, "checked:32768");
  const overText = await f.req("/dsh-go/v1/hooks/before-send", {
    method: "POST",
    body: { v: 1, plugins: ["hooked"], scope: { sessionId: "s9", backend: "dsh" }, text: "x".repeat(32769) },
  });
  assert.equal(overText.status, 413);

  const del1 = await f.req("/dsh-go/v1/storage/hooked", { method: "DELETE" });
  assert.equal(del1.status, 200);
  assert.equal(del1.json.deleted, true);
  const del2 = await f.req("/dsh-go/v1/storage/hooked", { method: "DELETE" });
  assert.equal(del2.status, 200);
  assert.equal(del2.json.deleted, false);

  // Unsupported invoke surface reports supported surfaces in its 400 bad-request message.
  const badSurface = await f.req("/dsh-go/v1/invoke", {
    method: "POST",
    body: { v: 1, pkg: "hooked", id: "tools", surface: "tool.card" },
  });
  assert.equal(badSurface.status, 400);
  assert.equal(badSurface.json?.error?.code, "bad-request");
  for (const s of ["composer.actions", "composer.tools", "message.actions", "session.actions", "composer.strip", "panel"]) {
    assert.ok(badSurface.json?.error?.message?.includes(s), `expected ${s} in ${badSurface.json?.error?.message}`);
  }
});
