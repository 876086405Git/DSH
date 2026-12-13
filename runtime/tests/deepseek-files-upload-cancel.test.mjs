import assert from 'node:assert/strict';
import { execFile } from 'node:child_process';
import { readFile } from 'node:fs/promises';
import { join } from 'node:path';
import { setImmediate as immediate } from 'node:timers/promises';
import { promisify } from 'node:util';
import { fileURLToPath } from 'node:url';
import test from 'node:test';
import { fileObject, httpFixture, load, nativeMultipart, normalizedMultipart,
  prepareImage, replyJson, selectedPrefix } from './fixtures/deepseek-files-runtime.mjs';

const prefix = selectedPrefix();
const api = await load(prefix, 'dsh-llm-deepseek');
const { attributionHeaders, LlmError } = await load(prefix, 'dsh-llm');
const child = fileURLToPath(new URL('./fixtures/deepseek-files-cancel-process.mjs', import.meta.url));
const execute = promisify(execFile);
const nativeNode = process.env.DSH_FILES_NATIVE_NODE ?? process.execPath;
const createdAt = Date.parse('2026-12-12T00:00:00Z') / 1000;
const inputOf = changes => ({ data: Uint8Array.of(0, 1, 2, 13, 10, 255),
  filename: '图片🙂.png', mediaType: 'image/png', expiresAfterSeconds: 3600, ...changes });

async function rejectedIdentity(promise, reason) {
  let caught = false;
  try { await promise; } catch (error) { caught = true; assert.equal(error, reason); }
  assert.ok(caught, 'operation must reject');
}

test('pre-aborted upload observes no input material, creates no body and calls no transport', async () => {
  for (const reason of [new Error('owned abort'), 'owned non-Error reason', null]) {
    const controller = new AbortController();
    controller.abort(reason);
    const counts = { material: 0, transport: 0 };
    const client = new api.DeepSeekFilesClient({ baseURL: 'http://preabort.invalid', headers: {},
      fetch: async () => { counts.transport++; throw reason; } });
    const original = inputOf();
    const input = { signal: controller.signal };
    for (const key of Object.keys(original)) Object.defineProperty(input, key, {
      get() { counts.material++; return original[key]; },
    });
    await rejectedIdentity(client.upload(input), reason);
    assert.deepEqual(counts, { material: 0, transport: 0 });
  }
});

test('pre-aborted Files list, retrieve and delete never enter their transport', async () => {
  for (const operation of ['list', 'retrieve', 'delete']) {
    const controller = new AbortController(), reason = new Error(`cancel ${operation}`);
    controller.abort(reason);
    let calls = 0;
    const client = new api.DeepSeekFilesClient({ baseURL: 'http://preabort.invalid', headers: {},
      fetch: async () => { calls++; throw reason; } });
    const result = operation === 'list' ? client.list({ signal: controller.signal })
      : client[operation]('owned-file', controller.signal);
    await rejectedIdentity(result, reason);
    assert.equal(calls, 0);
  }
});

for (const [label, changes] of [
  ['Chinese name and view offset', {}],
  ['quoted CRLF filename', { filename: '中文"line\r\nnext.png' }],
  ['lone UTF16 name', { filename: 'bad\ud800.png' }],
  ['empty filename parameter is omitted', { filename: '' }],
  ['Blob MIME case normalization', { mediaType: 'IMAGE/PNG' }],
  ['Blob invalid MIME fallback', { mediaType: 'image/png\r\nInjected: no' }],
  ['maximum lifetime and empty file', { data: new Uint8Array(), expiresAfterSeconds: 2592000 }],
]) {
  test(`real multipart preserves native fields, filename and bytes: ${label}`, async t => {
    const backing = Uint8Array.of(77, 88, 0, 1, 2, 13, 10, 255, 99);
    const input = inputOf({ data: backing.subarray(2, 8), ...changes });
    const reference = await nativeMultipart(input);
    const source = Buffer.from(input.data);
    const http = await httpFixture((request, response) => {
      assert.equal(request.url, '/v1/files');
      assert.equal(request.method, 'POST');
      assert.equal(normalizedMultipart(request.body, request.headers['content-type']),
        normalizedMultipart(reference.body, reference.contentType));
      replyJson(response, fileObject(source.length, 'provider-name.png'));
    });
    t.after(() => http.close());
    const client = new api.DeepSeekFilesClient({ baseURL: http.url, headers: {} });
    const result = await client.upload(input);
    assert.deepEqual(result, { id: 'file-fixture', bytes: source.length,
      filename: 'provider-name.png', createdAt, expiresAt: createdAt + input.expiresAfterSeconds });
    assert.deepEqual(Buffer.from(input.data), source);
    assert.equal(http.requests.length, 1);
    assert.deepEqual(http.errors, []);
  });
}

test('multipart boundary reaches final Headers while credential and fixed identity policy remain intact', async t => {
  let initObserved;
  const expectedAttribution = new Headers(attributionHeaders());
  const input = inputOf();
  const http = await httpFixture(async (request, response) => {
    assert.match(request.headers['content-type'], /^multipart\/form-data; boundary=[A-Za-z0-9-]+$/);
    assert.equal(request.headers.authorization, 'Bearer synthetic-only');
    assert.equal(request.headers['x-fixture-client'], 'owned-client');
    assert.equal(request.headers['anthropic-version'], '2023-06-01');
    assert.equal(request.headers['anthropic-beta'], 'files-api-2025-04-14');
    for (const [name, value] of expectedAttribution) assert.equal(request.headers[name], value);
    const form = await new Response(request.body, { headers: { 'content-type': request.headers['content-type'] } }).formData();
    assert.equal(form.get('expires_after[anchor]'), 'created_at');
    assert.equal(form.get('expires_after[seconds]'), '3600');
    assert.deepEqual(Buffer.from(await form.get('file').arrayBuffer()), Buffer.from(input.data));
    replyJson(response, fileObject(input.data.length));
  });
  t.after(() => http.close());
  const controller = new AbortController();
  const client = new api.DeepSeekFilesClient({ baseURL: `${http.url}/v1/`,
    headers: { authorization: 'Bearer synthetic-only', 'x-fixture-client': 'owned-client',
      'content-type': 'application/json', 'anthropic-version': 'old', 'anthropic-beta': 'old' },
    fetch(url, init) { initObserved = init; return globalThis.fetch(url, init); } });
  await client.upload({ ...input, signal: controller.signal });
  assert.equal(initObserved.redirect, 'error');
  assert.equal(initObserved.signal, controller.signal);
  assert.ok(initObserved.body instanceof Uint8Array, 'transport receives owned bytes, not an async FormData pump');
  assert.equal(http.requests.length, 1);
  assert.deepEqual(http.errors, []);
});

test('the owned upload bytes keep a snapshot after the caller mutates its source', async t => {
  const data = Uint8Array.of(1, 2, 3, 4), original = Buffer.from(data);
  const http = await httpFixture(async (request, response) => {
    const form = await new Response(request.body, { headers: { 'content-type': request.headers['content-type'] } }).formData();
    assert.deepEqual(Buffer.from(await form.get('file').arrayBuffer()), original);
    replyJson(response, fileObject(4));
  });
  t.after(() => http.close());
  const client = new api.DeepSeekFilesClient({ baseURL: http.url, headers: {},
    fetch(url, init) { data.fill(9); return globalThis.fetch(url, init); } });
  await client.upload(inputOf({ data }));
  assert.deepEqual(data, Uint8Array.of(9, 9, 9, 9));
  assert.deepEqual(http.errors, []);
});

test('oversize and invalid lifetimes reject before transport with the existing request diagnosis', async () => {
  let calls = 0;
  const client = new api.DeepSeekFilesClient({ baseURL: 'http://limits.invalid', headers: {},
    fetch: async () => { calls++; throw new Error('unexpected request'); } });
  const oversized = new Uint8Array(api.MAX_FILE_UPLOAD_BYTES + 1);
  await assert.rejects(client.upload(inputOf({ data: oversized })), error =>
    error instanceof LlmError && error.code === 'INVALID_REQUEST' && /128 MiB/.test(error.message));
  for (const seconds of [0, 3599, 2592001, 3600.5, NaN, Infinity]) {
    await assert.rejects(client.upload(inputOf({ expiresAfterSeconds: seconds })), error =>
      error instanceof LlmError && error.code === 'INVALID_REQUEST' && /3600 and 2592000/.test(error.message));
  }
  assert.equal(calls, 0);
});

test('transport cancellation preserves the exact signal and reason; ordinary transport errors keep their wrapper', async () => {
  const controller = new AbortController(), reason = new Error('owned in-flight abort');
  const entered = Promise.withResolvers();
  const client = new api.DeepSeekFilesClient({ baseURL: 'http://transport.invalid', headers: {},
    fetch: async (_url, init) => {
      assert.equal(init.signal, controller.signal);
      entered.resolve();
      return new Promise((_resolve, reject) => init.signal.addEventListener('abort',
        () => reject(init.signal.reason), { once: true }));
    } });
  const pending = client.upload(inputOf({ signal: controller.signal }));
  await entered.promise;
  controller.abort(reason);
  await rejectedIdentity(pending, reason);
  const failure = new Error('owned network failure');
  const failedClient = new api.DeepSeekFilesClient({ baseURL: 'http://transport.invalid', headers: {},
    fetch: async () => { throw failure; } });
  await assert.rejects(failedClient.upload(inputOf()), error => error instanceof LlmError
    && error.code === 'TRANSPORT' && error.cause === failure);
});

test('redirect:error refuses a real second origin before its credential-bearing request', async t => {
  const destination = await httpFixture((_request, response) => replyJson(response, fileObject(6)));
  const source = await httpFixture((_request, response) => {
    response.writeHead(307, { location: `${destination.url}/files` }); response.end();
  });
  t.after(async () => { await source.close(); await destination.close(); });
  const client = new api.DeepSeekFilesClient({ baseURL: source.url,
    headers: { authorization: 'Bearer synthetic-only' } });
  await assert.rejects(client.upload(inputOf()), error => error instanceof LlmError && error.code === 'TRANSPORT');
  assert.equal(source.requests.length, 1);
  assert.equal(destination.requests.length, 0);
});

for (const mode of ['pre-aborted', 'immediate', 'microtask', 'first-chunk', 'store-microtask', 'adapter-microtask']) {
  test(`native cancellation has no detached rejection in an unobserved process: ${mode}`, async t => {
    const { stdout, stderr } = await execute(nativeNode, [child, prefix, mode], { timeout: 15000 });
    assert.equal(stderr, '');
    const result = JSON.parse(stdout.trim());
    assert.equal(result.sameReason, true);
    if (mode === 'pre-aborted') assert.equal(result.transportCalls, 0);
    if (mode === 'store-microtask' || mode === 'adapter-microtask') assert.equal(result.indexUntouched, true);
    t.diagnostic(JSON.stringify(result));
  });
}

test('cancelling during actual attachment preparation starts neither auth nor Files transport', async t => {
  const image = await prepareImage(prefix, false);
  const entered = Promise.withResolvers(), release = Promise.withResolvers();
  const controller = new AbortController(), reason = new Error('owned prepare abort');
  const counts = { read: 0, auth: 0, transport: 0 };
  const readImage = image.ctx.attachments.readImage.bind(image.ctx.attachments);
  t.mock.method(image.ctx.attachments, 'readImage', async (...args) => {
    const value = await readImage(...args);
    counts.read++;
    entered.resolve();
    await release.promise;
    return value;
  });
  const connection = api.resolveAdapterOptions({ baseURL: 'http://prepare.invalid',
    models: [{ id: 'vision-fixture', inputModalities: ['text', 'image'] }], streamIdleTimeoutMs: 5000 });
  const store = new api.DeepSeekFileStore({ index: new api.DeepSeekUploadIndex(join(image.root, 'files-index.json')),
    fetch: async () => { counts.transport++; throw new Error('unexpected Files request'); } });
  const adapter = new api.DeepSeekAdapter({ options: () => connection,
    resolveAttachments: () => image.ctx.attachments, resolveFiles: () => store,
    resolveAuth: async () => { counts.auth++; throw new Error('unexpected auth'); } });
  try {
    const pending = adapter.stream({ provider: 'fixture', model: 'vision-fixture',
      messages: [{ role: 'user', content: [{ type: 'image', attachment: image.attachment }] }],
      signal: controller.signal }).next();
    await entered.promise;
    controller.abort(reason);
    release.resolve();
    await assert.rejects(pending, error => error.code === 'ABORTED' && error.cause === reason);
    await immediate();
    assert.deepEqual(counts, { read: 1, auth: 0, transport: 0 });
  } finally { release.resolve(); await image.close(); }
});

test('one cancelled waiter leaves the other real upload and durable file index intact', async () => {
  const image = await prepareImage(prefix);
  const entered = Promise.withResolvers(), release = Promise.withResolvers();
  const http = await httpFixture(async (_request, response) => {
    entered.resolve(); await release.promise;
    replyJson(response, fileObject(image.version.data.byteLength));
  });
  const first = new AbortController(), second = new AbortController();
  const reason = new Error('only first waiter cancelled');
  const indexPath = join(image.root, 'files-index.json');
  let sharedSignal, requests = 0;
  const store = new api.DeepSeekFileStore({ index: new api.DeepSeekUploadIndex(indexPath),
    now: () => createdAt * 1000 + 1000,
    fetch(url, init) { requests++; sharedSignal = init.signal; return globalThis.fetch(url, init); } });
  const connection = { baseURL: http.url, headers: { authorization: 'Bearer synthetic-only' } };
  const policy = api.resolveAdapterOptions({ baseURL: http.url }).filePolicy;
  try {
    const one = store.ensureUploaded(image.version, connection, policy, first.signal);
    await entered.promise;
    const two = store.ensureUploaded(image.version, connection, policy, second.signal);
    const deadline = Date.now() + 5000;
    while ([...store.inflight.values()][0]?.waiters !== 2) {
      assert.ok(Date.now() < deadline, 'second waiter must join the real shared operation');
      await immediate();
    }
    first.abort(reason);
    await rejectedIdentity(one, reason);
    assert.equal(sharedSignal.aborted, false);
    release.resolve();
    const result = await two;
    assert.equal(result.record.fileId, 'file-fixture');
    assert.equal(result.uploaded, true);
    assert.equal(requests, 1);
    assert.equal(http.requests.length, 1);
    const saved = JSON.parse(await readFile(indexPath, 'utf8'));
    assert.equal(saved.records.length, 1);
    assert.equal(saved.records[0].fileId, 'file-fixture');
    assert.equal(saved.records[0].variantId, image.version.variantId);
    assert.deepEqual(http.errors, []);
  } finally { release.resolve(); await http.close(); await image.close(); }
});
