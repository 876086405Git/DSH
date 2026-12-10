// Collector-grade 3:4 vertical "Whale Island Collector Poster" ("鲸屿藏品海报")
// rendered via RepaintBoundary for high-DPI PNG export, album save, and system share.

import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

import '../../feel/feel.dart';
import '../../l10n/l10n.dart';
import '../../media/gallery.dart';
import '../theme/app_icons.dart';
import '../theme/theme.dart';
import '../../whale_island/whale_island_dna.dart';

/// Bundled pre-rendered 3D theme cover asset path used whenever live capture is unavailable.
String whaleIslandCoverAsset(WhaleIslandTheme theme) => 'assets/whale_island/covers/${theme.wireId}.webp';

/// Captures a mounted [RepaintBoundary] into PNG bytes at [pixelRatio].
typedef WhaleIslandPosterCapture = Future<Uint8List> Function(GlobalKey boundaryKey, {double pixelRatio});

/// Saves rendered poster PNG bytes (returns saved location or null when cancelled).
typedef WhaleIslandPosterSaver = Future<String?> Function(Uint8List pngBytes, String fileName);

/// Shares rendered poster PNG bytes along with formatted share copy.
typedef WhaleIslandPosterSharer = Future<void> Function(Uint8List pngBytes, String fileName, String shareText);

/// Immutable inputs used to render a 3:4 [WhaleIslandCollectorPoster].
@immutable
class WhaleIslandPosterData {
  const WhaleIslandPosterData({
    required this.dna,
    required this.starLit,
    this.serialNo,
    this.githubId,
    this.handle,
    this.daysTogether = 1,
    this.starredAtMs,
    this.snapshotBytes,
  });

  final WhaleIslandDna dna;
  final bool starLit;
  final int? serialNo;
  final int? githubId;
  final String? handle;
  final int daysTogether;
  final int? starredAtMs;

  /// Optional live-captured 3D WebP/PNG bytes from `captureWebP(960, 960)`.
  /// Automatically falls back to [coverAssetPath] when null or empty.
  final Uint8List? snapshotBytes;

  bool get isNumbered => starLit && serialNo != null;

  String get coverAssetPath => whaleIslandCoverAsset(dna.theme);
}

/// Deterministic export filename for a collector poster PNG.
String whaleIslandPosterFileName(WhaleIslandPosterData data) {
  final suffix = data.isNumbered ? 'no_${data.serialNo!.toString().padLeft(5, '0')}' : 'preview';
  return 'dsh_whale_island_$suffix.png';
}

/// Captures the [RepaintBoundary] identified by [boundaryKey] at [pixelRatio] (default 3.0 -> 1080x1440).
Future<Uint8List> captureWhaleIslandPosterPng(GlobalKey boundaryKey, {double pixelRatio = 3.0}) async {
  final renderObject = boundaryKey.currentContext?.findRenderObject();
  if (renderObject is! RenderRepaintBoundary) {
    throw StateError('Whale Island poster boundary is not mounted');
  }
  if (SchedulerBinding.instance.hasScheduledFrame) {
    await SchedulerBinding.instance.endOfFrame;
  }
  final image = await renderObject.toImage(pixelRatio: pixelRatio);
  try {
    final byteData = await image.toByteData(format: ui.ImageByteFormat.png);
    if (byteData == null) throw StateError('PNG encoding failed');
    return byteData.buffer.asUint8List();
  } finally {
    image.dispose();
  }
}

/// Opens the frosted-glass modal preview sheet for exporting or sharing a Whale Island poster.
Future<void> showWhaleIslandPosterSheet(
  BuildContext context, {
  required WhaleIslandPosterData data,
  WhaleIslandPosterCapture? capturePng,
  WhaleIslandPosterSaver? onSavePng,
  WhaleIslandPosterSharer? onSharePng,
}) => showModalBottomSheet<void>(
  context: context,
  isScrollControlled: true,
  useSafeArea: true,
  backgroundColor: Colors.transparent,
  barrierColor: Colors.black.withValues(alpha: 0.72),
  elevation: 0,
  showDragHandle: false,
  builder: (_) =>
      WhaleIslandPosterSheet(data: data, capturePng: capturePng, onSavePng: onSavePng, onSharePng: onSharePng),
);

/// Modal sheet displaying the 3:4 [WhaleIslandCollectorPoster] inside a [RepaintBoundary]
/// with "Save to Photos" and "Share Card" actions.
class WhaleIslandPosterSheet extends ConsumerStatefulWidget {
  const WhaleIslandPosterSheet({super.key, required this.data, this.capturePng, this.onSavePng, this.onSharePng});

  final WhaleIslandPosterData data;
  final WhaleIslandPosterCapture? capturePng;
  final WhaleIslandPosterSaver? onSavePng;
  final WhaleIslandPosterSharer? onSharePng;

  @override
  ConsumerState<WhaleIslandPosterSheet> createState() => _WhaleIslandPosterSheetState();
}

enum _PosterBusyAction { save, share }

class _WhaleIslandPosterSheetState extends ConsumerState<WhaleIslandPosterSheet> {
  final GlobalKey _posterBoundaryKey = GlobalKey();
  final GlobalKey<ScaffoldMessengerState> _messengerKey = GlobalKey<ScaffoldMessengerState>();

  _PosterBusyAction? _busy;
  bool _savedRecently = false;
  Timer? _savedResetTimer;

  @override
  void dispose() {
    _savedResetTimer?.cancel();
    super.dispose();
  }

  Future<Uint8List> _exportPosterPng() async {
    final capture = widget.capturePng ?? captureWhaleIslandPosterPng;
    return capture(_posterBoundaryKey, pixelRatio: 3.0);
  }

  String _buildShareText(L10n l10n) {
    final data = widget.data;
    final headline = data.isNumbered
        ? '${l10n.whaleIslandNumberedTitle(data.serialNo!)} (${formatWhaleIslandSerial(data.serialNo!)})'
        : l10n.whaleIslandTitle;
    return '$headline · ${l10n.whaleIslandPosterSubtitle} · https://github.com/ccch1mneyyy/dsh-go';
  }

  void _showSnackBar(String message, {String? actionLabel, VoidCallback? onAction}) {
    final messenger = _messengerKey.currentState ?? ScaffoldMessenger.maybeOf(context);
    final hasAction = actionLabel != null && onAction != null;
    messenger
      ?..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(message),
          behavior: SnackBarBehavior.floating,
          // Float cleanly above the 46dp Save/Share action bar so buttons stay tappable.
          margin: const EdgeInsets.fromLTRB(16, 0, 16, 76),
          duration: hasAction ? const Duration(seconds: 4) : const Duration(milliseconds: 2200),
          persist: false,
          action: hasAction ? SnackBarAction(label: actionLabel, onPressed: onAction) : null,
        ),
      );
  }

  Future<void> _handleSave() async {
    if (_busy != null) return;
    final l10n = context.l10n;
    final fileName = whaleIslandPosterFileName(widget.data);
    Feel.tap();
    setState(() => _busy = _PosterBusyAction.save);
    try {
      final pngBytes = await _exportPosterPng();
      if (!mounted) return;
      final customSave = widget.onSavePng;
      if (customSave != null) {
        await customSave(pngBytes, fileName);
      } else {
        final media = ref.read(mediaChannelProvider);
        await saveToGallery(media, pngBytes, name: fileName);
      }
      if (!mounted) return;
      Feel.moment(Haptic.launch, Cue.done);
      setState(() => _savedRecently = true);
      _savedResetTimer?.cancel();
      _savedResetTimer = Timer(const Duration(milliseconds: 1800), () {
        if (mounted) setState(() => _savedRecently = false);
      });
      _showSnackBar(l10n.whaleIslandPosterSaved);
    } on GallerySaveException catch (error) {
      if (!mounted) return;
      if (error.code == 'cancelled') return;
      final media = ref.read(mediaChannelProvider);
      Feel.moment(Haptic.question);
      _showSnackBar(
        l10n.whaleIslandPosterSaveFailed,
        actionLabel: error.code == 'permission' ? l10n.chatGoToSettings : l10n.whaleIslandPosterShare,
        onAction: error.code == 'permission'
            ? () => unawaited(media.openSettings())
            : () => unawaited(_handleShare()),
      );
    } on Object {
      if (!mounted) return;
      Feel.moment(Haptic.question);
      _showSnackBar(
        l10n.whaleIslandPosterSaveFailed,
        actionLabel: l10n.whaleIslandPosterShare,
        onAction: () => unawaited(_handleShare()),
      );
    } finally {
      if (mounted) setState(() => _busy = null);
    }
  }

  Future<void> _handleShare() async {
    if (_busy != null) return;
    final l10n = context.l10n;
    final fileName = whaleIslandPosterFileName(widget.data);
    final shareText = _buildShareText(l10n);
    Feel.tap();
    setState(() => _busy = _PosterBusyAction.share);
    try {
      final pngBytes = await _exportPosterPng();
      if (!mounted) return;
      final customShare = widget.onSharePng;
      if (customShare != null) {
        await customShare(pngBytes, fileName, shareText);
      } else {
        await _sharePngViaSystem(pngBytes, fileName, shareText);
      }
    } on Object {
      if (!mounted) return;
      Feel.moment(Haptic.question);
      _showSnackBar(l10n.chatShareFailed);
    } finally {
      if (mounted) setState(() => _busy = null);
    }
  }

  Future<void> _sharePngViaSystem(Uint8List pngBytes, String fileName, String shareText) async {
    final tempDir = await getTemporaryDirectory();
    final posterDir = Directory('${tempDir.path}/whale_island_posters');
    await posterDir.create(recursive: true);
    await _pruneOldPosters(posterDir);
    final file = File('${posterDir.path}/$fileName');
    await file.writeAsBytes(pngBytes, flush: true);
    await SharePlus.instance.share(
      ShareParams(
        files: [XFile(file.path, mimeType: 'image/png', name: fileName)],
        fileNameOverrides: [fileName],
        text: shareText,
      ),
    );
  }

  Future<void> _pruneOldPosters(Directory dir) async {
    try {
      final entries = <({File file, DateTime modified})>[];
      await for (final entity in dir.list()) {
        if (entity is File && entity.path.endsWith('.png')) {
          final stat = await entity.stat();
          entries.add((file: entity, modified: stat.modified));
        }
      }
      if (entries.length <= 4) return;
      entries.sort((a, b) => b.modified.compareTo(a.modified));
      for (final stale in entries.skip(4)) {
        try {
          await stale.file.delete();
        } on Object {
          // Best-effort cache pruning.
        }
      }
    } on Object {
      // Best-effort cache pruning.
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final islandTheme = widget.data.dna.theme;
    final tint = Color.lerp(const Color(0xFF0D1323), Color(islandTheme.backdropArgb), 0.36)!;

    final sheetGlass = GlassStyle(
      fill: tint.withValues(alpha: 0.78),
      fallbackFill: tint.withValues(alpha: 0.96),
      hairline: Colors.white.withValues(alpha: 0.14),
      rim: Colors.white.withValues(alpha: 0.24),
      blurSigma: 24,
      saturation: 1.24,
      hairlineWidth: 0.75,
      shadows: [BoxShadow(color: Colors.black.withValues(alpha: 0.50), blurRadius: 36, offset: const Offset(0, -6))],
    );

    final actionGlass = GlassStyle(
      fill: Colors.white.withValues(alpha: 0.10),
      fallbackFill: Color.lerp(tint, Colors.white, 0.12)!.withValues(alpha: 0.94),
      hairline: Colors.white.withValues(alpha: 0.18),
      rim: Colors.white.withValues(alpha: 0.24),
      blurSigma: 14,
      saturation: 1.15,
      hairlineWidth: 0.75,
      shadows: [BoxShadow(color: Colors.black.withValues(alpha: 0.25), blurRadius: 12, offset: const Offset(0, 4))],
    );

    final mediaHeight = MediaQuery.sizeOf(context).height;
    final sheetHeight = math.min(mediaHeight * 0.90, 720.0);

    return SizedBox(
      key: const ValueKey('whale-island-poster-sheet'),
      height: sheetHeight,
      child: ScaffoldMessenger(
        key: _messengerKey,
        child: Scaffold(
          backgroundColor: Colors.transparent,
          body: GlassSurface(
            tier: GlassTier.sheet,
            borderRadius: const BorderRadius.vertical(top: Radius.circular(AppShape.xl)),
            style: sheetGlass,
            child: SafeArea(
              top: false,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(18, 10, 18, 16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Center(
                      child: Container(
                        width: 36,
                        height: 4,
                        decoration: ShapeDecoration(
                          color: Colors.white.withValues(alpha: 0.24),
                          shape: const StadiumBorder(),
                        ),
                      ),
                    ),
                    const SizedBox(height: 10),
                    // Top header bar.
                    BackdropGroup(
                      child: Row(
                        children: [
                          const Icon(AppIcons.shareImage, size: 17, color: Color(0xFFE2E8F0)),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              l10n.whaleIslandPosterTitle,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: theme.textTheme.titleSmall?.copyWith(
                                color: const Color(0xFFF8FAFC),
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                          Semantics(
                            button: true,
                            label: l10n.commonClose,
                            child: SizedBox.square(
                              dimension: 36,
                              child: GlassSurface(
                                key: const ValueKey('whale-island-poster-close'),
                                tier: GlassTier.chrome,
                                circle: true,
                                grouped: true,
                                style: actionGlass,
                                onTap: () {
                                  Feel.tap();
                                  Navigator.of(context).maybePop();
                                },
                                child: const Center(child: Icon(AppIcons.close, size: 16, color: Color(0xFFE2E8F0))),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 12),
                    // Centered 3:4 collector poster inside RepaintBoundary (fixed 360x480 logical size
                    // so pixelRatio 3.0 always exports a crisp 1080x1440 portrait PNG).
                    Expanded(
                      child: Center(
                        child: FittedBox(
                          fit: BoxFit.contain,
                          child: DecoratedBox(
                            decoration: BoxDecoration(
                              borderRadius: BorderRadius.circular(24),
                              boxShadow: [
                                BoxShadow(
                                  color: Colors.black.withValues(alpha: 0.45),
                                  blurRadius: 30,
                                  offset: const Offset(0, 12),
                                ),
                              ],
                            ),
                            child: RepaintBoundary(
                              key: _posterBoundaryKey,
                              child: SizedBox(
                                width: WhaleIslandCollectorPoster.logicalWidth,
                                height: WhaleIslandCollectorPoster.logicalHeight,
                                child: WhaleIslandCollectorPoster(data: widget.data),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(height: 14),
                    // Bottom luxury dual action bar: frosted GlassSurface Save + champagne-gold Share CTA.
                    BackdropGroup(
                      child: Row(
                        children: [
                          Expanded(
                            child: GlassSurface(
                              key: const ValueKey('whale-island-poster-save'),
                              tier: GlassTier.chrome,
                              grouped: true,
                              borderRadius: AppShape.radiusMd,
                              style: actionGlass,
                              onTap: _busy == null ? () => unawaited(_handleSave()) : null,
                              child: SizedBox(
                                height: 46,
                                child: Row(
                                  mainAxisAlignment: MainAxisAlignment.center,
                                  children: [
                                    if (_busy == _PosterBusyAction.save)
                                      const SizedBox.square(
                                        dimension: 15,
                                        child: CircularProgressIndicator(strokeWidth: 2, color: Color(0xFFE2E8F0)),
                                      )
                                    else
                                      Icon(
                                        _savedRecently ? AppIcons.done : AppIcons.save,
                                        size: 16,
                                        color: const Color(0xFFF1F5F9),
                                      ),
                                    const SizedBox(width: 7),
                                    Flexible(
                                      child: Text(
                                        l10n.whaleIslandPosterSave,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: theme.textTheme.labelLarge?.copyWith(
                                          color: const Color(0xFFF8FAFC),
                                          fontSize: 13.5,
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: _PosterShareButton(
                              key: const ValueKey('whale-island-poster-share'),
                              busy: _busy == _PosterBusyAction.share,
                              enabled: _busy == null,
                              icon: AppIcons.share,
                              label: l10n.whaleIslandPosterShare,
                              onTap: () => unawaited(_handleShare()),
                            ),
                          ),
                        ],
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

/// 3:4 collector-grade vertical Whale Island poster designed for high-DPI PNG capture.
class WhaleIslandCollectorPoster extends StatelessWidget {
  const WhaleIslandCollectorPoster({super.key, required this.data});

  static const double logicalWidth = 360;
  static const double logicalHeight = 480;

  final WhaleIslandPosterData data;

  @override
  Widget build(BuildContext context) {
    return AspectRatio(
      aspectRatio: logicalWidth / logicalHeight,
      child: FittedBox(
        fit: BoxFit.contain,
        // The poster is one fixed 360x480 artboard that gets exported as an image,
        // so it must not reflow with the phone's font size: at 2x the title, the
        // tags and the footer would all break out of a canvas that cannot grow.
        // The whole card scales with the FittedBox instead.
        child: MediaQuery.withNoTextScaling(
          child: SizedBox(
            width: logicalWidth,
            height: logicalHeight,
            child: _CollectorPosterCanvas(data: data),
          ),
        ),
      ),
    );
  }
}

class _CollectorPosterCanvas extends StatelessWidget {
  const _CollectorPosterCanvas({required this.data});

  final WhaleIslandPosterData data;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final english = Localizations.localeOf(context).languageCode != 'zh';
    final dna = data.dna;
    final islandTheme = dna.theme;
    final lit = data.starLit;
    final bgBase = Color(islandTheme.backdropArgb);
    final ambient = Color(islandTheme.ambientArgb);
    // One soft room-coloured accent, used for the dusk wash and the theme dot only.
    final accent = Color.lerp(ambient, Colors.white, lit ? 0.34 : 0.12)!;

    final handle = data.handle?.trim();
    final hasHandle = handle != null && handle.isNotEmpty;
    final dateText = data.starredAtMs != null ? _formatPosterDate(data.starredAtMs!) : null;
    final idLine = [
      if (data.isNumbered) formatWhaleIslandSerial(data.serialNo!),
      if (data.githubId != null) l10n.whaleIslandGithubIdTag(data.githubId!),
    ].join('   ·   ');
    final metaLine = lit
        ? [
            if (hasHandle) '@$handle',
            ?dateText,
            l10n.whaleIslandDaysTogether(math.max(1, data.daysTogether)),
          ].join('   ·   ')
        : l10n.whaleIslandPosterUnlitHint;

    return ClipRRect(
      key: const ValueKey('whale-island-collector-poster'),
      borderRadius: BorderRadius.circular(22),
      child: DecoratedBox(
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [
              Color.lerp(const Color(0xFF131A2B), bgBase, 0.52)!,
              Color.lerp(const Color(0xFF0C111D), bgBase, 0.26)!,
              const Color(0xFF080B14),
            ],
            stops: const [0, 0.52, 1],
          ),
        ),
        child: Stack(
          fit: StackFit.expand,
          children: [
            // A single soft wash in the room's own light, top-right.
            Positioned(
              top: -84,
              right: -60,
              child: Container(
                width: 250,
                height: 250,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  gradient: RadialGradient(colors: [ambient.withValues(alpha: 0.20), Colors.transparent]),
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 19, 20, 16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  // 1. Title, then the identifiers in one quiet mono line.
                  Text(
                    data.isNumbered ? l10n.whaleIslandNumberedTitle(data.serialNo!) : l10n.whaleIslandTitle,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w600,
                      color: Color(0xFFF8FAFC),
                      height: 1.2,
                      letterSpacing: 0.1,
                    ),
                  ),
                  if (idLine.isNotEmpty) ...[
                    const SizedBox(height: 4),
                    Text(
                      idLine,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: AppType.mono(
                        size: 9,
                        weight: FontWeight.w500,
                        color: Colors.white.withValues(alpha: 0.52),
                        height: 1.2,
                      ).copyWith(letterSpacing: 0.4),
                    ),
                  ],
                  const SizedBox(height: 14),
                  // 2. The room itself, as one clean plate.
                  Expanded(
                    child: DecoratedBox(
                      decoration: ShapeDecoration(
                        shape: Squircle.border(18),
                        shadows: [
                          BoxShadow(
                            color: Colors.black.withValues(alpha: 0.38),
                            blurRadius: 18,
                            offset: const Offset(0, 8),
                          ),
                        ],
                      ),
                      child: DecoratedBox(
                        position: DecorationPosition.foreground,
                        decoration: ShapeDecoration(
                          shape: Squircle.border(
                            18,
                            side: BorderSide(color: Colors.white.withValues(alpha: 0.13), width: 0.8),
                          ),
                        ),
                        child: Squircle.clip(
                          radius: 18,
                          child: Stack(
                            fit: StackFit.expand,
                            children: [
                              _PosterArtwork(data: data),
                              const DecoratedBox(
                                decoration: BoxDecoration(
                                  gradient: LinearGradient(
                                    begin: Alignment.topCenter,
                                    end: Alignment.bottomCenter,
                                    colors: [Color(0x00080B14), Color(0x00080B14), Color(0x59080B14)],
                                    stops: [0, 0.58, 1],
                                  ),
                                ),
                              ),
                              Positioned(
                                left: 10,
                                bottom: 10,
                                child: DecoratedBox(
                                  decoration: ShapeDecoration(
                                    color: const Color(0xFF0A0F1D).withValues(alpha: 0.56),
                                    shape: const StadiumBorder(),
                                  ),
                                  child: Padding(
                                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3.5),
                                    child: Row(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        Container(
                                          width: 5,
                                          height: 5,
                                          decoration: BoxDecoration(shape: BoxShape.circle, color: accent),
                                        ),
                                        const SizedBox(width: 5.5),
                                        Text(
                                          islandTheme.label(english: english),
                                          style: const TextStyle(
                                            fontSize: 9.2,
                                            fontWeight: FontWeight.w500,
                                            color: Color(0xFFF1F5F9),
                                            height: 1.2,
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(height: 13),
                  // 3. Who it belongs to, in the same quiet mono. It breaks at the
                  // separators rather than shrinking, so a long handle or an English
                  // date line stays the same size and keeps its tail.
                  Text(
                    metaLine,
                    key: const ValueKey('whale-island-poster-plaque'),
                    textAlign: TextAlign.center,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: AppType.mono(
                      size: 9.6,
                      weight: FontWeight.w500,
                      color: Colors.white.withValues(alpha: lit ? 0.82 : 0.62),
                      height: 1.35,
                    ).copyWith(letterSpacing: 0.3),
                  ),
                  const SizedBox(height: 12),
                  // 4. The traits this room was rolled with.
                  Wrap(
                    key: const ValueKey('whale-island-poster-dna-tags'),
                    spacing: 5,
                    runSpacing: 5,
                    alignment: WrapAlignment.center,
                    children: [
                      for (final tag in dna.summaryTags(english: english))
                        DecoratedBox(
                          decoration: ShapeDecoration(
                            color: Colors.white.withValues(alpha: 0.07),
                            shape: StadiumBorder(
                              side: BorderSide(color: Colors.white.withValues(alpha: 0.10), width: 0.65),
                            ),
                          ),
                          child: Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                            child: Text(
                              tag,
                              style: TextStyle(
                                fontSize: 9.2,
                                fontWeight: FontWeight.w500,
                                color: Colors.white.withValues(alpha: 0.80),
                                height: 1.2,
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
                  const SizedBox(height: 13),
                  Text(
                    'DSH-Go  ·  github.com/ccch1mneyyy/dsh-go',
                    textAlign: TextAlign.center,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: AppType.mono(
                      size: 8.6,
                      weight: FontWeight.w500,
                      color: Colors.white.withValues(alpha: 0.34),
                      height: 1.25,
                    ).copyWith(letterSpacing: 0.3),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _PosterArtwork extends StatelessWidget {
  const _PosterArtwork({required this.data});

  final WhaleIslandPosterData data;

  @override
  Widget build(BuildContext context) {
    final bytes = data.snapshotBytes;
    if (bytes != null && bytes.isNotEmpty) {
      return Image.memory(
        bytes,
        key: const ValueKey('whale-island-poster-snapshot'),
        fit: BoxFit.cover,
        gaplessPlayback: true,
        errorBuilder: (_, _, _) => _PosterCoverAsset(data: data),
      );
    }
    return _PosterCoverAsset(data: data);
  }
}

class _PosterCoverAsset extends StatelessWidget {
  const _PosterCoverAsset({required this.data});

  final WhaleIslandPosterData data;

  @override
  Widget build(BuildContext context) => Image.asset(
    data.coverAssetPath,
    key: const ValueKey('whale-island-poster-cover'),
    fit: BoxFit.cover,
    gaplessPlayback: true,
    errorBuilder: (_, _, _) => DecoratedBox(
      key: const ValueKey('whale-island-poster-fallback'),
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [Color(data.dna.theme.backdropArgb), Color(data.dna.theme.ambientArgb)],
        ),
      ),
    ),
  );
}

class _PosterShareButton extends StatelessWidget {
  const _PosterShareButton({
    super.key,
    required this.busy,
    required this.enabled,
    required this.icon,
    required this.label,
    required this.onTap,
  });

  final bool busy;
  final bool enabled;
  final IconData icon;
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return FilledButton.icon(
      style: FilledButton.styleFrom(
        backgroundColor: scheme.primary,
        foregroundColor: scheme.onPrimary,
        minimumSize: const Size(0, 46),
        padding: const EdgeInsets.symmetric(horizontal: 14),
        textStyle: theme.textTheme.labelLarge?.copyWith(fontSize: 13.5),
      ),
      onPressed: enabled ? onTap : null,
      icon: busy
          ? SizedBox.square(
              dimension: 15,
              child: CircularProgressIndicator(strokeWidth: 2, color: scheme.onPrimary),
            )
          : Icon(icon, size: 16),
      label: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis),
    );
  }
}

String _formatPosterDate(int utcMs) {
  final dt = DateTime.fromMillisecondsSinceEpoch(utcMs, isUtc: true).toLocal();
  final y = dt.year.toString().padLeft(4, '0');
  final m = dt.month.toString().padLeft(2, '0');
  final d = dt.day.toString().padLeft(2, '0');
  return '$y.$m.$d';
}
