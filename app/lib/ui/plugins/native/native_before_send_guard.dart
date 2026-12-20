// Unified `composer.beforeSend` hook guard shared by DSH and external-agent
// chat send flows.
//
// Invariants:
// - Zero network traffic unless the user explicitly enabled `before-send` for
//   at least one active plugin (`nativeAuthorizedBeforeSendPluginsProvider`).
// - Strict 300 ms fail-open timeout so a slow or broken plugin never blocks chat.
// - Never silently drops a message: `allow: false` offers cancel or "Ignore and
//   send"; `modifiedText` lets the user inspect the proposed draft and choose
//   between modified text, original text, or cancel.
// - Never lets a plugin turn an ordinary message into a slash command (`/...`).

import 'package:dsh_client/dsh_client.dart'
    show DshGoAttachmentMeta, DshGoBeforeSendResult, DshGoScope, dshGoBeforeSendDefaultTimeout;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../l10n/l10n.dart';
import '../../../plugins/native/native_state.dart';
import '../../../state/attachments.dart' show DraftAttachment;
import '../../common/app_dialog.dart';
import '../../theme/theme.dart';

/// Decision produced by [runNativeBeforeSendGuard].
sealed class BeforeSendDecision {
  const BeforeSendDecision();
}

/// Proceed sending [text] (either the user's original draft or an explicitly
/// approved plugin modification).
final class BeforeSendProceed extends BeforeSendDecision {
  const BeforeSendProceed(this.text, {this.modified = false});

  final String text;
  final bool modified;
}

/// Abort this send attempt and leave the user's draft untouched in the composer.
final class BeforeSendCancel extends BeforeSendDecision {
  const BeforeSendCancel();
}

/// Rejects empty, identical, or slash-command-injecting `modifiedText`.
@visibleForTesting
String? sanitizeBeforeSendModifiedText({required String original, required String? modified}) {
  if (modified == null) return null;
  if (modified.trim().isEmpty || modified == original) return null;
  if (!original.trimLeft().startsWith('/') && modified.trimLeft().startsWith('/')) return null;
  return modified;
}

/// Runs explicitly authorized `composer.beforeSend` hooks before sending [text].
Future<BeforeSendDecision> runNativeBeforeSendGuard(
  BuildContext context,
  WidgetRef ref, {
  required String text,
  List<DraftAttachment> attachments = const [],
  String? sessionId,
  String backend = 'dsh',
  bool Function()? stillCurrent,
}) async {
  final plugins = ref.read(nativeAuthorizedBeforeSendPluginsForBackendProvider(backend));
  if (plugins.isEmpty) return BeforeSendProceed(text);
  final bridge = ref.read(nativeBridgeProvider);
  if (bridge == null) return BeforeSendProceed(text);

  final meta = [
    for (final a in attachments) DshGoAttachmentMeta(name: a.name, bytes: a.bytes.length, mediaType: a.mediaType),
  ];

  final DshGoBeforeSendResult result;
  try {
    result = await bridge
        .beforeSend(
          plugins: plugins,
          text: text,
          scope: DshGoScope(sessionId: sessionId, backend: backend),
          attachments: meta,
          locale: ref.read(nativeLocaleProvider),
        )
        .timeout(dshGoBeforeSendDefaultTimeout);
  } catch (_) {
    // Fail open on timeout or transport error so chat sending is never blocked.
    return BeforeSendProceed(text);
  }

  if (stillCurrent?.call() == false || !context.mounted) return const BeforeSendCancel();

  final pkg = result.byPkg ?? (plugins.length == 1 ? plugins.first : null);
  final pluginTitle = pkg == null ? '' : ref.read(nativePluginTitleProvider(pkg));
  final safeModified = sanitizeBeforeSendModifiedText(original: text, modified: result.modifiedText);
  final warning = result.warning?.trim() ?? '';
  final confirmPrompt = result.confirmPrompt?.trim() ?? '';
  final l10n = context.l10n;

  // Case 1: Plugin asked to block sending — warn and let user choose cancel or override.
  if (!result.allow) {
    final sendAnyway = await showAppDialog<bool>(
      context: context,
      builder: (dialog) => AlertDialog(
        title: Text(l10n.plugslotsBeforeSendConfirmTitle(pluginTitle)),
        content: Text(
          warning.isNotEmpty
              ? l10n.plugslotsBeforeSendBlocked(pluginTitle, warning)
              : l10n.plugslotsBeforeSendBlocked(pluginTitle, confirmPrompt),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(dialog, false), child: Text(l10n.commonCancel)),
          FilledButton(onPressed: () => Navigator.pop(dialog, true), child: Text(l10n.plugslotsBeforeSendSendAnyway)),
        ],
      ),
    );
    if (stillCurrent?.call() == false) return const BeforeSendCancel();
    return sendAnyway == true ? BeforeSendProceed(text) : const BeforeSendCancel();
  }

  // Case 2: Plugin proposed a safe modification — let user review and pick modified vs original.
  if (safeModified != null) {
    final choice = await showAppDialog<_ModifiedChoice>(
      context: context,
      builder: (dialog) {
        final theme = Theme.of(dialog);
        final colors = theme.colorScheme;
        final lead = confirmPrompt.isNotEmpty
            ? confirmPrompt
            : warning.isNotEmpty
            ? warning
            : l10n.plugslotsBeforeSendModifiedToast(pluginTitle);
        return AlertDialog(
          title: Text(l10n.plugslotsBeforeSendConfirmTitle(pluginTitle)),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(lead),
                const SizedBox(height: 12),
                Container(
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: colors.surfaceContainerHighest.withValues(alpha: 0.5),
                    borderRadius: AppShape.radiusMd,
                  ),
                  child: Text(safeModified, style: theme.textTheme.bodyMedium),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(dialog, _ModifiedChoice.cancel), child: Text(l10n.commonCancel)),
            TextButton(
              onPressed: () => Navigator.pop(dialog, _ModifiedChoice.original),
              child: Text(l10n.plugslotsBeforeSendSendOriginal),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(dialog, _ModifiedChoice.modified),
              child: Text(l10n.plugslotsBeforeSendUseModified),
            ),
          ],
        );
      },
    );
    if (stillCurrent?.call() == false) return const BeforeSendCancel();
    return switch (choice) {
      _ModifiedChoice.modified => BeforeSendProceed(safeModified, modified: true),
      _ModifiedChoice.original => BeforeSendProceed(text),
      _ModifiedChoice.cancel || null => const BeforeSendCancel(),
    };
  }

  // Case 3: Plugin requested confirmation before sending unchanged text.
  if (confirmPrompt.isNotEmpty) {
    final proceed = await showAppDialog<bool>(
      context: context,
      builder: (dialog) => AlertDialog(
        title: Text(l10n.plugslotsBeforeSendConfirmTitle(pluginTitle)),
        content: Text(warning.isNotEmpty && warning != confirmPrompt ? '$confirmPrompt\n\n$warning' : confirmPrompt),
        actions: [
          TextButton(onPressed: () => Navigator.pop(dialog, false), child: Text(l10n.commonCancel)),
          FilledButton(onPressed: () => Navigator.pop(dialog, true), child: Text(l10n.plugslotsBeforeSendSendOriginal)),
        ],
      ),
    );
    if (stillCurrent?.call() == false) return const BeforeSendCancel();
    return proceed == true ? BeforeSendProceed(text) : const BeforeSendCancel();
  }

  // Case 4: Allowed with an informational warning toast.
  if (warning.isNotEmpty && context.mounted) {
    ScaffoldMessenger.maybeOf(context)
      ?..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(warning), duration: const Duration(seconds: 2)));
  }

  return BeforeSendProceed(text);
}

enum _ModifiedChoice { cancel, original, modified }
