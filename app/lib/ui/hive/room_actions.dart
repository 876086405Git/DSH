// Seat management (rebind session, switch agent, remove seat) and room deletion confirmation
// shared by RoomSide and RoomPage's member sheet.

import 'dart:async';

import 'package:dsh_client/dsh_client.dart' show DshException, RoomSeat;
import 'package:flutter/material.dart';

import '../../feel/feel.dart';
import '../../l10n/l10n.dart';
import '../../state/hive_state.dart';
import '../common/app_sheet.dart';
import '../common/fluid_bits.dart';
import '../common/list_page_row.dart';
import '../common/sheet_title_bar.dart';
import '../theme/app_icons.dart';
import '../theme/theme.dart';
import '../workspace/text_prompt.dart';
import 'hive_bits.dart';

/// Subtle danger-tinted room deletion action matching Hive light/dark surfaces.
class RoomDeleteButton extends StatelessWidget {
  const RoomDeleteButton({super.key, required this.label, required this.onTap});

  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context), dsh = DshColors.of(context);
    final dark = theme.brightness == Brightness.dark;
    final shape = RoundedSuperellipseBorder(
      borderRadius: AppShape.radiusLg,
      side: BorderSide(color: dsh.danger.withValues(alpha: dark ? 0.30 : 0.22), width: 0.6),
    );
    return Semantics(
      button: true,
      label: label,
      excludeSemantics: true,
      onTap: feelTap(onTap),
      child: Material(
        color: dsh.danger.withValues(alpha: dark ? 0.14 : 0.08),
        shape: shape,
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: feelTap(onTap),
          customBorder: shape,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
            child: Row(
              spacing: 10,
              children: [
                Icon(AppIcons.delete, size: 16, color: dsh.danger),
                Text(
                  label,
                  style: theme.textTheme.bodyMedium?.copyWith(color: dsh.danger, fontWeight: FontWeight.w500),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Prompts the person to confirm deleting [room], stating what is removed and what is kept.
/// Returns true once the room has been deleted on its Host.
Future<bool> confirmDeleteHiveRoom(BuildContext context, HiveRoom room) async {
  final l10n = context.l10n;
  final theme = Theme.of(context);
  final confirmed = await showDialog<bool>(
    context: context,
    builder: (dialogContext) => AlertDialog(
      title: Text(l10n.roomDeleteTitle(room.view.title)),
      content: Text(l10n.roomDeleteBody),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(dialogContext).pop(false),
          child: Text(l10n.commonCancel),
        ),
        FilledButton(
          key: const ValueKey('room-delete-confirm'),
          style: FilledButton.styleFrom(
            backgroundColor: theme.colorScheme.error,
            foregroundColor: theme.colorScheme.onError,
          ),
          onPressed: () => Navigator.of(dialogContext).pop(true),
          child: Text(l10n.roomDeleteConfirm),
        ),
      ],
    ),
  );
  if (confirmed != true || !context.mounted) return false;
  return hiveTry(context, () => deleteHiveRoom(room));
}

/// Opens an action sheet for [seat] in [room]: rebind to a fresh session, switch to another
/// reachable agent, or remove the seat from the room.
/// Returns `true` if the seat was removed.
Future<bool> showHiveSeatActionsSheet(
  BuildContext context, {
  required HiveRoom room,
  required HiveModel model,
  required RoomSeat seat,
  required HiveCell cell,
}) async {
  final removed = await showAppSheet<bool>(
    context,
    isScrollControlled: true,
    builder: (_) => _HiveSeatActionsSheet(room: room, model: model, seat: seat, cell: cell),
  );
  return removed == true;
}

typedef _AgentCandidate = ({HiveSource device, String agentId, String label, String spec});

class _HiveSeatActionsSheet extends StatefulWidget {
  const _HiveSeatActionsSheet({
    required this.room,
    required this.model,
    required this.seat,
    required this.cell,
  });

  final HiveRoom room;
  final HiveModel model;
  final RoomSeat seat;
  final HiveCell cell;

  @override
  State<_HiveSeatActionsSheet> createState() => _HiveSeatActionsSheetState();
}

class _HiveSeatActionsSheetState extends State<_HiveSeatActionsSheet> {
  String? _busy;
  String? _error;
  bool _pickingAgent = false;

  List<_AgentCandidate> _candidates() {
    final hostId = widget.room.source.view.id;
    final out = <_AgentCandidate>[];
    for (final device in widget.model.devices) {
      if (device.watch == null || device.view.agents.isEmpty) continue;
      final sameHost = hostId.isEmpty ? device.host == widget.room.source.host : device.view.id == hostId;
      if (!sameHost && device.view.id.isEmpty) continue;
      for (final agent in device.view.agents) {
        if (agent.id == widget.seat.agent && device.view.id == widget.seat.node) continue;
        final spec = sameHost ? agent.id : '${agent.id}@${device.view.id}';
        out.add((
          device: device,
          agentId: agent.id,
          label: hiveAgentName(agent.id, agent.label),
          spec: spec,
        ));
      }
    }
    return out;
  }

  Future<void> _run(String key, Future<void> Function() action, {bool removed = false}) async {
    if (_busy != null) return;
    Feel.tick();
    setState(() {
      _busy = key;
      _error = null;
    });
    try {
      await action();
      if (!mounted) return;
      Navigator.of(context).pop(removed);
    } catch (error) {
      if (!mounted) return;
      final message = error is DshException ? error.message : '$error';
      setState(() {
        _busy = null;
        _error = message.trim().isEmpty ? context.l10n.hiveAskFailed : message.trim();
      });
    }
  }

  String get _displayName => hiveSeatName(widget.seat);

  Future<void> _rename() async {
    if (_busy != null) return;
    final l10n = context.l10n;
    final next = await showTextPrompt(
      context,
      title: l10n.roomSeatRenameTitle(_displayName),
      initial: _displayName,
      hint: l10n.roomSeatRenameHint,
      caption: l10n.roomSeatRenameCaption,
      maxLength: 40,
    );
    if (next == null || !mounted) return;
    final unchanged = next == widget.seat.name || (widget.seat.name.isEmpty && next == _displayName);
    if (unchanged) return;
    await _run('rename', () => renameHiveSeat(widget.room, widget.seat.id, next));
  }

  Future<void> _confirmRemove() async {
    if (_busy != null) return;
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(l10n.roomSeatRemoveTitle(_displayName)),
        content: Text(l10n.roomSeatRemoveBody),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: Text(l10n.commonCancel),
          ),
          FilledButton(
            key: const ValueKey('room-seat-remove-confirm'),
            style: FilledButton.styleFrom(
              backgroundColor: theme.colorScheme.error,
              foregroundColor: theme.colorScheme.onError,
            ),
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: Text(l10n.roomSeatRemoveConfirm),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    await _run('remove', () => removeHiveSeat(widget.room, widget.seat.id), removed: true);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final dsh = DshColors.of(context);
    final candidates = _candidates();

    Widget busyGlyph() => AppMotion.fluid(context)
        ? QuietArc(size: 18, color: theme.colorScheme.primary)
        : SizedBox.square(
            dimension: 18,
            child: CircularProgressIndicator(strokeWidth: 2, color: theme.colorScheme.primary),
          );

    return SafeArea(
      top: false,
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SheetTitleBar(_pickingAgent ? l10n.roomSeatRebindAgent : l10n.roomSeatActions(_displayName)),
            if (_error case final error?)
              Padding(
                padding: const EdgeInsets.fromLTRB(kSheetGutter, 0, kSheetGutter, 10),
                child: DecoratedBox(
                  key: const ValueKey('hive-seat-action-error'),
                  decoration: BoxDecoration(
                    color: dsh.danger.withValues(alpha: 0.10),
                    borderRadius: AppShape.radiusSm,
                  ),
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      spacing: 8,
                      children: [
                        Padding(
                          padding: const EdgeInsets.only(top: 1),
                          child: Icon(AppIcons.error, size: 15, color: dsh.danger),
                        ),
                        Expanded(
                          child: Text(
                            error,
                            style: theme.textTheme.bodySmall?.copyWith(color: dsh.danger, height: 1.35),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            if (_pickingAgent)
              SheetGroup(
                children: [
                  for (final candidate in candidates)
                    ListPageRow(
                      key: ValueKey('room-seat-rebind-agent-${candidate.spec}'),
                      leading: HiveMark(candidate.agentId, name: candidate.label, size: 22),
                      title: candidate.label,
                      subtitle: widget.model.devices.length > 1 ? candidate.device.name : null,
                      onTap: _busy == null
                          ? () => unawaited(
                              _run(
                                'agent:${candidate.spec}',
                                () => rebindHiveSeat(widget.room, widget.seat.id, agent: candidate.spec),
                              ),
                            )
                          : null,
                      trailing: _busy == 'agent:${candidate.spec}' ? busyGlyph() : null,
                    ),
                ],
              )
            else
              SheetGroup(
                children: [
                  ListPageRow(
                    key: const ValueKey('room-seat-rename'),
                    leading: Icon(AppIcons.rename, size: 18, color: theme.colorScheme.onSurfaceVariant),
                    title: l10n.roomSeatRename,
                    value: _busy == 'rename' ? null : _displayName,
                    onTap: _busy == null ? () => unawaited(_rename()) : null,
                    trailing: _busy == 'rename' ? busyGlyph() : null,
                  ),
                  ListPageRow(
                    key: const ValueKey('room-seat-rebind-fresh'),
                    leading: Icon(AppIcons.refresh, size: 18, color: theme.colorScheme.onSurfaceVariant),
                    title: l10n.roomSeatRebind,
                    subtitle: l10n.roomSeatRebindAbout,
                    subtitleMaxLines: 2,
                    onTap: _busy == null
                        ? () => unawaited(_run('rebind', () => rebindHiveSeat(widget.room, widget.seat.id)))
                        : null,
                    trailing: _busy == 'rebind' ? busyGlyph() : null,
                  ),
                  if (candidates.isNotEmpty)
                    ListPageRow(
                      key: const ValueKey('room-seat-rebind-agent'),
                      leading: Icon(AppIcons.swap, size: 18, color: theme.colorScheme.onSurfaceVariant),
                      title: l10n.roomSeatRebindAgent,
                      subtitle: l10n.roomSeatRebindAgentAbout,
                      subtitleMaxLines: 2,
                      onTap: _busy == null ? () => setState(() => _pickingAgent = true) : null,
                    ),
                  ListPageRow(
                    key: const ValueKey('room-seat-remove'),
                    leading: Icon(AppIcons.removeMember, size: 18, color: theme.colorScheme.error),
                    title: l10n.roomSeatRemove,
                    danger: true,
                    onTap: _busy == null ? () => unawaited(_confirmRemove()) : null,
                    trailing: _busy == 'remove' ? busyGlyph() : null,
                  ),
                ],
              ),
            const SizedBox(height: 16),
          ],
        ),
      ),
    );
  }
}
