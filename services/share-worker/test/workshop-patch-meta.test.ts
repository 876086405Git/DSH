// Controlled Workshop categories, catalog timestamps (publishedAt/updatedAt),
// and atomic batch admin metadata patch endpoint (/admin/submissions/patch-meta).
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';
import worker from '../src/index';
import { CATEGORIES, metadata, validMeta } from '../src/workshop-common';
import { STATE_KEY } from '../src/workshop-state';
import { makeCtx, makeEnv } from './fakes';
import { PetBucket } from './pet-market-fakes';
import { companion, metaFor, pet } from './workshop-fixtures';

const API = '/api/workshop/v1';
const ADMIN = `${API}/admin`;

beforeEach(() => {
  vi.spyOn(globalThis, 'fetch').mockImplementation(async () => Response.json({ id: 42, login: 'alice' }));
});
afterEach(() => vi.restoreAllMocks());

function setup() {
  const bucket = new PetBucket();
  const bindings = makeEnv({ BUCKET: bucket as unknown as R2Bucket });
  let serial = 0;

  const call = (path: string, method = 'GET', body?: object | Uint8Array, admin = true) =>
    worker.fetch(
      new Request(`https://example.org${path}`, {
        method,
        headers: {
          Authorization: 'Bearer synthetic_token',
          'X-Workshop-Account-Origin': 'https://github.com',
          ...(admin ? { 'X-Admin-Key': bindings.env.ADMIN_KEY! } : {}),
          ...(body ? { 'Content-Type': body instanceof Uint8Array ? 'application/zip' : 'application/json' } : {}),
        },
        ...(body ? { body: body instanceof Uint8Array ? body : JSON.stringify(body) } : {}),
      }),
      bindings.env,
      makeCtx().ctx,
    );

  const publish = async (bytes = pet(), overrides: Record<string, unknown> = {}) => {
    const meta = metaFor(bytes, overrides as never);
    const created = await call(`${API}/submissions`, 'POST', { ...meta, requestId: `patch_meta_req_${++serial}` }, false);
    expect(created.status).toBe(201);
    const { submission } = (await created.json()) as { submission: { submissionId: string } };
    const uploaded = await call(`${API}/submissions/${submission.submissionId}/archive`, 'PUT', bytes, false);
    expect(uploaded.status).toBe(200);
    const approved = await call(`${ADMIN}/submissions/${submission.submissionId}/review`, 'POST', {
      decision: 'approve',
      reason: 'Approve fixture',
    });
    expect(approved.status).toBe(200);
    return { sid: submission.submissionId, meta };
  };

  const state = () => JSON.parse(new TextDecoder().decode(bucket.objects.get(STATE_KEY)!.bytes));
  const catalog = async () =>
    (await worker.fetch(new Request('https://example.org/market/workshop.json'), bindings.env, makeCtx().ctx)).json() as any;

  return { ...bindings, bucket, call, publish, state, catalog };
}

describe('Workshop controlled category validation', () => {
  const basePet = {
    kind: 'pet', id: 'sample', version: '1.0.0', minApp: '1.0.0',
    title: { zh: '示例', en: 'Sample' }, author: 'Author', license: 'CC0-1.0',
    source: 'https://source.example/sample', sha256: 'a'.repeat(64), size: 1, rightsConfirmed: true,
  };

  it('accepts valid per-kind categories, omits empty string, and rejects cross-kind or unknown values', () => {
    expect(metadata({ ...basePet, category: '' })).toEqual(basePet);
    for (const cat of CATEGORIES.pet) {
      expect(validMeta({ ...basePet, category: cat })).toBe(true);
      expect(metadata({ ...basePet, category: cat }).category).toBe(cat);
    }
    for (const cat of CATEGORIES.companion) {
      expect(validMeta({ ...basePet, kind: 'companion', category: cat })).toBe(true);
    }
    for (const cat of CATEGORIES.theme) {
      expect(validMeta({ ...basePet, kind: 'theme', category: cat })).toBe(true);
    }
    // Cross-kind or malformed categories must fail.
    for (const bad of ['glass', 'dsh', 'unknown', null, 123, 'AI']) {
      expect(validMeta({ ...basePet, category: bad })).toBe(false);
    }
    expect(validMeta({ ...basePet, kind: 'companion', category: 'game' })).toBe(false);
    expect(validMeta({ ...basePet, kind: 'theme', category: 'animal' })).toBe(false);
  });
});

describe('Workshop catalog projection and admin patch-meta', () => {
  it('exposes categories in capabilities and projects category, publishedAt, and updatedAt into workshop.json', async () => {
    const f = setup();
    const caps = (await (await f.call(`${API}/capabilities`, 'GET', undefined, false)).json()) as any;
    expect(caps.categories).toEqual(CATEGORIES);

    await f.publish(pet(), { category: 'ai', tags: ['大肥鱼'] });
    const cat = await f.catalog();
    expect(cat.entries).toHaveLength(1);
    expect(cat.entries[0]).toMatchObject({
      kind: 'pet',
      id: 'sample',
      category: 'ai',
      tags: ['大肥鱼'],
    });
    expect(typeof cat.entries[0].publishedAt).toBe('string');
    expect(typeof cat.entries[0].updatedAt).toBe('string');
  });

  it('requires admin auth before reading state and atomically batch-patches display metadata', async () => {
    const f = setup();
    const unauth = await f.call(`${ADMIN}/submissions/patch-meta`, 'POST', {
      reason: 'No key',
      patches: [{ submissionId: 'a'.repeat(32), category: 'ai' }],
    }, false);
    expect(unauth.status).toBe(401);
    expect(f.bucket.gets).toEqual([]);

    const petItem = await f.publish(pet());
    const compItem = await f.publish(companion(), { kind: 'companion', id: 'comp-a' });
    const beforeState = f.state();
    const beforeSubmissionCount = beforeState.submissions.length;
    const beforeRelease = beforeState.releases[0];

    const res = await f.call(`${ADMIN}/submissions/patch-meta`, 'POST', {
      reason: 'Batch taxonomy backfill',
      patches: [
        { submissionId: petItem.sid, category: 'game', tags: ['像素', '同人'], description: '补充简介' },
        { submissionId: compItem.sid, category: 'dsh', title: { zh: '小肥鱼', en: 'Little Whale' } },
      ],
    });
    expect(res.status).toBe(200);
    const payload = (await res.json()) as { updated: number; submissions: any[] };
    expect(payload.updated).toBe(2);

    const afterState = f.state();
    // Zero extra submissions created, releases and sha256 untouched, 1 patch_meta audit event added.
    expect(afterState.submissions).toHaveLength(beforeSubmissionCount);
    expect(afterState.releases[0]).toEqual(beforeRelease);
    const patchAudit = afterState.audit.filter((e: any) => e.action === 'patch_meta');
    expect(patchAudit).toHaveLength(1);
    expect(patchAudit[0]).toMatchObject({ actor: 'admin', reason: 'Batch taxonomy backfill' });

    const cat = await f.catalog();
    const petRow = cat.entries.find((e: any) => e.id === 'sample');
    const compRow = cat.entries.find((e: any) => e.id === 'comp-a');
    expect(petRow).toMatchObject({ category: 'game', tags: ['像素', '同人'], description: '补充简介' });
    expect(compRow).toMatchObject({ category: 'dsh', title: { zh: '小肥鱼', en: 'Little Whale' } });

    // Clearing optional fields omits them cleanly.
    const clearRes = await f.call(`${ADMIN}/submissions/patch-meta`, 'POST', {
      reason: 'Clear optional display fields',
      patches: [{ submissionId: petItem.sid, category: null, tags: [], description: '' }],
    });
    expect(clearRes.status).toBe(200);
    const catAfterClear = await f.catalog();
    const clearedRow = catAfterClear.entries.find((e: any) => e.id === 'sample');
    expect(clearedRow).not.toHaveProperty('category');
    expect(clearedRow).not.toHaveProperty('tags');
    expect(clearedRow).not.toHaveProperty('description');
  });

  it('rejects immutable fields, cross-kind categories, duplicates, empty lists, and missing submissions', async () => {
    const f = setup();
    const item = await f.publish(pet());

    for (const body of [
      { reason: 'empty', patches: [] },
      { reason: 'immutable sha', patches: [{ submissionId: item.sid, sha256: 'b'.repeat(64) }] },
      { reason: 'immutable id', patches: [{ submissionId: item.sid, id: 'other' }] },
      { reason: 'immutable version', patches: [{ submissionId: item.sid, version: '2.0.0' }] },
      { reason: 'no fields', patches: [{ submissionId: item.sid }] },
      { reason: 'duplicate sid', patches: [{ submissionId: item.sid, category: 'ai' }, { submissionId: item.sid, category: 'game' }] },
    ]) {
      const res = await f.call(`${ADMIN}/submissions/patch-meta`, 'POST', body);
      expect(res.status).toBe(400);
    }

    const wrongKindCat = await f.call(`${ADMIN}/submissions/patch-meta`, 'POST', {
      reason: 'wrong kind category',
      patches: [{ submissionId: item.sid, category: 'glass' }],
    });
    expect(wrongKindCat.status).toBe(400);
    expect(await wrongKindCat.json()).toEqual({ error: 'workshop_bad_metadata' });

    const missing = await f.call(`${ADMIN}/submissions/patch-meta`, 'POST', {
      reason: 'missing sid',
      patches: [{ submissionId: 'f'.repeat(32), category: 'ai' }],
    });
    expect(missing.status).toBe(404);
  });
});
