// Pure-JS Intl.Segmenter fallback for small-icu embedded Node builds (HarmonyOS).
// On Node compiled with --with-intl=small-icu, native Intl.Segmenter.prototype.segment()
// dereferences a null ICU BreakIterator and kills the host app process with SIGSEGV.
// Always check process.config.variables.icu_small BEFORE calling native Intl.Segmenter.

const RE_GRAPHEME_EXTEND = /^[\p{Mn}\p{Me}\p{Mc}\u200C]$/u;
const RE_WORD_CHAR = /^[\p{L}\p{N}_]/u;
const RE_HORIZONTAL_SPACE = /^[ \t\f\v\u00A0\u1680\u2000-\u200A\u202F\u205F\u3000]$/u;
const SENTENCE_TERMINATORS = new Set(['.', '!', '?', '。', '！', '？', '…']);
const SENTENCE_CLOSERS = new Set(['"', "'", '”', '’', ')', ']', '}', '）', '」', '』', '】', '》']);

function isSmallIcu(proc) {
  const flag = proc?.config?.variables?.icu_small;
  return flag === true || flag === 'true' || flag === 1;
}

function isRegionalIndicator(cp) {
  return cp >= 0x1F1E6 && cp <= 0x1F1FF;
}

function isSkinToneModifier(cp) {
  return cp >= 0x1F3FB && cp <= 0x1F3FF;
}

function isVariationSelector(cp) {
  return (cp >= 0xFE00 && cp <= 0xFE0F) || (cp >= 0xE0100 && cp <= 0xE01EF);
}

function isTagChar(cp) {
  return cp >= 0xE0020 && cp <= 0xE007F;
}

function isGraphemeExtend(cp, ch) {
  return isSkinToneModifier(cp) || isVariationSelector(cp) || isTagChar(cp) || RE_GRAPHEME_EXTEND.test(ch);
}

function isHan(cp) {
  return (cp >= 0x4E00 && cp <= 0x9FFF)
    || (cp >= 0x3400 && cp <= 0x4DBF)
    || (cp >= 0xF900 && cp <= 0xFAFF)
    || (cp >= 0x20000 && cp <= 0x2FA1F);
}

function isKana(cp) {
  return (cp >= 0x3040 && cp <= 0x309F)
    || (cp >= 0x30A0 && cp <= 0x30FF)
    || (cp >= 0xFF66 && cp <= 0xFF9F);
}

function isAsciiDigit(ch) {
  return ch >= '0' && ch <= '9';
}

function splitGraphemes(text) {
  const out = [];
  const len = text.length;
  let i = 0;
  while (i < len) {
    const start = i;
    const cp = text.codePointAt(i);
    i += cp > 0xFFFF ? 2 : 1;
    if (cp === 0x0D && i < len && text.charCodeAt(i) === 0x0A) {
      i += 1;
      out.push({ segment: text.slice(start, i), index: start, input: text });
      continue;
    }
    if (cp === 0x0A || cp === 0x0D) {
      out.push({ segment: text.slice(start, i), index: start, input: text });
      continue;
    }
    if (isRegionalIndicator(cp) && i < len) {
      const nextCp = text.codePointAt(i);
      if (isRegionalIndicator(nextCp)) i += 2;
    }
    while (i < len) {
      const nextCp = text.codePointAt(i);
      const nextStep = nextCp > 0xFFFF ? 2 : 1;
      if (nextCp === 0x200D) {
        i += nextStep;
        if (i < len) {
          const joinedCp = text.codePointAt(i);
          if (joinedCp !== 0x0A && joinedCp !== 0x0D) {
            i += joinedCp > 0xFFFF ? 2 : 1;
            continue;
          }
        }
        break;
      }
      const nextCh = text.slice(i, i + nextStep);
      if (isGraphemeExtend(nextCp, nextCh)) {
        i += nextStep;
        continue;
      }
      break;
    }
    out.push({ segment: text.slice(start, i), index: start, input: text });
  }
  return out;
}

function classifyWordGrapheme(item) {
  const seg = item.segment;
  if (seg === '\r\n' || seg === '\n' || seg === '\r') return 'newline';
  if (RE_HORIZONTAL_SPACE.test(seg)) return 'space';
  const cp = seg.codePointAt(0);
  if (isHan(cp)) return 'han';
  if (isKana(cp)) return 'kana';
  if (RE_WORD_CHAR.test(seg)) return 'word';
  return 'other';
}

function splitWords(text) {
  const graphemes = splitGraphemes(text);
  const out = [];
  let i = 0;
  while (i < graphemes.length) {
    const start = graphemes[i].index;
    const kind = classifyWordGrapheme(graphemes[i]);
    if (kind === 'han') {
      out.push({ segment: graphemes[i].segment, index: start, input: text, isWordLike: true });
      i += 1;
      continue;
    }
    if (kind === 'kana') {
      let end = start + graphemes[i].segment.length;
      i += 1;
      while (i < graphemes.length && classifyWordGrapheme(graphemes[i]) === 'kana') {
        end = graphemes[i].index + graphemes[i].segment.length;
        i += 1;
      }
      out.push({ segment: text.slice(start, end), index: start, input: text, isWordLike: true });
      continue;
    }
    if (kind === 'word') {
      let end = start + graphemes[i].segment.length;
      i += 1;
      while (i < graphemes.length) {
        const nextKind = classifyWordGrapheme(graphemes[i]);
        if (nextKind === 'word') {
          end = graphemes[i].index + graphemes[i].segment.length;
          i += 1;
          continue;
        }
        const seg = graphemes[i].segment;
        if ((seg === "'" || seg === '’') && i + 1 < graphemes.length && classifyWordGrapheme(graphemes[i + 1]) === 'word') {
          end = graphemes[i + 1].index + graphemes[i + 1].segment.length;
          i += 2;
          continue;
        }
        if (seg === '.' && i + 1 < graphemes.length
            && isAsciiDigit(text[end - 1]) && isAsciiDigit(graphemes[i + 1].segment[0])) {
          end = graphemes[i + 1].index + graphemes[i + 1].segment.length;
          i += 2;
          continue;
        }
        break;
      }
      out.push({ segment: text.slice(start, end), index: start, input: text, isWordLike: true });
      continue;
    }
    if (kind === 'space') {
      let end = start + graphemes[i].segment.length;
      i += 1;
      while (i < graphemes.length && classifyWordGrapheme(graphemes[i]) === 'space') {
        end = graphemes[i].index + graphemes[i].segment.length;
        i += 1;
      }
      out.push({ segment: text.slice(start, end), index: start, input: text, isWordLike: false });
      continue;
    }
    out.push({ segment: graphemes[i].segment, index: start, input: text, isWordLike: false });
    i += 1;
  }
  return out;
}

function splitSentences(text) {
  const out = [];
  const len = text.length;
  let start = 0;
  let i = 0;
  while (i < len) {
    const ch = text[i];
    if (ch === '\r' || ch === '\n') {
      if (ch === '\r' && i + 1 < len && text[i + 1] === '\n') i += 2;
      else i += 1;
      out.push({ segment: text.slice(start, i), index: start, input: text });
      start = i;
      continue;
    }
    if (SENTENCE_TERMINATORS.has(ch)) {
      if (ch === '.' && i > 0 && i + 1 < len && isAsciiDigit(text[i - 1]) && isAsciiDigit(text[i + 1])) {
        i += 1;
        continue;
      }
      while (i < len && SENTENCE_TERMINATORS.has(text[i])) i += 1;
      while (i < len && SENTENCE_CLOSERS.has(text[i])) i += 1;
      while (i < len && (text[i] === ' ' || text[i] === '\t')) i += 1;
      if (i < len && (text[i] === '\r' || text[i] === '\n')) {
        if (text[i] === '\r' && i + 1 < len && text[i + 1] === '\n') i += 2;
        else i += 1;
      }
      out.push({ segment: text.slice(start, i), index: start, input: text });
      start = i;
      continue;
    }
    i += 1;
  }
  if (start < len) {
    out.push({ segment: text.slice(start, len), index: start, input: text });
  }
  return out;
}

function segmentText(text, granularity) {
  if (granularity === 'word') return splitWords(text);
  if (granularity === 'sentence') return splitSentences(text);
  return splitGraphemes(text);
}

function canonicalizeLocales(locales, intl) {
  if (locales === undefined) return [];
  const list = typeof locales === 'string' ? [locales] : Array.from(locales);
  if (typeof intl?.getCanonicalLocales === 'function') {
    return intl.getCanonicalLocales(list);
  }
  const seen = new Set();
  const result = [];
  for (const raw of list) {
    if (typeof raw !== 'string' && (typeof raw !== 'object' || raw === null)) {
      throw new TypeError('Language ID should be string or object');
    }
    const tag = String(raw);
    if (!/^[A-Za-z]{2,8}(?:-[A-Za-z0-9]{1,8})*$/.test(tag)) {
      throw new RangeError(`Incorrect locale information provided: ${tag}`);
    }
    if (!seen.has(tag)) {
      seen.add(tag);
      result.push(tag);
    }
  }
  return result;
}

function validateOptions(options) {
  if (options !== undefined && (options === null || (typeof options !== 'object' && typeof options !== 'function'))) {
    throw new TypeError('Options must be an object');
  }
  const opts = options ?? {};
  if (opts.localeMatcher !== undefined) {
    const matcher = String(opts.localeMatcher);
    if (matcher !== 'lookup' && matcher !== 'best fit') {
      throw new RangeError(`Value ${matcher} out of range for Intl.Segmenter options property localeMatcher`);
    }
  }
  const granularity = opts.granularity === undefined ? 'grapheme' : String(opts.granularity);
  if (granularity !== 'grapheme' && granularity !== 'word' && granularity !== 'sentence') {
    throw new RangeError(`Value ${granularity} out of range for Intl.Segmenter options property granularity`);
  }
  return granularity;
}

export function createFallbackSegmenter(intl = globalThis.Intl) {
  class FallbackSegments {
    #text;
    #granularity;
    #items = null;

    constructor(text, granularity) {
      this.#text = text;
      this.#granularity = granularity;
    }

    #list() {
      if (this.#items === null) this.#items = segmentText(this.#text, this.#granularity);
      return this.#items;
    }

    containing(index) {
      let target = Number(index);
      if (Number.isNaN(target) || target === 0) target = 0;
      else if (Number.isFinite(target)) target = Math.trunc(target);
      if (target < 0 || target >= this.#text.length) return undefined;
      const items = this.#list();
      let low = 0;
      let high = items.length - 1;
      while (low <= high) {
        const mid = (low + high) >>> 1;
        const entry = items[mid];
        const end = entry.index + entry.segment.length;
        if (target < entry.index) high = mid - 1;
        else if (target >= end) low = mid + 1;
        else return { ...entry };
      }
      return undefined;
    }

    [Symbol.iterator]() {
      const items = this.#list();
      let cursor = 0;
      return {
        next() {
          if (cursor < items.length) return { value: { ...items[cursor++] }, done: false };
          return { value: undefined, done: true };
        },
        [Symbol.iterator]() {
          return this;
        },
        [Symbol.toStringTag]: 'Segmenter String Iterator',
      };
    }
  }

  class FallbackSegmenter {
    #locale;
    #granularity;

    constructor(locales, options) {
      if (!new.target) throw new TypeError("Constructor Intl.Segmenter requires 'new'");
      const requested = canonicalizeLocales(locales, intl);
      this.#granularity = validateOptions(options);
      this.#locale = requested[0] ?? 'en';
    }

    resolvedOptions() {
      return { locale: this.#locale, granularity: this.#granularity };
    }

    segment(input) {
      return new FallbackSegments(String(input), this.#granularity);
    }

    static supportedLocalesOf(locales, options) {
      if (options !== undefined && (options === null || (typeof options !== 'object' && typeof options !== 'function'))) {
        throw new TypeError('Options must be an object');
      }
      if (options?.localeMatcher !== undefined) {
        const matcher = String(options.localeMatcher);
        if (matcher !== 'lookup' && matcher !== 'best fit') {
          throw new RangeError(`Value ${matcher} out of range for Intl.Segmenter options property localeMatcher`);
        }
      }
      return canonicalizeLocales(locales, intl);
    }
  }

  Object.defineProperty(FallbackSegmenter, 'name', { value: 'Segmenter', configurable: true });
  Object.defineProperty(FallbackSegmenter.prototype, Symbol.toStringTag, {
    value: 'Intl.Segmenter',
    configurable: true,
  });
  return FallbackSegmenter;
}

export function needsSegmenterFallback({ intl = globalThis.Intl, proc = globalThis.process } = {}) {
  if (typeof intl !== 'object' || intl === null) return false;
  // Never probe native Intl.Segmenter under small-icu: segment() crashes with SIGSEGV.
  if (isSmallIcu(proc)) return true;
  if (typeof intl.Segmenter !== 'function') return true;
  try {
    const probe = new intl.Segmenter('en', { granularity: 'grapheme' });
    const segments = probe.segment('a');
    if (typeof segments?.containing !== 'function') return true;
    const first = segments.containing(0);
    if (!first || first.segment !== 'a' || first.index !== 0) return true;
    let count = 0;
    for (const _ of segments) count += 1;
    return count !== 1;
  } catch {
    return true;
  }
}

export function installIntlSegmenterFallback({ intl = globalThis.Intl, proc = globalThis.process } = {}) {
  if (!needsSegmenterFallback({ intl, proc })) return false;
  const FallbackSegmenter = createFallbackSegmenter(intl);
  Object.defineProperty(intl, 'Segmenter', {
    value: FallbackSegmenter,
    writable: true,
    enumerable: false,
    configurable: true,
  });
  return true;
}

installIntlSegmenterFallback();
