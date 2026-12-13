import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dsh_app/tavern/tavern_bookmarks.dart';
import 'package:dsh_app/tavern/tavern_preview.dart';
import 'package:dsh_app/tavern/tavern_provider.dart';
import 'package:dsh_app/ui/chat/render/markdown_body.dart';
import 'package:dsh_app/ui/tavern/tavern_bookmarks_page.dart';
import 'package:dsh_app/ui/tavern/tavern_chat_page.dart';
import 'package:dsh_app/ui/theme/theme.dart';
import 'package:dsh_tavern/dsh_tavern.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../support/haptics.dart';
import '../support/test_fonts.dart';

Finder _line(int n) => find.byWidgetPredicate((w) => w is MarkdownBody && w.text.startsWith('第$n句话'));

class _BackupPreview extends PreviewTavern {
  _BackupPreview() : super(tick: Duration.zero);

  bool capturing = true;

  @override
  Future<void> selectSibling(String chatId, String nodeId, [int? index]) async {
    if (capturing) throw const TavernModelException(TavernFailure.busy, 'backup_capture_in_progress');
    await super.selectSibling(chatId, nodeId, index);
  }
}

/// A chat of 80 lines of yours (more than the first page of 60), its page
/// open; [marks] already kept for it.
Future<(PreviewTavern, String)> _open(
  WidgetTester tester, {
  List<Object?> Function(Map<int, String> ids)? marks,
  PreviewTavern? preview,
}) async {
  final tavern = preview ?? PreviewTavern(tick: Duration.zero);
  final chat = (await tester.runAsync(() => tavern.createChat('sample-innkeeper')))!;
  final ids = <int, String>{};
  await tester.runAsync(() async {
    for (var i = 1; i <= 80; i++) {
      ids[i] = (await tavern.sendOnly(chat, '第$i句话，这是一段足够长的话，好让每一行都占些地方。')).nodeId;
    }
  });
  SharedPreferences.setMockInitialValues({if (marks != null) 'tavern.bookmarks.$chat': jsonEncode(marks(ids))});
  tester.view.physicalSize = const Size(390, 844) * 2;
  tester.view.devicePixelRatio = 2;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    ProviderScope(
      overrides: [tavernProvider.overrideWith((ref) => tavern)],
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

Future<void> _frames(WidgetTester tester, [int n = 30]) async {
  for (var i = 0; i < n; i++) {
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 2)));
    await tester.pump(const Duration(milliseconds: 16));
  }
}

Map<String, Object?> _mark(String nodeId, String preview) => {
  'nodeId': nodeId,
  'siblingIndex': 0,
  'speaker': 'You',
  'preview': preview,
  'at': '2026-11-11T08:00:00.000',
};

void main() {
  test('a bookmark keeps what it needs to be found again; junk is no bookmark', () {
    final mark = TavernBookmark.fromJson(_mark('n1', '她推开门。'))!;
    expect(TavernBookmark.fromJson(mark.toJson())!.toJson(), mark.toJson());
    expect(TavernBookmark.fromJson({'preview': 'x'}), isNull);
    expect(TavernBookmark.fromJson('n1'), isNull);
  });

  testWidgets("a message's menu marks it, kept for this chat; again takes the mark off", (tester) async {
    final (_, chat) = await _open(tester);
    Future<void> menu() async {
      await tester.longPress(_line(80));
      await tester.pumpAndSettle();
    }

    await menu();
    expect(find.text('加书签'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('tavern-menu-bookmark')));
    await tester.pumpAndSettle();
    final prefs = await SharedPreferences.getInstance();
    final kept = jsonDecode(prefs.getString('tavern.bookmarks.$chat')!) as List;
    expect((kept.single as Map)['preview'], startsWith('第80句话'));
    // Marked in the story too, under the line.
    final tag = find.byKey(ValueKey('tavern-bookmarked-${(kept.single as Map)['nodeId']}'));
    expect(tag, findsOneWidget);

    await menu();
    expect(find.text('去掉书签'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('tavern-menu-bookmark')));
    await tester.pumpAndSettle();
    expect(prefs.getString('tavern.bookmarks.$chat'), isNull);
    expect(tag, findsNothing);
  });

  testWidgets('a bookmark far back goes there: its line loaded, on screen, marked', (tester) async {
    final (_, chat) = await _open(tester, marks: (ids) => [_mark(ids[3]!, '第3句话')]);
    expect(_line(3), findsNothing);
    unawaited(Navigator.of(tester.element(find.byType(TavernChatPage))).push(TavernBookmarksPage.route(chat)));
    await tester.pumpAndSettle();
    expect(find.text('第3句话'), findsOneWidget);
    final felt = recordHaptics(tester);
    await tester.tap(find.text('第3句话'));
    await _frames(tester);
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.byType(TavernBookmarksPage), findsNothing);
    // The row's tap as it is touched, then the jump's tick as the story moves there.
    expect(felt, ['HapticFeedbackType.lightImpact', 'HapticFeedbackType.selectionClick']);
    expect(_line(3), findsOneWidget);
    final rect = tester.getRect(_line(3));
    expect(rect.top, greaterThan(0));
    expect(rect.bottom, lessThan(844));
    await tester.pump(const Duration(seconds: 2));
    await tester.pumpAndSettle();
  });

  for (final alternatives in [
    ['A', 'Wanted B', 'C'],
    ['A', 'Wanted B'],
  ]) {
    testWidgets('a saved bookmark keeps its branch after deleting an earlier one (${alternatives.length} siblings)', (
      tester,
    ) async {
      final (tavern, chat, mark) = (await tester.runAsync(() async {
        final dir = await Directory.systemTemp.createTemp('tavern-bookmark-id-');
        addTearDown(() => dir.delete(recursive: true));
        final tavern = await openTavern(dir.path);
        addTearDown(tavern.close);
        final character = await tavern.importCard(await File('assets/tavern/sample_innkeeper.json').readAsBytes());
        final jsonl = [
          {'chat_metadata': {}},
          {'name': 'Guide', 'is_user': false, 'mes': 'Wanted B', 'swipes': alternatives, 'swipe_id': 1},
          {'name': 'You', 'is_user': true, 'mes': 'remembered child'},
        ].map(jsonEncode).join('\n');
        final result = await tavern.importChats(character.id, [
          TavernChatFile(fileName: 'branches.jsonl', bytes: Uint8List.fromList(utf8.encode('$jsonl\n'))),
        ]);
        final chat = result.chatIds.single;
        final mark = TavernBookmark.of((await tavern.path(chat)).first);
        expect(mark.siblingIndex, 1);
        final first = (await tavern.tree(chat)).singleWhere((n) => n.preview == 'A');
        await tavern.deleteFrom(chat, first.nodeId);
        return (tavern, chat, mark);
      }))!;
      SharedPreferences.setMockInitialValues({
        'tavern.bookmarks.$chat': jsonEncode([mark.toJson()]),
      });
      final navigator = GlobalKey<NavigatorState>();
      await tester.pumpWidget(
        ProviderScope(
          overrides: [tavernProvider.overrideWith((ref) => tavern)],
          child: MaterialApp(
            navigatorKey: navigator,
            theme: withTestFonts(buildLightTheme()),
            locale: const Locale('zh', 'CN'),
            supportedLocales: const [Locale('zh', 'CN'), Locale('en')],
            localizationsDelegates: GlobalMaterialLocalizations.delegates,
            home: const SizedBox.shrink(),
          ),
        ),
      );
      unawaited(navigator.currentState!.push(TavernBookmarksPage.route(chat)));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(ValueKey('tavern-bookmark-${mark.nodeId}')));
      await _frames(tester);
      await tester.pumpAndSettle();
      expect(find.byType(TavernBookmarksPage), findsNothing);
      final path = (await tester.runAsync(() => tavern.path(chat)))!;
      expect(path.map((m) => m.text), ['Wanted B', 'remembered child']);
      expect(path.first.nodeId, mark.nodeId);
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString('tavern.bookmarks.$chat'), jsonEncode([mark.toJson()]));
    });
  }

  testWidgets('a bookmark whose line is gone says so and goes', (tester) async {
    final (_, chat) = await _open(tester, marks: (_) => [_mark('no-such-node', '不在了的那句')]);
    unawaited(Navigator.of(tester.element(find.byType(TavernChatPage))).push(TavernBookmarksPage.route(chat)));
    await tester.pumpAndSettle();
    final felt = recordHaptics(tester);
    await tester.tap(find.text('不在了的那句'));
    await _frames(tester, 10);
    await tester.pumpAndSettle();
    expect(find.byType(TavernBookmarksPage), findsOneWidget);
    expect(felt, ['HapticFeedbackType.lightImpact']); // went nowhere: only the row's tap
    expect(find.textContaining('已经不在了'), findsOneWidget);
    expect(find.byKey(const ValueKey('tavern-bookmarks-empty')), findsOneWidget);
  });

  testWidgets('a bookmark stays saved and can be opened after a backup capture', (tester) async {
    final preview = _BackupPreview();
    final (_, chat) = await _open(tester, preview: preview, marks: (ids) => [_mark(ids[3]!, '第3句话')]);
    final prefs = await SharedPreferences.getInstance();
    final key = 'tavern.bookmarks.$chat';
    final saved = prefs.getString(key)!;
    unawaited(Navigator.of(tester.element(find.byType(TavernChatPage))).push(TavernBookmarksPage.route(chat)));
    await tester.pumpAndSettle();

    await tester.tap(find.text('第3句话'));
    await _frames(tester, 10);
    expect(prefs.getString(key), saved);
    expect(find.byType(TavernBookmarksPage), findsOneWidget);
    expect(find.text('正在备份…'), findsOneWidget);
    expect(find.text('第3句话'), findsOneWidget);

    preview.capturing = false;
    await tester.tap(find.text('第3句话'));
    await _frames(tester);
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.byType(TavernBookmarksPage), findsNothing);
    expect(_line(3), findsOneWidget);
    expect(prefs.getString(key), saved);
    await tester.pump(const Duration(seconds: 2));
    await tester.pumpAndSettle();
  });
}
