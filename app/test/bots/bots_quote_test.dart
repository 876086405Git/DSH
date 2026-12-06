import 'dart:async';

import 'package:dsh_app/state/bot_draft_quote.dart';
import 'package:dsh_app/state/hosts_state.dart';
import 'package:dsh_app/ui/bots/bot_chat_page.dart';
import 'package:dsh_app/ui/bots/room_chat_page.dart';
import 'package:dsh_app/ui/chat/composer.dart';
import 'package:dsh_app/ui/chat/widgets/quote_chip.dart';
import 'package:dsh_app/ui/theme/app_icons.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../chat/support/harness.dart';
import '../shell/golden_harness.dart' show goldenApp;
import 'support.dart';

const _bot = (host: HostRef.local, botId: 'b2', roomId: null);
const _room = (host: HostRef.local, botId: null, roomId: 'r1');
const _reply = 'alpha bravo charlie';

Future<void> _open(WidgetTester tester, FakeDsBotTransport fake, {bool room = false}) async {
  usePhoneView(tester);
  await tester.pumpWidget(
    goldenApp(
      home: room ? const RoomChatPage(roomId: 'r1') : const BotChatPage(botId: 'b2'),
      brightness: Brightness.light,
      overrides: dsBotOverrides(fake),
    ),
  );
  await tester.pumpAndSettle();
}

Iterable<Map<String, Object?>> _sends(FakeDsBotTransport fake) =>
    fake.calls.where((call) => call.$1 == 'send').map((call) => call.$2);

BotDraftQuote _draft(WidgetTester tester, BotDraftTarget target) =>
    ProviderScope.containerOf(tester.element(find.byType(Composer))).read(botDraftQuoteProvider(target).notifier);

Composer _composer(WidgetTester tester) => tester.widget<Composer>(find.byType(Composer));

void main() {
  setUpAll(loadTestFonts);
  setUp(() => SharedPreferences.setMockInitialValues({}));

  for (final room in [false, true]) {
    testWidgets('${room ? 'group' : 'Bot'} reply quotes only the selected word in place', (tester) async {
      final fake = FakeDsBotTransport(team: sampleTeam(working: false));
      final items = <Object?>[
        {'id': 'reply', 'kind': 'bot', 'botId': 'b2', 'text': _reply, 'time': DateTime.now().millisecondsSinceEpoch},
      ];
      if (room) {
        fake.roomItems = items;
      } else {
        fake.chatItems = items;
      }
      await _open(tester, fake, room: room);

      final paragraph = tester.renderObject<RenderParagraph>(
        find.byWidgetPredicate((widget) => widget is RichText && widget.text.toPlainText() == _reply),
      );
      final word = paragraph.getBoxesForSelection(const TextSelection(baseOffset: 6, extentOffset: 11)).single;
      await tester.longPressAt(paragraph.localToGlobal(word.toRect().center));
      await tester.pumpAndSettle();
      await tester.tap(find.text('引用'));
      await tester.pumpAndSettle();
      expect(tester.widget<QuoteChip>(find.byType(QuoteChip)).quote, 'bravo');

      await tester.enterText(find.byType(TextField), '请解释');
      await tester.pump();
      await tester.tap(find.byIcon(AppIcons.send));
      await tester.pumpAndSettle();
      expect(_sends(fake).single, {'sessionId': room ? 'r1' : 'b2', 'text': '> bravo\n\n请解释'});
      expect(find.byType(QuoteChip), findsNothing);
    }, variant: TargetPlatformVariant.only(TargetPlatform.android));
  }

  testWidgets('two sends before the first reply share neither the quote nor the rollback', (tester) async {
    final first = Completer<Object?>();
    var calls = 0;
    final fake = FakeDsBotTransport(team: sampleTeam(working: false))
      ..handlers['send'] = (_) => calls++ == 0 ? first.future : true;
    await _open(tester, fake);
    _draft(tester, _bot).select('原话');
    final composer = _composer(tester);
    composer.controller.text = '第一条';
    composer.onSend();
    composer.controller.text = '第二条';
    composer.onSend();
    expect(_sends(fake).map((call) => call['text']), ['> 原话\n\n第一条', '第二条']);

    first.completeError(StateError('first send rejected'));
    await tester.pumpAndSettle();
    expect(_composer(tester).controller.text, isEmpty);
    expect(find.byType(QuoteChip), findsNothing);
  });

  testWidgets('rejected group send restores the draft and does not replay quoted mentions', (tester) async {
    final pending = Completer<Object?>();
    final fake = FakeDsBotTransport(team: sampleTeam(working: false))..handlers['send'] = (_) => pending.future;
    await _open(tester, fake, room: true);
    // Exactly 1,200 visible characters; escaping @ must not cut off the tail.
    final padding = '文' * 1192;
    final passage = '@所有人 $padding 原话';
    _draft(tester, _room).select(passage);
    final composer = _composer(tester);
    composer.controller.text = '@Writer 这是什么意思？';
    composer.onSend();
    expect(_sends(fake).single['text'], '> @\u2060所有人 $padding 原话\n\n@Writer 这是什么意思？');
    await tester.pumpAndSettle();
    expect(find.byType(QuoteChip), findsNothing);

    pending.completeError(StateError('send rejected'));
    await tester.pumpAndSettle();
    expect(tester.widget<QuoteChip>(find.byType(QuoteChip)).quote, passage);
    expect(_composer(tester).controller.text, '@Writer 这是什么意思？');
  });

  test('a rejected send cannot replace a quote picked or cleared in the meantime', () {
    final container = ProviderContainer();
    addTearDown(container.dispose);
    final provider = botDraftQuoteProvider(_bot);
    final draft = container.read(provider.notifier);
    draft.select('同一段');
    final first = draft.take();
    draft.select('同一段');
    expect(draft.restore(first), isFalse);
    expect(container.read(provider), '同一段');
    final second = draft.take();
    draft.clear();
    expect(draft.restore(second), isFalse);
    expect(container.read(provider), isNull);
  });

  test('Bot quote drafts are isolated by host and conversation kind', () {
    final container = ProviderContainer();
    addTearDown(container.dispose);
    final local = botDraftQuoteProvider(_bot);
    container.read(local.notifier).select('片段');
    expect(container.read(local), '片段');
    expect(container.read(botDraftQuoteProvider((host: HostRef.local, botId: null, roomId: 'b2'))), isNull);
    expect(container.read(botDraftQuoteProvider((host: const HostRef.ssh('next'), botId: 'b2', roomId: null))), isNull);
  });
}
