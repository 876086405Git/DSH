// The hive: every device and agent on one honeycomb, the last hour to play back, the
// rooms they work in, and what was last said. The map shows it happen, the cards say
// how far things are, the list is for reading.
//
// ```
//   ‹            蜂巢               ＋
//        2 台设备 · 5 个 Agent · 3 个在忙
//        ⬡⬡ ⬡───⬡⬡                      (hive_map.dart)
//   ▁▃▂▅▁▁▂▃▂▁▅▂▁▁▃▂▁  最近 1 小时
//   ╭ 登录重构   ✳◎🐋 ╮ ╭ 发版检查  🐋◎ ╮
//   │ ▬▬▬▬ ▬▬▬▬ ▬▬    │ │ ▬▬▬▬ ▬▬▬      │
//   ╰ Codex 在补测试  ╯ ╰ 等你：选密钥  ╯
//   ◎ › ✳  锁放在 submit 里吗？      刚刚
//   🐋     做完了「改接口超时」     2 分钟前
// ```

import 'dart:async';

import 'package:dsh_client/dsh_client.dart' show headlineOf;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../desktop/platform.dart' show isDesktop;
import '../../feel/feel.dart';
import '../../l10n/l10n.dart';
import '../../state/hive_state.dart';
import '../../state/hosts_state.dart' show HostRef;
import '../chat/empty_actions.dart' show quietCardRim;
import '../common/empty_view.dart';
import '../shell/page_frame.dart';
import '../theme/app_icons.dart';
import '../theme/theme.dart';
import 'hive_bits.dart';
import 'hive_doing.dart';
import 'hive_front.dart';
import 'hive_map.dart';
import 'hive_ask.dart';
import 'hive_panel.dart';
import 'hive_timeline.dart';
import 'new_room_sheet.dart';
import 'room_actions.dart';
import 'room_live.dart';
import 'room_page.dart';

/// The present; a test sets it.
final hiveClockProvider = Provider<int Function()>(
  (ref) =>
      () => DateTime.now().millisecondsSinceEpoch,
);

class HivePage extends ConsumerStatefulWidget {
  const HivePage({super.key});

  static Route<void> route() => MaterialPageRoute<void>(builder: (_) => const HiveInFront(child: HivePage()));

  /// From here on the rooms, the map and what was said stand side by side.
  static const wideMin = 960.0;

  @override
  ConsumerState<HivePage> createState() => _HivePageState();
}

class _HivePageState extends ConsumerState<HivePage> {
  static const _span = 3600 * 1000;

  /// The moment shown while the past is played; null: now.
  int? _head;
  bool _held = false;
  Timer? _play;
  late final Timer _clock;
  String? _picked;
  HostRef? _device;

  int get _now => ref.read(hiveClockProvider)();

  @override
  void initState() {
    super.initState();
    // 「刚刚」 does not stay so.
    _clock = Timer.periodic(const Duration(seconds: 5), (_) {
      if (_head == null) setState(() {});
    });
  }

  @override
  void dispose() {
    _play?.cancel();
    _clock.cancel();
    super.dispose();
  }

  void _seek(double part) {
    _held = true;
    final now = _now;
    setState(() => _head = part > 0.985 ? null : now - ((1 - part) * _span).round());
  }

  /// Let go: from there it plays on, a hundred times as fast, up to now.
  void _release() {
    _held = false;
    _play?.cancel();
    if (_head == null) return;
    const beat = Duration(milliseconds: 100);
    _play = Timer.periodic(beat, (timer) {
      if (_held) return;
      final next = _head! + beat.inMilliseconds * 100;
      if (next >= _now) timer.cancel();
      setState(() => _head = next >= _now ? null : next);
    });
  }

  void _live() {
    _play?.cancel();
    setState(() => _head = null);
  }

  void _open(String room) => unawaited(Navigator.of(context).push(RoomPage.route(room)));

  /// Into the conversation of the one that asks.
  void _enter(HiveAskView ask) {
    final model = ref.read(hiveProvider), cell = model.cells[ask.cell];
    if (cell != null) unawaited(openHiveSession(ref, Navigator.of(context), model, cell, from: context.l10n.hiveTitle));
  }

  Future<void> _newRoom() async {
    final room = await showNewRoomSheet(context);
    if (room != null && mounted) _open(room);
  }

  void _pick({String? cell, HostRef? device}) {
    // The cell in hand, tapped again: into its conversation.
    if (cell != null && cell == _picked) {
      final model = ref.read(hiveProvider), picked = model.cells[cell];
      if (picked != null &&
          !picked.isYou &&
          model.devices[picked.device].direct &&
          model.devices[picked.device].watch != null) {
        unawaited(openHiveSession(ref, Navigator.of(context), model, picked, from: context.l10n.hiveTitle));
        return;
      }
      // Nothing to enter (the person, a device out of reach): put down again.
      cell = null;
    }
    if (cell != null || device != null) Feel.tick();
    setState(() {
      _picked = cell;
      _device = device;
    });
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n, theme = Theme.of(context), now = _now, head = _head;
    final live = ref.watch(hiveProvider), model = head == null ? live : HiveModel.of(live.devices, until: head);
    final height = (MediaQuery.sizeOf(context).height * 0.38).clamp(270.0, 360.0);
    // That a task was taken says nothing more once it is done.
    final finished = {
      for (final event in model.events)
        if (event.kind == HiveEventKind.done) (event.from, event.room, event.task?.id),
    };
    final listed = model.events.reversed
        .where(hiveEventListed)
        .where(
          (event) => event.kind != HiveEventKind.claim || !finished.contains((event.from, event.room, event.task?.id)),
        )
        .take(24)
        .toList();
    // Whoever is at work, or waits for the person: a line each under the map.
    final atWork = <HiveLiveOf>[
      for (final cell in model.cells.values)
        if (!cell.isYou && (cell.busy || cell.waiting))
          (cell: cell, task: cell.task, where: model.devices.length > 1 ? model.devices[cell.device].name : null),
    ];
    final picked = model.cells.containsKey(_picked) ? _picked : null;
    final index = model.devices.indexWhere((source) => source.host == _device);
    final device = index < 0 ? null : index;
    if (device == null) _device = null;
    if (MediaQuery.sizeOf(context).width >= HivePage.wideMin) {
      return _wide(context, live, model, listed, picked, device, now, head);
    }

    return Stack(
      children: [
        AppPage(
          title: l10n.hiveTitle,
          showLargeTitle: false,
          actions: [
            if (live.agents > 0)
              GlassIconButton(icon: AppIcons.add, tooltip: l10n.hiveNewRoom, onPressed: () => unawaited(_newRoom())),
          ],
          slivers: [
            SliverToBoxAdapter(
              child: Text(
                model.busy > 0
                    ? l10n.hiveCounts(model.devices.length, model.agents, model.busy)
                    : l10n.hiveCountsQuiet(model.devices.length, model.agents),
                textAlign: TextAlign.center,
                style: AppType.tabular(theme.textTheme.bodySmall!.copyWith(color: theme.colorScheme.onSurfaceVariant)),
              ),
            ),
            // What stands still until the person decides comes before everything else.
            SliverToBoxAdapter(
              child: HiveAsks(
                asks: head == null ? hiveAsksOf(live) : const [],
                padding: const EdgeInsets.fromLTRB(16, 16, 16, 4),
                onAnswer: (ask, {option, text}) => answerHiveAsk(live, ask, option: option, text: text),
                onAllowForRoom: (ask) => allowHiveAskForRoom(live, ask),
                onApproveAllOnce: (asks) => approveAllHiveAskViewsOnce(live, asks),
                onOpen: _enter,
              ),
            ),
            SliverToBoxAdapter(
              child: HiveMap(
                model: model,
                height: height,
                picked: picked,
                onPick: (cell) => _pick(cell: cell),
                onPickDevice: (index) => _pick(device: device == index ? null : model.devices[index].host),
              ),
            ),
            if (live.events.isNotEmpty)
              SliverToBoxAdapter(
                child: Padding(
                  // The hour belongs to the map: dragging along it shows the map as it was.
                  padding: const EdgeInsets.fromLTRB(16, 2, 16, 0),
                  child: HiveTimeline(
                    times: [for (final event in live.events) event.time],
                    now: now,
                    head: head,
                    span: _span,
                    onSeek: _seek,
                    onRelease: _release,
                    onLive: _live,
                  ),
                ),
              ),
            if (atWork.isNotEmpty) ...[
              SliverToBoxAdapter(child: _Label(l10n.hiveNowTitle, atWork.length)),
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  child: HiveLive(
                    who: atWork,
                    now: now,
                    top: 0,
                    onOpen: (cell) => _pick(cell: cell.id),
                  ),
                ),
              ),
            ],
            if (model.rooms.isNotEmpty) ...[
              SliverToBoxAdapter(child: _Label(l10n.desktopHiveRooms, model.rooms.length)),
              SliverToBoxAdapter(
                child: SizedBox(
                  height: 132 + MediaQuery.textScalerOf(context).scale(46).clamp(46.0, 62.0),
                  // Rooms side by side, each wide enough to say who is at what; one alone has the page.
                  child: LayoutBuilder(
                    builder: (context, box) => ListView.separated(
                      scrollDirection: Axis.horizontal,
                      padding: const EdgeInsets.symmetric(horizontal: 16),
                      physics: AppMotion.scrollPhysics(context),
                      itemCount: model.rooms.length,
                      separatorBuilder: (_, _) => const SizedBox(width: 10),
                      itemBuilder: (context, index) {
                        final room = model.rooms[index];
                        return SizedBox(
                          width: model.rooms.length == 1
                              ? box.maxWidth - 32
                              : (box.maxWidth * 0.74).clamp(240.0, 320.0),
                          child: _RoomCard(
                            key: ValueKey(room.id),
                            room: room,
                            model: model,
                            now: _now,
                            onTap: () => _open(room.id),
                          ),
                        );
                      },
                    ),
                  ),
                ),
              ),
            ],
            if (listed.isEmpty && model.rooms.isEmpty)
              SliverToBoxAdapter(
                child: live.agents == 0
                    ? EmptyView(compact: true, title: l10n.hiveNoAgents, message: l10n.hiveNoAgentsText)
                    : EmptyView(
                        compact: true,
                        title: l10n.hiveEmptyTitle,
                        message: l10n.hiveEmptyText,
                        actionLabel: l10n.hiveNewRoom,
                        onAction: () => unawaited(_newRoom()),
                      ),
              )
            else if (listed.isNotEmpty) ...[
              SliverToBoxAdapter(child: _Label(l10n.desktopHiveActivity)),
              SliverPadding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
                sliver: SliverList.builder(
                  itemCount: listed.length,
                  itemBuilder: (context, index) {
                    final event = listed[index];
                    return _EventRow(
                      key: ValueKey(event.id),
                      event: event,
                      model: model,
                      now: now,
                      // With several rooms, which one it happened in.
                      room: model.rooms.length > 1 ? model.room(event.room)?.view.title : null,
                      fresh: head == null && now - event.time < 2000,
                      onTap: () => event.room == null ? _pick(cell: event.from) : _open(event.room!),
                    );
                  },
                ),
              ),
            ],
            if (picked != null || device != null) const SliverToBoxAdapter(child: SizedBox(height: 260)),
          ],
        ),
        HivePanel(model: model, cell: picked, device: device, now: now, onClose: _pick),
      ],
    );
  }

  /// A wide window: the rooms on the left, the map and the hour under it in the middle,
  /// what was said on the right, all at once.
  Widget _wide(
    BuildContext context,
    HiveModel live,
    HiveModel model,
    List<HiveEvent> listed,
    String? picked,
    int? device,
    int now,
    int? head,
  ) {
    final l10n = context.l10n, theme = Theme.of(context), colors = DshColors.of(context);
    final width = MediaQuery.sizeOf(context).width;
    Widget label(String text, [int? count]) => SizedBox(
      height: 28,
      child: Row(
        children: [
          Expanded(
            child: Text(text, style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w600)),
          ),
          if (count != null && count > 0)
            Text('$count', style: AppType.tabular(theme.textTheme.labelMedium!.copyWith(color: colors.textTertiary))),
        ],
      ),
    );
    final newRoom = live.agents == 0 ? null : _NewRoomRow(onTap: () => unawaited(_newRoom()));
    final rooms = model.rooms.isEmpty
        ? Column(
            children: [
              EmptyView(
                compact: true,
                title: live.agents == 0 ? l10n.hiveNoAgents : l10n.hiveEmptyTitle,
                message: live.agents == 0 ? l10n.hiveNoAgentsText : l10n.hiveEmptyText,
              ),
              ?newRoom,
            ],
          )
        : ListView(
            padding: const EdgeInsets.only(bottom: 16),
            children: [
              for (final room in model.rooms)
                Padding(
                  padding: const EdgeInsets.only(bottom: 10),
                  child: _RoomCardWide(
                    key: ValueKey(room.id),
                    room: room,
                    model: model,
                    now: now,
                    onTap: () => _open(room.id),
                  ),
                ),
              ?newRoom,
            ],
          );
    final said = ListView.builder(
      padding: const EdgeInsets.only(bottom: 16),
      itemCount: listed.length,
      itemBuilder: (context, index) {
        final event = listed[index];
        return _EventRow(
          key: ValueKey(event.id),
          event: event,
          model: model,
          now: now,
          fresh: head == null && now - event.time < 2000,
          onTap: () => event.room == null ? _pick(cell: event.from) : _open(event.room!),
        );
      },
    );
    return HiveBackdrop(
      child: Scaffold(
        backgroundColor: Colors.transparent,
        // Past this the three columns stop growing apart and stand together in the middle.
        body: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 1760),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(28, 18, 28, 0),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                spacing: 28,
                children: [
                  SizedBox(
                    width: (width * 0.22).clamp(256.0, 340.0),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Semantics(
                          header: true,
                          child: Text(
                            l10n.hiveTitle,
                            style: theme.textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w600),
                          ),
                        ),
                        Text(
                          model.busy > 0
                              ? l10n.hiveCounts(model.devices.length, model.agents, model.busy)
                              : l10n.hiveCountsQuiet(model.devices.length, model.agents),
                          style: AppType.tabular(
                            theme.textTheme.bodySmall!.copyWith(color: theme.colorScheme.onSurfaceVariant),
                          ),
                        ),
                        const SizedBox(height: 22),
                        ConstrainedBox(
                          constraints: const BoxConstraints(maxHeight: 360),
                          child: SingleChildScrollView(
                            child: HiveAsks(
                              asks: head == null ? hiveAsksOf(live) : const [],
                              shown: 1,
                              padding: const EdgeInsets.only(bottom: 18),
                              onAnswer: (ask, {option, text}) => answerHiveAsk(live, ask, option: option, text: text),
                              onAllowForRoom: (ask) => allowHiveAskForRoom(live, ask),
                              onApproveAllOnce: (asks) => approveAllHiveAskViewsOnce(live, asks),
                              onOpen: _enter,
                            ),
                          ),
                        ),
                        label(l10n.desktopHiveRooms, model.rooms.length),
                        const SizedBox(height: 8),
                        Expanded(child: rooms),
                      ],
                    ),
                  ),
                  Expanded(
                    child: LayoutBuilder(
                      builder: (context, box) => MediaQuery(
                        // The panel over the map keeps to this column.
                        data: MediaQuery.of(context).copyWith(size: box.biggest),
                        child: Stack(
                          children: [
                            Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                Expanded(
                                  child: LayoutBuilder(
                                    builder: (context, map) => HiveMap(
                                      model: model,
                                      height: map.maxHeight,
                                      roomy: true,
                                      picked: picked,
                                      onPick: (cell) => _pick(cell: cell),
                                      onPickDevice: (index) =>
                                          _pick(device: device == index ? null : model.devices[index].host),
                                    ),
                                  ),
                                ),
                                if (live.events.isNotEmpty)
                                  Padding(
                                    padding: const EdgeInsets.only(top: 8, bottom: 22),
                                    child: HiveTimeline(
                                      times: [for (final event in live.events) event.time],
                                      now: now,
                                      head: head,
                                      span: _span,
                                      onSeek: _seek,
                                      onRelease: _release,
                                      onLive: _live,
                                    ),
                                  ),
                              ],
                            ),
                            HivePanel(model: model, cell: picked, device: device, now: now, onClose: _pick),
                          ],
                        ),
                      ),
                    ),
                  ),
                  SizedBox(
                    width: (width * 0.24).clamp(280.0, 400.0),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        // On the rooms' line, under the page's title.
                        SizedBox(height: theme.textTheme.titleLarge!.fontSize! * 1.4 + 18 + 22),
                        label(l10n.desktopHiveActivity),
                        const SizedBox(height: 8),
                        Expanded(child: said),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// A head line over a part of the page, and how many there are of what it heads.
class _Label extends StatelessWidget {
  const _Label(this.text, [this.count]);

  final String text;
  final int? count;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 20, 20, 8),
      child: Row(
        spacing: 7,
        children: [
          Text(text, style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w600)),
          if (count case final count? when count > 0)
            Text(
              '$count',
              style: AppType.tabular(theme.textTheme.labelMedium!.copyWith(color: DshColors.of(context).textTertiary)),
            ),
        ],
      ),
    );
  }
}

/// A room at a glance: what it is about and when it last moved, how far its tasks are, what
/// each member is at, and the one line that matters now.
class _RoomCard extends StatelessWidget {
  const _RoomCard({super.key, required this.room, required this.model, required this.now, required this.onTap});

  final HiveRoom room;
  final HiveModel model;
  final int now;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n, theme = Theme.of(context), scheme = theme.colorScheme, colors = DshColors.of(context);
    final (status, mine) = roomStatus(l10n, room, model, now);
    final seats = room.view.seats.values.toList(), tasks = room.view.tasks.length;
    final faint = theme.textTheme.bodySmall?.copyWith(color: colors.textTertiary);
    final last = room.view.records.reversed.where((record) => record.say != null).firstOrNull;
    final speaker = last == null ? null : room.view.seats[last.by];
    final hasMenu = room.source.watch != null;
    final card = HivePane(
      onTap: onTap,
      label: '${room.view.title}，$status',
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 11, 14, 11),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              spacing: 8,
              children: [
                Expanded(
                  child: Text(
                    room.view.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w600),
                  ),
                ),
                Flexible(
                  flex: 0,
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 96),
                    child: Text(
                      hiveAgo(l10n, room.last, now),
                      maxLines: 1,
                      softWrap: false,
                      overflow: TextOverflow.fade,
                      style: AppType.tabular(faint!),
                    ),
                  ),
                ),
                if (hasMenu) const SizedBox(width: 32),
              ],
            ),
            const SizedBox(height: 7),
            if (tasks > 0)
              Row(
                spacing: 9,
                children: [
                  Expanded(child: HiveSegments(room.view)),
                  Text(
                    '${room.done}/$tasks',
                    style: AppType.tabular(theme.textTheme.labelMedium!.copyWith(color: scheme.onSurfaceVariant)),
                  ),
                ],
              ),
            const SizedBox(height: 8),
            // Who is in it, and what each is at this moment.
            for (final seat in seats.take(3))
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 2.5),
                child: Row(
                  spacing: 7,
                  children: [
                    HiveMark(seat.agent, name: seat.label, size: 17),
                    Text(hiveSeatName(seat), style: theme.textTheme.bodySmall?.copyWith(fontWeight: FontWeight.w600)),
                    Expanded(
                      child: switch (model.who(room.cells[seat.id])) {
                        final cell? => Text(
                          hiveNowText(l10n, cell, now) ?? hiveCellState(l10n, cell),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: cell.waiting
                              ? faint.copyWith(color: scheme.primary)
                              : cell.busy
                              ? faint.copyWith(color: scheme.onSurfaceVariant)
                              : faint,
                        ),
                        null => const SizedBox.shrink(),
                      },
                    ),
                  ],
                ),
              ),
            const Spacer(),
            // What waits for the person, else the last thing said.
            if (mine || last == null)
              Text(
                seats.length > 3 && !mine ? '+${seats.length - 3}  $status' : status,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: mine ? scheme.primary : scheme.onSurfaceVariant,
                  fontWeight: mine ? FontWeight.w600 : null,
                ),
              )
            else
              Text.rich(
                TextSpan(
                  children: [
                    if (seats.length > 3) TextSpan(text: '+${seats.length - 3}  ', style: faint),
                    TextSpan(
                      text: speaker != null
                          ? '${hiveSeatName(speaker)}  '
                          : last.by == HiveCell.you
                          ? '${l10n.hiveYou}  '
                          : '',
                      style: const TextStyle(fontWeight: FontWeight.w600),
                    ),
                    TextSpan(text: headlineOf(last.say!)),
                  ],
                ),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.bodySmall?.copyWith(color: scheme.onSurfaceVariant),
              ),
          ],
        ),
      ),
    );
    if (!hasMenu) return card;
    return Stack(
      children: [
        card,
        Positioned(top: 1, right: 2, child: _RoomCardMenu(room: room)),
      ],
    );
  }
}

/// Who, to whom, what, when: one line. A new one opens from nothing.
class _EventRow extends StatelessWidget {
  const _EventRow({
    super.key,
    required this.event,
    required this.model,
    required this.now,
    required this.fresh,
    required this.onTap,
    this.room,
  });

  final HiveEvent event;
  final HiveModel model;
  final int now;

  /// The room it happened in, named where there is more than one.
  final String? room;
  final bool fresh;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n, theme = Theme.of(context), colors = DshColors.of(context);
    final to = event.kind == HiveEventKind.say && !event.all ? model.who(event.to.firstOrNull) : null;
    final row = InkWell(
      onTap: feelTap(onTap),
      borderRadius: AppShape.radiusSm,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 7),
        child: Row(
          children: [
            HiveMark.of(model.who(event.from), size: 19),
            if (to != null) ...[
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 3),
                child: Icon(AppIcons.disclosure, size: 11, color: colors.textTertiary),
              ),
              HiveMark.of(to, size: 19),
            ],
            const SizedBox(width: 9),
            Expanded(
              child: Text(
                hiveEventText(l10n, event),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.bodyMedium,
              ),
            ),
            const SizedBox(width: 10),
            if (room case final room?)
              ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 76),
                child: Text(
                  '$room · ',
                  maxLines: 1,
                  overflow: TextOverflow.fade,
                  softWrap: false,
                  style: theme.textTheme.labelSmall?.copyWith(color: colors.textTertiary),
                ),
              ),
            Text(
              hiveAgo(l10n, event.time, now),
              style: AppType.tabular(theme.textTheme.labelSmall!.copyWith(color: colors.textTertiary)),
            ),
          ],
        ),
      ),
    );
    if (!fresh || AppMotion.reduced(context)) return row;
    return TweenAnimationBuilder<double>(
      tween: Tween(begin: 0, end: 1),
      duration: AppMotion.emphasized,
      curve: AppMotion.enter,
      builder: (context, value, child) => ClipRect(
        child: Align(
          alignment: Alignment.bottomCenter,
          heightFactor: value,
          child: Opacity(opacity: value, child: child),
        ),
      ),
      child: row,
    );
  }
}

/// A room on a wide window: also who is in it and what each is doing, and the last
/// thing said.
class _RoomCardWide extends StatelessWidget {
  const _RoomCardWide({super.key, required this.room, required this.model, required this.now, required this.onTap});

  final HiveRoom room;
  final HiveModel model;
  final int now;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n, theme = Theme.of(context), scheme = theme.colorScheme, colors = DshColors.of(context);
    final (status, mine) = roomStatus(l10n, room, model, now);
    final seats = room.view.seats.values.toList();
    final last = room.view.records.reversed.where((record) => record.say != null).firstOrNull;
    final speaker = last == null ? null : room.view.seats[last.by];
    final quiet = theme.textTheme.bodySmall?.copyWith(color: colors.textTertiary);
    final hasMenu = room.source.watch != null;
    final card = HivePane(
      onTap: onTap,
      label: '${room.view.title}，$status',
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    room.view.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w600),
                  ),
                ),
                const SizedBox(width: 8),
                Flexible(
                  flex: 0,
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 96),
                    child: Text(
                      hiveAgo(l10n, room.last, now),
                      maxLines: 1,
                      softWrap: false,
                      overflow: TextOverflow.fade,
                      style: AppType.tabular(quiet!),
                    ),
                  ),
                ),
                if (hasMenu) const SizedBox(width: 28),
              ],
            ),
            const SizedBox(height: 9),
            HiveSegments(room.view),
            const SizedBox(height: 10),
            for (final seat in seats.take(4))
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 2.5),
                child: Row(
                  children: [
                    HiveMark(seat.agent, name: seat.label, size: 17),
                    const SizedBox(width: 8),
                    Text(hiveSeatName(seat), style: theme.textTheme.bodySmall),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        switch (model.cells[room.cells[seat.id]]) {
                          final cell? => hiveCellState(l10n, cell),
                          null => '',
                        },
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: quiet,
                      ),
                    ),
                  ],
                ),
              ),
            if (seats.length > 4) Text('+${seats.length - 4}', style: quiet),
            const SizedBox(height: 8),
            if (mine || last == null)
              Text(
                status,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: mine ? scheme.primary : scheme.onSurfaceVariant,
                  fontWeight: mine ? FontWeight.w600 : null,
                ),
              )
            else
              Text.rich(
                TextSpan(
                  children: [
                    if (speaker != null)
                      TextSpan(
                        text: '${hiveSeatName(speaker)}  ',
                        style: const TextStyle(fontWeight: FontWeight.w600),
                      )
                    else if (last.by == HiveCell.you)
                      TextSpan(
                        text: '${l10n.hiveYou}  ',
                        style: const TextStyle(fontWeight: FontWeight.w600),
                      ),
                    TextSpan(text: headlineOf(last.say!)),
                  ],
                ),
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.bodySmall?.copyWith(color: scheme.onSurfaceVariant),
              ),
          ],
        ),
      ),
    );
    if (!hasMenu) return card;
    return Stack(
      children: [
        card,
        Positioned(top: 3, right: 2, child: _RoomCardMenu(room: room)),
      ],
    );
  }
}

/// Compact overflow menu on Hive room cards so deleting a room never requires opening it first.
class _RoomCardMenu extends StatefulWidget {
  const _RoomCardMenu({required this.room});

  final HiveRoom room;

  @override
  State<_RoomCardMenu> createState() => _RoomCardMenuState();
}

class _RoomCardMenuState extends State<_RoomCardMenu> {
  final _menuKey = GlobalKey<PopupMenuButtonState<String>>();

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n, theme = Theme.of(context), colors = DshColors.of(context), tint = HiveTint.of(context);
    final target = isDesktop ? 36.0 : 44.0;
    return Semantics(
      button: true,
      label: l10n.commonMore,
      excludeSemantics: true,
      onTap: () => _menuKey.currentState?.showButtonMenu(),
      child: Material(
        type: MaterialType.transparency,
        shape: const CircleBorder(),
        clipBehavior: Clip.antiAlias,
        child: PopupMenuButton<String>(
          key: _menuKey,
          tooltip: l10n.commonMore,
          padding: EdgeInsets.zero,
          elevation: 3,
          shadowColor: Colors.black.withValues(alpha: tint.dark ? 0.42 : 0.14),
          position: PopupMenuPosition.under,
          offset: const Offset(0, 4),
          color: tint.solid,
          surfaceTintColor: Colors.transparent,
          constraints: const BoxConstraints(minWidth: 112),
          shape: RoundedRectangleBorder(
            borderRadius: AppShape.radiusMd,
            side: BorderSide(color: quietCardRim(theme), width: 0.5),
          ),
          onSelected: (value) {
            if (value == 'delete') unawaited(confirmDeleteHiveRoom(context, widget.room));
          },
          itemBuilder: (context) => [
            PopupMenuItem<String>(
              key: ValueKey('room-card-delete-${widget.room.id}'),
              value: 'delete',
              height: 38,
              padding: const EdgeInsets.symmetric(horizontal: 14),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                spacing: 8,
                children: [
                  Icon(AppIcons.delete, size: 16, color: colors.danger),
                  Text(
                    l10n.roomDelete,
                    style: theme.textTheme.bodyMedium?.copyWith(color: colors.danger, fontWeight: FontWeight.w500),
                  ),
                ],
              ),
            ),
          ],
          child: SizedBox.square(
            key: ValueKey('room-card-menu-${widget.room.id}'),
            dimension: target,
            child: Center(child: Icon(AppIcons.more, size: 16, color: colors.textTertiary)),
          ),
        ),
      ),
    );
  }
}

/// 「拉一个群」 at the foot of the rooms, quieter than a room.
class _NewRoomRow extends StatelessWidget {
  const _NewRoomRow({required this.onTap});

  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context), scheme = theme.colorScheme;
    final shape = RoundedSuperellipseBorder(
      borderRadius: AppShape.radiusLg,
      side: BorderSide(color: quietCardRim(theme), width: 0.5),
    );
    return Material(
      type: MaterialType.transparency,
      shape: shape,
      child: InkWell(
        onTap: feelTap(onTap),
        customBorder: shape,
        child: SizedBox(
          height: 44,
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            spacing: 8,
            children: [
              Icon(AppIcons.add, size: 17, color: scheme.primary),
              Text(context.l10n.hiveNewRoom, style: theme.textTheme.labelLarge?.copyWith(color: scheme.primary)),
            ],
          ),
        ),
      ),
    );
  }
}
