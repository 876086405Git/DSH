import 'package:dsh_app/companion/companion_light.dart';
import 'package:dsh_app/companion/companion_reply.dart';
import 'package:dsh_app/l10n/gen/app_localizations.dart';
import 'package:dsh_app/state/app_notes.dart';
import 'package:dsh_app/state/artifacts.dart';
import 'package:dsh_app/ui/companion/companion_chrome.dart';
import 'package:dsh_app/ui/chat/tool_view.dart';
import 'package:dsh_app/ui/companion/companion_log.dart';
import 'package:dsh_app/ui/theme/app_theme.dart';
import 'package:dsh_client/dsh_client.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final aside = companionAside(now: DateTime(2026, 11, 8, 13, 20), notes: const ['对方刚才摸了摸你的头'])!;

  test('a light conversation: her words without marks, theirs without the aside', () {
    final log = companionLogFromLight([
      CompanionLine.user('$aside\n摸摸'),
      const CompanionLine.her('[表情:害羞][动作:低头]别、别摸啦……'),
      const CompanionLine.her('[表情:开心]'),
      CompanionLine.user(aside),
    ]);
    expect(log, const [CompanionLogEntry.you('摸摸'), CompanionLogEntry.her('别、别摸啦……')]);
  });

  test('a full-mode session: what she did on the host sits between the lines', () {
    final log = companionLogFromChat([
      UserChatItem(seq: 1, time: DateTime(2026, 11, 8), text: '$aside\n看看今天的日程', images: const [], files: const []),
      const AssistantChatItem(id: 'a1', text: '[动作:点头]我看一下。', reasoning: ''),
      const ToolChatItem(
        callId: 'c1',
        name: 'bash',
        arguments: '{"command":"cat today.md"}',
        status: ToolStatus.succeeded,
      ),
      const AssistantChatItem(id: 'a2', text: '下午三点有个会。', reasoning: ''),
    ]);
    expect(log.map((e) => e.speaker), [
      CompanionLogSpeaker.you,
      CompanionLogSpeaker.her,
      CompanionLogSpeaker.narration,
      CompanionLogSpeaker.her,
    ]);
    expect(log[0].text, '看看今天的日程');
    expect(log[1].text, '我看一下。');
    expect(log[2].text, contains('cat today.md'));
    expect(log[2].code, isTrue);
  });

  test('her persona, sent inline to a host without her preset, is not a line of theirs', () {
    final log = companionLogFromChat([
      UserChatItem(
        seq: 1,
        time: DateTime(2026, 11, 14),
        text: '${appNote('（从现在起请扮演下面的角色，直接开始，不要复述这段设定。）\n你是小鲸。')}\n你好呀',
        images: const [],
        files: const [],
      ),
    ]);
    expect(log, const [CompanionLogEntry.you('你好呀')]);
  });

  for (final fromPhone in [false, true]) {
    test('restored screen speech without visible words leaves no log entry (phone=$fromPhone)', () {
      final at = DateTime.utc(2026, 11, 21, 10);
      const id = 'screen:host:00000000-0000-4000-8000-000000000003';
      const ghost = '\u2060\u200d\u{e0100}';
      const visible = '👩‍🚀与葛\u{e0100}';
      final transcript = ChatTranscript();
      if (!fromPhone) {
        transcript.apply(SessionLogEvent.fromJson({
          'seq': 1, 'time': at.millisecondsSinceEpoch, 'type': 'assistant/message',
          'data': {
            'turn': 1, 'step': 1, 'saidAtUtc': at.millisecondsSinceEpoch,
            'message': {
              'id': id, 'role': 'assistant', 'source': {'kind': 'model'},
              'content': [{'type': 'text', 'text': ghost}],
            },
          },
        }));
      }
      final entries = companionLogFromChat(transcript.items, phoneScreenLines: [
        if (fromPhone) (id: id, at: at, text: ghost),
        (id: 'screen::00000000-0000-4000-8000-000000000004', at: at, text: visible),
      ]);
      expect(entries.map((entry) => entry.text), [visible]);
      expect(entries.single.screen, isTrue);
    });
  }

  test('phone screen corrections show only the words left after stage directions', () {
    final at = DateTime.utc(2026, 12, 1);
    final log = companionLogFromChat(const [], phoneScreenLines: [
      (id: 'screen:host:unspoken', at: at, text: '[emotion:calm]\u2060'),
      (id: 'screen:host:spoken', at: at, text: '[emotion:calm]水鸟。'),
    ]);
    expect(log.map((entry) => entry.text), ['水鸟。']);
    expect(log.single.screen, isTrue);
  });

  test('archived phone corrections retain their line breaks and indentation', () {
    final at = DateTime.utc(2026, 12, 1);
    const words = '    第一行\n  第二行  ';
    final log = companionLogFromChat(const [], phoneScreenLines: [
      (id: 'screen:host:plain', at: at, text: words),
      (id: 'screen:host:corrected', at: at, text: '    第一行[action:nod]\n  第二行  '),
    ]);
    expect(log.map((entry) => entry.text), [words, words]);
  });

  test('saved stage directions cannot become fresh words when phone history is reopened', () {
    final at = DateTime.utc(2026, 12, 1);
    const mark = '[emo[action:nod]tion:calm]';
    const words = '    水鸟\n  飞过。  ';
    final log = companionLogFromChat(const [], phoneScreenLines: [
      (id: 'screen:host:silent', at: at, text: mark),
      (id: 'screen:host:action', at: at, text: '[action:\u0000]'),
      (id: 'screen:host:spacing', at: at, text: 'A[action:nod]\u0000  B'),
      (id: 'screen:host:said', at: at, text: '    水\u0000鸟$mark\n  飞过。  '),
    ]);
    expect(log.map((entry) => entry.text), ['A  B', words]);
    final restored = companionLogFromChat(const [], phoneScreenLines: [
      (id: 'screen:host:said', at: at, text: log.last.text),
    ]);
    expect(restored.single.text, words);
  });

  test('phone-only screen history survives and canonical IDs remove only its host copy', () {
    final at = DateTime.utc(2026, 12, 1, 12);
    final log = companionLogFromChat(
      [
        UserChatItem(seq: 10, time: at, text: '刚才那句呢', images: const [], files: const []),
        AssistantChatItem(
          id: 'a15', seq: 15, time: at.add(const Duration(minutes: 1)),
          text: '这集很有意思。', reasoning: '', screenLine: true,
        ),
      ],
      phoneScreenLines: [
        (id: 'screen:host:old', at: at.subtract(const Duration(minutes: 1)), text: '手机上还留着这句。'),
        (id: 'screen:host:shared', at: at.add(const Duration(minutes: 1)), text: '这集很有意思。'),
        (id: 'screen::later', at: at.add(const Duration(minutes: 2)), text: '这集很有意思。'),
      ],
      // The canonical message ID is deliberately different from display ID a15.
      hostScreenLineIds: const {'screen:host:shared'},
    );
    expect(log.map((entry) => entry.text), ['手机上还留着这句。', '刚才那句呢', '这集很有意思。', '这集很有意思。']);
    expect(log.map((entry) => entry.screen), [true, false, true, true]);
    expect(log.map((entry) => entry.messageId), [null, null, 'a15', null]);
  });

  test('phone screen lines wait for older host history and deduplicate when that page arrives', () {
    final at = DateTime.utc(2026, 12, 1, 12);
    final later = UserChatItem(seq: 20, time: at, text: '后来呢', images: const [], files: const []);
    final phone = [(id: 'screen:host:older', at: at.subtract(const Duration(minutes: 1)), text: '一起看过这段。')];
    expect(
      companionLogFromChat([later], phoneScreenLines: phone, olderToCome: true).map((entry) => entry.text),
      ['后来呢'],
    );
    final earlier = UserChatItem(
      seq: 1, time: at.subtract(const Duration(minutes: 2)), text: '开始吧', images: const [], files: const [],
    );
    expect(
      companionLogFromChat([earlier, later], phoneScreenLines: phone).map((entry) => entry.text),
      ['开始吧', '一起看过这段。', '后来呢'],
    );
    final host = AssistantChatItem(
      id: 'a5', seq: 5, time: phone.single.at, text: phone.single.text, reasoning: '', screenLine: true,
    );
    final after = companionLogFromChat(
      [earlier, host, later], phoneScreenLines: phone, hostScreenLineIds: const {'screen:host:older'},
    );
    expect(after.map((entry) => entry.text), ['开始吧', '一起看过这段。', '后来呢']);
    expect(after[1].messageId, 'a5');
  });

  test('dated host screen lines merge by speaking time within the loaded history', () {
    final at = DateTime.utc(2026, 12, 1, 12);
    final items = [
      UserChatItem(seq: 20, time: at, text: '后来这句话。', images: const [], files: const []),
      AssistantChatItem(
        id: 'a25', seq: 25, time: at.subtract(const Duration(minutes: 2)),
        text: '较早说出，稍后才追加。', reasoning: '', screenLine: true,
      ),
    ];
    final phone = [
      (id: 'screen:host:older', at: at.subtract(const Duration(minutes: 3)), text: '还在更早一页。'),
      (id: 'screen:host:between', at: at.subtract(const Duration(minutes: 1)), text: '已在加载时间范围里。'),
    ];
    final log = companionLogFromChat(items, phoneScreenLines: phone, olderToCome: true);
    expect(log.map((entry) => entry.text), ['较早说出，稍后才追加。', '已在加载时间范围里。', '后来这句话。']);
    expect(log.first.messageId, 'a25', reason: 'dated screen lines use speaking time; ordinary host items keep journal order');
    expect(companionLogFromChat(items, phoneScreenLines: phone).map((entry) => entry.text),
        ['还在更早一页。', '较早说出，稍后才追加。', '已在加载时间范围里。', '后来这句话。']);
  });

  test('a late canonical host receipt keeps the phone screen line before the newer conversation', () {
    final at = DateTime.utc(2026, 12, 1, 10);
    const id = 'screen:host:00000000-0000-4000-8000-000000000001';
    const text = '刚才这段真有意思。';
    final phone = [(id: id, at: at, text: text)];
    final transcript = ChatTranscript();
    transcript.apply(SessionLogEvent.fromJson({
      'seq': 10,
      'time': at.add(const Duration(minutes: 1)).millisecondsSinceEpoch,
      'type': 'user/message',
      'data': {
        'id': 'user-newer', 'role': 'user', 'source': {'kind': 'user'},
        'content': [{'type': 'text', 'text': '你说刚才哪一段？'}],
      },
    }));
    transcript.apply(SessionLogEvent.fromJson({
      'seq': 12,
      'time': at.add(const Duration(minutes: 2)).millisecondsSinceEpoch,
      'type': 'assistant/message',
      'data': {
        'turn': 1, 'step': 1,
        'message': {
          'id': 'reply-newer', 'role': 'assistant',
          'content': [{'type': 'text', 'text': '就是刚才那段呀。'}],
          'source': {'kind': 'model', 'provider': 'test', 'model': 'test'},
        },
      },
    }));
    final before = companionLogFromChat(transcript.items, phoneScreenLines: phone);
    expect(before.map((entry) => entry.text), [text, '你说刚才哪一段？', '就是刚才那段呀。']);
    expect(before.first.messageId, isNull);

    // The normal transcript keeps the late durable event at its append seq.
    final receipt = SessionLogEvent.fromJson({
      'seq': 13,
      'time': at.add(const Duration(minutes: 3)).millisecondsSinceEpoch,
      'type': 'assistant/message',
      'data': {
        'turn': 1, 'step': 2, 'saidAtUtc': at.millisecondsSinceEpoch,
        'message': {
          'id': id, 'role': 'assistant',
          'content': [{'type': 'text', 'text': text}],
          'source': {'kind': 'model', 'provider': 'test', 'model': 'test'},
        },
      },
    }) as AssistantMessageEvent;
    transcript.apply(receipt);
    transcript.apply(receipt);
    expect(transcript.items.whereType<AssistantChatItem>().map((item) => item.id), ['a12', 'a13']);
    final after = companionLogFromChat(
      transcript.items, phoneScreenLines: phone, hostScreenLineIds: {receipt.message.id},
    );
    // The SDK uses local DateTimes; compare instants with the phone's UTC time.
    expect(after.map((entry) => (entry.text, entry.at?.millisecondsSinceEpoch, entry.screen)),
        before.map((entry) => (entry.text, entry.at?.millisecondsSinceEpoch, entry.screen)));
    expect(after.first.messageId, 'a13');
    expect(after.where((entry) => entry.text == text), hasLength(1));
  });

  test('screen replay preserves ordinary journal order, unknown-time lines and turn files', () {
    final at = DateTime.utc(2026, 12, 1, 10);
    final group = TurnArtifacts(
      turn: 1, endSeq: 8,
      files: const [Artifact(path: '/w/kept.md', origin: ArtifactOrigin.delivered, turn: 1)],
    );
    final log = companionLogFromChat(
      [
        UserChatItem(seq: 1, time: at.add(const Duration(minutes: 2)), text: '先保存的问题。', images: const [], files: const []),
        AssistantChatItem(
          id: 'a2', seq: 2, time: at.add(const Duration(minutes: 1)),
          text: '时钟回拨后的回复。', reasoning: '',
        ),
        const ToolChatItem(callId: 'read', seq: 3, name: 'bash', arguments: '{"command":"cat kept.md"}', status: ToolStatus.succeeded),
        const AssistantChatItem(id: 'a4', seq: 4, text: '没有时间的看屏话。', reasoning: '', screenLine: true),
        AssistantChatItem(id: 'a7', seq: 7, time: at.add(const Duration(minutes: 3)), text: '工具完成。', reasoning: ''),
        AssistantChatItem(id: 'a10', seq: 10, time: at, text: '更早说的看屏话。', reasoning: '', screenLine: true),
        UserChatItem(seq: 11, time: at.add(const Duration(minutes: 4)), text: '继续。', images: const [], files: const []),
      ],
      artifacts: [group],
    );
    expect(log.map((entry) => entry.text), [
      '更早说的看屏话。', '先保存的问题。', '时钟回拨后的回复。', contains('cat kept.md'),
      '没有时间的看屏话。', '工具完成。', 'kept.md', '继续。',
    ]);
    expect(log.map((entry) => entry.messageId), ['a10', null, 'a2', null, 'a4', 'a7', null, null]);
    expect(log[4].at, isNull);
    expect(log[4].screen, isTrue);
    expect(log[6].files, same(group));
    expect(log[2].at!.isBefore(log[1].at!), isTrue, reason: 'ordinary clock rollback does not reorder the journal');
  });

  test('equal-time screen lines keep each source order with host ties before phone ties', () {
    final at = DateTime.utc(2026, 12, 1, 10);
    final log = companionLogFromChat(
      [
        UserChatItem(seq: 1, time: at, text: '同一时刻的问题。', images: const [], files: const []),
        const ToolChatItem(callId: 'read', seq: 2, name: 'bash', arguments: '{"command":"cat ties.md"}', status: ToolStatus.succeeded),
        AssistantChatItem(id: 'a3', seq: 3, time: at.add(const Duration(seconds: 1)), text: '稍后的回复。', reasoning: ''),
        AssistantChatItem(id: 'a5', seq: 5, time: at, text: '主机第一句。', reasoning: '', screenLine: true),
        AssistantChatItem(id: 'a6', seq: 6, time: at, text: '主机第二句。', reasoning: '', screenLine: true),
      ],
      phoneScreenLines: [
        (id: 'screen:host:z', at: at, text: '手机第一句。'),
        (id: 'screen:host:shared', at: at, text: '主机第二句。'),
        (id: 'screen:host:a', at: at, text: '主机第一句。'),
      ],
      hostScreenLineIds: const {'screen:host:shared'},
    );
    expect(log.map((entry) => entry.text), [
      '同一时刻的问题。', contains('cat ties.md'), '主机第一句。', '主机第二句。',
      '手机第一句。', '主机第一句。', '稍后的回复。',
    ]);
    expect(log.where((entry) => entry.screen).map((entry) => entry.messageId), ['a5', 'a6', null, null]);
  });

  test('phone asides wait when older history has no loaded timestamp yet', () {
    final at = DateTime.utc(2026, 12, 1, 12);
    const untimed = AssistantChatItem(id: 'stream', text: '还在生成。', reasoning: '');
    final phone = [
      (id: 'screen:host:before', at: at.subtract(const Duration(minutes: 1)), text: '更早说的。'),
      (id: 'screen:host:after', at: at.add(const Duration(minutes: 1)), text: '稍后说的。'),
    ];
    for (final items in [<ChatItem>[], <ChatItem>[untimed]]) {
      expect(companionLogFromChat(items, phoneScreenLines: phone, olderToCome: true).where((entry) => entry.screen), isEmpty);
      expect(companionLogFromChat(items, phoneScreenLines: phone).where((entry) => entry.screen).map((entry) => entry.text),
          ['更早说的。', '稍后说的。']);
    }
    final dated = UserChatItem(seq: 20, time: at, text: '加载到这里了。', images: const [], files: const []);
    expect(companionLogFromChat([dated, untimed], phoneScreenLines: phone, olderToCome: true)
        .where((entry) => entry.screen).map((entry) => entry.text), ['稍后说的。']);
    expect(companionLogFromChat([dated, untimed], phoneScreenLines: phone)
        .where((entry) => entry.screen).map((entry) => entry.text), ['更早说的。', '稍后说的。']);
  });

  test('an empty host log still shows unbound phone screen lines in original time order', () {
    final at = DateTime.utc(2026, 12, 1, 12);
    final log = companionLogFromChat(
      const [],
      phoneScreenLines: [
        (id: 'screen::two', at: at.add(const Duration(seconds: 20)), text: '后来这句。'),
        (id: 'screen::one', at: at, text: '最初这句。'),
      ],
    );
    expect(log.map((entry) => entry.text), ['最初这句。', '后来这句。']);
    expect(log.map((entry) => entry.at), [at, at.add(const Duration(seconds: 20))]);
    expect(log.every((entry) => entry.screen && entry.messageId == null), isTrue);
  });

  testWidgets('the log: names where the speaker changes, closed by its button', (tester) async {
    var closed = 0;
    await tester.pumpWidget(
      MaterialApp(
        theme: buildDarkTheme(),
        localizationsDelegates: L10n.localizationsDelegates,
        supportedLocales: L10n.supportedLocales,
        locale: const Locale('zh'),
        home: Scaffold(
          body: CompanionLog(
            entries: const [CompanionLogEntry.you('在吗'), CompanionLogEntry.her('在呀。'), CompanionLogEntry.her('怎么啦？')],
            name: '小鲸',
            onClose: () => closed++,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('聊天记录'), findsOneWidget);
    expect(find.text('你'), findsOneWidget);
    expect(find.text('小鲸'), findsOneWidget);
    expect(find.text('在呀。'), findsOneWidget);
    expect(find.text('怎么啦？'), findsOneWidget);
    await tester.tap(
      find.bySemanticsLabel(MaterialLocalizations.of(tester.element(find.byType(CompanionLog))).closeButtonTooltip),
    );
    expect(closed, 1);
  });

  testWidgets('pulling down past the top of her line asks for the log; pushing up does not', (tester) async {
    var pulled = 0;
    await tester.pumpWidget(
      MaterialApp(
        theme: buildDarkTheme(),
        localizationsDelegates: L10n.localizationsDelegates,
        supportedLocales: L10n.supportedLocales,
        locale: const Locale('zh'),
        home: Scaffold(
          body: Align(
            alignment: Alignment.bottomCenter,
            child: CompanionSpeech(text: '今天也辛苦啦。', onPullBack: () => pulled++),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.drag(find.text('今天也辛苦啦。'), const Offset(0, -160));
    await tester.pumpAndSettle();
    expect(pulled, 0);
    await tester.drag(find.text('今天也辛苦啦。'), const Offset(0, 160));
    await tester.pumpAndSettle();
    expect(pulled, 1);
  });

  testWidgets('a pull that went back in does not count', (tester) async {
    var pulled = 0;
    await tester.pumpWidget(
      MaterialApp(
        theme: buildDarkTheme(),
        home: Scaffold(
          body: Align(
            alignment: Alignment.bottomCenter,
            child: CompanionSpeech(text: '嗯。', onPullBack: () => pulled++),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final gesture = await tester.startGesture(tester.getCenter(find.text('嗯。')));
    for (final dy in [10.0, 10.0, 10.0, -10.0, -10.0, -10.0, 10.0, 10.0]) {
      await gesture.moveBy(Offset(0, dy));
      await tester.pump();
    }
    await gesture.up();
    await tester.pumpAndSettle();
    expect(pulled, 0);
  });

  testWidgets('a fetch of earlier history that brings nothing stops; a tap tries again', (tester) async {
    var loads = 0;
    var history = 1;
    late StateSetter rebuild;
    await tester.pumpWidget(
      MaterialApp(
        theme: buildDarkTheme(),
        localizationsDelegates: L10n.localizationsDelegates,
        supportedLocales: L10n.supportedLocales,
        locale: const Locale('zh'),
        home: Scaffold(
          body: StatefulBuilder(
            builder: (context, setState) {
              rebuild = setState;
              return CompanionLog(
                entries: const [CompanionLogEntry.you('在吗')],
                name: '小鲸',
                onClose: () {},
                history: history,
                onLoadOlder: () async => loads++,
              );
            },
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump();
    // Brought nothing: no second try on its own.
    expect(loads, 1);
    await tester.pump();
    expect(loads, 1);
    expect(find.text('加载更早的记录'), findsOneWidget);
    // A page with nothing the log shows still counts as progress.
    await tester.tap(find.text('加载更早的记录'));
    rebuild(() => history = 5);
    await tester.pump();
    await tester.pump();
    expect(loads, greaterThanOrEqualTo(2));
  });

  testWidgets('a fetch whose items land with the next build still counts as progress', (tester) async {
    var loads = 0;
    var history = 1;
    late StateSetter rebuild;
    await tester.pumpWidget(
      MaterialApp(
        theme: buildDarkTheme(),
        localizationsDelegates: L10n.localizationsDelegates,
        supportedLocales: L10n.supportedLocales,
        locale: const Locale('zh'),
        home: Scaffold(
          body: StatefulBuilder(
            builder: (context, setState) {
              rebuild = setState;
              return CompanionLog(
                entries: const [CompanionLogEntry.you('在吗')],
                name: '小鲸',
                onClose: () {},
                history: history,
                // Three pages, each landing a build after the fetch is over.
                onLoadOlder: loads < 3
                    ? () async {
                        loads++;
                        rebuild(() => history += 2);
                      }
                    : null,
              );
            },
          ),
        ),
      ),
    );
    for (var i = 0; i < 12; i++) {
      await tester.pump();
    }
    expect(loads, 3);
    expect(find.text('加载更早的记录'), findsNothing);
  });

  test('files go after the turn that left them; what she said about the screen is marked', () {
    final group = TurnArtifacts(
      turn: 1,
      endSeq: 5,
      files: const [Artifact(path: '/w/周报.md', origin: ArtifactOrigin.delivered, turn: 1)],
    );
    final log = companionLogFromChat(
      [
        UserChatItem(seq: 1, time: DateTime.utc(2026, 11, 29, 12), text: '周报发我', images: const [], files: const []),
        AssistantChatItem(id: 'a1', seq: 4, time: DateTime.utc(2026, 11, 29, 12, 1), text: '喏，按上周的改好了。', reasoning: ''),
        AssistantChatItem(
          id: 'a6',
          screenLine: true,
          seq: 6,
          time: DateTime.utc(2026, 11, 29, 12, 30),
          text: '这家火锅看着好辣',
          reasoning: '',
        ),
        UserChatItem(seq: 7, time: DateTime.utc(2026, 11, 29, 13), text: '谢谢', images: const [], files: const []),
      ],
      artifacts: [group],
    );
    expect(log.map((e) => e.speaker), [
      CompanionLogSpeaker.you,
      CompanionLogSpeaker.her,
      CompanionLogSpeaker.files,
      CompanionLogSpeaker.her,
      CompanionLogSpeaker.you,
    ]);
    expect(log[1].messageId, 'a1');
    expect(log[1].rich, isFalse);
    expect(log[2].files, same(group));
    expect(log[2].text, '周报.md');
    expect(log[2].media, isTrue);
    expect(log[3].screen, isTrue);
    expect(log[3].messageId, 'a6');
    expect(log.where((entry) => entry.text == '这家火锅看着好辣'), hasLength(1));
    expect(log[3].at, DateTime.utc(2026, 11, 29, 12, 30));
  });

  test('a reply with Markdown reads as the chat reads it; plain words stay plain', () {
    expect(const CompanionLogEntry.her('**周六**晴', messageId: 'a').rich, isTrue);
    expect(const CompanionLogEntry.her('看：\n\n![图](a.png)', messageId: 'a').media, isTrue);
    expect(const CompanionLogEntry.her('周六晴，周日有雨。', messageId: 'a').rich, isFalse);
    // Light mode has no host reply to answer into: always plain.
    expect(const CompanionLogEntry.her('**周六**晴').rich, isFalse);
    expect(const CompanionLogEntry.her('*小声*说', messageId: 'a').rich, isTrue);
    expect(const CompanionLogEntry.her('_轻轻_地', messageId: 'a').rich, isTrue);
    expect(const CompanionLogEntry.her('> 她说过的话', messageId: 'a').rich, isTrue);
    expect(const CompanionLogEntry.her('2 * 3 = 6', messageId: 'a').rich, isFalse);
    // Formulas by the chat's own rules; prices between dollars are words.
    expect(const CompanionLogEntry.her(r'面积是 \(x^2\)', messageId: 'a').rich, isTrue);
    expect(const CompanionLogEntry.her(r'面积是 $x^2$', messageId: 'a').rich, isTrue);
    expect(const CompanionLogEntry.her(r'这个 $5，那个 $10 就够了', messageId: 'a').rich, isFalse);
  });

  test('two turns writing the same picture: each reply or tool call reads its own turn', () {
    final turns = [
      TurnTrace(turn: 1, startSeq: 0, start: DateTime.utc(2026, 11, 29), spans: const [], endSeq: 5),
      TurnTrace(turn: 2, startSeq: 6, start: DateTime.utc(2026, 11, 29), spans: const [], endSeq: 12),
    ];
    expect(companionLogTurnOf(turns, seq: 3), 1);
    expect(companionLogTurnOf(turns, seq: 8), 2);
    // A partial page of history, its turns not fetched: the row key still says.
    expect(companionLogTurnOf(const [], rowKey: 'm1.a1'), 1);
    expect(companionLogTurnOf(turns, seq: 3, rowKey: 'm2.a2'), 2);
    expect(companionLogTurnOf(turns, seq: 30), isNull);
  });

  testWidgets('her rich replies and her tools\' images are drawn inside the room\'s scope', (tester) async {
    final shot = ToolView.of(
      const ToolChatItem(
        callId: 'c1',
        name: 'phone_screenshot',
        arguments: '{}',
        status: ToolStatus.succeeded,
        seq: 8,
        resultParts: [ImagePart(ImageAttachment(attachmentId: 'i1', mediaType: 'image/png', bytes: 10, name: 's.png'))],
      ),
    );
    expect(shot.hasImages, isTrue);
    final scoped = <String>[];
    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          theme: buildDarkTheme(),
          localizationsDelegates: L10n.localizationsDelegates,
          supportedLocales: L10n.supportedLocales,
          locale: const Locale('zh'),
          home: Scaffold(
            body: CompanionLog(
              entries: [
                const CompanionLogEntry.her('看这张：\n\n**西湖**', messageId: 'a1'),
                const CompanionLogEntry.her('好呀。', messageId: 'a2'),
                CompanionLogEntry.did('截了  屏幕', tool: shot),
              ],
              name: '小鲸',
              onClose: () {},
              layout: CompanionLogLayout.half,
              richScope: (entry, child) {
                scoped.add(entry.messageId ?? 'tool:${entry.tool?.item.seq}');
                // The room's scope supplies the turn; here only who asks for one.
                return entry.tool == null ? child : const SizedBox(height: 40);
              },
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    // Plain words need no scope; a reply drawn as the chat draws it and a
    // tool's images each get their own.
    expect(scoped.toSet(), {'a1', 'tool:8'});
  });

  test('the last turn keeps its files ahead of what she said about the screen after it', () {
    final group = TurnArtifacts(
      turn: 1,
      endSeq: 5,
      files: const [Artifact(path: '/w/周报.md', origin: ArtifactOrigin.delivered, turn: 1)],
    );
    final log = companionLogFromChat(
      [
        UserChatItem(seq: 1, time: DateTime.utc(2026, 11, 29, 12), text: '周报发我', images: const [], files: const []),
        AssistantChatItem(id: 'a1', seq: 4, time: DateTime.utc(2026, 11, 29, 12, 1), text: '喏。', reasoning: ''),
        AssistantChatItem(
          id: 'a6',
          screenLine: true,
          seq: 6,
          time: DateTime.utc(2026, 11, 29, 12, 30),
          text: '这家火锅看着好辣',
          reasoning: '',
        ),
      ],
      artifacts: [group],
    );
    expect(log.map((e) => e.speaker), [
      CompanionLogSpeaker.you,
      CompanionLogSpeaker.her,
      CompanionLogSpeaker.files,
      CompanionLogSpeaker.her,
    ]);
    expect(log.last.screen, isTrue);
  });

  test('a code block of hers keeps its indents; her marks still come out', () {
    final log = companionLogFromChat([
      const AssistantChatItem(id: 'a1', text: '[动作:点头]这样写：\n\n```python\nif x:\n    print(x)\n```', reasoning: ''),
    ]);
    expect(log.single.rich, isTrue);
    expect(log.single.text, contains('\n    print(x)'));
    expect(log.single.text, isNot(contains('动作')));
  });

  testWidgets('narrowed, earlier history comes a page per tap, never on its own', (tester) async {
    var loads = 0;
    await tester.pumpWidget(
      MaterialApp(
        theme: buildDarkTheme(),
        localizationsDelegates: L10n.localizationsDelegates,
        supportedLocales: L10n.supportedLocales,
        locale: const Locale('zh'),
        home: Scaffold(
          body: StatefulBuilder(
            builder: (context, setState) => CompanionLog(
              entries: const [CompanionLogEntry.you('在吗')],
              name: '小鲸',
              onClose: () {},
              layout: CompanionLogLayout.full,
              history: loads + 1,
              onLoadOlder: () async => setState(() => loads++),
            ),
          ),
        ),
      ),
    );
    for (var i = 0; i < 4; i++) {
      await tester.pump();
    }
    final before = loads;
    await tester.tap(find.text('她看屏说的'));
    for (var i = 0; i < 6; i++) {
      await tester.pump();
    }
    expect(loads, before);
    expect(find.text('没有找到相关的记录。'), findsOneWidget);
    await tester.tap(find.text('加载更早的记录'));
    for (var i = 0; i < 6; i++) {
      await tester.pump();
    }
    expect(loads, before + 1);
  });

  Widget room(
    List<CompanionLogEntry> entries, {
    CompanionLogLayout layout = CompanionLogLayout.half,
    VoidCallback? onExpand,
  }) => MaterialApp(
    theme: buildDarkTheme(),
    localizationsDelegates: L10n.localizationsDelegates,
    supportedLocales: L10n.supportedLocales,
    locale: const Locale('zh'),
    home: Scaffold(
      body: CompanionLog(entries: entries, name: '小鲸', onClose: () {}, layout: layout, onExpand: onExpand),
    ),
  );

  testWidgets('with the keyboard up the half log rises so its lines stay in sight; down, it stands where it was', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(390, 650);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    Future<double> gripAt(double bottomInset) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: buildDarkTheme(),
          localizationsDelegates: L10n.localizationsDelegates,
          supportedLocales: L10n.supportedLocales,
          locale: const Locale('zh'),
          home: Scaffold(
            body: CompanionLog(
              entries: const [CompanionLogEntry.you('在吗')],
              name: '小鲸',
              onClose: () {},
              layout: CompanionLogLayout.half,
              bottomInset: bottomInset,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      return tester.getTopLeft(find.bySemanticsLabel('展开聊天记录')).dy;
    }

    expect(await gripAt(100), moreOrLessEquals(650 * companionLogHalfTop));
    // A 280 keyboard and a tall input: 412 below the list.
    expect(await gripAt(412), lessThan(650 * companionLogHalfTop));
    expect(tester.getBottomLeft(find.text('在吗')).dy, lessThan(650 - 412));
  });

  testWidgets('the half log folds what she did into one line until opened, and its handle opens the whole log', (
    tester,
  ) async {
    var expanded = 0;
    await tester.pumpWidget(
      room(const [
        CompanionLogEntry.you('周末去哪'),
        CompanionLogEntry.did('查了  天气'),
        CompanionLogEntry.did('查了  人流'),
        CompanionLogEntry.her('西湖边人少一点。'),
      ], onExpand: () => expanded++),
    );
    await tester.pumpAndSettle();
    expect(find.text('查了  人流'), findsOneWidget);
    expect(find.text('查了  天气'), findsNothing);
    expect(find.text('2 步'), findsOneWidget);
    await tester.tap(find.text('查了  人流'));
    await tester.pumpAndSettle();
    expect(find.text('查了  天气'), findsOneWidget);
    expect(find.text('查了  人流'), findsOneWidget);

    await tester.tap(find.bySemanticsLabel('展开聊天记录'));
    expect(expanded, 1);
  });

  testWidgets('the full log holds her in a ball across its top: pulled down it halves, a double tap on her is her stage', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(390, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    var closed = 0;
    var shrunk = 0;
    var left = 0;
    (Offset, double)? portrait;
    Widget log({bool phone = false}) => MaterialApp(
      theme: buildDarkTheme(),
      localizationsDelegates: L10n.localizationsDelegates,
      supportedLocales: L10n.supportedLocales,
      locale: const Locale('zh'),
      home: Scaffold(
        body: CompanionLog(
          entries: const [CompanionLogEntry.you('在吗'), CompanionLogEntry.her('在呀。')],
          name: '小鲸',
          onClose: () => closed++,
          onLeave: phone ? null : () => left++,
          onShrink: phone ? null : () => shrunk++,
          layout: CompanionLogLayout.full,
          onPortrait: (center, radius) => portrait = (center, radius),
        ),
      ),
    );
    await tester.pumpWidget(log());
    await tester.pumpAndSettle();
    final (center, radius) = portrait!;
    expect(center.dx, 195);
    expect(radius, greaterThan(30));
    // Her name under her, the lines below that.
    final name = find.text('小鲸').first;
    expect(tester.getCenter(name).dx, moreOrLessEquals(195, epsilon: 1));
    expect(tester.getTopLeft(name).dy, greaterThan(center.dy + radius));
    expect(tester.getTopLeft(find.text('在呀。')).dy, greaterThan(tester.getBottomLeft(name).dy));

    await tester.tapAt(center);
    await tester.pumpAndSettle();
    expect(closed, 0, reason: 'one tap is not two');
    await tester.tapAt(center);
    await tester.pump(const Duration(milliseconds: 60));
    await tester.tapAt(center);
    await tester.pumpAndSettle();
    expect(closed, 1);

    await tester.dragFrom(tester.getCenter(name), const Offset(0, 90));
    await tester.pumpAndSettle();
    expect(shrunk, 1);
    await tester.tap(find.bySemanticsLabel('半屏看记录'));
    expect(shrunk, 2);
    await tester.tap(find.bySemanticsLabel('返回'));
    expect(left, 1);
    expect(closed, 1);

    // This phone's log, over her room: no way out of the room from it, and
    // its key puts it away.
    await tester.pumpWidget(log(phone: true));
    await tester.pumpAndSettle();
    expect(find.bySemanticsLabel('返回'), findsNothing);
    await tester.tap(find.bySemanticsLabel('回到小屋').last);
    expect(closed, 2);
  });

  testWidgets('a long press on her ball and she can be moved in it: a finger moves her, two grow her, reset puts her back', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(390, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    var frame = CompanionOrbFrame.none;
    final moves = <(CompanionOrbFrame, bool)>[];
    var closed = 0;
    var shrunk = 0;
    (Offset, double)? portrait;
    await tester.pumpWidget(
      MaterialApp(
        theme: buildDarkTheme(),
        localizationsDelegates: L10n.localizationsDelegates,
        supportedLocales: L10n.supportedLocales,
        locale: const Locale('zh'),
        home: Scaffold(
          body: StatefulBuilder(
            builder: (context, setState) => CompanionLog(
              entries: const [CompanionLogEntry.you('在吗'), CompanionLogEntry.her('在呀。')],
              name: '小鲸',
              onClose: () => closed++,
              onShrink: () => shrunk++,
              layout: CompanionLogLayout.full,
              onPortrait: (center, radius) => portrait = (center, radius),
              orbFrame: frame,
              onOrbFrame: (next, {required settled}) {
                moves.add((next, settled));
                setState(() => frame = next);
              },
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final (center, radius) = portrait!;
    const hint = '拖动挪她，双指缩放';
    expect(find.text(hint), findsNothing);

    // Held, then moved without letting go: she follows at once.
    final hold = await tester.startGesture(center);
    await tester.pump(const Duration(milliseconds: 550));
    expect(find.text(hint), findsOneWidget);
    await hold.moveBy(Offset(radius / 2, 0));
    await tester.pump();
    expect(frame.dx, moreOrLessEquals(0.5, epsilon: 0.01));
    expect(moves.last.$2, isFalse);
    await hold.up();
    await tester.pumpAndSettle();
    expect(moves.last, (frame, true), reason: 'kept once the finger is up');

    // Her ball's stretch moves her now, not the log down to half, and from
    // where the finger came down: all of a short drag moves her.
    await tester.dragFrom(tester.getCenter(find.text('小鲸').first), Offset(0, radius / 4));
    await tester.pumpAndSettle();
    expect(shrunk, 0);
    expect(frame.dy, moreOrLessEquals(0.25, epsilon: 0.01));
    expect(frame.dx, moreOrLessEquals(0.5, epsilon: 0.01));
    // While she's moved, her ball doesn't offer to leave.
    expect(find.bySemanticsLabel('回到小屋'), findsNothing);
    // Two fingers spread: she grows.
    final a = await tester.startGesture(center - const Offset(20, 0), pointer: 7);
    final b = await tester.startGesture(center + const Offset(20, 0), pointer: 8);
    for (var i = 0; i < 3; i++) {
      await a.moveBy(const Offset(-20, 0));
      await b.moveBy(const Offset(20, 0));
      await tester.pump();
    }
    await a.up();
    await b.up();
    await tester.pumpAndSettle();
    expect(frame.zoom, greaterThan(1.2));
    // A double tap on her doesn't leave while she's being moved.
    await tester.tapAt(center);
    await tester.pump(const Duration(milliseconds: 60));
    await tester.tapAt(center);
    await tester.pumpAndSettle();
    expect(closed, 0);

    await tester.tap(find.text('复位'));
    await tester.pumpAndSettle();
    expect(moves.last, (CompanionOrbFrame.none, true));
    expect(frame, CompanionOrbFrame.none);
    await tester.tap(find.text('完成'));
    await tester.pumpAndSettle();
    expect(find.text(hint), findsNothing);
    expect(find.text('全部'), findsOneWidget);
    expect(find.bySemanticsLabel('回到小屋'), findsOneWidget);
    await tester.dragFrom(tester.getCenter(find.text('小鲸').first), const Offset(0, 90));
    await tester.pumpAndSettle();
    expect(shrunk, 1);
  });

  testWidgets('moving her in her ball: a hold that moves nothing keeps nothing, a taken finger puts her back, and Done ends it', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(390, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    var frame = const CompanionOrbFrame(dx: 0.2);
    var layout = CompanionLogLayout.full;
    late StateSetter rebuild;
    final moves = <(CompanionOrbFrame, bool)>[];
    (Offset, double)? portrait;
    await tester.pumpWidget(
      MaterialApp(
        theme: buildDarkTheme(),
        localizationsDelegates: L10n.localizationsDelegates,
        supportedLocales: L10n.supportedLocales,
        locale: const Locale('zh'),
        home: Scaffold(
          body: StatefulBuilder(
            builder: (context, setState) {
              rebuild = setState;
              return CompanionLog(
                entries: const [CompanionLogEntry.her('在呀。')],
                name: '小鲸',
                onClose: () {},
                onShrink: () => setState(() => layout = CompanionLogLayout.half),
                layout: layout,
                onPortrait: (center, radius) => portrait = (center, radius),
                orbFrame: frame,
                onOrbFrame: (next, {required settled}) {
                  moves.add((next, settled));
                  setState(() => frame = next);
                },
              );
            },
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final (center, radius) = portrait!;
    const hint = '拖动挪她，双指缩放';

    // Held still: moving her starts, nothing is kept.
    final still = await tester.startGesture(center);
    await tester.pump(const Duration(milliseconds: 550));
    await still.up();
    await tester.pumpAndSettle();
    expect(find.text(hint), findsOneWidget);
    expect(moves, isEmpty);

    // Moved, then the finger taken by the system: back where she was, unkept.
    final taken = await tester.startGesture(center);
    await tester.pump(const Duration(milliseconds: 550));
    await taken.moveBy(Offset(radius / 2, 0));
    await tester.pump();
    expect(frame.dx, moreOrLessEquals(0.7, epsilon: 0.01));
    await taken.cancel();
    await tester.pumpAndSettle();
    expect(frame, const CompanionOrbFrame(dx: 0.2));
    expect(moves.where((move) => move.$2), isEmpty);
    final again = await tester.startGesture(center);
    await tester.pump(const Duration(milliseconds: 550));
    await again.up();
    await tester.pumpAndSettle();
    expect(moves.where((move) => move.$2), isEmpty, reason: 'a hold after it keeps nothing either');

    // Done with the finger still on her: kept as it was then, and the
    // finger moves her no more.
    final held = await tester.startGesture(center);
    await tester.pump(const Duration(milliseconds: 550));
    await held.moveBy(Offset(0, radius / 2));
    await tester.pump();
    await tester.tap(find.text('完成'));
    await tester.pumpAndSettle();
    expect(find.text(hint), findsNothing);
    expect(moves.last, (const CompanionOrbFrame(dx: 0.2, dy: 0.5), true));
    final count = moves.length;
    await held.moveBy(Offset(0, radius));
    await held.up();
    await tester.pumpAndSettle();
    expect(moves.length, count);
    expect(frame, const CompanionOrbFrame(dx: 0.2, dy: 0.5));

    // Reset with the finger still on her: her own framing, and the finger's
    // lift doesn't bring its move back.
    final moving = await tester.startGesture(center);
    await tester.pump(const Duration(milliseconds: 550));
    await moving.moveBy(Offset(radius / 2, 0));
    await tester.pump();
    await tester.tap(find.text('复位'));
    await tester.pumpAndSettle();
    expect(frame, CompanionOrbFrame.none);
    await moving.up();
    await tester.pumpAndSettle();
    expect(frame, CompanionOrbFrame.none);
    expect(moves.last, (CompanionOrbFrame.none, true));

    // A drag from her name the system takes: back where she was, unkept.
    final settledBefore = moves.where((move) => move.$2).length;
    final drag = await tester.startGesture(tester.getCenter(find.text('小鲸').first));
    await drag.moveBy(const Offset(0, 20));
    await tester.pump();
    expect(frame.dy, moreOrLessEquals(20 / radius, epsilon: 0.01));
    await drag.cancel();
    await tester.pumpAndSettle();
    expect(frame, CompanionOrbFrame.none);
    expect(moves.where((move) => move.$2).length, settledBefore);

    // Search with the finger still moving her: kept as it was then, moving
    // her is over, and the finger moves her no more.
    final hold = await tester.startGesture(center);
    await tester.pump(const Duration(milliseconds: 550));
    await hold.moveBy(Offset(radius / 2, 0));
    await tester.pump();
    await tester.tap(find.bySemanticsLabel('搜索聊天记录'));
    await tester.pumpAndSettle();
    expect(find.text(hint), findsNothing);
    expect(find.byType(TextField), findsOneWidget);
    expect(moves.last, (const CompanionOrbFrame(dx: 0.5), true));
    await hold.moveBy(Offset(radius, 0));
    await hold.up();
    await tester.pumpAndSettle();
    expect(frame, const CompanionOrbFrame(dx: 0.5));

    // Half with the finger still moving her: kept as it was then, and that
    // finger, or another the system takes later, moves her no more.
    await tester.tap(find.bySemanticsLabel('搜索聊天记录').first);
    await tester.pumpAndSettle();
    final last = await tester.startGesture(center);
    await tester.pump(const Duration(milliseconds: 550));
    await last.moveBy(Offset(0, radius / 2));
    await tester.pump();
    await tester.tap(find.bySemanticsLabel('半屏看记录'));
    await tester.pumpAndSettle();
    expect(moves.last, (const CompanionOrbFrame(dx: 0.5, dy: 0.5), true));
    final count2 = moves.length;
    await last.moveBy(Offset(0, radius));
    await last.up();
    final other = await tester.startGesture(tester.getCenter(find.text('在呀。')));
    await other.cancel();
    await tester.pumpAndSettle();
    expect(moves.length, count2);
    expect(frame, const CompanionOrbFrame(dx: 0.5, dy: 0.5));
    expect(layout, CompanionLogLayout.half);

    // The log put to half by the room itself while a finger moves her: back
    // in full, a pointer the system takes doesn't bring her back to where
    // that move started.
    rebuild(() => layout = CompanionLogLayout.full);
    await tester.pumpAndSettle();
    final away = await tester.startGesture(center);
    await tester.pump(const Duration(milliseconds: 550));
    await away.moveBy(Offset(radius / 2, 0));
    await tester.pump();
    expect(frame, const CompanionOrbFrame(dx: 1, dy: 0.5));
    rebuild(() => layout = CompanionLogLayout.half);
    await tester.pumpAndSettle();
    rebuild(() => layout = CompanionLogLayout.full);
    await tester.pumpAndSettle();
    final count3 = moves.length;
    final taken2 = await tester.startGesture(tester.getCenter(find.text('在呀。')));
    await taken2.cancel();
    await away.up();
    await tester.pumpAndSettle();
    expect(moves.length, count3);
    expect(frame, const CompanionOrbFrame(dx: 1, dy: 0.5));
  });

  test("her place in the ball reads back as written, and nothing else does", () {
    const frame = CompanionOrbFrame(dx: 0.25, dy: -1, zoom: 1.5);
    expect(CompanionOrbFrame.decode(frame.encode()), frame);
    // Moved no further than she has grown.
    expect(CompanionOrbFrame.decode('9,0,1'), const CompanionOrbFrame(dx: 1));
    expect(CompanionOrbFrame.decode('9,-9,0.2'), const CompanionOrbFrame(dx: 0.6, dy: -0.6, zoom: 0.6));
    // And no further than her stage moves her.
    expect(CompanionOrbFrame.decode('9,0,9'), const CompanionOrbFrame(dx: 2, zoom: 2.5));
    for (final raw in [null, '', '1,2', 'a,b,c', '0,0,0', '0,NaN,1']) {
      expect(CompanionOrbFrame.decode(raw), isNull, reason: '$raw');
    }
  });

  testWidgets('the half log shows everything the full one narrowed, and the full log narrows again', (tester) async {
    const entries = [
      CompanionLogEntry.you('在吗'),
      CompanionLogEntry.her('在呀。'),
      CompanionLogEntry.her('这家火锅看着好辣', screen: true),
    ];
    await tester.pumpWidget(room(entries, layout: CompanionLogLayout.full));
    await tester.pumpAndSettle();
    await tester.tap(find.text('她看屏说的'));
    await tester.pumpAndSettle();
    expect(find.text('在呀。'), findsNothing);

    // The same log, pulled down: no filter in sight, none applied.
    await tester.pumpWidget(room(entries));
    await tester.pumpAndSettle();
    expect(find.text('在呀。'), findsOneWidget);
    expect(find.text('这家火锅看着好辣'), findsOneWidget);

    await tester.pumpWidget(room(entries, layout: CompanionLogLayout.full));
    await tester.pumpAndSettle();
    expect(find.text('在呀。'), findsNothing);
    expect(find.text('这家火锅看着好辣'), findsOneWidget);
  });

  testWidgets('the full log narrows to what she said about the screen, and to what is searched', (tester) async {
    await tester.pumpWidget(
      room(const [
        CompanionLogEntry.you('在吗'),
        CompanionLogEntry.her('在呀。'),
        CompanionLogEntry.her('这家火锅看着好辣', screen: true),
      ], layout: CompanionLogLayout.full),
    );
    await tester.pumpAndSettle();
    expect(find.text('在呀。'), findsOneWidget);
    await tester.tap(find.text('她看屏说的'));
    await tester.pumpAndSettle();
    expect(find.text('在呀。'), findsNothing);
    expect(find.text('这家火锅看着好辣'), findsOneWidget);
    expect(find.textContaining('看屏'), findsWidgets);

    await tester.tap(find.text('全部'));
    await tester.tap(find.bySemanticsLabel('搜索聊天记录'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), '在');
    await tester.pumpAndSettle();
    expect(find.text('在吗'), findsOneWidget);
    expect(find.text('在呀。'), findsOneWidget);
    expect(find.text('这家火锅看着好辣'), findsNothing);
    await tester.enterText(find.byType(TextField), '没说过的话');
    await tester.pumpAndSettle();
    expect(find.text('没有找到相关的记录。'), findsOneWidget);
  });

  testWidgets('half and full log avoid full-list ShaderMask saveLayer while page veil keeps it', (tester) async {
    const entries = [CompanionLogEntry.you('早安'), CompanionLogEntry.her('早安呀。')];
    for (final layout in [CompanionLogLayout.half, CompanionLogLayout.full]) {
      await tester.pumpWidget(room(entries, layout: layout));
      await tester.pumpAndSettle();
      expect(find.byType(ShaderMask), findsNothing, reason: '$layout uses zero-saveLayer top gradient overlay');
    }
    await tester.pumpWidget(room(entries, layout: CompanionLogLayout.page));
    await tester.pumpAndSettle();
    expect(find.byType(ShaderMask), findsOneWidget);
  });
}
