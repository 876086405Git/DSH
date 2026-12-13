import assert from 'node:assert/strict';
import { createHash } from 'node:crypto';
import { statSync } from 'node:fs';
import { createRequire } from 'node:module';
import { dirname, resolve, sep } from 'node:path';
import test from 'node:test';
import { brotliCompressSync } from 'node:zlib';

const prefix = process.env.DSH_TEST_PREFIX ?? process.env.DSH_PREFIX;

test('brotli decodes with the same shared word dictionary', { skip: !prefix }, () => {
  const require = createRequire(resolve(prefix, 'package.json'));
  const decompress = require('brotli/decompress.js');
  const data = require('brotli/dec/dictionary.js');
  const words = data.dictionary;
  assert.equal(Object.getPrototypeOf(words), Uint8Array.prototype);
  assert.equal(words.byteOffset, 0);
  assert.equal(words.buffer.byteLength, 122784);
  assert.equal(words.byteLength, 122784);
  assert.equal(createHash('sha256').update(words).digest('hex'),
    '20e42eb1b511c21806d4d227d07e5dd06877d8ce7b3a817f378f313653f35c70');
  for (const text of [
    'The compression dictionary contains common words and phrases.',
    '中文与 Unicode 🙂 Привет مرحبا'.repeat(100),
    '',
  ]) {
    const sample = Buffer.from(text);
    assert.deepEqual(Buffer.from(decompress(brotliCompressSync(sample))), sample);
  }
  data.init();
  assert.equal(data.dictionary, words);

  // Count the decoder's loaded sources, including transitive dictionary imports.
  // Both packed implementations fit this budget; the literal dictionary does not.
  const packageRoot = dirname(require.resolve('brotli/package.json')) + sep;
  const loadedBytes = Object.keys(require.cache)
    .filter(path => path.startsWith(packageRoot) && path.endsWith('.js'))
    .reduce((total, path) => total + statSync(path).size, 0);
  assert.ok(loadedBytes < 200_000, `brotli loaded ${loadedBytes} source bytes`);
});
