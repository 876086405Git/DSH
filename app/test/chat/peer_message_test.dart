// Peer & Hive-room incoming message cards inside agent and DSH conversations.
//
// Set DSH_PEER_GALLERY_OUT=<folder> (with DSH_TEST_FONT_DIR=<fonts>) to also
// dump light and dark PNG previews for visual inspection.

import 'dart:io';
import 'dart:ui' as ui;

import 'package:dsh_app/state/agent_backend_state.dart';
import 'package:dsh_app/state/hive_state.dart';
import 'package:dsh_app/state/hosts_state.dart';
import 'package:dsh_app/state/settings_state.dart';
import 'package:dsh_app/ui/chat/agent/agent_mark.dart';
import 'package:dsh_app/ui/chat/agent_chat_list.dart';
import 'package:dsh_app/ui/chat/chat_rows.dart';
import 'package:dsh_app/ui/chat/widgets/peer_message.dart';
import 'package:dsh_app/ui/chat/widgets/user_bubble.dart';
import 'package:dsh_client/dsh_client.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/harness.dart';

final _galleryOut = Platform.environment['DSH_PEER_GALLERY_OUT'];

const _sampleView =
    'room/r1 "登录重构", in /work/dsh.go. You are claude "白茶". '
    'Also here: codex "椴树", agy "龙井", the person. '
    'The names in quotes are what the person calls each of you.\n'
    'Tasks:\n'
    '- t1abc "找出重复提交": done by codex: 连点两次会发两个请求 [all of it: read room/r1/t1abc]\n'
    '- t2def "补登录测试": yours, 2 of 5 steps (next: 测断网)\n'
    '  覆盖慢网连点和断网重试\n'
    '- t3ghi "确认错误文案": agy waits for the person: 报错提示用哪句？\n'
    'New:\n'
    '- codex: 根因已经写进任务结果了 [all of it: read room/r1]\n'
    '- the person: 辛苦大家先看这部分';

const _emptyView =
    'room/r1 "登录重构", in /work/dsh.go. You are claude "白茶". Also here: codex "椴树", the person. '
    'The names in quotes are what the person calls each of you.\n'
    'No tasks yet.';

HiveModel _sampleHive() {
  final log = RoomLog();
  var clock = 0;
  void put(Map<String, Object?> body) {
    final id = '${++clock}.pc.$clock';
    log.know(
      RoomRecord.fromJson({
        'id': id,
        'at': [clock, 'pc'],
        'time': 1700000000000 + clock * 1000,
        ...body,
      }, host: () => 'pc')!,
    );
  }

  put({
    'by': 'you',
    'open': {'title': '登录重构', 'cwd': '/work/dsh.go'},
  });
  put({
    'by': 'you',
    'seat': {'id': 'claude', 'agent': 'claude', 'node': 'pc', 'label': 'Claude Code', 'name': '白茶'},
  });
  put({
    'by': 'you',
    'seat': {'id': 'codex', 'agent': 'codex', 'node': 'pc', 'label': 'Codex', 'name': '椴树'},
  });
  put({
    'by': 'you',
    'seat': {'id': 'agy', 'agent': 'acp:agy', 'node': 'pc', 'label': 'Antigravity', 'name': '龙井'},
  });

  final view = HiveHostView(
    id: 'pc',
    name: '书房电脑',
    agents: const [
      (id: 'claude', label: 'Claude Code'),
      (id: 'codex', label: 'Codex'),
      (id: 'acp:agy', label: 'Antigravity'),
    ],
    sessions: const [
      (
        key: 'claude/s-claude',
        agent: 'claude',
        label: 'Claude Code',
        title: null,
        cwd: '/work/dsh.go',
        busy: true,
        waiting: false,
        room: 'r1',
        seat: 'claude',
        doing: null,
        still: null,
        asks: [],
        mode: null,
        syntheticBypass: false,
      ),
      (
        key: 'codex/s-codex',
        agent: 'codex',
        label: 'Codex',
        title: null,
        cwd: '/work/dsh.go',
        busy: false,
        waiting: false,
        room: 'r1',
        seat: 'codex',
        doing: null,
        still: null,
        asks: [],
        mode: null,
        syntheticBypass: false,
      ),
      (
        key: 'acp:agy/s-agy',
        agent: 'acp:agy',
        label: 'Antigravity',
        title: null,
        cwd: '/work/dsh.go',
        busy: false,
        waiting: false,
        room: 'r1',
        seat: 'agy',
        doing: null,
        still: null,
        asks: [],
        mode: null,
        syntheticBypass: false,
      ),
    ],
    rooms: {'r1': log},
    talk: const [],
  );

  return HiveModel.of([HiveSource(host: const HostRef.computer('pc'), name: '书房电脑', phone: false, view: view)]);
}

class _FixedSettings extends SettingsController {
  @override
  AppSettings build() => const AppSettings(loaded: true, foldCompletedTurns: false);
}

class _IdleAgentChat extends AgentChatController {
  @override
  AgentChatView build() => AgentChatView(backendId: 'claude');
}

UserChatItem _userItem(int seq, String? requestId, String text) => UserChatItem(
  seq: seq,
  time: DateTime.utc(2026, 12, 16, 10, seq),
  text: text,
  images: const [],
  files: const [],
  requestId: requestId,
);

void main() {
  testWidgets('peer ask resolves room member name/icon, strips framing, and folds room news', (tester) async {
    final hive = _sampleHive();
    final delivery = parsePeerDelivery(
      'peer-1-a',
      'a2 from Codex (codex/s-codex), another agent working for the same person:\n\n'
          '查一下 `submit()` 里连点两次会不会发重复请求？\n\n'
          'What you say last in this turn goes back as the answer; begin with its point in one line. '
          'If something is unclear, ask back with send(to: "codex/s-codex").\n\n'
          'Said in room/r1 since you last looked:\n'
          '- agy: 报错文案草稿已就绪 [all of it: read room/r1]',
    )!;

    await tester.pumpWidget(
      testApp(
        Scaffold(
          body: Padding(
            padding: const EdgeInsets.all(16),
            child: PeerMessages(delivery: delivery, items: const [], hive: hive),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    // Member's room name + brand icon shown; protocol boilerplate completely absent.
    expect(find.textContaining('椴树'), findsOneWidget);
    expect(find.textContaining('问'), findsOneWidget);
    expect(find.textContaining('连点两次会不会发重复请求', findRichText: true), findsOneWidget);
    expect(find.textContaining('What you say last', findRichText: true), findsNothing);
    expect(find.textContaining('Said in room/', findRichText: true), findsNothing);
    expect(find.textContaining('[all of it:', findRichText: true), findsNothing);
    expect(find.byWidgetPredicate((w) => w is AgentMark && w.id == 'codex'), findsOneWidget);

    // Room news folds into a quiet toggle beneath the bubble and expands on tap.
    final toggle = find.text('群「登录重构」 · 1 条动态');
    expect(toggle, findsOneWidget);
    await tester.tap(toggle);
    await tester.pumpAndSettle();
    expect(find.textContaining('龙井'), findsOneWidget);
    expect(find.textContaining('报错文案草稿已就绪'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('peer answer quotes earlier ask and handles empty/silent replies cleanly', (tester) async {
    final hive = _sampleHive();
    final items = <ChatItem>[
      const ToolChatItem(
        callId: 'c1',
        name: 'peers_send',
        arguments: '{"to":"codex/s-codex","message":"超时时间设成多少合适？"}',
        status: ToolStatus.succeeded,
        resultParts: [TextPart('a3 is with Codex (codex/s-codex). Call wait if you need the answer now.')],
      ),
    ];
    final delivery = parsePeerDelivery(
      'peer-2-b',
      'Codex (codex/s-codex) answered a3:\n\n15 秒足够。\n\n'
          'DSH (dsh/s1) answered a4:\n\n(it finished without saying anything)\n\n'
          'Antigravity (acp:agy/s-agy) could not answer a5: 超出限额\n\n'
          'Still open: a6 (Codex (codex/s-codex)).',
    )!;

    await tester.pumpWidget(
      testApp(
        Scaffold(
          body: SingleChildScrollView(
            padding: const EdgeInsets.all(16),
            child: PeerMessages(delivery: delivery, items: items, hive: hive),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('超时时间设成多少合适？'), findsOneWidget);
    expect(find.textContaining('15 秒足够。'), findsOneWidget);
    expect(find.text('未输出回复内容'), findsOneWidget);
    expect(find.text('超出限额'), findsOneWidget);
    expect(find.textContaining('Still open:'), findsNothing);
    expect(find.textContaining('it finished without saying anything'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('room opening, directed says, task wakes, and unknown peer fallback render cleanly', (tester) async {
    final hive = _sampleHive();
    final samples = <PeerDelivery>[
      parsePeerDelivery(
        'peer-10',
        'The person opened a room and wants this:\n\n帮我修登录重复提交\n\n'
            'Start on it. Say last how you go about it or what came of it: the point first.\n\n$_emptyView',
      )!,
      parsePeerDelivery(
        'peer-11',
        'The person says to you in room/r1:\n\n看看这张报错截图\n\n'
            'Files that came with it:\n- crash.png (image/png, 42000 bytes): /data/user/0/rooms/r1/f1-crash.png\n'
            'Pictures are also attached as images, if you can see them.\n\n'
            'What you say last goes back to the person.\n\n$_sampleView',
      )!,
      parsePeerDelivery(
        'peer-12',
        'codex says to you in room/r1:\n\n我改完提交锁了，帮我复核一下？\n\n'
            'If it needs an answer, reply in room/r1 or send to room/r1/codex; otherwise say only PASS.\n\n$_emptyView',
      )!,
      parsePeerDelivery(
        'peer-13',
        'You asked the person about t3ghi "确认错误文案": 报错提示用哪句？\n'
            'The answer: 用「连接已断开，请重试」\n\nGo on with it.\n\n$_emptyView',
      )!,
      parsePeerDelivery(
        'peer-14',
        'The person did not allow what you wanted to do. Find another way, or ask them (work with ask). '
            'You still have t2def "补登录测试" in room/r1. Go on with it and finish it (work with done), or give it back (work with drop).\n\n$_sampleView',
      )!,
      parsePeerDelivery(
        'peer-15',
        'Every task in room/r1 is done. Check that the whole holds together, put right what does not, '
            'and say last what came of it: the point in one short sentence.\n\n$_sampleView',
      )!,
      parsePeerDelivery('peer-16', '未知扩展事件正文需要完整保留。')!,
    ];

    // Verify at narrow 320px width to catch any header/chip overflow.
    tester.view.physicalSize = const Size(640, 1800);
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      testApp(
        Scaffold(
          body: ListView(
            padding: const EdgeInsets.all(16),
            children: [for (final d in samples) PeerMessages(delivery: d, items: const [], hive: hive)],
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.textContaining('帮我修登录重复提交'), findsOneWidget);
    expect(find.textContaining('看看这张报错截图'), findsOneWidget);
    expect(find.text('crash.png'), findsOneWidget);
    expect(find.textContaining('/data/user/0'), findsNothing);
    expect(find.textContaining('我改完提交锁了，帮我复核一下？'), findsOneWidget);
    expect(find.textContaining('用「连接已断开，请重试」'), findsOneWidget);
    expect(find.text('上次操作未获允许，可换个方式或向你确认'), findsOneWidget);
    expect(find.textContaining('所有任务已完成'), findsOneWidget);
    expect(find.textContaining('未知扩展事件正文需要完整保留。'), findsOneWidget);
    // No raw host boilerplate anywhere.
    expect(find.textContaining('Start on it.'), findsNothing);
    expect(find.textContaining('No tasks yet.'), findsNothing);
    expect(find.textContaining('say only PASS'), findsNothing);
    expect(find.textContaining('Go on with it.'), findsNothing);
    expect(find.textContaining('Check that the whole holds together'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('AgentChatList renders PeerMessages for live & resumed envelopes and UserBubble for human prompts', (
    tester,
  ) async {
    final hive = _sampleHive();
    final items = <ChatItem>[
      _userItem(
        1,
        'uuid-resumed-from-disk',
        'The person opened a room and wants this:\n\n修复重复登录问题\n\n'
            'Start on it. Say last how you go about it.\n\n$_emptyView',
      ),
      const AssistantChatItem(id: 'a1', seq: 2, text: '我先查提交状态机。', reasoning: ''),
      _userItem(3, 'human-1', '顺便把单测补上'),
      _userItem(
        4,
        'peer-2-xyz',
        'a1 from Codex (codex/s-codex), another agent working for the same person:\n\n'
            '登录锁补丁已提交，帮我看看边界条件。\n\n'
            'What you say last in this turn goes back as the answer; begin with its point in one line. '
            'If something is unclear, ask back with send(to: "codex/s-codex").',
      ),
    ];

    await tester.pumpWidget(
      testApp(
        Scaffold(
          body: AgentChatList(items: items, turns: const [], running: false, scrollable: false),
        ),
        overrides: [
          settingsProvider.overrideWith(_FixedSettings.new),
          agentChatProvider.overrideWith(_IdleAgentChat.new),
          hiveNearProvider.overrideWithValue(hive),
        ],
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byType(PeerMessages), findsNWidgets(2));
    expect(find.byType(UserBubble), findsOneWidget);
    expect(find.textContaining('椴树'), findsOneWidget);
    expect(find.textContaining('修复重复登录问题'), findsOneWidget);
    expect(find.textContaining('顺便把单测补上'), findsOneWidget);
    expect(find.textContaining('登录锁补丁已提交，帮我看看边界条件。'), findsOneWidget);
    expect(find.textContaining('What you say last'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('PeerTalk resolves member names and cleans leaked semicolon trailers from wait results', (tester) async {
    final hive = _sampleHive();
    final row = PeerTalkRow([
      const ToolChatItem(
        callId: 't1',
        name: 'peers_send',
        arguments: '{"to":"room/r1/codex","message":"帮我复核 submit() 锁"}',
        status: ToolStatus.succeeded,
        resultParts: [TextPart('a1 is with Codex (room/r1/codex). Call wait if you need the answer now.')],
      ),
      const ToolChatItem(
        callId: 't2',
        name: 'peers_wait',
        arguments: '{}',
        status: ToolStatus.succeeded,
        resultParts: [
          TextPart(
            'While you wait, you are asked:\n\n'
            'a2 from Antigravity (room/r1/agy@pc), another agent working for the same person:\n\n'
            '错误文案用哪版？\n\n'
            'What you say last in this turn goes back as the answer; begin with its point in one line.\n\n'
            'Said in room/r1 since you last looked:\n- codex: 正在看',
          ),
        ],
      ),
    ], live: true);

    await tester.pumpWidget(
      testApp(
        Scaffold(
          body: Padding(
            padding: const EdgeInsets.all(16),
            child: PeerTalk(row: row, self: 'claude', hive: hive),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.textContaining('椴树'), findsWidgets);
    expect(find.textContaining('龙井'), findsWidgets);
    expect(find.textContaining('错误文案用哪版？'), findsOneWidget);
    expect(find.textContaining('What you say last'), findsNothing);
    expect(find.textContaining('Said in room/'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  group('peer gallery', skip: _galleryOut == null ? 'set DSH_PEER_GALLERY_OUT=<folder> to render PNGs' : false, () {
    setUpAll(() async {
      await loadTestFonts();
      Directory(_galleryOut!).createSync(recursive: true);
    });

    for (final brightness in Brightness.values) {
      Future<void> dump(
        WidgetTester tester,
        String name,
        Widget body, {
        Future<void> Function(WidgetTester tester)? act,
      }) async {
        usePhoneView(tester);
        final key = GlobalKey();
        final hive = _sampleHive();
        await tester.pumpWidget(
          RepaintBoundary(
            key: key,
            child: testApp(
              Scaffold(
                appBar: AppBar(title: const Text('白茶 · Claude')),
                body: body,
              ),
              brightness: brightness,
              overrides: [
                settingsProvider.overrideWith(_FixedSettings.new),
                agentChatProvider.overrideWith(_IdleAgentChat.new),
                hiveNearProvider.overrideWithValue(hive),
              ],
            ),
          ),
        );
        await pumpFrames(tester, 12);
        await tester.runAsync(() async {
          for (final element in find.byType(Image).evaluate().toList()) {
            await precacheImage((element.widget as Image).image, element);
          }
        });
        await pumpFrames(tester, 18);
        await act?.call(tester);
        final boundary = key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
        await tester.runAsync(() async {
          final image = await boundary.toImage(pixelRatio: 2);
          final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
          image.dispose();
          await File('$_galleryOut/$name-${brightness.name}.png')
              .writeAsBytes(bytes!.buffer.asUint8List(), flush: true);
        });
        expect(tester.takeException(), isNull);
      }

      testWidgets('agent conversation peer & room cards (${brightness.name})', (tester) async {
        final items = <ChatItem>[
          _userItem(
            1,
            'peer-1-open',
            'The person opened a room and wants this:\n\n'
                '帮我排查登录按钮连点两次导致登录态失效的问题，顺便补上单测。\n\n'
                'Start on it. If it splits into parts that touch different files, put them on the list (work with add) '
                'and take one; codex will be woken for the rest. Say last how you go about it or what came of it.\n\n$_emptyView',
          ),
          const AssistantChatItem(id: 'a1', seq: 2, text: '我拆成两件事：椴树查重复提交根因，我这边补齐状态机和单测。', reasoning: ''),
          _userItem(
            3,
            'peer-2-ask',
            'a2 from Codex (codex/s-codex), another agent working for the same person:\n\n'
                '根因找到了：`submit()` 等待返回期间没有上锁，慢网下连点两次会发出两个请求，第二个把第一个 token 顶掉了。\n\n'
                'What you say last in this turn goes back as the answer; begin with its point in one line. '
                'If something is unclear, ask back with send(to: "codex/s-codex").\n\n'
                'Said in room/r1 since you last looked:\n'
                '- agy: 错误提示文案建议改成「连接已断开，请重试」 [all of it: read room/r1]',
          ),
          _userItem(
            4,
            'peer-3-say',
            'The person says to you in room/r1:\n\n'
                '看看这张慢网复现截图，确认修完后不再出现双请求。\n\n'
                'Files that came with it:\n'
                '- login_retry.png (image/png, 48200 bytes): /data/user/0/app/rooms/r1/f1-login_retry.png\n'
                'Pictures are also attached as images, if you can see them.\n\n'
                'What you say last goes back to the person.\n\n$_sampleView',
          ),
        ];

        await dump(
          tester,
          'peer-cards-chat',
          AgentChatList(
            items: items,
            turns: const [],
            running: false,
            scrollable: false,
            topPadding: 12,
            bottomPadding: 20,
          ),
        );
      });

      testWidgets('room context expanded & task/review cards (${brightness.name})', (tester) async {
        final hive = _sampleHive();
        final deliveries = [
          parsePeerDelivery(
            'peer-4-peer',
            'codex says to you in room/r1:\n\n'
                '提交锁改好了，跑了 14 个用例全过，帮我看看边界条件？\n\n'
                'If it needs an answer, reply in room/r1 or send to room/r1/codex; otherwise say only PASS.\n\n$_sampleView',
          )!,
          parsePeerDelivery(
            'peer-5-answer',
            'You asked the person about t3ghi "确认错误文案": 报错提示用哪句？\n'
                'The answer: 就用「连接已断开，请重试」，简短清楚。\n\nGo on with it.\n\n$_emptyView',
          )!,
          parsePeerDelivery(
            'peer-6-offer',
            'room/r1 has work nobody is doing: t4jkl "补齐登录并发回归测试". '
                'Take it (work with take: "t4jkl") and do it, or end your turn and it goes to another.\n\n$_emptyView',
          )!,
          parsePeerDelivery(
            'peer-7-review',
            'Every task in room/r1 is done. Check that the whole holds together, put right what does not, '
                'and say last what came of it: the point in one short sentence.\n\n$_emptyView',
          )!,
        ];

        await dump(
          tester,
          'peer-cards-expanded',
          ListView(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
            children: [
              for (final d in deliveries) ...[
                PeerMessages(delivery: d, items: const [], hive: hive),
                const SizedBox(height: 6),
              ],
            ],
          ),
          act: (tester) async {
            await tester.tap(find.text('3 项任务 · 2 条动态'));
            await pumpFrames(tester, 20);
          },
        );
      });
    }
  });
}
