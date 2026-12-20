// A room: its tasks pinned on top, and under them everybody who works on them talking,
// the person among them. What waits for the person sits right above the line they write
// on, with its answers as keys.
//
// ```
//   ‹  登录重构                 ✳ ◎ 🐋
//      3 个 Agent 和你
//   ╭ 看板                5 件做完 2 件 ╮
//   │ ▬▬▬▬▬ ▬▬▬▬▬ ▬▬▬    ▬▬             │     (room_board.dart)
//   │ ✓ 找出重复提交      40 分钟前  ◎  │
//   ╰ ◔ 补登录测试              3/5  ◎  ╯
//      ◎ Codex  书房电脑
//        ╭ 找到了：连点两次会发出两个请求 ╮
//        ╰ 看原文 · 174 字 ﹀              ╯
//             ✳ Claude 认领了「给提交按钮上锁」
//   [大家] [✳ Claude] [◎ Codex] [🐋 DSH]
//   ( 对大家说…                       ) (↑)
// ```

import 'dart:async';

import 'package:dsh_client/dsh_client.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../desktop/clipboard_attachments.dart';
import '../../desktop/platform.dart';
import '../../desktop/ui/file_drop_overlay.dart';
import '../../feel/feel.dart';
import '../../l10n/l10n.dart';
import '../../state/hive_state.dart';
import '../chat/empty_actions.dart' show quietCardRim;
import '../chat/render/markdown_body.dart';
import '../common/empty_view.dart';
import '../common/expand_reveal.dart';
import '../shell/page_frame.dart';
import '../theme/app_icons.dart';
import '../theme/theme.dart';
import '../common/app_sheet.dart';
import '../common/pressable.dart';
import 'hive_ask.dart';
import '../../state/attachments.dart';
import 'hive_bits.dart';
import 'hive_files.dart';
import 'hive_front.dart';
import 'hive_map.dart' show HiveTint;
import 'hive_mode_badge.dart';
import 'hive_page.dart' show HivePage, hiveClockProvider;
import 'hive_panel.dart' show openHiveSession;
import 'room_actions.dart';
import 'room_dock.dart';
import 'room_live.dart' show roomSpan;
import 'room_made.dart';
import 'room_side.dart';
import 'hive_recipient.dart';
import 'room_board.dart';

class RoomPage extends ConsumerStatefulWidget {
  const RoomPage({super.key, required this.room});

  final String room;

  static Route<void> route(String room) => MaterialPageRoute<void>(
    builder: (_) => HiveInFront(
      room: room,
      child: RoomPage(room: room),
    ),
  );

  @override
  ConsumerState<RoomPage> createState() => _RoomPageState();
}

class _RoomPageState extends ConsumerState<RoomPage> {
  late final Timer _clock;
  final _line = FocusNode();
  final _draft = TextEditingController();
  final _composer = GlobalKey();
  final _side = GlobalKey<RoomSideSheetState>();
  final _dial = GlobalKey();

  /// Pictures and files that go with the next words.
  final _files = <DraftAttachment>[];

  /// Whom the next words are for: a seat; null: everybody.
  String? _to;

  /// What was said before the page opened does not move in.
  final _old = <String>{};
  bool _opened = false;

  @override
  void initState() {
    super.initState();
    _clock = Timer.periodic(const Duration(seconds: 10), (_) => setState(() {}));
  }

  @override
  void dispose() {
    _clock.cancel();
    _line.dispose();
    _draft.dispose();
    super.dispose();
  }

  void _addHiveAttachments(HiveAttachmentLimits limits, List<DraftAttachment> picked, {String? problem}) {
    final (:ok, problem: said) = admitHiveDrafts(limits, _files, picked, problem: problem);
    if (ok.isNotEmpty) {
      Feel.tick();
      setState(() => _files.addAll(ok));
    }
    if (said != null) {
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(content: Text(said)));
    }
  }

  Future<bool> _pasteDesktop(HiveAttachmentLimits limits) async {
    final roomId = widget.room;
    final big = appL10n.hiveFilesTooBig(hiveFileSize(limits.maxFileBytes));
    final picked = await readDesktopClipboardAttachments(
      ref.read(desktopClipboardProvider),
      limit: limits.maxFiles - _files.length,
      heldBytes: totalAttachmentBytes(_files),
      maxFile: limits.maxFileBytes,
      maxImage: limits.maxFileBytes,
      maxTotal: limits.maxMessageBytes,
      maxCount: limits.maxFiles,
      countLimitMessage: appL10n.hiveFilesTooMany(limits.maxFiles),
      imageLimitMessage: big,
      fileLimitMessage: big,
      totalLimitMessage: big,
    );
    if (picked == null) return false;
    if (!mounted || widget.room != roomId) return true;
    _addHiveAttachments(limits, picked.attachments, problem: picked.problem);
    return true;
  }

  Future<void> _dropFiles(HiveAttachmentLimits limits, List<String> paths) async {
    if (paths.isEmpty) return;
    final roomId = widget.room;
    final big = appL10n.hiveFilesTooBig(hiveFileSize(limits.maxFileBytes));
    final picked = await readAttachmentFilePaths(
      paths,
      limit: limits.maxFiles - _files.length,
      heldBytes: totalAttachmentBytes(_files),
      maxFile: limits.maxFileBytes,
      maxImage: limits.maxFileBytes,
      maxTotal: limits.maxMessageBytes,
      maxCount: limits.maxFiles,
      countLimitMessage: appL10n.hiveFilesTooMany(limits.maxFiles),
      imageLimitMessage: big,
      fileLimitMessage: big,
      totalLimitMessage: big,
    );
    if (!mounted || widget.room != roomId) return;
    _addHiveAttachments(limits, picked.attachments, problem: picked.problem);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n,
        theme = Theme.of(context),
        model = ref.watch(hiveProvider),
        room = model.room(widget.room);
    final now = ref.read(hiveClockProvider)(), side = AppPage.sideFor(MediaQuery.sizeOf(context).width);
    if (room == null) {
      return AppPage.list(
        title: '',
        children: [EmptyView(title: l10n.agentSettingsUnavailable)],
      );
    }

    final view = room.view, watch = room.source.watch, limits = room.source.view.attachments;
    final events = model.events.where((event) => event.room == room.id && hiveEventListed(event)).toList();
    // That somebody took a task says nothing more once it is done: the line that it is done says both.
    final finished = {
      for (final event in events)
        if (event.kind == HiveEventKind.done) (event.from, event.task?.id),
    };
    events.removeWhere((event) => event.kind == HiveEventKind.claim && finished.contains((event.from, event.task?.id)));
    if (!_opened) {
      _opened = true;
      _old.addAll(events.map((event) => event.id));
    }
    final question = room.question, to = view.seats[_to], stuck = model.stuck(room, now);

    final wide = MediaQuery.sizeOf(context).width >= HivePage.wideMin;
    // What waits under the talk: work going on, what is held up, the line to write on.
    final foot = <Widget>[
      RoomDock(
        room: room,
        model: model,
        now: now,
        stuck: stuck,
        opens: !wide,
        onOpen: (cell) => _enter(model, room, cell),
      ),
      // Answered here; a Host that does not say what is asked still names who waits.
      HiveAsks(
        asks: hiveAsksOf(model, room: room.id),
        titled: false,
        padding: const EdgeInsets.fromLTRB(12, 0, 12, 8),
        onAnswer: (ask, {option, text}) => answerHiveAsk(model, ask, option: option, text: text),
        onAllowForRoom: (ask) => allowHiveAskForRoom(model, ask, room: room),
        onApproveAllOnce: (asks) => approveAllHiveAskViewsOnce(model, asks),
        onOpen: (ask) {
          if (model.cells[ask.cell] case final cell?) {
            _enter(model, room, cell);
          }
        },
      ),
      for (final cell in model.heldUp(room))
        if (cell.asks.isEmpty) _heldUp(context, model, cell),
      if (!room.over && room.away.isNotEmpty)
        Container(
          alignment: AlignmentDirectional.centerStart,
          padding: const EdgeInsets.fromLTRB(18, 2, 18, 8),
          child: Text(
            l10n.roomAway(room.away.map((seat) => hiveSeatName(seat)).join('、')),
            style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant),
          ),
        ),
      if (question != null && watch != null)
        _Question(key: ValueKey(question.rev), room: room, task: question, watch: watch),
      // One composer, as the chat has one: whom the words are for, the words, and sending them.
      if (watch != null)
        Padding(
          padding: EdgeInsets.fromLTRB(
            12,
            6,
            12,
            10 + (MediaQuery.viewInsetsOf(context).bottom > 0 ? 0 : MediaQuery.paddingOf(context).bottom),
          ),
          child: GlassSurface(
            tier: GlassTier.chrome,
            borderRadius: const BorderRadius.all(Radius.circular(AppShape.xl)),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                HiveFileTray(files: _files, onRemove: (file) => setState(() => _files.remove(file))),
                Padding(
                  padding: EdgeInsets.fromLTRB(limits == null ? 14 : 7, 7, 7, 7),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.end,
                    spacing: 8,
                    children: [
                      // Pictures and files, where this Host takes them.
                      if (limits != null)
                        Padding(
                          padding: const EdgeInsets.only(bottom: 2),
                          child: HiveAttachKey(
                            limits: limits,
                            held: _files,
                            onPicked: (picked) => setState(() => _files.addAll(picked)),
                          ),
                        ),
                      Expanded(
                        child: HiveInput(
                          key: _composer,
                          controller: _draft,
                          height: 40,
                          bare: true,
                          focusNode: _line,
                          sendEmpty: _files.isNotEmpty,
                          onDesktopPaste: isDesktop && limits != null ? () => _pasteDesktop(limits) : null,
                          hasDesktopClipboardAttachment: isDesktop && limits != null
                              ? () => ref.read(desktopClipboardProvider).hasAttachment()
                              : null,
                          hint: hiveSayTo(l10n, to == null ? l10n.hiveEverybody : hiveSeatName(to)),
                          onSend: (text) async {
                            final sentFiles = List.of(_files);
                            final sent = await hiveTry(
                              context,
                              () => watch.say(
                                room.id,
                                text.isEmpty ? l10n.hiveFilesOnly : text,
                                to: to?.id,
                                attachments: [
                                  for (final file in sentFiles)
                                    (
                                      name: file.name,
                                      mediaType: file.mediaType ?? 'application/octet-stream',
                                      bytes: file.bytes,
                                    ),
                                ],
                              ),
                            );
                            if (sent && mounted) setState(() => _files.removeWhere(sentFiles.contains));
                            return sent;
                          },
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
    ];

    return DesktopDropOverlay(
      enabled: watch != null && limits != null,
      onDrop: (paths) {
        if (limits != null) unawaited(_dropFiles(limits, paths));
      },
      child: AnnotatedRegion<SystemUiOverlayStyle>(
        value: dshSystemOverlay(theme.brightness),
        child: HiveBackdrop(
        // On a phone everything else about the room is at the side, a pull to the left away.
        child: RoomSideSheet(
          key: _side,
          keepOut: _dial,
          side: wide
              ? null
              : RoomSide(
                  room: room,
                  model: model,
                  now: now,
                  onEnter: (cell) {
                    _side.currentState?.close();
                    _enter(model, room, cell);
                  },
                  onSayTo: (seat) {
                    _side.currentState?.close();
                    setState(() => _to = seat);
                    _line.requestFocus();
                  },
                  onSeatRemoved: (seat) {
                    if (_to == seat && mounted) setState(() => _to = null);
                  },
                  onDeleted: () {
                    _side.currentState?.close();
                    if (mounted) Navigator.of(context).maybePop();
                  },
                ),
          child: Scaffold(
            backgroundColor: Colors.transparent,
            body: SafeArea(
              bottom: false,
              child: Padding(
                padding: EdgeInsets.symmetric(horizontal: wide ? 16 : side),
                child: Column(
                  children: [
                    _header(context, room, model),
                    if (wide)
                      Expanded(
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          spacing: 20,
                          children: [
                            Expanded(
                              child: Align(
                                alignment: Alignment.topCenter,
                                child: ConstrainedBox(
                                  constraints: const BoxConstraints(maxWidth: AppSpace.readingWidth + 40),
                                  child: Column(
                                    children: [
                                      Expanded(child: _talk(context, room, model, events, now)),
                                      ...foot,
                                    ],
                                  ),
                                ),
                              ),
                            ),
                            // The tasks beside the talk, all of them in view.
                            SizedBox(
                              width: 360,
                              child: SingleChildScrollView(
                                padding: const EdgeInsets.only(bottom: 16),
                                child: RoomBoard(room: room, model: model, now: now, most: double.infinity),
                              ),
                            ),
                          ],
                        ),
                      )
                    else ...[
                      Expanded(child: _talk(context, room, model, events, now)),
                      ...foot,
                    ],
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
      ),
    );
  }

  /// Into [cell]'s own conversation, laid over this room: the room stays as it is to come back to.
  void _enter(HiveModel model, HiveRoom room, HiveCell cell) {
    if (cell.isYou || model.devices.length <= cell.device || cell.device < 0) return;
    unawaited(openHiveSession(ref, Navigator.of(context), model, cell, from: room.view.title));
  }

  /// Who is in the room and what each is at. A tap goes to that one's conversation; the key at
  /// the end of a row makes the next words that one's.
  Future<void> _members(HiveModel model, HiveRoom room) async {
    final picked = await showAppSheet<({HiveCell? enter, String? sayTo, bool deleted})>(
      context,
      isScrollControlled: true,
      builder: (context) => Consumer(
        builder: (context, ref, _) {
          final l10n = context.l10n;
          final liveModel = ref.watch(hiveProvider);
          final liveRoom = liveModel.room(room.id) ?? room;
          final now = ref.read(hiveClockProvider)();
          return ConstrainedBox(
            constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * 0.76),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                SheetHeader(l10n.roomMembersTitle),
                Flexible(
                  child: ListView(
                    shrinkWrap: true,
                    padding: const EdgeInsets.only(bottom: 12),
                    children: [
                      for (final seat in liveRoom.view.seats.values)
                        if (liveModel.who(liveRoom.cells[seat.id]) case final cell?)
                          RoomMemberRow(
                            cell: cell,
                            name: hiveSeatName(seat),
                            place: liveRoom.places[seat.id],
                            now: now,
                            mode: hiveSeatEffectiveMode(liveRoom, seat, cell),
                            syntheticBypass: hiveSeatSyntheticBypass(liveRoom, cell),
                            onTap: cell.device < 0
                                ? null
                                : () => Navigator.of(context).pop((enter: cell, sayTo: null, deleted: false)),
                            onSayTo: liveRoom.source.watch == null
                                ? null
                                : () => Navigator.of(context).pop((enter: null, sayTo: seat.id, deleted: false)),
                            onModeTap: liveRoom.source.watch == null || cell.device < 0 || cell.isYou
                                ? null
                                : () => unawaited(
                                    showHiveSeatModeSheet(
                                      context,
                                      agentId: seat.agent,
                                      name: hiveSeatName(seat),
                                      currentMode: hiveSeatEffectiveMode(liveRoom, seat, cell),
                                      syntheticBypass: hiveSeatSyntheticBypass(liveRoom, cell),
                                      onApply: (next) => setHiveSeatMode(liveRoom, seat.id, next),
                                    ),
                                  ),
                            onManage: liveRoom.source.watch == null || cell.isYou
                                ? null
                                : () => unawaited(
                                    showHiveSeatActionsSheet(
                                      context,
                                      room: liveRoom,
                                      model: liveModel,
                                      seat: seat,
                                      cell: cell,
                                    ).then((removed) {
                                      if (removed && _to == seat.id && mounted) setState(() => _to = null);
                                    }),
                                  ),
                          ),
                      if (liveRoom.source.watch != null)
                        Padding(
                          padding: const EdgeInsets.fromLTRB(20, 12, 20, 4),
                          child: RoomDeleteButton(
                            key: const ValueKey('room-members-delete-button'),
                            label: l10n.roomDelete,
                            onTap: () => unawaited(
                              confirmDeleteHiveRoom(context, liveRoom).then((deleted) {
                                if (deleted && context.mounted) {
                                  Navigator.of(context).pop((enter: null, sayTo: null, deleted: true));
                                }
                              }),
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              ],
            ),
          );
        },
      ),
    );
    if (picked == null || !mounted) return;
    if (picked.deleted) {
      unawaited(Navigator.of(context).maybePop());
      return;
    }
    if (picked.enter case final cell?) return _enter(model, room, cell);
    setState(() => _to = picked.sayTo);
    _line.requestFocus();
  }

  Widget _header(BuildContext context, HiveRoom room, HiveModel model) {
    final l10n = context.l10n, theme = Theme.of(context), to = room.view.seats[_to];
    final wide = MediaQuery.sizeOf(context).width >= HivePage.wideMin;
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 6, 16, 10),
      child: Row(
        spacing: 8,
        children: [
          GlassIconButton(
            icon: AppIcons.back,
            tooltip: l10n.commonBack,
            onPressed: () => Navigator.of(context).maybePop(),
          ),
          // The same glass pill the chat's title has, as wide as its words and no wider than the room.
          Expanded(
            child: Align(
              alignment: AlignmentDirectional.centerStart,
              child: GlassSurface(
                tier: GlassTier.chrome,
                stadium: true,
                // The same as the pull to the left, for who does not pull.
                onTap: wide ? null : () => _side.currentState?.open(),
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(16, 5, 16, 6),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Semantics(
                        header: true,
                        namesRoute: true,
                        child: Text(
                          room.view.title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w600),
                        ),
                      ),
                      Text(
                        [
                          l10n.roomMembers(room.view.seats.length),
                          {
                            ...room.places.values.nonNulls,
                            if (room.places.values.nonNulls.isEmpty) room.source.name,
                          }.join('、'),
                        ].join(' · '),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
          // Everybody in the room. A tap shows who is at what; held, it is the dial that picks
          // whom the next words are for (hive_recipient.dart).
          HiveDial(
            key: _dial,
            semanticLabel: l10n.hiveRecipientKey(to == null ? l10n.hiveEverybody : hiveSeatName(to)),
            options: [
              (id: null, agent: '', name: l10n.hiveEverybody),
              for (final seat in room.view.seats.values) (id: seat.id, agent: seat.agent, name: hiveSeatName(seat)),
            ],
            selected: to?.id,
            onChanged: (id) {
              setState(() => _to = id);
              _line.requestFocus();
            },
            onTap: () => unawaited(_members(model, room)),
            // More members than the dial has places for: the rest are in the same sheet.
            onMore: () => unawaited(_members(model, room)),
            moreLabel: l10n.commonMore,
            child: GlassSurface(
              tier: GlassTier.chrome,
              stadium: true,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(8, 8, 8, 8),
                // One picked: that one alone, ringed; else everybody.
                child: AnimatedSwitcher(
                  duration: AppMotion.of(context, AppMotion.standard),
                  switchInCurve: AppMotion.enter,
                  transitionBuilder: (child, animation) => ScaleTransition(
                    scale: Tween(begin: 0.7, end: 1.0).animate(animation),
                    child: FadeTransition(opacity: animation, child: child),
                  ),
                  child: to == null
                      ? HiveMarkStack(roomMarks(room), key: const ValueKey('all'), size: 27)
                      : DecoratedBox(
                          key: ValueKey(to.id),
                          decoration: ShapeDecoration(
                            shape: CircleBorder(side: BorderSide(color: theme.colorScheme.primary, width: 1.5)),
                          ),
                          child: Padding(
                            padding: const EdgeInsets.all(3),
                            child: HiveMark(to.agent, name: to.label, size: 23),
                          ),
                        ),
                ),
              ),
            ),
          ),
          if (wide)
            GlassIconButton(
              key: const ValueKey('room-manage-button'),
              icon: AppIcons.more,
              tooltip: l10n.roomManage,
              onPressed: () => unawaited(_members(model, room)),
            ),
        ],
      ),
    );
  }

  Widget _talk(BuildContext context, HiveRoom room, HiveModel model, List<HiveEvent> events, int now) {
    // Words run out softly under the tasks instead of being cut.
    return ShaderMask(
      shaderCallback: (rect) => LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: const [Colors.transparent, Colors.black],
        stops: [0, (22 / rect.height).clamp(0.0, 1.0)],
      ).createShader(rect),
      blendMode: BlendMode.dstIn,
      child: ListView.builder(
        reverse: true,
        physics: AppMotion.scrollPhysics(context),
        padding: const EdgeInsets.fromLTRB(16, 20, 16, 8),
        itemCount: events.length,
        itemBuilder: (context, index) {
          final at = events.length - 1 - index, event = events[at], before = at == 0 ? null : events[at - 1];
          final goesOn =
              before != null &&
              before.kind == HiveEventKind.say &&
              before.from == event.from &&
              event.kind == HiveEventKind.say &&
              event.time - before.time < 3 * 60 * 1000;
          final row = event.kind == HiveEventKind.say
              ? _Words(
                  event: event,
                  model: model,
                  room: room,
                  goesOn: goesOn,
                  now: now,
                  quote: _quoted(events, at),
                  onOpen: (cell) => _enter(model, room, cell),
                )
              : _Happened(event: event, model: model, room: room);
          return _Arriving(
            key: ValueKey(event.id),
            fresh: _old.add(event.id),
            child: Padding(
              padding: EdgeInsets.only(top: goesOn ? 4 : 11),
              child: row,
            ),
          );
        },
      ),
    );
  }

  /// What the words at [at] answer.
  HiveEvent? _quoted(List<HiveEvent> events, int at) {
    final event = events[at];
    if (event.ask || event.about == null) return null;
    return events.take(at).where((each) => each.ask && each.about == event.about).lastOrNull;
  }

  /// It asks for a permission in its own conversation: that is where it is given.
  Widget _heldUp(BuildContext context, HiveModel model, HiveCell cell) {
    final l10n = context.l10n, theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 0, 12, 10),
      child: HivePane(
        solid: true,
        onTap: () => _enter(model, model.room(widget.room)!, cell),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(14, 11, 14, 11),
          child: Row(
            spacing: 9,
            children: [
              HiveMark.of(cell),
              Expanded(
                child: Text(
                  l10n.roomHeldUp(cell.name),
                  style: theme.textTheme.bodyMedium?.copyWith(fontWeight: FontWeight.w600),
                ),
              ),
              Text(
                l10n.roomSee,
                style: theme.textTheme.labelLarge?.copyWith(
                  color: theme.colorScheme.primary,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Comes up from below when it is said while the page is open.
class _Arriving extends StatelessWidget {
  const _Arriving({super.key, required this.fresh, required this.child});

  final bool fresh;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    if (!fresh || AppMotion.reduced(context)) return child;
    return TweenAnimationBuilder<double>(
      tween: Tween(begin: 0, end: 1),
      duration: AppMotion.emphasized,
      curve: AppMotion.enter,
      builder: (context, value, child) => Opacity(
        opacity: value,
        child: Transform.translate(offset: Offset(0, 12 * (1 - value)), child: child),
      ),
      child: child,
    );
  }
}

/// Prefers the room seat's own name so unstarted seats show renames before opening a session.
String _roomCellName(HiveRoom room, HiveCell? cell) {
  if (cell == null) return '';
  final seatId = room.cells.entries.where((e) => e.key != roomYou && e.value == cell.id).firstOrNull?.key;
  final seat = seatId == null ? null : room.view.seats[seatId];
  return seat != null ? hiveSeatName(seat) : cell.name;
}

/// A task taken, finished or given back: one quiet line between what is said.
class _Happened extends StatelessWidget {
  const _Happened({required this.event, required this.model, required this.room});

  final HiveEvent event;
  final HiveModel model;
  final HiveRoom room;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n, theme = Theme.of(context), cell = model.who(event.from);
    final task = event.kind == HiveEventKind.done ? room.view.tasks[event.task?.id] ?? event.task : null;
    // Done, and how long it took from when it was taken.
    final took = task?.since == null ? 0 : event.time - task!.since!;
    final line = Row(
      mainAxisAlignment: MainAxisAlignment.center,
      spacing: 6,
      children: [
        HiveMark.of(cell, size: 18),
        Flexible(
          child: Text.rich(
            TextSpan(
              text: '${_roomCellName(room, cell)} ${hiveEventText(l10n, event)}',
              children: [
                if (took >= 60_000)
                  TextSpan(
                    text: ' · ${roomSpan(l10n, 0, took)}',
                    style: TextStyle(color: DshColors.of(context).textTertiary),
                  ),
                // How far that brought the room: 「1→2/5」.
                if (task != null && room.view.tasks.length > 1)
                  TextSpan(
                    text: () {
                      final by = room.view.tasks.values
                          .where((each) => each.state == RoomTaskState.done && each.time <= event.time)
                          .length;
                      return ' · ${by - 1}→$by/${room.view.tasks.length}';
                    }(),
                    style: AppType.tabular(TextStyle(color: HiveTint.of(context).honey)),
                  ),
              ],
            ),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant),
          ),
        ),
      ],
    );
    // A task that is done names what it made: the first few here, all of it at the side.
    if (task == null || task.made.isEmpty) return line;
    return Column(
      spacing: 7,
      children: [
        line,
        RoomMadeChips(room: room, task: task, most: 3, centred: true),
      ],
    );
  }
}

/// What somebody said: its point, and the whole of it at a tap.
class _Words extends StatefulWidget {
  const _Words({
    required this.event,
    required this.model,
    required this.room,
    required this.goesOn,
    required this.now,
    this.quote,
    this.onOpen,
  });

  final int now;

  /// Into the conversation of whoever said it.
  final ValueChanged<HiveCell>? onOpen;

  final HiveEvent event;
  final HiveModel model;
  final HiveRoom room;

  /// The same one went on speaking: who it is need not be said again.
  final bool goesOn;
  final HiveEvent? quote;

  @override
  State<_Words> createState() => _WordsState();
}

class _WordsState extends State<_Words> {
  static final _marked = RegExp(r'[\n`*_#\[|>]');
  bool _open = false;

  /// Short words are shown as they are.
  late final bool _long = widget.event.text.trim().length > widget.event.headline.length + 80;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n, theme = Theme.of(context), scheme = theme.colorScheme, tint = HiveTint.of(context);
    final event = widget.event, cell = widget.model.who(event.from), you = event.from == HiveCell.you;
    final faint = theme.textTheme.labelSmall?.copyWith(color: DshColors.of(context).textTertiary);
    // To the person goes without saying.
    final to = event.all || event.to.firstOrNull == HiveCell.you ? null : widget.model.who(event.to.firstOrNull);
    // Whom it is for leads the line, unless the words are more than a line of text.
    final plain = !_long && !event.text.trim().contains(_marked);
    // "@椴树" on a tint: a mark and a name alone would read as who says it, as the line over a bubble does.
    final marked = theme.textTheme.bodyMedium?.copyWith(
      color: scheme.primary,
      fontWeight: FontWeight.w600,
      height: 1.3,
    );
    final mention = DecoratedBox(
      decoration: ShapeDecoration(
        color: scheme.primary.withValues(alpha: tint.dark ? 0.2 : 0.1),
        shape: const RoundedSuperellipseBorder(borderRadius: BorderRadius.all(Radius.circular(7))),
      ),
      child: Padding(
        padding: const EdgeInsetsDirectional.fromSTEB(6, 2, 7, 2),
        // The sign first, as it is written; then who, by mark and by name.
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text('@', style: marked),
            const SizedBox(width: 3),
            HiveMark.of(to, size: 17),
            const SizedBox(width: 4),
            Text(_roomCellName(widget.room, to), style: marked),
          ],
        ),
      ),
    );
    final bubble = Material(
      color: you ? scheme.primary.withValues(alpha: 0.13) : Colors.white.withValues(alpha: tint.dark ? 0.08 : 0.64),
      shape: RoundedSuperellipseBorder(
        borderRadius: BorderRadius.only(
          topLeft: Radius.circular(you ? AppShape.lg : AppShape.xs),
          topRight: Radius.circular(you ? AppShape.xs : AppShape.lg),
          bottomLeft: const Radius.circular(AppShape.lg),
          bottomRight: const Radius.circular(AppShape.lg),
        ),
        side: you ? BorderSide.none : BorderSide(color: quietCardRim(theme), width: 0.5),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: _long ? () => setState(() => _open = !_open) : null,
        onLongPress: feelPress(() => unawaited(Clipboard.setData(ClipboardData(text: event.text)))),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(13, 8, 13, 9),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (widget.quote case final quote?)
                Padding(
                  padding: const EdgeInsets.only(bottom: 5),
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      border: Border(left: BorderSide(color: tint.ghost.withValues(alpha: 0.3), width: 2)),
                    ),
                    child: Padding(
                      padding: const EdgeInsets.only(left: 8),
                      child: Text(
                        '${widget.model.who(quote.from)?.name ?? ''}：${quote.headline}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.bodySmall?.copyWith(color: scheme.onSurfaceVariant),
                      ),
                    ),
                  ),
                ),
              if (to != null && !plain) Padding(padding: const EdgeInsets.only(bottom: 3), child: mention),
              if (_long) ...[
                if (!_open)
                  Text(event.headline, maxLines: 4, overflow: TextOverflow.ellipsis, style: theme.textTheme.bodyMedium),
                ExpandReveal(
                  open: _open,
                  child: MarkdownBody(text: event.text, selectable: false),
                ),
                const SizedBox(height: 3),
                Row(
                  mainAxisSize: MainAxisSize.min,
                  spacing: 4,
                  children: [
                    Text(_open ? l10n.roomLess : l10n.roomWhole(event.text.length), style: faint),
                    AnimatedRotation(
                      turns: _open ? 0.5 : 0,
                      duration: AppMotion.of(context, AppMotion.standard),
                      curve: AppMotion.std,
                      child: Icon(AppIcons.expand, size: 11, color: faint?.color),
                    ),
                  ],
                ),
              ] else if (plain && to != null)
                Text.rich(
                  TextSpan(
                    children: [
                      WidgetSpan(
                        alignment: PlaceholderAlignment.middle,
                        child: Padding(padding: const EdgeInsetsDirectional.only(end: 6), child: mention),
                      ),
                      TextSpan(text: event.text.trim()),
                    ],
                  ),
                  style: theme.textTheme.bodyMedium?.copyWith(height: 1.5),
                )
              else
                MarkdownBody(text: event.text, selectable: false),
            ],
          ),
        ),
      ),
    );
    // What came with the words: pictures to look at, files by name.
    final files =
        widget.room.view.records.where((record) => record.id == event.id).firstOrNull?.files ?? const <RoomFile>[];
    final said = files.isEmpty
        ? bubble
        : Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: you ? CrossAxisAlignment.end : CrossAxisAlignment.start,
            spacing: 6,
            children: [
              bubble,
              HiveSaidFiles(room: widget.room.id, files: files, watch: widget.room.source.watch),
            ],
          );
    if (you) {
      return Align(
        alignment: Alignment.centerRight,
        child: Padding(padding: const EdgeInsets.only(left: 40), child: said),
      );
    }
    // Who says it stands over the words, not beside them: the words have the width of the page.
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (!widget.goesOn)
          Padding(
            padding: const EdgeInsets.only(bottom: 5),
            child: Pressable(
              onTap: cell == null || widget.onOpen == null ? null : () => widget.onOpen!(cell),
              semanticLabel: cell == null ? null : context.l10n.hiveOpenChatOf(_roomCellName(widget.room, cell)),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                spacing: 7,
                children: [
                  HiveMark.of(cell, size: 22),
                  Flexible(
                    child: Text.rich(
                      TextSpan(
                        text: _roomCellName(widget.room, cell),
                        style: theme.textTheme.labelLarge?.copyWith(fontWeight: FontWeight.w600),
                        children: [
                          // Where it is, and when this was said.
                          TextSpan(
                            text:
                                '  ${[if (cell != null) ?widget.model.placeOf(cell), hiveAgo(context.l10n, event.time, widget.now)].join(' · ')}',
                            style: faint,
                          ),
                        ],
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ],
              ),
            ),
          ),
        Padding(padding: const EdgeInsets.only(right: 16), child: said),
      ],
    );
  }
}

/// A decision only the person can make, with its answers.
class _Question extends StatefulWidget {
  const _Question({super.key, required this.room, required this.task, required this.watch});

  final HiveRoom room;
  final RoomTask task;
  final HiveWatch watch;

  @override
  State<_Question> createState() => _QuestionState();
}

class _QuestionState extends State<_Question> {
  bool _other = false;

  Future<bool> _answer(String text) {
    Feel.press();
    return hiveTry(context, () => widget.watch.answer(widget.room.id, widget.task.id, text));
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n, theme = Theme.of(context), task = widget.task, seat = widget.room.view.seats[task.who];
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 0, 12, 10),
      child: HivePane(
        solid: true,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(14, 12, 14, 13),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: 10,
            children: [
              Row(
                spacing: 9,
                children: [
                  if (seat != null) HiveMark(seat.agent, name: seat.label),
                  Expanded(
                    child: Text(
                      task.question ?? task.title,
                      style: theme.textTheme.bodyMedium?.copyWith(fontWeight: FontWeight.w600),
                    ),
                  ),
                ],
              ),
              if (task.options.isEmpty || _other)
                HiveInput(hint: l10n.roomOther, onSend: _answer)
              else
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    for (final option in task.options)
                      HiveKey(label: option, on: true, height: 36, onTap: () => unawaited(_answer(option))),
                    HiveKey(label: l10n.roomOther, height: 36, onTap: () => setState(() => _other = true)),
                  ],
                ),
            ],
          ),
        ),
      ),
    );
  }
}
