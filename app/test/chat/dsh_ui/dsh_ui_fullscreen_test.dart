// Full-screen dsh-ui pieces (dsh_ui_fullscreen*.dart): which pieces offer it,
// the key's touch target and how it shares a drag with the plot under it,
// opening and closing (close key, system back, reduced motion, turning the
// phone meanwhile), a plot zoomed, panned and reset with its curves sampled
// again for the window (a near-flat one too), a pinch that never flicks, a
// table whose header row and first column stay put, and short pages (on its
// side, large text) that scroll rather than squeeze a chart or plot. Inline:
// a plot parsed again unchanged does not glide, a table that grows past the
// key's limit keeps its scroll.

import 'dart:convert';

import 'package:dsh_app/ui/chat/dsh_ui/dsh_ui.dart';
import 'package:dsh_app/ui/chat/dsh_ui/dsh_ui_blocks.dart' show DshUiTableBlock;
import 'package:dsh_app/ui/chat/dsh_ui/dsh_ui_chart.dart' show DshUiChartView;
import 'package:dsh_app/ui/chat/dsh_ui/dsh_ui_fullscreen.dart';
import 'package:dsh_app/ui/chat/dsh_ui/dsh_ui_fullscreen_fill.dart';
import 'package:dsh_app/ui/chat/dsh_ui/dsh_ui_fullscreen_table.dart';
import 'package:dsh_app/ui/chat/dsh_ui/dsh_ui_plot.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/harness.dart';

T only<T extends DshUiNode>(Map<String, Object?> json) {
  final parsed = parseDshUiUncached(jsonEncode(json)) as DshUiParsed;
  return parsed.view.nodes.whereType<T>().single;
}

final parabola = only<DshUiPlot>({
  'v': 2,
  'type': 'plot',
  'data': {'k': 2},
  'x': [-4, 4],
  'fn': [
    'k*x^2',
    {
      'fn': 'x',
      'x': [0, 2],
    },
  ],
});

/// One curve: no key above the plot, so the plot starts right under the
/// expand key's band.
final single = only<DshUiPlot>({
  'v': 2,
  'type': 'plot',
  'x': [-2, 2],
  'fn': 'x^3',
});

DshUiTable table(int columns, int rows) => only<DshUiTable>({
  'type': 'table',
  'columns': [for (var c = 0; c < columns; c++) c == 0 ? '名称' : '列$c'],
  'rows': [
    for (var r = 0; r < rows; r++) [for (var c = 0; c < columns; c++) c == 0 ? '行$r' : '${r * 100 + c}'],
  ],
});

/// The page under test: [child] in a card-like column, or a key that opens [node].
Future<void> pumpPage(WidgetTester tester, Widget child) async {
  usePhoneView(tester);
  await tester.pumpWidget(
    testApp(
      Scaffold(
        body: Padding(padding: const EdgeInsets.fromLTRB(16, 80, 16, 0), child: child),
      ),
    ),
  );
  await tester.pump(const Duration(milliseconds: 600));
}

Future<void> openDirect(WidgetTester tester, DshUiNode node) async {
  await pumpPage(
    tester,
    Builder(
      builder: (context) => TextButton(onPressed: () => dshUiOpenFullscreen(context, node), child: const Text('open')),
    ),
  );
  await tester.tap(find.text('open'));
  await tester.pumpAndSettle();
}

DshUiPlotZoomController zoomOf(WidgetTester tester) =>
    tester.widget<DshUiPlotZoom>(find.byType(DshUiPlotZoom)).controller!;

/// Turns the phone on its side and doubles the text.
void useShortPage(WidgetTester tester) {
  tester.view.physicalSize = const Size(1688, 780);
  tester.platformDispatcher.textScaleFactorTestValue = 2;
  addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
}

/// The scroll of a full-screen chart's or plot's page.
ScrollPosition pageScroll(WidgetTester tester) => tester
    .state<ScrollableState>(
      find.descendant(of: find.byType(DshUiFullscreenFill), matching: find.byType(Scrollable)).first,
    )
    .position;

/// Where a full-screen plot draws (its painter's box).
Finder plotDrawing() => find.byWidgetPredicate((w) => w is CustomPaint && '${w.painter.runtimeType}' == '_PlotPainter');

void main() {
  setUpAll(loadTestFonts);

  test('full screen is offered where it adds something', () {
    expect(dshUiExpands(parabola), isTrue);
    expect(dshUiExpands(table(3, 6)), isFalse);
    expect(dshUiExpands(table(4, 2)), isTrue);
    expect(dshUiExpands(table(2, 7)), isTrue);
    DshUiChart chart(String kind) => only<DshUiChart>({
      'type': 'chart',
      'kind': kind,
      'categories': ['a', 'b', 'c'],
      'series': [
        {
          'values': [1, 2, 3],
        },
      ],
    });
    expect(dshUiExpands(chart('bar')), isTrue);
    expect(dshUiExpands(chart('donut')), isFalse);
  });

  test('a plot reads its curves exactly, past its range, within their own domain', () {
    // k is the card's data when the plot was made.
    expect(parabola.yOf(0, 10), 200);
    expect(parabola.yOf(0, -0.5), 0.5);
    expect(parabola.yOf(1, 1.5), 1.5);
    expect(parabola.yOf(1, 3), isNull);
    expect(parabola.yOf(1, -1), isNull);
  });

  testWidgets('the key is a 44 point target; a drag from it reads the plot, a tap opens it', (tester) async {
    await pumpPage(
      tester,
      DshUiExpandable(
        node: single,
        child: DshUiPlotView(node: single),
      ),
    );
    final key = find.bySemanticsLabel('全屏查看');
    expect(key, findsOneWidget);
    final size = tester.getSize(key);
    expect(size.width, greaterThanOrEqualTo(44));
    expect(size.height, greaterThanOrEqualTo(44));

    // From the part of the key's square that lies over the plot, sideways.
    final start = tester.getRect(key).bottomCenter - const Offset(0, 6);
    final drag = await tester.startGesture(start);
    for (var i = 0; i < 6; i++) {
      await drag.moveBy(const Offset(-10, 0));
      await tester.pump(const Duration(milliseconds: 16));
    }
    expect(find.textContaining('x = '), findsOneWidget);
    await drag.up();
    await tester.pumpAndSettle();
    expect(find.byType(DshUiPlotZoom), findsNothing);

    await tester.tap(key);
    await tester.pumpAndSettle();
    expect(find.byType(DshUiPlotZoom), findsOneWidget);
  });

  testWidgets('small content gets no key', (tester) async {
    final small = table(3, 4);
    await pumpPage(tester, DshUiExpandable(node: small, child: const SizedBox(height: 100)));
    expect(find.bySemanticsLabel('全屏查看'), findsNothing);
  });

  testWidgets('the page closes with its close key and with system back', (tester) async {
    await openDirect(tester, parabola);
    expect(find.byType(DshUiPlotZoom), findsOneWidget);
    await tester.tap(find.byTooltip('关闭'));
    await tester.pumpAndSettle();
    expect(find.byType(DshUiPlotZoom), findsNothing);

    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    expect(find.byType(DshUiPlotZoom), findsOneWidget);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.byType(DshUiPlotZoom), findsNothing);
  });

  testWidgets('with reduced motion the page is there at once', (tester) async {
    tester.platformDispatcher.accessibilityFeaturesTestValue = const FakeAccessibilityFeatures(disableAnimations: true);
    addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
    await pumpPage(
      tester,
      Builder(
        builder: (context) =>
            TextButton(onPressed: () => dshUiOpenFullscreen(context, parabola), child: const Text('open')),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pump();
    await tester.pump();
    expect(find.byType(DshUiPlotZoom), findsOneWidget);
    expect(tester.hasRunningAnimations, isFalse);
  });

  testWidgets('a pinch zooms the plot and its curves are sampled again for the window', (tester) async {
    await openDirect(tester, parabola);
    final zoom = zoomOf(tester);
    final home = zoom.window!;
    expect(zoom.moved, isFalse);

    // Fingers side by side, spreading: x zooms in, y stays.
    final center = tester.getCenter(find.byType(DshUiPlotZoom));
    final a = await tester.startGesture(center - const Offset(40, 0), pointer: 1);
    final b = await tester.startGesture(center + const Offset(40, 0), pointer: 2);
    for (var i = 0; i < 10; i++) {
      await a.moveBy(const Offset(-8, 0));
      await b.moveBy(const Offset(8, 0));
      await tester.pump(const Duration(milliseconds: 16));
    }
    await a.up();
    await b.up();
    await tester.pumpAndSettle();

    final zoomed = zoom.window!;
    expect(zoom.moved, isTrue);
    // The spread before the pinch is claimed does not count.
    expect(zoomed.x1 - zoomed.x0, lessThan((home.x1 - home.x0) * 0.6));
    expect(zoomed.y0, closeTo(home.y0, 1e-9));
    expect(zoomed.y1, closeTo(home.y1, 1e-9));
    // Sampled anew around the window, not over the plot's own range.
    final (from, to) = zoom.sampled!;
    expect(from, lessThanOrEqualTo(zoomed.x0));
    expect(to, greaterThanOrEqualTo(zoomed.x1));
    expect(to - from, closeTo(2 * (zoomed.x1 - zoomed.x0), 1e-9));

    // A one-finger drag pans: content follows the finger.
    await tester.dragFrom(center, const Offset(120, 0));
    await tester.pumpAndSettle();
    final panned = zoom.window!;
    expect(panned.x0, lessThan(zoomed.x0));
    expect(panned.x1 - panned.x0, closeTo(zoomed.x1 - zoomed.x0, 1e-9));
    final (pannedFrom, _) = zoom.sampled!;
    expect(pannedFrom, lessThanOrEqualTo(panned.x0));

    // A tap reads the curves there, exactly.
    await tester.tapAt(center);
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.textContaining('x = '), findsOneWidget);

    // Double-tap: back home.
    await tester.tapAt(center);
    await tester.pump(const Duration(milliseconds: 60));
    await tester.tapAt(center);
    await tester.pumpAndSettle();
    expect(zoom.moved, isFalse);
    expect(zoom.window, home);
  });

  testWidgets('a table keeps its header row and first column in place while it scrolls', (tester) async {
    await openDirect(tester, table(8, 40));
    double topOf(String text) => tester.getTopLeft(find.text(text).first).dy;
    Iterable<Offset> at(String text) =>
        find.text(text).evaluate().map((e) => (e.renderObject! as RenderBox).localToGlobal(Offset.zero));
    Set<double> tops(String text) => {for (final o in at(text)) o.dy};
    Set<double> lefts(String text) => {for (final o in at(text)) o.dx};

    final headerTop = topOf('列3');
    final firstLeft = tester.getTopLeft(find.text('行1').first).dx;

    await tester.dragFrom(const Offset(250, 500), const Offset(0, -300));
    await tester.pumpAndSettle();
    // The scrolling copy went up; the pinned one did not.
    expect(tops('列3'), contains(headerTop));
    expect(tops('列3').any((t) => t < headerTop), isTrue);

    await tester.dragFrom(const Offset(250, 500), const Offset(-200, 0));
    await tester.pumpAndSettle();
    expect(lefts('行20'), contains(firstLeft));
    expect(lefts('行20').any((l) => l < firstLeft), isTrue);
    expect(tops('列3'), contains(headerTop));
  });

  testWidgets('a pinch never ends in a flick; a one-finger fling does', (tester) async {
    await openDirect(tester, parabola);
    final zoom = zoomOf(tester);
    final center = tester.getCenter(find.byType(DshUiPlotZoom));
    var ms = 0;
    Duration tick() => Duration(milliseconds: ms += 8);

    // One finger, fast: the window carries on after it lifts.
    final one = await tester.startGesture(center, pointer: 1);
    for (var i = 0; i < 8; i++) {
      await one.moveBy(const Offset(30, 0), timeStamp: tick());
      await tester.pump(const Duration(milliseconds: 8));
    }
    await one.up(timeStamp: tick());
    final flung = zoom.window!;
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    expect(zoom.window!.x0, lessThan(flung.x0));
    await tester.pumpAndSettle();

    // Two fingers spread, one lifts, the other moves on as fast and lifts:
    // the window stays where the fingers left it.
    final a = await tester.startGesture(center - const Offset(40, 0), pointer: 2);
    final b = await tester.startGesture(center + const Offset(40, 0), pointer: 3);
    for (var i = 0; i < 6; i++) {
      await a.moveBy(const Offset(-8, 0), timeStamp: tick());
      await b.moveBy(const Offset(8, 0), timeStamp: tick());
      await tester.pump(const Duration(milliseconds: 16));
    }
    await a.up(timeStamp: tick());
    await tester.pump();
    for (var i = 0; i < 8; i++) {
      await b.moveBy(const Offset(30, 0), timeStamp: tick());
      await tester.pump(const Duration(milliseconds: 8));
    }
    await b.up(timeStamp: tick());
    final lifted = zoom.window!;
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    expect(zoom.window, lifted);
    await tester.pumpAndSettle();
    expect(zoom.window, lifted);
  });

  testWidgets('a near-flat plot gets room; a hair-thin range still pans and zooms', (tester) async {
    final flat = only<DshUiPlot>({
      'v': 2,
      'type': 'plot',
      'x': [-3, 3],
      'fn': 'sin(x)^2+cos(x)^2',
    });
    expect(flat.yMax - flat.yMin, greaterThan(1));
    final thin = only<DshUiPlot>({
      'v': 2,
      'type': 'plot',
      'x': [-3, 3],
      'fn': '1',
      'yRange': [1, 1.0000000000000004],
    });
    for (final node in [flat, thin]) {
      await openDirect(tester, node);
      final center = tester.getCenter(find.byType(DshUiPlotZoom));
      await tester.dragFrom(center, const Offset(60, 40));
      await tester.pumpAndSettle();
      final a = await tester.startGesture(center - const Offset(30, 30), pointer: 1);
      final b = await tester.startGesture(center + const Offset(30, 30), pointer: 2);
      for (var i = 0; i < 6; i++) {
        await a.moveBy(const Offset(10, 10));
        await b.moveBy(const Offset(-10, -10));
        await tester.pump(const Duration(milliseconds: 16));
      }
      await a.up();
      await b.up();
      await tester.pumpAndSettle();
      final mouse = TestPointer(9, PointerDeviceKind.mouse);
      await tester.sendEventToBinding(mouse.hover(center));
      await tester.sendEventToBinding(mouse.scroll(const Offset(0, 300)));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(zoomOf(tester).moved, isTrue);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
    }
  });

  testWidgets('turned while full screen, the page shrinks back to where the card is now', (tester) async {
    await pumpPage(
      tester,
      Center(
        child: SizedBox(
          width: 200,
          height: 100,
          child: Builder(
            builder: (context) =>
                TextButton(onPressed: () => dshUiOpenFullscreen(context, parabola), child: const Text('open')),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    tester.view.physicalSize = const Size(1688, 780);
    await tester.pumpAndSettle();

    await tester.binding.handlePopRoute();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 120));
    final panel = tester.getRect(
      find.byWidgetPredicate(
        (w) => w is Positioned && w.child is Opacity && (w.child as Opacity).child is DecoratedBox,
      ),
    );
    await tester.pumpAndSettle();
    final card = tester.getRect(find.byType(TextButton));
    final screen = Offset.zero & tester.view.physicalSize / tester.view.devicePixelRatio;
    // Every edge on its way from the card to the screen's, equally far.
    double t(double now, double from, double to) => (now - from) / (to - from);
    final left = t(panel.left, card.left, screen.left);
    expect(t(panel.top, card.top, screen.top), closeTo(left, 0.02));
    expect(t(panel.right, card.right, screen.right), closeTo(left, 0.02));
    expect(t(panel.bottom, card.bottom, screen.bottom), closeTo(left, 0.02));
  });

  testWidgets('a live plot parsed again unchanged does not glide', (tester) async {
    Map<String, Object?> json(int k) => {
      'v': 2,
      'type': 'plot',
      'data': {'k': k},
      'x': [-4, 4],
      'fn': 'k*x^2',
    };
    final node = ValueNotifier(only<DshUiPlot>(json(2)));
    addTearDown(node.dispose);
    await pumpPage(
      tester,
      ValueListenableBuilder(
        valueListenable: node,
        builder: (context, plot, _) => DshUiPlotView(node: plot),
      ),
    );
    node.value = only<DshUiPlot>(json(2));
    await tester.pump();
    expect(tester.hasRunningAnimations, isFalse);
    node.value = only<DshUiPlot>(json(3));
    await tester.pump();
    expect(tester.hasRunningAnimations, isTrue);
    await tester.pumpAndSettle();
  });

  testWidgets('a table that grows past the key\'s limit keeps its scroll', (tester) async {
    DshUiTable wide(int rows) => only<DshUiTable>({
      'type': 'table',
      'columns': ['城市与地区的全称', '常住人口与户籍人口', '地区生产总值与增速'],
      'rows': [
        for (var r = 0; r < rows; r++) ['第$r个城市的名字很长', '${r * 1000}万人口很长很长', '${r * 37}亿元很长很长'],
      ],
    });
    final node = ValueNotifier(wide(6));
    addTearDown(node.dispose);
    await pumpPage(
      tester,
      ValueListenableBuilder(
        valueListenable: node,
        builder: (context, table, _) => DshUiExpandable(
          node: table,
          child: DshUiTableBlock(node: table),
        ),
      ),
    );
    expect(find.bySemanticsLabel('全屏查看'), findsNothing);
    final scroll = find.descendant(of: find.byType(DshUiTableBlock), matching: find.byType(Scrollable));
    final state = tester.state<ScrollableState>(scroll);
    await tester.dragFrom(tester.getCenter(scroll), const Offset(-120, 0));
    await tester.pumpAndSettle();
    final offset = state.position.pixels;
    expect(offset, greaterThan(0));

    node.value = wide(7);
    await tester.pumpAndSettle();
    expect(find.bySemanticsLabel('全屏查看'), findsOneWidget);
    expect(tester.state<ScrollableState>(scroll), same(state));
    expect(state.position.pixels, offset);
  });

  testWidgets('on a short page a captioned chart scrolls rather than lose its axis', (tester) async {
    final chart = only<DshUiChart>({
      'type': 'chart',
      'kind': 'bar',
      'unit': '万元',
      'categories': ['一月', '二月', '三月', '四月', '五月'],
      'series': [
        {
          'name': '收入',
          'values': [12, 18, 9, 22, 15],
        },
        {
          'name': '支出',
          'values': [8, 11, 7, 13, 10],
        },
      ],
      'caption': '五个月里收入一直高于支出，四月最高，三月最低；支出的起伏比收入小得多。',
    });
    await openDirect(tester, chart);
    useShortPage(tester);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    final page = pageScroll(tester);
    expect(page.maxScrollExtent, greaterThan(0));
    final view = find.byType(DshUiChartView);
    expect(tester.widget<DshUiChartView>(view).height, greaterThanOrEqualTo(160));
    page.jumpTo(page.maxScrollExtent);
    await tester.pump();
    final viewport = tester.getRect(find.byType(DshUiFullscreenFill));
    expect(tester.getRect(view).bottom, lessThanOrEqualTo(viewport.bottom));
    expect(tester.getRect(find.textContaining('五个月')).bottom, lessThanOrEqualTo(viewport.bottom + 0.5));

    // Upright, normal text: it fills the page, nothing to scroll.
    tester.platformDispatcher.clearTextScaleFactorTestValue();
    tester.view.physicalSize = const Size(780, 1688);
    await tester.pumpAndSettle();
    expect(pageScroll(tester).maxScrollExtent, 0);
    expect(
      tester.getRect(find.byType(DshUiFullscreenFill)).bottom,
      closeTo(tester.getRect(find.textContaining('五个月')).bottom, 1),
    );
  });

  testWidgets('on a short page a plot with a long caption scrolls and keeps room to draw', (tester) async {
    final plot = only<DshUiPlot>({
      'v': 2,
      'type': 'plot',
      'x': [-3, 3],
      'fn': [
        {'fn': 'x^2', 'name': '平方'},
        {'fn': 'x^3', 'name': '立方'},
      ],
      'xLabel': 'x',
      'yLabel': 'y',
      'caption': '平方曲线关于纵轴对称，立方曲线关于原点对称；两条曲线在零和一处相交，越往外立方增长得越快，负半轴上两者方向相反。',
    });
    await openDirect(tester, plot);
    useShortPage(tester);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(pageScroll(tester).maxScrollExtent, greaterThan(0));
    expect(tester.getSize(plotDrawing()).height, greaterThanOrEqualTo(160));

    tester.platformDispatcher.clearTextScaleFactorTestValue();
    tester.view.physicalSize = const Size(780, 1688);
    await tester.pumpAndSettle();
    expect(pageScroll(tester).maxScrollExtent, 0);
    expect(tester.getSize(plotDrawing()).height, greaterThan(400));
  });

  testWidgets('the page keeps its state from opening to closing', (tester) async {
    await pumpPage(
      tester,
      Builder(
        builder: (context) =>
            TextButton(onPressed: () => dshUiOpenFullscreen(context, parabola), child: const Text('open')),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    final opening = tester.state(find.byType(DshUiPlotZoom));
    await tester.pumpAndSettle();
    expect(tester.state(find.byType(DshUiPlotZoom)), same(opening));

    await tester.dragFrom(tester.getCenter(find.byType(DshUiPlotZoom)), const Offset(120, 0));
    await tester.pumpAndSettle();
    final panned = zoomOf(tester).window;
    await tester.binding.handlePopRoute();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    expect(tester.state(find.byType(DshUiPlotZoom)), same(opening));
    expect(zoomOf(tester).window, panned);
    await tester.pumpAndSettle();
  });

  testWidgets('a wheel turn during the glide home stops it and zooms', (tester) async {
    await openDirect(tester, parabola);
    final zoom = zoomOf(tester);
    final center = tester.getCenter(find.byType(DshUiPlotZoom));
    await tester.dragFrom(center, const Offset(120, 0));
    await tester.pumpAndSettle();
    zoom.reset();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 40));
    final mouse = TestPointer(9, PointerDeviceKind.mouse);
    await tester.sendEventToBinding(mouse.hover(center));
    await tester.sendEventToBinding(mouse.scroll(const Offset(0, -200)));
    final zoomed = zoom.window!;
    await tester.pumpAndSettle();
    expect(zoom.window, zoomed);
    expect(zoom.moved, isTrue);
  });

  testWidgets('a hair-thin range still reads apart', (tester) async {
    final thin = only<DshUiPlot>({
      'v': 2,
      'type': 'plot',
      'x': [1, 1.00000000000001],
      'fn': 'x',
    });
    await openDirect(tester, thin);
    final box = tester.getRect(plotDrawing());
    String reading() => tester.widget<Text>(find.textContaining('x = ')).data!;
    await tester.tapAt(Offset(box.left + box.width / 3, box.center.dy));
    await tester.pump(const Duration(milliseconds: 400));
    final first = reading();
    await tester.tapAt(Offset(box.left + box.width * 2 / 3, box.center.dy));
    await tester.pump(const Duration(milliseconds: 400));
    expect(reading(), isNot(first));
  });

  testWidgets('panning DshUiPlotZoom repaints via ValueNotifier without rebuilding widget state', (tester) async {
    await openDirect(tester, parabola);
    final zoom = zoomOf(tester);
    final before = zoom.window!;

    final center = tester.getCenter(find.byType(DshUiPlotZoom));
    // Initial pan flips controller.moved false -> true once (parent shows Reset button).
    await tester.dragFrom(center, const Offset(40, 0));
    await tester.pumpAndSettle();
    expect(zoom.moved, isTrue);

    final afterFirst = zoom.window!;
    var builds = 0;
    final previous = debugOnRebuildDirtyWidget;
    debugOnRebuildDirtyWidget = (element, builtOnce) {
      previous?.call(element, builtOnce);
      if (element.widget is DshUiPlotZoom) builds++;
    };
    addTearDown(() => debugOnRebuildDirtyWidget = previous);

    final drag = await tester.startGesture(center);
    for (var i = 0; i < 6; i++) {
      await drag.moveBy(const Offset(18, 0));
      await tester.pump(const Duration(milliseconds: 16));
    }
    await drag.up();
    await tester.pumpAndSettle();

    expect(zoom.window!.x0, lessThan(afterFirst.x0));
    expect(zoom.window!.x0, lessThan(before.x0));
    expect(builds, 0, reason: 'pan updates repaint CustomPainter directly without rebuilding DshUiPlotZoom');
    expect(tester.takeException(), isNull);
  });

  testWidgets('DshUiPlotView, DshUiChartView, and DshUiTableFull swap and unmount cleanly', (tester) async {
    final alt = only<DshUiPlot>({
      'v': 2,
      'type': 'plot',
      'x': [-2, 2],
      'fn': 'x * 2',
    });
    await pumpPage(tester, DshUiPlotView(node: parabola, animate: true));
    await tester.pump(const Duration(milliseconds: 60));
    await pumpPage(tester, DshUiPlotView(node: alt));
    await tester.pump();
    final bar = only<DshUiChart>({
      'type': 'chart',
      'kind': 'bar',
      'categories': ['Q1', 'Q2', 'Q3'],
      'series': [
        {
          'values': [10, 20, 30],
        },
      ],
    });
    final radar = only<DshUiChart>({
      'type': 'chart',
      'kind': 'radar',
      'categories': ['A', 'B', 'C', 'D'],
      'series': [
        {
          'values': [3, 4, 2, 5],
        },
      ],
    });
    await pumpPage(tester, DshUiChartView(chart: bar));
    await tester.pump();
    await pumpPage(tester, DshUiChartView(chart: radar));
    await tester.pump();
    await pumpPage(tester, DshUiTableFull(node: table(4, 6)));
    await tester.pump();
    await pumpPage(tester, const SizedBox.shrink());
    await tester.pump();
    expect(tester.takeException(), isNull);
  });
}
