import 'dart:convert';

import 'package:dsh_app/l10n/l10n.dart';
import 'package:dsh_app/media/gallery.dart';
import 'package:dsh_app/ui/share/qr_code.dart';
import 'package:dsh_app/ui/theme/theme.dart';
import 'package:dsh_app/whale_island/whale_island_dna.dart';
import 'package:dsh_app/ui/whale_island/whale_island_poster.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/test_fonts.dart';

/// Genuine 1x1 PNG bytes used for deterministic snapshot rendering & save/share round-trips.
final _samplePngBytes = Uint8List.fromList(
  base64Decode('iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg=='),
);

const _sampleDna = WhaleIslandDna(
  theme: WhaleIslandTheme.sakuraLoft,
  layout: WhaleIslandLayout.cozyLoft,
  windowStyle: WhaleIslandWindowStyle.archedFrench,
  whalePalette: WhaleIslandWhalePalette.sakuraMochi,
  whaleAccessory: WhaleIslandWhaleAccessory.starryCap,
  accentPalette: WhaleIslandAccentPalette.dustyRose,
  plantStyle: WhaleIslandPlantStyle.bonsaiPine,
  heroProp: WhaleIslandHeroProp.vinylTurntable,
  defaultMood: WhaleIslandMood.sunset,
);

class _FakeMediaChannel extends MediaChannel {
  _FakeMediaChannel({this.throwError});

  final Object? throwError;
  final saved = <({Uint8List bytes, String name, String mime})>[];

  @override
  Future<String> saveImage(Uint8List bytes, {required String name, required String mime}) async {
    if (throwError != null) throw throwError!;
    saved.add((bytes: bytes, name: name, mime: mime));
    return 'Pictures/DSH Go/$name';
  }
}

void main() {
  tearDown(() => AppLocale.use(AppLocale.zhCN));

  test('cut-out asset mapping and export filenames match all 6 themes and states', () {
    for (final theme in WhaleIslandTheme.values) {
      expect(whaleIslandCutoutAsset(theme), 'assets/whale_island/cutouts/${theme.wireId}.webp');
    }

    final numbered = WhaleIslandPosterData(dna: _sampleDna, starLit: true, serialNo: 42);
    expect(whaleIslandPosterFileName(numbered), 'dsh_whale_island_no_00042.png');

    final unlit = WhaleIslandPosterData(dna: _sampleDna, starLit: false);
    expect(whaleIslandPosterFileName(unlit), 'dsh_whale_island_preview.png');
  });

  testWidgets('WhaleIslandCollectorPoster renders a numbered card with its room, verse, stamp and footer in zh & en', (
    tester,
  ) async {
    final data = WhaleIslandPosterData(
      dna: _sampleDna,
      starLit: true,
      serialNo: 42,
      githubId: 1048576,
      handle: 'flyingfish_dev',
      daysTogether: 19,
      starredAtMs: DateTime.utc(2026, 8, 22, 8).millisecondsSinceEpoch,
      snapshotBytes: _samplePngBytes,
    );

    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(390, 844);
    addTearDown(tester.view.reset);

    for (final locale in AppLocale.supported) {
      AppLocale.use(locale);
      final english = locale == AppLocale.en;
      await tester.pumpWidget(
        MaterialApp(
          theme: withTestFonts(buildDarkTheme()),
          locale: locale,
          supportedLocales: AppLocale.supported,
          localizationsDelegates: L10n.localizationsDelegates,
          home: Scaffold(
            body: Center(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: WhaleIslandCollectorPoster(data: data),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byKey(const ValueKey('whale-island-collector-poster')), findsOneWidget);
      expect(find.byKey(const ValueKey('whale-island-poster-snapshot')), findsOneWidget);
      expect(find.byKey(const ValueKey('whale-island-poster-cover')), findsNothing);
      expect(find.text(english ? 'Whale Island #42' : '第 42 号鲸屿'), findsOneWidget);
      // The room's name in one script as the title, in the other beside the number.
      expect(find.text(english ? 'Tea in Blossom Haze' : '樱雾茶寮'), findsOneWidget);
      expect(find.text(english ? '樱雾茶寮' : 'Tea in Blossom Haze'), findsOneWidget);
      expect(find.text(english ? 'The tea half cold,\nthe blossoms still falling.' : '茶凉了一半，\n花还在落。'), findsOneWidget);
      expect(find.text('@flyingfish_dev'), findsOneWidget);
      expect(find.text('2026.08.22'), findsOneWidget);
      expect(find.text(english ? '19 days together' : '同行 19 天'), findsOneWidget);
      // The stamp carries the repo link as a code.
      final stamp = find.byKey(const ValueKey('whale-island-card-stamp'));
      expect(stamp, findsOneWidget);
      expect(
        tester.widget<QrCodeView>(find.descendant(of: stamp, matching: find.byType(QrCodeView))).data,
        'https://github.com/ccch1mneyyy/dsh-go',
      );
      expect(tester.takeException(), isNull);
    }
  });

  testWidgets('WhaleIslandCollectorPoster renders an unnumbered preview on the bundled cut-out', (tester) async {
    const data = WhaleIslandPosterData(dna: WhaleIslandDna.defaultPreview, starLit: false, daysTogether: 1);

    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(390, 844);
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      MaterialApp(
        theme: withTestFonts(buildDarkTheme()),
        locale: AppLocale.zhCN,
        supportedLocales: AppLocale.supported,
        localizationsDelegates: L10n.localizationsDelegates,
        home: const Scaffold(
          body: Center(
            child: Padding(
              padding: EdgeInsets.all(16),
              child: WhaleIslandCollectorPoster(data: data),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('whale-island-poster-cover')), findsOneWidget);
    expect(find.byKey(const ValueKey('whale-island-poster-snapshot')), findsNothing);
    // A preview has no number: the header says so and the footer says how to get one.
    expect(find.textContaining('号鲸屿'), findsNothing);
    expect(find.text('鲸屿 · 待编号'), findsOneWidget);
    expect(find.text('点亮 Star，领取你的编号'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('WhaleIslandPosterSheet invokes save & share callbacks with 3x pixelRatio and shows SnackBar feedback', (
    tester,
  ) async {
    final captureCalls = <double>[];
    final savedFiles = <(Uint8List, String)>[];
    final sharedCalls = <(Uint8List, String, String)>[];

    final data = WhaleIslandPosterData(
      dna: _sampleDna,
      starLit: true,
      serialNo: 42,
      githubId: 4242,
      handle: 'flyingfish_dev',
      daysTogether: 7,
      snapshotBytes: _samplePngBytes,
    );

    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(390, 844);
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          theme: withTestFonts(buildDarkTheme()),
          locale: AppLocale.zhCN,
          supportedLocales: AppLocale.supported,
          localizationsDelegates: L10n.localizationsDelegates,
          home: Scaffold(
            body: Align(
              alignment: Alignment.bottomCenter,
              child: WhaleIslandPosterSheet(
                data: data,
                capturePng: (key, {pixelRatio = 3.0}) async {
                  expect(key.currentContext?.findRenderObject(), isNotNull);
                  captureCalls.add(pixelRatio);
                  return _samplePngBytes;
                },
                onSavePng: (bytes, fileName) async {
                  savedFiles.add((bytes, fileName));
                  return 'Pictures/DSH Go/$fileName';
                },
                onSharePng: (bytes, fileName, text) async {
                  sharedCalls.add((bytes, fileName, text));
                },
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    // The card starts on its own room's paper; a swatch moves it to another.
    WhaleIslandTheme? paper() =>
        tester.widget<WhaleIslandCollectorPoster>(find.byType(WhaleIslandCollectorPoster)).paper;
    expect(paper(), WhaleIslandTheme.sakuraLoft);
    await tester.tap(find.byKey(const ValueKey('whale-island-card-paper-midnight_galaxy')));
    await tester.pumpAndSettle();
    expect(paper(), WhaleIslandTheme.midnightGalaxy);

    // Tap Save to Photos.
    await tester.tap(find.byKey(const ValueKey('whale-island-poster-save')));
    await tester.pumpAndSettle();
    expect(captureCalls, [3.0]);
    expect(savedFiles.length, 1);
    expect(savedFiles.single.$1, _samplePngBytes);
    expect(savedFiles.single.$2, 'dsh_whale_island_no_00042.png');
    expect(find.text('已保存到相册'), findsOneWidget);

    // Tap Share Card.
    await tester.tap(find.byKey(const ValueKey('whale-island-poster-share')));
    await tester.pumpAndSettle();
    expect(captureCalls, [3.0, 3.0]);
    expect(sharedCalls.length, 1);
    expect(sharedCalls.single.$1, _samplePngBytes);
    expect(sharedCalls.single.$2, 'dsh_whale_island_no_00042.png');
    expect(sharedCalls.single.$3, contains('第 42 号鲸屿'));
    expect(sharedCalls.single.$3, contains('github.com/ccch1mneyyy/dsh-go'));

    // Let saved-check reset timer settle cleanly.
    await tester.pump(const Duration(seconds: 2));
    expect(tester.takeException(), isNull);
  });

  testWidgets('WhaleIslandPosterSheet default save uses mediaChannelProvider and surfaces failure cleanly', (
    tester,
  ) async {
    final successMedia = _FakeMediaChannel();
    final data = WhaleIslandPosterData(
      dna: _sampleDna,
      starLit: true,
      serialNo: 7,
      githubId: 777,
      handle: 'star_keeper',
      snapshotBytes: _samplePngBytes,
    );

    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(390, 844);
    addTearDown(tester.view.reset);

    // 1) Successful default save through mediaChannelProvider.
    await tester.pumpWidget(
      ProviderScope(
        overrides: [mediaChannelProvider.overrideWithValue(successMedia)],
        child: MaterialApp(
          theme: withTestFonts(buildLightTheme()),
          locale: AppLocale.zhCN,
          supportedLocales: AppLocale.supported,
          localizationsDelegates: L10n.localizationsDelegates,
          home: Scaffold(
            body: Align(
              alignment: Alignment.bottomCenter,
              child: WhaleIslandPosterSheet(data: data, capturePng: (_, {pixelRatio = 3.0}) async => _samplePngBytes),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const ValueKey('whale-island-poster-save')));
    await tester.pumpAndSettle();
    expect(successMedia.saved.length, 1);
    expect(successMedia.saved.single.name, 'dsh_whale_island_no_00007.png');
    expect(successMedia.saved.single.mime, 'image/png');
    expect(find.text('已保存到相册'), findsOneWidget);
    await tester.pump(const Duration(seconds: 2));

    // 2) Unsupported desktop / missing plugin channel -> clear failure SnackBar without throwing.
    final failingMedia = _FakeMediaChannel(throwError: MissingPluginException('no gallery on desktop'));
    await tester.pumpWidget(
      ProviderScope(
        overrides: [mediaChannelProvider.overrideWithValue(failingMedia)],
        child: MaterialApp(
          theme: withTestFonts(buildDarkTheme()),
          locale: AppLocale.zhCN,
          supportedLocales: AppLocale.supported,
          localizationsDelegates: L10n.localizationsDelegates,
          home: Scaffold(
            body: Align(
              alignment: Alignment.bottomCenter,
              child: WhaleIslandPosterSheet(data: data, capturePng: (_, {pixelRatio = 3.0}) async => _samplePngBytes),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const ValueKey('whale-island-poster-save')));
    await tester.pumpAndSettle();
    expect(find.text('保存失败，可改用系统分享'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('captureWhaleIslandPosterPng exports genuine PNG bytes from a mounted RepaintBoundary', (tester) async {
    final boundaryKey = GlobalKey();
    final data = WhaleIslandPosterData(
      dna: _sampleDna,
      starLit: true,
      serialNo: 42,
      githubId: 1048576,
      handle: 'flyingfish_dev',
      snapshotBytes: _samplePngBytes,
    );

    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(420, 600);
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      MaterialApp(
        theme: withTestFonts(buildDarkTheme()),
        locale: AppLocale.zhCN,
        supportedLocales: AppLocale.supported,
        localizationsDelegates: L10n.localizationsDelegates,
        home: Scaffold(
          body: Center(
            child: RepaintBoundary(
              key: boundaryKey,
              child: SizedBox(
                width: WhaleIslandCollectorPoster.logicalWidth,
                height: WhaleIslandCollectorPoster.logicalHeight,
                child: WhaleIslandCollectorPoster(data: data),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final pngBytes = await tester.runAsync(() => captureWhaleIslandPosterPng(boundaryKey, pixelRatio: 1.0));
    expect(pngBytes, isNotNull);
    expect(pngBytes!.length, greaterThan(100));
    // Verify genuine PNG signature (89 50 4E 47 0D 0A 1A 0A).
    expect(pngBytes.sublist(0, 8), [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]);
    expect(tester.takeException(), isNull);
  });
}
