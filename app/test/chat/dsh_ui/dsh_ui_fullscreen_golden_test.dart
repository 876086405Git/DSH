// Full-screen dsh-ui pieces on a phone, light and dark: a plot with a
// reading, a table scrolled both ways under its pinned header and first
// column, and cards with the expand key. Look at each image after
// regenerating (`--update-goldens`).

import 'dart:convert';

import 'package:dsh_app/ui/chat/dsh_ui/dsh_ui.dart';
import 'package:dsh_app/ui/chat/dsh_ui/dsh_ui_blocks.dart' show DshUiTableBlock;
import 'package:dsh_app/ui/chat/dsh_ui/dsh_ui_chart.dart';
import 'package:dsh_app/ui/chat/dsh_ui/dsh_ui_fullscreen.dart';
import 'package:dsh_app/ui/chat/dsh_ui/dsh_ui_plot.dart';
import 'package:dsh_app/ui/chat/dsh_ui/dsh_ui_style.dart';
import 'package:dsh_app/ui/theme/theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/harness.dart';

T only<T extends DshUiNode>(Map<String, Object?> json) {
  final parsed = parseDshUiUncached(jsonEncode(json)) as DshUiParsed;
  return parsed.view.nodes.whereType<T>().single;
}

final waves = only<DshUiPlot>({
  'v': 2,
  'type': 'plot',
  'data': {'a': 1.5},
  'x': [-6.3, 6.3],
  'fn': [
    {'fn': 'a*sin(x)', 'name': 'a·sin x'},
    {'fn': 'cos(x)', 'name': 'cos x'},
  ],
  'marks': [
    {'x': 1.5708, 'y': 1.5, 'label': '峰值'},
  ],
  'xLabel': 'x (rad)',
  'yLabel': 'y',
  'caption': '振幅 a 只拉伸正弦曲线，不改变零点。',
});

final cities = only<DshUiTable>({
  'type': 'table',
  'columns': ['城市', '常住人口（万）', 'GDP（亿元）', '增速', '面积（km²）', '人均（万元）'],
  'rows': [
    ['上海', '2487', '47219', '5.0%', '6341', '19.0'],
    ['北京', '2186', '43761', '5.2%', '16411', '20.0'],
    ['深圳', '1779', '34606', '6.0%', '1997', '19.5'],
    ['广州', '1882', '30356', '4.6%', '7434', '16.1'],
    ['重庆', '3191', '30146', '6.1%', '82402', '9.4'],
    ['苏州', '1291', '24653', '4.6%', '8657', '19.1'],
    ['成都', '2140', '22075', '6.0%', '14335', '10.3'],
    ['杭州', '1252', '20059', '5.6%', '16850', '16.0'],
    ['武汉', '1377', '20011', '5.7%', '8569', '14.5'],
    ['南京', '954', '17421', '4.6%', '6587', '18.3'],
    ['天津', '1364', '16737', '4.3%', '11966', '12.3'],
    ['宁波', '969', '16452', '5.5%', '9816', '17.0'],
    ['青岛', '1037', '15760', '5.9%', '11293', '15.2'],
    ['无锡', '749', '15456', '6.0%', '4628', '20.6'],
    ['长沙', '1051', '14331', '4.8%', '11819', '13.6'],
    ['郑州', '1301', '13617', '7.4%', '7567', '10.5'],
  ],
});

final months = only<DshUiChart>({
  'type': 'chart',
  'kind': 'bar',
  'categories': ['1月', '2月', '3月', '4月', '5月', '6月'],
  'series': [
    {
      'name': '收入',
      'values': [32, 41, 38, 52, 49, 66],
    },
    {
      'name': '支出',
      'values': [28, 30, 35, 33, 40, 44],
    },
  ],
  'unit': '万元',
});

Widget card(String title, Widget child) => GlassSurface(
  tier: GlassTier.card,
  borderRadius: AppShape.radiusLg,
  padding: const EdgeInsets.all(DshUiMetrics.cardPadding),
  child: Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Builder(builder: (context) => Text(title, style: Theme.of(context).textTheme.titleMedium)),
      const SizedBox(height: 12),
      child,
    ],
  ),
);

/// Opens [node] full screen from a plain page.
Future<void> open(WidgetTester tester, DshUiNode node, Brightness brightness, {String? title}) async {
  await tester.pumpWidget(
    testApp(
      Scaffold(
        body: AppBackdrop(
          child: Builder(
            builder: (context) => Center(
              child: TextButton(
                onPressed: () => dshUiOpenFullscreen(context, node, title: title),
                child: const Text('open'),
              ),
            ),
          ),
        ),
      ),
      brightness: brightness,
    ),
  );
  await tester.tap(find.text('open'));
  await tester.pumpAndSettle();
}

void main() {
  setUpAll(loadTestFonts);

  for (final brightness in Brightness.values) {
    final suffix = brightness == Brightness.dark ? 'dark' : 'light';

    testWidgets('full-screen plot ($suffix)', (tester) async {
      usePhoneView(tester);
      await open(tester, waves, brightness, title: '正弦与余弦');
      await tester.tapAt(const Offset(250, 400));
      await tester.pump(const Duration(milliseconds: 400));
      await expectLater(find.byType(MaterialApp), matchesGoldenFile('goldens/dsh_ui_fullscreen_plot_$suffix.png'));
    });

    testWidgets('full-screen table ($suffix)', (tester) async {
      usePhoneView(tester);
      await open(tester, cities, brightness, title: '城市经济');
      await tester.dragFrom(const Offset(260, 500), const Offset(-160, 0));
      await tester.pumpAndSettle();
      await tester.dragFrom(const Offset(260, 500), const Offset(0, -180));
      await tester.pumpAndSettle();
      await expectLater(find.byType(MaterialApp), matchesGoldenFile('goldens/dsh_ui_fullscreen_table_$suffix.png'));
    });

    testWidgets('expand keys on cards ($suffix)', (tester) async {
      usePhoneView(tester);
      tester.view.physicalSize = const Size(780, 2000);
      await tester.pumpWidget(
        testApp(
          Scaffold(
            body: AppBackdrop(
              child: SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(16, 56, 16, 40),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  spacing: 24,
                  children: [
                    card(
                      '正弦与余弦',
                      DshUiExpandable(
                        node: waves,
                        child: DshUiPlotView(node: waves),
                      ),
                    ),
                    card(
                      '收支',
                      DshUiExpandable(
                        node: months,
                        child: DshUiChartView(chart: months),
                      ),
                    ),
                    card(
                      '城市经济',
                      DshUiExpandable(
                        node: cities,
                        child: DshUiTableBlock(node: cities),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
          brightness: brightness,
        ),
      );
      await tester.pump(const Duration(milliseconds: 600));
      await expectLater(find.byType(Scaffold), matchesGoldenFile('goldens/dsh_ui_fullscreen_keys_$suffix.png'));
    });
  }
}
