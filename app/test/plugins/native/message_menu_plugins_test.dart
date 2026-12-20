// A reply's long-press menu with plugins: one group per plugin under its
// name, after the menu's own; a tap goes to the plugin with the reply's id
// (and its text, only after the one-time 「要读取这条回复」).

import 'dart:io';

import 'package:dsh_app/state/chat_state.dart';
import 'package:dsh_app/state/connection_state.dart';
import 'package:dsh_app/ui/chat/widgets/assistant_message.dart';
import 'package:dsh_app/ui/chat/widgets/user_bubble.dart';
import 'package:dsh_app/ui/common/app_sheet.dart';
import 'package:dsh_app/ui/plugins/native/native_composer_bar.dart';
import 'package:dsh_client/dsh_client.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../../packages/dsh_client/test/support/fake_dsh.dart';
import '../../chat/support/harness.dart';
import '../../chat/support/session_sync_host.dart';
import 'support.dart';

const _reply = AssistantChatItem(id: 'a18', seq: 18, text: '这是**回复**正文。', reasoning: '');
final _user = UserChatItem(seq: 12, time: DateTime(2026, 10, 23, 15, 0), text: 'alpha beta gamma', images: const [], files: const []);

class _MessageIdChatController extends FakeChatController {
  _MessageIdChatController(super.sessionId, super.initial);

  final userIds = <int, String>{};

  @override
  String? userMessageId(UserChatItem item) => userIds[item.seq];
}

Future<FakeComposer> pumpReply(
  WidgetTester tester,
  FakeBridge bridge, {
  bool inChat = true,
  AssistantChatItem item = _reply,
}) async {
  usePhoneView(tester);
  final composer = FakeComposer();
  final body = SingleChildScrollView(
    padding: const EdgeInsets.all(16),
    child: AssistantMessage(item: item, showActions: true),
  );
  // As on the chat screen, the bar above the composer keeps the plugins read.
  final chat = Column(
    children: [
      Expanded(child: body),
      const NativeComposerBar(sessionId: 's1', visible: true),
    ],
  );
  await tester.pumpWidget(
    testApp(
      Scaffold(body: SafeArea(child: inChat ? withComposer(composer, chat) : body)),
      overrides: [
        ...nativeOverrides(bridge),
        chatProvider.overrideWith2(
          (id) => _MessageIdChatController(id, const ChatState(loading: false))..replyIds[item.seq ?? 18] = 'm18',
        ),
      ],
    ),
  );
  await pumpFrames(tester);
  return composer;
}

Future<FakeComposer> pumpUser(
  WidgetTester tester,
  FakeBridge bridge, {
  bool inChat = true,
  UserChatItem? item,
  String? text,
}) async {
  usePhoneView(tester);
  final composer = FakeComposer();
  final bubbleText = text ?? item?.text ?? _user.text;
  final body = SingleChildScrollView(
    padding: const EdgeInsets.all(16),
    child: Align(
      alignment: Alignment.centerRight,
      child: UserBubble(item: item, text: bubbleText),
    ),
  );
  final chat = Column(
    children: [
      Expanded(child: body),
      const NativeComposerBar(sessionId: 's1', visible: true),
    ],
  );
  await tester.pumpWidget(
    testApp(
      Scaffold(body: SafeArea(child: inChat ? withComposer(composer, chat) : body)),
      overrides: [
        ...nativeOverrides(bridge),
        chatProvider.overrideWith2(
          (id) => _MessageIdChatController(id, const ChatState(loading: false))..userIds[12] = 'u12',
        ),
      ],
    ),
  );
  await pumpFrames(tester);
  return composer;
}

Future<void> openMenu(WidgetTester tester, {String target = '正文'}) async {
  await tester.longPress(find.textContaining(target));
  await tester.pumpAndSettle();
  await tester.tap(find.widgetWithText(TextSelectionToolbarTextButton, '更多'));
  await tester.pumpAndSettle();
}

void main() {
  setUpAll(loadTestFonts);
  setUp(() => SharedPreferences.setMockInitialValues({}));

  testWidgets('each plugin is a group under its name, after the menu\'s own cards', (tester) async {
    final bridge = FakeBridge(
      contributions([
        quickPlugin(),
        plugin(
          'reader',
          title: '朗读助手',
          menu: [
            {'id': 'read', 'label': '朗读'},
          ],
        ),
      ]),
    );
    await pumpReply(tester, bridge);
    await openMenu(tester);
    final groups = tester.widgetList<SheetGroup>(find.byType(SheetGroup)).toList();
    expect(groups.map((g) => g.title), [null, '快捷指令', '朗读助手']);
    // The app's own 朗读 and each plugin's.
    expect(find.text('朗读'), findsNWidgets(3));
    expect(find.text('要点'), findsOneWidget);
    // The plugin groups come after 复制.
    expect(tester.getTopLeft(find.text('要点')).dy, greaterThan(tester.getTopLeft(find.text('复制')).dy));
  });

  testWidgets('a tap sends the reply id; the plugin answer runs in the chat', (tester) async {
    final bridge = FakeBridge(contributions([quickPlugin()]))
      ..answer = (_) => DshGoInvokeResult.fromJson({
        'effects': [
          {'type': 'insert', 'text': '要点：一、二、三'},
        ],
      });
    final composer = await pumpReply(tester, bridge);
    await openMenu(tester);
    await tester.tap(find.text('要点'));
    await tester.pumpAndSettle();
    final call = bridge.invocations.single;
    expect((call.pkg, call.id, call.surface), ('dsh-go-example-quick', 'summary', 'message.actions'));
    expect(call.scope, const DshGoScope(sessionId: 's1', messageId: 'm18'));
    expect(call.message, isNull, reason: 'the text only for a plugin that wants it');
    expect(composer.inserted, ['要点：一、二、三']);
  });

  testWidgets('wants: message — asks once, then sends the reply text', (tester) async {
    final bridge = FakeBridge(
      contributions([
        plugin(
          'reader',
          title: '朗读助手',
          wants: ['message'],
          menu: [
            {'id': 'read', 'label': '朗读'},
          ],
        ),
      ]),
    );
    await pumpReply(tester, bridge);
    await openMenu(tester);
    // The plugin's, under its name (after the app's own 朗读).
    await tester.tap(find.text('朗读').last);
    await tester.pumpAndSettle();
    expect(find.text('「朗读助手」要读取这条回复'), findsOneWidget);
    await tester.tap(find.text('允许'));
    await tester.pumpAndSettle();
    expect(bridge.invocations.single.message, '这是**回复**正文。');

    await openMenu(tester);
    // The plugin's, under its name (after the app's own 朗读).
    await tester.tap(find.text('朗读').last);
    await tester.pumpAndSettle();
    expect(find.text('「朗读助手」要读取这条回复'), findsNothing);
    expect(bridge.invocations, hasLength(2));
  });

  testWidgets('outside the chat (no composer lent) or without plugins: the menu is as before', (tester) async {
    await pumpReply(tester, FakeBridge(contributions([quickPlugin()])), inChat: false);
    await openMenu(tester);
    expect(find.text('要点'), findsNothing);
    expect(tester.widgetList<SheetGroup>(find.byType(SheetGroup)).map((g) => g.title), [null]);
  });

  group('UserBubble message.actions', () {
    testWidgets('durable user bubble menu shows plugin groups and sends user message id & text', (tester) async {
      final bridge = FakeBridge(
        contributions([
          plugin(
            'annotator',
            title: '批注助手',
            wants: ['message'],
            menu: [
              {'id': 'note', 'label': '记笔记'},
            ],
          ),
        ]),
      )..answer = (_) => DshGoInvokeResult.fromJson({
        'effects': [
          {'type': 'insert', 'text': '已记录'},
        ],
      });
      final composer = await pumpUser(tester, bridge, item: _user);
      await openMenu(tester, target: 'beta');

      final groups = tester.widgetList<SheetGroup>(find.byType(SheetGroup)).toList();
      expect(groups.map((g) => g.title), [null, '批注助手']);
      await tester.tap(find.text('记笔记'));
      await tester.pumpAndSettle();
      expect(find.text('「批注助手」要读取这条回复'), findsOneWidget);
      await tester.tap(find.text('允许'));
      await tester.pumpAndSettle();

      final call = bridge.invocations.single;
      expect((call.pkg, call.id, call.surface), ('annotator', 'note', 'message.actions'));
      expect(call.scope, const DshGoScope(sessionId: 's1', messageId: 'u12'));
      expect(call.message, 'alpha beta gamma');
      expect(composer.inserted, ['已记录']);
    });

    testWidgets('pending user bubble (item == null) has no plugin menu groups or selection actions', (tester) async {
      final bridge = FakeBridge(
        contributions([
          plugin(
            'annotator',
            title: '批注助手',
            menu: [
              {'id': 'note', 'label': '记笔记'},
            ],
          ),
        ]),
      );
      await pumpUser(tester, bridge, item: null, text: 'alpha beta gamma');
      await tester.longPress(find.textContaining('beta'));
      await tester.pumpAndSettle();
      expect(find.widgetWithText(TextSelectionToolbarTextButton, '记笔记'), findsNothing);

      await tester.tap(find.widgetWithText(TextSelectionToolbarTextButton, '更多'));
      await tester.pumpAndSettle();
      expect(find.text('记笔记'), findsNothing);
      expect(tester.widgetList<SheetGroup>(find.byType(SheetGroup)).map((g) => g.title), [null]);
    });
  });

  group('MessageSelection toolbar message.actions', () {
    testWidgets('assistant selection toolbar shows plugin action and passes selected text as message', (tester) async {
      final bridge = FakeBridge(
        contributions([
          plugin(
            'explainer',
            title: '解释器',
            wants: ['message'],
            menu: [
              {'id': 'explain', 'label': '解释'},
            ],
          ),
        ]),
      )..answer = (_) => DshGoInvokeResult.fromJson({
        'effects': [
          {'type': 'insert', 'text': '解释结果'},
        ],
      });
      const multiWord = AssistantChatItem(id: 'a18', seq: 18, text: 'alpha beta gamma', reasoning: '');
      final composer = await pumpReply(tester, bridge, item: multiWord);

      await tester.longPress(find.textContaining('beta'));
      await tester.pumpAndSettle();
      final button = find.widgetWithText(TextSelectionToolbarTextButton, '解释');
      expect(button, findsOneWidget);

      await tester.tap(button);
      await tester.pumpAndSettle();
      await tester.tap(find.text('允许'));
      await tester.pumpAndSettle();

      final call = bridge.invocations.single;
      expect((call.pkg, call.id, call.surface), ('explainer', 'explain', 'message.actions'));
      expect(call.scope, const DshGoScope(sessionId: 's1', messageId: 'm18'));
      expect(call.message, isNotNull);
      expect(call.message, isNot('alpha beta gamma'), reason: 'only the selected word, not the whole reply');
      expect('alpha beta gamma', contains(call.message!));
      expect(composer.inserted, ['解释结果']);
    });

    testWidgets('user bubble selection toolbar passes selected text with user message id', (tester) async {
      final bridge = FakeBridge(
        contributions([
          plugin(
            'explainer',
            title: '解释器',
            wants: ['message'],
            menu: [
              {'id': 'explain', 'label': '解释'},
            ],
          ),
        ]),
      );
      await pumpUser(tester, bridge, item: _user);

      await tester.longPress(find.textContaining('beta'));
      await tester.pumpAndSettle();
      final button = find.widgetWithText(TextSelectionToolbarTextButton, '解释');
      expect(button, findsOneWidget);

      await tester.tap(button);
      await tester.pumpAndSettle();
      await tester.tap(find.text('允许'));
      await tester.pumpAndSettle();

      final call = bridge.invocations.single;
      expect(call.scope, const DshGoScope(sessionId: 's1', messageId: 'u12'));
      expect(call.message, isNotNull);
      expect(call.message, isNot('alpha beta gamma'));
      expect('alpha beta gamma', contains(call.message!));
    });

    testWidgets('outside chat (no NativeComposerScope): selection toolbar omits plugin items', (tester) async {
      final bridge = FakeBridge(
        contributions([
          plugin(
            'explainer',
            title: '解释器',
            menu: [
              {'id': 'explain', 'label': '解释'},
            ],
          ),
        ]),
      );
      await pumpReply(tester, bridge, inChat: false);
      await tester.longPress(find.textContaining('正文'));
      await tester.pumpAndSettle();
      expect(find.widgetWithText(TextSelectionToolbarTextButton, '解释'), findsNothing);
    });
  });

  test('ChatController.userMessageId resolves UserMessageEvent.message.id', () => HttpOverrides.runWithHttpOverrides(() async {
    final host = await FakeDsh.start();
    final connection = DshConnection(host.baseUri);
    await connection.login(FakeDsh.token);
    final client = DshClient.withCarrier(
      DshHttpCarrier(connection),
      muxOptions: const MuxOptions(readyTimeout: Duration(seconds: 2), retryCaps: [Duration(milliseconds: 20)]),
    );
    addTearDown(() async {
      await client.close();
      await host.close();
    });
    host.handlers['session/projections'] = (_) => {'ok': true, 'value': null};
    host.onOpen = (socket, id, endpoint, _) {
      if (endpoint != 'session/follow') return;
      final snap = syncSnapshot(1);
      snap['cursor'] = 2;
      snap['records'] = [
        syncEvent('turn/start', 0, 1),
        {
          'type': 'event',
          'event': {
            'type': 'user/message',
            'seq': 1,
            'time': 1792700000001,
            'data': {
              'id': 'user-msg-1',
              'role': 'user',
              'content': [
                {'type': 'text', 'text': 'hello'},
              ],
              'source': {'kind': 'user', 'rpcId': 'p1'},
            },
          },
        },
        syncEvent('turn/end', 2, 1),
      ];
      snap['projections'] = {'asOfSeq': 2, 'values': <String, Object?>{}};
      socket.item(id, snap);
    };
    await client.mux.ready();

    final container = ProviderContainer(
      overrides: [
        activeConnectionProvider.overrideWithValue(
          AsyncData<HostConnection?>(HostConnection(client: client, isLocal: true)),
        ),
      ],
    );
    addTearDown(container.dispose);
    container.listen(chatProvider('s1'), (_, _) {});
    await waitSync(
      () => container.read(chatProvider('s1')).items.whereType<UserChatItem>().isNotEmpty,
      'user snapshot',
    );
    final user = container.read(chatProvider('s1')).items.whereType<UserChatItem>().single;
    expect(container.read(chatProvider('s1').notifier).userMessageId(user), 'user-msg-1');
  }, _RealHttp()));
}

class _RealHttp extends HttpOverrides {}
