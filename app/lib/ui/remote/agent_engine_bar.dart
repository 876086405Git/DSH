// Which engine chats run on, one tap from where conversations are picked:
// a row of capsules over the drawer's list (DSH, then the agents this Host
// can run), and the same choice as a sheet from a new chat's options.
//
// ```
//   ( 🐋 DSH ) ( ✳ Claude Agent ) ( ◎ Codex ) ( A Antigravity )  ⚙
// ```

import 'dart:async';

import 'package:dsh_client/dsh_client.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../feel/feel.dart';
import '../../l10n/l10n.dart';
import '../../state/agent_backend_state.dart';
import '../../state/agent_known_state.dart';
import '../../state/agent_live_state.dart';
import '../../state/connection_state.dart';
import '../chat/agent/agent_mark.dart';
import '../common/app_sheet.dart';
import '../common/pressable.dart';
import '../common/sheet_title_bar.dart';
import '../common/status_chip.dart';
import '../theme/app_icons.dart';
import '../theme/theme.dart';
import 'agent_backend_section.dart';
import 'agent_sign_in_page.dart';
import 'agents_page.dart';
import 'channels/agent_route_chip.dart';
import 'channels/channel_bits.dart' show agentHasChannels;

/// The engines of the active Host over the session list, from what the phone
/// last saw there (asking the Host would start its agents to look at them).
/// Absent when it has seen none: installing one is the Agents page's business.
class AgentEngineBar extends ConsumerWidget {
  const AgentEngineBar({super.key, this.padding = const EdgeInsets.fromLTRB(10, 0, 4, 6), required this.onLeave});

  final EdgeInsets padding;

  /// The drawer closes for a page pushed over it.
  final VoidCallback onLeave;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final choice = ref.watch(agentBackendChoiceProvider);
    final agents = ref.watch(knownAgentsProvider);
    final hasNativeDsh = hostHasNativeDsh(
      connectionHasDsh: ref.watch(activeConnectionProvider.select((c) => c.value?.hasDsh)),
    );
    final options = resolveAgentEngineOptions(
      known: agents,
      dshLabel: l10n.agentBackendDsh,
      hasNativeDsh: hasNativeDsh,
    );
    if (options.isEmpty) return const SizedBox.shrink();
    // What each is doing, asked only while the drawer is on screen.
    final live = TickerMode.valuesOf(context).enabled
        ? ref.watch(agentLiveProvider).value ?? const <AgentLiveSession>[]
        : const <AgentLiveSession>[];
    StatusTone? toneOf(String id) {
      final mine = live.where((s) => s.backendId == id);
      if (mine.any((s) => s.status == 'requires-action')) return StatusTone.warn;
      return mine.any((s) => s.status == 'running') ? StatusTone.busy : null;
    }

    void push(Route<void> route) {
      unawaited(Navigator.of(context).push(route));
      onLeave();
    }

    // The chosen agent's chat is on screen and has its detection already.
    final chosen = choice == null
        ? null
        : ref.watch(agentBackendsProvider.select((s) => s.value?.backends.where((b) => b.id == choice).firstOrNull));

    return Padding(
      padding: padding,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              Expanded(
                child: SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: Row(
                    spacing: 6,
                    children: [
                      for (final option in options)
                        _EngineCapsule(
                          id: option.iconId,
                          label: option.label,
                          selected: choice == option.backendId,
                          tone: option.backendId == null ? null : toneOf(option.backendId!),
                          // Signing in first; that page chooses it once it can run.
                          onTap: () => option.signInMissing && option.backendId != null
                              ? push(AgentSignInPage.route(option.backendId!, choose: true))
                              : unawaited(ref.read(agentBackendChoiceProvider.notifier).select(option.backendId)),
                        ),
                    ],
                  ),
                ),
              ),
              IconButton(
                tooltip: l10n.agentsManage,
                visualDensity: VisualDensity.compact,
                color: DshColors.of(context).textTertiary,
                icon: const Icon(AppIcons.configure, size: 18),
                onPressed: () => push(AgentsPage.route()),
              ),
            ],
          ),
          if (choice != null && agentHasChannels(chosen))
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: AgentRouteChip(backendId: choice),
            ),
        ],
      ),
    );
  }
}

/// The drawer's quiet filter capsule (CapsuleChoiceChip) with an agent's mark.
class _EngineCapsule extends StatelessWidget {
  const _EngineCapsule({required this.id, required this.label, required this.selected, required this.onTap, this.tone});

  /// A session of it is working ([StatusTone.busy]) or waits for an answer
  /// ([StatusTone.warn]): a dot after its name.
  final StatusTone? tone;

  final String id;
  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final dark = theme.brightness == Brightness.dark;
    final ink = selected ? scheme.surface : scheme.onSurfaceVariant;
    return Semantics(
      button: true,
      selected: selected,
      inMutuallyExclusiveGroup: true,
      label: label,
      excludeSemantics: true,
      onTap: onTap,
      child: Pressable(
        behavior: HitTestBehavior.translucent,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: selected ? null : () => Feel.unlessFelt(onTap, Haptic.tick),
          child: AnimatedContainer(
            duration: AppMotion.of(context, AppMotion.quick),
            curve: AppMotion.std,
            height: 32,
            padding: const EdgeInsets.symmetric(horizontal: 11),
            decoration: ShapeDecoration(
              shape: const StadiumBorder(),
              color: selected
                  ? scheme.onSurface
                  : dark
                  ? Colors.white.withValues(alpha: 0.07)
                  : scheme.onSurface.withValues(alpha: 0.05),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              spacing: 6,
              children: [
                AgentGlyph(id: id, label: label, size: 15, color: ink),
                Text(label, maxLines: 1, style: theme.textTheme.labelLarge?.copyWith(fontSize: 13, color: ink)),
                if (tone case final tone?) AnimatedStatusDot(tone: tone, size: 6),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// The same choice from a new chat: the host sheet's 「Agent 引擎」 group on
/// its own.
Future<void> showAgentEngineSheet(BuildContext context) => showAppSheet<void>(
  context,
  isScrollControlled: true,
  builder: (sheet) => SafeArea(
    top: false,
    child: Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: SheetTitleBar.inset + 4),
          child: SheetTitleBar(sheet.l10n.agentsPick),
        ),
        const AgentBackendSection(title: false),
      ],
    ),
  ),
);
