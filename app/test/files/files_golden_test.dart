// Goldens (light + dark) for the 文件 page and the file previews. Regenerate
// with `flutter test --update-goldens test/files/files_golden_test.dart`.

import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:dsh_app/media/video.dart';
import 'package:dsh_app/state/artifact_files.dart';
import 'package:dsh_app/state/artifacts.dart';
import 'package:dsh_app/ui/files/files_page.dart';
import 'package:dsh_app/ui/session/workspace_files.dart';
import 'package:dsh_client/dsh_client.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';

import '../chat/support/harness.dart';
import 'support/files_harness.dart';

DateTime _now() => DateTime(2026, 10, 24, 15, 0);

Future<void> _preview(
  WidgetTester tester,
  MemoryWorkspace ws,
  String rel,
  Brightness brightness, {
  int? bytes,
  List<Override> overrides = const [],
}) async {
  usePhoneView(tester);
  await tester.pumpWidget(
    filesApp(
      FilePreviewPage(sessionId: 's1', path: '${ws.root}/$rel', bytes: bytes),
      ws,
      brightness: brightness,
      overrides: overrides,
    ),
  );
  await pumpFrames(tester, 10);
}

/// A song a little way in, as the player reports it.
class _Player extends MediaVideoChannel {
  @override
  Future<MediaVideoHandle> open(String path, {bool audio = false}) async =>
      const MediaVideoHandle(texture: 1, width: 0, height: 0, durationMs: 195000, title: '晚风', artist: '小屋乐队');

  @override
  Future<MediaVideoState> state(int texture) async =>
      const MediaVideoState(positionMs: 42000, durationMs: 195000, playing: true);

  @override
  Future<void> play(int texture) async {}

  @override
  Future<void> pause(int texture) async {}

  @override
  Future<void> close(int texture) async {}

  @override
  Future<bool> speed(int texture, double speed) async => true;
}

/// Hands the player a path; the fake player never reads it.
class _Files extends ArtifactFiles {
  _Files() : super(connection: null, channel: const FilesChannel());

  @override
  Future<File> materialize(
    String sessionId,
    Artifact artifact, {
    void Function(double? progress)? onProgress,
    int maxBytes = maxRemoteArtifactBytes,
    bool asked = false,
  }) async => File('/tmp/${artifact.name}');
}

/// A built site, zipped.
Uint8List _site() {
  final archive = Archive()
    ..add(ArchiveFile.string('index.html', '<!doctype html><title>官网</title>' * 40))
    ..add(ArchiveFile.string('about.html', '<h1>关于我们</h1>' * 30))
    ..add(ArchiveFile.string('README.md', '# 官网原型\n'))
    ..add(ArchiveFile.string('assets/app.js', 'console.log(1);' * 900))
    ..add(ArchiveFile.string('assets/style.css', 'body{margin:0}' * 300))
    ..add(ArchiveFile.string('assets/fonts/inter.woff2', 'w' * 48000))
    ..add(ArchiveFile.string('images/hero.jpg', 'j' * 210000))
    ..add(ArchiveFile.string('images/logo.svg', '<svg/>' * 20));
  return Uint8List.fromList(ZipEncoder().encode(archive));
}

const _sales = '''地区,一月,二月,三月,季度合计,同比
华东,120,132,141,393,12.4%
华南,98,101,117,316,8.1%
华北,87,90,95,272,-2.3%
西南,64,70,77,211,15.0%
西北,31,29,35,95,3.3%
东北,45,47,44,136,-0.7%
港澳台,12,15,16,43,22.9%
''';

const _weekly = '''---
title: 第 43 周周报
owner: 李四
date: 2026-10-24
---
# 本周进展

- 登录重复提交已修复，测试覆盖连点
- Q3 报表按区域拆分，周一发出

## 下周

1. 移动端改版评审
2. 运营活动预算复核
''';

void main() {
  setUpAll(loadTestFonts);

  for (final brightness in Brightness.values) {
    final suffix = brightness == Brightness.dark ? 'dark' : 'light';

    testWidgets('table preview ($suffix)', (tester) async {
      final ws = sampleWorkspace()..write('out/sales.csv', _sales);
      await _preview(tester, ws, 'out/sales.csv', brightness);
      await tester.tap(find.text('华南'));
      await pumpFrames(tester, 4);
      await expectLater(find.byType(MaterialApp), matchesGoldenFile('goldens/preview_table_$suffix.png'));
    });

    testWidgets('large file ($suffix)', (tester) async {
      final ws = sampleWorkspace()..write('dist/app.min.js', 'x');
      ws.failures['read dist/app.min.js'] = const DshRemoteException('workspace-file/too-large', 'page over 2 MiB');
      await _preview(tester, ws, 'dist/app.min.js', brightness, bytes: 38 * 1024 * 1024);
      await expectLater(find.byType(MaterialApp), matchesGoldenFile('goldens/preview_large_$suffix.png'));
    });

    testWidgets('Markdown with front matter ($suffix)', (tester) async {
      final ws = sampleWorkspace()..write('docs/weekly.md', _weekly);
      await _preview(tester, ws, 'docs/weekly.md', brightness);
      await expectLater(find.byType(MaterialApp), matchesGoldenFile('goldens/preview_markdown_$suffix.png'));
    });

    testWidgets('unsupported file ($suffix)', (tester) async {
      final ws = sampleWorkspace()..write('out/bundle.rar', 'Rar!');
      await _preview(tester, ws, 'out/bundle.rar', brightness);
      await expectLater(find.byType(MaterialApp), matchesGoldenFile('goldens/preview_unsupported_$suffix.png'));
    });

    testWidgets('sound ($suffix)', (tester) async {
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      final ws = sampleWorkspace()..write('out/晚风.mp3', 'ID3');
      await _preview(
        tester,
        ws,
        'out/晚风.mp3',
        brightness,
        overrides: [
          mediaVideoChannelProvider.overrideWithValue(_Player()),
          artifactFilesProvider.overrideWithValue(_Files()),
        ],
      );
      // The cover settles to its playing size.
      await tester.pump(const Duration(milliseconds: 500));
      await expectLater(find.byType(MaterialApp), matchesGoldenFile('goldens/preview_audio_$suffix.png'));
    });

    testWidgets('ZIP ($suffix)', (tester) async {
      final ws = sampleWorkspace()..write('out/官网原型.zip', _site());
      await _preview(tester, ws, 'out/官网原型.zip', brightness);
      await expectLater(find.byType(MaterialApp), matchesGoldenFile('goldens/preview_zip_$suffix.png'));
    });

    testWidgets('files page ($suffix)', (tester) async {
      usePhoneView(tester);
      await tester.pumpWidget(
        filesApp(
          const WorkspaceFilesPage(sessionId: 's1', now: _now),
          sampleWorkspace(),
          brightness: brightness,
        ),
      );
      await pumpFrames(tester, 12);
      await expectLater(find.byType(MaterialApp), matchesGoldenFile('goldens/files_page_$suffix.png'));
    });

    testWidgets('files page in a folder ($suffix)', (tester) async {
      usePhoneView(tester);
      await tester.pumpWidget(
        filesApp(
          const WorkspaceFilesPage(sessionId: 's1', initialPath: 'out', now: _now),
          sampleWorkspace(),
          brightness: brightness,
        ),
      );
      await pumpFrames(tester, 12);
      await expectLater(find.byType(MaterialApp), matchesGoldenFile('goldens/files_folder_$suffix.png'));
    });

    testWidgets('files search ($suffix)', (tester) async {
      usePhoneView(tester);
      await tester.pumpWidget(
        filesApp(
          const WorkspaceFilesPage(sessionId: 's1', now: _now),
          sampleWorkspace(),
          brightness: brightness,
        ),
      );
      await pumpFrames(tester, 8);
      await tester.enterText(find.byType(TextField), 'login');
      await tester.pump(const Duration(milliseconds: 300));
      await pumpFrames(tester, 12);
      await expectLater(find.byType(MaterialApp), matchesGoldenFile('goldens/files_search_$suffix.png'));
    });
  }
}
