import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../l10n/l10n.dart';
import '../workshop/workshop_client.dart';
import '../workshop/workshop_models.dart';
import '../workshop/workshop_repository.dart';
import 'market_stats.dart';
import 'workshop_dependencies.dart';

enum WorkshopKindFilter { all, pet, companion, theme }

const _unchanged = Object();

const _allCategoryOrder = <String>[
  'ai',
  'game',
  'animal',
  'anime',
  'dsh',
  'minimal',
  'glass',
  'retro',
  'fandom',
  'original',
  'other',
];

final _zhCategoryL10n = lookupL10n(AppLocale.zhCN);
final _enCategoryL10n = lookupL10n(AppLocale.en);

/// Localized label for a controlled Workshop category ID.
String workshopCategoryLabelForL10n(L10n l10n, String category) => switch (category) {
  'ai' => l10n.workshopCategoryAi,
  'game' => l10n.workshopCategoryGame,
  'animal' => l10n.workshopCategoryAnimal,
  'anime' => l10n.workshopCategoryAnime,
  'dsh' => l10n.workshopCategoryDsh,
  'fandom' => l10n.workshopCategoryFandom,
  'minimal' => l10n.workshopCategoryMinimal,
  'glass' => l10n.workshopCategoryGlass,
  'retro' => l10n.workshopCategoryRetro,
  'original' => l10n.workshopCategoryOriginal,
  'other' => l10n.workshopCategoryOther,
  _ => category,
};

class WorkshopCatalogState {
  WorkshopCatalogState({this.origin, this.snapshot, List<WorkshopItemState> items = const [],
    this.loading = false, this.refreshing = false, this.localStateKnown = false,
    this.refreshError, this.localError, this.cacheIssue,
    this.kind = WorkshopKindFilter.all, this.category, this.tag,
    this.sort = MarketSort.defaultOrder, this.query = ''}) : items = List.unmodifiable(items);

  final Uri? origin;
  final WorkshopCatalogSnapshot? snapshot;
  final List<WorkshopItemState> items;
  final bool loading, refreshing, localStateKnown;
  final String? refreshError, localError, cacheIssue;
  final WorkshopKindFilter kind;
  final String? category;
  final String? tag;
  final MarketSort sort;
  final String query;

  bool get hasActiveFilters =>
      kind != WorkshopKindFilter.all ||
      category != null ||
      (tag != null && tag!.trim().isNotEmpty) ||
      sort != MarketSort.defaultOrder ||
      query.trim().isNotEmpty;

  /// Categories available in the current kind scope, in canonical order.
  List<String> get availableCategories {
    final scoped = kind == WorkshopKindFilter.all
        ? items
        : items.where((item) => item.entry.metadata.kind == kind.name);
    final present = <String>{
      for (final item in scoped) ?item.entry.metadata.category,
      ?category,
    };
    if (present.isEmpty) return const [];
    final preferred = kind == WorkshopKindFilter.all
        ? _allCategoryOrder
        : (workshopCategoriesByKind[kind.name] ?? _allCategoryOrder);
    final ordered = <String>[
      for (final c in preferred)
        if (present.contains(c)) c,
    ];
    final extras = present.difference(ordered.toSet()).toList()..sort();
    return List.unmodifiable([...ordered, ...extras]);
  }

  /// Most frequent tags in the current kind/category scope.
  List<String> popularTags({int limit = 12}) {
    final counts = <String, int>{};
    final display = <String, String>{};
    for (final item in items) {
      final m = item.entry.metadata;
      if (kind != WorkshopKindFilter.all && m.kind != kind.name) continue;
      if (category != null && m.category != category) continue;
      for (final raw in m.tags) {
        final trimmed = raw.trim();
        if (trimmed.isEmpty) continue;
        final key = trimmed.toLowerCase();
        counts[key] = (counts[key] ?? 0) + 1;
        display.putIfAbsent(key, () => trimmed);
      }
    }
    final keys = counts.keys.toList()
      ..sort((a, b) {
        final byCount = counts[b]!.compareTo(counts[a]!);
        return byCount != 0 ? byCount : display[a]!.compareTo(display[b]!);
      });
    final top = [for (final key in keys.take(limit)) display[key]!];
    if (tag case final selected? when selected.trim().isNotEmpty) {
      final selKey = selected.trim().toLowerCase();
      if (!top.any((t) => t.toLowerCase() == selKey)) {
        top.insert(0, selected.trim());
      }
    }
    return List.unmodifiable(top);
  }

  bool _matches(WorkshopItemState item, {required String search, required String? activeTag}) {
    final metadata = item.entry.metadata;
    if (kind != WorkshopKindFilter.all && metadata.kind != kind.name) return false;
    if (category != null && metadata.category != category) return false;
    if (activeTag != null && activeTag.isNotEmpty && !metadata.tags.any((t) => t.toLowerCase() == activeTag)) {
      return false;
    }
    if (search.isEmpty) return true;
    if (metadata.id.toLowerCase().contains(search)) return true;
    if (metadata.identity.toLowerCase().contains(search)) return true;
    if (metadata.author.toLowerCase().contains(search)) return true;
    if (metadata.description.toLowerCase().contains(search)) return true;
    if (metadata.title.values.any((title) => title.toLowerCase().contains(search))) return true;
    if (metadata.tags.any((t) => t.toLowerCase().contains(search))) return true;
    if (metadata.category case final cat?) {
      if (cat.toLowerCase().contains(search)) return true;
      if (workshopCategoryLabelForL10n(appL10n, cat).toLowerCase().contains(search)) return true;
      if (workshopCategoryLabelForL10n(_zhCategoryL10n, cat).toLowerCase().contains(search)) return true;
      if (workshopCategoryLabelForL10n(_enCategoryL10n, cat).toLowerCase().contains(search)) return true;
    }
    return false;
  }

  /// Filters and sorts all catalog items (including >20 MiB large entries)
  /// using optional engagement stats and local optimistic overrides.
  List<WorkshopItemState> filteredItems({
    MarketStatsSnapshot? stats,
    MarketEngagementState? engagement,
  }) {
    final search = query.trim().toLowerCase();
    final activeTag = tag?.trim().toLowerCase();
    final matched = [
      for (final item in items)
        if (_matches(item, search: search, activeTag: activeTag)) item,
    ];
    if (sort == MarketSort.defaultOrder) return List.unmodifiable(matched);
    final sorted = sortByEngagement<WorkshopItemState>(
      matched,
      sort,
      statsOf: (item) {
        final target = workshopStatsTarget(item.entry.metadata.kind, item.entry.metadata.id);
        final base = stats?.statsForTarget(target);
        if (engagement != null) {
          return engagement.resolve(target, base, snapshotGeneratedAt: stats?.generatedAt);
        }
        return base;
      },
      dateOf: (item) => item.entry.effectiveUpdatedAt,
    );
    return List.unmodifiable(sorted);
  }

  List<WorkshopItemState> get visibleItems => filteredItems();

  WorkshopCatalogState copyWith({Uri? origin, WorkshopCatalogSnapshot? snapshot,
    List<WorkshopItemState>? items, bool? loading, bool? refreshing, bool? localStateKnown,
    Object? refreshError = _unchanged, Object? localError = _unchanged,
    Object? cacheIssue = _unchanged, WorkshopKindFilter? kind,
    Object? category = _unchanged, Object? tag = _unchanged,
    MarketSort? sort, String? query}) => WorkshopCatalogState(
      origin: origin ?? this.origin, snapshot: snapshot ?? this.snapshot, items: items ?? this.items,
      loading: loading ?? this.loading, refreshing: refreshing ?? this.refreshing,
      localStateKnown: localStateKnown ?? this.localStateKnown,
      refreshError: identical(refreshError, _unchanged) ? this.refreshError : refreshError as String?,
      localError: identical(localError, _unchanged) ? this.localError : localError as String?,
      cacheIssue: identical(cacheIssue, _unchanged) ? this.cacheIssue : cacheIssue as String?,
      kind: kind ?? this.kind,
      category: identical(category, _unchanged) ? this.category : category as String?,
      tag: identical(tag, _unchanged) ? this.tag : tag as String?,
      sort: sort ?? this.sort,
      query: query ?? this.query,
    );
}

final workshopCatalogProvider = NotifierProvider<WorkshopCatalogController, WorkshopCatalogState>(
  WorkshopCatalogController.new,
);

/// Filtered and engagement-sorted view of the public Workshop catalog.
final workshopVisibleItemsProvider = Provider<List<WorkshopItemState>>((ref) {
  final catalog = ref.watch(workshopCatalogProvider);
  final stats = ref.watch(marketStatsProvider).value;
  final engagement = ref.watch(marketEngagementProvider);
  return catalog.filteredItems(stats: stats, engagement: engagement);
});

/// Details and the filtered browser share the repository's one item projection.
/// Read [workshopCatalogProvider] as well to distinguish unknown local state.
final workshopItemProvider = Provider.family<WorkshopItemState?, String>((ref, identity) {
  return ref.watch(workshopCatalogProvider).items
    .where((item) => item.entry.metadata.identity == identity).firstOrNull;
});

class WorkshopCatalogController extends Notifier<WorkshopCatalogState> {
  int _generation = 0;
  Future<void>? _refreshing;
  Future<void>? _localRefresh;
  late Future<WorkshopClient> _client;
  late Future<WorkshopRepository> _repository;
  late String _appVersion;
  late Future<void> _ready;

  Future<void> get ready {
    final _ = state;
    return _ready;
  }

  @override
  WorkshopCatalogState build() {
    _client = ref.watch(workshopClientProvider.future);
    _repository = ref.watch(workshopRepositoryProvider.future);
    _appVersion = ref.watch(workshopAppVersionProvider);
    // A missing deployment can fail the repository before cache lookup awaits
    // it. Observe that Future now; its error is still reported by the operation.
    unawaited(_repository.then<void>((_) {}, onError: (Object error, StackTrace stack) {}));
    unawaited(_client.then<void>((_) {}, onError: (Object error, StackTrace stack) {}));
    final generation = ++_generation;
    ref.onDispose(() => _generation++);
    _localRefresh = null;
    _ready = Future<void>.microtask(() => _load(generation, cachedFirst: true));
    _refreshing = _ready;
    unawaited(_ready.whenComplete(() {
      if (_current(generation)) _refreshing = null;
    }));
    return WorkshopCatalogState(loading: true, refreshing: true);
  }

  bool _current(int generation) {
    if (!ref.mounted) return false;
    // Notifier.state flushes invalidated dependencies before this generation
    // comparison. A mounted Ref alone does not force a pending rebuild.
    final _ = state;
    return ref.mounted && generation == _generation;
  }

  void setKind(WorkshopKindFilter kind) {
    var nextCategory = state.category;
    if (nextCategory != null && kind != WorkshopKindFilter.all) {
      final allowed = workshopCategoryValid(kind.name, nextCategory);
      final hasMatch = state.items.isEmpty ||
          state.items.any((i) => i.entry.metadata.kind == kind.name && i.entry.metadata.category == nextCategory);
      if (!allowed || !hasMatch) {
        nextCategory = null;
      }
    }
    var nextTag = state.tag;
    if (nextTag != null && state.items.isNotEmpty) {
      final needle = nextTag.trim().toLowerCase();
      final stillMatches = state.items.any((item) {
        final m = item.entry.metadata;
        if (kind != WorkshopKindFilter.all && m.kind != kind.name) return false;
        if (nextCategory != null && m.category != nextCategory) return false;
        return m.tags.any((t) => t.toLowerCase() == needle);
      });
      if (!stillMatches) nextTag = null;
    }
    state = state.copyWith(kind: kind, category: nextCategory, tag: nextTag);
  }

  void setCategory(String? category) {
    final next = category == null || category.trim().isEmpty ? null : category.trim();
    state = state.copyWith(category: next);
  }

  void setTag(String? tag) {
    final trimmed = tag?.trim();
    final next = trimmed == null || trimmed.isEmpty ? null : trimmed;
    state = state.copyWith(tag: next);
  }

  /// Applies a tag tapped inside an item detail sheet, clearing narrower search
  /// or category filters so every matching item across the catalog appears.
  void selectTagFromDetail(String tag) {
    final trimmed = tag.trim();
    if (trimmed.isEmpty) return;
    state = state.copyWith(kind: WorkshopKindFilter.all, category: null, tag: trimmed, query: '');
  }

  void setSort(MarketSort sort) => state = state.copyWith(sort: sort);
  void setQuery(String query) => state = state.copyWith(query: query);

  void resetFilters() => state = state.copyWith(
    kind: WorkshopKindFilter.all,
    category: null,
    tag: null,
    sort: MarketSort.defaultOrder,
    query: '',
  );

  Future<void> refresh() {
    if (!ref.mounted) return Future.value();
    final _ = state;
    if (_refreshing case final running?) return running;
    retryWorkshopDependencies(ref, includeLocal: true);
    final current = state;
    // Retrying a failed factory may have rebuilt this controller; its initial
    // load already owns the replacement dependency Futures.
    if (_refreshing case final running?) return running;
    final generation = _generation;
    state = current.copyWith(refreshing: true, refreshError: null);
    final run = _load(generation, cachedFirst: false);
    _refreshing = run;
    return run.whenComplete(() {
      if (_current(generation) && identical(_refreshing, run)) _refreshing = null;
    });
  }

  Future<void> _load(int generation, {required bool cachedFirst}) async {
    // Capture dependencies before the first await: a source change can rebuild
    // this notifier while an old request is still completing.
    final clientFuture = _client, repositoryFuture = _repository;
    final appVersion = _appVersion;
    try {
      final client = await clientFuture;
      if (!_current(generation)) return;
      state = state.copyWith(origin: client.origin);
      if (cachedFirst) {
        final cached = await client.cachedCatalog();
        if (!_current(generation)) return;
        state = state.copyWith(cacheIssue: client.cacheIssue);
        if (cached != null) {
          await _accept(generation, client.origin, cached, repositoryFuture, appVersion);
          if (!_current(generation)) return;
        }
      }
      final fresh = await client.catalog();
      if (!_current(generation)) return;
      await _accept(generation, client.origin, fresh, repositoryFuture, appVersion);
    } on Object catch (error) {
      if (_current(generation)) state = state.copyWith(refreshError: workshopLocalError(error).code);
    } finally {
      if (_current(generation)) state = state.copyWith(loading: false, refreshing: false);
    }
  }

  Future<void> _accept(int generation, Uri origin, WorkshopCatalogSnapshot snapshot,
    Future<WorkshopRepository> repositoryFuture, String appVersion) async {
    // A receipt read can be queued behind a current installer. Publish the
    // catalog immediately and label its local status unknown until projected.
    final publicItems = [for (final entry in snapshot.catalog.entries)
      WorkshopItemState(entry: entry, unavailable: snapshot.catalog.unavailable(entry, appVersion))];
    state = state.copyWith(origin: origin, snapshot: snapshot, items: publicItems, loading: false,
      localStateKnown: false, localError: null,
      refreshError: snapshot.refreshError?.code, cacheIssue: snapshot.cacheIssue);
    List<WorkshopItemState> items;
    String? localError;
    try {
      final repository = await repositoryFuture;
      if (!_current(generation)) return;
      if (repository.client.origin != origin) workshopInvalid('workshop_untrusted_origin');
      items = await repository.states(snapshot.catalog);
    } on Object catch (error) {
      localError = workshopLocalError(error).code;
      // Public availability is still useful. Null installed here means
      // unknown, as exposed by localStateKnown, not confirmed absent.
      items = publicItems;
    }
    if (!_current(generation)) return;
    state = state.copyWith(origin: origin, snapshot: snapshot, items: items, loading: false,
      localStateKnown: localError == null, localError: localError,
      refreshError: snapshot.refreshError?.code, cacheIssue: snapshot.cacheIssue);
  }

  /// Re-read receipts after a mutation without starting another HTTP refresh.
  Future<void> reloadLocal() {
    if (!ref.mounted) return Future.value();
    if (_localRefresh case final running?) return running;
    final generation = _generation;
    final run = _reloadLocal(generation);
    _localRefresh = run;
    return run.whenComplete(() {
      if (_current(generation) && identical(_localRefresh, run)) _localRefresh = null;
    });
  }

  Future<void> _reloadLocal(int generation) async {
    await _refreshing;
    if (!_current(generation)) return;
    final snapshot = state.snapshot;
    if (snapshot == null) return;
    try {
      final repository = await _repository;
      if (!_current(generation)) return;
      if (repository.client.origin != state.origin) workshopInvalid('workshop_untrusted_origin');
      final items = await repository.states(snapshot.catalog);
      if (_current(generation) && identical(state.snapshot, snapshot)) {
        state = state.copyWith(items: items, localStateKnown: true, localError: null);
      }
    } on Object catch (error) {
      if (_current(generation) && identical(state.snapshot, snapshot)) {
        state = state.copyWith(localStateKnown: false, localError: workshopLocalError(error).code);
      }
    }
  }
}
