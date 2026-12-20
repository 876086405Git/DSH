// Lightweight message context for declarative plugin blocks (`message.fences`)
// inside `MarkdownBody` across both DSH and external-agent chat lists, without
// coupling to `DshUiScope`.

import 'package:flutter/widgets.dart';

/// Identifies the conversation, message and backend a rendered reply belongs to.
class NativeMessageScope extends InheritedWidget {
  const NativeMessageScope({
    super.key,
    required this.sessionId,
    required this.messageId,
    this.backend = 'dsh',
    required super.child,
  });

  final String? sessionId;
  final String messageId;
  final String backend;

  static NativeMessageScope? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<NativeMessageScope>();

  @override
  bool updateShouldNotify(NativeMessageScope oldWidget) =>
      oldWidget.sessionId != sessionId || oldWidget.messageId != messageId || oldWidget.backend != backend;
}
