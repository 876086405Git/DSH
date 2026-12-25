# Live Task Progress for DeepSeek Harness

English · [简体中文](README.md) · [Releases](https://github.com/HuanYuOWQ/dsh-live-task-progress/releases) · [MIT license](LICENSE)

**Track long-running tasks just above the DSH message box.** See how much of a model has downloaded, pause it during a call, or open a build log while the command is still running. By default, tasks appear after 10 seconds.

![Pause a download at 62%, resume it after a meeting, then open the live build log](docs/demo/progress.gif)

*This accelerated demo uses sample data. The meeting reminder illustrates a use case. You control when to pause and resume.*

## Installation

1. Search **dsh-market** for `dsh-live-task-progress`, then install and enable it. Alternatively, download the `.tgz` package from [Releases](https://github.com/HuanYuOWQ/dsh-live-task-progress/releases) and install it from the DSH Plugins page.
2. **Quit and restart DSH** to load both the download tool and the task panel.

**v0.3.0** adapts to DSH 0.4.0-alpha.1: it supports the newer chat snapshot shape (nested `nodes` and `subCalls`) and reactive configuration, and restores CONNECT proxy behavior with undici 8's `proxyTunnel`. All v0.2.2 motion, wait timing and log controls are preserved.

**v0.2.2** adds smooth transitions to task rows and live logs. Rows expand after the display delay, then fade and collapse when the task ends. Other rows move into place. Controls become inactive as soon as a row starts closing. The system's reduced motion preference disables these transitions.

As in v0.2.1, commands run without an ETA by default. If an existing profile explicitly sets `requireEstimate: true`, remove it or set it to `false` to use the new default.

## Reading the panel

| Task | What you see | What you can do |
| --- | --- | --- |
| Download with `download_file` | Bytes received. For files of known size, the percentage, speed and estimated time left | Select **Pause** to free up bandwidth, then **Resume** to continue |
| Run `pwsh` or `bash` | A striped bar marked **estimated** when the command has a time estimate | Select **View** to follow or copy live output |
| Wait or sleep in the background | Elapsed and remaining time when the duration is known | Select **Stop** and confirm to end the timer early |

**Skip wait or stop the task?** When the agent is waiting for a background command, **Skip wait** frees the agent to work on something else while the command continues. **Stop** terminates the task after confirmation.

## Try a download

Replace the example URL with a direct file link and send this message to DSH.

> Use `download_file` to download `https://example.org/model.bin` into the current directory as `model.bin`.

After a failure or cancellation, keep both `.part` and `.part.resume.json` and make sure the server supports range requests. See [Pause, resume and verification](#pause-resume-and-verification) for details.

## Task detection and controls

Each task takes one row above the composer. Hover over truncated details to read them. Adjust `appearAfterMs` to change the default 10-second delay.

### Follow output or skip a wait

- Select **View** to see live output. Scroll up to pause automatic scrolling and check **Follow output** to return to the bottom. **Copy output** copies only the text DSH still retains.
- **Skip wait** appears while the agent waits for a background `pwsh` or `bash` job through `job_output(..., wait: true)`. It sends a message on your behalf to end the wait. The command keeps running.
- Select **Stop** and confirm to terminate the task. This also terminates a foreground `pwsh` call waiting on it.

### How progress is calculated

- **Commands** use the time estimate in `description`, such as `Build project (ETA ~90s)`. The striped bar shows when the command runs past its estimate. Without an estimate the panel shows elapsed time and an indeterminate bar.
- **Timers** use durations in job titles, descriptions or commands such as `wait 30 seconds` and `Start-Sleep -Milliseconds 30000`. Only jobs registered with DSH get a row. Model thinking and a standalone `job_output` call do not create one.
- **Downloads** use the actual byte count. If the total is unknown, a supplied duration produces a bar marked **estimated**. Otherwise the bar is indeterminate and the byte count remains visible.

By default, a short hint suggests adding an ETA to long commands. A command with a 30-second timeout that finishes in two seconds runs immediately and never appears in the panel at the default threshold.

Only explicit `requireEstimate: true` enables strict checks. In this mode, a `pwsh` or `bash` call with `timeoutMs` above `appearAfterMs` or `run_in_background: true` requires a valid ETA or a timed wait description. Otherwise the plugin rejects the call and asks the agent to retry.

### Parallel downloads and file handling

- `download_file` runs as a background HTTP(S) job. Servers supporting `Range` allow 32 connections by default and up to 256 via `connections`. Files under 4 MiB, unknown sizes, compressed transfers and servers without `Range` use a single connection.
- Each segment gets up to three retries. Reduce the connection count if the server throttles requests or returns HTTP 429. Waiting for headers has a timeout. If data stalls longer than `stallAfterMs`, the panel shows `no data Ns` and the job keeps waiting.
- The downloader creates an exclusive `.part` file and uses a hard link to publish the result when possible. Otherwise it uses an exclusive copy, which may be visible before completion. Wait for the job to finish. Replacing an existing file requires `overwrite: true`.

## Pause, resume and verification

- Use **Pause** and **Resume** on the download row or enter `/tp-download pause <job-id>` and `/tp-download resume <job-id>` in the owning session. Resumable range requests disconnect on pause. Ordinary streams stop reading and may buffer data or time out.
- For a known length with a strong ETag or a supplied SHA-256, the downloader saves a `.part.resume.json` checkpoint every five seconds and on cancellation or failure. Keep it alongside `.part`. Call `download_file` again with the same URL, path and optional digest plus `resume: true`. A missing partial starts a new download. Resuming requires Range support and cannot be combined with `overwrite: true`.
- The checkpoint stores a URL digest. Resume validates each local prefix and the remote version. An old partial without a checkpoint, a changed URL or a changed version prevents recovery. Preallocated file size does not indicate progress.
- Set `sha256` to a trusted 64-digit hexadecimal SHA-256 digest to verify the complete file on disk before publication. On mismatch the partial is retained and the destination remains unchanged. Check the source and digest before restarting.

Use the same arguments to start a download and continue it after stopping.

```json
{"url":"https://example.org/model.bin","path":"model.bin","connections":4,"resume":true}
```

<details>
<summary>Original screenshots of downloads, timers and commands</summary>

![Download task progress bar](docs/images/download-progress.png)
![Wait task progress bar](docs/images/wait-progress.png)
![Command progress bar with an estimate](docs/images/eta-progress.png)

</details>

## Build from source

1. From the repository root, install dependencies and pack:

   ```sh
   pnpm install
   pnpm pack
   ```

2. Install the generated `dsh-live-task-progress-*.tgz` in DSH. Install the tgz; do not bind this directory directly to the profile as a plugin.
3. After installation, **fully restart DSH**. Host-side module changes load only after a restart; client-side UI registrations usually hot-reload.
4. The Host resolves dependencies from the profile's `node_modules`. From a running DSH, install the package rather than pointing the profile at a source link directory that is not installed in the profile.

## Configuration

Override `config` on this plugin's row in the profile:

| Field | Default | Description |
|---|---:|---|
| `appearAfterMs` | 10000 | How long a task must run before it appears above the composer; synced to the browser, so changes apply immediately. |
| `connections` | 32 | Default parallel connections, 1–256; the actual count is also limited by file size (about 256 KiB minimum per segment) and server capabilities. |
| `connectTimeoutMs` | 30000 | Timeout waiting for response headers; on expiry that request fails (each segment is timed separately). |
| `stallAfterMs` | 15000 | Append `no data Ns` to the progress line after this long without new data; does not abort automatically. |
| `proxy` | empty | Optional explicit HTTP(S) proxy, e.g. `http://127.0.0.1:7890`. Takes priority over environment variables and the system proxy. |
| `useSystemProxy` | true | With no explicit or environment proxy, read the Windows system proxy (HTTP/HTTPS only; SOCKS/PAC are not supported). |
| `requireEstimate` | false | Enforce strict ETA checks and explain the rule to the agent, overriding `suggestEstimate`. |
| `suggestEstimate` | true | Suggest an ETA for long commands in the system prompt. Existing estimates still display when disabled. |
| `enableDownload` | true | Register `download_file` and the `/tp-download` command. Shell progress and logs work independently. |

**Panel only** — merge these settings into your existing `config` and fully restart DSH. This disables the ETA prompt, command guard and download tool. Set `enableDownload` to `true` to keep downloads available.

```yaml
requireEstimate: false
suggestEstimate: false
enableDownload: false
```

Environment-variable proxies are installed globally by the DSH launcher and reused by the download tool. The plugin only adds explicit configuration and the Windows system proxy. Explicit/system proxies use the plugin's `undici` (`ProxyAgent` plus its matching fetch) to establish a tunnel; loopback hostnames always connect directly. Progress text and model output never print proxy credentials.

## Limitations

- HTTP(S) URLs only; no web-page parsing and no automatic login or DRM handling.
- Download percentages require a known total size.
- Segmented downloads check `Content-Range`, response lengths and the version identifiers supplied by the server. Without a reliable validator, changes that preserve the file size may go undetected. Use `connections: 1` for resources that may be replaced during a download.
- Clicking "Skip wait" during a foreground `pwsh` wait has no effect (the button is not shown); this is a limitation of DSH tool-call semantics.
- Standalone background wait timer jobs (e.g. a shell `sleep`) get a timed bar but currently **do not show** "Skip wait"; stopping such a job ends the wait early.
- The Windows `ProxyOverride` bypass list is not implemented; the full real system-proxy path (system proxy actually enabled + download) still needs manual verification.
- Plugin writes use the Host process file permissions and do not go through the shell sandbox.

## Development and tests

Requires Node 22+ and pnpm; local tests use DSH's bundled Node 24.22.3.

```sh
pnpm install
pnpm test
```

Tests cover the download speed window, Range segments and fallback, cancellation and `.part`, proxy CONNECT tunnel downloads, Host tool registration, Client module registration, and estimate/wait parsing. Tests use random local ports and write artifacts to `test/test-run/` (gitignored). Host tests need the `@deepseek-ai/schemastery` devDependency; at runtime DSH provides that package.

If `pnpm test` cannot find `node` (for example you are using DSH's bundled Node without adding it to PATH), run `node test/run-tests.mjs` from the repository root with that Node.

Development notes:

- Host: `lib/host.js` plus `lib/downloader.js` / `lib/proxy.js`; client: `lib/client.js` with no build step.
- After Host changes, install the new version and restart DSH; client changes usually hot-reload with a plugin reinstall.
- The local development links `node_modules/@deepseek-ai/schemastery` and `node_modules/undici` are only for development and are not included in the package; the release package declares its dependencies in `package.json`.

## Layout

```text
lib/host.js           download_file tool, DSH job registration, prompt convention
lib/transfer.js       checkpoints, checksum verification and pause controls
lib/downloader.js     streaming download, Range segments, speed/ETA, retries, cancellation
lib/proxy.js          explicit / environment / Windows system proxy selection
lib/client.js         task panel above the composer (host-tool UI and wait/estimate parsing)
locale/               plugin metadata
cordis.patch.yml      plugin configuration defaults
test/                 standalone tests
docs/images/          README screenshots
docs/demo/            README animation (excluded from the plugin package)
```
