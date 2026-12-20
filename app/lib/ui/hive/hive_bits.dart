// What the hive page, its panel and the rooms are made of.

import 'dart:async';

import 'package:dsh_client/dsh_client.dart';
import 'package:flutter/material.dart';

import '../../desktop/platform.dart';
import '../../desktop/ui/desktop_paste.dart';
import '../wallpaper/wallpaper_backdrop.dart';

import '../../feel/feel.dart';
import '../../l10n/l10n.dart';
import '../../state/hive_state.dart';
import '../chat/agent/agent_mark.dart';
import '../chat/empty_actions.dart' show quietCardRim;
import '../common/pressable.dart';
import '../theme/app_icons.dart';
import '../theme/theme.dart';
import 'hive_doing.dart';
import 'hive_map.dart' show HiveTint;

/// How long ago [time] was at [now], both in milliseconds.
String hiveAgo(L10n l10n, int time, int now) {
  final seconds = (now - time) ~/ 1000;
  return switch (seconds) {
    < 8 => l10n.hiveJustNow,
    < 60 => l10n.hiveSecondsAgo(seconds),
    < 3600 => l10n.hiveMinutesAgo(seconds ~/ 60),
    < 86400 => l10n.hiveHoursAgo(seconds ~/ 3600),
    _ => l10n.hiveDaysAgo(seconds ~/ 86400),
  };
}

/// What a person reads in the list for [event].
String hiveEventText(L10n l10n, HiveEvent event) => switch (event.kind) {
  HiveEventKind.say => event.headline,
  HiveEventKind.claim => l10n.hiveClaimed(event.text),
  HiveEventKind.done => l10n.hiveFinished(event.text),
  HiveEventKind.back => l10n.hiveGaveBack(event.text),
  HiveEventKind.need => l10n.hiveAsksYou(event.headline),
  HiveEventKind.trouble => l10n.hiveTrouble(event.headline),
  HiveEventKind.afresh => l10n.hiveAfresh,
  HiveEventKind.step => event.text,
};

/// Work going on is in the map and the tasks; the lists tell what was said and settled.
bool hiveEventListed(HiveEvent event) => event.kind != HiveEventKind.step;

/// 「对 Codex 说…」: a name in Latin letters stands apart from the Chinese around it.
String hiveSayTo(L10n l10n, String name) =>
    l10n.hiveSayTo(l10n.localeName.startsWith('zh') && RegExp(r'^[ -~]+$').hasMatch(name) ? ' $name ' : name);

class HiveMark extends StatelessWidget {
  const HiveMark(this.agent, {super.key, required this.name, this.size = 22});

  HiveMark.of(HiveCell? cell, {super.key, this.size = 22}) : agent = cell?.agent ?? '', name = cell?.name ?? '';

  final String agent;
  final String name;
  final double size;

  @override
  Widget build(BuildContext context) => agent == HiveCell.you
      ? AgentMark.icon(AppIcons.account, size: size, quiet: true)
      : AgentMark(id: agent, label: name, size: size, quiet: true);
}

/// Marks, each a little over the one before.
class HiveMarkStack extends StatelessWidget {
  const HiveMarkStack(this.marks, {super.key, this.size = 18, this.most = 4});

  final List<({String agent, String name})> marks;
  final double size;
  final int most;

  @override
  Widget build(BuildContext context) {
    final shown = marks.take(most).toList(), step = size * 0.72, page = HiveTint.of(context).solid;
    if (shown.isEmpty) return const SizedBox.shrink();
    return SizedBox(
      width: size + 2 + step * (shown.length - 1),
      height: size + 2,
      child: Stack(
        children: [
          for (final (index, mark) in shown.indexed)
            Positioned(
              left: step * index,
              child: DecoratedBox(
                decoration: BoxDecoration(color: page, borderRadius: BorderRadius.circular(size * 0.3 + 1)),
                child: Padding(
                  padding: const EdgeInsets.all(1),
                  child: HiveMark(mark.agent, name: mark.name, size: size),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// How far a room is, a piece a task, in the four states a task has: done is honey, the one
/// being worked on fills as it goes and a light runs over it, the one that waits for the
/// person is theirs in colour, and what nobody has is left pale.
class HiveSegments extends StatefulWidget {
  HiveSegments(RoomView view, {super.key, this.height = 4})
    : parts = [for (final task in view.tasks.values) (part: task.progress, state: task.state)];

  /// 0 to 1 each, and what state it is in.
  final List<({double part, RoomTaskState state})> parts;
  final double height;

  @override
  State<HiveSegments> createState() => _HiveSegmentsState();
}

class _HiveSegmentsState extends State<HiveSegments> with SingleTickerProviderStateMixin {
  late final _light = AnimationController(vsync: this, duration: const Duration(milliseconds: 2600));

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _run();
  }

  @override
  void didUpdateWidget(HiveSegments old) {
    super.didUpdateWidget(old);
    _run();
  }

  @override
  void dispose() {
    _light.dispose();
    super.dispose();
  }

  /// The light runs only while something is being worked on.
  void _run() {
    final alive = !AppMotion.reduced(context) && widget.parts.any((each) => each.state == RoomTaskState.doing);
    if (alive == _light.isAnimating) return;
    alive ? _light.repeat() : _light.stop();
  }

  @override
  Widget build(BuildContext context) {
    final tint = HiveTint.of(context), round = BorderRadius.all(Radius.circular(widget.height / 2));
    return ExcludeSemantics(
      child: SizedBox(
        height: widget.height,
        child: Row(
          spacing: 3,
          children: [
            for (final (:part, :state) in widget.parts)
              Expanded(
                child: ClipRRect(
                  borderRadius: round,
                  child: AnimatedContainer(
                    duration: AppMotion.of(context, AppMotion.standard),
                    color: state == RoomTaskState.need
                        ? tint.accent.withValues(alpha: 0.9)
                        : tint.ghost.withValues(alpha: state == RoomTaskState.doing ? 0.26 : 0.2),
                    child: state == RoomTaskState.need
                        ? const SizedBox.expand()
                        : TweenAnimationBuilder<double>(
                            tween: Tween(end: part.clamp(0, 1)),
                            duration: AppMotion.of(context, AppMotion.slow),
                            curve: AppMotion.glide,
                            builder: (context, value, _) => FractionallySizedBox(
                              alignment: AlignmentDirectional.centerStart,
                              // Taken and not a step done yet: a sliver, so it reads as begun.
                              widthFactor: state == RoomTaskState.doing ? value.clamp(0.12, 1.0) : value,
                              child: state != RoomTaskState.doing
                                  ? ColoredBox(color: tint.honey, child: const SizedBox.expand())
                                  : AnimatedBuilder(
                                      animation: _light,
                                      builder: (context, _) => DecoratedBox(
                                        decoration: BoxDecoration(
                                          gradient: LinearGradient(
                                            begin: Alignment(-3 + _light.value * 6, 0),
                                            end: Alignment(-1 + _light.value * 6, 0),
                                            colors: [
                                              tint.honey.withValues(alpha: 0.78),
                                              Color.lerp(tint.honey, Colors.white, 0.55)!,
                                              tint.honey.withValues(alpha: 0.78),
                                            ],
                                          ),
                                        ),
                                        child: const SizedBox.expand(),
                                      ),
                                    ),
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

/// A quiet pane that lifts off the page, in both themes.
class HivePane extends StatelessWidget {
  const HivePane({
    super.key,
    required this.child,
    this.onTap,
    this.label,
    this.radius = AppShape.lg,
    this.solid = false,
  });

  final Widget child;
  final VoidCallback? onTap;
  final String? label;
  final double radius;

  /// Over other content, not over the page.
  final bool solid;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context), tint = HiveTint.of(context), tap = onTap == null ? null : feelTap(onTap!);
    final shape = RoundedSuperellipseBorder(
      borderRadius: BorderRadius.all(Radius.circular(radius)),
      side: BorderSide(color: quietCardRim(theme), width: 0.5),
    );
    final pane = Material(
      color: solid ? tint.solid : Colors.white.withValues(alpha: tint.dark ? 0.07 : 0.62),
      shape: shape,
      clipBehavior: Clip.antiAlias,
      child: tap == null ? child : InkWell(onTap: tap, customBorder: shape, child: child),
    );
    if (tap == null) return pane;
    return Semantics(
      button: true,
      label: label,
      excludeSemantics: label != null,
      onTap: tap,
      child: Pressable(child: pane),
    );
  }
}

/// A line to write on with its send key.
class HiveInput extends StatefulWidget {
  const HiveInput({
    super.key,
    required this.hint,
    required this.onSend,
    this.controller,
    this.height = 42,
    this.focusNode,
    this.autofocus = false,
    this.bare = false,
    this.sendEmpty = false,
    this.onDesktopPaste,
    this.hasDesktopClipboardAttachment,
  });

  final String hint;

  /// Something else goes with the words (pictures, files): they may be sent without any.
  final bool sendEmpty;

  /// Desktop Ctrl/Cmd+V and right-click Paste hook for clipboard images/files.
  final Future<bool> Function()? onDesktopPaste;
  final Future<bool> Function()? hasDesktopClipboardAttachment;

  /// Inside a surface of its own (the room's composer): no field of its own is drawn.
  final bool bare;

  /// True when it was taken: the line is empty again.
  final Future<bool> Function(String text) onSend;
  final double height;
  final TextEditingController? controller;
  final FocusNode? focusNode;
  final bool autofocus;

  @override
  State<HiveInput> createState() => _HiveInputState();
}

class _HiveInputState extends State<HiveInput> {
  TextEditingController? _owned;
  TextEditingController get _text => widget.controller ?? (_owned ??= TextEditingController());
  bool _sending = false;
  bool _pasting = false;

  KeyEventResult _hardwareKey(FocusNode node, KeyEvent event) {
    final onDesktopPaste = widget.onDesktopPaste;
    if (!isDesktop || onDesktopPaste == null) return KeyEventResult.ignored;
    final composing = _text.value.composing;
    if (composing.isValid && !composing.isCollapsed) return KeyEventResult.ignored;
    if (!isDesktopPasteKeyEvent(event)) return KeyEventResult.ignored;
    if (!_pasting) {
      _pasting = true;
      final editable =
          (FocusManager.instance.primaryFocus ?? widget.focusNode)?.context?.findAncestorStateOfType<EditableTextState>();
      unawaited(
        performDesktopPaste(
          editable: editable,
          onPasteAttachment: onDesktopPaste,
          cause: SelectionChangedCause.keyboard,
        ).whenComplete(() => _pasting = false),
      );
    }
    return KeyEventResult.handled;
  }

  @override
  void dispose() {
    _owned?.dispose();
    super.dispose();
  }

  Future<void> _send() async {
    final controller = _text, draft = controller.text;
    final text = draft.trim();
    if (text.isEmpty && !widget.sendEmpty || _sending) return;
    Feel.tap();
    setState(() => _sending = true);
    final taken = await widget.onSend(text);
    if (!mounted) return;
    setState(() => _sending = false);
    if (taken && controller == _text && controller.text == draft) controller.clear();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context), tint = HiveTint.of(context);
    final rim = BorderSide(color: quietCardRim(theme), width: 0.5);
    final InputBorder border = widget.bare
        ? InputBorder.none
        : OutlineInputBorder(borderRadius: BorderRadius.circular(widget.height / 2), borderSide: rim);
    return Row(
      crossAxisAlignment: CrossAxisAlignment.end,
      spacing: 8,
      children: [
        Expanded(
          child: Focus(
            canRequestFocus: false,
            skipTraversal: true,
            onKeyEvent: _hardwareKey,
            child: TextField(
              controller: _text,
              focusNode: widget.focusNode,
              autofocus: widget.autofocus,
              minLines: 1,
              maxLines: 5,
              textInputAction: TextInputAction.send,
              onSubmitted: (_) => _send(),
              contextMenuBuilder: (context, editableTextState) {
                final onDesktopPaste = widget.onDesktopPaste;
                if (isDesktop && onDesktopPaste != null) {
                  return buildDesktopPasteContextMenu(
                    context,
                    editableTextState,
                    onPasteAttachment: onDesktopPaste,
                    hasAttachment: widget.hasDesktopClipboardAttachment,
                  );
                }
                return AdaptiveTextSelectionToolbar.editableText(editableTextState: editableTextState);
              },
              style: theme.textTheme.bodyMedium,
            decoration: InputDecoration(
              hintText: widget.hint,
              hintMaxLines: 1,
              hintStyle: theme.textTheme.bodyMedium?.copyWith(color: DshColors.of(context).textTertiary),
              isDense: true,
              filled: !widget.bare,
              fillColor: tint.solid.withValues(alpha: tint.dark ? 0.6 : 0.9),
              contentPadding: EdgeInsets.symmetric(
                horizontal: widget.bare ? 4 : 16,
                vertical: (widget.height - 21) / 2,
              ),
              enabledBorder: border,
              border: border,
                focusedBorder: widget.bare
                    ? border
                    : OutlineInputBorder(
                        borderRadius: BorderRadius.circular(widget.height / 2),
                        borderSide: BorderSide(color: theme.colorScheme.primary.withValues(alpha: 0.6)),
                      ),
              ),
            ),
          ),
        ),
        SizedBox.square(
          dimension: widget.height,
          child: ListenableBuilder(
            listenable: _text,
            builder: (context, _) {
              // Quiet while there is nothing to send, the chat's own blue once there is.
              final ready = (_text.text.trim().isNotEmpty || widget.sendEmpty) && !_sending, scheme = theme.colorScheme;
              return Tooltip(
                message: context.l10n.hiveSend,
                child: Semantics(
                  button: true,
                  enabled: ready,
                  onTap: ready ? _send : null,
                  excludeSemantics: true,
                  child: Pressable(
                    onTap: ready ? _send : null,
                    child: AnimatedContainer(
                      duration: AppMotion.of(context, AppMotion.quick),
                      curve: AppMotion.std,
                      decoration: ShapeDecoration(
                        shape: CircleBorder(side: ready ? BorderSide.none : rim),
                        color: ready ? scheme.primary : tint.solid.withValues(alpha: tint.dark ? 0.6 : 0.9),
                      ),
                      child: Icon(
                        AppIcons.send,
                        size: widget.height * 0.44,
                        color: ready ? scheme.onPrimary : DshColors.of(context).textTertiary,
                      ),
                    ),
                  ),
                ),
              );
            },
          ),
        ),
      ],
    );
  }
}

/// A small key: whom to speak to, what to answer.
class HiveKey extends StatelessWidget {
  const HiveKey({super.key, required this.label, required this.onTap, this.leading, this.on = false, this.height = 32});

  final String label;
  final VoidCallback onTap;
  final Widget? leading;
  final bool on;
  final double height;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context), scheme = theme.colorScheme, tint = HiveTint.of(context);
    final shape = StadiumBorder(side: on ? BorderSide.none : BorderSide(color: quietCardRim(theme), width: 0.5));
    return Semantics(
      selected: on,
      button: true,
      child: Pressable(
        child: Material(
          color: on ? scheme.primary.withValues(alpha: 0.14) : Colors.white.withValues(alpha: tint.dark ? 0.07 : 0.62),
          shape: shape,
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: feelTap(onTap),
            child: SizedBox(
              height: height,
              child: Padding(
                padding: EdgeInsetsDirectional.only(start: leading == null ? 13 : 7, end: 13),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  mainAxisAlignment: MainAxisAlignment.center,
                  spacing: 6,
                  children: [
                    ?leading,
                    Flexible(
                      child: Text(
                        label,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.labelLarge?.copyWith(
                          color: on ? scheme.primary : scheme.onSurface,
                          fontWeight: on ? FontWeight.w600 : null,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// The steps of a task: those done, the one it is at, those to come.
class HiveSteps extends StatelessWidget {
  const HiveSteps(this.task, {super.key});

  final RoomTask task;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context), tint = HiveTint.of(context), colors = DshColors.of(context);
    if (task.steps.isEmpty) return const SizedBox.shrink();
    final working = task.state == RoomTaskState.doing;
    return Wrap(
      spacing: 6,
      runSpacing: 6,
      children: [
        for (final (index, step) in task.steps.indexed)
          AnimatedContainer(
            duration: AppMotion.of(context, AppMotion.standard),
            curve: AppMotion.std,
            padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 2),
            decoration: ShapeDecoration(
              color: working && index == task.step
                  ? tint.honey
                  : index < task.step
                  ? tint.ghost.withValues(alpha: 0)
                  : tint.ghost.withValues(alpha: 0.13),
              shape: StadiumBorder(
                side: index < task.step
                    ? BorderSide(color: tint.ghost.withValues(alpha: 0.2), width: 0.5)
                    : BorderSide.none,
              ),
            ),
            child: Text(
              step,
              style: theme.textTheme.labelMedium?.copyWith(
                color: working && index == task.step
                    ? (tint.dark ? const Color(0xFF2A1E05) : Colors.white)
                    : index < task.step
                    ? colors.textTertiary
                    : theme.colorScheme.onSurfaceVariant,
              ),
            ),
          ),
      ],
    );
  }
}

/// Who sits in [room], as marks.
List<({String agent, String name})> roomMarks(HiveRoom room) => [
  for (final seat in room.view.seats.values) (agent: seat.agent, name: hiveSeatName(seat)),
];

/// The line that matters in [room] now, and whether it is the person's to act on.
(String, bool) roomStatus(L10n l10n, HiveRoom room, HiveModel model, int now) {
  final view = room.view, tasks = view.tasks.values;
  if (room.question case final task?) return (l10n.hiveWaitsOn(task.title), true);
  if (model.heldUp(room).firstOrNull case final cell?) return (l10n.roomHeldUp(cell.name), true);
  if (view.paused) return (l10n.hiveStopped, false);
  if (model.stuck(room, now) case final task?) return (l10n.hiveStuck(task.title), true);
  final doing = tasks.where((task) => task.state == RoomTaskState.doing).toList()
    ..sort((a, b) => b.progress.compareTo(a.progress));
  String name(String? seat) => switch (view.seats[seat]) {
    final seat? => hiveSeatName(seat),
    null => '',
  };
  for (final task in doing) {
    if (model.cells[room.cells[task.who]]?.still case final since? when hiveStillMinutes(since, now) >= 4) {
      return (l10n.hiveStillWho(name(task.who), hiveStillMinutes(since, now)), true);
    }
  }
  if (view.each && doing.isNotEmpty) return (l10n.hiveThinking(doing.map((task) => name(task.who)).join('、')), false);
  if (doing.firstOrNull case final task?) return (l10n.hiveDoing(name(task.who), task.title), false);
  if (tasks.isNotEmpty) return (room.done == tasks.length ? l10n.hiveAllDone : l10n.hiveNobodyYet, false);
  final first = view.seats.keys.firstOrNull;
  if (model.cells[room.cells[first]]?.busy ?? false) return (l10n.hiveNoTasks(name(first)), false);
  return (headlineOf(view.records.reversed.map((record) => record.say).nonNulls.firstOrNull ?? ''), false);
}

/// Runs [ask] on a Host; false after telling the person why it did not work.
Future<bool> hiveTry(BuildContext context, Future<void> Function() ask) async {
  final messenger = ScaffoldMessenger.maybeOf(context), l10n = context.l10n;
  try {
    await ask();
    return true;
  } on DshException catch (error) {
    messenger?.showSnackBar(SnackBar(content: Text(l10n.roomFailed(error.message))));
    return false;
  }
}

/// What the hive's pages stand on: the person's wallpaper, as the chat does. A computer's
/// window draws it once behind all its pages.
class HiveBackdrop extends StatelessWidget {
  const HiveBackdrop({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) => isDesktop ? child : WallpaperBackdrop(child: child);
}
