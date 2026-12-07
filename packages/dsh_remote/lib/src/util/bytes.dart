// SPDX-FileCopyrightText: 2026 DSH Remote contributors
// SPDX-License-Identifier: MIT
// See THIRD_PARTY_NOTICES.md.
/// Byte, base64url and JSON helpers shared by the protocol layers.
library;

import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

typedef JsonMap = Map<String, Object?>;

/// Unpadded base64url (RFC 4648 §5), the encoding of every key, handshake
/// and ciphertext on the ds-harness-remote wire.
String toBase64Url(List<int> bytes) => base64Url.encode(bytes).replaceAll('=', '');

/// Decodes base64url with or without padding. Throws [FormatException].
Uint8List fromBase64Url(String value) {
  final pad = (4 - value.length % 4) % 4;
  if (pad == 3) throw const FormatException('invalid base64url length');
  return base64Url.decode(value + ('=' * pad));
}

/// Canonical 32-byte X25519 public key encoding: exactly 43 characters.
final RegExp identityKeyPattern = RegExp(r'^[A-Za-z0-9_-]{42}[AEIMQUYcgkosw048]$');

const String _base64UrlAlphabet = 'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_';
const String _base64StdAlphabet = 'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/';

Int8List _buildBase64Table(String alphabet) {
  final table = Int8List(128)..fillRange(0, 128, -1);
  for (var i = 0; i < alphabet.length; i++) {
    table[alphabet.codeUnitAt(i)] = i;
  }
  return table;
}

final Int8List _base64UrlValues = _buildBase64Table(_base64UrlAlphabet);
final Int8List _base64StdValues = _buildBase64Table(_base64StdAlphabet);

/// Exact UTF-8 byte length of [value], matching `utf8.encode(value).length`
/// for all UTF-16 strings (including surrogate pairs and unpaired surrogates)
/// without allocating a byte buffer.
int utf8ByteLength(String value) {
  final len = value.length;
  var bytes = 0;
  for (var i = 0; i < len; i++) {
    final c = value.codeUnitAt(i);
    if (c <= 0x7f) {
      bytes += 1;
    } else if (c <= 0x7ff) {
      bytes += 2;
    } else if (c >= 0xd800 && c <= 0xdbff && i + 1 < len) {
      final next = value.codeUnitAt(i + 1);
      if (next >= 0xdc00 && next <= 0xdfff) {
        bytes += 4;
        i++;
      } else {
        bytes += 3;
      }
    } else {
      bytes += 3;
    }
  }
  return bytes;
}

/// Non-empty unpadded base64url whose unused trailing bits are zero, so
/// every byte string has exactly one wire form (handshake data, Relay
/// ciphertext).
bool isCanonicalBase64Url(String value) {
  final len = value.length;
  if (len == 0) return false;
  final remainder = len & 3;
  if (remainder == 1) return false;
  if (remainder != 0) {
    final lastChar = value.codeUnitAt(len - 1);
    if (lastChar >= 128) return false;
    final last = _base64UrlValues[lastChar];
    if (last < 0 || (remainder == 2 ? (last & 15) != 0 : (last & 3) != 0)) return false;
  }
  for (var i = 0; i < len; i++) {
    final c = value.codeUnitAt(i);
    if (c >= 128 || _base64UrlValues[c] < 0) return false;
  }
  return true;
}

/// Canonical padded standard base64 (RFC 4648 §4), equivalent to
/// `base64Encode(decoded) == value` when [decodedLength] is `decoded.length`,
/// without allocating a re-encoded string.
bool isCanonicalStandardBase64(String value, [int? decodedLength]) {
  final len = value.length;
  if (len == 0) return decodedLength == null || decodedLength == 0;
  if ((len & 3) != 0) return false;
  var pad = 0;
  if (value.codeUnitAt(len - 1) == 0x3d) {
    pad = 1;
    if (value.codeUnitAt(len - 2) == 0x3d) {
      pad = 2;
    }
  }
  final actualDecodedLength = (len >> 2) * 3 - pad;
  if (decodedLength != null && actualDecodedLength != decodedLength) return false;
  final dataEnd = len - pad;
  if (pad != 0) {
    final lastChar = value.codeUnitAt(dataEnd - 1);
    if (lastChar >= 128) return false;
    final lastVal = _base64StdValues[lastChar];
    if (lastVal < 0 || (pad == 2 ? (lastVal & 0x0f) != 0 : (lastVal & 0x03) != 0)) return false;
  }
  for (var i = 0; i < dataEnd; i++) {
    final c = value.codeUnitAt(i);
    if (c >= 128 || _base64StdValues[c] < 0) return false;
  }
  return true;
}

bool constantTimeEquals(List<int> a, List<int> b) {
  if (a.length != b.length) return false;
  var diff = 0;
  for (var i = 0; i < a.length; i++) {
    diff |= a[i] ^ b[i];
  }
  return diff == 0;
}

Uint8List concatBytes(List<List<int>> parts) {
  final out = BytesBuilder(copy: false);
  for (final part in parts) {
    out.add(part);
  }
  return out.takeBytes();
}

final Random _secure = Random.secure();

Uint8List randomBytes(int length) => Uint8List.fromList(List<int>.generate(length, (_) => _secure.nextInt(256)));

/// RFC 9562 UUIDv7 (time-ordered), used for device and message ids.
String uuidV7([DateTime? now]) {
  final ms = (now ?? DateTime.now()).millisecondsSinceEpoch;
  final bytes = randomBytes(16);
  for (var i = 0; i < 6; i++) {
    bytes[i] = (ms >> (8 * (5 - i))) & 0xff;
  }
  bytes[6] = (bytes[6] & 0x0f) | 0x70;
  bytes[8] = (bytes[8] & 0x3f) | 0x80;
  final hex = bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
  return '${hex.substring(0, 8)}-${hex.substring(8, 12)}-'
      '${hex.substring(12, 16)}-${hex.substring(16, 20)}-${hex.substring(20)}';
}

JsonMap? asMap(Object? value) {
  if (value is Map<String, Object?>) return value;
  if (value is Map) return value.map((key, v) => MapEntry(key.toString(), v));
  return null;
}

JsonMap asMapOrEmpty(Object? value) => asMap(value) ?? const {};

String? asString(Object? value) => value is String ? value : null;

int? asInt(Object? value) {
  if (value is int) return value;
  if (value is double && value.isFinite && value == value.truncateToDouble()) {
    return value.toInt();
  }
  return null;
}

/// Largest integer JavaScript represents exactly (`Number.MAX_SAFE_INTEGER`).
const int maxSafeInteger = 9007199254740991;

bool isSafeInteger(Object? value) {
  final v = asInt(value);
  return v != null && v >= -maxSafeInteger && v <= maxSafeInteger;
}

Object? tryDecodeJson(String text) {
  try {
    return jsonDecode(text);
  } on FormatException {
    return null;
  }
}

/// [jsonDecode] for wire frames: also rejects an object that repeats a key,
/// including keys that only match once unescaped (`jsonDecode` keeps the
/// last one silently). Throws [FormatException].
Object? decodeWireJson(String text) {
  final value = jsonDecode(text);
  // The text is valid JSON now, so a string followed by `:` is a key.
  final len = text.length;
  final objects = <Set<String>?>[];
  var nextBackslash = text.indexOf(r'\');
  for (var i = 0; i < len; i++) {
    final char = text.codeUnitAt(i);
    if (char == 0x7b) {
      objects.add(<String>{});
    } else if (char == 0x5b) {
      objects.add(null);
    } else if (char == 0x7d || char == 0x5d) {
      objects.removeLast();
    } else if (char == 0x22) {
      final start = i;
      final quote = text.indexOf('"', start + 1);
      final bool escaped;
      if (nextBackslash < 0 || nextBackslash > quote) {
        i = quote;
        escaped = false;
      } else {
        escaped = true;
        for (i = nextBackslash; i < len; i++) {
          final c = text.codeUnitAt(i);
          if (c == 0x5c) {
            i++;
          } else if (c == 0x22) {
            break;
          }
        }
        nextBackslash = text.indexOf(r'\', i + 1);
      }
      if (objects.isEmpty || objects.last == null) continue;
      var next = i + 1;
      while (next < len && _isJsonSpace(text.codeUnitAt(next))) {
        next++;
      }
      if (next == len || text.codeUnitAt(next) != 0x3a) continue;
      final key = escaped ? jsonDecode(text.substring(start, i + 1)) as String : text.substring(start + 1, i);
      if (!objects.last!.add(key)) throw const FormatException('Duplicate JSON field.');
    }
  }
  return value;
}

bool _isJsonSpace(int char) => char == 0x20 || char == 0x0a || char == 0x0d || char == 0x09;
