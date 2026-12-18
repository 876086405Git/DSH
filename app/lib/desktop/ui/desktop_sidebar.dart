// The desktop window's left column: where to go, the conversations, and this computer.
// Folded to 68 it keeps the icons where they were and lets the words go.
//
// ```
//   ▢ 对话                          ▢
//   ⬡ 蜂巢               1          ⬡
//   ▭ 设备               2          ▭
//   ◎ Agent                         ◎
//
//   最近                  ⋯  ✎      ✎
//   [全部] [运行中] [待确认]
//   今天
//     修复登录重复提交      ●
//     给设置页加深色模式
//   …
//   ● 书房电脑               ⚙      ●
//     2 台设备在线                   ⚙
// ```

import 'dart:async';
import 'dart:ui' show lerpDouble;

import 'package:dsh_client/dsh_client.dart' show AgentBackendInfo, AgentLiveSession;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../l10n/l10n.dart';
import '../../state/agent_backend_state.dart';
import '../../state/agent_known_state.dart';
import '../../state/agent_live_state.dart';
import '../../state/connection_state.dart';
import '../../state/drawer_view_state.dart';
import '../../state/hive_state.dart';
import '../../state/update_state.dart';
import '../../state/workspaces_state.dart';
import '../../ui/chat/agent/agent_mark.dart';
import '../../ui/common/scroll_edge_fade.dart';
import '../../ui/common/status_dot.dart';
import '../../ui/remote/channels/agent_route_chip.dart';
import '../../ui/remote/channels/channel_bits.dart' show agentHasChannels;
import '../../ui/shell/drawer/drawer_actions.dart' show openDrawerViewOptions;
import '../../ui/shell/drawer/drawer_filter_bar.dart';
import '../../ui/shell/sessions_drawer.dart';
import '../../ui/theme/app_icons.dart';
import '../../ui/theme/theme.dart';
import '../../ui/workspace/workspace_switcher.dart';
import '../this_computer.dart';
import 'desktop_bits.dart';
import 'desktop_layout_state.dart';
import 'desktop_title_bar.dart';

class DesktopSidebar extends ConsumerWidget {
  const DesktopSidebar({
    super.key,
    this.fold = 0,
    this.foldListenable,
    required this.openWidth,
    required this.section,
    required this.onSection,
    required this.onNewChat,
    required this.onChatShown,
    required this.onFeatures,
    required this.onSettings,
    required this.onManageWorkspaces,
    this.onAgentSignIn,
    this.onUpdate,
  });

  /// 0 open, 1 folded; anything between while it moves (used when [foldListenable] is omitted).
  final double fold;

  /// Live fold progress animation (0 open, 1 folded), avoiding per-tick sidebar subtree rebuilds.
  final Animation<double>? foldListenable;

  /// Its width unfolded: what the list is laid out for while it folds.
  final double openWidth;
  final DesktopSection section;
  final ValueChanged<DesktopSection> onSection;
  final VoidCallback onNewChat;

  /// A conversation was picked in the list, or an agent engine pill was clicked.
  final VoidCallback onChatShown;
  final VoidCallback onFeatures;
  final VoidCallback onSettings;
  final VoidCallback onManageWorkspaces;

  /// Opens sign-in beside the sidebar when an agent needs an account before use.
  final ValueChanged<String>? onAgentSignIn;

  /// Opens the in-app update dialog when a desktop update pill is clicked.
  final VoidCallback? onUpdate;

  /// Every icon in the column stands on this line, folded or not.
  static const iconCentre = DesktopTitleBar.foldKeyCentre;

  /// Rows and highlights keep this far from either side.
  static const edge = 10.0;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final foldAnim = foldListenable ?? AlwaysStoppedAnimation<double>(fold);
    // Keep _Chats isolated and mounted across fold/unfold so toggling the sidebar
    // neither rebuilds nor tears down the session list and filters.
    final chats = RepaintBoundary(
      child: ClipRect(
        child: OverflowBox(
          alignment: Alignment.topLeft,
          minWidth: openWidth,
          maxWidth: openWidth,
          child: _Chats(
            onNewChat: onNewChat,
            onChatShown: onChatShown,
            onManageWorkspaces: onManageWorkspaces,
            onAgentSignIn: onAgentSignIn,
          ),
        ),
      ),
    );
    final collapsedNewChat = DesktopKey(icon: AppIcons.newChat, tooltip: l10n.commonNewChat, onPressed: onNewChat);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SizedBox(height: 4),
        _Nav(section: section, onSection: onSection, fold: foldAnim),
        const SizedBox(height: 10),
        const _SidebarDivider(key: ValueKey('desktop-sidebar-nav-divider')),
        const SizedBox(height: 10),
        Expanded(
          child: AnimatedBuilder(
            animation: foldAnim,
            child: chats,
            builder: (context, child) {
              final f = foldAnim.value;
              final words = (1 - f * 1.8).clamp(0.0, 1.0);
              final showChats = words > 0;
              return Stack(
                children: [
                  Positioned.fill(
                    child: Offstage(
                      offstage: !showChats,
                      child: TickerMode(
                        enabled: showChats,
                        child: IgnorePointer(
                          ignoring: f > 0,
                          child: Opacity(opacity: words, child: child),
                        ),
                      ),
                    ),
                  ),
                  if (f > 0.5)
                    Positioned(
                      top: 0,
                      left: iconCentre - DesktopKey.defaultSize / 2,
                      child: Opacity(
                        opacity: ((f - 0.5) * 2).clamp(0.0, 1.0),
                        child: collapsedNewChat,
                      ),
                    ),
                ],
              );
            },
          ),
        ),
        const _SidebarDivider(key: ValueKey('desktop-sidebar-footer-divider')),
        if (onUpdate != null) _UpdatePill(fold: foldAnim, onTap: onUpdate!),
        _Foot(
          fold: foldAnim,
          onDevices: () => onSection(DesktopSection.devices),
          onFeatures: onFeatures,
          onSettings: onSettings,
        ),
      ],
    );
  }
}

/// The four places, the highlight gliding to the one in front.
class _Nav extends ConsumerWidget {
  const _Nav({required this.section, required this.onSection, required this.fold});

  final DesktopSection section;
  final ValueChanged<DesktopSection> onSection;
  final Animation<double> fold;

  static const _row = 36.0;
  static const _gap = 2.0;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final waiting = ref.watch(hiveProvider.select((h) => h.rooms.where((room) => room.question != null).length));
    final online = ref.watch(thisComputerProvider.select((c) => c.gateway?.devices.where((d) => d.online).length)) ?? 0;
    final items = [
      (DesktopSection.chat, AppIcons.conversations, l10n.desktopChats, null),
      (DesktopSection.hive, AppIcons.hive, l10n.hiveTitle, waiting > 0 ? '$waiting' : null),
      (DesktopSection.devices, AppIcons.computer, l10n.desktopDevices, online > 0 ? '$online' : null),
      (DesktopSection.agents, AppIcons.subagents, l10n.desktopAgents, null),
    ];
    final index = items.indexWhere((item) => item.$1 == section);
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final dark = theme.brightness == Brightness.dark;
    return SizedBox(
      height: items.length * (_row + _gap) - _gap,
      child: Stack(
        children: [
          AnimatedPositioned(
            duration: AppMotion.of(context, AppMotion.emphasized),
            curve: AppMotion.glide,
            top: index * (_row + _gap),
            left: DesktopSidebar.edge,
            right: DesktopSidebar.edge,
            height: _row,
            child: DecoratedBox(
              decoration: BoxDecoration(
                color: sessionSelectionColor(context),
                borderRadius: AppShape.radiusSm,
                border: Border.all(
                  color: scheme.primary.withValues(alpha: dark ? 0.22 : 0.14),
                  width: 0.5,
                ),
              ),
            ),
          ),
          for (final (i, (place, icon, label, count)) in items.indexed)
            Positioned(
              top: i * (_row + _gap),
              left: DesktopSidebar.edge,
              right: DesktopSidebar.edge,
              height: _row,
              child: _NavRow(
                icon: icon,
                label: label,
                count: count,
                keys: commandKeys('${i + 1}'),
                selected: place == section,
                fold: fold,
                onTap: () => onSection(place),
              ),
            ),
        ],
      ),
    );
  }
}

class _NavRow extends StatelessWidget {
  const _NavRow({
    required this.icon,
    required this.label,
    required this.count,
    required this.keys,
    required this.selected,
    required this.fold,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final String? count;
  final String keys;
  final bool selected;
  final Animation<double> fold;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context), colors = DshColors.of(context);
    final iconLeft = DesktopSidebar.iconCentre - DesktopSidebar.edge - 9;
    final labelRow = Row(
      children: [
        Expanded(
          child: Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.clip,
            softWrap: false,
            style: theme.textTheme.bodyMedium?.copyWith(
              fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
              color: selected ? theme.colorScheme.onSurface : theme.colorScheme.onSurfaceVariant,
            ),
          ),
        ),
        if (count case final count?)
          Text(
            count,
            style: AppType.tabular(theme.textTheme.labelSmall!.copyWith(color: colors.textTertiary)),
          ),
      ],
    );
    final row = DesktopHover(
      onTap: onTap,
      selected: selected,
      semanticLabel: label,
      child: Stack(
        children: [
          Positioned(
            left: iconLeft,
            top: 0,
            bottom: 0,
            child: Icon(icon, size: 18, color: selected ? theme.colorScheme.onSurface : colors.textTertiary),
          ),
          Positioned(
            left: iconLeft + 18 + 12,
            right: 10,
            top: 0,
            bottom: 0,
            child: AnimatedBuilder(
              animation: fold,
              child: labelRow,
              builder: (context, child) {
                final words = (1 - fold.value * 1.8).clamp(0.0, 1.0);
                return Offstage(
                  offstage: words <= 0,
                  child: Opacity(opacity: words, child: child),
                );
              },
            ),
          ),
        ],
      ),
    );
    return AnimatedBuilder(
      animation: fold,
      child: row,
      builder: (context, child) {
        final words = (1 - fold.value * 1.8).clamp(0.0, 1.0);
        return Tooltip(
          message: words < 0.5 ? '$label  $keys' : '',
          waitDuration: const Duration(milliseconds: 400),
          preferBelow: false,
          child: child,
        );
      },
    );
  }
}

/// The drawer's list and filters, under the agent engine switcher and the workspace row.
class _Chats extends ConsumerWidget {
  const _Chats({
    required this.onNewChat,
    required this.onChatShown,
    required this.onManageWorkspaces,
    this.onAgentSignIn,
  });

  final VoidCallback onNewChat;
  final VoidCallback onChatShown;
  final VoidCallback onManageWorkspaces;
  final ValueChanged<String>? onAgentSignIn;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n, theme = Theme.of(context), colors = DshColors.of(context);
    final external = ref.watch(activeAgentBackendProvider) != null;
    final switcher =
        ref.watch(workspacesProvider.select((s) => s.ready)) || ref.watch(drawerScopeProvider)?.readOnly == true;
    return Material(
      type: MaterialType.transparency,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          RepaintBoundary(
            child: DesktopAgentSwitcher(onChatShown: onChatShown, onSignIn: onAgentSignIn),
          ),
          Padding(
            padding: const EdgeInsets.only(right: DesktopSidebar.edge),
            child: Row(
              children: [
                Expanded(
                  child: switcher
                      ? WorkspaceSwitcher(onManage: onManageWorkspaces)
                      : Padding(
                          padding: const EdgeInsets.only(left: 20),
                          child: Text(
                            l10n.desktopRecent,
                            style: theme.textTheme.labelMedium?.copyWith(color: colors.textTertiary),
                          ),
                        ),
                ),
                if (!external) ...[
                  DesktopKey(
                    icon: AppIcons.more,
                    tooltip: l10n.shellChatList,
                    onPressed: () => openDrawerViewOptions(context, ref),
                  ),
                  const SizedBox(width: 2),
                ],
                DesktopKey(
                  icon: AppIcons.newChat,
                  tooltip: '${l10n.commonNewChat}  ${commandKeys('N')}',
                  onPressed: onNewChat,
                ),
              ],
            ),
          ),
          if (!external) ...[
            const SizedBox(height: 6),
            const DrawerFilterBar(),
          ],
          const SizedBox(height: 4),
          Expanded(
            child: ScrollEdgeFade(child: DrawerSessionList(onClose: onChatShown)),
          ),
        ],
      ),
    );
  }
}

/// Compact mouse-friendly agent switcher above the desktop sidebar's conversation list.
class DesktopAgentSwitcher extends ConsumerWidget {
  const DesktopAgentSwitcher({super.key, required this.onChatShown, this.onSignIn});

  final VoidCallback onChatShown;
  final ValueChanged<String>? onSignIn;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    // Trigger cached agent detection promptly on desktop startup so the switcher
    // populates without requiring a visit to AgentsPage first.
    final backends = ref.watch(agentBackendsProvider.select((s) => s.value?.backends));
    final known = ref.watch(knownAgentsProvider);
    final effectiveKnown = known.isNotEmpty
        ? known
        : knownAgentsFromBackends(backends ?? const <AgentBackendInfo>[]);
    final hasNativeDsh = hostHasNativeDsh(
      connectionHasDsh: ref.watch(activeConnectionProvider.select((c) => c.value?.hasDsh)),
    );
    final options = resolveAgentEngineOptions(
      known: effectiveKnown,
      dshLabel: l10n.agentBackendDsh,
      hasNativeDsh: hasNativeDsh,
    );
    if (options.isEmpty) return const SizedBox.shrink();

    final choice = ref.watch(agentBackendChoiceProvider);
    final chosen = backends?.where((b) => b.id == choice).firstOrNull;
    final live = TickerMode.valuesOf(context).enabled
        ? ref.watch(agentLiveProvider).value ?? const <AgentLiveSession>[]
        : const <AgentLiveSession>[];
    StatusTone? toneOf(String id) {
      final mine = live.where((s) => s.backendId == id);
      if (mine.any((s) => s.status == 'requires-action')) return StatusTone.warn;
      return mine.any((s) => s.status == 'running') ? StatusTone.busy : null;
    }

    void pick(AgentEngineOption option) {
      if (option.signInMissing && option.backendId != null) {
        onSignIn?.call(option.backendId!);
        return;
      }
      if (choice != option.backendId) {
        unawaited(ref.read(agentBackendChoiceProvider.notifier).select(option.backendId));
      }
      onChatShown();
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(DesktopSidebar.edge, 0, DesktopSidebar.edge, 10),
          child: Wrap(
            spacing: 5,
            runSpacing: 5,
            children: [
              for (final option in options)
                _DesktopAgentPill(
                  key: ValueKey('desktop-agent-pill-${option.backendId ?? AgentMark.dshId}'),
                  option: option,
                  selected: choice == option.backendId,
                  tone: option.backendId == null ? null : toneOf(option.backendId!),
                  onTap: () => pick(option),
                ),
            ],
          ),
        ),
        // What the chosen agent runs on; a click switches it.
        if (choice != null && agentHasChannels(chosen))
          Padding(
            padding: const EdgeInsets.fromLTRB(DesktopSidebar.edge, 0, DesktopSidebar.edge, 10),
            child: Align(
              alignment: Alignment.centerLeft,
              child: AgentRouteChip(backendId: choice),
            ),
          ),
        const _SidebarDivider(key: ValueKey('desktop-sidebar-switcher-divider')),
        const SizedBox(height: 8),
      ],
    );
  }
}

/// Whisper-thin 0.5px hairline separating sidebar zones cleanly in Light and Dark themes.
class _SidebarDivider extends StatelessWidget {
  const _SidebarDivider({super.key});

  @override
  Widget build(BuildContext context) {
    final hairline =
        DshSurfaces.maybeOf(context)?.card.hairline ??
        Theme.of(context).colorScheme.outlineVariant.withValues(alpha: 0.45);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: DesktopSidebar.edge),
      child: SizedBox(
        height: 0.5,
        child: ColoredBox(color: hairline),
      ),
    );
  }
}

class _DesktopAgentPill extends StatelessWidget {
  const _DesktopAgentPill({
    super.key,
    required this.option,
    required this.selected,
    required this.onTap,
    this.tone,
  });

  final AgentEngineOption option;
  final bool selected;
  final StatusTone? tone;
  final VoidCallback onTap;

  static final _pillRadius = BorderRadius.circular(999);

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final dark = theme.brightness == Brightness.dark;
    final surfaces = DshSurfaces.maybeOf(context);
    final pillSurface =
        surfaces?.pill.fill ??
        (dark ? Colors.white.withValues(alpha: 0.08) : Colors.white.withValues(alpha: 0.72));
    final hairline =
        surfaces?.pill.hairline ?? scheme.outlineVariant.withValues(alpha: dark ? 0.34 : 0.55);
    final ink = selected ? scheme.surface : scheme.onSurface.withValues(alpha: dark ? 0.84 : 0.78);
    final rest = selected
        ? scheme.onSurface
        : Color.alphaBlend(scheme.primary.withValues(alpha: dark ? 0.055 : 0.035), pillSurface);
    final border = selected
        ? BorderSide(color: scheme.onSurface.withValues(alpha: dark ? 0.16 : 0.08), width: 0.5)
        : BorderSide(
            color: Color.alphaBlend(scheme.primary.withValues(alpha: dark ? 0.16 : 0.12), hairline),
            width: 0.5,
          );
    final hoverBorder = selected
        ? border
        : BorderSide(
            color: Color.alphaBlend(scheme.primary.withValues(alpha: dark ? 0.32 : 0.26), hairline),
            width: 0.5,
          );
    return DesktopHover(
      onTap: onTap,
      selected: selected,
      semanticLabel: option.label,
      borderRadius: _pillRadius,
      rest: rest,
      border: border,
      hoverBorder: hoverBorder,
      duration: const Duration(milliseconds: 120),
      cursor: SystemMouseCursors.click,
      child: SizedBox(
        height: 27,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 9.5),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              AgentGlyph(id: option.iconId, label: option.label, size: 13.5, color: ink),
              const SizedBox(width: 5),
              Flexible(
                child: Text(
                  option.label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  softWrap: false,
                  style: theme.textTheme.labelMedium?.copyWith(
                    fontSize: 12,
                    height: 1.1,
                    letterSpacing: 0.1,
                    fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
                    color: ink,
                  ),
                ),
              ),
              if (tone case final tone?) ...[const SizedBox(width: 5), StatusDot(tone: tone, size: 6)],
            ],
          ),
        ),
      ),
    );
  }
}

/// Subtle update pill above the footer when a desktop update is waiting or downloading.
class _UpdatePill extends ConsumerWidget {
  const _UpdatePill({required this.fold, required this.onTap});

  final Animation<double> fold;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final update = ref.watch(appUpdateProvider);
    final show = update.hasUpdate &&
        update.asset != null &&
        (!update.isSkipped || update.busy || update.task == UpdateTaskPhase.ready);
    if (!show) return const SizedBox.shrink();

    final l10n = context.l10n;
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final dark = theme.brightness == Brightness.dark;
    final version = update.latest!.version.name;
    final label = switch (update.task) {
      UpdateTaskPhase.downloading => update.progress == null
          ? l10n.updateTileDownloading
          : l10n.updateTileDownloadingPercent((update.progress! * 100).floor()),
      UpdateTaskPhase.verifying => l10n.updateTileVerifying,
      UpdateTaskPhase.ready => l10n.desktopUpdateReadyPill(version),
      UpdateTaskPhase.installing => l10n.updateTileInstalling,
      _ => l10n.desktopUpdateAvailablePill(version),
    };

    final rest = scheme.primary.withValues(alpha: dark ? 0.14 : 0.09);
    final border = BorderSide(color: scheme.primary.withValues(alpha: dark ? 0.34 : 0.24), width: 0.75);
    final hoverBorder = BorderSide(color: scheme.primary.withValues(alpha: dark ? 0.56 : 0.44), width: 0.9);
    final busy = update.task == UpdateTaskPhase.downloading ||
        update.task == UpdateTaskPhase.verifying ||
        update.task == UpdateTaskPhase.installing;
    final foldedKeyLeft = DesktopSidebar.iconCentre - DesktopSidebar.edge - DesktopKey.defaultSize / 2;

    return Padding(
      padding: const EdgeInsets.fromLTRB(DesktopSidebar.edge, 8, DesktopSidebar.edge, 0),
      child: AnimatedBuilder(
        animation: fold,
        builder: (context, _) {
          final words = (1 - fold.value * 1.8).clamp(0.0, 1.0);
          final open = words > 0;
          if (!open) {
            return SizedBox(
              height: DesktopKey.defaultSize,
              child: Stack(
                children: [
                  Positioned(
                    left: foldedKeyLeft,
                    top: 0,
                    child: Stack(
                      clipBehavior: Clip.none,
                      children: [
                        DesktopKey(
                          key: const ValueKey('desktop-sidebar-update'),
                          icon: AppIcons.checkUpdate,
                          tooltip: label,
                          onPressed: onTap,
                        ),
                        Positioned(
                          right: 4,
                          top: 4,
                          child: IgnorePointer(
                            child: DecoratedBox(
                              decoration: BoxDecoration(color: scheme.primary, shape: BoxShape.circle),
                              child: const SizedBox.square(dimension: 6),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            );
          }
          return Opacity(
            opacity: words,
            child: DesktopHover(
              key: const ValueKey('desktop-sidebar-update'),
              onTap: onTap,
              semanticLabel: label,
              borderRadius: AppShape.radiusMd,
              rest: rest,
              border: border,
              hoverBorder: hoverBorder,
              child: SizedBox(
                height: 34,
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 10),
                  child: Row(
                    children: [
                      if (busy)
                        SizedBox.square(
                          dimension: 14,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            value: update.task == UpdateTaskPhase.downloading ? update.progress : null,
                            color: scheme.primary,
                          ),
                        )
                      else
                        Icon(AppIcons.checkUpdate, size: 15, color: scheme.primary),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          label,
                          maxLines: 1,
                          softWrap: false,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.labelMedium?.copyWith(
                            color: scheme.primary,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                      Icon(AppIcons.pageNext, size: 14, color: scheme.primary.withValues(alpha: 0.72)),
                    ],
                  ),
                ),
              ),
            ),
          );
        },
      ),
    );
  }
}

/// This computer: whether its host runs and who is connected; opens 设备.
class _Foot extends ConsumerWidget {
  const _Foot({required this.fold, required this.onDevices, required this.onFeatures, required this.onSettings});

  final Animation<double> fold;
  final VoidCallback onDevices;
  final VoidCallback onFeatures;
  final VoidCallback onSettings;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n, theme = Theme.of(context), colors = DshColors.of(context);
    final (phase, hostName, online) = ref.watch(
      thisComputerProvider.select(
        (c) => (c.phase, c.gateway?.name ?? '', c.gateway?.devices.where((d) => d.online).length ?? 0),
      ),
    );
    final (tone, line) = switch (phase) {
      ThisComputerPhase.starting => (StatusTone.busy, l10n.desktopStarting),
      ThisComputerPhase.failed => (StatusTone.error, l10n.desktopFailed),
      ThisComputerPhase.ready => (
        online > 0 ? StatusTone.ok : StatusTone.idle,
        online > 0 ? l10n.desktopDevicesOnline(online) : l10n.desktopNoDeviceOnline,
      ),
    };
    final name = hostName.isNotEmpty ? hostName : l10n.desktopThisComputer;
    final dotLeft = DesktopSidebar.iconCentre - DesktopSidebar.edge - 4;
    final dot = StatusDot(tone: tone);
    final labels = Column(
      mainAxisAlignment: MainAxisAlignment.center,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          name,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          softWrap: false,
          style: theme.textTheme.bodyMedium?.copyWith(fontWeight: FontWeight.w500),
        ),
        Text(
          line,
          maxLines: 1,
          softWrap: false,
          overflow: TextOverflow.ellipsis,
          style: AppType.tabular(theme.textTheme.labelSmall!.copyWith(color: colors.textTertiary)),
        ),
      ],
    );
    final featuresKey = DesktopKey(
      key: const ValueKey('desktop-sidebar-features'),
      icon: AppIcons.allFeatures,
      tooltip: l10n.hubSettingsAllFeatures,
      onPressed: onFeatures,
    );
    final settingsKey = DesktopKey(
      icon: AppIcons.settings,
      tooltip: '${l10n.commonSettings}  ${commandKeys(',')}',
      onPressed: onSettings,
    );
    final foldedKeyLeft = DesktopSidebar.iconCentre - DesktopSidebar.edge - DesktopKey.defaultSize / 2;
    return Padding(
      padding: const EdgeInsets.fromLTRB(DesktopSidebar.edge, 8, DesktopSidebar.edge, 10),
      child: AnimatedBuilder(
        animation: fold,
        builder: (context, _) {
          final words = (1 - fold.value * 1.8).clamp(0.0, 1.0);
          final open = words > 0;
          return SizedBox(
            height: lerpDouble(44, 44 + 2 * (4 + DesktopKey.defaultSize), 1 - words)!,
            child: Stack(
              children: [
                Positioned(
                  left: 0,
                  right: open ? DesktopKey.defaultSize * 2 + 8 : 0,
                  top: 0,
                  height: 44,
                  child: Tooltip(
                    message: open ? '' : '$name · $line',
                    child: DesktopHover(
                      onTap: onDevices,
                      semanticLabel: '$name，$line',
                      child: Stack(
                        children: [
                          Positioned(left: dotLeft, top: 18, child: dot),
                          Positioned(
                            left: dotLeft + 8 + 15,
                            right: 8,
                            top: 0,
                            bottom: 0,
                            child: Offstage(
                              offstage: !open,
                              child: Opacity(opacity: words, child: labels),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
                // Beside the name unfolded, stacked under the dot folded.
                Positioned(
                  left: open ? null : foldedKeyLeft,
                  right: open ? DesktopKey.defaultSize + 4 : null,
                  top: open ? (44 - DesktopKey.defaultSize) / 2 : 44 + 4,
                  child: featuresKey,
                ),
                Positioned(
                  left: open ? null : foldedKeyLeft,
                  right: open ? 0 : null,
                  top: open ? (44 - DesktopKey.defaultSize) / 2 : 44 + 4 + DesktopKey.defaultSize + 4,
                  child: settingsKey,
                ),
              ],
            ),
          );
        },
      ),
    );
  }
}
