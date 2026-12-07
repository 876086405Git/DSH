import 'package:dsh_app/tavern/tavern_preview.dart';
import 'package:dsh_app/tavern/tavern_provider.dart';
import 'package:dsh_app/tavern/tavern_settings.dart';
import 'package:dsh_app/ui/chat/render/markdown_body.dart';
import 'package:dsh_app/ui/companion/companion_log.dart';
import 'package:dsh_app/ui/tavern/tavern_chat_page.dart';
import 'package:dsh_app/ui/tavern/tavern_settings_page.dart';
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

const _box = ValueKey('tavern-vn-box');

Widget _app(Widget home, {PreviewTavern? tavern}) => ProviderScope(
  overrides: [if (tavern != null) tavernProvider.overrideWith((ref) => tavern)],
  child: MaterialApp(
    theme: withTestFonts(buildLightTheme()),
    locale: const Locale('zh', 'CN'),
    supportedLocales: const [Locale('zh', 'CN'), Locale('en')],
    localizationsDelegates: GlobalMaterialLocalizations.delegates,
    home: home,
  ),
);

/// The sample chat in 视觉小说, its greeting's two pages, the newest showing.
Future<void> _open(WidgetTester tester, {Map<String, Object> prefs = const {}}) async {
  SharedPreferences.setMockInitialValues({'tavern.layout': 'visualNovel', ...prefs});
  final tavern = PreviewTavern(tick: const Duration(milliseconds: 1));
  final chat = (await tester.runAsync(() => tavern.createChat('sample-innkeeper')))!;
  tester.view.physicalSize = const Size(390, 844) * 2;
  tester.view.devicePixelRatio = 2;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(_app(TavernChatPage(chatId: chat), tavern: tavern));
  await tester.pumpAndSettle();
  expect(find.text('2/2'), findsOneWidget);
}

/// Back to the first page: stepping back shows a page whole.
Future<void> _back(WidgetTester tester) async {
  await tester.fling(find.byKey(_box), const Offset(300, 0), 1000);
  await tester.pumpAndSettle();
  expect(find.text('1/2'), findsOneWidget);
}

Iterable<MarkdownBody> _bodies(WidgetTester tester) =>
    tester.widgetList<MarkdownBody>(find.descendant(of: find.byKey(_box), matching: find.byType(MarkdownBody)));

/// The part typed so far, or null when the page shows whole.
String? _typed(WidgetTester tester) => _bodies(tester).where((b) => b.streaming).map((b) => b.text).firstOrNull;

/// The page whole (the last: the page left may still be fading out).
String _whole(WidgetTester tester) => _bodies(tester).lastWhere((b) => !b.streaming).text;

Future<void> _historyView(
  WidgetTester tester,
  ValueNotifier<Map<String, String>> text, {
  ValueChanged<TavernPage>? onPage,
}) async {
  await tester.pumpWidget(
    _app(
      Scaffold(
        body: ValueListenableBuilder<Map<String, String>>(
          valueListenable: text,
          builder: (_, lines, _) => TavernVisualNovelView(
            name: 'Reader',
            avatarPath: null,
            topInset: 0,
            pages: tavernPages([
              for (final entry in lines.entries)
                TavernMessage(
                  nodeId: entry.key,
                  role: TavernRole.character,
                  speaker: 'Reader',
                  text: entry.value,
                  at: DateTime(0),
                ),
            ]),
            onPage: onPage,
            onMenu: (_) {},
            footer: (_, _) => null,
          ),
        ),
      ),
    ),
  );
}

void main() {
  testWidgets('the visual novel keeps a historical paragraph across transcript edits', (tester) async {
    const original = {'a': 'A', 'b': 'B0\n\nB1\n\nB2', 'c': 'C', 'd': 'D'};
    final text = ValueNotifier<Map<String, String>>(original);
    addTearDown(text.dispose);
    final cues = <String>[];
    await _historyView(tester, text, onPage: (page) => cues.add(page.text));
    await tester.pumpAndSettle();
    expect(_whole(tester), 'D');
    for (var i = 0; i < 3; i++) {
      await tester.fling(find.byKey(_box), const Offset(300, 0), 1000);
      await tester.pumpAndSettle();
    }
    expect(_whole(tester), 'B1');
    final before = cues.length;
    Future<void> change(Map<String, String> next, String expected) async {
      text.value = next;
      await tester.pumpAndSettle();
      expect(_whole(tester), expected);
    }

    await change({...original, 'a': 'A0\n\nA1\n\nA2'}, 'B1');
    await change({'b': original['b']!, 'c': 'C', 'd': 'D'}, 'B1');
    await change({...original, 'b': 'new first\n\nB0\n\nB1\n\nB2'}, 'B1');
    expect(cues, hasLength(before), reason: 'the same paragraph does not cue the stage again');
    await change({...original, 'b': 'zero\n\none\n\nrevised'}, 'revised');
    expect(cues.last, 'revised');
    await change({...original, 'b': 'only survivor'}, 'only survivor');
    await change({'a': 'A0\n\nA1\n\nA2', 'c': 'C', 'd': 'D'}, 'C');
    await change({'a': 'A0\n\nA1', 'x': 'another branch'}, 'A1');
    // Deleting the suffix leaves this historical paragraph at the end.
    // An incoming line still belongs after the paragraph the reader held.
    await change({'a': 'A0\n\nA1'}, 'A1');
    await change({'a': 'A0\n\nA1', 'x': 'newly arrived'}, 'A1');
    await change({'a': 'A0\n\nA1'}, 'A1');
    // An explicit forward action at that end resumes following.
    await tester.tap(find.byKey(_box));
    await tester.pumpAndSettle();
    expect(_whole(tester), 'A1');
    await change({'a': 'A', 'x': 'another branch', 'z': 'new end'}, 'new end');
  });

  testWidgets('the held paragraph keeps its expression when equal words appear on another page', (tester) async {
    const calm = '[表情:平静]同一句。', excited = '[表情:兴奋]同一句。';
    final text = ValueNotifier<Map<String, String>>({'a': 'A', 'b': '$calm\n\n$excited', 'c': 'C'});
    addTearDown(text.dispose);
    final markers = <String?>[];
    await _historyView(tester, text, onPage: (page) => markers.add(page.marker));
    await tester.pumpAndSettle();
    await tester.fling(find.byKey(_box), const Offset(300, 0), 1000);
    await tester.pumpAndSettle();
    expect(markers.last, '兴奋');
    final calls = markers.length;
    text.value = {'a': 'A', 'b': '[表情:新增]同一句。\n\n$calm\n\n$excited', 'c': 'C'};
    await tester.pumpAndSettle();
    expect(find.text('4/5'), findsOneWidget);
    expect(markers, hasLength(calls));
  });

  testWidgets('editing one repeated paragraph keeps the reader on that occurrence', (tester) async {
    for (final first in [false, true]) {
      final text = ValueNotifier<Map<String, String>>({'b': 'Come in.\n\nCome in.', 'c': 'End'});
      addTearDown(text.dispose);
      await _historyView(tester, text);
      await tester.pumpAndSettle();
      for (var i = 0; i < (first ? 2 : 1); i++) {
        await tester.fling(find.byKey(_box), const Offset(300, 0), 1000);
        await tester.pumpAndSettle();
      }
      expect(_whole(tester), 'Come in.');
      text.value = {'b': first ? 'Come in, please.\n\nCome in.' : 'Come in.\n\nCome in, please.', 'c': 'End'};
      await tester.pumpAndSettle();
      expect(_whole(tester), 'Come in, please.');
      await tester.pumpWidget(const SizedBox());
    }
  });

  testWidgets('unchanged neighbours distinguish repeated dialogue when both ends are edited', (tester) async {
    final text = ValueNotifier<Map<String, String>>({
      'b': 'old start\n\nleft\n\nagain\n\nmiddle\n\nagain\n\nright\n\nold end',
      'c': 'End',
    });
    addTearDown(text.dispose);
    await _historyView(tester, text);
    await tester.pumpAndSettle();
    for (var i = 0; i < 3; i++) {
      await tester.fling(find.byKey(_box), const Offset(300, 0), 1000);
      await tester.pumpAndSettle();
    }
    expect(_whole(tester), 'again');
    text.value = {'b': 'new start\n\nleft\n\nagain\n\nmiddle\n\nrevised\n\nright\n\nnew end', 'c': 'End'};
    await tester.pumpAndSettle();
    expect(_whole(tester), 'revised');
  });

  testWidgets('sending after branching from a held paragraph follows the new reply', (tester) async {
    SharedPreferences.setMockInitialValues({'tavern.layout': 'visualNovel'});
    final tavern = PreviewTavern(tick: const Duration(milliseconds: 1));
    tester.view.physicalSize = const Size(390, 844) * 2;
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.reset);
    final chat = (await tester.runAsync(() async {
      final id = await tavern.createChat('sample-innkeeper');
      await tavern.sendOnly(id, 'branch point');
      await tavern.sendOnly(id, 'old ending');
      return id;
    }))!;
    await tester.pumpWidget(_app(TavernChatPage(chatId: chat), tavern: tavern));
    await tester.pumpAndSettle();
    expect(_whole(tester), 'old ending');
    await tester.fling(find.byKey(_box), const Offset(300, 0), 1000);
    await tester.pumpAndSettle();
    expect(_whole(tester), 'branch point');
    await tester.longPress(find.byKey(_box));
    await tester.pumpAndSettle();
    final branch = find.byKey(const ValueKey('tavern-menu-branchHere'));
    await tester.ensureVisible(branch);
    await tester.tap(branch);
    await tester.pumpAndSettle();
    expect(_whole(tester), 'branch point');
    // The undo notice covers the send button until its actual window ends.
    await tester.pump(tavernUndoWindow);
    await tester.pumpAndSettle();

    await tester.enterText(find.byType(TextField), 'a new line');
    await tester.pumpAndSettle();
    await tester.tap(find.byIcon(AppIcons.send));
    for (var i = 0; i < 200; i++) {
      await tester.pump(const Duration(milliseconds: 5));
    }
    await tester.pumpAndSettle();
    final path = (await tester.runAsync(() => tavern.path(chat)))!;
    expect(path.last.role, TavernRole.character);
    expect(path.where((m) => m.text == 'old ending'), isEmpty);
    expect(path.where((m) => m.text == 'a new line'), hasLength(1));
    expect(_whole(tester), tavernPages(path).last.text);
  });

  testWidgets('auto lets an edited historical paragraph keep its full reading time', (tester) async {
    final text = ValueNotifier<Map<String, String>>({'a': 'A', 'b': 'b', 'c': 'C'});
    addTearDown(text.dispose);
    await _historyView(tester, text);
    await tester.pumpAndSettle();
    await tester.fling(find.byKey(_box), const Offset(300, 0), 1000);
    await tester.pumpAndSettle();
    expect(_whole(tester), 'b');
    await tester.tap(find.byKey(const ValueKey('tavern-vn-auto')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 900));
    final long = List.filled(168, '字').join();
    text.value = {'a': 'A', 'b': long, 'c': 'C'};
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(_whole(tester), long);
    await tester.pump(const Duration(seconds: 8));
    await tester.pumpAndSettle();
    expect(_whole(tester), 'C');
  });

  testWidgets('the next page is typed out; a tap while it types shows it whole', (tester) async {
    await _open(tester);
    expect(_typed(tester), isNull); // what was there on opening shows whole
    await _back(tester);
    expect(_typed(tester), isNull);

    await tester.tap(find.byKey(_box));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 150));
    expect(find.text('2/2'), findsOneWidget);
    final typed = _typed(tester)!;
    final whole = _whole(tester);
    expect(typed.length, lessThan(whole.length));
    expect(whole.startsWith(typed), isTrue);

    await tester.tap(find.byKey(_box));
    await tester.pump();
    expect(_typed(tester), isNull);
    expect(find.text('2/2'), findsOneWidget); // the tap only finished the page
    await tester.pumpAndSettle();
  });

  testWidgets('left alone, the page finishes typing', (tester) async {
    await _open(tester);
    await _back(tester);
    await tester.tap(find.byKey(_box));
    await tester.pump();
    expect(_typed(tester), isNotNull);
    await tester.pump(const Duration(seconds: 20));
    await tester.pump();
    expect(_typed(tester), isNull);
  });

  testWidgets('typing builds the typed words again, not the stage around them', (tester) async {
    await _open(tester);
    await _back(tester);
    var views = 0;
    debugOnRebuildDirtyWidget = (element, _) {
      if (element.widget is TavernVisualNovelView) views++;
    };
    addTearDown(() => debugOnRebuildDirtyWidget = null);
    await tester.tap(find.byKey(_box));
    String? last;
    var typed = 0;
    for (var i = 0; i < 60; i++) {
      await tester.pump(const Duration(milliseconds: 16));
      final now = _typed(tester);
      if (now != null && now != last) typed++;
      last = now;
    }
    debugOnRebuildDirtyWidget = null;
    expect(typed, greaterThan(10));
    expect(views, lessThan(5));
    await tester.pumpAndSettle();
  });

  testWidgets('自动 turns the page once it has been read', (tester) async {
    await _open(tester);
    await _back(tester);
    await tester.tap(find.byKey(const ValueKey('tavern-vn-auto')));
    await tester.pump();
    expect(find.text('1/2'), findsOneWidget);
    expect(tester.getSemantics(find.byKey(const ValueKey('tavern-vn-auto'))), isSemantics(isToggled: true));

    await tester.pump(const Duration(seconds: 9));
    await tester.pump();
    expect(find.text('2/2'), findsOneWidget);
    await tester.pumpAndSettle();
    expect(_typed(tester), isNull);
  });

  testWidgets('paging back hides the header and the box; the newest page brings them back', (tester) async {
    bool hidden(String key) => tester
        .widget<IgnorePointer>(
          find.descendant(of: find.byKey(ValueKey(key)), matching: find.byType(IgnorePointer)).first,
        )
        .ignoring;
    await _open(tester);
    expect(hidden('tavern-chrome-top'), isFalse);
    expect(hidden('tavern-chrome-bottom'), isFalse);

    await _back(tester);
    expect(hidden('tavern-chrome-top'), isTrue);
    expect(hidden('tavern-chrome-bottom'), isTrue);

    await tester.tap(find.byKey(const ValueKey('tavern-vn-skip')));
    await tester.pumpAndSettle();
    expect(find.text('2/2'), findsOneWidget);
    expect(hidden('tavern-chrome-top'), isFalse);
    expect(hidden('tavern-chrome-bottom'), isFalse);
  });

  testWidgets("the backlog follows the story's look, not 伙伴小屋's night blue", (tester) async {
    await _open(tester);
    await tester.tap(find.byKey(const ValueKey('tavern-vn-log')));
    await tester.pumpAndSettle();
    final log = tester.widget<CompanionLog>(find.byType(CompanionLog));
    final theme = Theme.of(tester.element(find.byType(CompanionLog)));
    expect(theme.brightness, Brightness.light); // the app's, not a dark theme laid over it
    expect(log.scrim, isNotNull);
    expect(log.scrim!.first.withValues(alpha: 1), theme.colorScheme.surface.withValues(alpha: 1));
    expect(log.herTone, theme.colorScheme.primary);
  });

  testWidgets('跳过 goes to the newest page, whole; on it there is nothing to skip', (tester) async {
    await _open(tester);
    expect(find.byKey(const ValueKey('tavern-vn-skip')), findsNothing);
    await _back(tester);
    await tester.tap(find.byKey(const ValueKey('tavern-vn-skip')));
    await tester.pump();
    expect(find.text('2/2'), findsOneWidget);
    expect(_typed(tester), isNull);
    expect(find.byKey(const ValueKey('tavern-vn-skip')), findsNothing);
  });

  testWidgets('at 立即 each page shows whole', (tester) async {
    await _open(tester, prefs: {TavernSettingsController.textSpeedKey: 'instant'});
    await _back(tester);
    await tester.tap(find.byKey(_box));
    await tester.pump();
    expect(find.text('2/2'), findsOneWidget);
    expect(_typed(tester), isNull);
  });

  test('a tag, an image or a link is typed at once, whole', () {
    const text = '她<b>笑</b>了![图](a.png)';
    final cuts = tavernTypingCuts(text);
    final pieces = [for (final c in cuts) text.substring(0, c)];
    expect(pieces, ['她', '她<b>', '她<b>笑', '她<b>笑</b>', '她<b>笑</b>了', '她<b>笑</b>了![图](a.png)']);
    // Characters, not code units: an emoji is never cut in half.
    expect(tavernTypingCuts('a👋🏽b'), ['a'.length, 'a👋🏽'.length, 'a👋🏽b'.length]);
  });

  testWidgets('酒馆设置 picks the speed, kept', (tester) async {
    SharedPreferences.setMockInitialValues({});
    await tester.pumpWidget(_app(const TavernSettingsPage()));
    await tester.pumpAndSettle();
    // Further down the (lazy) list than it is built at first.
    await tester.scrollUntilVisible(
      find.byKey(const ValueKey('tavern-text-speed')),
      300,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.ensureVisible(find.byKey(const ValueKey('tavern-text-speed')));
    await tester.pumpAndSettle();
    await tester.tap(find.descendant(of: find.byKey(const ValueKey('tavern-text-speed')), matching: find.text('快')));
    await tester.pumpAndSettle();
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getString(TavernSettingsController.textSpeedKey), 'fast');
    expect(TavernTextSpeed.fast.charactersPerSecond, greaterThan(TavernTextSpeed.normal.charactersPerSecond!));
  });
}
