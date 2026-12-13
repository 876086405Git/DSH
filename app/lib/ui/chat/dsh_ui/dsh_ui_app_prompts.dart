// What a mini app may ask of the person: its alert / confirm / prompt as the
// App's own dialogs, and a link, opened in the browser only once they agree.

import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../l10n/l10n.dart';
import '../../common/app_dialog.dart';

/// alert(): one button.
Future<void> dshAppAlert(BuildContext context, String title, String message) => showAppDialog<void>(
  context: context,
  builder: (dialog) => AlertDialog(
    title: Text(title),
    content: SingleChildScrollView(child: Text(message)),
    actions: [FilledButton(onPressed: () => Navigator.pop(dialog), child: Text(dialog.l10n.viewAppOk))],
  ),
);

/// confirm(): true only on OK.
Future<bool> dshAppConfirm(BuildContext context, String title, String message) async =>
    await showAppDialog<bool>(
      context: context,
      builder: (dialog) => AlertDialog(
        title: Text(title),
        content: SingleChildScrollView(child: Text(message)),
        actions: [
          TextButton(onPressed: () => Navigator.pop(dialog, false), child: Text(dialog.l10n.commonCancel)),
          FilledButton(onPressed: () => Navigator.pop(dialog, true), child: Text(dialog.l10n.viewAppOk)),
        ],
      ),
    ) ==
    true;

/// prompt(): the text, or null when cancelled.
Future<String?> dshAppPrompt(BuildContext context, String title, String message, String? initial) =>
    showAppDialog<String>(context: context, builder: (_) => _PromptDialog(title, message, initial ?? ''));

class _PromptDialog extends StatefulWidget {
  const _PromptDialog(this.title, this.message, this.initial);

  final String title;
  final String message;
  final String initial;

  @override
  State<_PromptDialog> createState() => _PromptDialogState();
}

class _PromptDialogState extends State<_PromptDialog> {
  late final _text = TextEditingController(text: widget.initial);

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    return AlertDialog(
      title: Text(widget.title),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (widget.message.isNotEmpty) ...[Text(widget.message), const SizedBox(height: 12)],
          TextField(controller: _text, autofocus: true, onSubmitted: (v) => Navigator.pop(context, v)),
        ],
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: Text(l10n.commonCancel)),
        FilledButton(onPressed: () => Navigator.pop(context, _text.text), child: Text(l10n.viewAppOk)),
      ],
    );
  }
}

/// 「在浏览器打开 example.com？」, then the browser. False when they declined.
Future<bool> dshAppOpenLink(BuildContext context, Uri url) async {
  final ok = await showAppDialog<bool>(
    context: context,
    builder: (dialog) => AlertDialog(
      title: Text(dialog.l10n.viewAppOpenLink(url.host)),
      actions: [
        TextButton(onPressed: () => Navigator.pop(dialog, false), child: Text(dialog.l10n.commonCancel)),
        FilledButton(onPressed: () => Navigator.pop(dialog, true), child: Text(dialog.l10n.commonOpen)),
      ],
    ),
  );
  if (ok != true) return false;
  await launchUrl(url, mode: LaunchMode.externalApplication).catchError((_) => false);
  return true;
}
