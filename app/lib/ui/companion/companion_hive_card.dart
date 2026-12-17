// A room in the hive as a card in her chat: who is in it, how far it is, and the line that
// matters now. A question waits there with its answers as keys; a tap opens the room.

import 'dart:async';

import 'package:dsh_client/dsh_client.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../companion/companion_hive.dart';
import '../../feel/feel.dart';
import '../../l10n/l10n.dart';
import '../../state/hive_state.dart';
import '../common/expand_reveal.dart';
import '../hive/hive_bits.dart';
import '../hive/hive_page.dart' show hiveClockProvider;
import '../hive/room_page.dart';
import '../theme/app_icons.dart';
import '../theme/theme.dart';

class CompanionHiveCard extends ConsumerWidget {
  const CompanionHiveCard({super.key, required this.room, this.solid = false});

  final String room;

  /// Over her stage, not over a page.
  final bool solid;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    // What she was told of it also changes what there is to show (it stands still).
    final kept = ref.watch(companionHiveProvider.select((hive) => hive.room(room)));
    final model = ref.watch(hiveProvider), live = model.room(room);
    if (live == null && kept == null) return const SizedBox.shrink();
    final l10n = context.l10n, theme = Theme.of(context), scheme = theme.colorScheme;
    final quiet = DshColors.of(context).textTertiary;
    final question = live?.question, options = question?.options ?? const [];

    final String status;
    var mine = false;
    if (live != null) {
      (status, mine) = roomStatus(l10n, live, model, ref.read(hiveClockProvider)());
    } else {
      final away = !model.devices.any((device) => device.host == kept!.host && device.watch != null);
      status = away ? l10n.companionHiveAway(_apart(l10n, kept!.device)) : '';
    }
    final title = live?.view.title ?? kept!.title, tasks = live?.view.tasks.length ?? 0;
    final marks = live == null ? kept!.agents : roomMarks(live);

    return HivePane(
      solid: solid,
      radius: solid ? 24 : AppShape.lg,
      onTap: live == null ? null : () => unawaited(Navigator.of(context).push(RoomPage.route(room))),
      // With answers to pick inside, each part is read by itself.
      label: options.isEmpty ? l10n.companionHiveCard(title, status) : null,
      child: Padding(
        // In line with her words above it.
        padding: solid ? const EdgeInsets.fromLTRB(18, 13, 18, 14) : const EdgeInsets.fromLTRB(15, 12, 15, 13),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              spacing: 8,
              children: [
                Expanded(
                  child: Text(
                    title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w600),
                  ),
                ),
                AnimatedOpacity(
                  opacity: live == null ? 0.5 : 1,
                  duration: AppMotion.of(context, AppMotion.standard),
                  child: HiveMarkStack(marks, size: 20),
                ),
                if (live != null) Icon(AppIcons.disclosure, size: 14, color: quiet),
              ],
            ),
            ExpandReveal(
              open: tasks > 0,
              child: Padding(
                padding: const EdgeInsets.only(top: 10),
                child: live == null ? const SizedBox(height: 4) : HiveSegments(live.view),
              ),
            ),
            if (status.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  spacing: 10,
                  children: [
                    Expanded(
                      child: _Changing(
                        question == null ? status : headlineOf(question.question ?? question.title),
                        lines: question == null ? 1 : 3,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: mine ? scheme.primary : scheme.onSurfaceVariant,
                          fontWeight: mine ? FontWeight.w600 : null,
                        ),
                      ),
                    ),
                    if (tasks > 0)
                      Text(
                        '${live!.done}/$tasks',
                        style: AppType.tabular(theme.textTheme.bodySmall!.copyWith(color: quiet)),
                      ),
                  ],
                ),
              ),
            ExpandReveal(
              open: options.isNotEmpty,
              child: Padding(
                padding: const EdgeInsets.only(top: 10),
                child: Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    for (final option in options)
                      HiveKey(
                        label: option,
                        on: true,
                        onTap: () {
                          Feel.press();
                          unawaited(
                            hiveTry(context, () => live!.source.watch!.answer(room, question!.id, option)),
                          );
                        },
                      ),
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

/// A name in Latin letters stands apart from the Chinese around it.
String _apart(L10n l10n, String name) =>
    l10n.localeName.startsWith('zh') && RegExp(r'^[ -~]+$').hasMatch(name) ? '$name ' : name;

/// Words that give way softly to the next ones.
class _Changing extends StatelessWidget {
  const _Changing(this.text, {required this.style, required this.lines});

  final String text;
  final TextStyle? style;
  final int lines;

  @override
  Widget build(BuildContext context) => AnimatedSwitcher(
    duration: AppMotion.of(context, AppMotion.standard),
    switchInCurve: AppMotion.enter,
    switchOutCurve: AppMotion.exit,
    layoutBuilder: (current, previous) =>
        Stack(alignment: AlignmentDirectional.topStart, children: [...previous, ?current]),
    child: Text(text, key: ValueKey(text), maxLines: lines, overflow: TextOverflow.ellipsis, style: style),
  );
}

/// Where the card stands under her words on her stage. It stays while the room is at work,
/// and leaves with what she says once that is over; a swipe puts it away.
class CompanionHiveDock extends ConsumerWidget {
  const CompanionHiveDock({super.key, required this.room, required this.speaking, required this.onDismissed});

  final String? room;
  final bool speaking;
  final VoidCallback onDismissed;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final id = room, kept = ref.watch(companionHiveProvider.select((hive) => hive.room(id ?? '')));
    final shown = id != null && (speaking || (kept != null && !kept.finished)) ? id : null;
    return AnimatedSize(
      duration: AppMotion.of(context, AppMotion.emphasized),
      curve: AppMotion.glide,
      alignment: Alignment.bottomCenter,
      child: AnimatedSwitcher(
        duration: AppMotion.of(context, AppMotion.emphasized),
        switchInCurve: AppMotion.enter,
        switchOutCurve: AppMotion.exit,
        layoutBuilder: (current, previous) =>
            Stack(alignment: Alignment.bottomCenter, children: [...previous, ?current]),
        child: shown == null
            ? const SizedBox(width: double.infinity)
            : Padding(
                key: ValueKey(shown),
                padding: const EdgeInsets.only(top: 8),
                child: Dismissible(
                  key: ValueKey('hive-$shown'),
                  onDismissed: (_) => onDismissed(),
                  child: CompanionHiveCard(room: shown, solid: true),
                ),
              ),
      ),
    );
  }
}
