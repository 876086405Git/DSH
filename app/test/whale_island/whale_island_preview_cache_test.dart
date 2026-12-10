import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dsh_app/whale_island/whale_island_preview_cache.dart';
import 'package:flutter_test/flutter_test.dart';

/// Minimal valid 1x1 lossless WebP payload (RIFF....WEBP).
final _validWebpBytes = Uint8List.fromList([
  0x52, 0x49, 0x46, 0x46, 0x1A, 0x00, 0x00, 0x00, // RIFF + size
  0x57, 0x45, 0x42, 0x50, 0x56, 0x50, 0x38, 0x4C, // WEBP VP8L
  0x0D, 0x00, 0x00, 0x00, 0x2F, 0x00, 0x00, 0x00,
  0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00,
]);

/// Minimal 1x1 PNG header + payload.
final _validPngBytes = Uint8List.fromList([
  0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A,
  0x00, 0x00, 0x00, 0x0D, 0x49, 0x48, 0x44, 0x52,
]);

void main() {
  late Directory tempDir;
  late WhaleIslandPreviewCache cache;

  setUp(() {
    tempDir = Directory.systemTemp.createTempSync('whale-island-cache-test');
    cache = WhaleIslandPreviewCache(directoryProvider: () async => tempDir);
  });

  tearDown(() {
    if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
  });

  test('keys cache cleanly by dnaHash, serialNo, and starLit and supports WebP/PNG data URLs', () async {
    const keyUnlit = WhaleIslandPreviewKey(dnaHash: 'hashA', serialNo: null, starLit: false);
    const keyLit = WhaleIslandPreviewKey(dnaHash: 'hashA', serialNo: 42, starLit: true);
    const keyOther = WhaleIslandPreviewKey(dnaHash: 'hashB', serialNo: 42, starLit: true);

    expect(await cache.read(keyUnlit), isNull);

    final webpDataUrl = 'data:image/webp;base64,${base64Encode(_validWebpBytes)}';
    expect(await cache.writeFromDataUrl(keyUnlit, webpDataUrl), isTrue);
    expect(await cache.read(keyUnlit), _validWebpBytes);
    expect(await cache.read(keyLit), isNull);
    expect(await cache.read(keyOther), isNull);

    // Also accepts JSON-quoted data URL returned by WebView `runJavaScriptReturningResult`.
    final pngQuoted = jsonEncode('data:image/png;base64,${base64Encode(_validPngBytes)}');
    expect(await cache.writeFromDataUrl(keyLit, pngQuoted), isTrue);
    expect(await cache.read(keyLit), _validPngBytes);
  });

  test('rejects invalid image headers, bad MIME types, and corrupt base64', () async {
    const key = WhaleIslandPreviewKey(dnaHash: 'hashInvalid', serialNo: 1, starLit: true);
    expect(await cache.write(key, Uint8List.fromList([1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12])), isFalse);
    expect(await cache.writeFromDataUrl(key, 'data:text/html;base64,${base64Encode(_validWebpBytes)}'), isFalse);
    expect(await cache.writeFromDataUrl(key, 'data:image/webp;base64,!!!not-base64!!!'), isFalse);
    expect(await cache.writeFromDataUrl(key, ''), isFalse);
    expect(await cache.read(key), isNull);
  });

  test('prunes old preview files beyond retention limit and clears cleanly', () async {
    for (var i = 1; i <= 11; i++) {
      final key = WhaleIslandPreviewKey(dnaHash: 'hash_$i', serialNo: i, starLit: true);
      expect(await cache.write(key, _validWebpBytes), isTrue);
    }
    final files = tempDir.listSync().whereType<File>().where((f) => f.path.endsWith('.img')).toList();
    expect(files.length, lessThanOrEqualTo(8));

    await cache.clear();
    final remaining = tempDir.listSync().whereType<File>().where((f) => f.path.endsWith('.img')).toList();
    expect(remaining, isEmpty);
  });
}
