// SPDX-FileCopyrightText: 2026 Fei2411 and the DS Bot contributors
// SPDX-License-Identifier: Apache-2.0
// See THIRD_PARTY_NOTICES.md.
// Modified: ticks and axes of `widget-chart.js` translated to Dart and drawn
// with CustomPainter; touch instead of hover; horizontal bars and a donut added;
// stacked and combined bars, scatter, radar, gauge, heatmap, gantt, funnel,
// waterfall, box plot and candlestick added; a wide chart's axis pinned.

import 'dart:math' as math;

import 'package:clock/clock.dart';
import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter/material.dart';
import 'package:intl/intl.dart' show DateFormat;

import '../../../l10n/l10n.dart';
import '../../theme/theme.dart';
import 'dsh_ui_model.dart';
import 'dsh_ui_plugin_styles.dart';
import 'dsh_ui_rolling.dart';
import 'dsh_ui_style.dart';

part 'dsh_ui_chart_xy.dart';
part 'dsh_ui_chart_scatter.dart';
part 'dsh_ui_chart_radar.dart';
part 'dsh_ui_chart_gauge.dart';
part 'dsh_ui_chart_heatmap.dart';
part 'dsh_ui_chart_frame.dart';
part 'dsh_ui_chart_gantt.dart';
part 'dsh_ui_chart_funnel.dart';
part 'dsh_ui_chart_waterfall.dart';
part 'dsh_ui_chart_boxplot.dart';
part 'dsh_ui_chart_candle.dart';

/// 约四段的整齐刻度（1、2、2.5、5 × 10ⁿ），覆盖 [low]..[high]。
/// 非有限数、零跨度、极端量级都不会死循环或抛异常。
List<double> dshUiNiceTicks(double low, double high) {
  if (!low.isFinite || !high.isFinite) return const [0, 1];
  var lo = low;
  var hi = high;
  if (lo == hi) {
    lo = math.min(0, lo);
    hi = hi == 0 ? 1 : math.max(0, hi);
  }
  if (lo == hi) hi = lo + 1;
  if (lo > hi) (lo, hi) = (hi, lo);
  final raw = (hi - lo) / 4;
  if (!raw.isFinite || raw <= 0) return [lo, hi];
  final magnitude = math.pow(10, (math.log(raw) / math.ln10).floor()).toDouble();
  if (!magnitude.isFinite || magnitude <= 0) return [lo, hi];
  var step = 10 * magnitude;
  for (final scale in const [1.0, 2.0, 2.5, 5.0, 10.0]) {
    if (scale * magnitude >= raw * (1 - 1e-12)) {
      step = scale * magnitude;
      break;
    }
  }
  final start = (lo / step + 1e-9).floorToDouble() * step;
  final end = (hi / step - 1e-9).ceilToDouble() * step;
  if (!start.isFinite || !end.isFinite) return [lo, hi];
  final ticks = <double>[];
  for (var i = 0; i < 24; i++) {
    final value = start + step * i;
    if (value > end + step / 2) break;
    ticks.add(_tidy(value, step));
  }
  return ticks.length < 2 ? [lo, hi] : ticks;
}

/// [value] without float noise (0.30000000000000004 → 0.3), unless that
/// would move it noticeably off its [step] (huge numbers, a tiny range).
double _tidy(double value, double step) {
  final tidy = double.parse(value.toStringAsPrecision(12));
  return (tidy - value).abs() <= step * 1e-6 ? tidy : value;
}

/// 数值轴：柱状图从 0 起；折线图上下各留 10%。
List<double> dshUiValueAxis(Iterable<double> values, {required bool zero}) {
  final finite = values.where((v) => v.isFinite).toList();
  if (finite.isEmpty) return dshUiNiceTicks(0, 1);
  final low = finite.reduce(math.min);
  final high = finite.reduce(math.max);
  if (zero) return dshUiNiceTicks(math.min(0, low), math.max(0, high));
  var pad = (high - low) * 0.1;
  if (pad == 0 || !pad.isFinite) pad = high.abs() * 0.1;
  if (pad == 0 || !pad.isFinite) pad = 1;
  // The room round the values never carries the axis across zero (values
  // all of one sign keep to their side of it).
  return dshUiNiceTicks(
    low >= 0 ? math.max(0, low - pad) : low - pad,
    high <= 0 ? math.min(0, high + pad) : high + pad,
  );
}

/// 「3,800 元」「38%」。
String dshUiWithUnit(double? value, String? unit) {
  if (value == null) return '—';
  final n = formatDshUiNumber(value);
  if (unit == null || unit.isEmpty) return n;
  return unit == '%' ? '$n%' : '$n $unit';
}

/// Two charts one can glide into the other: same kind, same categories (or
/// heatmap rows and columns), the same series with as many points each.
bool dshUiChartsAlign(DshUiChart a, DshUiChart b) {
  if (a.kind != b.kind || a.stacked != b.stacked || a.series.length != b.series.length) return false;
  for (var s = 0; s < a.series.length; s++) {
    final (x, y) = (a.series[s], b.series[s]);
    if (x.line != y.line || x.right != y.right || x.points.length != y.points.length) return false;
  }
  final (ha, hb) = (a.heatmap, b.heatmap);
  if ((ha == null) != (hb == null)) return false;
  if (ha != null && hb != null && (!listEquals(ha.rows, hb.rows) || !listEquals(ha.columns, hb.columns))) {
    return false;
  }
  if (a.gantt?.tasks.length != b.gantt?.tasks.length || a.gantt?.timed != b.gantt?.timed) return false;
  if (a.boxplot?.boxes.length != b.boxplot?.boxes.length || a.boxplot?.horizontal != b.boxplot?.horizontal) {
    return false;
  }
  if (a.candles?.candles.length != b.candles?.candles.length || !listEquals(a.totals, b.totals)) return false;
  return listEquals(a.categories, b.categories);
}

/// [a] moved [t] of the way to [b] (which [dshUiChartsAlign] with it). A
/// point that appears comes in at its value, not from 0; one that goes away
/// holds its value until the glide ends.
DshUiChart dshUiLerpChart(DshUiChart a, DshUiChart b, double t) => DshUiChart(
  path: b.path,
  kind: b.kind,
  categories: b.categories,
  unit: b.unit,
  caption: b.caption,
  truncation: b.truncation,
  stacked: b.stacked,
  unitRight: b.unitRight,
  xLabel: b.xLabel,
  yLabel: b.yLabel,
  xUnit: b.xUnit,
  trend: b.trend,
  min: b.min,
  max: b.max,
  series: [
    for (var s = 0; s < b.series.length; s++)
      DshUiSeries(
        name: b.series[s].name,
        line: b.series[s].line,
        right: b.series[s].right,
        values: [
          for (var i = 0; i < b.series[s].values.length; i++)
            _lerpValue(a.series[s].values[i], b.series[s].values[i], t),
        ],
        points: [
          for (var i = 0; i < b.series[s].points.length; i++)
            _lerpPoint(a.series[s].points[i], b.series[s].points[i], t),
        ],
      ),
  ],
  gauge: switch ((a.gauge, b.gauge)) {
    (final from?, final to?) => DshUiGauge(
      value: _mix(from.value, to.value, t),
      min: _mix(from.min, to.min, t),
      max: _mix(from.max, to.max, t),
      target: _lerpValue(from.target, to.target, t),
      bands: from.bands.length == to.bands.length
          ? [
              for (var i = 0; i < to.bands.length; i++)
                DshUiGaugeBand(_mix(from.bands[i].to, to.bands[i].to, t), to.bands[i].tone),
            ]
          : to.bands,
      label: to.label,
    ),
    (_, final to) => to,
  },
  heatmap: switch ((a.heatmap, b.heatmap)) {
    (final from?, final to?) => DshUiHeatmap(
      columns: to.columns,
      rows: to.rows,
      values: [
        for (var r = 0; r < to.values.length; r++)
          [for (var c = 0; c < to.values[r].length; c++) _lerpValue(from.values[r][c], to.values[r][c], t)],
      ],
    ),
    (_, final to) => to,
  },
  gantt: switch ((a.gantt, b.gantt)) {
    (final from?, final to?) => DshUiGantt(
      tasks: [
        for (var i = 0; i < to.tasks.length; i++)
          DshUiGanttTask(
            name: to.tasks[i].name,
            start: _lerpTime(from.tasks[i].start, to.tasks[i].start, t),
            end: _lerpTime(from.tasks[i].end, to.tasks[i].end, t),
            progress: _lerpValue(from.tasks[i].progress, to.tasks[i].progress, t),
            group: to.tasks[i].group,
            milestone: to.tasks[i].milestone,
          ),
      ],
      today: to.today,
      showToday: to.showToday,
      timed: to.timed,
    ),
    (_, final to) => to,
  },
  boxplot: switch ((a.boxplot, b.boxplot)) {
    (final from?, final to?) => DshUiBoxplot(
      boxes: [
        for (var i = 0; i < to.boxes.length; i++)
          DshUiBox(
            min: _mix(from.boxes[i].min, to.boxes[i].min, t),
            q1: _mix(from.boxes[i].q1, to.boxes[i].q1, t),
            median: _mix(from.boxes[i].median, to.boxes[i].median, t),
            q3: _mix(from.boxes[i].q3, to.boxes[i].q3, t),
            max: _mix(from.boxes[i].max, to.boxes[i].max, t),
            outliers: to.boxes[i].outliers,
            outlierTotal: to.boxes[i].outlierTotal,
            count: to.boxes[i].count,
          ),
      ],
      horizontal: to.horizontal,
    ),
    (_, final to) => to,
  },
  candles: switch ((a.candles, b.candles)) {
    (final from?, final to?) => DshUiCandles(
      candles: [
        for (var i = 0; i < to.candles.length; i++)
          DshUiCandle(
            open: _mix(from.candles[i].open, to.candles[i].open, t),
            high: _mix(from.candles[i].high, to.candles[i].high, t),
            low: _mix(from.candles[i].low, to.candles[i].low, t),
            close: _mix(from.candles[i].close, to.candles[i].close, t),
            volume: _lerpValue(from.candles[i].volume, to.candles[i].volume, t),
          ),
      ],
      riseRed: to.riseRed,
    ),
    (_, final to) => to,
  },
  totals: b.totals,
);

DateTime _lerpTime(DateTime from, DateTime to, double t) => DateTime.fromMicrosecondsSinceEpoch(
  _mix(from.microsecondsSinceEpoch.toDouble(), to.microsecondsSinceEpoch.toDouble(), t).round(),
  isUtc: true,
);

/// [a] and [b] draw the same (the view does not draw a truncation note).
bool _sameChart(DshUiChart a, DshUiChart b) {
  if (a.kind != b.kind ||
      a.stacked != b.stacked ||
      a.trend != b.trend ||
      a.unit != b.unit ||
      a.unitRight != b.unitRight ||
      a.xLabel != b.xLabel ||
      a.yLabel != b.yLabel ||
      a.xUnit != b.xUnit ||
      a.min != b.min ||
      a.max != b.max ||
      a.caption != b.caption ||
      a.series.length != b.series.length ||
      !listEquals(a.categories, b.categories)) {
    return false;
  }
  for (var s = 0; s < a.series.length; s++) {
    final (x, y) = (a.series[s], b.series[s]);
    if (x.name != y.name ||
        x.line != y.line ||
        x.right != y.right ||
        !listEquals(x.values, y.values) ||
        x.points.length != y.points.length) {
      return false;
    }
    for (var i = 0; i < x.points.length; i++) {
      final (p, q) = (x.points[i], y.points[i]);
      if (p.x != q.x || p.y != q.y || p.size != q.size || p.label != q.label) return false;
    }
  }
  final (ga, gb) = (a.gauge, b.gauge);
  if (ga != null || gb != null) {
    if (ga == null ||
        gb == null ||
        ga.value != gb.value ||
        ga.min != gb.min ||
        ga.max != gb.max ||
        ga.target != gb.target ||
        ga.label != gb.label ||
        ga.bands.length != gb.bands.length) {
      return false;
    }
    for (var i = 0; i < ga.bands.length; i++) {
      if (ga.bands[i].to != gb.bands[i].to || ga.bands[i].tone != gb.bands[i].tone) return false;
    }
  }
  final (ha, hb) = (a.heatmap, b.heatmap);
  if (ha != null || hb != null) {
    if (ha == null ||
        hb == null ||
        !listEquals(ha.columns, hb.columns) ||
        !listEquals(ha.rows, hb.rows) ||
        ha.values.length != hb.values.length) {
      return false;
    }
    for (var r = 0; r < ha.values.length; r++) {
      if (!listEquals(ha.values[r], hb.values[r])) return false;
    }
  }
  if (!listEquals(a.totals, b.totals)) return false;
  final (ta, tb) = (a.gantt, b.gantt);
  if (ta != null || tb != null) {
    if (ta == null ||
        tb == null ||
        ta.today != tb.today ||
        ta.showToday != tb.showToday ||
        ta.timed != tb.timed ||
        ta.tasks.length != tb.tasks.length) {
      return false;
    }
    for (var i = 0; i < ta.tasks.length; i++) {
      final (x, y) = (ta.tasks[i], tb.tasks[i]);
      if (x.name != y.name ||
          x.start != y.start ||
          x.end != y.end ||
          x.progress != y.progress ||
          x.group != y.group ||
          x.milestone != y.milestone) {
        return false;
      }
    }
  }
  final (ba, bb) = (a.boxplot, b.boxplot);
  if (ba != null || bb != null) {
    if (ba == null || bb == null || ba.horizontal != bb.horizontal || ba.boxes.length != bb.boxes.length) return false;
    for (var i = 0; i < ba.boxes.length; i++) {
      final (x, y) = (ba.boxes[i], bb.boxes[i]);
      if (x.min != y.min ||
          x.q1 != y.q1 ||
          x.median != y.median ||
          x.q3 != y.q3 ||
          x.max != y.max ||
          x.count != y.count ||
          x.outlierTotal != y.outlierTotal ||
          !listEquals(x.outliers, y.outliers)) {
        return false;
      }
    }
  }
  final (ca, cb) = (a.candles, b.candles);
  if (ca != null || cb != null) {
    if (ca == null || cb == null || ca.riseRed != cb.riseRed || ca.candles.length != cb.candles.length) return false;
    for (var i = 0; i < ca.candles.length; i++) {
      final (x, y) = (ca.candles[i], cb.candles[i]);
      if (x.open != y.open || x.high != y.high || x.low != y.low || x.close != y.close || x.volume != y.volume) {
        return false;
      }
    }
  }
  return true;
}

/// Where [v] sits from [lo] to [hi] (0..1 inside); a range wider than a
/// double holds is worked out in halves. 0 for an empty range.
double _fraction(double v, double lo, double hi) {
  final span = hi - lo;
  if (span.isFinite) return span > 0 ? (v - lo) / span : 0;
  final half = hi / 2 - lo / 2;
  return half > 0 ? (v / 2 - lo / 2) / half : 0;
}

/// A finite number above [lo] (as high again, or 1 above), short of where a
/// double runs out.
double _finiteAbove(double lo) {
  final up = lo + math.max(lo.abs(), 1);
  if (up.isFinite) return up;
  return lo < double.maxFinite ? double.maxFinite : lo;
}

/// Weighted, not from + (to - from) * t: opposite huge values stay finite,
/// and the ends are exact.
double _mix(double from, double to, double t) => t <= 0 ? from : (t >= 1 ? to : from * (1 - t) + to * t);

double? _lerpValue(double? from, double? to, double t) => switch ((from, to)) {
  (final from?, final to?) => _mix(from, to, t),
  (final from?, null) => t >= 1 ? null : from,
  (_, final to) => to,
};

DshUiPoint _lerpPoint(DshUiPoint from, DshUiPoint to, double t) =>
    DshUiPoint(_mix(from.x, to.x, t), _mix(from.y, to.y, t), size: _lerpValue(from.size, to.size, t), label: to.label);

List<double> _lerpList(List<double> from, List<double> to, double t) => [
  for (var i = 0; i < to.length; i++) i < from.length ? _mix(from[i], to[i], t) : to[i],
];

/// The numbers a glide moves besides the data (axis ranges, ring range,
/// colour scale): drawn ticks slide instead of jumping.
List<double> _scaleOf(DshUiChart chart) => switch (chart.kind) {
  DshUiChartKind.bar || DshUiChartKind.line || DshUiChartKind.area => _xyScale(chart),
  DshUiChartKind.hbar => _hbarScale(chart),
  DshUiChartKind.scatter => _scatterScale(chart),
  DshUiChartKind.radar => _radarScale(chart),
  DshUiChartKind.heatmap => _heatScale(chart),
  DshUiChartKind.gantt => _ganttScale(chart),
  DshUiChartKind.waterfall => _waterfallScale(chart),
  DshUiChartKind.boxplot => _boxScale(chart),
  DshUiChartKind.candlestick => _candleScale(chart),
  DshUiChartKind.donut || DshUiChartKind.gauge || DshUiChartKind.funnel => const [],
};

/// 图例（≥ 2 组，甘特图是 ≥ 2 个分组）+ 单位。环形图的图例在图旁边；仪表、散点的单位写在数上和轴上。
Widget? _chartHeader(BuildContext context, DshUiChart chart) {
  final theme = Theme.of(context);
  final dsh = DshColors.of(context);
  final palette = DshUiPalette.of(context);
  final names = switch (chart) {
    DshUiChart(gantt: final g?) => g.groups,
    DshUiChart(kind: DshUiChartKind.donut || DshUiChartKind.gauge || DshUiChartKind.heatmap) => const <String>[],
    _ => [for (var i = 0; i < chart.series.length; i++) chart.series[i].name ?? context.l10n.viewChartSeries(i + 1)],
  };
  final legend = names.length > 1;
  // 环形图、漏斗和单组横向柱状图的每个数都带着单位，不再单独写一行。
  final unitWithValues = switch (chart.kind) {
    DshUiChartKind.donut || DshUiChartKind.gauge || DshUiChartKind.scatter || DshUiChartKind.funnel => true,
    DshUiChartKind.hbar => chart.series.length == 1 || chart.stacked,
    _ => false,
  };
  final units = [
    if (!unitWithValues && chart.unit != null && chart.unit!.isNotEmpty) context.l10n.viewChartUnit(chart.unit!),
    if (chart.dual && chart.unitRight != null && chart.unitRight!.isNotEmpty)
      context.l10n.viewChartUnitRight(chart.unitRight!),
  ];
  if (!legend && units.isEmpty) return null;
  final label = theme.textTheme.labelSmall?.copyWith(color: theme.colorScheme.onSurfaceVariant, fontSize: 12);
  final unitText = units.isEmpty ? null : Text(units.join('  ·  '), style: label?.copyWith(color: dsh.textTertiary));
  if (!legend) return Align(alignment: Alignment.centerLeft, child: unitText);
  return Row(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Expanded(
        child: Wrap(
          spacing: 12,
          runSpacing: 4,
          children: [
            for (var i = 0; i < names.length; i++)
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  _Key(color: palette[i % palette.length], shape: _keyShape(chart, i)),
                  const SizedBox(width: 6),
                  Text(names[i], style: label),
                ],
              ),
          ],
        ),
      ),
      if (unitText != null) ...[const SizedBox(width: 12), unitText],
    ],
  );
}

/// A value axis's numbers: compact (`1.2万`) unless two neighbouring ticks
/// would read the same, then in full, then with as many decimals as tell
/// them apart (up to eight), then as m.mm…e±n with as many digits as that
/// takes.
List<String> dshUiAxisLabels(List<double> ticks) {
  bool clash(List<String> labels) {
    for (var i = 0; i + 1 < ticks.length; i++) {
      if (ticks[i] != ticks[i + 1] && labels[i] == labels[i + 1]) return true;
    }
    return false;
  }

  final compact = [for (final t in ticks) formatDshUiCompact(t)];
  if (!clash(compact)) return compact;
  final full = [for (final t in ticks) formatDshUiNumber(t)];
  if (!clash(full)) return full;
  for (var digits = 1; digits <= 8; digits++) {
    final finer = [
      for (final t in ticks)
        if (!t.isFinite || t.abs() >= 1e15)
          formatDshUiNumber(t)
        else
          formatDshUiFixed(t, digits).replaceFirst(RegExp(r'\.?0+$'), ''),
    ];
    if (!clash(finer)) return finer;
  }
  // Too small (or too large) for decimals to tell apart.
  for (var digits = 0; digits <= 16; digits++) {
    final exponent = [
      for (final t in ticks)
        if (t == 0) '0' else if (t.isFinite) t.toStringAsExponential(digits) else '—',
    ];
    if (!clash(exponent)) return exponent;
  }
  return full;
}

/// A chart's key and unit on their own (with the gap under them), for a
/// page that keeps them in view above a wide chart ([DshUiChartView.header]
/// off).
class DshUiChartHeader extends StatelessWidget {
  const DshUiChartHeader({super.key, required this.chart});

  final DshUiChart chart;

  @override
  Widget build(BuildContext context) => switch (_chartHeader(context, chart)) {
    final header? => Padding(padding: const EdgeInsets.only(bottom: 12), child: header),
    null => const SizedBox.shrink(),
  };
}

/// The room a chart's value axes take at its left and right, outside the
/// slots of its categories (what a page as wide as its slots adds to them).
(double, double) dshUiChartGutters(BuildContext context, DshUiChart chart) {
  final styles = _chartStyles(context);
  double widest(List<double> ticks) =>
      dshUiAxisLabels(ticks).fold(0.0, (w, label) => math.max(w, styles.textWidth(label, styles.tick)));
  return switch (chart.kind) {
    DshUiChartKind.bar || DshUiChartKind.line || DshUiChartKind.area => () {
      final (left, right) = _xyAxes(chart);
      return (widest(left) + 8, right == null ? 0.0 : widest(right) + 8);
    }(),
    DshUiChartKind.waterfall => (widest(_waterfallTicks(chart)) + 8, 0.0),
    DshUiChartKind.candlestick => (widest(_candleTicks(chart)) + 8, 0.0),
    DshUiChartKind.boxplot when !chart.boxplot!.horizontal => (widest(_boxTicks(chart)) + 8, 0.0),
    _ => (0.0, 0.0),
  };
}

_Styles _chartStyles(BuildContext context) {
  final theme = Theme.of(context);
  final dsh = DshColors.of(context);
  final small = theme.textTheme.labelSmall!.copyWith(fontSize: 11);
  final palette = DshUiPalette.of(context);
  return _Styles(
    tick: AppType.tabular(small.copyWith(color: dsh.textTertiary)),
    category: small.copyWith(color: dsh.textTertiary),
    value: AppType.tabular(small.copyWith(color: theme.colorScheme.onSurfaceVariant)),
    label: theme.textTheme.bodySmall!.copyWith(color: theme.colorScheme.onSurface),
    grid: theme.colorScheme.outlineVariant.withValues(alpha: 0.7),
    baseline: theme.colorScheme.outlineVariant,
    guide: theme.colorScheme.onSurfaceVariant.withValues(alpha: 0.35),
    surface: context.dshUiCardSurface,
    ink: theme.colorScheme.onSurface,
    primary: theme.colorScheme.primary,
    // Arcs and bands want the chart colours' strength; the text tones are
    // darker. Red is the only one the chart colours do not have.
    tones: [palette[2 % palette.length], palette[3 % palette.length], dsh.danger, palette[0]],
    dark: theme.brightness == Brightness.dark,
    palette: palette,
    scaler: MediaQuery.textScalerOf(context),
    fadeUnselected: DshUiPluginStyles.viewOf(context) == null,
  );
}

/// `chart` 组件。
class DshUiChartView extends StatefulWidget {
  const DshUiChartView({
    super.key,
    required this.chart,
    this.animate = false,
    this.height,
    this.header = true,
    this.pinned,
    this.viewport,
  });

  final DshUiChart chart;

  /// 首次绘制时轻轻生长（只给刚生成完的视图；翻历史时直接到位）。
  final bool animate;

  /// Height of the chart body: the legend / unit line above it and a
  /// scatter's axis titles come on top. null for the card's own size. Every
  /// kind fills it at any (bounded) width.
  final double? height;

  /// The key and unit above the drawing; off where a wide chart's page shows
  /// [DshUiChartHeader] above the scrolling drawing instead.
  final bool header;

  /// The sideways scroll of a page the chart is wider than: its value axis
  /// (a gantt chart's names) stays at the page's left edge (and a second axis
  /// at its right) while the plot scrolls under it.
  final ScrollController? pinned;

  /// How much of a chart wider than its page shows at once ([pinned]): a
  /// gantt chart keeps its names to part of that.
  final double? viewport;

  @override
  State<DshUiChartView> createState() => _DshUiChartViewState();
}

class _DshUiChartViewState extends State<DshUiChartView> with TickerProviderStateMixin {
  late final AnimationController _grow = AnimationController(
    vsync: this,
    duration: AppMotion.collapse,
    value: widget.animate ? 0 : 1,
  );
  late final CurvedAnimation _t = CurvedAnimation(parent: _grow, curve: AppMotion.enter);

  /// The category, point (counted across series), axis or cell touched.
  int? _active;

  /// A live card changed the numbers: the chart glides from [_from] to them.
  late final AnimationController _morph = AnimationController(vsync: this, duration: AppMotion.standard, value: 1);
  late final CurvedAnimation _morphed = CurvedAnimation(parent: _morph, curve: AppMotion.glide);
  DshUiChart? _from;
  List<double>? _fromScale;

  /// What the painters draw from; they repaint on their own while it moves,
  /// so a glide does not build anything.
  _Motion get _motion => _Motion(_t, _morphed, _from, _fromScale);

  /// The chart drawn: [DshUiChartView.chart], or the one with the same data
  /// it replaced (a streamed reply parses an unchanged chart into a new node
  /// every time another component finishes).
  late DshUiChart _chart = widget.chart;

  /// The layout (text measured, scale, geometry) for this chart at this size:
  /// built once per change, not per frame.
  Object? _layout;
  Object? _layoutKey;

  /// Evicted geometry / text caches freed after the current frame finishes
  /// painting, so a painter replaced mid-layout never touches a disposed
  /// TextPainter.
  final List<_Disposable> _garbage = [];
  bool _drainScheduled = false;

  void _evict(Object? old) {
    if (old is! _Disposable) return;
    _garbage.add(old);
    if (_drainScheduled) return;
    _drainScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _drainScheduled = false;
      for (final item in _garbage) {
        item.dispose();
      }
      _garbage.clear();
    });
  }

  T _cached<T extends Object>(Size size, _Styles styles, T Function() build) {
    final key = (_chart, size, styles);
    if (_layout is T && _layoutKey == key) return _layout! as T;
    _evict(_layout);
    _layoutKey = key;
    return _layout = build();
  }

  /// What a chart measures whatever its size (kept while the width changes).
  Object? _text;
  Object? _textKey;

  T _measured<T extends Object>(_Styles styles, T Function() build) {
    final key = (_chart, styles);
    if (_text is T && _textKey == key) return _text! as T;
    _evict(_text);
    _textKey = key;
    return _text = build();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_grow.value >= 1 || _grow.isAnimating) return;
    if (AppMotion.reduced(context)) {
      _grow.value = 1;
    } else {
      _grow.forward();
    }
  }

  @override
  void didUpdateWidget(DshUiChartView old) {
    super.didUpdateWidget(old);
    final shown = _chart;
    // The same data again: no glide, the touched point and the layout stay.
    if (identical(shown, widget.chart) || _sameChart(shown, widget.chart)) return;
    _chart = widget.chart;
    _active = null;
    if (!AppMotion.reduced(context) && dshUiChartsAlign(shown, _chart)) {
      // Interruptible: on from wherever the last glide had got to.
      final from = _from;
      final fromScale = _fromScale;
      final oldScale = _scaleOf(shown);
      final moving = from != null && fromScale != null && !_morph.isCompleted;
      _from = moving ? dshUiLerpChart(from, shown, _morphed.value) : shown;
      _fromScale = moving ? _lerpList(fromScale, oldScale, _morphed.value) : oldScale;
      _morph.forward(from: 0);
    } else {
      _from = null;
      _fromScale = null;
      _morph.value = 1;
    }
    if (_chart.kind == DshUiChartKind.donut) {
      _evict(_layout);
      _evict(_text);
      _layout = null;
      _layoutKey = null;
      _text = null;
      _textKey = null;
    }
  }

  @override
  void dispose() {
    if (_layout case final _Disposable d) d.dispose();
    if (_text case final _Disposable d) d.dispose();
    _layout = null;
    _text = null;
    for (final item in _garbage) {
      item.dispose();
    }
    _garbage.clear();
    _t.dispose();
    _morphed.dispose();
    _grow.dispose();
    _morph.dispose();
    super.dispose();
  }

  void _select(int? index) {
    if (index == _active) return;
    setState(() => _active = index);
  }

  void _toggle(int? index) => setState(() {
    _active = index == null || index == _active ? null : index;
  });

  @override
  Widget build(BuildContext context) {
    final chart = _chart;
    final styles = _styles(context);
    final body = switch (chart.kind) {
      DshUiChartKind.bar || DshUiChartKind.line || DshUiChartKind.area => _xy(context, styles),
      DshUiChartKind.hbar => _hbar(context, styles),
      DshUiChartKind.donut => _donut(context, styles),
      DshUiChartKind.scatter => _scatter(context, styles),
      DshUiChartKind.radar => _radar(context, styles),
      DshUiChartKind.gauge => _gauge(context, styles),
      DshUiChartKind.heatmap => _heatmap(context, styles),
      DshUiChartKind.gantt => _gantt(context, styles),
      DshUiChartKind.funnel => _funnel(context, styles),
      DshUiChartKind.waterfall => _waterfall(context, styles),
      DshUiChartKind.boxplot => _boxplot(context, styles),
      DshUiChartKind.candlestick => _candlestick(context, styles),
    };
    return Semantics(
      label: _semantics(chart),
      container: true,
      child: ExcludeSemantics(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (widget.header)
              if (_chartHeader(context, chart) case final header?) ...[header, const SizedBox(height: 12)],
            body,
          ],
        ),
      ),
    );
  }

  _Styles _styles(BuildContext context) => _chartStyles(context);

  // ── 柱状 / 折线 / 面积 ─────────────────────────────────

  Widget _xy(BuildContext context, _Styles styles) {
    final chart = _chart;
    return SizedBox(
      height: widget.height ?? DshUiMetrics.chartHeight,
      child: LayoutBuilder(
        builder: (context, box) {
          final text = _measured(styles, () => _XYText(chart, styles));
          final geo = _cached(box.biggest, styles, () => _XYGeometry(text, box.biggest, styles));
          int? hit(Offset p) => geo.indexAt(p.dx);
          return GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTapUp: (d) => _toggle(hit(d.localPosition)),
            onHorizontalDragStart: (d) => _select(hit(d.localPosition)),
            onHorizontalDragUpdate: (d) => _select(hit(d.localPosition)),
            child: Stack(
              clipBehavior: Clip.none,
              children: [
                Positioned.fill(
                  child: RepaintBoundary(
                    child: CustomPaint(
                      painter: _XYPainter(geo, styles, _active, _motion, pinned: widget.pinned != null),
                    ),
                  ),
                ),
                if (widget.pinned case final scroll?)
                  Positioned.fill(
                    child: RepaintBoundary(
                      child: CustomPaint(
                        painter: _PinnedTicks(
                          scroll: scroll,
                          styles: styles,
                          left: geo.plot.left,
                          ticks: geo.ticks,
                          labels: geo.tickLabels,
                          scaleAt: () => geo.left(_motion.at(geo.chart, geo.scale).$2),
                          motion: _motion.listenable,
                          right: box.maxWidth - geo.plot.right,
                          rightTicks: geo.rightTicks,
                          rightLabels: geo.rightLabels,
                          rightScaleAt: () => geo.right(_motion.at(geo.chart, geo.scale).$2),
                        ),
                      ),
                    ),
                  ),
                if (_active case final index?)
                  _tooltip(
                    context,
                    anchor: geo.x(index),
                    below: 0,
                    above: 0,
                    avoid: geo.topAt(index),
                    width: box.maxWidth,
                    title: chart.categories[index],
                    rows: _categoryRows(context, index),
                  ),
              ],
            ),
          );
        },
      ),
    );
  }

  // ── 横向柱状 ──────────────────────────────────────────

  Widget _hbar(BuildContext context, _Styles styles) {
    final chart = _chart;
    final n = chart.categories.length;
    final rowHeight = widget.height == null
        ? math.max(DshUiMetrics.hbarRow, (chart.stacked ? 1 : chart.series.length) * 10.0 + 14)
        : widget.height! / n;
    return SizedBox(
      height: rowHeight * n,
      child: LayoutBuilder(
        builder: (context, box) {
          final geo = _cached(box.biggest, styles, () => _HBarGeometry(chart, box.biggest, rowHeight, styles));
          int? hit(Offset p) => (p.dy / rowHeight).floor().clamp(0, n - 1);
          return GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTapUp: (d) => _toggle(hit(d.localPosition)),
            child: Stack(
              clipBehavior: Clip.none,
              children: [
                Positioned.fill(
                  child: RepaintBoundary(child: CustomPaint(painter: _HBarPainter(geo, styles, _active, _motion))),
                ),
                if (_active case final index?)
                  _tooltip(
                    context,
                    anchor: geo.barLeft + geo.barWidth / 2,
                    below: (index + 1) * rowHeight,
                    above: index * rowHeight,
                    width: box.maxWidth,
                    title: chart.categories[index],
                    rows: _categoryRows(context, index),
                  ),
              ],
            ),
          );
        },
      ),
    );
  }

  /// Each series' value in category [index]; a stack ends with its total.
  List<_TipRow> _categoryRows(BuildContext context, int index) {
    final chart = _chart;
    final palette = DshUiPalette.of(context);
    var total = 0.0;
    var parts = 0;
    final rows = <_TipRow>[];
    for (var s = 0; s < chart.series.length; s++) {
      final series = chart.series[s];
      final value = series.values[index];
      if (_stacks(chart, s) && value != null) {
        total += value;
        parts++;
      }
      rows.add(
        _TipRow(
          color: palette[s % palette.length],
          value: dshUiWithUnit(value, series.right ? chart.unitRight : chart.unit),
          name: chart.series.length > 1 || series.name != null
              ? series.name ?? context.l10n.viewChartSeries(s + 1)
              : null,
        ),
      );
    }
    if (parts > 1) rows.add(_TipRow(value: dshUiWithUnit(total, chart.unit), name: context.l10n.viewChartTotal));
    return rows;
  }

  // ── 环形 ──────────────────────────────────────────────

  Widget _donut(BuildContext context, _Styles styles) {
    final theme = Theme.of(context);
    final dsh = DshColors.of(context);
    final chart = _chart;
    final other = DshUiPalette.other(context);
    final slices = _DonutSlices.of(chart, styles.palette, other);
    final total = slices.total;
    final active = _active == null || _active! >= slices.items.length ? null : slices.items[_active!];
    final unit = chart.unit;

    final center = Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        AnimatedSwitcher(
          duration: AppMotion.of(context, AppMotion.quick),
          child: FittedBox(
            key: ValueKey(_active),
            fit: BoxFit.scaleDown,
            child: Text.rich(
              dshUiNumberSpan(
                active == null ? dshUiWithUnit(total, unit) : dshUiWithUnit(active.value, unit),
                number: theme.textTheme.titleMedium!.copyWith(color: theme.colorScheme.onSurface),
                unit: theme.textTheme.labelSmall!.copyWith(color: theme.colorScheme.onSurfaceVariant, fontSize: 11),
              ),
              maxLines: 1,
              textAlign: TextAlign.center,
            ),
          ),
        ),
        const SizedBox(height: 2),
        Text(
          active == null ? context.l10n.viewChartTotal : active.label,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          textAlign: TextAlign.center,
          style: theme.textTheme.labelSmall?.copyWith(color: dsh.textTertiary),
        ),
      ],
    );

    Widget ring(double dimension) => SizedBox.square(
      dimension: dimension,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTapUp: (d) {
          // Mid-glide, the slices as they are drawn.
          final (shown, _) = _motion.at(chart, const []);
          final now = identical(shown, chart) ? slices : _DonutSlices.of(shown, styles.palette, other);
          _toggle(now.indexAt(d.localPosition, Size.square(dimension)));
        },
        child: Stack(
          alignment: Alignment.center,
          children: [
            Positioned.fill(
              child: RepaintBoundary(
                child: CustomPaint(painter: _DonutPainter(slices, chart, other, styles, _active, _motion)),
              ),
            ),
            SizedBox(width: dimension - 56, child: center),
          ],
        ),
      ),
    );

    final legend = Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (var i = 0; i < slices.items.length; i++)
          _DonutLegendRow(
            slice: slices.items[i],
            total: total,
            unit: unit,
            active: _active == i,
            dimmed: styles.fadeUnselected && _active != null && _active != i,
            onTap: () => _toggle(i),
          ),
      ],
    );

    final height = widget.height;
    return LayoutBuilder(
      builder: (context, box) {
        final wide = box.maxWidth >= 320;
        final legendHeight = slices.items.length * _DonutLegendRow.height;
        final dimension = height == null
            ? DshUiMetrics.donut
            : wide
            ? math.max(DshUiMetrics.donut / 2, math.min(height, box.maxWidth * 0.45))
            : math.max(DshUiMetrics.donut / 2, math.min(box.maxWidth * 0.8, height - legendHeight - 16));
        final Widget laid = wide
            ? Row(
                children: [
                  ring(dimension),
                  const SizedBox(width: 20),
                  Expanded(child: legend),
                ],
              )
            : Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Center(child: ring(dimension)),
                  const SizedBox(height: 16),
                  legend,
                ],
              );
        return height == null
            ? laid
            : SizedBox(
                height: height,
                child: Center(child: laid),
              );
      },
    );
  }

  // ── 提示框 ────────────────────────────────────────────

  Widget _tooltip(
    BuildContext context, {
    required double anchor,
    required double below,
    required double above,
    double? avoid,
    required double width,
    String? title,
    required List<_TipRow> rows,
  }) {
    final theme = Theme.of(context);
    final dsh = DshColors.of(context);
    final valueStyle = theme.textTheme.labelLarge!.copyWith(color: theme.colorScheme.onSurface);
    final unitStyle = theme.textTheme.labelSmall!.copyWith(color: theme.colorScheme.onSurfaceVariant, fontSize: 11);
    final nameStyle = theme.textTheme.labelSmall?.copyWith(color: theme.colorScheme.onSurfaceVariant, fontSize: 12);
    final keyed = rows.any((r) => r.color != null);
    return Positioned.fill(
      child: IgnorePointer(
        child: CustomSingleChildLayout(
          delegate: _TooltipLayout(anchor, below: below, above: above, avoid: avoid, scroll: widget.pinned),
          child: GlassSurface(
            tier: GlassTier.sheet,
            blur: false,
            borderRadius: const BorderRadius.all(Radius.circular(12)),
            padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
            child: ConstrainedBox(
              constraints: BoxConstraints(maxWidth: math.max(120, width * 0.8)),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (title != null && title.isNotEmpty)
                    Text(
                      title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.labelSmall?.copyWith(color: dsh.textTertiary),
                    ),
                  for (final (i, row) in rows.indexed)
                    Padding(
                      padding: EdgeInsets.only(top: i == 0 && (title == null || title.isEmpty) ? 0 : 4),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          // Keys share one column, so the numbers line up.
                          if (keyed)
                            SizedBox(
                              width: 12,
                              child: row.color == null
                                  ? null
                                  : Align(
                                      alignment: Alignment.centerLeft,
                                      child: _Key(color: row.color!, shape: row.shape),
                                    ),
                            ),
                          if (keyed) const SizedBox(width: 8),
                          Text.rich(dshUiNumberSpan(row.value, number: valueStyle, unit: unitStyle)),
                          if (row.name case final name?) ...[
                            const SizedBox(width: 8),
                            Flexible(
                              child: Text(name, maxLines: 1, overflow: TextOverflow.ellipsis, style: nameStyle),
                            ),
                          ],
                        ],
                      ),
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  String _semantics(DshUiChart chart) {
    final data = switch (chart.kind) {
      DshUiChartKind.scatter => _scatterSemantics(chart),
      DshUiChartKind.gauge => _gaugeSemantics(chart),
      DshUiChartKind.heatmap => _heatSemantics(chart),
      DshUiChartKind.gantt => _ganttSemantics(chart),
      DshUiChartKind.funnel => _funnelSemantics(chart),
      DshUiChartKind.waterfall => _waterfallSemantics(chart),
      DshUiChartKind.boxplot => _boxSemantics(chart),
      DshUiChartKind.candlestick => _candleSemantics(chart),
      _ => _categorySemantics(chart),
    };
    return appL10n.viewChartSemantics(_kindName(chart), data);
  }
}

String _categorySemantics(DshUiChart chart) {
  final parts = <String>[];
  for (final series in chart.series) {
    final unit = series.right ? chart.unitRight : chart.unit;
    final data = [
      for (var i = 0; i < chart.categories.length; i++)
        '${chart.categories[i]} ${dshUiWithUnit(series.values[i], unit)}',
    ].join(appL10n.viewListSeparator);
    parts.add(series.name == null ? data : appL10n.viewLabeledValue(series.name!, data));
  }
  return parts.join(appL10n.viewSemicolonSeparator);
}

String _kindName(DshUiChart chart) => switch (chart.kind) {
  DshUiChartKind.bar when chart.stacked => appL10n.viewChartStackedBar,
  DshUiChartKind.bar when chart.series.any((s) => s.line) => appL10n.viewChartCombo,
  DshUiChartKind.bar => appL10n.viewChartBar,
  DshUiChartKind.hbar when chart.stacked => appL10n.viewChartStackedHorizontalBar,
  DshUiChartKind.hbar => appL10n.viewChartHorizontalBar,
  DshUiChartKind.line => appL10n.viewChartLine,
  DshUiChartKind.area when chart.stacked => appL10n.viewChartStackedArea,
  DshUiChartKind.area => appL10n.viewChartArea,
  DshUiChartKind.donut => appL10n.viewChartDonut,
  DshUiChartKind.scatter when chart.bubble => appL10n.viewChartBubble,
  DshUiChartKind.scatter => appL10n.viewChartScatter,
  DshUiChartKind.radar => appL10n.viewChartRadar,
  DshUiChartKind.gauge => appL10n.viewChartGauge,
  DshUiChartKind.heatmap => appL10n.viewChartHeatmap,
  DshUiChartKind.gantt => appL10n.viewChartGantt,
  DshUiChartKind.funnel => appL10n.viewChartFunnel,
  DshUiChartKind.waterfall => appL10n.viewChartWaterfall,
  DshUiChartKind.boxplot => appL10n.viewChartBoxplot,
  DshUiChartKind.candlestick => appL10n.viewChartCandlestick,
};

/// Series [s] of [chart] stands on the ones before it.
bool _stacks(DshUiChart chart, int s) => chart.stacked && !chart.series[s].right && !chart.series[s].line;

/// What the painters animate: the first grow and a glide from [from].
class _Motion {
  const _Motion(this.grow, this.morph, this.from, this.fromScale);

  final Animation<double> grow;
  final Animation<double> morph;
  final DshUiChart? from;
  final List<double>? fromScale;

  Listenable get listenable => Listenable.merge([grow, morph]);

  /// The chart and its scale as they are drawn now.
  (DshUiChart, List<double>) at(DshUiChart to, List<double> scale) {
    final from = this.from;
    final fromScale = this.fromScale;
    final t = morph.value;
    if (from == null || fromScale == null || t >= 1) return (to, scale);
    return (dshUiLerpChart(from, to, t), _lerpList(fromScale, scale, t));
  }

  bool same(_Motion other) => identical(other.from, from) && identical(other.fromScale, fromScale);
}

enum _KeyShape { square, line, dot }

_KeyShape _keyShape(DshUiChart chart, int s) => switch (chart.kind) {
  DshUiChartKind.bar => chart.series[s].line ? _KeyShape.line : _KeyShape.square,
  DshUiChartKind.hbar || DshUiChartKind.gantt => _KeyShape.square,
  DshUiChartKind.scatter => _KeyShape.dot,
  _ => _KeyShape.line,
};

/// 图例 / 提示里的系列标记：柱用小方块，线用短线，点用圆点。
class _Key extends StatelessWidget {
  const _Key({required this.color, this.shape = _KeyShape.line});

  final Color color;
  final _KeyShape shape;

  @override
  Widget build(BuildContext context) {
    final line = shape == _KeyShape.line;
    return Container(
      width: line ? 12 : 8,
      height: line ? 2 : 8,
      decoration: BoxDecoration(
        color: color,
        borderRadius: BorderRadius.circular(switch (shape) {
          _KeyShape.line => 1,
          _KeyShape.square => 2,
          _KeyShape.dot => 4,
        }),
      ),
    );
  }
}

/// A line of a tooltip: [value] (number and unit), then [name].
class _TipRow {
  const _TipRow({this.color, this.shape = _KeyShape.line, required this.value, this.name});

  final Color? color;
  final _KeyShape shape;
  final String value;
  final String? name;
}

/// 提示框的位置：水平以 [anchor] 为中心、夹在图内；竖直放在 [below] 之下，
/// 放不下就放到 [above] 之上；会盖住被点的那个点（[avoid]）时挪到它下面
/// （下面放不下就放上面）。
class _TooltipLayout extends SingleChildLayoutDelegate {
  _TooltipLayout(this.anchor, {required this.below, required this.above, this.avoid, this.scroll})
    : super(relayout: scroll);

  final double anchor;
  final double below;
  final double above;
  final double? avoid;

  /// The sideways scroll of a page the chart is wider than: the readout
  /// stays within the part of the chart in view.
  final ScrollController? scroll;

  /// The part of a chart [width] wide in view: all of it, unless it scrolls.
  (double, double) _inView(double width) {
    final scroll = this.scroll;
    if (scroll == null || !scroll.hasClients) return (0, width);
    final position = scroll.position;
    if (!position.hasPixels || !position.hasViewportDimension) return (0, width);
    final from = position.pixels.clamp(0.0, width).toDouble();
    return (from, math.min(width, from + position.viewportDimension));
  }

  /// As tall as it needs: over a chart shorter than its rows it runs past
  /// the chart's bottom rather than overflow. No wider than what is in view.
  @override
  BoxConstraints getConstraintsForChild(BoxConstraints constraints) {
    final (from, to) = _inView(constraints.maxWidth);
    return BoxConstraints(maxWidth: math.max(0.0, to - from));
  }

  @override
  Offset getPositionForChild(Size size, Size child) {
    final (from, to) = _inView(size.width);
    final x = (anchor - child.width / 2).clamp(from, math.max(from, to - child.width));
    var y = below + child.height <= size.height ? below : math.max(0.0, above - child.height);
    final point = avoid;
    if (point != null && y < point + 8 && y + child.height > point - 8) {
      final under = point + 12;
      y = under + child.height <= size.height ? under : math.max(0.0, point - 12 - child.height);
    }
    return Offset(x.toDouble(), y);
  }

  @override
  bool shouldRelayout(_TooltipLayout old) =>
      old.anchor != anchor || old.below != below || old.above != above || old.avoid != avoid || old.scroll != scroll;
}

class _Styles {
  const _Styles({
    required this.tick,
    required this.category,
    required this.value,
    required this.label,
    required this.grid,
    required this.baseline,
    required this.guide,
    required this.surface,
    required this.ink,
    required this.primary,
    required this.tones,
    required this.dark,
    required this.palette,
    required this.scaler,
    required this.fadeUnselected,
  });

  final TextStyle tick;
  final TextStyle category;
  final TextStyle value;
  final TextStyle label;
  final Color grid;
  final Color baseline;
  final Color guide;
  final Color surface;
  final Color ink;
  final Color primary;

  /// good, warn, bad, info.
  final List<Color> tones;
  final bool dark;
  final List<Color> palette;
  final TextScaler scaler;
  // V2 colours were checked against this opaque surface. Do not reduce their
  // alpha on selection; tooltips, guides and ring width retain the highlight.
  final bool fadeUnselected;

  Color series(int i) => palette[i % palette.length];

  Color tone(DshUiTone tone) => switch (tone) {
    DshUiTone.good => tones[0],
    DshUiTone.warn => tones[1],
    DshUiTone.bad => tones[2],
    DshUiTone.info || DshUiTone.muted => tones[3],
  };

  TextPainter text(String text, TextStyle style, {double? maxWidth}) => span(
    TextSpan(text: text, style: style),
    maxWidth: maxWidth,
  );

  double textWidth(String sample, TextStyle style, {double? maxWidth}) {
    final p = text(sample, style, maxWidth: maxWidth);
    try {
      return p.width;
    } finally {
      p.dispose();
    }
  }

  double textHeight(String sample, TextStyle style) {
    final p = text(sample, style);
    try {
      return p.height;
    } finally {
      p.dispose();
    }
  }

  TextPainter span(InlineSpan span, {double? maxWidth}) =>
      TextPainter(text: span, textDirection: TextDirection.ltr, textScaler: scaler, maxLines: 1, ellipsis: '…')
        ..layout(maxWidth: maxWidth ?? double.infinity);

  /// 「68.4%」：数字等宽，单位小一号、淡一档。
  TextPainter number(String text) => span(
    dshUiNumberSpan(
      text,
      number: value,
      unit: value.copyWith(fontSize: (value.fontSize ?? 11) - 1, color: tick.color),
    ),
  );

  @override
  bool operator ==(Object other) =>
      other is _Styles &&
      other.tick == tick &&
      other.category == category &&
      other.value == value &&
      other.label == label &&
      other.grid == grid &&
      other.baseline == baseline &&
      other.guide == guide &&
      other.surface == surface &&
      other.ink == ink &&
      other.primary == primary &&
      listEquals(other.tones, tones) &&
      other.dark == dark &&
      listEquals(other.palette, palette) &&
      other.scaler == scaler &&
      other.fadeUnselected == fadeUnselected;

  @override
  int get hashCode => Object.hash(tick, category, value, label, grid, surface, ink, primary, dark, scaler);
}

abstract interface class _Disposable {
  void dispose();
}

void _disposePainters(Iterable<TextPainter?> painters) {
  for (final painter in painters) {
    painter?.dispose();
  }
}

/// Maps values onto [start]..[end] pixels (either way round) for [lo]..[hi].
class _Scale {
  const _Scale(this.lo, this.hi, this.start, this.end);

  final double lo;
  final double hi;
  final double start;
  final double end;

  double call(double value) {
    if (!(hi > lo)) return start;
    final t = _fraction(value, lo, hi);
    if (t.isNaN) return start;
    return start + (end - start) * t.clamp(-0.05, 1.05);
  }

  /// Where 0 is, or the nearer end when 0 is out of range.
  double get zero => call(math.max(lo, math.min(0, hi)));

  /// [at] (a pixel) lies within the drawn range.
  bool shows(double at) => at >= math.min(start, end) - 0.5 && at <= math.max(start, end) + 0.5;
}

/// The axis title of a scatter: its name, with the unit after it.
String? _axisTitle(String? label, String? unit) {
  final hasUnit = unit != null && unit.isNotEmpty;
  if (label == null || label.isEmpty) return hasUnit ? unit : null;
  return hasUnit ? appL10n.viewChartAxisTitle(label, unit) : label;
}

// ───────────────────────── 环形 ─────────────────────────

class _Slice {
  const _Slice(this.label, this.value, this.color);

  final String label;
  final double? value;
  final Color color;

  /// 画进环里的量（≤ 0 和空值不画）。
  double get drawn => value != null && value! > 0 ? value! : 0;
}

class _DonutSlices {
  _DonutSlices(this.items) : total = items.fold(0, (sum, s) => sum + s.drawn);

  /// 超过 6 类：前 5 类照画，其余合成「其他」。
  factory _DonutSlices.of(DshUiChart chart, List<Color> palette, Color other) {
    final values = chart.series.first.values;
    final n = chart.categories.length;
    final keep = n > palette.length ? palette.length - 1 : n;
    final items = [for (var i = 0; i < keep; i++) _Slice(chart.categories[i], values[i], palette[i % palette.length])];
    if (keep < n) {
      var rest = 0.0;
      for (var i = keep; i < n; i++) {
        final v = values[i];
        if (v != null && v > 0) rest += v;
      }
      items.add(_Slice(appL10n.commonOther, rest, other));
    }
    return _DonutSlices(items);
  }

  final List<_Slice> items;
  final double total;

  int? indexAt(Offset p, Size size) {
    final center = size.center(Offset.zero);
    final d = p - center;
    final radius = size.shortestSide / 2;
    if (d.distance > radius || d.distance < radius - 40 || total <= 0) {
      return null;
    }
    var angle = math.atan2(d.dy, d.dx) + math.pi / 2;
    if (angle < 0) angle += 2 * math.pi;
    var start = 0.0;
    for (var i = 0; i < items.length; i++) {
      final sweep = items[i].drawn / total * 2 * math.pi;
      if (angle >= start && angle < start + sweep) return i;
      start += sweep;
    }
    return null;
  }
}

class _DonutPainter extends CustomPainter {
  _DonutPainter(this.slices, this.chart, this.other, this.styles, this.active, this.motion)
    : super(repaint: motion.listenable);

  final _DonutSlices slices;
  final DshUiChart chart;
  final Color other;
  final _Styles styles;
  final int? active;
  final _Motion motion;

  static const thickness = 18.0;

  @override
  void paint(Canvas canvas, Size size) {
    final (shown, _) = motion.at(chart, const []);
    final slices = identical(shown, chart) ? this.slices : _DonutSlices.of(shown, styles.palette, other);
    final center = size.center(Offset.zero);
    final radius = size.shortestSide / 2 - thickness / 2 - 2;
    final rect = Rect.fromCircle(center: center, radius: radius);
    final total = slices.total;
    if (total <= 0) {
      canvas.drawCircle(
        center,
        radius,
        Paint()
          ..color = styles.grid
          ..style = PaintingStyle.stroke
          ..strokeWidth = thickness,
      );
      return;
    }
    final drawn = slices.items.where((s) => s.drawn > 0).length;
    // 2dp 的表面缝（按弧长换成角度）；只有一块时不留缝。
    final gap = drawn > 1 ? 2 / radius : 0.0;
    final sweepTotal = 2 * math.pi * motion.grow.value;
    var start = -math.pi / 2;
    final paint = Paint()..style = PaintingStyle.stroke;
    for (var i = 0; i < slices.items.length; i++) {
      final slice = slices.items[i];
      if (slice.drawn <= 0) continue;
      final sweep = slice.drawn / total * sweepTotal;
      final visible = sweep - gap;
      if (visible > 0.001) {
        final dim = styles.fadeUnselected && active != null && active != i;
        canvas.drawArc(
          rect,
          start + gap / 2,
          visible,
          false,
          paint
            ..color = slice.color.withValues(alpha: dim ? 0.3 : 1)
            ..strokeWidth = active == i ? thickness + 4 : thickness,
        );
      }
      start += sweep;
    }
  }

  @override
  bool shouldRepaint(_DonutPainter old) =>
      old.chart != chart || old.active != active || old.styles != styles || !old.motion.same(motion);
}

class _DonutLegendRow extends StatelessWidget {
  const _DonutLegendRow({
    required this.slice,
    required this.total,
    required this.unit,
    required this.active,
    required this.dimmed,
    required this.onTap,
  });

  static const height = 28.0;

  final _Slice slice;
  final double total;
  final String? unit;
  final bool active;
  final bool dimmed;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final dsh = DshColors.of(context);
    // 百分比统一一位小数，一列对得齐。
    final percent = total > 0 && slice.value != null && slice.value! > 0
        ? '${(slice.value! / total * 100).toStringAsFixed(1)}%'
        : '—';
    final body = theme.textTheme.bodySmall!;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: AnimatedOpacity(
        opacity: dimmed ? 0.45 : 1,
        duration: AppMotion.of(context, AppMotion.quick),
        child: SizedBox(
          height: height,
          child: Row(
            children: [
              _Key(color: slice.color, shape: _KeyShape.square),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  slice.label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: body.copyWith(
                    color: theme.colorScheme.onSurface,
                    fontWeight: active ? FontWeight.w600 : FontWeight.w400,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Text.rich(
                dshUiNumberSpan(
                  dshUiWithUnit(slice.value, unit),
                  number: body.copyWith(color: theme.colorScheme.onSurface),
                  unit: body.copyWith(fontSize: (body.fontSize ?? 12) - 1, color: dsh.textTertiary),
                ),
              ),
              SizedBox(
                width: 52,
                child: Text(
                  percent,
                  textAlign: TextAlign.right,
                  style: AppType.tabular(body.copyWith(color: dsh.textTertiary)),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
