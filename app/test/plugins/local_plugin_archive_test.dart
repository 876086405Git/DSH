import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:dsh_app/share_code/guest_fs.dart';
import 'package:dsh_app/state/plugins/local_plugin_archive.dart';
import 'package:flutter_test/flutter_test.dart';

const _imports = '/root/.dsh/profiles/web/.dsh-go-imports';
const _name = '@dsh-test/fixture-plugin';
const _version = '1.2.3';

ArchiveFile _manifest({String name = _name, bool withBundle = true}) => ArchiveFile.string(
  'package/package.json',
  jsonEncode({
    'name': name,
    'version': _version,
    'dsh': {
      if (withBundle) 'bundle': {'patch': './cordis.patch.yml'},
    },
  }),
);

List<int> _pack(List<ArchiveFile> manifests, {String patch = '{}\n'}) {
  final output = OutputMemoryStream();
  final tar = TarEncoder()..start(output);
  // Write entries directly: Archive.add would replace a duplicate manifest.
  for (final manifest in manifests) {
    tar.add(manifest);
  }
  tar
    ..add(ArchiveFile.string('package/cordis.patch.yml', patch))
    ..finish();
  return gzip.encode(output.getBytes());
}

void main() {
  late Directory scratch;
  late GuestFs guest;

  setUp(() async {
    scratch = await Directory.systemTemp.createTemp('local-plugin-archive-');
    addTearDown(() async {
      await scratch.delete(recursive: true);
    });
    guest = GuestFs(await Directory('${scratch.path}/guest').create());
  });

  Future<File> writeSource(List<int> bytes) => File('${scratch.path}/unrelated-9.9.9.tgz').writeAsBytes(bytes);

  test('stages original bytes and reads identity from the manifest', () async {
    final bytes = _pack([_manifest()]);
    final source = await writeSource(bytes);

    final staged = await LocalPluginArchive.stage(source, guest);

    expect(staged.name, _name);
    expect(staged.version, _version);
    expect(
      staged.spec,
      matches(
        '^$_imports'
        r'/import-[^/]+/package\.tgz$',
      ),
    );
    expect(staged.specFor(direct: false), staged.spec);
    expect(staged.specFor(direct: true), guest.file(staged.spec).path);
    expect(await guest.file(staged.spec).readAsBytes(), bytes);
    expect(await source.readAsBytes(), bytes);
  });

  test('copies of the same plugin are staged and discarded independently', () async {
    final firstBytes = _pack([_manifest()]);
    final secondBytes = _pack([_manifest()], patch: '# changed\n{}\n');
    final source = await writeSource(firstBytes);
    final first = await LocalPluginArchive.stage(source, guest);

    await source.writeAsBytes(secondBytes);
    final second = await LocalPluginArchive.stage(source, guest);

    final firstFile = guest.file(first.spec);
    final secondFile = guest.file(second.spec);
    expect(second.spec, isNot(first.spec));
    expect(await firstFile.readAsBytes(), firstBytes);
    expect(await secondFile.readAsBytes(), secondBytes);

    await first.discard();
    expect(await firstFile.parent.exists(), isFalse);
    expect(await secondFile.readAsBytes(), secondBytes);

    await second.discard();
    expect(await secondFile.parent.exists(), isFalse);
    expect(await source.readAsBytes(), secondBytes);
  });

  final invalidFixtures = <String, List<int> Function()>{
    'damaged gzip': () => [0x1f, 0x8b, 0x08],
    'missing dsh.bundle': () => _pack([_manifest(withBundle: false)]),
    'duplicate package/package.json': () => _pack([_manifest(), _manifest(name: '@dsh-test/other-plugin')]),
  };

  for (final fixture in invalidFixtures.entries) {
    test('rejects ${fixture.key} without leaving a staged copy', () async {
      final bytes = fixture.value();
      final source = await writeSource(bytes);

      await expectLater(LocalPluginArchive.stage(source, guest), throwsA(LocalPluginArchiveProblem.invalid));

      final imports = guest.dir(_imports);
      if (await imports.exists()) {
        expect(await imports.list(followLinks: false).toList(), isEmpty);
      }
      expect(await source.readAsBytes(), bytes);
    });
  }
}
