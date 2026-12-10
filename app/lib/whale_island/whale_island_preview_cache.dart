// Local static WebP/PNG preview cache for the About page's Whale Island card.
//
// Keyed by `(dnaHash, serialNo, starLit)` so the resting About page displays a
// real 3D snapshot captured from the stage sheet with zero resident WebView or
// WebGL overhead.

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path_provider/path_provider.dart';

const int _maxPreviewBytes = 2 * 1024 * 1024;
const int _maxRetainedFiles = 8;

class WhaleIslandPreviewKey {
  const WhaleIslandPreviewKey({
    required this.dnaHash,
    required this.serialNo,
    required this.starLit,
  });

  final String dnaHash;
  final int? serialNo;
  final bool starLit;

  String get fileName {
    final digest = sha256.convert(utf8.encode('$dnaHash|${serialNo ?? 0}|${starLit ? 1 : 0}')).toString();
    return 'island_${digest.substring(0, 24)}.img';
  }

  @override
  bool operator ==(Object other) =>
      other is WhaleIslandPreviewKey &&
      other.dnaHash == dnaHash &&
      other.serialNo == serialNo &&
      other.starLit == starLit;

  @override
  int get hashCode => Object.hash(dnaHash, serialNo, starLit);
}

class WhaleIslandPreviewCache {
  WhaleIslandPreviewCache({Future<Directory> Function()? directoryProvider})
    : _directoryProvider = directoryProvider ?? _defaultDirectory;

  final Future<Directory> Function() _directoryProvider;

  static Future<Directory> _defaultDirectory() async {
    final temp = await getTemporaryDirectory();
    return Directory('${temp.path}/whale_island_previews');
  }

  /// Validates RIFF/WEBP or PNG magic header and byte-size ceiling.
  static bool isValidImageBytes(Uint8List bytes) {
    if (bytes.length < 12 || bytes.length > _maxPreviewBytes) return false;
    final isWebp =
        bytes[0] == 0x52 && // R
        bytes[1] == 0x49 && // I
        bytes[2] == 0x46 && // F
        bytes[3] == 0x46 && // F
        bytes[8] == 0x57 && // W
        bytes[9] == 0x45 && // E
        bytes[10] == 0x42 && // B
        bytes[11] == 0x50; // P
    if (isWebp) return true;
    final isPng =
        bytes[0] == 0x89 &&
        bytes[1] == 0x50 &&
        bytes[2] == 0x4E &&
        bytes[3] == 0x47 &&
        bytes[4] == 0x0D &&
        bytes[5] == 0x0A &&
        bytes[6] == 0x1A &&
        bytes[7] == 0x0A;
    return isPng;
  }

  /// Decodes either a `data:image/(webp|png);base64,...` URL or raw base64 string.
  static Uint8List? decodeDataUrlOrBase64(String raw) {
    var payload = raw.trim();
    if (payload.isEmpty) return null;
    // `runJavaScriptReturningResult` may return a JSON-encoded string literal.
    if (payload.startsWith('"') && payload.endsWith('"')) {
      try {
        final decoded = jsonDecode(payload);
        if (decoded is! String) return null;
        payload = decoded.trim();
      } on FormatException {
        return null;
      }
    }
    if (payload.isEmpty) return null;
    if (payload.startsWith('data:')) {
      final comma = payload.indexOf(',');
      if (comma < 0) return null;
      final header = payload.substring(0, comma).toLowerCase();
      if (!header.contains(';base64') || (!header.startsWith('data:image/webp') && !header.startsWith('data:image/png'))) {
        return null;
      }
      payload = payload.substring(comma + 1);
    }
    try {
      final bytes = base64Decode(payload);
      return isValidImageBytes(bytes) ? bytes : null;
    } on FormatException {
      return null;
    }
  }

  Future<Uint8List?> read(WhaleIslandPreviewKey key) async {
    try {
      final dir = await _directoryProvider();
      final file = File('${dir.path}/${key.fileName}');
      if (!await file.exists()) return null;
      final bytes = await file.readAsBytes();
      return isValidImageBytes(bytes) ? bytes : null;
    } on Object {
      return null;
    }
  }

  Future<bool> write(WhaleIslandPreviewKey key, Uint8List bytes) async {
    if (!isValidImageBytes(bytes)) return false;
    try {
      final dir = await _directoryProvider();
      await dir.create(recursive: true);
      final target = File('${dir.path}/${key.fileName}');
      final tmp = File('${target.path}.tmp.${DateTime.now().microsecondsSinceEpoch}');
      await tmp.writeAsBytes(bytes, flush: true);
      await tmp.rename(target.path);
      await _prune(dir);
      return true;
    } on Object {
      return false;
    }
  }

  Future<bool> writeFromDataUrl(WhaleIslandPreviewKey key, String dataUrlOrBase64) async {
    final bytes = decodeDataUrlOrBase64(dataUrlOrBase64);
    if (bytes == null) return false;
    return write(key, bytes);
  }

  Future<void> clear() async {
    try {
      final dir = await _directoryProvider();
      if (await dir.exists()) {
        await for (final entity in dir.list()) {
          if (entity is File && entity.path.endsWith('.img')) {
            await entity.delete();
          }
        }
      }
    } on Object {
      // Cache cleanup is best effort.
    }
  }

  Future<void> _prune(Directory dir) async {
    try {
      final files = <({File file, DateTime modified})>[];
      await for (final entity in dir.list()) {
        if (entity is File && entity.path.endsWith('.img')) {
          final stat = await entity.stat();
          files.add((file: entity, modified: stat.modified));
        }
      }
      if (files.length <= _maxRetainedFiles) return;
      files.sort((a, b) => b.modified.compareTo(a.modified));
      for (final stale in files.skip(_maxRetainedFiles)) {
        try {
          await stale.file.delete();
        } on Object {
          // Ignore races with concurrent readers.
        }
      }
    } on Object {
      // Best-effort pruning.
    }
  }
}

final whaleIslandCacheDirProvider = Provider<Future<Directory> Function()>(
  (_) => () async {
    final temp = await getTemporaryDirectory();
    return Directory('${temp.path}/whale_island_previews');
  },
);

final whaleIslandPreviewCacheProvider = Provider<WhaleIslandPreviewCache>((ref) {
  return WhaleIslandPreviewCache(directoryProvider: ref.watch(whaleIslandCacheDirProvider));
});

final whaleIslandPreviewBytesProvider = FutureProvider.family<Uint8List?, WhaleIslandPreviewKey>((ref, key) async {
  return ref.watch(whaleIslandPreviewCacheProvider).read(key);
});
