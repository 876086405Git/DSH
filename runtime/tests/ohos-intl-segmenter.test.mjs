import assert from 'node:assert/strict';
import { execFileSync } from 'node:child_process';
import { mkdtempSync, readFileSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join, resolve } from 'node:path';
import test from 'node:test';
import { fileURLToPath, pathToFileURL } from 'node:url';

import {
  createFallbackSegmenter,
  installIntlSegmenterFallback,
  needsSegmenterFallback,
} from '../ohos/intl-segmenter.mjs';

const REPO_ROOT = resolve(fileURLToPath(new URL('../..', import.meta.url)));
const PRELOAD_PATH = join(REPO_ROOT, 'runtime/ohos/preload.mjs');

test('small-icu replaces Intl.Segmenter without ever invoking native Segmenter', () => {
  let nativeTouched = 0;
  class PoisonNativeSegmenter {
    constructor() {
      nativeTouched += 1;
      throw new Error('native small-icu Segmenter must never be touched');
    }
    segment() {
      nativeTouched += 1;
      throw new Error('native small-icu segment() would SIGSEGV');
    }
  }
  const fakeIntl = {
    Segmenter: PoisonNativeSegmenter,
    getCanonicalLocales: Intl.getCanonicalLocales.bind(Intl),
  };
  const fakeProc = { config: { variables: { icu_small: true } } };

  assert.equal(needsSegmenterFallback({ intl: fakeIntl, proc: fakeProc }), true);
  assert.equal(nativeTouched, 0, 'detection must short-circuit on icu_small before touching native Segmenter');

  const installed = installIntlSegmenterFallback({ intl: fakeIntl, proc: fakeProc });
  assert.equal(installed, true);
  assert.equal(nativeTouched, 0);
  assert.notEqual(fakeIntl.Segmenter, PoisonNativeSegmenter);

  const seg = new fakeIntl.Segmenter('zh-CN', { granularity: 'grapheme' });
  assert.deepEqual([...seg.segment('你好😀')].map(s => s.segment), ['你', '好', '😀']);
});

test('missing Intl.Segmenter installs fallback', () => {
  const fakeIntl = { getCanonicalLocales: Intl.getCanonicalLocales.bind(Intl) };
  const fakeProc = { config: { variables: { icu_small: false } } };

  assert.equal(needsSegmenterFallback({ intl: fakeIntl, proc: fakeProc }), true);
  assert.equal(installIntlSegmenterFallback({ intl: fakeIntl, proc: fakeProc }), true);
  assert.equal(typeof fakeIntl.Segmenter, 'function');
  assert.deepEqual([...new fakeIntl.Segmenter().segment('ab')].map(s => s.segment), ['a', 'b']);
});

test('throwing Intl.Segmenter (constructor, segment, or iterator) falls back safely', () => {
  const brokenVariants = [
    class ThrowingCtor {
      constructor() {
        throw new RangeError('missing ICU break data');
      }
    },
    class ThrowingSegment {
      segment() {
        throw new Error('BreakIterator unavailable');
      }
    },
    class ThrowingIterator {
      segment() {
        return {
          containing: () => ({ segment: 'a', index: 0, input: 'a' }),
          [Symbol.iterator]() {
            throw new Error('iterator failed');
          },
        };
      }
    },
  ];
  const fakeProc = { config: { variables: { icu_small: false } } };

  for (const Broken of brokenVariants) {
    const fakeIntl = {
      Segmenter: Broken,
      getCanonicalLocales: Intl.getCanonicalLocales.bind(Intl),
    };
    assert.equal(needsSegmenterFallback({ intl: fakeIntl, proc: fakeProc }), true, Broken.name);
    assert.equal(installIntlSegmenterFallback({ intl: fakeIntl, proc: fakeProc }), true, Broken.name);
    assert.notEqual(fakeIntl.Segmenter, Broken);
    const out = [...new fakeIntl.Segmenter('en', { granularity: 'word' }).segment('hello world')];
    assert.deepEqual(
      out.map(({ segment, isWordLike }) => ({ segment, isWordLike })),
      [
        { segment: 'hello', isWordLike: true },
        { segment: ' ', isWordLike: false },
        { segment: 'world', isWordLike: true },
      ],
    );
  }
});

test('full-ICU healthy Intl.Segmenter is preserved untouched', () => {
  const original = Intl.Segmenter;
  const fakeIntl = {
    Segmenter: original,
    getCanonicalLocales: Intl.getCanonicalLocales.bind(Intl),
  };
  const fakeProc = { config: { variables: { icu_small: false } } };

  assert.equal(needsSegmenterFallback({ intl: fakeIntl, proc: fakeProc }), false);
  assert.equal(installIntlSegmenterFallback({ intl: fakeIntl, proc: fakeProc }), false);
  assert.equal(fakeIntl.Segmenter, original);
});

test('fallback grapheme segmentation handles CRLF, combining marks, emoji, ZWJ, flags, and CJK', () => {
  const Segmenter = createFallbackSegmenter(Intl);
  const seg = new Segmenter('zh-CN', { granularity: 'grapheme' });

  assert.deepEqual([...seg.segment('')], []);

  const input = 'a\r\ne\u0301你好😀👍🏽👨‍👩‍👧‍👦🇨🇳🇺🇸';
  const parts = [...seg.segment(input)];
  assert.deepEqual(parts.map(p => p.segment), [
    'a', '\r\n', 'e\u0301', '你', '好', '😀', '👍🏽', '👨‍👩‍👧‍👦', '🇨🇳', '🇺🇸',
  ]);
  assert.equal(parts.map(p => p.segment).join(''), input);
  for (const part of parts) {
    assert.equal(part.input, input);
    assert.equal(Object.hasOwn(part, 'isWordLike'), false);
    assert.equal(input.slice(part.index, part.index + part.segment.length), part.segment);
  }
});

test('fallback word segmentation reports isWordLike and contiguous UTF-16 offsets', () => {
  const Segmenter = createFallbackSegmenter(Intl);
  const seg = new Segmenter('zh-CN', { granularity: 'word' });
  const input = "Hello, don't stop! 你好 3.14 こんにちは";
  const parts = [...seg.segment(input)];

  assert.equal(parts.map(p => p.segment).join(''), input);
  assert.deepEqual(
    parts.map(({ segment, isWordLike }) => ({ segment, isWordLike })),
    [
      { segment: 'Hello', isWordLike: true },
      { segment: ',', isWordLike: false },
      { segment: ' ', isWordLike: false },
      { segment: "don't", isWordLike: true },
      { segment: ' ', isWordLike: false },
      { segment: 'stop', isWordLike: true },
      { segment: '!', isWordLike: false },
      { segment: ' ', isWordLike: false },
      { segment: '你', isWordLike: true },
      { segment: '好', isWordLike: true },
      { segment: ' ', isWordLike: false },
      { segment: '3.14', isWordLike: true },
      { segment: ' ', isWordLike: false },
      { segment: 'こんにちは', isWordLike: true },
    ],
  );
  let expectedIndex = 0;
  for (const part of parts) {
    assert.equal(part.index, expectedIndex);
    assert.equal(part.input, input);
    expectedIndex += part.segment.length;
  }
});

test('fallback sentence segmentation handles CJK, decimals, quotes, and newlines', () => {
  const Segmenter = createFallbackSegmenter(Intl);
  const seg = new Segmenter('zh-CN', { granularity: 'sentence' });
  const input = 'Version 2.1.0 is live! “你好。”\nNext line';
  const parts = [...seg.segment(input)];

  assert.deepEqual(parts.map(p => p.segment), [
    'Version 2.1.0 is live! ',
    '“你好。”\n',
    'Next line',
  ]);
  assert.equal(parts.map(p => p.segment).join(''), input);
  for (const part of parts) {
    assert.equal(Object.hasOwn(part, 'isWordLike'), false);
    assert.equal(input.slice(part.index, part.index + part.segment.length), part.segment);
  }
});

test('fallback containing(), resolvedOptions(), supportedLocalesOf(), and ECMA-402 validation', () => {
  const Segmenter = createFallbackSegmenter(Intl);

  assert.throws(() => Segmenter(), TypeError);
  assert.throws(() => new Segmenter('en', null), TypeError);
  assert.throws(() => new Segmenter('en', { granularity: 'line' }), RangeError);
  assert.throws(() => new Segmenter('en', { localeMatcher: 'invalid' }), RangeError);
  assert.throws(() => Segmenter.supportedLocalesOf('en', { localeMatcher: 'invalid' }), RangeError);

  const defaultSeg = new Segmenter();
  assert.deepEqual(defaultSeg.resolvedOptions(), { locale: 'en', granularity: 'grapheme' });
  assert.equal(Object.prototype.toString.call(defaultSeg), '[object Intl.Segmenter]');
  assert.deepEqual(Segmenter.supportedLocalesOf(['zh-cn', 'en-us']), ['zh-CN', 'en-US']);

  // Non-string input coerces via ToString.
  assert.deepEqual([...defaultSeg.segment(123)].map(s => s.segment), ['1', '2', '3']);

  // containing() resolves both UTF-16 code units of a surrogate pair to the same cluster.
  const segments = defaultSeg.segment('A😀B');
  assert.deepEqual(segments.containing(0), { segment: 'A', index: 0, input: 'A😀B' });
  assert.deepEqual(segments.containing(1), { segment: '😀', index: 1, input: 'A😀B' });
  assert.deepEqual(segments.containing(2), { segment: '😀', index: 1, input: 'A😀B' });
  assert.deepEqual(segments.containing(3), { segment: 'B', index: 3, input: 'A😀B' });
  assert.deepEqual(segments.containing(1.9), { segment: '😀', index: 1, input: 'A😀B' });
  assert.deepEqual(segments.containing(Number.NaN), { segment: 'A', index: 0, input: 'A😀B' });
  assert.equal(segments.containing(-1), undefined);
  assert.equal(segments.containing(4), undefined);
  assert.equal(segments.containing(Number.POSITIVE_INFINITY), undefined);
  assert.equal(defaultSeg.segment('').containing(0), undefined);

  // Returned segment objects are fresh copies and Segments is re-iterable.
  const copy = segments.containing(0);
  copy.segment = 'MUTATED';
  assert.equal(segments.containing(0).segment, 'A');
  assert.equal([...segments].length, 3);
  assert.equal([...segments].length, 3);
});

test('preload.mjs protects normal mode, safe mode, and Worker threads under simulated small-icu', () => {
  const dir = mkdtempSync(join(tmpdir(), 'dsh-ohos-segmenter-'));
  try {
    const setupPreload = join(dir, 'simulate-small-icu.mjs');
    writeFileSync(setupPreload, `
      const vars = { ...process.config.variables, icu_small: true };
      Object.defineProperty(process, 'config', {
        value: { ...process.config, variables: vars },
        configurable: true,
      });
      globalThis.__poisonCalls = 0;
      Object.defineProperty(Intl, 'Segmenter', {
        value: class PoisonSmallIcuSegmenter {
          constructor() { globalThis.__poisonCalls += 1; throw new Error('SIGSEGV simulation'); }
          segment() { globalThis.__poisonCalls += 1; throw new Error('SIGSEGV simulation'); }
        },
        writable: true,
        enumerable: false,
        configurable: true,
      });
    `);

    const probeMain = join(dir, 'probe-main.mjs');
    writeFileSync(probeMain, `
      import { Worker } from 'node:worker_threads';
      const seg = new Intl.Segmenter('zh-CN', { granularity: 'grapheme' });
      const mainParts = [...seg.segment('模型😀')].map(s => s.segment);
      const workerResult = await new Promise((resolve, reject) => {
        const w = new Worker(\`
          import { parentPort } from 'node:worker_threads';
          const s = new Intl.Segmenter('en', { granularity: 'word' });
          parentPort.postMessage({
            poisonCalls: globalThis.__poisonCalls,
            words: [...s.segment('ok 模型')].map(x => [x.segment, x.isWordLike]),
          });
        \`, { eval: true });
        w.once('message', resolve);
        w.once('error', reject);
      });
      process.stdout.write(JSON.stringify({
        argv: process.argv.slice(2),
        poisonCalls: globalThis.__poisonCalls,
        mainParts,
        workerResult,
      }));
    `);

    const scenarios = [
      ['normal', ['web']],
      ['safe', ['--profile', 'dsh-app-safe', '--from-default-profile', 'web']],
    ];
    for (const [label, tailArgs] of scenarios) {
      const stdout = execFileSync(
        process.execPath,
        [
          '--import', pathToFileURL(setupPreload).href,
          '--import', pathToFileURL(PRELOAD_PATH).href,
          probeMain,
          ...tailArgs,
        ],
        { encoding: 'utf8', timeout: 15_000 },
      );
      const result = JSON.parse(stdout);
      assert.deepEqual(result.argv, tailArgs, label);
      assert.equal(result.poisonCalls, 0, `${label}: native small-icu Segmenter must not be called`);
      assert.deepEqual(result.mainParts, ['模', '型', '😀'], label);
      assert.equal(result.workerResult.poisonCalls, 0, `${label}: worker must not call native small-icu Segmenter`);
      assert.deepEqual(
        result.workerResult.words,
        [['ok', true], [' ', false], ['模', true], ['型', true]],
        label,
      );
    }
  } finally {
    rmSync(dir, { recursive: true, force: true });
  }
});

test('OHOS host, runtime composer, and iOS specialization stay wired to intl-segmenter preload', () => {
  const preload = readFileSync(PRELOAD_PATH, 'utf8');
  const lines = preload.split(/\r?\n/).filter(l => l.trim().startsWith('await import('));
  assert.equal(lines[0], "await import('./intl-segmenter.mjs');");
  // Keep exact anchors required by tooling/ios/specialize-runtime.py.
  assert.equal(preload.split("await import('./publication/preload.mjs');").length - 1, 1);
  assert.equal(preload.split("await import('./local-web-preload.mjs');").length - 1, 1);

  const composer = readFileSync(join(REPO_ROOT, 'runtime/ohos/package/compose-runtime.py'), 'utf8');
  assert.match(composer, /'intl-segmenter\.mjs'/);

  // Confirm host_core.cpp passes preload.mjs before both normal and safe_mode branches.
  const hostCore = readFileSync(join(REPO_ROOT, 'app/ohos/entry/src/main/cpp/host_core.cpp'), 'utf8');
  const preloadPos = hostCore.indexOf('"runtime/ohos/preload.mjs"');
  const safePos = hostCore.indexOf('if (options.safe_mode)');
  assert.ok(preloadPos > 0 && safePos > preloadPos, 'safe_mode must run after preload.mjs is added to argv');
});
