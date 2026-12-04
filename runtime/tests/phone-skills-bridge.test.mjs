import test from 'node:test';
import assert from 'node:assert/strict';
import { constants as bufferLimits } from 'node:buffer';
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

const catalogPart = (id, index, units, text) => JSON.stringify({ jsonrpc: '2.0',
  method: 'dsh-go/phone-skills/catalog-part', params: { id, index, units, text } }) + '\n';

test('catalog parts stay with their request while other catalogs and ordinary replies complete', async t => {
  const { bridge, connections } = relay(t);
  let settled = false;
  const first = bridge.call({ op: 'catalog' }).then(value => { settled = true; return value; });
  const second = bridge.call({ op: 'catalog' }), get = bridge.call({ op: 'get', name: 'phone-aa' });
  const child = connections[0];
  const [a,b,g] = child.requests.map(request => request.id);
  assert.deepEqual(child.requests.map(request => request.params.catalogParts), [1,1,undefined]);
  const expected = { skills: [{ description: '📒\\"\n'.repeat(2500) }], quarantined: ['phone-notes'] };
  const text = wire(a, expected).trimEnd(), other = wire(b, { skills: [] }).trimEnd();
  const boundary = text.indexOf('📒');
  feed(child, catalogPart(a, 0, text.length, text.slice(0, boundary)) + catalogPart(b, 0, other.length, other));
  feed(child, wire(g, { body: 'complete' }) + wire(b, { catalogParts: 1 }));
  assert.deepEqual(await second, { skills: [] }); assert.deepEqual(await get, { body: 'complete' });
  assert.equal(settled, false);
  feed(child, catalogPart(a, 1, text.length, text.slice(boundary)) + wire(a, { catalogParts: 2 }));
  assert.deepEqual(await first, expected); assert.equal(child.kills, 0);
});

test('incomplete catalog streams never publish partial results or replay a request', async t => {
  const { bridge, connections } = relay(t);
  for (const fault of ['disconnect', 'gap', 'duplicate', 'size', 'terminal', 'wrongId', 'get', 'unreadable']) {
    const outcome = Promise.allSettled([bridge.call({ op: 'catalog' }), bridge.call({ op: 'get' })]);
    const child = connections.at(-1), id = child.requests[0].id;
    const text = wire(fault === 'wrongId' ? id+1 : id, { skills: [] }).trimEnd();
    feed(child, catalogPart(id, 0, text.length, text.slice(0, 5)));
    switch (fault) {
      case 'get': feed(child, catalogPart(child.requests[1].id, 0, text.length, text)); break;
      case 'unreadable': feed(child, catalogPart(id, 1, bufferLimits.MAX_STRING_LENGTH+1, text.slice(5))); break;
      case 'disconnect': child.emit('close', 1); break;
      case 'gap': feed(child, catalogPart(id, 2, text.length, text.slice(5))); break;
      case 'duplicate': feed(child, catalogPart(id, 0, text.length, text.slice(5))); break;
      case 'size': feed(child, catalogPart(id, 1, text.length+1, text.slice(5))); break;
      case 'terminal': feed(child, wire(id, { catalogParts: 1 })); break;
      case 'wrongId': feed(child, catalogPart(id, 1, text.length, text.slice(5)) + wire(id, { catalogParts: 2 })); break;
    }
    const results = await outcome;
    assert(results.every(result => result.status === 'rejected' && result.reason.message === 'PHONE_SKILLS_UNAVAILABLE'), fault);
    assert.equal(child.kills, 1);
    assert.equal(child.requests.length, 2);
  }
  const fresh = bridge.call({ op: 'catalog' }), child = connections.at(-1);
  feed(child, wire(child.requests[0].id, { skills: [], control: true }));
  assert.deepEqual(await fresh, { skills: [], control: true });
});
