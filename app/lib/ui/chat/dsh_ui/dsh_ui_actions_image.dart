// A dsh-ui card, chart, plot or table as a picture to save or share.
//
// The picture is never the widget on screen (it may be halfway through
// growing in): a still copy is built off screen, in the context of the piece
// it copies (an [OverlayPortal]: so a live card's edits, an answered card's
// choice, a plugin's colours and the theme are all as shown), with
// animations off, then rasterised once at up to 3× and dropped.

import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';

import '../../../state/app_info.dart';
import '../../theme/theme.dart';
import 'dsh_ui_style.dart';

/// Inside a picture being drawn: pieces leave out their full-screen key and
/// their long-press.
class DshUiPictureScope extends InheritedWidget {
  const DshUiPictureScope({super.key, this.seeds = const {}, required super.child});

  /// What the widgets on screen hold and have not sent ([DshUiPictureSeed]),
  /// by [DshUiPictureSeed.pictureKey]: their copies start from it.
  final Map<String, Object?> seeds;

  static bool drawing(BuildContext context) => context.getInheritedWidgetOfExactType<DshUiPictureScope>() != null;

  /// The seed for the copy of [key]'s widget; null outside a picture or when
  /// it had none. Fine to call from initState (no dependency).
  static Object? seedOf(BuildContext context, String key) =>
      context.getInheritedWidgetOfExactType<DshUiPictureScope>()?.seeds[key];

  @override
  bool updateShouldNotify(DshUiPictureScope old) => false;
}

/// A widget's state that holds something shown but not sent (a multi-choice
/// card's ticked options): a picture's copy of it starts from [pictureSeed].
abstract interface class DshUiPictureSeed {
  /// Its node's path: unique in its card.
  String get pictureKey;

  Object? get pictureSeed;
}

/// The seeds of every [DshUiPictureSeed] under [context].
Map<String, Object?> dshUiPictureSeeds(BuildContext context) {
  final seeds = <String, Object?>{};
  void visit(Element element) {
    if (element case StatefulElement(:final DshUiPictureSeed state)) seeds[state.pictureKey] = state.pictureSeed;
    element.visitChildren(visit);
  }

  context.visitChildElements(visit);
  return seeds;
}

/// Pixel ratio for a picture of [size]: 3×, less for one so big it would
/// pass 4096 px either way.
double dshUiPictureRatio(Size size) => math.min(3, _maxPixels / math.max(size.width, size.height));

const _maxPixels = 4096.0;

/// What a saved or shared picture shows: [child] under [title] on the card's
/// own colour, with room round it and [footer] small at the foot.
class DshUiPicture extends StatelessWidget {
  const DshUiPicture({super.key, required this.child, this.title, this.footer = AppInfo.name});

  final Widget child;
  final String? title;

  /// A quiet line at the foot (the app's name); null leaves it out.
  final String? footer;

  /// Room round the content, each side.
  static const padding = 20.0;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final footer = this.footer;
    return ColoredBox(
      color: context.dshUiCardSurface,
      child: Padding(
        padding: const EdgeInsets.all(padding),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (title case final title?) ...[
              Text(title, style: theme.textTheme.titleMedium?.copyWith(color: theme.colorScheme.onSurface)),
              const SizedBox(height: 12),
            ],
            child,
            if (footer != null) ...[
              const SizedBox(height: 16),
              Text(
                footer,
                textAlign: TextAlign.end,
                style: theme.textTheme.labelSmall?.copyWith(color: DshColors.of(context).textTertiary),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// How much further than its box the first sideways scroll under [context]
/// runs (a wide table): a picture of the piece is made that much wider, so
/// it shows every column.
double dshUiSidewaysOverflow(BuildContext context) {
  var extra = 0.0;
  void visit(Element element) {
    if (element case StatefulElement(:final ScrollableState state)
        when state.position.axis == Axis.horizontal && state.position.hasContentDimensions) {
      extra = math.max(extra, state.position.maxScrollExtent);
    }
    element.visitChildren(visit);
  }

  context.visitChildElements(visit);
  return extra;
}

/// Takes pictures of widgets in this state's own context. Put
/// [withPictures] round what the state builds.
mixin DshUiPictureTaker<T extends StatefulWidget> on State<T> {
  final _portal = OverlayPortalController();
  ({GlobalKey key, Widget picture, double width, Map<String, Object?> seeds})? _shot;

  /// One picture at a time; a second waits for the first.
  Future<void> _queue = Future.value();

  Widget withPictures(Widget child) =>
      OverlayPortal(controller: _portal, overlayChildBuilder: _offscreen, child: child);

  Widget _offscreen(BuildContext context) {
    final shot = _shot!;
    final media = MediaQuery.of(context);
    return Positioned(
      // Just past the screen's right edge: painted (a picture needs that),
      // never seen. As tall as it needs to be.
      left: media.size.width,
      top: 0,
      width: shot.width,
      child: IgnorePointer(
        child: ExcludeSemantics(
          child: MediaQuery(
            data: media.copyWith(disableAnimations: true),
            child: DshUiPictureScope(
              seeds: shot.seeds,
              child: RepaintBoundary(key: shot.key, child: shot.picture),
            ),
          ),
        ),
      ),
    );
  }

  /// [picture] drawn [width] wide and encoded as PNG; widgets in it that
  /// hold unsent choices start from [seeds] ([dshUiPictureSeeds]).
  Future<Uint8List> takePicture(Widget picture, {required double width, Map<String, Object?> seeds = const {}}) {
    final taken = _queue.then((_) => _take(picture, width, seeds));
    _queue = taken.then<void>((_) {}, onError: (_) {});
    return taken;
  }

  Future<Uint8List> _take(Widget picture, double width, Map<String, Object?> seeds) async {
    if (!mounted || Overlay.maybeOf(context) == null) throw StateError('nowhere to draw the picture');
    final key = GlobalKey();
    setState(() => _shot = (key: key, picture: picture, width: width, seeds: seeds));
    _portal.show();
    try {
      await WidgetsBinding.instance.endOfFrame;
      final boundary = key.currentContext?.findRenderObject();
      if (boundary is! RenderRepaintBoundary) throw StateError('the picture was not drawn');
      final image = await boundary.toImage(pixelRatio: dshUiPictureRatio(boundary.size));
      try {
        final png = await image.toByteData(format: ui.ImageByteFormat.png);
        if (png == null) throw StateError('PNG encoding failed');
        return png.buffer.asUint8List();
      } finally {
        image.dispose();
      }
    } finally {
      if (mounted) {
        _portal.hide();
        setState(() => _shot = null);
      }
    }
  }
}
