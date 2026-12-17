// The Whale Island card ("鲸屿卡片"): a 3:4 sheet of paper with the room standing
// on it, the room's name in a serif, a short verse, and a stamp that carries the
// DSH Go link as a QR code. Rendered through a RepaintBoundary into a 1080×1440
// PNG for the album or the system share sheet.
//
// The room is a transparent cut-out from the 3D page (`captureWebP(…, 'cutout')`),
// so it stands on whichever of the six paper colourways the stargazer picks. The
// serif and the italic are small subsets bundled for the card
// (tool/make_whale_island_fonts.py).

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
import '../share/qr_code.dart';
import '../theme/app_icons.dart';
import '../theme/theme.dart';
import '../../whale_island/whale_island_dna.dart';

/// Where the card's stamp points.
const whaleIslandRepoUrl = 'https://github.com/ccch1mneyyy/dsh-go';

/// Bundled cut-out of a room of [theme], used when the live shot is missing.
String whaleIslandCutoutAsset(WhaleIslandTheme theme) => 'assets/whale_island/cutouts/${theme.wireId}.webp';

/// Captures a mounted [RepaintBoundary] into PNG bytes at [pixelRatio].
typedef WhaleIslandPosterCapture = Future<Uint8List> Function(GlobalKey boundaryKey, {double pixelRatio});

/// Saves rendered poster PNG bytes (returns saved location or null when cancelled).
typedef WhaleIslandPosterSaver = Future<String?> Function(Uint8List pngBytes, String fileName);

/// Shares rendered poster PNG bytes along with formatted share copy.
typedef WhaleIslandPosterSharer = Future<void> Function(Uint8List pngBytes, String fileName, String shareText);

/// Immutable inputs used to render a [WhaleIslandCollectorPoster].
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
    this.mood,
    this.snapshotBytes,
  });

  final WhaleIslandDna dna;
  final bool starLit;
  final int? serialNo;
  final int? githubId;
  final String? handle;
  final int daysTogether;
  final int? starredAtMs;

  /// The light the room was shot in; picks the sun, sun-down or moon under the
  /// title. Defaults to the room's own first mood.
  final WhaleIslandMood? mood;

  /// The live transparent cut-out from `captureWebP(…, 'cutout')`.
  /// Falls back to [cutoutAssetPath] when null or empty.
  final Uint8List? snapshotBytes;

  bool get isNumbered => starLit && serialNo != null;

  WhaleIslandMood get effectiveMood => mood ?? dna.defaultMood;

  String get cutoutAssetPath => whaleIslandCutoutAsset(dna.theme);
}

/// Deterministic export filename for a card PNG.
String whaleIslandPosterFileName(WhaleIslandPosterData data) {
  final suffix = data.isNumbered ? 'no_${data.serialNo!.toString().padLeft(5, '0')}' : 'preview';
  return 'dsh_whale_island_$suffix.png';
}

/// One paper colourway. Each room theme has its own; a card starts on its
/// room's, and the sheet offers the other five.
@immutable
class WhaleIslandCardPalette {
  const WhaleIslandCardPalette({
    required this.paper,
    required this.paperEdge,
    required this.ink,
    required this.inkSoft,
    required this.accent,
  });

  /// The middle of the sheet, and the colour its edges darken to.
  final Color paper;
  final Color paperEdge;

  /// Title and body text, then rules and secondary text.
  final Color ink;
  final Color inkSoft;

  /// Ornaments: the corner stars, the tail, the sun or moon.
  final Color accent;

  bool get dark => paper.computeLuminance() < 0.2;

  /// The stamp is a slip of light paper on every colourway, so its code is
  /// always dark on light.
  Color get stampPaper => dark ? const Color(0xFFF4ECDC) : Color.lerp(paper, Colors.white, 0.62)!;
  Color get stampInk => dark ? paper : ink;

  static WhaleIslandCardPalette of(WhaleIslandTheme theme) => switch (theme) {
    WhaleIslandTheme.creamStudio => const WhaleIslandCardPalette(
      paper: Color(0xFFF7F1E6),
      paperEdge: Color(0xFFE9DDC8),
      ink: Color(0xFF4A3A2B),
      inkSoft: Color(0xFF8B7660),
      accent: Color(0xFFB98F57),
    ),
    WhaleIslandTheme.midnightGalaxy => const WhaleIslandCardPalette(
      paper: Color(0xFF1B2342),
      paperEdge: Color(0xFF0D1328),
      ink: Color(0xFFEEDDB2),
      inkSoft: Color(0xFF9AA2C0),
      accent: Color(0xFFD8B76E),
    ),
    WhaleIslandTheme.forestLetter => const WhaleIslandCardPalette(
      paper: Color(0xFFECEFE3),
      paperEdge: Color(0xFFD7DEC9),
      ink: Color(0xFF2C4535),
      inkSoft: Color(0xFF6A7F6C),
      accent: Color(0xFFA6894A),
    ),
    WhaleIslandTheme.sunsetAmber => const WhaleIslandCardPalette(
      paper: Color(0xFFF6EAD8),
      paperEdge: Color(0xFFEAD3B6),
      ink: Color(0xFF6A2F17),
      inkSoft: Color(0xFF9A6A4C),
      accent: Color(0xFFCB843E),
    ),
    WhaleIslandTheme.deepseaCabin => const WhaleIslandCardPalette(
      paper: Color(0xFF133342),
      paperEdge: Color(0xFF09202B),
      ink: Color(0xFFDCEDEC),
      inkSoft: Color(0xFF8BAFB5),
      accent: Color(0xFFD3BB84),
    ),
    WhaleIslandTheme.sakuraLoft => const WhaleIslandCardPalette(
      paper: Color(0xFFF8EDEC),
      paperEdge: Color(0xFFEED7D8),
      ink: Color(0xFF6A3345),
      inkSoft: Color(0xFFA07382),
      accent: Color(0xFFCB8A9B),
    ),
  };
}

/// The rooms' names in English as the card sets them: the italic line beside
/// the Chinese title, and the title itself in English.
const _roomNamesEn = {
  WhaleIslandTheme.creamStudio: 'Cream & Canvas',
  WhaleIslandTheme.midnightGalaxy: 'Stars After Midnight',
  WhaleIslandTheme.forestLetter: 'Letters in the Pines',
  WhaleIslandTheme.sunsetAmber: 'Amber at Dusk',
  WhaleIslandTheme.deepseaCabin: 'Lamplight Below',
  WhaleIslandTheme.sakuraLoft: 'Tea in Blossom Haze',
};

String whaleIslandRoomNameEn(WhaleIslandTheme theme) => _roomNamesEn[theme]!;

String _verse(L10n l10n, WhaleIslandTheme theme) => switch (theme) {
  WhaleIslandTheme.creamStudio => l10n.whaleIslandCardVerseCreamStudio,
  WhaleIslandTheme.midnightGalaxy => l10n.whaleIslandCardVerseMidnightGalaxy,
  WhaleIslandTheme.forestLetter => l10n.whaleIslandCardVerseForestLetter,
  WhaleIslandTheme.sunsetAmber => l10n.whaleIslandCardVerseSunsetAmber,
  WhaleIslandTheme.deepseaCabin => l10n.whaleIslandCardVerseDeepseaCabin,
  WhaleIslandTheme.sakuraLoft => l10n.whaleIslandCardVerseSakuraLoft,
};

/// The card's serif (Noto Serif SC subset for zh/en; system serif for locales
/// whose scripts fall outside the 209-glyph subset).
const _localizedSerifFallback = <String>[
  'Noto Serif CJK JP',
  'Noto Serif CJK KR',
  'Yu Mincho',
  'Hiragino Mincho ProN',
  'Batang',
  'AppleMyungjo',
  'Malgun Gothic',
  'Georgia',
  'serif',
  'Roboto',
  'Noto Sans CJK SC',
];

TextStyle whaleIslandSerif({
  required double size,
  required Color color,
  FontWeight weight = FontWeight.w400,
  double spacing = 0,
  double height = 1.3,
  bool useSubset = true,
}) => TextStyle(
  fontFamily: useSubset ? 'WhaleIslandSerif' : 'serif',
  fontFamilyFallback: useSubset ? const ['serif'] : _localizedSerifFallback,
  fontSize: size,
  fontWeight: weight,
  color: color,
  letterSpacing: spacing,
  height: height,
);

/// The card's Latin italic (Cormorant Garamond subset for ASCII/en; system
/// serif italic for locales with accents or Cyrillic outside the subset).
TextStyle whaleIslandItalic({
  required double size,
  required Color color,
  double spacing = 0,
  double height = 1.3,
  bool useSubset = true,
}) => TextStyle(
  fontFamily: useSubset ? 'WhaleIslandItalic' : 'serif',
  fontFamilyFallback: useSubset ? const ['WhaleIslandSerif', 'serif'] : _localizedSerifFallback,
  fontStyle: FontStyle.italic,
  fontWeight: FontWeight.w500,
  fontSize: size,
  color: color,
  letterSpacing: spacing,
  height: height,
);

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

/// Opens the sheet that previews the card and saves or shares it.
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

/// The card inside a [RepaintBoundary], a row of paper colours, and Save / Share.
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

  late WhaleIslandTheme _paper = widget.data.dna.theme;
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

  String _buildShareText(L10n l10n, bool english) {
    final data = widget.data;
    final theme = data.dna.theme;
    return [
      if (data.isNumbered) l10n.whaleIslandNumberedTitle(data.serialNo!),
      english ? whaleIslandRoomNameEn(theme) : theme.labelZh,
      whaleIslandRepoUrl,
    ].join(' · ');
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
        onAction: error.code == 'permission' ? () => unawaited(media.openSettings()) : () => unawaited(_handleShare()),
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
    final english = Localizations.localeOf(context).languageCode != 'zh';
    final fileName = whaleIslandPosterFileName(widget.data);
    final shareText = _buildShareText(l10n, english);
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
    final english = Localizations.localeOf(context).languageCode != 'zh';
    final tint = Color.lerp(const Color(0xFF0D1323), Color(widget.data.dna.theme.backdropArgb), 0.36)!;

    final sheetGlass = GlassStyle(
      fill: tint.withValues(alpha: 0.80),
      fallbackFill: tint.withValues(alpha: 0.96),
      hairline: Colors.white.withValues(alpha: 0.12),
      rim: Colors.white.withValues(alpha: 0.22),
      blurSigma: 24,
      saturation: 1.2,
      hairlineWidth: 0.75,
      shadows: [BoxShadow(color: Colors.black.withValues(alpha: 0.50), blurRadius: 36, offset: const Offset(0, -6))],
    );

    final actionGlass = GlassStyle(
      fill: Colors.white.withValues(alpha: 0.10),
      fallbackFill: Color.lerp(tint, Colors.white, 0.12)!.withValues(alpha: 0.94),
      hairline: Colors.white.withValues(alpha: 0.16),
      rim: Colors.white.withValues(alpha: 0.22),
      blurSigma: 14,
      saturation: 1.15,
      hairlineWidth: 0.75,
      shadows: const [],
    );

    final mediaHeight = MediaQuery.sizeOf(context).height;
    final sheetHeight = math.min(mediaHeight * 0.92, 760.0);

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
                          color: Colors.white.withValues(alpha: 0.22),
                          shape: const StadiumBorder(),
                        ),
                      ),
                    ),
                    const SizedBox(height: 10),
                    BackdropGroup(
                      child: Row(
                        children: [
                          const SizedBox(width: 4),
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
                              dimension: 34,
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
                                child: const Center(child: Icon(AppIcons.close, size: 15, color: Color(0xFFE2E8F0))),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 14),
                    // The card at a fixed 360×480 artboard, so a 3x capture is always
                    // a crisp 1080×1440 PNG. The rounding and the shadow are the
                    // preview's: the exported image is a plain rectangle of paper.
                    Expanded(
                      child: Center(
                        child: FittedBox(
                          fit: BoxFit.contain,
                          child: DecoratedBox(
                            decoration: BoxDecoration(
                              borderRadius: BorderRadius.circular(8),
                              boxShadow: [
                                BoxShadow(
                                  color: Colors.black.withValues(alpha: 0.42),
                                  blurRadius: 28,
                                  offset: const Offset(0, 14),
                                ),
                              ],
                            ),
                            child: ClipRRect(
                              borderRadius: BorderRadius.circular(8),
                              child: RepaintBoundary(
                                key: _posterBoundaryKey,
                                child: SizedBox(
                                  width: WhaleIslandCollectorPoster.logicalWidth,
                                  height: WhaleIslandCollectorPoster.logicalHeight,
                                  child: WhaleIslandCollectorPoster(data: widget.data, paper: _paper),
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(height: 16),
                    _PaperPicker(
                      selected: _paper,
                      english: english,
                      label: l10n.whaleIslandCardPalette,
                      onSelected: (paper) {
                        if (paper == _paper) return;
                        Feel.tick();
                        setState(() => _paper = paper);
                      },
                    ),
                    const SizedBox(height: 16),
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

/// Six swatches of paper, one per room theme.
class _PaperPicker extends StatelessWidget {
  const _PaperPicker({required this.selected, required this.english, required this.label, required this.onSelected});

  final WhaleIslandTheme selected;
  final bool english;
  final String label;
  final ValueChanged<WhaleIslandTheme> onSelected;

  @override
  Widget build(BuildContext context) => Semantics(
    container: true,
    label: label,
    child: Row(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        for (final theme in WhaleIslandTheme.values)
          _PaperSwatch(
            key: ValueKey('whale-island-card-paper-${theme.wireId}'),
            palette: WhaleIslandCardPalette.of(theme),
            selected: theme == selected,
            label: theme.label(english: english),
            onTap: () => onSelected(theme),
          ),
      ],
    ),
  );
}

class _PaperSwatch extends StatelessWidget {
  const _PaperSwatch({
    super.key,
    required this.palette,
    required this.selected,
    required this.label,
    required this.onTap,
  });

  final WhaleIslandCardPalette palette;
  final bool selected;
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Semantics(
    button: true,
    selected: selected,
    label: label,
    child: GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: SizedBox.square(
        dimension: 40,
        child: Center(
          child: AnimatedContainer(
            duration: AppMotion.of(context, AppMotion.quick),
            curve: AppMotion.std,
            width: 30,
            height: 30,
            padding: const EdgeInsets.all(3),
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              border: Border.all(
                color: selected ? Colors.white.withValues(alpha: 0.92) : Colors.transparent,
                width: 1.4,
              ),
            ),
            child: CustomPaint(painter: _SwatchPainter(palette)),
          ),
        ),
      ),
    ),
  );
}

/// A round of the paper with its ink as a small crescent and its accent as a dot.
class _SwatchPainter extends CustomPainter {
  const _SwatchPainter(this.palette);

  final WhaleIslandCardPalette palette;

  @override
  void paint(Canvas canvas, Size size) {
    final r = size.shortestSide / 2;
    final c = size.center(Offset.zero);
    canvas.drawCircle(c, r, Paint()..color = palette.paper);
    canvas.save();
    canvas.clipPath(Path()..addOval(Rect.fromCircle(center: c, radius: r)));
    canvas.drawCircle(c.translate(r * 0.95, r * 0.95), r * 0.9, Paint()..color = palette.ink);
    canvas.restore();
    canvas.drawCircle(c.translate(-r * 0.22, -r * 0.22), r * 0.2, Paint()..color = palette.accent);
    canvas.drawCircle(
      c,
      r - 0.3,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 0.6
        ..color = Colors.white.withValues(alpha: 0.18),
    );
  }

  @override
  bool shouldRepaint(_SwatchPainter old) => old.palette != palette;
}

class _PosterShareButton extends StatelessWidget {
  const _PosterShareButton({
    super.key,
    required this.busy,
    required this.enabled,
    required this.label,
    required this.onTap,
  });

  final bool busy;
  final bool enabled;
  final String label;
  final VoidCallback onTap;

  static const _ink = Color(0xFF1A1D26);

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return FilledButton.icon(
      style: FilledButton.styleFrom(
        backgroundColor: const Color(0xFFF7F4EE),
        foregroundColor: _ink,
        disabledBackgroundColor: const Color(0xFFF7F4EE).withValues(alpha: 0.5),
        disabledForegroundColor: _ink.withValues(alpha: 0.6),
        minimumSize: const Size(0, 46),
        padding: const EdgeInsets.symmetric(horizontal: 14),
        shape: const RoundedSuperellipseBorder(borderRadius: AppShape.radiusMd),
        textStyle: theme.textTheme.labelLarge?.copyWith(fontSize: 13.5, fontWeight: FontWeight.w600),
      ),
      onPressed: enabled ? onTap : null,
      icon: busy
          ? const SizedBox.square(dimension: 15, child: CircularProgressIndicator(strokeWidth: 2, color: _ink))
          : const Icon(AppIcons.share, size: 16),
      label: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis),
    );
  }
}

/// The 3:4 card, drawn on a fixed 360×480 artboard and scaled to fit.
class WhaleIslandCollectorPoster extends StatelessWidget {
  const WhaleIslandCollectorPoster({super.key, required this.data, this.paper});

  static const double logicalWidth = 360;
  static const double logicalHeight = 480;

  final WhaleIslandPosterData data;

  /// Which room's paper to print on; the card's own room by default.
  final WhaleIslandTheme? paper;

  @override
  Widget build(BuildContext context) {
    return AspectRatio(
      aspectRatio: logicalWidth / logicalHeight,
      child: FittedBox(
        fit: BoxFit.contain,
        // One fixed artboard exported as an image: it must not reflow with the
        // phone's font size, so the whole card scales with the FittedBox instead.
        child: MediaQuery.withNoTextScaling(
          child: SizedBox(
            width: logicalWidth,
            height: logicalHeight,
            child: _CardCanvas(data: data, palette: WhaleIslandCardPalette.of(paper ?? data.dna.theme)),
          ),
        ),
      ),
    );
  }
}

class _CardCanvas extends StatelessWidget {
  const _CardCanvas({required this.data, required this.palette});

  final WhaleIslandPosterData data;
  final WhaleIslandCardPalette palette;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final lang = Localizations.localeOf(context).languageCode;
    final english = lang != 'zh';
    final useSubset = lang == 'zh' || lang == 'en';
    final theme = data.dna.theme;
    final ink = palette.ink;
    final soft = palette.inkSoft;

    final handle = data.handle?.trim();
    final footer = <String>[
      if (handle != null && handle.isNotEmpty) '@$handle',
      if (data.starLit) ...[
        if (data.starredAtMs case final ms?) _formatCardDate(ms),
        l10n.whaleIslandDaysTogether(math.max(1, data.daysTogether)),
      ] else
        l10n.whaleIslandPosterUnlitHint,
    ];

    final title = english
        ? Text(
            whaleIslandRoomNameEn(theme),
            key: const ValueKey('whale-island-card-title'),
            maxLines: 1,
            style: whaleIslandItalic(size: 35, color: ink, spacing: 0.2, height: 1.1),
          )
        : Text(
            theme.labelZh,
            key: const ValueKey('whale-island-card-title'),
            maxLines: 1,
            style: whaleIslandSerif(size: 36, color: ink, weight: FontWeight.w600, spacing: 5, height: 1.2),
          );

    // Its own text style, so the card looks the same wherever it is mounted
    // (inside a Scaffold or not) and every export is the same picture.
    return DefaultTextStyle(
      style: whaleIslandSerif(size: 11, color: ink, useSubset: useSubset),
      child: DecoratedBox(
        key: const ValueKey('whale-island-collector-poster'),
        decoration: BoxDecoration(color: palette.paper),
        child: Stack(
          children: [
            Positioned.fill(child: CustomPaint(painter: _PaperPainter(palette))),
            // Header: number · tail · the room's name in the other script.
            Positioned(
              left: 30,
              right: 30,
              top: 30,
              height: 16,
              child: Row(
                children: [
                  ConstrainedBox(
                    constraints: BoxConstraints(maxWidth: english ? 128 : 120),
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      alignment: Alignment.centerLeft,
                      child: Text(
                        data.isNumbered
                            ? l10n.whaleIslandNumberedTitle(data.serialNo!)
                            : l10n.whaleIslandCardUnnumbered,
                        key: const ValueKey('whale-island-card-number'),
                        style: whaleIslandSerif(
                          size: 10.5,
                          color: ink,
                          weight: FontWeight.w600,
                          spacing: useSubset ? 1.2 : 0.4,
                          useSubset: useSubset,
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: _Hairline(color: soft, fadeTo: Alignment.centerLeft),
                  ),
                  const SizedBox(width: 7),
                  CustomPaint(size: const Size(22, 14), painter: _TailPainter(palette.accent)),
                  const SizedBox(width: 7),
                  Expanded(
                    child: _Hairline(color: soft, fadeTo: Alignment.centerRight),
                  ),
                  const SizedBox(width: 10),
                  if (english)
                    Text(theme.labelZh, style: whaleIslandSerif(size: 10.5, color: ink, spacing: 1.6))
                  else
                    Text(whaleIslandRoomNameEn(theme), style: whaleIslandItalic(size: 12.5, color: ink, spacing: 0.3)),
                ],
              ),
            ),
            Positioned(
              left: 24,
              right: 24,
              top: 50,
              height: 46,
              child: Center(
                child: FittedBox(fit: BoxFit.scaleDown, child: title),
              ),
            ),
            Positioned(
              left: 70,
              right: 70,
              top: 97,
              height: 18,
              child: CustomPaint(painter: _HorizonPainter(palette, data.effectiveMood)),
            ),
            // The room itself, standing on the paper.
            Positioned(left: 20, right: 20, top: 114, height: 256, child: _CardArtwork(data: data)),
            // Postmark waves, tucked under the stamp's edge.
            Positioned(
              right: 78,
              top: 352,
              width: 48,
              height: 15,
              child: CustomPaint(painter: _WavesPainter(soft.withValues(alpha: palette.dark ? 0.55 : 0.45))),
            ),
            Positioned(right: 26, top: 318, child: _Stamp(palette: palette)),
            Positioned(
              left: 28,
              width: 240,
              top: 384,
              child: Text(
                _verse(l10n, theme),
                key: const ValueKey('whale-island-card-verse'),
                textAlign: TextAlign.center,
                maxLines: 3,
                style: switch (lang) {
                  'zh' => whaleIslandSerif(size: 11.5, color: ink.withValues(alpha: 0.86), spacing: 2.2, height: 1.85),
                  'en' => whaleIslandItalic(size: 13, color: ink.withValues(alpha: 0.86), height: 1.45),
                  'ja' || 'ko' => whaleIslandSerif(
                    size: 11.5,
                    color: ink.withValues(alpha: 0.86),
                    spacing: 1.2,
                    height: 1.75,
                    useSubset: false,
                  ),
                  _ => whaleIslandItalic(size: 12.5, color: ink.withValues(alpha: 0.86), height: 1.45, useSubset: false),
                },
              ),
            ),
            Positioned(
              left: 92,
              right: 92,
              top: 430,
              height: 8,
              child: Row(
                children: [
                  Expanded(
                    child: _Hairline(color: soft, fadeTo: Alignment.centerLeft),
                  ),
                  const SizedBox(width: 8),
                  CustomPaint(size: const Size(8, 8), painter: _SparklePainter(palette.accent)),
                  const SizedBox(width: 8),
                  Expanded(
                    child: _Hairline(color: soft, fadeTo: Alignment.centerRight),
                  ),
                ],
              ),
            ),
            Positioned(
              left: 30,
              right: 30,
              top: 443,
              height: 15,
              child: Row(
                key: const ValueKey('whale-island-poster-plaque'),
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  for (final (i, item) in footer.indexed) ...[
                    if (i > 0)
                      Padding(
                        padding: EdgeInsets.symmetric(horizontal: useSubset ? 12 : 8),
                        child: SizedBox(width: 0.6, height: 9, child: ColoredBox(color: soft.withValues(alpha: 0.7))),
                      ),
                    // Only the handle gives way when multiple items share the row; a solo hint scales down to fit.
                    if (i == 0 && footer.length > 1)
                      Flexible(child: _footerText(item, ink, useSubset: useSubset))
                    else if (footer.length == 1)
                      Flexible(
                        child: FittedBox(
                          fit: BoxFit.scaleDown,
                          child: _footerText(item, ink, useSubset: useSubset),
                        ),
                      )
                    else if (!useSubset)
                      ConstrainedBox(
                        constraints: BoxConstraints(maxWidth: i == footer.length - 1 ? 130 : 100),
                        child: FittedBox(
                          fit: BoxFit.scaleDown,
                          child: _footerText(item, ink, useSubset: useSubset),
                        ),
                      )
                    else
                      _footerText(item, ink, useSubset: useSubset),
                  ],
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

Text _footerText(String text, Color ink, {bool useSubset = true}) => Text(
  text,
  maxLines: 1,
  overflow: TextOverflow.ellipsis,
  style: whaleIslandSerif(size: 10.5, color: ink.withValues(alpha: 0.82), spacing: 0.9, useSubset: useSubset),
);

class _CardArtwork extends StatelessWidget {
  const _CardArtwork({required this.data});

  final WhaleIslandPosterData data;

  @override
  Widget build(BuildContext context) {
    final bytes = data.snapshotBytes;
    final fallback = Image.asset(
      data.cutoutAssetPath,
      key: const ValueKey('whale-island-poster-cover'),
      fit: BoxFit.contain,
      gaplessPlayback: true,
      // No room at all reads better than a broken one: the paper stays clean.
      errorBuilder: (_, _, _) => const SizedBox.expand(),
    );
    if (bytes == null || bytes.isEmpty) return fallback;
    return Image.memory(
      bytes,
      key: const ValueKey('whale-island-poster-snapshot'),
      fit: BoxFit.contain,
      gaplessPlayback: true,
      errorBuilder: (_, _, _) => fallback,
    );
  }
}

/// The stamp: a slip of perforated paper with the DSH Go link as a QR code.
class _Stamp extends StatelessWidget {
  const _Stamp({required this.palette});

  final WhaleIslandCardPalette palette;

  static const width = 62.0;
  static const height = 76.0;

  @override
  Widget build(BuildContext context) => Transform.rotate(
    angle: 0.06,
    child: SizedBox(
      key: const ValueKey('whale-island-card-stamp'),
      width: width,
      height: height,
      child: CustomPaint(
        painter: _StampPainter(palette),
        child: Column(
          children: [
            const SizedBox(height: 7),
            QrCodeView(
              data: whaleIslandRepoUrl,
              size: 50,
              quietZone: 2,
              color: palette.stampInk,
              background: palette.stampPaper,
            ),
            const SizedBox(height: 3),
            Text(
              'DSH Go',
              style: whaleIslandItalic(size: 9, color: palette.stampInk.withValues(alpha: 0.85), spacing: 0.4),
            ),
          ],
        ),
      ),
    ),
  );
}

class _StampPainter extends CustomPainter {
  const _StampPainter(this.palette);

  final WhaleIslandCardPalette palette;

  @override
  void paint(Canvas canvas, Size size) {
    // Perforations: half-round bites every few points along each edge.
    const bite = 1.7;
    const step = 5.6;
    final body = Path()..addRect(Offset.zero & size);
    final holes = Path();
    void edge(Offset from, Offset to) {
      final length = (to - from).distance;
      final n = (length / step).floor();
      final pad = (length - n * step) / 2 + step / 2;
      final dir = (to - from) / length;
      for (var i = 0; i < n; i++) {
        holes.addOval(Rect.fromCircle(center: from + dir * (pad + i * step), radius: bite));
      }
    }

    edge(Offset.zero, Offset(size.width, 0));
    edge(Offset(0, size.height), Offset(size.width, size.height));
    edge(Offset.zero, Offset(0, size.height));
    edge(Offset(size.width, 0), Offset(size.width, size.height));
    final stamp = Path.combine(PathOperation.difference, body, holes);

    canvas.drawShadow(stamp, Colors.black.withValues(alpha: palette.dark ? 0.7 : 0.4), 2.2, false);
    canvas.drawPath(stamp, Paint()..color = palette.stampPaper);
    canvas.drawRect(
      (Offset.zero & size).deflate(4.2),
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 0.5
        ..color = palette.stampInk.withValues(alpha: 0.28),
    );
  }

  @override
  bool shouldRepaint(_StampPainter old) => old.palette != palette;
}

/// A rule that fades out toward [fadeTo].
class _Hairline extends StatelessWidget {
  const _Hairline({required this.color, required this.fadeTo});

  final Color color;
  final Alignment fadeTo;

  @override
  Widget build(BuildContext context) => SizedBox(
    height: 0.7,
    child: DecoratedBox(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: fadeTo,
          end: -fadeTo,
          colors: [color.withValues(alpha: 0), color.withValues(alpha: 0.6)],
        ),
      ),
    ),
  );
}

/// The paper: a soft vignette, a little grain, a double frame with a star at
/// each corner, and low hills along the bottom.
class _PaperPainter extends CustomPainter {
  const _PaperPainter(this.palette);

  final WhaleIslandCardPalette palette;

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    canvas.drawRect(
      rect,
      Paint()
        ..shader = RadialGradient(
          center: const Alignment(0, -0.25),
          radius: 0.95,
          colors: [
            Color.lerp(palette.paper, Colors.white, palette.dark ? 0.04 : 0.18)!,
            palette.paper,
            palette.paperEdge,
          ],
          stops: const [0, 0.55, 1],
        ).createShader(rect),
    );

    // Grain: fixed seed, so every export of a card is the same picture.
    final random = math.Random(20261210);
    final dark = <Offset>[];
    final light = <Offset>[];
    for (var i = 0; i < 2600; i++) {
      final p = Offset(random.nextDouble() * size.width, random.nextDouble() * size.height);
      (i.isEven ? dark : light).add(p);
    }
    canvas.drawPoints(
      ui.PointMode.points,
      dark,
      Paint()
        ..strokeWidth = 0.55
        ..strokeCap = StrokeCap.round
        ..color = palette.ink.withValues(alpha: palette.dark ? 0.10 : 0.06),
    );
    canvas.drawPoints(
      ui.PointMode.points,
      light,
      Paint()
        ..strokeWidth = 0.55
        ..strokeCap = StrokeCap.round
        ..color = Colors.white.withValues(alpha: palette.dark ? 0.05 : 0.22),
    );

    // Hills, inside the frame.
    final inner = rect.deflate(12);
    canvas.save();
    canvas.clipRect(inner);
    final base = inner.bottom;
    Path hills(List<double> ys, double depth) {
      final path = Path()..moveTo(inner.left, base);
      final stepX = inner.width / (ys.length - 1);
      path.lineTo(inner.left, base - ys.first * depth);
      for (var i = 1; i < ys.length; i++) {
        final x0 = inner.left + stepX * (i - 1);
        final x1 = inner.left + stepX * i;
        path.cubicTo(
          x0 + stepX * 0.5,
          base - ys[i - 1] * depth,
          x1 - stepX * 0.5,
          base - ys[i] * depth,
          x1,
          base - ys[i] * depth,
        );
      }
      return path
        ..lineTo(inner.right, base)
        ..close();
    }

    final hillInk = palette.dark ? Colors.black : palette.inkSoft;
    canvas.drawPath(
      hills(const [0.35, 0.7, 0.45, 0.95, 0.6, 0.4, 0.8, 0.5], 30),
      Paint()..color = hillInk.withValues(alpha: palette.dark ? 0.16 : 0.07),
    );
    canvas.drawPath(
      hills(const [0.5, 0.3, 0.65, 0.4, 0.75, 0.55, 0.3, 0.6], 17),
      Paint()..color = hillInk.withValues(alpha: palette.dark ? 0.2 : 0.08),
    );
    canvas.restore();

    // Double frame.
    final outer = rect.deflate(12);
    final frame = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 0.8
      ..color = palette.inkSoft.withValues(alpha: 0.55);
    canvas.drawRect(outer, frame);
    canvas.drawRect(
      rect.deflate(15.5),
      frame
        ..strokeWidth = 0.45
        ..color = palette.inkSoft.withValues(alpha: 0.35),
    );
    // A star on each corner, on a disc of paper that breaks the lines.
    final cut = Paint()..color = palette.paperEdge;
    for (final corner in [outer.topLeft, outer.topRight, outer.bottomLeft, outer.bottomRight]) {
      canvas.drawCircle(corner, 5.2, cut);
      _paintSparkle(canvas, corner, 5, palette.accent);
    }
  }

  @override
  bool shouldRepaint(_PaperPainter old) => old.palette != palette;
}

void _paintSparkle(Canvas canvas, Offset c, double r, Color color) {
  final k = r * 0.16;
  final path = Path()
    ..moveTo(c.dx, c.dy - r)
    ..quadraticBezierTo(c.dx + k, c.dy - k, c.dx + r, c.dy)
    ..quadraticBezierTo(c.dx + k, c.dy + k, c.dx, c.dy + r)
    ..quadraticBezierTo(c.dx - k, c.dy + k, c.dx - r, c.dy)
    ..quadraticBezierTo(c.dx - k, c.dy - k, c.dx, c.dy - r)
    ..close();
  canvas.drawPath(path, Paint()..color = color);
}

class _SparklePainter extends CustomPainter {
  const _SparklePainter(this.color);

  final Color color;

  @override
  void paint(Canvas canvas, Size size) => _paintSparkle(canvas, size.center(Offset.zero), size.shortestSide / 2, color);

  @override
  bool shouldRepaint(_SparklePainter old) => old.color != color;
}

/// A whale's tail rising out of the water: a stem, two flukes with a notch
/// between them, and a splash either side.
class _TailPainter extends CustomPainter {
  const _TailPainter(this.color);

  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width;
    final h = size.height - 2.2;
    final tail = Path()
      ..moveTo(w * 0.44, h)
      ..cubicTo(w * 0.46, h * 0.78, w * 0.47, h * 0.62, w * 0.42, h * 0.52)
      ..cubicTo(w * 0.3, h * 0.42, w * 0.1, h * 0.4, w * 0.01, h * 0.1)
      ..cubicTo(w * 0.17, h * 0.2, w * 0.36, h * 0.12, w * 0.5, h * 0.32)
      ..cubicTo(w * 0.64, h * 0.12, w * 0.83, h * 0.2, w * 0.99, h * 0.1)
      ..cubicTo(w * 0.9, h * 0.4, w * 0.7, h * 0.42, w * 0.58, h * 0.52)
      ..cubicTo(w * 0.53, h * 0.62, w * 0.54, h * 0.78, w * 0.56, h)
      ..close();
    canvas.drawPath(tail, Paint()..color = color);
    final splash = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 0.8
      ..strokeCap = StrokeCap.round
      ..color = color.withValues(alpha: 0.75);
    final y = size.height - 0.8;
    for (final (from, to) in [(0.14, 0.38), (0.62, 0.86)]) {
      canvas.drawPath(
        Path()
          ..moveTo(w * from, y)
          ..quadraticBezierTo(w * (from + to) / 2, y - 1.8, w * to, y),
        splash,
      );
    }
  }

  @override
  bool shouldRepaint(_TailPainter old) => old.color != color;
}

/// The line under the title, with the light the room was shot in: the moon at
/// night, the sun going down at sunset, the sun up in the morning.
class _HorizonPainter extends CustomPainter {
  const _HorizonPainter(this.palette, this.mood);

  final WhaleIslandCardPalette palette;
  final WhaleIslandMood mood;

  @override
  void paint(Canvas canvas, Size size) {
    final y = size.height * 0.62;
    final line = Paint()
      ..shader = LinearGradient(
        colors: [
          palette.inkSoft.withValues(alpha: 0),
          palette.inkSoft.withValues(alpha: 0.7),
          palette.inkSoft.withValues(alpha: 0.7),
          palette.inkSoft.withValues(alpha: 0),
        ],
        stops: const [0, 0.3, 0.7, 1],
      ).createShader(Rect.fromLTWH(0, y - 1, size.width, 2))
      ..strokeWidth = 0.7;
    canvas.drawLine(Offset(0, y), Offset(size.width, y), line);

    final cx = size.width * 0.64;
    const r = 6.5;
    final glow = Paint()
      ..shader = RadialGradient(colors: [palette.accent.withValues(alpha: 0.30), palette.accent.withValues(alpha: 0)])
          .createShader(Rect.fromCircle(center: Offset(cx, y - 2), radius: r * 3));
    canvas.drawCircle(Offset(cx, y - 2), r * 3, glow);
    final fill = Paint()..color = palette.accent;
    switch (mood) {
      case WhaleIslandMood.sunset:
        canvas.save();
        canvas.clipRect(Rect.fromLTRB(cx - r - 1, y - r - 1, cx + r + 1, y - 0.6));
        canvas.drawCircle(Offset(cx, y), r, fill);
        canvas.restore();
      case WhaleIslandMood.morning:
        canvas.drawCircle(Offset(cx, y - r - 2.5), r * 0.82, fill);
      case WhaleIslandMood.night:
        final moon = Path.combine(
          PathOperation.difference,
          Path()..addOval(Rect.fromCircle(center: Offset(cx, y - r - 2), radius: r * 0.85)),
          Path()..addOval(Rect.fromCircle(center: Offset(cx + r * 0.45, y - r - 3.6), radius: r * 0.72)),
        );
        canvas.drawPath(moon, fill);
        _paintSparkle(canvas, Offset(cx + r * 1.9, y - r * 2.1), 1.8, palette.accent);
    }
    // The reflection: three short strokes under the line.
    final reflection = Paint()
      ..strokeWidth = 0.8
      ..strokeCap = StrokeCap.round
      ..color = palette.accent.withValues(alpha: mood == WhaleIslandMood.night ? 0.5 : 0.75);
    for (final (dy, half) in [(2.6, 5.0), (4.8, 3.4), (7.0, 1.8)]) {
      canvas.drawLine(Offset(cx - half, y + dy), Offset(cx + half, y + dy), reflection);
    }
  }

  @override
  bool shouldRepaint(_HorizonPainter old) => old.palette != palette || old.mood != mood;
}

/// The wavy cancellation lines of a postmark.
class _WavesPainter extends CustomPainter {
  const _WavesPainter(this.color);

  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 0.65
      ..strokeCap = StrokeCap.round
      ..color = color;
    const lines = 4;
    for (var i = 0; i < lines; i++) {
      final y = 1.5 + i * (size.height - 3) / (lines - 1);
      final path = Path()..moveTo(0, y);
      for (var x = 0.0; x <= size.width; x += 1) {
        path.lineTo(x, y + math.sin(x / size.width * math.pi * 3.2) * 1.5);
      }
      canvas.drawPath(path, paint);
    }
  }

  @override
  bool shouldRepaint(_WavesPainter old) => old.color != color;
}

String _formatCardDate(int utcMs) {
  final dt = DateTime.fromMillisecondsSinceEpoch(utcMs, isUtc: true).toLocal();
  final y = dt.year.toString().padLeft(4, '0');
  final m = dt.month.toString().padLeft(2, '0');
  final d = dt.day.toString().padLeft(2, '0');
  return '$y.$m.$d';
}
