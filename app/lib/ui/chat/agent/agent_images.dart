import 'dart:async';
import 'dart:typed_data';

import 'package:dsh_client/dsh_client.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../state/agent_backend_state.dart';
import '../../theme/app_icons.dart';
import '../../theme/theme.dart';
import '../dsh_ui/dsh_ui_blocks.dart' show ViewerPicture;
import '../media/media_viewer.dart' show openPictureViewer;

/// An agent image's bytes, fetched from the Host's bridge once per session.
final agentImageProvider = FutureProvider.autoDispose.family<Uint8List?, (String, String)>((ref, key) async {
  final bytes = await ref.read(agentChatProvider.notifier).image(key.$2);
  if (bytes == null) return null;
  ref.keepAlive();
  return Uint8List.fromList(bytes);
});

/// A row of an agent message's pictures; a tap opens the app's viewer.
class AgentImageStrip extends ConsumerWidget {
  const AgentImageStrip({super.key, required this.images});

  final List<AgentImage> images;

  static const _height = 132.0;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final session = ref.watch(agentChatProvider.select((v) => v.session?.key)) ?? '';
    return SizedBox(
      height: _height,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        itemCount: images.length,
        separatorBuilder: (_, _) => const SizedBox(width: 8),
        itemBuilder: (context, index) =>
            _Thumb(session: session, image: images[index], onTap: () => _open(context, ref, session, index)),
      ),
    );
  }

  void _open(BuildContext context, WidgetRef ref, String session, int index) {
    final pictures = <ViewerPicture>[];
    for (final image in images) {
      final bytes = ref.read(agentImageProvider((session, image.id))).value;
      if (bytes == null) continue;
      pictures.add(
        ViewerPicture(image: MemoryImage(bytes), name: image.name ?? '${image.id}.png', bytes: () async => bytes),
      );
    }
    if (pictures.isEmpty) return;
    unawaited(openPictureViewer(context, pictures: pictures, index: index.clamp(0, pictures.length - 1)));
  }
}

class _Thumb extends ConsumerWidget {
  const _Thumb({required this.session, required this.image, required this.onTap});

  final String session;
  final AgentImage image;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final scheme = Theme.of(context).colorScheme;
    final bytes = ref.watch(agentImageProvider((session, image.id)));
    final ratio = (image.width ?? 4) / (image.height ?? 3);
    final width = (AgentImageStrip._height * ratio).clamp(72.0, 240.0);
    return GestureDetector(
      onTap: onTap,
      child: ClipRSuperellipse(
        borderRadius: AppShape.radiusMd,
        child: Container(
          width: width,
          color: scheme.onSurface.withValues(alpha: 0.05),
          child: switch (bytes) {
            AsyncData(value: final data?) => Image.memory(data, fit: BoxFit.cover, gaplessPlayback: true),
            AsyncLoading() => const SizedBox.shrink(),
            _ => Center(child: Icon(AppIcons.imageBroken, color: DshColors.of(context).textTertiary)),
          },
        ),
      ),
    );
  }
}
