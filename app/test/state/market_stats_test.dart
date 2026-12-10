import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart' show sha256;
import 'package:dsh_app/companion/social/social_identity.dart' show socialIdentityKey;
import 'package:dsh_app/remote/secret_store.dart';
import 'package:dsh_app/state/market_stats.dart';
import 'package:dsh_app/state/plugins_state.dart';
import 'package:dsh_app/usage/usage_stats.dart';
import 'package:dsh_client/dsh_client.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../plugins/support/fake_plugin_host.dart';

const _sampleStatsJson = '''
{
  "schema": 1,
  "generatedAt": "2026-12-10T08:00:00.000Z",
  "plugins": {
    "@dsh-go/media": { "d": 1280, "l": 312, "t": 95, "r": { "useful": 120, "adapted": 88 } },
    "dsh-approval-gate": { "d": 420, "l": 90, "t": 110, "r": { "stable": 40 } }
  },
  "workshop": {
    "pet/deepy-whale": { "d": 540, "l": 189, "t": 62, "r": { "cute": 90, "polished": 41 }, "is": 42 }
  }
}
''';

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  group('MarketVoterIdentity & request signing', () {
    test('uses dedicated market.voter.identity.v1 slot without touching companion.social.identity.v1', () async {
      const sentinelSocial = '{"ed25519":"sentinel","x25519":"sentinel"}';
      final store = MemorySecretStore({socialIdentityKey: sentinelSocial});

      final first = await MarketVoterIdentity.load(store);
      expect(store.values[marketVoterIdentityKey], isNotNull);
      expect(store.values[socialIdentityKey], sentinelSocial);
      expect(decodeMarketBase64(first.publicKey, 32), hasLength(32));

      final reloaded = await MarketVoterIdentity.load(store);
      expect(reloaded.publicKey, first.publicKey);
      expect(marketClientTelemetryHeader, 'X-Market-Client-Telemetry');
    });

    test('signs canonical payload with Unix seconds and verifies with Ed25519', () async {
      final store = MemorySecretStore();
      final identity = await MarketVoterIdentity.load(store);
      final body = utf8.encode('{"target":"plugin:@dsh-go/media","liked":true}');
      const unixSeconds = 1796890000;

      final headers = await identity.signRequest(
        method: 'put',
        path: '/api/market/v1/like',
        body: body,
        unixSeconds: unixSeconds,
      );

      expect(headers['X-Market-Key'], identity.publicKey);
      expect(headers['X-Market-Time'], '$unixSeconds');
      final expectedPayload =
          'dsh.market.req.v1\nPUT\n/api/market/v1/like\n$unixSeconds\n${sha256.convert(body)}';
      expect(
        await MarketVoterIdentity.verify(
          utf8.encode(expectedPayload),
          signature: headers['X-Market-Sig']!,
          publicKey: headers['X-Market-Key']!,
        ),
        isTrue,
      );

      // Empty body (GET /api/market/v1/me) uses SHA-256 of empty bytes.
      final getHeaders = await identity.signRequest(
        method: 'GET',
        path: '/api/market/v1/me',
        unixSeconds: unixSeconds,
      );
      const emptySha = 'e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855';
      expect(
        await MarketVoterIdentity.verify(
          utf8.encode('dsh.market.req.v1\nGET\n/api/market/v1/me\n$unixSeconds\n$emptySha'),
          signature: getHeaders['X-Market-Sig']!,
          publicKey: getHeaders['X-Market-Key']!,
        ),
        isTrue,
      );
    });
  });

  group('fetchMarketStats snapshot parsing & caching', () {
    test('parses schema 1 plugins + workshop stats, caches for 10m, revalidates with 304, and falls back offline', () async {
      var clock = DateTime.utc(2026, 12, 10, 8, 0);
      final requests = <String>[];
      var failPrimary = false;
      var failAll = false;

      Future<MarketStatsFile> fetcher(Uri url, {String? etag}) async {
        requests.add(etag == null ? '$url' : '$url $etag');
        if (failAll) throw const SocketException('offline');
        if (failPrimary && url.host == 'dl.chimneys.ai') {
          throw const SocketException('primary down');
        }
        const tag = '"stats-v1"';
        return (text: etag == tag ? null : _sampleStatsJson, etag: tag);
      }

      // First load from primary dl.chimneys.ai.
      final first = await fetchMarketStats(get: fetcher, now: () => clock);
      expect(requests, ['https://dl.chimneys.ai/market/stats.json']);
      final media = first.pluginStats('@dsh-go/media');
      expect(media?.downloads, 1280);
      expect(media?.likes, 312);
      expect(media?.recentScore, 95);
      expect(media?.reactions, {'useful': 120, 'adapted': 88});
      final whale = first.workshopStats('pet', 'deepy-whale');
      expect(whale?.downloads, 540);
      expect(whale?.likes, 189);
      expect(whale?.recentScore, 62);
      expect(whale?.reactions, {'cute': 90, 'polished': 41});
      expect(whale?.authorIslandNo, 42);

      // Within 10-minute freshness window: zero network requests.
      requests.clear();
      clock = clock.add(const Duration(minutes: 9, seconds: 59));
      final cached = await fetchMarketStats(get: fetcher, now: () => clock);
      expect(requests, isEmpty);
      expect(cached.pluginStats('@dsh-go/media')?.likes, 312);

      // Past 10 minutes: sends If-None-Match and renews on 304.
      clock = clock.add(const Duration(seconds: 2));
      final revalidated = await fetchMarketStats(get: fetcher, now: () => clock);
      expect(requests, ['https://dl.chimneys.ai/market/stats.json "stats-v1"']);
      expect(revalidated.workshopStats('pet', 'deepy-whale')?.authorIslandNo, 42);

      // Primary fails on explicit refresh -> falls back to go.chimneys.ai without stale primary ETag.
      requests.clear();
      failPrimary = true;
      final mirrored = await fetchMarketStats(get: fetcher, refresh: true, now: () => clock);
      expect(requests, [
        'https://dl.chimneys.ai/market/stats.json "stats-v1"',
        'https://go.chimneys.ai/market/stats.json',
      ]);
      expect(mirrored.pluginStats('@dsh-go/media')?.downloads, 1280);

      // Offline days later: falls back to cached copy instead of failing.
      requests.clear();
      failAll = true;
      clock = clock.add(const Duration(days: 7));
      final offline = await fetchMarketStats(get: fetcher, now: () => clock);
      expect(offline.pluginStats('@dsh-go/media')?.downloads, 1280);
    });

    test('silently degrades to empty snapshot when offline with no cache or invalid schema', () async {
      final emptyOffline = await fetchMarketStats(
        get: (_, {etag}) async => throw const SocketException('unreachable'),
      );
      expect(emptyOffline.isEmpty, isTrue);

      final emptySchema = await fetchMarketStats(
        get: (_, {etag}) async => (text: '{"schema": 99, "plugins": {}}', etag: null),
      );
      expect(emptySchema.isEmpty, isTrue);
    });
  });

  group('MarketEngagementController optimistic writes, rollback, 429 & opt-out', () {
    test('toggleLike optimistically increments, calibrates with server, persists, and rolls back on failure/429', () async {
      final store = MemorySecretStore();
      final pending = Completer<http.Response>();
      var callCount = 0;
      http.Request? captured;

      final mockHttp = MockClient((request) async {
        callCount++;
        captured = request;
        if (callCount == 1) return pending.future;
        if (callCount == 2) return http.Response('{"error":"rate_limited"}', 429);
        return http.Response('{"error":"boom"}', 500);
      });

      final snapshot = MarketStatsSnapshot.parseText(_sampleStatsJson);
      final container = ProviderContainer(
        overrides: [
          marketStatsProvider.overrideWithValue(AsyncData(snapshot)),
          marketVoterIdentityStoreProvider.overrideWithValue(store),
          marketApiHttpClientProvider.overrideWithValue(mockHttp),
          marketStatsClockProvider.overrideWithValue(() => DateTime.utc(2026, 12, 10, 8, 5)),
        ],
      );
      addTearDown(container.dispose);

      const target = 'plugin:@dsh-go/media';
      final notifier = container.read(marketEngagementProvider.notifier);
      await notifier.ensureLoaded();

      // Start like -> optimistic state updates immediately before HTTP responds.
      final future = notifier.toggleLike(target);
      await pumpEventQueue();
      expect(container.read(marketEngagementProvider).isLiked(target), isTrue);
      expect(container.read(marketEngagementProvider).isLikePending(target), isTrue);
      expect(container.read(marketItemStatsProvider(target)).likes, 313);

      // Server returns calibrated count (315).
      pending.complete(
        http.Response(jsonEncode({'target': target, 'liked': true, 'downloads': 1290, 'likes': 315}), 200),
      );
      await future;

      expect(captured?.method, 'PUT');
      expect(captured?.url.path, '/api/market/v1/like');
      expect(captured?.headers['X-Market-Key'], isNotEmpty);
      expect(captured?.headers['X-Market-Time'], isNotEmpty);
      expect(captured?.headers['X-Market-Sig'], isNotEmpty);
      expect(container.read(marketEngagementProvider).isLiked(target), isTrue);
      expect(container.read(marketItemStatsProvider(target)).likes, 315);
      expect(container.read(marketItemStatsProvider(target)).downloads, 1290);

      // Persisted across restart.
      final second = ProviderContainer(
        overrides: [
          marketStatsProvider.overrideWithValue(AsyncData(snapshot)),
          marketVoterIdentityStoreProvider.overrideWithValue(store),
          marketApiHttpClientProvider.overrideWithValue(mockHttp),
        ],
      );
      addTearDown(second.dispose);
      await second.read(marketEngagementProvider.notifier).ensureLoaded();
      expect(second.read(marketEngagementProvider).isLiked(target), isTrue);

      // 429 rate-limit rolls back optimistic unlike cleanly.
      await expectLater(
        () => notifier.toggleLike(target),
        throwsA(isA<MarketApiException>().having((e) => e.isRateLimited, 'isRateLimited', isTrue)),
      );
      expect(container.read(marketEngagementProvider).isLiked(target), isTrue);
      expect(container.read(marketItemStatsProvider(target)).likes, 315);

      // 500 server error also rolls back cleanly.
      await expectLater(
        () => notifier.toggleLike(target),
        throwsA(isA<MarketApiException>().having((e) => e.kind, 'kind', MarketApiErrorKind.server)),
      );
      expect(container.read(marketEngagementProvider).isLiked(target), isTrue);
      expect(container.read(marketItemStatsProvider(target)).likes, 315);
    });

    test('setReactions enforces whitelist + max 2 tags, calibrates on success, and rolls back on failure', () async {
      final store = MemorySecretStore();
      var fail = false;
      final sentBodies = <Map<String, Object?>>[];

      final mockHttp = MockClient((request) async {
        sentBodies.add(jsonDecode(request.body) as Map<String, Object?>);
        if (fail) return http.Response('{"error":"rate_limited"}', 429);
        return http.Response(
          jsonEncode({
            'target': 'plugin:@dsh-go/media',
            'tags': ['stable', 'useful'],
            'reactions': {'useful': 121, 'adapted': 88, 'stable': 1},
          }),
          200,
        );
      });

      final snapshot = MarketStatsSnapshot.parseText(_sampleStatsJson);
      final container = ProviderContainer(
        overrides: [
          marketStatsProvider.overrideWithValue(AsyncData(snapshot)),
          marketVoterIdentityStoreProvider.overrideWithValue(store),
          marketApiHttpClientProvider.overrideWithValue(mockHttp),
          marketStatsClockProvider.overrideWithValue(() => DateTime.utc(2026, 12, 10, 8, 5)),
        ],
      );
      addTearDown(container.dispose);

      const target = 'plugin:@dsh-go/media';
      final notifier = container.read(marketEngagementProvider.notifier);
      await notifier.ensureLoaded();

      // Passing bogus tag + duplicate + 3 valid tags is sanitized to first 2 unique whitelisted tags.
      await notifier.setReactions(target, ['bogus', 'stable', 'stable', 'useful', 'fun']);
      expect(sentBodies.single, {
        'target': target,
        'tags': ['stable', 'useful'],
      });
      expect(container.read(marketEngagementProvider).reactionsFor(target), ['stable', 'useful']);
      expect(container.read(marketItemStatsProvider(target)).reactionCount('stable'), 1);
      expect(container.read(marketItemStatsProvider(target)).reactionCount('useful'), 121);

      // Failure rolls back tags & counts.
      fail = true;
      await expectLater(
        () => notifier.setReactions(target, ['cute']),
        throwsA(isA<MarketApiException>().having((e) => e.isRateLimited, 'isRateLimited', isTrue)),
      );
      expect(container.read(marketEngagementProvider).reactionsFor(target), ['stable', 'useful']);
      expect(container.read(marketItemStatsProvider(target)).reactionCount('stable'), 1);
    });

    test('reportInstall respects anonymous usage toggle and never throws on network error', () async {
      final store = MemorySecretStore();
      final sent = <String>[];
      var shouldFail = false;
      final mockHttp = MockClient((request) async {
        sent.add('${request.method} ${request.url.path} ${request.body}');
        if (shouldFail) throw const SocketException('offline');
        return http.Response(
          jsonEncode({'target': 'plugin:demo-pkg', 'downloads': 12, 'likes': 3, 'counted': true}),
          200,
        );
      });

      // Enabled by default -> sends install report.
      final container = ProviderContainer(
        overrides: [
          marketVoterIdentityStoreProvider.overrideWithValue(store),
          marketApiHttpClientProvider.overrideWithValue(mockHttp),
        ],
      );
      addTearDown(container.dispose);

      await container.read(marketEngagementProvider.notifier).reportInstall('plugin:demo-pkg');
      expect(sent, hasLength(1));
      expect(sent.single, contains('POST /api/market/v1/install'));
      expect(container.read(marketItemStatsProvider('plugin:demo-pkg')).downloads, 12);

      // Network failure -> swallowed silently without throwing.
      shouldFail = true;
      await container.read(marketEngagementProvider.notifier).reportInstall('plugin:demo-pkg');
      expect(sent, hasLength(2));

      // Disabled via anonymous stats preference -> zero requests sent.
      shouldFail = false;
      sent.clear();
      await container.read(usageStatsProvider.notifier).setEnabled(false);
      await container.read(marketEngagementProvider.notifier).reportInstall('plugin:demo-pkg');
      expect(sent, isEmpty);

      // Persisted opt-out respected even on a fresh container before UsageStatsController finishes _load().
      final fresh = ProviderContainer(
        overrides: [
          marketVoterIdentityStoreProvider.overrideWithValue(store),
          marketApiHttpClientProvider.overrideWithValue(mockHttp),
        ],
      );
      addTearDown(fresh.dispose);
      await fresh.read(marketEngagementProvider.notifier).reportInstall('plugin:demo-pkg');
      expect(sent, isEmpty);
    });

    test('syncMyEngagement pulls GET /api/market/v1/me and degrades silently offline', () async {
      final store = MemorySecretStore();
      var offline = false;
      final mockHttp = MockClient((request) async {
        if (offline) throw const SocketException('offline');
        expect(request.method, 'GET');
        expect(request.url.path, '/api/market/v1/me');
        return http.Response(
          jsonEncode({
            'likes': ['plugin:@dsh-go/media', 'workshop:pet/deepy-whale'],
            'reactions': {
              'plugin:@dsh-go/media': ['useful', 'adapted', 'extra-ignored'],
            },
          }),
          200,
        );
      });

      final container = ProviderContainer(
        overrides: [
          marketVoterIdentityStoreProvider.overrideWithValue(store),
          marketApiHttpClientProvider.overrideWithValue(mockHttp),
        ],
      );
      addTearDown(container.dispose);

      expect(await container.read(marketEngagementProvider.notifier).syncMyEngagement(), isTrue);
      final state = container.read(marketEngagementProvider);
      expect(state.isLiked('plugin:@dsh-go/media'), isTrue);
      expect(state.isLiked('workshop:pet/deepy-whale'), isTrue);
      expect(state.reactionsFor('plugin:@dsh-go/media'), ['useful', 'adapted']);

      offline = true;
      expect(await container.read(marketEngagementProvider.notifier).syncMyEngagement(), isFalse);
    });
  });

  group('sortByEngagement', () {
    final items = <({String id, ItemEngagementStats? stats, DateTime? date})>[
      (
        id: 'alpha',
        stats: const ItemEngagementStats(downloads: 100, likes: 10, recentScore: 50),
        date: DateTime.utc(2026, 5, 1),
      ),
      (
        id: 'beta',
        stats: const ItemEngagementStats(downloads: 300, likes: 20, recentScore: 50),
        date: null,
      ),
      (
        id: 'gamma',
        stats: const ItemEngagementStats(downloads: 50, likes: 80, recentScore: 120),
        date: DateTime.utc(2026, 11, 20),
      ),
      (
        id: 'delta',
        stats: const ItemEngagementStats(downloads: 200, likes: 10, recentScore: 50),
        date: DateTime.utc(2026, 8, 15),
      ),
      (
        id: 'epsilon',
        stats: const ItemEngagementStats(downloads: 100, likes: 10, recentScore: 50),
        date: DateTime.utc(2026, 1, 10),
      ),
    ];

    List<String> ids(MarketSort sort) => sortByEngagement(
      items,
      sort,
      statsOf: (x) => x.stats,
      dateOf: (x) => x.date,
    ).map((x) => x.id).toList();

    test('defaultOrder keeps original order', () {
      expect(ids(MarketSort.defaultOrder), ['alpha', 'beta', 'gamma', 'delta', 'epsilon']);
    });

    test('trending orders by recentScore -> likes -> downloads -> original order', () {
      expect(ids(MarketSort.trending), ['gamma', 'beta', 'delta', 'alpha', 'epsilon']);
    });

    test('downloads orders by downloads desc with stable tie-breaking', () {
      expect(ids(MarketSort.downloads), ['beta', 'delta', 'alpha', 'epsilon', 'gamma']);
    });

    test('likes orders by likes desc with stable tie-breaking', () {
      expect(ids(MarketSort.likes), ['gamma', 'beta', 'alpha', 'delta', 'epsilon']);
    });

    test('newest orders by dateOf desc and puts missing dates last', () {
      expect(ids(MarketSort.newest), ['gamma', 'delta', 'alpha', 'epsilon', 'beta']);
    });
  });

  group('PluginInstallsController install telemetry hook', () {
    late FakePluginCarrier carrier;
    late DshClient client;

    setUp(() {
      carrier = FakePluginCarrier();
      client = DshClient.withCarrier(carrier);
      carrier.handlers['pluginManager/listBundles'] = (_) => sampleBundles;
      carrier.handlers['pluginManager/removeBundle'] = (args) => {
        'stage': 'remove',
        'target': args['name']! as String,
        'changed': true,
        'application': 'applied',
      };
      carrier.handlers['pluginManager/installBundle'] = (args) =>
          installResult(target: (args['spec']! as String).split('@').first);
    });
    tearDown(() => client.close());

    test('reports fresh installs only; skips replaceInstalled updates and localArchive installs', () async {
      final reported = <String>[];
      final mockHttp = MockClient((request) async {
        if (request.url.path == '/api/market/v1/install') {
          final body = jsonDecode(request.body) as Map<String, Object?>;
          reported.add(body['target']! as String);
          return http.Response(
            jsonEncode({'target': body['target'], 'downloads': 1, 'likes': 0, 'counted': true}),
            200,
          );
        }
        return http.Response('{}', 200);
      });

      final container = ProviderContainer(
        overrides: pluginOverrides(fakeHost(client), marketApiHttp: mockHttp),
      );
      addTearDown(container.dispose);

      // Fresh install -> reported.
      final freshJob = await container.read(pluginInstallsProvider.notifier).install(
        const PluginInstallRequest(name: 'novel-writer', spec: 'novel-writer@1.0.2'),
      );
      expect(freshJob.phase, PluginInstallPhase.succeeded);
      await pumpEventQueue();
      expect(reported, ['plugin:novel-writer']);

      // Upgrade (replaceInstalled: true) -> NOT reported.
      final upgradeJob = await container.read(pluginInstallsProvider.notifier).install(
        const PluginInstallRequest(name: 'dsh-approval-gate', spec: 'dsh-approval-gate@0.4.0', replaceInstalled: true),
      );
      expect(upgradeJob.phase, PluginInstallPhase.succeeded);
      await pumpEventQueue();
      expect(reported, ['plugin:novel-writer']);

      // Local tarball (localArchive: true) -> NOT reported.
      final localJob = await container.read(pluginInstallsProvider.notifier).install(
        const PluginInstallRequest(name: 'local-only-pkg', spec: '/tmp/local.tgz', localArchive: true),
      );
      expect(localJob.phase, PluginInstallPhase.succeeded);
      await pumpEventQueue();
      expect(reported, ['plugin:novel-writer']);
    });
  });
}
