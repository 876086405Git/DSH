// What the tasks of a room produced. Whoever finishes a task names the files that are its
// result; they are named under the line that says the task is done, and all of them are at
// the room's side. A tap shows one, read from the Host that holds it.
//
// ```
//        ◉ Codex 做完了「写调研」
//      ▤ plain-language.md  ▤ 03-relay-tunnels.md  +3
// ```

import 'dart:async';
import 'dart:convert';

import 'package:dsh_client/dsh_client.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../feel/feel.dart';
import '../../l10n/l10n.dart';
import '../../state/hive_state.dart';
import '../chat/render/markdown_body.dart';
import '../common/app_sheet.dart';
import '../common/pressable.dart';
import '../theme/app_icons.dart';
import '../theme/theme.dart';
import 'hive_bits.dart';
import 'hive_files.dart' show hiveFileSize;

/// The bytes of something a task made, fetched once from the Host that holds it.
final _madeProvider = FutureProvider.autoDispose.family<Uint8List, (HiveWatch, String, String, String)>((ref, key) {
  ref.keepAlive();
  return key.$1.roomMade(key.$2, key.$3, key.$4);
});

String _nameOf(String path) => path.split(RegExp(r'[/\\]')).last;

const _pictures = {'png', 'jpg', 'jpeg', 'gif', 'webp'};

/// What [task] made, by name; [most] of them and how many more.
class RoomMadeChips extends StatelessWidget {
  const RoomMadeChips({super.key, required this.room, required this.task, this.most, this.centred = false});

  final HiveRoom room;
  final RoomTask task;

  /// How many are named before the rest is a number; null: all.
  final int? most;
  final bool centred;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context), made = task.made, shown = most == null ? made : made.take(most!).toList();
    if (made.isEmpty) return const SizedBox.shrink();
    return Wrap(
      alignment: centred ? WrapAlignment.center : WrapAlignment.start,
      spacing: 6,
      runSpacing: 6,
      children: [
        for (final each in shown)
          _Chip(
            label: _nameOf(each.path),
            faint: !each.here,
            icon: AppIcons.file,
            onTap: () => unawaited(showRoomMade(context, room, task, each)),
          ),
        if (shown.length < made.length)
          _Chip(
            label: '+${made.length - shown.length}',
            onTap: () => unawaited(
              showAppSheet<void>(
                context,
                isScrollControlled: true,
                builder: (context) => SafeArea(
                  top: false,
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      SheetHeader(task.title, maxLines: 2),
                      Padding(
                        padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
                        child: RoomMadeChips(room: room, task: task),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
      ],
    ).withTextStyle(theme.textTheme.labelMedium);
  }
}

extension on Widget {
  Widget withTextStyle(TextStyle? style) => style == null ? this : DefaultTextStyle.merge(style: style, child: this);
}

class _Chip extends StatelessWidget {
  const _Chip({required this.label, required this.onTap, this.icon, this.faint = false});

  final String label;
  final IconData? icon;
  final bool faint;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context), scheme = theme.colorScheme;
    return Semantics(
      button: true,
      label: label,
      excludeSemantics: true,
      onTap: onTap,
      child: Pressable(
        onTap: feelTap(onTap),
        child: Opacity(
          opacity: faint ? 0.6 : 1,
          child: Container(
            constraints: const BoxConstraints(maxWidth: 220),
            padding: EdgeInsets.fromLTRB(icon == null ? 10 : 7, 5, 10, 5),
            decoration: ShapeDecoration(
              shape: const StadiumBorder(),
              color: scheme.onSurface.withValues(alpha: theme.brightness == Brightness.dark ? 0.08 : 0.055),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              spacing: 5,
              children: [
                if (icon case final icon?) Icon(icon, size: 13, color: scheme.onSurfaceVariant),
                Flexible(
                  child: Text(
                    label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.labelMedium?.copyWith(color: scheme.onSurface.withValues(alpha: 0.82)),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Shows one thing [task] made.
Future<void> showRoomMade(BuildContext context, HiveRoom room, RoomTask task, RoomMade made) => showAppSheet<void>(
  context,
  isScrollControlled: true,
  heightFactor: 0.86,
  builder: (context) => _Made(room: room, task: task, made: made),
);

class _Made extends ConsumerWidget {
  const _Made({required this.room, required this.task, required this.made});

  final HiveRoom room;
  final RoomTask task;
  final RoomMade made;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n, theme = Theme.of(context), scheme = theme.colorScheme, watch = room.source.watch;
    final quiet = theme.textTheme.bodyMedium?.copyWith(color: scheme.onSurfaceVariant);
    final kind = made.path.contains('.') ? made.path.split('.').last.toLowerCase() : '';
    Widget note(String text) => Padding(
      padding: const EdgeInsets.fromLTRB(24, 40, 24, 40),
      child: Text(text, textAlign: TextAlign.center, style: quiet),
    );
    final Widget body;
    if (!made.here || watch == null) {
      // Known, but its bytes are on another device.
      body = note(l10n.hiveFilesElsewhere);
    } else {
      body = switch (ref.watch(_madeProvider((watch, room.id, task.id, made.path)))) {
        AsyncData(:final value) when _pictures.contains(kind) => InteractiveViewer(
          child: Padding(padding: const EdgeInsets.all(16), child: Image.memory(value)),
        ),
        // Text reads as text whatever it is called; anything with a zero byte in it is not text.
        AsyncData(:final value) when !value.take(2048).contains(0) => SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(20, 4, 20, 28),
          child: kind == 'md' || kind == 'markdown'
              ? MarkdownBody(text: utf8.decode(value, allowMalformed: true))
              : SelectableText(
                  utf8.decode(value, allowMalformed: true),
                  style: AppType.mono(size: 12.5, height: 1.5, color: scheme.onSurface),
                ),
        ),
        AsyncData() => note(l10n.roomMadeNoPreview),
        AsyncError() => note(l10n.roomMadeGone),
        _ => const Padding(
          padding: EdgeInsets.all(48),
          child: Center(child: SizedBox.square(dimension: 22, child: CircularProgressIndicator(strokeWidth: 2))),
        ),
      };
    }
    return SafeArea(
      top: false,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SheetHeader(
            _nameOf(made.path),
            actions: [
              IconButton(
                tooltip: l10n.commonCopy,
                iconSize: 18,
                onPressed: () {
                  Feel.tap();
                  unawaited(Clipboard.setData(ClipboardData(text: made.path)));
                },
                icon: const Icon(AppIcons.copy),
              ),
            ],
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 10),
            child: Text(
              '${made.path} · ${hiveFileSize(made.size)}',
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: AppType.monoSmall(color: DshColors.of(context).textTertiary),
            ),
          ),
          Expanded(child: body),
        ],
      ),
    );
  }
}

/// Everything the room's tasks came to, task by task: what was said about it, and what it made.
class RoomMadeList extends StatelessWidget {
  const RoomMadeList({super.key, required this.room, required this.now});

  final HiveRoom room;
  final int now;

  /// The tasks that came to something worth showing.
  static List<RoomTask> of(HiveRoom room) => [
    for (final task in room.view.tasks.values)
      if (task.state == RoomTaskState.done && (task.made.isNotEmpty || headlineOf(task.result ?? '').isNotEmpty)) task,
  ];

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n, theme = Theme.of(context);
    final quiet = theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final task in of(room))
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 6, 20, 10),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: 5,
              children: [
                Row(
                  spacing: 8,
                  children: [
                    if (room.view.seats[task.who] case final seat?) HiveMark(seat.agent, name: seat.label, size: 18),
                    Expanded(
                      child: Text(
                        task.title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w600),
                      ),
                    ),
                    Text(
                      hiveAgo(l10n, task.time, now),
                      style: quiet?.copyWith(color: DshColors.of(context).textTertiary),
                    ),
                  ],
                ),
                if (headlineOf(task.result ?? '') case final said when said.isNotEmpty)
                  Text(said, maxLines: 3, overflow: TextOverflow.ellipsis, style: quiet),
                RoomMadeChips(room: room, task: task),
              ],
            ),
          ),
      ],
    );
  }
}
