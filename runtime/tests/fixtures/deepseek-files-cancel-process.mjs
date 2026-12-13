// Real native fetch in a child with no unhandled-rejection listener.
import assert from 'node:assert/strict';
import { createServer } from 'node:http';
import { access } from 'node:fs/promises';
import { setTimeout as delay } from 'node:timers/promises';
import { join, resolve } from 'node:path';
import { fileObject, load, prepareImage, replyJson } from './deepseek-files-runtime.mjs';

const [prefixArg, mode] = process.argv.slice(2);
const prefix = resolve(prefixArg);
const api = await load(prefix, 'dsh-llm-deepseek');
const controller = new AbortController();
const reason = new Error('owned-files-cancel');
const metrics = { requests: 0, transportCalls: 0, received: 0 };
const server = createServer(async (request, response) => {
  metrics.requests++;
  try {
    for await (const chunk of request) {
      metrics.received += chunk.length;
      if (mode === 'first-chunk') controller.abort(reason);
    }
    replyJson(response, fileObject(65536));
  } catch {
    response.destroy();
  }
});
await new Promise(resolve => server.listen(0, '127.0.0.1', resolve));
let image;
let transportSignal;
try {
  const baseURL = `http://127.0.0.1:${server.address().port}/v1`;
  const headers = { authorization: 'Bearer synthetic-only' };
  function nativeFetch(url, init) {
    metrics.transportCalls++;
    transportSignal = init.signal;
    assert.equal(init.signal.aborted, mode === 'pre-aborted');
    const result = globalThis.fetch(url, init);
    if (mode === 'store-microtask' || mode === 'adapter-microtask') {
      queueMicrotask(() => controller.abort(reason));
    }
    return result;
  }
  let pending;
  let indexPath;
  if (mode === 'store-microtask' || mode === 'adapter-microtask') {
    image = await prepareImage(prefix);
    indexPath = join(image.root, 'files-index.json');
    const store = new api.DeepSeekFileStore({ index: new api.DeepSeekUploadIndex(indexPath), fetch: nativeFetch });
    const connection = api.resolveAdapterOptions({ baseURL,
      models: [{ id: 'vision-fixture', inputModalities: ['text', 'image'] }],
      streamIdleTimeoutMs: 5000 });
    if (mode === 'store-microtask') {
      pending = store.ensureUploaded(image.version, { baseURL, headers }, connection.filePolicy, controller.signal);
    } else {
      const adapter = new api.DeepSeekAdapter({ options: () => connection,
        resolveAttachments: () => image.ctx.attachments,
        resolveFiles: () => store,
        resolveAuth: async () => ({ headers }),
        resolveUserId: () => 'synthetic-fixture-user',
      });
      pending = adapter.stream({ provider: 'fixture', model: 'vision-fixture',
        messages: [{ role: 'user', content: [{ type: 'image', attachment: image.attachment }] }],
        signal: controller.signal }).next();
    }
  } else {
    const client = new api.DeepSeekFilesClient({ baseURL, headers, fetch: nativeFetch });
    if (mode === 'pre-aborted') controller.abort(reason);
    pending = client.upload({ data: Buffer.alloc(65536, 97), filename: 'fixture.png',
      mediaType: 'image/png', expiresAfterSeconds: 3600, signal: controller.signal });
    if (mode === 'immediate') controller.abort(reason);
    if (mode === 'microtask') queueMicrotask(() => controller.abort(reason));
  }
  await assert.rejects(pending, error => mode === 'adapter-microtask'
    ? error.code === 'ABORTED' && error.cause === reason
    : error === reason);
  // A rejected native body pump must remain observable as a process failure.
  await delay(30);
  if (transportSignal) {
    assert.equal(transportSignal.aborted, true);
    assert.equal(transportSignal.reason, reason);
  }
  if (mode === 'first-chunk') {
    assert.equal(metrics.requests, 1);
    assert.ok(metrics.received > 0);
  } else {
    assert.equal(metrics.requests, 0);
  }
  if (indexPath) await assert.rejects(access(indexPath), { code: 'ENOENT' });
  console.log(JSON.stringify({ mode, node: process.version, undici: process.versions.undici,
    sameReason: true, indexUntouched: indexPath !== undefined, ...metrics }));
} finally {
  server.closeAllConnections();
  await new Promise(resolve => server.close(resolve));
  await image?.close();
}
