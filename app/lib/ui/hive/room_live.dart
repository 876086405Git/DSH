// Who is at work in a room right now, and on what: a line each under the talk, alive while
// they are. Agents say nothing while they work, so this is what tells the person that
// something is happening, and what.
//
// ```
//  (◌✳) Codex  补登录测试  ▰▰▰▱▱                 19 分钟 ›
//       ✎ 编辑 login_test.dart                    (a light runs over it)
//       ▸ 运行 flutter test   ◉ 读取 auth.dart    (what it did just before, fainter)
// ```

import 'dart:math' as math;

import 'package:dsh_client/dsh_client.dart';
import 'package:flutter/material.dart';

import '../../l10n/l10n.dart';
import '../../state/hive_state.dart';
import '../chat/agent/agent_mark.dart';
import '../common/pressable.dart';
import '../common/text_shimmer.dart';
import '../theme/app_icons.dart';
import '../theme/theme.dart';
import 'hive_doing.dart';
import 'hive_map.dart' show HiveTint;

/// "12 分钟", "1 小时 5 分": how long something has been going on.
String roomSpan(L10n l10n, int from, int to) {
  final minutes = (to - from) ~/ 60_000;
  return minutes < 60 ? l10n.roomSpanMinutes(minutes) : l10n.roomSpanHours(minutes ~/ 60, minutes % 60);
}

/// Something an agent did or does: its sign and its words.
typedef HiveDeed = ({IconData icon, String text});

/// One who shows in the pane: its cell, the task it has in hand, and (outside a room) where it is.
typedef HiveLiveOf = ({HiveCell cell, RoomTask? task, String? where});

/// The members of [room] that are at work.
List<HiveLiveOf> roomWorkers(HiveRoom room, HiveModel model) => [
  for (final seat in room.view.seats.values)
    if (model.cells[room.cells[seat.id]] case final cell? when cell.busy)
      (cell: cell, task: room.view.held(seat.id), where: null),
];

/// What each of those watched does now, what it did just before (the latest last), and since
/// when it is at it. The Host tells only what goes on now; what went before is what was seen
/// here, so this is kept by whoever stays while the lines themselves come and go.
class HiveLiveMemory {
  final doing = <String, HiveDeed>{}, before = <String, List<HiveDeed>>{}, since = <String, int>{};

  void note(List<HiveLiveOf> who, int now) {
    final here = {for (final each in who) each.cell.id};
    for (final gone in since.keys.where((id) => !here.contains(id)).toList()) {
      doing.remove(gone);
      before.remove(gone);
      since.remove(gone);
    }
    for (final (:cell, task: _, where: _) in who) {
      since.putIfAbsent(cell.id, () => now);
      final call = cell.doing;
      if (call == null) continue;
      final deed = (icon: hiveDoingIcon(call), text: hiveDoingText(call));
      if (deed.text == doing[cell.id]?.text) continue;
      if (doing[cell.id] case final was?) {
        final earlier = before.putIfAbsent(cell.id, () => [])..add(was);
        if (earlier.length > 2) earlier.removeAt(0);
      }
      doing[cell.id] = deed;
    }
  }
}

/// Whoever of [who] is at work or waits, a line each in one quiet pane.
class HiveLive extends StatefulWidget {
  const HiveLive({
    super.key,
    required this.who,
    required this.now,
    required this.onOpen,
    this.top = 12,
    this.memory,
    this.bare = false,
  });

  final List<HiveLiveOf> who;
  final int now;
  final ValueChanged<HiveCell> onOpen;

  /// The air over the pane while there is one.
  final double top;

  /// Kept by the one that shows this, when the lines may go while that one stays.
  final HiveLiveMemory? memory;

  /// The lines alone, for a place that is a pane already.
  final bool bare;

  @override
  State<HiveLive> createState() => _HiveLiveState();
}

class _HiveLiveState extends State<HiveLive> with SingleTickerProviderStateMixin {
  late final _own = HiveLiveMemory();
  HiveLiveMemory get _memory => widget.memory ?? _own;

  /// One turn of the light round whoever works.
  late final _turn = AnimationController(vsync: this, duration: const Duration(milliseconds: 1800));

  @override
  void initState() {
    super.initState();
    _note();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _run();
  }

  @override
  void didUpdateWidget(HiveLive old) {
    super.didUpdateWidget(old);
    _note();
    _run();
  }

  @override
  void dispose() {
    _turn.dispose();
    super.dispose();
  }

  /// The light turns only while somebody it is for can be seen at work.
  void _run() {
    final alive =
        !AppMotion.reduced(context) &&
        widget.who.any((each) => each.cell.busy && each.cell.still == null && !each.cell.waiting);
    if (alive == _turn.isAnimating) return;
    alive ? _turn.repeat() : _turn.stop();
  }

  void _note() => _memory.note(widget.who, widget.now);

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context), who = widget.who;
    final lines = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final (index, (:cell, :task, :where)) in who.indexed) ...[
          if (index > 0)
            Divider(
              height: 1,
              thickness: 0.5,
              indent: 46,
              endIndent: 12,
              color: DshColors.of(context).textTertiary.withValues(alpha: 0.22),
            ),
          _Line(
            key: ValueKey(cell.id),
            cell: cell,
            task: task,
            where: where,
            doing: _memory.doing[cell.id],
            before: _memory.before[cell.id] ?? const [],
            since: task?.since ?? _memory.since[cell.id] ?? widget.now,
            now: widget.now,
            turn: _turn,
            onTap: () => widget.onOpen(cell),
          ),
        ],
      ],
    );
    if (widget.bare) return lines;
    final pane = who.isEmpty
        ? const SizedBox(width: double.infinity)
        : Padding(
            padding: EdgeInsets.only(top: widget.top),
            // One quiet pane for all of them: it is the pulse of the place, not more talk.
            child: DecoratedBox(
              decoration: ShapeDecoration(
                color: theme.colorScheme.onSurface.withValues(
                  alpha: theme.brightness == Brightness.dark ? 0.05 : 0.035,
                ),
                shape: const RoundedSuperellipseBorder(borderRadius: AppShape.radiusMd),
              ),
              child: lines,
            ),
          );
    // With motion off there is nothing to ease: it is simply there, or not.
    if (AppMotion.reduced(context)) return pane;
    return AnimatedSize(
      duration: AppMotion.collapse,
      curve: AppMotion.collapseCurve,
      alignment: Alignment.bottomCenter,
      child: pane,
    );
  }
}

class _Line extends StatelessWidget {
  const _Line({
    super.key,
    required this.cell,
    required this.task,
    required this.where,
    required this.doing,
    required this.before,
    required this.since,
    required this.now,
    required this.turn,
    required this.onTap,
  });

  final HiveCell cell;
  final RoomTask? task;

  /// The device it is on and the room it works in, where that is not plain from the page.
  final String? where;
  final HiveDeed? doing;
  final List<HiveDeed> before;
  final int since;
  final int now;
  final Animation<double> turn;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n, theme = Theme.of(context), scheme = theme.colorScheme, colors = DshColors.of(context);
    final quiet = theme.textTheme.bodySmall?.copyWith(color: scheme.onSurfaceVariant), tint = HiveTint.of(context);
    final task = this.task, still = cell.still;
    // What it is at: waiting for the person, silent for long, a call it makes, or thinking.
    final (icon, words, alive) = cell.waiting
        ? (null, l10n.hiveWaitsForYou, false)
        : still != null
        ? (null, l10n.hiveStill(hiveStillMinutes(still, now)), false)
        : (doing?.icon, doing?.text ?? l10n.roomLiveThinking, true);
    return Semantics(
      button: true,
      label: '${cell.name}，$words',
      excludeSemantics: true,
      onTap: onTap,
      child: Pressable(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(10, 9, 10, 10),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: 10,
            children: [
              // Its mark in a ring; a light goes round while it works.
              SizedBox.square(
                dimension: 26,
                child: CustomPaint(
                  painter: HiveLiveRing(
                    turn: alive ? turn : null,
                    track: colors.textTertiary.withValues(alpha: 0.3),
                    light: tint.honey,
                  ),
                  child: Center(
                    child: AgentGlyph(id: cell.agent, label: cell.name, size: 14),
                  ),
                ),
              ),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  spacing: 4,
                  children: [
                    Row(
                      spacing: 7,
                      children: [
                        Text(cell.name, style: theme.textTheme.labelLarge?.copyWith(fontWeight: FontWeight.w600)),
                        Expanded(
                          child: Row(
                            spacing: 7,
                            children: [
                              Flexible(
                                child: Text(
                                  [?task?.title, ?where].join(' · '),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: quiet,
                                ),
                              ),
                              // How far its task is, a bar a step.
                              if (task != null && task.steps.length > 1 && task.steps.length <= 8)
                                Row(
                                  mainAxisSize: MainAxisSize.min,
                                  spacing: 2.5,
                                  children: [
                                    for (var i = 0; i < task.steps.length; i++)
                                      AnimatedContainer(
                                        duration: AppMotion.of(context, AppMotion.slow),
                                        width: 9,
                                        height: 3.5,
                                        decoration: ShapeDecoration(
                                          shape: const StadiumBorder(),
                                          color: i < task.step
                                              ? tint.honey
                                              : colors.textTertiary.withValues(alpha: 0.3),
                                        ),
                                      ),
                                  ],
                                ),
                            ],
                          ),
                        ),
                        if (now - since >= 60_000)
                          Text(
                            roomSpan(l10n, since, now),
                            style: AppType.tabular(quiet!.copyWith(color: colors.textTertiary)),
                          ),
                        Icon(AppIcons.disclosure, size: 11, color: colors.textTertiary),
                      ],
                    ),
                    // A new call comes up from below as the one before it leaves.
                    AnimatedSwitcher(
                      duration: AppMotion.of(context, AppMotion.standard),
                      switchInCurve: AppMotion.enter,
                      switchOutCurve: AppMotion.exit,
                      layoutBuilder: (current, previous) =>
                          Stack(alignment: AlignmentDirectional.centerStart, children: [...previous, ?current]),
                      transitionBuilder: (child, animation) => FadeTransition(
                        opacity: animation,
                        child: SlideTransition(
                          position: Tween(begin: const Offset(0, 0.5), end: Offset.zero).animate(animation),
                          child: child,
                        ),
                      ),
                      child: Row(
                        key: ValueKey(words),
                        spacing: 6,
                        children: [
                          if (icon != null) Icon(icon, size: 14, color: scheme.primary.withValues(alpha: 0.9)),
                          Expanded(
                            child: TextShimmer(
                              words,
                              active: alive,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: theme.textTheme.bodyMedium?.copyWith(
                                color: cell.waiting
                                    ? scheme.primary
                                    : scheme.onSurface.withValues(alpha: alive ? 0.88 : 0.6),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                    // What it did just before, the latest first, fading as it gets older.
                    if (before.isNotEmpty && alive)
                      Row(
                        spacing: 10,
                        children: [
                          for (final (index, deed) in before.reversed.indexed)
                            Flexible(
                              child: Opacity(
                                opacity: index == 0 ? 0.78 : 0.5,
                                child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  spacing: 4,
                                  children: [
                                    Icon(deed.icon, size: 11.5, color: colors.textTertiary),
                                    Flexible(
                                      child: Text(
                                        deed.text,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: quiet?.copyWith(color: colors.textTertiary),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                        ],
                      ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// A thin ring, and while [turn] runs a short light going round it.
/// A ring a light goes round while [turn] runs.
class HiveLiveRing extends CustomPainter {
  HiveLiveRing({required this.turn, required this.track, required this.light}) : super(repaint: turn);

  final Animation<double>? turn;
  final Color track;
  final Color light;

  @override
  void paint(Canvas canvas, Size size) {
    final ring = Rect.fromCircle(center: size.center(Offset.zero), radius: size.width / 2 - 0.75);
    final line = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.5
      ..strokeCap = StrokeCap.round;
    canvas.drawOval(ring, line..color = track);
    if (turn case final turn?) {
      final at = turn.value * math.pi * 2 - math.pi / 2;
      canvas.drawArc(ring, at, math.pi * 0.55, false, line..color = light);
    }
  }

  @override
  bool shouldRepaint(HiveLiveRing old) => old.turn != turn || old.track != track || old.light != light;
}
