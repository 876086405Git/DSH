import 'dart:async';
import 'dart:convert';

import 'package:dsh_app/feel/feel.dart';
import 'package:dsh_app/l10n/l10n.dart';
import 'package:dsh_app/remote/secret_store.dart' show MemorySecretStore;
import 'package:dsh_app/state/easter_egg_state.dart';
import 'package:dsh_app/state/star_prompt.dart';
import 'package:dsh_app/state/stargazer_verify_state.dart';
import 'package:dsh_app/state/workshop_account_state.dart';
import 'package:dsh_app/ui/settings/stargazer_plaque.dart';
import 'package:dsh_app/ui/theme/theme.dart';
import 'package:dsh_app/whale_island/whale_island_client.dart';
import 'package:dsh_app/whale_island/whale_island_dna.dart';
import 'package:dsh_app/whale_island/whale_island_preview_cache.dart';
import 'package:dsh_app/ui/whale_island/whale_island_stage_sheet.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../support/test_fonts.dart';

/// Genuine 1x1 PNG encoded as a data URL for Flutter `Image.memory` & cache round-trips.
const _validPngBase64 =
    'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg==';
const _validPngDataUrl = 'data:image/png;base64,$_validPngBase64';

const _claimedDna = WhaleIslandDna(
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

class _FakeStarStore implements StarPromptStore {
  final writes = <StarPromptRecord>[];

  @override
  Future<StarPromptRecord?> read() async => const StarPromptRecord();

  @override
  Future<void> write(StarPromptRecord record) async => writes.add(record);
}

class _MemoryPreviewCache extends WhaleIslandPreviewCache {
  final store = <WhaleIslandPreviewKey, Uint8List>{};

  @override
  Future<Uint8List?> read(WhaleIslandPreviewKey key) async => store[key];

  @override
  Future<bool> write(WhaleIslandPreviewKey key, Uint8List bytes) async {
    if (!WhaleIslandPreviewCache.isValidImageBytes(bytes)) return false;
    store[key] = bytes;
    return true;
  }

  @override
  Future<void> clear() async => store.clear();
}

class _ReadyStage extends StatefulWidget {
  const _ReadyStage({required this.events, this.onEvents});

  final WhaleIslandStageEvents events;
  final ValueChanged<WhaleIslandStageEvents>? onEvents;

  @override
  State<_ReadyStage> createState() => _ReadyStageState();
}

class _ReadyStageState extends State<_ReadyStage> {
  @override
  void initState() {
    super.initState();
    widget.onEvents?.call(widget.events);
    scheduleMicrotask(widget.events.onReady);
  }

  @override
  Widget build(BuildContext context) => const SizedBox.expand(key: ValueKey('fake-3d-stage'));
}

void main() {
  late _MemoryPreviewCache memoryCache;
  late _FakeStarStore starStore;
  late List<Uri> openedUrls;

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    memoryCache = _MemoryPreviewCache();
    starStore = _FakeStarStore();
    openedUrls = [];
  });

  tearDown(() => AppLocale.use(AppLocale.zhCN));

  testWidgets(
    '360° stage applies DNA config, switches moods and cameras, and disposes cleanly',
    (tester) async {
      final commands = <(String, Object?)>[];
      final eventsReceived = <(String, int)>[];
      late WhaleIslandStageEvents stageEvents;
      final controller = WhaleIslandStageController(
        onCommand: (m, a) => commands.add((m, a)),
        captureOverride: (_, _) async => _validPngDataUrl,
      );

      final container = ProviderContainer(
        overrides: [
          whaleIslandPreviewCacheProvider.overrideWithValue(memoryCache),
          starLinkOpenerProvider.overrideWithValue((uri) async {
            openedUrls.add(uri);
            return true;
          }),
          starPromptStoreProvider.overrideWithValue(starStore),
          starPromptGateProvider.overrideWithValue(false),
          easterEggClockProvider.overrideWithValue(() => DateTime.utc(2026, 12, 7, 12)),
        ],
      );
      addTearDown(container.dispose);

      await container.read(easterEggProvider.notifier).ready;
      container
          .read(easterEggProvider.notifier)
          .recordWhaleIslandClaim(
            const WhaleIslandClaimResult(
              serialNo: 42,
              githubId: 4242,
              handle: 'flyingfish_dev',
              dna: _claimedDna,
              dnaHash: 'claimed_hash_42',
              claimedAt: '2026-12-01T08:00:00Z',
              totalClaimed: 99,
            ),
          );

      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(390, 844);
      addTearDown(tester.view.reset);

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp(
            theme: withTestFonts(buildDarkTheme()),
            locale: AppLocale.zhCN,
            supportedLocales: AppLocale.supported,
            localizationsDelegates: L10n.localizationsDelegates,
            home: WhaleIslandStageSheet(
              controller: controller,
              onBridgeEvent: (name, combo) => eventsReceived.add((name, combo)),
              stageBuilder: (_, _, events) => _ReadyStage(events: events, onEvents: (e) => stageEvents = e),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(commands.any((c) => c.$1 == 'setHudVisible' && c.$2 == false), isTrue);
      final initialApply = commands.lastWhere((c) => c.$1 == 'applyConfig').$2! as Map<String, Object?>;
      expect(initialApply['serialNo'], 42);
      expect(initialApply['handle'], 'flyingfish_dev');
      expect(initialApply['starLit'], isTrue);
      expect(initialApply['daysTogether'], 7);
      expect(initialApply['dna'], _claimedDna.toJson());
      expect(initialApply['mood'], 'sunset');
      expect(initialApply['quality'], 'auto');
      expect(find.textContaining('第 42 号鲸屿'), findsOneWidget);
      expect(find.byKey(const ValueKey('stargazer-certificate-plate')), findsOneWidget);

      // Let capture timer fire -> static PNG/WebP cached in memory cache.
      await tester.pump(const Duration(milliseconds: 700));
      await tester.pump();
      final cached = await memoryCache.read(
        const WhaleIslandPreviewKey(dnaHash: 'claimed_hash_42', serialNo: 42, starLit: true),
      );
      expect(cached, base64Decode(_validPngBase64));

      // Switch mood to morning.
      await tester.tap(find.byKey(const ValueKey('whale-island-mood-morning')));
      await tester.pump();
      expect(commands.last, ('setMood', 'morning'));

      // Switch camera to 3D embossed plaque close-up & whale close-up.
      await tester.tap(find.byKey(const ValueKey('whale-island-cam-plaque')));
      await tester.pump();
      expect(commands.last, ('setCamera', 'plaque'));

      await tester.tap(find.byKey(const ValueKey('whale-island-cam-whale')));
      await tester.pump();
      expect(commands.last, ('setCamera', 'whale'));

      await tester.tap(find.byKey(const ValueKey('whale-island-cam-overview')));
      await tester.pump();
      expect(commands.last, ('setCamera', 'overview'));

      // Disabling haptics must not swallow bridge events.
      final prefs = Feel.prefs.value;
      final vibrations = <Object?>[];
      final messenger = tester.binding.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
        if (call.method == 'HapticFeedback.vibrate') vibrations.add(call.arguments);
        return null;
      });
      addTearDown(() {
        messenger.setMockMethodCallHandler(SystemChannels.platform, null);
        Feel.prefs.value = prefs;
      });
      Feel.prefs.value = prefs.copyWith(haptics: false);
      stageEvents.onEvent('whale_pet', 1);
      stageEvents.onEvent('whale_pet', 3);
      stageEvents.onEvent('letter_open', 1);
      stageEvents.onEvent('vinyl_toggle', 1);
      stageEvents.onEvent('fireplace_stoke', 1);
      stageEvents.onEvent('lamp_toggle', 1);
      stageEvents.onEvent('star_unlocked', 1);
      await tester.pump();
      expect(eventsReceived, [
        ('whale_pet', 1),
        ('whale_pet', 3),
        ('letter_open', 1),
        ('vinyl_toggle', 1),
        ('fireplace_stoke', 1),
        ('lamp_toggle', 1),
        ('star_unlocked', 1),
      ]);
      expect(vibrations, isEmpty);

      Feel.prefs.value = prefs.copyWith(haptics: true);
      stageEvents.onEvent('whale_pet', 1);
      stageEvents.onEvent('whale_pet', 3);
      stageEvents.onEvent('letter_open', 1);
      await tester.pump();
      expect(
        vibrations,
        containsAllInOrder([
          'HapticFeedbackType.lightImpact',
          'HapticFeedbackType.mediumImpact',
          'HapticFeedbackType.selectionClick',
        ]),
      );

      // The caption under the room's name: number, handle, days together.
      expect(find.byKey(const ValueKey('stargazer-certificate-plate')), findsOneWidget);
      expect(find.textContaining('第 42 号鲸屿 · @'), findsOneWidget);
      expect(find.byType(GlassSurface), findsWidgets);
      expect(find.byType(BackdropGroup), findsWidgets);

      // Tap the card button -> takes the transparent cut-out and opens the card sheet.
      expect(find.byKey(const ValueKey('whale-island-poster-button')), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('whale-island-poster-button')));
      await tester.pumpAndSettle();
      expect(
        commands.any(
          (c) =>
              c.$1 == 'captureWebP' &&
              c.$2 is Map &&
              (c.$2! as Map)['width'] == 1080 &&
              (c.$2! as Map)['height'] == 885 &&
              (c.$2! as Map)['from'] == 'cutout',
        ),
        isTrue,
      );
      expect(find.byKey(const ValueKey('whale-island-poster-sheet')), findsOneWidget);
      expect(find.byKey(const ValueKey('whale-island-poster-snapshot')), findsOneWidget);

      // Dismiss poster sheet before closing stage.
      await tester.tap(find.byKey(const ValueKey('whale-island-poster-close')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('whale-island-poster-sheet')), findsNothing);

      // Close sheet -> disposes 3D scene cleanly.
      await tester.tap(find.byKey(const ValueKey('whale-island-stage-close')));
      await tester.pumpAndSettle();
      expect(commands.any((c) => c.$1 == 'dispose'), isTrue);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('one-tap Star CTA opens GitHub, auto-verifies & claims on app resume, and fires playStarUnlockFx', (
    tester,
  ) async {
    final secretStore = MemorySecretStore();
    await secretStore.write(
      workshopAccountKey,
      '{"token":"gho_valid_zero_scope_token","id":4242,"login":"flyingfish_dev"}',
    );
    var starred = false;
    final commands = <(String, Object?)>[];
    final controller = WhaleIslandStageController(
      onCommand: (m, a) => commands.add((m, a)),
      captureOverride: (_, _) async => _validPngDataUrl,
    );

    final container = ProviderContainer(
      overrides: [
        whaleIslandPreviewCacheProvider.overrideWithValue(memoryCache),
        workshopAccountStoreProvider.overrideWithValue(secretStore),
        starLinkOpenerProvider.overrideWithValue((uri) async {
          openedUrls.add(uri);
          return true;
        }),
        starPromptStoreProvider.overrideWithValue(starStore),
        starPromptGateProvider.overrideWithValue(false),
        stargazerRepoCheckProvider.overrideWithValue(
          (_, _) async =>
              (starred: starred, starredAtMs: starred ? DateTime.utc(2026, 12, 7, 8).millisecondsSinceEpoch : null),
        ),
        whaleIslandClaimProvider.overrideWithValue(
          (_, _) async => const WhaleIslandClaimResult(
            serialNo: 42,
            githubId: 4242,
            handle: 'flyingfish_dev',
            dna: _claimedDna,
            dnaHash: 'claimed_hash_42',
            claimedAt: '2026-12-07T08:00:00Z',
            totalClaimed: 42,
          ),
        ),
      ],
    );
    addTearDown(container.dispose);

    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(390, 844);
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          theme: withTestFonts(buildDarkTheme()),
          locale: AppLocale.zhCN,
          supportedLocales: AppLocale.supported,
          localizationsDelegates: L10n.localizationsDelegates,
          home: WhaleIslandStageSheet(
            controller: controller,
            stageBuilder: (_, _, events) => _ReadyStage(events: events),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('whale-island-dna-tags')), findsOneWidget);
    final unlitApply = commands.lastWhere((c) => c.$1 == 'applyConfig').$2! as Map<String, Object?>;
    expect(unlitApply['starLit'], isFalse);

    // Tap one-tap Star CTA -> opens GitHub repo & arms resume auto-verify.
    await tester.tap(find.byKey(const ValueKey('whale-island-star-cta')));
    await tester.pump();
    expect(openedUrls.single.toString(), 'https://github.com/ccch1mneyyy/dsh-go');

    // Person stars the repo and switches back to the app -> auto-verifies 204 + claims + unlocks!
    starred = true;
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpAndSettle();

    final egg = container.read(easterEggProvider);
    expect(egg.isStargazer, isTrue);
    expect(egg.stargazer!.serialNo, 42);
    expect(egg.stargazer!.islandDna, _claimedDna);
    expect(commands.any((c) => c.$1 == 'playStarUnlockFx'), isTrue);
    final litApply = commands.lastWhere((c) => c.$1 == 'applyConfig').$2! as Map<String, Object?>;
    expect(litApply['starLit'], isTrue);
    expect(litApply['serialNo'], 42);
    expect(find.byKey(const ValueKey('stargazer-certificate-plate')), findsOneWidget);
    expect(find.byKey(const ValueKey('whale-island-unlock-banner')), findsOneWidget);
    expect(find.text('欢迎回家，第 42 号鲸屿的主人'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('preserves verified Star when registry is offline and recovers serial number on Sync tap', (
    tester,
  ) async {
    final secretStore = MemorySecretStore();
    await secretStore.write(
      workshopAccountKey,
      '{"token":"gho_valid_zero_scope_token","id":4242,"login":"flyingfish_dev"}',
    );
    var registryOnline = false;

    final container = ProviderContainer(
      overrides: [
        whaleIslandPreviewCacheProvider.overrideWithValue(memoryCache),
        workshopAccountStoreProvider.overrideWithValue(secretStore),
        starLinkOpenerProvider.overrideWithValue((_) async => true),
        starPromptStoreProvider.overrideWithValue(starStore),
        starPromptGateProvider.overrideWithValue(false),
        stargazerRepoCheckProvider.overrideWithValue(
          (_, _) async => (starred: true, starredAtMs: DateTime.utc(2026, 12, 1).millisecondsSinceEpoch),
        ),
        whaleIslandClaimProvider.overrideWithValue((_, _) async {
          if (!registryOnline) {
            throw const WhaleIslandClaimException(WhaleIslandClaimError.networkError, statusCode: 502);
          }
          return const WhaleIslandClaimResult(
            serialNo: 88,
            githubId: 4242,
            handle: 'flyingfish_dev',
            dna: _claimedDna,
            dnaHash: 'claimed_hash_88',
            claimedAt: '2026-12-07T08:00:00Z',
            totalClaimed: 88,
          );
        }),
      ],
    );
    addTearDown(container.dispose);

    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(390, 844);
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          theme: withTestFonts(buildDarkTheme()),
          locale: AppLocale.zhCN,
          supportedLocales: AppLocale.supported,
          localizationsDelegates: L10n.localizationsDelegates,
          home: WhaleIslandStageSheet(stageBuilder: (_, _, events) => _ReadyStage(events: events)),
        ),
      ),
    );
    await tester.pumpAndSettle();

    // Verify when registry is down: Star still succeeds, and Sync button is offered.
    await tester.tap(find.byKey(const ValueKey('stargazer-verify-primary')));
    await tester.pumpAndSettle();

    expect(container.read(easterEggProvider).isStargazer, isTrue);
    expect(container.read(easterEggProvider).stargazer!.serialNo, isNull);
    expect(find.byKey(const ValueKey('whale-island-sync-claim')), findsOneWidget);
    expect(find.textContaining('同步鲸屿编号'), findsWidgets);

    // Registry comes back -> tap Sync -> locks NO. 00088.
    registryOnline = true;
    await tester.tap(find.byKey(const ValueKey('whale-island-sync-claim')));
    await tester.pumpAndSettle();

    expect(container.read(easterEggProvider).stargazer!.serialNo, 88);
    expect(container.read(easterEggProvider).stargazer!.islandDna, _claimedDna);
    expect(find.byKey(const ValueKey('stargazer-certificate-plate')), findsOneWidget);
    expect(find.byKey(const ValueKey('whale-island-sync-claim')), findsNothing);
  });

  testWidgets('AboutPage row carries the island number with no image and zero WebView', (tester) async {
    const key = WhaleIslandPreviewKey(dnaHash: 'claimed_hash_42', serialNo: 42, starLit: true);
    expect(await memoryCache.writeFromDataUrl(key, _validPngDataUrl), isTrue);

    final container = ProviderContainer(
      overrides: [
        whaleIslandPreviewCacheProvider.overrideWithValue(memoryCache),
        easterEggClockProvider.overrideWithValue(() => DateTime.utc(2026, 12, 7, 12)),
      ],
    );
    addTearDown(container.dispose);
    await container.read(easterEggProvider.notifier).ready;
    container
        .read(easterEggProvider.notifier)
        .recordWhaleIslandClaim(
          const WhaleIslandClaimResult(
            serialNo: 42,
            githubId: 4242,
            handle: 'flyingfish_dev',
            dna: _claimedDna,
            dnaHash: 'claimed_hash_42',
            claimedAt: '2026-12-01T08:00:00Z',
            totalClaimed: 99,
          ),
        );

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          theme: withTestFonts(buildLightTheme()),
          locale: AppLocale.zhCN,
          supportedLocales: AppLocale.supported,
          localizationsDelegates: L10n.localizationsDelegates,
          home: const Scaffold(body: SingleChildScrollView(child: StargazerPlaqueCard())),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('鲸屿 · 专属 3D 小屋'), findsOneWidget);
    expect(find.text('第 42 号鲸屿 · 进入 360° 盒庭'), findsOneWidget);
    expect(find.byType(Image), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('AboutPage card one-tap Star CTA auto-verifies on resume and opens 3D unlock ceremony', (tester) async {
    final secretStore = MemorySecretStore();
    await secretStore.write(
      workshopAccountKey,
      '{"token":"gho_valid_zero_scope_token","id":4242,"login":"flyingfish_dev"}',
    );
    var starred = false;

    final container = ProviderContainer(
      overrides: [
        whaleIslandPreviewCacheProvider.overrideWithValue(memoryCache),
        workshopAccountStoreProvider.overrideWithValue(secretStore),
        whaleIslandStageBuilderProvider.overrideWithValue((_, _, events) => _ReadyStage(events: events)),
        starLinkOpenerProvider.overrideWithValue((uri) async {
          openedUrls.add(uri);
          return true;
        }),
        starPromptStoreProvider.overrideWithValue(starStore),
        starPromptGateProvider.overrideWithValue(false),
        stargazerRepoCheckProvider.overrideWithValue(
          (_, _) async => (starred: starred, starredAtMs: DateTime.utc(2026, 12, 7).millisecondsSinceEpoch),
        ),
        whaleIslandClaimProvider.overrideWithValue(
          (_, _) async => const WhaleIslandClaimResult(
            serialNo: 7,
            githubId: 4242,
            handle: 'flyingfish_dev',
            dna: _claimedDna,
            dnaHash: 'claimed_hash_7',
            claimedAt: '2026-12-07T08:00:00Z',
            totalClaimed: 7,
          ),
        ),
      ],
    );
    addTearDown(container.dispose);

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          theme: withTestFonts(buildLightTheme()),
          locale: AppLocale.zhCN,
          supportedLocales: AppLocale.supported,
          localizationsDelegates: L10n.localizationsDelegates,
          home: const Scaffold(body: SingleChildScrollView(child: StargazerPlaqueCard())),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const ValueKey('whale-island-card-star-cta')));
    await tester.pump();
    expect(openedUrls.single.toString(), 'https://github.com/ccch1mneyyy/dsh-go');

    starred = true;
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('whale-island-stage-sheet')), findsOneWidget);
    expect(find.byKey(const ValueKey('whale-island-unlock-banner')), findsOneWidget);
    expect(find.text('欢迎回家，第 7 号鲸屿的主人'), findsOneWidget);
    expect(find.byKey(const ValueKey('stargazer-certificate-plate')), findsOneWidget);
    expect(container.read(easterEggProvider).stargazer!.serialNo, 7);
    expect(tester.takeException(), isNull);
  });

  testWidgets('AboutPage card surfaces notStarred and sync failure feedback clearly instead of swallowing errors', (
    tester,
  ) async {
    final secretStore = MemorySecretStore();
    await secretStore.write(
      workshopAccountKey,
      '{"token":"gho_valid_zero_scope_token","id":4242,"login":"flyingfish_dev"}',
    );
    var starred = false;

    final container = ProviderContainer(
      overrides: [
        whaleIslandPreviewCacheProvider.overrideWithValue(memoryCache),
        workshopAccountStoreProvider.overrideWithValue(secretStore),
        whaleIslandStageBuilderProvider.overrideWithValue((_, _, events) => _ReadyStage(events: events)),
        starLinkOpenerProvider.overrideWithValue((uri) async {
          openedUrls.add(uri);
          return true;
        }),
        starPromptStoreProvider.overrideWithValue(starStore),
        starPromptGateProvider.overrideWithValue(false),
        stargazerRepoCheckProvider.overrideWithValue(
          (_, _) async => (starred: starred, starredAtMs: DateTime.utc(2026, 12, 7).millisecondsSinceEpoch),
        ),
        whaleIslandClaimProvider.overrideWithValue(
          (_, _) async => throw const WhaleIslandClaimException(WhaleIslandClaimError.networkError, statusCode: 503),
        ),
      ],
    );
    addTearDown(container.dispose);

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          theme: withTestFonts(buildLightTheme()),
          locale: AppLocale.zhCN,
          supportedLocales: AppLocale.supported,
          localizationsDelegates: L10n.localizationsDelegates,
          home: const Scaffold(body: SingleChildScrollView(child: StargazerPlaqueCard())),
        ),
      ),
    );
    await tester.pumpAndSettle();

    // 1) User taps one-tap Star CTA, returns without starring -> card displays clear notStarred notice + retry button.
    await tester.tap(find.byKey(const ValueKey('whale-island-card-star-cta')));
    await tester.pump();
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('whale-island-card-verify-notice')), findsOneWidget);
    expect(find.textContaining('还没在仓库看到你的星星'), findsOneWidget);
    expect(find.byKey(const ValueKey('whale-island-card-verify-retry')), findsOneWidget);

    // 2) User stars, retries on card -> Star 204 succeeds while registry is 503 -> stage opens; closing returns to card
    //    and tapping Sync on card surfaces clear claim sync failure notice.
    starred = true;
    await tester.tap(find.byKey(const ValueKey('whale-island-card-verify-retry')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('whale-island-stage-sheet')), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('whale-island-stage-close')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('whale-island-card-sync-claim')), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('whale-island-card-sync-claim')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('whale-island-card-sync-error')), findsOneWidget);
    expect(find.textContaining('鲸屿发号服务暂时未连上'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'unlit stage displays scarcity hint when totalClaimedHint is provided and falls back to theme cover on empty poster capture',
    (tester) async {
      final controller = WhaleIslandStageController(captureOverride: (_, _) async => '');
      final container = ProviderContainer(
        overrides: [
          whaleIslandPreviewCacheProvider.overrideWithValue(memoryCache),
          starLinkOpenerProvider.overrideWithValue((_) async => true),
          starPromptStoreProvider.overrideWithValue(starStore),
          starPromptGateProvider.overrideWithValue(false),
        ],
      );
      addTearDown(container.dispose);

      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(390, 844);
      addTearDown(tester.view.reset);

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp(
            theme: withTestFonts(buildLightTheme()),
            locale: AppLocale.zhCN,
            supportedLocales: AppLocale.supported,
            localizationsDelegates: L10n.localizationsDelegates,
            home: WhaleIslandStageSheet(
              controller: controller,
              totalClaimedHint: 41,
              stageBuilder: (_, _, events) => _ReadyStage(events: events),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byKey(const ValueKey('whale-island-scarcity-hint')), findsOneWidget);
      expect(find.text('41 位观星者已入驻 · 下一顺号 NO. 00042'), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('whale-island-poster-button')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('whale-island-poster-sheet')), findsOneWidget);
      expect(find.byKey(const ValueKey('whale-island-poster-cover')), findsOneWidget);
      expect(find.byKey(const ValueKey('whale-island-poster-snapshot')), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('unlit stage watches whaleIslandTotalClaimedProvider automatically including zero-claimed first seat', (
    tester,
  ) async {
    final container = ProviderContainer(
      overrides: [
        whaleIslandPreviewCacheProvider.overrideWithValue(memoryCache),
        whaleIslandTotalClaimedProvider.overrideWith((_) async => 0),
        starLinkOpenerProvider.overrideWithValue((_) async => true),
        starPromptStoreProvider.overrideWithValue(starStore),
        starPromptGateProvider.overrideWithValue(false),
      ],
    );
    addTearDown(container.dispose);

    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(390, 844);
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          theme: withTestFonts(buildLightTheme()),
          locale: AppLocale.zhCN,
          supportedLocales: AppLocale.supported,
          localizationsDelegates: L10n.localizationsDelegates,
          home: WhaleIslandStageSheet(stageBuilder: (_, _, events) => _ReadyStage(events: events)),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('whale-island-scarcity-hint')), findsOneWidget);
    expect(find.text('0 位观星者已入驻 · 下一顺号 NO. 00001'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('stage chrome fits 360dp at 1.3x scale in en without overflow', (tester) async {
    AppLocale.use(AppLocale.en);
    final container = ProviderContainer(
      overrides: [
        whaleIslandPreviewCacheProvider.overrideWithValue(memoryCache),
        starLinkOpenerProvider.overrideWithValue((_) async => true),
        starPromptStoreProvider.overrideWithValue(starStore),
        starPromptGateProvider.overrideWithValue(false),
        easterEggClockProvider.overrideWithValue(() => DateTime.utc(2026, 12, 7, 12)),
      ],
    );
    addTearDown(container.dispose);
    await container.read(easterEggProvider.notifier).ready;
    container
        .read(easterEggProvider.notifier)
        .recordWhaleIslandClaim(
          const WhaleIslandClaimResult(
            serialNo: 42,
            githubId: 1048576,
            handle: 'flyingfish_dev',
            dna: _claimedDna,
            dnaHash: 'claimed_hash_42',
            claimedAt: '2026-12-01T08:00:00Z',
            totalClaimed: 99,
          ),
        );

    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(360, 800);
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          theme: withTestFonts(buildDarkTheme()),
          locale: AppLocale.en,
          supportedLocales: AppLocale.supported,
          localizationsDelegates: L10n.localizationsDelegates,
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context).copyWith(textScaler: const TextScaler.linear(1.3)),
            child: child!,
          ),
          home: WhaleIslandStageSheet(stageBuilder: (_, _, events) => _ReadyStage(events: events)),
        ),
      ),
    );
    await tester.pumpAndSettle();

    // A numbered island shows its engraving line; the DNA tag line is only for
    // islands that have no number yet.
    expect(find.byKey(const ValueKey('stargazer-certificate-plate')), findsOneWidget);
    expect(find.byKey(const ValueKey('whale-island-dna-tags')), findsNothing);
    expect(find.byKey(const ValueKey('whale-island-poster-button')), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('3D stage pauses on poster sheet (after captureWebP), backgrounding, and TickerMode disabled', (
    tester,
  ) async {
    final commands = <(String, Object?)>[];
    final controller = WhaleIslandStageController(
      onCommand: (m, a) => commands.add((m, a)),
      captureOverride: (_, _) async => _validPngDataUrl,
    );
    final container = ProviderContainer(
      overrides: [
        whaleIslandPreviewCacheProvider.overrideWithValue(memoryCache),
        starLinkOpenerProvider.overrideWithValue((_) async => true),
        starPromptStoreProvider.overrideWithValue(starStore),
        starPromptGateProvider.overrideWithValue(false),
        easterEggClockProvider.overrideWithValue(() => DateTime.utc(2026, 12, 7, 12)),
      ],
    );
    addTearDown(container.dispose);
    await container.read(easterEggProvider.notifier).ready;
    container
        .read(easterEggProvider.notifier)
        .recordWhaleIslandClaim(
          const WhaleIslandClaimResult(
            serialNo: 42,
            githubId: 4242,
            handle: 'flyingfish_dev',
            dna: _claimedDna,
            dnaHash: 'claimed_hash_42',
            claimedAt: '2026-12-01T08:00:00Z',
            totalClaimed: 99,
          ),
        );

    final tickerEnabled = ValueNotifier<bool>(true);
    addTearDown(() {
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      tickerEnabled.dispose();
    });
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(390, 844);
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          theme: withTestFonts(buildDarkTheme()),
          locale: AppLocale.zhCN,
          supportedLocales: AppLocale.supported,
          localizationsDelegates: L10n.localizationsDelegates,
          home: ValueListenableBuilder<bool>(
            valueListenable: tickerEnabled,
            builder: (_, enabled, child) => TickerMode(enabled: enabled, child: child!),
            child: WhaleIslandStageSheet(
              controller: controller,
              stageBuilder: (_, _, events) => _ReadyStage(events: events),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    // Opening poster sheet must capture cutout WebP BEFORE pausing 3D stage.
    commands.clear();
    await tester.tap(find.byKey(const ValueKey('whale-island-poster-button')));
    await tester.pumpAndSettle();
    final captureIdx = commands.indexWhere((c) => c.$1 == 'captureWebP');
    final pauseIdx = commands.indexWhere((c) => c.$1 == 'setPaused' && c.$2 == true);
    expect(captureIdx, greaterThanOrEqualTo(0));
    expect(pauseIdx, greaterThan(captureIdx), reason: 'pause must happen strictly after captureWebP completes');

    // Dismissing poster sheet resumes the 3D stage.
    await tester.tap(find.byKey(const ValueKey('whale-island-poster-close')));
    await tester.pumpAndSettle();
    expect(commands.last, ('setPaused', false));

    // App backgrounding pauses; resuming unpauses.
    commands.clear();
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    await tester.pump();
    expect(commands, [('setPaused', true)]);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pump();
    expect(commands, [('setPaused', true), ('setPaused', false)]);

    // TickerMode disabled (covered by another route) pauses; re-enabling resumes.
    commands.clear();
    tickerEnabled.value = false;
    await tester.pump();
    expect(commands, [('setPaused', true)]);
    tickerEnabled.value = true;
    await tester.pump();
    expect(commands, [('setPaused', true), ('setPaused', false)]);
  });

  testWidgets('pending preview capture awaits setPaused(false) and rapid pause/resume skips stale ops', (
    tester,
  ) async {
    final commands = <(String, Object?)>[];
    final executedHooks = <bool>[];
    Completer<void>? pendingHook;
    final controller = WhaleIslandStageController(
      onCommand: (m, a) => commands.add((m, a)),
      captureOverride: (_, _) async => _validPngDataUrl,
      pauseOverride: (paused) async {
        executedHooks.add(paused);
        final blocker = pendingHook;
        if (blocker != null) {
          pendingHook = null;
          await blocker.future;
        }
      },
    );
    final container = ProviderContainer(
      overrides: [
        whaleIslandPreviewCacheProvider.overrideWithValue(memoryCache),
        starLinkOpenerProvider.overrideWithValue((_) async => true),
        starPromptStoreProvider.overrideWithValue(starStore),
        starPromptGateProvider.overrideWithValue(false),
        easterEggClockProvider.overrideWithValue(() => DateTime.utc(2026, 12, 7, 12)),
      ],
    );
    addTearDown(container.dispose);
    await container.read(easterEggProvider.notifier).ready;
    addTearDown(() => tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed));
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(390, 844);
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          theme: withTestFonts(buildDarkTheme()),
          locale: AppLocale.zhCN,
          supportedLocales: AppLocale.supported,
          localizationsDelegates: L10n.localizationsDelegates,
          home: WhaleIslandStageSheet(
            controller: controller,
            stageBuilder: (_, _, events) => _ReadyStage(events: events),
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump();

    // Pause before the 650ms initial preview capture timer fires so capture is deferred.
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 700));
    expect(commands.where((c) => c.$1 == 'captureWebP'), isEmpty);

    // Block setPaused(false) and verify deferred captureWebP waits until resume finishes.
    final resumeGate = Completer<void>();
    pendingHook = resumeGate;
    commands.clear();
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pump();
    await tester.pump();
    expect(commands, [('setPaused', false)]);
    expect(commands.where((c) => c.$1 == 'captureWebP'), isEmpty, reason: 'must wait for setPaused(false)');

    resumeGate.complete();
    await tester.pump();
    await tester.pump();
    expect(commands.where((c) => c.$1 == 'captureWebP'), hasLength(1));

    // Rapid pause -> resume -> pause while first pause is in flight skips superseded resume hook.
    executedHooks.clear();
    final pauseGate = Completer<void>();
    pendingHook = pauseGate;
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    await tester.pump();
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    pauseGate.complete();
    await tester.pump();
    await tester.pump();
    expect(executedHooks, [true, true], reason: 'superseded intermediate resume must be skipped');
  });
}
