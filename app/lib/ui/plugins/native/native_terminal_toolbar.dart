// Plugin-contributed terminal toolbar (`terminal.toolbar`, NA v1.5):
// quick action & command snippet pills inside the dark terminal card above
// ExtraKeysRow. Passes `scope.cwd` to plugin invokes and enforces a mandatory
// confirmation dialog before writing any plugin command to the PTY.

import 'dart:async';

import 'package:dsh_client/dsh_client.dart' show DshGoScope, hostTerminalOwner;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../l10n/l10n.dart';
import '../../../plugins/native/native_model.dart';
import '../../../plugins/native/native_state.dart';
import '../../../root/root_terminal_backend.dart' show rootTerminalOwner;
import '../../../state/agent_backend_state.dart';
import '../../common/app_dialog.dart';
import '../../common/pressable.dart';
import '../../terminal/terminal_palette.dart';
import '../../theme/app_icons.dart';
import '../../theme/theme.dart';
import 'native_taps.dart' show NativeComposerHost, nativeControlKey, nativeWorkOfProvider, runNativeAction;

/// Characters never permitted inside a plugin terminal command (forbids NUL,
/// TAB, ESC, Ctrl-C/D, embedded CR/LF, C0/C1 control characters including
/// 8-bit CSI `\u009b`, and Unicode line/paragraph separators).
final _terminalForbidden = RegExp(r'[\u0000-\u001f\u007f-\u009f\u2028\u2029]');
const _terminalCommandMaxChars = 512;

/// Validates and normalizes a plugin-supplied terminal command string.
/// Strips at most one trailing newline (`\r\n` or `\n`) and rejects empty,
/// overly long, multi-line, or control-sequence-bearing strings.
String? sanitizeTerminalPluginCommand(String raw) {
  var cmd = raw;
  if (cmd.endsWith('\r\n')) {
    cmd = cmd.substring(0, cmd.length - 2);
  } else if (cmd.endsWith('\n') || cmd.endsWith('\r')) {
    cmd = cmd.substring(0, cmd.length - 1);
  }
  cmd = cmd.trim();
  if (cmd.isEmpty || cmd.runes.length > _terminalCommandMaxChars) return null;
  if (_terminalForbidden.hasMatch(cmd)) return null;
  return cmd;
}

/// Horizontal strip of plugin `terminal.toolbar` quick actions inside the dark
/// terminal card, passing `scope.cwd` and confirming every PTY command write.
class NativeTerminalToolbar extends ConsumerStatefulWidget {
  const NativeTerminalToolbar({
    super.key,
    required this.sessionId,
    required this.cwd,
    required this.tabOwner,
    required this.canType,
    required this.onSendCommand,
  });

  final String sessionId;
  final String cwd;

  /// Identity of the current live terminal attachment; changing tabs or
  /// reattaching retires in-flight plugin taps automatically.
  final Object tabOwner;
  final bool canType;
  final ValueChanged<String> onSendCommand;

  static const height = 40.0;

  @override
  ConsumerState<NativeTerminalToolbar> createState() => _NativeTerminalToolbarState();
}

class _NativeTerminalToolbarState extends ConsumerState<NativeTerminalToolbar> {
  bool _confirming = false;

  String? get _scopeSessionId =>
      widget.sessionId == hostTerminalOwner || widget.sessionId == rootTerminalOwner ? null : widget.sessionId;

  Future<void> _confirmAndSend(String package, String rawCommand, Object owner) async {
    if (!mounted || _confirming || !widget.canType || !identical(widget.tabOwner, owner)) return;
    final command = sanitizeTerminalPluginCommand(rawCommand);
    if (command == null) {
      ref.read(nativeDiagnosticsProvider.notifier).report(package, '/runtime/terminal.toolbar', [
        NativeIssue('/effects', nativeIssueText('bad-effect'), code: 'bad-effect'),
      ]);
      ScaffoldMessenger.maybeOf(context)
        ?..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(content: Text(nativeIssueText('bad-effect')), duration: const Duration(seconds: 2)),
        );
      return;
    }
    _confirming = true;
    try {
      final l10n = context.l10n;
      final pluginTitle = ref.read(nativePluginTitleProvider(package));
      final displayCwd = widget.cwd.trim().isEmpty ? '~' : widget.cwd.trim();
      final ok = await showAppDialog<bool>(
        context: context,
        builder: (dialog) => AlertDialog(
          title: Text(l10n.plugslotsTerminalRunConfirmTitle),
          content: Text(
            l10n.plugslotsTerminalRunConfirmBody(pluginTitle, displayCwd, command),
            style: AppType.mono(size: 13, color: Theme.of(dialog).colorScheme.onSurfaceVariant),
          ),
          actions: [
            TextButton(
              key: const ValueKey('terminal-run-confirm-cancel'),
              onPressed: () => Navigator.pop(dialog, false),
              child: Text(l10n.commonCancel),
            ),
            FilledButton(
              key: const ValueKey('terminal-run-confirm-run'),
              onPressed: () => Navigator.pop(dialog, true),
              child: Text(l10n.plugslotsTerminalRunAction),
            ),
          ],
        ),
      );
      if (ok != true || !mounted || !widget.canType || !identical(widget.tabOwner, owner)) return;
      widget.onSendCommand(command);
    } finally {
      _confirming = false;
    }
  }

  Future<void> _tap(NativeAction action, String backend) async {
    if (!widget.canType) return;
    final owner = widget.tabOwner;
    final scope = DshGoScope(
      sessionId: _scopeSessionId,
      cwd: widget.cwd.isEmpty ? null : widget.cwd,
      backend: backend,
    );
    final host = _TerminalInsertHost(
      sessionId: _scopeSessionId,
      draftOwner: owner,
      readContext: () => mounted ? context : null,
      onInsert: (text) => unawaited(_confirmAndSend(action.package, text, owner)),
    );
    await runNativeAction(context, ref, action, scope: scope, composer: host);
  }

  @override
  Widget build(BuildContext context) {
    if (!widget.canType || widget.sessionId == rootTerminalOwner) return const SizedBox.shrink();
    final backend = ref.watch(activeAgentBackendProvider) ?? 'dsh';
    final items = ref.watch(nativeTerminalToolbarProvider(backend));
    if (items.isEmpty) return const SizedBox.shrink();
    final palette = TerminalPalette.of(context);
    final l10n = context.l10n;

    return Semantics(
      container: true,
      label: l10n.plugslotsTerminalToolbar,
      child: SizedBox(
        key: const ValueKey('terminal-plugin-toolbar'),
        height: NativeTerminalToolbar.height,
        child: ListView.separated(
          scrollDirection: Axis.horizontal,
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
          itemCount: items.length,
          separatorBuilder: (_, _) => const SizedBox(width: 6),
          itemBuilder: (context, index) {
            final action = items[index];
            return _TerminalToolbarChip(
              key: ValueKey('terminal-toolbar-action|${action.package}|${action.id}'),
              action: action,
              palette: palette,
              onTap: () => unawaited(_tap(action, backend)),
            );
          },
        ),
      ),
    );
  }
}

class _TerminalToolbarChip extends ConsumerWidget {
  const _TerminalToolbarChip({
    super.key,
    required this.action,
    required this.palette,
    required this.onTap,
  });

  final NativeAction action;
  final TerminalPalette palette;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final work = action.effects.isEmpty && action.panel == null
        ? ref.watch(nativeWorkOfProvider(nativeControlKey(action.package, action.surface, action.id)))
        : null;
    final busy = work != null;
    final style = Theme.of(context).textTheme.labelMedium?.copyWith(
      fontSize: 12,
      height: 1.2,
      fontWeight: FontWeight.w500,
      color: palette.foreground,
    );
    return Semantics(
      button: true,
      label: action.label,
      onTap: busy ? null : onTap,
      excludeSemantics: true,
      child: Pressable(
        onTap: busy ? null : onTap,
        child: DecoratedBox(
          decoration: ShapeDecoration(
            color: Colors.white.withValues(alpha: 0.08),
            shape: StadiumBorder(side: BorderSide(color: palette.hairline, width: 0.5)),
          ),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 10),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (busy)
                  SizedBox.square(
                    dimension: 12,
                    child: CircularProgressIndicator(strokeWidth: 1.6, color: palette.accent),
                  )
                else
                  Icon(action.icon ?? AppIcons.plugin, size: 14, color: palette.accent),
                const SizedBox(width: 5),
                Text(action.label, maxLines: 1, softWrap: false, style: style),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Bridges `InsertEffect` from `terminal.toolbar` actions back into the live
/// terminal confirmation flow instead of popping to the chat composer.
class _TerminalInsertHost implements NativeComposerHost {
  const _TerminalInsertHost({
    required this.sessionId,
    required this.draftOwner,
    required this.readContext,
    required this.onInsert,
  });

  @override
  final String? sessionId;

  @override
  final Object draftOwner;

  final BuildContext? Function() readContext;
  final ValueChanged<String> onInsert;

  @override
  String get draft => '';

  @override
  BuildContext? get context => readContext();

  @override
  void insert(String text) => onInsert(text);
}
