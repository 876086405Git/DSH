#!/usr/bin/env node
// Batch taxonomy backfill for historical Creative Workshop items via
// POST /api/workshop/v1/admin/submissions/patch-meta.
//
// Safe by default (--dry-run). Never embeds or prints admin credentials.
//
// Usage:
//   # 1. Offline validation of the backfill manifest
//   node scripts/workshop-backfill-taxonomy.mjs --dry-run --offline
//
//   # 2. Online dry-run against public /market/workshop.json (read-only)
//   node scripts/workshop-backfill-taxonomy.mjs --dry-run --origin https://go.chimneys.ai
//
//   # 3. Online dry-run with admin submissionId resolution (no writes)
//   WORKSHOP_ADMIN_KEY="$(cat ~/.config/keys/dshgo-share-admin.txt)" \
//     node scripts/workshop-backfill-taxonomy.mjs --dry-run --origin https://go.chimneys.ai
//
//   # 4. Apply atomic batch patch-meta commits (<=200 items per request)
//   WORKSHOP_ADMIN_KEY="$(cat ~/.config/keys/dshgo-share-admin.txt)" \
//     node scripts/workshop-backfill-taxonomy.mjs --apply --origin https://go.chimneys.ai

import { readFileSync } from 'node:fs';
import { dirname, join, resolve } from 'node:path';
import { fileURLToPath } from 'node:url';
import { parseArgs } from 'node:util';

const CATEGORIES = {
  pet: ['ai', 'game', 'animal', 'anime', 'original', 'other'],
  companion: ['dsh', 'fandom', 'original', 'other'],
  theme: ['minimal', 'glass', 'retro', 'fandom', 'other'],
};
const ID_RE = /^[a-z0-9]+(?:-[a-z0-9]+)*$/;
const SHA_RE = /^[a-f0-9]{64}$/;
const BATCH_LIMIT = 200;

const here = dirname(fileURLToPath(import.meta.url));
const defaultManifest = join(here, 'workshop-backfill-135.json');

const { values } = parseArgs({
  options: {
    manifest: { type: 'string', default: defaultManifest },
    origin: { type: 'string', default: 'https://go.chimneys.ai' },
    'dry-run': { type: 'boolean', default: false },
    apply: { type: 'boolean', default: false },
    offline: { type: 'boolean', default: false },
    reason: { type: 'string' },
  },
});

if (values.apply && values['dry-run']) {
  console.error('error: pass either --dry-run or --apply, not both');
  process.exit(2);
}
const apply = Boolean(values.apply);

function validText(value, cap) {
  return typeof value === 'string' && value.trim().length > 0 && Array.from(value).length <= cap && !/[\u0000-\u001f\ud800-\udfff]/u.test(value);
}

function loadAndValidateManifest(filePath) {
  const raw = JSON.parse(readFileSync(resolve(filePath), 'utf8'));
  if (!raw || raw.schema !== 1 || !Array.isArray(raw.items) || raw.items.length === 0) {
    throw new Error('Manifest must have schema=1 and a non-empty items array');
  }
  const seen = new Set();
  for (const [idx, item] of raw.items.entries()) {
    const label = `items[${idx}]`;
    if (!item || typeof item !== 'object') throw new Error(`${label}: expected object`);
    const allowedCats = CATEGORIES[item.kind];
    if (!allowedCats) throw new Error(`${label}: unknown kind "${item.kind}"`);
    if (typeof item.id !== 'string' || item.id.length > 40 || !ID_RE.test(item.id)) {
      throw new Error(`${label}: invalid id "${item.id}"`);
    }
    const key = `${item.kind}/${item.id}`;
    if (seen.has(key)) throw new Error(`${label}: duplicate entry "${key}"`);
    seen.add(key);
    if (!allowedCats.includes(item.category)) {
      throw new Error(`${label} (${key}): invalid category "${item.category}" for ${item.kind}`);
    }
    if (item.sha256 !== undefined && (typeof item.sha256 !== 'string' || !SHA_RE.test(item.sha256))) {
      throw new Error(`${label} (${key}): invalid sha256`);
    }
    if (item.tags !== undefined) {
      if (!Array.isArray(item.tags) || item.tags.length > 8 || new Set(item.tags).size !== item.tags.length || !item.tags.every(t => validText(t, 32))) {
        throw new Error(`${label} (${key}): invalid tags`);
      }
    }
    if (item.description !== undefined && item.description !== '' && !validText(item.description, 512)) {
      throw new Error(`${label} (${key}): invalid description`);
    }
    if (item.title !== undefined) {
      if (!item.title || !validText(item.title.zh, 120) || !validText(item.title.en, 120)) {
        throw new Error(`${label} (${key}): invalid title`);
      }
    }
  }
  return raw;
}

async function fetchPublicCatalog(origin) {
  const res = await fetch(new URL('/market/workshop.json', origin), { headers: { Accept: 'application/json' } });
  if (!res.ok) throw new Error(`GET /market/workshop.json failed: HTTP ${res.status}`);
  const data = await res.json();
  return [...(data.entries ?? []), ...(data.largeEntries ?? [])];
}

async function fetchApprovedSubmissions(origin, adminKey) {
  const all = [];
  let cursor = null;
  for (;;) {
    const url = new URL('/api/workshop/v1/admin/submissions', origin);
    url.searchParams.set('status', 'approved');
    url.searchParams.set('limit', '100');
    if (cursor) url.searchParams.set('cursor', cursor);
    const res = await fetch(url, { headers: { 'X-Admin-Key': adminKey, Accept: 'application/json' } });
    if (!res.ok) throw new Error(`GET /admin/submissions failed: HTTP ${res.status}`);
    const page = await res.json();
    all.push(...(page.submissions ?? []));
    cursor = page.nextCursor ?? null;
    if (!cursor) break;
  }
  return all;
}

async function main() {
  const manifest = loadAndValidateManifest(values.manifest);
  const reason = values.reason || manifest.reason || 'Workshop taxonomy backfill';
  const summary = {};
  for (const item of manifest.items) {
    const k = `${item.kind}:${item.category}`;
    summary[k] = (summary[k] ?? 0) + 1;
  }
  console.log(`[validate] OK: ${manifest.items.length} entries (${Object.entries(summary).map(([k, v]) => `${k}=${v}`).join(', ')})`);

  if (values.offline) {
    if (apply) throw new Error('Cannot combine --apply with --offline');
    console.log('[dry-run] offline validation passed.');
    return;
  }

  const origin = new URL(values.origin).origin;
  const catalogEntries = await fetchPublicCatalog(origin);
  const liveByKey = new Map(catalogEntries.map(e => [`${e.kind}/${e.id}`, e]));
  const matchedLive = manifest.items.filter(i => liveByKey.has(`${i.kind}/${i.id}`));
  const missingFromLive = manifest.items.filter(i => !liveByKey.has(`${i.kind}/${i.id}`));
  const unmappedInLive = catalogEntries.filter(e => !manifest.items.some(i => i.kind === e.kind && i.id === e.id));
  console.log(`[catalog] ${origin}: live=${catalogEntries.length}, matched=${matchedLive.length}, missingFromLive=${missingFromLive.length}, unmappedInLive=${unmappedInLive.length}`);
  if (unmappedInLive.length) {
    console.log('[catalog] unmapped live items:', unmappedInLive.map(e => `${e.kind}/${e.id}`).join(', '));
  }

  const adminKey = process.env.WORKSHOP_ADMIN_KEY?.trim() || '';
  if (!adminKey) {
    if (apply) throw new Error('WORKSHOP_ADMIN_KEY environment variable is required for --apply');
    console.log('[dry-run] WORKSHOP_ADMIN_KEY not set; skipped admin submissionId mapping. Set it to preview exact patch-meta payloads.');
    return;
  }

  const approved = await fetchApprovedSubmissions(origin, adminKey);
  const patches = [];
  const unresolved = [];
  for (const item of matchedLive) {
    const liveEntry = liveByKey.get(`${item.kind}/${item.id}`);
    // Pick the newest approved submission matching the live entry's exact release + sha256.
    const candidates = approved
      .filter(s => s.metadata.kind === liveEntry.kind && s.metadata.id === liveEntry.id && s.metadata.version === liveEntry.version && s.metadata.sha256 === liveEntry.sha256)
      .sort((a, b) => (a.updatedAt < b.updatedAt ? 1 : -1));
    const chosen = candidates[0];
    if (!chosen) {
      unresolved.push(`${item.kind}/${item.id}@${liveEntry.version}`);
      continue;
    }
    const patch = { submissionId: chosen.submissionId, category: item.category };
    if (item.tags) patch.tags = item.tags;
    if (item.description !== undefined) patch.description = item.description;
    if (item.title) patch.title = item.title;
    patches.push(patch);
  }
  console.log(`[plan] resolved=${patches.length} submission patches, unresolved=${unresolved.length}, batches=${Math.ceil(patches.length / BATCH_LIMIT)}`);
  if (unresolved.length) console.log('[plan] unresolved:', unresolved.join(', '));

  if (!apply) {
    console.log('[dry-run] no writes performed. Pass --apply to execute POST /api/workshop/v1/admin/submissions/patch-meta.');
    return;
  }

  for (let i = 0; i < patches.length; i += BATCH_LIMIT) {
    const slice = patches.slice(i, i + BATCH_LIMIT);
    const res = await fetch(new URL('/api/workshop/v1/admin/submissions/patch-meta', origin), {
      method: 'POST',
      headers: { 'X-Admin-Key': adminKey, 'Content-Type': 'application/json' },
      body: JSON.stringify({ reason, patches: slice }),
    });
    const payload = await res.json().catch(() => ({}));
    if (!res.ok) throw new Error(`Batch ${i / BATCH_LIMIT + 1} failed: HTTP ${res.status} ${JSON.stringify(payload)}`);
    console.log(`[apply] batch ${i / BATCH_LIMIT + 1}: updated ${payload.updated} submissions`);
  }
}

main().catch(err => {
  console.error(err instanceof Error ? err.message : String(err));
  process.exit(1);
});
