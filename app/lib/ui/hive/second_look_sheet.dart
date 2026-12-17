// 「叫别的 Agent 看看」: the person picks who looks; the agent of this chat asks them itself
// and brings back what they found, so all of it stays in one conversation.

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../l10n/l10n.dart';
import '../../state/agent_known_state.dart';
import '../../state/hive_state.dart';
import '../common/app_sheet.dart';
import '../common/sheet_title_bar.dart';
import '../theme/theme.dart';
import 'hive_bits.dart';

/// Agents that could look over what [self] did, on the Host the App works with.
final secondLookProvider = Provider.autoDispose.family<List<({String id, String name})>, String>(
  (ref, self) => [
    if (self != 'dsh') (id: 'dsh', name: 'DSH'),
    for (final agent in ref.watch(knownAgentsProvider))
      if (!agent.signInMissing && agent.id != self) (id: agent.id, name: hiveAgentName(agent.id, agent.label)),
  ],
);

/// What to say in the chat with [self]; null when the person thought better of it.
Future<String?> showSecondLookSheet(BuildContext context, {required String self}) =>
    showAppSheet<String>(context, isScrollControlled: true, builder: (_) => _SecondLookSheet(self));

class _SecondLookSheet extends ConsumerStatefulWidget {
  const _SecondLookSheet(this.self);

  final String self;

  @override
  ConsumerState<_SecondLookSheet> createState() => _SecondLookSheetState();
}

class _SecondLookSheetState extends ConsumerState<_SecondLookSheet> {
  final _focus = TextEditingController();
  Set<String>? _picked;

  @override
  void dispose() {
    _focus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n, theme = Theme.of(context), agents = ref.watch(secondLookProvider(widget.self));
    final picked = _picked ?? {if (agents.isNotEmpty) agents.first.id};
    final names = [
      for (final agent in agents)
        if (picked.contains(agent.id)) agent.name,
    ].join('、');
    return SafeArea(
      top: false,
      child: Padding(
        padding: EdgeInsets.only(bottom: 14 + MediaQuery.viewInsetsOf(context).bottom),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SheetTitleBar(l10n.hiveLook),
            Padding(
              padding: const EdgeInsets.fromLTRB(SheetTitleBar.inset + 4, 4, SheetTitleBar.inset + 4, 14),
              child: Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final agent in agents)
                    HiveKey(
                      label: agent.name,
                      leading: HiveMark(agent.id, name: agent.name),
                      on: picked.contains(agent.id),
                      height: 36,
                      onTap: () => setState(
                        () =>
                            _picked = picked.contains(agent.id) ? picked.difference({agent.id}) : {...picked, agent.id},
                      ),
                    ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: SheetTitleBar.inset),
              child: HivePane(
                child: TextField(
                  controller: _focus,
                  minLines: 1,
                  maxLines: 4,
                  style: theme.textTheme.bodyLarge,
                  decoration: InputDecoration(
                    hintText: l10n.hiveLookFocus,
                    hintStyle: theme.textTheme.bodyLarge?.copyWith(color: DshColors.of(context).textTertiary),
                    contentPadding: const EdgeInsets.fromLTRB(16, 13, 16, 13),
                    filled: false,
                    border: InputBorder.none,
                    enabledBorder: InputBorder.none,
                    focusedBorder: InputBorder.none,
                  ),
                ),
              ),
            ),
            const SizedBox(height: 16),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: SheetTitleBar.inset),
              child: FilledButton(
                onPressed: names.isEmpty
                    ? null
                    : () {
                        final focus = _focus.text.trim();
                        Navigator.pop(
                          context,
                          focus.isEmpty ? l10n.hiveLookAsk(names) : l10n.hiveLookAskFocus(names, focus),
                        );
                      },
                child: Text(l10n.hiveLookGo),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(24, 10, 24, 0),
              child: Text(
                l10n.hiveLookHint,
                textAlign: TextAlign.center,
                style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
