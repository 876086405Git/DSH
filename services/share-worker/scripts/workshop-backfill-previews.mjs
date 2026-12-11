#!/usr/bin/env node
// Preview-image backfill helper for the two legacy Companions missing a public
// preview PNG, using POST /api/workshop/v1/admin/submissions/<sid>/rework.
//
// Known targets (verified against https://go.chimneys.ai/market/workshop.json):
//   1. companion/companion-6b03fd ("小肥鱼", v1.0.0, author MAO绒绒家园)
//      - Live2D sprite atlas only (no character/preview.png inside ZIP).
//      - Capture a static <=512x512 PNG via App WorkshopCompanionAutoCover / Cubism stage.
//   2. companion/companion-e0deac ("大肥鱼-小体型", v1.0.0, author yumekieta-crypto)
//      - Uses the exact same Live2D model & 5 texture sheets as sibling
//        companion/companion-b92a2e ("大肥鱼-标准体型"), which already ships
//        a verified 292 KB character/preview.png.
//      - You may either capture a dedicated small-body frame or download the
//        public preview PNG from companion/companion-b92a2e and pass it via --item.
//
// Safe by default (--dry-run). Validates PNG signature, IHDR dimensions
// (1..512, <=262144 px), byte cap (<=2 MiB), and rejects animated APNG (acTL)
// before touching the network. Never embeds or logs admin keys.
//
// Usage:
//   # Dry-run local PNG validation (no network calls required with --offline):
//   node scripts/workshop-backfill-previews.mjs --dry-run --offline \
//     --item companion-6b03fd=./xiao-feiyu.png \
//     --item companion-e0deac=./da-feiyu-small.png
//
//   # Apply via admin rework (requires WORKSHOP_ADMIN_KEY):
//   WORKSHOP_ADMIN_KEY="$(cat ~/.config/keys/dshgo-share-admin.txt)" \
//     node scripts/workshop-backfill-previews.mjs --apply \
//     --origin https://go.chimneys.ai \
//     --item companion-6b03fd=./xiao-feiyu.png \
//     --item companion-e0deac=./da-feiyu-small.png

import { readFileSync } from 'node:fs';
import { resolve } from 'node:path';
import { parseArgs } from 'node:util';

const PNG_SIG = Buffer.from([137, 80, 78, 71, 13, 10, 26, 10]);
const MAX_PNG_BYTES = 2 * 1024 * 1024;
const MAX_SIDE = 512;
const MAX_PIXELS = 262_144;
const DEFAULT_TARGETS = ['companion-6b03fd', 'companion-e0deac'];

const { values } = parseArgs({
  options: {
    origin: { type: 'string', default: 'https://go.chimneys.ai' },
    item: { type: 'string', multiple: true, default: [] },
    sid: { type: 'string', multiple: true, default: [] },
    version: { type: 'string', multiple: true, default: [] },
    reason: { type: 'string', default: '管理员补齐早期伙伴公开预览图' },
    'dry-run': { type: 'boolean', default: false },
    apply: { type: 'boolean', default: false },
    offline: { type: 'boolean', default: false },
  },
});

if (values.apply && values['dry-run']) {
  console.error('error: pass either --dry-run or --apply, not both');
  process.exit(2);
}
const apply = Boolean(values.apply);

function parsePairs(entries, flagName) {
  const out = new Map();
  for (const raw of entries) {
    const eq = raw.indexOf('=');
    if (eq <= 0 || eq === raw.length - 1) throw new Error(`Invalid --${flagName} "${raw}" (expected id=value)`);
    out.set(raw.slice(0, eq), raw.slice(eq + 1));
  }
  return out;
}

function validateStaticPng(bytes, label) {
  if (bytes.length < 33 || bytes.length > MAX_PNG_BYTES) {
    throw new Error(`${label}: byte size ${bytes.length} out of range 1..${MAX_PNG_BYTES}`);
  }
  if (!bytes.subarray(0, 8).equals(PNG_SIG)) {
    throw new Error(`${label}: not a valid PNG header`);
  }
  let offset = 8;
  let width = 0;
  let height = 0;
  let sawIhdr = false;
  let sawIend = false;
  while (offset + 12 <= bytes.length) {
    const length = bytes.readUInt32BE(offset);
    const type = bytes.subarray(offset + 4, offset + 8).toString('ascii');
    const dataStart = offset + 8;
    const next = dataStart + length + 4;
    if (next > bytes.length) throw new Error(`${label}: truncated PNG chunk ${type}`);
    if (type === 'IHDR') {
      if (length !== 13 || sawIhdr) throw new Error(`${label}: invalid IHDR`);
      width = bytes.readUInt32BE(dataStart);
      height = bytes.readUInt32BE(dataStart + 4);
      sawIhdr = true;
    } else if (type === 'acTL' || type === 'fcTL' || type === 'fdAT') {
      throw new Error(`${label}: animated PNG (${type}) is rejected`);
    } else if (type === 'IEND') {
      sawIend = true;
      break;
    }
    offset = next;
  }
  if (!sawIhdr || !sawIend) throw new Error(`${label}: missing IHDR or IEND`);
  if (width < 1 || width > MAX_SIDE || height < 1 || height > MAX_SIDE || width * height > MAX_PIXELS) {
    throw new Error(`${label}: dimensions ${width}x${height} exceed ${MAX_SIDE}x${MAX_SIDE} (${MAX_PIXELS} px)`);
  }
  return { width, height, size: bytes.length };
}

async function fetchPublicCatalog(origin) {
  const res = await fetch(new URL('/market/workshop.json', origin), { headers: { Accept: 'application/json' } });
  if (!res.ok) throw new Error(`GET /market/workshop.json failed: HTTP ${res.status}`);
  const data = await res.json();
  return [...(data.entries ?? []), ...(data.largeEntries ?? [])];
}

async function fetchApprovedCompanions(origin, adminKey) {
  const all = [];
  let cursor = null;
  for (;;) {
    const url = new URL('/api/workshop/v1/admin/submissions', origin);
    url.searchParams.set('status', 'approved');
    url.searchParams.set('kind', 'companion');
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
  const itemPaths = parsePairs(values.item, 'item');
  const sidOverrides = parsePairs(values.sid, 'sid');
  const versionOverrides = parsePairs(values.version, 'version');

  if (itemPaths.size === 0) {
    console.log(`[info] default missing-preview companions: ${DEFAULT_TARGETS.join(', ')}`);
    console.log('[info] pass --item <id>=<path/to/preview.png> (PNG <=512x512, <=2 MiB) to validate or apply.');
    if (apply) throw new Error('No --item PNG files supplied for --apply');
    if (values.offline) return;
  }

  const validated = new Map();
  for (const [id, filePath] of itemPaths) {
    const bytes = readFileSync(resolve(filePath));
    const info = validateStaticPng(bytes, `${id} (${filePath})`);
    validated.set(id, { bytes, info, filePath });
    console.log(`[png] OK companion/${id}: ${info.width}x${info.height}, ${info.size} bytes`);
  }

  if (values.offline) {
    if (apply) throw new Error('Cannot combine --apply with --offline');
    console.log('[dry-run] offline PNG validation passed.');
    return;
  }

  const origin = new URL(values.origin).origin;
  const catalogEntries = await fetchPublicCatalog(origin);
  const missingLive = catalogEntries.filter(e => e.kind === 'companion' && !e.preview);
  console.log(`[catalog] ${origin}: companions missing preview=${missingLive.length} (${missingLive.map(e => e.id).join(', ') || 'none'})`);

  const sibling = catalogEntries.find(e => e.kind === 'companion' && e.id === 'companion-b92a2e' && e.preview);
  if (sibling) {
    console.log(`[hint] companion-b92a2e public preview reference: ${origin}${sibling.preview.path}`);
  }

  if (validated.size === 0) return;

  const adminKey = process.env.WORKSHOP_ADMIN_KEY?.trim() || '';
  if (!adminKey) {
    if (apply) throw new Error('WORKSHOP_ADMIN_KEY environment variable is required for --apply');
    console.log('[dry-run] WORKSHOP_ADMIN_KEY not set; skipped admin submissionId lookup.');
    return;
  }

  const approved = await fetchApprovedCompanions(origin, adminKey);
  const plan = [];
  for (const [id, entry] of validated) {
    let sid = sidOverrides.get(id);
    if (!sid) {
      const liveEntry = catalogEntries.find(e => e.kind === 'companion' && e.id === id);
      if (!liveEntry) throw new Error(`companion/${id} not found in live catalog`);
      const match = approved
        .filter(s => s.metadata.id === id && s.metadata.version === liveEntry.version && s.metadata.sha256 === liveEntry.sha256)
        .sort((a, b) => (a.updatedAt < b.updatedAt ? 1 : -1))[0];
      if (!match) throw new Error(`Could not resolve approved submissionId for companion/${id}@${liveEntry.version}`);
      sid = match.submissionId;
    }
    const version = versionOverrides.get(id);
    plan.push({ id, sid, version, entry });
    console.log(`[plan] rework companion/${id} (sid=${sid}${version ? `, version=${version}` : ''}, ${entry.info.width}x${entry.info.height}, ${entry.info.size}B)`);
  }

  if (!apply) {
    console.log('[dry-run] no writes performed. Pass --apply to execute POST /api/workshop/v1/admin/submissions/<sid>/rework.');
    return;
  }

  for (const job of plan) {
    const body = {
      reason: values.reason,
      preview: job.entry.bytes.toString('base64'),
      ...(job.version ? { version: job.version } : {}),
    };
    const res = await fetch(new URL(`/api/workshop/v1/admin/submissions/${job.sid}/rework`, origin), {
      method: 'POST',
      headers: { 'X-Admin-Key': adminKey, 'Content-Type': 'application/json' },
      body: JSON.stringify(body),
    });
    const payload = await res.json().catch(() => ({}));
    if (!res.ok) throw new Error(`rework companion/${job.id} failed: HTTP ${res.status} ${JSON.stringify(payload)}`);
    console.log(`[apply] companion/${job.id} reworked → new sid=${payload.submission?.submissionId}, preview=${payload.submission?.preview?.path}`);
  }
}

main().catch(err => {
  console.error(err instanceof Error ? err.message : String(err));
  process.exit(1);
});
