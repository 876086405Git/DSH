// What a ZIP holds, read from its central directory: the end of the file
// says where the directory is, and the directory names every entry with its
// sizes. Only those bytes are fetched from the Host — a few KB for most
// archives, however large they are — never the compressed data.

import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:archive/archive.dart' show getCrc32;

/// [length] bytes from [offset] (fewer only at the end of the file).
typedef ZipReadAt = Future<Uint8List> Function(int offset, int length);

class ZipEntry {
  const ZipEntry({required this.path, required this.size, required this.packed, this.encrypted = false});

  /// Inside the archive, `/` separated; a folder's ends in `/`.
  final String path;

  /// Unpacked bytes.
  final int size;

  /// Bytes in the archive.
  final int packed;
  final bool encrypted;

  bool get folder => path.endsWith('/');

  String get name {
    final trimmed = folder ? path.substring(0, path.length - 1) : path;
    return trimmed.substring(trimmed.lastIndexOf('/') + 1);
  }

  /// The folder it is in; '' at the top.
  String get parent {
    final trimmed = folder ? path.substring(0, path.length - 1) : path;
    final cut = trimmed.lastIndexOf('/');
    return cut < 0 ? '' : trimmed.substring(0, cut);
  }
}

class ZipListingException implements Exception {
  const ZipListingException(this.code);

  /// `not-zip`, `too-large` (a directory past the limit).
  final String code;

  @override
  String toString() => 'ZipListingException($code)';
}

const _endSignature = 0x06054b50;
const _end64Locator = 0x07064b50;
const _end64Signature = 0x06064b50;
const _entrySignature = 0x02014b50;

/// The entries of the [size]-byte ZIP [readAt] reads, in archive order.
/// [maxDirectoryBytes] bounds what is fetched (about a quarter million entries
/// at the default).
Future<List<ZipEntry>> readZipListing(
  ZipReadAt readAt,
  int size, {
  int window = 2 * 1024 * 1024,
  int maxDirectoryBytes = 32 * 1024 * 1024,
}) async {
  if (size < 22) throw const ZipListingException('not-zip');
  // The end record is the last 22 bytes, unless a comment (≤ 64 KB) follows.
  final tailLength = min(size, 22 + 0xffff);
  final tailStart = size - tailLength;
  final tail = await _readFully(readAt, tailStart, tailLength, window);
  final tailData = ByteData.sublistView(tail);
  // The record whose comment runs to the end of the file; a comment can hold
  // the signature too. Failing that (bytes appended after the archive), the
  // last record that fits.
  int? end;
  int? fits;
  for (var i = tail.length - 22; i >= 0; i--) {
    if (tailData.getUint32(i, Endian.little) != _endSignature) continue;
    final stop = i + 22 + tailData.getUint16(i + 20, Endian.little);
    if (stop == tail.length) {
      end = i;
      break;
    }
    if (stop < tail.length) fits ??= i;
  }
  end ??= fits;
  if (end == null) throw const ZipListingException('not-zip');
  var count = tailData.getUint16(end + 10, Endian.little);
  var directorySize = tailData.getUint32(end + 12, Endian.little);
  var directoryOffset = tailData.getUint32(end + 16, Endian.little);
  if (count == 0xffff || directorySize == 0xffffffff || directoryOffset == 0xffffffff) {
    // ZIP64: a locator just before the end record points at the larger one.
    // (Before what was read when a full-length comment follows.)
    final locator = end >= 20
        ? ByteData.sublistView(tail, end - 20, end)
        : tailStart + end >= 20
        ? ByteData.sublistView(await _readFully(readAt, tailStart + end - 20, 20, window))
        : null;
    if (locator == null || locator.lengthInBytes < 20 || locator.getUint32(0, Endian.little) != _end64Locator) {
      throw const ZipListingException('not-zip');
    }
    final at = _uint64(locator, 8);
    if (at < 0 || at + 56 > size) throw const ZipListingException('not-zip');
    final record = ByteData.sublistView(await _readFully(readAt, at, 56, window));
    if (record.lengthInBytes < 56 || record.getUint32(0, Endian.little) != _end64Signature) {
      throw const ZipListingException('not-zip');
    }
    count = _uint64(record, 32);
    directorySize = _uint64(record, 40);
    directoryOffset = _uint64(record, 48);
  }
  if (directorySize > maxDirectoryBytes) throw const ZipListingException('too-large');
  if (directoryOffset < 0 || directoryOffset + directorySize > size) throw const ZipListingException('not-zip');
  final directory = await _readFully(readAt, directoryOffset, directorySize, window);
  final entries = parseZipDirectory(directory);
  // A directory cut short would list part of the archive as all of it.
  if (entries.length < count) throw const ZipListingException('not-zip');
  return entries;
}

/// The entries in a central directory's bytes.
List<ZipEntry> parseZipDirectory(Uint8List directory) {
  final data = ByteData.sublistView(directory);
  final entries = <ZipEntry>[];
  var at = 0;
  while (at + 46 <= directory.length && data.getUint32(at, Endian.little) == _entrySignature) {
    final flags = data.getUint16(at + 8, Endian.little);
    var packed = data.getUint32(at + 20, Endian.little);
    var size = data.getUint32(at + 24, Endian.little);
    final nameLength = data.getUint16(at + 28, Endian.little);
    final extraLength = data.getUint16(at + 30, Endian.little);
    final commentLength = data.getUint16(at + 32, Endian.little);
    final nameStart = at + 46;
    final extraStart = nameStart + nameLength;
    final next = extraStart + extraLength + commentLength;
    if (next > directory.length) break;
    final rawName = Uint8List.sublistView(directory, nameStart, extraStart);
    String? unicodeName;
    // Extra fields: 0x0001 holds 64-bit sizes; 0x7075 a UTF-8 name.
    var field = extraStart;
    while (field + 4 <= extraStart + extraLength) {
      final id = data.getUint16(field, Endian.little);
      final length = data.getUint16(field + 2, Endian.little);
      final body = field + 4;
      if (body + length > extraStart + extraLength) break;
      if (id == 0x0001) {
        var read = body;
        if (size == 0xffffffff && read + 8 <= body + length) {
          size = _uint64(data, read);
          read += 8;
        }
        if (packed == 0xffffffff && read + 8 <= body + length) packed = _uint64(data, read);
      } else if (id == 0x7075 && length > 5 && data.getUint8(body) == 1) {
        // Only while it still names this entry: a tool that renamed it in
        // place leaves the old name's checksum behind.
        if (data.getUint32(body + 1, Endian.little) == getCrc32(rawName)) {
          unicodeName = utf8.decode(Uint8List.sublistView(directory, body + 5, body + length), allowMalformed: true);
        }
      }
      field = body + length;
    }
    final name = unicodeName ?? _decodeName(rawName, utf8Flag: flags & 0x0800 != 0);
    entries.add(ZipEntry(path: name.replaceAll('\\', '/'), size: size, packed: packed, encrypted: flags & 0x0001 != 0));
    at = next;
  }
  return entries;
}

/// Names are UTF-8 when the flag says so, and in practice almost always
/// otherwise too; a name that isn't is in the format's own code page, 437.
String _decodeName(Uint8List raw, {required bool utf8Flag}) {
  if (utf8Flag) return utf8.decode(raw, allowMalformed: true);
  try {
    return utf8.decode(raw);
  } on FormatException {
    return String.fromCharCodes(raw.map((b) => b < 0x80 ? b : _cp437High.codeUnitAt(b - 0x80)));
  }
}

/// Code page 437, 0x80–0xff.
const _cp437High =
    'ÇüéâäàåçêëèïîìÄÅÉæÆôöòûùÿÖÜ¢£¥₧ƒáíóúñÑªº¿⌐¬½¼¡«»'
    '░▒▓│┤╡╢╖╕╣║╗╝╜╛┐└┴┬├─┼╞╟╚╔╩╦╠═╬╧╨╤╥╙╘╒╓╫╪┘┌█▄▌▐▀'
    'αßΓπΣσµτΦΘΩδ∞φε∩≡±≥≤⌠⌡÷≈°∙·√ⁿ²■ ';

int _uint64(ByteData data, int at) =>
    data.getUint32(at, Endian.little) + data.getUint32(at + 4, Endian.little) * 0x100000000;

Future<Uint8List> _readFully(ZipReadAt readAt, int offset, int length, int window) async {
  if (length <= 0) return Uint8List(0);
  final out = BytesBuilder(copy: false);
  var at = offset;
  final stop = offset + length;
  while (at < stop) {
    final chunk = await readAt(at, min(window, stop - at));
    if (chunk.isEmpty) break;
    out.add(chunk);
    at += chunk.length;
  }
  return out.takeBytes();
}
