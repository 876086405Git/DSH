// Shared request-image bytes must not replace each occurrence's diagnostic name.
import assert from 'node:assert/strict';
import { createHash } from 'node:crypto';
import { mkdtemp, readFile, rm } from 'node:fs/promises';
import { createRequire } from 'node:module';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import test from 'node:test';
import { fileObject, httpFixture, load, replyJson, selectedPrefix }
  from './fixtures/deepseek-files-runtime.mjs';

const prefix = selectedPrefix();
const [{ Context }, { LocalAttachmentStore }, { admitEncodedImages },
  { DeepSeekAdapter, DeepSeekFileStore, DeepSeekUploadIndex, resolveAdapterOptions },
  { LlmError }, { DeepSeekLlmApiExtensionRegistry }] = await Promise.all([
  load(prefix, 'cordis'), load(prefix, 'dsh-attachment-local'), load(prefix, 'dsh-attachment'),
  load(prefix, 'dsh-llm-deepseek'), load(prefix, 'dsh-llm'),
  load(prefix, 'dsh-deepseek-llm-api-extensions'),
]);
const sharp = createRequire(join(prefix, 'package.json'))('sharp');
const png = await sharp({ create: { width: 2, height: 2, channels: 4,
  background: { r: 30, g: 60, b: 90, alpha: 0.5 } } }).png().toBuffer();
const digest = bytes => createHash('sha256').update(bytes).digest('hex');

for (const [label, names] of [
  ['different names for the same image', ['A.png', 'B.png']],
  ['same name repeated', ['A.png', 'A.png']],
  ['single named image', ['A.png']],
  ['unnamed first occurrence keeps its id fallback', [undefined, 'B.png']],
]) {
  test(`Messages rejection attributes ${label}`, { timeout: 10000 }, async t => {
    const home = await mkdtemp(join(tmpdir(), 'deepseek-image-diagnostic-'));
    const ctx = new Context();
    let http;
    t.after(async () => {
      try { await http?.close(); }
      finally {
        try { await ctx.fiber.dispose(); }
        finally { await rm(home, { recursive: true, force: true }); }
      }
    });
    await ctx.plugin(LocalAttachmentStore, { dshHome: home }).await();
    await ctx.plugin(DeepSeekLlmApiExtensionRegistry).await();
    const refs = await admitEncodedImages(ctx.attachments, names.map(name => ({
      data: png.toString('base64'), mediaType: 'image/png',
      ...(name === undefined ? {} : { name }),
    })));
    assert.equal(refs.length, names.length);
    assert.deepEqual(refs.map(ref => ref.name), names);
    assert.equal(new Set(refs.map(ref => ref.attachmentId)).size, 1);
    assert.deepEqual(Buffer.from((await ctx.attachments.readImage(refs[0])).data), png);

    let uploaded, body;
    http = await httpFixture(async (request, response) => {
      assert.equal(request.method, 'POST');
      if (request.url === '/v1/files') {
        const form = await new Response(request.body, {
          headers: { 'content-type': request.headers['content-type'] },
        }).formData();
        const file = form.get('file');
        assert.ok(file instanceof Blob);
        uploaded = Buffer.from(await file.arrayBuffer());
        assert.equal(file.type, 'image/png');
        const metadata = await sharp(uploaded).metadata();
        assert.equal(metadata.width, 2);
        assert.equal(metadata.height, 2);
        replyJson(response, { ...fileObject(uploaded.length), created_at: new Date().toISOString() });
      } else {
        assert.equal(request.url, '/v1/messages');
        body = JSON.parse(request.body.toString('utf8'));
        replyJson(response, { error: { type: 'invalid_request_error', message: 'unsupported image' } }, 400);
      }
    });
    const indexPath = join(home, 'files-v3.json');
    const files = new DeepSeekFileStore({ index: new DeepSeekUploadIndex(indexPath) });
    const connection = resolveAdapterOptions({ baseURL: http.url,
      models: [{ id: 'vision-fixture', inputModalities: ['text', 'image'] }] });
    const adapter = new DeepSeekAdapter({
      options: () => connection,
      resolveAttachments: () => ctx.attachments,
      resolveFiles: () => files,
      prepareExtensions: request => ctx.deepseekLlmApiExtensions.prepare(request),
      resolveAuth: async () => ({ headers: {} }),
      resolveUserId: () => 'image-diagnostic-fixture',
    });
    let failure;
    try {
      for await (const _ of adapter.stream({ provider: 'fixture', model: 'vision-fixture',
        messages: [{ role: 'user', content: refs.map(attachment => ({ type: 'image', attachment })) }],
      })) assert.fail('The Messages peer rejects before any model output');
    } catch (error) { failure = error; }

    assert.deepEqual(http.errors, []);
    assert.deepEqual(http.requests.map(request => request.url), ['/v1/files', '/v1/messages'],
      `${failure?.message}; ${failure?.cause?.message ?? ''}`);
    assert.ok(failure instanceof LlmError);
    assert.equal(failure.code, 'INVALID_REQUEST');
    assert.equal(failure.failure.message, failure.message);
    assert.equal(body.messages.length, 1);
    const content = body.messages[0].content;
    const descriptions = content.filter(block => block.type === 'text').map(block => block.text);
    const images = content.filter(block => block.type === 'image');
    assert.equal(descriptions.length, names.length);
    assert.deepEqual(images.map(block => block.source), names.map(() => ({ type: 'file', file_id: 'file-fixture' })));
    for (const [index, ref] of refs.entries()) {
      assert.ok(descriptions[index].includes(ref.name ?? ref.attachmentId));
    }
    const stored = JSON.parse(await readFile(indexPath, 'utf8'));
    assert.equal(stored.records.length, 1, 'one shared upload index entry');
    t.diagnostic(JSON.stringify({ names: refs.map(ref => ref.name ?? null),
      attachmentIds: refs.map(ref => ref.attachmentId), uploadedBytes: uploaded.length,
      uploadedSha256: digest(uploaded), descriptions, fileIds: images.map(block => block.source.file_id),
      failure: { code: failure.code, message: failure.message } }));
    const facts = refs.map((ref, index) => `"${ref.name ?? ref.attachmentId}" at message 1, image ${index + 1} (image/png, 8-bit sRGBA, 2x2)`);
    const common = 'The provider rejected bytes already normalized by the harness; PNG, JPEG, WebP, and GIF remain supported input formats.';
    const expected = refs.length === 1
      ? `DeepSeek rejected normalized image ${facts[0]}: unsupported image. ${common}`
      : `DeepSeek rejected a normalized request image: unsupported image. Candidate images: ${facts.join('; ')}. ${common}`;
    assert.equal(failure.message, expected);
  });
}
