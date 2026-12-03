import 'dart:io';

import 'package:dsh_app/companion/companion_local.dart';
import 'package:dsh_app/companion/companion_memory.dart';
import 'package:dsh_app/companion/companion_widget.dart';
import 'package:dsh_app/l10n/gen/app_localizations.dart';
import 'package:dsh_app/ui/companion/companion_memory_page.dart';
import 'package:dsh_app/ui/theme/app_theme.dart';
import 'package:dsh_client/dsh_client.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqlite3/sqlite3.dart';

void main() {
  testWidgets('editing an automatic long memory preserves the full draft until it is shortened', (tester) async {
    const channel = MethodChannel('test/companion_memory_editor_widget');
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(channel, (_) async => true);
    final widget = CompanionWidget(channel);
    const now = 1800000000000;
    final store = CompanionMemoryStore(sqlite3.openInMemory(), nowMilliseconds: () => now);
    final memory = CompanionMemoryOwner(store, CompanionLocal.at(Directory.systemTemp), nowMilliseconds: () => now);
    try {
      final original = '${List.filled(48, '我们一起看完这段剧情。').join()}TAIL-MUST-REMAIN';
      final source = store.submitMessage(
        id: 'long-memory-source',
        sessionId: store.lightSessionId,
        text: original,
        saidAtUtc: now,
        offsetMinutes: 0,
      );
      final turn = store.beginAgentTurn(
        messageId: source['id']! as String,
        expectedSourceRev: source['source_rev']! as int,
        shownCardRevisions: const {},
      )['id']! as String;
      final created = store.applyAgentMemoryTool(
        turnId: turn,
        callId: 'remember-long-card',
        toolName: 'remember',
        input: {'text': original, 'keywords': ['剧情']},
      );
      expect(created.applied, isTrue);
      store.closeAgentTurn(turn);
      MemoryRow card() => store.memoryPageCards(characterId: null).singleWhere((row) => row['id'] == created.targetId);
      final revision = card()['row_rev']! as int;
      expect(original.runes.length, greaterThan(512));
      expect(card()['text'], original);

      await tester.pumpWidget(
        ProviderScope(
          overrides: [companionWidgetProvider.overrideWithValue(widget)],
          child: MaterialApp(
            theme: buildDarkTheme().copyWith(platform: TargetPlatform.android),
            localizationsDelegates: L10n.localizationsDelegates,
            supportedLocales: L10n.supportedLocales,
            locale: const Locale('zh'),
            home: CompanionMemoryPage(memory: memory),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text(original));
      await tester.pumpAndSettle();
      final field = find.byType(TextFormField);
      String draft() => tester.widget<EditableText>(find.byType(EditableText)).controller.text;
      expect(draft(), original);

      // The keyboard submits the complete edit; the actual field applies its formatters.
      final edited = '改${original.substring(1)}';
      await tester.enterText(field, edited);
      await tester.pump();
      expect(draft(), edited);

      await tester.tap(find.widgetWithText(FilledButton, '保存'));
      await tester.pumpAndSettle();
      expect(find.byType(AlertDialog), findsOneWidget);
      expect(tester.widget<TextField>(find.byType(TextField)).decoration?.errorText, isNotEmpty);
      expect(draft(), edited);
      expect(card()['text'], original);
      expect(card()['row_rev'], revision);

      const shortened = '我们一起看完的这段剧情已经改正。';
      await tester.enterText(field, shortened);
      await tester.tap(find.widgetWithText(FilledButton, '保存'));
      await tester.pumpAndSettle();
      expect(find.byType(AlertDialog), findsNothing);
      expect(card()['text'], shortened);
      expect(card()['row_rev'], revision + 1);
    } finally {
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
      await memory.clearWidget(widget);
      memory.dispose();
      messenger.setMockMethodCallHandler(channel, null);
    }
  });
}
