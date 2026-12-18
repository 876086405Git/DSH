// What another agent or a Hive room delivered to this conversation: its avatar
// and name beside clean prose, stripped of host prompt framing and reply
// instructions. Attached room state (tasks, unread updates) folds into a quiet
// disclosure beneath the bubble rather than polluting the body.

import 'package:dsh_client/dsh_client.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../l10n/l10n.dart';
import '../../../state/hive_state.dart';
import '../../common/expand_reveal.dart';
import '../../common/text_shimmer.dart';
import '../../hive/hive_bits.dart' show HiveMark;
import '../../hive/hive_map.dart' show HiveTint;
import '../../theme/app_icons.dart';
import '../../theme/theme.dart';
import '../agent/agent_mark.dart';
import '../chat_rows.dart';
import '../empty_actions.dart' show quietCardRim;
import '../render/markdown_body.dart';
import '../tool_view.dart';
import 'stream_row.dart';

/// What people call the agent at [address].
String peerName(String address) {
  if (peerIsBareRoom(address)) return appL10n.hiveTitle;
  return switch (peerBackendOf(address)) {
    AgentMark.dshId || 'acp:dsh' => 'DSH',
    'claude' => 'Claude',
    'codex' => 'Codex',
    'acp:agy' => 'Antigravity',
    'acp:gemini' => 'Gemini',
    'acp:qwen' => 'Qwen',
    'acp:opencode' => 'OpenCode',
    'acp:pi' => 'Pi',
    final other => other.startsWith('acp:') ? other.substring(4) : other,
  };
}

/// The mark of the agent at [address], for a tool row or peer bubble.
Widget peerMark(String address, {required double size}) {
  if (peerIsBareRoom(address)) return AgentMark.icon(AppIcons.hive, size: size, quiet: true);
  if (address == HiveCell.you) return HiveMark(HiveCell.you, name: appL10n.hiveYou, size: size);
  return AgentMark(id: peerBackendOf(address), label: peerName(address), size: size, quiet: true);
}

/// What this agent asked as [ask] (`a7`), from its own `send` call in [items].
String? askedIn(List<ChatItem> items, String ask) {
  for (final item in items.reversed) {
    if (item is! ToolChatItem || item.name != 'peers_send' || !item.resultText.startsWith('$ask is with ')) continue;
    return ToolView.of(item).arg('message');
  }
  return null;
}

// ── Hive context lookup ───────────────────────────────────────────────────────

/// Watches live Hive state without opening extra paired-host connections:
/// prefers the full cross-device [hiveProvider] when already alive, otherwise
/// [hiveNearProvider] (which only reads connections the chat already holds).
HiveModel _watchHive(WidgetRef ref, HiveModel? explicit) {
  if (explicit != null) return explicit;
  return ref.exists(hiveProvider) ? ref.watch(hiveProvider) : ref.watch(hiveNearProvider);
}

class _PeerIdentity {
  const _PeerIdentity({required this.agentId, required this.name, this.isRoom = false});

  final String agentId;
  final String name;
  final bool isRoom;
}

String _stripHost(String address) {
  final at = address.indexOf('@');
  return at < 0 ? address : address.substring(0, at);
}

String _resolvedRoomTitle(String? roomId, HiveModel? hive, List<PeerRoomSnapshot> snapshots) {
  if (roomId == null || roomId.isEmpty) return '';
  final liveTitle = hive?.room(roomId)?.view.title ?? '';
  if (liveTitle.isNotEmpty) return liveTitle;
  for (final snap in snapshots) {
    if (snap.roomId == roomId && snap.title.isNotEmpty) return snap.title;
  }
  return '';
}

String _displayLabel(String agentId, String label) {
  final canonical = peerName(agentId);
  if (label.isEmpty) return canonical;
  return switch (agentId) {
    AgentMark.dshId || 'acp:dsh' || 'claude' || 'codex' || 'acp:agy' => canonical,
    _ => label,
  };
}

_PeerIdentity _resolveIdentity({
  required String address,
  required String label,
  required String? roomId,
  required HiveModel? hive,
  required List<PeerRoomSnapshot> snapshots,
  required L10n l10n,
}) {
  if (address == HiveCell.you) {
    return _PeerIdentity(agentId: HiveCell.you, name: l10n.hiveYou);
  }
  if (address.isEmpty || peerIsBareRoom(address)) {
    final title = _resolvedRoomTitle(roomId ?? peerRoomIdOf(address), hive, snapshots);
    return _PeerIdentity(agentId: '', name: title.isNotEmpty ? title : l10n.hiveTitle, isRoom: true);
  }
  final local = _stripHost(address);
  final parts = local.split('/');
  if (parts.length >= 3 && parts[0] == 'room') {
    final rid = parts[1], seatId = parts[2];
    if (hive?.room(rid)?.view.seats[seatId] case final seat?) {
      return _PeerIdentity(agentId: seat.agent, name: hiveSeatName(seat));
    }
    for (final snap in snapshots) {
      if (snap.roomId == rid && snap.seats[seatId] != null) {
        return _PeerIdentity(agentId: peerBackendFromSeat(seatId), name: snap.seats[seatId]!);
      }
    }
    final agentId = peerBackendFromSeat(seatId);
    return _PeerIdentity(agentId: agentId, name: _displayLabel(agentId, label));
  }

  // Session address (`codex/abc` or `codex/abc@host`): prefer its Hive cell so
  // room members show their room name and exact backend icon.
  if (hive != null) {
    final hostId = address.contains('@') ? address.substring(address.indexOf('@') + 1) : null;
    for (final cell in hive.cells.values) {
      if (cell.session != local) continue;
      if (hostId != null && (cell.device < 0 || hive.devices[cell.device].view.id != hostId)) continue;
      return _PeerIdentity(agentId: cell.agent, name: cell.name);
    }
  }

  // Bare seat id inside a room snapshot (task owner or news speaker).
  if (!local.contains('/') && roomId != null) {
    if (hive?.room(roomId)?.view.seats[local] case final seat?) {
      return _PeerIdentity(agentId: seat.agent, name: hiveSeatName(seat));
    }
    for (final snap in snapshots) {
      if (snap.roomId == roomId && snap.seats[local] != null) {
        return _PeerIdentity(agentId: peerBackendFromSeat(local), name: snap.seats[local]!);
      }
    }
  }

  final agentId = peerBackendOf(address);
  return _PeerIdentity(agentId: agentId, name: _displayLabel(agentId, label));
}

// ── Bubble surface & presentation ─────────────────────────────────────────────

/// Lighter than the page in both themes, so a bubble lifts off a wallpaper instead of greying it.
Color _bubbleFill(ThemeData theme, {bool own = false}) =>
    Colors.white.withValues(alpha: theme.brightness == Brightness.dark ? (own ? 0.035 : 0.08) : (own ? 0.34 : 0.78));

/// The corner by the mark is the bubble's tail.
ShapeBorder _bubbleShape(ThemeData theme) => RoundedSuperellipseBorder(
  borderRadius: const BorderRadius.only(
    topLeft: Radius.circular(AppShape.xs),
    topRight: Radius.circular(AppShape.lg),
    bottomLeft: Radius.circular(AppShape.lg),
    bottomRight: Radius.circular(AppShape.lg),
  ),
  side: BorderSide(color: quietCardRim(theme), width: 0.5),
);

Widget _identityMark(_PeerIdentity who, {required double size}) {
  if (who.isRoom) return AgentMark.icon(AppIcons.hive, size: size, quiet: true);
  return HiveMark(who.agentId, name: who.name, size: size);
}

class PeerMessages extends ConsumerWidget {
  const PeerMessages({super.key, required this.delivery, required this.items, this.attachments, this.hive});

  final PeerDelivery delivery;

  /// The conversation, to find what an answer is to.
  final List<ChatItem> items;

  /// Echoed images carried by a room wake, rendered beneath the bubble.
  final Widget? attachments;

  /// Optional explicit Hive state for tests.
  final HiveModel? hive;

  String _speakerKey(PeerEntry entry) => '${entry.address}|${entry.roomId ?? ''}';

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final model = _watchHive(ref, hive);
    final entries = delivery.entries;
    // Omit repeating the room name in the context strip when the card header
    // already names that same room.
    final headerRooms = {
      for (final e in entries)
        if (e.roomId != null && _headerShowsRoom(e.kind)) e.roomId!,
    };
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final (index, entry) in entries.indexed) ...[
          if (index > 0) SizedBox(height: _speakerKey(entries[index - 1]) == _speakerKey(entry) ? 6 : 14),
          _PeerBubble(
            entry: entry,
            items: items,
            hive: model,
            snapshots: delivery.snapshots,
            goesOn: index > 0 && _speakerKey(entries[index - 1]) == _speakerKey(entry),
            attachments: index == entries.length - 1 ? attachments : null,
          ),
        ],
        if (delivery.hasContext)
          Padding(
            padding: const EdgeInsets.only(left: 38, top: 6, right: 16),
            child: _RoomContextStrip(
              snapshots: delivery.snapshots,
              sessionReset: delivery.sessionReset,
              hive: model,
              headerRooms: headerRooms,
            ),
          ),
        const SizedBox(height: 8),
      ],
    );
  }
}

bool _headerShowsRoom(PeerEntryKind kind) => switch (kind) {
  PeerEntryKind.roomSayToYou ||
  PeerEntryKind.roomSayToAll ||
  PeerEntryKind.roomOpen ||
  PeerEntryKind.roomEach ||
  PeerEntryKind.roomAssign ||
  PeerEntryKind.roomAnswerQuestion ||
  PeerEntryKind.roomTaskReminder ||
  PeerEntryKind.roomTaskAutoAssign ||
  PeerEntryKind.roomTaskOffer ||
  PeerEntryKind.roomSynthesize ||
  PeerEntryKind.roomFinalReview => true,
  _ => false,
};

class _PeerBubble extends StatefulWidget {
  const _PeerBubble({
    required this.entry,
    required this.items,
    required this.hive,
    required this.snapshots,
    this.speaker,
    this.goesOn = false,
    this.attachments,
  });

  final PeerEntry entry;
  final List<ChatItem> items;
  final HiveModel? hive;
  final List<PeerRoomSnapshot> snapshots;

  /// Who says it, when that is this conversation's own agent (inside [PeerTalk]).
  final String? speaker;

  /// The one before was this speaker's too, so who it is need not be said again.
  final bool goesOn;
  final Widget? attachments;

  @override
  State<_PeerBubble> createState() => _PeerBubbleState();
}

class _PeerBubbleState extends State<_PeerBubble> {
  late final String? _question = switch (widget.entry) {
    PeerEntry(:final quote?) when quote.isNotEmpty => quote,
    PeerEntry(kind: PeerEntryKind.answer || PeerEntryKind.noAnswer, :final ask?) => askedIn(widget.items, ask),
    _ => null,
  };
  late final bool _long = widget.entry.text.length > 420 || '\n'.allMatches(widget.entry.text).length > 10;
  bool _open = false;

  String _roleLabel(L10n l10n, String roomTitle) {
    final entry = widget.entry;
    if (widget.speaker != null) {
      final target = _resolveIdentity(
        address: entry.address,
        label: entry.label,
        roomId: entry.roomId,
        hive: widget.hive,
        snapshots: widget.snapshots,
        l10n: l10n,
      ).name;
      return switch (entry.kind) {
        PeerEntryKind.ask => l10n.peersAsk(target),
        PeerEntryKind.answer => l10n.peersReplyTo(target),
        PeerEntryKind.note => l10n.peersTell(target),
        _ => l10n.peersSilent,
      };
    }
    final room = roomTitle.isNotEmpty ? roomTitle : l10n.hiveTitle;
    return switch (entry.kind) {
      PeerEntryKind.ask => l10n.peersAsks,
      PeerEntryKind.answer => l10n.peersAnswers,
      PeerEntryKind.note => l10n.peersNotes,
      PeerEntryKind.noAnswer => l10n.peersSilent,
      PeerEntryKind.roomSayToYou => l10n.hiveMsgInRoomToYou(room),
      PeerEntryKind.roomSayToAll => l10n.hiveMsgInRoomToAll(room),
      PeerEntryKind.roomOpen => l10n.hiveMsgOpenedRoom(room),
      PeerEntryKind.roomEach => l10n.hiveMsgEachAlone(room),
      PeerEntryKind.roomAssign => l10n.hiveMsgAssignedInRoom(room),
      PeerEntryKind.roomAnswerQuestion => l10n.hiveMsgAnsweredInRoom(room),
      PeerEntryKind.roomTaskDoneByOther =>
        roomTitle.isNotEmpty ? '${l10n.hiveMsgCompletedTask} · $roomTitle' : l10n.hiveMsgCompletedTask,
      PeerEntryKind.roomTaskTakenByOther =>
        roomTitle.isNotEmpty ? '${l10n.hiveMsgTookOver} · $roomTitle' : l10n.hiveMsgTookOver,
      PeerEntryKind.roomTaskReminder => l10n.hiveMsgTaskReminder,
      PeerEntryKind.roomTaskAutoAssign => l10n.hiveMsgTaskAssigned,
      PeerEntryKind.roomTaskOffer => l10n.hiveMsgTaskOffer,
      PeerEntryKind.roomSynthesize => l10n.hiveMsgSynthesize,
      PeerEntryKind.roomFinalReview => l10n.hiveMsgFinalReview,
      PeerEntryKind.notice => l10n.hiveMsgNotice,
    };
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final colors = DshColors.of(context);
    final entry = widget.entry;
    final roomTitle = _resolvedRoomTitle(entry.roomId, widget.hive, widget.snapshots);
    final identity = _resolveIdentity(
      address: widget.speaker ?? entry.address,
      label: widget.speaker != null ? '' : entry.label,
      roomId: entry.roomId,
      hive: widget.hive,
      snapshots: widget.snapshots,
      l10n: l10n,
    );
    final quiet = entry.kind == PeerEntryKind.noAnswer || entry.emptyReply;
    final muted = theme.textTheme.labelMedium?.copyWith(color: colors.textTertiary);
    final role = _roleLabel(l10n, roomTitle);

    return Semantics(
      container: true,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          widget.goesOn
              ? const SizedBox(width: 28)
              : Opacity(opacity: quiet ? 0.55 : 1, child: _identityMark(identity, size: 28)),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SizedBox(
                  height: widget.goesOn ? 22 : 28,
                  child: Align(
                    alignment: AlignmentDirectional.centerStart,
                    child: Text.rich(
                      TextSpan(
                        children: [
                          if (!widget.goesOn)
                            TextSpan(
                              text: identity.name,
                              style: theme.textTheme.labelLarge?.copyWith(fontWeight: FontWeight.w600),
                            ),
                          if (role.isNotEmpty) TextSpan(text: widget.goesOn ? role : '  $role', style: muted),
                        ],
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ),
                if (quiet) ...[
                  if (_question case final question?)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 4),
                      child: _Quote(text: question),
                    ),
                  if (entry.emptyReply)
                    Text(l10n.hiveMsgEmptyReply, style: muted)
                  else if (entry.text.isNotEmpty)
                    Text(entry.text, style: muted),
                ] else
                  Padding(
                    padding: const EdgeInsets.only(top: 2, right: 16),
                    child: _bubble(theme, l10n, colors, identity),
                  ),
                if (widget.attachments case final att?)
                  Padding(padding: const EdgeInsets.only(top: 8, right: 16), child: att),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _bubble(ThemeData theme, L10n l10n, DshColors colors, _PeerIdentity identity) {
    final entry = widget.entry;
    final bodyText = entry.kind == PeerEntryKind.roomFinalReview && entry.text.isEmpty
        ? l10n.hiveMsgFinalReviewBody
        : entry.text;
    final folded = _long && !_open;
    return Material(
      // This agent's own words in a talk are fainter: the other's are what is new.
      color: _bubbleFill(theme, own: widget.speaker != null),
      shape: _bubbleShape(theme),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: _long ? () => setState(() => _open = !_open) : null,
        child: AnimatedSize(
          duration: AppMotion.of(context, AppMotion.standard),
          curve: AppMotion.std,
          alignment: Alignment.topLeft,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(14, 10, 14, 11),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (_question case final question?)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: _Quote(
                      text: entry.taskTitle != null && entry.taskTitle!.isNotEmpty
                          ? l10n.roomAbout(entry.taskTitle!, question)
                          : question,
                    ),
                  ),
                if (entry.taskTitle case final title?
                    when title.isNotEmpty && entry.kind != PeerEntryKind.roomAnswerQuestion)
                  Padding(
                    padding: EdgeInsets.only(bottom: bodyText.isNotEmpty || entry.refusedPrevious ? 5 : 0),
                    child: Text(title, style: AppType.chatBody(context).copyWith(fontWeight: FontWeight.w500)),
                  ),
                if (entry.refusedPrevious)
                  Padding(
                    padding: EdgeInsets.only(bottom: bodyText.isNotEmpty ? 6 : 0),
                    child: Text(
                      l10n.hiveMsgTaskRefusedNote,
                      style: theme.textTheme.bodySmall?.copyWith(color: colors.textTertiary),
                    ),
                  ),
                if (bodyText.isNotEmpty)
                  if (folded) ...[
                    Text(
                      entry.headline,
                      maxLines: 4,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodyLarge,
                    ),
                    const SizedBox(height: 4),
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          l10n.peersWhole(entry.fullLength ?? bodyText.length),
                          style: theme.textTheme.bodySmall?.copyWith(color: colors.textTertiary),
                        ),
                        const SizedBox(width: 4),
                        const StreamChevron(open: false),
                      ],
                    ),
                  ] else
                    MarkdownBody(text: bodyText, selectable: false),
                if (entry.files.isNotEmpty)
                  Padding(
                    padding: EdgeInsets.only(top: bodyText.isNotEmpty ? 8 : 0),
                    child: Wrap(
                      spacing: 10,
                      runSpacing: 4,
                      children: [
                        for (final file in entry.files)
                          Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(file.isImage ? AppIcons.image : AppIcons.file, size: 14, color: colors.textTertiary),
                              const SizedBox(width: 4),
                              Flexible(
                                child: Text(
                                  file.name,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant),
                                ),
                              ),
                            ],
                          ),
                      ],
                    ),
                  ),
                if (entry.fullLength case final length? when !folded)
                  Padding(
                    padding: const EdgeInsets.only(top: 6),
                    child: Text(
                      l10n.peersCut(length - bodyText.length, identity.name),
                      style: theme.textTheme.bodySmall?.copyWith(color: colors.textTertiary),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Quiet collapsible footnote for room tasks, unread updates, or session reset.
/// Uses a borderless toggle and a single hairline rail when open (zero nested cards).
class _RoomContextStrip extends StatefulWidget {
  const _RoomContextStrip({
    required this.snapshots,
    required this.sessionReset,
    required this.hive,
    required this.headerRooms,
  });

  final List<PeerRoomSnapshot> snapshots;
  final bool sessionReset;
  final HiveModel? hive;
  final Set<String> headerRooms;

  @override
  State<_RoomContextStrip> createState() => _RoomContextStripState();
}

class _RoomContextStripState extends State<_RoomContextStrip> {
  bool _open = false;

  String _summary(L10n l10n) {
    final active = [
      for (final s in widget.snapshots)
        if (s.hasDetails) s,
    ];
    final taskCount = active.fold(0, (n, s) => n + s.tasks.length);
    final newsCount = active.fold(0, (n, s) => n + s.news.length);
    final parts = <String>[];
    if (active.length == 1 && !widget.headerRooms.contains(active.first.roomId)) {
      final title = _resolvedRoomTitle(active.first.roomId, widget.hive, widget.snapshots);
      parts.add(title.isNotEmpty ? l10n.hiveMsgContextRoom(title) : l10n.hiveTitle);
    }
    if (taskCount > 0) parts.add(l10n.hiveMsgContextTasks(taskCount));
    if (newsCount > 0) parts.add(l10n.hiveMsgContextNews(newsCount));
    if (parts.isEmpty && widget.sessionReset) parts.add(l10n.hiveMsgSessionReset);
    return parts.join(' · ');
  }

  String _memberName(String seatId, String roomId, L10n l10n) => _resolveIdentity(
    address: seatId,
    label: '',
    roomId: roomId,
    hive: widget.hive,
    snapshots: widget.snapshots,
    l10n: l10n,
  ).name;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final colors = DshColors.of(context);
    final tint = HiveTint.of(context);
    final summary = _summary(l10n);
    if (summary.isEmpty) return const SizedBox.shrink();
    final active = [
      for (final s in widget.snapshots)
        if (s.hasDetails) s,
    ];

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Semantics(
          button: true,
          expanded: _open,
          child: InkWell(
            onTap: () => setState(() => _open = !_open),
            borderRadius: BorderRadius.circular(AppShape.sm),
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 4, horizontal: 2),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(AppIcons.hive, size: 13, color: tint.honey),
                  const SizedBox(width: 6),
                  Flexible(
                    child: Text(
                      summary,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodySmall?.copyWith(color: colors.textTertiary),
                    ),
                  ),
                  const SizedBox(width: 4),
                  StreamChevron(open: _open),
                ],
              ),
            ),
          ),
        ),
        ExpandReveal(
          open: _open,
          child: Padding(
            padding: const EdgeInsets.only(left: 5, top: 4, bottom: 2),
            child: DecoratedBox(
              decoration: BoxDecoration(
                border: Border(
                  left: BorderSide(color: theme.colorScheme.outlineVariant.withValues(alpha: 0.7), width: 1.5),
                ),
              ),
              child: Padding(
                padding: const EdgeInsets.only(left: 10),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (widget.sessionReset)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 4),
                        child: Text(
                          l10n.hiveMsgSessionReset,
                          style: theme.textTheme.bodySmall?.copyWith(color: colors.textTertiary),
                        ),
                      ),
                    for (final (si, snap) in active.indexed) ...[
                      if (si > 0) const SizedBox(height: 6),
                      if (active.length > 1)
                        Padding(
                          padding: const EdgeInsets.only(bottom: 3),
                          child: Text(
                            _resolvedRoomTitle(snap.roomId, widget.hive, widget.snapshots).isNotEmpty
                                ? _resolvedRoomTitle(snap.roomId, widget.hive, widget.snapshots)
                                : l10n.hiveTitle,
                            style: theme.textTheme.labelSmall?.copyWith(
                              color: colors.textTertiary,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                      for (final task in snap.tasks) _taskRow(task, snap.roomId, l10n, theme, colors, tint),
                      if (snap.tasks.isNotEmpty && snap.news.isNotEmpty) const SizedBox(height: 4),
                      for (final item in snap.news) _newsRow(item, snap.roomId, l10n, theme, colors),
                    ],
                  ],
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _taskRow(PeerRoomTask task, String roomId, L10n l10n, ThemeData theme, DshColors colors, HiveTint tint) {
    final (icon, color) = switch (task.state) {
      PeerTaskState.done => (AppIcons.done, tint.honey),
      PeerTaskState.yours || PeerTaskState.doing => (AppIcons.inProgress, tint.honey),
      PeerTaskState.need => (AppIcons.question, theme.colorScheme.primary),
      PeerTaskState.open => (AppIcons.pending, colors.textTertiary),
    };
    final owner = task.owner == null ? null : _memberName(task.owner!, roomId, l10n);
    final meta = switch (task.state) {
      PeerTaskState.done => owner == null ? l10n.hiveAllDone : l10n.hiveMsgTaskDoneBy(owner),
      PeerTaskState.yours =>
        task.progress == null ? l10n.hiveMsgTaskYours : '${l10n.hiveMsgTaskYours} · ${task.progress}',
      PeerTaskState.doing =>
        owner == null
            ? (task.progress ?? '')
            : task.progress == null
            ? l10n.hiveMsgTaskDoingBy(owner)
            : '${l10n.hiveMsgTaskDoingBy(owner)} · ${task.progress}',
      PeerTaskState.need => l10n.roomYourCall,
      PeerTaskState.open => l10n.roomNobody,
    };
    return Padding(
      padding: const EdgeInsets.only(bottom: 4),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.only(top: 3),
            child: Icon(icon, size: 12, color: color),
          ),
          const SizedBox(width: 6),
          Expanded(
            child: Text.rich(
              TextSpan(
                text: task.title,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: task.state == PeerTaskState.yours
                      ? theme.colorScheme.onSurface
                      : theme.colorScheme.onSurfaceVariant,
                  fontWeight: task.state == PeerTaskState.yours ? FontWeight.w500 : null,
                ),
                children: [
                  if (meta.isNotEmpty)
                    TextSpan(
                      text: ' · $meta',
                      style: theme.textTheme.bodySmall?.copyWith(color: colors.textTertiary),
                    ),
                ],
              ),
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
            ),
          ),
        ],
      ),
    );
  }

  Widget _newsRow(PeerRoomNewsItem item, String roomId, L10n l10n, ThemeData theme, DshColors colors) {
    if (item.omittedCount > 0) {
      return Padding(
        padding: const EdgeInsets.only(bottom: 3),
        child: Text(
          l10n.roomChronicleMore(item.omittedCount),
          style: theme.textTheme.bodySmall?.copyWith(color: colors.textTertiary),
        ),
      );
    }
    final speaker = item.speaker.isEmpty ? '' : _memberName(item.speaker, roomId, l10n);
    final fileSuffix = item.files.isEmpty ? '' : ' (${item.files.join(', ')})';
    return Padding(
      padding: const EdgeInsets.only(bottom: 3),
      child: Text.rich(
        TextSpan(
          children: [
            if (speaker.isNotEmpty)
              TextSpan(
                text: l10n.localeName.startsWith('zh') ? '$speaker：' : '$speaker: ',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                  fontWeight: FontWeight.w600,
                ),
              ),
            TextSpan(
              text: '${item.text}$fileSuffix',
              style: theme.textTheme.bodySmall?.copyWith(color: colors.textTertiary),
            ),
          ],
        ),
        maxLines: 2,
        overflow: TextOverflow.ellipsis,
      ),
    );
  }
}

/// One line of what was asked, behind a hairline.
class _Quote extends StatelessWidget {
  const _Quote({required this.text});

  final String text;

  @override
  Widget build(BuildContext context) {
    final colors = DshColors.of(context);
    return DecoratedBox(
      decoration: BoxDecoration(
        border: Border(left: BorderSide(color: colors.textTertiary.withValues(alpha: 0.4), width: 2)),
      ),
      child: Padding(
        padding: const EdgeInsets.only(left: 8),
        child: Text(
          text.replaceAll(RegExp(r'\s+'), ' '),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: Theme.of(context).textTheme.bodySmall?.copyWith(color: colors.textTertiary),
        ),
      ),
    );
  }
}

/// A talk with other agents inside one turn. While it goes on it is a small group
/// chat, with whoever is thinking shown typing; once it is over it folds into a
/// line, who and the last word, that opens again at a tap. Nothing is drawn as
/// this agent's reply, so the answer below stays the answer.
class PeerTalk extends ConsumerStatefulWidget {
  const PeerTalk({super.key, required this.row, required this.self, this.hive});

  final PeerTalkRow row;

  /// The backend whose conversation this is, for its own lines.
  final String self;

  /// Optional explicit Hive state for tests.
  final HiveModel? hive;

  @override
  ConsumerState<PeerTalk> createState() => _PeerTalkState();
}

class _PeerTalkState extends ConsumerState<PeerTalk> {
  /// What the person chose; until then it is open while it goes on.
  bool? _chosen;

  String _speaker(PeerLine line) => line.mine ? '' : line.message.address;

  Widget _bubble(PeerLine line, HiveModel? hive, {bool goesOn = false}) => _PeerBubble(
    entry: PeerEntry.fromPeerMessage(line.message),
    items: const [],
    hive: hive,
    snapshots: const [],
    speaker: line.mine ? widget.self : null,
    goesOn: goesOn,
  );

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final hive = _watchHive(ref, widget.hive);
    final row = widget.row;
    final before = row.earlier.isEmpty ? const <PeerLine>[] : peerTalkOf(row.earlier);
    final lines = peerTalkOf(row.tools, before: before);
    String nameFor(String address, [String label = '']) => _resolveIdentity(
      address: address,
      label: label,
      roomId: peerRoomIdOf(address),
      hive: hive,
      snapshots: const [],
      l10n: l10n,
    ).name;
    final others = {
      for (final line in lines)
        if (line.message.address.isNotEmpty)
          peerBackendOf(line.message.address): nameFor(line.message.address, line.message.label),
    };
    final waiting = row.tools.last.name == 'peers_wait' && ToolView.of(row.tools.last).isActive;
    final awaited = waiting ? peersAwaited([...before, ...lines]) : const <String>{};
    if (others.isEmpty) others.addAll({for (final address in awaited) peerBackendOf(address): nameFor(address)});
    String together(Iterable<String> names) => names.toSet().join(l10n.botsNameSeparator);
    final open = _chosen ?? row.live;
    final last = switch (lines.lastOrNull) {
      final line? => l10n.peersSays(
        nameFor(line.mine ? widget.self : line.message.address, line.mine ? '' : line.message.label),
        PeerEntry.fromPeerMessage(line.message).headline,
      ),
      null => '',
    };
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        Semantics(
          button: true,
          expanded: open,
          child: StreamRowFrame(
            onTap: () => setState(() => _chosen = !open),
            child: Row(
              children: [
                _Marks(ids: [widget.self, ...others.keys]),
                const SizedBox(width: StreamRow.gap),
                TextShimmer(
                  awaited.isNotEmpty
                      ? l10n.peersWaiting(together(awaited.map(nameFor)))
                      : others.isNotEmpty
                      ? l10n.peersTalk(together(others.values))
                      : l10n.peersToolWait,
                  style: StreamRow.label(context),
                  active: row.live,
                  exclusive: true,
                ),
                if (last.isNotEmpty && !open) ...[
                  const StreamDot(),
                  Expanded(
                    child: Text(last, maxLines: 1, overflow: TextOverflow.ellipsis, style: StreamRow.detail(context)),
                  ),
                ] else
                  const Spacer(),
                const SizedBox(width: 8),
                StreamChevron(open: open),
              ],
            ),
          ),
        ),
        ExpandReveal(
          open: open,
          child: Padding(
            padding: const EdgeInsets.only(top: 8, bottom: 10),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (final (index, line) in lines.indexed)
                  if (index > 0 && _speaker(lines[index - 1]) == _speaker(line)) ...[
                    const SizedBox(height: 6),
                    _bubble(line, hive, goesOn: true),
                  ] else ...[
                    if (index > 0) const SizedBox(height: 12),
                    _bubble(line, hive),
                  ],
                for (final (index, address) in awaited.indexed) ...[
                  if (index > 0 || lines.isNotEmpty) const SizedBox(height: 12),
                  _Typing(address: address),
                ],
              ],
            ),
          ),
        ),
      ],
    );
  }
}

/// Another agent at work on its answer.
class _Typing extends StatefulWidget {
  const _Typing({required this.address});

  final String address;

  @override
  State<_Typing> createState() => _TypingState();
}

class _TypingState extends State<_Typing> with SingleTickerProviderStateMixin {
  late final _beat = AnimationController(vsync: this, duration: const Duration(milliseconds: 1400));

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    AppMotion.reduced(context) ? _beat.stop() : _beat.repeat();
  }

  @override
  void dispose() {
    _beat.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Semantics(
      label: context.l10n.peersWaiting(peerName(widget.address)),
      excludeSemantics: true,
      child: Row(
        children: [
          peerMark(widget.address, size: 28),
          const SizedBox(width: 10),
          DecoratedBox(
            decoration: ShapeDecoration(color: _bubbleFill(theme), shape: _bubbleShape(theme)),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 13),
              child: RepaintBoundary(
                child: CustomPaint(
                  size: const Size(28, 8),
                  painter: _DotsPainter(_beat, DshColors.of(context).textTertiary),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Three dots rising one after another.
class _DotsPainter extends CustomPainter {
  _DotsPainter(this.beat, this.color) : super(repaint: beat);

  final Animation<double> beat;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint();
    for (var i = 0; i < 3; i++) {
      // Up and down again within two fifths of the beat, each a little after the one before.
      final at = (beat.value - i * 0.16) % 1;
      final lift = at < 0.4 ? Curves.easeInOut.transform(1 - (at / 0.2 - 1).abs()) : 0.0;
      paint.color = color.withValues(alpha: 0.45 + 0.55 * lift);
      canvas.drawCircle(Offset(3 + i * 11, size.height - 3 - 2.5 * lift), 3, paint);
    }
  }

  @override
  bool shouldRepaint(_DotsPainter old) => old.color != color;
}

/// The marks of those talking, each a little over the one before.
class _Marks extends StatelessWidget {
  const _Marks({required this.ids});

  static const _step = 19.0;
  final List<String> ids;

  @override
  Widget build(BuildContext context) {
    final shown = ids.take(3).toList();
    final page = Theme.of(context).colorScheme.surface;
    return SizedBox(
      width: StreamRow.lead + _step * (shown.length - 1),
      height: StreamRow.lead,
      child: Stack(
        children: [
          for (final (index, id) in shown.indexed)
            Positioned(
              left: _step * index,
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: page,
                  borderRadius: BorderRadius.circular(StreamRow.lead * 0.3 + 1),
                  border: Border.all(color: page, width: 1),
                ),
                child: peerMark(id, size: StreamRow.lead - 2),
              ),
            ),
        ],
      ),
    );
  }
}
