import { createHash } from 'node:crypto';
import { readFileSync } from 'node:fs';
import { expect, it } from 'vitest';
import { canonicalJson } from '../src/fish-canonical';

const fixtures = new URL('./fixtures/fish-card/canonical-boundaries.json', import.meta.url);
const vectors = JSON.parse(readFileSync(fixtures, 'utf8'));
for (const { name, value, canonical, sha256 } of vectors) {
  it('canonical JSON / ' + name, () => {
    const text = canonicalJson(value);
    expect(text).toBe(canonical);
    expect(createHash('sha256').update(text, 'utf8').digest('hex')).toBe(sha256);
  });
}
