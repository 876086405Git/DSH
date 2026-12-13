// Live dsh-ui cards (`"v": 2`): the bounded formula language they compute
// with, how their source is read (data, calc, bindings, choices), plot and
// quiz, and on the phone: edits redraw the card without the model, survive a
// rebuild, a form answers as `[dsh-ui reply]` and then locks.

import 'dart:async';
import 'dart:convert';

import 'package:dsh_app/ui/chat/dsh_ui/dsh_ui.dart';
import 'package:dsh_app/ui/chat/dsh_ui/dsh_ui_chart.dart' show dshUiChartsAlign, dshUiLerpChart;
import 'package:dsh_app/ui/chat/dsh_ui/dsh_ui_live.dart' show resetDshUiLiveMemory;
import 'package:dsh_app/ui/chat/dsh_ui/dsh_ui_live_controls.dart' show dshUiLiveNumber;
import 'package:dsh_app/ui/chat/dsh_ui/dsh_ui_plugin_formula.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/harness.dart';

DshUiView live(Map<String, Object?> json) {
  final parsed = parseDshUiUncached(jsonEncode(json));
  expect(parsed, isA<DshUiParsed>(), reason: '$parsed');
  return (parsed as DshUiParsed).view;
}

T only<T>(DshUiView view) => view.nodes.whereType<T>().single;

final budget = {
  'v': 2,
  'type': 'stack',
  'title': '预算',
  'data': {'price': 5000, 'qty': 2},
  'calc': {'total': 'price*qty', 'half': 'total/2'},
  'children': [
    {
      'type': 'metric',
      'label': '合计',
      'value': {'=': 'total', 'prefix': '¥', 'digits': 0},
    },
    {'type': 'stepper', 'label': '数量', 'bind': 'qty', 'min': 1, 'max': 9},
  ],
};

final trip = {
  'v': 2,
  'type': 'form',
  'title': '旅行偏好',
  'submitLabel': '生成行程',
  'children': [
    {
      'type': 'segmented',
      'label': '节奏',
      'bind': 'pace',
      'value': 'easy',
      'options': [
        {'label': '悠闲', 'value': 'easy'},
        {'label': '紧凑', 'value': 'tight'},
      ],
    },
    {'type': 'stepper', 'label': '天数', 'bind': 'days', 'value': 3, 'min': 1, 'max': 9, 'unit': '天'},
    {'type': 'toggle', 'label': '带小孩', 'bind': 'kids'},
  ],
};

Widget card(
  Map<String, Object?> json, {
  DshUiState state = DshUiState.live,
  List<String>? sent,
  String message = 'a1',
}) => DshUiScope(
  sessionId: 's1',
  messageId: message,
  state: state,
  onReply: (text) async {
    sent?.add(text);
    return true;
  },
  child: SingleChildScrollView(
    padding: const EdgeInsets.all(16),
    child: DshUiBlock(source: jsonEncode(json)),
  ),
);

Future<void> pumpCard(WidgetTester tester, Widget child) async {
  usePhoneView(tester);
  await tester.pumpWidget(testApp(Scaffold(body: child)));
  await pumpFrames(tester, 12);
}

void main() {
  setUp(resetDshUiLiveMemory);

  group('formulas', () {
    test('powers, functions, constants and precedence', () {
      expect(evaluateDshUiFormula('2^3^2', null, live: true), 512);
      expect(evaluateDshUiFormula('-2^2', null, live: true), -4);
      expect(evaluateDshUiFormula('sqrt(16) + round(2.345, 2)', null, live: true), closeTo(6.35, 1e-9));
      expect(evaluateDshUiFormula('sin(pi/2) + ln(e) + log(1000)', null, live: true), closeTo(5, 1e-9));
      expect(evaluateDshUiFormula('min(4, 2, 8) + max(1, 3, 2)', null, live: true), 5);
      expect(evaluateDshUiFormula('atan2(1, 1) * 4', null, live: true), closeTo(3.14159265, 1e-6));
    });

    test('comparisons are 1 or 0; if takes only the branch it needs', () {
      expect(evaluateDshUiFormula('3 >= 2', null, live: true), 1);
      expect(evaluateDshUiFormula('3 == 2', null, live: true), 0);
      expect(evaluateDshUiFormula('if(data.vip, 0.8, 1)', {'vip': true}, live: true), 0.8);
      // The branch not taken would fail (sqrt of a negative): it is never run.
      expect(evaluateDshUiFormula('if(1 < 2, 5, sqrt(-1))', null, live: true), 5);
      expect(evaluateDshUiFormula('if(1, 2)', null, live: true), isNull);
      expect(evaluateDshUiFormula('sqrt(-1)', null, live: true), isNull);
      expect(evaluateDshUiFormula('data.a = 1', {'a': 1}, live: true), isNull);
    });

    test('plugin views keep the base language', () {
      for (final source in ['2^3', '3 >= 2', 'if(1, 2, 3)', 'sqrt(4)', 'min(1, 2, 3)', 'pi', 'data.on']) {
        expect(evaluateDshUiFormula(source, {'on': true}), isNull, reason: source);
      }
      final kept = resolveDshUiFormulas({'=': 'data.n', 'digits': 0}, {'n': 1}, (_) {});
      expect(kept, {'=': 'data.n', 'digits': 0});
    });

    test('bare names read data only in a live card; x only in a plot', () {
      expect(evaluateDshUiFormula('price * 2', {'price': 3}), isNull);
      expect(evaluateDshUiFormula('price * 2', {'price': 3}, live: true), 6);
      expect(evaluateDshUiFormula('sin(2)', null, live: true), closeTo(0.909, 1e-3));
      expect(evaluateDshUiFormula('unit_price * 2', {'unit_price': 5}, live: true), 10);
      expect(compileDshUiFormula('x^2')?.evaluate(null), isNull);
      expect(compileDshUiFormula('x^2 + k', variable: 'x', live: true)?.evaluate({'k': 1}, x: 3), 10);
    });

    test('a formula with digits, prefix or suffix becomes text', () {
      final out = resolveDshUiFormulas(
        {
          'a': {'=': 'data.n * 1000', 'prefix': '¥', 'digits': 0},
          'b': {'=': 'data.n'},
        },
        {'n': 8.5},
        (_) {},
        live: true,
      ) as Map;
      expect(out['a'], '¥8,500');
      expect(out['b'], 8.5);
      expect(formatDshUiFixed(-0.001, 1), '0.0');
      expect(formatDshUiFixed(12345.678, 2), '12,345.68');
    });
  });

  group('reading a live card', () {
    test('what makes a card live', () {
      expect(dshUiWantsLive({'type': 'text', 'text': 'hi'}), isFalse);
      expect(dshUiWantsLive({'type': 'stack', 'data': <String, Object?>{}}), isTrue);
      expect(
        dshUiWantsLive({
          'type': 'stack',
          'children': [
            {'type': 'slider', 'label': 'a'},
          ],
        }),
        isTrue,
      );
      expect(
        dshUiWantsLive({
          'type': 'metric',
          'label': 'a',
          'value': {'=': '1+1'},
        }),
        isTrue,
      );
      // `"v": 2` wins over genui, whose `tabs` has the same name.
      final tabs = live({
        'v': 2,
        'type': 'tabs',
        'items': [
          {
            'label': 'A',
            'children': [
              {'type': 'text', 'text': 'a'},
            ],
          },
        ],
      });
      expect(tabs.dialect, isNull);
      expect(tabs.live, isNotNull);
    });

    test('data, calc and formulas give the first drawing', () {
      final view = live(budget);
      expect(only<DshUiMetric>(view).value, '¥10,000');
      final input = only<DshUiInput>(view);
      expect(input.bind, 'data.qty');
      expect(input.readOnly, isFalse);
      expect(input.value, 2);
      expect(view.live!.calc.map((c) => c.$1), ['total', 'half']);
      // Drawn again with other data: the same template, new numbers.
      final again = parseDshUiLive(view.live!, {'price': 5000, 'qty': 3}) as DshUiParsed;
      expect(only<DshUiMetric>(again.view).value, '¥15,000');
    });

    test('inputs are bound and seed the data; choices become text', () {
      final view = live({
        'v': 2,
        'type': 'stack',
        'data': {'n': 2},
        'children': [
          {'type': 'slider', 'label': 'free', 'value': 30},
          {
            'type': 'segmented',
            'label': 'n',
            'bind': 'n',
            'options': [1, 2, 3],
          },
          {'type': 'textField', 'label': 'code', 'bind': 'code', 'value': '007'},
        ],
      });
      final [slider, segmented, text] = view.nodes.whereType<DshUiInput>().toList();
      expect(slider.bind, startsWith('data._input'));
      expect(slider.value, 30);
      expect(segmented.options.map((o) => o.value), ['1', '2', '3']);
      expect(segmented.value, '2');
      expect(view.issues, isEmpty);
      expect(text.value, '007');
    });

    test('untouched controls are in the data; private bindings avoid taken names', () {
      final view = live({
        'v': 2,
        'type': 'stack',
        'calc': {'fee': 'if(kids, 10, 20)'},
        'children': [
          {'type': 'toggle', 'label': 'kids', 'bind': 'kids'},
          {
            'type': 'stepper',
            'label': 'n',
            'value': {'=': '2+3'},
          },
          {'type': 'slider', 'label': 'free', 'bind': '_input0', 'min': 4, 'max': 9},
          {
            'type': 'metric',
            'label': 'fee',
            'value': {'=': 'fee', 'digits': 0},
          },
        ],
      });
      final [toggle, stepper, slider] = view.nodes.whereType<DshUiInput>().toList();
      expect(toggle.value, false);
      expect(only<DshUiMetric>(view).value, '20');
      expect(stepper.value, 5);
      expect(stepper.bind, 'data._input1');
      expect((slider.bind, slider.value), ('data._input0', 4));
      expect(view.issues, isEmpty);

      // A nested explicit binding takes its parent too; bounds the stepper
      // rejects seed nothing (and do not throw).
      final nested = live({
        'v': 2,
        'type': 'stack',
        'children': [
          {'type': 'textField', 'label': 'a', 'value': 'A'},
          {'type': 'number', 'label': 'b', 'bind': '_input0.amount'},
          {'type': 'stepper', 'label': 'c', 'bind': 'c', 'min': 2000000000},
        ],
      });
      final text = nested.nodes.whereType<DshUiInput>().first;
      expect((text.bind, text.value), ('data._input1', 'A'));
    });

    test('a slider says what it shows, to its step', () {
      final slider = only<DshUiInput>(
        live({
          'v': 2,
          'type': 'slider',
          'label': 'w',
          'bind': 'w',
          'min': 100,
          'max': 101,
          'step': 0.25,
          'unit': 'kg',
          'data': {'w': 100.25},
        }),
      );
      expect(dshUiLiveNumber(slider, 100.25), '100.25 kg');
      expect(dshUiLiveNumber(slider, 100), '100 kg');
      // Fine steps and an end that a step stops short of keep their digits.
      DshUiInput stepper(Map<String, Object?> bounds) =>
          only<DshUiInput>(live({'v': 2, 'type': 'stepper', 'label': 's', 'bind': 's', ...bounds}));
      expect(dshUiLiveNumber(stepper({'min': 0, 'max': 1, 'step': 1e-7}), 1e-7), '0.0000001');
      expect(dshUiLiveNumber(stepper({'min': 0, 'max': 100.25, 'step': 1}), 100.25), '100.25');
      expect(dshUiLiveNumber(stepper({'min': 0, 'max': 1, 'step': 1.01e-9}), 1.01e-9), '0.00000000101');
      expect(dshUiLiveNumber(stepper({'min': 0, 'max': 1, 'step': 0.1}), 0.1 + 0.2), '0.3');
    });

    test('a plot samples its curves over x, each within its own domain', () {
      final view = live({
        'v': 2,
        'type': 'plot',
        'data': {'k': 2},
        'x': [0, 10],
        'fn': [
          'k*x',
          {
            'fn': 'x^2',
            'x': [0, 5],
            'name': 'sq',
          },
          'nonsense(',
        ],
        'marks': [
          {'x': 5, 'y': 25, 'label': 'P'},
        ],
      });
      final plot = view.root as DshUiPlot;
      expect(plot.curves, hasLength(2));
      expect(plot.curves.first.ys.first, 0);
      expect(plot.curves.first.ys.last, 20);
      expect(plot.curves.last.name, 'sq');
      expect(plot.curves.last.ys.last, isNull);
      expect(plot.marks.single.label, 'P');
      expect(plot.yMin, lessThan(0));
      expect(plot.yMax, greaterThan(25));
      expect(view.issues.map((i) => i.path), contains('view.fn[2]'));
      // A flat curve far from 0 still gets a y range of its own.
      final flat = live({'v': 2, 'type': 'plot', 'fn': '1e20'}).root as DshUiPlot;
      expect(flat.yMax, greaterThan(flat.yMin));
    });

    test('a quiz names its answer by index or by text', () {
      DshUiNode quiz(Object? answer) => live({
        'v': 2,
        'type': 'quiz',
        'question': 'Q',
        'options': ['A', 'B', 'C'],
        'answer': answer,
      }).root;
      expect((quiz(1) as DshUiQuiz).answers, {1});
      expect((quiz('C') as DshUiQuiz).answers, {2});
      expect((quiz([0, 'B']) as DshUiQuiz).multi, isTrue);
      // An empty option dropped from the list does not shift a numeric answer.
      final gappy =
          live({
                'v': 2,
                'type': 'quiz',
                'question': 'Q',
                'options': ['A', '', 'B', 'C'],
                'answer': 2,
              }).root
              as DshUiQuiz;
      expect(gappy.options[gappy.answers.single], 'B');
      // A long option is matched in full, then clipped for show.
      final long = 'x' * 250;
      final clipped =
          live({
                'v': 2,
                'type': 'quiz',
                'question': 'Q',
                'options': ['A', long],
                'answer': long,
              }).root
              as DshUiQuiz;
      expect(clipped.answers, {1});
      // An answer among options past the limit cannot be graded.
      expect(
        parseDshUiUncached(
          jsonEncode({
            'v': 2,
            'type': 'quiz',
            'question': 'Q',
            'options': [for (var i = 0; i < 9; i++) '$i'],
            'answer': [0, 8],
          }),
        ),
        isA<DshUiInvalid>(),
      );
      expect(
        parseDshUiUncached(
          jsonEncode({
            'v': 2,
            'type': 'quiz',
            'question': 'Q',
            'options': ['A', 'B'],
            'answer': 7,
          }),
        ),
        isA<DshUiInvalid>(),
      );
    });

    test('an area chart, and charts that glide into each other', () {
      final a = parseDshUiUncached('{"type":"chart","kind":"area","categories":["a","b"],"series":[[1,2]]}');
      final chart = (a as DshUiParsed).view.root as DshUiChart;
      expect(chart.kind, DshUiChartKind.area);
      final b = DshUiChart(
        path: chart.path,
        kind: chart.kind,
        categories: chart.categories,
        series: const [
          DshUiSeries(values: [3, null]),
        ],
      );
      expect(dshUiChartsAlign(chart, b), isTrue);
      // A point going away holds its value until the glide ends.
      expect(dshUiLerpChart(chart, b, 0.5).series.single.values, [2, 2]);
      expect(dshUiLerpChart(chart, b, 1).series.single.values, [3, null]);
    });
  });

  group('form replies', () {
    test('a form reply reads back as one', () {
      final reply = DshUiReply.form([('节奏', '悠闲'), ('天数', '3 天')], title: '旅行偏好');
      expect(reply.text, '[dsh-ui reply] 旅行偏好\n提交：节奏=悠闲；天数=3 天');
      final parsed = parseDshUiReply(reply.text)!;
      expect(parsed.kind, DshUiReplyKind.form);
      expect(parsed.chipLabel, '已提交：节奏=悠闲；天数=3 天');
      expect(dshUiAnswerFor(live(trip), parsed)?.nodePath, 'view');
    });
  });

  group('on the phone', () {
    testWidgets('an edit redraws the card at once, without the model', (tester) async {
      final sent = <String>[];
      await pumpCard(tester, card(budget, sent: sent));
      expect(find.text('¥10,000'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('stepper-up:view.children[1]')));
      await pumpFrames(tester, 20);
      expect(find.text('¥15,000'), findsOneWidget);
      expect(sent, isEmpty);
    });

    testWidgets('a stepper adds one whole step, keeping every digit', (tester) async {
      await pumpCard(
        tester,
        card({
          'v': 2,
          'type': 'stack',
          'children': [
            {'type': 'stepper', 'label': 's', 'bind': 's', 'min': 0, 'max': 1, 'step': 1.01e-9},
            {
              'type': 'metric',
              'label': 'scaled',
              'value': {'=': 's * 1e9', 'digits': 2},
            },
            // Off its grid, a step still adds one step (6 → 16, not 20).
            {'type': 'stepper', 'label': 't', 'bind': 't', 'value': 6, 'min': 0, 'max': 100, 'step': 10},
          ],
        }),
      );
      await tester.tap(find.byKey(const ValueKey('stepper-up:view.children[0]')));
      await tester.tap(find.byKey(const ValueKey('stepper-up:view.children[2]')));
      await pumpFrames(tester, 20);
      expect(find.text('1.01'), findsOneWidget);
      expect(find.text('16'), findsOneWidget);
    });

    testWidgets('edits survive the card being built again', (tester) async {
      await pumpCard(tester, card(budget));
      await tester.tap(find.byKey(const ValueKey('stepper-up:view.children[1]')));
      await pumpFrames(tester, 20);
      await tester.pumpWidget(testApp(const Scaffold(body: SizedBox())));
      await pumpCard(tester, card(budget));
      expect(find.text('¥15,000'), findsOneWidget);
      // Another message's card starts from its own data.
      await tester.pumpWidget(testApp(const Scaffold(body: SizedBox())));
      await pumpCard(tester, card(budget, message: 'a2'));
      expect(find.text('¥10,000'), findsOneWidget);
    });

    testWidgets('a local calculator stays usable after the conversation moved on', (tester) async {
      await pumpCard(tester, card(budget, state: DshUiState.expired));
      await tester.tap(find.byKey(const ValueKey('stepper-up:view.children[1]')));
      await pumpFrames(tester, 20);
      expect(find.text('¥15,000'), findsOneWidget);
    });

    testWidgets('a form answers with what the card shows, then locks', (tester) async {
      final sent = <String>[];
      await pumpCard(tester, card(trip, sent: sent));
      await tester.tap(find.text('紧凑'));
      await tester.tap(find.byKey(const ValueKey('stepper-up:view.children[1]')));
      await pumpFrames(tester);
      await tester.tap(find.text('生成行程'));
      await pumpFrames(tester, 20);
      expect(sent.single, '[dsh-ui reply] 旅行偏好\n提交：节奏=紧凑；天数=4 天；带小孩=否');
      expect(find.text('生成行程'), findsNothing);
      expect(find.text('已提交'), findsOneWidget);

      // Read back from the transcript: still answered, inputs locked.
      await tester.pumpWidget(testApp(const Scaffold(body: SizedBox())));
      await pumpCard(
        tester,
        card(
          trip,
          state: DshUiState(DshUiInteraction.answered, reply: parseDshUiReply(sent.single)),
          message: 'a3',
        ),
      );
      expect(find.text('已提交'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('stepper-up:view.children[1]')));
      await pumpFrames(tester);
      expect(find.text('3 天'), findsOneWidget);
    });

    testWidgets('while a form is sending its fields hold still', (tester) async {
      final sent = <String>[];
      final reply = Completer<bool>();
      await pumpCard(
        tester,
        DshUiScope(
          sessionId: 's1',
          messageId: 'a4',
          state: DshUiState.live,
          onReply: (text) {
            sent.add(text);
            return reply.future;
          },
          child: SingleChildScrollView(child: DshUiBlock(source: jsonEncode(trip))),
        ),
      );
      await tester.tap(find.text('生成行程'));
      await pumpFrames(tester);
      await tester.tap(find.byKey(const ValueKey('stepper-up:view.children[1]')));
      await pumpFrames(tester);
      expect(find.text('3 天'), findsOneWidget);
      reply.complete(true);
      await pumpFrames(tester, 20);
      expect(sent.single, contains('天数=3 天'));
    });

    testWidgets('while the turn runs a form waits', (tester) async {
      await pumpCard(tester, card(trip, state: DshUiState.running));
      expect(find.text('生成行程'), findsNothing);
      expect(find.text('回复结束后可以提交'), findsOneWidget);
    });

    testWidgets('a quiz checks itself and can be tried again', (tester) async {
      final quiz = {
        'v': 2,
        'type': 'stack',
        'children': [
          {
            'type': 'quiz',
            'question': '1 + 1 = ?',
            'options': ['1', '2', '3'],
            'answer': 1,
            'explain': '一加一等于二。',
          },
        ],
      };
      final sent = <String>[];
      await pumpCard(tester, card(quiz, sent: sent));
      await tester.tap(find.text('3'));
      await pumpFrames(tester, 30);
      expect(find.text('正确答案：2'), findsOneWidget);
      expect(find.text('一加一等于二。'), findsOneWidget);
      await tester.tap(find.text('再试一次'));
      await pumpFrames(tester, 30);
      await tester.tap(find.text('2'));
      await pumpFrames(tester, 30);
      expect(find.text('答对了'), findsOneWidget);
      expect(sent, isEmpty);
    });
  });
}
