// 自定义 Agent: ACP agents the owner adds to the active Host, any CLI that
// speaks the Agent Client Protocol over stdio. The Host runs them; they join
// the host sheet's 「Agent 引擎」 list as `acp:custom-…` backends.

import 'dart:async';

import 'package:dsh_client/dsh_client.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../feel/feel.dart';
import '../../l10n/l10n.dart';
import '../../state/agent_backend_state.dart';
import '../../state/connection_state.dart';
import '../bots/bot_sheets.dart' show confirmDelete;
import '../chat/agent/agent_mark.dart';
import '../common/app_sheet.dart';
import '../common/capsule_chip.dart';
import '../common/list_page_row.dart';
import '../common/sheet_title_bar.dart';
import '../features/feature_widgets.dart';
import '../providers/provider_widgets.dart' show FormFieldBlock, FormFieldLabel;
import '../shell/page_frame.dart';
import '../theme/app_icons.dart';
import '../theme/theme.dart';

/// Name and command line the add sheet fills in.
// Agents the Host does not already list (Gemini CLI, OpenCode, Qwen Code, Pi
// and Antigravity are built in; Claude Code and Codex are native).
const _presets = [('Goose', 'goose acp')];

/// The active Host's custom agents; null without a connection.
final _customAgentsProvider = FutureProvider.autoDispose<List<AgentCustomAgent>?>((ref) async {
  final connection = ref.watch(activeConnectionProvider.select((connection) => connection.value));
  if (connection == null) return null;
  return _withChannel(connection, (channel) => channel.customAgents());
}, retry: (_, _) => null);

Future<T> _withChannel<T>(HostConnection connection, Future<T> Function(AgentChannel channel) run) async {
  final channel = connection.client.openAgentChannel();
  try {
    return await run(channel);
  } finally {
    unawaited(channel.dispose());
  }
}

String _reason(Object error) => error is DshException ? error.message : '$error';

/// Splits a command line at spaces; '…' and "…" keep theirs. Backslashes
/// stay as typed (Windows paths).
List<String> splitCommandLine(String line) {
  final words = <String>[];
  final word = StringBuffer();
  String? quote;
  var inWord = false;
  for (final char in line.split('')) {
    if (quote != null) {
      if (char == quote) {
        quote = null;
      } else {
        word.write(char);
      }
    } else if (char == '"' || char == "'") {
      quote = char;
      inWord = true;
    } else if (char.trim().isEmpty) {
      if (inWord) words.add(word.toString());
      word.clear();
      inWord = false;
    } else {
      word.write(char);
      inWord = true;
    }
  }
  if (inWord) words.add(word.toString());
  return words;
}

/// The words as one line again, quoting those with spaces or quotes.
String joinCommandLine(Iterable<String> words) => words
    .map((w) => w.isNotEmpty && !w.contains(RegExp('[\\s\'"]')) ? w : (w.contains('"') ? "'$w'" : '"$w"'))
    .join(' ');

class AgentCustomAgentsPage extends ConsumerStatefulWidget {
  const AgentCustomAgentsPage({super.key});

  static Route<void> route() => MaterialPageRoute<void>(builder: (_) => const AgentCustomAgentsPage());

  @override
  ConsumerState<AgentCustomAgentsPage> createState() => _AgentCustomAgentsPageState();
}

class _AgentCustomAgentsPageState extends ConsumerState<AgentCustomAgentsPage> {
  /// Rows being removed. A removed id stays: its row keeps the spinner until
  /// the list reloads without it.
  final _removing = <String>{};

  void _changed() {
    ref.invalidate(_customAgentsProvider);
    ref.read(agentBackendsRefreshProvider.notifier).refresh();
  }

  Future<void> _add() async {
    final connection = ref.read(activeConnectionProvider).value;
    if (connection == null) return;
    final added = await showAppSheet<AgentCustomAgent>(
      context,
      dismissal: SheetDismissal.button,
      isScrollControlled: true,
      builder: (_) => _AddAgentSheet(connection: connection),
    );
    if (added != null && mounted) {
      ref.read(agentBackendsScanProvider.notifier).recordCustomAgent(added);
      _changed();
    }
  }

  void _copy(AgentCustomAgent agent) {
    Feel.tick();
    unawaited(Clipboard.setData(ClipboardData(text: joinCommandLine([agent.command, ...agent.args]))));
    ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(content: Text(context.l10n.commonCopied)));
  }

  Future<void> _remove(AgentCustomAgent agent) async {
    final l10n = context.l10n;
    final connection = ref.read(activeConnectionProvider).value;
    if (connection == null) return;
    final sure = await confirmDelete(
      context,
      title: l10n.agentCustomRemoveTitle(agent.label),
      body: l10n.agentCustomRemoveBody,
    );
    if (!sure || !mounted) return;
    setState(() => _removing.add(agent.id));
    try {
      await _withChannel(connection, (channel) => channel.removeCustomAgent(agent.id));
    } catch (error) {
      if (!mounted) return;
      setState(() => _removing.remove(agent.id));
      ScaffoldMessenger.maybeOf(context)
          ?.showSnackBar(SnackBar(content: Text(l10n.agentCustomRemoveFailed(_reason(error)))));
      return;
    }
    Feel.thud();
    if (!mounted) return;
    // The chat should not stay on an agent that is gone.
    if (ref.read(agentBackendChoiceProvider) == agent.id) {
      unawaited(ref.read(agentBackendChoiceProvider.notifier).select(null));
    }
    _changed();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    return AppPage.list(
      title: l10n.agentCustomTitle,
      subtitle: Text(l10n.agentCustomIntro),
      children: [
        switch (ref.watch(_customAgentsProvider)) {
          AsyncValue(value: final agents?) when agents.isEmpty => Padding(
            padding: const EdgeInsets.fromLTRB(32, 40, 32, 24),
            child: Column(
              children: [
                Text(
                  l10n.agentCustomEmpty,
                  textAlign: TextAlign.center,
                  style: theme.textTheme.bodyMedium?.copyWith(color: DshColors.of(context).textTertiary),
                ),
                const SizedBox(height: 16),
                OutlinedButton(
                  onPressed: _add,
                  style: OutlinedButton.styleFrom(
                    minimumSize: const Size(0, 44),
                    padding: const EdgeInsets.symmetric(horizontal: 20),
                  ),
                  child: Text(l10n.agentCustomAdd),
                ),
              ],
            ),
          ),
          AsyncValue(value: final agents?) => ListPageCard(
            children: [
              for (final agent in agents)
                _AgentRow(
                  agent: agent,
                  busy: _removing.contains(agent.id),
                  onCopy: () => _copy(agent),
                  onRemove: () => unawaited(_remove(agent)),
                ),
              ListPageRow(icon: AppIcons.add, title: l10n.agentCustomAdd, chevron: false, onTap: _add),
            ],
          ),
          AsyncError(:final error) => FeatureMessage(
            icon: AppIcons.error,
            title: l10n.agentCustomLoadFailed,
            body: agentDetectErrorReason(l10n, error),
            action: (l10n.commonRetry, () => ref.invalidate(_customAgentsProvider)),
          ),
          AsyncData() => const FeatureOffline(),
          _ => const FeatureLoading(),
        },
      ],
    );
  }
}

/// Name, the command line in mono, and copy / delete behind a menu.
class _AgentRow extends StatelessWidget {
  const _AgentRow({required this.agent, required this.busy, required this.onCopy, required this.onRemove});

  final AgentCustomAgent agent;
  final bool busy;
  final VoidCallback onCopy;
  final VoidCallback onRemove;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return ConstrainedBox(
      constraints: const BoxConstraints(minHeight: 64),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(ListPageRow.horizontal, 10, 4, 10),
        child: Row(
          children: [
            AgentMark(id: agent.id, label: agent.label, size: 32),
            const SizedBox(width: ListPageRow.gap),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    agent.label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.bodyLarge?.copyWith(fontSize: 15, height: 1.4),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    joinCommandLine([agent.command, ...agent.args]),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: AppType.monoSmall(color: scheme.onSurfaceVariant),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 4),
            SizedBox.square(
              dimension: 48,
              child: busy
                  ? const Center(
                      child: SizedBox.square(dimension: 16, child: CircularProgressIndicator(strokeWidth: 1.8)),
                    )
                  : PopupMenuButton<VoidCallback>(
                      icon: Icon(AppIcons.more, size: 18, color: DshColors.of(context).textTertiary),
                      tooltip: l10n.commonMore,
                      onSelected: (run) => run(),
                      itemBuilder: (_) => [
                        PopupMenuItem(value: onCopy, child: Text(l10n.agentCustomCopyCommand)),
                        PopupMenuItem(value: onRemove, child: Text(l10n.commonDelete)),
                      ],
                    ),
            ),
          ],
        ),
      ),
    );
  }
}

/// 「添加 Agent」: presets, a name, one command line and what it will run.
class _AddAgentSheet extends StatefulWidget {
  const _AddAgentSheet({required this.connection});

  final HostConnection connection;

  @override
  State<_AddAgentSheet> createState() => _AddAgentSheetState();
}

class _AddAgentSheetState extends State<_AddAgentSheet> {
  final _name = TextEditingController();
  final _command = TextEditingController();
  bool _saving = false;
  String? _error;

  @override
  void dispose() {
    _name.dispose();
    _command.dispose();
    super.dispose();
  }

  void _edited() => setState(() => _error = null);

  void _fill((String, String) preset) {
    _name.text = preset.$1;
    _command.text = preset.$2;
    _edited();
  }

  Future<void> _save(List<String> words) async {
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      final created = await _withChannel(
        widget.connection,
        (channel) => channel.addCustomAgent(label: _name.text.trim(), command: words.first, args: words.sublist(1)),
      );
      Feel.finished();
      if (mounted) Navigator.of(context).pop(created);
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _saving = false;
        _error = _reason(error);
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final colors = DshColors.of(context);
    final words = splitCommandLine(_command.text);
    final ready = !_saving && _name.text.trim().isNotEmpty && words.isNotEmpty;
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: SafeArea(
        top: false,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SheetTitleBar(l10n.agentCustomAdd),
            Flexible(
              child: SingleChildScrollView(
                padding: const EdgeInsets.symmetric(horizontal: SheetTitleBar.inset),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    FormFieldBlock(
                      label: l10n.agentCustomPresets,
                      child: Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: [
                          for (final preset in _presets)
                            CapsuleChoiceChip(
                              label: preset.$1,
                              selected: _name.text == preset.$1 && _command.text == preset.$2,
                              onSelected: () {
                                if (!_saving) _fill(preset);
                              },
                            ),
                        ],
                      ),
                    ),
                    FormFieldBlock(
                      label: l10n.commonName,
                      child: TextField(
                        controller: _name,
                        enabled: !_saving,
                        textInputAction: TextInputAction.next,
                        onChanged: (_) => _edited(),
                      ),
                    ),
                    FormFieldBlock(
                      label: l10n.agentCustomCommand,
                      helper: l10n.agentCustomCommandHelper,
                      below: words.isEmpty ? null : _Preview(words),
                      child: TextField(
                        controller: _command,
                        enabled: !_saving,
                        style: AppType.mono(size: 15, color: scheme.onSurface, height: 1.4),
                        autocorrect: false,
                        // iOS would turn `--flag` into `—flag` and quotes into curly ones.
                        smartDashesType: SmartDashesType.disabled,
                        smartQuotesType: SmartQuotesType.disabled,
                        decoration: const InputDecoration(hintText: 'my-agent acp'),
                        onChanged: (_) => _edited(),
                      ),
                    ),
                    if (_error case final error?)
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: FormFieldLabel.indent),
                        child: Semantics(
                          liveRegion: true,
                          child: Text(error, style: theme.textTheme.bodySmall?.copyWith(color: colors.danger)),
                        ),
                      ),
                  ],
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(SheetTitleBar.inset, 12, SheetTitleBar.inset, 16),
              child: FilledButton(
                onPressed: ready ? () => _save(words) : null,
                child: Text(_saving ? l10n.agentCustomAdding : l10n.commonAdd),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// 「将运行」 and the words the Host gets: the program first, then each
/// argument in its own pill, so a quoted one shows as one.
class _Preview extends StatelessWidget {
  const _Preview(this.words);

  final List<String> words;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: FormFieldLabel.indent),
      child: Wrap(
        spacing: 6,
        runSpacing: 6,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          Text(
            context.l10n.agentCustomRuns,
            style: theme.textTheme.bodySmall?.copyWith(color: DshColors.of(context).textTertiary),
          ),
          for (final (index, word) in words.indexed)
            DecoratedBox(
              decoration: BoxDecoration(
                color: scheme.onSurface.withValues(alpha: 0.06),
                borderRadius: BorderRadius.circular(6),
              ),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                child: Text(
                  word,
                  style: AppType.monoSmall(color: index == 0 ? scheme.onSurface : scheme.onSurfaceVariant),
                ),
              ),
            ),
        ],
      ),
    );
  }
}
