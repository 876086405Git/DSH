import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../l10n/l10n.dart';
import '../../state/market_stats.dart';
import '../../state/plugins_state.dart';
import '../common/capsule_chip.dart';
import '../common/edge_fade.dart';
import '../common/list_page_row.dart';
import '../common/search_capsule.dart';
import '../common/segmented_pill.dart';
import '../features/feature_kit.dart';
import '../theme/app_icons.dart';
import '../theme/theme.dart';
import 'engagement_widgets.dart';
import 'market_widgets.dart';
import 'plugin_detail_sheet.dart';
import 'plugin_widgets.dart';
import 'plugins_screen.dart';

/// 「插件市场」: shared search, decoupled dual-view switch (「DSH Go 市场」 /
/// 「社区目录」), independent category & tag filters per view, and 提交插件.
class MarketSliver extends ConsumerStatefulWidget {
  const MarketSliver({super.key});

  @override
  ConsumerState<MarketSliver> createState() => _MarketSliverState();
}

class _MarketSliverState extends ConsumerState<MarketSliver> {
  late final TextEditingController _search = TextEditingController(text: ref.read(marketBrowseProvider).query);
  Timer? _debounce;

  @override
  void dispose() {
    _debounce?.cancel();
    _search.dispose();
    super.dispose();
  }

  void _onQuery(String text) {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 250), () {
      if (mounted) ref.read(marketBrowseProvider.notifier).setQuery(text);
    });
  }

  void _clear() {
    _debounce?.cancel();
    _search.clear();
    ref.read(marketBrowseProvider.notifier).setQuery('');
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final browse = ref.watch(marketBrowseProvider);
    final controller = ref.read(marketBrowseProvider.notifier);

    final searchField = Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 10),
      child: SearchCapsule(controller: _search, hint: l10n.pluginsSearch, onChanged: _onQuery, onClear: _clear),
    );

    final viewSwitch = Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
      child: SegmentedPill<MarketView>(
        height: 34,
        segments: [
          PillSegment(MarketView.official, l10n.marketViewOfficial),
          PillSegment(MarketView.community, l10n.marketViewCommunity),
        ],
        selected: browse.view,
        onChanged: controller.setView,
      ),
    );

    final body = browse.view == MarketView.official
        ? _officialSlivers(context, browse.filterFor(MarketView.official))
        : _communitySlivers(context, browse.filterFor(MarketView.community));

    return SliverMainAxisGroup(
      slivers: [
        SliverToBoxAdapter(child: searchField),
        SliverToBoxAdapter(child: viewSwitch),
        ...body,
      ],
    );
  }

  List<Widget> _officialSlivers(BuildContext context, MarketFilter filter) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final colors = DshColors.of(context);
    final locale = Localizations.localeOf(context).languageCode;
    final official = ref.watch(officialMarketProvider);
    final stats = ref.watch(marketStatsProvider).value;
    final engagement = ref.watch(marketEngagementProvider);
    final controller = ref.read(marketBrowseProvider.notifier);

    return official.when<List<Widget>>(
      skipLoadingOnRefresh: false,
      loading: () => [
        SliverToBoxAdapter(child: PluginsLoading(l10n.pluginsMarketLoading)),
        const SliverToBoxAdapter(child: _SubmitPlugin()),
      ],
      error: (error, _) => [
        SliverToBoxAdapter(
          child: PluginsErrorCard(
            title: l10n.marketSectionFailed,
            message: error is MarketFetchException ? error.message : l10n.pluginsMarketInvalid,
            onRetry: () => ref.invalidate(officialMarketProvider),
          ),
        ),
        const SliverToBoxAdapter(child: _SubmitPlugin()),
      ],
      data: (catalog) {
        if (catalog.entries.isEmpty) {
          return [
            SliverToBoxAdapter(
              child: EmptyView(
                icon: AppIcons.plugin,
                title: l10n.marketOfficialEmpty,
                padding: const EdgeInsets.fromLTRB(32, 32, 32, 8),
              ),
            ),
            const SliverToBoxAdapter(child: _SubmitPlugin()),
          ];
        }

        final scopedEntries = filterOfficialMarket(
          catalog,
          MarketFilter(scope: filter.scope),
        );
        final categories = marketCategoriesFor(catalog, scopedEntries, selected: filter.category);
        final categoryEntries = filter.category == null
            ? scopedEntries
            : scopedEntries.where((e) => e.plugin.category == filter.category);
        final tags = marketTagsFor(catalog, categoryEntries, selected: filter.tags);
        final results = filterOfficialMarket(catalog, filter, stats: stats, engagement: engagement);

        return [
          SliverToBoxAdapter(
            child: Row(
              children: [
                Expanded(
                  child: _ChipBar(
                    padding: const EdgeInsets.fromLTRB(16, 4, 8, 4),
                    children: [
                      for (final (scope, label) in [
                        (OfficialMarketScope.all, l10n.marketSectionAll),
                        (OfficialMarketScope.official, l10n.marketSectionOfficial),
                        (OfficialMarketScope.adapted, l10n.marketSectionAdapted),
                      ])
                        _FilterChip(
                          label: label,
                          selected: filter.scope == scope,
                          onSelected: () => controller.setScope(scope),
                        ),
                    ],
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.only(right: 16),
                  child: MarketSortBar(selected: filter.sort, onSelected: controller.setSort),
                ),
              ],
            ),
          ),
          if (categories.isNotEmpty)
            SliverToBoxAdapter(
              child: _ChipBar(
                children: [
                  _FilterChip(
                    label: l10n.marketAllCategories,
                    selected: filter.category == null,
                    onSelected: () => controller.setCategory(null),
                  ),
                  for (final c in categories)
                    _FilterChip(
                      label: c.title.resolve(locale),
                      selected: filter.category == c.id,
                      onSelected: () => controller.setCategory(filter.category == c.id ? null : c.id),
                    ),
                ],
              ),
            ),
          if (tags.isNotEmpty)
            SliverToBoxAdapter(
              child: _ChipBar(
                children: [
                  for (final tag in tags)
                    _TagChip(
                      label: tag.title.resolve(locale),
                      selected: filter.tags.contains(tag.id),
                      onSelected: () => controller.toggleTag(tag.id),
                    ),
                ],
              ),
            ),
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(24, 4, 16, 8),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      l10n.marketCombinedCount(results.length),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: AppType.tabular(theme.textTheme.bodySmall!.copyWith(color: colors.textTertiary)),
                    ),
                  ),
                  if (filter.hasActiveFilters)
                    TextButton(
                      style: TextButton.styleFrom(
                        minimumSize: const Size(0, 32),
                        padding: const EdgeInsets.symmetric(horizontal: 8),
                        textStyle: theme.textTheme.labelMedium,
                      ),
                      onPressed: controller.resetFilters,
                      child: Text(l10n.marketResetFilters),
                    ),
                ],
              ),
            ),
          ),
          if (results.isEmpty)
            SliverToBoxAdapter(
              child: EmptyView(
                icon: AppIcons.noResults,
                title: filter.query.trim().isNotEmpty
                    ? l10n.pluginsNoSearchResults(filter.query.trim())
                    : l10n.marketNoFilteredPlugins,
                actionLabel: filter.hasActiveFilters ? l10n.marketResetFilters : null,
                onAction: filter.hasActiveFilters ? controller.resetFilters : null,
                padding: const EdgeInsets.fromLTRB(32, 32, 32, 24),
              ),
            )
          else
            _cards(results),
          const SliverToBoxAdapter(child: _SubmitPlugin()),
        ];
      },
    );
  }

  List<Widget> _communitySlivers(BuildContext context, MarketFilter filter) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final colors = DshColors.of(context);
    final locale = Localizations.localeOf(context).languageCode;
    final source = ref.watch(communityMarketSourceProvider);
    final catalog = ref.watch(marketAllProvider);
    final stats = ref.watch(marketStatsProvider).value;
    final engagement = ref.watch(marketEngagementProvider);
    final controller = ref.read(marketBrowseProvider.notifier);

    String sourceLabel(CommunityMarketSource s) =>
        s.id == CommunityMarketSourceId.dshMarketPro ? l10n.marketSourcePro : l10n.marketSourceDshfind;

    final sourceBar = SliverToBoxAdapter(
      child: Row(
        children: [
          Expanded(
            child: _ChipBar(
              padding: const EdgeInsets.fromLTRB(16, 4, 8, 4),
              children: [
                for (final preset in CommunityMarketSource.presets)
                  _FilterChip(
                    label: sourceLabel(preset),
                    selected: source.id == preset.id,
                    onSelected: () => unawaited(ref.read(communityMarketSourceProvider.notifier).select(preset)),
                  ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.only(right: 16),
            child: MarketSortBar(selected: filter.sort, onSelected: controller.setSort),
          ),
        ],
      ),
    );

    final body = catalog.when<List<Widget>>(
      skipLoadingOnRefresh: false,
      loading: () => [SliverToBoxAdapter(child: PluginsLoading(l10n.pluginsMarketLoading))],
      error: (error, _) => [
        SliverToBoxAdapter(
          child: EmptyView(
            icon: AppIcons.error,
            title: l10n.pluginsMarketLoadFailed,
            message: error is MarketFetchException ? error.message : l10n.pluginsMarketInvalid,
            padding: const EdgeInsets.fromLTRB(32, 24, 32, 8),
            action: Wrap(
              spacing: 12,
              runSpacing: 8,
              alignment: WrapAlignment.center,
              children: [
                OutlinedButton(
                  style: OutlinedButton.styleFrom(
                    minimumSize: const Size(0, 44),
                    padding: const EdgeInsets.symmetric(horizontal: 20),
                  ),
                  onPressed: () => ref.invalidate(marketCatalogProvider),
                  child: Text(l10n.commonRetry),
                ),
                TextButton(
                  style: TextButton.styleFrom(
                    minimumSize: const Size(0, 44),
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                  ),
                  onPressed: () =>
                      unawaited(ref.read(communityMarketSourceProvider.notifier).select(source.alternate)),
                  child: Text(l10n.marketSwitchSource),
                ),
              ],
            ),
          ),
        ),
      ],
      data: (catalog) {
        final results = filterMarket(catalog, filter, stats: stats, engagement: engagement);
        final hidden = hiddenWebOnlyCount(catalog, filter);
        final categories = marketCategoriesFor(
          catalog,
          catalog.entries,
          selected: filter.category,
          includeWebOnly: filter.showWebOnly,
        );
        final tagCandidates = [
          for (final e in catalog.entries)
            if ((filter.showWebOnly || !e.webOnly || filter.category != null && e.plugin.category == filter.category) &&
                (filter.category == null || e.plugin.category == filter.category))
              e,
        ];
        final tags = marketTagsFor(
          catalog,
          tagCandidates,
          selected: filter.tags,
          filterNoise: true,
          sortByFrequency: true,
          limit: 16,
        );
        return [
          if (categories.isNotEmpty)
            SliverToBoxAdapter(
              child: _ChipBar(
                children: [
                  _FilterChip(
                    label: l10n.marketAllCategories,
                    selected: filter.category == null,
                    onSelected: () => controller.setCategory(null),
                  ),
                  for (final c in categories)
                    _FilterChip(
                      label: c.title.resolve(locale),
                      selected: filter.category == c.id,
                      onSelected: () => controller.setCategory(filter.category == c.id ? null : c.id),
                    ),
                ],
              ),
            ),
          if (tags.isNotEmpty)
            SliverToBoxAdapter(
              child: _ChipBar(
                children: [
                  for (final tag in tags)
                    _TagChip(
                      label: tag.title.resolve(locale),
                      selected: filter.tags.contains(tag.id),
                      onSelected: () => controller.toggleTag(tag.id),
                    ),
                ],
              ),
            ),
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(24, 4, 16, 8),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      l10n.pluginsMarketCount(results.length, sourceLabel(source)),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: AppType.tabular(theme.textTheme.bodySmall!.copyWith(color: colors.textTertiary)),
                    ),
                  ),
                  if (filter.hasActiveFilters)
                    TextButton(
                      style: TextButton.styleFrom(
                        minimumSize: const Size(0, 32),
                        padding: const EdgeInsets.symmetric(horizontal: 8),
                        textStyle: theme.textTheme.labelMedium,
                      ),
                      onPressed: controller.resetFilters,
                      child: Text(l10n.marketResetFilters),
                    ),
                  if (hidden > 0 || filter.showWebOnly)
                    TextButton(
                      style: TextButton.styleFrom(
                        minimumSize: const Size(0, 32),
                        padding: const EdgeInsets.symmetric(horizontal: 8),
                        textStyle: theme.textTheme.labelMedium,
                      ),
                      onPressed: () => controller.setShowWebOnly(!filter.showWebOnly),
                      child: Text(filter.showWebOnly ? l10n.pluginsHideWeb : l10n.pluginsShowWebCount(hidden)),
                    ),
                ],
              ),
            ),
          ),
          if (results.isEmpty)
            SliverToBoxAdapter(
              child: EmptyView(
                icon: AppIcons.noResults,
                title: filter.query.trim().isNotEmpty
                    ? l10n.pluginsNoSearchResults(filter.query.trim())
                    : (filter.tags.isNotEmpty ? l10n.marketNoFilteredPlugins : l10n.pluginsNoCategoryPlugins),
                actionLabel: filter.hasActiveFilters ? l10n.marketResetFilters : null,
                onAction: filter.hasActiveFilters ? controller.resetFilters : null,
                padding: const EdgeInsets.fromLTRB(32, 32, 32, 24),
              ),
            )
          else
            _cards(results),
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(24, 14, 24, 8),
              child: Text(
                source.id == CommunityMarketSourceId.dshMarketPro
                    ? l10n.marketSourceNotePro
                    : l10n.marketSourceNoteDshfind,
                style: theme.textTheme.bodySmall?.copyWith(color: colors.textTertiary, height: 1.55),
              ),
            ),
          ),
        ];
      },
    );

    return [sourceBar, ...body];
  }

  /// One card in segments, so rows stay lazily built.
  static Widget _cards(List<MarketEntry> entries) => SliverList.builder(
    itemCount: entries.length,
    itemBuilder: (context, i) {
      final first = i == 0;
      final last = i == entries.length - 1;
      return FadeSlideIn(
        index: i,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: Material(
            color: DshSurfaces.of(context).card.fill,
            clipBehavior: Clip.antiAlias,
            shape: RoundedSuperellipseBorder(
              borderRadius: BorderRadius.vertical(
                top: first ? AppShape.radiusLg.topLeft : Radius.zero,
                bottom: last ? AppShape.radiusLg.bottomLeft : Radius.zero,
              ),
            ),
            child: Padding(
              padding: EdgeInsets.only(top: first ? 4 : 0, bottom: last ? 4 : 0),
              child: MarketCard(key: ValueKey(entries[i].name), entry: entries[i]),
            ),
          ),
        ),
      );
    },
  );
}

/// The market repository's submission guide (GitHub), at the bottom.
const marketSubmitUrl = 'https://github.com/ccch1mneyyy/dsh-go-market#提交插件';

class _SubmitPlugin extends StatelessWidget {
  const _SubmitPlugin();

  Future<void> _open(BuildContext context) async {
    final l10n = context.l10n;
    final messenger = ScaffoldMessenger.maybeOf(context);
    final uri = Uri.parse(marketSubmitUrl);
    if (!await launchUrl(uri, mode: LaunchMode.externalApplication)) {
      messenger?.showSnackBar(SnackBar(content: Text(l10n.hubPluginBrowserFailed(uri.host))));
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    return Padding(
      padding: const EdgeInsets.only(top: 24),
      child: ListPageCard(
        children: [
          ListPageRow(
            icon: AppIcons.add,
            title: l10n.marketSubmit,
            subtitle: l10n.marketSubmitHint,
            chevron: true,
            onTap: () => unawaited(_open(context)),
          ),
        ],
      ),
    );
  }
}

class _ChipBar extends StatelessWidget {
  const _ChipBar({
    required this.children,
    this.padding = const EdgeInsets.fromLTRB(16, 4, 16, 4),
  });

  final List<Widget> children;
  final EdgeInsetsGeometry padding;

  @override
  Widget build(BuildContext context) {
    final scale = MediaQuery.textScalerOf(context).scale(13);
    final height = (scale * 1.4 + 26).clamp(42.0, 60.0);
    return SizedBox(
      height: height,
      child: HorizontalEdgeFade(
        child: ListView(
          scrollDirection: Axis.horizontal,
          padding: padding,
          children: children,
        ),
      ),
    );
  }
}

class _FilterChip extends StatelessWidget {
  const _FilterChip({required this.label, required this.selected, required this.onSelected});

  final String label;
  final bool selected;
  final VoidCallback onSelected;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(right: 8),
    child: CapsuleChoiceChip(label: label, selected: selected, onSelected: onSelected),
  );
}

/// Multi-select tag capsule with a quiet `#` marker that keeps [label] exact.
class _TagChip extends StatelessWidget {
  const _TagChip({required this.label, required this.selected, required this.onSelected});

  final String label;
  final bool selected;
  final VoidCallback onSelected;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final dark = theme.brightness == Brightness.dark;
    final fg = selected ? scheme.surface : scheme.onSurfaceVariant;
    return Padding(
      padding: const EdgeInsets.only(right: 8),
      child: Pressable(
        behavior: HitTestBehavior.translucent,
        child: Theme(
          data: dark ? theme.copyWith(canvasColor: Colors.transparent) : theme,
          child: ChoiceChip(
            label: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  '#',
                  style: theme.textTheme.labelLarge?.copyWith(
                    fontSize: 12,
                    color: fg.withValues(alpha: selected ? 0.72 : 0.55),
                  ),
                ),
                const SizedBox(width: 2),
                Text(label),
              ],
            ),
            selected: selected,
            showCheckmark: false,
            onSelected: (_) => onSelected(),
            shape: const StadiumBorder(),
            side: BorderSide.none,
            visualDensity: VisualDensity.compact,
            materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
            padding: const EdgeInsets.symmetric(horizontal: 6),
            backgroundColor: dark ? Colors.white.withValues(alpha: 0.05) : scheme.onSurface.withValues(alpha: 0.04),
            selectedColor: scheme.onSurface,
            labelStyle: theme.textTheme.labelLarge?.copyWith(fontSize: 12.5, color: fg),
          ),
        ),
      ),
    );
  }
}

/// One market entry, app-store style: icon · name / author · category · summary ·
/// the 获取 capsule, inside the lazily built segmented card.
class MarketCard extends ConsumerWidget {
  const MarketCard({super.key, required this.entry});

  final MarketEntry entry;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final colors = DshColors.of(context);
    final locale = Localizations.localeOf(context).languageCode;
    final plugin = entry.plugin;
    final bundles = ref.watch(installedPluginsProvider.select((s) => s.value));
    final job = ref.watch(pluginInstallsProvider.select((jobs) => jobs[plugin.name]));
    final target = pluginStatsTarget(plugin.name);
    final itemStats = ref.watch(marketItemStatsProvider(target));
    final liked = ref.watch(marketEngagementProvider.select((e) => e.isLiked(target)));
    final status = marketInstallStatus(plugin, bundles);
    final title = entry.title(locale);
    final description = entry.summary(locale);
    final categoryTitle = entry.categoryTitleIn(locale);
    final failed = job != null && job.phase == PluginInstallPhase.failed ? job.failure : null;
    final line = failed != null
        ? l10n.pluginsFailureDetails(failed.title)
        : [?plugin.author, ?categoryTitle, ?description].join(' · ');
    final badges = [
      ...marketEntryBadges(context, entry),
      if (entry.featured) PluginBadge(l10n.pluginsFeatured, tone: PluginBadgeTone.featured),
      if (entry.isGitSource) PluginBadge(l10n.marketGitBadge),
    ];
    void open() => unawaited(showMarketPluginSheet(context, entry));

    // Entries with multiple badges, official metadata, or engagement counts
    // place their meta strip below the summary so translated labels never
    // squeeze out the plugin name.
    if (entry.listing != null || badges.length > 1 || itemStats.hasCounts) {
      return InkWell(
        onTap: open,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              PluginAvatar(name: plugin.name, title: title, icon: plugin.icon),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(title, maxLines: 2, overflow: TextOverflow.ellipsis, style: pluginRowTitle(context)),
                    if (line.isNotEmpty) ...[
                      const SizedBox(height: 2),
                      Text(
                        line,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: Theme.of(context).textTheme.bodySmall
                            ?.copyWith(color: failed != null ? colors.danger : colors.textTertiary),
                      ),
                    ],
                    if (badges.isNotEmpty || itemStats.hasCounts) ...[
                      const SizedBox(height: 6),
                      Wrap(
                        spacing: 8,
                        runSpacing: 4,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          if (badges.isNotEmpty) Wrap(spacing: 4, runSpacing: 4, children: badges),
                          if (itemStats.hasCounts)
                            EngagementInlineRow(
                              downloads: itemStats.downloads,
                              likes: itemStats.likes,
                              liked: liked,
                            ),
                        ],
                      ),
                    ],
                  ],
                ),
              ),
              const SizedBox(width: 12),
              PluginInstallButton(status: status, job: job, onPressed: open),
            ],
          ),
        ),
      );
    }

    return ListPageRow(
      leading: PluginAvatar(name: plugin.name, title: title, icon: plugin.icon),
      leadingWidth: 40,
      title: title,
      titleStyle: pluginRowTitle(context),
      badge: badges.isEmpty ? null : Row(mainAxisSize: MainAxisSize.min, spacing: 4, children: badges),
      subtitle: line.isEmpty ? null : line,
      subtitleColor: failed != null ? colors.danger : null,
      trailing: PluginInstallButton(status: status, job: job, onPressed: open),
      onTap: open,
    );
  }
}
