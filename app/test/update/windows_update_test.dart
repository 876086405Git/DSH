import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:dsh_app/l10n/l10n.dart';
import 'package:dsh_app/state/android_features.dart';
import 'package:dsh_app/state/update_state.dart';
import 'package:dsh_app/ui/update/update_sheet.dart';
import 'package:dsh_app/update/release.dart';
import 'package:dsh_app/update/update_config.dart';
import 'package:dsh_app/update/version.dart';
import 'package:dsh_app/update/windows_installer.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../chat/support/harness.dart' show testTheme;
import 'support.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const channel = MethodChannel('dsh/windows');
  final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  late Directory dir;
  late FakeHttp http;
  late DateTime now;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    dir = await Directory.systemTemp.createTemp('dsh_win_update_');
    http = FakeHttp();
    now = DateTime(2026, 12, 19, 10);
  });

  tearDown(() async {
    messenger.setMockMethodCallHandler(channel, null);
    await dir.delete(recursive: true);
  });

  group('ReleaseInfo desktop windows-x64 parsing', () {
    test('parseGithubRelease prefers -setup.exe over portable .zip', () {
      final info = parseGithubRelease({
        'tag_name': 'v2.2.0',
        'name': 'DSH Go 2.2.0',
        'body': '### 中文\n桌面端升级\n### English\nDesktop upgrade',
        'assets': [
          {
            'name': 'dsh-go-windows-x64-2.2.0.zip',
            'browser_download_url': 'https://example.test/dsh-go-windows-x64-2.2.0.zip',
            'size': 1000,
          },
          {
            'name': 'dsh-go-windows-x64-2.2.0-setup.exe',
            'browser_download_url': 'https://example.test/dsh-go-windows-x64-2.2.0-setup.exe',
            'size': 900,
            'digest': 'sha256:${'a' * 64}',
          },
        ],
      });
      expect(info.desktopAsset?.name, 'dsh-go-windows-x64-2.2.0-setup.exe');
      expect(info.desktopAsset?.sha256, 'a' * 64);
    });

    test('parseGithubRelease falls back to portable .zip when -setup.exe is absent', () {
      final info = parseGithubRelease({
        'tag_name': 'v2.2.0',
        'assets': [
          {
            'name': 'dsh-go-windows-x64-2.2.0.zip',
            'browser_download_url': 'https://example.test/dsh-go-windows-x64-2.2.0.zip',
            'size': 1000,
          },
        ],
      });
      expect(info.desktopAsset?.name, 'dsh-go-windows-x64-2.2.0.zip');
    });

    test('toManifestJson and parseUpdateManifest round-trip windows-x64 alongside Android APKs', () {
      final base = Uri.parse('https://dl.chimneys.ai/update.json');
      final manifest = {
        'schema': 1,
        'version': '2.2.0+12190100',
        'tag': 'v2.2.0',
        'notes': '### 中文\n新版',
        'assets': {
          'arm64': {'name': 'dsh-go-2.2.0-arm64.apk', 'size': 200, 'sha256': 'b' * 64},
          'windows-x64': {
            'name': 'dsh-go-windows-x64-2.2.0-setup.exe',
            'url': 'download/2.2.0/dsh-go-windows-x64-2.2.0-setup.exe',
            'size': 123456,
            'sha256': 'c' * 64,
          },
        },
      };
      final parsed = parseUpdateManifest(manifest, base: base);
      expect(parsed.apks[ApkFlavor.arm64]?.name, 'dsh-go-2.2.0-arm64.apk');
      expect(parsed.desktopAsset?.name, 'dsh-go-windows-x64-2.2.0-setup.exe');
      expect(parsed.desktopAsset?.url.toString(), 'https://dl.chimneys.ai/download/2.2.0/dsh-go-windows-x64-2.2.0-setup.exe');

      final roundTripped = parseUpdateManifest(parsed.toManifestJson());
      expect(roundTripped.desktopAsset?.name, 'dsh-go-windows-x64-2.2.0-setup.exe');
      expect(roundTripped.desktopAsset?.sha256, 'c' * 64);
    });
  });

  group('WindowsUpdateInstaller + AppUpdateController', () {
    test('inspect validates PE MZ header and rejects corrupt payloads', () async {
      final good = File('${dir.path}/setup.exe')..writeAsBytesSync([0x4D, 0x5A, 0x90, 0x00]);
      final bad = File('${dir.path}/corrupt.exe')..writeAsBytesSync([0x00, 0x00, 0x01, 0x02]);
      final installer = WindowsUpdateInstaller(currentVersion: '2.1.1+1', onQuit: () async {});

      expect((await installer.inspect(good.path)).valid, isTrue);
      expect((await installer.inspect(bad.path)).valid, isFalse);
    });

    test('full desktop check → download → SHA-256 verify → silent install launches installer and quits', () async {
      final payload = Uint8List.fromList([0x4D, 0x5A, ...utf8.encode('fake-inno-installer-bytes')]);
      final digest = sha256.convert(payload).toString();
      const feed = 'https://dl.chimneys.ai/update.json';
      const exeUrl = 'https://dl.chimneys.ai/download/2.2.0/dsh-go-windows-x64-2.2.0-setup.exe';

      http.routes[feed] = (_, _) => textResponse(
        jsonEncode({
          'schema': 1,
          'version': '2.2.0+12190100',
          'tag': 'v2.2.0',
          'notes': '### 中文\n一键更新测试',
          'assets': {
            'windows-x64': {
              'name': 'dsh-go-windows-x64-2.2.0-setup.exe',
              'url': exeUrl,
              'size': payload.length,
              'sha256': digest,
            },
          },
        }),
      );
      http.routes[exeUrl] = fileRoute(payload);

      final calls = <MethodCall>[];
      messenger.setMockMethodCallHandler(channel, (call) async {
        calls.add(call);
        return switch (call.method) {
          'getDesktopInstallInfo' => {
            'installed': true,
            'installDir': r'C:\Users\Tester\AppData\Local\Programs\DSH Go',
            'exePath': r'C:\Users\Tester\AppData\Local\Programs\DSH Go\dsh_go.exe',
            'freeBytes': 10 * 1024 * 1024 * 1024,
          },
          'launchDesktopInstaller' => true,
          _ => null,
        };
      });

      var quitCalled = false;
      final installer = WindowsUpdateInstaller(
        currentVersion: '2.1.1+1',
        onQuit: () async => quitCalled = true,
      );

      final container = ProviderContainer(
        overrides: [
          operatingSystemProvider.overrideWithValue('windows'),
          updateHttpProvider.overrideWithValue(http),
          updateInstallerProvider.overrideWithValue(installer),
          updateSourcesProvider.overrideWithValue(
            UpdateSources(feed: Uri.parse(feed), useGithubApi: false, mirrors: const []),
          ),
          updateClockProvider.overrideWithValue(() => now),
          updateDirectoryProvider.overrideWithValue(() async => dir),
        ],
      );
      addTearDown(container.dispose);

      final controller = container.read(appUpdateProvider.notifier);
      await controller.ready;
      expect(container.read(appUpdateProvider).desktopInstaller, isTrue);
      expect(container.read(appUpdateProvider).installable, isTrue);

      expect(await controller.check(), UpdateCheckPhase.available);
      expect(container.read(appUpdateProvider).asset?.name, 'dsh-go-windows-x64-2.2.0-setup.exe');

      await controller.startDownload();
      expect(container.read(appUpdateProvider).task, UpdateTaskPhase.ready);

      await controller.install();
      await Future<void>.delayed(const Duration(milliseconds: 180));

      final launch = calls.where((c) => c.method == 'launchDesktopInstaller').single;
      final args = launch.arguments as Map;
      expect(args['silent'], isTrue);
      expect(args['installDir'], r'C:\Users\Tester\AppData\Local\Programs\DSH Go');
      expect(quitCalled, isTrue);
    });

    test('installed Windows 2.1.1+1 ignores Android build number in 2.1.1+12182256 manifest', () async {
      const feed = 'https://dl.chimneys.ai/update.json';
      final manifestJson = jsonEncode({
        'schema': 1,
        'version': '2.1.1+12182256',
        'tag': 'v2.1.1',
        'assets': {
          'windows-x64': {
            'name': 'dsh-go-windows-x64-2.1.1-setup.exe',
            'url': 'https://dl.chimneys.ai/download/2.1.1/dsh-go-windows-x64-2.1.1-setup.exe',
            'size': 69637036,
            'sha256': 'a' * 64,
          },
        },
      });
      SharedPreferences.setMockInitialValues({'update_latest': manifestJson});
      http.routes[feed] = (_, _) => textResponse(manifestJson);

      messenger.setMockMethodCallHandler(channel, (call) async {
        if (call.method == 'getDesktopInstallInfo') {
          return {'installed': true, 'installDir': r'C:\Apps\DSH Go', 'freeBytes': 10 << 30};
        }
        return null;
      });

      final installer = WindowsUpdateInstaller(currentVersion: '2.1.1+1', onQuit: () async {});
      final container = ProviderContainer(
        overrides: [
          operatingSystemProvider.overrideWithValue('windows'),
          updateHttpProvider.overrideWithValue(http),
          updateInstallerProvider.overrideWithValue(installer),
          updateSourcesProvider.overrideWithValue(
            UpdateSources(feed: Uri.parse(feed), useGithubApi: false, mirrors: const []),
          ),
          updateClockProvider.overrideWithValue(() => now),
          updateDirectoryProvider.overrideWithValue(() async => dir),
        ],
      );
      addTearDown(container.dispose);

      final controller = container.read(appUpdateProvider.notifier);
      await controller.ready;
      expect(container.read(appUpdateProvider).current.build, isNull);
      expect(container.read(appUpdateProvider).hasUpdate, isFalse);
      expect(await controller.check(), UpdateCheckPhase.upToDate);
      expect(container.read(appUpdateProvider).hasUpdate, isFalse);
    });

    testWidgets('UpdateSheet hides Android Shizuku/ADB and Export APK on Windows desktop', (tester) async {
      AppLocale.use(AppLocale.zhCN);
      final state = AppUpdateState(
        loaded: true,
        installable: true,
        desktopInstaller: true,
        current: const AppVersion(2, 1, 1),
        check: UpdateCheckPhase.available,
        task: UpdateTaskPhase.ready,
        apkHere: true,
        latest: ReleaseInfo(
          version: const AppVersion(2, 2, 0),
          tag: 'v2.2.0',
          apks: const {},
          desktopAsset: ReleaseAsset(
            name: 'dsh-go-windows-x64-2.2.0-setup.exe',
            url: Uri.parse('https://dl.chimneys.ai/download/2.2.0/dsh-go-windows-x64-2.2.0-setup.exe'),
            size: 104 * 1024 * 1024,
            sha256: 'd' * 64,
          ),
          notes: '### 中文\n- 桌面端一键安装包与自动更新',
        ),
      );

      await tester.pumpWidget(
        ProviderScope(
          overrides: [appUpdateProvider.overrideWith(() => _FixedDesktopUpdate(state))],
          child: MaterialApp(
            theme: testTheme(Brightness.light),
            locale: AppLocale.zhCN,
            supportedLocales: AppLocale.supported,
            localizationsDelegates: const [L10n.delegate, ...GlobalMaterialLocalizations.delegates],
            home: const Scaffold(body: UpdateSheet()),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('DSH Go 2.2.0'), findsOneWidget);
      expect(find.text('2.1.1 → 2.2.0'), findsOneWidget);
      expect(find.text('安装并重启'), findsOneWidget);
      expect(find.byKey(const ValueKey('update-route-system')), findsNothing);
      expect(find.byKey(const ValueKey('update-export-apk')), findsNothing);
    });
  });
}

class _FixedDesktopUpdate extends AppUpdateController {
  _FixedDesktopUpdate(this._state);
  final AppUpdateState _state;

  @override
  AppUpdateState build() => _state;
}
