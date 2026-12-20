// What one cell or one device of the hive is about, over the foot of the page: the map
// above stays in view, with the cell's company standing out on it.

import 'dart:async';

import 'package:dsh_client/dsh_client.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../feel/feel.dart';
import '../../l10n/l10n.dart';
import '../../state/agent_backend_state.dart';
import '../../state/agents_state.dart' show selectConversation;
import '../../state/computers_state.dart';
import '../../state/hive_state.dart';
import '../../state/hosts_state.dart';
import '../../state/sessions_state.dart';
import '../../state/settings_state.dart';
import '../shell/page_frame.dart';
import '../theme/app_icons.dart';
import '../theme/theme.dart';
import '../../desktop/platform.dart';
import '../../desktop/ui/desktop_layout_state.dart';
import 'hive_ask.dart';
import 'hive_key.dart' show hiveConversationRoute;
import 'hive_bits.dart';
import 'hive_doing.dart';
import 'hive_map.dart' show HiveTint, hiveCellState;
import 'hive_mode_badge.dart';

/// Shows the conversation [cell] works in, or a new one with it when it has none: its Host
/// becomes the App's, its agent the chat's. It is laid over the page it was asked from
/// ([from], as that page is called), which stays as it was to come back to; a computer's
/// window shows it in its own part.
Future<void> openHiveSession(
  WidgetRef ref,
  NavigatorState navigator,
  HiveModel model,
  HiveCell cell, {
  required String from,
}) async {
  void show() {
    if (!navigator.mounted) return;
    if (isDesktop) {
      navigator.popUntil((route) => route.isFirst);
      // 对话 is another part of a computer's window.
      ref.read(desktopSectionProvider.notifier).show(DesktopSection.chat);
    } else {
      unawaited(navigator.push(hiveConversationRoute(from)));
    }
  }

  final session = cell.session, host = model.devices[cell.device];
  if (!host.direct) return;
  if (ref.read(activeHostProvider) != host.host) ref.read(activeHostProvider.notifier).select(host.host);
  final choice = ref.read(agentBackendChoiceProvider.notifier);
  final dsh = cell.agent == 'dsh';
  if (session == null) {
    await choice.select(dsh ? null : cell.agent);
    if (dsh) {
      ref.read(currentSessionProvider.notifier).select(null);
    } else {
      unawaited(ref.read(agentChatProvider.notifier).newChat());
    }
    show();
    return;
  }
  final id = session.substring(session.indexOf('/') + 1);
  final summary = host.view.sessions.where((each) => each.key == session).firstOrNull;
  if (dsh) {
    await choice.select(null);
    selectConversation(ref, id);
  } else {
    await choice.select(cell.agent);
    unawaited(
      ref
          .read(agentChatProvider.notifier)
          .resume(AgentSessionSummary(id: id, title: summary?.title ?? '', cwd: summary?.cwd ?? '')),
    );
  }
  show();
}

class HivePanel extends ConsumerStatefulWidget {
  const HivePanel({
    super.key,
    required this.model,
    required this.cell,
    required this.device,
    required this.now,
    required this.onClose,
  });

  final HiveModel model;
  final String? cell;
  final int? device;
  final int now;
  final VoidCallback onClose;

  @override
  ConsumerState<HivePanel> createState() => _HivePanelState();
}

class _HivePanelState extends ConsumerState<HivePanel> {
  /// What it showed last, while it slides away.
  (String?, HostRef?) _last = (null, null);
  bool _pairingSsh = false;

  bool get _open => widget.cell != null || widget.device != null;

  Future<bool> _say(HiveCell cell, String text) {
    final model = widget.model, device = model.devices[cell.device];
    final room = model.room(cell.room) ?? model.rooms.where((room) => room.cells.containsValue(cell.id)).firstOrNull;
    final seat = room?.cells.entries.where((each) => each.value == cell.id).firstOrNull?.key;
    return hiveTry(context, () async {
      if (room != null && seat != null && room.source.watch != null) {
        return room.source.watch!.say(room.id, text, to: seat);
      }
      // Nobody has spoken to it here yet: a room of two.
      final target = device.direct || device.view.id.isEmpty ? cell.agent : '${cell.agent}@${device.view.id}';
      await device.watch!.openRoom(text: text, agents: [target], cwd: ref.read(agentNewChatCwdProvider));
    });
  }

  @override
  Widget build(BuildContext context) {
    if (_open) _last = (widget.cell, widget.device == null ? null : widget.model.devices[widget.device!].host);
    final (id, host) = _last;
    final device = host == null ? -1 : widget.model.devices.indexWhere((source) => source.host == host);
    if (id == null && device < 0) return const SizedBox.shrink();
    final cell = widget.model.cells[id];
    final insets = MediaQuery.viewInsetsOf(context).bottom, side = AppPage.sideFor(MediaQuery.sizeOf(context).width);
    final child = cell != null
        ? _cell(context, cell)
        : device >= 0
        ? _device(context, device)
        : const SizedBox.shrink();
    return Positioned(
      left: side + 8,
      right: side + 8,
      top: device >= 0 ? MediaQuery.paddingOf(context).top + 12 : null,
      bottom: 0,
      child: Align(
        alignment: Alignment.bottomCenter,
        heightFactor: 1,
        child: IgnorePointer(
          ignoring: !_open,
          child: TweenAnimationBuilder<double>(
            // From below, also the first time.
            tween: Tween(begin: 1.1, end: _open ? 0 : 1.1),
            duration: AppMotion.of(context, _open ? AppMotion.sheetIn : AppMotion.sheetOut),
            curve: _open ? AppMotion.sheetRise : AppMotion.sheetFall,
            builder: (context, down, child) => FractionalTranslation(translation: Offset(0, down), child: child),
            child: GestureDetector(
              onVerticalDragEnd: (details) {
                if ((details.primaryVelocity ?? 0) > 200) widget.onClose();
              },
              child: Container(
                margin: EdgeInsets.only(bottom: insets + 8 + (insets > 0 ? 0 : MediaQuery.paddingOf(context).bottom)),
                decoration: BoxDecoration(
                  borderRadius: AppShape.radiusXl,
                  boxShadow: [
                    BoxShadow(color: HiveTint.of(context).shadow, blurRadius: 36, offset: const Offset(0, 8)),
                  ],
                ),
                child: HivePane(
                  solid: true,
                  radius: AppShape.xl,
                  child: Padding(padding: const EdgeInsets.fromLTRB(16, 16, 16, 14), child: child),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _head(
    BuildContext context, {
    Widget? mark,
    required String name,
    required String about,
    Widget? badge,
    Widget? action,
  }) {
    final theme = Theme.of(context);
    return Row(
      spacing: 12,
      children: [
        ?mark,
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: 2,
            children: [
              Wrap(
                crossAxisAlignment: WrapCrossAlignment.center,
                spacing: 6,
                runSpacing: 4,
                children: [
                  Text(name, style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w600)),
                  ?badge,
                ],
              ),
              Text(
                about,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: AppType.tabular(theme.textTheme.bodySmall!.copyWith(color: theme.colorScheme.onSurfaceVariant)),
              ),
            ],
          ),
        ),
        ?action,
        IconButton(
          tooltip: context.l10n.hiveClose,
          visualDensity: VisualDensity.compact,
          style: IconButton.styleFrom(backgroundColor: theme.colorScheme.onSurface.withValues(alpha: 0.06)),
          iconSize: 16,
          onPressed: widget.onClose,
          icon: const Icon(AppIcons.close),
        ),
      ],
    );
  }

  Widget _cell(BuildContext context, HiveCell cell) {
    final l10n = context.l10n, theme = Theme.of(context), scheme = theme.colorScheme, model = widget.model;
    final device = model.devices[cell.device], task = cell.task;
    final room = model.room(cell.room) ?? model.rooms.where((r) => r.cells.containsValue(cell.id)).firstOrNull;
    final seatId = room?.cells.entries.where((e) => e.key != roomYou && e.value == cell.id).firstOrNull?.key;
    final seat = seatId == null ? null : room?.view.seats[seatId];
    final effectiveMode = room != null && seat != null ? hiveSeatEffectiveMode(room, seat, cell) : cell.mode;
    final effectiveSynthetic = room != null && seat != null
        ? hiveSeatSyntheticBypass(room, cell)
        : cell.syntheticBypass;
    VoidCallback? modeTap;
    if (!cell.isYou) {
      if (room != null && seatId != null && room.source.watch != null) {
        modeTap = () => unawaited(
          showHiveSeatModeSheet(
            context,
            agentId: cell.agent,
            name: cell.name,
            currentMode: effectiveMode,
            syntheticBypass: effectiveSynthetic,
            onApply: (next) => setHiveSeatMode(room, seatId, next),
          ),
        );
      } else if (cell.session != null && device.client != null && device.client!.canReachAgentBackends) {
        modeTap = () => unawaited(
          showHiveSeatModeSheet(
            context,
            agentId: cell.agent,
            name: cell.name,
            currentMode: effectiveMode,
            syntheticBypass: effectiveSynthetic,
            onApply: (next) async {
              final channel = device.client!.openAgentChannel();
              try {
                await channel.setMode(cell.session!, next);
              } finally {
                unawaited(channel.dispose());
              }
            },
          ),
        );
      }
    }
    final talk = [
      for (final event in model.events.reversed)
        if (event.kind == HiveEventKind.say && (event.from == cell.id || event.to.contains(cell.id))) event,
    ];
    final own = talk.where((event) => event.from == cell.id || !event.all).take(3);
    final faint = theme.textTheme.labelSmall?.copyWith(color: DshColors.of(context).textTertiary);
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _head(
          context,
          mark: HiveMark(cell.agent, name: cell.name, size: 42),
          name: cell.name,
          badge: cell.isYou
              ? null
              : HiveModeBadge(
                  mode: effectiveMode,
                  memberName: cell.name,
                  syntheticBypass: effectiveSynthetic,
                  compact: true,
                  onTap: modeTap,
                ),
          about: [
            if (!cell.isYou) device.name,
            if (task == null) hiveCellState(l10n, cell) else cell.waiting ? l10n.hiveWaitsForYou : l10n.hiveBusy,
          ].join(' · '),
          // The way into its conversation, where the thumb already is.
          action: cell.isYou || !device.direct || device.watch == null
              ? null
              : FilledButton.tonalIcon(
                  style: FilledButton.styleFrom(
                    minimumSize: const Size(0, 36),
                    visualDensity: VisualDensity.compact,
                    padding: const EdgeInsets.fromLTRB(12, 0, 8, 0),
                    textStyle: theme.textTheme.labelLarge,
                  ),
                  onPressed: () =>
                      unawaited(openHiveSession(ref, Navigator.of(context), model, cell, from: l10n.hiveTitle)),
                  iconAlignment: IconAlignment.end,
                  icon: const Icon(AppIcons.disclosure, size: 13),
                  label: Text(cell.session == null ? l10n.hiveNewChatWith : l10n.hiveOpenChat),
                ),
        ),
        HiveAsks(
          asks: hiveAsksOf(model, cell: cell.id),
          titled: false,
          padding: const EdgeInsets.only(top: 12),
          onAnswer: (ask, {option, text}) => answerHiveAsk(model, ask, option: option, text: text),
          onAllowForRoom: (ask) => allowHiveAskForRoom(model, ask, room: room),
          onApproveAllOnce: (asks) => approveAllHiveAskViewsOnce(model, asks),
        ),
        if (task != null) ...[
          const SizedBox(height: 12),
          Material(
            color: scheme.primary.withValues(alpha: 0.08),
            shape: AppShape.card,
            clipBehavior: Clip.antiAlias,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(12, 10, 12, 11),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                spacing: 8,
                children: [
                  Row(
                    spacing: 8,
                    children: [
                      Expanded(
                        child: Text(
                          task.title,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.bodyMedium?.copyWith(fontWeight: FontWeight.w600),
                        ),
                      ),
                      Text(
                        [
                          if (room != null) room.view.title,
                          if (task.steps.isNotEmpty) '${task.step}/${task.steps.length}',
                        ].join(' · '),
                        style: AppType.tabular(theme.textTheme.bodySmall!.copyWith(color: scheme.onSurfaceVariant)),
                      ),
                    ],
                  ),
                  if (task.question case final question? when task.state == RoomTaskState.need)
                    Text(
                      question,
                      style: theme.textTheme.bodySmall?.copyWith(color: scheme.primary, fontWeight: FontWeight.w600),
                    )
                  else if (task.steps.isNotEmpty)
                    HiveSteps(task),
                ],
              ),
            ),
          ),
        ],
        if (hiveNowText(l10n, cell, widget.now) case final doing?) ...[
          const SizedBox(height: 10),
          Row(
            spacing: 9,
            children: [
              SizedBox(
                width: 19,
                child: Center(
                  child: DecoratedBox(
                    decoration: BoxDecoration(color: HiveTint.of(context).honey, shape: BoxShape.circle),
                    child: const SizedBox.square(dimension: 7),
                  ),
                ),
              ),
              Expanded(
                child: Text(
                  doing,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodyMedium?.copyWith(fontWeight: FontWeight.w600),
                ),
              ),
            ],
          ),
        ],
        if (own.isNotEmpty) const SizedBox(height: 8),
        for (final event in own)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 4),
            child: Row(
              spacing: 9,
              children: [
                HiveMark.of(model.who(event.from), size: 19),
                Expanded(
                  child: Text(
                    event.headline,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.bodyMedium,
                  ),
                ),
                Text(hiveAgo(l10n, event.time, widget.now), style: faint),
              ],
            ),
          ),
        if (!cell.isYou && device.watch != null) ...[
          const SizedBox(height: 10),
          HiveInput(key: ValueKey(cell.id), hint: hiveSayTo(l10n, cell.name), onSend: (text) => _say(cell, text)),
        ],
      ],
    );
  }

  Future<void> _pairSsh(HiveSource device) async {
    if (_pairingSsh) return;
    Feel.tap();
    setState(() => _pairingSsh = true);
    try {
      PairedComputer? paired;
      final ok = await hiveTry(context, () async {
        paired = await pairSshHiveSource(ref, device);
      });
      if (ok && paired != null && mounted) {
        ScaffoldMessenger.maybeOf(context)?.showSnackBar(
          SnackBar(content: Text(context.l10n.hivePairSshNodeDone(paired!.name))),
        );
      }
    } finally {
      if (mounted) setState(() => _pairingSsh = false);
    }
  }

  Widget _device(BuildContext context, int index) {
    final l10n = context.l10n, theme = Theme.of(context), device = widget.model.devices[index];
    final cells = widget.model.cells.values.where((cell) => cell.device == index);
    final hasCrossDevice = ref.watch(hiveHasCrossDeviceHostsProvider);
    final canPairSsh = device.host.kind == HostKind.ssh && device.client?.agentHost != null;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _head(
          context,
          name: device.name,
          about: device.phone
              ? (isDesktop ? l10n.hiveOnline : l10n.hiveThisDevice)
              : [
                  if (device.view.name.isNotEmpty &&
                      device.view.name != device.name &&
                      device.view.name.toLowerCase() != 'localhost')
                    device.view.name,
                  l10n.hiveConnected,
                ].join(' · '),
        ),
        const SizedBox(height: 8),
        Flexible(
          child: SingleChildScrollView(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (cells.isEmpty)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 6),
                    child: Text(
                      l10n.hiveNoAgents,
                      style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant),
                    ),
                  )
                else
                  for (final cell in cells)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 5),
                      child: Row(
                        spacing: 10,
                        children: [
                          HiveMark.of(cell),
                          Text(cell.name, style: theme.textTheme.bodyMedium),
                          Expanded(
                            child: Text(
                              hiveCellState(l10n, cell),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              textAlign: TextAlign.end,
                              style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant),
                            ),
                          ),
                        ],
                      ),
                    ),
              ],
            ),
          ),
        ),
        if (canPairSsh) ...[
          const SizedBox(height: 8),
          Material(
            color: theme.colorScheme.onSurface.withValues(alpha: 0.04),
            shape: AppShape.card,
            clipBehavior: Clip.antiAlias,
            child: InkWell(
              key: const ValueKey('hive-pair-ssh-node'),
              onTap: _pairingSsh ? null : () => unawaited(_pairSsh(device)),
              child: Padding(
                padding: const EdgeInsets.fromLTRB(13, 10, 12, 10),
                child: Row(
                  spacing: 10,
                  children: [
                    Icon(AppIcons.link, size: 17, color: theme.colorScheme.primary),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(l10n.hivePairSshNode, style: theme.textTheme.bodyMedium),
                          Text(
                            l10n.hivePairSshNodeAbout,
                            style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant),
                          ),
                        ],
                      ),
                    ),
                    if (_pairingSsh)
                      const SizedBox.square(dimension: 16, child: CircularProgressIndicator(strokeWidth: 2))
                    else
                      Icon(AppIcons.disclosure, size: 14, color: DshColors.of(context).textTertiary),
                  ],
                ),
              ),
            ),
          ),
        ],
        if (widget.model.devices.length > 1 || hasCrossDevice) ...[
          const SizedBox(height: 8),
          const _Across(),
        ] else
          const SizedBox(height: 4),
      ],
    );
  }
}

/// Whether the agents of the devices on the map may talk to each other.
class _Across extends ConsumerWidget {
  const _Across();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n, theme = Theme.of(context);
    final on = ref.watch(settingsProvider.select((settings) => settings.hiveAcross));
    void change(bool next) {
      Feel.toggle(next);
      unawaited(ref.read(settingsProvider.notifier).setHiveAcross(next));
    }

    return MergeSemantics(
      child: Material(
        color: theme.colorScheme.onSurface.withValues(alpha: 0.04),
        shape: AppShape.card,
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: () => change(!on),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(13, 8, 8, 8),
            child: Row(
              spacing: 10,
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(l10n.hiveAcross, style: theme.textTheme.bodyMedium),
                      Text(
                        l10n.hiveAcrossAbout,
                        style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant),
                      ),
                    ],
                  ),
                ),
                Switch.adaptive(value: on, onChanged: change),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
