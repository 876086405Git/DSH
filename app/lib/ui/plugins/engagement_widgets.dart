import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../feel/feel.dart';
import '../../l10n/l10n.dart';
import '../../state/market_stats.dart';
import '../common/brief_notice.dart';
import '../common/pressable.dart';
import '../theme/app_icons.dart';
import '../theme/theme.dart';

/// Display order of the 6 reaction tags on plugin detail sheets.
const pluginReactionOrder = <String>['stable', 'adapted', 'useful', 'polished', 'fun', 'cute'];

/// Display order of the 6 reaction tags on Creative Workshop detail sheets.
const workshopReactionOrder = <String>['cute', 'polished', 'fun', 'adapted', 'stable', 'useful'];

/// Compact locale-aware count formatting (`999`, `1.2k`, `1.5w` in zh / `15k`
/// in en, `1.2M` in en).
String formatCompactCount(int n, {String? locale}) {
  if (n <= 0) return '0';
  if (n < 1000) return '$n';
  final lang = (locale ?? AppLocale.current.languageCode).toLowerCase();
  String oneDecimal(double value) {
    final fixed = value.toStringAsFixed(1);
    return fixed.endsWith('.0') ? fixed.substring(0, fixed.length - 2) : fixed;
  }

  if (lang.startsWith('zh')) {
    if (n < 9950) return '${oneDecimal(n / 1000)}k';
    if (n < 99950) return '${oneDecimal(n / 10000)}w';
    return '${(n / 10000).round()}w';
  }
  if (n < 9950) return '${oneDecimal(n / 1000)}k';
  if (n < 999500) return '${(n / 1000).round()}k';
  if (n < 9950000) return '${oneDecimal(n / 1000000)}M';
  return '${(n / 1000000).round()}M';
}

/// Localized label for a [MarketSort] choice.
String marketSortLabel(L10n l10n, MarketSort sort) => switch (sort) {
  MarketSort.defaultOrder => l10n.marketSortDefault,
  MarketSort.trending => l10n.marketSortTrending,
  MarketSort.downloads => l10n.marketSortDownloads,
  MarketSort.likes => l10n.marketSortLikes,
  MarketSort.newest => l10n.marketSortNewest,
};

/// Localized label for one of the 6 fixed reaction tag IDs.
String marketReactionLabel(L10n l10n, String tag) => switch (tag) {
  'stable' => l10n.marketReactionStable,
  'adapted' => l10n.marketReactionAdapted,
  'useful' => l10n.marketReactionUseful,
  'cute' => l10n.marketReactionCute,
  'polished' => l10n.marketReactionPolished,
  'fun' => l10n.marketReactionFun,
  _ => tag,
};

/// Quiet single-line downloads & likes indicator for market and workshop cards.
/// Collapses to zero size when both counts are 0 so cold-start lists stay clean.
class EngagementInlineRow extends StatelessWidget {
  const EngagementInlineRow({
    super.key,
    required this.downloads,
    required this.likes,
    this.liked = false,
  });

  final int downloads;
  final int likes;
  final bool liked;

  @override
  Widget build(BuildContext context) {
    if (downloads <= 0 && likes <= 0) return const SizedBox.shrink();
    final theme = Theme.of(context);
    final colors = DshColors.of(context);
    final locale = Localizations.localeOf(context).languageCode;
    final textStyle = AppType.tabular(
      theme.textTheme.labelSmall!.copyWith(color: colors.textTertiary, fontSize: 11.5, height: 1.25),
    );
    final likeColor = liked ? colors.danger : colors.textTertiary;

    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (downloads > 0) ...[
          Icon(AppIcons.downloads, size: 12, color: colors.textTertiary),
          const SizedBox(width: 3),
          Text(formatCompactCount(downloads, locale: locale), style: textStyle),
        ],
        if (downloads > 0 && likes > 0) const SizedBox(width: 10),
        if (likes > 0) ...[
          Icon(liked ? AppIcons.postLikeActive : AppIcons.postLike, size: 12, color: likeColor),
          const SizedBox(width: 3),
          Text(
            formatCompactCount(likes, locale: locale),
            style: liked ? textStyle.copyWith(color: likeColor) : textStyle,
          ),
        ],
      ],
    );
  }
}

/// Quiet installs readout placed beside [EngagementLikeButton] on detail sheets.
class EngagementDownloadsBadge extends StatelessWidget {
  const EngagementDownloadsBadge({super.key, required this.downloads});

  final int downloads;

  @override
  Widget build(BuildContext context) {
    if (downloads <= 0) return const SizedBox.shrink();
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final colors = DshColors.of(context);
    final locale = Localizations.localeOf(context).languageCode;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(AppIcons.downloads, size: 14, color: colors.textTertiary),
        const SizedBox(width: 4),
        Text(
          '${formatCompactCount(downloads, locale: locale)} ${l10n.marketStatsDownloads}',
          style: AppType.tabular(theme.textTheme.bodySmall!.copyWith(color: colors.textTertiary)),
        ),
      ],
    );
  }
}

/// Interactive like capsule for plugin and workshop detail sheets.
class EngagementLikeButton extends ConsumerWidget {
  const EngagementLikeButton({
    super.key,
    required this.target,
    this.stats,
    this.compact = false,
  });

  final String target;

  /// Optional baseline stats; local optimistic overrides still layer on top.
  final ItemEngagementStats? stats;
  final bool compact;

  Future<void> _onTap(BuildContext context, WidgetRef ref, ItemEngagementStats effective) async {
    Feel.tap();
    final l10n = context.l10n;
    try {
      await ref.read(marketEngagementProvider.notifier).toggleLike(target, currentStats: effective);
    } on MarketApiException catch (error) {
      if (!context.mounted) return;
      showBriefNotice(context, error.isRateLimited ? l10n.marketLikeRateLimited : l10n.marketLikeFailed);
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final colors = DshColors.of(context);
    final dark = theme.brightness == Brightness.dark;
    final locale = Localizations.localeOf(context).languageCode;

    final snapshot = ref.watch(marketStatsProvider).value;
    final base = stats ?? snapshot?.statsForTarget(target);
    final engagement = ref.watch(marketEngagementProvider);
    final effective = engagement.resolve(target, base, snapshotGeneratedAt: snapshot?.generatedAt);
    final liked = engagement.isLiked(target);
    final pending = engagement.isLikePending(target);

    final bg = liked
        ? colors.dangerContainer
        : (dark ? Colors.white.withValues(alpha: 0.07) : scheme.onSurface.withValues(alpha: 0.05));
    final fg = liked ? colors.onDangerContainer : scheme.onSurfaceVariant;
    final heartColor = liked ? colors.danger : scheme.onSurfaceVariant;
    final label = effective.likes > 0
        ? formatCompactCount(effective.likes, locale: locale)
        : (liked ? l10n.marketLikedAction : l10n.marketLikeAction);

    return Semantics(
      button: true,
      toggled: liked,
      label: liked ? l10n.marketLikedAction : l10n.marketLikeAction,
      child: Pressable(
        enabled: !pending,
        haptic: false,
        onTap: () => unawaited(_onTap(context, ref, effective)),
        child: AnimatedContainer(
          duration: AppMotion.of(context, AppMotion.quick),
          curve: Curves.easeOut,
          constraints: BoxConstraints(minHeight: compact ? 32 : 36),
          padding: EdgeInsets.symmetric(horizontal: compact ? 11 : 14, vertical: compact ? 5 : 7),
          decoration: ShapeDecoration(color: bg, shape: const StadiumBorder()),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (pending)
                SizedBox.square(
                  dimension: 14,
                  child: CircularProgressIndicator(strokeWidth: 1.8, strokeCap: StrokeCap.round, color: heartColor),
                )
              else
                Icon(liked ? AppIcons.postLikeActive : AppIcons.postLike, size: 16, color: heartColor),
              const SizedBox(width: 6),
              Text(
                label,
                style: AppType.tabular(
                  theme.textTheme.labelLarge!.copyWith(
                    fontSize: compact ? 12.5 : 13,
                    color: fg,
                    height: 1.2,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Interactive 「大家怎么看」 structured reaction capsules (0..2 picks per device).
class EngagementReactionsSection extends ConsumerWidget {
  const EngagementReactionsSection({
    super.key,
    required this.target,
    this.stats,
    required this.isWorkshop,
  });

  final String target;

  /// Optional baseline stats; local optimistic overrides still layer on top.
  final ItemEngagementStats? stats;

  /// Picks the workshop-first or plugin-first ordering of the 6 shared tags.
  final bool isWorkshop;

  Future<void> _toggleTag(
    BuildContext context,
    WidgetRef ref,
    String tag,
    List<String> currentSelected,
    ItemEngagementStats effective,
  ) async {
    final l10n = context.l10n;
    Feel.tick();
    final List<String> next;
    if (currentSelected.contains(tag)) {
      next = [
        for (final existing in currentSelected)
          if (existing != tag) existing,
      ];
    } else if (currentSelected.length >= marketMaxReactionsPerTarget) {
      showBriefNotice(context, l10n.marketReactionsLimitNotice);
      return;
    } else {
      next = [...currentSelected, tag];
    }
    try {
      await ref.read(marketEngagementProvider.notifier).setReactions(target, next, currentStats: effective);
    } on MarketApiException catch (error) {
      if (!context.mounted) return;
      showBriefNotice(context, error.isRateLimited ? l10n.marketLikeRateLimited : l10n.marketLikeFailed);
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final colors = DshColors.of(context);
    final dark = theme.brightness == Brightness.dark;
    final locale = Localizations.localeOf(context).languageCode;

    final snapshot = ref.watch(marketStatsProvider).value;
    final base = stats ?? snapshot?.statsForTarget(target);
    final engagement = ref.watch(marketEngagementProvider);
    final effective = engagement.resolve(target, base, snapshotGeneratedAt: snapshot?.generatedAt);
    final selected = engagement.reactionsFor(target);
    final pending = engagement.isReactionsPending(target);
    final order = isWorkshop ? workshopReactionOrder : pluginReactionOrder;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                l10n.marketReactionsTitle,
                style: theme.textTheme.labelMedium?.copyWith(color: colors.textTertiary),
              ),
            ),
            Text(
              l10n.marketReactionsHint,
              style: theme.textTheme.labelSmall?.copyWith(color: colors.textTertiary),
            ),
          ],
        ),
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final tag in order)
              _ReactionChip(
                label: marketReactionLabel(l10n, tag),
                count: effective.reactionCount(tag),
                locale: locale,
                selected: selected.contains(tag),
                enabled: !pending,
                selectedBg: scheme.primaryContainer,
                selectedFg: scheme.onPrimaryContainer,
                unselectedBg: dark ? Colors.white.withValues(alpha: 0.06) : scheme.onSurface.withValues(alpha: 0.045),
                unselectedFg: scheme.onSurfaceVariant,
                countMutedColor: colors.textTertiary,
                onTap: () => unawaited(_toggleTag(context, ref, tag, selected, effective)),
              ),
          ],
        ),
      ],
    );
  }
}

class _ReactionChip extends StatelessWidget {
  const _ReactionChip({
    required this.label,
    required this.count,
    required this.locale,
    required this.selected,
    required this.enabled,
    required this.selectedBg,
    required this.selectedFg,
    required this.unselectedBg,
    required this.unselectedFg,
    required this.countMutedColor,
    required this.onTap,
  });

  final String label;
  final int count;
  final String locale;
  final bool selected;
  final bool enabled;
  final Color selectedBg;
  final Color selectedFg;
  final Color unselectedBg;
  final Color unselectedFg;
  final Color countMutedColor;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final fg = selected ? selectedFg : unselectedFg;
    return Semantics(
      button: true,
      selected: selected,
      child: Pressable(
        enabled: enabled,
        haptic: false,
        onTap: onTap,
        child: AnimatedContainer(
          duration: AppMotion.of(context, AppMotion.quick),
          curve: Curves.easeOut,
          padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 6),
          decoration: ShapeDecoration(
            color: selected ? selectedBg : unselectedBg,
            shape: const StadiumBorder(),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                label,
                style: theme.textTheme.labelMedium?.copyWith(
                  color: fg,
                  fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
                  height: 1.25,
                ),
              ),
              if (count > 0) ...[
                const SizedBox(width: 5),
                Text(
                  formatCompactCount(count, locale: locale),
                  style: AppType.tabular(
                    theme.textTheme.labelSmall!.copyWith(
                      color: selected ? fg.withValues(alpha: 0.85) : countMutedColor,
                      fontWeight: FontWeight.w600,
                      height: 1.2,
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

/// Restrained sort menu capsule for plugin market and workshop filter bars.
class MarketSortBar extends StatelessWidget {
  const MarketSortBar({
    super.key,
    required this.selected,
    this.options = MarketSort.values,
    required this.onSelected,
  });

  final MarketSort selected;
  final List<MarketSort> options;
  final ValueChanged<MarketSort> onSelected;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final colors = DshColors.of(context);
    final dark = theme.brightness == Brightness.dark;
    final active = selected != MarketSort.defaultOrder;
    final fg = active ? scheme.onPrimaryContainer : colors.textTertiary;
    final bg = active
        ? scheme.primaryContainer.withValues(alpha: dark ? 0.65 : 0.85)
        : (dark ? Colors.white.withValues(alpha: 0.05) : scheme.onSurface.withValues(alpha: 0.04));

    return PopupMenuButton<MarketSort>(
      tooltip: l10n.marketSortLabel,
      initialValue: selected,
      onSelected: (value) {
        Feel.tick();
        onSelected(value);
      },
      itemBuilder: (context) => [
        for (final option in options)
          PopupMenuItem<MarketSort>(
            value: option,
            child: Row(
              children: [
                Expanded(child: Text(marketSortLabel(l10n, option))),
                if (option == selected) ...[
                  const SizedBox(width: 12),
                  Icon(AppIcons.selected, size: 16, color: scheme.primary),
                ],
              ],
            ),
          ),
      ],
      child: DecoratedBox(
        decoration: ShapeDecoration(color: bg, shape: const StadiumBorder()),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(AppIcons.manageFolders, size: 13, color: fg),
              const SizedBox(width: 4),
              Text(
                marketSortLabel(l10n, selected),
                style: theme.textTheme.labelMedium?.copyWith(color: fg, height: 1.2),
              ),
              const SizedBox(width: 2),
              Icon(AppIcons.expand, size: 12, color: fg),
            ],
          ),
        ),
      ),
    );
  }
}
