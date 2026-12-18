// Desktop clipboard attachment paste for text editors (Composer & HiveInput):
// intercepts Ctrl+V / Cmd+V / Shift+Insert and the editor's right-click Paste
// item, attaching copied images or files when present and falling back to
// Flutter's normal text paste otherwise.

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'desktop_title_bar.dart' show desktopUsesMeta;

/// True for a single desktop paste key press (Ctrl+V / Cmd+V / Shift+Insert).
/// Repeat events are ignored so holding Ctrl+V never duplicates attachments.
bool isDesktopPasteKeyEvent(KeyEvent event) {
  if (event is! KeyDownEvent) return false;
  final keys = HardwareKeyboard.instance;
  final key = event.logicalKey;
  if (key == LogicalKeyboardKey.keyV) {
    final mod = desktopUsesMeta
        ? keys.isMetaPressed && !keys.isControlPressed
        : keys.isControlPressed && !keys.isMetaPressed;
    return mod && !keys.isAltPressed && !keys.isShiftPressed;
  }
  if (!desktopUsesMeta && key == LogicalKeyboardKey.insert) {
    return keys.isShiftPressed && !keys.isControlPressed && !keys.isAltPressed && !keys.isMetaPressed;
  }
  return false;
}

/// Runs [onPasteAttachment]; if the clipboard held no attachment (returned
/// `false`), falls back to [EditableTextState.pasteText].
Future<void> performDesktopPaste({
  required EditableTextState? editable,
  required Future<bool> Function() onPasteAttachment,
  required SelectionChangedCause cause,
}) async {
  final handled = await onPasteAttachment();
  if (!handled && editable != null && editable.mounted) {
    unawaited(editable.pasteText(cause));
  }
}

/// TextField `contextMenuBuilder` that keeps the standard platform menu while
/// routing Paste through [onPasteAttachment] and showing Paste even when the
/// clipboard holds only an image or files (no plain text).
Widget buildDesktopPasteContextMenu(
  BuildContext context,
  EditableTextState editableTextState, {
  required Future<bool> Function() onPasteAttachment,
  Future<bool> Function()? hasAttachment,
}) => _DesktopPasteContextMenu(
  editableTextState: editableTextState,
  onPasteAttachment: onPasteAttachment,
  hasAttachment: hasAttachment,
);

class _DesktopPasteContextMenu extends StatefulWidget {
  const _DesktopPasteContextMenu({
    required this.editableTextState,
    required this.onPasteAttachment,
    this.hasAttachment,
  });

  final EditableTextState editableTextState;
  final Future<bool> Function() onPasteAttachment;
  final Future<bool> Function()? hasAttachment;

  @override
  State<_DesktopPasteContextMenu> createState() => _DesktopPasteContextMenuState();
}

class _DesktopPasteContextMenuState extends State<_DesktopPasteContextMenu> {
  bool _extraPaste = false;

  @override
  void initState() {
    super.initState();
    final hasPaste = widget.editableTextState.contextMenuButtonItems.any(
      (item) => item.type == ContextMenuButtonType.paste,
    );
    if (!hasPaste && widget.hasAttachment != null) {
      unawaited(_probeAttachment());
    }
  }

  Future<void> _probeAttachment() async {
    final available = await widget.hasAttachment!();
    if (available && mounted) {
      setState(() => _extraPaste = true);
    }
  }

  void _handlePaste() {
    ContextMenuController.removeAny();
    unawaited(
      performDesktopPaste(
        editable: widget.editableTextState,
        onPasteAttachment: widget.onPasteAttachment,
        cause: SelectionChangedCause.toolbar,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final base = widget.editableTextState.contextMenuButtonItems;
    final items = <ContextMenuButtonItem>[];
    var sawPaste = false;
    for (final item in base) {
      if (item.type == ContextMenuButtonType.paste) {
        sawPaste = true;
        items.add(ContextMenuButtonItem(onPressed: _handlePaste, label: item.label, type: item.type));
      } else {
        items.add(item);
      }
    }
    if (!sawPaste && _extraPaste) {
      final insertAt = items.indexWhere((item) => item.type == ContextMenuButtonType.selectAll);
      final pasteItem = ContextMenuButtonItem(onPressed: _handlePaste, type: ContextMenuButtonType.paste);
      if (insertAt >= 0) {
        items.insert(insertAt, pasteItem);
      } else {
        items.add(pasteItem);
      }
    }
    return AdaptiveTextSelectionToolbar.buttonItems(
      anchors: widget.editableTextState.contextMenuAnchors,
      buttonItems: items,
    );
  }
}
