// In packages/dsh_remote, set PUB_HOSTED_URL to pubspec.lock's hosted URL
// (currently https://pub.flutter-io.cn); a different mirror fails locked setup.
// Then run dart pub get --enforce-lockfile.
// From services/share-worker, run:
//   node --test test/fish-mail-e2e.mjs
// If dart is not on PATH, set TEST_DART to the Dart executable path first.
import assert from 'node:assert/strict';
import { spawn } from 'node:child_process';
import { createHash, createPublicKey, randomUUID, verify } from 'node:crypto';
import { mkdtemp, readFile, readdir, rm, stat, writeFile } from 'node:fs/promises';
import { createServer } from 'node:http';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { fileURLToPath } from 'node:url';
import test from 'node:test';

const script = fileURLToPath(new URL('../scripts/fish-mail-e2e.dart', import.meta.url));
const packages = process.env.TEST_DART_PACKAGE_CONFIG
  ?? fileURLToPath(new URL('../../../packages/dsh_remote/.dart_tool/package_config.json', import.meta.url));

async function fixture(t, failure) {
  const cards = new Map(), mail = new Map(), requests = [];
  const temporary = await mkdtemp(join(tmpdir(), 'dsh-fish-test-'));
  const savedBeforePut = [];
  const late = {}, timers = [];
  let lateSocket, lateReply;
  async function recoveryFiles() {
    const paths = [];
    for (const entry of await readdir(temporary, { withFileTypes: true })) {
      if (!entry.isDirectory()) continue;
      for (const name of await readdir(join(temporary, entry.name))) {
        if (name === 'recovery.json') paths.push(join(temporary, entry.name, name));
      }
    }
    return paths;
  }
  let injected = false, pendingCommit;
  function holdResponse(response, reply) {
    injected = true;
    late.startedAt = performance.now();
    lateSocket = response.socket;
    lateSocket.once('close', () => { late.closedAt = performance.now(); });
    response.on('error', error => { late.responseError = error.code; });
    lateReply = reply;
  }
  const server = createServer(async (request, response) => {
    const path = new URL(request.url, 'http://localhost').pathname;
    const match = /^\/api\/fish\/v1\/([a-f0-9]{20})\/(card|mail|mail\/ack)$/.exec(path);
    assert(match, path);
    const [, fishId, action] = match;
    const chunks = [];
    for await (const chunk of request) chunks.push(chunk);
    const body = Buffer.concat(chunks);
    const method = request.method;
    requests.push({ method, action, fishId });
    const reply = (status, value) => {
      response.writeHead(status, { 'Content-Type': 'application/json' });
      response.end(value === undefined ? undefined : JSON.stringify(value));
    };

    // The recovery process must use the original private keys, not just IDs.
    if (method === 'PUT' || method === 'DELETE' || action === 'mail/ack'
        || (method === 'GET' && action === 'mail')) {
      const publicBytes = Buffer.from(request.headers['x-fish-key'] ?? '', 'base64url');
      const key = createPublicKey({
        key: Buffer.concat([Buffer.from('302a300506032b6570032100', 'hex'), publicBytes]),
        format: 'der', type: 'spki',
      });
      const derivedId = createHash('sha256').update('dsh.fish.id.v1\n').update(publicBytes).digest('hex').slice(0, 20);
      const digest = createHash('sha256').update(body).digest('hex');
      const message = `dsh.fish.req.v1\n${method}\n${path}\n${request.headers['x-fish-time']}\n${digest}`;
      if (derivedId !== fishId || !verify(null, Buffer.from(message), key,
        Buffer.from(request.headers['x-fish-sig'] ?? '', 'base64url'))) {
        reply(401, { error: 'bad_signature' });
        return;
      }
    }

    if (action === 'card') {
      if (method === 'PUT') {
        const files = await recoveryFiles();
        if (files.length === 1) {
          const file = files[0];
          const bytes = await readFile(file);
          const saved = JSON.parse(bytes.toString('utf8'));
          savedBeforePut.push({
            digest: createHash('sha256').update(bytes).digest('hex'),
            complete: saved.version === 1 && saved.origin === origin
              && saved.identities.length === 2
              && saved.identities.every(identity => Buffer.from(identity.seed, 'base64url').length === 32)
              && saved.identities.some(identity => identity.fishId === fishId),
            fileMode: (await stat(file)).mode & 0o777,
            directoryMode: (await stat(join(file, '..'))).mode & 0o777,
          });
        } else {
          savedBeforePut.push({ complete: false });
        }
        const commit = () => cards.set(fishId, JSON.parse(body));
        if (failure === 'late-put' && !injected) {
          injected = true;
          pendingCommit = commit;
          response.destroy();
          return;
        }
        commit();
        if (failure === 'late-headers' && !injected) {
          holdResponse(response, () => reply(204));
          return;
        }
        if (failure === 'lost-put-response' && !injected) {
          injected = true;
          response.destroy();
          return;
        }
        reply(204);
      } else if (method === 'DELETE') {
        if (failure === 'cleanup-unavailable') {
          injected = true;
          reply(503, { error: 'internal' });
          return;
        }
        cards.delete(fishId);
        reply(204);
      } else {
        if (failure === 'late-body' && !injected && cards.has(fishId)) {
          const card = JSON.stringify(cards.get(fishId));
          holdResponse(response, () => response.end(card.slice(1)));
          response.writeHead(200, { 'Content-Type': 'application/json' });
          response.write('{');
          // A mid-body chunk must not reset the original 20-second total budget.
          timers.push(setTimeout(() => response.write(' '), 10000));
          return;
        }
        reply(cards.has(fishId) ? 200 : 404, cards.get(fishId) ?? { error: 'not_found' });
      }
      return;
    }

    if (lateReply && late.cleanupAt === undefined && method === 'GET' && action === 'mail') {
      late.cleanupAt = performance.now();
      // Keep cleanup active while the old response attempts to complete.
      timers.push(setTimeout(() => {
        late.replyAt = performance.now();
        late.closedBeforeReply = lateSocket.destroyed;
        lateReply();
      }, 500));
      await new Promise(resolve => timers.push(setTimeout(resolve, 2000)));
    }
    const frames = mail.get(fishId) ?? [];
    if (method === 'POST' && action === 'mail') {
      if (failure === 'late-mail' && !injected) {
        injected = true;
        pendingCommit = () => mail.set(fishId, [...(mail.get(fishId) ?? []),
          { id: randomUUID(), at: Date.now(), body: body.toString('base64url') }]);
        response.destroy();
        return;
      }
      frames.push({ id: randomUUID(), at: Date.now(), body: body.toString('base64url') });
      mail.set(fishId, frames);
      reply(204);
    } else if (action === 'mail/ack') {
      const ids = new Set(JSON.parse(body).ids);
      mail.set(fishId, frames.filter(frame => !ids.has(frame.id)));
      reply(204);
    } else if (frames.length && (failure === 'cleanup-unavailable'
        || (failure === 'read-after-send' && !injected))) {
      injected = true;
      reply(503, { error: 'internal' });
    } else {
      reply(200, { frames });
    }
  });
  await new Promise(resolve => server.listen(0, '127.0.0.1', resolve));
  const origin = 'http://127.0.0.1:' + server.address().port;
  t.after(async () => {
    for (const timer of timers) clearTimeout(timer);
    server.closeAllConnections();
    await new Promise(resolve => server.close(resolve));
    await rm(temporary, { recursive: true, force: true });
  });
  async function run(args = [origin]) {
    let stdout = '', stderr = '';
    const child = spawn(process.env.TEST_DART ?? 'dart', ['--packages=' + packages, script, ...args], {
      stdio: ['ignore', 'pipe', 'pipe'],
      // These two cases exercise the real production 20-second timeout, plus
      // Dart startup and the cleanup observation window. Other cases keep 30s.
      signal: AbortSignal.timeout(failure?.startsWith('late-') ? 45000 : 30000),
      env: { ...process.env, TMPDIR: temporary, TMP: temporary, TEMP: temporary },
    });
    child.stdout.on('data', data => { stdout += data; });
    child.stderr.on('data', data => { stderr += data; });
    const code = await new Promise((resolve, reject) => {
      child.once('error', reject);
      child.once('close', resolve);
    });
    return { code, stdout, stderr };
  }
  return {
    cards, mail, requests, temporary, origin, savedBeforePut, recoveryFiles, run, late,
    get injected() { return injected; },
    commitPending() { assert(pendingCommit); pendingCommit(); pendingCommit = undefined; },
    restore() { failure = null; },
    frameCount() { return [...mail.values()].reduce((count, frames) => count + frames.length, 0); },
  };
}

async function exercise(t, failure) {
  const state = await fixture(t, failure);
  const result = await state.run();
  assert(state.injected, 'the real script must reach the injected failure; ' + result.stderr);
  assert.notEqual(result.code, 0, 'the failed smoke check must report failure');
  assert.equal(state.cards.size, 0, 'every created temporary card must be removed');
  assert.equal(state.frameCount(), 0,
      'temporary mail must be acknowledged during cleanup');
  assert.equal(new Set(state.requests.filter(r => r.method === 'DELETE').map(r => r.fishId)).size, 2,
      'cleanup must attempt both created identities');
  assert.equal(new Set(state.requests.filter(r => r.method === 'GET' && r.action === 'mail').map(r => r.fishId)).size, 2,
      'cleanup must inspect both temporary inboxes');
  assert.equal((await state.recoveryFiles()).length, failure === 'lost-put-response' ? 1 : 0,
      'only unconfirmed business writes keep credentials after successful cleanup');
  return result;
}

test('cleans an accepted PUT whose response was lost', async t => {
  await exercise(t, 'lost-put-response');
});

test('cleans delivered mail when the business-stage inbox read fails', async t => {
  const result = await exercise(t, 'read-after-send');
  assert.match(result.stderr, /GET mail expected 200, got 503/);
});

for (const phase of ['headers', 'body']) {
  test(`cancels timed-out response ${phase} before a late reply and completes cleanup`, async t => {
    const state = await fixture(t, 'late-' + phase);
    const result = await state.run();
    assert(state.injected, result.stderr);
    assert.notEqual(result.code, 0);
    assert.match(result.stderr, /TimeoutException/);
    const elapsed = state.late.cleanupAt - state.late.startedAt;
    assert(elapsed >= 19000 && elapsed < 23000, `retain the 20-second total budget: ${elapsed}ms`);
    assert.equal(state.late.closedBeforeReply, true, 'the timed-out TCP connection must close during cleanup');
    assert(state.late.closedAt <= state.late.replyAt, 'close before the deliberately late response');
    assert.equal(state.cards.size, 0, 'cleanup must still remove the accepted card');
    assert.equal(state.frameCount(), 0);
    assert.equal(new Set(state.requests.filter(request => request.method === 'DELETE')
      .map(request => request.fishId)).size, 2, 'cancel only the expired request, leaving both cleanup paths usable');
    t.diagnostic(JSON.stringify({ phase, cleanupMs: Math.round(elapsed),
      connectionClosedMs: Math.round(state.late.closedAt - state.late.startedAt),
      lateReplyMs: Math.round(state.late.replyAt - state.late.startedAt) }));
  });
}

for (const failure of ['late-put', 'late-mail']) {
  test(`retains original credentials when ${failure} commits after the first cleanup`, async t => {
    const state = await fixture(t, failure);
    const failed = await state.run();
    assert(state.injected, failed.stderr);
    assert.notEqual(failed.code, 0);
    assert.equal(state.cards.size, 0);
    assert.equal(state.frameCount(), 0);
    const ids = [...new Set(state.requests.map(request => request.fishId))].sort();
    const files = await state.recoveryFiles();
    // The accepted server task finishes only after the process saw empty
    // mailboxes / missing cards and exited. Closing its socket cannot undo it.
    state.commitPending();
    assert.equal(state.cards.size + state.frameCount(), 1);
    assert.equal(files.length, 1, 'an unconfirmed write must keep its original recovery file');
    const digest = createHash('sha256').update(await readFile(files[0])).digest('hex');
    assert.equal(digest, state.savedBeforePut[0].digest, 'preserve the recovery bytes without rewriting them');
    const countBefore = state.requests.length;
    const recovered = await state.run(['--cleanup', files[0]]);
    assert.equal(recovered.code, 0, recovered.stderr);
    assert.equal(state.cards.size, 0);
    assert.equal(state.frameCount(), 0);
    assert.deepEqual(await state.recoveryFiles(), []);
    const cleanup = state.requests.slice(countBefore);
    assert.deepEqual([...new Set(cleanup.map(request => request.fishId))].sort(), ids);
    assert(!cleanup.some(request => request.method === 'PUT'
      || (request.method === 'POST' && request.action === 'mail')));
  });
}

test('retains credentials after persistent failure and recovers the same fish in another process', async t => {
  const state = await fixture(t, 'cleanup-unavailable');
  const failed = await state.run();
  assert(state.injected, failed.stderr);
  assert.notEqual(failed.code, 0);
  assert.equal(state.cards.size, 2);
  assert.equal(state.frameCount(), 1);
  const files = await state.recoveryFiles();
  assert.equal(files.length, 1, 'failed cleanup must preserve a recovery file');
  const file = files[0];
  const oldIds = [...state.cards.keys()].sort();
  const countBefore = state.requests.length;

  const stillFailed = await state.run(['--cleanup', file]);
  assert.notEqual(stillFailed.code, 0, 'failed recovery must not discard credentials');
  assert.deepEqual(await state.recoveryFiles(), [file]);
  state.restore();
  const recovered = await state.run(['--cleanup', file]);
  assert.equal(recovered.code, 0, recovered.stderr);
  assert.equal(state.cards.size, 0);
  assert.equal(state.frameCount(), 0);
  assert.deepEqual(await state.recoveryFiles(), []);
  const recoveryRequests = state.requests.slice(countBefore);
  assert.deepEqual([...new Set(recoveryRequests.map(request => request.fishId))].sort(), oldIds);
  assert(!recoveryRequests.some(request => request.method === 'PUT'
    || (request.method === 'POST' && request.action === 'mail')), 'recovery must only clean existing fish');
});

test('saves private recovery credentials before PUT and removes them after a successful smoke', async t => {
  const state = await fixture(t);
  const result = await state.run();
  assert.equal(result.code, 0, result.stderr);
  assert.equal(state.savedBeforePut.length, 2);
  assert(state.savedBeforePut.every(saved => saved.complete), 'both signing seeds must be saved before any PUT');
  if (process.platform !== 'win32') {
    assert(state.savedBeforePut.every(saved => saved.fileMode === 0o600 && saved.directoryMode === 0o700),
      'POSIX recovery credentials must be owner-only');
  }
  assert.deepEqual(await state.recoveryFiles(), []);
  assert.equal(state.cards.size, 0);
  assert.equal(state.frameCount(), 0);
});

test('rejects damaged recovery data without logging private contents', async t => {
  const state = await fixture(t);
  const file = join(state.temporary, 'damaged.json');
  const privateMarker = 'PRIVATE_RECOVERY_TEST_SEED';
  const seed = Buffer.alloc(32, 3).toString('base64url');
  const identity = { seed, signingKey: Buffer.alloc(32).toString('base64url'), fishId: '0'.repeat(20) };
  const cases = [
    '{"seed":"' + privateMarker,
    JSON.stringify({ version: 1, origin: state.origin, identities: [{ ...identity, seed: privateMarker + '%' }, identity] }),
    JSON.stringify({ version: 1, origin: state.origin, identities: [identity, identity] }),
  ];
  for (const contents of cases) {
    await writeFile(file, contents, { mode: 0o600 });
    const result = await state.run(['--cleanup', file]);
    assert.notEqual(result.code, 0);
    assert.match(result.stderr, /recovery file is invalid or unreadable/);
    assert(!result.stdout.includes(privateMarker) && !result.stderr.includes(privateMarker), 'must not log private input');
    assert(!result.stdout.includes(seed) && !result.stderr.includes(seed), 'must not log the signing seed');
    assert((await readFile(file, 'utf8')) === contents, 'invalid input must not be deleted');
  }
  assert.equal(state.requests.length, 0, 'validate all credentials before contacting the service');
});
