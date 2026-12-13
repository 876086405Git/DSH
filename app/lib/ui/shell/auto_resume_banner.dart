// The drawer's word after a Host restart (DSH 0.3 session auto-resume): the
// sessions left mid-turn, a way to pick them all up at once, and a sheet to
// choose, follow them coming back, and clear what is settled.

import 'dart:async';

import 'package:dsh_client/dsh_client.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../feel/feel.dart';
import '../../l10n/l10n.dart';
import '../../state/auto_resume_state.dart';
import '../../state/connection_state.dart' show activeConnectionProvider;
import '../common/app_sheet.dart';
import '../common/brief_notice.dart';
import '../common/expand_reveal.dart';
import '../common/fade_in.dart';
import '../common/list_page_row.dart';
import '../common/sheet_title_bar.dart';
import '../common/status_chip.dart';
import '../theme/app_icons.dart';
import '../theme/theme.dart';

/// Sends [decision] once; never replayed after an unclear answer. False
/// when it did not go through (the person is told).
Future<bool> _decide(BuildContext context, WidgetRef ref, SessionAutoResumeDecision decision) async {
  final l10n = context.l10n;
  final messenger = ScaffoldMessenger.maybeOf(context);
  final client = ref.read(activeConnectionProvider).value?.client;
  try {
    if (client != null) {
      if (await client.decideSessionAutoResume(decision) == true) return true;
      messenger?.showBriefNotice(l10n.remoteWorkspaceErrUnsupported);
      return false;
    }
  } catch (_) {
    // Reported below; the view stays as the Host last said.
  }
  messenger?.showBriefNotice(l10n.autoResumeFailed);
  return false;
}

List<String> _awaiting(SessionAutoResumeView view) => [
  for (final item in view.items)
    if (item.status == autoResumeAwaiting) item.sessionId,
];

/// What was settled (resumed or failed) and can be cleared, with the earlier
/// runs to acknowledge.
SessionAutoResumeDecision _clearSettled(SessionAutoResumeView view) => SessionAutoResumeDecision(
  dismiss: [
    for (final item in view.items)
      if (item.status == 'resumed' || item.status == 'failed') item.sessionId,
  ],
  acknowledge: [for (final run in view.earlierRuns) run.runId],
);

class AutoResumeBanner extends ConsumerWidget {
  const AutoResumeBanner({super.key, required this.onOpen, this.padding = EdgeInsets.zero});

  /// Opens a session that came back.
  final void Function(String sessionId) onOpen;
  final EdgeInsetsGeometry padding;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final view = ref.watch(sessionAutoResumeProvider).value;
    return ExpandReveal(
      open: autoResumeWorthShowing(view),
      child: view == null
          ? const SizedBox.shrink()
          : Padding(
              padding: padding,
              child: _Card(view: view, onOpen: onOpen),
            ),
    );
  }
}

class _Card extends ConsumerWidget {
  const _Card({required this.view, required this.onOpen});

  final SessionAutoResumeView view;
  final void Function(String sessionId) onOpen;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final dsh = DshColors.of(context);
    final awaiting = _awaiting(view);
    final moving = view.items.where((i) => i.status == 'queued' || i.status == 'resuming').length;
    final resumed =
        view.items.where((i) => i.status == 'resumed').length +
        view.earlierRuns.fold<int>(0, (n, run) => n + run.items.where((i) => i.status == 'resumed').length);
    final failed =
        view.items.where((i) => i.status == 'failed').length +
        view.earlierRuns.fold<int>(0, (n, run) => n + run.items.where((i) => i.status == 'failed').length);
    final (title, body) = awaiting.isNotEmpty
        ? (l10n.autoResumeWaiting(awaiting.length), l10n.autoResumeWaitingBody)
        : moving > 0
        ? (l10n.autoResumeMoving(moving), l10n.autoResumeMovingBody)
        : (l10n.autoResumeSettled, l10n.autoResumeSettledBody(resumed, failed));
    void details() {
      Feel.tick();
      showAppSheet<void>(context, heightFactor: 0.7, builder: (_) => AutoResumeSheet(onOpen: onOpen));
    }

    final button = TextButton.styleFrom(
      visualDensity: VisualDensity.compact,
      padding: const EdgeInsets.symmetric(horizontal: 10),
      foregroundColor: colors.primary,
    );
    return Semantics(
      container: true,
      liveRegion: true,
      child: Material(
        color: Color.alphaBlend(colors.primary.withValues(alpha: 0.08), colors.surface),
        shape: RoundedRectangleBorder(
          borderRadius: AppShape.radiusMd,
          side: BorderSide(color: colors.primary.withValues(alpha: 0.16), width: 0.6),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: details,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(14, 12, 6, 6),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    SizedBox.square(
                      dimension: 20,
                      child: moving > 0 && awaiting.isEmpty
                          ? Padding(
                              padding: const EdgeInsets.all(2),
                              child: CircularProgressIndicator(strokeWidth: 1.8, color: colors.primary),
                            )
                          : Icon(AppIcons.history, size: 20, color: colors.primary),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: AnimatedSwitcher(
                        duration: AppMotion.of(context, AppMotion.standard),
                        layoutBuilder: (current, previous) =>
                            Stack(alignment: Alignment.topLeft, children: [...previous, ?current]),
                        child: Column(
                          key: ValueKey(title),
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(title, style: theme.textTheme.bodyMedium!.copyWith(fontWeight: FontWeight.w600)),
                            const SizedBox(height: 2),
                            Text(body, style: theme.textTheme.bodySmall!.copyWith(color: dsh.textTertiary)),
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 4),
                Row(
                  mainAxisAlignment: MainAxisAlignment.end,
                  children: [
                    if (awaiting.isNotEmpty)
                      TextButton(
                        style: button,
                        onPressed: () {
                          Feel.tick();
                          unawaited(
                            _decide(
                              context,
                              ref,
                              SessionAutoResumeDecision(resume: awaiting.take(view.selectionLimit).toList()),
                            ),
                          );
                        },
                        child: Text(l10n.autoResumeAll, style: const TextStyle(fontWeight: FontWeight.w600)),
                      )
                    else if (moving == 0)
                      TextButton(
                        style: button,
                        onPressed: () => unawaited(_decide(context, ref, _clearSettled(view))),
                        child: Text(l10n.autoResumeClear),
                      ),
                    TextButton(style: button, onPressed: details, child: Text(l10n.autoResumeDetails)),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Every session from the restart: those waiting can be chosen (up to the
/// Host's limit) and resumed or let go; the rest show how they are coming
/// back, and settled ones open or clear.
class AutoResumeSheet extends ConsumerStatefulWidget {
  const AutoResumeSheet({super.key, required this.onOpen});

  final void Function(String sessionId) onOpen;

  @override
  ConsumerState<AutoResumeSheet> createState() => _AutoResumeSheetState();
}

class _AutoResumeSheetState extends ConsumerState<AutoResumeSheet> {
  /// Chosen to resume; all waiting ones (to the limit) start chosen.
  Set<String>? _chosen;
  bool _busy = false;

  Future<void> _send(SessionAutoResumeDecision decision) async {
    setState(() => _busy = true);
    final ok = await _decide(context, ref, decision);
    if (!mounted) return;
    setState(() => _busy = false);
    if (ok) Feel.moment(Haptic.success);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final dsh = DshColors.of(context);
    final view = ref.watch(sessionAutoResumeProvider).value;
    if (view == null || !autoResumeWorthShowing(view)) {
      return Column(
        children: [
          SheetTitleBar(l10n.autoResumeTitle),
          Expanded(
            child: Center(
              child: Text(l10n.autoResumeNothing, style: TextStyle(color: dsh.textTertiary)),
            ),
          ),
        ],
      );
    }
    final awaiting = _awaiting(view);
    final chosen = (_chosen ??= awaiting.take(view.selectionLimit).toSet())..retainAll(awaiting);
    final others = [
      for (final item in view.items)
        if (item.status != autoResumeAwaiting) item,
    ];
    final earlier = [for (final run in view.earlierRuns) ...run.items];
    final full = chosen.length >= view.selectionLimit;
    var index = 0;
    Widget row(SessionAutoResumeItem item) => FadeSlideIn(
      key: ValueKey('${item.sessionId}-${item.status}'),
      index: index++,
      child: _ItemRow(
        item: item,
        chosen: chosen.contains(item.sessionId),
        onTap: switch (item.status) {
          autoResumeAwaiting when !_busy && (chosen.contains(item.sessionId) || !full) => () {
            Feel.tick();
            setState(
              () => chosen.contains(item.sessionId) ? chosen.remove(item.sessionId) : chosen.add(item.sessionId),
            );
          },
          'resumed' => () {
            Navigator.pop(context);
            widget.onOpen(item.sessionId);
          },
          _ => null,
        },
      ),
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SheetTitleBar(l10n.autoResumeTitle),
        Expanded(
          child: ListView(
            padding: const EdgeInsets.only(bottom: 16),
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(SheetTitleBar.inset, 0, SheetTitleBar.inset, 12),
                child: Text(
                  awaiting.isEmpty ? l10n.autoResumeSheetSettled : l10n.autoResumeSheetHint(view.selectionLimit),
                  style: theme.textTheme.bodySmall!.copyWith(color: dsh.textTertiary, height: 1.5),
                ),
              ),
              if (awaiting.isNotEmpty)
                SheetGroup(
                  title: l10n.autoResumeGroupWaiting,
                  children: [
                    for (final item in view.items)
                      if (item.status == autoResumeAwaiting) row(item),
                  ],
                ),
              if (others.isNotEmpty)
                SheetGroup(title: l10n.autoResumeGroupNow, children: [for (final item in others) row(item)]),
              if (earlier.isNotEmpty)
                SheetGroup(title: l10n.autoResumeGroupEarlier, children: [for (final item in earlier) row(item)]),
            ],
          ),
        ),
        SafeArea(
          top: false,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(SheetTitleBar.inset, 8, SheetTitleBar.inset, 12),
            child: AnimatedSwitcher(
              duration: AppMotion.of(context, AppMotion.standard),
              child: awaiting.isNotEmpty
                  ? Row(
                      key: const ValueKey('decide'),
                      children: [
                        TextButton(
                          onPressed: _busy ? null : () => _send(SessionAutoResumeDecision(dismiss: awaiting)),
                          child: Text(l10n.autoResumeLetGo),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: FilledButton(
                            style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(46)),
                            onPressed: _busy || chosen.isEmpty
                                ? null
                                : () => _send(
                                    SessionAutoResumeDecision(
                                      resume: chosen.toList(),
                                      dismiss: [
                                        for (final id in awaiting)
                                          if (!chosen.contains(id)) id,
                                      ],
                                    ),
                                  ),
                            child: Text(l10n.autoResumeChosen(chosen.length)),
                          ),
                        ),
                      ],
                    )
                  : OutlinedButton(
                      key: const ValueKey('clear'),
                      style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(46)),
                      onPressed: _busy || others.any((i) => i.status == 'queued' || i.status == 'resuming')
                          ? null
                          : () => _send(_clearSettled(view)),
                      child: Text(l10n.autoResumeClear),
                    ),
            ),
          ),
        ),
      ],
    );
  }
}

/// A session from the restart: a round check while it waits for a choice,
/// else where it stands.
class _ItemRow extends StatelessWidget {
  const _ItemRow({required this.item, required this.chosen, this.onTap});

  final SessionAutoResumeItem item;
  final bool chosen;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final colors = Theme.of(context).colorScheme;
    final dsh = DshColors.of(context);
    final duration = AppMotion.of(context, AppMotion.standard);
    final (Widget glyph, String? note, Color? noteColor) = switch (item.status) {
      autoResumeAwaiting => (
        AnimatedContainer(
          duration: duration,
          curve: AppMotion.std,
          width: 20,
          height: 20,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: chosen ? colors.primary : Colors.transparent,
            border: Border.all(color: chosen ? colors.primary : colors.outline, width: 1.5),
          ),
          child: AnimatedScale(
            scale: chosen ? 1 : 0,
            duration: duration,
            curve: Curves.easeOutBack,
            child: Icon(AppIcons.done, size: 12, color: colors.onPrimary),
          ),
        ),
        null,
        null,
      ),
      'queued' => (const AnimatedStatusDot(tone: StatusTone.busy), l10n.autoResumeQueued, null),
      'resuming' => (
        SizedBox.square(dimension: 16, child: CircularProgressIndicator(strokeWidth: 1.8, color: colors.primary)),
        l10n.autoResumeResuming,
        null,
      ),
      'resumed' => (
        Icon(AppIcons.done, size: 18, color: dsh.success),
        item.errorCode == 'SESSION_AUTO_RESUME_UNFLUSHED' ? l10n.autoResumeUnflushed : l10n.autoResumeResumed,
        item.errorCode == null ? null : dsh.warning,
      ),
      'failed' => (
        Icon(AppIcons.error, size: 18, color: dsh.warning),
        item.error ?? l10n.autoResumeFailedItem,
        dsh.warning,
      ),
      _ => (Icon(AppIcons.history, size: 18, color: dsh.textTertiary), item.status, null),
    };
    return ListPageRow(
      leading: SizedBox.square(
        dimension: 24,
        child: Center(
          child: AnimatedSwitcher(
            duration: duration,
            child: KeyedSubtree(key: ValueKey(item.status), child: glyph),
          ),
        ),
      ),
      title: item.title?.isNotEmpty == true ? item.title! : l10n.autoResumeUntitled,
      subtitle: note,
      subtitleColor: noteColor,
      chevron: item.status == 'resumed',
      onTap: onTap,
    );
  }
}
