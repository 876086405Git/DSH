import test from 'node:test';
import assert from 'node:assert/strict';
import { webFixture as fixture } from './support/web-tools-fixture.mjs';
const footer = '\n\n(Content truncated. Fetch a more specific URL or section for the full text.)';

for (const type of ['text/plain', 'text/html']) {
  for (const [label, cap, input, expected, truncated] of [
    ['split pair', 8, 'a'.repeat(7) + '🙂tail', 'a'.repeat(7), true],
    ['fractional split', 8.75, 'a'.repeat(7) + '🙂tail', 'a'.repeat(7), true],
    ['pair fits', 8, 'a'.repeat(6) + '🙂tail', 'a'.repeat(6) + '🙂', true],
    ['exact pair', 8, 'a'.repeat(6) + '🙂', 'a'.repeat(6) + '🙂', false],
    ['fractional ASCII', 8.75, 'abcdefghijkl', 'abcdefgh', true],
    ['sub-unit positive cap', 0.75, '🙂tail', '', true],
  ]) {
    test(`provider ${type}: ${label}`, async t => {
      const f = await fixture(t, { bodyCap: cap });
      f.set(input, type);
      const result = await f.fetch();
      assert.equal(result.body.content, expected);
      assert.equal(result.body.content.isWellFormed(), true);
      assert.equal(result.truncated, truncated);
      assert.ok(result.body.content.length <= cap);
      assert.equal(result.body.kind, type === 'text/html' ? 'html' : 'text');
      assert.equal(f.requests(), 1);
    });
  }
}

test('public tool final prefix preserves pair boundary before footer', async t => {
  const f = await fixture(t);
  const retained = 'a'.repeat(512 - 78 - f.header.length - 1);
  f.set(retained + '🙂' + 'z'.repeat(512));
  const result = await f.execute();
  assert.equal(result.content[0].text, f.header + retained + footer);
  assert.equal(result.content[0].text.isWellFormed(), true);
  assert.ok(result.content[0].text.length <= 512);
  assert.equal(result.meta.truncated, true);
});

test('public tool HTML source boundary preserves a valid decoded scalar', async t => {
  const f = await fixture(t);
  f.set('<!--' + 'x'.repeat(504) + '-->' + '🙂tail', 'text/html');
  const result = await f.execute();
  assert.equal(result.content[0].text, f.header + footer);
  assert.equal(result.content[0].text.isWellFormed(), true);
  assert.equal(result.meta.truncated, true);
});

test('public tool small ASCII header cap stays unchanged', async t => {
  const f = await fixture(t, { outputCap: 40 });
  f.set('ordinary complete body');
  const result = await f.execute();
  assert.equal(result.content[0].text, f.header.slice(0, 40));
  assert.equal(result.meta.truncated, true);
});

test('public tool complete Unicode body has no truncation notice', async t => {
  const f = await fixture(t);
  f.set('普通🙂正文');
  const result = await f.execute();
  assert.equal(result.content[0].text, f.header + '普通🙂正文');
  assert.equal(result.meta.truncated, false);
});

test('provider default 100000 cap preserves boundary on ordinary HTTP text', async t => {
  const f = await fixture(t, { bodyCap: null });
  f.set('a'.repeat(99999) + '🙂tail');
  const result = await f.fetch();
  assert.equal(result.body.content, 'a'.repeat(99999));
  assert.equal(result.body.content.isWellFormed(), true);
  assert.equal(result.truncated, true);
});
