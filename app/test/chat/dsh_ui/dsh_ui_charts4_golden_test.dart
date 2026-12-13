// Gallery of the chart kinds model cards gained in batch 4: gantt, funnel,
// waterfall, box plots (upright and lying) and candlesticks with volume, in
// light and dark; and a wide chart full screen, scrolled, its value axis and
// key kept in view. Look at each image after regenerating
// (`--update-goldens`).

import 'dart:convert';
import 'dart:math' as math;

import 'package:dsh_app/ui/chat/dsh_ui/dsh_ui.dart';
import 'package:dsh_app/ui/chat/dsh_ui/dsh_ui_fullscreen.dart' show dshUiOpenFullscreen;
import 'package:dsh_app/ui/theme/theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/harness.dart';

String j(Object json) => jsonEncode(json);

final gantt = j({
  'type': 'chart',
  'title': '新版本上线计划',
  'kind': 'gantt',
  'today': '2026-12-11',
  'tasks': [
    {'name': '需求评审', 'start': '2026-12-01', 'end': '2026-12-03', 'progress': 1, 'group': '设计'},
    {'name': '交互稿', 'start': '2026-12-03', 'end': '2026-12-09', 'progress': 1, 'group': '设计'},
    {'name': '客户端开发', 'start': '2026-12-08', 'end': '2026-12-22', 'progress': 0.45, 'group': '开发'},
    {'name': '服务端接口', 'start': '2026-12-07', 'end': '2026-12-17', 'progress': 0.6, 'group': '开发'},
    {'name': '联调测试', 'start': '2026-12-18', 'end': '2026-12-26', 'group': '测试'},
    {'name': '发版', 'start': '2026-12-28', 'milestone': true, 'group': '测试'},
  ],
});

final funnel = j({
  'type': 'chart',
  'title': '本周转化',
  'kind': 'funnel',
  'unit': '人',
  'stages': [
    {'label': '访问', 'value': 12800},
    {'label': '注册', 'value': 4620},
    {'label': '试用', 'value': 2210},
    {'label': '付费', 'value': 538},
  ],
});

final waterfall = j({
  'type': 'chart',
  'title': '季度利润拆解',
  'kind': 'waterfall',
  'unit': '万元',
  'steps': [
    {'label': '营收', 'value': 860},
    {'label': '退款', 'value': -45},
    {'label': '成本', 'value': -380},
    {'label': '毛利', 'total': true},
    {'label': '营销', 'value': -160},
    {'label': '补贴', 'value': 40},
    {'label': '净利', 'total': true},
  ],
});

final boxes = j({
  'type': 'chart',
  'title': '三个班的成绩',
  'kind': 'boxplot',
  'unit': '分',
  'boxes': [
    {
      'label': '一班',
      'values': [for (var i = 0; i < 40; i++) 62 + (i * 37 % 31) + (i == 7 ? -30 : 0)],
    },
    {
      'label': '二班',
      'values': [for (var i = 0; i < 40; i++) 70 + (i * 23 % 22)],
    },
    {'label': '三班', 'min': 55, 'q1': 68, 'median': 76, 'q3': 84, 'max': 97},
  ],
});

final lying = j({
  'type': 'chart',
  'title': '接口耗时',
  'kind': 'boxplot',
  'horizontal': true,
  'unit': 'ms',
  'boxes': [
    {
      'label': '登录',
      'min': 42,
      'q1': 61,
      'median': 75,
      'q3': 96,
      'max': 140,
      'outliers': [210, 260],
    },
    {'label': '列表', 'min': 80, 'q1': 110, 'median': 128, 'q3': 160, 'max': 230},
    {
      'label': '上传',
      'min': 120,
      'q1': 180,
      'median': 240,
      'q3': 300,
      'max': 410,
      'outliers': [520],
    },
  ],
});

final candles = j({
  'type': 'chart',
  'title': '近 30 个交易日',
  'kind': 'candlestick',
  'unit': '元',
  'candles': [
    for (var i = 0; i < 30; i++)
      () {
        final base = 20 + 3 * math.sin(i / 4) + i * 0.08;
        final up = (i * 7) % 3 != 0;
        final open = up ? base - 0.4 : base + 0.35;
        final close = up ? base + 0.45 : base - 0.3;
        final day = DateTime.utc(2026, 11, 1).add(Duration(days: i));
        return {
          't': '${day.year}-${day.month.toString().padLeft(2, '0')}-${day.day.toString().padLeft(2, '0')}',
          'o': double.parse(open.toStringAsFixed(2)),
          'h': double.parse((math.max(open, close) + 0.3 + (i % 4) * 0.12).toStringAsFixed(2)),
          'l': double.parse((math.min(open, close) - 0.25 - (i % 3) * 0.1).toStringAsFixed(2)),
          'c': double.parse(close.toStringAsFixed(2)),
          'v': 8000 + (i * 1733) % 9000,
        };
      }(),
  ],
});

final wide = jsonDecode(
  j({
    'type': 'chart',
    'title': '两个月的日活',
    'kind': 'line',
    'unit': '人',
    'categories': [for (var i = 0; i < 60; i++) '${i ~/ 30 + 11}/${i % 30 + 1}'],
    'series': [
      {
        'name': '日活',
        'values': [for (var i = 0; i < 60; i++) 3200 + (900 * math.sin(i / 6)).round() + i * 20],
      },
      {
        'name': '新增',
        'values': [for (var i = 0; i < 60; i++) 600 + (240 * math.cos(i / 5)).round()],
      },
    ],
  }),
);

Future<bool> _ok(String _) async => true;

Widget scoped(String source) => DshUiScope(
  sessionId: 's1',
  messageId: 'a1',
  state: DshUiState.live,
  onReply: _ok,
  onAskResend: _ok,
  child: DshUiBlock(source: source),
);

Widget sheet(List<Widget> children) => AppBackdrop(
  child: SingleChildScrollView(
    padding: const EdgeInsets.fromLTRB(16, 56, 16, 40),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (var i = 0; i < children.length; i++) ...[if (i > 0) const SizedBox(height: 24), children[i]],
      ],
    ),
  ),
);

final _sheets = <String, (double, List<Widget> Function())>{
  'plans': (900, () => [scoped(gantt), scoped(funnel)]),
  'flows': (1010, () => [scoped(waterfall), scoped(boxes), scoped(lying)]),
  'markets': (520, () => [scoped(candles)]),
};

void main() {
  setUpAll(loadTestFonts);

  for (final brightness in Brightness.values) {
    final suffix = brightness == Brightness.dark ? 'dark' : 'light';
    for (final MapEntry(key: name, value: (height, build)) in _sheets.entries) {
      testWidgets('dsh-ui charts4 $name ($suffix)', (tester) async {
        usePhoneView(tester);
        tester.view.physicalSize = Size(780, height * 2);
        await tester.pumpWidget(testApp(Scaffold(body: sheet(build())), brightness: brightness));
        await tester.pump(const Duration(milliseconds: 600));
        await expectLater(find.byType(Scaffold), matchesGoldenFile('goldens/dsh_ui_charts4_${name}_$suffix.png'));
      });
    }

    testWidgets('dsh-ui charts4 wide chart scrolled full screen ($suffix)', (tester) async {
      usePhoneView(tester);
      final parsed = parseDshUiUncached(jsonEncode(wide)) as DshUiParsed;
      final chart = parsed.view.nodes.whereType<DshUiChart>().single;
      await tester.pumpWidget(
        testApp(
          Scaffold(
            body: Builder(
              builder: (context) =>
                  TextButton(onPressed: () => dshUiOpenFullscreen(context, chart), child: const Text('open')),
            ),
          ),
          brightness: brightness,
        ),
      );
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      final sideways = tester.state<ScrollableState>(
        find.byWidgetPredicate((w) => w is Scrollable && w.axisDirection == AxisDirection.right),
      );
      sideways.position.jumpTo(420);
      await tester.pumpAndSettle();
      await expectLater(find.byType(MaterialApp), matchesGoldenFile('goldens/dsh_ui_charts4_wide_$suffix.png'));
    });
  }
}
