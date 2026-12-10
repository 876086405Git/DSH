import 'dart:async';
import 'dart:math' as math;

import 'package:dsh_client/dsh_client.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../l10n/l10n.dart';
import '../../../state/artifact_files.dart';
import '../../../state/artifacts.dart';
import '../../../state/attachments.dart';
import '../../../state/chat_state.dart';
import '../../../state/sessions_state.dart';
import '../../theme/app_icons.dart';
import '../../theme/theme.dart';
import '../artifact_preview.dart' show ArtifactPreviewPage, ImageViewerPage, openPreview;
import '../render/markdown_image.dart' show MarkdownImageScope, maxMarkdownImageBytes, workspaceImagePath;
import '../tool_view.dart';
import 'image_gallery.dart' show ViewerImage;

/// One authoritative image carried by a succeeded tool call: either a durable
/// [ImageAttachment] from `resultParts` or a legacy `read_image` path.
@immutable
final class ToolImageRef {
  const ToolImageRef.attachment(ImageAttachment this.attachment) : path = null;
  const ToolImageRef.workspacePath(String this.path) : attachment = null;

  final ImageAttachment? attachment;
  final String? path;

  String get dedupeKey => attachment != null ? 'a:${attachment!.attachmentId}' : 'p:$path';
}

/// Collects authoritative images from succeeded tools in call order, skipping
/// generated-media calls (`dsh-go/media`, already surfaced as `MediaCard`) and
/// deduplicating repeated attachment ids or paths.
///
/// Inspects `resultParts` directly without parsing tool arguments except for
/// legacy path-only `read_image` calls.
List<ToolImageRef> collectToolImageRefs(Iterable<ToolChatItem> tools) {
  final refs = <ToolImageRef>[];
  final seen = <String>{};
  for (final tool in tools) {
    if (tool.status != ToolStatus.succeeded) continue;
    if (toolMedia(tool) != null) continue;
    var hadAttachment = false;
    for (final part in tool.resultParts) {
      if (part is! ImagePart) continue;
      final attachment = part.attachment;
      if (attachment.attachmentId.isEmpty) continue;
      hadAttachment = true;
      final ref = ToolImageRef.attachment(attachment);
      if (seen.add(ref.dedupeKey)) refs.add(ref);
    }
    if (!hadAttachment && tool.name == 'read_image') {
      final path = ToolView.of(tool).imagePath;
      if (path != null && path.isNotEmpty) {
        final ref = ToolImageRef.workspacePath(path);
        if (seen.add(ref.dedupeKey)) refs.add(ref);
      }
    }
  }
  return refs;
}

String _resolveWorkspacePath(WidgetRef ref, MarkdownImageScope? scope, String? sessionId, String rawPath) {
  final chat = sessionId == null ? null : chatProvider(sessionId);
  final header = chat != null && ref.exists(chat) ? ref.read(chat.notifier).header : null;
  final knownSessions = ref.exists(sessionsProvider) ? ref.read(sessionsProvider).value : null;
  final cwd = header?.cwd ?? knownSessions?.where((s) => s.sessionId == sessionId).firstOrNull?.cwd;
  return workspaceImagePath(
    rawPath,
    baseDir: scope?.baseDir,
    cwd: cwd,
    local: ref.read(artifactFilesProvider).isLocal,
  );
}

ImageProvider? _watchToolImage(
  WidgetRef ref, {
  required String? sessionId,
  required int? turn,
  required ToolImageRef image,
  String? resolvedPath,
}) {
  if (sessionId == null) return null;
  if (image.attachment case final attachment?) {
    if (attachment.attachmentId.isEmpty || (attachment.bytes ?? 0) > maxThumbnailBytes) return null;
    final bytes = ref.watch(sessionImageProvider((sessionId, attachment))).value;
    if (bytes != null && bytes.length <= maxThumbnailBytes) return MemoryImage(bytes);
    return null;
  }
  if (resolvedPath case final path?) {
    return turn == null
        ? ref.watch(artifactThumbnailProvider((sessionId, path))).value
        : ref.watch(turnArtifactThumbnailProvider((sessionId, path, turn))).value;
  }
  return null;
}

/// Tool results use the same session scope as replies, including subagent chats.
///
/// When [inline] is false (inside `ToolDetail`), providers are watched only
/// while the details subtree is expanded, and images sit in a framed 144dp
/// tile/grid. When [inline] is true (directly beneath a `read_image` / image
/// `read` row), a single image renders at its natural aspect ratio (bounded to
/// 280dp tall) without a letterboxed grey well.
class ToolImages extends ConsumerWidget {
  const ToolImages({super.key, required this.view, this.inline = false});

  static const _inlineMaxHeight = 280.0;
  static const _inlinePlaceholderSize = 140.0;

  final ToolView view;
  final bool inline;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final scope = MarkdownImageScope.maybeOf(context);
    final sessionId = scope?.sessionId ?? ref.watch(currentSessionProvider);
    final turn = scope?.turn;
    final sources = <({String name, ImageProvider? image, String? path, ImageAttachment? attachment})>[];
    for (final attachment in view.images) {
      final image = _watchToolImage(
        ref,
        sessionId: sessionId,
        turn: turn,
        image: ToolImageRef.attachment(attachment),
      );
      sources.add((
        name: attachment.name ?? context.l10n.chatFile,
        image: image,
        path: null,
        attachment: attachment,
      ));
    }
    if (view.imagePath case final rawPath?) {
      final path = _resolveWorkspacePath(ref, scope, sessionId, rawPath);
      final image = _watchToolImage(
        ref,
        sessionId: sessionId,
        turn: turn,
        image: ToolImageRef.workspacePath(rawPath),
        resolvedPath: path,
      );
      sources.add((name: path.split('/').last, image: image, path: path, attachment: null));
    }
    final gallery = [
      for (final source in sources)
        if (source.image != null && source.path == null) ViewerImage(name: source.name, image: source.image!),
    ];
    void open(int index) {
      final source = sources[index];
      if (source.path case final path?) {
        if (sessionId == null) return;
        unawaited(
          openPreview(
            context,
            ArtifactPreviewPage(
              sessionId: sessionId,
              artifact: Artifact(
                path: path,
                origin: ArtifactOrigin.linked,
                turn: turn ?? 0,
                snapshotImage: turn != null,
              ),
            ),
          ),
        );
        return;
      }
      final initial = sources.take(index).where((source) => source.image != null && source.path == null).length;
      unawaited(openPreview(context, ImageViewerPage.gallery(images: gallery, initial: initial)));
    }

    if (inline && sources.length == 1) {
      final source = sources.first;
      return LayoutBuilder(
        builder: (context, constraints) => Align(
          alignment: AlignmentDirectional.centerStart,
          child: _InlinePreview(
            name: source.name,
            image: source.image,
            widthHint: source.attachment?.width,
            heightHint: source.attachment?.height,
            maxWidth: constraints.maxWidth,
            maxHeight: _inlineMaxHeight,
            placeholderSize: _inlinePlaceholderSize,
            onTap: () => open(0),
          ),
        ),
      );
    }

    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth;
        final cellWidth = sources.length > 1 ? (width - 8) / 2 : width;
        return Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (var index = 0; index < sources.length; index++)
              SizedBox(
                width: cellWidth,
                height: 144,
                child: _Thumbnail(name: sources[index].name, image: sources[index].image, onTap: () => open(index)),
              ),
          ],
        );
      },
    );
  }
}

/// Compact right-aligned thumbnail strip shown on collapsed `ToolGroup` and
/// `TurnProcess` headers when the folded steps include authoritative images.
///
/// Decodes at most [maxVisible] thumbnails; remaining images load lazily inside
/// `ImageViewerPage.gallery` only when the person opens and swipes to them.
class ToolImageStrip extends ConsumerWidget {
  const ToolImageStrip({super.key, required this.images});

  static const maxVisible = 3;
  static const _tileSize = 22.0;
  static const _tileGap = 4.0;
  static const _tileRadius = 5.0;

  final List<ToolImageRef> images;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (images.isEmpty) return const SizedBox.shrink();
    final scope = MarkdownImageScope.maybeOf(context);
    final sessionId = scope?.sessionId ?? ref.watch(currentSessionProvider);
    final turn = scope?.turn;
    final dsh = DshColors.of(context);
    final hasWallpaper = DshSurfaces.maybeOf(context)?.hasWallpaper ?? false;
    final fallbackName = context.l10n.chatFile;
    final visibleCount = math.min(images.length, maxVisible);
    final overflow = images.length - visibleCount;

    final resolvedPaths = <int, String>{};
    final visibleProviders = <ImageProvider?>[];
    for (var i = 0; i < visibleCount; i++) {
      final item = images[i];
      String? path;
      if (item.path case final rawPath?) {
        path = _resolveWorkspacePath(ref, scope, sessionId, rawPath);
        resolvedPaths[i] = path;
      }
      visibleProviders.add(
        _watchToolImage(ref, sessionId: sessionId, turn: turn, image: item, resolvedPath: path),
      );
    }

    void openAt(int index) {
      if (sessionId == null) return;
      if (images.length == 1 && images.first.path != null) {
        final path = resolvedPaths[0] ?? _resolveWorkspacePath(ref, scope, sessionId, images.first.path!);
        unawaited(
          openPreview(
            context,
            ArtifactPreviewPage(
              sessionId: sessionId,
              artifact: Artifact(
                path: path,
                origin: ArtifactOrigin.linked,
                turn: turn ?? 0,
                snapshotImage: turn != null,
              ),
            ),
          ),
        );
        return;
      }
      // Capture container before navigation: the collapsed row may unmount while
      // the full-screen viewer is open.
      final container = ProviderScope.containerOf(context, listen: false);
      final gallery = <ViewerImage>[];
      for (var i = 0; i < images.length; i++) {
        final item = images[i];
        final loaded = i < visibleProviders.length ? visibleProviders[i] : null;
        if (item.attachment case final attachment?) {
          final name = attachment.name ?? fallbackName;
          gallery.add(
            loaded != null
                ? ViewerImage(name: name, image: loaded)
                : ViewerImage.lazy(
                    name: name,
                    load: () async => MemoryImage(await container.read(sessionImageProvider((sessionId, attachment)).future)),
                  ),
          );
        } else if (item.path case final rawPath?) {
          final path = resolvedPaths[i] ?? _resolveWorkspacePath(ref, scope, sessionId, rawPath);
          final name = path.split('/').last;
          gallery.add(
            loaded != null
                ? ViewerImage(name: name, image: loaded)
                : ViewerImage.lazy(
                    name: name,
                    load: () async {
                      final files = container.read(artifactFilesProvider);
                      final file = await files.materialize(
                        sessionId,
                        Artifact(
                          path: path,
                          origin: ArtifactOrigin.linked,
                          turn: turn ?? 0,
                          snapshotImage: turn != null,
                        ),
                        maxBytes: maxMarkdownImageBytes,
                      );
                      return FileImage(file);
                    },
                  ),
          );
        }
      }
      if (gallery.isEmpty) return;
      unawaited(
        openPreview(
          context,
          ImageViewerPage.gallery(images: gallery, initial: index.clamp(0, gallery.length - 1)),
        ),
      );
    }

    final dpr = MediaQuery.devicePixelRatioOf(context);
    final decodePx = (_tileSize * dpr).ceil().clamp(1, 128);

    final canOpen = sessionId != null;

    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        for (var i = 0; i < visibleCount; i++) ...[
          if (i > 0) const SizedBox(width: _tileGap),
          _MiniTile(
            size: _tileSize,
            radius: _tileRadius,
            decodePx: decodePx,
            label: images[i].attachment?.name ?? images[i].path?.split('/').last ?? fallbackName,
            image: visibleProviders[i],
            onTap: canOpen ? () => openAt(i) : null,
          ),
        ],
        if (overflow > 0) ...[
          const SizedBox(width: _tileGap),
          Semantics(
            button: true,
            label: '+$overflow $fallbackName',
            excludeSemantics: true,
            onTap: canOpen ? () => openAt(visibleCount) : null,
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: canOpen ? () => openAt(visibleCount) : null,
              child: DecoratedBox(
                decoration: ShapeDecoration(
                  color: hasWallpaper ? dsh.codeWellHeader.withValues(alpha: 0.72) : dsh.codeWellHeader,
                  shape: AppShape.outlined(
                    hasWallpaper ? dsh.codeWellBorder.withValues(alpha: 0.55) : dsh.codeWellBorder,
                    radius: _tileRadius,
                    width: 0.5,
                  ),
                ),
                child: SizedBox(
                  height: _tileSize,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 5),
                    child: Center(
                      child: Text(
                        '+$overflow',
                        style: AppType.tabular(AppType.monoLabel(color: dsh.textTertiary).copyWith(fontSize: 11)),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ],
      ],
    );
  }
}

class _MiniTile extends StatelessWidget {
  const _MiniTile({
    required this.size,
    required this.radius,
    required this.decodePx,
    required this.label,
    required this.image,
    required this.onTap,
  });

  final double size;
  final double radius;
  final int decodePx;
  final String label;
  final ImageProvider? image;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final dsh = DshColors.of(context);
    final hasWallpaper = DshSurfaces.maybeOf(context)?.hasWallpaper ?? false;
    Widget placeholder() => Center(child: Icon(AppIcons.image, size: 12, color: dsh.textTertiary));
    final provider = image;
    return Semantics(
      image: true,
      button: onTap != null,
      label: label,
      excludeSemantics: true,
      onTap: onTap,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: SizedBox.square(
          dimension: size,
          child: DecoratedBox(
            decoration: ShapeDecoration(
              color: hasWallpaper ? dsh.codeWellHeader.withValues(alpha: 0.72) : dsh.codeWellHeader,
              shape: Squircle.border(radius),
            ),
            position: DecorationPosition.background,
            child: DecoratedBox(
              decoration: ShapeDecoration(
                shape: AppShape.outlined(
                  hasWallpaper ? dsh.codeWellBorder.withValues(alpha: 0.55) : dsh.codeWellBorder,
                  radius: radius,
                  width: 0.5,
                ),
              ),
              position: DecorationPosition.foreground,
              child: Squircle.clip(
                radius: radius,
                child: provider == null
                    ? placeholder()
                    : Image(
                        image: ResizeImage(
                          provider,
                          width: decodePx,
                          height: decodePx,
                          policy: ResizeImagePolicy.fit,
                          allowUpscaling: false,
                        ),
                        fit: BoxFit.cover,
                        errorBuilder: (_, _, _) => placeholder(),
                        frameBuilder: (context, child, frame, synchronous) {
                          if (frame == null && !synchronous) return placeholder();
                          return child;
                        },
                      ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _InlinePreview extends StatelessWidget {
  const _InlinePreview({
    required this.name,
    required this.image,
    required this.widthHint,
    required this.heightHint,
    required this.maxWidth,
    required this.maxHeight,
    required this.placeholderSize,
    required this.onTap,
  });

  final String name;
  final ImageProvider? image;
  final int? widthHint;
  final int? heightHint;
  final double maxWidth;
  final double maxHeight;
  final double placeholderSize;
  final VoidCallback onTap;

  Size _placeholderBox() {
    final w = widthHint, h = heightHint;
    if (w == null || h == null || w <= 0 || h <= 0) return Size.square(placeholderSize);
    final aspect = w / h;
    var boxW = math.min(maxWidth, w.toDouble());
    var boxH = boxW / aspect;
    if (boxH > maxHeight) {
      boxH = maxHeight;
      boxW = boxH * aspect;
    }
    return Size(boxW.clamp(48.0, maxWidth), boxH.clamp(48.0, maxHeight));
  }

  @override
  Widget build(BuildContext context) {
    final dsh = DshColors.of(context);
    final hasWallpaper = DshSurfaces.maybeOf(context)?.hasWallpaper ?? false;
    final box = _placeholderBox();
    Widget placeholder() => SizedBox(
      width: box.width,
      height: box.height,
      child: Center(child: Icon(AppIcons.image, size: 24, color: dsh.textTertiary)),
    );
    final provider = image;
    final dpr = MediaQuery.devicePixelRatioOf(context);
    return Semantics(
      image: true,
      label: name,
      child: DecoratedBox(
        decoration: ShapeDecoration(
          color: hasWallpaper ? dsh.codeWellHeader.withValues(alpha: 0.72) : dsh.codeWellHeader,
          shape: Squircle.border(AppShape.sm),
        ),
        position: DecorationPosition.background,
        child: DecoratedBox(
          decoration: ShapeDecoration(
            shape: AppShape.outlined(
              hasWallpaper ? dsh.codeWellBorder.withValues(alpha: 0.55) : dsh.codeWellBorder,
              radius: AppShape.sm,
              width: 0.5,
            ),
          ),
          position: DecorationPosition.foreground,
          child: Squircle.clip(
            radius: AppShape.sm,
            child: provider == null
                ? placeholder()
                : ConstrainedBox(
                    constraints: BoxConstraints(minWidth: 48, minHeight: 48, maxWidth: maxWidth, maxHeight: maxHeight),
                    child: Image(
                      image: ResizeImage(
                        provider,
                        width: (maxWidth * dpr).ceil().clamp(1, 1024),
                        height: (maxHeight * dpr).ceil().clamp(1, 1024),
                        policy: ResizeImagePolicy.fit,
                        allowUpscaling: false,
                      ),
                      fit: BoxFit.contain,
                      errorBuilder: (_, _, _) => placeholder(),
                      frameBuilder: (context, child, frame, synchronous) {
                        if (frame == null && !synchronous) return placeholder();
                        return GestureDetector(behavior: HitTestBehavior.opaque, onTap: onTap, child: child);
                      },
                    ),
                  ),
          ),
        ),
      ),
    );
  }
}

class _Thumbnail extends StatelessWidget {
  const _Thumbnail({required this.name, required this.image, required this.onTap});

  final String name;
  final ImageProvider? image;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final dsh = DshColors.of(context);
    final hasWallpaper = DshSurfaces.maybeOf(context)?.hasWallpaper ?? false;
    Widget placeholder() => Center(child: Icon(AppIcons.image, size: 24, color: dsh.textTertiary));
    final provider = image;
    return Semantics(
      image: true,
      label: name,
      // A framed tile one step off the well, so letterboxed and missing
      // images keep the same geometry as loaded ones.
      child: DecoratedBox(
        decoration: ShapeDecoration(
          color: hasWallpaper ? dsh.codeWellHeader.withValues(alpha: 0.72) : dsh.codeWellHeader,
          shape: Squircle.border(AppShape.sm),
        ),
        position: DecorationPosition.background,
        child: DecoratedBox(
          decoration: ShapeDecoration(
            shape: AppShape.outlined(
              hasWallpaper ? dsh.codeWellBorder.withValues(alpha: 0.55) : dsh.codeWellBorder,
              radius: AppShape.sm,
              width: 0.5,
            ),
          ),
          position: DecorationPosition.foreground,
          child: Squircle.clip(
            radius: AppShape.sm,
            child: provider == null
                ? placeholder()
                : LayoutBuilder(
                    builder: (context, constraints) {
                      final dpr = MediaQuery.devicePixelRatioOf(context);
                      return Center(
                        child: Squircle.clip(
                          radius: AppShape.sm,
                          child: Image(
                            image: ResizeImage(
                              provider,
                              width: (constraints.maxWidth * dpr).ceil().clamp(1, 1024),
                              height: (constraints.maxHeight * dpr).ceil().clamp(1, 1024),
                              policy: ResizeImagePolicy.fit,
                              allowUpscaling: false,
                            ),
                            fit: BoxFit.contain,
                            errorBuilder: (_, _, _) => placeholder(),
                            frameBuilder: (context, child, frame, synchronous) {
                              if (frame == null && !synchronous) return placeholder();
                              return GestureDetector(behavior: HitTestBehavior.opaque, onTap: onTap, child: child);
                            },
                          ),
                        ),
                      );
                    },
                  ),
          ),
        ),
      ),
    );
  }
}
