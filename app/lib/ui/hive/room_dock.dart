// What stands over a room's composer: how the tasks stand, and who is at what right now.
// Each is one line that opens upwards where it is; when both are there they are the cards
// of one deck, as the bars over the chat's composer are (chat/dock/dock_stack.dart): the
// one behind shows its edge, a swipe up or down brings it forward, a tap lays both out.
//
// ```
//    ╭ ☑ 椴树 在补登录测试            2/5 ▬▬▭▭ ╮      (behind: its edge only)
//   ( ◌ 椴树  编辑 login_test.dart        +1  ˄ ) (■)   who is at what · stop everybody
//   [ 对大家说…                              ↑ ]
// ```

import 'dart:async';

import 'package:dsh_client/dsh_client.dart';
import 'package:flutter/material.dart';

import '../../feel/feel.dart';
import '../../l10n/l10n.dart';
import '../../state/hive_state.dart';
import '../chat/agent/agent_mark.dart';
import '../chat/dock/dock_pill.dart';
import '../chat/dock/dock_stack.dart';
import '../common/expand_reveal.dart';
import '../common/text_shimmer.dart';
import '../theme/app_icons.dart';
import '../theme/theme.dart';
import 'hive_bits.dart';
import 'hive_doing.dart';
import 'hive_map.dart' show HiveTint;
import 'room_board.dart';
import 'room_live.dart';

class RoomDock extends StatelessWidget {
  const RoomDock({
    super.key,
    required this.room,
    required this.model,
    required this.now,
    required this.stuck,
    required this.opens,
    required this.onOpen,
  });

  final HiveRoom room;
  final HiveModel model;
  final int now;

  /// The task the room stands still at, when it does.
  final RoomTask? stuck;

  /// The tasks open here; a wide page has them beside the talk.
  final bool opens;

  /// Into a member's own conversation.
  final ValueChanged<HiveCell> onOpen;

  @override
  Widget build(BuildContext context) {
    final view = room.view, watch = room.source.watch, who = roomWorkers(room, model);
    final doing = view.tasks.values.any((task) => task.state == RoomTaskState.doing);
    final tasks = view.paused || doing || stuck != null || view.tasks.isNotEmpty;
    final still = view.paused || stuck != null;
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 2, 12, 0),
      child: BackdropGroup(
        child: DockStack(
          cards: [
            _Slot(
              child: tasks ? _Tasks(room: room, model: model, now: now, stuck: stuck, opens: opens) : null,
            ),
            _Slot(
              child: who.isEmpty ? null : _Live(who: who, now: now, onOpen: onOpen),
            ),
          ],
          // Beside whichever card is in front, so it is at hand while the deck is folded too.
          accessory: (tasks || who.isNotEmpty) && !still && watch != null
              ? _Stop(onTap: () => unawaited(hiveTry(context, () => watch.stopRoom(room.id))))
              : null,
        ),
      ),
    );
  }
}

/// A card's place in the deck: it grows out when there is something to show and folds away
/// when not, still showing what it had (chat/dock/dock_pill.dart's, without the pet's perch).
class _Slot extends StatefulWidget {
  const _Slot({this.child});

  final Widget? child;

  @override
  State<_Slot> createState() => _SlotState();
}

class _SlotState extends State<_Slot> {
  Widget? _last;

  @override
  Widget build(BuildContext context) {
    final child = widget.child;
    if (child != null) _last = child;
    final last = _last;
    if (last == null) return const SizedBox(width: double.infinity);
    return ExpandReveal(
      open: child != null,
      // The deck paints what shows of a card behind itself; a clip here would cut it off.
      clipWhenOpen: false,
      duration: AppMotion.standard,
      curve: AppMotion.std,
      child: Padding(
        padding: const EdgeInsets.only(bottom: DockMetrics.gap),
        child: DockCardFace(child: last),
      ),
    );
  }
}

/// A card: [line], and over it what a tap on the line opens.
class _Card extends StatelessWidget {
  const _Card({required this.line, required this.label, this.open = false, this.onTap, this.above});

  final Widget line;
  final String label;
  final bool open;
  final VoidCallback? onTap;
  final Widget? above;

  @override
  Widget build(BuildContext context) => GlassSurface(
    tier: GlassTier.chrome,
    borderRadius: DockMetrics.shape,
    grouped: true,
    child: Material(
      type: MaterialType.transparency,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (above case final above?)
            ExpandReveal(
              open: open,
              duration: AppMotion.standard,
              curve: AppMotion.std,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  above,
                  Divider(
                    height: 1,
                    thickness: 0.5,
                    indent: 14,
                    endIndent: 14,
                    color: DshColors.of(context).textTertiary.withValues(alpha: 0.28),
                  ),
                ],
              ),
            ),
          if (onTap == null)
            line
          else
            Semantics(
              button: true,
              expanded: open,
              label: label,
              child: InkWell(
                onTap: () {
                  Feel.tap();
                  onTap!();
                },
                customBorder: const RoundedSuperellipseBorder(borderRadius: DockMetrics.shape),
                child: line,
              ),
            ),
        ],
      ),
    ),
  );
}

/// Up while folded, down once open.
class _Chevron extends StatelessWidget {
  const _Chevron(this.open);

  final bool open;

  @override
  Widget build(BuildContext context) => DockGlyph(
    child: AnimatedRotation(
      turns: open ? 0.5 : 0,
      duration: AppMotion.of(context, AppMotion.standard),
      curve: AppMotion.std,
      child: Icon(AppIcons.collapse, size: DockGlyph.iconSize, color: DshColors.of(context).textTertiary),
    ),
  );
}

/// How the tasks stand. A tap opens them upwards, where they are.
class _Tasks extends StatefulWidget {
  const _Tasks({required this.room, required this.model, required this.now, required this.stuck, required this.opens});

  final HiveRoom room;
  final HiveModel model;
  final int now;
  final RoomTask? stuck;
  final bool opens;

  @override
  State<_Tasks> createState() => _TasksState();
}

class _TasksState extends State<_Tasks> {
  bool _open = false;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n, theme = Theme.of(context), scheme = theme.colorScheme;
    final room = widget.room, model = widget.model, now = widget.now, view = room.view, stuck = widget.stuck;
    final tasks = view.tasks.length, opens = widget.opens && tasks > 0, open = opens && _open;
    final silent = view.tasks.values
        .where((task) => task.state == RoomTaskState.doing && model.cells[room.cells[task.who]]?.still != null)
        .firstOrNull;
    final words = view.paused
        ? l10n.roomPaused
        : stuck != null
        ? l10n.roomStuck(stuck.title)
        : silent != null
        ? l10n.hiveStillWho(
            hiveSeatName(view.seats[silent.who]!),
            hiveStillMinutes(model.cells[room.cells[silent.who]]!.still!, now),
          )
        : roomStatus(l10n, room, model, now).$1;
    return _Card(
      label: l10n.roomBoard,
      open: open,
      onTap: opens ? () => setState(() => _open = !_open) : null,
      above: opens
          ? Padding(
              padding: const EdgeInsets.only(top: 8),
              child: RoomTaskList(
                room: room,
                model: model,
                now: now,
                most: MediaQuery.sizeOf(context).height * (MediaQuery.viewInsetsOf(context).bottom > 0 ? 0.2 : 0.44),
              ),
            )
          : null,
      line: DockRow(
        leading: DockGlyph.icon(AppIcons.todo, color: scheme.onSurfaceVariant),
        content: Text(words, maxLines: 1, overflow: TextOverflow.ellipsis, style: DockText.detail(context)),
        accessory: tasks == 0
            ? null
            : Row(
                mainAxisSize: MainAxisSize.min,
                spacing: 7,
                children: [
                  Text('${room.done}/$tasks', style: AppType.tabular(DockText.title(context))),
                  SizedBox(width: 34, child: HiveSegments(view)),
                ],
              ),
        trailing: opens ? _Chevron(open) : null,
      ),
    );
  }
}

/// Who is at what right now: one of them on the line, all of them once it is opened.
class _Live extends StatefulWidget {
  const _Live({required this.who, required this.now, required this.onOpen});

  final List<HiveLiveOf> who;
  final int now;
  final ValueChanged<HiveCell> onOpen;

  @override
  State<_Live> createState() => _LiveState();
}

class _LiveState extends State<_Live> with SingleTickerProviderStateMixin {
  /// What each did before is remembered while the lines are folded away.
  final _memory = HiveLiveMemory();
  late final _turn = AnimationController(vsync: this, duration: const Duration(milliseconds: 1800));
  bool _open = false;

  /// The one on the line: who was last seen to start something.
  String? _lead;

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
  void didUpdateWidget(_Live old) {
    super.didUpdateWidget(old);
    _note();
    _run();
  }

  @override
  void dispose() {
    _turn.dispose();
    super.dispose();
  }

  bool _alive(HiveCell cell) => cell.busy && cell.still == null && !cell.waiting;

  void _note() {
    final was = {for (final each in widget.who) each.cell.id: _memory.doing[each.cell.id]?.text};
    _memory.note(widget.who, widget.now);
    final moved = widget.who.where(
      (each) => _alive(each.cell) && _memory.doing[each.cell.id]?.text != was[each.cell.id],
    );
    final here = widget.who.any((each) => each.cell.id == _lead && _alive(each.cell));
    _lead = moved.firstOrNull?.cell.id ?? (here ? _lead : null);
  }

  void _run() {
    final alive = !AppMotion.reduced(context) && !_open && widget.who.any((each) => _alive(each.cell));
    if (alive == _turn.isAnimating) return;
    alive ? _turn.repeat() : _turn.stop();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n, colors = DshColors.of(context), tint = HiveTint.of(context), who = widget.who;
    final lead =
        who.where((each) => each.cell.id == _lead).firstOrNull ??
        who.where((each) => _alive(each.cell)).firstOrNull ??
        who.first;
    final cell = lead.cell, alive = _alive(cell), still = cell.still;
    final words = cell.waiting
        ? l10n.hiveWaitsForYou
        : still != null
        ? l10n.hiveStill(hiveStillMinutes(still, widget.now))
        : _memory.doing[cell.id]?.text ?? l10n.roomLiveThinking;
    return _Card(
      label: l10n.hiveNowTitle,
      open: _open,
      onTap: () {
        setState(() => _open = !_open);
        _run();
      },
      above: Padding(
        padding: const EdgeInsets.only(top: 4),
        child: ConstrainedBox(
          constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * 0.44),
          child: SingleChildScrollView(
            child: HiveLive(who: who, now: widget.now, onOpen: widget.onOpen, memory: _memory, bare: true),
          ),
        ),
      ),
      line: DockRow(
        // Its mark in a ring; a light goes round while it works.
        leading: DockGlyph(
          child: CustomPaint(
            painter: HiveLiveRing(
              turn: alive && !_open ? _turn : null,
              track: colors.textTertiary.withValues(alpha: 0.3),
              light: tint.honey,
            ),
            child: SizedBox.square(
              dimension: DockMetrics.glyph,
              child: Center(
                child: AgentGlyph(id: cell.agent, label: cell.name, size: 11),
              ),
            ),
          ),
        ),
        content: AnimatedSwitcher(
          duration: AppMotion.of(context, AppMotion.quick),
          layoutBuilder: (current, previous) =>
              Stack(alignment: AlignmentDirectional.centerStart, children: [...previous, ?current]),
          // Open, everybody is above: the line only says what this is.
          child: _open
              ? Text(l10n.hiveNowTitle, key: const ValueKey(0), maxLines: 1, style: DockText.title(context))
              : Row(
                  key: ValueKey('${cell.id}\u0000$words'),
                  spacing: 6,
                  children: [
                    Text(cell.name, maxLines: 1, style: DockText.title(context)),
                    Expanded(
                      child: TextShimmer(
                        words,
                        active: alive && !_open,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: DockText.detail(
                          context,
                          color: cell.waiting ? Theme.of(context).colorScheme.primary : null,
                        ),
                      ),
                    ),
                  ],
                ),
        ),
        // How many more are at it.
        accessory: who.length > 1 && !_open
            ? Text('+${who.length - 1}', style: AppType.tabular(DockText.detail(context, color: colors.textTertiary)))
            : null,
        trailing: _Chevron(_open),
      ),
    );
  }
}

/// Stops everybody in the room; as high as a card.
class _Stop extends StatelessWidget {
  const _Stop({required this.onTap});

  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => SizedBox.square(
    dimension: DockMetrics.height,
    child: GlassSurface(
      tier: GlassTier.chrome,
      stadium: true,
      grouped: true,
      child: IconButton(
        tooltip: context.l10n.roomStopAll,
        padding: EdgeInsets.zero,
        iconSize: 14,
        color: Theme.of(context).colorScheme.onSurfaceVariant,
        onPressed: () {
          Feel.press();
          onTap();
        },
        icon: const Icon(AppIcons.stop),
      ),
    ),
  );
}
