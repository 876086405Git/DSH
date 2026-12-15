// 「换个 Agent 接着做」: pick another agent on this Host, see what this
// session hands over, then open a fresh chat there with it in the composer.
import 'dart:async';

import 'package:dsh_client/dsh_client.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../feel/feel.dart';
import '../../../l10n/l10n.dart';
import '../../../state/agent_backend_state.dart';
import '../../common/app_sheet.dart';
import '../../common/sheet_title_bar.dart';
import '../../settings/settings_widgets.dart' show SettingsTile;
import 'agent_mark.dart';

Future<void> showAgentHandoffSheet(BuildContext context) =>
    showAppSheet<void>(context, isScrollControlled: true, builder: (_) => const _HandoffSheet());

/// The first message for the next agent: what was asked, done, left and run.
String agentHandoffText(L10n l10n, AgentHandoff handoff, String source) {
  String clip(String text) => text.length <= 400 ? text.trim() : '${text.substring(0, 400).trim()}…';
  final lines = [l10n.agentHandoffLead(source)];
  void block(String title, Iterable<String> items) {
    if (items.isEmpty) return;
    lines
      ..add('')
      ..add(title)
      ..addAll(items.map((item) => '- $item'));
  }

  if (handoff.goal case final goal?) {
    lines
      ..add('')
      ..add('${l10n.agentHandoffGoal}${clip(goal)}');
  }
  final asked = handoff.userMessages;
  block(l10n.agentHandoffAsked, asked.skip(asked.length > 6 ? asked.length - 6 : 0).map(clip));
  block(l10n.agentHandoffDone, handoff.completed.map(clip));
  block(l10n.agentHandoffTodo, handoff.todo.map(clip));
  block(l10n.agentHandoffFiles, handoff.changedFiles.take(30));
  final checks = handoff.checks;
  block(
    l10n.agentHandoffChecks,
    checks
        .skip(checks.length > 8 ? checks.length - 8 : 0)
        .map((c) => c.exitCode == null ? clip(c.title) : '${clip(c.title)} (${l10n.agentHandoffExit(c.exitCode!)})'),
  );
  lines
    ..add('')
    ..add(l10n.agentHandoffAsk);
  return lines.join('\n');
}

class _HandoffSheet extends ConsumerStatefulWidget {
  const _HandoffSheet();

  @override
  ConsumerState<_HandoffSheet> createState() => _HandoffSheetState();
}

class _HandoffSheetState extends ConsumerState<_HandoffSheet> {
  AgentBackendInfo? _target;
  Future<String>? _text;

  void _pick(AgentBackendInfo target, String source) {
    Feel.tick();
    final l10n = context.l10n;
    setState(() {
      _target = target;
      _text = ref.read(agentChatProvider.notifier).handoff().then((h) => agentHandoffText(l10n, h, source));
    });
  }

  Future<void> _start(String text) async {
    Feel.tick();
    final navigator = Navigator.of(context);
    await continueInAgent(ref, _target!.id, text);
    if (navigator.mounted) navigator.pop();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final current = ref.watch(agentChatProvider.select((v) => v.backendId));
    final backends = ref.watch(agentBackendsProvider).value?.backends ?? const <AgentBackendInfo>[];
    final source = backends.where((b) => b.id == current).firstOrNull?.label ?? current;
    final targets = [
      for (final b in backends)
        if (b.id != current && b.installed && !b.stale && b.installVersion == null) b,
    ];
    final hint = theme.textTheme.bodyMedium?.copyWith(color: theme.colorScheme.onSurfaceVariant);
    final target = _target;

    return SafeArea(
      top: false,
      child: Padding(
        padding: const EdgeInsets.only(bottom: 12),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SheetTitleBar(target == null ? l10n.agentHandoffTitle : l10n.agentHandoffTo(target.label)),
            if (target == null) ...[
              Padding(
                padding: const EdgeInsets.fromLTRB(SheetTitleBar.inset + 4, 0, SheetTitleBar.inset + 4, 12),
                child: Text(targets.isEmpty ? l10n.agentHandoffNone : l10n.agentHandoffIntro, style: hint),
              ),
              if (targets.isNotEmpty)
                SheetGroup(
                  margin: const EdgeInsets.symmetric(horizontal: SheetTitleBar.inset),
                  children: [
                    for (final b in targets)
                      SettingsTile(
                        leading: AgentMark(id: b.id, label: b.label),
                        title: b.label,
                        subtitle: b.signInMissing ? l10n.agentBackendNeedsLogin : b.version,
                        onTap: () => _pick(b, source),
                      ),
                  ],
                ),
            ] else
              FutureBuilder<String>(
                future: _text,
                builder: (context, snapshot) {
                  if (snapshot.hasError) {
                    return Padding(
                      padding: const EdgeInsets.fromLTRB(SheetTitleBar.inset + 4, 0, SheetTitleBar.inset + 4, 8),
                      child: Text(l10n.agentHandoffFailed, style: hint),
                    );
                  }
                  final text = snapshot.data;
                  return Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Padding(
                        padding: const EdgeInsets.fromLTRB(SheetTitleBar.inset + 4, 0, SheetTitleBar.inset + 4, 10),
                        child: Text(l10n.agentHandoffPreview, style: hint),
                      ),
                      Container(
                        margin: const EdgeInsets.symmetric(horizontal: SheetTitleBar.inset),
                        constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * 0.42),
                        decoration: BoxDecoration(
                          color: theme.colorScheme.surfaceContainerHighest.withValues(alpha: 0.6),
                          borderRadius: BorderRadius.circular(14),
                        ),
                        child: text == null
                            ? const SizedBox(
                                height: 96,
                                child: Center(child: CircularProgressIndicator.adaptive(strokeWidth: 2)),
                              )
                            : SingleChildScrollView(
                                padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
                                child: SelectableText(text, style: theme.textTheme.bodySmall?.copyWith(height: 1.5)),
                              ),
                      ),
                      Padding(
                        padding: const EdgeInsets.fromLTRB(SheetTitleBar.inset, 14, SheetTitleBar.inset, 0),
                        child: Row(
                          mainAxisAlignment: MainAxisAlignment.end,
                          children: [
                            TextButton(
                              onPressed: () => setState(() => _target = null),
                              child: Text(l10n.agentHandoffBack),
                            ),
                            const SizedBox(width: 8),
                            FilledButton(
                              onPressed: text == null ? null : () => unawaited(_start(text)),
                              child: Text(l10n.agentHandoffStart(target.label)),
                            ),
                          ],
                        ),
                      ),
                    ],
                  );
                },
              ),
          ],
        ),
      ),
    );
  }
}
