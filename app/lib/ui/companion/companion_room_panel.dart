// The room's own panel (the ⋯ key / Her tab in 伙伴小屋): hero identity card with
// avatar and bond progression, color-coded shortcut tiles, fluid sliding bottom
// navigation bar, and roster rows — all harmonized with the active room theme.

import 'dart:io';

import 'package:flutter/material.dart';

import '../../feel/feel.dart';
import '../../l10n/l10n.dart';
import '../common/app_sheet.dart';
import '../common/pressable.dart';
import '../fx/gooey/gooey.dart';
import '../settings/settings_widgets.dart';
import '../theme/app_icons.dart';
import '../theme/glass.dart';
import '../theme/ink_glow.dart';
import '../theme/motion.dart';
import '../theme/semantic_colors.dart';
import '../theme/shapes.dart';
import '../theme/surfaces.dart';

/// The pearl pink of how close you are, shared with her other bond marks.
const _pearl = Color(0xFFFF9DB5);

/// The panel's hero card: her avatar (or monogram), name, mode pill, and a
/// glowing bond progression strip.
class CompanionPanelHeader extends StatelessWidget {
  const CompanionPanelHeader({
    super.key,
    required this.name,
    required this.mode,
    this.cover,
    this.bondTitle,
    this.bondLabel,
    this.bondStep = 0,
    this.bondSteps = 6,
    this.onAppearance,
    this.appearanceLabel,
  });

  final String name;

  /// How she talks: 轻量 or 完整.
  final String mode;

  /// Optional portrait cover file for the active companion.
  final File? cover;

  /// 「你们的关系」 and the tier's name; both null while she has no bond yet.
  final String? bondTitle;
  final String? bondLabel;
  final int bondStep;
  final int bondSteps;

  /// Optional quick pill in the hero header to customize room appearance.
  final VoidCallback? onAppearance;
  final String? appearanceLabel;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final colors = DshColors.of(context);
    final dark = theme.brightness == Brightness.dark;
    final initial = name.characters.firstOrNull ?? '';

    return Padding(
      padding: const EdgeInsets.fromLTRB(kSheetGutter, 2, kSheetGutter, 14),
      child: GlassSurface(
        tier: GlassTier.card,
        borderRadius: AppShape.radiusXl,
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 15),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                // Companion portrait ring
                Container(
                  width: 54,
                  height: 54,
                  padding: const EdgeInsets.all(2),
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    gradient: LinearGradient(
                      begin: Alignment.topLeft,
                      end: Alignment.bottomRight,
                      colors: [
                        scheme.primary.withValues(alpha: 0.72),
                        _pearl.withValues(alpha: 0.65),
                      ],
                    ),
                  ),
                  child: ClipOval(
                    child: switch (cover) {
                      final file? => Image(
                        image: companionRosterCover(file),
                        fit: BoxFit.cover,
                        errorBuilder: (_, _, _) => _AvatarMonogram(initial),
                      ),
                      null => _AvatarMonogram(initial),
                    },
                  ),
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Semantics(
                        header: true,
                        child: Text(
                          name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w600, height: 1.2),
                        ),
                      ),
                      const SizedBox(height: 6),
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 3),
                        decoration: ShapeDecoration(
                          color: scheme.primary.withValues(alpha: dark ? 0.16 : 0.11),
                          shape: StadiumBorder(
                            side: BorderSide(color: scheme.primary.withValues(alpha: dark ? 0.28 : 0.20), width: 0.5),
                          ),
                        ),
                        child: Text(
                          mode,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.labelSmall?.copyWith(
                            color: scheme.primary,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                if (onAppearance case final open?) ...[
                  const SizedBox(width: 8),
                  Pressable(
                    onTap: open,
                    semanticLabel: appearanceLabel,
                    child: Container(
                      width: 38,
                      height: 38,
                      decoration: BoxDecoration(
                        color: scheme.onSurface.withValues(alpha: dark ? 0.08 : 0.06),
                        shape: BoxShape.circle,
                        border: Border.all(color: scheme.outlineVariant.withValues(alpha: 0.5), width: 0.6),
                      ),
                      child: Icon(AppIcons.theme, size: 18, color: scheme.primary),
                    ),
                  ),
                ],
              ],
            ),
            if (bondLabel case final label?) ...[
              const SizedBox(height: 14),
              Semantics(
                label: '${bondTitle ?? ''} $label',
                child: ExcludeSemantics(
                  child: Container(
                    padding: const EdgeInsets.fromLTRB(12, 9, 12, 9),
                    decoration: BoxDecoration(
                      color: scheme.onSurface.withValues(alpha: dark ? 0.05 : 0.04),
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(color: scheme.outlineVariant.withValues(alpha: 0.35), width: 0.5),
                    ),
                    child: Row(
                      children: [
                        Icon(AppIcons.postLikeActive, size: 14, color: _pearl),
                        const SizedBox(width: 7),
                        Expanded(
                          child: Wrap(
                            spacing: 6,
                            runSpacing: 2,
                            crossAxisAlignment: WrapCrossAlignment.center,
                            children: [
                              if (bondTitle case final title?)
                                Text(title, style: theme.textTheme.labelSmall?.copyWith(color: colors.textTertiary)),
                              Text(
                                label,
                                style: theme.textTheme.labelMedium?.copyWith(
                                  fontWeight: FontWeight.w600,
                                  color: scheme.onSurface,
                                ),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(width: 8),
                        Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            for (var i = 0; i < bondSteps; i++)
                              Padding(
                                padding: const EdgeInsets.only(left: 4),
                                child: AnimatedContainer(
                                  duration: AppMotion.of(context, AppMotion.standard),
                                  width: i == bondStep ? 14 : 6,
                                  height: 6,
                                  decoration: BoxDecoration(
                                    borderRadius: BorderRadius.circular(3),
                                    color: i <= bondStep ? _pearl : colors.textTertiary.withValues(alpha: 0.26),
                                    boxShadow: i <= bondStep
                                        ? [BoxShadow(color: _pearl.withValues(alpha: 0.42), blurRadius: 5)]
                                        : const [],
                                  ),
                                ),
                              ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _AvatarMonogram extends StatelessWidget {
  const _AvatarMonogram(this.letter);

  final String letter;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return DecoratedBox(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [scheme.primaryContainer, Color.lerp(scheme.primaryContainer, scheme.primary, 0.25)!],
        ),
      ),
      child: Center(
        child: Text(
          letter,
          style: Theme.of(context).textTheme.titleMedium?.copyWith(
            fontWeight: FontWeight.w700,
            color: scheme.onPrimaryContainer,
          ),
        ),
      ),
    );
  }
}

/// One page of the 伙伴小屋 section, as its bar shows it.
typedef CompanionSectionItem = ({IconData icon, IconData? activeIcon, String label});

/// The section's floating bottom navigation pill: concentric glass dock with a
/// sliding active pill (liquid spring in fluid tier, smooth glide in standard),
/// horizontal drag-to-scrub with haptics, active Fill icons, and press spring.
class CompanionSectionNav extends StatefulWidget {
  const CompanionSectionNav({
    super.key,
    required this.items,
    required this.selected,
    required this.onSelect,
    this.overNativeView = false,
    this.dots = const {},
  });

  /// Pages with something new on them: a small dot by the icon.
  final Set<int> dots;

  /// How tall the bar is; pages keep this much clear above the bottom edge.
  static const height = 62.0;
  static const _inset = 5.0;

  /// Goo blur tuned for this 52 px pill so cross-slot drags bridge smoothly.
  static const _liquidBlur = 4.9;

  final List<CompanionSectionItem> items;
  final int selected;
  final ValueChanged<int> onSelect;

  /// True while floating over a native platform view (the room WebView): keeps
  /// the glass unsampled via [GlassSurface.settled] = 0 without swapping the
  /// widget tree, so switching to/from the room tab preserves the liquid pill
  /// state and spring motion.
  final bool overNativeView;

  @override
  State<CompanionSectionNav> createState() => _CompanionSectionNavState();
}

class _CompanionSectionNavState extends State<CompanionSectionNav> {
  double? _dragLeft;

  void _pick(int index, {bool tick = true}) {
    if (index < 0 || index >= widget.items.length) return;
    if (index != widget.selected) {
      if (tick) Feel.tick();
      widget.onSelect(index);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final colors = DshColors.of(context);
    final dark = theme.brightness == Brightness.dark;
    final fluid = AppMotion.fluid(context);
    final count = widget.items.length;
    if (count == 0) return const SizedBox.shrink();

    final selectedIndex = widget.selected.clamp(0, count - 1);
    final pillFill = scheme.primary.withValues(alpha: dark ? 0.22 : 0.14);
    final pillBorder = scheme.primary.withValues(alpha: dark ? 0.34 : 0.22);
    final activeColor = scheme.primary;
    final idleColor = colors.textTertiary;

    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 420),
        child: GlassSurface(
          tier: GlassTier.chrome,
          stadium: true,
          settled: widget.overNativeView ? 0 : 1,
          child: SizedBox(
            height: CompanionSectionNav.height,
            child: LayoutBuilder(
              builder: (context, constraints) {
                final width = constraints.maxWidth;
                final slotWidth = (width - 2 * CompanionSectionNav._inset) / count;
                final minLeft = CompanionSectionNav._inset;
                final maxLeft = CompanionSectionNav._inset + (count - 1) * slotWidth;
                final restLeft = CompanionSectionNav._inset + selectedIndex * slotWidth;
                final left = (_dragLeft ?? restLeft).clamp(minLeft, maxLeft);
                final activeSlot = _dragLeft == null
                    ? selectedIndex
                    : ((left - CompanionSectionNav._inset) / slotWidth).round().clamp(0, count - 1);

                int slotFor(double rawLeft) {
                  final clamped = rawLeft.clamp(minLeft, maxLeft);
                  return ((clamped - CompanionSectionNav._inset) / slotWidth).round().clamp(0, count - 1);
                }

                return GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onHorizontalDragStart: (_) => setState(() => _dragLeft = restLeft),
                  onHorizontalDragUpdate: (details) {
                    final prev = slotFor(_dragLeft ?? restLeft);
                    final updated = (_dragLeft ?? restLeft) + details.delta.dx;
                    final under = slotFor(updated);
                    if (under != prev) Feel.tick();
                    setState(() => _dragLeft = updated);
                  },
                  onHorizontalDragEnd: (_) {
                    final target = slotFor(_dragLeft ?? restLeft);
                    setState(() => _dragLeft = null);
                    _pick(target, tick: false);
                  },
                  onHorizontalDragCancel: () => setState(() => _dragLeft = null),
                  child: Stack(
                    children: [
                      // Sliding active indicator (liquid in fluid tier, glide in standard)
                      if (fluid)
                        Positioned.fill(
                          child: IgnorePointer(
                            child: Liquid(
                              blur: CompanionSectionNav._liquidBlur,
                              fill: pillFill,
                              shadows: dark ? const [] : LiquidShadows.tabPill(Brightness.light),
                              child: Stack(
                                children: [
                                  AnimatedPositioned(
                                    duration: _dragLeft != null ? Duration.zero : AppMotion.thumbCurve.duration,
                                    curve: AppMotion.thumbCurve,
                                    left: left,
                                    top: CompanionSectionNav._inset,
                                    bottom: CompanionSectionNav._inset,
                                    width: slotWidth,
                                    child: const LiquidItem(
                                      effect: LiquidEffect.move,
                                      move: LiquidTabs.move,
                                      radius: BorderRadius.all(Radius.circular(999)),
                                      child: SizedBox.expand(),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        )
                      else
                        AnimatedPositioned(
                          duration: _dragLeft != null ? Duration.zero : AppMotion.of(context, AppMotion.standard),
                          curve: AppMotion.glide,
                          left: left,
                          top: CompanionSectionNav._inset,
                          bottom: CompanionSectionNav._inset,
                          width: slotWidth,
                          child: IgnorePointer(
                            child: DecoratedBox(
                              decoration: ShapeDecoration(
                                color: pillFill,
                                shape: StadiumBorder(side: BorderSide(color: pillBorder, width: 0.6)),
                              ),
                            ),
                          ),
                        ),
                      // Tab buttons
                      Padding(
                        padding: const EdgeInsets.all(CompanionSectionNav._inset),
                        child: Row(
                          children: [
                            for (final (index, item) in widget.items.indexed)
                              Expanded(
                                child: _NavTabButton(
                                  item: item,
                                  dot: widget.dots.contains(index),
                                  selected: index == activeSlot,
                                  activeColor: activeColor,
                                  idleColor: idleColor,
                                  onTap: () => _pick(index),
                                ),
                              ),
                          ],
                        ),
                      ),
                    ],
                  ),
                );
              },
            ),
          ),
        ),
      ),
    );
  }
}

class _NavTabButton extends StatelessWidget {
  const _NavTabButton({
    required this.item,
    required this.dot,
    required this.selected,
    required this.activeColor,
    required this.idleColor,
    required this.onTap,
  });

  final CompanionSectionItem item;
  final bool dot;
  final bool selected;
  final Color activeColor;
  final Color idleColor;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final fluid = AppMotion.fluid(context);
    final duration = AppMotion.of(context, AppMotion.quick);
    final icon = selected ? (item.activeIcon ?? item.icon) : item.icon;
    final color = selected ? activeColor : idleColor;

    return Semantics(
      selected: selected,
      button: true,
      inMutuallyExclusiveGroup: true,
      label: item.label,
      onTap: onTap,
      excludeSemantics: true,
      child: Pressable(
        scale: 0.94,
        haptic: false,
        onTap: onTap,
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            AnimatedScale(
              scale: selected ? 1.07 : 1.0,
              duration: fluid ? AppMotion.popCurve.duration : duration,
              curve: fluid ? AppMotion.popCurve : AppMotion.enter,
              child: Stack(
                clipBehavior: Clip.none,
                children: [
                  AnimatedSwitcher(
                    duration: duration,
                    child: Icon(icon, key: ValueKey((icon, selected)), size: 20, color: color),
                  ),
                  if (dot)
                    PositionedDirectional(
                      top: -1,
                      end: -3,
                      child: DecoratedBox(
                        decoration: BoxDecoration(color: activeColor, shape: BoxShape.circle),
                        child: const SizedBox.square(dimension: 6),
                      ),
                    ),
                ],
              ),
            ),
            const SizedBox(height: 3),
            AnimatedDefaultTextStyle(
              duration: duration,
              style: theme.textTheme.labelSmall!.copyWith(
                color: color,
                fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
                fontSize: 11,
                height: 1.15,
              ),
              child: Text(item.label, maxLines: 1, overflow: TextOverflow.ellipsis),
            ),
          ],
        ),
      ),
    );
  }
}

/// One of the panel's shortcut tiles.
typedef CompanionPanelTile = ({IconData icon, String label, VoidCallback onTap, int tint});

/// The places people go most, side by side: color-coded glass tiles with gentle
/// identity tints and spring press feedback.
class CompanionPanelTiles extends StatelessWidget {
  const CompanionPanelTiles({super.key, required this.tiles});

  final List<CompanionPanelTile> tiles;

  @override
  Widget build(BuildContext context) {
    if (tiles.isEmpty) return const SizedBox.shrink();
    final theme = Theme.of(context);
    final colors = DshColors.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(kSheetGutter, 0, kSheetGutter, 14),
      child: Row(
        children: [
          for (final (index, tile) in tiles.indexed) ...[
            if (index > 0) const SizedBox(width: 10),
            Expanded(
              child: Pressable(
                onTap: tile.onTap,
                semanticLabel: tile.label,
                child: GlassSurface(
                  tier: GlassTier.card,
                  borderRadius: AppShape.radiusLg,
                  padding: const EdgeInsets.fromLTRB(8, 14, 8, 12),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Container(
                        width: 40,
                        height: 40,
                        decoration: BoxDecoration(
                          color: colors.identity[tile.tint % colors.identity.length],
                          shape: BoxShape.circle,
                        ),
                        child: Icon(
                          tile.icon,
                          size: 20,
                          color: colors.onIdentity[tile.tint % colors.onIdentity.length],
                        ),
                      ),
                      const SizedBox(height: 9),
                      Text(
                        tile.label,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.labelMedium?.copyWith(
                          color: theme.colorScheme.onSurface,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

/// A roster cover as its row decodes it. The one in the room keeps the same
/// path when another moves in, so her page drops it before a new roster shows.
ImageProvider companionRosterCover(File file) => ResizeImage(FileImage(file), width: 96);

/// One of the companions on this phone, in her page's 伙伴 group: her cover
/// (or her initial), her name, an active capsule on the one in the room.
class CompanionRosterRow extends StatelessWidget {
  const CompanionRosterRow({
    super.key,
    required this.name,
    required this.active,
    this.cover,
    this.subtitle,
    this.onTap,
    this.onMore,
  });

  final String name;
  final bool active;
  final File? cover;
  final String? subtitle;
  final VoidCallback? onTap;
  final VoidCallback? onMore;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final colors = DshColors.of(context);
    final dark = theme.brightness == Brightness.dark;
    final initial = name.characters.firstOrNull ?? '';
    return InkWell(
      onTap: active ? null : onTap,
      onLongPress: onMore,
      splashFactory: rowSplash(context),
      highlightColor: scheme.onSurface.withValues(alpha: 0.05),
      child: ConstrainedBox(
        constraints: BoxConstraints(
          minHeight: subtitle == null ? SettingsMetrics.rowHeight : SettingsMetrics.rowHeightTwoLine,
        ),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(SettingsMetrics.inset, 6, SettingsMetrics.trailingPad, 6),
          child: Row(
            children: [
              Container(
                width: SettingsMetrics.icon + 4,
                height: SettingsMetrics.icon + 4,
                padding: const EdgeInsets.all(1.5),
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  border: Border.all(
                    color: active ? scheme.primary : scheme.outlineVariant.withValues(alpha: 0.5),
                    width: active ? 1.5 : 0.7,
                  ),
                ),
                child: ClipOval(
                  child: switch (cover) {
                    final file? => Image(
                      image: companionRosterCover(file),
                      fit: BoxFit.cover,
                      errorBuilder: (_, _, _) => _Initial(initial),
                    ),
                    null => _Initial(initial),
                  },
                ),
              ),
              const SizedBox(width: SettingsMetrics.iconGap),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: settingsTitleStyle(context)?.copyWith(
                        color: scheme.onSurface,
                        fontWeight: active ? FontWeight.w600 : FontWeight.w400,
                      ),
                    ),
                    if (subtitle case final sub?) ...[
                      const SizedBox(height: 1),
                      Text(
                        sub,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: active ? scheme.primary : colors.textTertiary,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              if (active) ...[
                const SizedBox(width: 8),
                Container(
                  width: 24,
                  height: 24,
                  decoration: BoxDecoration(
                    color: scheme.primary.withValues(alpha: dark ? 0.22 : 0.14),
                    shape: BoxShape.circle,
                  ),
                  child: Icon(AppIcons.selected, size: 14, color: scheme.primary),
                ),
              ],
              if (onMore case final more?)
                IconButton(
                  tooltip: context.l10n.companionMenu,
                  icon: Icon(AppIcons.more, size: 20, color: scheme.onSurfaceVariant),
                  onPressed: more,
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class _Initial extends StatelessWidget {
  const _Initial(this.letter);

  final String letter;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return ColoredBox(
      color: scheme.primaryContainer,
      child: Center(
        child: Text(
          letter,
          style: Theme.of(context).textTheme.labelLarge?.copyWith(
            fontWeight: FontWeight.w600,
            color: scheme.onPrimaryContainer,
          ),
        ),
      ),
    );
  }
}
