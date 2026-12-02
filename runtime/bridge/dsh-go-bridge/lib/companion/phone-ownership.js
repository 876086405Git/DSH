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

function bindingOf(data) {
  if (!fields(data, ['v', 'sessionId', 'archiveId', 'controlRevision', 'historyAfterSeq']) || data.v !== 1) return;
  const { v, ...binding } = data;
  try { return validatePhoneBinding(binding); } catch { return; }
}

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
    bind(session, phone) { return current().bind(session, phone); },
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
    const engine = await import(pathToFileURL(require.resolve('@deepseek-ai/dsh-session')).href);
    if (typeof engine.appendPluginRecord !== 'function' || typeof engine.pluginRecordOf !== 'function') return unsupported;
    ctx.effect(() => () => projection?.dispose(), 'dsh-go-bridge: phone session ownership');
    projection = await registry.register({
      key: 'dshGoCompanionPhoneOwnership', stateVersion: 1,
      stateSchema: { parse(value) {
        if (!fields(value, ['sessionId', 'clean', 'phone']) || typeof value.sessionId !== 'string' ||
            typeof value.clean !== 'boolean' || (value.phone !== null &&
              (value.clean || !fields(value.phone, ['archiveId', 'controlRevision', 'historyAfterSeq']) ||
                !bindingOf({ v: 1, sessionId: value.sessionId, ...value.phone })))) throw unavailable();
        return value;
      } },
      init: (header, inheritedEventCount) => ({ sessionId: header.id,
        clean: header.isSeeded === false && header.parentSession === undefined && inheritedEventCount === 0,
        phone: null }),
      apply(state, event) {
        if (event.type === RECORD) {
          const record = engine.pluginRecordOf(event);
          const binding = record && bindingOf(record.data);
          if (!state.clean || !binding || binding.sessionId !== state.sessionId) {
            return { ...state, clean: false, phone: null };
          }
          const { sessionId, ...phone } = binding;
          return { sessionId, clean: false, phone };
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
      bind(session, phone) {
        const state = projection.stateOf(session);
        if (!state.clean) throw stale();
        engine.appendPluginRecord(session, RECORD, { v: 1, sessionId: session.id, ...phone });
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
