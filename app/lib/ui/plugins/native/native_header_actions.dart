// Chat header plugin actions (`chat.header.actions`) merged with `ui.json`
// `header.actions` custom items. Sits inside `ChatHeader`'s trailing `fresh`
// row so `_HeaderRow`'s 4-child invariant stays untouched.
//
// Capacity guardrails:
// - Wide (`>= WindowClass.mediumMin`): at most 2 direct circular glass buttons.
// - Narrow (`< WindowClass.mediumMin`): at most 1 direct circular glass button.
// - Remaining actions collapse into a single `⋯` overflow sheet.

import 'dart:async';

import 'package:dsh_client/dsh_client.dart' show DshGoScope;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../l10n/l10n.dart';
import '../../../plugins/native/native_model.dart';
import '../../../plugins/native/native_state.dart';
import '../../../ui_config/ui_config_icons.dart';
import '../../../ui_config/ui_config_model.dart';
import '../../../ui_config/ui_config_state.dart';
import '../../common/app_sheet.dart';
import '../../common/list_page_row.dart';
import '../../shell/adaptive/adaptive_layout.dart' show WindowClass;
import '../../theme/app_icons.dart';
import '../../theme/theme.dart';
import 'native_taps.dart';

/// One resolved button shown in the chat header or its overflow sheet.
@immutable
class _HeaderAction {
  const _HeaderAction({
    required this.id,
    required this.label,
    required this.icon,
    required this.onTap,
    this.source,
    this.busyKey,
  });

  final String id;
  final String label;
  final IconData icon;
  final String? source;
  final String? busyKey;
  final VoidCallback onTap;
}

/// Renders `ui.json` custom header buttons followed by enabled plugin
/// `chat.header.actions` for [backend]. Draws nothing when empty.
class NativeHeaderActions extends ConsumerWidget {
  const NativeHeaderActions({
    super.key,
    required this.sessionId,
    this.backend = 'dsh',
    this.style,
    this.gap = 8.0,
    this.narrow,
  });

  final String? sessionId;
  final String backend;
  final GlassStyle? style;
  final double gap;

  /// Overrides narrow-screen detection (defaults to `< WindowClass.mediumMin`).
  final bool? narrow;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final uiItems = ref.watch(uiOverridesProvider.select((o) => o.config.headerActions));
    final pluginItems = ref.watch(nativeChatHeaderActionsProvider(backend));

    final entries = <_HeaderAction>[];
    if (uiItems != null) {
      for (final item in uiItems) {
        if (item is! UiHeaderCustomItem) continue;
        if (item.action is UiCommandAction && (sessionId == null || backend != 'dsh')) continue;
        entries.add(
          _HeaderAction(
            id: 'ui:${item.id}',
            label: item.label,
            icon: uiConfigIcon(item.icon),
            onTap: () => unawaited(runUiAction(context, ref, item.action)),
          ),
        );
      }
    }
    for (final action in pluginItems) {
      final source = ref.watch(nativePluginTitleProvider(action.package));
      final busyKey = action.effects.isEmpty && action.panel == null
          ? nativeControlKey(action.package, action.surface, action.id, sessionId: sessionId)
          : null;
      entries.add(
        _HeaderAction(
          id: '${action.package}#${action.id}',
          label: action.label,
          icon: action.icon ?? AppIcons.plugin,
          source: source,
          busyKey: busyKey,
          onTap: () => unawaited(
            runNativeAction(context, ref, action, scope: DshGoScope(sessionId: sessionId, backend: backend)),
          ),
        ),
      );
    }

    if (entries.isEmpty) return const SizedBox.shrink();

    // Only read MediaQuery when actions exist so idle headers avoid extra subscriptions.
    final isNarrow = narrow ?? MediaQuery.sizeOf(context).width < WindowClass.mediumMin;
    final directLimit = isNarrow ? 1 : NativeLimits.headerPinnedMax;
    final direct = entries.take(directLimit).toList(growable: false);
    final overflow = entries.length > directLimit ? entries.sublist(directLimit) : const <_HeaderAction>[];

    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        for (final entry in direct)
          Padding(
            padding: EdgeInsets.only(left: gap),
            child: _HeaderActionButton(
              key: ValueKey('native-header-action-${entry.id}'),
              entry: entry,
              style: style,
            ),
          ),
        if (overflow.isNotEmpty)
          Padding(
            padding: EdgeInsets.only(left: gap),
            child: _HeaderOverflowButton(
              key: const ValueKey('native-header-overflow'),
              entries: overflow,
              style: style,
            ),
          ),
      ],
    );
  }
}

class _HeaderActionButton extends ConsumerWidget {
  const _HeaderActionButton({super.key, required this.entry, this.style});

  final _HeaderAction entry;
  final GlassStyle? style;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final colors = Theme.of(context).colorScheme;
    final key = entry.busyKey;
    final work = key == null ? null : ref.watch(nativeWorkOfProvider(key));
    final busy = work != null;
    final cancel = work?.cancel;
    final tooltip = entry.source == null ? entry.label : '${entry.label} · ${l10n.plugslotsPluginSource(entry.source!)}';
    return Semantics(
      button: true,
      label: busy ? '${entry.label} ${work.label ?? l10n.plugslotsWorking}' : entry.label,
      hint: cancel != null
          ? l10n.plugslotsTapToCancel
          : entry.source == null
          ? null
          : l10n.plugslotsPluginSource(entry.source!),
      excludeSemantics: true,
      child: SizedBox.square(
        dimension: 44,
        child: GlassSurface(
          tier: GlassTier.chrome,
          style: style,
          circle: true,
          grouped: true,
          onTap: busy ? cancel : entry.onTap,
          child: Tooltip(
            message: tooltip,
            child: Center(
              child: busy
                  ? SizedBox.square(
                      key: const ValueKey('native-header-action-ring'),
                      dimension: 16,
                      child: CircularProgressIndicator(strokeWidth: 1.8, color: colors.onSurfaceVariant),
                    )
                  : Icon(entry.icon, size: 20, color: colors.onSurface),
            ),
          ),
        ),
      ),
    );
  }
}

class _HeaderOverflowButton extends StatelessWidget {
  const _HeaderOverflowButton({super.key, required this.entries, this.style});

  final List<_HeaderAction> entries;
  final GlassStyle? style;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final colors = Theme.of(context).colorScheme;
    return Semantics(
      button: true,
      label: l10n.plugslotsHeaderMore,
      excludeSemantics: true,
      child: SizedBox.square(
        dimension: 44,
        child: GlassSurface(
          tier: GlassTier.chrome,
          style: style,
          circle: true,
          grouped: true,
          onTap: () => unawaited(_openSheet(context)),
          child: Tooltip(
            message: l10n.plugslotsHeaderMore,
            child: Center(child: Icon(AppIcons.more, size: 20, color: colors.onSurface)),
          ),
        ),
      ),
    );
  }

  Future<void> _openSheet(BuildContext context) async {
    final chosen = await showAppSheet<_HeaderAction>(
      context,
      builder: (sheet) {
        final l10n = sheet.l10n;
        return SafeArea(
          top: false,
          child: SingleChildScrollView(
            padding: const EdgeInsets.only(bottom: 16),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                SheetHeader(l10n.plugslotsHeaderMore),
                SheetGroup(
                  children: [
                    for (final entry in entries)
                      ListPageRow(
                        key: ValueKey('native-header-overflow-${entry.id}'),
                        icon: entry.icon,
                        title: entry.label,
                        subtitle: entry.source == null ? null : l10n.plugslotsPluginSource(entry.source!),
                        chevron: false,
                        onTap: () => Navigator.of(sheet).pop(entry),
                      ),
                  ],
                ),
              ],
            ),
          ),
        );
      },
    );
    if (chosen != null && context.mounted) chosen.onTap();
  }
}
