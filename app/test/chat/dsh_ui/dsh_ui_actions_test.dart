// Long-press actions on dsh-ui cards (dsh_ui_actions*.dart): which sheet
// opens where (the card, a chart, a small table; never on a slider or a
// stepper, which keep their drag; inside a message the card wins over text
// selection, outside it does not); a plugin view's chart gets the sheet and
// full screen with its layout unchanged; 复制数据 as CSV and 复制文字 as the
// summary, text that reads as a formula neutralised; the picture is a still
// copy (no key, no animation, unsent ticks kept) rendered at 3×,
// saved through the gallery channel, and a refused permission says so with
// 去设置. Full screen: the expand key's chip takes a tap on its top edge, the
// page has save and share keys.

import 'dart:convert';

import 'package:dsh_app/ui/chat/dsh_ui/dsh_ui.dart';
import 'package:dsh_app/ui/chat/dsh_ui/dsh_ui_actions.dart';
import 'package:dsh_app/ui/chat/dsh_ui/dsh_ui_actions_csv.dart';
import 'package:dsh_app/ui/chat/dsh_ui/dsh_ui_actions_image.dart';
import 'package:dsh_app/ui/chat/dsh_ui/dsh_ui_chart.dart' show DshUiChartView;
import 'package:dsh_app/ui/chat/dsh_ui/dsh_ui_fullscreen.dart';
import 'package:dsh_app/ui/chat/dsh_ui/dsh_ui_fullscreen_chart.dart' show DshUiChartFull;
import 'package:dsh_app/ui/chat/dsh_ui/dsh_ui_live.dart' show resetDshUiLiveMemory;
import 'package:dsh_app/ui/chat/dsh_ui/dsh_ui_widgets.dart' show DshUiOptionRow;
import 'package:dsh_app/ui/chat/widgets/message_menu.dart' show MenuSheet;
import 'package:dsh_app/ui/chat/widgets/message_selection.dart';
import 'package:dsh_app/ui/plugins/view/plugin_view.dart';
import 'package:dsh_app/ui/theme/app_icons.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/harness.dart';

final report = {
  'type': 'stack',
  'title': '近三月支出',
  'children': [
    {'type': 'metric', 'label': '月均', 'value': '¥4,180'},
    {
      'type': 'chart',
      'kind': 'bar',
      'categories': ['1月', '2月', '3月'],
      'series': [
        {
          'name': '餐饮',
          'values': [1200, 1350.5, 980],
        },
        {
          'name': '交通',
          'values': [300, 280, null],
        },
      ],
    },
    {
      'type': 'table',
      'columns': ['项目', '金额'],
      'rows': [
        ['房租', '3,000'],
        ['水电, "网"', '200'],
      ],
    },
  ],
};

final controls = {
  'v': 2,
  'type': 'stack',
  'title': '调节',
  'data': {'n': 3, 'm': 2},
  'calc': {'total': 'n*m'},
  'children': [
    {'type': 'slider', 'label': '数量', 'bind': 'n', 'min': 0, 'max': 10},
    {'type': 'stepper', 'label': '份数', 'bind': 'm', 'min': 1, 'max': 9},
    {
      'type': 'metric',
      'label': '合计',
      'value': {'=': 'total', 'digits': 0},
    },
  ],
};

DshUiView viewOf(Map<String, Object?> json) => (parseDshUiUncached(jsonEncode(json)) as DshUiParsed).view;

T only<T extends DshUiNode>(Map<String, Object?> json) => viewOf(json).nodes.whereType<T>().single;

Widget card(Map<String, Object?> json) => DshUiScope(
  sessionId: 's1',
  messageId: 'a1',
  state: DshUiState.live,
  onReply: (_) async => true,
  child: SingleChildScrollView(
    padding: const EdgeInsets.all(16),
    child: DshUiBlock(source: jsonEncode(json)),
  ),
);

Future<void> pump(WidgetTester tester, Widget child) async {
  usePhoneView(tester);
  await tester.pumpWidget(testApp(Scaffold(body: child)));
  await pumpFrames(tester, 8);
}

/// The labels of the open sheet's rows, top to bottom.
List<String> sheetRows(WidgetTester tester) {
  final labels = {for (final a in DshUiCardAction.values) a.label};
  return [
    for (final text in tester.widgetList<Text>(
      find.descendant(of: find.byType(MenuSheet), matching: find.byType(Text)),
    ))
      if (labels.contains(text.data)) text.data!,
  ];
}

Future<void> longPressOn(WidgetTester tester, Finder finder) async {
  await tester.longPress(finder, warnIfMissed: false);
  await tester.pumpAndSettle();
}

Future<void> closeSheet(WidgetTester tester) async {
  await tester.tapAt(const Offset(200, 60));
  await tester.pumpAndSettle();
}

/// What went to the clipboard.
List<String> captureClipboard(WidgetTester tester) {
  final copied = <String>[];
  tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
    if (call.method == 'Clipboard.setData') copied.add((call.arguments as Map)['text'] as String);
    return null;
  });
  return copied;
}

/// The gallery channel: every saveImage call, answered by [answer].
List<MethodCall> mockGallery(WidgetTester tester, Future<Object?> Function(MethodCall call) answer) {
  final calls = <MethodCall>[];
  tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(const MethodChannel('dsh/media'), (call) {
    calls.add(call);
    return answer(call);
  });
  addTearDown(
    () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(const MethodChannel('dsh/media'), null),
  );
  return calls;
}

/// Lets the engine rasterise and encode a picture (real async) until [done].
Future<void> untilDone(WidgetTester tester, bool Function() done) async {
  for (var i = 0; i < 100 && !done(); i++) {
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
    await tester.pump();
  }
  expect(done(), isTrue);
}

void main() {
  setUpAll(loadTestFonts);
  setUp(resetDshUiLiveMemory);

  group('CSV', () {
    test('a category chart: categories down, a column per series, numbers in full', () {
      final chart = only<DshUiChart>((report['children']! as List)[1] as Map<String, Object?>);
      expect(dshUiCsv(chart), ',餐饮,交通\n1月,1200,300\n2月,1350.5,280\n3月,980,');
    });

    test('an unnamed series is named as its legend names it', () {
      final chart = only<DshUiChart>({
        'type': 'chart',
        'kind': 'line',
        'categories': ['a', 'b'],
        'series': [
          {
            'values': [1, 2],
          },
          {
            'values': [3, 4.25],
          },
        ],
      });
      expect(dshUiCsv(chart), ',第 1 组,第 2 组\na,1,3\nb,2,4.25');
    });

    test('a table: header and rows, quoted where a comma or quote needs it', () {
      final table = only<DshUiTable>((report['children']! as List)[2] as Map<String, Object?>);
      expect(dshUiCsv(table), '项目,金额\n房租,"3,000"\n"水电, ""网""",200');
    });

    test('a heatmap: its grid with row labels', () {
      final heat = only<DshUiChart>({
        'type': 'chart',
        'kind': 'heatmap',
        'x': ['一', '二'],
        'y': ['上午', '下午'],
        'values': [
          [1, null],
          [2.5, 4],
        ],
      });
      expect(dshUiCsv(heat), ',一,二\n上午,1,\n下午,2.5,4');
    });

    test('a plot and a gauge have no data to copy', () {
      final plot = only<DshUiPlot>({
        'v': 2,
        'type': 'plot',
        'x': [-2, 2],
        'fn': 'x^2',
      });
      expect(dshUiCsv(plot), isNull);
      expect(dshUiCsv(only<DshUiChart>({'type': 'chart', 'kind': 'gauge', 'value': 40})), isNull);
    });

    test('text a spreadsheet would run as a formula is written as text; signed numbers stay numbers', () {
      const table = DshUiTable(
        path: 't',
        columns: [DshUiColumn('=cmd', DshUiAlign.start), DshUiColumn('b', DshUiAlign.end)],
        rows: [
          ['=1+1', '-12.5'],
          ['+SUM(A1:A2)', '+3'],
          ['@x', '-1,200'],
          ['-2+3', '-8%'],
          ['\tx', '-e5'],
          ['\rx', '-'],
        ],
      );
      expect(
        dshUiCsv(table),
        "'=cmd,b\n"
        "'=1+1,-12.5\n"
        "'+SUM(A1:A2),+3\n"
        "'@x,\"-1,200\"\n"
        "'-2+3,-8%\n"
        "'\tx,'-e5\n"
        "\"'\rx\",'-",
      );
      final chart = only<DshUiChart>({
        'type': 'chart',
        'kind': 'bar',
        'categories': ['=A1', '一月'],
        'series': [
          {
            'name': '@s',
            'values': [-12.5, 3],
          },
        ],
      });
      expect(dshUiCsv(chart), ",'@s\n'=A1,-12.5\n一月,3");
    });
  });

  group('the sheet', () {
    testWidgets('the card offers its picture and text; a chart adds full screen and data; a small table data only', (
      tester,
    ) async {
      await pump(tester, card(report));

      await longPressOn(tester, find.text('月均'));
      expect(sheetRows(tester), ['保存图片', '分享图片', '复制文字']);
      await closeSheet(tester);

      await longPressOn(tester, find.byType(DshUiChartView));
      expect(sheetRows(tester), ['全屏查看', '保存图片', '分享图片', '复制数据', '复制文字']);
      await closeSheet(tester);

      // Three columns or fewer, six rows or fewer: no full screen, as no key.
      await longPressOn(tester, find.text('房租'));
      expect(sheetRows(tester), ['保存图片', '分享图片', '复制数据', '复制文字']);
    });

    testWidgets('a slider and a stepper keep their touches; the rest of a live card opens the sheet', (tester) async {
      await pump(tester, card(controls));

      await longPressOn(tester, find.byType(Slider));
      expect(find.byType(MenuSheet), findsNothing);
      await longPressOn(tester, find.byIcon(AppIcons.increment));
      expect(find.byType(MenuSheet), findsNothing);

      // Resting on the slider, then dragging: still the slider's.
      double value() => tester.widget<Slider>(find.byType(Slider)).value;
      final before = value();
      final drag = await tester.startGesture(tester.getCenter(find.byType(Slider)));
      await tester.pump(const Duration(milliseconds: 700));
      for (var i = 0; i < 8; i++) {
        await drag.moveBy(const Offset(12, 0));
        await tester.pump(const Duration(milliseconds: 16));
      }
      await drag.up();
      await tester.pumpAndSettle();
      expect(find.byType(MenuSheet), findsNothing);
      expect(value(), greaterThan(before));

      await longPressOn(tester, find.text('合计'));
      expect(sheetRows(tester), ['保存图片', '分享图片', '复制文字']);
    });

    testWidgets('in a message the card wins over text selection; the text around it does not open the sheet', (
      tester,
    ) async {
      await pump(
        tester,
        SingleChildScrollView(
          padding: const EdgeInsets.all(16),
          child: MessageSelection(
            text: '前面的一段话',
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const Text('前面的一段话'),
                DshUiBlock(source: jsonEncode(report)),
              ],
            ),
          ),
        ),
      );
      await longPressOn(tester, find.text('近三月支出'));
      expect(sheetRows(tester), ['保存图片', '分享图片', '复制文字']);
      await closeSheet(tester);

      await longPressOn(tester, find.text('前面的一段话'));
      expect(find.byType(MenuSheet), findsNothing);
    });

    testWidgets('复制数据 copies the CSV, 复制文字 the summary', (tester) async {
      final copied = captureClipboard(tester);
      await pump(tester, card(report));

      await longPressOn(tester, find.byType(DshUiChartView));
      await tester.tap(find.text('复制数据'));
      await tester.pumpAndSettle();
      await longPressOn(tester, find.text('月均'));
      await tester.tap(find.text('复制文字'));
      await tester.pumpAndSettle();

      expect(copied, [',餐饮,交通\n1月,1200,300\n2月,1350.5,280\n3月,980,', dshUiSummary(viewOf(report))]);
      expect(find.text('已复制'), findsOneWidget);
    });

    testWidgets('a plugin view: the chart gets the sheet and full screen, its layout as the author drew it', (
      tester,
    ) async {
      await pump(
        tester,
        const Padding(
          padding: EdgeInsets.all(16),
          child: PluginView(
            view: {
              'type': 'chart',
              'kind': 'bar',
              'categories': ['甲', '乙', '丙'],
              'series': [
                {
                  'name': '数',
                  'values': [3, 5, 2],
                },
              ],
            },
          ),
        ),
      );
      // No key, no band: the chart starts where the view does.
      expect(find.byType(DshUiExpandable), findsNothing);
      expect(find.bySemanticsLabel('全屏查看'), findsNothing);
      expect(tester.getTopLeft(find.byType(DshUiChartView)).dy, tester.getTopLeft(find.byType(PluginView)).dy);

      await longPressOn(tester, find.byType(DshUiChartView));
      expect(sheetRows(tester), ['全屏查看', '保存图片', '分享图片', '复制数据']);
      await tester.tap(find.text('全屏查看'));
      await tester.pumpAndSettle();
      expect(find.byType(DshUiChartFull), findsOneWidget);
    });
  });

  group('pictures', () {
    testWidgets('a still copy (no key, animations off) at 3×, into the gallery', (tester) async {
      final saves = mockGallery(tester, (_) async => 'Pictures/DSH Go/近三月支出.png');
      await pump(tester, card(report));

      await longPressOn(tester, find.text('月均'));
      await tester.tap(find.text('保存图片'));
      await tester.pump();
      await tester.pump();

      final picture = find.byType(DshUiPicture);
      expect(picture, findsOneWidget);
      expect(find.descendant(of: picture, matching: find.byType(DshUiExpandable)), findsNothing);
      final chart = find.descendant(of: picture, matching: find.byType(DshUiChartView));
      expect(chart, findsOneWidget);
      expect(MediaQuery.disableAnimationsOf(tester.element(chart)), isTrue);
      // As wide as the card's content, with the picture's own margins.
      final width = tester.getSize(find.byType(DshUiCardActions)).width + 2 * DshUiPicture.padding;
      expect(tester.getSize(picture).width, width);

      await untilDone(tester, () => saves.isNotEmpty);
      final args = saves.single.arguments as Map;
      final png = args['bytes'] as Uint8List;
      expect(png.sublist(1, 4), utf8.encode('PNG'));
      final header = ByteData.sublistView(png, 16, 24);
      expect(header.getUint32(0), closeTo(width * 3, 1));
      expect(args['name'], '近三月支出.png');
      await tester.pumpAndSettle();
      expect(find.text('已保存到相册'), findsOneWidget);
      expect(find.byType(DshUiPicture), findsNothing);
    });

    testWidgets('options ticked but not sent show ticked in the picture', (tester) async {
      final saves = mockGallery(tester, (_) async => 'Pictures/DSH Go/x.png');
      await pump(
        tester,
        card({
          'type': 'stack',
          'title': '要装哪些组件',
          'children': [
            {
              'type': 'options',
              'multi': true,
              'options': ['Node.js 22', 'Python 3.12', 'Rust 工具链'],
            },
          ],
        }),
      );
      await tester.tap(find.text('Python 3.12'));
      await tester.pumpAndSettle();

      await longPressOn(tester, find.text('要装哪些组件'));
      await tester.tap(find.text('保存图片'));
      await tester.pump();
      await tester.pump();
      final rows = tester.widgetList<DshUiOptionRow>(
        find.descendant(of: find.byType(DshUiPicture), matching: find.byType(DshUiOptionRow)),
      );
      expect(
        {for (final r in rows) r.option.label: r.selected},
        {'Node.js 22': false, 'Python 3.12': true, 'Rust 工具链': false},
      );
      await untilDone(tester, () => saves.isNotEmpty);
      await tester.pumpAndSettle();
      // On screen it is still ticked and unsent.
      final shown = tester.widget<DshUiOptionRow>(find.widgetWithText(DshUiOptionRow, 'Python 3.12'));
      expect(shown.selected, isTrue);
    });

    testWidgets('storage refused: a notice with 去设置', (tester) async {
      mockGallery(tester, (_) async => throw PlatformException(code: 'permission'));
      await pump(tester, card(report));

      await longPressOn(tester, find.byType(DshUiChartView));
      await tester.tap(find.text('保存图片'));
      await tester.pump();
      await untilDone(tester, () => find.text('没有存储权限，未能保存').evaluate().isNotEmpty);
      expect(find.text('去设置'), findsOneWidget);
    });

    test('a huge picture stays within 4096 px', () {
      expect(dshUiPictureRatio(const Size(360, 800)), 3);
      expect(dshUiPictureRatio(const Size(360, 2048)), 2);
      expect(dshUiPictureRatio(const Size(4096, 300)), 1);
    });
  });

  group('full screen', () {
    testWidgets('the key takes a tap on the top of its chip', (tester) async {
      await pump(tester, card(report));
      final icon = find.byIcon(AppIcons.fullscreen);
      final chipTop = tester.getCenter(icon) - const Offset(0, 12);
      await tester.tapAt(chipTop);
      await tester.pumpAndSettle();
      expect(find.byType(DshUiChartFull), findsOneWidget);

      // The page saves and shares the piece.
      expect(find.byTooltip('保存到相册'), findsOneWidget);
      expect(find.byTooltip('分享图片'), findsOneWidget);
    });
  });
}
