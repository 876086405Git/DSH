// Deterministic Whale Island DNA v1 schema and derivation.
//
// The 9 trait tuples below are shared byte-for-byte across the 3D room engine,
// Flutter client, and Cloudflare WhaleIslandRegistry Durable Object.

export const WHALE_ISLAND_SCHEMA_VERSION = 1 as const;

export const WHALE_ISLAND_THEMES = [
  'cream_studio',
  'midnight_galaxy',
  'forest_letter',
  'sunset_amber',
  'deepsea_cabin',
  'sakura_loft',
] as const;

export const WHALE_ISLAND_LAYOUTS = [
  'classic_studio',
  'window_desk',
  'cozy_loft',
  'collector_gallery',
] as const;

export const WHALE_ISLAND_WINDOW_STYLES = [
  'arched_french',
  'porthole_brass',
  'bay_lattice',
] as const;

export const WHALE_ISLAND_WHALE_PALETTES = [
  'deepy_royal',
  'sakura_mochi',
  'matcha_mint',
  'taro_lavender',
  'honey_butter',
  'glacier_cyan',
  'midnight_ink',
  'peach_sunset',
] as const;

export const WHALE_ISLAND_WHALE_ACCESSORIES = [
  'starry_cap',
  'gold_crown',
  'beret_artist',
  'sprout_leaf',
  'sleep_mask',
] as const;

export const WHALE_ISLAND_ACCENT_PALETTES = [
  'terracotta_oat',
  'emerald_brass',
  'nordic_cobalt',
  'dusty_rose',
  'mustard_walnut',
  'sage_linen',
] as const;

export const WHALE_ISLAND_PLANT_STYLES = [
  'monstera',
  'fiddle_cactus',
  'olive_tree',
  'bonsai_pine',
] as const;

export const WHALE_ISLAND_HERO_PROPS = [
  'vinyl_turntable',
  'brass_telescope',
  'ship_bottle',
  'retro_arcade',
] as const;

export const WHALE_ISLAND_DEFAULT_MOODS = [
  'night',
  'sunset',
  'morning',
] as const;

export type WhaleIslandTheme = (typeof WHALE_ISLAND_THEMES)[number];
export type WhaleIslandLayout = (typeof WHALE_ISLAND_LAYOUTS)[number];
export type WhaleIslandWindowStyle = (typeof WHALE_ISLAND_WINDOW_STYLES)[number];
export type WhaleIslandWhalePalette = (typeof WHALE_ISLAND_WHALE_PALETTES)[number];
export type WhaleIslandWhaleAccessory = (typeof WHALE_ISLAND_WHALE_ACCESSORIES)[number];
export type WhaleIslandAccentPalette = (typeof WHALE_ISLAND_ACCENT_PALETTES)[number];
export type WhaleIslandPlantStyle = (typeof WHALE_ISLAND_PLANT_STYLES)[number];
export type WhaleIslandHeroProp = (typeof WHALE_ISLAND_HERO_PROPS)[number];
export type WhaleIslandDefaultMood = (typeof WHALE_ISLAND_DEFAULT_MOODS)[number];

export interface WhaleIslandDna {
  schemaVersion: typeof WHALE_ISLAND_SCHEMA_VERSION;
  theme: WhaleIslandTheme;
  layout: WhaleIslandLayout;
  windowStyle: WhaleIslandWindowStyle;
  whalePalette: WhaleIslandWhalePalette;
  whaleAccessory: WhaleIslandWhaleAccessory;
  accentPalette: WhaleIslandAccentPalette;
  plantStyle: WhaleIslandPlantStyle;
  heroProp: WhaleIslandHeroProp;
  defaultMood: WhaleIslandDefaultMood;
}

export interface WhaleIslandDerivedDna {
  dna: WhaleIslandDna;
  dnaHash: string;
}

export const WHALE_ISLAND_COMBINATION_SPACE =
  WHALE_ISLAND_THEMES.length *
  WHALE_ISLAND_LAYOUTS.length *
  WHALE_ISLAND_WINDOW_STYLES.length *
  WHALE_ISLAND_WHALE_PALETTES.length *
  WHALE_ISLAND_WHALE_ACCESSORIES.length *
  WHALE_ISLAND_ACCENT_PALETTES.length *
  WHALE_ISLAND_PLANT_STYLES.length *
  WHALE_ISLAND_HERO_PROPS.length *
  WHALE_ISLAND_DEFAULT_MOODS.length;

const COMBINATION_SPACE_BIGINT = BigInt(WHALE_ISLAND_COMBINATION_SPACE);
const encoder = new TextEncoder();

function hexToBytes(hex: string): Uint8Array<ArrayBuffer> {
  if (hex.length < 2 || hex.length % 2 !== 0 || !/^[0-9a-f]+$/i.test(hex)) {
    throw new RangeError('saltHex must be a non-empty even-length hex string');
  }
  const bytes = new Uint8Array(new ArrayBuffer(hex.length / 2));
  for (let i = 0; i < bytes.length; i++) {
    bytes[i] = Number.parseInt(hex.slice(i * 2, i * 2 + 2), 16);
  }
  return bytes;
}

export function bytesToHex(bytes: Uint8Array): string {
  let out = '';
  for (const b of bytes) out += b.toString(16).padStart(2, '0');
  return out;
}

/** Canonical, injective serialization of a Whale Island DNA trait combination. */
export function canonicalWhaleIslandDna(dna: WhaleIslandDna): string {
  return [
    `v${dna.schemaVersion}`,
    dna.theme,
    dna.layout,
    dna.windowStyle,
    dna.whalePalette,
    dna.whaleAccessory,
    dna.accentPalette,
    dna.plantStyle,
    dna.heroProp,
    dna.defaultMood,
  ].join('|');
}

/** SHA-256 hex digest of the canonical DNA traits, used for global deduplication. */
export async function computeWhaleIslandDnaHash(dna: WhaleIslandDna): Promise<string> {
  const digest = await crypto.subtle.digest('SHA-256', encoder.encode(canonicalWhaleIslandDna(dna)));
  return bytesToHex(new Uint8Array(digest));
}

function pick<T extends readonly string[]>(values: T, cursor: { value: bigint }): T[number] {
  const size = BigInt(values.length);
  const index = Number(cursor.value % size);
  cursor.value /= size;
  return values[index]!;
}

/** Deterministically maps `(githubId, saltHex, attempt)` to a Whale Island DNA
 *  and its canonical `dnaHash` using Web Crypto HMAC-SHA256 + SHA-256. */
export async function deriveWhaleIslandDna(
  githubId: number,
  saltHex: string,
  attempt = 0,
): Promise<WhaleIslandDerivedDna> {
  if (!Number.isSafeInteger(githubId) || githubId < 1) {
    throw new RangeError('githubId must be a positive safe integer');
  }
  if (!Number.isSafeInteger(attempt) || attempt < 0) {
    throw new RangeError('attempt must be a non-negative integer');
  }

  const keyBytes = hexToBytes(saltHex);
  const key = await crypto.subtle.importKey('raw', keyBytes, { name: 'HMAC', hash: 'SHA-256' }, false, ['sign']);
  const mac = new Uint8Array(
    await crypto.subtle.sign('HMAC', key, encoder.encode(`whale-island-dna:v${WHALE_ISLAND_SCHEMA_VERSION}:${githubId}:${attempt}`)),
  );

  // Reduce 128 bits modulo the combination space (bias < 2^-107), then decode
  // mixed-radix digits so every combination is reachable with equal probability.
  let wide = 0n;
  for (let i = 0; i < 16; i++) wide = (wide << 8n) | BigInt(mac[i]!);
  const cursor = { value: wide % COMBINATION_SPACE_BIGINT };

  const dna: WhaleIslandDna = {
    schemaVersion: WHALE_ISLAND_SCHEMA_VERSION,
    theme: pick(WHALE_ISLAND_THEMES, cursor),
    layout: pick(WHALE_ISLAND_LAYOUTS, cursor),
    windowStyle: pick(WHALE_ISLAND_WINDOW_STYLES, cursor),
    whalePalette: pick(WHALE_ISLAND_WHALE_PALETTES, cursor),
    whaleAccessory: pick(WHALE_ISLAND_WHALE_ACCESSORIES, cursor),
    accentPalette: pick(WHALE_ISLAND_ACCENT_PALETTES, cursor),
    plantStyle: pick(WHALE_ISLAND_PLANT_STYLES, cursor),
    heroProp: pick(WHALE_ISLAND_HERO_PROPS, cursor),
    defaultMood: pick(WHALE_ISLAND_DEFAULT_MOODS, cursor),
  };
  const dnaHash = await computeWhaleIslandDnaHash(dna);
  return { dna, dnaHash };
}
