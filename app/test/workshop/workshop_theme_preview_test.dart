import 'dart:convert';
import 'dart:io';

import 'package:dsh_app/companion/companion_pack.dart';
import 'package:dsh_app/pets/pet_library.dart';
import 'package:dsh_app/state/appearance_state.dart';
import 'package:dsh_app/themes/theme_library.dart';
import 'package:dsh_app/themes/theme_pack.dart';
import 'package:dsh_app/update/update_http.dart';
import 'package:dsh_app/workshop/workshop_client.dart';
import 'package:dsh_app/workshop/workshop_models.dart';
import 'package:dsh_app/workshop/workshop_repository.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support.dart';

Map<String, Object?> _themeJson({
  String id = 'cobalt-codex',
  String name = 'Cobalt Codex',
  String seed = '#1C3B8F',
  String? backdropImage,
}) => {
  'schema': 1,
  'id': id,
  'name': name,
  'author': 'Author',
  'license': 'CC0-1.0',
  'source': 'https://source.example/$id',
  'palette': {'seed': seed},
  if (backdropImage != null) 'surfaces': {'backdropImage': backdropImage},
};

void main() {
  late Directory root;
  late Directory appThemesDir;
  late Directory downloadsDir;
  late Directory previewTempRoot;

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    root = Directory.systemTemp.createTempSync('workshop-theme-preview-test-');
    appThemesDir = Directory('${root.path}/app-themes');
    downloadsDir = Directory('${root.path}/downloads');
    previewTempRoot = Directory('${root.path}/preview-tmp');
  });

  tearDown(() {
    if (root.existsSync()) root.deleteSync(recursive: true);
  });

  WorkshopRepository makeRepo(FakeWorkshopHttp http, {ThemeLibrary? themes, Directory? downloads}) {
    final client = WorkshopClient(
      origin: workshopTestOrigin,
      cacheFile: File('${root.path}/cache.json'),
      http: http,
    );
    return WorkshopRepository(
      client: client,
      packages: LocalWorkshopPackages(
        pets: PetLibrary(() async => Directory('${root.path}/pets')),
        companion: CompanionPackStore(Directory('${root.path}/companion')),
        themes: themes ?? ThemeLibrary(() async => appThemesDir),
      ),
      downloadDirectory: downloads ?? downloadsDir,
      appVersion: '2.0.0',
      freeBytes: () async => 512 * 1024 * 1024,
    );
  }

  test('downloads and validates uninstalled theme into isolated temp dir with zero persistence', () async {
    final png = workshopPng(16, 16);
    final zipFile = workshopZip(root, {
      'theme.json': utf8.encode(jsonEncode(_themeJson(backdropImage: 'bg.png'))),
      'bg.png': png,
      'preview.png': png,
    });
    final zipBytes = zipFile.readAsBytesSync();
    final meta = workshopMeta(kind: 'theme', id: 'cobalt-codex', version: '1.0.0', bytes: zipBytes);
    final entryJson = workshopEntryJson(metadata: meta);
    final entry = WorkshopEntry.fromJson(entryJson);

    final http = FakeWorkshopHttp((method, url, headers, body) {
      if (url.path == '/market/workshop.json') {
        return workshopJsonResponse(workshopCatalogJson(entries: [entryJson]));
      }
      if (url.path == entry.metadata.archivePath) {
        return UpdateHttpResponse(
          status: 200,
          contentLength: zipBytes.length,
          body: Stream.value(zipBytes),
        );
      }
      return workshopJsonResponse({'error': 'workshop_not_found'}, status: 404);
    });

    final themes = ThemeLibrary(() async => appThemesDir);
    final repo = makeRepo(http, themes: themes);
    final session = await repo.prepareThemePreview(entry, previewTempRoot: previewTempRoot);

    expect(session.pack.name, 'Cobalt Codex');
    expect(session.pack.folderPath, isNotNull);
    expect(session.tempDir, isNotNull);
    expect(session.tempDir!.existsSync(), isTrue);
    expect(session.tempFontId, startsWith('preview-'));
    // Must never touch <appSupport>/themes/ or create a Workshop receipt.
    expect(appThemesDir.existsSync(), isFalse);
    expect(await themes.list(), isEmpty);
    expect(await themes.workshopReceipts(), isEmpty);
    expect(File('${session.tempDir!.path}/.workshop-source.json').existsSync(), isFalse);

    // Dispose removes temporary folder cleanly and is idempotent.
    await session.dispose();
    expect(session.disposed, isTrue);
    expect(session.tempDir!.existsSync(), isFalse);
    await session.dispose();
  });

  test('reuses an already-installed identical Workshop theme without downloading or deleting it on dispose', () async {
    final zipFile = workshopZip(root, {
      'theme.json': utf8.encode(jsonEncode(_themeJson(id: 'local-paper', name: 'Local Paper'))),
    });
    final zipBytes = zipFile.readAsBytesSync();
    final meta = workshopMeta(kind: 'theme', id: 'local-paper', version: '1.2.0', bytes: zipBytes);
    final entryJson = workshopEntryJson(metadata: meta);
    final entry = WorkshopEntry.fromJson(entryJson);

    final http = FakeWorkshopHttp((method, url, headers, body) {
      if (url.path == '/market/workshop.json') {
        return workshopJsonResponse(workshopCatalogJson(entries: [entryJson]));
      }
      if (url.path == entry.metadata.archivePath) {
        return UpdateHttpResponse(
          status: 200,
          contentLength: zipBytes.length,
          body: Stream.value(zipBytes),
        );
      }
      return workshopJsonResponse({'error': 'workshop_not_found'}, status: 404);
    });

    final themes = ThemeLibrary(() async => appThemesDir);
    final repo = makeRepo(http, themes: themes);
    await repo.install(entry);
    final requestsBefore = http.requests.length;

    final session = await repo.prepareThemePreview(entry, previewTempRoot: previewTempRoot);
    expect(http.requests.length, requestsBefore, reason: 'already installed theme should not hit network');
    expect(session.pack.name, 'Local Paper');
    expect(session.tempDir, isNull);
    expect(session.tempFontId, isNull);

    await session.dispose();
    // Installed theme stays intact after preview disposal.
    final stillInstalled = await themes.list();
    expect(stillInstalled.map((t) => t.publicId), ['local-paper']);
  });

  test('rejects non-theme entries, corrupted archive digests, and mismatched inner theme id without leaking temp dir', () async {
    final petEntry = WorkshopEntry.fromJson(workshopEntryJson(metadata: workshopMeta(kind: 'pet', id: 'cat')));
    final repo = makeRepo(FakeWorkshopHttp((_, _, _, _) => workshopJsonResponse({}, status: 404)));
    await expectLater(
      repo.prepareThemePreview(petEntry, previewTempRoot: previewTempRoot),
      workshopError('workshop_unsupported_kind'),
    );

    // Mismatched inner theme id vs catalog metadata id.
    final mismatchZip = workshopZip(root, {
      'theme.json': utf8.encode(jsonEncode(_themeJson(id: 'other-id', name: 'Mismatch'))),
    });
    final mismatchBytes = mismatchZip.readAsBytesSync();
    final mismatchMeta = workshopMeta(kind: 'theme', id: 'declared-id', version: '1.0.0', bytes: mismatchBytes);
    final mismatchEntryJson = workshopEntryJson(metadata: mismatchMeta);
    final mismatchEntry = WorkshopEntry.fromJson(mismatchEntryJson);
    final mismatchHttp = FakeWorkshopHttp((method, url, headers, body) {
      if (url.path == '/market/workshop.json') {
        return workshopJsonResponse(workshopCatalogJson(entries: [mismatchEntryJson]));
      }
      return UpdateHttpResponse(status: 200, contentLength: mismatchBytes.length, body: Stream.value(mismatchBytes));
    });
    final mismatchRepo = makeRepo(mismatchHttp);
    await expectLater(
      mismatchRepo.prepareThemePreview(mismatchEntry, previewTempRoot: previewTempRoot),
      workshopError('workshop_theme_bad_pack'),
    );
    expect(previewTempRoot.existsSync() ? previewTempRoot.listSync() : const [], isEmpty);

    // Corrupted download bytes fail SHA check (fresh download slot so cached ZIP isn't reused).
    final badBytes = List<int>.filled(mismatchBytes.length, 0x41);
    final shaHttp = FakeWorkshopHttp((method, url, headers, body) {
      if (url.path == '/market/workshop.json') {
        return workshopJsonResponse(workshopCatalogJson(entries: [mismatchEntryJson]));
      }
      return UpdateHttpResponse(status: 200, contentLength: badBytes.length, body: Stream.value(badBytes));
    });
    final shaRepo = makeRepo(shaHttp, downloads: Directory('${root.path}/downloads-sha'));
    await expectLater(
      shaRepo.prepareThemePreview(mismatchEntry, previewTempRoot: previewTempRoot),
      workshopError('workshop_sha_mismatch'),
    );
  });

  test('themePreviewOverrideProvider overrides active theme/fonts in memory only, never writes notify_color, and restores on clear', () async {
    SharedPreferences.setMockInitialValues({'appearance.preset': 'mist'});
    final container = ProviderContainer();
    addTearDown(container.dispose);

    // Wait for appearance settings to load.
    await container.read(appearanceProvider.notifier).selectPreset('mist');
    final initialAccent = container.read(accentProvider);
    await Future<void>.delayed(Duration.zero);
    final prefs = await SharedPreferences.getInstance();
    final initialNotifyColor = prefs.getInt(AppearanceController.notifyColorKey);
    expect(initialNotifyColor, initialAccent.seed.toARGB32());

    final previewPack1 = ThemePack.parse(_themeJson(id: 'preview-a', name: 'Preview A', seed: '#D946EF'));
    final previewPack2 = ThemePack.parse(_themeJson(id: 'preview-b', name: 'Preview B', seed: '#059669'));
    var disposed1 = 0;
    var disposed2 = 0;

    container.read(themePreviewOverrideProvider.notifier).startThemePreview(
      pack: previewPack1,
      fonts: const {'custom.ttf': 'dsh-theme-preview-1'},
      onDispose: () => disposed1++,
    );

    expect(container.read(activeThemePackProvider), previewPack1);
    expect(container.read(activeThemeFontsProvider), {'custom.ttf': 'dsh-theme-preview-1'});
    final previewAccent1 = container.read(accentProvider);
    expect(previewAccent1.seed.toARGB32(), isNot(initialAccent.seed.toARGB32()));
    await Future<void>.delayed(Duration.zero);
    // Hard requirement: temporary preview must never overwrite persisted notify_color or theme_pack.
    expect(prefs.getInt(AppearanceController.notifyColorKey), initialNotifyColor);
    expect(prefs.getString('appearance.theme_pack'), isNull);

    // Starting a second preview disposes the first session automatically.
    container.read(themePreviewOverrideProvider.notifier).startThemePreview(
      pack: previewPack2,
      fonts: const {'other.ttf': 'dsh-theme-preview-2'},
      onDispose: () => disposed2++,
    );
    expect(disposed1, 1);
    expect(container.read(activeThemePackProvider), previewPack2);
    expect(container.read(activeThemeFontsProvider), {'other.ttf': 'dsh-theme-preview-2'});
    expect(prefs.getInt(AppearanceController.notifyColorKey), initialNotifyColor);

    // Clearing preview restores the original preset immediately and disposes session 2.
    container.read(themePreviewOverrideProvider.notifier).clearThemePreview();
    expect(disposed2, 1);
    expect(container.read(themePreviewOverrideProvider), isNull);
    expect(container.read(activeThemePackProvider), isNull);
    expect(container.read(activeThemeFontsProvider), isEmpty);
    expect(container.read(accentProvider).seed.toARGB32(), initialAccent.seed.toARGB32());
  });
}
