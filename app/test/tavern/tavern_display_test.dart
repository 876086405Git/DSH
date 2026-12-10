import 'dart:async';
import 'dart:convert';

import 'package:dsh_app/tavern/tavern_preview.dart';
import 'package:dsh_app/tavern/tavern_provider.dart';
import 'package:dsh_app/ui/tavern/tavern_chat_page.dart';
import 'package:dsh_app/ui/tavern/tavern_island.dart';
import 'package:dsh_app/ui/tavern/tavern_vn_view.dart';
import 'package:dsh_app/ui/theme/app_icons.dart';
import 'package:dsh_app/ui/theme/theme.dart';
import 'package:dsh_tavern/dsh_tavern.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../support/test_fonts.dart';

/// The preview, its display pass rewriting two phrases as a display regex
/// would (one in the greeting, one in the reply); or failing, when [broken].
/// A reply comes a piece every [tick].
class _Displayed extends PreviewTavern {
  _Displayed({this.broken = false, super.tick = Duration.zero});

  final bool broken;

  /// The nodes the pass ran for while the reply was being written.
  final passes = <String?>[];

  /// The reply's pieces so far, and whether it is still coming.
  int pieces = 0;
  bool writing = false;

  @override
  Stream<TavernEvent> send(String chatId, String text) => super.send(chatId, text).map((event) {
    if (event is TavernTextDelta) {
      pieces++;
      writing = true;
    }
    if (event is TavernTurnDone) writing = false;
    return event;
  });

  @override
  Future<TavernDisplayResult> displayText(
    String chatId, {
    String? nodeId,
    String? text,
    TavernRole? role,
    String? speaker,
    num? depth,
    bool reasoning = false,
  }) async {
    if (writing) passes.add(nodeId);
    if (broken) throw StateError('worker gone');
    final stored = await super.displayText(chatId, nodeId: nodeId, text: text);
    final shown = stored.text.replaceAll('冷雨', '冷雨【显示正则】').replaceAll('地下室', '地下室【显示正则】');
    return TavernDisplayResult(text: shown, replacements: 1);
  }
}

class _DepthDisplay extends PreviewTavern {
  _DepthDisplay({this.render});
  final String Function(String, num?)? render;
  static final frontend = 'x' * (95 * 1024);
  final calls = <String>[];
  Completer<void>? hold;
  bool enabled = true;

  @override
  Future<TavernDisplayResult> displayText(
    String chatId, {
    String? nodeId,
    String? text,
    TavernRole? role,
    String? speaker,
    num? depth,
    bool reasoning = false,
  }) async {
    calls.add(nodeId!);
    if (hold case final gate?) {
      hold = null;
      await gate.future;
    }
    if (!enabled || text == 'plain') return TavernDisplayResult(text: text!);
    return TavernDisplayResult(
      text: render?.call(text!, depth) ?? (depth == null || depth <= 6 ? frontend : text!),
      depthLimits: const [(min: null, max: 6)],
    );
  }
}

/// Uses real preview selections and stored preset edits, keeping the shown
/// floor's identity and text constant across each change.
class _PresetDisplay extends PreviewTavern {
  final calls = <String>[];

  @override
  Future<TavernDisplayResult> displayText(
    String chatId, {
    String? nodeId,
    String? text,
    TavernRole? role,
    String? speaker,
    num? depth,
    bool reasoning = false,
  }) async {
    calls.add(chatId);
    final id = (await presetSelection(chatId: chatId)).effectivePresetId;
    final extensions = id == null ? null : (await preset(id))?.raw['extensions'];
    if (extensions case {'regex_scripts': [{'disabled': false, 'replaceString': final String replacement}]}) {
      return TavernDisplayResult(text: replacement);
    }
    return TavernDisplayResult(text: text!);
  }
}

TavernMessage _floor(int id, {bool plain = false, bool hidden = false, TavernRole role = TavernRole.character}) =>
    TavernMessage(
      nodeId: 'n$id',
      role: role,
      speaker: 'C',
      text: plain ? 'plain' : 'story',
      at: DateTime(2026),
      hidden: hidden,
    );

Future<(PreviewTavern, String)> _open(
  WidgetTester tester,
  PreviewTavern tavern,
  String layout, {
  Widget Function(String)? islandBuilder,
}) async {
  SharedPreferences.setMockInitialValues({'tavern.layout': layout});
  final chat = (await tester.runAsync(() => tavern.createChat('sample-innkeeper')))!;
  tester.view.physicalSize = const Size(390, 844) * 2;
  tester.view.devicePixelRatio = 2;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        tavernProvider.overrideWith((ref) => tavern),
        if (islandBuilder != null) tavernIslandBuilderProvider.overrideWithValue(islandBuilder),
      ],
      child: MaterialApp(
        theme: withTestFonts(buildLightTheme()),
        locale: const Locale('zh', 'CN'),
        supportedLocales: const [Locale('zh', 'CN'), Locale('en')],
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        home: TavernChatPage(chatId: chat),
      ),
    ),
  );
  await tester.pumpAndSettle();
  return (tavern, chat);
}

void main() {
  testWidgets('20 floors: append and delete repaint only the crossed boundary', (tester) async {
    final tavern = _DepthDisplay();
    final container = ProviderContainer.test(overrides: [tavernProvider.overrideWith((_) => tavern)]);
    final path = tavernDisplayDepthsProvider('chat');
    container.listen(path, (_, _) {});
    final rows = List.generate(20, (i) => _floor(i, plain: i == 0));
    final positions = container.read(path.notifier);
    positions.update(rows);
    final watched = [
      for (final m in rows) container.listen(tavernShownTextProvider(('chat', m.nodeId, m.text)), (_, _) {}),
    ];
    Future<void> drain() async {
      for (var i = 0; i <= watched.length; i++) {
        await tester.pump(const Duration(milliseconds: 1));
      }
    }

    await drain();
    int heavy() => watched.where((s) => s.read().value == _DepthDisplay.frontend).length;
    expect(tavern.calls.length, 20);
    expect(heavy(), 7);
    tavern.calls.clear();
    final next = _floor(20);
    positions.update([...rows, next]);
    watched.add(container.listen(tavernShownTextProvider(('chat', next.nodeId, next.text)), (_, _) {}));
    await drain();
    expect(tavern.calls, unorderedEquals(['n13', 'n20']));
    expect(watched[13].read().value, 'story');
    expect(heavy(), 7);
    watched.removeLast().close();
    tavern.calls.clear();
    positions.update([...rows, _floor(21, hidden: true), _floor(22, role: TavernRole.system)]);
    await drain();
    expect(tavern.calls, ['n13']);
    expect(heavy(), 7);
    tavern.calls.clear();
    positions.update([...rows.take(19).where((m) => m.nodeId != 'n2'), _floor(99)]);
    await drain();
    // A deep floor and the alternate leaf left the path; its surviving
    // floors keep the same rules, even before old row listeners dispose.
    expect(tavern.calls, isEmpty);
  });

  testWidgets('mounted unbounded floors follow their effective preset and its edits', (tester) async {
    final tavern = _PresetDisplay();
    final container = ProviderContainer.test(overrides: [tavernProvider.overrideWith((_) => tavern)]);
    Map<String, Object?> rules(String value, {bool disabled = false}) => {
      'regex_scripts': [
        {'findRegex': 'story', 'replaceString': value, 'disabled': disabled, 'placement': [2], 'markdownOnly': true},
      ],
    };
    Future<String> preset(String label) async =>
        (await tavern.importPreset(jsonEncode({'name': label, 'extensions': rules(label)}))).preset.id;
    final a = await preset('A');
    final b = await preset('B');
    final row = container.listen(tavernShownTextProvider(('room', 'same', 'story')), (_, _) {});
    final other = container.listen(tavernShownTextProvider(('other', 'same', 'story')), (_, _) {});
    Future<void> drain() async {
      for (var i = 0; i < 8; i++) {
        await tester.pump(const Duration(milliseconds: 1));
      }
    }

    await drain();
    expect(row.read().value, 'story');
    await tavern.setDefaultPreset(a);
    await drain();
    expect(row.read().value, 'A');
    expect(other.read().value, 'A');
    await tavern.bindPreset('room', b);
    await drain();
    expect(row.read().value, 'B');
    expect(other.read().value, 'A');
    tavern.calls.clear();
    await tavern.setDefaultPreset(null);
    await drain();
    expect(row.read().value, 'B');
    expect(other.read().value, 'story');
    expect(tavern.calls, isNot(contains('room')));
    await tavern.updatePreset(b, {'extensions': rules('B', disabled: true)});
    await drain();
    expect(row.read().value, 'story');
    await tavern.updatePreset(b, {'extensions': rules('edited')});
    await drain();
    expect(row.read().value, 'edited');
    await tavern.bindPreset('room', null);
    await drain();
    expect(row.read().value, 'story');
    await tavern.setDefaultPreset(a);
    await drain();
    expect(row.read().value, 'A');
  });

  testWidgets('a rule edit refreshes even a previously unbounded displayed floor', (tester) async {
    final tavern = _DepthDisplay()..enabled = false;
    final container = ProviderContainer.test(overrides: [tavernProvider.overrideWith((_) => tavern)]);
    final path = tavernDisplayDepthsProvider('chat');
    container.listen(path, (_, _) {});
    container.read(path.notifier).update([_floor(0)]);
    final row = container.listen(tavernShownTextProvider(('chat', 'n0', 'story')), (_, _) {});
    await tester.pump(const Duration(milliseconds: 1));
    expect(row.read().value, 'story');
    tavern.enabled = true;
    container.invalidate(tavernDisplayRulesProvider);
    await tester.pump(const Duration(milliseconds: 1));
    expect(row.read().value, _DepthDisplay.frontend);
    tavern.enabled = false;
    container.invalidate(tavernDisplayRulesProvider);
    await tester.pump(const Duration(milliseconds: 1));
    expect(row.read().value, 'story');
    expect(tavern.calls.length, 3);
  });

  testWidgets('a display pass in flight crosses the limit before it settles', (tester) async {
    final tavern = _DepthDisplay();
    final container = ProviderContainer.test(overrides: [tavernProvider.overrideWith((_) => tavern)]);
    final path = tavernDisplayDepthsProvider('chat');
    container.listen(path, (_, _) {});
    final rows = List.generate(7, _floor);
    final positions = container.read(path.notifier)..update(rows);
    final gate = tavern.hold = Completer<void>();
    final shown = container.listen(tavernShownTextProvider(('chat', 'n0', 'story')), (_, _) {});
    await tester.pump(const Duration(milliseconds: 1));
    expect(tavern.calls, ['n0']);
    positions.update([...rows, _floor(7)]);
    gate.complete();
    await tester.pump(const Duration(milliseconds: 1));
    expect(shown.read().value, 'story');
    expect(tavern.calls, ['n0', 'n0']);
  });

  for (final inFlight in [false, true]) {
    testWidgets('a floor returning at depth zero replaces an inferred depth (in flight: $inFlight)', (tester) async {
      // With no explicit depth, the engine formats at the stored path's depth.
      final tavern = _DepthDisplay(render: (_, depth) => (depth ?? 7) <= 6 ? 'near' : 'far');
      final container = ProviderContainer.test(overrides: [tavernProvider.overrideWith((_) => tavern)]);
      final path = tavernDisplayDepthsProvider('chat');
      container.listen(path, (_, _) {});
      final rows = [_floor(0)];
      final positions = container.read(path.notifier)..update(rows);
      final row = container.listen(tavernShownTextProvider(('chat', 'n0', 'story')), (_, _) {});
      await tester.pump(const Duration(milliseconds: 1));
      expect(row.read().value, 'near');

      positions.update([]);
      final gate = inFlight ? (tavern.hold = Completer<void>()) : null;
      container.invalidate(tavernDisplayRulesProvider);
      await tester.pump(const Duration(milliseconds: 1));
      expect(tavern.calls, ['n0', 'n0']);
      if (!inFlight) expect(row.read().value, 'far');
      positions.update(rows);
      gate?.complete();
      await tester.pump(const Duration(milliseconds: 1));
      expect(row.read().value, 'near');
      expect(tavern.calls, ['n0', 'n0', 'n0']);
    });
  }

  testWidgets('a depth refresh keeps the live island until its displayed HTML changes', (tester) async {
    const first = '<div>First card</div>';
    const second = '<div>Second card</div>';
    var html = first;
    final tavern = _DepthDisplay(render: (_, _) => html);
    final (_, chat) = await _open(
      tester,
      tavern,
      'bubble',
      islandBuilder: (html) => StatefulBuilder(key: ValueKey(html), builder: (_, _) => const SizedBox(height: 40)),
    );
    final card = find.byKey(const ValueKey(first));
    final original = tester.state(card);
    final page = tester.element(find.byType(TavernChatPage));
    final positions = ProviderScope.containerOf(page, listen: false).read(tavernDisplayDepthsProvider(chat).notifier);
    final rows = (await tester.runAsync(() => tavern.path(chat)))!;
    final gate = tavern.hold = Completer<void>();
    positions.update([...rows, ...List.generate(7, _floor)]);
    await tester.pump(const Duration(milliseconds: 1));
    await tester.pump(const Duration(milliseconds: 1));
    expect(tavern.hold, isNull);
    expect(tester.state(card), same(original));

    gate.complete();
    await tester.pumpAndSettle();
    expect(tester.state(card), same(original));
    html = second;
    positions.update(rows);
    await tester.pumpAndSettle();
    expect(original.mounted, isFalse);
    expect(find.byKey(const ValueKey(second)), findsOneWidget);
  });

  for (final layout in ['bubble', 'novel']) {
    testWidgets('$layout: a message shows through the display regex; what is stored does not change', (tester) async {
      final (tavern, chat) = await _open(tester, _Displayed(), layout);
      expect(find.textContaining('冷雨【显示正则】', findRichText: true), findsOneWidget);
      final stored = await tester.runAsync(() => tavern.path(chat));
      expect(stored!.first.text, contains('冷雨'));
      expect(stored.first.text, isNot(contains('显示正则')));
    });
  }

  testWidgets('视觉小说: the pages read each message through the display regex', (tester) async {
    await _open(tester, _Displayed(), 'visualNovel');
    final pages = tester.widget<TavernVisualNovelView>(find.byType(TavernVisualNovelView)).pages;
    expect(pages.map((p) => p.text).join(), contains('冷雨【显示正则】'));
  });

  for (final layout in ['bubble', 'visualNovel']) {
    testWidgets('$layout: the reply being written shows through the display regex, a pass a beat', (tester) async {
      final tavern = _Displayed(tick: const Duration(milliseconds: 20));
      await _open(tester, tavern, layout);
      await tester.enterText(find.byType(TextField), '外面怎么了？');
      await tester.pump();
      await tester.tap(find.byIcon(AppIcons.send));

      var seenWhileWriting = false;
      for (var i = 0; i < 200; i++) {
        await tester.pump(const Duration(milliseconds: 10));
        if (tavern.writing && _showsRewritten(tester, layout)) seenWhileWriting = true;
      }
      await tester.pumpAndSettle();
      expect(tavern.writing, isFalse);
      expect(seenWhileWriting, isTrue);
      // A pass every 120 ms or so, not one a piece (20 ms apart).
      expect(tavern.pieces, greaterThan(10));
      expect(tavern.passes.length, lessThan(tavern.pieces / 2), reason: '${tavern.passes}');
    });
  }

  testWidgets('when the display pass fails, the text shows as written', (tester) async {
    await _open(tester, _Displayed(broken: true), 'bubble');
    expect(find.textContaining('带进一阵冷雨', findRichText: true), findsOneWidget);
    expect(find.textContaining('显示正则', findRichText: true), findsNothing);
  });
}

/// Whether the reply's rewritten phrase is on screen.
bool _showsRewritten(WidgetTester tester, String layout) => layout == 'visualNovel'
    ? tester
          .widget<TavernVisualNovelView>(find.byType(TavernVisualNovelView))
          .pages
          .any((p) => p.streaming && p.text.contains('地下室【显示正则】'))
    : find.textContaining('地下室【显示正则】', findRichText: true).evaluate().isNotEmpty;
