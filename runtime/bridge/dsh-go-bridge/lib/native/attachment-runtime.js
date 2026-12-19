// NA v1.5 plugin attachment staging (`ctx.dshGo.stageAttachment`) and single-use download route
// (`GET /dsh-go/v1/attachments/<pkg>/<token>?stream=<conn>`). Memory-bounded and connection-scoped.
import { randomBytes } from "node:crypto";
import { realpathSync, statSync } from "node:fs";
import { sep } from "node:path";
import { insidePackage } from "./manifest.js";
import { cleanLine, isPlainObject, truncateChars } from "./util.js";

const TOKEN = /^[A-Za-z0-9_-]{32}$/;
const MIME = /^[a-z0-9][a-z0-9!#$&^_.+-]{0,63}\/[a-z0-9][a-z0-9!#$&^_.+-]{0,63}$/i;

export class AttachmentRuntime {
  constructor(core, { fail }) {
    this.core = core;
    this.fail = fail;
    this.staged = new Map(); // token -> { token, pkg, uid, stamp, name, mediaType, buffer, bytes, conn, bound, timer }
    this.poolBytes = 0;
    this.off = core.onChanged(() => {
      for (const e of [...this.staged.values()]) {
        if (!this.#pluginAlive(e)) this.revoke(e);
      }
    });
  }

  #pluginAlive(e) {
    const rec = this.core.plugin(e.pkg);
    return rec !== undefined && this.core.stateOf(rec) === "ok"
      && rec.uid === e.uid && rec.stamp === e.stamp;
  }

  #connAlive(e) {
    return e.conn !== undefined && e.conn.helloed && !e.conn.ws.closed && e.conn.features?.includes("attach");
  }

  /** Stages a plugin-supplied byte buffer and returns `stage:<32-char-token>`. */
  stage(pkg, spec) {
    const L = this.core.limits;
    const rec = this.core.plugin(pkg);
    if (!rec || this.core.stateOf(rec) !== "ok") throw new Error("dshGo.stageAttachment: plugin is not active");
    if (!rec.parsed.capabilities?.includes("attach")) throw new Error("dshGo.stageAttachment: plugin must declare the attach capability");
    if (!isPlainObject(spec)) throw new TypeError("dshGo.stageAttachment: spec must be an object");
    if (typeof spec.name !== "string") throw new TypeError("dshGo.stageAttachment: name must be a string");
    const name = truncateChars(cleanLine(spec.name.split(/[\\/]/).at(-1) ?? "").replace(/[\u0000-\u001f\u007f]/g, ""), L.attachmentNameChars);
    if (!name) throw new TypeError("dshGo.stageAttachment: name is empty");
    if (!(spec.body instanceof Uint8Array)) throw new TypeError("dshGo.stageAttachment: body must be a Uint8Array or Buffer");
    const bytes = spec.body.byteLength;
    if (bytes < 1 || bytes > L.attachmentBytes) throw new RangeError(`dshGo.stageAttachment: body must be 1..${L.attachmentBytes} bytes`);
    const mediaType = spec.mediaType === undefined ? "application/octet-stream" : spec.mediaType;
    if (typeof mediaType !== "string" || !MIME.test(mediaType)) throw new TypeError("dshGo.stageAttachment: invalid mediaType");
    let count = 0;
    for (const e of this.staged.values()) if (e.pkg === pkg) count++;
    if (count >= L.attachmentPerPlugin) throw new Error(`dshGo.stageAttachment: at most ${L.attachmentPerPlugin} staged attachments per plugin`);
    if (this.poolBytes + bytes > L.attachmentPoolBytes) throw new Error("dshGo.stageAttachment: host attachment pool budget exhausted");

    // Copy bytes so post-staging mutations by the plugin cannot alter the delivered payload.
    const buffer = Buffer.from(spec.body.buffer, spec.body.byteOffset, bytes);
    const copy = Buffer.allocUnsafe(bytes);
    buffer.copy(copy);
    const token = randomBytes(24).toString("base64url");
    const entry = {
      token,
      pkg,
      uid: rec.uid,
      stamp: rec.stamp,
      name,
      mediaType,
      buffer: copy,
      bytes,
      conn: undefined,
      bound: false,
      timer: undefined,
    };
    entry.timer = setTimeout(() => this.revoke(entry), L.attachmentTtlMs);
    entry.timer.unref?.();
    this.staged.set(token, entry);
    this.poolBytes += bytes;
    return `stage:${token}`;
  }

  /** Binds `attach` effects returned by invoke/deferred to the calling stream and verifies assets. */
  bind(effects, rec, conn, issues) {
    const L = this.core.limits;
    return effects.filter((effect) => {
      if (effect.type !== "attach") return true;
      const reject = (message) => {
        issues.push({ path: "/runtime/effects", code: "bad-effect", severity: "warn", message });
        return false;
      };
      if (effect.src.startsWith("asset:")) {
        if (!rec.parsed.assetsDir) return reject("attach asset: requires declared dshGo.assets directory");
        const rel = effect.src.slice("asset:".length);
        const full = insidePackage(rec.parsed.assetsDir, rel);
        if (!full) return reject("attach asset: escapes package assets directory");
        try {
          const realDir = realpathSync(rec.parsed.assetsDir);
          const realFile = realpathSync(full);
          if (!realFile.startsWith(realDir + sep)) return reject("attach asset: symlink escapes assets directory");
          const st = statSync(realFile);
          if (!st.isFile() || st.size < 1 || st.size > L.assetBytes) return reject("attach asset: file missing or exceeds limit");
          effect.bytes = st.size;
        } catch {
          return reject("attach asset: file not found");
        }
        return true;
      }
      if (!conn?.helloed || conn.ws.closed || !conn.features?.includes("attach")) {
        return reject("attach stage: needs a live attach stream");
      }
      const token = effect.src.slice("stage:".length);
      const entry = this.staged.get(token);
      if (!entry || entry.pkg !== rec.pkg || entry.bound || !this.#pluginAlive(entry)) {
        return reject("attach stage token is unknown, expired or already bound");
      }
      entry.conn = conn;
      entry.bound = true;
      effect.bytes = entry.bytes;
      if (effect.mediaType === undefined) effect.mediaType = entry.mediaType;
      return true;
    });
  }

  /** Serves a staged attachment once and immediately burns it from memory. */
  serve(req, res, url, pkg, token) {
    if (req.method !== "GET") this.fail(405, "method-not-allowed", "GET only");
    if (!TOKEN.test(token)) this.fail(404, "not-found", "no such attachment");
    const entry = this.staged.get(token);
    if (!entry || !entry.bound || entry.pkg !== pkg) this.fail(404, "not-found", "no such attachment");
    if (url.searchParams.getAll("stream").length !== 1 || url.searchParams.get("stream") !== entry.conn.id) {
      this.fail(404, "not-found", "no such attachment");
    }
    if (!this.#pluginAlive(entry) || !this.#connAlive(entry)) {
      this.revoke(entry);
      this.fail(410, "cancelled", "attachment expired");
    }
    // Single-use: consume and release budget before writing the body.
    this.revoke(entry);
    res.writeHead(200, {
      "content-type": entry.mediaType,
      "content-length": entry.bytes,
      "cache-control": "no-store",
      "x-content-type-options": "nosniff",
      "referrer-policy": "no-referrer",
    });
    res.end(entry.buffer);
  }

  revoke(entry) {
    if (this.staged.get(entry.token) !== entry) return;
    this.staged.delete(entry.token);
    clearTimeout(entry.timer);
    this.poolBytes = Math.max(0, this.poolBytes - entry.bytes);
  }

  drop(conn) {
    for (const e of [...this.staged.values()]) if (e.conn === conn) this.revoke(e);
  }

  dispose() {
    this.off();
    for (const e of [...this.staged.values()]) this.revoke(e);
  }
}
