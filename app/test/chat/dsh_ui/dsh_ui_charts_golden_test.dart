// Gallery of the chart kinds model cards gained after v1: scatter, bubble,
// radar, gauge, heatmap, stacked bars and areas, bars with a line on a second
// axis, in light and dark. Look at each image after regenerating
// (`--update-goldens`).

import 'dart:convert';
import 'dart:math' as math;

import 'package:dsh_app/ui/chat/dsh_ui/dsh_ui.dart';
import 'package:dsh_app/ui/theme/theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/harness.dart';

String j(Object json) => jsonEncode(json);

final scatter = j({
  'type': 'chart',
  'title': '身高与体重',
  'kind': 'scatter',
  'xLabel': '身高',
  'xUnit': 'cm',
  'yLabel': '体重',
  'unit': 'kg',
  'trend': true,
  'series': [
    {
      'name': '男',
      'points': [
        for (var i = 0; i < 18; i++) [168 + (i * 7) % 20, 58 + ((i * 7) % 20) * 0.7 + (i * 13 % 9) - 4],
      ],
    },
    {
      'name': '女',
      'points': [
        for (var i = 0; i < 18; i++) [154 + (i * 5) % 18, 46 + ((i * 5) % 18) * 0.55 + (i * 11 % 7) - 3],
      ],
    },
  ],
});

final bubble = j({
  'type': 'chart',
  'title': '城市：人均收入与房价',
  'kind': 'bubble',
  'xLabel': '人均可支配收入',
  'xUnit': '万元',
  'yLabel': '房价',
  'unit': '万元/㎡',
  'series': [
    {
      'points': [
        {'x': 8.4, 'y': 6.6, 'size': 2185, 'label': '上海'},
        {'x': 8.1, 'y': 6.1, 'size': 2189, 'label': '北京'},
        {'x': 7.6, 'y': 5.9, 'size': 1766, 'label': '深圳'},
        {'x': 7.2, 'y': 3.4, 'size': 1882, 'label': '广州'},
        {'x': 7.0, 'y': 3.3, 'size': 1252, 'label': '杭州'},
        {'x': 6.0, 'y': 2.0, 'size': 1213, 'label': '成都'},
        {'x': 5.6, 'y': 1.6, 'size': 1374, 'label': '武汉'},
      ],
    },
  ],
});

final radar = j({
  'type': 'chart',
  'title': '两款手机',
  'kind': 'radar',
  'categories': ['性能', '续航', '影像', '屏幕', '重量', '价格'],
  'max': 10,
  'series': [
    {
      'name': 'A',
      'values': [9, 6, 8.5, 8, 5, 4],
    },
    {
      'name': 'B',
      'values': [7, 9, 6.5, 7, 8, 8],
    },
  ],
});

final gauges = j({
  'type': 'row',
  'children': [
    {
      'type': 'chart',
      'kind': 'gauge',
      'value': 72,
      'unit': '%',
      'label': 'CPU',
      'target': 80,
      'bands': [
        {'to': 60, 'tone': 'good'},
        {'to': 85, 'tone': 'warn'},
        {'to': 100, 'tone': 'bad'},
      ],
    },
    {'type': 'chart', 'kind': 'gauge', 'value': 3260, 'max': 5000, 'unit': '步', 'label': '今日步数'},
  ],
});

final calendar = j({
  'type': 'chart',
  'title': '过去一年的提交',
  'kind': 'heatmap',
  'x': [for (var w = 0; w < 53; w++) w % 9 == 0 ? '${(w ~/ 4.4) + 1}月' : ''],
  'y': ['', '一', '', '三', '', '五', ''],
  'values': [
    for (var d = 0; d < 7; d++)
      [
        for (var w = 0; w < 53; w++)
          if (w == 52 && d > 3) null else ((math.sin(w * 0.37 + d) + 1) * 3 + (w * d % 5)).floor() % 11,
      ],
  ],
  'unit': '次',
});

final matrix = j({
  'type': 'chart',
  'title': '相关系数',
  'kind': 'heatmap',
  'x': ['收入', '支出', '储蓄', '年龄', '负债'],
  'y': ['收入', '支出', '储蓄', '年龄', '负债'],
  'values': [
    [1, 0.82, 0.64, 0.31, -0.42],
    [0.82, 1, 0.12, 0.18, 0.05],
    [0.64, 0.12, 1, 0.45, -0.71],
    [0.31, 0.18, 0.45, 1, -0.2],
    [-0.42, 0.05, -0.71, -0.2, 1],
  ],
});

final stacked = j({
  'type': 'chart',
  'title': '各渠道收入',
  'kind': 'bar',
  'stacked': true,
  'categories': ['1月', '2月', '3月', '4月', '5月', '6月'],
  'series': [
    {
      'name': '线上',
      'values': [32, 38, 41, 45, 52, 58],
    },
    {
      'name': '门店',
      'values': [24, 22, 26, 25, 27, 29],
    },
    {
      'name': '批发',
      'values': [12, 15, 11, 14, 16, 18],
    },
  ],
  'unit': '万元',
});

final combo = j({
  'type': 'chart',
  'title': '营收与增速',
  'kind': 'bar',
  'categories': ['2020', '2021', '2022', '2023', '2024', '2025'],
  'series': [
    {
      'name': '营收',
      'values': [120, 156, 171, 210, 268, 301],
    },
    {
      'name': '同比增速',
      'kind': 'line',
      'axis': 'right',
      'values': [8, 30, 9.6, 22.8, 27.6, 12.3],
    },
  ],
  'unit': '亿元',
  'unitRight': '%',
});

final area = j({
  'type': 'chart',
  'title': '一天的流量构成',
  'kind': 'area',
  'stacked': true,
  'categories': ['0时', '4时', '8时', '12时', '16时', '20时', '24时'],
  'series': [
    {
      'name': '视频',
      'values': [3.2, 1.1, 4.5, 6.8, 6.1, 9.4, 5.2],
    },
    {
      'name': '网页',
      'values': [1.2, 0.4, 2.8, 3.1, 3.4, 2.6, 1.5],
    },
    {
      'name': '其他',
      'values': [0.6, 0.3, 1.1, 1.4, 1.2, 1.3, 0.8],
    },
  ],
  'unit': 'GB',
});

final hbar = j({
  'type': 'chart',
  'title': '各部门预算',
  'kind': 'hbar',
  'stacked': true,
  'categories': ['研发', '市场', '销售', '运营'],
  'series': [
    {
      'name': '人力',
      'values': [420, 160, 220, 120],
    },
    {
      'name': '其他',
      'values': [130, 210, 90, 60],
    },
  ],
  'unit': '万元',
});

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
  'points': (1110, () => [scoped(scatter), scoped(bubble), scoped(radar)]),
  'grids': (1010, () => [scoped(gauges), scoped(calendar), scoped(matrix)]),
  'stacks': (1270, () => [scoped(stacked), scoped(combo), scoped(area), scoped(hbar)]),
};

void main() {
  setUpAll(loadTestFonts);

  for (final MapEntry(key: name, value: (height, build)) in _sheets.entries) {
    for (final brightness in Brightness.values) {
      final suffix = brightness == Brightness.dark ? 'dark' : 'light';
      testWidgets('dsh-ui charts $name ($suffix)', (tester) async {
        usePhoneView(tester);
        tester.view.physicalSize = Size(780, height * 2);
        await tester.pumpWidget(testApp(Scaffold(body: sheet(build())), brightness: brightness));
        await tester.pump(const Duration(milliseconds: 600));
        await expectLater(find.byType(Scaffold), matchesGoldenFile('goldens/dsh_ui_charts_${name}_$suffix.png'));
      });
    }
  }
}
