import assert from 'node:assert/strict';
import { EventEmitter, once } from 'node:events';
import { test } from 'node:test';
import { AppExecHostBroker, EXEC_HOST_CHUNK_BYTES } from '../bridge/dsh-go-bridge/lib/exec-hosts/channel.js';

const host = { id: 'ssh-test', name: 'Computer', host: 'example.invalid', port: 2222, user: 'test', hostKeyType: 'ssh-ed25519', hostKeyFingerprint: 'SHA256:test' };
class AppSocket extends EventEmitter {
  sent = [];
  closed = false;
  send(text) { this.sent.push(JSON.parse(text)); this.emit('sent'); return true; }
  receive(message) { this.emit('message', JSON.stringify(message)); }
  close(code) { if (!this.closed) { this.closed = true; this.code = code; this.emit('close'); } }
  async next(type, predicate = () => true) {
    for (;;) {
      const at = this.sent.findIndex(message => message.type === type && predicate(message));
      if (at >= 0) return this.sent.splice(at, 1)[0];
      await once(this, 'sent');
    }
  }
}
function fixture(t) {
  const broker = new AppExecHostBroker(), app = new AppSocket();
  broker.attach(app);
  app.receive({ v: 1, type: 'hosts', hosts: [host] });
  t.after(() => broker.dispose());
  return { broker, app };
}
async function open(broker, app, signal) {
  const opening = broker.open(host.id, 'original command', { signal });
  const request = await app.next('open');
  app.receive({ type: 'opened', id: request.id });
  return { id: request.id, channel: await opening };
}

test('app roster exposes only metadata and rejects duplicate ids', t => {
  const { broker, app } = fixture(t);
  app.receive({ v: 1, type: 'hosts', hosts: [{ ...host, password: 'not-a-real-secret', privateKey: 'not-a-key' }] });
  assert.deepEqual(broker.hosts, [host]);
  assert.equal(JSON.stringify(broker.snapshot()).includes('not-a-real-secret'), false);
  app.receive({ v: 1, type: 'hosts', hosts: [host, host] });
  assert.equal(app.code, 1002);
  assert.deepEqual(broker.hosts, []);
});

test('byte channels preserve stdout stderr stdin and wait for each input acknowledgement', async t => {
  const { broker, app } = fixture(t), { id, channel } = await open(broker, app);
  const out = [], err = [];
  channel.stdout.on('data', bytes => out.push(bytes));
  channel.stderr.on('data', bytes => err.push(bytes));
  const bytes = Buffer.alloc(EXEC_HOST_CHUNK_BYTES + 7, 255);
  const written = new Promise((resolve, reject) => channel.stdin.write(bytes, error => error ? reject(error) : resolve()));
  const first = await app.next('stdin');
  assert.equal(first.seq, 0);
  assert.equal(Buffer.from(first.data, 'base64').length, EXEC_HOST_CHUNK_BYTES);
  assert.equal(app.sent.some(message => message.type === 'stdin'), false);
  app.receive({ type: 'ack', id, stream: 'stdin', seq: 0 });
  const second = await app.next('stdin');
  assert.equal(second.seq, 1);
  assert.equal(Buffer.from(second.data, 'base64').length, 7);
  app.receive({ type: 'ack', id, stream: 'stdin', seq: 1 });
  await written;
  channel.stdin.end();
  await app.next('eof');
  app.receive({ type: 'stdout', id, seq: 0, data: Buffer.from([0, 255, 1]).toString('base64') });
  app.receive({ type: 'stderr', id, seq: 0, data: Buffer.from('diagnostic').toString('base64') });
  await app.next('ack', message => message.stream === 'stdout');
  await app.next('ack', message => message.stream === 'stderr');
  app.receive({ type: 'exit', id, code: 7, signal: null });
  assert.deepEqual(await channel.done, { exitCode: 7, signal: null });
  assert.deepEqual(Buffer.concat(out), Buffer.from([0, 255, 1]));
  assert.equal(Buffer.concat(err).toString(), 'diagnostic');
});

test('output acknowledgement follows consumer backpressure', async t => {
  const { broker, app } = fixture(t), { id, channel } = await open(broker, app);
  app.receive({ type: 'stdout', id, seq: 0, data: Buffer.alloc(EXEC_HOST_CHUNK_BYTES, 1).toString('base64') });
  await new Promise(resolve => setImmediate(resolve));
  assert.equal(app.sent.some(message => message.type === 'ack'), false);
  channel.stdout.resume();
  assert.equal((await app.next('ack')).seq, 0);
  app.receive({ type: 'exit', id, code: 0, signal: null });
  await channel.done;
});

test('host replacement cancels old execution without an invented exit or late status', async t => {
  const { broker, app } = fixture(t), { id, channel } = await open(broker, app);
  let settled = false;
  channel.done.then(() => { settled = true; }, () => { settled = true; });
  app.receive({ v: 1, type: 'hosts', hosts: [{ ...host, host: 'replacement.invalid' }] });
  assert.equal((await app.next('cancel')).id, id);
  await new Promise(resolve => setImmediate(resolve));
  assert.equal(settled, false);
  app.receive({ type: 'stdout', id, seq: 0, data: Buffer.from('late').toString('base64') });
  await app.next('ack');
  app.receive({ type: 'error', id, code: 'EXEC_HOST_SSH_AUTH_FAILED', message: 'do not forward this' });
  await assert.rejects(channel.done, { code: 'EXEC_HOST_SSH_HOST_REMOVED' });
  assert.equal(broker.snapshot().hosts[0].error, undefined);
  assert.equal(app.closed, false);
});

test('disconnect fails in-flight work and a new app socket never replays open', async t => {
  const { broker, app } = fixture(t), { id, channel } = await open(broker, app);
  app.receive({ type: 'stdout', id, seq: 0, data: Buffer.alloc(EXEC_HOST_CHUNK_BYTES).toString('base64') });
  app.close(1006);
  await assert.rejects(channel.done, { code: 'EXEC_HOST_APP_OFFLINE' });
  assert.equal(channel.stdout.destroyed, true, 'disconnect releases an unread, backpressured output');
  assert.equal(channel.stderr.destroyed, true);
  const next = new AppSocket();
  broker.attach(next);
  next.receive({ v: 1, type: 'hosts', hosts: [host] });
  assert.equal(next.sent.some(message => message.type === 'open'), false);
});

test('setup cancellation rejects open and accepts its late terminal reply', async t => {
  const { broker, app } = fixture(t), abort = new AbortController();
  const opening = broker.open(host.id, 'command', { signal: abort.signal });
  const { id } = await app.next('open');
  abort.abort();
  await assert.rejects(opening, { name: 'AbortError' });
  await app.next('cancel');
  app.receive({ type: 'opened', id });
  app.receive({ type: 'exit', id, code: null, signal: 'TERM' });
  assert.equal(app.closed, false);
});

test('peer errors preserve a stable code but do not copy untrusted exception text', async t => {
  const { broker, app } = fixture(t);
  const opening = broker.open(host.id, 'command');
  const { id } = await app.next('open');
  app.receive({ type: 'error', id, code: 'EXEC_HOST_SSH_AUTH_FAILED', message: 'password=fake-sensitive' });
  await assert.rejects(opening, error => error.code === 'EXEC_HOST_SSH_AUTH_FAILED' && !error.message.includes('fake-sensitive'));
  assert.equal(JSON.stringify(broker.snapshot()).includes('fake-sensitive'), false);
});
