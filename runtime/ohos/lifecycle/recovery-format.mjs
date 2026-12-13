import { SESSION_FORMAT_VERSION } from '@deepseek-ai/dsh-session';

const unsupported = () => Object.assign(new Error('Private tool outcome has no supported Session projection'),
  { code: 'ERR_OHOS_LIFECYCLE_OUTCOME_FORMAT' });

/** Project a verified private outcome; its original bytes and digest remain authoritative. */
export async function recoverySessionData(saved, identity, call) {
  const data = saved.sessionData, message = data?.message;
  if (saved.v !== 1 || (saved.sessionFormatVersion !== undefined && saved.sessionFormatVersion !== SESSION_FORMAT_VERSION)) throw unsupported();
  if (message?.role === 'tool') return data;
  // Old v1 envelopes omitted the Session version. Only the released wrapper
  // with this exact call identity establishes the V3 conversion boundary.
  const wrapper = message?.content?.[0];
  if (saved.sessionFormatVersion !== undefined || message?.role !== 'user'
      || message.source?.kind !== 'tool' || message.source.callId !== identity.callId
      || message.content.length !== 1 || wrapper?.type !== 'tool-result' || wrapper.toolCallId !== identity.callId
      || data.turn !== identity.turn || data.step !== identity.step) throw unsupported();

  // The adjacent stage transforms result content synchronously. Give it the
  // actual call in local coordinates; original Session coordinates are never
  // replaced. This detached projection has no restart or child-catalog input.
  const { createSessionFormatV3ToV4, assertV4RowAdmission } = await import('@deepseek-ai/dsh-session-format-v3-to-v4');
  const migration = createSessionFormatV3ToV4([]);
  const sourceHeader = { version: 3, id: identity.sessionId, createdAt: call.time, isSeeded: false, delegationDepth: 0 };
  const stage = migration.createStage({ sourceHeader, targetHeader: migration.migrateHeader(sourceHeader),
    sourceInheritedEventCount: 0, sourceKind: 'decoded' });
  const events = [], output = { emitEvent: event => events.push(event),
    emitRun: run => { for (const event of run.expand()) events.push(event); } };
  stage.transformEvent({ type: call.type, seq: 0, time: call.time, data: call.data }, output);
  stage.transformEvent({ type: 'tool/result', seq: 1, time: call.time, data,
    surfaceOp: 'append', sourceEventSeqs: [0] }, output);
  stage.finish(output);
  const result = events[1];
  if (events.length !== 2 || events[0].type !== 'tool/call' || result?.type !== 'tool/result'
      || result.seq !== 1 || result.sourceEventSeqs?.length !== 1 || result.sourceEventSeqs[0] !== 0) throw unsupported();
  assertV4RowAdmission(result);
  return result.data;
}
