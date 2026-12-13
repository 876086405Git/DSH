import assert from 'node:assert/strict';
import * as fs from 'node:fs/promises';
import { createHash } from 'node:crypto';
import { dirname, join } from 'node:path';
import { openBoundaryJournal } from '../../ohos/lifecycle/journal.mjs';
import { load } from './lifecycle-engine-fixture.mjs';

export const hash = value => createHash('sha256').update(JSON.stringify(value)).digest('hex');

/** Released-codec fixtures, not an execution of an old engine binary. */
export async function seedRecovery(root, { phase = 'outcome', current = false, count = 1,
  damage, content = [{ type: 'text', text: 'old durable result 中文' }] } = {}) {
  const [{ Context }, jsonl, { releasedV3SessionFormatCodec }, { createSessionFormatCatalogWithChildren }] = await Promise.all([
    'cordis', 'dsh-session-persistence-jsonl', 'dsh-session-format-v2-to-v3', 'dsh-session-format-catalog',
  ].map(load));
  const header = { version: 3, id: 'historical-session', createdAt: 1000,
    cwd: join(root, 'workspace'), isSeeded: false, delegationDepth: 0 };
  const calls = Array.from({ length: count }, (_, i) => ({ type: 'tool/call', seq: 3 + i, time: 1003 + i,
    data: { turn: 1, step: 1, callId: 'call-' + i, name: 'effect', arguments: JSON.stringify({ label: String(i) }) } }));
  const prefix = [
    { type: 'turn/start', seq: 0, time: 1000, data: { turn: 1 } },
    { type: 'step/start', seq: 1, time: 1001, data: { turn: 1, step: 1 } },
    { type: 'assistant/message', seq: 2, time: 1002, surfaceOp: 'append', data: { turn: 1, step: 1, stream: [],
      message: { id: 'assistant', role: 'assistant', source: { kind: 'model', provider: 'fixture', model: 'fixture' },
        content: calls.map(call => ({ type: 'tool-call', id: call.data.callId, name: call.data.name, arguments: call.data.arguments })) } } },
    ...calls,
  ];
  const results = calls.map((call, i) => ({ type: 'tool/result', seq: prefix.length + i, time: 1100 + i,
    surfaceOp: 'append', sourceEventSeqs: [call.seq], data: { turn: 1, step: 1,
      message: { id: 'result-' + i, role: 'user', source: { kind: 'tool', callId: call.data.callId },
        messageExtension: { index: i }, content: [{ type: 'tool-result', toolCallId: call.data.callId,
          content, isError: false, resultExtension: ['retained', i] }] }, meta: { receipt: i } } }));
  const physicalHeader = releasedV3SessionFormatCodec.encodeHeader(header, 0);
  const convert = events => {
    const restore = createSessionFormatCatalogWithChildren([]).createRestore(physicalHeader,
      { recovery: 'strict', validation: 'current' });
    for (const event of events) restore.decodeRow(releasedV3SessionFormatCodec.encodeEvent(event));
    return restore.finish();
  };
  const canonical = convert([...prefix, ...results]);
  assert.deepEqual(canonical.events.slice(0, prefix.length), prefix, 'this fixture has unchanged call coordinates');
  const expected = canonical.events.slice(prefix.length);
  const storedEvents = phase === 'committed' ? [...prefix, ...results] : prefix;
  const ctx = new Context(), retained = [];
  let journal;
  try {
    await ctx.plugin(jsonl, { root: join(root, 'sessions'), compression: 'none' }).await();
    if (current) {
      const handle = await ctx.sessionPersistence.create(canonical.header);
      try { await handle.append(canonical.events.slice(0, storedEvents.length)); await handle.flush(); }
      finally { await handle.close(); }
    } else {
      const path = ctx.sessionPersistence.locate(canonical.header).path.replace('session.v4.', 'session.v3.');
      await fs.mkdir(dirname(path), { recursive: true, mode: 0o700 });
      await fs.writeFile(path, [physicalHeader, ...storedEvents.map(event => releasedV3SessionFormatCodec.encodeEvent(event))]
        .map(row => JSON.stringify(row) + '\n').join(''), { mode: 0o600 });
    }
    journal = await openBoundaryJournal({ directory: join(root, 'boundary'),
      lockExclusive: process._linkedBinding('dsh_ohos_publication').lockExclusive });
    for (const [i, call] of calls.entries()) {
      const identity = { sessionId: header.id, callSeq: call.seq, callId: call.data.callId, name: call.data.name,
        turn: 1, step: 1, originBootId: 'old-boot', callHash: hash(call) };
      if (i === 0 && damage === 'call-hash') identity.callHash = '0'.repeat(64);
      if (i === 0 && damage === 'call-sequence') identity.callSeq += 1;
      for (const kind of ['prepared', 'dispatch']) await journal.append({ kind, bootId: 'old-boot', identity });
      const finalResult = { content, isError: false, meta: { receipt: i } };
      await journal.appendResult({ kind: 'returned', bootId: 'old-boot', identity, needsPost: true }, finalResult);
      if (phase === 'returned') continue;
      const sessionData = structuredClone((current ? expected[i] : results[i]).data);
      if (i === 0 && damage === 'wrapper-call') sessionData.message.content[0].toolCallId = 'unrelated-call';
      const saved = { v: 1, finalResult, sessionData, resources: [] };
      if (current || damage === 'declared-current-wrapper') saved.sessionFormatVersion = 4;
      const record = await journal.appendResult({ kind: 'outcome', bootId: 'old-boot', identity }, saved);
      retained.push({ path: join(root, 'boundary', record.body.result.path), bytes: await fs.readFile(join(root, 'boundary', record.body.result.path)),
        saved, identity, call, expected: expected[i].data });
      if (phase === 'committed') await journal.append({ kind: 'committed', bootId: 'old-boot', identity,
        sessionResultSeq: results[i].seq + (damage === 'committed-sequence' ? 1 : 0),
        sessionResultHash: damage === 'committed-hash' ? '0'.repeat(64) : hash(sessionData) });
    }
    if (damage === 'missing-private-copy') await fs.unlink(retained[0].path);
    if (damage === 'changed-private-copy') {
      await fs.appendFile(retained[0].path, ' ');
      retained[0].bytes = await fs.readFile(retained[0].path);
    }
    await fs.mkdir(header.cwd, { recursive: true });
    const effects = calls.map(call => call.data.callId + '\n').join('');
    await fs.writeFile(join(root, 'workspace/effects.txt'), effects);
    return { id: header.id, expected, retained, effects, calls };
  } finally {
    await journal?.close(); await ctx.fiber.dispose();
  }
}
