// A `table` full screen: scrolls both ways while the header row and the
// first column stay put. Every cell is measured first (a table is at most
// 50 × 8), so the rows and columns of the pinned copies line up with the
// scrolling table exactly. Columns as wide as their longest line up to
// [_maxText], then wrapping; a table narrower than the page shares out the
// rest. Rows alternate a faint tint; numbers read right-aligned in tabular
// figures, as in the card.

import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../theme/theme.dart';
import 'dsh_ui_blocks.dart';
import 'dsh_ui_model.dart';
import 'dsh_ui_style.dart';

const _padX = 16.0;
const _padY = 12.0;
const _minText = 40.0;
const _maxText = 240.0;

class DshUiTableFull extends StatefulWidget {
  const DshUiTableFull({super.key, required this.node});

  final DshUiTable node;

  @override
  State<DshUiTableFull> createState() => _DshUiTableFullState();
}

class _DshUiTableFullState extends State<DshUiTableFull> {
  final _h = ScrollController();
  final _v = ScrollController();
  Object? _metricsKey;
  late List<double> _widths;
  late List<double> _heights;

  @override
  void dispose() {
    _h.dispose();
    _v.dispose();
    super.dispose();
  }

  double get _left => _h.hasClients ? _h.offset : 0;
  double get _top => _v.hasClients ? _v.offset : 0;

  @override
  Widget build(BuildContext context) {
    final node = widget.node;
    final (headStyle, bodyStyle) = DshUiTableBlock.textStyles(context);
    final base = DefaultTextStyle.of(context);
    final head = base.style.merge(headStyle);
    final body = base.style.merge(bodyStyle);
    final figures = AppType.tabular(body);
    final scaler = MediaQuery.textScalerOf(context);
    final direction = Directionality.of(context);
    final colors = Theme.of(context).colorScheme;
    final surface = context.dshUiCardSurface;
    final tint = Color.alphaBlend(context.dshUiWell, surface);
    final line = colors.outlineVariant;
    final columns = node.columns.length;

    bool end(int c) => node.columns[c].align == DshUiAlign.end;
    String text(int r, int c) => r == 0 ? node.columns[c].label : node.rows[r - 1][c];
    TextStyle style(int r, int c) => r == 0 ? head : (end(c) ? figures : body);

    return LayoutBuilder(
      builder: (context, box) {
        final rows = node.rows.length + 1;
        final key = (node, box.maxWidth, head, body, figures, scaler, direction, base.textHeightBehavior);
        if (_metricsKey != key) {
          final painter = TextPainter(
            textDirection: direction,
            textScaler: scaler,
            textHeightBehavior: base.textHeightBehavior,
          );
          try {
            final widths = [
              for (var c = 0; c < columns; c++)
                [
                      for (var r = 0; r < rows; r++)
                        (painter
                              ..text = TextSpan(text: text(r, c), style: style(r, c))
                              ..layout())
                            .width,
                    ]
                    .reduce(math.max)
                    .clamp(_minText, c == 0 ? math.max(_minText, box.maxWidth * 0.4 - _padX * 2) : _maxText)
                    .toDouble() +
                _padX * 2,
            ];
            final room = box.maxWidth - widths.fold(0.0, (a, b) => a + b);
            if (room > 0) {
              for (var c = 0; c < columns; c++) {
                widths[c] += room / columns;
              }
            }
            final heights = [
              for (var r = 0; r < rows; r++)
                [
                      for (var c = 0; c < columns; c++)
                        (painter
                              ..text = TextSpan(text: text(r, c), style: style(r, c))
                              ..layout(maxWidth: widths[c] - _padX * 2))
                            .height,
                    ].reduce(math.max) +
                    _padY * 2,
            ];
            _widths = widths;
            _heights = heights;
            _metricsKey = key;
          } finally {
            painter.dispose();
          }
        }
        final widths = _widths;
        final heights = _heights;
        Color fill(int r) => r > 0 && r.isEven ? tint : surface;

        Widget cell(int r, int c) => SizedBox(
          width: widths[c],
          height: heights[r],
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: _padX, vertical: _padY),
            child: Text(text(r, c), textAlign: end(c) ? TextAlign.end : TextAlign.start, style: style(r, c)),
          ),
        );

        Widget row(int r, {int from = 0, int? to}) => ColoredBox(
          color: fill(r),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [for (var c = from; c < (to ?? columns); c++) cell(r, c)],
          ),
        );

        final headerRule = Border(bottom: BorderSide(color: line, width: 0.5));
        final table = RepaintBoundary(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [for (var r = 0; r < rows; r++) row(r)],
          ),
        );
        // The pinned copies follow the scroll by a transform; their cells are
        // painted once.
        final header = RepaintBoundary(child: row(0));
        final first = RepaintBoundary(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [for (var r = 0; r < rows; r++) row(r, to: 1)],
          ),
        );
        return ScrollConfiguration(
          // The pinned copies cannot stretch with an overscroll; a bounce
          // moves the offset, which they follow.
          behavior: ScrollConfiguration.of(context).copyWith(overscroll: false, scrollbars: false),
          child: Stack(
            children: [
              Scrollbar(
                controller: _h,
                notificationPredicate: (n) => n.depth == 1,
                child: Scrollbar(
                  controller: _v,
                  child: SingleChildScrollView(
                    controller: _v,
                    child: SingleChildScrollView(controller: _h, scrollDirection: Axis.horizontal, child: table),
                  ),
                ),
              ),
              Positioned(
                left: 0,
                top: 0,
                bottom: 0,
                width: widths[0],
                child: _Pinned(
                  child: AnimatedBuilder(
                    animation: _v,
                    builder: (context, child) => Transform.translate(offset: Offset(0, -_top), child: child),
                    child: OverflowBox(alignment: Alignment.topLeft, maxHeight: double.infinity, child: first),
                  ),
                ),
              ),
              // Once the columns have moved under it, the first one shows its
              // edge.
              Positioned(
                left: widths[0],
                top: 0,
                bottom: 0,
                width: 8,
                child: IgnorePointer(
                  child: AnimatedBuilder(
                    animation: _h,
                    builder: (context, _) => Opacity(
                      opacity: (_left / 12).clamp(0.0, 1.0),
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          border: Border(left: BorderSide(color: line, width: 0.5)),
                          gradient: LinearGradient(
                            colors: [
                              NeutralTones.current(context).shadowInk.withValues(alpha: 0.06),
                              NeutralTones.current(context).shadowInk.withValues(alpha: 0),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
              Positioned(
                left: 0,
                top: 0,
                right: 0,
                height: heights[0],
                child: _Pinned(
                  child: DecoratedBox(
                    decoration: BoxDecoration(color: surface, border: headerRule),
                    child: AnimatedBuilder(
                      animation: _h,
                      builder: (context, child) => Transform.translate(offset: Offset(-_left, 0), child: child),
                      child: OverflowBox(alignment: Alignment.topLeft, maxWidth: double.infinity, child: header),
                    ),
                  ),
                ),
              ),
              Positioned(
                left: 0,
                top: 0,
                width: widths[0],
                height: heights[0],
                child: _Pinned(
                  child: DecoratedBox(
                    decoration: BoxDecoration(color: surface, border: headerRule),
                    child: row(0, to: 1),
                  ),
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}

/// A copy over the scrolling table: drawn, not touched (the table under it
/// takes the drag) and not read twice.
class _Pinned extends StatelessWidget {
  const _Pinned({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) => IgnorePointer(
    child: ExcludeSemantics(child: ClipRect(child: child)),
  );
}
