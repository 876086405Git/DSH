import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:dsh_app/state/community_state.dart';
import 'package:dsh_app/state/plugins_state.dart';
import 'package:dsh_app/ui/community/community_page.dart';
import 'package:dsh_app/ui/plugins/market_tab.dart';
import 'package:dsh_app/ui/plugins/plugin_detail_sheet.dart';
import 'package:dsh_app/ui/plugins/plugins_screen.dart';
import 'package:dsh_app/ui/theme/app_icons.dart';
import 'package:dsh_client/dsh_client.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../chat/support/harness.dart';
import '../community/support.dart';
import 'support/fake_plugin_host.dart';

const _gitCommit = '0123456789abcdef0123456789abcdef01234567';

Map<String, Object?> _proSampleIndex() {
  final labels = <String, Object?>{
    'npm': {'title': {'en': 'npm', 'zh': 'npm'}},
    'git': {'title': {'en': 'Git', 'zh': 'Git'}},
    'featured': {'title': {'en': "Editor's pick", 'zh': '编辑推荐'}},
    'mcp': {'title': {'en': 'MCP', 'zh': 'MCP'}},
    'voice': {'title': {'en': 'Voice', 'zh': '语音'}},
    'memory': {'title': {'en': 'Memory', 'zh': '记忆'}},
    for (final s in [50, 100, 500, 1000, 5000]) 'stars-$s': {'title': {'en': '$s+ stars'}},
    for (var i = 1; i <= 20; i++) 'extra-$i': {'title': {'en': 'Extra $i', 'zh': '扩展$i'}},
  };
  return {
    'format': 1,
    'title': {'en': 'dsh-market-pro.com', 'zh': 'DSH Market Pro'},
    'metadata': {
      'categories': {
        'agents-workflows': {'title': {'en': 'Agents & Workflows', 'zh': 'Agent 工作流'}},
        'developer-tools': {'title': {'en': 'Developer Tools', 'zh': '开发者工具'}},
      },
      'labels': labels,
    },
    'plugins': [
      {
        'name': 'pro-mcp-bridge',
        'title': {'en': 'MCP Bridge', 'zh': 'MCP 桥接'},
        'description': {'en': 'Connect MCP servers', 'zh': '连接 MCP 服务'},
        'repository': {'url': 'https://github.com/acme/pro-mcp-bridge'},
        'metadata': {
          'category': 'developer-tools',
          'labels': ['git', 'featured', 'stars-1000', 'mcp', 'extra-1'],
          'keywords': ['protocol'],
        },
        'versions': [
          {
            'version': '1.0.0',
            'publishTimestamp': 1796000000,
            'source': {'type': 'git', 'url': 'https://github.com/acme/pro-mcp-bridge', 'commit': _gitCommit},
          },
        ],
      },
      {
        'name': 'pro-voice-notes',
        'title': {'en': 'Voice Notes', 'zh': '语音笔记'},
        'description': {'en': 'Record voice notes', 'zh': '语音记事'},
        'author': 'voice-dev',
        'metadata': {
          'category': 'agents-workflows',
          'labels': [
            'npm',
            'stars-500',
            'mcp',
            'voice',
            'memory',
            for (var i = 1; i <= 20; i++) 'extra-$i',
          ],
        },
        'versions': [
          {'version': '2.1.0', 'publishTimestamp': 1796000000, 'source': {'type': 'npm'}},
        ],
      },
    ],
  };
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  group('community sources & file cache', () {
    test('defaults to DSH Market Pro and persists selection in SharedPreferences', () async {
      final first = ProviderContainer();
      addTearDown(first.dispose);
      expect(first.read(communityMarketSourceProvider).id, CommunityMarketSourceId.dshMarketPro);
      expect(CommunityMarketSource.dshMarketPro.urls.map((u) => u.host).toList(), [
        'dsh-market-pro.com',
        'fastly.jsdelivr.net',
        'cdn.jsdelivr.net',
        'bruc3van.com',
      ]);

      await first.read(communityMarketSourceProvider.notifier).select(CommunityMarketSource.dshfind);
      expect(first.read(communityMarketSourceProvider).id, CommunityMarketSourceId.dshfind);
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString(communityMarketSourceKey), 'dshfind');

      final second = ProviderContainer();
      addTearDown(second.dispose);
      second.read(communityMarketSourceProvider);
      await pumpEventQueue();
      expect(second.read(communityMarketSourceProvider).id, CommunityMarketSourceId.dshfind);
    });

    test('mirror chain falls back in order and uses FileCommunityMarketCache with ETag 304 and offline fallback', () async {
      final tempDir = await Directory.systemTemp.createTemp('dsh-market-cache-test-');
      addTearDown(() => tempDir.delete(recursive: true));
      final cache = FileCommunityMarketCache(rootDir: () async => tempDir);
      var clock = DateTime.utc(2026, 12, 9, 8);
      final proJson = jsonEncode(_proSampleIndex());
      final seen = <String>[];
      final mirrors = CommunityMarketSource.dshMarketPro.urls;

      // First load: mirror 0 and 1 fail; mirror 2 (cdn.jsdelivr.net) answers.
      var failFirstTwo = true;
      var failAll = false;
      Future<MarketFile> fetcher(Uri url, {String? etag}) async {
        seen.add(etag == null ? '$url' : '$url $etag');
        if (failAll) throw const MarketFetchException('offline');
        if (failFirstTwo && (url == mirrors[0] || url == mirrors[1])) {
          throw const MarketFetchException('unreachable');
        }
        final tag = url == mirrors[2] ? '"cdn-v1"' : '"primary-v1"';
        return (text: etag == tag ? null : proJson, etag: tag);
      }

      final initial = await fetchCommunityMarket(
        CommunityMarketSource.dshMarketPro,
        get: fetcher,
        cache: cache,
        now: () => clock,
      );
      expect(initial.entries, hasLength(2));
      expect(seen, ['${mirrors[0]}', '${mirrors[1]}', '${mirrors[2]}']);
      // Stored on disk (not SharedPreferences).
      expect(await File('${tempDir.path}/dsh-market-pro.index.json').exists(), isTrue);
      expect(await File('${tempDir.path}/dsh-market-pro.meta.json').exists(), isTrue);
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getKeys().where((k) => k.contains('index')), isEmpty);

      // Within 6h freshness window: zero network requests.
      seen.clear();
      clock = clock.add(const Duration(hours: 5, minutes: 59));
      final fresh = await fetchCommunityMarket(
        CommunityMarketSource.dshMarketPro,
        get: fetcher,
        cache: cache,
        now: () => clock,
      );
      expect(seen, isEmpty);
      expect(fresh.entries, hasLength(2));

      // Stale (>=6h): mirror 0/1 don't receive mirror 2's ETag; mirror 2 gets `"cdn-v1"` and returns 304.
      clock = clock.add(const Duration(minutes: 2));
      final revalidated = await fetchCommunityMarket(
        CommunityMarketSource.dshMarketPro,
        get: fetcher,
        cache: cache,
        now: () => clock,
      );
      expect(seen, ['${mirrors[0]}', '${mirrors[1]}', '${mirrors[2]} "cdn-v1"']);
      expect(revalidated.entries, hasLength(2));

      // 304 renewed the copy; immediate read hits disk cache again.
      seen.clear();
      await fetchCommunityMarket(CommunityMarketSource.dshMarketPro, get: fetcher, cache: cache, now: () => clock);
      expect(seen, isEmpty);

      // Explicit refresh with primary recovered fetches from mirror 0 without stale mirror-2 ETag.
      failFirstTwo = false;
      seen.clear();
      await fetchCommunityMarket(
        CommunityMarketSource.dshMarketPro,
        get: fetcher,
        cache: cache,
        refresh: true,
        now: () => clock,
      );
      expect(seen, ['${mirrors[0]}']);

      // Offline 30 days later: falls back to disk copy at any age.
      failAll = true;
      seen.clear();
      clock = clock.add(const Duration(days: 30));
      final offline = await fetchCommunityMarket(
        CommunityMarketSource.dshMarketPro,
        get: fetcher,
        cache: cache,
        now: () => clock,
      );
      expect(seen, [for (final u in mirrors) u == mirrors[0] ? '$u "primary-v1"' : '$u']);
      expect(offline.entries, hasLength(2));
    });

    test('gracefully degrades when file cache root throws', () async {
      final brokenCache = FileCommunityMarketCache(rootDir: () async => throw StateError('no plugin'));
      final proJson = jsonEncode(_proSampleIndex());
      final catalog = await fetchCommunityMarket(
        CommunityMarketSource.dshfind,
        get: (_, {etag}) async => (text: proJson, etag: '"v1"'),
        cache: brokenCache,
      );
      expect(catalog.entries, hasLength(2));
    });

    test('corrupt cached body heals both inside freshness window and after 304 on refresh', () async {
      final tmpDir = Directory.systemTemp.createTempSync('dsh_market_corrupt_');
      addTearDown(() => tmpDir.deleteSync(recursive: true));
      final cache = FileCommunityMarketCache(rootDir: () async => tmpDir);
      final validJson = jsonEncode(_proSampleIndex());
      final url = CommunityMarketSource.dshfind.canonicalUrl;
      final now = DateTime.utc(2026, 6, 1, 12);

      // Case 1: corrupt body within freshness window — must drop stale ETag and fetch fresh 200.
      await cache.write(
        CommunityMarketSourceId.dshfind,
        (text: '{truncated', etag: '"v1"', mirrorUrl: url.toString(), at: now),
      );
      final freshTags = <String?>[];
      final healedFresh = await fetchCommunityMarket(
        CommunityMarketSource.dshfind,
        cache: cache,
        now: () => now.add(const Duration(minutes: 10)),
        get: (u, {etag}) async {
          freshTags.add(etag);
          if (etag == '"v1"') return (text: null, etag: '"v1"');
          return (text: validJson, etag: '"v2"');
        },
      );
      expect(freshTags, [null]);
      expect(healedFresh.entries, hasLength(2));
      expect((await cache.read(CommunityMarketSourceId.dshfind))?.etag, '"v2"');

      // Case 2: corrupt body on explicit refresh where server answers 304 to the stale ETag —
      // must immediately refetch without ETag and overwrite the corrupt copy on disk.
      await cache.write(
        CommunityMarketSourceId.dshfind,
        (text: '{corrupt-after-304', etag: '"v2"', mirrorUrl: url.toString(), at: now),
      );
      final refreshTags = <String?>[];
      final healed304 = await fetchCommunityMarket(
        CommunityMarketSource.dshfind,
        cache: cache,
        refresh: true,
        now: () => now.add(const Duration(hours: 8)),
        get: (u, {etag}) async {
          refreshTags.add(etag);
          if (etag == '"v2"') return (text: null, etag: '"v2"');
          return (text: validJson, etag: '"v3"');
        },
      );
      expect(refreshTags, ['"v2"', null]);
      expect(healed304.entries, hasLength(2));
      final repaired = await cache.read(CommunityMarketSourceId.dshfind);
      expect(repaired?.etag, '"v3"');
      expect(repaired?.text, validJson);
    });

    test('FileCommunityMarketCache serializes concurrent writes per source without tmp races or mismatch', () async {
      final tmpDir = Directory.systemTemp.createTempSync('dsh_market_concurrent_');
      addTearDown(() => tmpDir.deleteSync(recursive: true));
      final cache = FileCommunityMarketCache(rootDir: () async => tmpDir);
      final baseTime = DateTime.utc(2026, 6, 1, 12);

      await Future.wait([
        for (var i = 0; i < 12; i++)
          cache.write(
            CommunityMarketSourceId.dshMarketPro,
            (
              text: '{"seq":$i,"pad":"${'x' * (1024 + i * 37)}"}',
              etag: '"etag-$i"',
              mirrorUrl: 'https://mirror-$i.example/index.json',
              at: baseTime.add(Duration(seconds: i)),
            ),
          ),
      ]);

      final finalCopy = await cache.read(CommunityMarketSourceId.dshMarketPro);
      expect(finalCopy, isNotNull);
      expect(finalCopy!.etag, '"etag-11"');
      expect(finalCopy.mirrorUrl, 'https://mirror-11.example/index.json');
      expect((jsonDecode(finalCopy.text) as Map<String, Object?>)['seq'], 11);
      final leftovers = tmpDir.listSync().where((e) => e.path.contains('.tmp')).toList();
      expect(leftovers, isEmpty);
    });
  });

  group('taxonomy, noise filtering & haystack', () {
    test('strips stars-* and npm/git buckets, sorts community tags by frequency and caps at 16', () {
      final catalog = MarketCatalog(parseMarketIndex(_proSampleIndex(), Uri.parse(dshMarketProIndexUrl)));
      expect(isNoisyMarketLabel('stars-50'), isTrue);
      expect(isNoisyMarketLabel('stars-77000'), isTrue);
      expect(isNoisyMarketLabel('npm'), isTrue);
      expect(isNoisyMarketLabel('git'), isTrue);
      expect(isNoisyMarketLabel('mcp'), isFalse);

      final tags = marketTagsFor(
        catalog,
        catalog.entries,
        filterNoise: true,
        sortByFrequency: true,
        limit: 16,
      );
      expect(tags, hasLength(16));
      final ids = tags.map((t) => t.id).toList();
      expect(ids, isNot(contains('npm')));
      expect(ids, isNot(contains('git')));
      expect(ids.where((id) => id.startsWith('stars-')), isEmpty);
      // mcp & extra-1 appear in both plugins (count 2), so they lead.
      expect(ids.take(2), ['mcp', 'extra-1']);

      // Selected tag beyond cap is still kept so the user can untoggle it.
      final withSelected = marketTagsFor(
        catalog,
        catalog.entries,
        selected: const {'extra-20'},
        filterNoise: true,
        sortByFrequency: true,
        limit: 16,
      );
      expect(withSelected.map((t) => t.id), contains('extra-20'));
    });

    test('haystack searches category titles, label titles/ids and dshGo.features', () {
      final official = officialFixtureMarket();
      // Category title in zh/en
      expect(filterOfficialMarket(official, const MarketFilter(query: '媒体')).map((e) => e.name), ['@dsh-go/media']);
      expect(filterOfficialMarket(official, const MarketFilter(query: 'Tools')).map((e) => e.name), [
        '@dsh-go/translate',
        '@someone/dsh-weather',
        '@acme/dsh-native-helper',
        'dsh-approval-gate',
      ]);
      // Label title & id
      expect(filterOfficialMarket(official, const MarketFilter(query: '图像与视觉')).map((e) => e.name), ['@dsh-go/media']);
      expect(filterOfficialMarket(official, const MarketFilter(query: '开发与调试')).map((e) => e.name), [
        '@someone/dsh-weather',
      ]);
      // dshGo.features
      expect(filterOfficialMarket(official, const MarketFilter(query: 'settings-page')).map((e) => e.name), [
        '@dsh-go/media',
        '@acme/dsh-native-helper',
      ]);
      // Multi-tag AND filtering
      expect(
        filterOfficialMarket(official, const MarketFilter(tags: {'image', 'video'})).map((e) => e.name),
        ['@dsh-go/media'],
      );
      expect(
        filterOfficialMarket(official, const MarketFilter(tags: {'image', 'dev'})),
        isEmpty,
      );
    });

    test('MarketCatalog.merged preserves official-only categories and labels', () {
      final all = MarketCatalog(parseMarketIndex(sampleIndex, Uri.parse(dshfindIndexUrl)));
      final merged = MarketCatalog.merged(all, officialFixtureMarket());
      expect(merged.categories.map((c) => c.id), containsAll(['agent', 'tools', 'media']));
      expect(merged.labels.map((l) => l.id), containsAll(['featured', 'image', 'video', 'dev']));
    });
  });

  group('decoupled dual-view UI & detail metadata', () {
    late FakePluginCarrier carrier;
    late DshClient client;

    setUp(() {
      carrier = FakePluginCarrier();
      client = DshClient.withCarrier(carrier);
      carrier.handlers['pluginManager/listBundles'] = (_) => sampleBundles;
    });
    tearDown(() => client.close());

    testWidgets('community source failure never blocks DSH Go Market; views keep independent filters', (tester) async {
      usePhoneView(tester);
      await tester.pumpWidget(
        testApp(
          const PluginsScreen(initialTab: PluginsTab.market),
          overrides: pluginOverrides(
            fakeHost(client),
            official: () async => officialFixtureMarket(),
            fetchIndex: (url) async {
              if (url.host == 'api.dshfind.com') return parseMarketIndex(sampleIndex, url);
              throw const MarketFetchException('社区源暂不可达');
            },
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Default view is DSH Go 市场 and works despite Pro failing.
      expect(find.widgetWithText(MarketCard, '生图生视频'), findsOneWidget);
      expect(find.text('插件目录没打开'), findsNothing);

      // Filter official view by category & tag.
      await tester.tap(find.widgetWithText(ChoiceChip, '媒体'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(ChoiceChip, '图像与视觉'));
      await tester.pumpAndSettle();
      expect(find.widgetWithText(MarketCard, '生图生视频'), findsOneWidget);
      expect(find.widgetWithText(MarketCard, '天气'), findsNothing);

      // Switch to 社区目录: Pro failed, shows retry + 切换数据源; switching to dshfind works!
      await tester.tap(find.text('社区目录'));
      await tester.pumpAndSettle();
      expect(find.text('插件目录没打开'), findsOneWidget);
      await tester.tap(find.widgetWithText(TextButton, '切换数据源'));
      await tester.pumpAndSettle();
      expect(find.text('7 个插件 · 来自 dshfind'), findsOneWidget);
      expect(find.widgetWithText(MarketCard, 'novel-writer'), findsOneWidget);

      // Filter community view independently.
      await tester.tap(find.widgetWithText(ChoiceChip, '工具集成'));
      await tester.pumpAndSettle();
      expect(find.widgetWithText(MarketCard, '同声翻译'), findsOneWidget);
      expect(find.widgetWithText(MarketCard, 'novel-writer'), findsNothing);

      // Switch back to DSH Go 市场: previous category+tag filter stayed intact; 重置筛选 restores all 5.
      await tester.tap(find.text('DSH Go 市场'));
      await tester.pumpAndSettle();
      expect(find.widgetWithText(MarketCard, '生图生视频'), findsOneWidget);
      expect(find.widgetWithText(MarketCard, '天气'), findsNothing);
      await tester.tap(find.widgetWithText(TextButton, '重置筛选'));
      await tester.pumpAndSettle();
      expect(find.widgetWithText(MarketCard, '天气'), findsOneWidget);
    });

    testWidgets('detail sheet renders official features & tags, and strips noise + shows Git note for community', (
      tester,
    ) async {
      usePhoneView(tester);
      await tester.pumpWidget(
        testApp(
          const PluginsScreen(initialTab: PluginsTab.market),
          overrides: pluginOverrides(
            fakeHost(client),
            index: _proSampleIndex(),
            official: () async => officialFixtureMarket(),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Official plugin detail: features + tags.
      await tester.tap(find.widgetWithText(MarketCard, '生图生视频'));
      await tester.pumpAndSettle();
      final sheet = find.byType(MarketPluginSheet);
      expect(sheet, findsOneWidget);
      expect(find.descendant(of: sheet, matching: find.text('适配能力')), findsOneWidget);
      expect(find.descendant(of: sheet, matching: find.text('原生卡片')), findsOneWidget);
      expect(find.descendant(of: sheet, matching: find.text('原生设置页')), findsOneWidget);
      expect(find.descendant(of: sheet, matching: find.text('媒体生成')), findsOneWidget);
      expect(find.descendant(of: sheet, matching: find.text('标签')), findsOneWidget);
      expect(find.descendant(of: sheet, matching: find.text('图像与视觉')), findsOneWidget);
      expect(find.descendant(of: sheet, matching: find.text('视频')), findsOneWidget);

      // Close sheet and inspect a Git-sourced community plugin from DSH Market Pro.
      Navigator.of(tester.element(sheet)).pop();
      await tester.pumpAndSettle();
      await tester.tap(find.text('社区目录'));
      await tester.pumpAndSettle();
      expect(find.text('7 个插件 · 来自 DSH Market Pro'), findsOneWidget);
      expect(find.descendant(of: find.widgetWithText(MarketCard, 'MCP 桥接'), matching: find.text('Git')), findsOneWidget);

      await tester.tap(find.widgetWithText(MarketCard, 'MCP 桥接'));
      await tester.pumpAndSettle();
      final proSheet = find.byType(MarketPluginSheet);
      expect(find.descendant(of: proSheet, matching: find.text('编辑推荐')), findsOneWidget);
      expect(find.descendant(of: proSheet, matching: find.text('dshfind 推荐')), findsNothing);
      expect(find.descendant(of: proSheet, matching: find.text('标签')), findsOneWidget);
      expect(find.descendant(of: proSheet, matching: find.text('MCP')), findsOneWidget);
      expect(find.descendant(of: proSheet, matching: find.text('1000+ stars')), findsNothing);
      final sheetScroll = find.descendant(of: proSheet, matching: find.byType(Scrollable)).first;
      await tester.scrollUntilVisible(find.text('此插件来自 Git 仓库，安装时需要连接 GitHub。'), 200, scrollable: sheetScroll);
      expect(find.descendant(of: proSheet, matching: find.text('此插件来自 Git 仓库，安装时需要连接 GitHub。')), findsOneWidget);
    });

    testWidgets('CommunityPage resolves picks from both official and community catalogs with dynamic attribution', (
      tester,
    ) async {
      usePhoneView(tester);
      await tester.pumpWidget(
        testApp(
          const CommunityPage(),
          overrides: [
            ...pluginOverrides(
              fakeHost(client),
              index: _proSampleIndex(),
              official: () async => officialFixtureMarket(),
            ),
            communityHttpProvider.overrideWithValue(ScriptedHttp({})),
            communitySourcesProvider.overrideWithValue(const []),
            communityBundleProvider.overrideWithValue(
              () async => jsonEncode({
                'schema': 1,
                'revision': 1,
                'plugins': [
                  {'name': '@dsh-go/media', 'note': '官方媒体插件'},
                  {'name': 'pro-mcp-bridge', 'note': '社区 MCP 桥接'},
                ],
              }),
            ),
          ],
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('官方媒体插件'), findsOneWidget);
      expect(find.text('社区 MCP 桥接'), findsOneWidget);
      expect(find.text('插件信息来自 DSH Market Pro'), findsOneWidget);
    });

    testWidgets('PluginsScreen refresh only awaits active view and never blocks on slow inactive source', (
      tester,
    ) async {
      usePhoneView(tester);
      var officialCalls = 0;
      var communityCalls = 0;
      final hangCommunity = Completer<MarketIndex>();
      var hangOfficial = false;
      final officialHang = Completer<MarketCatalog>();

      await tester.pumpWidget(
        testApp(
          const PluginsScreen(initialTab: PluginsTab.market),
          overrides: pluginOverrides(
            fakeHost(client),
            official: () {
              officialCalls++;
              if (hangOfficial) return officialHang.future;
              return Future.value(officialFixtureMarket());
            },
            fetchIndex: (url) {
              communityCalls++;
              if (communityCalls == 1) return hangCommunity.future;
              return Future.value(parseMarketIndex(_proSampleIndex(), url));
            },
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(officialCalls, 1);
      expect(communityCalls, 0);

      // Refresh on DSH Go Market: refreshes official only, never fetches or blocks on community.
      await tester.tap(find.byIcon(AppIcons.refresh));
      await tester.pumpAndSettle();
      expect(officialCalls, 2);
      expect(communityCalls, 0);

      // Switch to 社区目录 (satisfy initial community load), then make official hang on refresh:
      // refreshing in 社区目录 completes immediately via community without waiting for official.
      hangCommunity.complete(parseMarketIndex(sampleIndex, Uri.parse(dshMarketProIndexUrl)));
      await tester.tap(find.text('社区目录'));
      await tester.pumpAndSettle();
      expect(communityCalls, 1);
      expect(find.widgetWithText(MarketCard, 'novel-writer'), findsOneWidget);

      hangOfficial = true;
      await tester.tap(find.byIcon(AppIcons.refresh));
      await tester.pumpAndSettle();
      expect(communityCalls, 2);
      expect(find.widgetWithText(MarketCard, 'MCP 桥接'), findsOneWidget);

      // Complete pending official future cleanly before teardown.
      officialHang.complete(officialFixtureMarket());
      await tester.pumpAndSettle();
    });
  });
}
