// Merges `ui.json` `emptyState.suggestions`, built-in default suggestions, and
// plugin `emptyState.starters` for the active backend, capped at
// [NativeLimits.startersTotal] (6). Shared by DSH and external-agent empty states.

import 'dart:async';

import 'package:dsh_client/dsh_client.dart' show DshGoScope;
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../plugins/native/native_model.dart';
import '../../../plugins/native/native_state.dart';
import '../../../ui_config/ui_config_model.dart';
import '../../../ui_config/ui_config_state.dart';
import '../../chat/empty_actions.dart' show SuggestionTint;
import '../../chat/empty_state.dart' show ChatSuggestion;
import '../../theme/app_icons.dart';
import 'native_taps.dart';

/// Builds the empty-state starter suggestions for [backend]:
/// - `ui.json` `emptyState.suggestions` replace [defaults] when non-empty;
/// - enabled plugin `emptyState.starters` matching [backend] fill remaining room
///   up to [NativeLimits.startersTotal] (6).
List<ChatSuggestion> mergedEmptyStateSuggestions(
  BuildContext context,
  WidgetRef ref, {
  required List<ChatSuggestion> defaults,
  String backend = 'dsh',
  String? sessionId,
}) {
  final uiSuggestions = ref.watch(uiOverridesProvider.select((o) => o.config.suggestions));
  final starters = ref.watch(nativeEmptyStateStartersProvider(backend));

  final out = <ChatSuggestion>[];
  const tints = SuggestionTint.values;

  if (uiSuggestions != null && uiSuggestions.isNotEmpty) {
    for (final (i, item) in uiSuggestions.indexed) {
      if (out.length >= NativeLimits.startersTotal) break;
      if (item.action is UiCommandAction && (sessionId == null || backend != 'dsh')) continue;
      final prompt = item.action is UiSendAction ? (item.action as UiSendAction).text : '';
      out.add(
        ChatSuggestion(
          AppIcons.tip,
          item.title,
          prompt,
          detail: item.subtitle,
          tint: tints[i % tints.length],
          onTap: () => unawaited(runUiAction(context, ref, item.action)),
        ),
      );
    }
  } else {
    out.addAll(defaults.take(NativeLimits.startersTotal));
  }

  for (final starter in starters) {
    if (out.length >= NativeLimits.startersTotal) break;
    final source = ref.watch(nativePluginTitleProvider(starter.package));
    final action = NativeAction(
      package: starter.package,
      surface: NativeSurface.emptyStateStarters,
      id: starter.id,
      label: starter.title,
      icon: starter.icon,
      subtitle: starter.subtitle,
      panel: starter.panel,
      effects: starter.effects,
      backends: starter.backends,
    );
    out.add(
      ChatSuggestion(
        starter.icon ?? AppIcons.plugin,
        starter.title,
        '',
        detail: starter.subtitle,
        tint: tints[out.length % tints.length],
        source: source,
        onTap: () => unawaited(
          runNativeAction(context, ref, action, scope: DshGoScope(sessionId: sessionId, backend: backend)),
        ),
      ),
    );
  }

  return out;
}
