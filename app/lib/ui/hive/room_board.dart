// A room's tasks, pinned over what is said in it. One line each: how far, what, who. A
// tap opens one: its steps, what came of it, and a line to add a word for whoever does
// it, or whom to give it to while nobody has it.

import 'dart:async';
import 'dart:math';

import 'package:dsh_client/dsh_client.dart';
import 'package:flutter/material.dart';

import '../../feel/feel.dart';
import '../../l10n/l10n.dart';
import '../../state/hive_state.dart';
import '../common/expand_reveal.dart';
import '../theme/app_icons.dart';
import '../theme/theme.dart';
import 'hive_bits.dart';
import 'hive_doing.dart';
import 'hive_map.dart' show HiveTint;

class RoomBoard extends StatefulWidget {
  const RoomBoard({
    super.key,
    required this.room,
    required this.model,
    required this.now,
    this.most,
    this.folded = false,
  });

  final HiveRoom room;
  final HiveModel model;
  final int now;

  /// The tallest its list gets; by default under half the page, so the talk stays in view.
  final double? most;

  /// Starts as one line that says how far things are, so the talk has the page; a tap opens it.
  final bool folded;

  @override
  State<RoomBoard> createState() => _RoomBoardState();
}

class _RoomBoardState extends State<RoomBoard> {
  late bool _folded = widget.folded;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n, theme = Theme.of(context), room = widget.room, tasks = room.view.tasks.values.toList();
    if (tasks.isEmpty) return const SizedBox.shrink();
    final quiet = theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant);
    // Never more than half of the page: the talk stays in view.
    final most =
        widget.most ?? MediaQuery.sizeOf(context).height * (MediaQuery.viewInsetsOf(context).bottom > 0 ? 0.2 : 0.42);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16),
      child: HivePane(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            InkWell(
              onTap: feelTap(() => setState(() => _folded = !_folded)),
              child: Semantics(
                button: true,
                expanded: !_folded,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(15, 11, 15, 9),
                  child: Column(
                    spacing: 8,
                    children: [
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              l10n.roomBoard,
                              style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w600),
                            ),
                          ),
                          Text(l10n.roomProgress(tasks.length, room.done), style: quiet),
                          const SizedBox(width: 6),
                          AnimatedRotation(
                            turns: _folded ? 0 : 0.25,
                            duration: AppMotion.of(context, AppMotion.standard),
                            curve: AppMotion.glide,
                            child: Icon(AppIcons.disclosure, size: 12, color: DshColors.of(context).textTertiary),
                          ),
                        ],
                      ),
                      HiveSegments(room.view),
                      // Folded, it still says what is going on now.
                      ExpandReveal(
                        open: _folded,
                        child: Builder(
                          builder: (context) {
                            final (status, mine) = roomStatus(l10n, room, widget.model, widget.now);
                            return Align(
                              alignment: AlignmentDirectional.centerStart,
                              child: Text(
                                status,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: theme.textTheme.bodySmall?.copyWith(
                                  color: mine ? theme.colorScheme.primary : theme.colorScheme.onSurfaceVariant,
                                  fontWeight: mine ? FontWeight.w600 : null,
                                ),
                              ),
                            );
                          },
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
            ExpandReveal(
              open: !_folded,
              child: RoomTaskList(room: room, model: widget.model, now: widget.now, most: most),
            ),
          ],
        ),
      ),
    );
  }
}

/// The tasks one under another, each opening to its steps and what can be done about it, and
/// a line to add one. Scrolls once it is taller than [most].
class RoomTaskList extends StatefulWidget {
  const RoomTaskList({super.key, required this.room, required this.model, required this.now, required this.most});

  final HiveRoom room;
  final HiveModel model;
  final int now;
  final double most;

  @override
  State<RoomTaskList> createState() => _RoomTaskListState();
}

class _RoomTaskListState extends State<RoomTaskList> {
  String? _open;
  bool _adding = false;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n, theme = Theme.of(context), room = widget.room, tasks = room.view.tasks.values.toList();
    final quiet = theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant);
    return ConstrainedBox(
      constraints: BoxConstraints(maxHeight: widget.most),
      child: SingleChildScrollView(
        padding: const EdgeInsets.only(bottom: 6),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (final task in tasks) ...[
              _TaskRow(
                key: ValueKey(task.id),
                task: task,
                room: room,
                at: widget.model.cells[room.cells[task.who]],
                now: widget.now,
                onTap: () => setState(() => _open = _open == task.id ? null : task.id),
              ),
              ExpandReveal(
                key: ValueKey('${task.id}+'),
                open: _open == task.id,
                child: _More(task: task, room: room),
              ),
            ],
            if (room.source.watch case final watch?)
              Padding(
                padding: const EdgeInsets.fromLTRB(15, 4, 15, 4),
                child: _adding
                    ? HiveInput(
                        height: 36,
                        autofocus: true,
                        hint: l10n.roomNewTask,
                        onSend: (text) async {
                          final added = await hiveTry(context, () => watch.addTask(room.id, text));
                          if (added && mounted) setState(() => _adding = false);
                          return added;
                        },
                      )
                    : GestureDetector(
                        behavior: HitTestBehavior.opaque,
                        onTap: feelTap(() => setState(() => _adding = true)),
                        child: Semantics(
                          button: true,
                          child: Padding(
                            padding: const EdgeInsets.symmetric(vertical: 4),
                            child: Row(
                              spacing: 9,
                              children: [
                                Icon(AppIcons.add, size: 16, color: DshColors.of(context).textTertiary),
                                Text(l10n.roomAddTask, style: quiet),
                              ],
                            ),
                          ),
                        ),
                      ),
              ),
          ],
        ),
      ),
    );
  }
}

class _TaskRow extends StatelessWidget {
  const _TaskRow({
    super.key,
    required this.task,
    required this.room,
    required this.at,
    required this.now,
    required this.onTap,
  });

  final RoomTask task;
  final HiveRoom room;

  /// Whoever has it.
  final HiveCell? at;
  final int now;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n, theme = Theme.of(context), scheme = theme.colorScheme, seat = room.view.seats[task.who];
    final waits = task.needs
        .map((id) => room.view.tasks[id])
        .nonNulls
        .where((each) => each.state != RoomTaskState.done);
    final done = task.state == RoomTaskState.done, mine = task.state == RoomTaskState.need;
    final state = switch (task.state) {
      RoomTaskState.done => hiveAgo(l10n, task.time, now),
      RoomTaskState.need => l10n.roomYourCall,
      RoomTaskState.doing when task.step > 0 && at?.still == null => '${task.step}/${task.steps.length}',
      RoomTaskState.doing => hiveNowText(l10n, at, now) ?? l10n.hiveBusy,
      RoomTaskState.open => waits.isEmpty ? l10n.roomNobody : l10n.roomWaitsFor(waits.first.title),
    };
    return InkWell(
      onTap: feelTap(onTap),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 15, vertical: 6),
        child: Row(
          spacing: 9,
          children: [
            _Check(task),
            Expanded(
              child: Text(
                task.title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.bodyMedium?.copyWith(color: done ? DshColors.of(context).textTertiary : null),
              ),
            ),
            ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 150),
              child: Text(
                state,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                textAlign: TextAlign.end,
                style: AppType.tabular(
                  theme.textTheme.bodySmall!.copyWith(
                    color: mine ? scheme.primary : scheme.onSurfaceVariant,
                    fontWeight: mine ? FontWeight.w600 : null,
                  ),
                ),
              ),
            ),
            if (seat != null) HiveMark(seat.agent, name: seat.label, size: 19),
          ],
        ),
      ),
    );
  }
}

/// How far a task is, as a ring: dashed while nobody has it.
class _Check extends StatelessWidget {
  const _Check(this.task);

  final RoomTask task;

  @override
  Widget build(BuildContext context) {
    final tint = HiveTint.of(context);
    return TweenAnimationBuilder<double>(
      tween: Tween(end: task.progress),
      duration: AppMotion.of(context, AppMotion.slow),
      curve: AppMotion.glide,
      builder: (context, value, _) => CustomPaint(
        size: const Size.square(16),
        painter: _CheckPainter(
          task.state,
          value,
          tint,
          DshColors.of(context).textTertiary,
          Theme.of(context).colorScheme.primary,
        ),
      ),
    );
  }
}

class _CheckPainter extends CustomPainter {
  _CheckPainter(this.state, this.part, this.tint, this.faint, this.accent);

  final RoomTaskState state;
  final double part;
  final HiveTint tint;
  final Color faint;
  final Color accent;

  @override
  void paint(Canvas canvas, Size size) {
    final ring = Rect.fromCircle(center: size.center(Offset.zero), radius: size.width / 2 - 0.9);
    final line = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.7
      ..strokeCap = StrokeCap.round;
    if (state == RoomTaskState.open) {
      line.color = faint;
      for (var i = 0; i < 10; i++) {
        canvas.drawArc(ring, i * pi / 5, pi / 10, false, line);
      }
      return;
    }
    if (part < 1) canvas.drawOval(ring, line..color = faint.withValues(alpha: 0.35));
    if (part > 0) canvas.drawArc(ring, -pi / 2, pi * 2 * part, false, line..color = tint.honey);
    if (state == RoomTaskState.done) {
      final at = size.width / 20;
      canvas.drawPath(
        Path()
          ..moveTo(6.4 * at, 10.2 * at)
          ..lineTo(8.9 * at, 12.7 * at)
          ..lineTo(13.5 * at, 7.6 * at),
        line..color = tint.honey,
      );
    } else if (state == RoomTaskState.need) {
      line.color = accent;
      canvas
        ..drawLine(size.center(const Offset(0, -3.4)), size.center(const Offset(0, 0.6)), line)
        ..drawLine(size.center(const Offset(0, 3.4)), size.center(const Offset(0, 3.45)), line);
    }
  }

  @override
  bool shouldRepaint(_CheckPainter old) => old.state != state || old.part != part || old.tint != tint;
}

class _More extends StatelessWidget {
  const _More({required this.task, required this.room});

  final RoomTask task;
  final HiveRoom room;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n, theme = Theme.of(context), watch = room.source.watch, seat = room.view.seats[task.who];
    final quiet = theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant);
    final name = seat == null ? '' : hiveSeatName(seat), since = task.since;
    return Padding(
      padding: const EdgeInsets.fromLTRB(40, 2, 15, 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 8,
        children: [
          if (task.steps.isNotEmpty) HiveSteps(task),
          if (task.details case final details? when task.state != RoomTaskState.done)
            Text(details, maxLines: 6, overflow: TextOverflow.ellipsis, style: quiet),
          if (task.result case final result? when headlineOf(result).isNotEmpty)
            Text(headlineOf(result), maxLines: 3, overflow: TextOverflow.ellipsis, style: theme.textTheme.bodySmall),
          if (task.state == RoomTaskState.done && since != null)
            Text(l10n.roomTook(name, max(1, (task.time - since) ~/ 60000)), style: quiet),
          if (watch != null && task.state == RoomTaskState.open)
            Row(
              spacing: 10,
              children: [
                Text(l10n.roomGiveTo, style: quiet),
                for (final each in room.view.seats.values)
                  if (room.view.held(each.id) == null)
                    Semantics(
                      button: true,
                      label: hiveSeatName(each),
                      child: GestureDetector(
                        onTap: () {
                          Feel.tap();
                          unawaited(hiveTry(context, () => watch.assign(room.id, task.id, each.id)));
                        },
                        child: HiveMark(each.agent, name: each.label, size: 26),
                      ),
                    ),
              ],
            ),
          if (watch != null && task.state == RoomTaskState.doing && seat != null)
            HiveInput(
              height: 36,
              hint: l10n.roomAddTo(name),
              onSend: (text) =>
                  hiveTry(context, () => watch.say(room.id, l10n.roomAbout(task.title, text), to: seat.id)),
            ),
        ],
      ),
    );
  }
}
