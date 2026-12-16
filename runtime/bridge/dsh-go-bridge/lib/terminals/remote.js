const SERVICE = 'dshGoHostTerminals';
const parameters = {
  capabilities: [], environment: [], list: [], create: ['request'],
  retain: ['id'], follow: ['id', 'attachmentId'],
  write: ['id', 'attachmentId', 'data'], resize: ['id', 'attachmentId', 'cols', 'rows'],
  rename: ['id', 'title'], close: ['id'],
};

export const HOST_TERMINAL_REMOTE_METADATA = {
  package: 'dsh-go-bridge', face: 'host', schemas: [],
  model: { services: [], events: [], objects: [] },
  invocations: Object.entries(parameters).map(([method, names]) => ({
    id: `dsh-go-bridge#hostTerminal/${method}`, service: SERVICE, namespace: 'hostTerminal', method,
    invocation: { kind: 'direct' },
    parameters: names.map(name => ({ name, wire: name, source: 'json', codec: { mode: 'src-json' } })),
    cancellation: { parameter: 'signal' }, result: { mode: 'src-json' },
    ...(['retain', 'follow'].includes(method) ? { mode: 'stream' } : {}),
  })),
};

const failure = (code, message, details = {}) => Object.assign(new Error(message), { code, details, isDSHRemoteError: true });
const unavailable = () => failure('terminal/unavailable', 'The terminal attachment closed; input will not be replayed');
const badRequest = message => failure('bad-request', message);
const refused = reason => failure('terminal/control-unavailable', 'Terminal input is not available to this attachment', { reason });

function owner(ctx, signal) {
  const peer = ctx.invocation?.peer;
  if (peer?.principal?.kind !== 'owner' || !peer.signal || peer.signal.aborted) {
    throw failure('owner-required', 'A live owner connection is required');
  }
  signal?.throwIfAborted();
  return { peer, signal: signal ? AbortSignal.any([signal, peer.signal]) : peer.signal };
}

function identity(id) {
  if (typeof id !== 'string' || !/^[\w-]{1,128}$/u.test(id)) throw badRequest('Invalid terminal identity');
}

function attachmentIdentity(id, attachmentId) {
  identity(id);
  if (typeof attachmentId !== 'string' || !/^[\w:-]{1,256}$/u.test(attachmentId)) {
    throw badRequest('Invalid terminal attachment identity');
  }
}

// Return must interrupt a pending next before joining the underlying iterator.
function stream(make, signal) {
  const control = new AbortController();
  const source = make(AbortSignal.any([signal, control.signal]), control)[Symbol.asyncIterator]();
  return {
    [Symbol.asyncIterator]() { return this; },
    next() { return source.next(); },
    async return() { control.abort(); return await source.return?.() ?? { done: true }; },
  };
}

function inputQueue() {
  let values = [], wake, closed = false;
  return {
    [Symbol.asyncIterator]() { return this; },
    push(value) {
      if (closed) throw unavailable();
      if (wake) { const resolve = wake; wake = undefined; resolve({ value, done: false }); }
      else values.push(value);
    },
    next() {
      if (values.length) return Promise.resolve({ value: values.shift(), done: false });
      return closed ? Promise.resolve({ done: true }) : new Promise(resolve => { wake = resolve; });
    },
    return() { closed = true; values = []; wake?.({ done: true }); wake = undefined; return Promise.resolve({ done: true }); },
  };
}

export function createHostTerminalRemote(ctx, { getManager, available }) {
  const attachments = new Map();

  async function input(invocationCtx, id, attachmentId, command, signal) {
    const invocation = owner(invocationCtx, signal);
    attachmentIdentity(id, attachmentId);
    const entry = attachments.get(`${id}/${attachmentId}`);
    if (!entry) throw refused('read-only');
    if (!entry.writable) throw refused(entry.running ? 'read-only' : 'not-running');
    const limits = entry.limits;
    if (command.type === 'write') {
      if (typeof command.data !== 'string' || Buffer.byteLength(command.data, 'utf8') > limits.maxInputBytes) {
        throw badRequest('Terminal input exceeds the configured limit');
      }
    } else if (!Number.isSafeInteger(command.cols) || command.cols < 2 || command.cols > limits.maxCols
      || !Number.isSafeInteger(command.rows) || command.rows < 1 || command.rows > limits.maxRows) {
      throw badRequest('Terminal dimensions exceed the configured limits');
    }
    const value = { ...command, sequence: entry.sequence + 1 };
    const bytes = Buffer.byteLength(JSON.stringify(value), 'utf8');
    if (entry.bytes + bytes > limits.maxBufferedBytes) {
      entry.control.abort();
      throw badRequest('Terminal input buffer is full');
    }
    const pending = { ...Promise.withResolvers(), bytes };
    entry.pending.set(value.sequence, pending);
    entry.sequence = value.sequence;
    entry.bytes += bytes;
    const abort = () => entry.control.abort();
    invocation.signal.addEventListener('abort', abort, { once: true });
    try { entry.queue.push(value); await pending.promise; }
    finally { invocation.signal.removeEventListener('abort', abort); }
  }

  const service = {
    ctx,
    capabilities(signal) { owner(this.ctx, signal); return { hostTerminal: available() }; },
    async environment(signal) {
      const invocation = owner(this.ctx, signal);
      return getManager().environment(invocation.signal);
    },
    async list(signal) { owner(this.ctx, signal); return getManager().list(); },
    async create(request, signal) {
      const invocation = owner(this.ctx, signal);
      return getManager().create(request, invocation.signal);
    },
    async rename(id, title, signal) { owner(this.ctx, signal); identity(id); return getManager().rename(id, title); },
    async close(id, signal) { owner(this.ctx, signal); identity(id); return getManager().close(id); },
    retain(id, signal) {
      const invocation = owner(this.ctx, signal);
      identity(id);
      const manager = getManager();
      return stream(lifetime => manager.retain(id, lifetime), invocation.signal);
    },
    follow(id, attachmentId, signal) {
      const invocation = owner(this.ctx, signal);
      attachmentIdentity(id, attachmentId);
      const manager = getManager(), limits = manager.configuration;
      return stream(async function* (lifetime, control) {
        lifetime.throwIfAborted();
        const key = `${id}/${attachmentId}`;
        if (attachments.has(key)) throw badRequest('Terminal attachment identity is already following');
        const entry = {
          queue: inputQueue(), control, limits,
          sequence: 0, bytes: 0, pending: new Map(), writable: false, running: true,
        };
        const close = () => {
          void entry.queue.return();
          for (const pending of entry.pending.values()) pending.reject(unavailable());
          entry.pending.clear(); entry.bytes = 0;
          if (attachments.get(key) === entry) attachments.delete(key);
        };
        attachments.set(key, entry);
        lifetime.addEventListener('abort', close, { once: true });
        try {
          for await (const frame of manager.attach(id, entry.queue, lifetime)) {
            if (lifetime.aborted) break;
            if (frame.type === 'ack') {
              const pending = entry.pending.get(frame.sequence);
              entry.pending.delete(frame.sequence); entry.bytes -= pending.bytes;
              if (frame.refusal) { entry.writable = false; pending.reject(refused(frame.refusal)); }
              else pending.resolve();
            } else if (frame.type === 'snapshot' || frame.type === 'state') {
              entry.writable = frame.writable;
              entry.running = frame.info.state === 'running';
              yield { ...frame, info: { ...frame.info, ...(frame.writable ? { controllerId: attachmentId } : {}) } };
            } else yield frame;
          }
        } finally { close(); lifetime.removeEventListener('abort', close); }
      }, invocation.signal);
    },
    write(id, attachmentId, data, signal) { return input(this.ctx, id, attachmentId, { type: 'write', data }, signal); },
    resize(id, attachmentId, cols, rows, signal) { return input(this.ctx, id, attachmentId, { type: 'resize', cols, rows }, signal); },
  };
  Object.defineProperty(service, Symbol.for('cordis.tracker'), { value: { property: 'ctx', associate: SERVICE } });
  service.typertRemote = { service, serviceKey: SERVICE, namespace: 'hostTerminal' };
  return service;
}
