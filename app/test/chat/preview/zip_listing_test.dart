// A ZIP's contents from its central directory: sizes, folders, names,
// a trailing comment, and only the bytes the directory needs.

import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:dsh_app/ui/chat/preview/zip_listing.dart';
import 'package:flutter_test/flutter_test.dart';

Uint8List _zip(Archive archive) => Uint8List.fromList(ZipEncoder().encode(archive));

void main() {
  test('lists entries with their sizes, folders and UTF-8 names', () async {
    final big = Uint8List(300 * 1024);
    for (var i = 0; i < big.length; i++) {
      big[i] = (i * 7919) % 251;
    }
    final archive = Archive()
      ..add(ArchiveFile.directory('site/'))
      ..add(ArchiveFile.string('site/index.html', '<h1>hi</h1>'))
      ..add(ArchiveFile.bytes('site/noise.bin', big))
      ..add(ArchiveFile.string('报告/摘要.md', '# 摘要'));
    final bytes = _zip(archive);
    final reads = <(int, int)>[];
    final entries = await readZipListing((offset, length) async {
      reads.add((offset, length));
      return Uint8List.sublistView(bytes, offset, (offset + length).clamp(0, bytes.length));
    }, bytes.length);
    expect(entries.map((e) => e.path), ['site/', 'site/index.html', 'site/noise.bin', '报告/摘要.md']);
    expect(entries.first.folder, isTrue);
    final noise = entries[2];
    expect(noise.size, big.length);
    expect(noise.packed, lessThanOrEqualTo(bytes.length));
    expect(noise.name, 'noise.bin');
    expect(noise.parent, 'site');
    expect(entries[3].name, '摘要.md');
    expect(entries[3].parent, '报告');
    // The tail, then the directory: never the 300 KB of data.
    expect(reads, hasLength(2));
    expect(reads.first.$2, lessThan(70 * 1024));
    expect(reads.fold<int>(0, (sum, r) => sum + r.$2), lessThan(big.length ~/ 2));
  });

  test('a trailing archive comment still finds the end record', () async {
    final bytes = _zip(Archive()..add(ArchiveFile.string('a.txt', 'a')));
    // Patch in a comment: the end record's last field is its length.
    final comment = Uint8List.fromList(List.filled(1000, 0x41));
    final patched = Uint8List(bytes.length + comment.length)
      ..setAll(0, bytes)
      ..setAll(bytes.length, comment);
    ByteData.sublistView(patched).setUint16(bytes.length - 2, comment.length, Endian.little);
    final entries = await readZipListing(
      (offset, length) async => Uint8List.sublistView(patched, offset, (offset + length).clamp(0, patched.length)),
      patched.length,
    );
    expect(entries.single.path, 'a.txt');
  });

  test('a comment holding what looks like an end record is not taken for one', () async {
    final bytes = _zip(Archive()..add(ArchiveFile.string('a.txt', 'a')));
    final comment = Uint8List(32)
      ..setAll(0, [0x50, 0x4b, 0x05, 0x06])
      ..setAll(22, 'ABCDEFGHIJ'.codeUnits);
    final patched = Uint8List(bytes.length + comment.length)
      ..setAll(0, bytes)
      ..setAll(bytes.length, comment);
    ByteData.sublistView(patched).setUint16(bytes.length - 2, comment.length, Endian.little);
    final entries = await readZipListing(
      (offset, length) async => Uint8List.sublistView(patched, offset, (offset + length).clamp(0, patched.length)),
      patched.length,
    );
    expect(entries.single.path, 'a.txt');
  });

  test('a directory with fewer entries than the end record says is not listed as complete', () async {
    final bytes = _zip(Archive()..add(ArchiveFile.string('a.txt', 'a')));
    // The end record's entry counts (this disk, total).
    ByteData.sublistView(bytes)
      ..setUint16(bytes.length - 22 + 8, 2, Endian.little)
      ..setUint16(bytes.length - 22 + 10, 2, Endian.little);
    await expectLater(
      readZipListing(
        (offset, length) async => Uint8List.sublistView(bytes, offset, (offset + length).clamp(0, bytes.length)),
        bytes.length,
      ),
      throwsA(isA<ZipListingException>().having((e) => e.code, 'code', 'not-zip')),
    );
  });

  test('small windows are stitched together', () async {
    final archive = Archive();
    for (var i = 0; i < 200; i++) {
      archive.add(ArchiveFile.string('dir/file-$i.txt', '$i'));
    }
    final bytes = _zip(archive);
    final entries = await readZipListing(
      (offset, length) async => Uint8List.sublistView(bytes, offset, (offset + length).clamp(0, bytes.length)),
      bytes.length,
      window: 512,
    );
    expect(entries, hasLength(200));
    expect(entries.last.path, 'dir/file-199.txt');
  });

  test('not a ZIP, or a directory past the limit', () async {
    final junk = Uint8List.fromList(List.generate(4096, (i) => i % 256));
    Future<List<ZipEntry>> read(Uint8List bytes, {int limit = 1 << 20}) => readZipListing(
      (offset, length) async => Uint8List.sublistView(bytes, offset, (offset + length).clamp(0, bytes.length)),
      bytes.length,
      maxDirectoryBytes: limit,
    );
    await expectLater(read(junk), throwsA(isA<ZipListingException>().having((e) => e.code, 'code', 'not-zip')));
    await expectLater(read(Uint8List(3)), throwsA(isA<ZipListingException>()));
    final archive = Archive();
    for (var i = 0; i < 50; i++) {
      archive.add(ArchiveFile.string('f$i.txt', '$i'));
    }
    await expectLater(
      read(_zip(archive), limit: 100),
      throwsA(isA<ZipListingException>().having((e) => e.code, 'code', 'too-large')),
    );
  });

  test('legacy names that are not UTF-8 are read as code page 437', () {
    // One entry by hand: flags 0, "café.txt" with 437's é (0x82).
    final name = [0x63, 0x61, 0x66, 0x82, 0x2e, 0x74, 0x78, 0x74];
    final entry = ByteData(46 + name.length)
      ..setUint32(0, 0x02014b50, Endian.little)
      ..setUint32(20, 5, Endian.little)
      ..setUint32(24, 9, Endian.little)
      ..setUint16(28, name.length, Endian.little);
    final bytes = entry.buffer.asUint8List()..setAll(46, name);
    final entries = parseZipDirectory(bytes);
    expect(entries.single.path, 'café.txt');
    expect(entries.single.size, 9);
    expect(entries.single.packed, 5);
  });
}
