// What an agent waits for the person to decide, shown where the person is: on the hive
// page, in the room, in the agent's panel. A permission is given or refused with one tap;
// a question is answered with one of its choices or in the person's own words. Without
// this the work stands still unseen, in a conversation nobody has open.
//
// ```
//   等你决定                                                   2
//   ╭ ◉ Codex 等你允许                      登录重构 · 书房电脑 › ╮
//   │ 运行命令                                                  │
//   │ ▏flutter test test/auth                                   │
//   ╰                              拒绝   总是允许   ( 允许 )     ╯
// ```

import 'dart:async';

import 'package:dsh_client/dsh_client.dart' show HiveAsk;
import 'package:flutter/material.dart';

import '../../feel/feel.dart';
import '../../l10n/l10n.dart';
import '../../state/hive_state.dart';
import '../chat/widgets/approval_card.dart' show formatAllowAlwaysLabel;
import '../common/expand_reveal.dart';
import '../common/risk_notice.dart';
import '../theme/app_icons.dart';
import '../theme/theme.dart';
import 'hive_bits.dart';

typedef HiveAskOption = ({String id, String label, String kind});

/// One ask as a page shows it: who, where, what, and what can be answered.
@immutable
class HiveAskView {
  const HiveAskView({
    required this.id,
    required this.cell,
    required this.agent,
    required this.name,
    required this.where,
    required this.permission,
    required this.title,
    this.text,
    this.options = const [],
    this.free = false,
  });

  /// The request's id, unique with [cell].
  final String id;
  final String cell;
  final String agent;
  final String name;

  /// The room and the device it works on, as the person calls them.
  final String where;

  /// A permission; else a question.
  final bool permission;
  final String title;
  final String? text;
  final List<HiveAskOption> options;

  /// A question that also takes the person's own words.
  final bool free;
}

/// What waits for the person in [model], newest device first: all of it, or only what [room]'s
/// members or one [cell] ask.
List<HiveAskView> hiveAsksOf(HiveModel model, {String? room, String? cell}) => [
  for (final each in model.cells.values)
    if ((room == null || each.room == room) && (cell == null || each.id == cell))
      for (final ask in each.asks)
        HiveAskView(
          id: ask.id,
          cell: each.id,
          agent: each.agent,
          name: each.name,
          where: [?model.room(each.room)?.view.title, model.devices[each.device].name].join(' · '),
          permission: ask.kind == 'permission',
          title: ask.title,
          text: ask.text,
          options: ask.options,
          free: ask.free,
        ),
];

/// Sends an answer to the Host the asking agent is on.
Future<bool> answerHiveAsk(HiveModel model, HiveAskView ask, {String? option, String? text}) async {
  final cell = model.cells[ask.cell], watch = cell == null ? null : model.devices[cell.device].watch;
  final session = cell?.session;
  if (watch == null || session == null) return false;
  await watch.answerAsk(session, ask.id, option: option, text: text);
  return true;
}

/// Escalates the asking cell to bypass mode for its room (or standalone live session).
Future<bool> allowHiveAskForRoom(HiveModel model, HiveAskView ask, {HiveRoom? room}) async {
  final cell = model.cells[ask.cell];
  if (cell == null || cell.device < 0 || cell.device >= model.devices.length) return false;
  final source = model.devices[cell.device];
  final rawAsk = cell.asks.where((each) => each.id == ask.id).firstOrNull;
  if (rawAsk == null) return false;
  final targetRoom =
      room ?? model.room(cell.room) ?? model.rooms.where((r) => r.cells.containsValue(cell.id)).firstOrNull;
  await allowHiveCellForRoom(targetRoom, source, cell, rawAsk);
  return true;
}

/// Approves all pending permission asks in [asks] once (questions are skipped).
Future<bool> approveAllHiveAskViewsOnce(HiveModel model, List<HiveAskView> asks) async {
  final items = <({HiveSource source, HiveCell cell, HiveAsk ask})>[];
  for (final view in asks) {
    if (!view.permission) continue;
    final cell = model.cells[view.cell];
    if (cell == null || cell.device < 0 || cell.device >= model.devices.length) continue;
    final raw = cell.asks.where((each) => each.id == view.id).firstOrNull;
    if (raw == null) continue;
    items.add((source: model.devices[cell.device], cell: cell, ask: raw));
  }
  if (items.isEmpty) return false;
  await approveAllHiveAsksOnce(items);
  return true;
}

/// True when the Host took it.
typedef HiveAnswer = Future<bool> Function(HiveAskView ask, {String? option, String? text});

/// True when the room/session bypass escalation succeeded.
typedef HiveAllowForRoom = Future<bool> Function(HiveAskView ask);

/// True when batch `allow-once` for pending permission asks succeeded.
typedef HiveApproveAllOnce = Future<bool> Function(List<HiveAskView> permissionAsks);

/// Everything that waits for the person, the most recent first; nothing at all when
/// nothing waits. More than [shown] fold behind a toggle that opens/collapses them.
class HiveAsks extends StatefulWidget {
  const HiveAsks({
    super.key,
    required this.asks,
    required this.onAnswer,
    this.onAllowForRoom,
    this.onApproveAllOnce,
    this.onOpen,
    this.shown = 2,
    this.padding = EdgeInsets.zero,
    this.titled = true,
  });

  final List<HiveAskView> asks;
  final HiveAnswer onAnswer;

  /// One-tap bypass escalation for the asking member in its room.
  final HiveAllowForRoom? onAllowForRoom;

  /// Batch `allow-once` across all pending permission asks when >= 2 wait.
  final HiveApproveAllOnce? onApproveAllOnce;

  /// Into the conversation of the one that asks.
  final ValueChanged<HiveAskView>? onOpen;
  final int shown;
  final EdgeInsetsGeometry padding;

  /// With 「等你决定」 above; a place that says so itself goes without.
  final bool titled;

  @override
  State<HiveAsks> createState() => _HiveAsksState();
}

class _HiveAsksState extends State<HiveAsks> {
  bool _all = false;
  bool _approvingAll = false;

  Future<void> _approveAll(List<HiveAskView> permissionAsks) async {
    final batch = widget.onApproveAllOnce;
    if (_approvingAll || batch == null || permissionAsks.isEmpty) return;
    setState(() => _approvingAll = true);
    var ok = false;
    try {
      ok = await batch(permissionAsks);
    } catch (_) {}
    if (!mounted) return;
    setState(() => _approvingAll = false);
    if (ok) Feel.tap();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n, theme = Theme.of(context), asks = widget.asks;
    final permissionAsks = [
      for (final ask in asks)
        if (ask.permission) ask,
    ];
    final showBatch = widget.onApproveAllOnce != null && permissionAsks.length >= 2;
    final more = asks.length - widget.shown;
    final listed = _all || more <= 0 ? asks : asks.take(widget.shown).toList();
    return ExpandReveal(
      open: asks.isNotEmpty,
      child: Padding(
        padding: widget.padding,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (widget.titled || showBatch)
              Padding(
                padding: const EdgeInsets.fromLTRB(4, 0, 4, 8),
                child: Row(
                  spacing: 8,
                  children: [
                    if (widget.titled)
                      Expanded(
                        child: Row(
                          spacing: 6,
                          children: [
                            Flexible(
                              child: Text(
                                l10n.hiveAsksTitle,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: theme.textTheme.labelLarge?.copyWith(color: theme.colorScheme.primary),
                              ),
                            ),
                            if (asks.length > 1)
                              Text(
                                '${asks.length}',
                                style: AppType.tabular(
                                  theme.textTheme.labelMedium!.copyWith(color: DshColors.of(context).textTertiary),
                                ),
                              ),
                          ],
                        ),
                      )
                    else
                      const Spacer(),
                    if (showBatch)
                      FilledButton.tonal(
                        key: const ValueKey('hive-asks-approve-all'),
                        style: FilledButton.styleFrom(
                          minimumSize: const Size(0, 30),
                          visualDensity: VisualDensity.compact,
                          padding: const EdgeInsets.symmetric(horizontal: 11),
                          textStyle: theme.textTheme.labelMedium,
                        ),
                        onPressed: _approvingAll ? null : () => unawaited(_approveAll(permissionAsks)),
                        child: _approvingAll
                            ? SizedBox.square(
                                dimension: 13,
                                child: CircularProgressIndicator(
                                  strokeWidth: 1.8,
                                  color: theme.colorScheme.onSecondaryContainer,
                                ),
                              )
                            : Text(l10n.hiveAsksApproveAllOnce(permissionAsks.length)),
                      ),
                  ],
                ),
              ),
            for (final (index, ask) in listed.indexed)
              Padding(
                key: ValueKey('${ask.cell} ${ask.id}'),
                padding: EdgeInsets.only(top: index == 0 ? 0 : 8),
                child: HiveAskCard(
                  ask: ask,
                  onAnswer: widget.onAnswer,
                  onAllowForRoom: ask.permission ? widget.onAllowForRoom : null,
                  onOpen: widget.onOpen == null ? null : () => widget.onOpen!(ask),
                ),
              ),
            if (more > 0)
              Align(
                alignment: AlignmentDirectional.centerStart,
                child: TextButton(
                  key: const ValueKey('hive-asks-toggle-more'),
                  onPressed: () {
                    Feel.tick();
                    setState(() => _all = !_all);
                  },
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    spacing: 4,
                    children: [
                      Text(_all ? l10n.roomLess : l10n.hiveAsksMore(more)),
                      Icon(_all ? AppIcons.collapse : AppIcons.expand, size: 12),
                    ],
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class HiveAskCard extends StatefulWidget {
  const HiveAskCard({super.key, required this.ask, required this.onAnswer, this.onAllowForRoom, this.onOpen});

  final HiveAskView ask;
  final HiveAnswer onAnswer;
  final HiveAllowForRoom? onAllowForRoom;
  final VoidCallback? onOpen;

  @override
  State<HiveAskCard> createState() => _HiveAskCardState();
}

class _HiveAskCardState extends State<HiveAskCard> {
  static const _roomBypassSending = '__room_bypass__';

  /// The option being sent; '' for the person's own words; [_roomBypassSending] for room bypass.
  String? _sending;
  bool _failed = false;
  bool _rejecting = false;

  Future<bool> _answer({String? option, String? text}) async {
    if (_sending != null) return false;
    setState(() {
      _sending = option ?? '';
      _failed = false;
    });
    var taken = false;
    try {
      taken = await widget.onAnswer(widget.ask, option: option, text: text);
    } catch (_) {
      // Said below: the card stays to be answered again.
    }
    if (!mounted) return taken;
    setState(() {
      _sending = null;
      _failed = !taken;
      if (taken) _rejecting = false;
    });
    if (taken) Feel.tap();
    return taken;
  }

  Future<void> _allowForRoom() async {
    final allowForRoom = widget.onAllowForRoom;
    if (_sending != null || allowForRoom == null) return;
    Feel.tap();
    if (!await confirmRisk(context, RiskNotices.allowForRoom(widget.ask.name)) || !mounted) return;
    setState(() {
      _sending = _roomBypassSending;
      _failed = false;
    });
    var taken = false;
    try {
      taken = await allowForRoom(widget.ask);
    } catch (_) {}
    if (!mounted) return;
    setState(() {
      _sending = null;
      _failed = !taken;
    });
    if (taken) Feel.tap();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n, theme = Theme.of(context), scheme = theme.colorScheme, colors = DshColors.of(context);
    final ask = widget.ask, busy = _sending != null;
    HiveAskOption? first(String kind) => ask.options.where((option) => option.kind.startsWith(kind)).firstOrNull;
    final once =
        ask.options.where((option) => option.kind == 'allow-once' || option.kind == 'allow_once').firstOrNull ??
        first('allow');
    final always = ask.options
        .where((option) => option.kind == 'allow-always' || option.kind == 'allow_always')
        .firstOrNull;
    final reject = first('reject');
    // Whatever a backend offers beyond those three stays reachable.
    final others = ask.permission
        ? [
            for (final option in ask.options)
              if (option != once && option != always && option != reject) option,
          ]
        : ask.options;
    Widget spinner(Color color) =>
        SizedBox.square(dimension: 14, child: CircularProgressIndicator(strokeWidth: 2, color: color));
    final compact = FilledButton.styleFrom(
      minimumSize: const Size(0, 36),
      visualDensity: VisualDensity.compact,
      padding: const EdgeInsets.symmetric(horizontal: 14),
      textStyle: theme.textTheme.labelLarge,
    );
    return Semantics(
      container: true,
      label: '${ask.name}，${ask.permission ? l10n.hiveAskWantsLeave : l10n.hiveAskAsksYou}，${ask.title}',
      child: HivePane(
        solid: true,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(14, 12, 12, 12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                spacing: 8,
                children: [
                  HiveMark(ask.agent, name: ask.name, size: 22),
                  // Who and what comes whole; where it is gives way.
                  ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 220),
                    child: Text.rich(
                      TextSpan(
                        children: [
                          TextSpan(
                            text: ask.name,
                            style: const TextStyle(fontWeight: FontWeight.w600),
                          ),
                          TextSpan(
                            text: '  ${ask.permission ? l10n.hiveAskWantsLeave : l10n.hiveAskAsksYou}',
                            style: TextStyle(color: scheme.primary),
                          ),
                        ],
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodyMedium,
                    ),
                  ),
                  Expanded(
                    child: Text(
                      ask.where,
                      maxLines: 1,
                      textAlign: TextAlign.end,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.labelSmall?.copyWith(color: colors.textTertiary),
                    ),
                  ),
                  if (widget.onOpen != null)
                    IconButton(
                      tooltip: l10n.hiveOpenChat,
                      visualDensity: VisualDensity.compact,
                      constraints: const BoxConstraints.tightFor(width: 28, height: 28),
                      padding: EdgeInsets.zero,
                      iconSize: 13,
                      onPressed: widget.onOpen,
                      icon: Icon(AppIcons.disclosure, color: colors.textTertiary),
                    ),
                ],
              ),
              const SizedBox(height: 8),
              Text(
                ask.title,
                maxLines: 3,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.bodyMedium?.copyWith(fontWeight: FontWeight.w600),
              ),
              if (ask.text case final text? when text.isNotEmpty) ...[
                const SizedBox(height: 6),
                if (ask.permission)
                  // What exactly it would do, as it would be typed.
                  DecoratedBox(
                    decoration: BoxDecoration(
                      color: scheme.onSurface.withValues(alpha: 0.05),
                      borderRadius: AppShape.radiusSm,
                    ),
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(10, 7, 10, 8),
                      child: Text(
                        text,
                        maxLines: 4,
                        overflow: TextOverflow.ellipsis,
                        style: AppType.mono(size: 12.5, color: scheme.onSurface),
                      ),
                    ),
                  )
                else
                  Text(text, style: theme.textTheme.bodyMedium?.copyWith(color: scheme.onSurfaceVariant)),
              ],
              if (others.isNotEmpty) ...[
                const SizedBox(height: 10),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    for (final option in others)
                      Opacity(
                        opacity: busy && _sending != option.id ? 0.5 : 1,
                        child: HiveKey(
                          label: option.label,
                          height: 36,
                          on: _sending == option.id,
                          onTap: () => unawaited(_answer(option: option.id)),
                        ),
                      ),
                  ],
                ),
              ],
              if (!ask.permission && ask.free) ...[
                const SizedBox(height: 10),
                HiveInput(
                  hint: l10n.hiveAskOwnWords,
                  onSend: (text) => _answer(text: text),
                ),
              ],
              if (ask.permission && (once != null || always != null || reject != null)) ...[
                const SizedBox(height: 10),
                Row(
                  spacing: 6,
                  children: [
                    if (reject case final reject?) ...[
                      TextButton(
                        style: compact.copyWith(foregroundColor: WidgetStatePropertyAll(scheme.onSurfaceVariant)),
                        onPressed: busy ? null : () => unawaited(_answer(option: reject.id)),
                        child: _sending == reject.id ? spinner(scheme.onSurfaceVariant) : Text(l10n.hiveAskDeny),
                      ),
                      IconButton(
                        key: const ValueKey('hive-ask-reject-reason'),
                        tooltip: l10n.hiveAskRejectWithReason,
                        visualDensity: VisualDensity.compact,
                        constraints: const BoxConstraints.tightFor(width: 30, height: 30),
                        padding: EdgeInsets.zero,
                        iconSize: 15,
                        color: _rejecting ? scheme.primary : colors.textTertiary,
                        onPressed: busy
                            ? null
                            : () {
                                Feel.tick();
                                setState(() => _rejecting = !_rejecting);
                              },
                        icon: const Icon(AppIcons.edit),
                      ),
                    ],
                    const Spacer(),
                    if (once case final once?)
                      FilledButton(
                        style: compact,
                        onPressed: busy ? null : () => unawaited(_answer(option: once.id)),
                        child: _sending == once.id ? spinner(scheme.onPrimary) : Text(l10n.hiveAskAllow),
                      ),
                  ],
                ),
                if (reject case final reject?)
                  ExpandReveal(
                    open: _rejecting,
                    child: Padding(
                      padding: const EdgeInsets.only(top: 8),
                      child: HiveInput(
                        hint: l10n.hiveAskRejectReasonHint,
                        onSend: (text) => _answer(option: reject.id, text: text),
                      ),
                    ),
                  ),
                if (always != null || widget.onAllowForRoom != null) ...[
                  const SizedBox(height: 6),
                  Wrap(
                    alignment: WrapAlignment.end,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    spacing: 6,
                    runSpacing: 4,
                    children: [
                      if (always case final always?)
                        Tooltip(
                          message: always.label,
                          child: FilledButton.tonal(
                            key: const ValueKey('hive-ask-always'),
                            style: compact.copyWith(
                              minimumSize: const WidgetStatePropertyAll(Size(0, 32)),
                              padding: const WidgetStatePropertyAll(EdgeInsets.symmetric(horizontal: 12)),
                              textStyle: WidgetStatePropertyAll(theme.textTheme.labelMedium),
                            ),
                            onPressed: busy ? null : () => unawaited(_answer(option: always.id)),
                            child: _sending == always.id
                                ? spinner(scheme.onSecondaryContainer)
                                : Text(
                                    formatAllowAlwaysLabel(l10n, always.label),
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                          ),
                        ),
                      if (widget.onAllowForRoom != null)
                        TextButton(
                          key: const ValueKey('hive-ask-allow-room'),
                          style: TextButton.styleFrom(
                            foregroundColor: colors.warning,
                            minimumSize: const Size(0, 32),
                            visualDensity: VisualDensity.compact,
                            padding: const EdgeInsets.symmetric(horizontal: 10),
                            textStyle: theme.textTheme.labelMedium,
                          ),
                          onPressed: busy ? null : () => unawaited(_allowForRoom()),
                          child: _sending == _roomBypassSending
                              ? spinner(colors.warning)
                              : Text(l10n.hiveAskAllowForRoom(ask.name)),
                        ),
                    ],
                  ),
                ],
              ],
              ExpandReveal(
                open: _failed,
                child: Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Text(l10n.hiveAskFailed, style: theme.textTheme.bodySmall?.copyWith(color: colors.warning)),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
