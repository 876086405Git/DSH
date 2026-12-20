// Pictures and files said in a room: the + at the composer's edge that picks them, the tray
// over the words that holds them until they are sent, and how they show in the talk.

import 'dart:async';
import 'dart:typed_data';

import 'package:dsh_client/dsh_client.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../feel/feel.dart';
import '../../l10n/l10n.dart';
import '../../state/attachments.dart';
import '../common/app_sheet.dart';
import '../common/expand_reveal.dart';
import '../common/pressable.dart';
import '../theme/app_icons.dart';
import '../theme/theme.dart';

String hiveFileSize(int bytes) =>
    bytes >= 1 << 20 ? '${(bytes / (1 << 20)).toStringAsFixed(1)} MB' : '${(bytes / 1024).ceil()} KB';

/// Admits [picked] into a Hive room tray already holding [held] under [limits],
/// returning what fits and the first problem message for anything rejected.
({List<DraftAttachment> ok, String? problem}) admitHiveDrafts(
  HiveAttachmentLimits limits,
  List<DraftAttachment> held,
  Iterable<DraftAttachment> picked, {
  String? problem,
}) {
  final room = limits.maxFiles - held.length;
  var total = totalAttachmentBytes(held);
  final ok = <DraftAttachment>[];
  for (final file in picked) {
    if (file.size == 0) {
      problem ??= appL10n.stateAttachmentEmpty(file.name);
      continue;
    }
    if (file.size > limits.maxFileBytes || total + file.size > limits.maxMessageBytes) {
      problem ??= appL10n.hiveFilesTooBig(hiveFileSize(limits.maxFileBytes));
      continue;
    }
    if (ok.length < room) {
      total += file.size;
      ok.add(file);
    } else {
      problem ??= appL10n.hiveFilesTooMany(limits.maxFiles);
    }
  }
  return (ok: ok, problem: problem);
}

/// The + key: asks for pictures or files and hands over what fits [limits]; what does not
/// is said in a line.
class HiveAttachKey extends ConsumerWidget {
  const HiveAttachKey({super.key, required this.limits, required this.held, required this.onPicked, this.size = 36});

  final HiveAttachmentLimits limits;

  /// What waits in the tray already.
  final List<DraftAttachment> held;
  final ValueChanged<List<DraftAttachment>> onPicked;
  final double size;

  Future<void> _pick(BuildContext context, WidgetRef ref) async {
    final l10n = context.l10n, messenger = ScaffoldMessenger.maybeOf(context);
    final room = limits.maxFiles - held.length;
    if (room <= 0) {
      messenger?.showSnackBar(SnackBar(content: Text(l10n.hiveFilesTooMany(limits.maxFiles))));
      return;
    }
    final images = await showAppSheet<bool>(
      context,
      builder: (context) => Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          ListTile(
            leading: const Icon(AppIcons.image),
            title: Text(l10n.hiveFilesPictures),
            onTap: () => Navigator.of(context).pop(true),
          ),
          ListTile(
            leading: const Icon(AppIcons.file),
            title: Text(l10n.hiveFilesFiles),
            onTap: () => Navigator.of(context).pop(false),
          ),
          const SizedBox(height: 8),
        ],
      ),
    );
    if (!context.mounted || images == null) return;
    final picker = ref.read(attachmentPickerProvider);
    final List<DraftAttachment> picked;
    try {
      picked = images
          ? await picker.pickImages(limit: room)
          : (await picker.pickFiles(limit: room, heldBytes: totalAttachmentBytes(held))).attachments;
    } catch (_) {
      if (!context.mounted) return;
      messenger?.showSnackBar(SnackBar(content: Text(l10n.hiveFilesFailed)));
      return;
    }
    if (!context.mounted) return;
    final (:ok, :problem) = admitHiveDrafts(limits, held, picked);
    if (problem != null) {
      messenger?.showSnackBar(SnackBar(content: Text(problem)));
    }
    if (ok.isNotEmpty) onPicked(ok);
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final scheme = Theme.of(context).colorScheme;
    return Tooltip(
      message: context.l10n.hiveFilesAdd,
      child: Pressable(
        onTap: () => unawaited(_pick(context, ref)),
        semanticLabel: context.l10n.hiveFilesAdd,
        child: SizedBox.square(
          dimension: size,
          child: DecoratedBox(
            decoration: ShapeDecoration(shape: const CircleBorder(), color: scheme.onSurface.withValues(alpha: 0.06)),
            child: Icon(AppIcons.add, size: size * 0.5, color: scheme.onSurfaceVariant),
          ),
        ),
      ),
    );
  }
}

/// What waits to be sent with the words, over them: pictures as they are, files by name.
class HiveFileTray extends StatelessWidget {
  const HiveFileTray({super.key, required this.files, required this.onRemove});

  final List<DraftAttachment> files;
  final ValueChanged<DraftAttachment> onRemove;

  @override
  Widget build(BuildContext context) => ExpandReveal(
    open: files.isNotEmpty,
    child: SizedBox(
      height: 72,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.fromLTRB(10, 10, 10, 4),
        itemCount: files.length,
        separatorBuilder: (_, _) => const SizedBox(width: 8),
        itemBuilder: (context, index) {
          final file = files[index];
          return Stack(
            key: ValueKey(file.id),
            clipBehavior: Clip.none,
            children: [
              _Tile(name: file.name, size: file.size, image: file.isImage ? file.bytes : null),
              Positioned(
                top: -6,
                right: -6,
                child: Pressable(
                  onTap: () {
                    Feel.tick();
                    onRemove(file);
                  },
                  semanticLabel: context.l10n.hiveFilesRemove(file.name),
                  child: DecoratedBox(
                    decoration: ShapeDecoration(
                      shape: const CircleBorder(),
                      color: Theme.of(context).colorScheme.inverseSurface,
                    ),
                    child: Padding(
                      padding: const EdgeInsets.all(4),
                      child: Icon(AppIcons.close, size: 10, color: Theme.of(context).colorScheme.onInverseSurface),
                    ),
                  ),
                ),
              ),
            ],
          );
        },
      ),
    ),
  );
}

class _Tile extends StatelessWidget {
  const _Tile({required this.name, required this.size, this.image, this.height = 58});

  final String name;
  final int size;
  final Uint8List? image;
  final double height;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context), scheme = theme.colorScheme;
    const shape = RoundedSuperellipseBorder(borderRadius: AppShape.radiusSm);
    if (image case final bytes?) {
      return ClipRSuperellipse(
        borderRadius: AppShape.radiusSm,
        child: Image.memory(
          bytes,
          width: height,
          height: height,
          fit: BoxFit.cover,
          gaplessPlayback: true,
          cacheHeight: (height * MediaQuery.devicePixelRatioOf(context)).round(),
        ),
      );
    }
    return Container(
      height: height,
      constraints: const BoxConstraints(maxWidth: 190),
      padding: const EdgeInsets.fromLTRB(10, 0, 12, 0),
      decoration: ShapeDecoration(shape: shape, color: scheme.onSurface.withValues(alpha: 0.06)),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        spacing: 8,
        children: [
          Icon(AppIcons.file, size: 20, color: scheme.onSurfaceVariant),
          Flexible(
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(name, maxLines: 1, overflow: TextOverflow.ellipsis, style: theme.textTheme.labelLarge),
                Text(
                  hiveFileSize(size),
                  style: AppType.tabular(
                    theme.textTheme.labelSmall!.copyWith(color: DshColors.of(context).textTertiary),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// The bytes of a room's file, fetched once from the Host that holds it.
final _roomFileProvider = FutureProvider.autoDispose.family<Uint8List, (HiveWatch, String, String)>((ref, key) {
  ref.keepAlive();
  return key.$1.roomFile(key.$2, key.$3);
});

/// What came with words in the talk: pictures to look at, files by name.
class HiveSaidFiles extends ConsumerWidget {
  const HiveSaidFiles({super.key, required this.room, required this.files, required this.watch});

  final String room;
  final List<RoomFile> files;

  /// The Host the room is watched on; null out of reach.
  final HiveWatch? watch;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n, theme = Theme.of(context);
    return Wrap(
      spacing: 6,
      runSpacing: 6,
      children: [
        for (final file in files)
          if (!file.here || watch == null)
            // Known, but its bytes are on another device.
            Opacity(
              opacity: 0.6,
              child: Tooltip(
                message: l10n.hiveFilesElsewhere,
                child: _Tile(name: file.name, size: file.size, height: 46),
              ),
            )
          else if (file.mediaType.startsWith('image/'))
            switch (ref.watch(_roomFileProvider((watch!, room, file.id)))) {
              AsyncData(:final value) => Pressable(
                onTap: () => unawaited(
                  showDialog<void>(
                    context: context,
                    builder: (context) => GestureDetector(
                      onTap: () => Navigator.of(context).pop(),
                      child: InteractiveViewer(child: Center(child: Image.memory(value))),
                    ),
                  ),
                ),
                semanticLabel: file.name,
                child: ClipRSuperellipse(
                  borderRadius: AppShape.radiusSm,
                  child: Image.memory(
                    value,
                    width: 132,
                    height: 132 * ((file.height ?? 1) / (file.width ?? 1)).clamp(0.5, 1.4),
                    fit: BoxFit.cover,
                    gaplessPlayback: true,
                  ),
                ),
              ),
              AsyncError() => _Tile(name: file.name, size: file.size, height: 46),
              _ => SizedBox(
                width: 132,
                height: 132 * ((file.height ?? 1) / (file.width ?? 1)).clamp(0.5, 1.4),
                child: DecoratedBox(
                  decoration: ShapeDecoration(
                    shape: const RoundedSuperellipseBorder(borderRadius: AppShape.radiusSm),
                    color: theme.colorScheme.onSurface.withValues(alpha: 0.06),
                  ),
                ),
              ),
            }
          else
            _Tile(name: file.name, size: file.size, height: 46),
      ],
    );
  }
}
