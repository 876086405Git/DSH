// The `chart` component: its data and its lenient reader. Model cards (live
// ones too) also get scatter / bubble, radar, gauge and heatmap, stacked bars
// and areas, lines over bars on their own right-hand axis, gantt, funnel,
// waterfall, box plot and candlestick. A plugin view keeps the v1 kinds: its
// SDK schema does not change.

part of 'dsh_ui_model.dart';

enum DshUiChartKind {
  bar,
  hbar,
  line,
  area,
  donut,
  scatter,
  radar,
  gauge,
  heatmap,
  gantt,
  funnel,
  waterfall,
  boxplot,
  candlestick,
}

/// Limits of the kinds only model cards have.
abstract final class DshUiChartLimits {
  static const scatterPoints = 300;
  static const radarMinAxes = 3;
  static const radarMaxAxes = 12;
  static const radarSeries = 4;

  /// A 7 × 53 contribution calendar fits.
  static const heatCells = 400;
  static const heatColumns = 60;
  static const heatRows = 31;
  static const gaugeBands = 6;
  static const ganttTasks = 40;
  static const funnelStages = 12;
  static const waterfallSteps = 40;
  static const boxes = 20;
  static const boxValues = 2000;
  static const boxOutliers = 200;

  /// The most recent ones are kept.
  static const candles = 250;
}

/// 图表的一组数据。[values] 与类别一一对应；缺的或不是有限数的位置是 null。
final class DshUiSeries {
  const DshUiSeries({this.name, this.values = const [], this.line = false, this.right = false, this.points = const []});

  final String? name;
  final List<double?> values;

  /// In a bar chart: drawn as a line over the bars.
  final bool line;

  /// Read on the right-hand axis ([DshUiChart.unitRight]).
  final bool right;

  /// A scatter chart's points.
  final List<DshUiPoint> points;
}

/// A point of a scatter chart; a [size] makes it a bubble (sized by area).
final class DshUiPoint {
  const DshUiPoint(this.x, this.y, {this.size, this.label});

  final double x;
  final double y;
  final double? size;
  final String? label;
}

/// A stretch of a gauge's track, from the band before it (or the minimum)
/// up to [to].
final class DshUiGaugeBand {
  const DshUiGaugeBand(this.to, this.tone);

  final double to;
  final DshUiTone tone;
}

final class DshUiGauge {
  const DshUiGauge({required this.value, this.min = 0, this.max = 100, this.target, this.bands = const [], this.label});

  final double value;
  final double min;
  final double max;
  final double? target;

  /// Ascending by [DshUiGaugeBand.to], inside [min]..[max].
  final List<DshUiGaugeBand> bands;
  final String? label;
}

/// A heatmap's grid: one row of [values] per [rows] label, one value per
/// [columns] label; null is an empty cell. Labels may be empty.
final class DshUiHeatmap {
  const DshUiHeatmap({required this.columns, required this.rows, required this.values});

  final List<String> columns;
  final List<String> rows;
  final List<List<double?>> values;
}

/// A task of a gantt chart. Times are wall-clock times kept in UTC (a day is
/// always 24 hours); a date alone runs to the end of that day.
final class DshUiGanttTask {
  const DshUiGanttTask({
    required this.name,
    required this.start,
    required this.end,
    this.progress,
    this.group,
    this.milestone = false,
  });

  final String name;
  final DateTime start;

  /// [start] for a milestone.
  final DateTime end;

  /// 0..1.
  final double? progress;
  final String? group;
  final bool milestone;
}

final class DshUiGantt {
  const DshUiGantt({required this.tasks, this.today, this.showToday = true, this.timed = false});

  /// One per [DshUiChart.categories] entry (its name).
  final List<DshUiGanttTask> tasks;

  /// Where the today line goes; null for now (drawn when inside the plan).
  final DateTime? today;
  final bool showToday;

  /// Some time has a time of day: hours on the axis and in the readouts.
  final bool timed;

  /// The groups, in the order they first come.
  List<String> get groups => {
    for (final t in tasks)
      if (t.group != null) t.group!,
  }.toList();
}

/// A box of a box plot: the whiskers' ends, the quartiles and the median,
/// and the values past the whiskers.
final class DshUiBox {
  const DshUiBox({
    required this.min,
    required this.q1,
    required this.median,
    required this.q3,
    required this.max,
    this.outliers = const [],
    this.outlierTotal,
    this.count,
  });

  final double min;
  final double q1;
  final double median;
  final double q3;
  final double max;

  /// The outliers drawn: at most [DshUiChartLimits.boxOutliers].
  final List<double> outliers;

  /// How many outliers there are, when more than are drawn.
  final int? outlierTotal;

  int get outlierCount => outlierTotal ?? outliers.length;

  /// How many values it was worked out from (null when given as five).
  final int? count;
}

final class DshUiBoxplot {
  const DshUiBoxplot({required this.boxes, this.horizontal = false});

  /// One per [DshUiChart.categories] entry.
  final List<DshUiBox> boxes;
  final bool horizontal;
}

final class DshUiCandle {
  const DshUiCandle({required this.open, required this.high, required this.low, required this.close, this.volume});

  final double open;
  final double high;
  final double low;
  final double close;
  final double? volume;
}

final class DshUiCandles {
  const DshUiCandles({required this.candles, this.riseRed = true});

  /// One per [DshUiChart.categories] entry (its time).
  final List<DshUiCandle> candles;

  /// A rise is red and a fall green (the Chinese convention), or the other
  /// way round.
  final bool riseRed;

  bool get volume => candles.any((c) => c.volume != null);
}

/// `chart`：柱状 / 横向柱状 / 折线 / 面积 / 环形；模型卡另有散点（气泡）、
/// 雷达、仪表、热力图、甘特图、漏斗、瀑布、箱线图和 K 线。
final class DshUiChart extends DshUiNode {
  const DshUiChart({
    required super.path,
    required this.kind,
    this.categories = const [],
    this.series = const [],
    this.unit,
    this.caption,
    super.truncation,
    this.stacked = false,
    this.unitRight,
    this.xLabel,
    this.yLabel,
    this.xUnit,
    this.trend = false,
    this.min,
    this.max,
    this.gauge,
    this.heatmap,
    this.gantt,
    this.boxplot,
    this.candles,
    this.totals = const [],
  });

  final DshUiChartKind kind;
  final List<String> categories;
  final List<DshUiSeries> series;

  /// The y unit (of the left axis when there are two).
  final String? unit;
  final String? caption;

  /// Bars / areas of the left axis stand on each other (a bar chart's lines
  /// do not).
  final bool stacked;
  final String? unitRight;

  /// Scatter axes.
  final String? xLabel;
  final String? yLabel;
  final String? xUnit;

  /// Scatter: a least-squares line per series.
  final bool trend;

  /// Radar: the rings' range; heatmap: the colour scale's.
  final double? min;
  final double? max;
  final DshUiGauge? gauge;
  final DshUiHeatmap? heatmap;
  final DshUiGantt? gantt;
  final DshUiBoxplot? boxplot;
  final DshUiCandles? candles;

  /// A waterfall's steps that show the running total (their value, if any,
  /// sets it) rather than a change.
  final List<bool> totals;

  /// Some point has a size.
  bool get bubble => kind == DshUiChartKind.scatter && series.any((s) => s.points.any((p) => p.size != null));

  /// A right-hand axis is drawn.
  bool get dual => series.any((s) => s.right);
}

/// The kinds a plugin view knows (its SDK schema).
DshUiChartKind? _pluginChartKind(Object? raw) => switch (raw) {
  null || DshUiMissing() || 'bar' || 'column' || 'columns' => DshUiChartKind.bar,
  'hbar' || 'barh' || 'horizontal' || 'horizontalBar' => DshUiChartKind.hbar,
  'line' || 'spline' => DshUiChartKind.line,
  'area' => DshUiChartKind.area,
  'donut' || 'pie' || 'doughnut' || 'ring' => DshUiChartKind.donut,
  _ => null,
};

/// A model card's kinds, and whether the name says stacked.
(DshUiChartKind, bool)? _modelChartKind(Object? raw) => switch (raw) {
  'scatter' || 'bubble' || 'points' => (DshUiChartKind.scatter, false),
  'radar' || 'spider' => (DshUiChartKind.radar, false),
  'gauge' || 'meter' || 'dial' => (DshUiChartKind.gauge, false),
  'heatmap' || 'heat' || 'calendar' || 'matrix' => (DshUiChartKind.heatmap, false),
  'gantt' || 'timeline' || 'schedule' || 'roadmap' => (DshUiChartKind.gantt, false),
  'funnel' => (DshUiChartKind.funnel, false),
  'waterfall' || 'bridge' => (DshUiChartKind.waterfall, false),
  'boxplot' || 'box' || 'boxPlot' || 'whisker' => (DshUiChartKind.boxplot, false),
  'candlestick' || 'candle' || 'kline' || 'ohlc' => (DshUiChartKind.candlestick, false),
  'stacked' || 'stackedBar' || 'stackedColumn' => (DshUiChartKind.bar, true),
  'stackedHbar' || 'stackedHorizontal' => (DshUiChartKind.hbar, true),
  'stackedArea' => (DshUiChartKind.area, true),
  'combo' || 'mixed' => (DshUiChartKind.bar, false),
  _ => switch (_pluginChartKind(raw)) {
    final kind? => (kind, false),
    null => null,
  },
};

bool _flag(Object? raw) => raw == true || raw == 'true';

DshUiNode _chart(Map<String, Object?> raw, String path, _Ctx ctx) {
  final rawKind = raw['kind'];
  final model = !ctx.p.plugin;
  DshUiChartKind? kind;
  var stacked = false;
  if (!model) {
    kind = _pluginChartKind(rawKind);
  } else if (_modelChartKind(rawKind) case (final k, final named)) {
    kind = k;
    stacked = named;
  }
  if (kind == null) {
    ctx.note(
      '$path.kind',
      model ? appL10n.viewChartUnknownKind(_show(rawKind)) : appL10n.viewUiUnknownChart(_show(rawKind)),
    );
    kind = DshUiChartKind.bar;
  }
  var unit = _clip(_string(raw['unit'])?.trim(), 12);
  final caption = _clip(_string(raw['caption']), DshUiLimits.label);
  if (kind == DshUiChartKind.scatter) return _scatter(raw, path, ctx, unit: unit, caption: caption);
  if (kind == DshUiChartKind.gauge) return _gauge(raw, path, ctx, unit: unit, caption: caption);
  if (kind == DshUiChartKind.heatmap) return _heatmap(raw, path, ctx, unit: unit, caption: caption);
  if (kind == DshUiChartKind.gantt) return _gantt(raw, path, ctx, caption: caption);
  if (kind == DshUiChartKind.funnel) return _funnel(raw, path, ctx, unit: unit, caption: caption);
  if (kind == DshUiChartKind.waterfall) return _waterfall(raw, path, ctx, unit: unit, caption: caption);
  if (kind == DshUiChartKind.boxplot) return _boxplot(raw, path, ctx, unit: unit, caption: caption);
  if (kind == DshUiChartKind.candlestick) return _candles(raw, path, ctx, unit: unit, caption: caption);

  final rawCategories = raw['categories'];
  // Too few or too many axes for a radar: the same data reads as bars.
  if (kind == DshUiChartKind.radar &&
      rawCategories is List &&
      rawCategories.isNotEmpty &&
      (rawCategories.length < DshUiChartLimits.radarMinAxes || rawCategories.length > DshUiChartLimits.radarMaxAxes)) {
    ctx.note('$path.categories', appL10n.viewChartRadarAxes(rawCategories.length));
    kind = DshUiChartKind.bar;
  }
  if (ctx.p.plugin && (_isEmpty(rawCategories) || _isEmpty(raw['series']))) {
    return DshUiEmpty(path: path, type: 'chart');
  }
  if (rawCategories is! List || rawCategories.isEmpty) {
    return ctx.broken('$path.categories', appL10n.viewUiExpectedCategories, type: 'chart');
  }
  final notes = <String>[];
  var categories = [for (final c in rawCategories.take(DshUiLimits.points + 1)) _clip(_string(c) ?? '', 40)!];
  if (categories.length > DshUiLimits.points) {
    ctx.note('$path.categories', appL10n.viewUiCategoryLimit(rawCategories.length, DshUiLimits.points));
    categories = categories.sublist(0, DshUiLimits.points);
    notes.add(appL10n.viewUiFirstPoints(DshUiLimits.points));
  }

  // 宽松：series 写成单个对象，或者 values 直接写在 chart 上。
  var rawSeries = raw['series'];
  if (rawSeries is Map) rawSeries = [rawSeries];
  // 宽松：series 直接写成一组数字。
  if (rawSeries is List && rawSeries.isNotEmpty && rawSeries.every((e) => e == null || e is num || e is String)) {
    rawSeries = [
      {'values': rawSeries},
    ];
  }
  if (rawSeries == null && raw['values'] is List) {
    rawSeries = [
      {'values': raw['values']},
    ];
  }
  if (rawSeries is! List || rawSeries.isEmpty) {
    return ctx.broken('$path.series', appL10n.viewUiExpectedSeries('{name?, values}'), type: 'chart');
  }
  final lines = model && kind == DshUiChartKind.bar;
  final twoAxes = model && (kind == DshUiChartKind.bar || kind == DshUiChartKind.line || kind == DshUiChartKind.area);
  final series = <DshUiSeries>[];
  for (var i = 0; i < rawSeries.length; i++) {
    final item = rawSeries[i];
    final at = '$path.series[$i]';
    // 宽松：series 里的一项直接是数字数组。
    final Object? values = item is Map ? item['values'] : item;
    if (values is! List) {
      ctx.note('$at.values', appL10n.viewUiSkippedSeries);
      continue;
    }
    if (values.length != categories.length && values.length != rawCategories.length) {
      ctx.note('$at.values', appL10n.viewUiValuesCategories(values.length, rawCategories.length));
    }
    var bad = 0;
    final parsed = <double?>[
      for (var j = 0; j < categories.length; j++)
        if (j < values.length) _chartValue(values[j], () => bad++) else null,
    ];
    if (bad > 0) ctx.note('$at.values', appL10n.viewUiNonFiniteValues(bad));
    final style = item is Map ? (item['kind'] ?? item['type']) : null;
    final axis = item is Map ? item['axis'] : null;
    series.add(
      DshUiSeries(
        name: item is Map ? _clip(_string(item['name']), 40) : null,
        values: List.unmodifiable(parsed),
        line: lines && (style == 'line' || style == 'spline' || style == 'area'),
        right: twoAxes && (axis == 'right' || axis == 'y2' || axis == 'secondary'),
      ),
    );
  }
  if (series.isEmpty) {
    return ctx.broken('$path.series', appL10n.viewUiNoSeries, type: 'chart');
  }
  var kept = series;
  final limit = kind == DshUiChartKind.radar ? DshUiChartLimits.radarSeries : DshUiLimits.series;
  if (kind == DshUiChartKind.donut && kept.length > 1) {
    ctx.note('$path.series', appL10n.viewUiDonutSeries(kept.length - 1));
    kept = kept.sublist(0, 1);
    notes.add(appL10n.viewUiFirstSeries);
  } else if (kept.length > limit) {
    ctx.note('$path.series', appL10n.viewUiSeriesLimit(kept.length, limit));
    kept = kept.sublist(0, limit);
    notes.add(appL10n.viewUiFirstSeriesCount(limit));
  }
  if (kept.every((s) => s.values.every((v) => v == null))) {
    if (ctx.p.plugin) return DshUiEmpty(path: path, type: 'chart');
    return ctx.broken('$path.series', appL10n.viewUiNoFiniteValues, type: 'chart');
  }
  final rightUnit = _clip(_string(raw['unitRight'] ?? raw['rightUnit'])?.trim(), 12);
  // Everything on the right is just one axis, on the left (with its unit).
  if (kept.every((s) => s.right)) {
    kept = [for (final s in kept) DshUiSeries(name: s.name, values: s.values, line: s.line)];
    if (rightUnit != null && rightUnit.isNotEmpty) unit = rightUnit;
  }
  if (model && !stacked) stacked = _flag(raw['stacked']);
  if (stacked) {
    if (kind != DshUiChartKind.bar && kind != DshUiChartKind.hbar && kind != DshUiChartKind.area) {
      ctx.note('$path.stacked', appL10n.viewChartStackedKinds);
      stacked = false;
    } else if (kept.where((s) => !s.right && !s.line).length < 2) {
      stacked = false;
    }
  }
  final dual = kept.any((s) => s.right);
  return DshUiChart(
    path: path,
    kind: kind,
    categories: List.unmodifiable(categories),
    series: List.unmodifiable(kept),
    unit: unit,
    caption: caption,
    stacked: stacked,
    unitRight: dual ? rightUnit : null,
    min: kind == DshUiChartKind.radar ? _number(raw['min'], '$path.min', ctx) : null,
    max: kind == DshUiChartKind.radar ? _number(raw['max'], '$path.max', ctx) : null,
    truncation: notes.isEmpty ? null : appL10n.viewUiTruncated(notes.join(appL10n.viewListSeparator)),
  );
}

/// 图表值：有限数；数字字符串里的千分位逗号和末尾的 % 也认。
double? _chartValue(Object? value, void Function() onBad) {
  if (value is DshUiMissing) return null;
  if (value is num) {
    if (value.isFinite) return value.toDouble();
    onBad();
    return null;
  }
  if (value is String) {
    var s = value.trim().replaceAll(',', '').replaceAll('_', '');
    if (s.endsWith('%')) s = s.substring(0, s.length - 1).trim();
    final parsed = double.tryParse(s);
    if (parsed != null && parsed.isFinite) return parsed;
  }
  if (value != null) onBad();
  return null;
}

// ── scatter ──────────────────────────────────────────

bool _looksLikePoint(Object? p) =>
    (p is List && p.length >= 2 && p.length <= 4 && p[0] is! List) ||
    (p is Map && p.containsKey('x') && p.containsKey('y'));

DshUiNode _scatter(Map<String, Object?> raw, String path, _Ctx ctx, {String? unit, String? caption}) {
  var rawSeries = raw['series'];
  if (rawSeries is Map) rawSeries = [rawSeries];
  if (rawSeries == null && raw['points'] is List) rawSeries = [raw['points']];
  // 宽松：series 直接写成一串点。
  if (rawSeries is List && rawSeries.isNotEmpty && rawSeries.every(_looksLikePoint)) rawSeries = [rawSeries];
  if (rawSeries is! List || rawSeries.isEmpty) {
    return ctx.broken('$path.series', appL10n.viewUiExpectedSeries('{name?, points: [[x, y]]}'), type: 'chart');
  }
  final notes = <String>[];
  final series = <DshUiSeries>[];
  var budget = DshUiChartLimits.scatterPoints;
  var total = 0;
  for (var i = 0; i < rawSeries.length; i++) {
    final item = rawSeries[i];
    final at = '$path.series[$i]';
    if (series.length >= DshUiLimits.series) {
      ctx.note('$path.series', appL10n.viewUiSeriesLimit(rawSeries.length, DshUiLimits.series));
      notes.add(appL10n.viewUiFirstSeriesCount(DshUiLimits.series));
      break;
    }
    final Object? points = item is Map ? (item['points'] ?? item['data'] ?? item['values']) : item;
    if (points is! List) {
      ctx.note('$at.points', appL10n.viewChartSkippedPoints);
      continue;
    }
    var bad = 0;
    final parsed = <DshUiPoint>[];
    for (final p in points) {
      total++;
      if (budget == 0) continue;
      final point = _scatterPoint(p);
      if (point == null) {
        bad++;
        continue;
      }
      parsed.add(point);
      budget--;
    }
    if (bad > 0) ctx.note('$at.points', appL10n.viewChartBadPoints(bad));
    series.add(
      DshUiSeries(name: item is Map ? _clip(_string(item['name']), 40) : null, points: List.unmodifiable(parsed)),
    );
  }
  if (total > DshUiChartLimits.scatterPoints) {
    ctx.note('$path.series', appL10n.viewChartPointLimit(total, DshUiChartLimits.scatterPoints));
    notes.add(appL10n.viewUiFirstPoints(DshUiChartLimits.scatterPoints));
  }
  if (series.every((s) => s.points.isEmpty)) {
    return ctx.broken('$path.series', appL10n.viewUiNoFiniteValues, type: 'chart');
  }
  return DshUiChart(
    path: path,
    kind: DshUiChartKind.scatter,
    series: List.unmodifiable(series),
    unit: unit,
    caption: caption,
    xUnit: _clip(_string(raw['xUnit'])?.trim(), 12),
    xLabel: _clip(_string(raw['xLabel']), 40),
    yLabel: _clip(_string(raw['yLabel']), 40),
    trend: _flag(raw['trend']),
    truncation: notes.isEmpty ? null : appL10n.viewUiTruncated(notes.join(appL10n.viewListSeparator)),
  );
}

/// `[x, y]`, `[x, y, size]`, `[x, y, size, label]` or `{x, y, size?, label?}`.
DshUiPoint? _scatterPoint(Object? p) {
  Object? x;
  Object? y;
  Object? size;
  Object? label;
  if (p is List && p.length >= 2) {
    x = p[0];
    y = p[1];
    if (p.length > 2) size = p[2];
    if (p.length > 3) label = p[3];
  } else if (p is Map) {
    x = p['x'];
    y = p['y'];
    size = p['size'] ?? p['r'] ?? p['z'];
    label = p['label'] ?? p['name'];
  } else {
    return null;
  }
  void ignore() {}
  final px = _chartValue(x, ignore);
  final py = _chartValue(y, ignore);
  if (px == null || py == null) return null;
  final s = _chartValue(size, ignore);
  return DshUiPoint(px, py, size: s != null && s > 0 ? s : null, label: _clip(_string(label), 40));
}

// ── gauge ────────────────────────────────────────────

DshUiNode _gauge(Map<String, Object?> raw, String path, _Ctx ctx, {String? unit, String? caption}) {
  final values = raw['values'];
  final value = _chartValue(raw['value'] ?? (values is List && values.isNotEmpty ? values.first : null), () {});
  if (value == null) return ctx.broken('$path.value', appL10n.viewUiExpectedFinite, type: 'chart');
  var min = _number(raw['min'], '$path.min', ctx) ?? 0;
  final givenMax = _number(raw['max'], '$path.max', ctx);
  var max = givenMax ?? (value > 100 && min < value ? _niceCeil(value) : 100);
  // A nice ceiling past what a double holds: as far as it goes.
  if (!max.isFinite) max = double.maxFinite;
  // No max, a min at or past 100: the arc still starts at that min.
  if (givenMax == null && max <= min) (min, max) = _rangeFrom(min);
  if (max <= min) {
    (min, max) = max < min ? (max, min) : _rangeFrom(min);
    ctx.note('$path.max', appL10n.viewChartGaugeRange(formatDshUiNumber(min), formatDshUiNumber(max)));
  }
  final bands = <DshUiGaugeBand>[];
  final rawBands = raw['bands'] ?? raw['ranges'];
  if (rawBands is List) {
    var bad = 0;
    for (final b in rawBands) {
      final to = b is Map ? _chartValue(b['to'] ?? b['max'], () {}) : null;
      final tone = b is Map ? _bandTone(b['tone'] ?? b['color']) : null;
      if (to == null || tone == null) {
        bad++;
      } else {
        bands.add(DshUiGaugeBand(to.clamp(min, max).toDouble(), tone));
      }
    }
    bands.sort((a, b) => a.to.compareTo(b.to));
    // A band that ends where the one before it did has no length.
    for (var i = bands.length - 1; i > 0; i--) {
      if (bands[i].to <= bands[i - 1].to) bands.removeAt(i);
    }
    if (bands.isNotEmpty && bands.first.to <= min) bands.removeAt(0);
    if (bands.length > DshUiChartLimits.gaugeBands) bands.removeRange(DshUiChartLimits.gaugeBands, bands.length);
    if (bad > 0) ctx.note('$path.bands', appL10n.viewChartBadBands(bad));
  } else if (rawBands != null && rawBands is! DshUiMissing) {
    ctx.note('$path.bands', appL10n.viewChartBadBands(1));
  }
  return DshUiChart(
    path: path,
    kind: DshUiChartKind.gauge,
    unit: unit,
    caption: caption,
    gauge: DshUiGauge(
      value: value,
      min: min,
      max: max,
      target: _number(raw['target'] ?? raw['goal'], '$path.target', ctx),
      bands: List.unmodifiable(bands),
      label: _clip(_string(raw['label'] ?? raw['name']), 40),
    ),
  );
}

DshUiTone? _bandTone(Object? raw) => switch (raw) {
  'good' || 'success' || 'positive' || 'green' => DshUiTone.good,
  'warn' || 'warning' || 'caution' || 'yellow' || 'orange' => DshUiTone.warn,
  'bad' || 'danger' || 'error' || 'negative' || 'red' => DshUiTone.bad,
  'info' || 'neutral' || 'blue' => DshUiTone.info,
  _ => null,
};

/// [min] and a finite max above it (as high again, or 1 above); at the very
/// top of what a double holds, a range that ends there.
(double, double) _rangeFrom(double min) {
  final up = min + math.max(min.abs(), 1);
  if (up.isFinite) return (min, up);
  return min < double.maxFinite ? (min, double.maxFinite) : (min / 2, min);
}

/// The smallest 1, 2, 2.5 or 5 × 10ⁿ at or above [value] (> 0).
double _niceCeil(double value) {
  final magnitude = math.pow(10, (math.log(value) / math.ln10).floor()).toDouble();
  for (final step in const [1.0, 2.0, 2.5, 5.0, 10.0]) {
    if (step * magnitude >= value) return step * magnitude;
  }
  return 10 * magnitude;
}

// ── heatmap ──────────────────────────────────────────

DshUiNode _heatmap(Map<String, Object?> raw, String path, _Ctx ctx, {String? unit, String? caption}) {
  final rawValues = raw['values'] ?? raw['data'] ?? raw['matrix'];
  final rawColumns = raw['x'] ?? raw['columns'] ?? raw['categories'];
  final rawRows = raw['y'] ?? raw['rows'];
  final columnLabels = rawColumns is List ? rawColumns : const [];
  final rowLabels = rawRows is List ? rawRows : const [];
  if (rawValues is! List || rawValues.isEmpty) {
    return ctx.broken('$path.values', appL10n.viewChartExpectedMatrix, type: 'chart');
  }
  final List<List<Object?>> grid;
  if (rawValues.every((r) => r is List)) {
    grid = [for (final r in rawValues) r as List];
  } else if (columnLabels.isNotEmpty) {
    // 宽松：一维数组按列数折成行。
    final n = columnLabels.length;
    grid = [for (var i = 0; i < rawValues.length; i += n) rawValues.sublist(i, math.min(i + n, rawValues.length))];
  } else {
    grid = [rawValues];
  }
  final columnCount = math.max(columnLabels.length, grid.fold<int>(0, (w, r) => math.max(w, r.length)));
  if (columnCount == 0) return ctx.broken('$path.values', appL10n.viewChartExpectedMatrix, type: 'chart');
  final rowCount = math.max(rowLabels.length, grid.length);
  final columns = math.min(columnCount, DshUiChartLimits.heatColumns);
  final rows = math.min(rowCount, math.min(DshUiChartLimits.heatRows, DshUiChartLimits.heatCells ~/ columns));
  final notes = <String>[];
  if (columns < columnCount || rows < rowCount) {
    ctx.note(
      '$path.values',
      appL10n.viewChartHeatLimit(
        DshUiChartLimits.heatCells,
        DshUiChartLimits.heatRows,
        DshUiChartLimits.heatColumns,
        rows,
        columns,
      ),
    );
    notes.add(appL10n.viewChartFirstCells(rows, columns));
  }
  var bad = 0;
  final values = [
    for (var r = 0; r < rows; r++)
      List<double?>.unmodifiable([
        for (var c = 0; c < columns; c++)
          r < grid.length && c < grid[r].length ? _chartValue(grid[r][c], () => bad++) : null,
      ]),
  ];
  if (bad > 0) ctx.note('$path.values', appL10n.viewUiNonFiniteValues(bad));
  if (values.every((row) => row.every((v) => v == null))) {
    return ctx.broken('$path.values', appL10n.viewUiNoFiniteValues, type: 'chart');
  }
  String label(List<Object?> labels, int i) => i < labels.length ? _clip(_string(labels[i]) ?? '', 24)! : '';
  return DshUiChart(
    path: path,
    kind: DshUiChartKind.heatmap,
    unit: unit,
    caption: caption,
    min: _number(raw['min'], '$path.min', ctx),
    max: _number(raw['max'], '$path.max', ctx),
    heatmap: DshUiHeatmap(
      columns: List.unmodifiable([for (var c = 0; c < columns; c++) label(columnLabels, c)]),
      rows: List.unmodifiable([for (var r = 0; r < rows; r++) label(rowLabels, r)]),
      values: List.unmodifiable(values),
    ),
    truncation: notes.isEmpty ? null : appL10n.viewUiTruncated(notes.join(appL10n.viewListSeparator)),
  );
}

// ── gantt ────────────────────────────────────────────

final _dateTime = RegExp(
  r'^\s*(\d{4})\s*[-/.年]\s*(\d{1,2})\s*[-/.月]\s*(\d{1,2})\s*日?'
  r'(?:(?:\s+|T)(\d{1,2})[:：](\d{2})(?::(\d{2})(?:\.\d+)?)?)?'
  r'\s*(?:Z|[+-]\d{2}:?\d{2})?\s*$',
);

/// [raw] read as [_date] does (for a candlestick's times on its axis).
(DateTime, bool)? dshUiParseDate(Object? raw) => _date(raw);

/// `2026-12-01`, `2026-12-01T09:30`, `2026/12/1 9:30`, `2026年12月1日` as
/// wall-clock time kept in UTC, and whether a time of day was given.
(DateTime, bool)? _date(Object? raw) {
  if (raw is! String) return null;
  final m = _dateTime.firstMatch(raw);
  if (m == null) return null;
  int at(int i) => int.parse(m.group(i) ?? '0');
  final (y, mo, d, h, mi, sec) = (at(1), at(2), at(3), at(4), at(5), at(6));
  if (mo < 1 || mo > 12 || d < 1 || d > 31 || h > 24 || mi > 59 || sec > 59) return null;
  // 2月30日 rolls over into March: not a date.
  if (DateTime.utc(y, mo, d).day != d) return null;
  // 24:00 is the midnight that ends the day; 24:01 is no time.
  if (h == 24 && (mi > 0 || sec > 0)) return null;
  return (DateTime.utc(y, mo, d, h, mi, sec), m.group(4) != null);
}

/// The longest a task given in days is drawn (a hundred years).
const _longestTaskDays = 36500;

DshUiNode _gantt(Map<String, Object?> raw, String path, _Ctx ctx, {String? caption}) {
  var rawTasks = raw['tasks'] ?? raw['items'] ?? raw['data'] ?? raw['series'];
  if (rawTasks is Map) rawTasks = [rawTasks];
  if (rawTasks is! List || rawTasks.isEmpty) {
    return ctx.broken('$path.tasks', appL10n.viewChartExpectedTasks, type: 'chart');
  }
  final notes = <String>[];
  if (rawTasks.length > DshUiChartLimits.ganttTasks) {
    ctx.note('$path.tasks', appL10n.viewChartItemLimit(rawTasks.length, DshUiChartLimits.ganttTasks));
    notes.add(appL10n.viewChartFirstItems(DshUiChartLimits.ganttTasks));
  }
  final tasks = <DshUiGanttTask>[];
  var bad = 0;
  var swapped = 0;
  var long = 0;
  var timed = false;
  for (final item in rawTasks.take(DshUiChartLimits.ganttTasks)) {
    final start = item is Map ? _date(item['start'] ?? item['from'] ?? item['begin'] ?? item['date']) : null;
    if (item is! Map || start == null) {
      bad++;
      continue;
    }
    timed |= start.$2;
    var from = start.$1;
    DateTime? to;
    // A date alone means the whole of that day: it ends at the next midnight.
    DateTime endOf(DateTime t, bool withTime) => withTime ? t : t.add(const Duration(days: 1));
    if (_date(item['end'] ?? item['to'] ?? item['finish'] ?? item['due']) case (final end, final withTime)) {
      timed |= withTime;
      // Before the start (a date alone: on an earlier day; the same day as
      // the start is that whole day): the other way round, each end keeping
      // how precisely it was given.
      final backwards = withTime ? end.isBefore(from) : end.isBefore(DateTime.utc(from.year, from.month, from.day));
      if (backwards) swapped++;
      (from, to) = backwards ? (end, endOf(from, start.$2)) : (from, endOf(end, withTime));
    } else if (_chartValue(item['days'] ?? item['duration'], () {}) case final days? when days > 0) {
      var minutes = (math.min(days, _longestTaskDays) * 24 * 60).round();
      if (days > _longestTaskDays) long++;
      // At least a minute; part of a day ends at a time of day.
      if (minutes == 0) minutes = 1;
      if (minutes % (24 * 60) != 0) timed = true;
      to = from.add(Duration(minutes: minutes));
    }
    final milestone = _flag(item['milestone']) || to == null;
    final rawProgress = item['progress'] ?? item['done'] ?? item['percent'];
    var progress = _chartValue(rawProgress, () {});
    // "40%" (and "1%") is a percentage; a number past 1 is one too.
    if (progress != null && (progress > 1 || (rawProgress is String && rawProgress.trim().endsWith('%')))) {
      progress /= 100;
    }
    tasks.add(
      DshUiGanttTask(
        name: _clip(_string(item['name'] ?? item['label'] ?? item['title'] ?? item['task']), 40) ?? '',
        start: from,
        end: milestone ? from : to,
        progress: milestone ? null : progress?.clamp(0.0, 1.0).toDouble(),
        group: _clip(_string(item['group'] ?? item['phase'] ?? item['stage'] ?? item['category'])?.trim(), 24),
        milestone: milestone,
      ),
    );
  }
  if (bad > 0) ctx.note('$path.tasks', appL10n.viewChartBadTasks(bad));
  if (swapped > 0) ctx.note('$path.tasks', appL10n.viewChartTaskSwapped(swapped));
  if (long > 0) ctx.note('$path.tasks', appL10n.viewChartLongTasks(long, _longestTaskDays ~/ 365));
  if (tasks.isEmpty) return ctx.broken('$path.tasks', appL10n.viewChartExpectedTasks, type: 'chart');
  final rawToday = raw['today'];
  final today = _date(rawToday)?.$1;
  if (rawToday is String && today == null) ctx.note('$path.today', appL10n.viewChartBadDate);
  return DshUiChart(
    path: path,
    kind: DshUiChartKind.gantt,
    caption: caption,
    categories: List.unmodifiable([for (final t in tasks) t.name]),
    gantt: DshUiGantt(
      tasks: List.unmodifiable(tasks),
      today: today,
      showToday: rawToday != false && rawToday != 'false' && rawToday != 'none',
      timed: timed,
    ),
    truncation: notes.isEmpty ? null : appL10n.viewUiTruncated(notes.join(appL10n.viewListSeparator)),
  );
}

// ── funnel / waterfall ───────────────────────────────

/// `[{label, value, …}]`, `[[label, value]]`, or `categories` with `values`
/// (or a first series): each entry's label, value (null when it is not a
/// finite number) and object (null for a pair).
List<(String, double?, Map<Object?, Object?>?)>? _labelled(
  Map<String, Object?> raw,
  List<String> keys,
  void Function(int index) onBad,
) {
  String label(Object? raw, int i) => _clip(_string(raw)?.trim(), 40) ?? '${i + 1}';
  for (final key in keys) {
    final list = raw[key];
    if (list is! List || list.isEmpty) continue;
    return [
      for (final (i, item) in list.indexed)
        switch (item) {
          Map() => (
            label(item['label'] ?? item['name'] ?? item['stage'] ?? item['step'], i),
            _chartValue(item['value'] ?? item['count'] ?? item['amount'], () => onBad(i)),
            item,
          ),
          List() when item.length >= 2 => (label(item[0], i), _chartValue(item[1], () => onBad(i)), null),
          _ => ('${i + 1}', _chartValue(item, () => onBad(i)), null),
        },
    ];
  }
  final categories = raw['categories'];
  final series = raw['series'];
  final values =
      raw['values'] ??
      switch (series) {
        [Map(:final values), ...] => values,
        List() when series.every((v) => v is num || v is String) => series,
        _ => null,
      };
  if (categories is! List || values is! List || values.isEmpty) return null;
  return [
    for (var i = 0; i < values.length; i++)
      (i < categories.length ? label(categories[i], i) : '${i + 1}', _chartValue(values[i], () => onBad(i)), null),
  ];
}

DshUiNode _funnel(Map<String, Object?> raw, String path, _Ctx ctx, {String? unit, String? caption}) {
  var bad = 0;
  var entries = _labelled(raw, const ['stages', 'steps', 'data', 'items'], (_) => bad++);
  if (entries == null) return ctx.broken('$path.stages', appL10n.viewChartExpectedStages, type: 'chart');
  final notes = <String>[];
  if (entries.length > DshUiChartLimits.funnelStages) {
    ctx.note('$path.stages', appL10n.viewChartItemLimit(entries.length, DshUiChartLimits.funnelStages));
    notes.add(appL10n.viewChartFirstItems(DshUiChartLimits.funnelStages));
    entries = entries.sublist(0, DshUiChartLimits.funnelStages);
  }
  if (bad > 0) ctx.note('$path.stages', appL10n.viewUiNonFiniteValues(bad));
  final negative = entries.where((e) => (e.$2 ?? 0) < 0).length;
  if (negative > 0) ctx.note('$path.stages', appL10n.viewChartNegativeStages(negative));
  final values = [for (final e in entries) e.$2 == null ? null : math.max(0.0, e.$2!)];
  if (values.every((v) => v == null)) return ctx.broken('$path.stages', appL10n.viewUiNoFiniteValues, type: 'chart');
  return DshUiChart(
    path: path,
    kind: DshUiChartKind.funnel,
    categories: List.unmodifiable([for (final e in entries) e.$1]),
    series: [DshUiSeries(values: List.unmodifiable(values))],
    unit: unit,
    caption: caption,
    truncation: notes.isEmpty ? null : appL10n.viewUiTruncated(notes.join(appL10n.viewListSeparator)),
  );
}

DshUiNode _waterfall(Map<String, Object?> raw, String path, _Ctx ctx, {String? unit, String? caption}) {
  final bad = <int>{};
  var entries = _labelled(raw, const ['steps', 'items', 'data', 'stages'], bad.add);
  if (entries == null) return ctx.broken('$path.steps', appL10n.viewChartExpectedSteps, type: 'chart');
  final notes = <String>[];
  if (entries.length > DshUiChartLimits.waterfallSteps) {
    ctx.note('$path.steps', appL10n.viewChartItemLimit(entries.length, DshUiChartLimits.waterfallSteps));
    notes.add(appL10n.viewChartFirstItems(DshUiChartLimits.waterfallSteps));
    entries = entries.sublist(0, DshUiChartLimits.waterfallSteps);
  }
  final totals = [
    for (final (_, _, item) in entries)
      item != null && (_flag(item['total']) || _flag(item['isTotal']) || item['type'] == 'total'),
  ];
  // A change with no number counts as none; a total without one shows the
  // sum. Each such step (or one written wrong) is told once.
  final unread = {
    for (var i = 0; i < entries.length; i++)
      if (bad.contains(i) || (entries[i].$2 == null && !totals[i])) i,
  };
  if (unread.isNotEmpty) ctx.note('$path.steps', appL10n.viewUiNonFiniteValues(unread.length));
  if (entries.every((e) => e.$2 == null)) {
    return ctx.broken('$path.steps', appL10n.viewUiNoFiniteValues, type: 'chart');
  }
  return DshUiChart(
    path: path,
    kind: DshUiChartKind.waterfall,
    categories: List.unmodifiable([for (final e in entries) e.$1]),
    series: [
      DshUiSeries(values: List.unmodifiable([for (final e in entries) e.$2])),
    ],
    totals: List.unmodifiable(totals),
    unit: unit,
    caption: caption,
    truncation: notes.isEmpty ? null : appL10n.viewUiTruncated(notes.join(appL10n.viewListSeparator)),
  );
}

/// Each step's bar, from and to, and the running total after it.
List<(double, double)> dshUiWaterfallBars(DshUiChart chart) {
  final values = chart.series.first.values;
  var level = 0.0;
  // Past what a double holds, the total stops at its end.
  double add(double a, double b) => (a + b).clamp(-double.maxFinite, double.maxFinite);
  return [
    for (var i = 0; i < values.length; i++)
      if (i < chart.totals.length && chart.totals[i])
        (0.0, level = values[i] ?? level)
      else
        (level, level = add(level, values[i] ?? 0)),
  ];
}

// ── box plot ─────────────────────────────────────────

/// Quartiles by linear interpolation, whiskers to the furthest values within
/// 1.5 IQR of the box, the rest outliers. [sorted] is ascending, not empty.
DshUiBox _boxOf(List<double> sorted) {
  double q(double p) {
    final at = (sorted.length - 1) * p;
    final i = at.floor();
    final f = at - i;
    if (i + 1 >= sorted.length || f == 0) return sorted[i];
    final gap = sorted[i + 1] - sorted[i];
    // Values of opposite sign as large as a double holds: weighted instead.
    return gap.isFinite ? sorted[i] + gap * f : sorted[i] * (1 - f) + sorted[i + 1] * f;
  }

  final (q1, median, q3) = (q(0.25), q(0.5), q(0.75));
  // A box as wide as a double holds: fences past its ends (none left out).
  var reach = (q3 - q1) * 1.5;
  if (!reach.isFinite) reach = (q3 / 2 - q1 / 2) * 3;
  final low = q1 - reach;
  final high = q3 + reach;
  bool out(double v) => v < low || v > high;
  final inside = [
    for (final v in sorted)
      if (!out(v)) v,
  ];
  final outliers = [
    for (final v in sorted)
      if (out(v)) v,
  ];
  return DshUiBox(
    min: inside.isEmpty ? sorted.first : inside.first,
    q1: q1,
    median: median,
    q3: q3,
    max: inside.isEmpty ? sorted.last : inside.last,
    outliers: List.unmodifiable(outliers.take(DshUiChartLimits.boxOutliers)),
    outlierTotal: outliers.length > DshUiChartLimits.boxOutliers ? outliers.length : null,
    count: sorted.length,
  );
}

DshUiNode _boxplot(Map<String, Object?> raw, String path, _Ctx ctx, {String? unit, String? caption}) {
  var rawBoxes = raw['boxes'] ?? raw['series'] ?? raw['groups'] ?? raw['data'];
  if (rawBoxes is Map) rawBoxes = [rawBoxes];
  if (rawBoxes == null && raw['values'] is List) rawBoxes = [raw['values']];
  // 宽松：一组数直接写成数组。
  if (rawBoxes is List && rawBoxes.isNotEmpty && rawBoxes.every((v) => v is num || v is String)) rawBoxes = [rawBoxes];
  if (rawBoxes is! List || rawBoxes.isEmpty) {
    return ctx.broken('$path.boxes', appL10n.viewChartExpectedBoxes, type: 'chart');
  }
  final notes = <String>[];
  if (rawBoxes.length > DshUiChartLimits.boxes) {
    ctx.note('$path.boxes', appL10n.viewChartItemLimit(rawBoxes.length, DshUiChartLimits.boxes));
    notes.add(appL10n.viewChartFirstItems(DshUiChartLimits.boxes));
  }
  final categories = raw['categories'] is List ? raw['categories']! as List : const [];
  final labels = <String>[];
  final boxes = <DshUiBox>[];
  var bad = 0;
  var unordered = 0;
  var clipped = false;
  void ignore() {}
  for (final (i, item) in rawBoxes.take(DshUiChartLimits.boxes).indexed) {
    final label =
        _clip(_string(item is Map ? item['label'] ?? item['name'] : null)?.trim(), 24) ??
        (i < categories.length ? _clip(_string(categories[i]), 24) : null) ??
        '${i + 1}';
    final values = item is Map ? item['values'] ?? item['data'] : item;
    DshUiBox? box;
    if (values is List) {
      clipped |= values.length > DshUiChartLimits.boxValues;
      final finite = [for (final v in values.take(DshUiChartLimits.boxValues)) ?_chartValue(v, ignore)]..sort();
      if (finite.isNotEmpty) box = _boxOf(finite);
    } else if (item is Map) {
      final five = [
        for (final keys in const [
          ['min', 'low', 'lower', 'whiskerLow'],
          ['q1', 'p25', 'lowerQuartile'],
          ['median', 'med', 'q2', 'p50'],
          ['q3', 'p75', 'upperQuartile'],
          ['max', 'high', 'upper', 'whiskerHigh'],
        ])
          _chartValue(keys.map((k) => item[k]).firstWhere((v) => v != null, orElse: () => null), ignore),
      ];
      if (five.every((v) => v != null)) {
        final sorted = [for (final v in five) v!]..sort();
        if ([for (var k = 0; k < 5; k++) sorted[k] == five[k]].contains(false)) unordered++;
        final outliers = item['outliers'];
        final given = outliers is List ? outliers.where((v) => _chartValue(v, ignore) != null).length : 0;
        box = DshUiBox(
          min: sorted[0],
          q1: sorted[1],
          median: sorted[2],
          q3: sorted[3],
          max: sorted[4],
          outliers: List.unmodifiable([
            if (outliers is List)
              for (final v in outliers.take(DshUiChartLimits.boxOutliers)) ?_chartValue(v, ignore),
          ]),
          outlierTotal: outliers is List && outliers.length > DshUiChartLimits.boxOutliers ? given : null,
        );
      }
    }
    if (box == null) {
      bad++;
      continue;
    }
    labels.add(label);
    boxes.add(box);
  }
  if (bad > 0) ctx.note('$path.boxes', appL10n.viewChartBadBoxes(bad));
  if (unordered > 0) ctx.note('$path.boxes', appL10n.viewChartBoxOrder(unordered));
  if (clipped) {
    ctx.note('$path.boxes', appL10n.viewChartBoxValueLimit(DshUiChartLimits.boxValues));
    notes.add(appL10n.viewChartBoxValueLimit(DshUiChartLimits.boxValues));
  }
  if (boxes.isEmpty) return ctx.broken('$path.boxes', appL10n.viewChartExpectedBoxes, type: 'chart');
  return DshUiChart(
    path: path,
    kind: DshUiChartKind.boxplot,
    categories: List.unmodifiable(labels),
    boxplot: DshUiBoxplot(
      boxes: List.unmodifiable(boxes),
      horizontal: _flag(raw['horizontal']) || raw['orientation'] == 'horizontal' || raw['direction'] == 'horizontal',
    ),
    unit: unit,
    caption: caption,
    truncation: notes.isEmpty ? null : appL10n.viewUiTruncated(notes.join(appL10n.viewListSeparator)),
  );
}

// ── candlestick ──────────────────────────────────────

DshUiNode _candles(Map<String, Object?> raw, String path, _Ctx ctx, {String? unit, String? caption}) {
  final rawCandles = raw['candles'] ?? raw['data'] ?? raw['ohlc'] ?? raw['series'] ?? raw['values'];
  if (rawCandles is! List || rawCandles.isEmpty) {
    return ctx.broken('$path.candles', appL10n.viewChartExpectedCandles, type: 'chart');
  }
  final notes = <String>[];
  // The most recent are kept.
  final skip = math.max(0, rawCandles.length - DshUiChartLimits.candles);
  if (skip > 0) {
    ctx.note('$path.candles', appL10n.viewChartItemLimit(rawCandles.length, DshUiChartLimits.candles));
    notes.add(appL10n.viewChartLastCandles(DshUiChartLimits.candles));
  }
  final categories = raw['categories'] is List ? raw['categories']! as List : const [];
  final labels = <String>[];
  final candles = <DshUiCandle>[];
  var bad = 0;
  var widened = 0;
  void ignore() {}
  for (var i = skip; i < rawCandles.length; i++) {
    final item = rawCandles[i];
    Object? t;
    List<Object?> ohlcv;
    if (item is Map) {
      t = item['t'] ?? item['time'] ?? item['date'] ?? item['label'] ?? item['x'];
      ohlcv = [
        item['o'] ?? item['open'],
        item['h'] ?? item['high'],
        item['l'] ?? item['low'],
        item['c'] ?? item['close'],
        item['v'] ?? item['volume'] ?? item['vol'],
      ];
    } else if (item is List && item.length >= 5) {
      t = item[0];
      ohlcv = [...item.sublist(1, 5), item.length > 5 ? item[5] : null];
    } else if (item is List && item.length == 4) {
      ohlcv = [...item, null];
    } else {
      bad++;
      continue;
    }
    final [o, h, l, c, v] = [for (final x in ohlcv) _chartValue(x, ignore)];
    if (o == null || h == null || l == null || c == null) {
      bad++;
      continue;
    }
    final high = math.max(h, math.max(o, c));
    final low = math.min(l, math.min(o, c));
    if (high != h || low != l) widened++;
    labels.add(
      _clip(_string(t)?.trim(), 24) ?? (i < categories.length ? _clip(_string(categories[i]), 24) : null) ?? '${i + 1}',
    );
    candles.add(DshUiCandle(open: o, high: high, low: low, close: c, volume: v != null && v >= 0 ? v : null));
  }
  if (bad > 0) ctx.note('$path.candles', appL10n.viewChartBadCandles(bad));
  if (widened > 0) ctx.note('$path.candles', appL10n.viewChartCandleRange(widened));
  if (candles.isEmpty) return ctx.broken('$path.candles', appL10n.viewChartExpectedCandles, type: 'chart');
  final rise = raw['rise'] ?? raw['up'];
  return DshUiChart(
    path: path,
    kind: DshUiChartKind.candlestick,
    categories: List.unmodifiable(labels),
    candles: DshUiCandles(candles: List.unmodifiable(candles), riseRed: rise != 'green'),
    unit: unit,
    caption: caption,
    truncation: notes.isEmpty ? null : appL10n.viewUiTruncated(notes.join(appL10n.viewListSeparator)),
  );
}

/// The first start and the last end of [g], as a person reads them (a plan
/// of whole days ends on its last day, not at midnight after it).
(DateTime, DateTime) dshUiGanttSpan(DshUiGantt g) {
  var from = g.tasks.first.start;
  var to = dshUiGanttLastDay(g, g.tasks.first);
  for (final t in g.tasks) {
    if (t.start.isBefore(from)) from = t.start;
    final last = dshUiGanttLastDay(g, t);
    if (last.isAfter(to)) to = last;
  }
  return (from, to);
}

/// Where [t] ends as written: a plan of whole days ends on a task's last
/// day (not at midnight after it); a milestone on its day.
DateTime dshUiGanttLastDay(DshUiGantt g, DshUiGanttTask t) {
  if (g.timed || t.milestone || !t.end.isAfter(t.start)) return t.end;
  return t.end.subtract(const Duration(days: 1));
}

/// The change of candle [i] since the close before it (since its own open
/// for the first), as a fraction.
double? dshUiCandleChange(DshUiCandles c, int i) {
  final base = i > 0 ? c.candles[i - 1].close : c.candles[i].open;
  if (base == 0) return null;
  return (c.candles[i].close - base) / base.abs();
}

/// `+1.25%`, `−0.8%`, or — for null.
String dshUiSignedPercent(double? fraction) {
  if (fraction == null || !fraction.isFinite) return '—';
  final text = formatDshUiNumber((fraction * 100).abs());
  return fraction > 0 ? '+$text%' : (fraction < 0 ? '−$text%' : '0%');
}

String _signed(double? v, String? unit) {
  if (v == null) return '—';
  final text = _withUnit(v.abs(), unit);
  return v > 0 ? '+$text' : (v < 0 ? '−$text' : text);
}

/// [t] as a short date: `12/1`, with the year when [year], with the time
/// when [timed].
String dshUiDateLabel(DateTime t, {bool timed = false, bool year = false}) {
  final day = year ? '${t.year}/${t.month}/${t.day}' : '${t.month}/${t.day}';
  if (!timed) return day;
  return '$day ${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}';
}

// ── summary ──────────────────────────────────────────

String _withUnit(double? v, String? unit) {
  if (v == null) return '—';
  final n = formatDshUiNumber(v);
  if (unit == null || unit.isEmpty) return n;
  return unit == '%' ? '$n%' : '$n $unit';
}

/// The chart's line of [dshUiSummary].
String _chartSummary(DshUiChart chart) => appL10n.viewUiSummaryChart(switch (chart) {
  DshUiChart(gauge: final g?) =>
    g.label == null ? _withUnit(g.value, chart.unit) : '${g.label}=${_withUnit(g.value, chart.unit)}',
  DshUiChart(heatmap: final h?) => _heatSummary(h, chart.unit),
  DshUiChart(gantt: final g?) => () {
    final (from, to) = dshUiGanttSpan(g);
    final year = from.year != to.year;
    return appL10n.viewChartSummaryGantt(
      g.tasks.length,
      dshUiDateLabel(from, timed: g.timed, year: year),
      dshUiDateLabel(to, timed: g.timed, year: year),
    );
  }(),
  DshUiChart(boxplot: final b?, :final categories, :final unit) => [
    for (var i = 0; i < b.boxes.length; i++)
      appL10n.viewChartMedianOf(categories[i], _withUnit(b.boxes[i].median, unit)),
  ].join(', '),
  DshUiChart(candles: final c?, :final unit) => appL10n.viewChartSummaryCandles(
    c.candles.length,
    _withUnit(c.candles.last.close, unit),
    dshUiSignedPercent(dshUiCandleChange(c, c.candles.length - 1)),
  ),
  DshUiChart(kind: DshUiChartKind.waterfall, :final categories, :final unit) => () {
    final bars = dshUiWaterfallBars(chart);
    return [
      for (var i = 0; i < categories.length; i++)
        '${categories[i]}=${chart.totals[i] ? _withUnit(bars[i].$2, unit) : _signed(chart.series.first.values[i], unit)}',
    ].join(', ');
  }(),
  DshUiChart(kind: DshUiChartKind.scatter, :final series) => appL10n.viewChartSummaryPoints(
    chart.bubble ? appL10n.viewChartBubble : appL10n.viewChartScatter,
    series.fold<int>(0, (n, s) => n + s.points.length),
  ),
  DshUiChart(:final categories, :final series, :final unit) => [
    for (var i = 0; i < categories.length; i++)
      '${categories[i]}=${_withUnit(series.first.values[i], series.first.right ? chart.unitRight : unit)}',
  ].join(', '),
});

String _heatSummary(DshUiHeatmap h, String? unit) {
  (int, int)? top;
  for (var r = 0; r < h.rows.length; r++) {
    for (var c = 0; c < h.columns.length; c++) {
      final v = h.values[r][c];
      if (v != null && (top == null || v > h.values[top.$1][top.$2]!)) top = (r, c);
    }
  }
  final (r, c) = top!;
  final where = [h.rows[r], h.columns[c]].where((s) => s.isNotEmpty).join(' ');
  return appL10n.viewChartSummaryHeat(
    h.rows.length,
    h.columns.length,
    where.isEmpty ? '${r + 1},${c + 1}' : where,
    _withUnit(h.values[r][c], unit),
  );
}
