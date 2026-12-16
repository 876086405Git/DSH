// Keep the Android RuntimeLogs file budget (2 MiB and one backup). Pending
// UTF-8 records, including the one being written, share the same byte budget.
import { mkdir, open, rename } from 'node:fs/promises';
import { join } from 'node:path';

const LIMIT_BYTES = 2 * 1024 * 1024;

/** Host diagnostics keep their stderr sink; disk writes are ordered and best effort.
 *  The hub cleans every line before it gets here (diagnostics.js). */
export function createDiagnosticLog(dataRoot, stderr) {
  const directory = join(dataRoot, 'logs'), file = join(directory, 'agent-host.log');
  let queue = [], queuedBytes = 0, dropped = 0, running, output, size = 0;
  let closed = false, failed = false, closing;

  const mirror = (level, line) => stderr?.[level]?.(line);

  async function disable(error) {
    failed = true;
    queue = [];
    queuedBytes = dropped = 0;
    const previous = output;
    output = undefined;
    await previous?.close().catch(() => {});
    mirror('warn', `agent-host: diagnostic log disabled (${error.code ?? 'UNKNOWN'})`);
  }

  async function openOutput() {
    await mkdir(directory, { recursive: true, mode: 0o700 });
    output = await open(file, 'a', 0o600);
    size = (await output.stat()).size;
  }

  async function append(bytes) {
    if (!output) await openOutput();
    if (size + bytes.length > LIMIT_BYTES) {
      await output.close();
      output = undefined;
      await rename(file, `${file}.1`);
      await openOutput();
    }
    await output.writeFile(bytes);
    size += bytes.length;
  }

  const record = (level, line) => `${new Date().toISOString()} ${level}: ${line}\n`;

  async function drain() {
    while (queue.length || dropped) {
      const batch = queue;
      queue = [];
      for (const bytes of batch) {
        await append(bytes);
        queuedBytes -= bytes.length;
      }
      const count = dropped;
      dropped = 0;
      if (count) {
        const line = `agent-host: dropped ${count} diagnostic records (queue budget)`;
        mirror('warn', line);
        await append(Buffer.from(record('warn', line)));
      }
    }
  }

  function schedule() {
    running ??= drain().catch(disable).finally(() => {
      running = undefined;
      if (!failed && (queue.length || dropped)) schedule();
    });
  }

  function write(level, line) {
    mirror(level, line);
    if (closed || failed) return;
    const text = record(level, line), length = Buffer.byteLength(text);
    // Drop whole records, never a credential or UTF-8 fragment. Keep callbacks
    // synchronous without letting a slow filesystem grow an unbounded queue.
    if (queuedBytes + length > LIMIT_BYTES) dropped += 1;
    else {
      queue.push(Buffer.from(text));
      queuedBytes += length;
    }
    schedule();
  }

  return {
    debug: message => write('debug', message),
    warn: message => write('warn', message),
    close() {
      return closing ??= (async () => {
        closed = true;
        while (running) await running;
        const previous = output;
        output = undefined;
        await previous?.close().catch(disable);
      })();
    },
  };
}
