// A dsh-ui card while its fence is still being written: what of the source
// counts as finished, and on the phone the finished parts show one by one in
// the card they will stay in, with a placeholder for the part in progress.

import 'dart:convert';

import 'package:dsh_app/ui/chat/dsh_ui/dsh_ui.dart';
import 'package:dsh_app/ui/chat/dsh_ui/dsh_ui_chart.dart' show DshUiChartView;
import 'package:dsh_app/ui/chat/dsh_ui/dsh_ui_live_controls.dart' show DshUiLiveInput;
import 'package:dsh_app/ui/chat/dsh_ui/dsh_ui_partial.dart';
import 'package:dsh_app/ui/chat/dsh_ui/dsh_ui_skeleton.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/harness.dart';

const _metric = '{"type":"metric","label":"本月","value":120}';
const _chart = '{"type":"chart","kind":"bar","categories":["一","二"],"series":[{"values":[1,2]}]}';
const _full = '{"title":"概览","type":"stack","children":[$_metric,$_chart]}';

void main() {
  group('what is finished', () {
    test('nothing until a child is written in full', () {
      expect(readDshUiPartial(''), isNull);
      expect(readDshUiPartial('{"title":"概览","type":"stack","children":['), isNull);
      expect(readDshUiPartial('{"type":"stack","children":[{"type":"metric","label":"本月","value":12'), isNull);
      // No type yet: it could be anything.
      expect(readDshUiPartial('{"children":[$_metric,'), isNull);
    });

    test('finished children, and the source of the one in progress', () {
      final cut = _full.indexOf('"categories"');
      final partial = readDshUiPartial(_full.substring(0, cut))!;
      expect(partial.json['title'], '概览');
      expect(partial.json['children'], hasLength(1));
      expect(_full.substring(partial.tailStart), startsWith('{"type":"chart"'));
      expect(partial.finished, isFalse);
    });

    test('the signature moves only when what is finished does', () {
      final a = readDshUiPartial(_full.substring(0, _full.indexOf('"kind"')))!;
      final b = readDshUiPartial(_full.substring(0, _full.indexOf('"series"')))!;
      final c = readDshUiPartial(_full.substring(0, _full.length - 2))!;
      expect(b.signature, a.signature);
      expect(c.signature, greaterThan(b.signature));
      expect(c.json['children'], hasLength(2));
      expect(c.tailStart, -1);
      final done = readDshUiPartial(_full)!;
      expect(done.finished, isTrue);
    });

    test('a row waits for all its cells; a stack shows what it has', () {
      const row = '{"type":"row","children":[$_metric,{"type":"metric"';
      expect(readDshUiPartial('{"type":"stack","children":[$_metric,$row'), isNotNull);
      expect((readDshUiPartial('{"type":"stack","children":[$_metric,$row')!.json['children'] as List), hasLength(1));
      const inner = '{"type":"stack","children":[$_metric,{"type":"text"';
      final nested = readDshUiPartial('{"type":"stack","children":[$_metric,$inner')!;
      final kept = nested.json['children'] as List;
      expect(kept, hasLength(2));
      expect((kept[1] as Map)['children'], hasLength(1));
    });

    test('tabs, accordions and grids fill in too; a row waits', () {
      const tabs =
          '{"type":"tabs","items":[{"label":"概览","children":[$_metric,$_metric]},{"label":"明细","children":[$_metric,{"type":"chart"';
      final partial = readDshUiPartial('{"type":"stack","children":[$tabs')!;
      final items = ((partial.json['children'] as List).single as Map)['items'] as List;
      expect([for (final i in items) (i as Map)['label']], ['概览', '明细']);
      expect((items[1] as Map)['children'], hasLength(1));
      // A section whose label is still being written waits.
      final cut = readDshUiPartial(
        '{"type":"stack","children":[{"type":"accordion","items":[{"label":"一","children":[$_metric]},{"label":"二',
      )!;
      expect(((cut.json['children'] as List).single as Map)['items'], hasLength(1));
      final grid = readDshUiPartial(
        '{"type":"stack","children":[{"type":"grid","columns":2,"children":[$_metric,$_metric,{"type"',
      )!;
      expect(((grid.json['children'] as List).single as Map)['children'], hasLength(2));
      // What is kept still parses as a card.
      expect(parseDshUiUncached(jsonEncode(partial.json)), isA<DshUiParsed>());
    });

    test('a live card shows nothing before its data and calc are whole', () {
      expect(readDshUiPartial('{"v":2,"type":"stack","data":{"a":1,"b"'), isNull);
      const live = '{"v":2,"type":"stack","data":{"a":1},"calc":{"b":"a*2"},"children":[$_metric,';
      expect(readDshUiPartial(live)!.json['data'], {'a': 1});
    });

    test('strings with escapes and the comments a model card allows', () {
      const source = '{"type":"stack", // root\n"title":"a\\"b\\u4e2d","children":[$_metric,';
      final partial = readDshUiPartial(source)!;
      expect(partial.json['title'], 'a"b中');
      expect(readDshUiPartial('{"type":"stack","title":"a\\u4e'), isNull);
    });

    test('what is not JSON stops the reading, never throws', () {
      for (final bad in ['NaN', 'Infinity', '-Infinity', '1e999', '+1', '0x10', '01']) {
        final partial = readDshUiPartial('{"type":"stack","children":[$_metric,{"type":"metric","value":$bad},');
        expect(partial?.json['children'], anyOf(isNull, hasLength(1)), reason: bad);
      }
      expect(() => readDshUiPartial('{"type":"stack","title":"\\u-001","children":[$_metric,'), returnsNormally);
      expect(readDshUiPartial('{"type":"stack","title":"\\u-001","children":[$_metric,'), isNull);
    });
  });

  group('on the phone', () {
    Future<void> stream(WidgetTester tester, String source, {bool closed = false}) async {
      await tester.pumpWidget(
        testApp(
          Scaffold(
            body: SingleChildScrollView(
              padding: const EdgeInsets.all(16),
              child: DshUiBlock(source: source, streaming: !closed, closed: closed),
            ),
          ),
        ),
      );
      await pumpFrames(tester, 12);
    }

    testWidgets('finished parts appear in the card they stay in', (tester) async {
      usePhoneView(tester);
      await stream(tester, _full.substring(0, _full.indexOf('{"type":"metric"')));
      expect(find.byType(DshUiSkeleton), findsOneWidget);

      await stream(tester, _full.substring(0, _full.indexOf('"categories"')));
      expect(find.text('本月'), findsOneWidget);
      expect(find.byType(DshUiGhostParts), findsOneWidget);
      final card = tester.state(find.byType(DshUiCard));

      await stream(tester, _full, closed: true);
      expect(find.byType(DshUiGhostParts), findsNothing);
      expect(find.text('本月'), findsOneWidget);
      expect(find.byType(DshUiChartView), findsOneWidget);
      // The same card throughout: nothing already shown was built again.
      expect(tester.state(find.byType(DshUiCard)), same(card));
    });

    testWidgets('a live card shows its inputs, alive once it is finished', (tester) async {
      usePhoneView(tester);
      const stepper = '{"type":"stepper","label":"数量","bind":"n","min":1,"max":9}';
      const metric = '{"type":"metric","label":"合计","value":{"=":"n*2","digits":0}}';
      const source = '{"v":2,"type":"stack","data":{"n":2},"children":[$stepper,$metric]}';
      await stream(tester, source.substring(0, source.indexOf(metric)));
      expect(find.byType(DshUiLiveInput), findsOneWidget);
      await stream(tester, source, closed: true);
      await tester.tap(find.byKey(const ValueKey('stepper-up:view.children[0]')));
      await pumpFrames(tester, 20);
      expect(find.text('6'), findsOneWidget);
    });

    testWidgets('a live card coming alive keeps what is already drawn', (tester) async {
      usePhoneView(tester);
      const stepper = '{"type":"stepper","label":"数量","bind":"n","min":1,"max":9}';
      const source = '{"v":2,"type":"stack","data":{"n":2},"children":[$_chart,$stepper]}';
      await stream(tester, source.substring(0, source.indexOf(stepper) + 10));
      final chart = tester.state(find.byType(DshUiChartView));
      await stream(tester, source, closed: true);
      expect(find.byType(DshUiLiveInput), findsOneWidget);
      expect(tester.state(find.byType(DshUiChartView)), same(chart));
    });
  });
}
