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
import 'native_taps.dart';

({NativeComposerScope scope, String sessionId, List<NativePlugin> plugins, String messageId})? _resolve(
  BuildContext context,
  String? Function(WidgetRef ref, String sessionId) resolveMessageId,
) {
  final scope = NativeComposerScope.of(context);
  final sessionId = scope?.host.sessionId;
  if (scope == null || sessionId == null) return null;
  final ref = scope.ref;
  final plugins = ref.read(nativeMessageActionsProvider);
  if (plugins.isEmpty) return null;
  final messageId = resolveMessageId(ref, sessionId);
  if (messageId == null) return null;
  return (scope: scope, sessionId: sessionId, plugins: plugins, messageId: messageId);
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
  String? text,
}) {
  final resolved = _resolve(context, resolveMessageId);
  if (resolved == null) return const [];
  final (:scope, :sessionId, :plugins, :messageId) = resolved;
  final ref = scope.ref;
  final target = DshGoScope(sessionId: sessionId, messageId: messageId);
  return [
    for (final plugin in plugins)
      MenuGroup(
        title: ref.read(nativePluginTitleProvider(plugin.package)),
        items: [
          for (final action in plugin.messageActions)
            MenuItem(
              icon: action.icon ?? AppIcons.plugin,
              label: action.label,
              onTap: () => _dispatch(scope, action, target, text),
            ),
        ],
      ),
  ];
}

/// The plugin groups of [item]'s menu: none outside the chat screen, for a
/// reply the host hasn't saved yet, or without plugins.
List<MenuGroup> nativeMessageMenuGroups(BuildContext context, AssistantChatItem item, {String? text}) => _menuGroups(
  context,
  resolveMessageId: (ref, sessionId) => ref.read(chatProvider(sessionId).notifier).replyMessageId(item),
  text: text,
);

/// The plugin groups of a durable user message's menu.
List<MenuGroup> nativeUserMessageMenuGroups(BuildContext context, UserChatItem item, {String? text}) => _menuGroups(
  context,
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
  final (:scope, :sessionId, :plugins, :messageId) = resolved;
  final target = DshGoScope(sessionId: sessionId, messageId: messageId);
  return [
    for (final plugin in plugins)
      for (final action in plugin.messageActions)
        ContextMenuButtonItem(
          label: action.label,
          onPressed: () {
            clearSelection();
            _dispatch(scope, action, target, selected);
          },
        ),
  ];
}
