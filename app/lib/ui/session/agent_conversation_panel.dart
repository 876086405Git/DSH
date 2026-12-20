// The side panel while an external agent's conversation is open (Claude Code,
// Codex, an ACP agent) instead of a DSH one: the agent's mark and name, 信息,
// then 进度 (the goal, the to-do list, the plans put up for approval), 子代理
// (as a tree, with what they told each other) and 改动 once the conversation
// has any, 用量 once the agent reports any, the shortcuts at the foot. Made of [ConversationPanel]'s parts; nothing in it reads the DSH
// conversation behind it.
//
// ```
//   [✳] Claude Code                     ◷  ✎
//   (ⓘ 信息) (☑ 进度) (⑂ 子代理) (± 改动) (◔ 用量)
//
//     把登录迁到新接口
//     共 3 轮 · 进行中
//   ╭ 用时  步骤  改动文件  tokens/秒 ──╮
//   │ 上下文 ▬▬▬▬▬▬▬▬▬            34% │
//   ╰──────────────────────────────────╯
//   ╭ 工作区 · 主机 · 模型 · 权限模式 … ╮
//   ╰ 换个 Agent 接着做              › ╯
//     进度 ›     子代理 ›
// ```
//
// A new chat (no session yet) shows what is known — where it will run, the
// agent's version — and the shortcuts as a list, as 快捷入口 does without a
// conversation.
//
// The chat's title opens it as 对话详情 does DSH's ([openAgentDetail]): the
// column beside the chat on a wide window, a sheet on a medium one, a page
// ([AgentDetailPage]) on a phone.

import 'dart:async';

import 'package:dsh_client/dsh_client.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../feel/feel.dart';
import '../../l10n/l10n.dart';
import '../../plugins/native/native_model.dart';
import '../../plugins/native/native_state.dart';
import '../../state/adaptive_layout_state.dart';
import '../../state/agent_backend_state.dart';
import '../../state/agent_settings_state.dart';
import '../../state/connection_state.dart';
import '../../state/hosts_state.dart';
import '../../state/quick_panel_state.dart';
import '../../state/session_search.dart' show folderLabel;
import '../../state/workspaces_state.dart';
import '../agents/agent_widgets.dart' show AgentRow;
import '../chat/agent/agent_cards.dart' show AgentPlanWell;
import '../chat/agent/agent_handoff_sheet.dart';
import '../chat/agent/agent_history_sheet.dart';
import '../chat/agent/agent_lane_page.dart';
import '../chat/agent/agent_mark.dart';
import '../chat/agent/agent_mode_sheet.dart';
import '../chat/agent/agent_model_sheet.dart';
import '../chat/agent/agent_usage_sheet.dart';
import '../chat/chat_header.dart' show ChatHeader;
import '../chat/dock/goal_bar.dart' show goalHeadline;
import '../chat/model_sheet.dart' show effortLabel;
import '../chat/run_info.dart' show formatClock, formatSpan, speedFigure, tracesTokensPerSecond;
import '../chat/turn_summary.dart' show FileChange, sessionChangesOf;
import '../chat/usage_sheet.dart' show formatPercent, formatTokens;
import '../chat/widgets/live_clock.dart';
import '../common/fade_in.dart';
import '../features/feature_format.dart' show formatWhen;
import '../common/list_page_row.dart';
import '../common/page_hero.dart' show HeroStat;
import '../common/sheet_title_bar.dart';
import '../common/side_insets.dart';
import '../common/status_dot.dart' show StatusTone;
import '../common/think_glyph.dart';
import '../plugins/canvas/canvas_view.dart' show NativeCanvasEntryCard, NativeCanvasView;
import '../plugins/native/native_context_actions.dart' show NativeOverviewCards;
import '../plugins/native/native_panel.dart' show NativePanelView;
import '../plugins/native/native_taps.dart';
import '../remote/agent_live_card.dart' show endAgentSessionsWithNotice;
import '../remote/agent_settings_page.dart';
import '../remote/channels/agent_channel_sheet.dart';
import '../remote/channels/channel_bits.dart' show agentHasChannels, agentRouteLabel;
import '../shell/adaptive/adaptive_layout.dart';
import '../shell/adaptive/adaptive_scaffold.dart';
import '../shell/adaptive/detail_sheet.dart';
import '../shell/drawer/drawer_destination.dart';
import '../shell/page_frame.dart' show GlassIconButton;
import '../shell/quick_panel.dart' show DrawerDestinationLook;
import '../terminal/terminal_open.dart';
import '../workspace/text_prompt.dart' show showTextPrompt;
import '../theme/app_icons.dart';
import '../theme/theme.dart';
import 'agent_account_card.dart';
import 'conversation_overview.dart';
import 'conversation_panel.dart';
import 'session_detail_page.dart';

/// The pane showing; it comes back as it was left (信息 once that one has gone).
class AgentPaneController extends Notifier<String> {
  @override
  String build() => AgentConversationPanel.info;

  void select(String pane) => state = pane;
}

final agentPaneProvider = NotifierProvider<AgentPaneController, String>(AgentPaneController.new);

/// The external agent's conversation ([agentChatProvider]) as the side panel shows it.
class AgentConversationPanel extends ConsumerWidget {
  const AgentConversationPanel({super.key, this.onOpen});

  /// Opens a shortcut; null lists none (beside the chat on a wide window, where the
  /// conversation list has them).
  final ValueChanged<DrawerDestination>? onOpen;

  static const info = 'info';
  static const progress = 'progress';
  static const subagents = 'subagents';
  static const changes = 'changes';
  static const usage = 'usage';
  static const plugins = 'plugins';

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final view = ref.watch(agentChatProvider);
    final backend = ref.watch(
      agentBackendsProvider.select((s) => s.value?.backends.where((b) => b.id == view.backendId).firstOrNull),
    );
    final label = backend?.label ?? view.backendId;
    final started = view.started || view.items.isNotEmpty;
    final files = sessionChangesOf(view.items.whereType<ToolChatItem>());
    final todos = [for (final todo in view.transcript.todos) TodoItem(todo.content, todo.status)];
    final goal = view.transcript.goal;
    // Newest first.
    final lanes = view.transcript.lanes.values.toList().reversed.toList();
    final plans = view.transcript.plans.reversed.toList();
    final transcript = view.transcript;
    final hasUsage =
        transcript.contextMax != null ||
        transcript.rateLimits.isNotEmpty ||
        transcript.cost != null ||
        (view.started && view.capabilities.context);
    final hasBridge = ref.watch(nativeBridgeProvider) != null;
    final extSessionId = _agentExtSessionId(view);
    final sessionPanels = hasBridge
        ? [
            for (final p in ref.watch(nativePanelsForBackendProvider(view.backendId)))
              if (p.placement.contains(DshGoPanel.sessionTab)) p,
          ]
        : const <NativePanel>[];
    final sessionCanvases = hasBridge
        ? [
            for (final c in ref.watch(nativeCanvasesProvider(view.backendId)))
              if (c.placement.contains(DshGoPanel.sessionTab)) c,
          ]
        : const <NativeCanvas>[];
    final panes = [
      (id: info, icon: AppIcons.info, label: l10n.shellPanelOverview),
      if (goal != null || todos.isNotEmpty || plans.isNotEmpty)
        (id: progress, icon: AppIcons.todo, label: l10n.hubTabProgress),
      if (lanes.isNotEmpty) (id: subagents, icon: AppIcons.subagents, label: l10n.hubTabSubagents),
      if (files.isNotEmpty) (id: changes, icon: AppIcons.diff, label: l10n.hubTabChanges),
      if (hasUsage) (id: usage, icon: AppIcons.chart, label: l10n.activityUsage),
      if (sessionPanels.isNotEmpty || sessionCanvases.isNotEmpty)
        (id: plugins, icon: AppIcons.plugin, label: l10n.plugslotsChatEntry),
    ];
    final picked = ref.watch(agentPaneProvider);
    final pane = panes.any((p) => p.id == picked) ? picked : info;
    void show(String id) {
      Feel.tick();
      ref.read(agentPaneProvider.notifier).select(id);
    }

    // What changes the conversation slides the phone's panel away, to the chat.
    void toChat() {
      if (context.mounted) ConversationPanelClose.of(context);
    }

    Future<void> handOff() async {
      await showAgentHandoffSheet(context);
      // Another agent has it now: its first message waits in the composer.
      if (context.mounted && ref.read(agentChatProvider).backendId != view.backendId) toChat();
    }

    final onOpen = this.onOpen;
    final destinations = onOpen == null
        ? const <DrawerDestination>[]
        : ref.watch(quickPanelProvider.select((p) => p.items));
    final body = switch (pane) {
      progress => _ProgressPane(goal: goal, todos: todos, plans: plans),
      subagents => _SubagentsPane(transcript: transcript),
      usage => ListView(
        padding: _paneListPadding,
        children: [AgentUsageBody(inset: 16, onCompacting: toChat)],
      ),
      changes => ChangesList(
        files: files,
        lastTurn: changesLastTurn(files, view.turns),
        padding: _paneListPadding,
        sessionId: extSessionId,
        backend: view.backendId,
      ),
      plugins => _AgentPluginsPane(
        panels: sessionPanels,
        canvases: sessionCanvases,
        sessionId: extSessionId,
        backend: view.backendId,
      ),
      _ => _Overview(
        view: view,
        label: label,
        version: view.transcript.backendVersion ?? backend?.version,
        started: started,
        hasBridge: hasBridge,
        extSessionId: extSessionId,
        files: files,
        todos: todos,
        lanes: lanes,
        onPane: show,
        onHandOff: () => unawaited(handOff()),
        // A new chat has little to show yet: the shortcuts are a list, as on 快捷入口.
        shortcuts: started ? const [] : destinations,
        onOpen: onOpen,
      ),
    };
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 8, 8),
          child: Row(
            children: [
              AgentMark(id: view.backendId, label: label),
              const SizedBox(width: 10),
              Expanded(
                child: Semantics(
                  header: true,
                  child: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis, style: theme.textTheme.titleMedium),
                ),
              ),
              const SizedBox(width: 4),
              PanelKey(
                key: const ValueKey('agent-pane-history'),
                icon: AppIcons.history,
                label: l10n.agentBackendHistory,
                onTap: () => unawaited(showAgentHistorySheet(context, label: label, onPicked: toChat)),
              ),
              if (started)
                PanelKey(
                  key: const ValueKey('agent-pane-new-chat'),
                  icon: AppIcons.newChat,
                  label: l10n.commonNewChat,
                  onTap: () {
                    Feel.tick();
                    unawaited(ref.read(agentChatProvider.notifier).newChat());
                    toChat();
                  },
                ),
            ],
          ),
        ),
        if (panes.length > 1)
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
            child: Row(
              children: [
                for (final p in panes) ...[
                  PanelChip(
                    key: ValueKey('agent-pane-${p.id}'),
                    icon: p.icon,
                    label: p.label,
                    selected: p.id == pane,
                    onTap: () => show(p.id),
                  ),
                  if (p != panes.last) const SizedBox(width: 6),
                ],
              ],
            ),
          ),
        Expanded(
          // Not the chat's scroll controller, which a tap on the status bar goes to.
          child: PrimaryScrollController.none(
            child: AnimatedSwitcher(
              duration: AppMotion.of(context, AppMotion.quick),
              child: KeyedSubtree(key: ValueKey('${view.backendId}/${view.session?.sessionId}/$pane'), child: body),
            ),
          ),
        ),
        if (started && onOpen != null && destinations.isNotEmpty)
          PanelShortcuts(destinations: destinations, onOpen: onOpen),
      ],
    );
  }
}

/// 对话详情 beside the chat on a wide window while an external agent's conversation
/// is open: the column's bar on the chat header's line, then [AgentConversationPanel].
class AgentDetailPanel extends StatelessWidget {
  const AgentDetailPanel({super.key});

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      SizedBox(height: MediaQuery.paddingOf(context).top),
      DetailPanelBar(height: ChatHeader.barHeightOf(context)),
      const Expanded(child: SafeArea(top: false, left: false, right: false, child: AgentConversationPanel())),
    ],
  );
}

/// Opens 对话详情 of the agent's conversation in the window's form, as
/// [SessionDetailPage.open] does DSH's: beside the chat (folded when [toggle]
/// and it already shows), the sheet, or a page. [pane] picks the pane first.
void openAgentDetail(BuildContext context, {String? pane, bool toggle = false}) {
  final container = ProviderScope.containerOf(context, listen: false);
  if (pane != null) container.read(agentPaneProvider.notifier).select(pane);
  final prefs = container.read(layoutPrefsProvider);
  final layout =
      AdaptiveChrome.layoutOf(context) ??
      AdaptiveLayout.resolve(
        window: MediaQuery.sizeOf(context),
        padding: MediaQuery.paddingOf(context),
        hasSession: true,
        sidebarOpen: prefs.sidebarOpen,
        panelOpen: prefs.panelOpen,
      );
  final panel = container.read(layoutPrefsProvider.notifier);
  final navigator = Navigator.of(context);
  switch (layout.detail) {
    case DetailPresentation.panel:
      navigator.popUntil((route) => route.isFirst);
      panel.setPanelOpen(!(toggle && layout.panelShown && pane == null));
    case DetailPresentation.page:
      unawaited(navigator.push(MaterialPageRoute<void>(builder: (_) => const AgentDetailPage())));
    case DetailPresentation.sheet:
      unawaited(
        showDetailSheet(context, builder: (_) => const _AgentDetailSheet(), onWide: () => panel.setPanelOpen(true)),
      );
  }
}

/// 对话详情 on a phone: SessionDetailPage's bar (‹, the name), then
/// [AgentConversationPanel]; what takes you back to the chat closes it.
class AgentDetailPage extends StatelessWidget {
  const AgentDetailPage({super.key});

  @override
  Widget build(BuildContext context) => AnnotatedRegion<SystemUiOverlayStyle>(
    value: dshSystemOverlay(Theme.of(context).brightness),
    child: AppBackdrop(
      child: Scaffold(
        backgroundColor: Colors.transparent,
        body: SideSafeArea(
          child: SafeArea(
            left: false,
            right: false,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                SizedBox(
                  height: 56,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 12),
                    child: Row(
                      children: [
                        GlassIconButton(
                          icon: AppIcons.back,
                          tooltip: context.l10n.commonBack,
                          onPressed: () => Navigator.of(context).maybePop(),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Semantics(
                            header: true,
                            child: Text(
                              context.l10n.hubSessionDetails,
                              textAlign: TextAlign.center,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: Theme.of(context).textTheme.titleMedium,
                            ),
                          ),
                        ),
                        // Mirrors the back key: the title stays centred.
                        const SizedBox(width: 8 + 44),
                      ],
                    ),
                  ),
                ),
                Expanded(
                  child: ConversationPanelClose(
                    onClose: () => Navigator.of(context).maybePop(),
                    child: const AgentConversationPanel(),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    ),
  );
}

/// 对话详情 in the medium window's sheet: its title (which drags it), then the panel.
class _AgentDetailSheet extends StatelessWidget {
  const _AgentDetailSheet();

  @override
  Widget build(BuildContext context) {
    final title = SheetTitleBar(context.l10n.hubSessionDetails);
    return Column(
      children: [
        DetailSheetScope.maybeOf(context)?.dragArea(title) ?? title,
        Expanded(
          child: ConversationPanelClose(
            onClose: () => Navigator.of(context).maybePop(),
            child: const AgentConversationPanel(),
          ),
        ),
      ],
    );
  }
}

// -----------------------------------------------------------------------------
// 信息

class _Overview extends StatelessWidget {
  const _Overview({
    required this.view,
    required this.label,
    required this.version,
    required this.started,
    required this.hasBridge,
    required this.extSessionId,
    required this.files,
    required this.todos,
    required this.lanes,
    required this.onPane,
    required this.onHandOff,
    required this.shortcuts,
    required this.onOpen,
  });

  final AgentChatView view;

  /// The agent's name.
  final String label;
  final String? version;
  final bool started;
  final bool hasBridge;
  final String? extSessionId;
  final List<FileChange> files;
  final List<TodoItem> todos;
  final List<AgentLane> lanes;
  final ValueChanged<String> onPane;
  final VoidCallback onHandOff;
  final List<DrawerDestination> shortcuts;
  final ValueChanged<DrawerDestination>? onOpen;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final goal = view.transcript.goal;
    final onOpen = this.onOpen;
    return ListView(
      padding: const EdgeInsets.only(top: 8, bottom: 8),
      children: [
        _Title(view: view, label: label, started: started),
        if (started)
          _Figures(
            view: view,
            files: files.length,
            onChanges: files.isEmpty ? null : () => onPane(AgentConversationPanel.changes),
          ),
        _Basics(view: view, version: version, started: started, onHandOff: onHandOff),
        if (hasBridge && extSessionId != null)
          NativeOverviewCards(sessionId: extSessionId!, backend: view.backendId),
        if (view.capabilities.account && view.session != null)
          AgentAccountCard(key: ValueKey(view.session!.key), backendId: view.backendId),
        if (goal != null || todos.isNotEmpty)
          _Progress(goal: goal, todos: todos, onMore: () => onPane(AgentConversationPanel.progress)),
        if (lanes.isNotEmpty) _Subagents(lanes: lanes, onMore: () => onPane(AgentConversationPanel.subagents)),
        if (onOpen != null && shortcuts.isNotEmpty)
          PanelCard(
            title: l10n.shellQuickPanel,
            children: [
              for (final destination in shortcuts)
                ListPageRow(
                  key: ValueKey('quick-panel-${destination.name}'),
                  icon: destination.icon,
                  title: destination.label(l10n),
                  chevron: false,
                  onTap: () => onOpen(destination),
                ),
            ],
          ),
      ],
    );
  }
}

/// The conversation's title and how far it has come; a new chat says where it runs.
class _Title extends ConsumerWidget {
  const _Title({required this.view, required this.label, required this.started});

  final AgentChatView view;
  final String label;
  final bool started;

  Future<void> _rename(BuildContext context, WidgetRef ref) async {
    final controller = ref.read(agentChatProvider.notifier);
    final title = await showTextPrompt(
      context,
      title: context.l10n.commonRename,
      initial: view.title?.trim() ?? '',
      maxLength: 80,
    );
    if (title != null && title.trim().isNotEmpty) await controller.renameSession(title.trim());
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final turns = view.turns;
    final title = view.title?.trim() ?? '';
    final line = !started
        ? (view.opening ? l10n.agentBackendStarting(label) : l10n.agentBackendEmptyHint(label))
        : turns.isEmpty
        ? l10n.hubSessionNoTurns
        : view.running
        ? l10n.hubSessionTurnsRunning(turns.length)
        : l10n.hubSessionTurns(turns.length);
    // DSH's title is a key to rename it; so is this one where the agent takes a name.
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: view.capabilities.rename ? () => unawaited(_rename(context, ref)) : null,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(24, 4, 24, 18),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              title.isEmpty ? l10n.commonNewChat : title,
              maxLines: 3,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.titleMedium,
            ),
            const SizedBox(height: 4),
            Text(
              line,
              maxLines: started ? 1 : 3,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.bodySmall?.copyWith(color: DshColors.of(context).textTertiary),
            ),
          ],
        ),
      ),
    );
  }
}

/// Time, steps, changed files and output speed, then the context window and the
/// tokens spent.
class _Figures extends StatelessWidget {
  const _Figures({required this.view, required this.files, required this.onChanges});

  final AgentChatView view;
  final int files;

  /// To 改动; null without changes.
  final VoidCallback? onChanges;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final turns = view.turns;
    final running = turns.where((t) => t.running).lastOrNull;
    final finished = turns.fold(Duration.zero, (sum, t) => sum + (t.duration ?? Duration.zero));
    final steps = turns.fold(0, (sum, t) => sum + t.steps);
    final speed = speedFigure(tracesTokensPerSecond(turns));
    final usage = turns.expand((t) => t.spans).fold(TraceUsage.zero, (sum, s) => sum.add(s.usage));
    void openContext() => unawaited(showAgentUsageSheet(context));

    Widget stat(Key key, Widget figure, VoidCallback? onTap) => Expanded(
      child: InkWell(
        key: key,
        onTap: onTap,
        customBorder: Squircle.border(AppShape.sm),
        child: Padding(padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 6), child: figure),
      ),
    );

    return PanelCard(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 6, 12, 0),
          child: PanelFigures(
            labels: [
              l10n.hubSessionElapsed,
              l10n.hubSessionSteps,
              l10n.hubSessionChangedFiles,
              l10n.hubSessionTokenSpeed,
            ],
            labelStyle: Theme.of(context).textTheme.bodySmall!,
            children: [
              stat(
                const ValueKey('agent-overview-elapsed'),
                running == null
                    ? HeroStat(value: formatClock(finished), label: l10n.hubSessionElapsed)
                    : LiveElapsed(
                        since: running.start,
                        builder: (context, live) => HeroStat(
                          value: formatClock(finished + (live ?? Duration.zero)),
                          label: l10n.hubSessionElapsed,
                        ),
                      ),
                null,
              ),
              stat(
                const ValueKey('agent-overview-steps'),
                HeroStat(value: '$steps', label: l10n.hubSessionSteps),
                null,
              ),
              stat(
                const ValueKey('agent-overview-files'),
                HeroStat(value: '$files', label: l10n.hubSessionChangedFiles),
                onChanges,
              ),
              stat(
                const ValueKey('agent-overview-speed'),
                HeroStat(value: speed ?? '—', label: l10n.hubSessionTokenSpeed),
                openContext,
              ),
            ],
          ),
        ),
        PanelContextRow(
          fraction: view.contextFraction,
          used: view.transcript.contextUsed,
          window: view.transcript.contextMax,
          hasTokens: usage.total > 0,
          facts: [
            if (usage.total > 0) l10n.shellPanelTokensUsed(formatTokens(usage.total)),
            if (usage.cacheHitRate case final rate?) l10n.hubSessionCacheHit(formatPercent(rate)),
          ],
          onTap: openContext,
        ),
      ],
    );
  }
}

/// Where and how it runs: workspace, host, model, thinking depth, permission mode,
/// usage limits, cost and the agent's version, its settings page; then writing its
/// instruction file and handing it to another agent. The settable ones open their
/// sheet (model, mode, usage).
class _Basics extends ConsumerWidget {
  const _Basics({required this.view, required this.version, required this.started, required this.onHandOff});

  final AgentChatView view;
  final String? version;
  final bool started;

  /// 「换个 Agent 接着做」.
  final VoidCallback onHandOff;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final caps = view.capabilities;
    final transcript = view.transcript;
    // A new chat starts in the drawer's workspace when one is picked.
    final cwd = [
      transcript.cwd,
      view.session?.cwd,
      if (!started) ref.watch(selectedWorkspaceProvider)?.path,
    ].firstWhere((c) => c?.isNotEmpty ?? false, orElse: () => null);
    final workspace = folderLabel(cwd);
    final host = ref.watch(activeHostProvider);
    final connection = ref.watch(passiveActiveConnectionProvider);
    final hostDisplay = connection?.label ??
        (host.isLocal ? l10n.commonThisPhone : hostLabel(host.kind, ref.watch(hostNameProvider(host))));
    final model = view.model;
    final modelName = caps.models.where((o) => o.id == model).firstOrNull?.label ?? agentShortModel(model);
    final effort = switch (view.effort) {
      final id? => effortLabel(id, caps.efforts.where((o) => o.id == id).firstOrNull?.label),
      null => null,
    };
    final controls = ref.watch(agentChatControlsProvider).view;
    final modeOptions = controls.capabilities.modes;
    final modeId = controls.mode;
    final mode = switch (modeId) {
      final id? => modeOptions.where((o) => o.id == id).firstOrNull?.label ?? id,
      null when modeOptions.isNotEmpty =>
        agentActiveModeOption(controls)?.label ?? l10n.commonDefault,
      null => null,
    };
    AgentRateWindow? limit;
    for (final window in transcript.rateLimits) {
      if (window.utilization > (limit?.utilization ?? -1)) limit = window;
    }
    final cost = transcript.cost;
    final backendInfo = ref.watch(
      agentBackendsProvider.select((s) => s.value?.backends.where((b) => b.id == view.backendId).firstOrNull),
    );
    final hasBridge = ref.watch(nativeBridgeProvider) != null;
    final sessionActions = hasBridge
        ? ref.watch(nativeSessionActionsForBackendProvider(view.backendId))
        : const <NativeAction>[];
    final extSessionId = _agentExtSessionId(view);
    VoidCallback sheet(Future<void> Function(BuildContext context) show) =>
        () => unawaited(show(context));
    return LayoutBuilder(
      builder: (context, constraints) {
        final under = panelValueUnder(context, constraints);
        ListPageRow setting({
          Key? key,
          IconData? icon,
          Widget? leading,
          required String title,
          String? value,
          VoidCallback? onTap,
        }) => ListPageRow(
          key: key,
          icon: icon,
          leading: leading,
          title: title,
          value: under ? null : value,
          subtitle: under ? value : null,
          onTap: onTap,
        );
        return PanelCard(
          children: [
            if (workspace != null)
              setting(
                key: const ValueKey('agent-overview-workspace'),
                icon: AppIcons.workspace,
                title: l10n.shellPanelWorkspace,
                value: workspace,
              ),
            setting(
              icon: AppIcons.remoteHosts,
              title: l10n.shellPanelHost,
              value: hostDisplay,
            ),
            // Its official sign-in or a channel: a tap switches.
            if (agentHasChannels(backendInfo))
              setting(
                key: const ValueKey('agent-overview-channel'),
                icon: AppIcons.apiKey,
                title: l10n.channelCurrent,
                value: agentRouteLabel(l10n, backendInfo!.activeChannel),
                onTap: () => unawaited(showAgentChannelSheet(context, ref, view.backendId)),
              ),
            if (modelName != null)
              setting(
                key: const ValueKey('agent-overview-model'),
                icon: AppIcons.model,
                title: l10n.shellPanelModel,
                value: modelName,
                onTap: caps.canSwitchModel ? sheet(showAgentModelSheet) : null,
              ),
            if (effort != null)
              setting(
                key: const ValueKey('agent-overview-effort'),
                leading: ThinkGlyph(size: 20, color: Theme.of(context).colorScheme.onSurfaceVariant),
                title: l10n.engineFieldReasoningEffort,
                value: effort,
                onTap: caps.efforts.isNotEmpty ? sheet(showAgentModelSheet) : null,
              ),
            if (mode != null || modeOptions.isNotEmpty)
              setting(
                key: const ValueKey('agent-overview-mode'),
                icon: agentModeIsBypass(modeId) ? AppIcons.permissionRisky : AppIcons.permissions,
                title: l10n.agentControlMode,
                value: mode ?? l10n.commonDefault,
                onTap: modeOptions.isNotEmpty ? sheet(showAgentModeSheet) : null,
              ),
            if (limit != null)
              setting(
                key: const ValueKey('agent-overview-limits'),
                icon: AppIcons.chart,
                title: l10n.agentControlLimits,
                value: '${agentRateWindowLabel(l10n, limit.name)} ${formatPercent(limit.utilization.clamp(0.0, 1.0))}',
                onTap: sheet(showAgentUsageSheet),
              ),
            if (cost != null)
              setting(
                icon: AppIcons.balance,
                title: l10n.agentControlCost,
                value: agentMoney(cost),
                onTap: sheet(showAgentUsageSheet),
              ),
            if (version != null)
              setting(
                key: const ValueKey('agent-overview-version'),
                icon: AppIcons.info,
                title: l10n.commonVersion,
                value: version,
              ),
            // The same terminal as a DSH chat's, opened in this chat's folder.
            setting(
              key: const ValueKey('agent-overview-terminal'),
              icon: AppIcons.terminal,
              title: l10n.botsTerminal,
              onTap: () => unawaited(openTerminal(context, ref, cwd: view.transcript.cwd ?? view.session?.cwd)),
            ),
            setting(
              key: const ValueKey('agent-overview-settings'),
              icon: AppIcons.settings,
              title: l10n.agentSettingsTitle,
              onTap: () => unawaited(Navigator.of(context).push(AgentSettingsPage.route(view.backendId))),
            ),
            if (caps.init && view.session != null)
              setting(
                key: const ValueKey('agent-overview-init'),
                icon: AppIcons.instructions,
                title: l10n.agentControlInit(view.backendId == 'claude' ? 'CLAUDE.md' : 'AGENTS.md'),
                // It writes in the chat: back there to watch.
                onTap: view.running
                    ? null
                    : () {
                        Feel.tick();
                        unawaited(ref.read(agentChatProvider.notifier).init());
                        ConversationPanelClose.of(context);
                      },
              ),
            if (view.session != null)
              setting(
                key: const ValueKey('agent-overview-handoff'),
                icon: AppIcons.swap,
                title: l10n.agentHandoffTitle,
                onTap: onHandOff,
              ),
            // Its process on the Host stops; what was said stays.
            if (view.session case final session?)
              setting(
                key: const ValueKey('agent-overview-end'),
                icon: AppIcons.power,
                title: l10n.agentLiveEndSession,
                onTap: () => unawaited(
                  endAgentSessionsWithNotice(context, ref, [
                    AgentLiveSession(
                      key: session.key,
                      backendId: view.backendId,
                      sessionId: '',
                      cwd: '',
                      status: view.running ? 'running' : 'idle',
                    ),
                  ]),
                ),
              ),
            // What plugins can do to this external-agent conversation, each signed with its source.
            for (final action in sessionActions)
              setting(
                key: ValueKey('agent-overview-action|${action.package}|${action.id}'),
                icon: action.icon ?? AppIcons.plugin,
                title: action.label,
                value: ref.watch(nativePluginTitleProvider(action.package)),
                onTap: () => unawaited(
                  runNativeAction(
                    context,
                    ref,
                    action,
                    scope: DshGoScope(sessionId: extSessionId, backend: view.backendId),
                  ),
                ),
              ),
          ],
        );
      },
    );
  }
}

/// 进度: the goal, and what is left on the to-do list.
class _Progress extends StatelessWidget {
  const _Progress({required this.goal, required this.todos, required this.onMore});

  final AgentGoal? goal;
  final List<TodoItem> todos;
  final VoidCallback onMore;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final goal = this.goal;
    return PanelCard(
      title: l10n.hubTabProgress,
      onMore: onMore,
      children: [
        if (goal != null)
          ListPageRow(
            icon: goalPhaseIcon(goal.phase),
            iconColor: goalPhaseColor(context, goal.phase),
            title: goal.objective,
            titleMaxLines: 2,
            subtitle: [
              goalPhaseState(goal.phase, blockedReason: _blockedReason(goal)),
              ?_goalMeta(l10n, goal),
            ].join(' · '),
            onTap: onMore,
            chevron: false,
          ),
        if (todos.isNotEmpty) ...panelTodoRows(context, todos, onMore: onMore),
      ],
    );
  }
}

/// 子代理: who the agent sent out, and how each is doing.
class _Subagents extends StatelessWidget {
  const _Subagents({required this.lanes, required this.onMore});

  final List<AgentLane> lanes;
  final VoidCallback onMore;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final running = lanes.where((lane) => lane.status == 'running').length;
    final failed = lanes.where((lane) => lane.status == 'failed').length;
    final summary = [if (running > 0) l10n.botsRunningCount(running), if (failed > 0) l10n.botsFailedCount(failed)];
    return PanelCard(
      title: l10n.hubTabSubagents,
      summary: Text(summary.isEmpty ? l10n.botsSubagentCount(lanes.length) : summary.join(' · ')),
      onMore: onMore,
      children: [
        for (final lane in lanes.take(panelCardRows)) _LaneRow(lane: lane),
        if (lanes.length > panelCardRows)
          PanelMore(label: l10n.shellPanelMore(lanes.length - panelCardRows), onTap: onMore),
      ],
    );
  }
}

// -----------------------------------------------------------------------------
// 进度 · 子代理 in full (改动 is [ChangesList])

const _paneListPadding = EdgeInsets.only(top: 4, bottom: 16);

class _ProgressPane extends StatelessWidget {
  const _ProgressPane({required this.goal, required this.todos, required this.plans});

  final AgentGoal? goal;
  final List<TodoItem> todos;

  /// Newest first.
  final List<AgentPlan> plans;

  @override
  Widget build(BuildContext context) {
    final goal = this.goal;
    final sections = [
      if (goal != null)
        GoalCard(
          objective: goal.objective,
          phase: goal.phase,
          blockedReason: _blockedReason(goal),
          meta: _goalMeta(context.l10n, goal),
        ),
      if (todos.isNotEmpty) TodoListSection(todos: todos),
      for (final plan in plans) _PlanCard(key: ValueKey(plan.id), plan: plan, latest: plan == plans.first),
    ];
    return ListView(
      padding: _paneListPadding,
      children: [
        for (final (i, section) in sections.indexed) ...[
          if (i > 0) const SizedBox(height: 24),
          FadeSlideIn(index: i, child: section),
        ],
      ],
    );
  }
}

class _SubagentsPane extends StatelessWidget {
  const _SubagentsPane({required this.transcript});

  final AgentTranscript transcript;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    // Each subagent under the one that sent it out; the newest of the main
    // agent's first.
    final families = <List<({AgentLane lane, int indent})>>[];
    for (final row in transcript.laneTree) {
      row.indent == 0 ? families.add([row]) : families.last.add(row);
    }
    final rows = [for (final family in families.reversed) ...family];
    final relays = transcript.relays.reversed.toList();
    final names = {
      for (final lane in transcript.lanes.values) ?lane.agentId: lane.kind ?? goalHeadline(lane.description),
    };
    String who(String? id) => id == null ? l10n.agentRelayMain : names[id] ?? id;
    return ListView(
      padding: _paneListPadding,
      children: [
        ListPageCard(
          title: l10n.botsSubagentCount(rows.length),
          children: [
            for (final (i, row) in rows.indexed)
              FadeSlideIn(
                index: i,
                child: _LaneRow(lane: row.lane, indent: row.indent),
              ),
          ],
        ),
        if (relays.isNotEmpty) ...[
          const SizedBox(height: 24),
          ListPageCard(
            title: l10n.agentRelaysTitle,
            children: [
              for (final relay in relays)
                ListPageRow(
                  icon: AppIcons.steer,
                  title: relay.text.isEmpty ? '${who(relay.from)} → ${who(relay.to)}' : relay.text,
                  titleMaxLines: 3,
                  subtitle: [
                    if (relay.text.isNotEmpty) '${who(relay.from)} → ${who(relay.to)}',
                    ?_relayState(l10n, relay.state),
                  ].join(' · '),
                  chevron: false,
                ),
            ],
          ),
        ],
      ],
    );
  }
}

String? _relayState(L10n l10n, String state) => switch (state) {
  'issued' || 'queued' => l10n.agentRelaySent,
  'delivered' => l10n.agentRelayDelivered,
  'held' => l10n.agentRelayHeld,
  'refused' => l10n.agentRelayRefused,
  'expired' => l10n.agentRelayExpired,
  _ => null,
};

/// A plan the agent put up for approval: when, whether it still waits, and
/// its text (the latest one open, older ones folded).
class _PlanCard extends StatefulWidget {
  const _PlanCard({super.key, required this.plan, required this.latest});

  final AgentPlan plan;
  final bool latest;

  @override
  State<_PlanCard> createState() => _PlanCardState();
}

class _PlanCardState extends State<_PlanCard> {
  late bool _shown = widget.latest;
  var _expanded = false;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final plan = widget.plan;
    return ListPageCard(
      title: widget.latest ? l10n.agentPlansTitle : null,
      children: [
        ListPageRow(
          icon: AppIcons.planMode,
          title: goalHeadline(plan.text.replaceFirst(RegExp(r'^\s*#+\s*'), '')),
          subtitle: [if (plan.open) l10n.agentPlanOpen, if (plan.time case final at?) formatWhen(at)].join(' · '),
          chevron: false,
          trailing: Icon(_shown ? AppIcons.collapse : AppIcons.expand, size: 18),
          onTap: () {
            Feel.tick();
            setState(() => _shown = !_shown);
          },
        ),
        if (_shown)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: _expanded ? null : () => setState(() => _expanded = true),
              child: AgentPlanWell(text: plan.text, expanded: _expanded),
            ),
          ),
      ],
    );
  }
}

/// A subagent: what it was asked, how it is doing, what it has used; it opens
/// its own conversation.
class _LaneRow extends StatelessWidget {
  const _LaneRow({required this.lane, this.indent = 0});

  final AgentLane lane;

  /// How deep under the subagent that sent it out.
  final int indent;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final running = lane.status == 'running';
    final (tone, state) = switch (lane.status) {
      'running' => (StatusTone.busy, l10n.agentLaneRunning),
      'completed' => (StatusTone.ok, l10n.agentLaneDone),
      'failed' => (StatusTone.error, l10n.agentLaneFailed),
      'cancelled' => (StatusTone.idle, l10n.agentLaneCancelled),
      _ => (StatusTone.idle, l10n.agentLaneUnknown),
    };
    final facts = [
      if (running && (lane.lastTool?.isNotEmpty ?? false)) lane.lastTool!,
      ?lane.model,
      if (lane.toolUses case final uses?) l10n.agentLaneTools(uses),
      if (lane.durationMs case final ms?) formatSpan(Duration(milliseconds: ms)),
    ];
    final title = goalHeadline(lane.description);
    final style = Theme.of(context).textTheme.bodySmall?.copyWith(color: DshColors.of(context).textTertiary);
    return Padding(
      padding: EdgeInsets.only(left: 20.0 * indent.clamp(0, 3)),
      child: AgentRow(
        name: lane.kind ?? title,
        title: title.isEmpty ? l10n.agentLaneTitle : title,
        subtitle: Text(
          facts.isEmpty ? lane.kind ?? state : facts.join(' · '),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: style == null ? null : AppType.tabular(style),
        ),
        tone: tone,
        stateLabel: state,
        onTap: () => Navigator.of(context).push(AgentLanePage.route(lane.callId)),
      ),
    );
  }
}

// -----------------------------------------------------------------------------

String? _blockedReason(AgentGoal goal) => switch (goal.blocked?.trim()) {
  final reason? when reason.isNotEmpty && goal.phase == 'blocked' => reason,
  _ => null,
};

/// The budget spent and the time taken, when the agent reports them.
String? _goalMeta(L10n l10n, AgentGoal goal) {
  final parts = [
    if (goal.tokenBudget case final budget? when budget > 0)
      l10n.agentControlGoalBudget(formatTokens(goal.tokensUsed ?? 0), formatTokens(budget)),
    if (goal.seconds case final seconds? when seconds > 0) formatSpan(Duration(seconds: seconds)),
  ];
  return parts.isEmpty ? null : parts.join(' · ');
}

String? _agentExtSessionId(AgentChatView view) =>
    view.sessionId == null || view.sessionId!.isEmpty ? null : 'ext:${view.backendId}:${view.sessionId}';

/// Native plugin `session.tab` panels and canvases adapted to this external agent backend.
class _AgentPluginsPane extends StatelessWidget {
  const _AgentPluginsPane({
    required this.panels,
    required this.canvases,
    required this.sessionId,
    required this.backend,
  });

  final List<NativePanel> panels;
  final List<NativeCanvas> canvases;
  final String? sessionId;
  final String backend;

  @override
  Widget build(BuildContext context) {
    if (panels.isEmpty && canvases.length == 1) {
      final canvas = canvases.single;
      return KeyedSubtree(
        key: ValueKey('agent-session-canvas|${canvas.package}|${canvas.id}'),
        child: NativeCanvasView(canvas: canvas, sessionId: sessionId, backend: backend, embedded: true),
      );
    }
    final items = <Widget>[
      for (final panel in panels) NativePanelView(panel: panel, sessionId: sessionId, backend: backend),
      for (final canvas in canvases)
        KeyedSubtree(
          key: ValueKey('agent-session-canvas|${canvas.package}|${canvas.id}'),
          child: NativeCanvasEntryCard(canvas: canvas, sessionId: sessionId, backend: backend),
        ),
    ];
    return ListView.separated(
      padding: _paneListPadding,
      itemCount: items.length,
      separatorBuilder: (_, _) => const SizedBox(height: 12),
      itemBuilder: (context, i) => items[i],
    );
  }
}
