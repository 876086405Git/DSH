// A value axis on the left and categories along the bottom, for the kinds
// drawn over categories that are not bars, lines or areas (waterfall, box
// plot, candlestick); and the value axis a wide chart keeps at the page's
// left edge while its plot scrolls.

part of 'dsh_ui_chart.dart';

/// What does not change with the width: the ticks and every label, measured
/// once (a pinch on a wide chart lays out none of them again).
class _FrameText implements _Disposable {
  _FrameText(this.ticks, List<String> categories, _Styles styles) {
    tickLabels = [for (final label in dshUiAxisLabels(ticks)) styles.text(label, styles.tick)];
    labelWidth = tickLabels.fold<double>(0, (w, p) => math.max(w, p.width));
    // l10n:keep font height measurement sample
    categoryHeight = styles.textHeight('国', styles.category);
    names = categories;
    this.categories = [for (final c in categories) styles.text(c, styles.category)];
    widest = this.categories.fold<double>(0, (w, p) => math.max(w, p.width));
  }

  final List<double> ticks;
  late final List<TextPainter> tickLabels;
  late final double labelWidth;
  late final double categoryHeight;
  late final List<String> names;
  late final List<TextPainter> categories;
  late final double widest;

  @override
  void dispose() {
    _disposePainters(tickLabels);
    _disposePainters(categories);
  }
}

/// The plot of a [_FrameText] at one size: a slot per category.
class _Frame implements _Disposable {
  _Frame(this.text, Size size, _Styles styles) {
    plot = Rect.fromLTRB(text.labelWidth + 8, 8, size.width, size.height - text.categoryHeight - 8);
    final n = text.categories.length;
    band = n == 0 ? plot.width : plot.width / n;
    // Labels that would touch: every other one (or fewer); only one wider
    // than its room is measured again (cut short). No room to draw in: none.
    final every = band > 0 ? math.max(1, ((math.min(text.widest, 72) + 8) / band).ceil()) : 0;
    final room = math.max(8.0, band * every - 4);
    categoryLabels = [
      for (var i = 0; i < n; i++)
        every == 0 || i % every != 0
            ? null
            : text.categories[i].width <= room
            ? text.categories[i]
            : styles.text(text.names[i], styles.category, maxWidth: room),
    ];
  }

  final _FrameText text;
  late final Rect plot;
  late final double band;
  late final List<TextPainter?> categoryLabels;

  int get count => text.categories.length;

  double x(int index) => plot.left + band * index + band / 2;

  _Scale y(List<double> scale) => _Scale(scale[0], scale[1], plot.bottom, plot.top);

  int? indexAt(double dx) {
    if (count == 0 || band <= 0) return null;
    return ((dx - plot.left) / band).floor().clamp(0, count - 1);
  }

  /// Grid lines (and their numbers, unless a pinned axis draws them), the
  /// zero line or the floor, the category names and a selected one's guide.
  void paintAxes(Canvas canvas, _Scale y, _Styles styles, {required bool numbers, int? active, double? bottom}) {
    final grid = Paint()
      ..color = styles.grid
      ..strokeWidth = 0.5;
    for (var i = 0; i < text.ticks.length; i++) {
      final at = y(text.ticks[i]);
      if (!y.shows(at)) continue;
      if (text.ticks[i] != 0) canvas.drawLine(Offset(plot.left, at), Offset(plot.right, at), grid);
      if (numbers) {
        final label = text.tickLabels[i];
        label.paint(canvas, Offset(plot.left - 8 - label.width, at - label.height / 2));
      }
    }
    final floor = y.lo <= 0 && y.hi >= 0 ? y.zero : (bottom ?? plot.bottom);
    canvas.drawLine(
      Offset(plot.left, floor),
      Offset(plot.right, floor),
      Paint()
        ..color = styles.baseline
        ..strokeWidth = 1,
    );
    for (var i = 0; i < categoryLabels.length; i++) {
      final label = categoryLabels[i];
      if (label == null) continue;
      label.paint(canvas, Offset(x(i) - label.width / 2, plot.bottom + 8));
    }
    if (active != null) {
      canvas.drawLine(
        Offset(x(active), plot.top),
        Offset(x(active), plot.bottom),
        Paint()
          ..color = styles.guide
          ..strokeWidth = 1,
      );
    }
  }

  @override
  void dispose() {
    for (var i = 0; i < categoryLabels.length; i++) {
      final label = categoryLabels[i];
      if (label != null && !identical(label, text.categories[i])) {
        label.dispose();
      }
    }
  }
}

/// The value axis of a chart wider than its page, drawn at the page's left
/// edge however far the chart has scrolled, over a strip of the card's
/// colour that the plot slides under (and a second axis at its right edge).
class _PinnedTicks extends CustomPainter {
  _PinnedTicks({
    required this.scroll,
    required this.styles,
    required this.left,
    required this.ticks,
    required this.labels,
    required this.scaleAt,
    required Listenable motion,
    this.right = 0,
    this.rightTicks = const [],
    this.rightLabels = const [],
    this.rightScaleAt,
  }) : super(repaint: Listenable.merge([scroll, motion]));

  final ScrollController scroll;
  final _Styles styles;

  /// Width of the left strip (the plot's left edge).
  final double left;
  final List<double> ticks;
  final List<TextPainter> labels;

  /// The axis as drawn now (it slides in a glide).
  final _Scale Function() scaleAt;
  final double right;
  final List<double> rightTicks;
  final List<TextPainter> rightLabels;
  final _Scale Function()? rightScaleAt;

  @override
  void paint(Canvas canvas, Size size) {
    final position = scroll.hasClients ? scroll.position : null;
    final offset = position == null || !position.hasPixels ? 0.0 : position.pixels.clamp(0.0, size.width);
    final viewport = position == null || !position.hasViewportDimension ? size.width : position.viewportDimension;
    void strip(double from, double width, List<double> ticks, List<TextPainter> labels, _Scale y, bool atLeft) {
      final card = Paint()..color = styles.surface;
      canvas.drawRect(Rect.fromLTWH(from, 0, width, size.height), card);
      // The plot fades in from under the strip once it has scrolled.
      final fade = atLeft ? (offset / 12).clamp(0.0, 1.0) : ((size.width - viewport - offset) / 12).clamp(0.0, 1.0);
      if (fade > 0) {
        final edge = atLeft
            ? Rect.fromLTWH(from + width, 0, 12, size.height)
            : Rect.fromLTWH(from - 12, 0, 12, size.height);
        canvas.drawRect(
          edge,
          Paint()
            ..shader = LinearGradient(
              begin: atLeft ? Alignment.centerLeft : Alignment.centerRight,
              end: atLeft ? Alignment.centerRight : Alignment.centerLeft,
              colors: [
                styles.surface.withValues(alpha: fade),
                styles.surface.withValues(alpha: 0),
              ],
            ).createShader(edge),
        );
      }
      for (var i = 0; i < ticks.length; i++) {
        final at = y(ticks[i]);
        if (!y.shows(at)) continue;
        final label = labels[i];
        final dx = atLeft ? from + width - 8 - label.width : from + 8;
        label.paint(canvas, Offset(dx, at - label.height / 2));
      }
    }

    strip(offset, left, ticks, labels, scaleAt(), true);
    if (right > 0 && rightScaleAt != null) {
      strip(offset + viewport - right, right, rightTicks, rightLabels, rightScaleAt!(), false);
    }
  }

  @override
  bool shouldRepaint(_PinnedTicks old) =>
      old.scroll != scroll ||
      old.styles != styles ||
      old.left != left ||
      old.ticks != ticks ||
      old.labels != labels ||
      old.right != right ||
      old.rightLabels != rightLabels;
}
