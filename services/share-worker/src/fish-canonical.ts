// Signed JSON is serialized directly: JSON.stringify on a sorted object would
// reorder integer-like property names before emitting them.
export const FISH_CARD_LIMIT = 8192;
const utf8 = new TextEncoder();

function object(value: unknown): value is Record<string, unknown> {
  return value !== null && typeof value === 'object' && !Array.isArray(value);
}

export function canonicalJson(value: unknown): string {
  if (value === null || typeof value === 'string' || typeof value === 'boolean' || Number.isSafeInteger(value)) {
    return JSON.stringify(value);
  }
  if (Array.isArray(value)) return '[' + value.map(canonicalJson).join(',') + ']';
  if (object(value)) {
    return '{' + Object.keys(value).sort().map(key => JSON.stringify(key) + ':' + canonicalJson(value[key])).join(',') + '}';
  }
  throw new TypeError('Expected JSON with safe integers');
}

/** Decode only the unique unpadded base64url spelling of a fixed-width value. */
export function decodeFishBase64(value: unknown, size: number): Uint8Array<ArrayBuffer> | null {
  if (typeof value !== 'string' || value.length !== Math.ceil(size * 4 / 3) || /[^A-Za-z0-9_-]/.test(value)) return null;
  const base64 = value.replace(/-/g, '+').replace(/_/g, '/');
  const binary = atob(base64);
  if (btoa(binary).replace(/=+$/, '') !== base64) return null;
  return Uint8Array.from(binary, ch => ch.charCodeAt(0));
}

export async function fishIdFromKey(raw: Uint8Array<ArrayBuffer>): Promise<string> {
  const prefix = utf8.encode('dsh.fish.id.v1\n');
  const bytes = new Uint8Array(prefix.length + raw.length);
  bytes.set(prefix);
  bytes.set(raw, prefix.length);
  const hash = new Uint8Array(await crypto.subtle.digest('SHA-256', bytes));
  return Array.from(hash.subarray(0, 10), byte => byte.toString(16).padStart(2, '0')).join('');
}

function shortText(value: unknown, max: number): boolean {
  return typeof value === 'string' && [...value].length <= max;
}

function islandShape(value: unknown): boolean {
  if (value == null) return true;
  return object(value) && typeof value.serialNo === 'number' && Number.isSafeInteger(value.serialNo) && value.serialNo > 0
    && typeof value.githubId === 'number' && Number.isSafeInteger(value.githubId) && value.githubId > 0
    && typeof value.handle === 'string' && object(value.dna) && typeof value.dnaHash === 'string'
    && /^[0-9a-f]{64}$/.test(value.dnaHash) && decodeFishBase64(value.workerSignature, 64) !== null;
}

export async function verifyFishCard(value: unknown, fishId: string): Promise<boolean> {
  if (!object(value) || value.schema !== 'dsh.fish.card.v2' || value.fishId !== fishId
    || !shortText(value.fishName, 24) || !shortText(value.ownerAlias, 24) || !shortText(value.publicPersona, 60)
    || !shortText(value.greetingLine, 30) || !Array.isArray(value.tags) || value.tags.length > 3
    || !value.tags.every(tag => shortText(tag, 12)) || !Number.isSafeInteger(value.updatedAtMs)
    || !islandShape(value.whaleIsland) || !decodeFishBase64(value.publicKey, 32)) return false;

  const rawKey = decodeFishBase64(value.signingKey, 32);
  const { signature, ...payload } = value;
  const sig = decodeFishBase64(signature, 64);
  if (!rawKey || !sig || await fishIdFromKey(rawKey) !== fishId) return false;
  let canonical: string;
  try {
    canonical = canonicalJson(payload);
  } catch (error) {
    if (error instanceof TypeError || error instanceof RangeError) return false;
    throw error;
  }
  // The full card adds one comma, the signature key, and its quoted ASCII value.
  const canonicalBytes = utf8.encode(canonical);
  if (canonicalBytes.length + ',"signature":""'.length + (signature as string).length > FISH_CARD_LIMIT) return false;
  const key = await crypto.subtle.importKey('raw', rawKey, 'Ed25519', false, ['verify']);
  return crypto.subtle.verify('Ed25519', key, sig, canonicalBytes);
}
