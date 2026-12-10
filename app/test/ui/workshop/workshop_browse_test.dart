// 创意工坊 › 发现 and the item's detail sheet (ui/workshop/workshop_browse.dart,
// workshop_item_sheet.dart): what each catalogue state looks like, that a
// failed refresh keeps the rows, that installing goes through the controller
// (and a refusal is said), the replacement question, and that nothing on
// screen is an error code.

import 'dart:convert';
import 'dart:io';

import 'package:dsh_app/l10n/l10n.dart';
import 'package:dsh_app/remote/secret_store.dart';
import 'package:dsh_app/state/appearance_state.dart';
import 'package:dsh_app/state/market_stats.dart';
import 'package:dsh_app/state/workshop_account_state.dart';
import 'package:dsh_app/state/workshop_catalog_state.dart';
import 'package:dsh_app/state/workshop_dependencies.dart';
import 'package:dsh_app/state/workshop_install_state.dart';
import 'package:dsh_app/state/workshop_preferences.dart';
import 'package:dsh_app/ui/common/empty_view.dart';
import 'package:dsh_app/ui/common/side_insets.dart';
import 'package:dsh_app/ui/plugins/engagement_widgets.dart';
import 'package:dsh_app/ui/settings/appearance/theme_studio_preview.dart';
import 'package:dsh_app/ui/theme/theme.dart';
import 'package:dsh_app/ui/workshop/workshop_item_sheet.dart';
import 'package:dsh_app/ui/workshop/workshop_mine.dart';
import 'package:dsh_app/ui/workshop/workshop_publish_page.dart';
import 'package:dsh_app/ui/workshop/workshop_screen.dart';
import 'package:dsh_app/ui/workshop/workshop_theme_preview_sheet.dart';
import 'package:dsh_app/ui/workshop/workshop_widgets.dart';
import 'package:dsh_app/workshop/workshop_client.dart';
import 'package:dsh_app/workshop/workshop_models.dart';
import 'package:dsh_app/workshop/workshop_receipt.dart';
import 'package:dsh_app/workshop/workshop_repository.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../state/workshop_auth_test_support.dart';
import '../../state/workshop_state_support.dart' show StateClient, StatePackages;
import '../../support/test_fonts.dart';
import '../../workshop/support.dart';

class _InMemorySecretStore implements SecretStore {
  final _map = <String, String>{};
  @override
  Future<String?> read(String key) async => _map[key];
  @override
  Future<void> write(String key, String value) async => _map[key] = value;
  @override
  Future<void> delete(String key) async => _map.remove(key);
}

class _FakePreviewRepository extends WorkshopRepository {
  _FakePreviewRepository(this.sessionFactory)
    : super(
        client: StateClient(),
        packages: StatePackages(),
        downloadDirectory: Directory.systemTemp,
        appVersion: '2.0.0',
        freeBytes: () async => 1024 * 1024 * 1024,
      );

  final Future<WorkshopThemePreviewSession> Function(WorkshopEntry entry) sessionFactory;
  int previewCalls = 0;

  @override
  Future<WorkshopThemePreviewSession> prepareThemePreview(
    WorkshopEntry requested, {
    CancelToken? cancel,
    void Function(DownloadProgress)? onProgress,
    void Function()? onVerifying,
    Directory? previewTempRoot,
  }) {
    previewCalls++;
    return sessionFactory(requested);
  }
}

class FixedCatalog extends WorkshopCatalogController {
  FixedCatalog(this.initial);

  final WorkshopCatalogState initial;
  int refreshes = 0;

  @override
  WorkshopCatalogState build() => initial;

  @override
  Future<void> refresh() async => refreshes++;
}

class FixedInstall extends WorkshopInstallController {
  FixedInstall(this.initial, {this.accepts = true});

  final WorkshopInstallState initial;
  final bool accepts;
  final installs = <WorkshopEntry>[];
  final confirmed = <WorkshopReplacementRequest>[];
  final declined = <WorkshopReplacementRequest>[];
  int cancels = 0;

  @override
  WorkshopInstallState build() => initial;

  void show(WorkshopInstallState next) => state = next;

  @override
  Future<bool> install(WorkshopEntry entry) async {
    installs.add(entry);
    return accepts;
  }

  @override
  Future<bool> confirmReplacement(WorkshopReplacementRequest request) async {
    confirmed.add(request);
    return accepts;
  }

  @override
  bool declineReplacement(WorkshopReplacementRequest request) {
    declined.add(request);
    return true;
  }

  @override
  void cancel() => cancels++;
}

/// The controller hands these out; a page test only needs one to pass back.
class FakeRequest implements WorkshopReplacementRequest {
  FakeRequest(this.entry);

  @override
  final WorkshopEntry entry;
}

WorkshopEntry entry({
  String kind = 'pet',
  String id = 'cat',
  String version = '1.0.0',
  String zh = '小猫',
  String en = 'Cat',
  String? category,
  List<String> tags = const ['猫', '像素'],
  String? updatedAt,
}) => WorkshopEntry.fromJson({
  ...workshopEntryJson(
    metadata: {
      ...workshopMeta(kind: kind, id: id, version: version),
      'title': {'zh': zh, 'en': en},
      'author': '阿青',
      'category': ?category,
      'description': '一只会打哈欠的猫。',
      'tags': tags,
    },
  ),
  'updatedAt': ?updatedAt,
});

WorkshopInstalled installed(WorkshopEntry e, {String? version}) => WorkshopInstalled(
  localId: e.metadata.id,
  receipt: WorkshopReceipt(
    kind: e.metadata.kind,
    id: e.metadata.id,
    version: version ?? e.metadata.version,
    sha256: e.metadata.sha256,
    origin: workshopTestOrigin,
  ),
);

WorkshopCatalogState catalog(
  List<WorkshopItemState> items, {
  String? refreshError,
  bool localStateKnown = true,
  bool snapshot = true,
  bool loading = false,
}) => WorkshopCatalogState(
  origin: workshopTestOrigin,
  snapshot: snapshot
      ? WorkshopCatalogSnapshot(
          catalog: WorkshopCatalog.fromJson(workshopCatalogJson(entries: [for (final i in items) i.entry.toJson()])),
          fetchedAt: DateTime.utc(2026, 11, 11),
          stale: refreshError != null,
        )
      : null,
  items: items,
  loading: loading,
  localStateKnown: localStateKnown,
  refreshError: refreshError,
);

Future<(FixedCatalog, FixedInstall)> pump(
  WidgetTester tester,
  WorkshopCatalogState state, {
  WorkshopInstallState install = const WorkshopInstallState(),
  bool accepts = true,
  double width = 390,
  double scale = 1,
  bool settle = true,
  MarketStatsSnapshot stats = MarketStatsSnapshot.empty,
  List<Override> overrides = const [],
}) async {
  tester.view.devicePixelRatio = 2;
  tester.view.physicalSize = Size(width * 2, 844 * 2);
  addTearDown(tester.view.reset);
  final catalogController = FixedCatalog(state);
  final installController = FixedInstall(install, accepts: accepts);
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        workshopCatalogProvider.overrideWith(() => catalogController),
        workshopInstallProvider.overrideWith(() => installController),
        marketStatsProvider.overrideWith((ref) async => stats),
        ...overrides,
      ],
      child: MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: withTestFonts(buildLightTheme()),
        locale: const Locale('zh', 'CN'),
        supportedLocales: L10n.supportedLocales,
        localizationsDelegates: L10n.localizationsDelegates,
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(disableAnimations: true, textScaler: TextScaler.linear(scale)),
          child: MirroredSideInsets(child: child!),
        ),
        home: const WorkshopScreen(),
      ),
    ),
  );
  // A running install spins a ring for ever: step past the first frames instead.
  if (settle) {
    await tester.pumpAndSettle();
  } else {
    await tester.pump(const Duration(milliseconds: 400));
  }
  return (catalogController, installController);
}

void expectNoCodes(WidgetTester tester) {
  for (final text in tester.widgetList<Text>(find.byType(Text))) {
    expect(text.data ?? text.textSpan?.toPlainText() ?? '', isNot(contains('workshop_')));
  }
}

void main() {
  setUpAll(loadTestFonts);

  testWidgets('2-column grid cards show title, author, category/install pills, and engagement counts', (tester) async {
    final cat = entry(category: 'animal');
    final fox = entry(id: 'fox', zh: '小狐狸', en: 'Fox', version: '2.0.0', category: 'animal');
    final whale = entry(kind: 'companion', id: 'whale', zh: '鲸娘', en: 'Whale girl', category: 'dsh');
    final stats = MarketStatsSnapshot(
      generatedAt: DateTime.utc(2026, 12, 10),
      workshop: const {
        'pet/cat': ItemEngagementStats(downloads: 42, likes: 12),
        'pet/fox': ItemEngagementStats(downloads: 1200, likes: 88),
      },
    );
    await pump(
      tester,
      catalog([
        WorkshopItemState(entry: cat),
        WorkshopItemState(entry: fox, installed: installed(fox, version: '1.0.0'), updateAvailable: true),
        WorkshopItemState(entry: whale, installed: installed(whale)),
      ]),
      stats: stats,
    );
    expect(find.byType(WorkshopGridCard), findsNWidgets(3));
    expect(find.text('小猫'), findsOneWidget);
    expect(find.textContaining('阿青'), findsNWidgets(3));
    expect(find.text('更新'), findsOneWidget);
    expect(find.text('已安装'), findsWidgets);
    expect(find.text('42'), findsOneWidget);
    expect(find.text('1.2k'), findsOneWidget);
    expect(find.byType(MarketSortBar), findsOneWidget);
    expectNoCodes(tester);
  });

  testWidgets('kind chips and search narrow the list; nothing left says so', (tester) async {
    final (controller, _) = await pump(
      tester,
      catalog([
        WorkshopItemState(entry: entry()),
        WorkshopItemState(entry: entry(kind: 'companion', id: 'whale', zh: '鲸娘', en: 'Whale girl')),
      ]),
    );
    await tester.tap(find.widgetWithText(ChoiceChip, '伙伴'));
    await tester.pumpAndSettle();
    expect(find.text('小猫'), findsNothing);
    expect(find.text('鲸娘'), findsOneWidget);

    await tester.enterText(find.byType(TextField), '不存在的名字');
    await tester.pumpAndSettle();
    expect(find.text('没有找到'), findsOneWidget);
    expect(find.text('重置筛选'), findsOneWidget);
    expect(controller.state.query, '不存在的名字');
    await tester.tap(find.text('重置筛选'));
    await tester.pumpAndSettle();
    expect(find.text('小猫'), findsOneWidget);
    expect(find.text('鲸娘'), findsOneWidget);
  });

  testWidgets('a failed refresh keeps the rows and offers one retry', (tester) async {
    final (controller, _) = await pump(
      tester,
      catalog([WorkshopItemState(entry: entry())], refreshError: 'workshop_network', localStateKnown: false),
    );
    expect(find.text('小猫'), findsOneWidget);
    expect(find.textContaining('没能刷新'), findsOneWidget);
    expect(find.textContaining('读不出本机已装了哪些'), findsOneWidget);
    await tester.tap(find.widgetWithText(TextButton, '重试'));
    await tester.pump();
    expect(controller.refreshes, 1);
    expectNoCodes(tester);
  });

  testWidgets('no catalogue and no service configured: says the workshop is not open, no retry', (tester) async {
    await pump(tester, catalog(const [], snapshot: false, refreshError: 'workshop_unconfigured'));
    expect(find.text('工坊还没有开放'), findsOneWidget);
    expect(find.text('重试'), findsNothing);
    expectNoCodes(tester);
  });

  testWidgets('no catalogue after a failure: says why in words and offers retry', (tester) async {
    final (controller, _) = await pump(tester, catalog(const [], snapshot: false, refreshError: 'workshop_timeout'));
    expect(find.text('暂时打不开工坊'), findsOneWidget);
    await tester.tap(find.text('重试'));
    await tester.pump();
    expect(controller.refreshes, 1);
    expectNoCodes(tester);
  });

  testWidgets('the empty theme filter links directly to submission', (tester) async {
    final client = AuthClient();
    await pump(
      tester,
      catalog([WorkshopItemState(entry: entry())]).copyWith(kind: WorkshopKindFilter.theme),
      overrides: [
        workshopAccountProvider.overrideWith(() => AuthAccountController(authSignedOut)),
        workshopClientProvider.overrideWith((ref) async => client),
        workshopPreferencesProvider.overrideWithValue(AuthPreferences()),
      ],
    );
    expect(find.text('没有找到'), findsOneWidget);
    await tester.tap(find.text('投稿'));
    await tester.pumpAndSettle();
    expect(find.byType(WorkshopPublishPage), findsOneWidget);
    expect(find.text('先登录 GitHub 账号'), findsOneWidget);

    await tester.tap(find.byTooltip('返回'));
    await tester.pumpAndSettle();
    expect(find.text('没有找到'), findsOneWidget);
    expect(find.byType(WorkshopMineSliver), findsNothing);

    await tester.tap(find.text('投稿'));
    await tester.pumpAndSettle();
    Navigator.of(tester.element(find.byType(WorkshopPublishPage))).pop<bool>(true);
    await tester.pumpAndSettle();
    expect(find.byType(WorkshopMineSliver), findsOneWidget);
  });

  testWidgets('the sheet installs through the controller and says when it is refused', (tester) async {
    final cat = entry();
    final (_, install) = await pump(tester, catalog([WorkshopItemState(entry: cat)]), accepts: false);
    await tester.tap(find.text('小猫'));
    await tester.pumpAndSettle();
    expect(find.text('阿青 制作'), findsOneWidget);
    expect(find.text('一只会打哈欠的猫。'), findsOneWidget);
    await tester.tap(find.widgetWithText(FilledButton, '获取').last);
    await tester.pumpAndSettle();
    expect(install.installs.single.metadata.identity, 'pet/cat');
    expect(find.textContaining('上一个安装或卸载还没结束'), findsOneWidget);
  });

  testWidgets('while installing the sheet shows real bytes and cancels through the controller', (tester) async {
    final cat = entry();
    final (_, install) = await pump(
      tester,
      catalog([WorkshopItemState(entry: cat)]),
      install: WorkshopInstallState(phase: WorkshopInstallPhase.downloading, entry: cat, received: 512 * 1024, total: 2 * 1024 * 1024),
      settle: false,
    );
    expect(find.text('安装中'), findsOneWidget);
    await tester.tap(find.text('小猫'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 600));
    expect(find.text('正在下载'), findsOneWidget);
    expect(find.text('512 KB / 2.0 MB'), findsOneWidget);
    await tester.tap(find.widgetWithText(TextButton, '取消'));
    await tester.pump();
    expect(install.cancels, 1);
  });

  testWidgets('a conflict asks once and answers with the same request', (tester) async {
    final cat = entry();
    final (_, install) = await pump(tester, catalog([WorkshopItemState(entry: cat)]));
    await tester.tap(find.text('小猫'));
    await tester.pumpAndSettle();

    final request = FakeRequest(cat);
    install.show(WorkshopInstallState(phase: WorkshopInstallPhase.awaitingReplacement, entry: cat, replacement: request));
    await tester.pumpAndSettle();
    expect(find.text('覆盖本机已有的？'), findsOneWidget);
    await tester.tap(find.widgetWithText(FilledButton, '覆盖'));
    await tester.pumpAndSettle();
    expect(identical(install.confirmed.single, request), isTrue);
    expect(install.declined, isEmpty);

    final second = FakeRequest(cat);
    install.show(WorkshopInstallState(phase: WorkshopInstallPhase.awaitingReplacement, entry: cat, replacement: second));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(TextButton, '取消'));
    await tester.pumpAndSettle();
    expect(identical(install.declined.single, second), isTrue);
  });

  testWidgets('a replacement question already waiting is asked when the sheet opens', (tester) async {
    final cat = entry();
    final request = FakeRequest(cat);
    final (_, install) = await pump(
      tester,
      catalog([WorkshopItemState(entry: cat)]),
      install: WorkshopInstallState(phase: WorkshopInstallPhase.awaitingReplacement, entry: cat, replacement: request),
    );
    await tester.tap(find.text('小猫'));
    await tester.pumpAndSettle();

    expect(find.text('覆盖本机已有的？'), findsOneWidget);
    await tester.tap(find.widgetWithText(FilledButton, '覆盖'));
    await tester.pumpAndSettle();
    expect(identical(install.confirmed.single, request), isTrue);
    expect(install.installs, isEmpty);
  });

  testWidgets('a failure is said in words under the button, never as a code', (tester) async {
    final cat = entry();
    final (_, install) = await pump(tester, catalog([WorkshopItemState(entry: cat)]));
    await tester.tap(find.text('小猫'));
    await tester.pumpAndSettle();
    install.show(WorkshopInstallState(phase: WorkshopInstallPhase.failed, entry: cat, error: 'workshop_no_space'));
    await tester.pumpAndSettle();
    expect(find.textContaining('手机空间不够'), findsOneWidget);
    install.show(WorkshopInstallState(phase: WorkshopInstallPhase.failed, entry: cat, error: 'workshop_some_future_code'));
    await tester.pumpAndSettle();
    expect(find.textContaining('没有成功'), findsOneWidget);
    expectNoCodes(tester);
  });

  testWidgets('withdrawn and too-old items explain themselves and cannot be installed', (tester) async {
    final cat = entry();
    await pump(tester, catalog([WorkshopItemState(entry: cat, unavailable: 'workshop_min_app')]));
    await tester.tap(find.text('小猫'));
    await tester.pumpAndSettle();
    expect(find.textContaining('需要 DSH Go'), findsOneWidget);
    expect(tester.widget<FilledButton>(find.widgetWithText(FilledButton, '获取').last).onPressed, isNull);
  });

  testWidgets('360 wide at 1.3× text does not overflow, list or sheet', (tester) async {
    final long = entry(id: 'long', zh: '一个名字非常非常非常非常非常非常长的像素宠物', en: 'A pet with a very long name indeed');
    await pump(
      tester,
      catalog([WorkshopItemState(entry: long, installed: installed(long, version: '0.9.0'), updateAvailable: true)]),
      width: 360,
      scale: 1.3,
    );
    expect(tester.takeException(), isNull);
    await tester.tap(find.textContaining('一个名字非常'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });

  testWidgets('detail sheet shows Whale Island mark, like/reactions, and clickable tag closes sheet and filters', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final cat = entry(id: 'cat', zh: '小猫', category: 'animal', tags: ['治愈', '像素'], updatedAt: '2026-12-08T00:00:00.000Z');
    final fox = entry(id: 'fox', zh: '小狐狸', category: 'animal', tags: ['像素']);
    final stats = MarketStatsSnapshot(
      generatedAt: DateTime.utc(2026, 12, 10),
      workshop: const {
        'pet/cat': ItemEngagementStats(
          downloads: 230,
          likes: 18,
          reactions: {'cute': 9, 'polished': 4},
          authorIslandNo: 42,
        ),
      },
    );
    final (controller, _) = await pump(
      tester,
      catalog([WorkshopItemState(entry: cat), WorkshopItemState(entry: fox)]),
      stats: stats,
      overrides: [
        marketVoterIdentityStoreProvider.overrideWithValue(_InMemorySecretStore()),
        marketApiHttpClientProvider.overrideWithValue(
          MockClient((req) async {
            if (req.url.path == '/api/market/v1/like') {
              return http.Response(jsonEncode({'target': 'workshop:pet/cat', 'liked': true, 'downloads': 230, 'likes': 19}), 200);
            }
            return http.Response(jsonEncode({'target': 'workshop:pet/cat', 'tags': ['cute'], 'reactions': {'cute': 10, 'polished': 4}}), 200);
          }),
        ),
      ],
    );

    await tester.tap(find.text('小猫'));
    await tester.pumpAndSettle();

    expect(find.byType(WorkshopWhaleIslandMark), findsOneWidget);
    expect(find.descendant(of: find.byType(WorkshopWhaleIslandMark), matching: find.text('NO. 00042')), findsOneWidget);
    expect(find.byType(EngagementLikeButton), findsOneWidget);
    expect(find.byType(EngagementReactionsSection), findsOneWidget);
    expect(find.text('大家怎么看'), findsOneWidget);
    expect(find.text('颜值在线'), findsOneWidget);
    expect(find.descendant(of: find.byType(WorkshopItemSheet), matching: find.text('230')), findsOneWidget);

    // Tap like button -> count updates to 19 in both the sheet and underlying card.
    await tester.tap(find.byType(EngagementLikeButton));
    await tester.pumpAndSettle();
    expect(find.descendant(of: find.byType(WorkshopItemSheet), matching: find.text('19')), findsOneWidget);

    // Tap reaction chip -> count updates to 10.
    await tester.tap(find.text('颜值在线'));
    await tester.pumpAndSettle();
    expect(find.descendant(of: find.byType(WorkshopItemSheet), matching: find.text('10')), findsOneWidget);

    // Tap a tag chip inside the detail sheet -> closes sheet and filters browse list by that tag.
    await tester.tap(find.text('治愈').last);
    await tester.pumpAndSettle();
    expect(controller.state.tag, '治愈');
    expect(find.text('小猫'), findsOneWidget);
    expect(find.text('小狐狸'), findsNothing);
    expectNoCodes(tester);
  });

  testWidgets('theme detail preview supports app-wide live override and restores + cleans temp files on exit', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final tempDir = Directory.systemTemp.createTempSync('workshop-ui-preview-test-');
    addTearDown(() {
      if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
    });
    late WorkshopThemePreviewSession createdSession;
    final repo = _FakePreviewRepository((requested) async {
      final pack = ThemePack.parse({
        'schema': 1,
        'id': requested.metadata.id,
        'name': 'Cobalt Codex',
        'palette': {'seed': '#1C3B8F'},
        'surfaces': {'preset': 'paper'},
      }, folderPath: tempDir.path);
      createdSession = WorkshopThemePreviewSession(
        pack: pack,
        fonts: const {},
        tempFontId: 'preview-ui-test',
        tempDir: tempDir,
      );
      return createdSession;
    });

    final themeEntry = entry(kind: 'theme', id: 'cobalt-codex', zh: '钴蓝手稿', en: 'Cobalt Codex', category: 'minimal');
    await pump(
      tester,
      catalog([WorkshopItemState(entry: themeEntry)]),
      overrides: [
        workshopRepositoryProvider.overrideWith((ref) async => repo),
      ],
    );
    final container = ProviderScope.containerOf(tester.element(find.byType(WorkshopScreen)));
    expect(container.read(themePreviewOverrideProvider), isNull);

    await tester.tap(find.text('钴蓝手稿'));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('workshop-theme-preview-button')), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('workshop-theme-preview-button')));
    await tester.pumpAndSettle();
    expect(repo.previewCalls, 1);
    expect(find.byType(WorkshopThemePreviewSheet), findsOneWidget);
    expect(find.byType(ThemeStudioPreview), findsOneWidget);

    // Toggle "应用到全 App 试看" ON -> themePreviewOverrideProvider becomes active.
    await tester.tap(find.byKey(const ValueKey('workshop-theme-preview-apply-switch')));
    await tester.pumpAndSettle();
    expect(container.read(themePreviewOverrideProvider)?.pack.name, 'Cobalt Codex');

    // Tap "结束预览" -> override is 100% cleared and temp directory is deleted!
    await tester.tap(find.byKey(const ValueKey('workshop-theme-preview-stop')));
    await tester.pumpAndSettle();
    for (var i = 0; i < 20 && tempDir.existsSync(); i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 25)));
      await tester.pump();
    }
    expect(container.read(themePreviewOverrideProvider), isNull);
    expect(createdSession.disposed, isTrue);
    expect(tempDir.existsSync(), isFalse);
  });

  testWidgets('theme detail preview exit does not flash error view while animating out after app-wide preview', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    final tempDir = Directory.systemTemp.createTempSync('workshop-ui-preview-anim-');
    addTearDown(() {
      if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
    });
    final repo = _FakePreviewRepository((requested) async {
      final pack = ThemePack.parse({
        'schema': 1,
        'id': requested.metadata.id,
        'name': 'Cobalt Codex',
        'palette': {'seed': '#1C3B8F'},
        'surfaces': {'preset': 'paper'},
      }, folderPath: tempDir.path);
      return WorkshopThemePreviewSession(
        pack: pack,
        fonts: const {},
        tempFontId: 'preview-ui-anim',
        tempDir: tempDir,
      );
    });

    final themeEntry = entry(kind: 'theme', id: 'cobalt-codex', zh: '钴蓝手稿', en: 'Cobalt Codex', category: 'minimal');
    tester.view.devicePixelRatio = 2;
    tester.view.physicalSize = const Size(390 * 2, 844 * 2);
    addTearDown(tester.view.reset);

    // Mirror app.dart: root MaterialApp watches themePreviewOverrideProvider with real animations enabled.
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          workshopCatalogProvider.overrideWith(() => FixedCatalog(catalog([WorkshopItemState(entry: themeEntry)]))),
          workshopInstallProvider.overrideWith(() => FixedInstall(const WorkshopInstallState())),
          marketStatsProvider.overrideWith((ref) async => MarketStatsSnapshot.empty),
          workshopRepositoryProvider.overrideWith((ref) async => repo),
        ],
        child: Consumer(
          builder: (context, ref, _) {
            final preview = ref.watch(themePreviewOverrideProvider);
            final theme = withTestFonts(
              preview == null
                  ? buildLightTheme()
                  : buildLightTheme(
                      accent: AppAccent.fromThemePack(preview.pack),
                      themePack: preview.pack,
                      loadedFonts: preview.fonts,
                    ),
            );
            return MaterialApp(
              debugShowCheckedModeBanner: false,
              theme: theme,
              locale: const Locale('zh', 'CN'),
              supportedLocales: L10n.supportedLocales,
              localizationsDelegates: L10n.localizationsDelegates,
              builder: (context, child) => MirroredSideInsets(child: child!),
              home: const WorkshopScreen(),
            );
          },
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('钴蓝手稿'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('workshop-theme-preview-button')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('workshop-theme-preview-apply-switch')));
    await tester.pumpAndSettle();

    // Stop preview and pump mid-exit animation frames: root theme rebuilds must NEVER flash EmptyView / retry.
    await tester.tap(find.byKey(const ValueKey('workshop-theme-preview-stop')));
    await tester.pump();
    expect(find.byType(EmptyView), findsNothing);
    expect(find.text('重试'), findsNothing);
    await tester.pump(const Duration(milliseconds: 80));
    expect(find.byType(EmptyView), findsNothing);
    expect(find.text('重试'), findsNothing);
    await tester.pumpAndSettle();
    for (var i = 0; i < 20 && tempDir.existsSync(); i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 25)));
      await tester.pump();
    }
    expect(tempDir.existsSync(), isFalse);
  });
}
