// NA v1.5 static offline canvas asset routes:
//   GET /dsh-go/v1/canvas/<pkg>/<id>/_manifest
//   GET /dsh-go/v1/canvas/<pkg>/<id>/<relPath...>
// Enforces realpath containment inside declared canvas.root, blocks symlinks escaping root,
// hidden dotfiles, non-whitelisted extensions, and enforces file-count / byte budgets.
import { lstat, readdir, readFile, realpath, stat } from "node:fs/promises";
import { extname, isAbsolute, join, relative, sep } from "node:path";
import { ID, LIMITS, PROTOCOL } from "./limits.js";
import { insidePackage } from "./manifest.js";

const MAX_SCAN_ENTRIES = 500;
const MAX_SCAN_DEPTH = 8;

export const CANVAS_MIME = Object.freeze({
  ".html": "text/html; charset=utf-8",
  ".htm": "text/html; charset=utf-8",
  ".js": "text/javascript; charset=utf-8",
  ".mjs": "text/javascript; charset=utf-8",
  ".css": "text/css; charset=utf-8",
  ".json": "application/json; charset=utf-8",
  ".svg": "image/svg+xml",
  ".png": "image/png",
  ".jpg": "image/jpeg",
  ".jpeg": "image/jpeg",
  ".webp": "image/webp",
  ".gif": "image/gif",
  ".woff2": "font/woff2",
});

function resolvedTargetSegments(realRoot, targetReal) {
  if (!targetReal.startsWith(realRoot + sep)) return undefined;
  const rel = relative(realRoot, targetReal);
  if (rel === "" || rel.startsWith("..") || isAbsolute(rel)) return undefined;
  const segs = rel.split(sep);
  if (segs.some((s) => s === "" || s === "." || s === ".." || s.startsWith(".") || s.includes("/") || s.includes("\\") || s.includes("\0"))) {
    return undefined;
  }
  return segs;
}

const SECURITY_HEADERS = Object.freeze({
  "cache-control": "no-store",
  "x-content-type-options": "nosniff",
  "referrer-policy": "no-referrer",
});

export class CanvasRoute {
  constructor(core, { fail, sendJson }) {
    this.core = core;
    this.fail = fail;
    this.sendJson = sendJson;
  }

  /** Walks `rootDir` within `realRoot`, collecting whitelisted static files and enforcing budgets. */
  async #scanRoot(rootDir) {
    const L = this.core.limits ?? LIMITS;
    let realRoot;
    try {
      realRoot = await realpath(rootDir);
      const st = await stat(realRoot);
      if (!st.isDirectory()) throw new Error("not dir");
    } catch {
      this.fail(404, "not-found", "canvas root directory not found");
    }
    const files = [];
    let totalBytes = 0;
    let scannedEntries = 0;
    const walk = async (dir, relPrefix, depth) => {
      const entries = await readdir(dir);
      entries.sort();
      for (const name of entries) {
        scannedEntries++;
        if (scannedEntries > MAX_SCAN_ENTRIES) {
          this.fail(413, "too-large", `canvas exceeds ${MAX_SCAN_ENTRIES} scanned entries`);
        }
        if (name === "" || name.startsWith(".") || name.includes("\\") || name.includes("\0")) continue;
        const full = join(dir, name);
        const rel = relPrefix ? `${relPrefix}/${name}` : name;
        const lst = await lstat(full);
        let targetReal;
        try {
          targetReal = await realpath(full);
        } catch {
          this.fail(403, "forbidden", "canvas contains a broken or inaccessible link");
        }
        if (targetReal !== realRoot && !targetReal.startsWith(realRoot + sep)) {
          this.fail(403, "forbidden", "canvas link escapes declared root");
        }
        const st = lst.isSymbolicLink() ? await stat(targetReal) : lst;
        if (st.isDirectory()) {
          if (lst.isSymbolicLink()) this.fail(403, "forbidden", "canvas directory symlinks are not allowed");
          if (depth >= MAX_SCAN_DEPTH) {
            this.fail(413, "too-large", `canvas directory depth exceeds ${MAX_SCAN_DEPTH}`);
          }
          await walk(full, rel, depth + 1);
          continue;
        }
        if (!st.isFile()) continue;
        const realSegs = resolvedTargetSegments(realRoot, targetReal);
        if (lst.isSymbolicLink() && realSegs === undefined) {
          this.fail(403, "forbidden", "canvas symlink targets a hidden or inaccessible path");
        }
        const mediaType = CANVAS_MIME[extname(name).toLowerCase()];
        if (mediaType === undefined) continue;
        if (realSegs === undefined || CANVAS_MIME[extname(realSegs[realSegs.length - 1]).toLowerCase()] === undefined) {
          this.fail(403, "forbidden", "canvas symlink targets a hidden or unsupported file");
        }
        if (files.length >= L.canvasMaxFiles) {
          this.fail(413, "too-large", `canvas exceeds ${L.canvasMaxFiles} files`);
        }
        if (st.size > L.canvasFileBytes) {
          this.fail(413, "too-large", `canvas file ${rel} exceeds ${L.canvasFileBytes} bytes`);
        }
        totalBytes += st.size;
        if (totalBytes > L.canvasTotalBytes) {
          this.fail(413, "too-large", `canvas total size exceeds ${L.canvasTotalBytes} bytes`);
        }
        files.push({ path: rel, bytes: st.size, mediaType });
      }
    };
    await walk(realRoot, "", 0);
    return { realRoot, files, totalBytes };
  }

  async handle(req, res, pkg, tail) {
    if (req.method !== "GET" && req.method !== "HEAD") this.fail(405, "method-not-allowed", "GET only");
    const [canvasId, ...relSegs] = tail;
    if (!ID.test(canvasId ?? "") || relSegs.length === 0) this.fail(400, "bad-request", "path must be canvas/<pkg>/<id>/_manifest or <path>");
    const rec = this.core.plugin(pkg);
    if (rec === undefined) this.fail(404, "not-found", `no enabled plugin ${pkg} declares dshGo`);
    const state = this.core.stateOf(rec);
    if (state === "degraded") this.fail(409, "degraded", `${pkg} is degraded for this run`);
    if (state !== "ok") this.fail(409, "not-native", `${pkg} is ${state}`);
    if (!rec.parsed.capabilities?.includes("canvas")) this.fail(404, "not-found", `${pkg} does not declare canvas capability`);
    const item = rec.parsed.items.canvases?.find((c) => c.id === canvasId);
    if (item === undefined || item.rootDir === undefined) this.fail(404, "not-found", `${pkg} declares no canvas ${canvasId}`);

    if (relSegs.length === 1 && relSegs[0] === "_manifest") {
      const scan = await this.#scanRoot(item.rootDir);
      if (!scan.files.some((f) => f.path === item.entry)) {
        this.fail(404, "not-found", "canvas entry file missing or exceeds budget");
      }
      if (req.method === "HEAD") {
        const body = JSON.stringify({ v: PROTOCOL, pkg, id: canvasId, entry: item.entry, files: scan.files, totalBytes: scan.totalBytes });
        res.writeHead(200, { ...SECURITY_HEADERS, "content-type": "application/json; charset=utf-8", "content-length": Buffer.byteLength(body) });
        res.end();
        return;
      }
      this.sendJson(res, 200, { v: PROTOCOL, pkg, id: canvasId, entry: item.entry, files: scan.files, totalBytes: scan.totalBytes }, SECURITY_HEADERS);
      return;
    }

    if (relSegs.length - 1 > MAX_SCAN_DEPTH
      || relSegs.some((s) => s === "" || s === "." || s === ".." || s.startsWith(".") || s.includes("/") || s.includes("\\") || s.includes("\0"))) {
      this.fail(404, "not-found", "no such canvas file");
    }
    const relPath = relSegs.join("/");
    const mediaType = CANVAS_MIME[extname(relSegs[relSegs.length - 1]).toLowerCase()];
    if (mediaType === undefined) this.fail(404, "not-found", "unsupported canvas file type");

    const L = this.core.limits ?? LIMITS;
    const candidate = insidePackage(item.rootDir, relPath);
    if (candidate === undefined) this.fail(404, "not-found", "no such canvas file");
    let realFile;
    let st;
    try {
      const realRoot = await realpath(item.rootDir);
      // Reject directory symlinks along every intermediate segment before reading target.
      let cur = realRoot;
      for (let i = 0; i < relSegs.length - 1; i++) {
        cur = join(cur, relSegs[i]);
        const segStat = await lstat(cur);
        if (segStat.isSymbolicLink() || !segStat.isDirectory()) this.fail(404, "not-found", "no such canvas file");
      }
      const finalPath = join(cur, relSegs[relSegs.length - 1]);
      const finalLstat = await lstat(finalPath);
      const resolved = await realpath(finalPath);
      const realSegs = resolvedTargetSegments(realRoot, resolved);
      if (realSegs === undefined) this.fail(404, "not-found", "no such canvas file");
      if (CANVAS_MIME[extname(realSegs[realSegs.length - 1]).toLowerCase()] === undefined) {
        this.fail(404, "not-found", "unsupported canvas file type");
      }
      realFile = resolved;
      st = finalLstat.isSymbolicLink() ? await stat(realFile) : finalLstat;
      if (!st.isFile()) this.fail(404, "not-found", "no such canvas file");
    } catch (error) {
      if (error?.status) throw error;
      this.fail(404, "not-found", "no such canvas file");
    }
    if (st.size > L.canvasFileBytes) this.fail(413, "too-large", `canvas file exceeds ${L.canvasFileBytes} bytes`);
    const bytes = await readFile(realFile);
    if (bytes.length > L.canvasFileBytes) this.fail(413, "too-large", `canvas file exceeds ${L.canvasFileBytes} bytes`);
    res.writeHead(200, {
      ...SECURITY_HEADERS,
      "content-type": mediaType,
      "content-length": bytes.length,
    });
    res.end(req.method === "HEAD" ? undefined : bytes);
  }
}
