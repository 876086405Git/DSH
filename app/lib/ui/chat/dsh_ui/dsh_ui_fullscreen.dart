// Full-screen viewing of a dsh-ui chart, function plot or table.
//
// Wiring (in `DshUiNodeView`): wrap the piece as drawn in the card.
//
//   DshUiExpandable(node: node, title: cardTitle, child: <the chart / plot / table widget>)
//
// It puts a small key just above [child]'s top-right corner (in a band of
// [DshUiExpandable.band] it adds on top, so the key never sits on a chart's
// legend or unit or a table's header) that opens the piece full screen; where
// full screen adds nothing ([dshUiExpands]: small tables, donuts, gauges,
// anything else) there is no key and no band. [child] stays at the same place
// in the tree either way, so a live table that grows past the limit keeps its
// scroll. The key takes a tap only: a drag that starts on it still reaches
// the chart's readout.
// [dshUiOpenFullscreen] opens a node from anywhere else (a menu, a test).
//
// Full screen the piece grows out of where it was in the card (reduced
// motion: there at once) onto a page of the card's own colour, a close key
// top left, save and share keys top right (a picture of the piece as the
// card draws it, see `dsh_ui_actions_image.dart`). A plot can be zoomed and panned, its formulas sampled again for
// what is shown ([DshUiPlotZoom]); a long category chart scrolls sideways
// and pinches ([DshUiChartFull]); a table scrolls both ways under a pinned
// header row and first column ([DshUiTableFull]). What is shown is the node
// as it was when opened: a live card's edits do not reach the open page.

import 'dart:async';
import 'dart:typed_data';
import 'dart:ui' show lerpDouble;

import 'package:flutter/material.dart';

import '../../../feel/feel.dart';
import '../../../l10n/l10n.dart';
import '../../common/side_insets.dart';
import '../../shell/page_frame.dart' show GlassIconButton;
import '../../theme/app_icons.dart';
import '../../theme/theme.dart';
import '../widgets/image_actions.dart' show GallerySaveButton, shareImageFile;
import 'dsh_ui_actions_image.dart';
import 'dsh_ui_fullscreen_chart.dart';
import 'dsh_ui_fullscreen_table.dart';
import 'dsh_ui_model.dart';
import 'dsh_ui_plot.dart';
import 'dsh_ui_plugin_styles.dart';
import 'dsh_ui_style.dart';
import 'dsh_ui_widgets.dart' show DshUiNodeView;

/// Whether [node] is worth a full-screen page: every plot (zoom is new
/// there), charts but donuts and gauges (already whole in the card), tables
/// of more than 3 columns or 6 rows.
bool dshUiExpands(DshUiNode node) => switch (node) {
  DshUiPlot() => true,
  DshUiChart(:final kind) => kind != DshUiChartKind.donut && kind != DshUiChartKind.gauge,
  DshUiTable(:final columns, :final rows) => columns.length > 3 || rows.length > 6,
  _ => false,
};

/// [child] (a chart, plot or table as drawn in the card) with a quiet key
/// above its top-right corner that opens [node] full screen under [title]
/// (the card's title, if any). Where [dshUiExpands] says no, [child] as it
/// is (the key and its band come and go round it, [child] keeps its state).
class DshUiExpandable extends StatelessWidget {
  const DshUiExpandable({super.key, required this.node, required this.child, this.title});

  final DshUiNode node;
  final Widget child;
  final String? title;

  /// Room the key takes above [child]: a piece's first line (a chart's key
  /// and unit, a table's header) runs to its right edge, so the key never
  /// sits on it. The whole chip is inside it: a touch only reaches what lies
  /// inside its box, so a chip reaching into the gap above would not take a
  /// tap on its top.
  static const band = 28.0;

  @override
  Widget build(BuildContext context) {
    final expands = dshUiExpands(node);
    return Stack(
      clipBehavior: Clip.none,
      // [child] is laid out as if the Stack were not there.
      fit: StackFit.passthrough,
      children: [
        Padding(
          padding: EdgeInsets.only(top: expands ? band : 0),
          child: child,
        ),
        if (expands)
          Positioned(
            top: 0,
            right: 0,
            child: _ExpandKey(onTap: () => unawaited(dshUiOpenFullscreen(context, node, title: title))),
          ),
      ],
    );
  }
}

/// A 26 chip in a 44 square of touch. The square lets a pointer through to
/// what is under it as well: a tap ends here (it joined first), a drag goes
/// on to the chart.
class _ExpandKey extends StatefulWidget {
  const _ExpandKey({required this.onTap});

  final VoidCallback onTap;

  static const touch = 44.0;
  static const chip = 26.0;

  @override
  State<_ExpandKey> createState() => _ExpandKeyState();
}

class _ExpandKeyState extends State<_ExpandKey> {
  bool _down = false;

  void _press(bool down) {
    if (down != _down) setState(() => _down = down);
  }

  @override
  Widget build(BuildContext context) {
    return Semantics(
      container: true,
      button: true,
      label: context.l10n.viewFullOpen,
      onTap: widget.onTap,
      child: GestureDetector(
        behavior: HitTestBehavior.translucent,
        onTapDown: (_) => _press(true),
        onTapUp: (_) => _press(false),
        onTapCancel: () => _press(false),
        onTap: widget.onTap,
        child: SizedBox.square(
          dimension: _ExpandKey.touch,
          child: Align(
            alignment: Alignment.topRight,
            child: IgnorePointer(
              child: AnimatedScale(
                scale: _down ? 0.9 : 1,
                duration: AppMotion.of(context, AppMotion.press),
                curve: AppMotion.std,
                child: Container(
                  width: _ExpandKey.chip,
                  height: _ExpandKey.chip,
                  decoration: ShapeDecoration(color: context.dshUiWell, shape: const CircleBorder()),
                  child: Icon(AppIcons.fullscreen, size: 14, color: DshColors.of(context).textTertiary),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Opens [node] full screen, growing out of [context]'s box, under [title].
/// Completes when the page is closed.
Future<void> dshUiOpenFullscreen(BuildContext context, DshUiNode node, {String? title}) {
  final navigator = Navigator.of(context, rootNavigator: true);
  // A plugin view's colours and chart palette come along.
  final styles = context.findAncestorWidgetOfExactType<DshUiPluginStyles>();
  Rect? locate() {
    if (!context.mounted) return null;
    final box = context.findRenderObject();
    final overlay = navigator.overlay?.context.findRenderObject();
    if (box is! RenderBox || !box.attached || !box.hasSize || overlay is! RenderBox) return null;
    return box.localToGlobal(Offset.zero, ancestor: overlay) & box.size;
  }

  Feel.tap();
  return navigator.push(
    _FullscreenRoute(
      locate: locate,
      surface: context.dshUiCardSurface,
      forward: AppMotion.of(context, AppMotion.push),
      reverse: AppMotion.of(context, AppMotion.standard),
      builder: (_) {
        final page = _FullscreenPage(node: node, title: title);
        return styles == null
            ? page
            : DshUiPluginStyles(view: styles.view, compact: styles.compact, boundary: false, child: page);
      },
    ),
  );
}

class _FullscreenRoute extends PageRoute<void> {
  _FullscreenRoute({
    required this.locate,
    required this.surface,
    required this.builder,
    required this.forward,
    required this.reverse,
  });

  /// Where the piece is in the card now; null once it is gone.
  final Rect? Function() locate;
  final Color surface;
  final WidgetBuilder builder;
  final Duration forward;
  final Duration reverse;

  /// The box it grows from, and on the way out shrinks back to.
  Rect? _source;

  /// Popped: the box is looked up again every frame on the way out. The
  /// chat under this page was not laid out while covered (the phone may
  /// have turned meanwhile); it is again from the first frame back, and the
  /// first frames are all but the whole screen anyway.
  bool _leaving = false;

  Rect? _sourceNow() {
    if (_leaving) _source = locate();
    return _source;
  }

  @override
  void install() {
    _source = locate();
    super.install();
  }

  @override
  bool didPop(void result) {
    _leaving = true;
    return super.didPop(result);
  }

  @override
  Duration get transitionDuration => forward;

  @override
  Duration get reverseTransitionDuration => reverse;

  @override
  bool get opaque => true;

  @override
  bool get maintainState => true;

  @override
  Color? get barrierColor => null;

  @override
  String? get barrierLabel => null;

  @override
  Widget buildPage(BuildContext context, Animation<double> animation, Animation<double> secondaryAnimation) =>
      builder(context);

  @override
  Widget buildTransitions(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) => _Grow(animation: animation, source: _sourceNow, surface: surface, child: child);
}

/// The page growing out of the card: a panel of the card's colour opens from
/// the piece's box to the screen while the page fades in on it, settling
/// from a little smaller. Back out, the same in reverse and quicker. Only
/// clip, transform and opacity change per frame; the page is laid out once.
class _Grow extends StatefulWidget {
  const _Grow({required this.animation, required this.source, required this.surface, required this.child});

  final Animation<double> animation;
  final Rect? Function() source;
  final Color surface;
  final Widget child;

  @override
  State<_Grow> createState() => _GrowState();
}

class _GrowState extends State<_Grow> {
  static const _panel = Interval(0, 0.2);
  static const _content = Interval(0.3, 0.9);

  late final CurvedAnimation _t = CurvedAnimation(
    parent: widget.animation,
    curve: AppMotion.enter,
    reverseCurve: AppMotion.exit.flipped,
  );

  @override
  void dispose() {
    _t.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final page = RepaintBoundary(child: widget.child);
    return AnimatedBuilder(
      animation: _t,
      child: page,
      builder: (context, child) {
        final t = _t.value;
        final surface = ColoredBox(color: widget.surface);
        if (t >= 1) return Stack(fit: StackFit.expand, children: [surface, child!]);
        final from = widget.source();
        if (from == null) {
          return Stack(
            fit: StackFit.expand,
            children: [
              Opacity(opacity: _panel.transform(t), child: surface),
              Opacity(
                opacity: _content.transform(t),
                child: Transform.translate(
                  offset: Offset(0, AppMotion.rise * 2 * (1 - t)),
                  child: Transform.scale(scale: lerpDouble(0.97, 1, t), child: child),
                ),
              ),
            ],
          );
        }
        final rect = Rect.lerp(from, Offset.zero & MediaQuery.sizeOf(context), t)!;
        final radius = BorderRadius.circular(lerpDouble(DshUiMetrics.wellRadius, 0, t)!);
        return Stack(
          fit: StackFit.expand,
          children: [
            Positioned.fromRect(
              rect: rect,
              child: Opacity(
                opacity: _panel.transform(t),
                child: DecoratedBox(
                  decoration: BoxDecoration(color: widget.surface, borderRadius: radius),
                ),
              ),
            ),
            ClipRRect(
              clipper: _Clip(radius.toRRect(rect)),
              child: Opacity(
                opacity: _content.transform(t),
                child: Transform.scale(
                  scale: lerpDouble(0.94, 1, t),
                  origin: rect.center - (Offset.zero & MediaQuery.sizeOf(context)).center,
                  child: child,
                ),
              ),
            ),
          ],
        );
      },
    );
  }
}

class _Clip extends CustomClipper<RRect> {
  const _Clip(this.rrect);

  final RRect rrect;

  @override
  RRect getClip(Size size) => rrect;

  @override
  bool shouldReclip(_Clip old) => old.rrect != rrect;
}

class _FullscreenPage extends StatefulWidget {
  const _FullscreenPage({required this.node, this.title});

  final DshUiNode node;
  final String? title;

  @override
  State<_FullscreenPage> createState() => _FullscreenPageState();
}

class _FullscreenPageState extends State<_FullscreenPage> with DshUiPictureTaker {
  final _zoom = DshUiPlotZoomController();

  @override
  void dispose() {
    _zoom.dispose();
    super.dispose();
  }

  /// The piece as its card draws it, as wide as the page (a long chart or a
  /// wide table as wide as it runs here), under the card's title.
  Future<Uint8List> _picture() => takePicture(
    DshUiPicture(
      title: widget.title,
      child: DshUiNodeView(node: widget.node),
    ),
    width: MediaQuery.sizeOf(context).width + dshUiSidewaysOverflow(context),
  );

  @override
  Widget build(BuildContext context) {
    final node = widget.node;
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final padding = MediaQuery.paddingOf(context);
    final inset = sideInsetFor(padding);
    final name =
        widget.title ??
        switch (node) {
          DshUiPlot() => l10n.viewFullPlot,
          DshUiTable() => l10n.viewFullTable,
          _ => l10n.viewFullChart,
        };
    final Widget body = switch (node) {
      DshUiPlot() => DshUiPlotZoom(node: node, controller: _zoom),
      DshUiChart() => DshUiChartFull(node: node),
      DshUiTable() => DshUiTableFull(node: node),
      _ => SingleChildScrollView(child: DshUiNodeView(node: node)),
    };
    // A table runs to the page's edges (its cells keep their own padding);
    // the rest keeps a margin.
    final side = node is DshUiTable ? inset : 20 + inset;
    return AnnotatedRegion(
      value: dshSystemOverlay(theme.brightness),
      // A Scaffold, so the save key's notices show on this page.
      child: Scaffold(
        backgroundColor: Colors.transparent,
        body: withPictures(
          Semantics(
            scopesRoute: true,
            explicitChildNodes: true,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                SizedBox(height: padding.top),
                SizedBox(
                  height: 56,
                  child: Padding(
                    padding: EdgeInsets.symmetric(horizontal: 12 + inset),
                    child: NavigationToolbar(
                      middleSpacing: 8,
                      leading: GlassIconButton(
                        icon: AppIcons.close,
                        tooltip: l10n.commonClose,
                        onPressed: () => Navigator.of(context).maybePop(),
                      ),
                      middle: Semantics(
                        namesRoute: true,
                        header: true,
                        label: name,
                        child: ExcludeSemantics(
                          child: Text(
                            widget.title ?? '',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.titleMedium,
                          ),
                        ),
                      ),
                      trailing: Row(
                        mainAxisSize: MainAxisSize.min,
                        spacing: 8,
                        children: [
                          if (node is DshUiPlot) _ResetKey(zoom: _zoom),
                          GallerySaveButton(load: _picture, name: widget.title),
                          GlassIconButton(
                            icon: AppIcons.share,
                            tooltip: l10n.viewCardShareImage,
                            onPressed: () => unawaited(shareImageFile(context, _picture, name: widget.title)),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
                Expanded(
                  child: Padding(padding: EdgeInsets.fromLTRB(side, 8, side, padding.bottom + 16), child: body),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Shows while the plot is zoomed or moved; takes it back.
class _ResetKey extends StatelessWidget {
  const _ResetKey({required this.zoom});

  final DshUiPlotZoomController zoom;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: zoom,
    builder: (context, _) => AnimatedOpacity(
      opacity: zoom.moved ? 1 : 0,
      duration: AppMotion.of(context, AppMotion.quick),
      child: IgnorePointer(
        ignoring: !zoom.moved,
        child: ExcludeSemantics(
          excluding: !zoom.moved,
          child: GlassIconButton(icon: AppIcons.restart, tooltip: context.l10n.viewFullReset, onPressed: zoom.reset),
        ),
      ),
    ),
  );
}
