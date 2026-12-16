// 账号 in an external agent's 对话详情: the account the open session runs as
// (organization, plan, provider, how it signed in), read once when shown.

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../l10n/l10n.dart';
import '../../state/agent_backend_state.dart';
import '../common/list_page_row.dart';
import '../common/smooth_size.dart';
import '../theme/theme.dart';
import 'conversation_overview.dart' show PanelCard;

class AgentAccountCard extends ConsumerStatefulWidget {
  const AgentAccountCard({super.key, required this.backendId});

  final String backendId;

  @override
  ConsumerState<AgentAccountCard> createState() => _AgentAccountCardState();
}

class _AgentAccountCardState extends ConsumerState<AgentAccountCard> {
  late final Future<Map<String, Object?>?> _account = ref.read(agentChatProvider.notifier).account();

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    // The API key the agent runs on, by the name it was saved under.
    final keyName = ref.watch(
      agentBackendsProvider.select(
        (s) => s.value?.backends.where((b) => b.id == widget.backendId).firstOrNull?.apiKey?.name,
      ),
    );
    return FutureBuilder<Map<String, Object?>?>(
      future: _account,
      builder: (context, snapshot) {
        final done = snapshot.connectionState == ConnectionState.done;
        final data = snapshot.data ?? const <String, Object?>{};
        final rows = [
          for (final (key, label) in [
            ('organization', l10n.agentControlAccountOrganization),
            ('subscription', l10n.agentControlAccountPlan),
            ('provider', l10n.agentControlAccountProvider),
            ('tokenSource', l10n.agentControlAccountSignIn),
            ('apiKeySource', l10n.agentControlAccountApiKey),
          ])
            if (data[key] case final String value when value.isNotEmpty)
              if (_accountValue(l10n, key, value, keyName) case final shown?) (label, shown),
        ];
        return SmoothSize(
          duration: AppMotion.of(context, AppMotion.standard),
          curve: AppMotion.std,
          alignment: Alignment.topCenter,
          child: PanelCard(
            title: l10n.agentControlAccount,
            children: [
              if (rows.isEmpty)
                ListPageRow(
                  title: done ? l10n.agentControlAccountUnavailable : l10n.agentControlAccountLoading,
                  titleStyle: Theme.of(context).textTheme.bodyMedium
                      ?.copyWith(color: DshColors.of(context).textTertiary),
                )
              else
                for (final (label, value) in rows) ListPageRow(title: label, value: value),
            ],
          ),
        );
      },
    );
  }
}

/// An account field as the agent reports it, in the reader's words: how it
/// signs in, the provider. Null hides a field that says there is none.
String? _accountValue(L10n l10n, String key, String value, String? keyName) => switch ((key, value)) {
  (_, 'none') => null,
  ('tokenSource', 'channel') => keyName == null ? l10n.agentAccountViaKey : l10n.agentAccountViaKeyNamed(keyName),
  ('tokenSource', 'claude.ai' || 'chatgpt' || 'dsh-auth') => l10n.agentAccountViaAccount,
  (_, 'api-key' || 'ANTHROPIC_API_KEY' || 'OPENAI_API_KEY' || 'CODEX_API_KEY') => l10n.agentAccountViaKey,
  ('provider', 'firstParty') => 'Anthropic',
  ('provider', 'openai') => 'OpenAI',
  _ => value,
};
