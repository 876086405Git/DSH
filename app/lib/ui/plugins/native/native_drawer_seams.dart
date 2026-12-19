// Plugin-contributed shell seams (NA v1.5):
// - `quickPanel.entries` inside the right-hand Quick Panel;
// - `drawer.shortcuts` above the conversation list (honouring pins & cap);
// - `drawer.sessionBadge` isolated per-row badge slot with fine-grained `.select`.

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../feel/feel.dart';
import '../../../l10n/l10n.dart';
import '../../../plugins/native/native_icons.dart';
import '../../../plugins/native/native_model.dart';
import '../../../plugins/native/native_state.dart';
import '../../../plugins/native/native_surface.dart';
import '../../../state/hosts_state.dart';
import '../../common/pressable.dart';
import '../../common/status_chip.dart';
import '../../shell/drawer/session_tile.dart' show DrawerEyebrow;
import '../../theme/app_icons.dart';
import '../../theme/theme.dart';
import 'native_taps.dart' show nativeControlKey, nativeWorkOfProvider, runNativeAction;

// ── Quick panel entries (`quickPanel.entries`) ───────────────────────────────

/// Plugin entries appended below built-in destinations in [QuickPanel] when no
/// conversation is open. Returns an empty list without contributions.
List<Widget> nativeQuickPanelEntries(
  BuildContext context,
  WidgetRef ref, {
  VoidCallback? onClose,
}) {
  final entries = ref.watch(nativeQuickPanelEntriesProvider);
  if (entries.isEmpty) return const [];
  return [
    DrawerEyebrow(context.l10n.plugslotsQuickPanelSection),
    for (final action in entries)
      NativeQuickPanelEntryTile(
        key: ValueKey('quick-panel-plugin|${action.package}|${action.id}'),
        action: action,
        onClose: onClose,
      ),
  ];
}

class NativeQuickPanelEntryTile extends ConsumerWidget {
  const NativeQuickPanelEntryTile({super.key, required this.action, this.onClose});

  final NativeAction action;
  final VoidCallback? onClose;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final colors = DshColors.of(context);
    final work = action.effects.isEmpty && action.panel == null
        ? ref.watch(nativeWorkOfProvider(nativeControlKey(action.package, action.surface, action.id)))
        : null;
    final busy = work != null;
    final subtitle = busy ? (work.label ?? context.l10n.plugslotsWorking) : action.subtitle;
    void tap() => unawaited(runNativeAction(context, ref, action, onReveal: onClose));

    return Semantics(
      button: true,
      label: [action.label, ?subtitle].join(context.l10n.shellSemanticsSeparator),
      onTap: busy ? null : tap,
      excludeSemantics: true,
      child: Pressable(
        scale: 0.985,
        behavior: HitTestBehavior.translucent,
        child: InkWell(
          onTap: busy ? null : tap,
          splashFactory: rowSplash(context),
          customBorder: Squircle.border(AppShape.md),
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 48),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
              child: Row(
                children: [
                  Icon(action.icon ?? AppIcons.plugin, size: 20, color: theme.colorScheme.onSurfaceVariant),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          action.label,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.bodyLarge?.copyWith(fontSize: 15, height: 1.4),
                        ),
                        if (subtitle != null && subtitle.isNotEmpty)
                          Text(
                            subtitle,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.bodySmall?.copyWith(color: colors.textTertiary),
                          ),
                      ],
                    ),
                  ),
                  if (busy) ...[
                    const SizedBox(width: 8),
                    const SizedBox.square(dimension: 16, child: CircularProgressIndicator(strokeWidth: 1.8)),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

// ── Drawer shortcuts (`drawer.shortcuts`) ────────────────────────────────────

/// Plugin shortcut rows in the sessions drawer, sorted by pinned plugins first
/// and capped at [NativeLimits.drawerShortcutsTotal]. Draws nothing when empty.
class NativeDrawerShortcuts extends ConsumerWidget {
  const NativeDrawerShortcuts({super.key, required this.onClose});

  final VoidCallback onClose;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final shortcuts = ref.watch(nativeDrawerShortcutsProvider);
    if (shortcuts.isEmpty) return const SizedBox.shrink();
    final capped = shortcuts.take(NativeLimits.drawerShortcutsTotal);
    return Column(
      key: const ValueKey('drawer-plugin-shortcuts'),
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final action in capped)
          _DrawerShortcutRow(
            key: ValueKey('drawer-shortcut|${action.package}|${action.id}'),
            action: action,
            onClose: onClose,
          ),
      ],
    );
  }
}

class _DrawerShortcutRow extends ConsumerWidget {
  const _DrawerShortcutRow({super.key, required this.action, required this.onClose});

  final NativeAction action;
  final VoidCallback onClose;

  Future<void> _togglePin(BuildContext context, WidgetRef ref, bool currentlyPinned) async {
    Feel.press();
    final host = ref.read(activeHostProvider);
    final ok = await ref
        .read(nativeSurfacePinsProvider.notifier)
        .setPinned(host, action.package, NativeSurface.drawerShortcuts, !currentlyPinned);
    if (!ok && context.mounted) {
      ScaffoldMessenger.maybeOf(context)
        ?..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(
            content: Text(context.l10n.plugslotsPinLimit(NativeSurface.drawerShortcuts.maxPins)),
            duration: const Duration(seconds: 2),
          ),
        );
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final colors = DshColors.of(context);
    final pinned = ref.watch(nativeSurfacePinnedProvider((action.package, NativeSurface.drawerShortcuts)));
    final work = action.effects.isEmpty && action.panel == null
        ? ref.watch(nativeWorkOfProvider(nativeControlKey(action.package, action.surface, action.id)))
        : null;
    final busy = work != null;
    final shape = Squircle.border(AppShape.md);
    void tap() => unawaited(runNativeAction(context, ref, action, onReveal: onClose));

    return Padding(
      padding: const EdgeInsets.fromLTRB(10, 0, 10, 4),
      child: Semantics(
        button: true,
        label: [
          action.label,
          if (pinned) context.l10n.shellPinned,
        ].join(context.l10n.shellSemanticsSeparator),
        onTap: busy ? null : tap,
        excludeSemantics: true,
        child: Pressable(
          scale: 0.985,
          behavior: HitTestBehavior.translucent,
          child: Material(
            type: MaterialType.transparency,
            child: InkWell(
              onTap: busy ? null : tap,
              onLongPress: () => unawaited(_togglePin(context, ref, pinned)),
              splashFactory: rowSplash(context),
              customBorder: shape,
              child: ConstrainedBox(
                constraints: const BoxConstraints(minHeight: 44),
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 10),
                  child: Row(
                    children: [
                      Icon(action.icon ?? AppIcons.plugin, size: 20, color: scheme.onSurfaceVariant),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          action.label,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.bodyLarge?.copyWith(
                            fontSize: 15,
                            height: 1.4,
                            color: scheme.onSurface,
                            fontWeight: FontWeight.w500,
                          ),
                        ),
                      ),
                      if (pinned) ...[
                        const SizedBox(width: 8),
                        Icon(
                          AppIcons.pinActive,
                          key: ValueKey('drawer-shortcut-pin|${action.package}|${action.id}'),
                          size: 13,
                          color: colors.textTertiary,
                        ),
                      ],
                      if (busy) ...[
                        const SizedBox(width: 8),
                        const SizedBox.square(dimension: 16, child: CircularProgressIndicator(strokeWidth: 1.8)),
                      ],
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

// ── Session list badge (`drawer.sessionBadge`) ───────────────────────────────

/// Fine-grained badge slot mounted inside a visible [SessionTile].
///
/// Only subscribes when at least one active plugin declares
/// `drawer.sessionBadge`, and reads solely [sessionId]'s entry via
/// [nativeSessionBadgeProvider] so updates to one session never rebuild
/// [SessionTile] or unaffected rows.
class NativeSessionBadgeSlot extends ConsumerWidget {
  const NativeSessionBadgeSlot({super.key, required this.sessionId});

  final String sessionId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final hasBadgePlugins = ref.watch(
      nativeContributionsProvider.select(
        (c) => c.plugins.any((p) => p.native && p.drawerSessionBadges.isNotEmpty),
      ),
    );
    if (!hasBadgePlugins) return const SizedBox.shrink();
    final badge = ref.watch(nativeSessionBadgeProvider(sessionId));
    if (badge == null) return const SizedBox.shrink();

    final tone = _badgeTone(badge.tone);
    final (bg, fg) = StatusChip.colorsFor(context, tone);
    final icon = nativeIcon(badge.icon);
    final style = Theme.of(context).textTheme.labelSmall?.copyWith(
      color: fg,
      height: 1.15,
      fontWeight: FontWeight.w500,
    );

    return Padding(
      padding: const EdgeInsets.only(left: 8),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 84),
        child: DecoratedBox(
          key: ValueKey('session-badge-$sessionId'),
          decoration: ShapeDecoration(color: bg, shape: const StadiumBorder()),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (icon != null) ...[
                  Icon(icon, size: 11, color: fg),
                  const SizedBox(width: 3),
                ],
                Flexible(
                  child: Text(
                    badge.text,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: style,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  static StatusTone _badgeTone(String? tone) => switch (tone) {
    'ok' || 'success' || 'good' => StatusTone.ok,
    'warn' || 'warning' => StatusTone.warn,
    'error' || 'danger' => StatusTone.error,
    'info' || 'accent' || 'busy' => StatusTone.busy,
    _ => StatusTone.idle,
  };
}
