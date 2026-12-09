import { afterEach, beforeEach, expect, it, vi } from 'vitest';
import worker from '../src/index';
import { blobKey } from '../src/workshop-common';
import { STATE_KEY } from '../src/workshop-state';
import { makeCtx, makeEnv } from './fakes';
import { PetBucket } from './pet-market-fakes';
import { BASE_META, largeCompanion, metaFor, pet, png, zip } from './workshop-fixtures';

const API = '/api/workshop/v1', ADMIN = API + '/admin';
const USERS: Record<string, { id: number; login: string }> = {
  token_alice: { id: 42, login: 'Alice fixture' }, token_bob: { id: 7, login: 'Bob fixture' },
};
beforeEach(() => vi.spyOn(globalThis, 'fetch').mockImplementation(async (input, init) => {
  if (!input) return new Response(JSON.stringify(USERS.token_alice!)); // vitest cleanup may probe fetch without an input
  const request = input instanceof Request ? input : new Request(typeof input === 'string' ? input : String(input), init);
  const token = (request.headers.get('Authorization') || '').replace('Bearer ', '');
  return new Response(JSON.stringify(USERS[token] ?? USERS.token_alice!));
}));
afterEach(() => vi.restoreAllMocks());
function setup() {
  const bucket = new PetBucket(), bindings = makeEnv({ BUCKET: bucket as unknown as R2Bucket }); let serial = 0;
  const call = (path: string, method = 'GET', body?: object | Uint8Array, authenticated = true, token = 'token_alice') =>
    worker.fetch(new Request('https://example.org' + path, {
      method, headers: { Authorization: 'Bearer ' + token, 'X-Workshop-Account-Origin': 'https://github.com',
        ...(authenticated ? { 'X-Admin-Key': bindings.env.ADMIN_KEY! } : {}),
        ...(body ? { 'Content-Type': body instanceof Uint8Array ? 'application/zip' : 'application/json' } : {}) },
      ...(body ? { body: body instanceof Uint8Array ? body : JSON.stringify(body) } : {}),
    }), bindings.env, makeCtx().ctx);
  const create = async (bytes = pet(), overrides: Record<string, unknown> = {}, token = 'token_alice') => {
    const meta = metaFor(bytes, overrides as never);
    const made = await call(API + '/submissions', 'POST', { ...meta, requestId: 'rework_fixture_request_' + (++serial) }, true, token);
    expect(made.status).toBe(201);
    const { submission } = await made.json() as any;
    const upload = await call(API + '/submissions/' + submission.submissionId + '/archive', 'PUT', bytes, true, token);
    expect(upload.status).toBe(200);
    return { sid: submission.submissionId as string, meta, bytes };
  };
  const review = (sid: string, decision = 'approve', reason = 'Synthetic moderation reason') =>
    call(ADMIN + '/submissions/' + sid + '/review', 'POST', { decision, reason });
  const rework = (sid: string, body: Record<string, unknown>) => call(ADMIN + '/submissions/' + sid + '/rework', 'POST', body);
  const publish = async (bytes = pet(), overrides: Record<string, unknown> = {}) => {
    const item = await create(bytes, overrides); expect((await review(item.sid)).status).toBe(200); return item;
  };
  const state = () => JSON.parse(new TextDecoder().decode(bucket.objects.get(STATE_KEY)!.bytes));
  const catalog = async () => (await worker.fetch(new Request('https://example.org/market/workshop.json'), bindings.env, makeCtx().ctx)).json() as any;
  return { ...bindings, bucket, call, create, review, rework, publish, state, catalog };
}
it('authenticates the rework path before reading state or archives', async () => {
  const f = setup();
  const response = await f.call(ADMIN + '/submissions/' + '1'.repeat(32) + '/rework', 'POST', { reason: 'x' }, false);
  expect(response.status).toBe(401); expect(await response.json()).toEqual({ error: 'workshop_admin_auth_required' });
  expect(f.bucket.gets).toEqual([]); expect(f.bucket.writes).toEqual([]);
});
it('republishes a stuck pending submission under a new version and keeps the author', async () => {
  const f = setup();
  const item = await f.create(pet(), { previewSource: 'pet-idle' });
  const before = f.state().submissions.find((s: any) => s.submissionId === item.sid);
  expect(before.status).toBe('pending'); expect(before.preview).toBeTruthy();
  const response = await f.rework(item.sid, { version: '1.0.1', reason: '管理员修正：1.0.0 已撤回，改为 1.0.1' });
  expect(response.status).toBe(200);
  const { submission } = await response.json() as any;
  expect(submission.status).toBe('approved');
  expect(submission.metadata).toMatchObject({ id: 'sample', version: '1.0.1', sha256: item.meta.sha256, size: item.meta.size });
  expect(submission.owner).toMatchObject({ accountId: 42, username: 'Alice fixture' });
  expect(submission.preview.path).toContain('/1.0.1/' + item.meta.sha256 + '/preview/');
  const state = f.state();
  expect(state.submissions.find((s: any) => s.submissionId === item.sid).status).toBe('withdrawn');
  expect(state.current).toEqual([submission.submissionId]);
  expect(state.releases).toHaveLength(1);
  expect(state.releases[0]).toMatchObject({ kind: 'pet', id: 'sample', version: '1.0.1', owner: { accountId: 42 } });
  expect(state.audit.filter((e: any) => e.submissionId === submission.submissionId).map((e: any) => e.action)).toEqual(['create', 'submit', 'approve']);
  expect(state.withdrawn).toEqual([]);
  const catalog = await f.catalog();
  expect(catalog.entries).toHaveLength(1);
  expect(catalog.entries[0]).toMatchObject({ id: 'sample', version: '1.0.1', preview: { width: 1, height: 1 } });
});
it('keeps the author bound and refuses moving a row to another work id', async () => {
  const f = setup();
  await f.publish();
  const other = await f.create(pet(), {}, 'token_bob');
  const blocked = await f.rework(other.sid, { version: '2.0.0', reason: 'same id under another author' });
  expect(blocked.status).toBe(409); expect(await blocked.json()).toEqual({ error: 'workshop_owner_conflict' });
  // The archive binds its own work id; an id change needs the author to repack.
  const moved = await f.rework(other.sid, { id: 'sample-bob', version: '1.0.0', reason: '新作品标识' });
  expect(moved.status).toBe(400); expect(await moved.json()).toEqual({ error: 'workshop_bad_request' });
  expect(f.state().submissions.find((s: any) => s.submissionId === other.sid).status).toBe('pending');
});
it('refuses to restore a withdrawn version but accepts the next one', async () => {
  const f = setup();
  const item = await f.publish();
  const replaced = await f.rework(item.sid, { reason: 'same version, same archive' });
  expect(replaced.status).toBe(200);
  const withdrawn = await f.call(ADMIN + '/releases/withdraw', 'POST', { kind: 'pet', id: 'sample', version: '1.0.0', reason: 'Synthetic withdrawal' });
  expect(withdrawn.status).toBe(200);
  const blocked = await f.rework(item.sid, { reason: 'restore a withdrawn version' });
  expect(blocked.status).toBe(409); expect(await blocked.json()).toEqual({ error: 'workshop_version_withdrawn' });
  expect((await f.rework(item.sid, { version: '1.0.1', reason: 'next version' })).status).toBe(200);
});
it('registers an explicitly supplied PNG preview and rejects malformed ones', async () => {
  const f = setup();
  const item = await f.create();
  expect(f.state().submissions.find((s: any) => s.submissionId === item.sid).preview).toBeUndefined();
  const image = png(2, 2);
  const response = await f.rework(item.sid, { version: '1.0.1', preview: image.toString('base64'), reason: '补上预览图' });
  expect(response.status).toBe(200);
  const { submission } = await response.json() as any;
  expect(submission.preview).toMatchObject({ width: 2, height: 2, size: image.length });
  const served = await f.call(ADMIN + '/submissions/' + submission.submissionId + '/public-preview');
  expect(served.status).toBe(200); expect(Buffer.from(await served.arrayBuffer())).toEqual(image);
  const bad = await f.rework(item.sid, { version: '1.0.2', preview: 'not-base64!', reason: '坏预览' });
  expect(bad.status).toBe(400); expect(await bad.json()).toEqual({ error: 'workshop_bad_preview' });
  // A 20 KB body exceeds the 16 KiB default JSON cap; the bytes reach the PNG
  // check instead of being rejected as an oversized body.
  const oversize = await f.rework(item.sid, { version: '1.0.3', preview: 'A'.repeat(20_000), reason: '大预览' });
  expect(oversize.status).toBe(400); expect(await oversize.json()).toEqual({ error: 'workshop_png_header' });
});
it('only repairs uploaded records and validates the replacement metadata', async () => {
  const f = setup();
  const meta = metaFor(pet());
  const made = await f.call(API + '/submissions', 'POST', { ...meta, requestId: 'rework_draft_fixture_1' });
  expect(made.status).toBe(201);
  const draft = (await made.json() as any).submission.submissionId as string;
  expect((await f.rework(draft, { reason: 'nothing uploaded yet' })).status).toBe(409);
  const item = await f.create();
  expect((await f.rework(item.sid, { reason: '' })).status).toBe(400);
  expect((await f.rework(item.sid, { version: 'not a version', reason: 'bad version' })).status).toBe(400);
  expect((await f.rework(item.sid, { id: 'Bad Id', reason: 'bad id' })).status).toBe(400);
  expect((await f.rework(item.sid, { version: '1.0.1', reason: 'ok' })).status).toBe(200);
});
it.each(['inspection', 'rework'] as const)('shares the large-archive lease while %s is reading', async holder => {
  const f = setup(), bytes = largeCompanion(1, 2048);
  expect(bytes.length).toBeGreaterThan(16 * 1024 * 1024);
  const item = await f.create(bytes, { kind: 'companion' }), key = blobKey(item.meta.sha256);
  const run = (operation: 'inspection' | 'rework') => operation === 'inspection'
    ? f.call(ADMIN + '/submissions/' + item.sid)
    : f.rework(item.sid, { version: '1.0.1', reason: 'Synthetic lease check' });
  const competitor = holder === 'inspection' ? 'rework' : 'inspection';
  let unblock!: () => void, entered!: () => void, blobGets = 0;
  const gate = new Promise<void>(resolve => { unblock = resolve; }), started = new Promise<void>(resolve => { entered = resolve; });
  const get = f.bucket.get.bind(f.bucket);
  const spy = vi.spyOn(f.bucket, 'get').mockImplementation(async (path, options) => {
    if (path === key && ++blobGets === 1) { entered(); await gate; }
    return get(path, options);
  });
  try {
    const pending = run(holder);
    try {
      await Promise.race([started, pending.then(response => { throw new Error(`Holder returned ${response.status} before reaching the archive`); })]);
      const response = await run(competitor);
      expect(response.status).toBe(429); expect(await response.json()).toEqual({ error: 'workshop_rate_limited' });
      expect(response.headers.get('Retry-After')).toBe('60'); expect(blobGets).toBe(1);
    } finally {
      unblock();
      const response = await pending;
      expect(response.status).toBe(200); await response.arrayBuffer();
    }
    const retry = await run(competitor);
    expect(retry.status).toBe(200); await retry.arrayBuffer(); expect(blobGets).toBe(2);
  } finally { spy.mockRestore(); }
});
it('releases the large-archive lease after rejecting an explicit PNG', async () => {
  const f = setup(), bytes = largeCompanion(1, 2048);
  expect(bytes.length).toBeGreaterThan(16 * 1024 * 1024);
  const item = await f.create(bytes, { kind: 'companion' }), key = blobKey(item.meta.sha256);
  const blobGets = () => f.bucket.gets.filter(read => read.key === key).length, before = blobGets();
  const invalid = Buffer.from(png()); invalid[0] = 0;
  const rejected = await f.rework(item.sid, { version: '1.0.1', preview: invalid.toString('base64'), reason: 'Synthetic invalid PNG' });
  expect(rejected.status).toBe(400); expect(await rejected.json()).toEqual({ error: 'workshop_png_header' });
  expect(blobGets()).toBe(before + 1);
  const inspection = await f.call(ADMIN + '/submissions/' + item.sid);
  expect(inspection.status).toBe(200); expect((await inspection.json() as any).inspection.status).toBe('valid');
  expect(blobGets()).toBe(before + 2);
});

const themeJson = Buffer.from(JSON.stringify({ schema: 1, id: BASE_META.id, name: 'Synthetic theme',
  author: BASE_META.author, license: BASE_META.license, source: BASE_META.source }));
it('repairs a theme with an explicit PNG outside the archive', async () => {
  const f = setup(), bytes = zip([['theme.json', themeJson]]), item = await f.create(bytes, { kind: 'theme' });
  expect(f.state().submissions.find((s: any) => s.submissionId === item.sid).preview).toBeUndefined();
  const image = png(2, 2), response = await f.rework(item.sid, {
    version: '1.0.1', preview: image.toString('base64'), reason: 'Add the missing theme preview',
  });
  const payload = await response.json() as any;
  expect(response.status, JSON.stringify(payload)).toBe(200);
  const { submission } = payload;
  expect(submission.status).toBe('approved');
  expect(submission.owner).toMatchObject({ accountId: 42, username: 'Alice fixture' });
  expect(submission.metadata).toMatchObject({ kind: 'theme', previewSource: 'theme-preview', sha256: item.meta.sha256, size: bytes.length });
  expect(submission.preview).toMatchObject({ width: 2, height: 2, size: image.length });
  const detail = await f.call(ADMIN + '/submissions/' + submission.submissionId);
  expect(detail.status).toBe(200);
  const { inspection } = await detail.json() as any;
  expect(inspection.status).toBe('valid');
  expect(inspection.summary).toMatchObject({ files: 1, expandedBytes: themeJson.length });
  expect(inspection.files.map((file: any) => file.path)).toEqual(['theme.json']);
  const served = await f.call(submission.preview.path);
  expect(served.status).toBe(200); expect(Buffer.from(await served.arrayBuffer())).toEqual(image);
  expect((await f.catalog()).entries[0].preview).toEqual(submission.preview);
  const before = f.state();
  const missing = await f.rework(submission.submissionId, { version: '1.0.2', reason: 'Derive from the original archive' });
  expect(missing.status).toBe(400); expect(await missing.json()).toEqual({ error: 'workshop_preview_missing' });
  expect(f.state()).toEqual(before);
  const again = await f.rework(submission.submissionId, { version: '1.0.2', preview: image.toString('base64'), reason: 'Supply the preview again' });
  expect(again.status).toBe(200);
  expect((await again.json() as any).submission.preview).toMatchObject({ width: 2, height: 2, size: image.length });
});
it.each(['missing', 'invalid'] as const)('rejects a %s declared archive preview on a theme upload', async problem => {
  const f = setup(), image = png(2, 2); image[0] = 0;
  const members: [string, Uint8Array][] = [['theme.json', themeJson]];
  if (problem === 'invalid') members.push(['preview.png', image]);
  const bytes = zip(members), meta = metaFor(bytes, { kind: 'theme', previewSource: 'theme-preview' });
  const made = await f.call(API + '/submissions', 'POST', { ...meta, requestId: 'theme_preview_' + problem + '_request' });
  expect(made.status).toBe(201);
  const sid = (await made.json() as any).submission.submissionId;
  const upload = await f.call(API + '/submissions/' + sid + '/archive', 'PUT', bytes);
  expect(upload.status).toBe(400);
  expect(await upload.json()).toEqual({ error: problem === 'missing' ? 'workshop_preview_missing' : 'workshop_png_header' });
  expect(f.state().submissions[0].status).toBe('draft');
  expect(f.state().submissions[0].preview).toBeUndefined();
});
