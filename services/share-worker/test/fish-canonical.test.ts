import { readFileSync } from 'node:fs';
import { createPrivateKey, sign } from 'node:crypto';
import { describe, expect, it } from 'vitest';
import { canonicalJson, decodeFishBase64, fishIdFromKey, verifyFishCard } from '../src/fish-canonical';

function fixture(name: string) {
  return JSON.parse(readFileSync(new URL('./fixtures/fish-card/' + name, import.meta.url), 'utf8'));
}
const identity = fixture('identity.json');
const edKey = createPrivateKey({ format: 'jwk', key: {
  kty: 'OKP', crv: 'Ed25519', d: identity.ed25519Seed, x: identity.signingKey,
} });
function reSign(payload: Record<string, unknown>) {
  const signature = sign(null, Buffer.from(canonicalJson(payload)), edKey).toString('base64url');
  return { ...payload, signature };
}

describe('fish card v2 shared vectors', () => {
  for (const vector of fixture('vectors.json')) {
    it(vector.file, async () => {
      const card = fixture(vector.file);
      const { signature, ...payload } = card;
      expect(canonicalJson(payload)).toBe(vector.canonicalUnsigned);
      expect(await verifyFishCard(card, card.fishId)).toBe(vector.valid);
      if (vector.valid) expect(reSign(payload).signature).toBe(signature);
    });
  }

  it('derives the id from raw key bytes and accepts only unpadded canonical base64url', async () => {
    const publicKey = decodeFishBase64(identity.signingKey, 32)!;
    expect(await fishIdFromKey(publicKey)).toBe(identity.fishId);
    expect(decodeFishBase64(identity.signingKey + '=', 32)).toBeNull();
    expect(decodeFishBase64('A'.repeat(42) + 'B', 32)).toBeNull();
  });
  it('counts Unicode code points and validates the signed card limits', async () => {
    const { signature, ...card } = fixture('valid.json');
    for (const [key, cap] of Object.entries({ fishName: 24, ownerAlias: 24, publicPersona: 60, greetingLine: 30 })) {
      expect(await verifyFishCard(reSign({ ...card, [key]: '🐋'.repeat(cap) }), card.fishId)).toBe(true);
      expect(await verifyFishCard(reSign({ ...card, [key]: '🐋'.repeat(cap + 1) }), card.fishId)).toBe(false);
    }
    for (const tags of [['a','b','c','d'], ['🐋'.repeat(13)]]) {
      expect(await verifyFishCard(reSign({ ...card, tags }), card.fishId)).toBe(false);
    }
    expect(await verifyFishCard(reSign({ ...card, extra: 'a'.repeat(8192) }), card.fishId)).toBe(false);
    expect(await verifyFishCard(reSign(card), '0'.repeat(20))).toBe(false);
  });
  it('rejects numbers that cannot be represented as exact JSON integers', () => {
    for (const value of [0.5, NaN, Infinity, 2**53]) expect(() => canonicalJson({ value })).toThrow(TypeError);
  });
});
