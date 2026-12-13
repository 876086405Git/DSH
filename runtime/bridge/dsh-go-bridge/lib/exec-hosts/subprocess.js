import { createHash } from 'node:crypto';
import { constants } from 'node:os';
import { PassThrough, Readable, Writable } from 'node:stream';
import { finished } from 'node:stream/promises';
import { execHostError } from './channel.js';

export const APP_SSH = 'dsh-go-app-ssh';
export const APP_KEYGEN = 'dsh-go-app-keygen';
const codes = new Set(['EXEC_HOST_APP_OFFLINE', 'EXEC_HOST_SSH_CONNECT_FAILED',
  'EXEC_HOST_SSH_AUTH_FAILED', 'EXEC_HOST_SSH_HOST_KEY_UNTRUSTED',
  'EXEC_HOST_SSH_HOST_KEY_CHANGED', 'EXEC_HOST_SSH_CHANNEL_CLOSED', 'EXEC_HOST_SSH_HOST_REMOVED']);

// Neither the saved id nor any hostname becomes part of a remote shell command.
export const appSshAlias = id => `app-${createHash('sha256').update(id).digest('hex')}`;

function completeUtf8End(bytes) {
  for (let i = bytes.length - 1; i >= Math.max(0, bytes.length - 4); i--) {
    const value = bytes[i];
    if ((value & 0xc0) === 0x80) continue;
    const length = value >= 0xc2 && value <= 0xdf ? 2
      : value >= 0xe0 && value <= 0xef ? 3 : value >= 0xf0 && value <= 0xf4 ? 4 : 1;
    return bytes.length - i < length ? i : bytes.length;
  }
  return bytes.length;
}

function collected(limit) {
  let tail = Buffer.alloc(0), total = 0, ended = false;
  return {
    stream: new Writable({ write(bytes, _encoding, done) {
      total += bytes.length;
      tail = bytes.length >= limit ? Buffer.from(bytes.subarray(-limit))
        : Buffer.from(Buffer.concat([tail, bytes]).subarray(-limit));
      done();
    }, final(done) { ended = true; done(); } }),
    reader: { readFrom(fromByte) {
      if (!Number.isSafeInteger(fromByte) || fromByte < 0 || fromByte > total) throw new RangeError('Invalid output offset');
      const start = total - tail.length, end = ended ? tail.length : completeUtf8End(tail);
      return { text: tail.subarray(Math.max(0, fromByte - start), end).toString('utf8'),
        nextOffset: start + end, lossy: fromByte < start };
    } },
  };
}

function metadataChannel(text) {
  const stdout = Readable.from([Buffer.from(text)]), stderr = Readable.from([]);
  return { stdin: new Writable({ write(_bytes, _encoding, done) { done(); } }), stdout, stderr,
    done: Promise.resolve({ exitCode: 0, signal: null }),
    close() { stdout.destroy(); stderr.destroy(); } };
}

/**
 * The official SSH plugin's subprocess seam, isolated to one App-owned host.
 * -G reads public host metadata and -F reads the existence of the App's saved
 * pin. They do not inspect or write an OpenSSH known_hosts file. Every -T
 * command is sent verbatim to the App, whose SSH handshake verifies that pin.
 * This provider never scans a key, accepts a new key, or starts a local process.
 * Its observable range is an App SSH channel, not remote descendant processes.
 */
export function createAppSshSubprocessPlugin(SubprocessRuntime, { host, broker, ErrorType, isCurrent }) {
  const alias = appSshAlias(host.id);
  const safe = error => {
    const base = execHostError(codes.has(error?.code) ? error.code : 'EXEC_HOST_SSH_CHANNEL_CLOSED');
    return ErrorType ? new ErrorType(base.code, base.message) : base;
  };
  const failure = code => safe({ code });

  return class AppSshSubprocess extends SubprocessRuntime {
    constructor(ctx) {
      super(ctx);
      this.closed = false;
      this.handles = new Set();
      ctx.effect(() => () => this.dispose(), 'dsh-go.app-ssh-subprocess');
    }

    async resolveExecutable(command, env, signal) {
      signal?.throwIfAborted();
      if (this.closed || !isCurrent()) throw failure('EXEC_HOST_SSH_HOST_REMOVED');
      if ((command !== APP_SSH && command !== APP_KEYGEN) || (env && Object.keys(env).length)) {
        throw failure('EXEC_HOST_SSH_CHANNEL_CLOSED');
      }
      return command;
    }

    async terminalEnvironment() { throw failure('EXEC_HOST_SSH_CHANNEL_CLOSED'); }
    async spawnTerminal() { throw failure('EXEC_HOST_SSH_CHANNEL_CLOSED'); }

    operation(argv) {
      const [program, ...args] = argv;
      if (program === APP_SSH && args.length === 3 && args[0] === '-G' && args[1] === '--' && args[2] === alias) {
        return () => metadataChannel(`hostname ${host.host}\nport ${host.port}\nuserknownhostsfile none\nglobalknownhostsfile none\n`);
      }
      if (program === APP_KEYGEN && args.length === 4 && args[0] === '-F' && args[2] === '-f') {
        const expected = host.port === 22 ? host.host : `[${host.host}]:${host.port}`;
        if (args[1] !== expected) throw failure('EXEC_HOST_SSH_CHANNEL_CLOSED');
        return () => {
          if (!/^SHA256:[A-Za-z0-9+/]{43}=?$/.test(host.hostKeyFingerprint ?? '')) {
            throw failure('EXEC_HOST_SSH_HOST_KEY_UNTRUSTED');
          }
          // isKnownHost asks only whether a pinned record exists. Actual key
          // bytes stay in the App and are checked on each SSH connection.
          return metadataChannel('App-owned SSH host-key pin is present.\n');
        };
      }
      const separator = args.indexOf('--');
      const options = args.slice(1, separator);
      if (program !== APP_SSH || args[0] !== '-T' || separator !== 7 || args.length !== 10
        || args[separator + 1] !== alias || !args[separator + 2] || args[separator + 2].includes('\0')
        || options[0] !== '-o' || options[1] !== 'BatchMode=yes'
        || options[2] !== '-o' || options[3] !== 'StrictHostKeyChecking=yes'
        || options[4] !== '-o' || !options[5].startsWith('UserKnownHostsFile=')) {
        throw failure('EXEC_HOST_SSH_CHANNEL_CLOSED');
      }
      const command = args[separator + 2];
      return async signal => {
        this.report('connecting');
        const channel = await broker.open(host.id, command, { signal });
        this.report('preparing');
        return channel;
      };
    }

    report(phase, error) {
      if (!this.closed && isCurrent()) broker.status?.(host.id, phase, error);
    }

    spawn(spec) {
      spec.signal?.throwIfAborted();
      if (this.closed || !isCurrent()) throw failure('EXEC_HOST_SSH_HOST_REMOVED');
      if (!Array.isArray(spec.argv) || !spec.argv.every(value => typeof value === 'string')
        || typeof spec.cwd !== 'string' || !spec.cwd || !Number.isInteger(spec.graceMs)
        || spec.graceMs < 1 || spec.graceMs > 2_147_483_647
        || (spec.env && Object.keys(spec.env).length) || spec.stdio?.control !== undefined) {
        throw failure('EXEC_HOST_SSH_CHANNEL_CLOSED');
      }
      const input = spec.stdio.stdin;
      if (input !== 'ignore' && input !== 'pipe' && (typeof input?.data !== 'string' || Object.keys(input).length !== 1)) {
        throw failure('EXEC_HOST_SSH_CHANNEL_CLOSED');
      }
      const sinks = {}, readers = {}, pipes = {};
      for (const name of ['stdout', 'stderr']) {
        const mode = spec.stdio[name];
        if (mode === 'pipe') sinks[name] = pipes[name] = new PassThrough();
        else if (mode && Number.isSafeInteger(mode.maxBytes) && mode.maxBytes > 0 && mode.spill === undefined) {
          const output = collected(mode.maxBytes); sinks[name] = output.stream; readers[name] = output.reader;
        } else throw failure('EXEC_HOST_SSH_CHANNEL_CLOSED');
        sinks[name].on('error', () => {});
      }
      const operation = this.operation(spec.argv);
      const aborter = new AbortController();
      let channel, channelClosed = false, stopping = false, settled = false;
      const closeChannel = () => {
        if (!channel || channelClosed) return;
        channelClosed = true;
        channel.close();
      };
      const terminate = () => {
        if (stopping || settled) return;
        stopping = true;
        aborter.abort(failure('EXEC_HOST_SSH_CHANNEL_CLOSED'));
        closeChannel();
      };
      const abort = () => terminate();
      spec.signal?.addEventListener('abort', abort, { once: true });
      const opened = Promise.resolve().then(() => {
        aborter.signal.throwIfAborted();
        return operation(aborter.signal);
      }).then(value => {
        channel = value;
        if (stopping || this.closed || !isCurrent()) closeChannel();
        return channel;
      });
      const stdin = input === 'ignore' ? undefined : new Writable({
        write(bytes, _encoding, done) {
          opened.then(value => value.stdin.write(bytes, done)).catch(error => done(safe(error)));
        },
        final(done) { opened.then(value => value.stdin.end(done)).catch(error => done(safe(error))); },
      });
      stdin?.on('error', () => {});
      const handle = { stdin: input === 'pipe' ? stdin : undefined, stdout: pipes.stdout, stderr: pipes.stderr,
        control: undefined, collected: readers, terminate,
        waitForExit: async signal => {
          if (signal?.aborted) return false;
          if (!signal) { await handle.done; return true; }
          let cancel;
          const cancelled = new Promise(resolve => {
            cancel = () => resolve(false);
            signal.addEventListener('abort', cancel, { once: true });
          });
          try { return await Promise.race([handle.done.then(() => true), cancelled]); }
          finally { signal.removeEventListener('abort', cancel); }
        },
      };
      this.handles.add(handle);
      handle.done = opened.then(async value => {
        const drains = ['stdout', 'stderr'].map(name => {
          const source = value[name];
          source.on('error', error => sinks[name].destroy(safe(error)));
          source.pipe(sinks[name]);
          return finished(source);
        });
        // Observe failures immediately, including when the App disappears
        // before it can prove that a cancelled open has finished remotely.
        const drained = Promise.all(drains); drained.catch(() => {});
        if (input === 'ignore') value.stdin.end();
        const outcome = await value.done;
        await drained;
        // SSH omits SIG; the official subprocess contract uses Node names.
        // Extension signals cannot be represented by that public contract.
        const signal = outcome.signal === null ? null
          : outcome.signal.startsWith('SIG') ? outcome.signal : `SIG${outcome.signal}`;
        return { exitCode: outcome.exitCode,
          signal: signal !== null && Object.hasOwn(constants.signals, signal) ? signal : null };
      }).catch(error => {
        const clean = safe(error);
        closeChannel();
        stdin?.destroy(clean);
        for (const sink of Object.values(sinks)) sink.destroy(clean);
        if (!stopping) this.report('error', clean);
        throw clean;
      }).finally(() => {
        settled = true;
        spec.signal?.removeEventListener('abort', abort);
        this.handles.delete(handle);
      });
      handle.done.catch(() => {});
      if (input && typeof input === 'object') stdin.end(input.data);
      return handle;
    }

    async dispose() {
      this.closed = true;
      const handles = [...this.handles];
      for (const handle of handles) handle.terminate();
      // A rejected broker open/done cannot establish remote quiescence.
      // Keep that rejection observable through waitForExit; teardown only
      // joins these local handles, while the broker owns its request cleanup.
      await Promise.allSettled(handles.map(handle => handle.done));
    }
  };
}
