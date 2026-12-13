import 'dart:convert';

import 'package:flutter/widgets.dart' show StringCharacters;

import '../../diagnostics/ansi.dart';
import '../../diagnostics/redact.dart';
import '../../diagnostics/secret_mask.dart' show findSecrets;
import 'social_types.dart' show SocialException, SocialFailure;

typedef SocialModel = Future<String> Function({
  required String system,
  required String input,
  required int maxTokens,
  Future<void>? cancelled,
});

/// The provider could not supply a usable reply. Both social actions report this in their own UI.
class SocialReplyUnavailable implements Exception {
  const SocialReplyUnavailable();
}

const _emailLocal = r"[\p{L}\p{M}\p{N}_.!#$%&'*+/=?^`{|}~-]";
const _emailTail = r'@[\p{L}\p{M}\p{N}_-]+(?:\.[\p{L}\p{M}\p{N}_-]+)+';
// Keep failed local runs whole instead of searching again from each suffix.
final _emailScan = RegExp('($_emailLocal+$_emailTail)|$_emailLocal+', unicode: true);
// One local character is enough to check for a match without retrying a long prefix.
final _emailMarker = RegExp('$_emailLocal$_emailTail', unicode: true);
const _urlBodyChar = r'''[^\s<>"'，。！？；、]''';
final _urlMarker = RegExp(r'(?:://|\bwww[.．｡])' '$_urlBodyChar', caseSensitive: false);
// Keep failed word runs whole without skipping later URLs.
final _urlScan = RegExp(r'((?:[a-z][\w+.-]*://|\bwww[.．｡])' '$_urlBodyChar+)' r'|[a-z]\w*', caseSensitive: false);
// A host and slash together distinguish a written web link from notes.md.
// Domains can use fullwidth and halfwidth dots as label separators.
const _domainLabel = r'[\p{L}\p{N}](?:[\p{L}\p{M}\p{N}-]{0,61}[\p{L}\p{M}\p{N}])?';
final _hostPath = RegExp(
  r'(?<![\p{L}\p{M}\p{N}_.@．｡-])'
  '(?:$_domainLabel[.．｡])+'
  r'''(?:[\p{L}][\p{L}\p{M}]{1,62}|xn--[a-z\d-]{2,59})(?::[0-9]{1,5})?/[^\s<>"'，。！？；、]*''',
  unicode: true,
  caseSensitive: false,
);
final _hostDot = RegExp(r'[.．｡]');
// Avoid retrying the suffix from within the same punctuation run.
const _trailingPunctuationClass = r'[.,!?:;)\]}）】》」』]';
final _trailingPunctuation = RegExp('(?<!$_trailingPunctuationClass)$_trailingPunctuationClass+' r'$');
RegExp _phoneRule(String space, String count) => RegExp(
  r'(?<![a-z\d\uff10-\uff19])(?:\+?[\d\uff10-\uff19](?:[().\u2011\u2013-]|' +
      space +
      r')*)' +
      count +
      r'[\d\uff10-\uff19](?![a-z\d\uff10-\uff19])',
  caseSensitive: false,
);
final _phone = _phoneRule(r'[^\S\t\r\n\u000b\u000c\u0085\u2028\u2029]', '{6,14}');
final _digitsAcrossTabs = _phoneRule(r'[^\S\r\n\u000b\u000c\u0085\u2028\u2029]', '{6,}');
final _phoneDigit = RegExp(r'[\d\uff10-\uff19]');

/// A tab can stand between two numbers or split the groups of one. Numbers
/// side by side are masked one by one; any other run across tabs goes as one.
String _maskPhones(String text) => text
    .replaceAllMapped(_digitsAcrossTabs, (m) {
      final run = m[0]!;
      final apart = run.split('\t').every((cell) => _phoneDigit.allMatches(cell).length >= 7);
      return apart ? run : redactionMark;
    })
    .replaceAll(_phone, redactionMark);
// A bare slash can join Unicode words; multiple segments remain path candidates.
final _path = RegExp(
  r'''(?:[A-Za-z]:[\\/]|\\\\|(?<![\w<])(?:~|\.{1,2})/'''
  r'''|(?<![\w<])/(?=[^\s\x00-\x1f<>"'，。！？；、]*/)'''
  r'''|(?<![\p{L}\p{M}\p{N}_<])/)[^\s\x00-\x1f<>"'，。！？；、]+''',
  unicode: true,
);
final _quotedPath = RegExp(r'''(["'])(?:[a-z]:[\\/]|\\\\|(?:~|\.{1,2})?/)[^\r\n]*?\1''', caseSensitive: false);
final _privateKey = RegExp(r'-----BEGIN [A-Z0-9 ]*PRIVATE KEY-----[\s\S]*?(?:-----END [A-Z0-9 ]*PRIVATE KEY-----|$)');
final _residual = RegExp(
  r'(?:-----BEGIN [A-Z0-9 ]*PRIVATE KEY|(?:密码|口令|密钥|手机号|手机号码|邮箱)\s*[:：=]\s*[^•\s])',
  caseSensitive: false,
);
final _punctuation = RegExp(r'[。！？；，、.!?;,:：…]');

String _maskWithPunctuation(Match match) => '$redactionMark${_trailingPunctuation.stringMatch(match[0]!) ?? ''}';

String _maskContacts(String text) {
  var cleaned = text.replaceAll(_privateKey, redactionMark);
  final at = cleaned.indexOf('@');
  if (at >= 0 && cleaned.indexOf('.', at + 1) >= 0 && _emailMarker.hasMatch(cleaned)) {
    cleaned = cleaned.replaceAllMapped(_emailScan, (match) => match[1] == null ? match[0]! : redactionMark);
  }
  if (_urlMarker.hasMatch(cleaned)) {
    cleaned = cleaned.replaceAllMapped(
      _urlScan,
      (match) => match[1] == null ? match[0]! : _maskWithPunctuation(match),
    );
  }
  // A host/path link needs a dot before a slash. A local filename may end in .txt.
  final dot = cleaned.indexOf(_hostDot);
  if (dot >= 0 && cleaned.indexOf('/', dot + 1) >= 0) {
    cleaned = cleaned.replaceAllMapped(_hostPath, _maskWithPunctuation);
  }
  if (cleaned.contains('/') || cleaned.contains(r'\')) {
    cleaned = cleaned.replaceAll(_quotedPath, redactionMark).replaceAllMapped(_path, _maskWithPunctuation);
  }
  return _maskPhones(cleaned);
}

String socialInput(String text) {
  final plain = stripAnsi(text);
  final credentials = redactDiagnostics(plain, truncateLongLines: false);
  final masked = _maskContacts(credentials);
  if (credentials != plain) {
    // An overlapping contact and credential may each hide part of the other's pattern.
    // If the two orders disagree, discard this field rather than retain either fragment.
    final contacts = _maskContacts(plain);
    if (contacts != plain && redactDiagnostics(contacts, truncateLongLines: false) != masked) return redactionMark;
  }
  if (_residual.hasMatch(masked)) return redactionMark;
  if (masked.length <= maxLineLength) return masked;
  // Contacts and credentials must be masked in full before shortening a line.
  // Keep the log's size budget in visible characters for these public texts.
  return masked.replaceAllMapped(RegExp(r'[^\r\n]+'), (match) {
    final line = match[0]!;
    if (line.length <= maxLineLength) return line;
    final head = line.characters.take(maxLineLength).toString();
    if (head.length == line.length) return line;
    return '${_clipAtPunctuation(head.characters.toList()..removeLast())}…';
  });
}

String socialOutput(String text) {
  final value = socialInput(text);
  if (value == redactionMark ? _residual.hasMatch(text) : value != text && socialInput(value) != value) {
    throw const SocialException(SocialFailure.privateText);
  }
  return value;
}

/// A required name or sentence must keep some visible content after masking and clipping.
String socialVisibleField(String text, [int? limit]) {
  var shown = limit == null ? text : socialClip(text, limit);
  if (text.contains(redactionMark)) {
    // A clip may stop in the middle of a mask or discard the mark at a punctuation boundary.
    // Preserve offsets so only the surviving prefix can count as visible writing.
    var end = shown.length;
    final words = text.replaceAllMapped(_credentialMarks, (m) {
      if (m.end - redactionMark.length < end &&
          end < m.end &&
          redactDiagnostics(shown, truncateLongLines: false) != shown) {
        // Keep the assignment head, but drop the partial value that the guard would rewrite.
        end = m.start + (m[1]?.length ?? 0);
      }
      return ' ' * (m.end - m.start);
    });
    if (end < shown.length) {
      var units = 0;
      shown = text.characters.takeWhile((grapheme) {
        units += grapheme.length;
        return units <= end;
      }).join();
    }
    if (!_visibleCharacter.hasMatch(words.substring(0, shown.length))) {
      throw const SocialException(SocialFailure.privateText);
    }
  }
  return shown;
}

/// Empty means the clipped model text consists entirely of whitespace or invisible characters.
/// [text] must already be cleaned by [socialOutput].
String socialWrittenField(String text, [int? limit]) {
  var shown = socialVisibleField(text, limit);
  if (shown.length < text.length) {
    // Clipping clean text can expose only one bounded credential, at the end.
    final secret = findSecrets(shown).firstOrNull;
    if (secret != null) {
      final masked = redactDiagnostics(shown.substring(secret.start, secret.end), truncateLongLines: false);
      shown = socialVisibleField(shown.replaceRange(secret.start, secret.end, masked));
    }
    // Clipping an identifier can leave a suffix that now matches the phone rule.
    final masked = _maskPhones(shown);
    if (masked != shown) shown = socialVisibleField(masked);
  }
  // Flutter rejects unpaired UTF-16, even when the model returned valid JSON.
  shown = shown.replaceAll(_unpairedSurrogate, '\uFFFD');
  return _writing.hasMatch(shown) ? shown : '';
}

// The head covers every name the diagnostic redactor masks, so a clipped
// `password=` with nothing else visible is still a private field.
final _credentialMarks = RegExp(
  '($diagnosticSecretFieldName' r'"?[^\S\r\n]*[:=][^\S\r\n]*)?'
  '(?:${diagnosticCredentialPrefixes.map(RegExp.escape).join('|')}|(?:Bearer|Basic)\\s+)?$redactionMark',
  caseSensitive: false,
);
// U+2800 is the zero-dot braille cell. All other braille cells carry visible dots.
const _invisibleForms = r'\p{Default_Ignorable_Code_Point}\u2800';
final _unpairedSurrogate = RegExp(r'\p{Cs}', unicode: true);
final _writing = RegExp('[^\\s\\p{Cc}\\p{Cf}$_invisibleForms]', unicode: true);
final _visibleCharacter = RegExp('[^\\p{P}\\p{C}\\s$_invisibleForms]', unicode: true);

String socialClip(String text, int limit) {
  final prefix = text.characters.take(limit);
  if (prefix.string.length == text.length) return text;
  return _clipAtPunctuation(prefix.toList());
}

String _clipAtPunctuation(List<String> head) {
  final stop = head.lastIndexWhere(_punctuation.hasMatch);
  return (stop < 0 ? head : head.take(stop + 1)).join().trimRight();
}

Map<String, dynamic> socialJson(String text) {
  var trimmed = text.trim();
  // A complete leading thought is not part of the answer, even if it contains JSON.
  final thought = RegExp(r'^<think>[\s\S]*?</think>', caseSensitive: false).firstMatch(trimmed);
  if (thought != null) trimmed = trimmed.substring(thought.end).trim();
  // Allow prose around one answer block without selecting among multiple objects or fences.
  // Excluding LF here prevents retrying the body from each opening blank line.
  // Inline backticks are prose; a longer closing fence must not split into prose.
  final fenced = RegExp(
    r'^(?:(?!```)[^<>{}\[\]])*```(?:json)?[^\S\n]*\n'
    r'([\s\S]*?)\n[ \t]*```(?!`)(?:(?!```)[^<>{}\[\]])*$',
    caseSensitive: false,
  ).firstMatch(trimmed);
  final value = jsonDecode(fenced?.group(1)?.trim() ?? trimmed);
  if (value is! Map<String, dynamic>) throw const FormatException('Expected an object');
  return value;
}
