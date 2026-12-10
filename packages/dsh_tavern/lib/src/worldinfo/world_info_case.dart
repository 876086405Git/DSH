// Limited default lowercase for world-info plaintext matching.
// Unicode SpecialCasing supplies U+0130 and Final_Sigma; context properties
// come from the runtime. Five UnicodeData ranges add Cherokee, Mtavruli and
// Adlam; other mappings retain the runtime's existing lowercase.
// This is not a complete, version-pinned JavaScript lowercase implementation.
// https://www.unicode.org/Public/17.0.0/ucd/SpecialCasing.txt
// https://www.unicode.org/Public/17.0.0/ucd/UnicodeData.txt
// https://www.unicode.org/versions/Unicode17.0.0/core-spec/chapter-3/#G33992

final _caseIgnorable = RegExp(r'\p{Case_Ignorable}', unicode: true);
final _cased = RegExp(r'\p{Cased}', unicode: true);

enum _CaseContext { ignored, cased, boundary }

String lowercaseWorldInfoPlain(String text) {
  final firstSpecial = _findFirstSpecialCase(text);
  if (firstSpecial < 0) {
    return text.toLowerCase();
  }

  // Keep original UTF-16 offsets: no encoding, normalization or reconstruction
  // of unpaired surrogates. Context is always read from the original input.
  final output = StringBuffer();
  var plainStart = 0;
  var offset = firstSpecial;
  while (offset < text.length) {
    final start = offset;
    final first = text.codeUnitAt(offset++);
    if (_highSurrogate(first) && offset < text.length && _lowSurrogate(text.codeUnitAt(offset))) {
      offset++;
    }
    final String? replacement;
    if (first == 0x0130) {
      replacement = 'i\u0307';
    } else if (first == 0x03a3) {
      replacement = _isFinalSigma(text, start, offset) ? '\u03c2' : '\u03c3';
    } else if (offset == start + 1 && _surrogate(first)) {
      replacement = text.substring(start, offset);
    } else if (first >= 0x13a0) {
      final codePoint = offset == start + 1 ? first : _surrogateCodePoint(first, text.codeUnitAt(start + 1));
      final family = _familyLowercase(codePoint);
      replacement = family == null ? null : String.fromCharCode(family);
    } else {
      replacement = null;
    }
    if (replacement != null) {
      if (start > plainStart) output.write(text.substring(plainStart, start).toLowerCase());
      output.write(replacement);
      plainStart = offset;
    }
  }
  if (plainStart < text.length) output.write(text.substring(plainStart).toLowerCase());
  return output.toString();
}

int _findFirstSpecialCase(String text) {
  final len = text.length;
  for (var index = 0; index < len; index++) {
    final c = text.codeUnitAt(index);
    if (c < 0x0130) continue;
    if (c == 0x0130 || c == 0x03a3) return index;
    if (c >= 0x13a0) {
      if (_highSurrogate(c) && index + 1 < len && _lowSurrogate(text.codeUnitAt(index + 1))) {
        if (_familyLowercase(_surrogateCodePoint(c, text.codeUnitAt(index + 1))) != null) {
          return index;
        }
        index++;
      } else if (_familyLowercase(c) != null) {
        return index;
      }
    }
  }
  return -1;
}

bool _isFinalSigma(String text, int start, int end) {
  var hasCasedBefore = false;
  var pos = start;
  while (pos > 0) {
    final tokenEnd = pos;
    final last = text.codeUnitAt(--pos);
    if (_lowSurrogate(last) && pos > 0 && _highSurrogate(text.codeUnitAt(pos - 1))) {
      pos--;
    }
    final kind = _classifyCaseContext(text, pos, tokenEnd);
    if (kind == _CaseContext.ignored) continue;
    hasCasedBefore = kind == _CaseContext.cased;
    break;
  }
  if (!hasCasedBefore) return false;

  pos = end;
  while (pos < text.length) {
    final tokenStart = pos;
    final first = text.codeUnitAt(pos++);
    if (_highSurrogate(first) && pos < text.length && _lowSurrogate(text.codeUnitAt(pos))) {
      pos++;
    }
    final kind = _classifyCaseContext(text, tokenStart, pos);
    if (kind == _CaseContext.ignored) continue;
    return kind != _CaseContext.cased;
  }
  return true;
}

_CaseContext _classifyCaseContext(String text, int start, int end) {
  if (end == start + 1 && _surrogate(text.codeUnitAt(start))) {
    return _CaseContext.boundary;
  }
  final token = text.substring(start, end);
  // These properties overlap (for example U+0345); Case_Ignorable must win.
  if (_caseIgnorable.hasMatch(token)) return _CaseContext.ignored;
  if (_cased.hasMatch(token)) return _CaseContext.cased;
  return _CaseContext.boundary;
}

int? _familyLowercase(int value) {
  if (value >= 0x13a0 && value <= 0x13ef) {
    return value + 0x97d0;
  }
  if (value >= 0x13f0 && value <= 0x13f5) {
    return value + 8;
  }
  if ((value >= 0x1c90 && value <= 0x1cba) || (value >= 0x1cbd && value <= 0x1cbf)) {
    return value - 0xbc0;
  }
  if (value >= 0x1e900 && value <= 0x1e921) {
    return value + 0x22;
  }
  return null;
}

int _surrogateCodePoint(int high, int low) => 0x10000 + ((high - 0xd800) << 10) + low - 0xdc00;

bool _highSurrogate(int value) => value >= 0xd800 && value <= 0xdbff;
bool _lowSurrogate(int value) => value >= 0xdc00 && value <= 0xdfff;
bool _surrogate(int value) => value >= 0xd800 && value <= 0xdfff;
