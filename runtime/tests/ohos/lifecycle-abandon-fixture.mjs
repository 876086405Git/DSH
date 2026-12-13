import assert from 'node:assert/strict';
import * as fs from 'node:fs/promises';
import { createHash } from 'node:crypto';
import { dirname, join } from 'node:path';
import { openBoundaryJournal } from '../../ohos/lifecycle/journal.mjs';
import { load } from './lifecycle-engine-fixture.mjs';

const hash = value => createHash('sha256').update(JSON.stringify(value)).digest('hex');

/** Official V3 legacy-restart history: migration inserts an ending before turn 2. */
export async function seedAbandonment(root) {
  const [{ Context }, jsonl, { releasedV3SessionFormatCodec: codec }, { createSessionFormatCatalogWithChildren }] =
    await Promise.all(['cordis', 'dsh-session-persistence-jsonl', 'dsh-session-format-v2-to-v3', 'dsh-session-format-catalog'].map(load));
  const header = { version: 3, id: 'legacy-restart-abandon', createdAt: 1000,
    cwd: join(root, 'workspace'), isSeeded: false, delegationDepth: 0 };
  const queued = { id: 'queued', role: 'user', source: { kind: 'user' }, content: [{ type: 'text', text: 'Continue.' }] };
  const events = [], add = (type, data, extra = {}) => {
    const event = { type, seq: events.length, time: 1000 + events.length, ...extra, data };
    events.push(event); return event;
  };
  add('turn/start', { turn: 1 });
  add('step/start', { turn: 1, step: 1 });
  add('assistant/message', { turn: 1, step: 1, stream: [], message: { id: 'first', role: 'assistant',
    source: { kind: 'model', provider: 'fixture', model: 'fixture' }, content: [{ type: 'text', text: 'First step.' }] } }, { surfaceOp: 'append' });
  add('step/end', { turn: 1, step: 1 });
  add('agent/inbox/spliced', { target: 'next-turn', start: 0, inserted: [queued] });
  add('turn/start', { turn: 2 });
  add('agent/inbox/spliced', { target: 'next-turn', start: 0, removedCount: 1, inserted: [] });
  add('step/start', { turn: 2, step: 1 });
  const data = { turn: 2, step: 1, callId: 'effect-once', name: 'effect', arguments: '{}' };
  add('assistant/message', { turn: 2, step: 1, stream: [], message: { id: 'second', role: 'assistant',
    source: { kind: 'model', provider: 'fixture', model: 'fixture' },
    content: [{ type: 'tool-call', id: data.callId, name: data.name, arguments: data.arguments }] } }, { surfaceOp: 'append' });
  const call = add('tool/call', data);
  const content = [{ type: 'text', text: 'Retained pre-upgrade outcome.' }];
  const result = { type: 'tool/result', seq: events.length, time: 1100, surfaceOp: 'append', sourceEventSeqs: [call.seq],
    data: { turn: 2, step: 1, message: { id: 'saved-result', role: 'user', source: { kind: 'tool', callId: data.callId },
      content: [{ type: 'tool-result', toolCallId: data.callId, content, isError: false }] } } };
  const physicalHeader = codec.encodeHeader(header, 0), rows = events.map(event => codec.encodeEvent(event));
  const restore = createSessionFormatCatalogWithChildren([]).createRestore(physicalHeader, { recovery: 'strict', validation: 'current' });
  for (const row of [...rows, codec.encodeEvent(result)]) restore.decodeRow(row);
  const migrated = restore.finish(), targetCall = migrated.events.find(event => event.type === 'tool/call');
  assert.equal(targetCall.seq, call.seq + 1);
  assert.deepEqual({ ...targetCall, seq: call.seq }, call);
  const ctx = new Context(); let journal;
  try {
    await ctx.plugin(jsonl, { root: join(root, 'sessions'), compression: 'none' }).await();
    const currentPath = ctx.sessionPersistence.locate(migrated.header).path;
    const sourcePath = currentPath.replace('session.v4.', 'session.v3.');
    await fs.mkdir(dirname(sourcePath), { recursive: true, mode: 0o700 });
    await fs.writeFile(sourcePath, [physicalHeader, ...rows].map(row => JSON.stringify(row) + '\n').join(''), { mode: 0o600 });
    journal = await openBoundaryJournal({ directory: join(root, 'boundary'),
      lockExclusive: process._linkedBinding('dsh_ohos_publication').lockExclusive });
    const identity = { sessionId: header.id, callSeq: call.seq, callId: data.callId, name: data.name,
      turn: 2, step: 1, originBootId: 'v3-boot', callHash: hash(call) };
    for (const kind of ['prepared', 'dispatch']) await journal.append({ kind, bootId: 'v3-boot', identity });
    const finalResult = { content, isError: false };
    await journal.appendResult({ kind: 'returned', bootId: 'v3-boot', identity, needsPost: true }, finalResult);
    const saved = await journal.appendResult({ kind: 'outcome', bootId: 'v3-boot', identity },
      { v: 1, finalResult, sessionData: result.data, resources: [] });
    const resultPath = join(root, 'boundary', saved.body.result.path), resultBytes = await fs.readFile(resultPath);
    await fs.mkdir(header.cwd, { recursive: true });
    await fs.writeFile(join(header.cwd, 'effects.txt'), 'once\n');
    return { id: header.id, header: migrated.header, call, targetCall, sourcePath, currentPath, resultPath, resultBytes };
  } finally { await journal?.close(); await ctx.fiber.dispose(); }
}

/** Create a different, still codec-valid current artifact for refusal tests. */
export async function replaceCurrent(proof, events) {
  const { sessionFormatCatalog: catalog } = await load('dsh-session-format-catalog');
  const header = catalog.encodeCurrentHeader(proof.header, 0), rows = events.map(event => catalog.encodeCurrentEvent(event));
  const restore = catalog.createRestore(header, { recovery: 'strict', validation: 'current' });
  for (const row of rows) restore.decodeRow(row);
  restore.finish();
  await fs.writeFile(proof.currentPath, [header, ...rows].map(row => JSON.stringify(row) + '\n').join(''));
}
