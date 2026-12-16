const failure = (code, message, details = {}, cause) => Object.assign(new Error(message, { cause }), {
  code, isDSHRemoteError: true, details,
});
const unavailable = () => failure('terminal/unavailable', 'Host terminal is closed or unavailable');
const badRequest = (message, cause) => failure('bad-request', message, {}, cause);

// Cancellation ends one caller's wait, not the Host-owned accepted operation.
function waiting(promise, signal) {
  if (!signal) return promise;
  if (signal.aborted) return Promise.reject(signal.reason);
  return new Promise((resolve, reject) => {
    const abort = () => { signal.removeEventListener('abort', abort); reject(signal.reason); };
    signal.addEventListener('abort', abort, { once: true });
    promise.then(value => {
      signal.removeEventListener('abort', abort); resolve(value);
    }, error => {
      signal.removeEventListener('abort', abort); reject(error);
    });
  });
}

// The consumer resumes this generator only after BrowserTerminal has decoded
// and applied the yielded chunk to its screen. A partial UTF-8 chunk alone is
// not first output. Starting a write must never await it in this output pump.
async function* appliedOutput(output, applied) {
  const decoder = new TextDecoder('utf-8', { ignoreBOM: true });
  for await (const chunk of output) {
    const text = decoder.decode(chunk, { stream: true });
    yield chunk;
    if (text.length > 0) applied();
  }
}

/** One Host lifetime; services must belong to the same execution world.
 * config reads the existing TerminalController's effective configuration;
 * engine holds the running engine's terminal helpers (see engine.js).
 */
export function createHostTerminalManager({ engine, subprocess, fs, workingDirectory, config: readConfig, onError, closedIds = new Set() }) {
  const { BrowserTerminal, TerminalRetention, resolveShell, discoverShells } = engine;
  const records = new Map(), lifetime = new AbortController();
  let disposal;

  const requireLive = () => { if (lifetime.signal.aborted) throw unavailable(); };
  const requireOpen = id => { requireLive(); if (closedIds.has(id)) throw unavailable(); };
  function configuration() {
    requireLive();
    const config = readConfig();
    if (!config) throw unavailable();
    return config;
  }
  function terminalRecord(id) {
    requireOpen(id);
    const record = records.get(id);
    if (!record?.terminal) throw unavailable();
    return record;
  }
  function stop(record) {
    closedIds.add(record.id);
    record.lifetime.abort(unavailable());
  }
  function remove(record) { if (records.get(record.id) === record) records.delete(record.id); }
  function write(record, data) {
    record.retention.invalidate();
    const pending = record.writes.then(() => {
      record.lifetime.signal.throwIfAborted();
      return record.handle.write(data);
    });
    record.writes = pending.catch(() => {});
    return pending;
  }
  function prefill(record) {
    if (!record.initialInput || !record.applied || !record.terminal || record.attempted) return;
    if (record.lifetime.signal.aborted || record.exited) return;
    // Commit the attempt before calling the provider: a rejected or interrupted
    // write may have delivered bytes, so no create/reattach can replay it.
    record.attempted = true;
    record.initialWrite = write(record, record.initialInput).catch(error => {
      onError(failure('terminal/unavailable', 'Terminal initial input failed; it will not be replayed', {}, error));
    });
  }
  function retention(record, terminate) {
    return new TerminalRetention(record.config, () => record.handle.inspectActivity(), async () => {
      stop(record);
      await terminate();
      await record.writes;
      remove(record);
    }, onError);
  }

  async function directory(request, signal) {
    try {
      const target = await fs.resolve(request.cwd ?? workingDirectory.defaultDirectory, {
        cwd: workingDirectory.defaultDirectory, signal,
      });
      const stat = await fs.stat(target, signal);
      if (stat?.type !== 'directory') throw badRequest('Host terminal cwd must be an existing directory');
      return fs.processPath(target);
    } catch (error) {
      if (error?.code === 'FS_NOT_FOUND' || error?.code === 'FS_NOT_DIRECTORY') {
        throw badRequest('Host terminal cwd must be an existing directory', error);
      }
      throw error;
    }
  }

  async function allocate(record, request) {
    const signal = record.lifetime.signal, config = record.config;
    let info;
    try {
      const cwd = await directory(request, signal);
      const shell = request.shellPath === undefined
        ? await resolveShell(subprocess, config.shell, signal)
        : (await discoverShells(subprocess, config.shell, config.shellCandidates, signal))
          .find(candidate => candidate.path === request.shellPath);
      if (!shell) throw badRequest('Selected shell is not available in this execution environment');
      signal.throwIfAborted();
      info = {
        id: record.id, shell, title: shell.name, cwd, cols: request.cols, rows: request.rows,
        state: 'running', exitCode: null, origin: 'user', control: 'user',
      };
      record.handle = await subprocess.spawnTerminal({
        argv: [shell.path, ...shell.args], cwd, cols: info.cols, rows: info.rows,
        terminalType: 'xterm-256color', shellActivity: true,
        graceMs: config.disposeGraceMs, signal,
      });
      signal.throwIfAborted();
      const handle = record.handle;
      // Observe output for this Host terminal without replacing provider methods.
      const observed = {
        pid: handle.pid, done: handle.done,
        output: appliedOutput(handle.output, () => {
          record.applied = true; prefill(record);
        }),
        write: data => write(record, data),
        resize: (cols, rows) => handle.resize(cols, rows),
        terminate: () => handle.terminate(), inspectActivity: () => handle.inspectActivity(),
        inspectForeground: () => handle.inspectForeground(), signalForeground: value => handle.signalForeground(value),
      };
      handle.done.then(() => {
        record.exited = true;
      }, () => {
        record.exited = true;
      });
      record.terminal = new BrowserTerminal(observed, info, config.scrollback, config.maxBufferedBytes);
      // One retention owner covers both prefill and browser input. It uses the
      // same helper policy while allowing prefill to invalidate idle readings
      // without entering BrowserTerminal's output/input serialization queue.
      record.retention = retention(record, () => record.terminal.close());
      prefill(record);
    } catch (error) {
      // The provider owns failed allocation cleanup. Without a returned handle
      // there is no uncertain terminal for this id to
      // retain: a later request may try again after capacity or cwd changes.
      if (!record.handle) remove(record);
      if (record.handle && !record.terminal) {
        record.info = { ...info, state: 'failed', error: error instanceof Error ? error.message : String(error) };
        record.retention = retention(record, () => record.handle.terminate());
        try { await record.retention.close(); }
        catch (cleanupError) { throw new AggregateError([error, cleanupError], 'Host terminal allocation cleanup failed'); }
      }
      throw error;
    }
  }

  function inputAfterPrefill(record, input, signal) {
    const source = input[Symbol.asyncIterator](), stopped = new AbortController();
    const cancelled = AbortSignal.any([signal, stopped.signal]);
    return {
      [Symbol.asyncIterator]() { return this; },
      async next() {
        const next = await source.next();
        if (next.done) return next;
        // Only an already-started prefill precedes user input. Waiting outside
        // BrowserTerminal's input queue keeps its output pump free to drain.
        if (record.initialWrite) await waiting(record.initialWrite, cancelled);
        cancelled.throwIfAborted();
        return next;
      },
      async return() {
        stopped.abort(unavailable());
        return await source.return?.() ?? { done: true };
      },
    };
  }

  return {
    get configuration() { return readConfig(); },
    environment(signal) {
      signal?.throwIfAborted();
      const { maxInputBytes, maxBufferedBytes, maxCols, maxRows, scrollback } = configuration();
      return { cwd: workingDirectory.defaultDirectory, maxInputBytes, maxBufferedBytes, maxCols, maxRows, scrollback };
    },
    async create(request, signal) {
      requireLive(); signal?.throwIfAborted();
      if (typeof request?.id !== 'string' || !/^[\w-]{1,128}$/u.test(request.id)) throw badRequest('Invalid terminal identity');
      requireOpen(request.id);
      const config = configuration();
      if (!Number.isSafeInteger(request.cols) || request.cols < 2 || request.cols > config.maxCols
        || !Number.isSafeInteger(request.rows) || request.rows < 1 || request.rows > config.maxRows) {
        throw badRequest('Terminal dimensions exceed the configured limits');
      }
      if (request.cwd !== undefined && typeof request.cwd !== 'string') throw badRequest('Terminal cwd must be a path');
      if (request.initialInput !== undefined && (typeof request.initialInput !== 'string' || /[\r\n]/u.test(request.initialInput))) {
        throw badRequest('Terminal initialInput must be a single line');
      }
      if (Buffer.byteLength(request.initialInput ?? '', 'utf8') > config.maxInputBytes) {
        throw badRequest('Terminal initialInput exceeds the configured limit');
      }
      let record = records.get(request.id);
      if (!record) {
        if (records.size >= config.maxTerminals) {
          throw failure('terminal/limit-reached', 'Host terminal limit reached', { limit: config.maxTerminals });
        }
        record = {
          id: request.id, config, lifetime: new AbortController(), writes: Promise.resolve(),
          initialInput: request.initialInput, attempted: false, applied: false, exited: false,
        };
        // Reserve before the first filesystem or provider await; this pool
        // belongs only to Host terminals, independent of Session owners.
        records.set(record.id, record);
        record.allocation = allocate(record, { ...request });
        record.allocation.catch(() => {});
      }
      await waiting(record.allocation, signal);
      requireOpen(record.id);
      return record.terminal.info;
    },
    list() {
      return [...records.values()].flatMap(record => record.terminal ? [record.terminal.info] : record.info ? [record.info] : []);
    },
    attach(id, input, signal, inputWindow) {
      const stopped = new AbortController();
      const attached = AbortSignal.any([signal, stopped.signal]);
      const stream = (async function* () {
        const record = terminalRecord(id);
        const hold = record.retention.retain(attached)[Symbol.asyncIterator]();
        try {
          await hold.next();
          yield* record.terminal.attach(inputAfterPrefill(record, input, attached), record.config, attached, inputWindow);
        } finally {
          stopped.abort();
          await hold.return?.();
        }
      })();
      return {
        [Symbol.asyncIterator]() { return this; },
        next() { return stream.next(); },
        return() { stopped.abort(); return stream.return(); },
      };
    },
    retain(id, signal) { return terminalRecord(id).retention.retain(signal); },
    rename(id, title) {
      if (typeof title !== 'string' || title.trim().length === 0 || title.length > 120) {
        throw badRequest('Terminal title must contain 1–120 characters');
      }
      terminalRecord(id).terminal.rename(title.trim());
    },
    async close(id) {
      closedIds.add(id);
      const record = records.get(id);
      if (!record) return;
      stop(record);
      await record.allocation.catch(() => {});
      if (record.retention) await record.retention.close();
      else remove(record);
    },
    dispose() {
      if (disposal) return disposal;
      lifetime.abort(unavailable());
      for (const record of records.values()) stop(record);
      disposal = (async () => {
        await Promise.allSettled([...records.values()].map(record => record.allocation));
        const outcomes = await Promise.allSettled([...records.values()].map(async record => {
          if (record.retention) await record.retention.dispose();
          else remove(record);
        }));
        const failures = outcomes.filter(outcome => outcome.status === 'rejected').map(outcome => outcome.reason);
        if (failures.length) throw new AggregateError(failures, 'Host terminal cleanup failed');
      })().catch(error => { disposal = undefined; throw error; });
      return disposal;
    },
  };
}
