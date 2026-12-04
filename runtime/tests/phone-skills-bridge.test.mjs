import test from 'node:test';
import assert from 'node:assert/strict';
import childProcess from 'node:child_process';
import { EventEmitter } from 'node:events';
import { syncBuiltinESMExports } from 'node:module';
import { PassThrough, Writable } from 'node:stream';
import { nativeBridge } from '../../app/android/app/src/main/assets/phone/skills.mjs';

const LIMIT = 2 * 1024 * 1024;
const CHUNK = 16 * 1024;
const wire = (id, result) => JSON.stringify({ jsonrpc: '2.0', id, result }) + '\n';

// Only the relay process is replaced. Production framing consumes actual Node streams.
function relay(t) {
  const connections = [];
  t.mock.method(childProcess, 'spawn', () => {
    const child = new EventEmitter();
    child.requests = [];
    child.kills = 0;
    child.stdin = new Writable({ write(chunk, _encoding, done) {
      child.requests.push(JSON.parse(chunk.toString()));
      done();
    } });
    child.stdout = new PassThrough();
    child.kill = () => { child.kills++; child.emit('close', 1); return true; };
    connections.push(child);
    return child;
  });
  syncBuiltinESMExports();
  const bridge = nativeBridge();
  t.after(() => { bridge.close(); t.mock.restoreAll(); syncBuiltinESMExports(); });
  return { bridge, connections };
}

function feed(child, text) {
  // ASCII makes byte length and the existing UTF-16 string limit equal here.
  for (let at = 0; at < text.length; at += CHUNK)
    child.stdout.write(Buffer.from(text.slice(at, at + CHUNK)));
}

function catalogReply(id, length) {
  const skills = Array.from({ length: 65 }, (_, index) => ({
    name: 'phone-' + String.fromCharCode(97 + Math.floor(index / 26), 97 + index % 26),
    display: 'Search', description: index < 64 ? 'x'.repeat(32000) : '', whenToUse: 'Find an item',
    apps: ['com.example.app'], source: 'learned', state: 'trial', uses: 0, recent: [], updatedAt: 1,
    suspensionReason: null, needsRelearn: false, hasScript: false, scriptParameters: [],
    learnedFrom: { sessionId: 'session', taskId: 1 },
    fingerprint: 'a'.repeat(64), readFingerprint: 'b'.repeat(64),
  }));
  const result = { learn: true, skills, quarantined: [] };
  const remaining = length - wire(id, result).length;
  assert(remaining > 0 && remaining <= 32000);
  skills.at(-1).description = 'x'.repeat(remaining);
  const text = wire(id, result);
  assert.equal(text.length, length);
  return { result, text };
}

test('legal reply frames survive a shared stream chunk at the buffer limit', async t => {
  const { bridge, connections } = relay(t);
  for (const sharedChunk of [false, true]) {
    const pending = Promise.allSettled([bridge.call({ op: 'catalog' }), bridge.call({ op: 'get', name: 'phone-aa' })]);
    const child = connections.at(-1), requests = child.requests.slice(-2);
    const first = catalogReply(requests[0].id, LIMIT);
    const second = { operation: 'get' }, secondText = wire(requests[1].id, second);
    feed(child, first.text.slice(0, -16));
    if (sharedChunk) feed(child, first.text.slice(-16) + secondText);
    else { feed(child, first.text.slice(-16)); feed(child, secondText); }
    const replies = await pending;
    assert.equal(replies[0].status, 'fulfilled', `catalog must survive reply framing (shared chunk: ${sharedChunk})`);
    assert.equal(replies[1].status, 'fulfilled');
    assert.deepEqual(replies[0].value, first.result);
    assert.deepEqual(replies[1].value, second);
    assert.equal(child.kills, 0);
  }
  assert.equal(connections.length, 1);
  assert.deepEqual(connections[0].requests.map(request => request.params.op), ['catalog', 'get', 'catalog', 'get']);
});

test('oversized complete or unterminated replies fail without replaying pending requests', async t => {
  const { bridge, connections } = relay(t);
  for (const terminated of [true, false]) {
    const pending = Promise.allSettled([bridge.call({ op: 'catalog' }), bridge.call({ op: 'get', name: 'phone-aa' })]);
    const child = connections.at(-1);
    const frame = catalogReply(child.requests[0].id, LIMIT + (terminated ? 1 : 2)).text;
    feed(child, terminated ? frame : frame.slice(0, -1));
    const replies = await pending;
    assert(replies.every(reply => reply.status === 'rejected' && reply.reason.message === 'PHONE_SKILLS_UNAVAILABLE'));
    assert.equal(child.kills, 1);
    assert.equal(child.requests.length, 2);
  }
  // A later independent request may reconnect; neither failed pair is resubmitted.
  const next = bridge.call({ op: 'get', name: 'phone-aa' });
  const child = connections.at(-1);
  feed(child, wire(child.requests[0].id, { operation: 'get' }));
  assert.deepEqual(await next, { operation: 'get' });
  assert.equal(connections.length, 3);
  assert.deepEqual(connections.map(connection => connection.requests.length), [2, 2, 1]);
});

test('a full unterminated reply remains pending until its newline exceeds the limit', async t => {
  const { bridge, connections } = relay(t);
  let settled = false;
  const pending = Promise.allSettled([bridge.call({ op: 'catalog' })]).then(replies => { settled = true; return replies; });
  const child = connections[0], frame = catalogReply(child.requests[0].id, LIMIT + 1).text;
  feed(child, frame.slice(0, -1));
  await Promise.resolve();
  assert.equal(settled, false);
  assert.equal(child.kills, 0);
  feed(child, '\n');
  const [reply] = await pending;
  assert.equal(reply.status, 'rejected');
  assert.equal(reply.reason.message, 'PHONE_SKILLS_UNAVAILABLE');
  assert.equal(child.kills, 1);
});
