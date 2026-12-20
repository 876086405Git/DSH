// The plugins' items for a message (`message.actions`): menu groups under each
// plugin's name for assistant/user menus, and inline toolbar buttons for a text
// selection. A tap goes to the plugin with the message's id; what comes back
// runs within 3 s.

import 'dart:async';

import 'package:dsh_client/dsh_client.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../plugins/native/native_model.dart';
import '../../../plugins/native/native_state.dart';
import '../../../state/chat_state.dart';
import '../../chat/widgets/message_menu.dart';
import '../../theme/app_icons.dart';
import 'native_message_scope.dart';
import 'native_taps.dart';

({NativeComposerScope scope, String sessionId, String backend, List<NativePlugin> plugins, String messageId})? _resolve(
  BuildContext context,
  String? Function(WidgetRef ref, String sessionId) resolveMessageId, {
  Object? item,
}) {
  final msgScope = NativeMessageScope.maybeOf(context);
  final scope = NativeComposerScope.of(context);
  final host = scope?.host;
  final backend = msgScope?.backend ?? (host is NativeBackendComposerHost ? host.backend : 'dsh');
  final sessionId = msgScope?.sessionId ?? host?.sessionId;
  if (scope == null || sessionId == null) return null;
  final ref = scope.ref;
  final plugins = ref.read(nativeMessageActionsForBackendProvider(backend));
  if (plugins.isEmpty) return null;
  final String? messageId;
  if (backend == 'dsh') {
    messageId = resolveMessageId(ref, sessionId);
  } else {
    String? resolved = msgScope?.messageId;
    if ((resolved == null || resolved.isEmpty) && host is NativeBackendComposerHost && item != null) {
      resolved = item is AssistantChatItem
          ? host.replyMessageId(item)
          : item is UserChatItem
          ? host.userMessageId(item)
          : null;
    }
    messageId = resolved;
  }
  if (messageId == null || messageId.isEmpty) return null;
  return (scope: scope, sessionId: sessionId, backend: backend, plugins: plugins, messageId: messageId);
}

void _dispatch(NativeComposerScope scope, NativeAction action, DshGoScope target, String? text) {
  // The message's own context may be gone by now (the list rebuilt or the
  // menu/toolbar closed); the chat screen's stays.
  final host = scope.host.context;
  if (host == null || !host.mounted) return;
  unawaited(runNativeAction(host, scope.ref, action, scope: target, message: text, composer: scope.host));
}

List<MenuGroup> _menuGroups(
  BuildContext context, {
  required String? Function(WidgetRef ref, String sessionId) resolveMessageId,
  Object? item,
  String? text,
}) {
  final resolved = _resolve(context, resolveMessageId, item: item);
  if (resolved == null) return const [];
  final (:scope, :sessionId, :backend, :plugins, :messageId) = resolved;
  final ref = scope.ref;
  final target = DshGoScope(sessionId: sessionId, messageId: messageId, backend: backend == 'dsh' ? null : backend);
  final groups = <MenuGroup>[];
  for (final plugin in plugins) {
    final actions = [
      for (final action in plugin.messageActions)
        if (action.supportsBackend(backend)) action,
    ];
    if (actions.isEmpty) continue;
    groups.add(
      MenuGroup(
        title: ref.read(nativePluginTitleProvider(plugin.package)),
        items: [
          for (final action in actions)
            MenuItem(
              icon: action.icon ?? AppIcons.plugin,
              label: action.label,
              onTap: () => _dispatch(scope, action, target, text),
            ),
        ],
      ),
    );
  }
  return groups;
}

/// The plugin groups of [item]'s menu: none outside the chat screen, for a
/// reply the host hasn't saved yet, or without plugins.
List<MenuGroup> nativeMessageMenuGroups(BuildContext context, AssistantChatItem item, {String? text}) => _menuGroups(
  context,
  item: item,
  resolveMessageId: (ref, sessionId) => ref.read(chatProvider(sessionId).notifier).replyMessageId(item),
  text: text,
);

/// The plugin groups of a durable user message's menu.
List<MenuGroup> nativeUserMessageMenuGroups(BuildContext context, UserChatItem item, {String? text}) => _menuGroups(
  context,
  item: item,
  resolveMessageId: (ref, sessionId) => ref.read(chatProvider(sessionId).notifier).userMessageId(item),
  text: text,
);

/// The plugin items for a message's inline text-selection toolbar, passing
/// [selected] as `message` when a plugin invokes `message.actions`.
List<ContextMenuButtonItem> nativeSelectionToolbarItems(
  BuildContext context, {
  required String? Function(WidgetRef ref, String sessionId) resolveMessageId,
  required String selected,
  required VoidCallback clearSelection,
}) {
  final resolved = _resolve(context, resolveMessageId);
  if (resolved == null) return const [];
  final (:scope, :sessionId, :backend, :plugins, :messageId) = resolved;
  final target = DshGoScope(sessionId: sessionId, messageId: messageId, backend: backend == 'dsh' ? null : backend);
  return [
    for (final plugin in plugins)
      for (final action in plugin.messageActions)
        if (action.supportsBackend(backend))
          ContextMenuButtonItem(
            label: action.label,
            onPressed: () {
              clearSelection();
              _dispatch(scope, action, target, selected);
            },
          ),
  ];
}
