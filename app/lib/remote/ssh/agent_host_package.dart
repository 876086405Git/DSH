import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter/services.dart';

/// The agent host this app carries (the `dsh_agent_host` asset package) and
/// installs on a computer. [hash] names its content the way the host names its
/// own (runtime/agent-host/lib/service/install.js).
class AgentHostPackage {
  AgentHostPackage({required this.id, required this.files}) : hash = _hashOf(files);

  static const _prefix = 'packages/dsh_agent_host/';

  static Future<AgentHostPackage> load(AssetBundle bundle, {required String id}) async {
    final assets = (await AssetManifest.loadFromAssetBundle(bundle)).listAssets().where((a) => a.startsWith(_prefix));
    // Awaited one by one: Future.wait skips a future that completes on the spot, as a bundle's may.
    final files = <String, Uint8List>{};
    for (final asset in assets) {
      final data = await bundle.load(asset);
      files[asset.substring(_prefix.length)] = data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes);
    }
    return AgentHostPackage(id: id, files: files);
  }

  /// The app version that carries it (`2.0.0+12161200`): what decides which of two is newer.
  final String id;
  final String hash;

  /// By path inside the package, `/`-separated.
  final Map<String, Uint8List> files;

  /// Whether app version [candidate] should replace [installed].
  static bool isVersionNewer(String candidate, String? installed) =>
      installed == null || _compare(candidate, installed) > 0;

  /// Whether this one should replace [installed], another app's version of it.
  bool isNewerThan(String? installed) => isVersionNewer(id, installed);

  static int _compare(String a, String b) {
    List<int> parts(String version) {
      final match = RegExp(r'^(\d+)\.(\d+)\.(\d+)[^+]*(?:\+(\d+))?').firstMatch(version);
      return [for (var i = 1; i <= 4; i++) int.tryParse(match?.group(i) ?? '') ?? 0];
    }

    final left = parts(a), right = parts(b);
    for (var i = 0; i < left.length; i++) {
      if (left[i] != right[i]) return left[i].compareTo(right[i]);
    }
    return 0;
  }

  static String _hashOf(Map<String, Uint8List> files) {
    final bytes = BytesBuilder(copy: false);
    for (final name in files.keys.toList()..sort()) {
      bytes
        ..add(utf8.encode('$name\u0000${files[name]!.length}\u0000'))
        ..add(files[name]!);
    }
    return sha256.convert(bytes.takeBytes()).toString().substring(0, 16);
  }

  /// A `.tar.gz` of the package.
  Uint8List archive() {
    final archive = Archive();
    for (final MapEntry(:key, :value) in files.entries) {
      archive.addFile(ArchiveFile.bytes(key, value));
    }
    return GZipEncoder().encodeBytes(TarEncoder().encodeBytes(archive));
  }
}
