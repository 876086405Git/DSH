// Whom the words are for, on the dial: the key, held, opens a quarter circle out of the
// corner to slide along; a plain tap on the key stays the key's own.
import 'dart:math' as math;

import 'package:dsh_app/ui/hive/hive_recipient.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';

import '../chat/support/harness.dart';

const _options = <HiveRecipient>[
  (id: null, agent: '', name: '大家'),
  (id: 'claude', agent: 'claude', name: 'Claude'),
  (id: 'codex', agent: 'codex', name: 'Codex'),
  (id: 'dsh', agent: 'dsh', name: 'DSH'),
];

void main() {
  setUpAll(loadTestFonts);

  late List<String?> picked;
  late int taps;

  Future<void> pump(WidgetTester tester, {String? selected}) async {
    picked = [];
    taps = 0;
    usePhoneView(tester);
    await tester.pumpWidget(
      MaterialApp(
        theme: testTheme(Brightness.light),
        locale: const Locale('zh', 'CN'),
        supportedLocales: const [Locale('zh', 'CN'), Locale('en')],
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        home: Scaffold(
          body: SafeArea(
            child: Align(
              alignment: Alignment.topRight,
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: StatefulBuilder(
                  builder: (context, setState) => HiveDial(
                    options: _options,
                    selected: selected,
                    onTap: () => taps++,
                    onChanged: (id) => setState(() {
                      picked.add(id);
                      selected = id;
                    }),
                    child: const SizedBox(width: 60, height: 44, child: ColoredBox(color: Colors.black12)),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  testWidgets('a plain tap is the key\'s own and opens no dial', (tester) async {
    await pump(tester);
    await tester.tap(find.byType(HiveDial));
    await tester.pumpAndSettle();
    expect(taps, 1);
    expect(find.bySemanticsLabel('Codex'), findsNothing);
  });

  testWidgets('held, the finger slides along the quarter circle and lifting it picks whoever is under it', (
    tester,
  ) async {
    await pump(tester);
    final key = tester.getCenter(find.byType(HiveDial));
    final finger = await tester.startGesture(key);
    await tester.pump(const Duration(milliseconds: 250));
    await tester.pump(const Duration(milliseconds: 500));
    expect(taps, 0);
    // Everybody lies to the left of the key, the last one under it.
    final everybody = tester.getCenter(find.bySemanticsLabel('大家')),
        last = tester.getCenter(find.bySemanticsLabel('DSH'));
    expect(everybody.dx, lessThan(key.dx - 60));
    expect((everybody.dy - key.dy).abs(), lessThan(40));
    expect(last.dy, greaterThan(key.dy + 60));
    expect((last.dx - key.dx).abs(), lessThan(40));
    // Every one is as far from the key as the others: a circle.
    final far = [for (final option in _options) (tester.getCenter(find.bySemanticsLabel(option.name)) - key).distance];
    expect(far.reduce(math.max) - far.reduce(math.min), lessThan(2));

    await finger.moveTo(tester.getCenter(find.bySemanticsLabel('Codex')));
    await tester.pump(const Duration(milliseconds: 200));
    await finger.up();
    await tester.pumpAndSettle();
    expect(picked, ['codex']);
    expect(find.bySemanticsLabel('Codex'), findsNothing, reason: 'the dial is gone');
  });

  testWidgets('held and let go without sliding it stays open to be tapped; off the dial nobody is picked', (
    tester,
  ) async {
    await pump(tester, selected: 'claude');
    final key = tester.getCenter(find.byType(HiveDial));
    var finger = await tester.startGesture(key);
    await tester.pump(const Duration(milliseconds: 250));
    await finger.up();
    await tester.pumpAndSettle();
    expect(find.bySemanticsLabel('DSH'), findsOneWidget);
    await tester.tap(find.bySemanticsLabel('DSH'));
    await tester.pumpAndSettle();
    expect(picked, ['dsh']);

    finger = await tester.startGesture(key);
    await tester.pump(const Duration(milliseconds: 250));
    await finger.moveTo(const Offset(40, 700));
    await tester.pump(const Duration(milliseconds: 100));
    await finger.up();
    await tester.pumpAndSettle();
    expect(picked, ['dsh'], reason: 'far off the dial');
    expect(find.bySemanticsLabel('Codex'), findsNothing);
  });

  testWidgets('with more to choose from than the dial has places, the last place is "more"', (tester) async {
    const many = <HiveRecipient>[
      (id: null, agent: '', name: '大家'),
      (id: 'a', agent: 'claude', name: 'Claude'),
      (id: 'b', agent: 'codex', name: 'Codex'),
      (id: 'c', agent: 'dsh', name: 'DSH'),
      (id: 'd', agent: 'acp:gemini', name: 'Gemini'),
      (id: 'e', agent: 'acp:qwen', name: 'Qwen'),
      (id: 'f', agent: 'acp:pi', name: 'Pi'),
    ];
    var more = 0;
    final picked = <String?>[];
    usePhoneView(tester);
    await tester.pumpWidget(
      MaterialApp(
        theme: testTheme(Brightness.light),
        home: Scaffold(
          body: SafeArea(
            child: Align(
              alignment: Alignment.topRight,
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: HiveDial(
                  options: many,
                  // Whoever is picked has a place, far down the list as it is.
                  selected: 'f',
                  onChanged: picked.add,
                  onMore: () => more++,
                  moreLabel: '更多',
                  child: const SizedBox(width: 60, height: 44, child: ColoredBox(color: Colors.black12)),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    final finger = await tester.startGesture(tester.getCenter(find.byType(HiveDial)));
    await tester.pump(const Duration(milliseconds: 250));
    await tester.pump(const Duration(milliseconds: 500));
    for (final name in ['大家', 'Claude', 'Codex', 'Pi', '更多']) {
      expect(find.bySemanticsLabel(name), findsOneWidget, reason: name);
    }
    expect(find.bySemanticsLabel('DSH'), findsNothing, reason: 'its place went to whoever is picked');
    expect(find.bySemanticsLabel('Gemini'), findsNothing);
    await finger.moveTo(tester.getCenter(find.bySemanticsLabel('更多')));
    await tester.pump(const Duration(milliseconds: 200));
    await finger.up();
    await tester.pumpAndSettle();
    expect(more, 1);
    expect(picked, isEmpty);
  });

  testWidgets('nested desktop pane Overlay anchors the dial on the key instead of shifting off the right edge', (
    tester,
  ) async {
    picked = [];
    String? selected;
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      MaterialApp(
        theme: testTheme(Brightness.light),
        locale: const Locale('zh', 'CN'),
        supportedLocales: const [Locale('zh', 'CN'), Locale('en')],
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        home: Scaffold(
          body: Row(
            children: [
              // Desktop sidebar shifts the nested pane Navigator/Overlay right by 280px.
              const SizedBox(width: 280),
              Expanded(
                child: Column(
                  children: [
                    // Desktop title/search bar shifts the nested Overlay down by 44px.
                    const SizedBox(height: 44),
                    Expanded(
                      child: Navigator(
                        onGenerateRoute: (_) => MaterialPageRoute<void>(
                          builder: (_) => Scaffold(
                            body: Align(
                              alignment: Alignment.topRight,
                              child: Padding(
                                padding: const EdgeInsets.all(20),
                                child: StatefulBuilder(
                                  builder: (context, setState) => HiveDial(
                                    options: _options,
                                    selected: selected,
                                    onChanged: (id) => setState(() {
                                      picked.add(id);
                                      selected = id;
                                    }),
                                    child: const SizedBox(
                                      width: 60,
                                      height: 44,
                                      child: ColoredBox(color: Colors.black12),
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );

    final key = tester.getCenter(find.byType(HiveDial));
    expect(key.dx, greaterThan(1100), reason: 'key sits near the right edge of the 1280px desktop window');

    final finger = await tester.startGesture(key);
    await tester.pump(const Duration(milliseconds: 250));
    await tester.pump(const Duration(milliseconds: 500));

    final everybody = tester.getCenter(find.bySemanticsLabel('大家'));
    final last = tester.getCenter(find.bySemanticsLabel('DSH'));
    // Must anchor at the key inside the nested Overlay, staying fully within the 1280x800 viewport.
    expect(everybody.dx, lessThan(key.dx - 60));
    expect(everybody.dx, greaterThan(280));
    expect((everybody.dy - key.dy).abs(), lessThan(40));
    expect(last.dy, greaterThan(key.dy + 60));
    expect((last.dx - key.dx).abs(), lessThan(40));
    expect(last.dx, lessThan(1280));

    final far = [for (final option in _options) (tester.getCenter(find.bySemanticsLabel(option.name)) - key).distance];
    expect(far.reduce(math.max) - far.reduce(math.min), lessThan(2));

    await finger.moveTo(tester.getCenter(find.bySemanticsLabel('Codex')));
    await tester.pump(const Duration(milliseconds: 200));
    await finger.up();
    await tester.pumpAndSettle();
    expect(picked, ['codex']);
    expect(find.bySemanticsLabel('Codex'), findsNothing);
  });
}
