// Explicit in-memory sink for bridge Remote boundary tests. No real Agent CLI.
import { AgentError } from '../bridge/dsh-go-bridge/lib/agents/hub.js';

export const tick = () => new Promise(resolve => setImmediate(resolve));
export const gate = () => {
  let resolve;
  const promise = new Promise(done => { resolve = done; });
  return { promise, resolve };
};

export function hubSink() {
  const sessions = new Map();
  const hub = {
    starts: [], submissions: [], closes: [], attaches: 0, detaches: 0, disposed: 0,
    beforeCapabilities: async () => {},
    async list() { return [{ id: 'codex', label: 'Codex', installed: true }]; },
    liveSessions() { return [...sessions.values()].map(({ key, sessionId }) => ({ key, sessionId })); },
    async sessions(backend) { return [{ id: 'saved', backendId: backend, title: 'Saved', cwd: '/work' }]; },
    async start(request) {
      hub.starts.push(request);
      const sessionId = request.target.kind === 'resume' ? request.target.sessionId : `s${hub.starts.length}`;
      const key = `${request.backendId}/${sessionId}`;
      sessions.set(key, { key, sessionId, log: [{ type: 'session.ready', sessionId }], listeners: new Set() });
      return key;
    },
    async capabilities(key) {
      if (!sessions.has(key)) throw new AgentError('not-live', 'session is not live');
      await hub.beforeCapabilities();
      return { permissions: false, questions: false, images: null, models: null, modes: null };
    },
    async prepareAttachment(key) {
      const capabilities = await hub.capabilities(key);
      return listener => ({ ...hub.attach(key, listener), capabilities });
    },
    attach(key, listener) {
      const live = sessions.get(key);
      if (!live) throw new AgentError('not-live', 'session is not live');
      hub.attaches++;
      live.listeners.add(listener);
      let detached = false;
      return {
        key, sessionId: live.sessionId, backendId: key.split('/')[0], cwd: '/work', status: 'idle', events: [...live.log],
        detach() { if (!detached) { detached = true; hub.detaches++; live.listeners.delete(listener); } },
      };
    },
    async submit(key, input, placement) {
      if (!sessions.has(key)) throw new AgentError('not-live', 'session is not live');
      hub.submissions.push({ key, input, placement });
      hub.emit(key, [{ type: 'user.message', id: input.clientMessageId, text: input.text, source: 'user' }]);
      return { accepted: true };
    },
    async close(key) {
      hub.closes.push(key);
      hub.end(key);
    },
    async dispose() { hub.disposed++; for (const key of [...sessions.keys()]) hub.end(key); },
    emit(key, events) {
      const live = sessions.get(key);
      live.log.push(...events);
      for (const listener of live.listeners) listener({ op: 'events', key, events });
    },
    end(key) {
      const live = sessions.get(key);
      if (!live) return;
      for (const listener of [...live.listeners]) listener({ op: 'closed', key, reason: 'ended' });
      sessions.delete(key);
    },
    observers(key) { return sessions.get(key)?.listeners.size ?? 0; },
  };
  return hub;
}

export function ownerContext(kind = 'owner') {
  const lifetime = new AbortController();
  return { invocation: { peer: { principal: { kind }, signal: lifetime.signal } }, lifetime };
}
