import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dsh_app/tavern/tavern_jump.dart';
import 'package:dsh_app/tavern/tavern_preview.dart';
import 'package:dsh_app/tavern/tavern_provider.dart';
import 'package:dsh_app/ui/tavern/tavern_bookmarks_page.dart';
import 'package:dsh_app/ui/tavern/tavern_branches_page.dart';
import 'package:dsh_app/ui/theme/theme.dart';
import 'package:dsh_tavern/dsh_tavern.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../support/haptics.dart';

class _HeldSelection extends PreviewTavern {
  _HeldSelection() : super(tick: Duration.zero);
  final started = Completer<void>();
  final release = Completer<void>();

  @override
  Future<void> selectSibling(String chatId, String nodeId, [int? index]) async {
    started.complete();
    await release.future;
    await super.selectSibling(chatId, nodeId, index);
  }
}

void main() {
  test('switching a branch after another sibling is deleted selects the original node', () async {
    final dir = await Directory.systemTemp.createTemp('tavern-branch-id-');
    addTearDown(() => dir.delete(recursive: true));
    final tavern = await openTavern(dir.path);
    addTearDown(tavern.close);
    final character = await tavern.importCard(await File('assets/tavern/sample_innkeeper.json').readAsBytes());
    final jsonl = [
      {'chat_metadata': {}},
      {
        'name': 'Guide',
        'is_user': false,
        'mes': 'C',
        'swipes': ['A', 'B', 'C'],
        'swipe_id': 2,
      },
    ].map(jsonEncode).join('\n');
    final imported = await tavern.importChats(character.id, [
      TavernChatFile(fileName: 'branches.jsonl', bytes: Uint8List.fromList(utf8.encode(jsonl))),
    ]);
    final chat = imported.chatIds.single;
    final rows = await tavern.tree(chat);
    final target = rows.singleWhere((row) => row.preview == 'B');
    expect(target.siblingIndex, 1);
    await tavern.deleteFrom(chat, rows.singleWhere((row) => row.preview == 'A').nodeId);
    await switchTavernBranch(tavern, chat, target);
    expect((await tavern.path(chat)).last.nodeId, target.nodeId);
  });

  for (final bookmark in [true, false]) {
    for (final fail in [false, true]) {
      testWidgets(
        'a covered ${bookmark ? 'bookmark' : 'branch'} page receives no late navigation or notice (failure: $fail)',
        (tester) async {
          final tavern = _HeldSelection();
          final chat = await tavern.createChat('sample-innkeeper');
          final greeting = (await tavern.path(chat)).last;
          final target = await tavern.sendOnly(chat, 'Wanted');
          await tavern.selectNode(chat, greeting.nodeId);
          await tavern.sendOnly(chat, 'Current');
          SharedPreferences.setMockInitialValues({
            'tavern.bookmarks.$chat': jsonEncode([
              {'nodeId': target.nodeId, 'preview': 'Wanted'},
            ]),
          });
          final nav = GlobalKey<NavigatorState>();
          await tester.pumpWidget(
            ProviderScope(
              overrides: [tavernProvider.overrideWith((_) => tavern)],
              child: MaterialApp(
                navigatorKey: nav,
                theme: buildLightTheme(),
                locale: const Locale('zh', 'CN'),
                supportedLocales: const [Locale('zh', 'CN'), Locale('en')],
                localizationsDelegates: GlobalMaterialLocalizations.delegates,
                home: const Scaffold(),
              ),
            ),
          );
          final page = bookmark ? TavernBookmarksPage.route(chat) : TavernBranchesPage.route(chat);
          unawaited(nav.currentState!.push(page));
          await tester.pumpAndSettle();
          final container = ProviderScope.containerOf(nav.currentContext!, listen: false);
          await tester.tap(find.byKey(ValueKey('tavern-${bookmark ? 'bookmark' : 'branch'}-${target.nodeId}')));
          await tester.pumpAndSettle();
          if (!bookmark) {
            await tester.tap(find.byKey(const ValueKey('tavern-branch-switch')));
            await tester.pumpAndSettle();
          }
          expect(tavern.started.isCompleted, isTrue);
          final cover = MaterialPageRoute<void>(builder: (_) => const Scaffold(body: Text('other page')));
          unawaited(nav.currentState!.push(cover));
          await tester.pumpAndSettle();
          final haptics = recordHaptics(tester);
          if (fail) {
            tavern.release.completeError(const TavernModelException(TavernFailure.busy, 'backup_capture_in_progress'));
          } else {
            tavern.release.complete();
          }
          await tester.pumpAndSettle();
          expect(cover.isCurrent, isTrue);
          expect(container.read(tavernJumpProvider(chat)), isNull);
          expect(haptics, isEmpty);
          expect(find.text('正在备份…'), findsNothing);
          expect(find.textContaining('没能完成'), findsNothing);
        },
      );
    }
  }
}
