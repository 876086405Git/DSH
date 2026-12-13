// 「发现」: the public catalogue as a 2-column visual gallery with search,
// kind/category/tag filters and engagement sorting, with the cached content
// up first and a refresh that never takes old items away.

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../l10n/l10n.dart';
import '../../state/workshop_catalog_state.dart';
import '../../state/workshop_install_state.dart';
import '../../workshop/workshop_models.dart';
import '../../workshop/workshop_repository.dart';
import '../common/capsule_chip.dart';
import '../common/edge_fade.dart';
import '../common/empty_view.dart';
import '../common/fade_in.dart';
import '../common/list_page_row.dart';
import '../common/pressable.dart';
import '../common/search_capsule.dart';
import '../plugins/engagement_widgets.dart';
import '../theme/app_icons.dart';
import 'workshop_item_sheet.dart';
import 'workshop_text.dart';
import 'workshop_widgets.dart';

/// The slivers of the 发现 tab. [onReport] is passed on to the detail sheet.
class WorkshopBrowseSliver extends ConsumerStatefulWidget {
  const WorkshopBrowseSliver({super.key, this.onReport});

  final ValueChanged<WorkshopEntry>? onReport;

  @override
  ConsumerState<WorkshopBrowseSliver> createState() => _WorkshopBrowseSliverState();
}

class _WorkshopBrowseSliverState extends ConsumerState<WorkshopBrowseSliver> {
  late final TextEditingController _search;

  @override
  void initState() {
    super.initState();
    // Made here, not on first use: a page that never showed the field (no
    // catalogue yet) must not reach for providers while it is torn down.
    _search = TextEditingController(text: ref.read(workshopCatalogProvider).query);
  }

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  void _clearSearch() {
    _search.clear();
    ref.read(workshopCatalogProvider.notifier).setQuery('');
  }

  void _resetFilters() {
    _search.clear();
    ref.read(workshopCatalogProvider.notifier).resetFilters();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    ref.listen(workshopCatalogProvider.select((s) => s.query), (_, next) {
      if (_search.text != next) {
        _search.value = TextEditingValue(text: next, selection: TextSelection.collapsed(offset: next.length));
      }
    });
    final state = ref.watch(workshopCatalogProvider);
    final controller = ref.read(workshopCatalogProvider.notifier);
    final items = ref.watch(workshopVisibleItemsProvider);
    final snapshot = state.snapshot;
    final categories = state.availableCategories;
    final tags = state.popularTags();
    final filtering = state.hasActiveFilters;

    // Nothing to draw yet, and nothing cached: one quiet ring.
    if (state.loading && snapshot == null) {
      return const SliverToBoxAdapter(
        child: Padding(
          padding: EdgeInsets.only(top: 64),
          child: Center(child: SizedBox.square(dimension: 22, child: CircularProgressIndicator(strokeWidth: 2))),
        ),
      );
    }
    // No catalogue at all: say why, offer one retry.
    if (snapshot == null) {
      final unconfigured = state.refreshError == 'workshop_unconfigured';
      return SliverToBoxAdapter(
        child: Padding(
          padding: const EdgeInsets.only(top: 40),
          child: EmptyView(
            icon: unconfigured ? AppIcons.workshop : AppIcons.offline,
            title: unconfigured ? l10n.workshopNotOpenTitle : l10n.workshopUnavailableTitle,
            message: unconfigured ? l10n.workshopNotOpenMessage : workshopErrorText(l10n, state.refreshError),
            actionLabel: unconfigured ? null : l10n.commonRetry,
            onAction: unconfigured || state.refreshing ? null : () => unawaited(controller.refresh()),
          ),
        ),
      );
    }

    return SliverMainAxisGroup(
      slivers: [
        SliverToBoxAdapter(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 6),
            child: SearchCapsule(
              controller: _search,
              hint: l10n.workshopSearchHint,
              onChanged: controller.setQuery,
              onClear: _clearSearch,
            ),
          ),
        ),
        SliverToBoxAdapter(
          child: Padding(
            padding: const EdgeInsets.only(top: 4, bottom: 4),
            child: Row(
              children: [
                Expanded(
                  child: HorizontalEdgeFade(
                    child: SingleChildScrollView(
                      scrollDirection: Axis.horizontal,
                      padding: const EdgeInsets.fromLTRB(16, 2, 8, 2),
                      child: Row(
                        children: [
                          for (final (kind, label) in [
                            (WorkshopKindFilter.all, l10n.workshopKindAll),
                            (WorkshopKindFilter.pet, l10n.workshopKindPet),
                            (WorkshopKindFilter.companion, l10n.workshopKindCompanion),
                            (WorkshopKindFilter.theme, l10n.workshopKindTheme),
                          ])
                            Padding(
                              padding: const EdgeInsets.only(right: 8),
                              child: CapsuleChoiceChip(
                                label: label,
                                selected: state.kind == kind,
                                onSelected: () => controller.setKind(kind),
                              ),
                            ),
                        ],
                      ),
                    ),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.only(right: 16),
                  child: MarketSortBar(selected: state.sort, onSelected: controller.setSort),
                ),
              ],
            ),
          ),
        ),
        if (categories.isNotEmpty)
          SliverToBoxAdapter(
            child: HorizontalEdgeFade(
              child: SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.fromLTRB(16, 4, 16, 4),
                child: Row(
                  children: [
                    Padding(
                      padding: const EdgeInsets.only(right: 8),
                      child: CapsuleChoiceChip(
                        label: l10n.workshopCategoryAll,
                        selected: state.category == null,
                        onSelected: () => controller.setCategory(null),
                      ),
                    ),
                    for (final cat in categories)
                      Padding(
                        padding: const EdgeInsets.only(right: 8),
                        child: CapsuleChoiceChip(
                          label: workshopCategoryText(l10n, cat),
                          selected: state.category == cat,
                          onSelected: () => controller.setCategory(state.category == cat ? null : cat),
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ),
        if (tags.isNotEmpty)
          SliverToBoxAdapter(
            child: HorizontalEdgeFade(
              child: SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.fromLTRB(16, 4, 16, 6),
                child: Row(
                  children: [
                    for (final tag in tags)
                      Padding(
                        padding: const EdgeInsets.only(right: 6),
                        child: _WorkshopTagFilterChip(
                          label: tag,
                          selected: state.tag?.toLowerCase() == tag.toLowerCase(),
                          onTap: () => controller.setTag(
                            state.tag?.toLowerCase() == tag.toLowerCase() ? null : tag,
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ),
        if (filtering && items.isNotEmpty)
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(20, 0, 12, 4),
              child: Row(
                children: [
                  const Spacer(),
                  TextButton(
                    style: TextButton.styleFrom(
                      minimumSize: const Size(0, 30),
                      padding: const EdgeInsets.symmetric(horizontal: 8),
                      visualDensity: VisualDensity.compact,
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      textStyle: Theme.of(context).textTheme.labelMedium,
                    ),
                    onPressed: _resetFilters,
                    child: Text(l10n.workshopResetFilters),
                  ),
                ],
              ),
            ),
          ),
        if (state.refreshError case final code?)
          SliverToBoxAdapter(
            child: WorkshopNote(
              '${l10n.workshopShowingOlder(l10n.monthDay(snapshot.fetchedAt.toLocal()))} ${workshopErrorLine(l10n, code)}',
              actionLabel: l10n.commonRetry,
              onAction: state.refreshing ? null : () => unawaited(controller.refresh()),
            ),
          ),
        if (!state.localStateKnown) SliverToBoxAdapter(child: WorkshopNote(l10n.workshopLocalUnknown)),
        if (items.isEmpty)
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.only(top: 24),
              child: filtering
                  ? EmptyView(
                      icon: AppIcons.search,
                      title: l10n.workshopNoMatchTitle,
                      message: l10n.workshopNoMatchMessage,
                      actionLabel: l10n.workshopResetFilters,
                      onAction: _resetFilters,
                    )
                  : EmptyView(
                      icon: AppIcons.workshop,
                      title: l10n.workshopEmptyTitle,
                      message: l10n.workshopEmptyMessage,
                    ),
            ),
          )
        else
          SliverLayoutBuilder(
            builder: (context, constraints) {
              const horizontalPadding = 16.0;
              const spacing = 12.0;
              final availableWidth = (constraints.crossAxisExtent - horizontalPadding * 2).clamp(240.0, 1600.0);
              final crossAxisCount = availableWidth >= 640 ? 3 : 2;
              final cardWidth = (availableWidth - spacing * (crossAxisCount - 1)) / crossAxisCount;
              final previewHeight = (cardWidth * 0.78).clamp(112.0, 180.0);
              final textScale = MediaQuery.textScalerOf(context).scale(1.0).clamp(1.0, 1.6);
              final mainAxisExtent = previewHeight + 18 + (84 * textScale);

              return SliverPadding(
                padding: const EdgeInsets.fromLTRB(horizontalPadding, 6, horizontalPadding, 20),
                sliver: SliverGrid.builder(
                  gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                    crossAxisCount: crossAxisCount,
                    mainAxisSpacing: spacing,
                    crossAxisSpacing: spacing,
                    mainAxisExtent: mainAxisExtent,
                  ),
                  itemCount: items.length,
                  itemBuilder: (context, i) {
                    final item = items[i];
                    return FadeSlideIn(
                      index: i,
                      child: WorkshopGridCard(
                        key: ValueKey(item.entry.metadata.identity),
                        item: item,
                        previewHeight: previewHeight,
                        onTap: () => unawaited(showWorkshopItemSheet(context, item, onReport: widget.onReport)),
                      ),
                    );
                  },
                ),
              );
            },
          ),
      ],
    );
  }
}

class _WorkshopTagFilterChip extends StatelessWidget {
  const _WorkshopTagFilterChip({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final dark = theme.brightness == Brightness.dark;
    final bg = selected
        ? scheme.primaryContainer
        : (dark ? Colors.white.withValues(alpha: 0.05) : scheme.onSurface.withValues(alpha: 0.04));
    final fg = selected ? scheme.onPrimaryContainer : scheme.onSurfaceVariant;
    return Semantics(
      button: true,
      selected: selected,
      child: Pressable(
        onTap: onTap,
        child: DecoratedBox(
          decoration: ShapeDecoration(color: bg, shape: const StadiumBorder()),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
            child: Text(
              '#$label',
              maxLines: 1,
              softWrap: false,
              style: theme.textTheme.labelMedium?.copyWith(
                color: fg,
                fontSize: 12,
                fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
                height: 1.2,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Legacy single-row representation kept for callers/tests that render a single row directly.
class WorkshopItemRow extends ConsumerWidget {
  const WorkshopItemRow({super.key, required this.item, this.onReport});

  final WorkshopItemState item;
  final ValueChanged<WorkshopEntry>? onReport;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final meta = item.entry.metadata;
    final locale = Localizations.localeOf(context).languageCode;
    final running = ref.watch(
      workshopInstallProvider.select((s) => s.busy && s.entry?.metadata.identity == meta.identity),
    );
    final description = meta.description.trim();
    void open() => unawaited(showWorkshopItemSheet(context, item, onReport: onReport));
    return ListPageRow(
      leading: WorkshopEntryAvatar(item.entry),
      leadingWidth: 40,
      title: workshopTitleOf(meta, locale),
      subtitle: [meta.author, if (description.isNotEmpty) description.split('\n').first].join(' · '),
      trailing: WorkshopGetButton(
        state: running
            ? WorkshopGetState.running
            : item.updateAvailable
            ? WorkshopGetState.update
            : item.installed != null
            ? WorkshopGetState.installed
            : WorkshopGetState.get,
        onPressed: open,
      ),
      onTap: open,
    );
  }
}
