// The chart kinds model cards gained after v1 (scatter / bubble, radar,
// gauge, heatmap, stacked bars and areas, a line over bars on its own axis):
// lenient reading, plugin views kept as they were, glides between live
// values, touch readouts, sizes and what the chart reads as.

import 'dart:convert';

import 'package:dsh_app/ui/chat/dsh_ui/dsh_ui.dart';
import 'package:dsh_app/ui/chat/dsh_ui/dsh_ui_chart.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/harness.dart';

DshUiView ok(Object? json) {
  final parsed = parseDshUiUncached(jsonEncode(json));
  if (parsed is DshUiInvalid) fail('expected a view, got ${parsed.error}');
  return (parsed as DshUiParsed).view;
}

DshUiChart chartOf(Object? json) => ok(json).nodes.whereType<DshUiChart>().single;

/// The issue of [json] drawn as a placeholder (next to a text, so the view
/// as a whole still draws).
DshUiIssue broken(Object? json) {
  final root = ok({
    'type': 'stack',
    'children': [
      json,
      {'type': 'text', 'text': 'x'},
    ],
  }).root;
  final first = (root as DshUiLayout).children.first;
  if (first is! DshUiPlaceholder) fail('expected a placeholder, got $first');
  return first.issue;
}

Map<String, Object?> bars({bool stacked = false, String kind = 'bar', List<Map<String, Object?>>? series}) => {
  'type': 'chart',
  'kind': kind,
  'stacked': stacked,
  'categories': ['a', 'b', 'c'],
  'series':
      series ??
      [
        {
          'name': 'x',
          'values': [1, 2, 3],
        },
        {
          'name': 'y',
          'values': [4, 5, 6],
        },
      ],
};

Widget host(Widget child, {double width = 360, bool reduced = false}) => testApp(
  Scaffold(
    body: MediaQuery(
      data: MediaQueryData(disableAnimations: reduced, size: const Size(390, 844)),
      child: Center(
        child: SizedBox(
          width: width,
          child: SingleChildScrollView(child: child),
        ),
      ),
    ),
  ),
);

Finder painter(String name) =>
    find.byWidgetPredicate((w) => w is CustomPaint && w.painter.runtimeType.toString() == name);

void main() {
  setUpAll(loadTestFonts);

  group('reading', () {
    test('scatter points in every shape, with sizes, labels and axes', () {
      final chart = chartOf({
        'type': 'chart',
        'kind': 'bubble',
        'xLabel': '身高',
        'xUnit': 'cm',
        'yLabel': '体重',
        'unit': 'kg',
        'trend': true,
        'series': [
          {
            'name': 'A',
            'points': [
              [170, 60],
              [180, '72', 3],
              {'x': '1,75', 'y': 66, 'size': 2, 'label': '小王'},
              ['x', 1],
              'nope',
            ],
          },
        ],
      });
      expect(chart.kind, DshUiChartKind.scatter);
      expect(chart.bubble, isTrue);
      expect(chart.trend, isTrue);
      expect((chart.xLabel, chart.xUnit, chart.yLabel, chart.unit), ('身高', 'cm', '体重', 'kg'));
      final points = chart.series.single.points;
      expect(
        [for (final p in points) (p.x, p.y, p.size, p.label)],
        [(170.0, 60.0, null, null), (180.0, 72.0, 3.0, null), (175.0, 66.0, 2.0, '小王')],
      );

      // Points straight on the chart, or a series that is just its points.
      expect(
        chartOf({
          'type': 'chart',
          'kind': 'scatter',
          'points': [
            [1, 2],
            [3, 4],
          ],
        }).series.single.points,
        hasLength(2),
      );
      expect(
        chartOf({
          'type': 'chart',
          'kind': 'scatter',
          'series': [
            [1, 2],
            [3, 4],
          ],
        }).series.single.points,
        hasLength(2),
      );
    });

    test('scatter limits: 300 points, 6 series; nothing to draw is a placeholder', () {
      final view = ok({
        'type': 'chart',
        'kind': 'scatter',
        'series': [
          for (var s = 0; s < 8; s++)
            {
              'points': [
                for (var i = 0; i < 60; i++) [i, i * s],
              ],
            },
        ],
      });
      final chart = view.root as DshUiChart;
      expect(chart.series, hasLength(6));
      expect(chart.series.fold<int>(0, (n, s) => n + s.points.length), 300);
      expect(chart.truncation, contains('300'));
      expect(view.issues.map((i) => i.path), contains('view.series'));
      expect(
        broken({
          'type': 'chart',
          'kind': 'scatter',
          'series': [
            {
              'points': [
                ['a', 'b'],
              ],
            },
          ],
        }).message,
        '没有一个有限的数值',
      );
    });

    test('radar: 3–12 axes, at most 4 series, its own range', () {
      final chart = chartOf({
        'type': 'chart',
        'kind': 'radar',
        'categories': ['a', 'b', 'c', 'd'],
        'max': '10',
        'series': [
          for (var s = 0; s < 5; s++)
            {
              'values': [1, 2, 3, 4],
            },
        ],
      });
      expect(chart.kind, DshUiChartKind.radar);
      expect(chart.max, 10);
      expect(chart.series, hasLength(4));
      expect(chart.truncation, '已截断：只显示前 4 组数据');

      final two = ok({
        'type': 'chart',
        'kind': 'radar',
        'categories': ['a', 'b'],
        'series': [
          [1, 2],
        ],
      });
      expect((two.root as DshUiChart).kind, DshUiChartKind.bar);
      expect(two.issues.single.message, contains('按柱状图画'));
    });

    test('gauge: defaults, a range read the other way, bands in order', () {
      final chart = chartOf({
        'type': 'chart',
        'kind': 'gauge',
        'value': '72%',
        'unit': '%',
        'label': 'CPU',
        'target': 80,
        'bands': [
          {'to': 100, 'tone': 'bad'},
          {'to': 60, 'tone': 'good'},
          {'to': 85, 'tone': 'warning'},
          {'to': 120, 'tone': 'info'},
          {'tone': 'good'},
        ],
      });
      final g = chart.gauge!;
      expect((g.value, g.min, g.max, g.target, g.label), (72.0, 0.0, 100.0, 80.0, 'CPU'));
      // 120 is clamped to the maximum, where the bad band already ends.
      expect(
        [for (final b in g.bands) (b.to, b.tone)],
        [(60.0, DshUiTone.good), (85.0, DshUiTone.warn), (100.0, DshUiTone.bad)],
      );

      expect(chartOf({'type': 'chart', 'kind': 'gauge', 'value': 3260}).gauge!.max, 5000);
      final reversed = ok({'type': 'chart', 'kind': 'gauge', 'value': 5, 'min': 10, 'max': 0});
      expect(((reversed.root as DshUiChart).gauge!.min, (reversed.root as DshUiChart).gauge!.max), (0.0, 10.0));
      expect(reversed.issues.single.path, 'view.max');
      expect(broken({'type': 'chart', 'kind': 'gauge', 'value': 'lots'}).path, 'view.children[0].value');
      // A min past 100 and no max: the arc still starts at that min.
      final high = ok({'type': 'chart', 'kind': 'gauge', 'value': 150, 'min': 200});
      expect(((high.root as DshUiChart).gauge!.min, (high.root as DshUiChart).gauge!.max), (200.0, 400.0));
      expect(high.issues, isEmpty);
    });

    test('a right-hand unit follows its series', () {
      String summary(Object json) => dshUiSummaryOf(jsonEncode(json));
      // A line on the right listed first reads in the right-hand unit.
      expect(
        summary({
          'type': 'chart',
          'kind': 'bar',
          'unit': '亿元',
          'unitRight': '%',
          'categories': ['a'],
          'series': [
            {
              'kind': 'line',
              'axis': 'right',
              'values': [5],
            },
            {
              'values': [100],
            },
          ],
        }),
        '[视图] 图表：a=5%',
      );
      // Everything on the right is one axis, on the left, in its unit.
      final all = chartOf({
        'type': 'chart',
        'kind': 'line',
        'unitRight': '%',
        'categories': ['a'],
        'series': [
          {
            'axis': 'right',
            'values': [5],
          },
        ],
      });
      expect((all.unit, all.unitRight, all.series.single.right), ('%', null, false));
    });

    test('ticks of a tiny range far from zero stay apart', () {
      final ticks = dshUiNiceTicks(1e15, 1e15 + 10);
      expect(ticks.first, lessThanOrEqualTo(1e15));
      expect(ticks.last, greaterThanOrEqualTo(1e15 + 10));
      expect(ticks.toSet(), hasLength(ticks.length));
      // Everyday ticks are still tidy.
      expect(dshUiNiceTicks(0, 0.7), [0, 0.2, 0.4, 0.6, 0.8]);
    });

    test('heatmap: labels, gaps, a flat list folded by its columns, the cell limit', () {
      final chart = chartOf({
        'type': 'chart',
        'kind': 'heatmap',
        'x': ['一', '二', '三'],
        'y': ['早', '晚'],
        'values': [
          [1, null, '3'],
          [4, 5],
        ],
        'min': 0,
      });
      final h = chart.heatmap!;
      expect(h.columns, ['一', '二', '三']);
      expect(h.rows, ['早', '晚']);
      expect(h.values, [
        [1, null, 3],
        [4, 5, null],
      ]);
      expect(chart.min, 0);

      final flat = chartOf({
        'type': 'chart',
        'kind': 'heatmap',
        'x': ['a', 'b'],
        'values': [1, 2, 3, 4, 5],
      }).heatmap!;
      expect(flat.values, [
        [1, 2],
        [3, 4],
        [5, null],
      ]);
      expect(flat.rows, ['', '', '']);

      // A year of days (7 × 53) fits; 30 × 20 does not.
      final year = chartOf({
        'type': 'chart',
        'kind': 'heatmap',
        'values': [
          for (var d = 0; d < 7; d++) [for (var w = 0; w < 53; w++) w],
        ],
      });
      expect(year.truncation, isNull);
      final big = ok({
        'type': 'chart',
        'kind': 'heatmap',
        'values': [
          for (var r = 0; r < 20; r++) [for (var c = 0; c < 30; c++) c],
        ],
      });
      final cut = (big.root as DshUiChart).heatmap!;
      expect((cut.values.length, cut.columns.length), (13, 30));
      expect(big.issues.single.message, contains('400'));

      expect(
        broken({
          'type': 'chart',
          'kind': 'heatmap',
          'values': [
            [null],
          ],
        }).message,
        '没有一个有限的数值',
      );
      expect(broken({'type': 'chart', 'kind': 'heatmap', 'values': 3}).path, 'view.children[0].values');
    });

    test('stacked bars, hbars and areas; a line does not stack', () {
      expect(chartOf(bars(stacked: true)).stacked, isTrue);
      expect(chartOf(bars(stacked: true, kind: 'hbar')).stacked, isTrue);
      expect(chartOf(bars(stacked: true, kind: 'area')).stacked, isTrue);
      expect(chartOf({...bars(), 'kind': 'stackedBar'}).stacked, isTrue);
      final line = ok(bars(stacked: true, kind: 'line'));
      expect((line.root as DshUiChart).stacked, isFalse);
      expect(line.issues.single.path, 'view.stacked');
      // One series has nothing to stand on.
      expect(
        chartOf(
          bars(
            stacked: true,
            series: [
              {
                'values': [1, 2, 3],
              },
            ],
          ),
        ).stacked,
        isFalse,
      );
    });

    test('a line over bars, on a right-hand axis', () {
      final chart = chartOf({
        ...bars(
          series: [
            {
              'name': '营收',
              'values': [1, 2, 3],
            },
            {
              'name': '增速',
              'kind': 'line',
              'axis': 'right',
              'values': [10, 20, 30],
            },
          ],
        ),
        'unitRight': '%',
      });
      expect([for (final s in chart.series) (s.line, s.right)], [(false, false), (true, true)]);
      expect(chart.dual, isTrue);
      expect(chart.unitRight, '%');

      // Everything on the right is one axis on the left; hbars have one axis.
      final all = chartOf(
        bars(
          series: [
            {
              'axis': 'right',
              'values': [1, 2, 3],
            },
          ],
        ),
      );
      expect(all.dual, isFalse);
      final hbar = chartOf(
        bars(
          kind: 'hbar',
          series: [
            {
              'values': [1, 2, 3],
            },
            {
              'kind': 'line',
              'axis': 'right',
              'values': [1, 2, 3],
            },
          ],
        ),
      );
      expect([for (final s in hbar.series) (s.line, s.right)], [(false, false), (false, false)]);
    });

    test('plugin views keep the kinds their SDK knows', () {
      final parsed = parseDshUiPluginUncached({
        'type': 'chart',
        'kind': 'scatter',
        'stacked': true,
        'categories': ['a', 'b'],
        'series': [
          {
            'kind': 'line',
            'axis': 'right',
            'values': [1, 2],
          },
          {
            'values': [3, 4],
          },
        ],
      }, profile: DshUiProfile.toolCard);
      final view = (parsed as DshUiParsed).view;
      final chart = view.root as DshUiChart;
      expect(chart.kind, DshUiChartKind.bar);
      expect(chart.stacked, isFalse);
      expect([for (final s in chart.series) (s.line, s.right)], [(false, false), (false, false)]);
      expect(view.issues.single.message, '未知图表 "scatter"，按柱状图画；可用：bar, hbar, line, donut');
    });

    test('live cards have the new kinds too', () {
      final parsed = parseDshUiUncached(
        jsonEncode({
          'v': 2,
          'data': {'load': 64},
          'type': 'chart',
          'kind': 'gauge',
          'value': {'=': 'load'},
        }),
      );
      expect(((parsed as DshUiParsed).view.root as DshUiChart).gauge!.value, 64);
    });

    test('a chart reads as one line', () {
      String summary(Object json) => dshUiSummaryOf(jsonEncode(json));
      expect(summary({'type': 'chart', 'kind': 'gauge', 'value': 72, 'unit': '%', 'label': 'CPU'}), '[视图] 图表：CPU=72%');
      expect(
        summary({
          'type': 'chart',
          'kind': 'scatter',
          'points': [
            [1, 2],
            [2, 3],
          ],
        }),
        '[视图] 图表：散点图，2 个点',
      );
      expect(
        summary({
          'type': 'chart',
          'kind': 'heatmap',
          'x': ['一', '二'],
          'y': ['早'],
          'values': [
            [1, 9],
          ],
        }),
        '[视图] 图表：热力图 1×2，最高 早 二=9',
      );
    });
  });

  group('gliding', () {
    test('scatter points, a gauge and heatmap cells move to their new values', () {
      DshUiChart scatter(double y) => DshUiChart(
        path: 'view',
        kind: DshUiChartKind.scatter,
        series: [
          DshUiSeries(points: [DshUiPoint(0, y, size: y)]),
        ],
      );
      expect(dshUiChartsAlign(scatter(0), scatter(10)), isTrue);
      final p = dshUiLerpChart(scatter(0), scatter(10), 0.5).series.single.points.single;
      expect((p.y, p.size), (5.0, 5.0));
      final more = DshUiChart(
        path: 'view',
        kind: DshUiChartKind.scatter,
        series: [
          DshUiSeries(points: const [DshUiPoint(0, 0), DshUiPoint(1, 1)]),
        ],
      );
      expect(dshUiChartsAlign(scatter(0), more), isFalse);

      DshUiChart gauge(double v) => DshUiChart(
        path: 'view',
        kind: DshUiChartKind.gauge,
        gauge: DshUiGauge(value: v, target: v),
      );
      expect(dshUiLerpChart(gauge(20), gauge(60), 0.25).gauge!.value, 30);

      DshUiChart heat(double v, {List<String> rows = const ['r']}) => DshUiChart(
        path: 'view',
        kind: DshUiChartKind.heatmap,
        heatmap: DshUiHeatmap(
          columns: const ['c'],
          rows: rows,
          values: [
            for (final _ in rows) [v],
          ],
        ),
      );
      expect(dshUiChartsAlign(heat(0), heat(4)), isTrue);
      expect(dshUiLerpChart(heat(0), heat(4), 0.5).heatmap!.values.single.single, 2);
      expect(dshUiChartsAlign(heat(0), heat(4, rows: ['s'])), isFalse);
    });

    testWidgets('a live gauge glides, then rests; reduced motion jumps at once', (tester) async {
      DshUiChart gauge(double v) => DshUiChart(
        path: 'view',
        kind: DshUiChartKind.gauge,
        unit: '%',
        gauge: DshUiGauge(value: v),
      );
      // Only the chart changes: the app around it stays as it is.
      final shown = ValueNotifier(gauge(40));
      addTearDown(shown.dispose);
      Widget view({bool reduced = false}) => host(
        ValueListenableBuilder(
          valueListenable: shown,
          builder: (_, chart, _) => DshUiChartView(chart: chart),
        ),
        reduced: reduced,
      );
      await tester.pumpWidget(view());
      await tester.pumpAndSettle();
      shown.value = gauge(80);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 60));
      expect(tester.binding.transientCallbackCount, greaterThan(0));
      await tester.pump(const Duration(milliseconds: 400));
      expect(tester.binding.transientCallbackCount, 0);
      expect(find.textContaining('80', findRichText: true), findsOneWidget);

      await tester.pumpWidget(view(reduced: true));
      await tester.pumpAndSettle();
      shown.value = gauge(10);
      await tester.pump();
      expect(tester.binding.transientCallbackCount, 0);
      expect(find.textContaining('10', findRichText: true), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('the first draw grows, unless motion is reduced', (tester) async {
      final chart = chartOf({
        'type': 'chart',
        'kind': 'heatmap',
        'values': [
          [1, 2],
        ],
      });
      await tester.pumpWidget(host(DshUiChartView(chart: chart, animate: true), reduced: true));
      expect(tester.binding.transientCallbackCount, 0);
      await tester.pumpWidget(const SizedBox());
      await tester.pumpWidget(host(DshUiChartView(chart: chart, animate: true)));
      expect(tester.binding.transientCallbackCount, greaterThan(0));
      await tester.pump(const Duration(milliseconds: 400));
      expect(tester.binding.transientCallbackCount, 0);
    });
  });

  testWidgets('the same data parsed again keeps the chart as it is', (tester) async {
    // A streamed reply parses an unchanged chart into a new node each time.
    String source() => jsonEncode(bars(stacked: true));
    DshUiChart parsed() => (parseDshUiUncached(source()) as DshUiParsed).view.root as DshUiChart;
    final shown = ValueNotifier(parsed());
    addTearDown(shown.dispose);
    await tester.pumpWidget(
      host(
        ValueListenableBuilder(
          valueListenable: shown,
          builder: (_, chart, _) => DshUiChartView(chart: chart),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final box = tester.getRect(painter('_XYPainter'));
    await tester.tapAt(Offset(box.right - 20, box.center.dy));
    await tester.pump();
    expect(find.text('合计'), findsOneWidget);
    final before = tester.widget<CustomPaint>(painter('_XYPainter')).painter;

    final again = parsed();
    expect(identical(again, shown.value), isFalse);
    shown.value = again;
    await tester.pump();
    expect(tester.binding.transientCallbackCount, 0);
    expect(find.text('合计'), findsOneWidget);
    // Same geometry: nothing is measured or painted again.
    final after = tester.widget<CustomPaint>(painter('_XYPainter')).painter!;
    expect(after.shouldRepaint(before!), isFalse);
  });

  testWidgets('a stack across zero puts its total past the end of its sign', (tester) async {
    final chart = chartOf({
      'type': 'chart',
      'kind': 'hbar',
      'stacked': true,
      'categories': ['a'],
      'series': [
        {
          'values': [10],
        },
        {
          'values': [-3],
        },
      ],
    });
    await tester.pumpWidget(host(DshUiChartView(chart: chart)));
    final bar = painter('_HBarPainter');
    final width = tester.getSize(bar).width;
    // Name, the two parts, then the total (7) right of the positive part.
    expect(
      bar,
      paints
        ..paragraph()
        ..rrect()
        ..rrect()
        ..paragraph(offset: isA<Offset>().having((o) => o.dx, 'dx', greaterThan(width * 0.6))),
    );
  });

  testWidgets('a loss has room for its number left of the bar', (tester) async {
    final chart = chartOf({
      'type': 'chart',
      'kind': 'hbar',
      'categories': ['a', 'b'],
      'series': [
        {
          'values': [10, -10],
        },
      ],
    });
    await tester.pumpWidget(host(DshUiChartView(chart: chart)));
    final texts = <(double, double)>[];
    expect(
      painter('_HBarPainter'),
      paints..everything((method, args) {
        if (method == #drawParagraph) {
          final (paragraph, offset) = (args[0] as dynamic, args[1] as Offset);
          texts.add((offset.dx, offset.dx + (paragraph.longestLine as double)));
        }
        return true;
      }),
    );
    // a, 10, b, -10: the loss's number clears the name of its row.
    expect(texts, hasLength(4));
    expect(texts[3].$1, greaterThanOrEqualTo(texts[2].$2));
  });

  testWidgets('many bars in a narrow chart stay inside their categories', (tester) async {
    final chart = chartOf(
      bars(
        series: [
          for (var s = 0; s < 4; s++)
            {
              'values': [5 + s, 6 + s, 7 + s],
            },
        ],
      ),
    );
    final wide = chartOf({
      ...bars(
        series: [
          for (var s = 0; s < 4; s++)
            {
              'values': [for (var i = 0; i < 40; i++) 5 + s],
            },
        ],
      ),
      'categories': [for (var i = 0; i < 40; i++) '$i'],
    });
    for (final c in [chart, wide]) {
      await tester.pumpWidget(host(DshUiChartView(chart: c), width: 160));
      final rects = <Rect>[];
      expect(
        painter('_XYPainter'),
        paints..everything((method, args) {
          if (method == #drawRRect) rects.add((args[0] as RRect).outerRect);
          return true;
        }),
      );
      expect(rects, hasLength(c.categories.length * 4));
      rects.sort((a, b) => a.left.compareTo(b.left));
      for (var i = 1; i < rects.length; i++) {
        expect(
          rects[i].left,
          greaterThanOrEqualTo(rects[i - 1].right - 1e-6),
          reason: 'bar $i overlaps the one before',
        );
      }
    }
  });

  testWidgets('zero is the neutral middle of a heatmap however its bounds are set', (tester) async {
    Future<Color> zeroCell(double min, double max) async {
      final chart = chartOf({
        'type': 'chart',
        'kind': 'heatmap',
        'min': min,
        'max': max,
        'values': [
          [0, max],
        ],
      });
      // Reduced motion: each draw shows its own bounds, not a glide.
      await tester.pumpWidget(host(DshUiChartView(chart: chart), reduced: true));
      Color? first;
      expect(
        painter('_HeatPainter'),
        paints..everything((method, args) {
          if (method == #drawRRect) first ??= (args[1] as Paint).color;
          return true;
        }),
      );
      return first!;
    }

    expect(await zeroCell(-10, 30), await zeroCell(-30, 30));
  });

  testWidgets('points straight above one another have no trend', (tester) async {
    final handle = tester.ensureSemantics();
    final chart = chartOf({
      'type': 'chart',
      'kind': 'scatter',
      'trend': true,
      'points': [
        [0.1, 1],
        [0.1, 2],
        [0.1, 5],
      ],
    });
    await tester.pumpWidget(host(DshUiChartView(chart: chart)));
    expect(find.bySemanticsLabel(RegExp('3 个点')), findsOneWidget);
    expect(find.bySemanticsLabel(RegExp('趋势')), findsNothing);
    handle.dispose();
  });

  group('a stacked area across zero', () {
    /// The bands of a stacked area of [series] over two categories, in order.
    Future<List<Rect>> bands(WidgetTester tester, List<List<num>> series, {List<Path>? paths}) async {
      final chart = chartOf({
        'type': 'chart',
        'kind': 'area',
        'stacked': true,
        'categories': ['a', 'b'],
        'series': [
          for (final values in series) {'values': values},
        ],
      });
      await tester.pumpWidget(host(DshUiChartView(chart: chart)));
      final fills = <Path>[];
      expect(
        painter('_XYPainter'),
        paints..everything((method, args) {
          if (method == #drawPath && (args[1] as Paint).style == PaintingStyle.fill) fills.add(args[0] as Path);
          return true;
        }),
      );
      expect(fills, hasLength(series.length));
      paths?.addAll(fills);
      return [for (final f in fills) f.getBounds()];
    }

    testWidgets('each sign stacks on its own side of zero', (tester) async {
      // A gain of 10, a loss of 15, a gain of 10: the second gain lies on
      // the first, the loss hangs from zero.
      final [gain, loss, more] = await bands(tester, [
        [10, 10],
        [-15, -15],
        [10, 10],
      ]);
      final zero = gain.bottom;
      expect(loss.top, moreOrLessEquals(zero, epsilon: 0.5));
      expect(more.bottom, moreOrLessEquals(gain.top, epsilon: 0.5));
      // 15 below zero is one and a half times the first gain's height.
      expect(loss.height, moreOrLessEquals(gain.height * 1.5, epsilon: 0.5));
    });

    testWidgets('a series that changes sign is cut where it crosses zero', (tester) async {
      final paths = <Path>[];
      final [swing, rest] = await bands(tester, [
        [10, -10],
        [5, 5],
      ], paths: paths);
      // The swing goes from 10 above to 10 below zero, crossing halfway.
      final zero = swing.center.dy;
      final middle = swing.center.dx;
      final step = swing.height / 20;
      expect(rest.bottom, lessThanOrEqualTo(zero + 0.5), reason: 'nothing stacked on a loss');
      // Where the swing crosses zero, what lies on it comes down to zero too.
      expect(paths[1].contains(Offset(middle, zero - step * 2)), isTrue);
      expect(paths[1].contains(Offset(middle, zero - step * 7)), isFalse);
      // The swing's two halves: above zero before the crossing, below after.
      expect(paths[0].contains(Offset(middle - swing.width / 4, zero - step * 2)), isTrue);
      expect(paths[0].contains(Offset(middle - swing.width / 4, zero + step * 2)), isFalse);
      expect(paths[0].contains(Offset(middle + swing.width / 4, zero + step * 2)), isTrue);
    });
  });

  group('touch', () {
    testWidgets('a point reads its x, y and size', (tester) async {
      final chart = chartOf({
        'type': 'chart',
        'kind': 'scatter',
        'xUnit': 'cm',
        'unit': 'kg',
        'points': [
          {'x': 5, 'y': 5, 'size': 3, 'label': '小王'},
        ],
      });
      await tester.pumpWidget(host(DshUiChartView(chart: chart)));
      final box = tester.getRect(painter('_ScatterPainter'));
      await tester.tapAt(box.center + const Offset(10, -8));
      await tester.pump();
      expect(find.text('小王'), findsOneWidget);
      expect(find.textContaining('5 cm', findRichText: true), findsOneWidget);
      expect(find.textContaining('5 kg', findRichText: true), findsOneWidget);
      expect(find.text('大小'), findsOneWidget);
      // Far from any point: nothing.
      await tester.tapAt(box.topLeft + const Offset(40, 4));
      await tester.pump();
      expect(find.text('小王'), findsNothing);
    });

    testWidgets('a cell reads its row, column and value', (tester) async {
      final chart = chartOf({
        'type': 'chart',
        'kind': 'heatmap',
        'x': ['一', '二'],
        'y': ['早', '晚'],
        'values': [
          [1, null],
          [3, 4],
        ],
        'unit': '次',
      });
      await tester.pumpWidget(host(DshUiChartView(chart: chart)));
      final box = tester.getRect(painter('_HeatPainter'));
      // The second column of the first row: empty.
      await tester.tapAt(Offset(box.right - 20, box.top + 40));
      await tester.pump();
      expect(find.text('早 · 二'), findsOneWidget);
      expect(find.text('无数据'), findsOneWidget);
    });

    testWidgets('a spoke reads every series; a stack ends with its total', (tester) async {
      final radar = chartOf({
        'type': 'chart',
        'kind': 'radar',
        'categories': ['性能', '续航', '影像'],
        'series': [
          {
            'name': 'A',
            'values': [9, 6, 8],
          },
          {
            'name': 'B',
            'values': [7, 9, 6],
          },
        ],
      });
      await tester.pumpWidget(host(DshUiChartView(chart: radar)));
      final box = tester.getRect(painter('_RadarPainter'));
      await tester.tapAt(box.center - const Offset(0, 60));
      await tester.pump();
      expect(find.text('性能'), findsOneWidget);
      expect(find.textContaining('9', findRichText: true), findsWidgets);

      await tester.pumpWidget(host(DshUiChartView(chart: chartOf(bars(stacked: true)))));
      final bar = tester.getRect(painter('_XYPainter'));
      await tester.tapAt(Offset(bar.right - 20, bar.center.dy));
      await tester.pump();
      expect(find.text('合计'), findsOneWidget);
      expect(find.textContaining('9', findRichText: true), findsOneWidget);
    });
  });

  group('size', () {
    final kinds = <String, Map<String, Object?>>{
      'scatter': {
        'type': 'chart',
        'kind': 'scatter',
        'points': [
          [1, 2],
          [3, 5],
        ],
      },
      'radar': {
        'type': 'chart',
        'kind': 'radar',
        'categories': ['a', 'b', 'c'],
        'values': [1, 2, 3],
      },
      'gauge': {'type': 'chart', 'kind': 'gauge', 'value': 30},
      'heatmap': {
        'type': 'chart',
        'kind': 'heatmap',
        'values': [
          for (var r = 0; r < 7; r++) [for (var c = 0; c < 53; c++) c % 5],
        ],
      },
      'bar': bars(stacked: true),
      'hbar': bars(kind: 'hbar', stacked: true),
      'donut': {
        'type': 'chart',
        'kind': 'donut',
        'categories': ['a', 'b'],
        'values': [1, 2],
      },
    };
    for (final MapEntry(key: name, value: json) in kinds.entries) {
      testWidgets('$name fills a set height at any width', (tester) async {
        final chart = chartOf(json);
        for (final width in [160.0, 360.0, 900.0]) {
          await tester.pumpWidget(host(DshUiChartView(chart: chart, height: 420), width: width));
          await tester.pump(const Duration(milliseconds: 400));
          expect(tester.takeException(), isNull);
          final header = name == 'bar' || name == 'hbar' ? 12 + tester.getSize(find.byType(Wrap)).height : 0.0;
          expect(
            tester.getSize(find.byType(DshUiChartView)).height,
            moreOrLessEquals(420 + header),
            reason: '$name $width',
          );
        }
      });
    }
  });

  testWidgets('each kind says what it is', (tester) async {
    final handle = tester.ensureSemantics();
    final cases = <(Object, Pattern)>[
      (bars(stacked: true), '堆叠柱状图。'),
      (
        {'type': 'chart', 'kind': 'gauge', 'value': 72, 'unit': '%', 'label': 'CPU', 'target': 80},
        'CPU：72%，范围 0 到 100，目标 80%',
      ),
      (
        {
          'type': 'chart',
          'kind': 'scatter',
          'trend': true,
          'points': [
            [1, 2],
            [2, 4],
          ],
        },
        '2 个点，x 从 1 到 2，y 从 2 到 4，趋势斜率 2',
      ),
      (
        {
          'type': 'chart',
          'kind': 'heatmap',
          'x': ['a', 'b'],
          'values': [
            [1, 5],
          ],
        },
        '1 行 × 2 列，最高 b 5，最低 a 1',
      ),
      (
        {
          'type': 'chart',
          'kind': 'radar',
          'categories': ['a', 'b', 'c'],
          'values': [1, 2, 3],
        },
        '雷达图。a 1',
      ),
    ];
    for (final (json, label) in cases) {
      await tester.pumpWidget(host(DshUiChartView(chart: chartOf(json))));
      expect(find.bySemanticsLabel(RegExp(RegExp.escape(label.toString()))), findsOneWidget, reason: '$label');
    }
    handle.dispose();
  });
}
