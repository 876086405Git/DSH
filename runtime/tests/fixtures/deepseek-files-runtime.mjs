import assert from 'node:assert/strict';
import { createServer } from 'node:http';
import { createRequire } from 'node:module';
import { mkdtemp, rm } from 'node:fs/promises';
import { tmpdir } from 'node:os';
import { join, resolve } from 'node:path';
import { pathToFileURL } from 'node:url';

export const selectedPrefix = () => {
  const value = process.env.DSH_TEST_PREFIX ?? process.env.DSH_PREFIX;
  assert.ok(value, 'Set DSH_PREFIX to an isolated actual runtime prefix');
  return resolve(value);
};
export const load = (prefix, name) => import(pathToFileURL(join(prefix,
  'node_modules/@deepseek-ai', name, 'lib/index.js')));
export const fileObject = (bytes, filename = 'fixture.png') => ({
  id: 'file-fixture', type: 'file', mime_type: 'image/png', size_bytes: bytes,
  filename, created_at: '2026-12-12T00:00:00Z',
});
export const replyJson = (response, value, status = 200) => {
  response.writeHead(status, { 'content-type': 'application/json' });
  response.end(JSON.stringify(value));
};
export async function httpFixture(handler) {
  const requests = [];
  const errors = [];
  const server = createServer(async (request, response) => {
    try {
      const chunks = [];
      for await (const chunk of request) chunks.push(chunk);
      const item = { url: request.url, method: request.method,
        headers: request.headers, body: Buffer.concat(chunks) };
      requests.push(item);
      await handler(item, response, requests.length);
    } catch (error) {
      errors.push(error);
      response.destroy();
    }
  });
  await new Promise(resolve => server.listen(0, '127.0.0.1', resolve));
  return {
    url: `http://127.0.0.1:${server.address().port}`,
    requests,
    errors,
    async close() {
      server.closeAllConnections();
      await new Promise(resolve => server.close(resolve));
    },
  };
}
export async function nativeMultipart(input) {
  const form = new FormData();
  form.set('expires_after[anchor]', 'created_at');
  form.set('expires_after[seconds]', String(input.expiresAfterSeconds));
  form.set('file', new Blob([Uint8Array.from(input.data).buffer], { type: input.mediaType }), input.filename);
  // Independent platform wire reference, never a replacement for the product client.
  const request = new Request('http://multipart-reference.invalid', { method: 'POST', body: form });
  return { contentType: request.headers.get('content-type'),
    body: Buffer.from(await request.arrayBuffer()) };
}
export function normalizedMultipart(body, contentType) {
  const match = /^multipart\/form-data; boundary=([A-Za-z0-9-]+)$/.exec(contentType);
  assert.ok(match, 'one explicit multipart boundary');
  return body.toString('latin1').replaceAll(match[1], 'BOUNDARY');
}
export async function prepareImage(prefix, prepareVersion = true) {
  const [{ Context }, { LocalAttachmentStore }, { resolveRequestImageTarget }] = await Promise.all([
    load(prefix, 'cordis'), load(prefix, 'dsh-attachment-local'), load(prefix, 'dsh-llm-deepseek'),
  ]);
  const root = await mkdtemp(join(tmpdir(), 'deepseek-files-image-'));
  const ctx = new Context();
  try {
    await ctx.plugin(LocalAttachmentStore, { dshHome: root }).await();
    const sharp = createRequire(join(prefix, 'package.json'))('sharp');
    const png = await sharp({ create: { width: 2, height: 2, channels: 4,
      background: { r: 30, g: 60, b: 90, alpha: 0.5 } } }).png().toBuffer();
    const attachment = await ctx.attachments.saveImage({ data: png, mediaType: 'image/png', name: '图片🙂.png' });
    const version = prepareVersion ? await ctx.attachments.readImageRequest(attachment,
      resolveRequestImageTarget({ id: 'vision-fixture' }, attachment), new AbortController().signal) : undefined;
    return { ctx, root, attachment, version, async close() {
      try { await ctx.fiber.dispose(); } finally { await rm(root, { recursive: true, force: true }); }
    } };
  } catch (error) {
    await ctx.fiber.dispose();
    await rm(root, { recursive: true, force: true });
    throw error;
  }
}
