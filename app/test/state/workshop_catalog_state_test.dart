import 'dart:async';

import 'package:dsh_app/state/market_stats.dart';
import 'package:dsh_app/state/workshop_catalog_state.dart';
import 'package:dsh_app/workshop/workshop_client.dart';
import 'package:dsh_app/workshop/workshop_models.dart';
import 'package:flutter_test/flutter_test.dart';

import 'workshop_state_support.dart';

void main() {
  test('cached metadata is visible while receipt projection is waiting', () async {
    final packages = StatePackages();
    final entered = Completer<void>(), release = Completer<void>();
    packages.list = () async {
      if (!entered.isCompleted) entered.complete();
      await release.future;
      return [];
    };
    final client = StateClient()..cached = stateSnapshot(stale: true);
    final container = stateContainer(packages: packages,
      sources: [StateSource(client, StateRepository(client, packages))]);
    final pending = container.read(workshopCatalogProvider.notifier).ready;
    final settled = stateSettled(pending);
    try {
      await stateSignal(entered, pending);
      final state = container.read(workshopCatalogProvider);
      expect(state.snapshot!.stale, isTrue);
      expect(state.items.single.entry.metadata.identity, 'pet/cat');
      expect(state.localStateKnown, isFalse);
      expect(state.loading, isFalse);
      expect(state.refreshing, isTrue);
      release.complete();
      await pending;
      expect(container.read(workshopCatalogProvider).localStateKnown, isTrue);
    } finally {
      if (!release.isCompleted) release.complete();
      await settled;
      container.dispose();
    }
  });

  test('publishes cached item states before the network settles', () async {
    final packages = StatePackages()..rows = [stateInstalled()];
    final client = StateClient()..cached = stateSnapshot(stale: true);
    final repository = StateRepository(client, packages);
    final networkEntered = Completer<void>();
    final network = Completer<WorkshopCatalogSnapshot>();
    client.readNetwork = (_) {
      networkEntered.complete();
      return network.future;
    };
    final container = stateContainer(packages: packages, sources: [StateSource(client, repository)]);
    final controller = container.read(workshopCatalogProvider.notifier);
    final pending = controller.ready, settled = stateSettled(controller.ready);
    try {
      await stateSignal(networkEntered, pending);
      final cached = container.read(workshopCatalogProvider);
      expect(cached.snapshot!.stale, isTrue);
      expect(cached.refreshing, isTrue);
      expect(cached.localStateKnown, isTrue);
      expect(cached.items.single.updateAvailable, isTrue);
      expect(client.events, ['cache', 'network']);
      network.complete(stateSnapshot(entries: [stateEntry(version: '3.0.0')]));
      await pending;
      expect(container.read(workshopCatalogProvider).items.single.entry.metadata.version, '3.0.0');
      expect(container.read(workshopCatalogProvider).refreshing, isFalse);
    } finally {
      if (!network.isCompleted) network.complete(stateSnapshot());
      await settled;
      container.dispose();
    }
  });

  test('offline without a usable copy exposes stable error and cache issue', () async {
    final packages = StatePackages();
    final client = StateClient()..issue = 'workshop_cache_storage'
      ..readNetwork = (_) async => throw const WorkshopException('workshop_network');
    final container = stateContainer(packages: packages,
      sources: [StateSource(client, StateRepository(client, packages))]);
    try {
      await container.read(workshopCatalogProvider.notifier).ready;
      final state = container.read(workshopCatalogProvider);
      expect(state.items, isEmpty);
      expect(state.snapshot, isNull);
      expect(state.refreshError, 'workshop_network');
      expect(state.cacheIssue, 'workshop_cache_storage');
      expect(state.loading, isFalse);
    } finally { container.dispose(); }
  });

  test('explicit refresh retries a failed client factory without an automatic loop', () async {
    final packages = StatePackages(), client = StateClient();
    var attempts = 0;
    final container = stateContainer(packages: packages,
      sources: [StateSource(client, StateRepository(client, packages))],
      loadClient: (source) async {
        attempts++;
        if (attempts == 1) throw const WorkshopException('workshop_storage');
        return source.client;
      });
    try {
      final controller = container.read(workshopCatalogProvider.notifier);
      await controller.ready;
      expect(container.read(workshopCatalogProvider).refreshError, 'workshop_storage');
      expect(attempts, 1);
      expect(client.networkReads, 0);
      await controller.refresh();
      expect(attempts, 2);
      expect(container.read(workshopCatalogProvider).refreshError, isNull);
      expect(container.read(workshopCatalogProvider).items, hasLength(1));
      expect(client.networkReads, 1);
    } finally { container.dispose(); }
  });

  test('a refresh failure keeps the previous catalog and item projection', () async {
    final packages = StatePackages()..rows = [stateInstalled()];
    final client = StateClient();
    final container = stateContainer(packages: packages,
      sources: [StateSource(client, StateRepository(client, packages))]);
    try {
      final controller = container.read(workshopCatalogProvider.notifier);
      await controller.ready;
      final before = container.read(workshopCatalogProvider);
      client.readNetwork = (_) async => throw const WorkshopException('workshop_timeout');
      await controller.refresh();
      final after = container.read(workshopCatalogProvider);
      expect(after.snapshot, same(before.snapshot));
      expect(after.items.single, same(before.items.single));
      expect(after.refreshError, 'workshop_timeout');
      expect(after.refreshing, isFalse);
    } finally { container.dispose(); }
  });

  test('kind and name or author filtering share the unfiltered detail state', () async {
    final packages = StatePackages();
    final client = StateClient()..network = stateSnapshot(companion: false, entries: [
      stateEntry(author: 'Alice', en: 'Golden Cat'),
      stateEntry(kind: 'companion', id: 'model', zh: '角色', en: 'Model', author: 'Bob'),
      stateEntry(id: 'new-app', minApp: '9.0.0'),
      stateEntry(kind: 'future', id: 'unknown'),
      stateEntry(id: 'withdrawn', blocked: ['2.0.0']),
    ]);
    final container = stateContainer(packages: packages,
      sources: [StateSource(client, StateRepository(client, packages))]);
    try {
      final controller = container.read(workshopCatalogProvider.notifier);
      await controller.ready;
      final original = container.read(workshopCatalogProvider).items.first;
      controller.setQuery(' ALICE ');
      expect(container.read(workshopCatalogProvider).visibleItems, [original]);
      controller.setQuery('小猫');
      expect(container.read(workshopCatalogProvider).visibleItems, contains(original));
      controller.setQuery('golden');
      expect(container.read(workshopCatalogProvider).visibleItems, [original]);
      controller.setKind(WorkshopKindFilter.companion);
      expect(container.read(workshopCatalogProvider).visibleItems, isEmpty);
      controller.setQuery('');
      expect(container.read(workshopCatalogProvider).visibleItems.single.entry.metadata.kind, 'companion');
      expect(container.read(workshopItemProvider('pet/cat')), same(original));
      expect(container.read(workshopItemProvider('companion/model'))!.unavailable, 'workshop_companion_disabled');
      expect(container.read(workshopItemProvider('pet/new-app'))!.unavailable, 'workshop_min_app');
      expect(container.read(workshopItemProvider('future/unknown'))!.unavailable, 'workshop_unsupported_kind');
      expect(container.read(workshopItemProvider('pet/withdrawn'))!.unavailable, 'workshop_version_withdrawn');
      expect(container.read(workshopItemProvider('pet/absent')), isNull);
    } finally { container.dispose(); }
  });

  test('local projection failure keeps public metadata and marks installation unknown', () async {
    final packages = StatePackages()..list = () async => throw const WorkshopException('workshop_storage');
    final client = StateClient();
    final container = stateContainer(packages: packages,
      sources: [StateSource(client, StateRepository(client, packages))]);
    try {
      final controller = container.read(workshopCatalogProvider.notifier);
      await controller.ready;
      expect(container.read(workshopCatalogProvider).items.single.entry.metadata.identity, 'pet/cat');
      expect(container.read(workshopCatalogProvider).localStateKnown, isFalse);
      expect(container.read(workshopCatalogProvider).localError, 'workshop_storage');
      packages.list = null;
      packages.rows = [stateInstalled()];
      await controller.reloadLocal();
      expect(container.read(workshopCatalogProvider).localStateKnown, isTrue);
      expect(container.read(workshopCatalogProvider).localError, isNull);
      expect(container.read(workshopCatalogProvider).items.single.updateAvailable, isTrue);
      expect(client.networkReads, 1);
    } finally { container.dispose(); }
  });

  test('old-origin completion cannot overwrite the new catalog', () async {
    final packages = StatePackages();
    final oldClient = StateClient(), newClient = StateClient(origin: otherStateOrigin);
    final entered = Completer<void>(), oldResult = Completer<WorkshopCatalogSnapshot>();
    oldClient.readNetwork = (_) { entered.complete(); return oldResult.future; };
    newClient.network = stateSnapshot(entries: [stateEntry(id: 'new-origin')]);
    final container = stateContainer(packages: packages, sources: [
      StateSource(oldClient, StateRepository(oldClient, packages)),
      StateSource(newClient, StateRepository(newClient, packages)),
    ]);
    final oldPending = container.read(workshopCatalogProvider.notifier).ready;
    final oldSettled = stateSettled(oldPending);
    try {
      await stateSignal(entered, oldPending);
      container.read(stateSourceIndexProvider.notifier).select(1);
      // Do not read the new catalog first: the old completion itself must
      // flush the pending dependency change before checking its generation.
      oldResult.complete(stateSnapshot(entries: [stateEntry(id: 'late-old')]));
      await oldPending;
      await container.read(workshopCatalogProvider.notifier).ready;
      final state = container.read(workshopCatalogProvider);
      expect(state.origin, otherStateOrigin);
      expect(state.items.single.entry.metadata.id, 'new-origin');
    } finally {
      if (!oldResult.isCompleted) oldResult.complete(stateSnapshot());
      await oldSettled;
      container.dispose();
    }
  });

  test('overlapping refresh requests share one network operation', () async {
    final packages = StatePackages(), client = StateClient();
    final container = stateContainer(packages: packages,
      sources: [StateSource(client, StateRepository(client, packages))]);
    final gate = Completer<WorkshopCatalogSnapshot>();
    Future<void>? one, two;
    try {
      final controller = container.read(workshopCatalogProvider.notifier);
      await controller.ready;
      client.readNetwork = (_) => gate.future;
      one = controller.refresh();
      two = controller.refresh();
      final settled = [stateSettled(one), stateSettled(two)];
      gate.complete(stateSnapshot());
      await Future.wait([one, two]);
      await Future.wait(settled);
      expect(client.networkReads, 2, reason: 'one initial request and one shared refresh');
    } finally {
      if (!gate.isCompleted) gate.complete(stateSnapshot());
      if (one != null) await stateSettled(one);
      if (two != null) await stateSettled(two);
      container.dispose();
    }
  });

  test('category/tag filtering, kind switch resets, and expanded search over tags/description/category/id', () async {
    WorkshopEntry richEntry({
      required String kind,
      required String id,
      required String zh,
      required String en,
      required String author,
      String? category,
      String description = '',
      List<String> tags = const [],
      int size = 4,
      String? publishedAt,
      String? updatedAt,
    }) {
      final hash = 'a' * 64;
      return WorkshopEntry.fromJson({
        'kind': kind,
        'id': id,
        'version': '1.0.0',
        'minApp': '1.0.0',
        'title': {'zh': zh, 'en': en},
        'author': author,
        'license': 'CC0-1.0',
        'source': 'https://source.example/$id',
        'sha256': hash,
        'size': size,
        'category': ?category,
        if (description.isNotEmpty) 'description': description,
        if (tags.isNotEmpty) 'tags': tags,
        'url': '/market/workshop/$kind/$id/1.0.0/$hash.zip',
        'blockedVersions': <String>[],
        'publishedAt': ?publishedAt,
        'updatedAt': ?updatedAt,
      });
    }

    final cat = richEntry(
      kind: 'pet',
      id: 'pixel-neko',
      zh: '小橘猫',
      en: 'Orange Neko',
      author: 'Alice',
      category: 'animal',
      description: '一只会打呼噜的橘猫',
      tags: ['治愈', '猫'],
    );
    final theme = richEntry(
      kind: 'theme',
      id: 'cobalt-codex',
      zh: '钴蓝手稿',
      en: 'Cobalt Codex',
      author: 'Bob',
      category: 'minimal',
      description: 'Paper ink serif layout for long reading',
      tags: ['纸墨', '衬线'],
    );
    final companion = richEntry(
      kind: 'companion',
      id: 'starlight-live2d',
      zh: '星野',
      en: 'Starlight',
      author: 'Carol',
      category: 'fandom',
      description: '星际旅行伙伴',
      tags: ['治愈', 'Live2D'],
    );

    final packages = StatePackages();
    final client = StateClient()..network = stateSnapshot(entries: [cat, theme, companion]);
    final container = stateContainer(packages: packages, sources: [StateSource(client, StateRepository(client, packages))]);
    try {
      final controller = container.read(workshopCatalogProvider.notifier);
      await controller.ready;

      // Search hits tags, description, id, and localized category names.
      controller.setQuery('纸墨');
      expect(container.read(workshopCatalogProvider).visibleItems.map((e) => e.entry.metadata.id), ['cobalt-codex']);
      controller.setQuery('打呼噜');
      expect(container.read(workshopCatalogProvider).visibleItems.map((e) => e.entry.metadata.id), ['pixel-neko']);
      controller.setQuery('starlight-live2d');
      expect(container.read(workshopCatalogProvider).visibleItems.map((e) => e.entry.metadata.id), ['starlight-live2d']);
      controller.setQuery('极简');
      expect(container.read(workshopCatalogProvider).visibleItems.map((e) => e.entry.metadata.id), ['cobalt-codex']);
      controller.setQuery('Animals');
      expect(container.read(workshopCatalogProvider).visibleItems.map((e) => e.entry.metadata.id), ['pixel-neko']);

      // Category & tag filtering + resetting mismatched category/tag on kind switch.
      controller.resetFilters();
      controller.setKind(WorkshopKindFilter.pet);
      controller.setCategory('animal');
      controller.setTag('猫');
      expect(container.read(workshopCatalogProvider).visibleItems.map((e) => e.entry.metadata.id), ['pixel-neko']);

      controller.setKind(WorkshopKindFilter.theme);
      final afterSwitch = container.read(workshopCatalogProvider);
      expect(afterSwitch.category, isNull, reason: 'animal category is invalid for theme');
      expect(afterSwitch.tag, isNull, reason: 'no theme carries tag 猫');
      expect(afterSwitch.visibleItems.map((e) => e.entry.metadata.id), ['cobalt-codex']);

      // Detail-sheet tag tap clears narrower filters and filters globally by tag.
      controller.selectTagFromDetail('治愈');
      final byTag = container.read(workshopCatalogProvider);
      expect(byTag.kind, WorkshopKindFilter.all);
      expect(byTag.tag, '治愈');
      expect(byTag.visibleItems.map((e) => e.entry.metadata.id).toList(), ['pixel-neko', 'starlight-live2d']);
    } finally {
      container.dispose();
    }
  });

  test('all 4 engagement sorts include largeEntries (>20 MiB) without sinking them to the bottom', () async {
    final hash = 'b' * 64;
    Map<String, Object?> makeJson({
      required String kind,
      required String id,
      required int size,
      required String publishedAt,
      String updatedAt = '2026-12-10T12:00:00.000Z',
    }) => {
      'kind': kind,
      'id': id,
      'version': '1.0.0',
      'minApp': '1.0.0',
      'title': {'zh': id, 'en': id},
      'author': 'Author',
      'license': 'CC0-1.0',
      'source': 'https://source.example/$id',
      'sha256': hash,
      'size': size,
      'url': '/market/workshop/$kind/$id/1.0.0/$hash.zip',
      'blockedVersions': <String>[],
      'publishedAt': publishedAt,
      // Simulate bulk patch-meta backfill bumping updatedAt to the same timestamp.
      'updatedAt': updatedAt,
    };

    final catalogJson = {
      'schema': 1,
      'generatedAt': '2026-12-10T00:00:00.000Z',
      'features': {'uploads': true, 'companion': true},
      'entries': [
        makeJson(kind: 'pet', id: 'small-alpha', size: 1024, publishedAt: '2026-12-01T00:00:00.000Z'),
        makeJson(kind: 'theme', id: 'small-beta', size: 2048, publishedAt: '2026-12-05T00:00:00.000Z'),
      ],
      'largeEntries': [
        makeJson(kind: 'companion', id: 'big-star', size: 32 * 1024 * 1024, publishedAt: '2026-12-09T00:00:00.000Z'),
      ],
      'withdrawn': <Object?>[],
    };
    final snapshot = WorkshopCatalogSnapshot(
      catalog: WorkshopCatalog.fromJson(catalogJson),
      fetchedAt: DateTime.utc(2026, 12, 10),
      stale: false,
    );
    final stats = MarketStatsSnapshot(
      generatedAt: DateTime.utc(2026, 12, 10),
      workshop: const {
        'pet/small-alpha': ItemEngagementStats(downloads: 500, likes: 10, recentScore: 20),
        'theme/small-beta': ItemEngagementStats(downloads: 100, likes: 80, recentScore: 50),
        'companion/big-star': ItemEngagementStats(downloads: 300, likes: 120, recentScore: 200),
      },
    );

    final packages = StatePackages();
    final client = StateClient()..network = snapshot;
    final container = stateContainer(
      packages: packages,
      sources: [StateSource(client, StateRepository(client, packages))],
      extraOverrides: [marketStatsProvider.overrideWith((ref) async => stats)],
    );
    try {
      final controller = container.read(workshopCatalogProvider.notifier);
      await controller.ready;
      await container.read(marketStatsProvider.future);

      // Default order already interleaves companion/big-star before pet/small-alpha (not sunk to bottom!).
      expect(
        container.read(workshopVisibleItemsProvider).map((e) => e.entry.metadata.id).toList(),
        ['big-star', 'small-alpha', 'small-beta'],
      );

      controller.setSort(MarketSort.trending);
      expect(
        container.read(workshopVisibleItemsProvider).map((e) => e.entry.metadata.id).toList(),
        ['big-star', 'small-beta', 'small-alpha'],
      );

      controller.setSort(MarketSort.downloads);
      expect(
        container.read(workshopVisibleItemsProvider).map((e) => e.entry.metadata.id).toList(),
        ['small-alpha', 'big-star', 'small-beta'],
      );

      controller.setSort(MarketSort.likes);
      expect(
        container.read(workshopVisibleItemsProvider).map((e) => e.entry.metadata.id).toList(),
        ['big-star', 'small-beta', 'small-alpha'],
      );

      controller.setSort(MarketSort.newest);
      expect(
        container.read(workshopVisibleItemsProvider).map((e) => e.entry.metadata.id).toList(),
        ['big-star', 'small-beta', 'small-alpha'],
      );
    } finally {
      container.dispose();
    }
  });
}
