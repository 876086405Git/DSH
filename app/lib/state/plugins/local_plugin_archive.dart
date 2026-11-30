import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:archive/archive_io.dart';

import '../../share_code/guest_fs.dart';

enum LocalPluginArchiveProblem implements Exception { invalid, tooLarge }

/// The phone's copy of an npm tarball. pnpm records its location as a file
/// dependency, so the copy must survive both cache eviction and engine restarts.
class LocalPluginArchive {
  LocalPluginArchive._(this._dir, this.spec, this.name, this.version);

  static const _root = '${GuestFs.dshHome}/profiles/web/.dsh-go-imports';
  static const _archiveLimit = 32 * 1024 * 1024;
  static const _tarLimit = 128 * 1024 * 1024;
  static const _manifestLimit = 128 * 1024;
  static final _name = RegExp(r'^(?:@[a-z0-9][a-z0-9._-]*/)?[a-z0-9][a-z0-9._-]*$');
  static final _version = RegExp(r'^[0-9]+\.[0-9]+\.[0-9]+(?:-[0-9A-Za-z.-]+)?(?:\+[0-9A-Za-z.-]+)?$');

  final Directory _dir;
  final String spec;
  final String name;
  final String version;

  // Android direct launch sees the physical rootfs, unlike PRoot/tawcroot.
  String specFor({required bool direct}) => direct ? '${_dir.path}/package.tgz' : spec;

  static Future<LocalPluginArchive> stage(File source, GuestFs guest) async {
    final length = await source.length();
    if (length > _archiveLimit) throw LocalPluginArchiveProblem.tooLarge;
    final root = await guest.dir(_root).create(recursive: true);
    final dir = await root.createTemp('import-');
    final path = '${dir.path}/package.tgz';
    try {
      // Validate the same snapshot the engine will install, not the picker path.
      await source.openRead(0, length).pipe(File(path).openWrite());
      final manifest = await Isolate.run(() => _readManifest(path));
      return LocalPluginArchive._(
        dir,
        '$_root/${dir.uri.pathSegments.where((s) => s.isNotEmpty).last}/package.tgz',
        manifest.name,
        manifest.version,
      );
    } on Object {
      await _discard(dir);
      rethrow;
    }
  }

  static ({String name, String version}) _readManifest(String path) {
    final tar = File('$path.tar');
    try {
      final compressed = InputFileStream(path);
      try {
        final output = OutputFileStream(tar.path);
        try {
          if (!const GZipDecoder().decodeStream(compressed, output, verify: true, maxOutputSize: _tarLimit)) {
            throw LocalPluginArchiveProblem.invalid;
          }
        } finally {
          output.closeSync();
        }
      } finally {
        compressed.closeSync();
      }

      Map<String, dynamic>? manifest;
      final input = InputFileStream(tar.path);
      try {
        TarDecoder().decodeStream(
          input,
          verify: true,
          keepEntries: false,
          callback: (entry) {
            final parts = entry.name.split('/');
            if (parts.first != 'package' ||
                parts.where((part) => part.isNotEmpty).any((part) => part == '.' || part == '..') ||
                entry.name.contains(r'\') ||
                entry.isSymbolicLink) {
              throw LocalPluginArchiveProblem.invalid;
            }
            if (parts.where((part) => part.isNotEmpty).join('/') != 'package/package.json') return;
            if (entry.name != 'package/package.json' ||
                !entry.isFile ||
                manifest != null ||
                entry.size < 1 ||
                entry.size > _manifestLimit) {
              throw LocalPluginArchiveProblem.invalid;
            }
            final value = jsonDecode(utf8.decode(entry.content));
            if (value is! Map<String, dynamic>) throw LocalPluginArchiveProblem.invalid;
            manifest = value;
          },
        );
      } finally {
        input.closeSync();
      }
      final name = manifest?['name'];
      final version = manifest?['version'];
      final dsh = manifest?['dsh'];
      if (name is! String ||
          name.length > 214 ||
          !_name.hasMatch(name) ||
          version is! String ||
          version.length > 256 ||
          !_version.hasMatch(version) ||
          dsh is! Map ||
          dsh['bundle'] is! Map) {
        throw LocalPluginArchiveProblem.invalid;
      }
      return (name: name, version: version);
    } on ArchiveLimitException {
      throw LocalPluginArchiveProblem.tooLarge;
    } on ArchiveException {
      throw LocalPluginArchiveProblem.invalid;
    } on FormatException {
      throw LocalPluginArchiveProblem.invalid;
    } finally {
      if (tar.existsSync()) tar.deleteSync();
    }
  }

  Future<void> discard() => _discard(_dir);

  static Future<void> _discard(Directory dir) async {
    try {
      await dir.delete(recursive: true);
    } on PathNotFoundException {
      // The engine's data may have been reset while the picker was open.
    }
  }
}
