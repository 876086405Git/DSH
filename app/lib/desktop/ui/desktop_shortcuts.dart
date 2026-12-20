// The keys of the desktop window (docs/design/desktop.md), and the small sheet that lists
// them (Ctrl+/).

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../l10n/l10n.dart';
import '../../ui/common/app_dialog.dart';
import '../../ui/theme/theme.dart';
import 'desktop_bits.dart';
import 'desktop_layout_state.dart';
import 'desktop_title_bar.dart';

class _Search extends Intent {
  const _Search();
}

class _NewChat extends Intent {
  const _NewChat();
}

class _Section extends Intent {
  const _Section(this.section);

  final DesktopSection section;
}

class _Fold extends Intent {
  const _Fold();
}

class _Settings extends Intent {
  const _Settings();
}

class _Back extends Intent {
  const _Back({this.fromEscape = false});

  final bool fromEscape;
}

class _Help extends Intent {
  const _Help();
}

class _Shortcut<T extends Intent> extends CallbackAction<T> {
  _Shortcut({required super.onInvoke});

  @override
  bool isEnabled(T intent) => !desktopImeComposing();
}

class _BackAction extends Action<_Back> {
  _BackAction(this.onBack);

  final VoidCallback onBack;

  // Never steal Esc while a CJK IME composition window is open.
  @override
  bool isEnabled(_Back intent) => !(intent.fromEscape && desktopImeComposing());

  @override
  Object? invoke(_Back intent) {
    onBack();
    return null;
  }
}

class DesktopShortcuts extends StatefulWidget {
  const DesktopShortcuts({
    super.key,
    required this.onSearch,
    required this.onNewChat,
    required this.onSection,
    required this.onFold,
    required this.onSettings,
    required this.onBack,
    required this.child,
  });

  final VoidCallback onSearch;
  final VoidCallback onNewChat;
  final ValueChanged<DesktopSection> onSection;
  final VoidCallback onFold;
  final VoidCallback onSettings;
  final VoidCallback onBack;
  final Widget child;

  static const _digits = [
    LogicalKeyboardKey.digit1,
    LogicalKeyboardKey.digit2,
    LogicalKeyboardKey.digit3,
    LogicalKeyboardKey.digit4,
  ];

  @override
  State<DesktopShortcuts> createState() => _DesktopShortcutsState();
}

class _DesktopShortcutsState extends State<DesktopShortcuts> {
  int? _backPointer;

  void _onPointerDown(PointerDownEvent event) {
    _backPointer = event.kind == PointerDeviceKind.mouse && event.buttons == kBackMouseButton ? event.pointer : null;
  }

  void _onPointerUp(PointerUpEvent event) {
    if (event.pointer != _backPointer) return;
    _backPointer = null;
    widget.onBack();
  }

  @override
  Widget build(BuildContext context) => Listener(
    behavior: HitTestBehavior.translucent,
    onPointerDown: _onPointerDown,
    onPointerUp: _onPointerUp,
    onPointerCancel: (_) => _backPointer = null,
    child: Shortcuts(
      shortcuts: {
        commandKey(LogicalKeyboardKey.keyK): const _Search(),
        commandKey(LogicalKeyboardKey.keyN): const _NewChat(),
        for (final (i, digit) in DesktopShortcuts._digits.indexed) commandKey(digit): _Section(DesktopSection.values[i]),
        commandKey(LogicalKeyboardKey.keyB): const _Fold(),
        commandKey(LogicalKeyboardKey.comma): const _Settings(),
        commandKey(LogicalKeyboardKey.slash): const _Help(),
        const SingleActivator(LogicalKeyboardKey.escape): const _Back(fromEscape: true),
        const SingleActivator(LogicalKeyboardKey.arrowLeft, alt: true): const _Back(),
        if (desktopUsesMeta) const SingleActivator(LogicalKeyboardKey.bracketLeft, meta: true): const _Back(),
        const SingleActivator(LogicalKeyboardKey.browserBack): const _Back(),
      },
      child: Actions(
        actions: {
          _Search: _Shortcut<_Search>(onInvoke: (_) => widget.onSearch()),
          _NewChat: _Shortcut<_NewChat>(onInvoke: (_) => widget.onNewChat()),
          _Section: _Shortcut<_Section>(onInvoke: (intent) => widget.onSection(intent.section)),
          _Fold: _Shortcut<_Fold>(onInvoke: (_) => widget.onFold()),
          _Settings: _Shortcut<_Settings>(onInvoke: (_) => widget.onSettings()),
          _Back: _BackAction(widget.onBack),
          _Help: _Shortcut<_Help>(onInvoke: (_) => showDesktopShortcuts(context)),
        },
        child: widget.child,
      ),
    ),
  );
}

/// What each key does, in a small card.
Future<void> showDesktopShortcuts(BuildContext context) =>
    showAppDialog<void>(context: context, builder: (context) => const _ShortcutSheet());

class _ShortcutSheet extends StatelessWidget {
  const _ShortcutSheet();

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n, theme = Theme.of(context), colors = DshColors.of(context);
    final mod = desktopUsesMeta ? '⌘' : 'Ctrl';
    final backAlt = desktopUsesMeta ? ['⌘', '['] : ['Alt', '←'];
    final rows = <(String, List<List<String>>)>[
      (l10n.desktopKeySearch, [[mod, 'K']]),
      (l10n.desktopKeyNewChat, [[mod, 'N']]),
      (l10n.desktopKeySections, [[mod, '1…4']]),
      (l10n.desktopKeySidebar, [[mod, 'B']]),
      (l10n.desktopKeySettings, [[mod, ',']]),
      (l10n.desktopKeyBack, [['Esc'], backAlt]),
      (l10n.desktopKeySend, [['Enter']]),
      (l10n.desktopKeyNewLine, [['Shift', 'Enter']]),
      (l10n.desktopKeyPasteAttachment, [[mod, 'V']]),
      (l10n.desktopKeyHelp, [[mod, '/']]),
    ];
    return Dialog(
      backgroundColor: theme.colorScheme.surfaceContainerHigh,
      shape: AppShape.dialog,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 400),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(24, 22, 24, 18),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(l10n.desktopShortcuts, style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w600)),
              const SizedBox(height: 14),
              for (final (what, combos) in rows)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 5),
                  child: Row(
                    children: [
                      Expanded(child: Text(what, style: theme.textTheme.bodyMedium)),
                      for (final (c, keys) in combos.indexed) ...[
                        if (c > 0)
                          Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 6),
                            child: Text('/', style: theme.textTheme.labelSmall?.copyWith(color: colors.textTertiary)),
                          ),
                        for (final (i, key) in keys.indexed) ...[if (i > 0) const SizedBox(width: 4), KeyCaps(key)],
                      ],
                    ],
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}
