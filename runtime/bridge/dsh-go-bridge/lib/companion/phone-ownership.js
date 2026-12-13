// Phone ownership is session state, not a model-visible message or request lease.
import { createRequire } from 'node:module';
import { isAbsolute } from 'node:path';
import { pathToFileURL } from 'node:url';
import { CompanionError, fields } from './schema.js';
import { phoneConfigEvents, validatePhoneBinding } from './prompt-context.js';

const RECORD = 'plugin:dsh-go/companion-phone-ownership';
const unsupported = Object.freeze({ supported: false, read: () => undefined,
  bind() { throw new CompanionError(409, 'phone-memory-unsupported', 'This engine does not support persisted phone ownership'); },
  flush() { throw unavailable(); } });
const stale = () => new CompanionError(409, 'memory-context-stale', 'Use a new clean companion session after memory control changes');
const unavailable = () => new CompanionError(503, 'phone-memory-unavailable', 'Phone session ownership could not be persisted');

function bindingOf(data, { allowAdopt = false } = {}) {
  const version = data?.v;
  if (!fields(data, ['v', 'sessionId', 'archiveId', 'controlRevision', 'historyAfterSeq']) ||
      (version !== 1 && !(allowAdopt && version === 2))) return;
  const { v, ...binding } = data;
  try { return validatePhoneBinding(binding); } catch { return; }
}

const samePhone = (a, b) => a != null && b != null && a.archiveId === b.archiveId &&
  a.controlRevision === b.controlRevision && a.historyAfterSeq === b.historyAfterSeq;

const olderInArchive = (phone, known) => known != null && known.archiveId === phone.archiveId && (
  phone.controlRevision < known.controlRevision ||
  phone.historyAfterSeq < known.historyAfterSeq ||
  phone.controlRevision === known.controlRevision && phone.historyAfterSeq !== known.historyAfterSeq
);

// Model restoration may follow partial creation and its successful phone bind.
// Keep the route's existing event scan separate from first-binding cleanliness,
// and reuse the validated events for its intervening-model-selection check.
export function modelRestorationEvents(session) {
  if (session.header?.isSeeded !== false || session.header.parentSession !== undefined ||
      session.inheritedEventCount !== 0 || !Number.isSafeInteger(session.seq) || session.seq < 0 ||
      typeof session.eventAt !== 'function') return;
  const events = [];
  let ownership = false;
  for (let seq = 0; seq < session.seq; seq++) {
    const event = session.eventAt(seq);
    if (!phoneConfigEvents.has(event?.type)) {
      if (ownership || event?.type !== RECORD || event.ignorable !== true ||
          bindingOf(event.data)?.sessionId !== session.id) return;
      ownership = true;
    }
    events.push(event);
  }
  return events;
}

/** Optional persistence: phone memory continues in RAM while this is absent. */
export function mountCompanionPhoneOwnership(ctx) {
  const current = () => ctx.get('dshGoCompanionPhoneOwnership') ?? unsupported;
  ctx.inject(['sessionProjections'], async phoneCtx => {
    const ownership = await createCompanionPhoneOwnership(phoneCtx);
    phoneCtx.provide('dshGoCompanionPhoneOwnership', ownership);
  });
  return {
    get supported() { return current().supported; },
    read(session) { return current().read(session); },
    bind(session, phone, options) { return current().bind(session, phone, options); },
    flush(session, options) { return current().flush(session, options); },
  };
}

/** Load only this Host's session implementation; older engines keep RAM ownership. */
export async function createCompanionPhoneOwnership(ctx) {
  const anchor = ctx.get('profileContext')?.installAnchor;
  const registry = ctx.get('sessionProjections');
  if (typeof anchor !== 'string' || !isAbsolute(anchor) || typeof registry?.register !== 'function') return unsupported;
  let projection;
  try {
    const require = createRequire(anchor);
    const session = await import(pathToFileURL(require.resolve('@deepseek-ai/dsh-session')).href);
    const engine = typeof session.Session === 'function' ? session
      : await import(pathToFileURL(require.resolve('@deepseek-ai/dsh-session-store')).href);
    if (typeof engine.appendPluginRecord !== 'function' || typeof engine.pluginRecordOf !== 'function') return unsupported;
    ctx.effect(() => () => projection?.dispose(), 'dsh-go-bridge: phone session ownership');
    projection = await registry.register({
      key: 'dshGoCompanionPhoneOwnership', stateVersion: 2,
      stateSchema: { parse(value) {
        if (!fields(value, ['sessionId', 'clean', 'adoptable', 'phone']) || typeof value.sessionId !== 'string' ||
            typeof value.clean !== 'boolean' || typeof value.adoptable !== 'boolean' ||
            (value.clean && !value.adoptable) || (value.phone !== null &&
              (value.clean || !value.adoptable ||
                !fields(value.phone, ['archiveId', 'controlRevision', 'historyAfterSeq']) ||
                !bindingOf({ v: 1, sessionId: value.sessionId, ...value.phone })))) throw unavailable();
        return value;
      } },
      init: (header, inheritedEventCount) => {
        const eligible = header.isSeeded === false && header.parentSession === undefined && inheritedEventCount === 0;
        return { sessionId: header.id, clean: eligible, adoptable: eligible, phone: null };
      },
      apply(state, event) {
        if (event.type === RECORD) {
          const record = engine.pluginRecordOf(event);
          const version = record?.data?.v;
          if (version === 1) {
            const binding = bindingOf(record.data);
            if (!state.clean || !binding || binding.sessionId !== state.sessionId) {
              return { ...state, clean: false, adoptable: false, phone: null };
            }
            const { sessionId, ...phone } = binding;
            return { sessionId, clean: false, adoptable: true, phone };
          }
          if (version === 2) {
            const binding = bindingOf(record.data, { allowAdopt: true });
            if (!state.adoptable || !binding || binding.sessionId !== state.sessionId ||
                olderInArchive(binding, state.phone)) {
              return { ...state, clean: false, adoptable: false, phone: null };
            }
            const { sessionId, ...phone } = binding;
            return { sessionId, clean: false, adoptable: true, phone };
          }
          return { ...state, clean: false, adoptable: false, phone: null };
        }
        if (!state.clean || phoneConfigEvents.has(event.type)) return state;
        return { ...state, clean: false };
      },
    });
    return {
      supported: true,
      read(session) {
        try { return projection.stateOf(session).phone ?? undefined; }
        catch (error) {
          ctx.logger?.warn?.(`Phone session ownership could not be read: ${error.message}`);
          return undefined;
        }
      },
      bind(session, phone, { adopt = false, ifUnowned = false } = {}) {
        const state = projection.stateOf(session);
        if (!adopt) {
          if (!state.clean) throw stale();
          engine.appendPluginRecord(session, RECORD, { v: 1, sessionId: session.id, ...phone });
          return;
        }
        if (!state.adoptable || olderInArchive(phone, state.phone)) throw stale();
        if (samePhone(state.phone, phone)) return;
        if (ifUnowned && state.phone !== null) throw stale();
        const v = state.clean ? 1 : 2;
        engine.appendPluginRecord(session, RECORD, { v, sessionId: session.id, ...phone });
      },
      async flush(session, { bestEffort = false } = {}) {
        try {
          if (await ctx.get('sessions').flush(session) !== true) throw unavailable();
        } catch (error) {
          if (!bestEffort) throw error;
          ctx.logger?.warn?.(`Phone session ownership could not be persisted: ${error.message}`);
        }
      },
    };
  } catch (error) {
    await projection?.dispose();
    ctx.logger?.warn?.(`Phone session ownership is unavailable: ${error.message}`);
    return unsupported;
  }
}
