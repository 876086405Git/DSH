// Plugin-contributed settings rows (`settings.items`, NA v1.5) for the
// Settings hub: toggle, select, action and panel rows with a mandatory source
// badge (never `danger`), per-group folding past five items, and one shared
// host-level values stream per plugin with optimistic updates and rollback.

import 'dart:async';

import 'package:dsh_client/dsh_client.dart' show DshGoSurfaces;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../feel/feel.dart';
import '../../../l10n/l10n.dart';
import '../../../plugins/native/native_model.dart';
import '../../../plugins/native/native_state.dart';
import '../../../plugins/native/native_surface.dart';
import '../../common/app_sheet.dart';
import '../../settings/settings_widgets.dart';
import '../../shell/page_frame.dart';
import '../../theme/app_icons.dart';
import '../../theme/theme.dart';
import 'native_panel.dart' show openNativePanel;
import 'native_taps.dart' show nativeControlKey, nativeWorkOfProvider, runNativeAction, runNativeTap;

/// Maximum plugin rows shown inline in one settings group before folding the
/// rest into 「更多插件设置」.
const kNativeSettingsFoldLimit = 5;

/// Plugin `settings.items` rows for [groups] (e.g. `['ai']`, or
/// `['plugins', 'phone']` on desktop where mobile-only `phone` settings fold
/// into plugins). Returns an empty list when no plugins contribute here.
List<Widget> nativeSettingsItems(
  BuildContext context,
  WidgetRef ref, {
  required List<String> groups,
  required int tint,
}) {
  final items = <NativeSettingsItem>[
    for (final group in groups) ...ref.watch(nativeSettingsItemsInGroupProvider(group)),
  ];
  if (items.isEmpty) return const [];
  if (items.length <= kNativeSettingsFoldLimit) {
    return [
      for (final item in items)
        NativeSettingsItemTile(
          key: ValueKey('native-settings-item|${item.package}|${item.id}'),
          item: item,
          tint: tint,
        ),
    ];
  }
  final visible = items.take(kNativeSettingsFoldLimit);
  final overflowCount = items.length - kNativeSettingsFoldLimit;
  final groupKey = groups.join('+');
  return [
    for (final item in visible)
      NativeSettingsItemTile(
        key: ValueKey('native-settings-item|${item.package}|${item.id}'),
        item: item,
        tint: tint,
      ),
    SettingsTile(
      key: ValueKey('native-settings-more|$groupKey'),
      icon: AppIcons.plugin,
      tint: tint,
      title: context.l10n.plugslotsMoreSettings,
      value: Text(
        '$overflowCount',
        style: AppType.tabular(Theme.of(context).textTheme.bodyMedium!),
      ),
      onTap: () => Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => NativeMoreSettingsPage(groups: groups, tint: tint),
        ),
      ),
    ),
  ];
}

/// Secondary page listing folded plugin settings rows beyond
/// [kNativeSettingsFoldLimit] for [groups].
class NativeMoreSettingsPage extends ConsumerWidget {
  const NativeMoreSettingsPage({super.key, required this.groups, required this.tint});

  final List<String> groups;
  final int tint;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final items = <NativeSettingsItem>[
      for (final group in groups) ...ref.watch(nativeSettingsItemsInGroupProvider(group)),
    ];
    final overflow = items.skip(kNativeSettingsFoldLimit).toList(growable: false);
    return AppPage.list(
      title: context.l10n.plugslotsMoreSettings,
      children: [
        if (overflow.isNotEmpty)
          SettingsSection(
            children: [
              for (final item in overflow)
                NativeSettingsItemTile(
                  key: ValueKey('native-settings-item|${item.package}|${item.id}'),
                  item: item,
                  tint: tint,
                ),
            ],
          ),
      ],
    );
  }
}

/// One plugin-contributed settings row: `toggle`, `select`, `action`, or
/// `panel`. Always carries a source badge naming its plugin and never renders
/// with `danger: true`.
class NativeSettingsItemTile extends ConsumerStatefulWidget {
  const NativeSettingsItemTile({super.key, required this.item, required this.tint});

  final NativeSettingsItem item;
  final int tint;

  @override
  ConsumerState<NativeSettingsItemTile> createState() => _NativeSettingsItemTileState();
}

class _NativeSettingsItemTileState extends ConsumerState<NativeSettingsItemTile> {
  bool _hasOptimistic = false;
  Object? _optimisticValue;
  Object? _optimisticBase;
  bool _pending = false;

  NativeSettingsItem get _item => widget.item;

  @override
  void didUpdateWidget(NativeSettingsItemTile oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.item.package != widget.item.package || oldWidget.item.id != widget.item.id) {
      _hasOptimistic = false;
      _optimisticValue = null;
      _optimisticBase = null;
      _pending = false;
    }
  }

  Object? _extractValue(Object? raw) {
    if (raw is Map) {
      if (_item.kind == 'toggle') {
        if (raw['checked'] is bool) return raw['checked'];
        if (raw['value'] is bool) return raw['value'];
        return null;
      }
      if (raw['value'] is String) return raw['value'];
      return null;
    }
    if (_item.kind == 'toggle') return raw is bool ? raw : null;
    if (_item.kind == 'select') return raw is String ? raw : null;
    return null;
  }

  String? _extractSubtitle(Object? raw) {
    if (raw is Map && raw['subtitle'] is String) {
      final text = (raw['subtitle'] as String).trim();
      if (text.isNotEmpty) return text;
    }
    return _item.subtitle;
  }

  bool _currentToggle(Object? liveValue) {
    final fallback = _item.defaultValue is bool ? _item.defaultValue! as bool : false;
    final server = liveValue is bool ? liveValue : fallback;
    if (!_hasOptimistic) return server;
    if (liveValue != _optimisticBase) return server;
    return _optimisticValue is bool ? _optimisticValue! as bool : server;
  }

  String? _currentSelect(Object? liveValue) {
    final fallback = _item.defaultValue is String
        ? _item.defaultValue! as String
        : _item.options.firstOrNull?.value;
    final server = liveValue is String && _item.options.any((o) => o.value == liveValue) ? liveValue : fallback;
    if (!_hasOptimistic) return server;
    if (liveValue != _optimisticBase) return server;
    return _optimisticValue is String ? _optimisticValue! as String : server;
  }

  String _optionLabel(String? value, Object? raw) {
    if (raw is Map && raw['valueLabel'] is String) {
      final label = (raw['valueLabel'] as String).trim();
      if (label.isNotEmpty) return label;
    }
    if (value != null) {
      final match = _item.options.where((o) => o.value == value).firstOrNull;
      if (match != null) return match.label;
    }
    return _item.options.firstOrNull?.label ?? '';
  }

  NativeSurfaceKey? _liveSettingsTarget() {
    if (!_item.live) return null;
    final key = NativeSurfaceKey(
      package: _item.package,
      surface: NativeSurface.settingsItems,
      id: DshGoSurfaces.settingsItems,
    );
    if (!ref.exists(nativeSurfaceProvider(key))) return null;
    final state = ref.read(nativeSurfaceProvider(key));
    return !state.offline && state.failure == null ? key : null;
  }

  Future<void> _submitValue(Object nextValue, Object? liveValue) async {
    if (_pending) return;
    setState(() {
      _hasOptimistic = true;
      _optimisticValue = nextValue;
      _optimisticBase = liveValue;
      _pending = true;
    });
    final ok = await runNativeTap(
      context,
      ref,
      package: _item.package,
      surface: NativeSurface.settingsItems,
      id: _item.id,
      value: nextValue,
      target: _liveSettingsTarget(),
    );
    if (!mounted) return;
    setState(() {
      _pending = false;
      if (!ok) {
        _hasOptimistic = false;
        _optimisticValue = null;
        _optimisticBase = null;
      }
    });
  }

  Future<void> _pickOption(String? current, Object? liveValue) async {
    final picked = await showAppSheet<String>(
      context,
      isScrollControlled: true,
      builder: (sheet) => SafeArea(
        top: false,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              SheetHeader(_item.label),
              SheetGroup(
                children: [
                  for (final option in _item.options)
                    ListTile(
                      key: ValueKey('native-settings-option|${_item.package}|${_item.id}|${option.value}'),
                      title: Text(option.label),
                      trailing: option.value == current ? const Icon(AppIcons.selected, size: 18) : null,
                      onTap: () => Navigator.pop(sheet, option.value),
                    ),
                ],
              ),
              const SizedBox(height: 12),
            ],
          ),
        ),
      ),
    );
    if (!mounted || picked == null || picked == current) return;
    await _submitValue(picked, liveValue);
  }

  Future<void> _openPanel() async {
    final panelId = _item.panel;
    if (panelId == null) return;
    final plugin = ref.read(nativeContributionsProvider).plugin(_item.package);
    final panel = plugin?.panels.where((p) => p.id == panelId).firstOrNull;
    if (panel == null) return;
    await openNativePanel(context, panel);
  }

  Future<void> _runAction() async {
    if (_item.effects.isNotEmpty) {
      await runNativeAction(
        context,
        ref,
        NativeAction(
          package: _item.package,
          surface: NativeSurface.settingsItems,
          id: _item.id,
          label: _item.label,
          icon: _item.icon,
          effects: _item.effects,
        ),
      );
      return;
    }
    await runNativeTap(
      context,
      ref,
      package: _item.package,
      surface: NativeSurface.settingsItems,
      id: _item.id,
      target: _liveSettingsTarget(),
    );
  }

  @override
  Widget build(BuildContext context) {
    final item = _item;
    final pluginTitle = ref.watch(nativePluginTitleProvider(item.package));
    final sourceLabel = context.l10n.plugslotsPluginSource(pluginTitle);
    // Only subscribe to the host-level settings feed when the plugin registered one (`live == true`).
    final needsValues = item.live && (item.kind == 'toggle' || item.kind == 'select');
    final raw = needsValues
        ? ref.watch(nativeSettingsValuesProvider(item.package).select((values) => values[item.id]))
        : null;
    final liveValue = _extractValue(raw);
    if (_hasOptimistic && !_pending && liveValue != _optimisticBase) {
      _hasOptimistic = false;
      _optimisticValue = null;
      _optimisticBase = null;
    }
    final subtitle = _extractSubtitle(raw);
    final icon = item.icon ?? AppIcons.plugin;
    final badge = _PluginSourceBadge(
      key: ValueKey('native-settings-source|${item.package}|${item.id}'),
      label: sourceLabel,
    );

    switch (item.kind) {
      case 'toggle':
        final checked = _currentToggle(liveValue);
        void toggle(bool next) {
          Feel.toggle(next);
          unawaited(_submitValue(next, liveValue));
        }

        return MergeSemantics(
          child: SettingsTile(
            icon: icon,
            tint: widget.tint,
            // Anti-spoofing: plugin settings rows never render in danger styling.
            danger: false,
            title: item.label,
            subtitle: subtitle,
            value: badge,
            onTap: _pending ? null : () => toggle(!checked),
            trailing: Switch.adaptive(value: checked, onChanged: _pending ? null : toggle),
          ),
        );

      case 'select':
        final selected = _currentSelect(liveValue);
        final selectedLabel = _optionLabel(selected, raw);
        return SettingsTile(
          icon: icon,
          tint: widget.tint,
          danger: false,
          title: item.label,
          subtitle: subtitle,
          value: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 128),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.end,
              mainAxisSize: MainAxisSize.min,
              children: [
                if (selectedLabel.isNotEmpty)
                  Text(selectedLabel, maxLines: 1, overflow: TextOverflow.ellipsis),
                const SizedBox(height: 2),
                badge,
              ],
            ),
          ),
          trailing: _pending
              ? const SizedBox.square(dimension: 16, child: CircularProgressIndicator(strokeWidth: 1.8))
              : null,
          onTap: _pending ? null : () => unawaited(_pickOption(selected, liveValue)),
        );

      case 'panel':
        return SettingsTile(
          icon: icon,
          tint: widget.tint,
          danger: false,
          title: item.label,
          subtitle: subtitle,
          value: badge,
          onTap: () => unawaited(_openPanel()),
        );

      case 'action':
      default:
        final work = item.effects.isEmpty
            ? ref.watch(nativeWorkOfProvider(nativeControlKey(item.package, NativeSurface.settingsItems, item.id)))
            : null;
        final busy = work != null;
        return SettingsTile(
          icon: icon,
          tint: widget.tint,
          danger: false,
          title: item.label,
          subtitle: busy ? (work.label ?? context.l10n.plugslotsWorking) : subtitle,
          value: badge,
          trailing: busy
              ? const SizedBox.square(dimension: 16, child: CircularProgressIndicator(strokeWidth: 1.8))
              : null,
          onTap: busy ? null : () => unawaited(_runAction()),
        );
    }
  }
}

/// Compact source attribution pill so plugin rows are clearly distinct from
/// built-in app settings.
class _PluginSourceBadge extends StatelessWidget {
  const _PluginSourceBadge({super.key, required this.label});

  final String label;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final dark = theme.brightness == Brightness.dark;
    final fill = dark ? Colors.white.withValues(alpha: 0.08) : scheme.onSurface.withValues(alpha: 0.06);
    return ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 112),
      child: DecoratedBox(
        decoration: ShapeDecoration(color: fill, shape: const StadiumBorder()),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
          child: Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: theme.textTheme.labelSmall?.copyWith(
              color: DshColors.of(context).textTertiary,
              height: 1.2,
            ),
          ),
        ),
      ),
    );
  }
}
