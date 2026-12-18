// Installs a backend's command on the host: the Claude SDK into the bridge's
// data directory, Codex and Pi with `npm install --global` (on a phone that is
// /usr/local, kept across engine upgrades), agy from its release manifest the
// way its official install.sh does, in Node because a phone has no curl. No
// login, session or input here.
import { createHash } from 'node:crypto';
import { chmodSync, copyFileSync, createWriteStream, existsSync, mkdirSync, mkdtempSync, renameSync, rmSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { Readable } from 'node:stream';
import { pipeline } from 'node:stream/promises';
import { installClaudeSdk } from './claude-sdk.js';
import { cleanAgentDiagnostic } from './diagnostics.js';
import { installPackages, runManager } from './package-install.js';

const CODEX_VERSION = '0.177.4';
const PI_VERSION = '1.10.0';
const PI_ACP_VERSION = '0.0.36';
const MB = 1 << 20;

/** install.sh's Linux platform names. Its musl probes, with the musl loader standing in for `ldd /bin/ls`. */
function agyPlatform() {
  const arch = { x64: 'amd64', arm64: 'arm64' }[process.arch];
  if (process.platform !== 'linux' || !arch) return undefined;
  const musl = ['libc.musl-x86_64.so.1', 'libc.musl-aarch64.so.1', 'ld-musl-x86_64.so.1', 'ld-musl-aarch64.so.1']
    .some(name => existsSync(`/lib/${name}`));
  return `linux_${arch}${musl ? '_musl' : ''}`;
}

/** Where agy comes from and goes; tests point it at a local server and directory. */
export const agyRelease = {
  manifests: 'https://antigravity-cli-auto-updater-974169037036.us-central1.run.app/manifests',
  platform: agyPlatform(),
  dir: '/usr/local/bin',
};

/** What installing `id` puts on this host, when the bridge can install it. */
export function installationOf(id, module) {
  if (id === 'claude') return { kind: 'claude-sdk', version: module.CLAUDE_SDK_VERSION };
  if (id === 'codex') return { kind: 'npm-global', version: CODEX_VERSION, packages: [{ name: '@openai/codex', version: CODEX_VERSION }] };
  if (id === 'acp:pi') {
    return { kind: 'npm-global', version: PI_VERSION,
      packages: [{ name: '@earendil-works/pi-coding-agent', version: PI_VERSION }, { name: 'pi-acp', version: PI_ACP_VERSION }] };
  }
  // The release manifest names the version, so there is none to pin.
  if (id === 'acp:agy' && agyRelease.platform) return { kind: 'agy-release', version: 'latest' };
  return undefined;
}

async function download(url, signal) {
  const response = await fetch(url, { signal });
  if (!response.ok) throw new Error(`Download failed: HTTP ${response.status} from ${new URL(url).host}`);
  return response;
}

/** Fetch the manifest, check the payload's SHA-512, take `antigravity` out of a .tar.gz, rename it into place. */
async function installAgy({ signal, onProgress }) {
  const tail = [];
  const line = text => {
    tail.push(text);
    onProgress?.({ stage: 'output', manager: 'agy', text });
  };
  onProgress?.({ stage: 'starting', manager: 'agy' });
  const dir = mkdtempSync(join(tmpdir(), 'dsh-agent-install-'));
  try {
    const { version = 'latest', url, sha512 } = await (await download(`${agyRelease.manifests}/${agyRelease.platform}.json`, signal)).json();
    if (typeof url !== 'string' || !/^[0-9a-f]{128}$/i.test(sha512)) throw new Error('The agy release manifest has no download URL or SHA-512.');
    const response = await download(url, signal);
    const total = Number(response.headers.get('content-length')) || 0;
    const size = received => `${Math.round(received / MB)}${total ? `/${Math.round(total / MB)}` : ''} MB`;
    line(`Downloading agy ${version} (${size(0)})`);
    const payload = join(dir, 'payload');
    const hash = createHash('sha512');
    let received = 0, reported = 0;
    await pipeline(Readable.fromWeb(response.body), async function* (chunks) {
      for await (const chunk of chunks) {
        hash.update(chunk);
        received += chunk.length;
        if (received - reported >= 8 * MB) line(`Downloaded ${size(reported = received)}`);
        yield chunk;
      }
    }, createWriteStream(payload), { signal });
    if (hash.digest('hex') !== sha512.toLowerCase()) {
      line('The download does not match the release checksum; nothing was installed.');
      return { code: 1, tail };
    }
    let binary = payload;
    if (url.includes('.tar.gz')) {
      const extracted = await runManager({ file: 'tar', args: [] }, ['-xzf', 'payload', 'antigravity'], { cwd: dir, signal, onLine: line });
      if (extracted.code !== 0) return { code: extracted.code, tail };
      binary = join(dir, 'antigravity');
    }
    signal?.throwIfAborted();
    mkdirSync(agyRelease.dir, { recursive: true });
    const staged = join(agyRelease.dir, `.agy-${process.pid}`);
    try {
      copyFileSync(binary, staged);
      chmodSync(staged, 0o755);
      renameSync(staged, join(agyRelease.dir, 'agy'));
    } finally {
      rmSync(staged, { force: true });
    }
    line(`Installed agy ${version}.`);
    return { code: 0, tail };
  } catch (error) {
    if (!signal?.aborted) line(cleanAgentDiagnostic([error.message, error.cause?.message].filter(Boolean).join(': ')));
    return { code: null, tail };
  } finally {
    rmSync(dir, { recursive: true, force: true });
  }
}

// Hub tracks its detection separately; it may outlive the install deadline.
async function verifyUntilStopped(verify, signal) {
  if (signal.aborted) return { installed: false };
  let stop;
  const stopped = new Promise(resolve => { stop = () => resolve({ installed: false }); });
  signal.addEventListener('abort', stop, { once: true });
  try { return await Promise.race([verify(), stopped]); }
  finally { signal.removeEventListener('abort', stop); }
}

/** `verify()` detects the backend again; an install only counts once detection finds it. */
export async function installAgent(id, module, dataRoot, { signal: shutdown, installTimeoutMs = 10 * 60_000, onProgress, verify, env } = {}) {
  // Registry checks, retries, downloads and verification share one deadline per job.
  const deadline = AbortSignal.timeout(installTimeoutMs);
  const signal = shutdown ? AbortSignal.any([shutdown, deadline]) : deadline;
  const spec = installationOf(id, module);
  if (id === 'claude') {
    const result = await installClaudeSdk(dataRoot, spec.version, { signal, onProgress, env });
    // The SDK reports every abort as cancellation in the final diagnostic.
    if (signal.reason?.name === 'TimeoutError' && !result.ok && Array.isArray(result.tail) && result.tail.length > 0) {
      result.tail[result.tail.length - 1] = 'SDK installation timed out.';
    }
    return result;
  }
  const manager = spec.kind === 'agy-release' ? 'agy' : 'npm';
  try {
    const result = spec.kind === 'agy-release'
      ? await installAgy({ signal, onProgress })
      : await installPackages(spec.packages, { global: true, signal, onProgress, env });
    let ok = result.code === 0 && !signal.aborted;
    if (ok) {
      const detected = await verifyUntilStopped(verify, signal);
      ok = detected.installed;
      if (!ok && !signal.aborted) result.tail.push(cleanAgentDiagnostic(detected.hint ?? 'The installed command was not found on this host.'));
    }
    if (signal.aborted) {
      ok = false;
      result.tail.push(signal.reason?.name === 'TimeoutError' ? 'Agent installation timed out.' : 'Agent installation was cancelled.');
    }
    onProgress?.({ stage: ok ? 'complete' : 'failed', manager });
    return ok ? { ok: true } : { ok: false, tail: result.tail.slice(-20) };
  } catch (error) {
    onProgress?.({ stage: 'failed', manager });
    return { ok: false, tail: [cleanAgentDiagnostic(error.message)] };
  }
}
