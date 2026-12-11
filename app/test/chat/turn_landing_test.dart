// 「跳到这一轮」 and a message's time on a tap, on the real chat screen: a turn
// picked in 对话详情's trajectory lands with its prompt just under the header,
// whether it is on screen (a glide), far up the list (a fade across) or not
// loaded yet (older pages first); the page over the chat steps back for it.
// A tap on a message opens one quiet line with its time, one message at a
// time.

import 'package:dsh_app/state/chat_reveal.dart';
import 'package:dsh_app/state/chat_state.dart';
import 'package:dsh_app/state/sessions_state.dart';
import 'package:dsh_app/ui/chat/chat_screen.dart';
import 'package:dsh_app/ui/features/feature_format.dart' show formatWhen;
import 'package:dsh_client/dsh_client.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/harness.dart';

final _today = DateTime.now().copyWith(hour: 9, minute: 5, second: 0, millisecond: 0, microsecond: 0);

UserChatItem _prompt(int turn) =>
    UserChatItem(seq: turn * 2 + 1, time: _today, text: 'Prompt $turn', images: const [], files: const []);

AssistantChatItem _reply(int turn) => AssistantChatItem(
  id: 'a${turn * 2 + 2}',
  seq: turn * 2 + 2,
  time: _today.add(const Duration(minutes: 1)),
  text: 'Answer $turn\n\n${'A long paragraph that takes a few lines to read. ' * 6}',
  reasoning: '',
  model: 'deepseek-v4-pro',
);

List<ChatItem> _turns(int from, int to) => [
  for (var turn = from; turn < to; turn++) ...[_prompt(turn), _reply(turn)],
];

ProviderContainer _container(WidgetTester tester) => ProviderScope.containerOf(tester.element(find.byType(ChatScreen)));

Future<ProviderContainer> _pump(WidgetTester tester, ChatState state, {List<Override> overrides = const []}) async {
  usePhoneView(tester);
  mockClipboard(tester);
  final harness = ChatHarness(session: 's1', states: {'s1': state});
  await tester.pumpWidget(testApp(const ChatScreen(), overrides: [...harness.overrides, ...overrides]));
  await pumpFrames(tester);
  return _container(tester);
}

/// Where [text] starts, from the top of the screen.
double _top(WidgetTester tester, String text) => tester.getTopLeft(find.text(text)).dy;

/// The header's bottom edge: what the list scrolls under.
double _headerBottom(WidgetTester tester) => tester.view.padding.top / tester.view.devicePixelRatio + 56;

/// History before `Prompt 30` is still on the Host until [loadOlder] fetches it.
class _PagedChat extends FakeChatController {
  _PagedChat() : super('p1', ChatState(items: _turns(30, 40), hasMoreHistory: true, loading: false));

  int _oldest = 61;

  @override
  Iterable<SessionLogEvent> get events => [UnknownEvent(_oldest, DateTime.utc(2026), 'fixture', const {})];

  @override
  Future<void> loadOlder() async {
    loadOlderCalls++;
    _oldest = 1;
    emit(ChatState(items: [..._turns(0, 30), ...state.items], loading: false));
  }
}

void main() {
  setUpAll(loadTestFonts);
  setUp(() => SharedPreferences.setMockInitialValues({}));

  group('跳到这一轮', () {
    testWidgets('a turn far up the list lands under the header', (tester) async {
      final container = await _pump(tester, ChatState(items: _turns(0, 30), loading: false));
      expect(find.text('Prompt 29').hitTestable(), findsOneWidget, reason: 'opens at the newest line');

      container.read(chatRevealProvider.notifier).reveal('s1', promptSeq: _prompt(3).seq, toTurn: true);
      await pumpFrames(tester, 10);

      expect(find.text('Prompt 3').hitTestable(), findsOneWidget);
      expect(_top(tester, 'Prompt 3'), inInclusiveRange(_headerBottom(tester), _headerBottom(tester) + 60));
      expect(find.text('Answer 3').hitTestable(), findsOneWidget, reason: 'its turn reads down from there');
      expect(find.text('Prompt 29').hitTestable(), findsNothing);
      final fades = find.ancestor(of: find.text('Prompt 3'), matching: find.byType(FadeTransition));
      for (final fade in tester.widgetList<FadeTransition>(fades)) {
        expect(fade.opacity.value, 1, reason: 'faded back in');
      }
      expect(container.read(chatRevealProvider), isNull, reason: 'taken');
    });

    testWidgets('a turn on screen: the list glides it up', (tester) async {
      await _pump(tester, ChatState(items: _turns(0, 30), loading: false));
      final container = _container(tester);
      // Read back a little: the prompt sits low on the screen, room above it.
      await tester.drag(find.text('Prompt 28'), const Offset(0, 300));
      await pumpFrames(tester);
      expect(find.text('Prompt 28').hitTestable(), findsOneWidget);
      final before = _top(tester, 'Prompt 28');
      expect(before, greaterThan(_headerBottom(tester) + 200));

      container.read(chatRevealProvider.notifier).reveal('s1', promptSeq: _prompt(28).seq, toTurn: true);
      await tester.pump(); // Found; the glide starts after this frame.
      await tester.pump(); // Its first tick is its start: nothing has moved yet.
      await tester.pump(const Duration(milliseconds: 120));
      final midway = _top(tester, 'Prompt 28');
      expect(midway, lessThan(before), reason: 'moving, not a cut');
      await pumpFrames(tester, 8);

      expect(_top(tester, 'Prompt 28'), lessThan(midway));
      expect(_top(tester, 'Prompt 28'), lessThan(_headerBottom(tester) + 60));
      expect(find.text('Prompt 28').hitTestable(), findsOneWidget);
    });

    testWidgets('a turn on screen picked while a far landing fades out: the list comes back', (tester) async {
      final container = await _pump(tester, ChatState(items: _turns(0, 30), loading: false));
      final reveal = container.read(chatRevealProvider.notifier);
      reveal.reveal('s1', promptSeq: _prompt(3).seq, toTurn: true);
      await tester.pump();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 60));
      final fading = find.ancestor(of: find.text('Prompt 28'), matching: find.byType(FadeTransition));
      expect(tester.widgetList<FadeTransition>(fading).map((f) => f.opacity.value), contains(lessThan(1)));

      reveal.reveal('s1', promptSeq: _prompt(28).seq, toTurn: true);
      await pumpFrames(tester, 10);

      expect(find.text('Prompt 28').hitTestable(), findsOneWidget);
      for (final fade in tester.widgetList<FadeTransition>(fading)) {
        expect(fade.opacity.value, 1, reason: 'not left faded out');
      }
    });

    testWidgets('a turn not loaded yet: older pages first, then the landing', (tester) async {
      final chat = _PagedChat();
      final container = await _pump(
        tester,
        ChatState(items: _turns(0, 2), loading: false),
        overrides: [chatProvider('p1').overrideWith(() => chat)],
      );
      container.read(currentSessionProvider.notifier).select('p1');
      await pumpFrames(tester);
      expect(find.text('Prompt 39').hitTestable(), findsOneWidget);

      container.read(chatRevealProvider.notifier).reveal('p1', promptSeq: _prompt(5).seq, toTurn: true);
      await pumpFrames(tester, 12);

      expect(chat.loadOlderCalls, 1);
      expect(find.text('Prompt 5').hitTestable(), findsOneWidget);
      expect(_top(tester, 'Prompt 5'), lessThan(_headerBottom(tester) + 60));
    });
  });

  group('点消息看时间', () {
    testWidgets('a tap opens the line, the next tap folds it; one message at a time', (tester) async {
      await _pump(tester, ChatState(items: _turns(0, 2), loading: false));
      final sent = formatWhen(_prompt(1).time);
      final answered = '${formatWhen(_reply(1).time!)} · V4 Pro';
      expect(find.text(sent), findsNothing, reason: 'hidden while reading');

      await tester.tap(find.text('Prompt 1'));
      await pumpFrames(tester, 4);
      expect(find.text(sent).hitTestable(), findsOneWidget);

      final answer = find.textContaining('Answer 1', findRichText: true).first;
      await tester.tap(answer);
      await pumpFrames(tester, 4);
      expect(find.text(answered).hitTestable(), findsOneWidget);
      expect(find.text(sent), findsNothing, reason: 'the other line folds');

      await tester.tap(answer);
      await pumpFrames(tester, 4);
      expect(find.text(answered), findsNothing);
    });
  });
}
