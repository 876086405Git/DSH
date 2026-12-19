import 'dart:async';

import 'package:dsh_app/app.dart';
import 'package:dsh_app/plugins/native/native_model.dart';
import 'package:dsh_app/plugins/native/native_state.dart';
import 'package:dsh_app/state/appearance_state.dart';
import 'package:dsh_app/state/hosts_state.dart';
import 'package:dsh_app/state/plugins_state.dart';
import 'package:dsh_app/state/settings_state.dart';
import 'package:dsh_app/themes/plugin_theme_mapper.dart';
import 'package:dsh_app/ui/settings/appearance/theme_packs_section.dart';
import 'package:dsh_app/ui/theme/theme.dart';
import 'package:dsh_client/dsh_client.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../plugins/native/support.dart' show FakeSocket;
import '../shell/golden_harness.dart' show FakeSettings;
import '../ui_config/support.dart';

class _NoWallpaper extends DynamicColorChannel {
  const _NoWallpaper();

  @override
  Future<Color?> wallpaperAccent() async => null;
}

class _FakeBridge implements NativeBridge {
  final List<String> lifecycleEvents = [];

  @override
  Future<bool> lifecycleEvent(String event, {DshGoScope scope = DshGoScope.none}) async {
    lifecycleEvents.add(event);
    return true;
  }

  @override
  DshGoStream openStream({String? locale}) => throw UnimplementedError();

  @override
  Future<DshGoContributions?> contributions(DshGoCaps caps, {DshGoContributions? previous}) async => null;

  @override
  Future<DshGoView> view(String pkg, String id, {DshGoScope scope = DshGoScope.none, required DshGoCaps caps}) =>
      throw UnimplementedError();

  @override
  Future<DshGoInvokeResult> invoke(DshGoInvocation invocation) => throw UnimplementedError();

  @override
  ImageProvider? asset(String pkg, String path) => null;

  @override
  Future<DshGoMentionResult> queryMentions({
    required String query,
    String? prefix,
    DshGoScope scope = DshGoScope.none,
    String? locale,
  }) => throw UnimplementedError();

  @override
  Future<DshGoFenceResult> renderFence({
    required String pkg,
    required String id,
    required String language,
    required String content,
    DshGoScope scope = DshGoScope.none,
    String? locale,
  }) => throw UnimplementedError();

  @override
  Future<DshGoBeforeSendResult> beforeSend({
    required List<String> plugins,
    required String text,
    DshGoScope scope = DshGoScope.none,
    List<DshGoAttachmentMeta> attachments = const [],
    String? locale,
  }) => throw UnimplementedError();

  @override
  Future<DshGoBinary> readAttachment(String pkg, {required String src, String? stream}) => throw UnimplementedError();

  @override
  Future<DshGoCanvasManifest> fetchCanvasManifest(String pkg, String id) => throw UnimplementedError();

  @override
  Future<DshGoBinary> fetchCanvasAsset(String pkg, String id, String relPath) => throw UnimplementedError();

  @override
  Future<bool> deleteStorage(String pkg) async => false;
}

class _StreamFakeBridge extends _FakeBridge {
  _StreamFakeBridge(this._stream, this._eventsOut);

  final DshGoStream _stream;
  final List<String> _eventsOut;

  @override
  DshGoStream openStream({String? locale}) => _stream;

  @override
  Future<bool> lifecycleEvent(String event, {DshGoScope scope = DshGoScope.none}) async {
    _eventsOut.add(event);
    return true;
  }
}

NativeTheme _samplePluginTheme({
  String pkg = '@acme/nord-pack',
  String id = 'nord-frost',
  String label = '北欧冰霜',
  String? pluginTitle = 'Nord 插件',
  String seed = '#2E5B88',
}) => NativeTheme(
  package: pkg,
  pluginTitle: pluginTitle,
  contribution: DshGoThemeContribution(
    id: id,
    label: label,
    description: '冷色调阅读主题',
    extendsTheme: 'paper',
    seed: seed,
    seedDark: '#88C0D0',
    tintHue: 213,
    tintChroma: 0.75,
    glowOpacity: 0.45,
    light: const {
      'surface': '#F2F6FA',
      'onSurface': '#1D2939',
      'cardFill': '#CCFFFFFF',
      // Non-alpha token with alpha channel should be ignored defensively.
      'link': '#80112233',
    },
    dark: const {'surface': '#161C24', 'onSurface': '#E5ECF4', 'chromeFill': '#CC1D2530'},
    surface: const {
      'preset': 'elevated',
      'pattern': 'waves',
      'patternOpacity': 0.12,
      'backdropGradient': 'radial',
      'glowLayout': 'top',
    },
    bubble: const {
      'userStyle': 'gradient',
      'assistantStyle': 'leftRule',
      'corners': 18,
      'cornerStyle': 'bevel',
      'bubbleCorners': 'leaf',
      'headerStyle': 'outlined',
      'composerStyle': 'solidPaper',
      'sendButtonStyle': 'tonal',
      'sendButtonShape': 'squircle',
      'codeBlockStyle': 'card',
      'turnDivider': 'fade',
    },
  ),
);

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  group('plugin_theme_mapper', () {
    test('ID namespace helpers isolate plugin themes cleanly', () {
      final qid = pluginThemeIdFor('@acme/nord-pack', 'nord-frost');
      expect(qid, 'plugin:@acme/nord-pack:nord-frost');
      expect(isPluginThemeId(qid), isTrue);
      expect(isPluginThemeId('paper'), isFalse);
      expect(isPluginThemeId('user-nord'), isFalse);

      final parsed = parsePluginThemeId(qid);
      expect(parsed, (package: '@acme/nord-pack', id: 'nord-frost'));
      expect(parsePluginThemeId('plugin:bad'), isNull);
      expect(parsePluginThemeId('plugin:a:b:c'), isNull);
      expect(parsePluginThemeId('plugin::id'), isNull);
    });

    test('maps all calibrated ThemePack enums zero-loss and strips copy/assets on extends', () {
      final theme = _samplePluginTheme();
      final pack = themePackFromNativeTheme(theme);

      expect(pack.id, 'plugin:@acme/nord-pack:nord-frost');
      expect(pack.isPluginTheme, isTrue);
      expect(pack.name, '北欧冰霜');
      expect(pack.author, 'Nord 插件');
      expect(pack.description, '冷色调阅读主题');
      expect(pack.palette.seed, 0xFF2E5B88);
      expect(pack.palette.seedDark, 0xFF88C0D0);
      expect(pack.palette.tintHue, 213);
      expect(pack.palette.tintChroma, 0.75);
      expect(pack.palette.glowOpacity, 0.45);
      expect(pack.palette.light.surface, 0xFFF2F6FA);
      expect(pack.palette.light.cardFill, 0xCCFFFFFF);
      expect(pack.palette.dark.chromeFill, 0xCC1D2530);
      // Disallowed 8-digit hex on non-alpha key `link` was dropped (kept paper base #33577A).
      expect(pack.palette.light.link, ThemePack.paper.palette.light.link);

      expect(pack.surfaces.preset, ThemeSurfacePreset.elevated);
      expect(pack.surfaces.pattern, ThemeBackdropPattern.waves);
      expect(pack.surfaces.patternOpacity, 0.12);
      expect(pack.surfaces.backdropGradient, ThemeBackdropGradient.radial);
      expect(pack.surfaces.glowLayout, ThemeGlowLayout.top);
      expect(pack.surfaces.backdropImage, isNull);

      expect(pack.shapes.bubbleRadius, 18.0);
      expect(pack.shapes.cornerStyle, ThemeCornerStyle.bevel);
      expect(pack.shapes.bubbleCorners, ThemeBubbleCorners.leaf);

      expect(pack.components.userBubbleStyle, ThemeUserBubbleStyle.gradient);
      expect(pack.components.assistantStyle, ThemeAssistantStyle.leftRule);
      expect(pack.components.headerStyle, ThemeHeaderStyle.outlined);
      expect(pack.components.composerStyle, ThemeComposerStyle.solidPaper);
      expect(pack.components.sendButtonStyle, ThemeSendButtonStyle.tonal);
      expect(pack.components.sendButtonShape, ThemeSendButtonShape.squircle);
      expect(pack.components.codeBlockStyle, ThemeCodeBlockStyle.card);
      expect(pack.components.turnDivider, ThemeTurnDivider.fade);

      // Copy & avatars from built-in extends must be stripped so plugins cannot spoof UI copy.
      expect(pack.components.userLabel, isNull);
      expect(pack.components.assistantLabel, isNull);
      expect(pack.components.composerHint, isNull);
      expect(pack.emptyState.greeting, isNull);
      expect(pack.referencedImages, isEmpty);
      expect(pack.referencedFonts, isEmpty);
    });

    test('cold-start snapshot round-trips and rejects mismatched ID or oversized payload', () {
      final pack = themePackFromNativeTheme(_samplePluginTheme());
      final encoded = encodePluginThemeSnapshot(pack);
      expect(encoded, isNotNull);

      final restored = decodePluginThemeSnapshot(encoded, expectedId: pack.id);
      expect(restored, isNotNull);
      expect(restored!.id, pack.id);
      expect(restored.palette.seed, pack.palette.seed);
      expect(restored.surfaces.preset, ThemeSurfacePreset.elevated);
      expect(restored.components.userBubbleStyle, ThemeUserBubbleStyle.gradient);

      expect(decodePluginThemeSnapshot(encoded, expectedId: 'plugin:@other/pkg:x'), isNull);
      expect(decodePluginThemeSnapshot('{"v":1,"id":"${pack.id}"}', expectedId: pack.id), isNull);
      expect(decodePluginThemeSnapshot('x' * (pluginThemeCacheMaxBytes + 1), expectedId: pack.id), isNull);
      expect(encodePluginThemeSnapshot(ThemePack.paper), isNull);
    });
  });

  group('Plugin theme state: anti-hijack, safe mode, uninstall fallback & cold-start cache', () {
    test('installing a plugin theme never auto-activates it; explicit selection applies and persists', () async {
      final theme = _samplePluginTheme();
      final container = ProviderContainer(
        overrides: [
          localSafeModeProvider.overrideWithValue(false),
          nativeThemesProvider.overrideWithValue([theme]),
          nativeRawContributionsProvider.overrideWith((ref) async => null),
        ],
      );
      addTearDown(container.dispose);

      // Plugin installed with a theme: active theme MUST remain null (no auto-hijack).
      expect(container.read(pluginThemePacksProvider), hasLength(1));
      expect(container.read(activeThemePackProvider), isNull);
      expect(container.read(accentProvider), AppAccent.mist);

      // User explicitly selects it.
      final mapped = container.read(pluginThemePacksProvider).single.pack;
      await container.read(appearanceProvider.notifier).selectThemePack(mapped.id, pluginSnapshot: mapped);

      expect(container.read(activeThemePackProvider)?.id, mapped.id);
      expect(container.read(activeThemeFontsProvider), isEmpty);
      expect(container.read(accentProvider).seed, Color(mapped.palette.seed));
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString('appearance.theme_pack'), mapped.id);
      expect(prefs.getString(pluginThemeCacheKey), isNotNull);
    });

    test('safe mode falls back smoothly to default and restores automatically on exit', () async {
      final theme = _samplePluginTheme();
      var safeMode = false;
      final container = ProviderContainer(
        overrides: [
          localSafeModeProvider.overrideWith((ref) => safeMode),
          nativeThemesProvider.overrideWithValue([theme]),
          nativeRawContributionsProvider.overrideWith((ref) async => null),
        ],
      );
      addTearDown(container.dispose);

      final mapped = container.read(pluginThemePacksProvider).single.pack;
      await container.read(appearanceProvider.notifier).selectThemePack(mapped.id, pluginSnapshot: mapped);
      expect(container.read(activeThemePackProvider)?.id, mapped.id);

      // Enter safe mode: theme falls back to default, persisted selection is preserved.
      safeMode = true;
      container.invalidate(localSafeModeProvider);
      expect(container.read(activeThemePackProvider), isNull);
      expect(container.read(pluginThemeFallbackReasonProvider), PluginThemeFallbackReason.safeMode);
      expect(container.read(appearanceProvider).themePackId, mapped.id);
      expect(container.read(accentProvider), AppAccent.mist);

      // Exit safe mode: plugin theme restores automatically.
      safeMode = false;
      container.invalidate(localSafeModeProvider);
      expect(container.read(activeThemePackProvider)?.id, mapped.id);
      expect(container.read(pluginThemeFallbackReasonProvider), PluginThemeFallbackReason.none);
    });

    test('cold-start renders snapshot while loading, then falls back cleanly if plugin is disabled/removed', () async {
      final theme = _samplePluginTheme();
      final mapped = themePackFromNativeTheme(theme);
      final snapshot = encodePluginThemeSnapshot(mapped)!;
      SharedPreferences.setMockInitialValues({
        'appearance.theme_pack': mapped.id,
        pluginThemeCacheKey: snapshot,
      });

      final loading = Completer<DshGoContributions?>();
      final container = ProviderContainer(
        overrides: [
          localSafeModeProvider.overrideWithValue(false),
          nativeRawContributionsProvider.overrideWith((ref) => loading.future),
          nativeThemesProvider.overrideWithValue(const []),
        ],
      );
      addTearDown(container.dispose);

      // Wait for AppearanceController._load() to read SharedPreferences.
      container.read(appearanceProvider);
      await Future<void>.delayed(Duration.zero);
      await Future<void>.delayed(Duration.zero);

      // While contributions are loading, cold-start snapshot prevents flash.
      expect(container.read(activeThemePackProvider)?.id, mapped.id);
      expect(container.read(pluginThemeFallbackReasonProvider), PluginThemeFallbackReason.none);

      // Contributions resolve with a real snapshot missing that plugin (disabled / uninstalled): immediate smooth fallback.
      loading.complete(const DshGoContributions(rev: 'r-empty', plugins: []));
      await Future<void>.delayed(Duration.zero);
      await Future<void>.delayed(Duration.zero);

      expect(container.read(activeThemePackProvider), isNull);
      expect(container.read(pluginThemeFallbackReasonProvider), PluginThemeFallbackReason.unavailable);
    });

    test('bridge-not-ready AsyncData(null) preserves cold-start snapshot and does not wipe pluginThemeCache', () async {
      final theme = _samplePluginTheme();
      final mapped = themePackFromNativeTheme(theme);
      final snapshot = encodePluginThemeSnapshot(mapped)!;
      SharedPreferences.setMockInitialValues({
        'appearance.theme_pack': mapped.id,
        pluginThemeCacheKey: snapshot,
      });

      DshGoContributions? rawAnswer;
      final container = ProviderContainer(
        overrides: [
          localSafeModeProvider.overrideWithValue(false),
          nativeRawContributionsProvider.overrideWith((ref) async => rawAnswer),
          nativeThemesProvider.overrideWithValue(const []),
        ],
      );
      addTearDown(container.dispose);

      // Keep pluginThemeCacheSyncProvider active as DshApp does.
      final syncSub = container.listen(pluginThemeCacheSyncProvider, (_, _) {});
      addTearDown(syncSub.close);
      container.read(appearanceProvider);
      await container.read(nativeRawContributionsProvider.future);
      await Future<void>.delayed(Duration.zero);
      await Future<void>.delayed(Duration.zero);

      // Bridge is not connected yet (`AsyncData(null)`): snapshot MUST stay active & preserved on disk.
      expect(container.read(activeThemePackProvider)?.id, mapped.id);
      expect(container.read(pluginThemeFallbackReasonProvider), PluginThemeFallbackReason.none);
      final prefsBefore = await SharedPreferences.getInstance();
      expect(prefsBefore.getString(pluginThemeCacheKey), snapshot);

      // Once bridge connects and returns a real snapshot without that theme, fallback & clear stale cache.
      rawAnswer = const DshGoContributions(rev: 'r-real', plugins: []);
      container.invalidate(nativeRawContributionsProvider);
      await container.read(nativeRawContributionsProvider.future);
      await Future<void>.delayed(Duration.zero);
      await Future<void>.delayed(Duration.zero);

      expect(container.read(activeThemePackProvider), isNull);
      expect(container.read(pluginThemeFallbackReasonProvider), PluginThemeFallbackReason.unavailable);
      final prefsAfter = await SharedPreferences.getInstance();
      expect(prefsAfter.getString(pluginThemeCacheKey), isNull);
    });
  });

  group('DshApp priority (preview > ui.json > themePack > preset) & app.foreground hook', () {
    testWidgets('ui.json accent overrides active theme pack; preview overrides ui.json', (tester) async {
      tester.platformDispatcher.platformBrightnessTestValue = Brightness.light;
      addTearDown(tester.platformDispatcher.clearPlatformBrightnessTestValue);

      final localUi = FakeUiSource();
      final theme = _samplePluginTheme();
      final container = ProviderContainer(
        overrides: [
          ...sourceOverrides({HostRef.local: localUi}),
          settingsProvider.overrideWith(() => FakeSettings(const AppSettings(loaded: true))),
          dynamicColorChannelProvider.overrideWithValue(const _NoWallpaper()),
          localSafeModeProvider.overrideWithValue(false),
          nativeThemesProvider.overrideWithValue([theme]),
          nativeRawContributionsProvider.overrideWith((ref) async => null),
        ],
      );
      addTearDown(container.dispose);

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: const DshApp(home: Scaffold(body: Text('target'))),
        ),
      );
      await tester.pumpAndSettle();

      Color primary() => Theme.of(tester.element(find.text('target'))).colorScheme.primary;

      // Apply plugin theme.
      final mapped = container.read(pluginThemePacksProvider).single.pack;
      await container.read(appearanceProvider.notifier).selectThemePack(mapped.id, pluginSnapshot: mapped);
      await tester.pumpAndSettle();
      expect(primary(), Color(mapped.palette.seed));
      expect(container.read(effectiveThemePackProvider)?.id, mapped.id);

      // ui.json theme.accentPreset wins over plugin theme pack (fixes app.dart:281).
      localUi.text('{"version":1,"theme":{"accentPreset":"amber"}}');
      await tester.pumpAndSettle();
      expect(primary(), AppAccent.amber.seed);
      expect(container.read(effectiveThemePackProvider), isNull);

      // In-memory preview wins over ui.json.
      container.read(themePreviewOverrideProvider.notifier).startThemePreview(pack: ThemePack.paper);
      await tester.pumpAndSettle();
      expect(primary(), const Color(0xFFA14732));
      expect(container.read(effectiveThemePackProvider), ThemePack.paper);

      // Clearing preview restores ui.json accent.
      container.read(themePreviewOverrideProvider.notifier).clearThemePreview();
      await tester.pumpAndSettle();
      expect(primary(), AppAccent.amber.seed);
    });

    testWidgets('resuming DshApp emits app.foreground only when an active plugin declares hooks', (tester) async {
      final bridge = _FakeBridge();
      final hooksPlugin = const NativePlugin(package: 'acme-hooks', state: 'ok', capabilities: {'hooks'});
      var plugins = const <NativePlugin>[];

      final container = ProviderContainer(
        overrides: [
          ...sourceOverrides({}),
          settingsProvider.overrideWith(() => FakeSettings(const AppSettings(loaded: true))),
          dynamicColorChannelProvider.overrideWithValue(const _NoWallpaper()),
          nativeBridgeProvider.overrideWithValue(bridge),
          nativeStreamProvider.overrideWithValue(null),
          nativeContributionsProvider.overrideWith((ref) => NativeContributions(plugins: plugins)),
        ],
      );
      addTearDown(container.dispose);

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: const DshApp(home: Scaffold(body: Text('lifecycle'))),
        ),
      );
      await tester.pumpAndSettle();

      // Without any hooks plugin, resuming emits nothing.
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump();
      expect(bridge.lifecycleEvents, isEmpty);

      // With an active hooks plugin, resuming emits app.foreground exactly once even when
      // nativeStreamProvider is active and rebuilds (e.g. locale switch).
      plugins = [hooksPlugin];
      container.invalidate(nativeContributionsProvider);
      await tester.pump();
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump();
      expect(bridge.lifecycleEvents, ['app.foreground']);
    });

    testWidgets('nativeStreamProvider rebuild never emits spurious app.foreground and resume emits once', (tester) async {
      final bridge = _FakeBridge();
      final socket = FakeSocket();
      final fakeStream = DshGoStream(
        () async => socket,
        locale: 'zh-CN',
      );
      addTearDown(fakeStream.close);
      final hooksPlugin = const NativePlugin(package: 'acme-hooks', state: 'ok', capabilities: {'hooks'});
      var locale = 'zh-CN';
      final streamBridge = _StreamFakeBridge(fakeStream, bridge.lifecycleEvents);

      final container = ProviderContainer(
        overrides: [
          ...sourceOverrides({}),
          settingsProvider.overrideWith(() => FakeSettings(const AppSettings(loaded: true))),
          dynamicColorChannelProvider.overrideWithValue(const _NoWallpaper()),
          nativeBridgeProvider.overrideWithValue(streamBridge),
          nativeLocaleProvider.overrideWith((ref) => locale),
          nativeContributionsProvider.overrideWithValue(NativeContributions(plugins: [hooksPlugin])),
        ],
      );
      addTearDown(container.dispose);

      // Subscribe to nativeStreamProvider and rebuild it via locale change: zero app.foreground emissions.
      final sub = container.listen(nativeStreamProvider, (_, _) {});
      addTearDown(sub.close);
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: const DshApp(home: Scaffold(body: Text('dedup'))),
        ),
      );
      await tester.pumpAndSettle();

      locale = 'en-US';
      container.invalidate(nativeLocaleProvider);
      await tester.pump();
      expect(bridge.lifecycleEvents, isEmpty);
      expect(socket.sent.where((m) => m['t'] == 'lifecycle.event' && m['event'] == 'app.foreground'), isEmpty);

      // Single resume fires app.foreground exactly once (not duplicated by nativeStreamProvider).
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump();
      final total = bridge.lifecycleEvents.where((e) => e == 'app.foreground').length +
          socket.sent.where((m) => m['t'] == 'lifecycle.event' && m['event'] == 'app.foreground').length;
      expect(total, 1);
    });
  });

  group('ThemePacksSection plugin themes UI', () {
    testWidgets('shows plugin theme with source badge, supports preview without persisting, and applies on tap', (
      tester,
    ) async {
      final theme = _samplePluginTheme();
      final container = ProviderContainer(
        overrides: [
          ...sourceOverrides({}),
          settingsProvider.overrideWith(() => FakeSettings(const AppSettings(loaded: true))),
          dynamicColorChannelProvider.overrideWithValue(const _NoWallpaper()),
          localSafeModeProvider.overrideWithValue(false),
          nativeThemesProvider.overrideWithValue([theme]),
          nativeRawContributionsProvider.overrideWith((ref) async => null),
        ],
      );
      addTearDown(container.dispose);

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: const DshApp(
            home: Scaffold(body: SingleChildScrollView(child: ThemePacksSection())),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final qid = theme.qualifiedId;
      expect(find.byKey(const ValueKey('plugin-themes-section-header')), findsOneWidget);
      expect(find.byKey(ValueKey('theme-pack-$qid')), findsOneWidget);
      expect(find.byKey(ValueKey('plugin-theme-source-$qid')), findsOneWidget);

      // Tap Preview: in-memory preview activates, SharedPreferences NOT written.
      await tester.ensureVisible(find.byKey(ValueKey('plugin-theme-preview-$qid')));
      await tester.tap(find.byKey(ValueKey('plugin-theme-preview-$qid')));
      await tester.pumpAndSettle();
      expect(container.read(themePreviewOverrideProvider)?.pack.id, qid);
      expect(container.read(appearanceProvider).themePackId, isNull);

      // Cancel preview restores null preview.
      await tester.tap(find.byKey(ValueKey('plugin-theme-cancel-preview-$qid')));
      await tester.pumpAndSettle();
      expect(container.read(themePreviewOverrideProvider), isNull);
      expect(container.read(appearanceProvider).themePackId, isNull);

      // Preview again then Apply: persists selection & clears preview.
      await tester.tap(find.byKey(ValueKey('plugin-theme-preview-$qid')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(ValueKey('plugin-theme-apply-$qid')));
      await tester.pumpAndSettle();
      expect(container.read(themePreviewOverrideProvider), isNull);
      expect(container.read(appearanceProvider).themePackId, qid);
      expect(container.read(activeThemePackProvider)?.id, qid);
    });

    testWidgets('shows safe mode fallback notice when plugin theme is suspended', (tester) async {
      final theme = _samplePluginTheme();
      SharedPreferences.setMockInitialValues({'appearance.theme_pack': theme.qualifiedId});
      final container = ProviderContainer(
        overrides: [
          ...sourceOverrides({}),
          settingsProvider.overrideWith(() => FakeSettings(const AppSettings(loaded: true))),
          dynamicColorChannelProvider.overrideWithValue(const _NoWallpaper()),
          localSafeModeProvider.overrideWithValue(true),
          nativeThemesProvider.overrideWithValue([theme]),
          nativeRawContributionsProvider.overrideWith((ref) async => null),
        ],
      );
      addTearDown(container.dispose);

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: const DshApp(
            home: Scaffold(body: SingleChildScrollView(child: ThemePacksSection())),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byKey(const ValueKey('plugin-theme-fallback-safe-mode')), findsOneWidget);
      expect(container.read(activeThemePackProvider), isNull);
    });
  });
}
