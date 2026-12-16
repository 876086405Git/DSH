// What an open conversation with an external agent has loaded on the Host —
// its MCP servers, skills and subagents, the instruction files it reads — as
// a card on Agent 设置 and a page for each.
//
// ```
//     扩展与指令
//   ╭ ⧉ MCP 服务器                     3 个 › ╮
//   │ ✦ 技能与子代理                     5 个 › │
//   ╰ ▤ 指令文件                        2 个 › ╯
// ```
//
// Read from the open session (`inventory`): without one the card says when it
// will show, and a Host that predates it asks to be updated.

import 'dart:async';

import 'package:dsh_client/dsh_client.dart' show DshException;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../l10n/l10n.dart';
import '../../state/agent_backend_state.dart';
import '../../state/agent_settings_state.dart';
import '../common/app_sheet.dart';
import '../common/list_page_row.dart';
import '../common/sheet_title_bar.dart';
import '../common/status_dot.dart' show StatusTone;
import '../features/feature_widgets.dart';
import '../providers/provider_widgets.dart' show ProviderDot;
import '../settings/settings_widgets.dart' show SettingsTile;
import '../shell/page_frame.dart';
import '../theme/app_icons.dart';
import '../theme/theme.dart';
import 'agent_instruction_file_page.dart';

/// The pages the card leads to.
enum AgentInventoryPart { mcp, skills, instructions }

/// 扩展与指令 on [backendId]'s settings page.
class AgentInventoryCard extends ConsumerWidget {
  const AgentInventoryCard({super.key, required this.backendId});

  final String backendId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final async = ref.watch(agentInventoryProvider(backendId));
    final inventory = async.value;
    Widget card(List<Widget> rows) => Padding(
      padding: const EdgeInsets.only(bottom: 24),
      child: ListPageCard(title: l10n.agentInventoryGroup, children: rows),
    );
    // Nothing to list yet: one quiet row saying when there will be.
    Widget quiet(String why, {VoidCallback? onTap}) => card([
      ListPageRow(
        icon: AppIcons.pluginInventory,
        iconColor: DshColors.of(context).textTertiary,
        title: l10n.agentInventoryAll,
        subtitle: why,
        onTap: onTap,
      ),
    ]);
    if (async.hasError && !async.isLoading) {
      return agentOpUnsupported(async.error)
          ? quiet(l10n.agentInventoryUpdateHost)
          : quiet(l10n.agentInventoryFailed, onTap: () => ref.invalidate(agentInventoryProvider(backendId)));
    }
    if (!async.isLoading && inventory == null) return quiet(l10n.agentInventoryLater);
    String? count(int? n) => switch (n) {
      null => null,
      0 => l10n.agentInventoryNone,
      final n => l10n.agentInventoryCount(n),
    };
    void open(AgentInventoryPart part) =>
        unawaited(Navigator.of(context).push(AgentInventoryPage.route(backendId, part)));
    return card([
      ListPageRow(
        icon: AppIcons.pluginInventory,
        title: l10n.agentInventoryMcp,
        value: count(inventory?.mcpServers.length),
        onTap: () => open(AgentInventoryPart.mcp),
      ),
      ListPageRow(
        icon: AppIcons.skill,
        title: l10n.agentInventorySkills,
        value: count(inventory == null ? null : inventory.skills.length + inventory.subagents.length),
        onTap: () => open(AgentInventoryPart.skills),
      ),
      ListPageRow(
        icon: AppIcons.instructions,
        title: l10n.agentInventoryInstructions,
        value: count(inventory?.instructionFiles.where((f) => f.exists).length),
        onTap: () => open(AgentInventoryPart.instructions),
      ),
    ]);
  }
}

/// One [part] of what [backendId]'s open conversation has loaded.
class AgentInventoryPage extends ConsumerWidget {
  const AgentInventoryPage({super.key, required this.backendId, required this.part});

  static Route<void> route(String backendId, AgentInventoryPart part) => MaterialPageRoute<void>(
    builder: (_) => AgentInventoryPage(backendId: backendId, part: part),
  );

  final String backendId;
  final AgentInventoryPart part;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final async = ref.watch(agentInventoryProvider(backendId));
    final agent =
        ref
            .watch(agentBackendsProvider.select((s) => s.value?.backends.where((b) => b.id == backendId).firstOrNull))
            ?.label ??
        backendId;
    final title = switch (part) {
      AgentInventoryPart.mcp => l10n.agentInventoryMcp,
      AgentInventoryPart.skills => l10n.agentInventorySkills,
      AgentInventoryPart.instructions => l10n.agentInventoryInstructions,
    };
    final inventory = async.value;
    final List<Widget> children;
    if (async.hasError && !async.isLoading) {
      children = [
        if (agentOpUnsupported(async.error))
          FeatureMessage(
            icon: AppIcons.checkUpdate,
            title: l10n.agentInventoryUpdateHost,
            body: l10n.agentInventoryUpdateHostHint,
          )
        else
          FeatureMessage.error(
            title: l10n.agentInventoryFailed,
            error: async.error!,
            onRetry: () => ref.invalidate(agentInventoryProvider(backendId)),
          ),
      ];
    } else if (inventory == null) {
      children = [
        if (async.isLoading)
          const FeatureLoading()
        else
          FeatureMessage(icon: AppIcons.pluginInventory, title: l10n.agentInventoryLater),
      ];
    } else {
      final rows = switch (part) {
        AgentInventoryPart.mcp => _mcp(context, ref, inventory.mcpServers),
        AgentInventoryPart.skills => _skills(context, inventory.skills, inventory.subagents),
        AgentInventoryPart.instructions => _instructions(context, inventory.instructionFiles),
      };
      children = rows.isEmpty
          ? [
              FeatureMessage(
                icon: AppIcons.pluginInventory,
                title: switch (part) {
                  AgentInventoryPart.mcp => l10n.agentInventoryNoMcp,
                  AgentInventoryPart.skills => l10n.agentInventoryNoSkills,
                  AgentInventoryPart.instructions => l10n.agentInventoryNoInstructions,
                },
              ),
            ]
          : [...rows, FeatureNote(l10n.agentInventoryNote(agent))];
    }
    return AppPage.list(title: title, children: children);
  }

  /// A server's actions in the open session: reconnect it, turn it on or off.
  Future<void> _mcpActions(BuildContext context, WidgetRef ref, String name, {required bool off}) async {
    final l10n = context.l10n;
    final caps = ref.read(agentChatProvider).capabilities;
    final controller = ref.read(agentChatProvider.notifier);
    SettingsTile action(BuildContext sheet, IconData icon, String title, Future<void> Function() run) =>
        SettingsTile(icon: icon, tinted: false, chevron: false, title: title, onTap: () => Navigator.pop(sheet, run));
    final run = await showAppSheet<Future<void> Function()>(
      context,
      builder: (sheet) => SafeArea(
        top: false,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SheetTitleBar(name),
            SheetGroup(
              margin: const EdgeInsets.symmetric(horizontal: SheetTitleBar.inset),
              children: [
                if (caps.mcpReconnect && !off)
                  action(sheet, AppIcons.refresh, l10n.agentMcpReconnect, () => controller.reconnectMcp(name)),
                if (caps.mcpToggle)
                  action(
                    sheet,
                    off ? AppIcons.completed : AppIcons.stopped,
                    off ? l10n.agentMcpEnable : l10n.agentMcpDisable,
                    () => controller.setMcpEnabled(name, enabled: off),
                  ),
              ],
            ),
            const SizedBox(height: 20),
          ],
        ),
      ),
    );
    if (run == null) return;
    try {
      await run();
    } on DshException catch (error) {
      if (context.mounted) {
        ScaffoldMessenger.maybeOf(context)
            ?.showSnackBar(SnackBar(content: Text(l10n.agentMcpActionFailed(error.message))));
      }
    }
    if (context.mounted) ref.invalidate(agentInventoryProvider(backendId));
  }

  List<Widget> _mcp(
    BuildContext context,
    WidgetRef ref,
    List<({String name, String status, int? toolCount, String? scope})> servers,
  ) {
    final l10n = context.l10n;
    if (servers.isEmpty) return const [];
    final caps = ref.watch(agentChatProvider.select((v) => v.backendId == backendId ? v.capabilities : null));
    bool acts(String status) => caps != null && (caps.mcpToggle || (caps.mcpReconnect && status != 'disabled'));
    return [
      ListPageCard(
        children: [
          for (final server in servers)
            ListPageRow(
              icon: AppIcons.pluginInventory,
              title: server.name,
              subtitle: [
                switch (server.status) {
                  'connected' => l10n.agentMcpConnected,
                  'failed' => l10n.agentMcpFailed,
                  'needs-auth' => l10n.agentMcpNeedsAuth,
                  'disabled' => l10n.agentMcpDisabled,
                  _ => l10n.agentMcpPending,
                },
                if (server.toolCount case final count?) l10n.agentMcpTools(count),
                ?_scope(l10n, server.scope),
              ].join(' · '),
              onTap: acts(server.status)
                  ? () => unawaited(_mcpActions(context, ref, server.name, off: server.status == 'disabled'))
                  : null,
              trailing: ProviderDot(switch (server.status) {
                'connected' => StatusTone.ok,
                'failed' => StatusTone.error,
                'needs-auth' => StatusTone.warn,
                'disabled' => StatusTone.idle,
                _ => StatusTone.busy,
              }),
            ),
        ],
      ),
    ];
  }

  List<Widget> _skills(
    BuildContext context,
    List<({String name, String? description, String? scope})> skills,
    List<({String name, String? description})> subagents,
  ) {
    final l10n = context.l10n;
    ListPageRow row(IconData icon, String name, String? description) =>
        ListPageRow(icon: icon, title: name, subtitle: description, subtitleMaxLines: 2);
    return [
      if (skills.isNotEmpty)
        ListPageCard(
          title: l10n.agentContextSkills,
          children: [for (final skill in skills) row(AppIcons.skill, skill.name, skill.description)],
        ),
      if (skills.isNotEmpty && subagents.isNotEmpty) const SizedBox(height: 24),
      if (subagents.isNotEmpty)
        ListPageCard(
          title: l10n.hubTabSubagents,
          children: [for (final agent in subagents) row(AppIcons.subagents, agent.name, agent.description)],
        ),
    ];
  }

  List<Widget> _instructions(BuildContext context, List<({String path, String scope, bool exists})> files) {
    final l10n = context.l10n;
    if (files.isEmpty) return const [];
    return [
      ListPageCard(
        children: [
          for (final file in files)
            ListPageRow(
              icon: file.exists ? AppIcons.instructions : AppIcons.fileNew,
              title: instructionFileName(file.path),
              subtitle: [?_scope(l10n, file.scope), file.exists ? file.path : l10n.agentInstructionNew].join(' · '),
              chevron: true,
              onTap: () => unawaited(
                Navigator.of(context)
                    .push(AgentInstructionFilePage.route(backendId: backendId, path: file.path, exists: file.exists)),
              ),
            ),
        ],
      ),
    ];
  }
}

String? _scope(L10n l10n, String? scope) => switch (scope) {
  'project' => l10n.agentScopeProject,
  'user' => l10n.agentScopeUser,
  'local' => l10n.agentScopeLocal,
  _ => null,
};
