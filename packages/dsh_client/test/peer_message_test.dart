// Words as lib/agents/peers.js and lib/agents/rooms.js deliver them.
// dart test test/peer_message_test.dart
import 'package:dsh_client/dsh_client.dart';
import 'package:test/test.dart';

void main() {
  List<List<Object?>> read(String text, {String id = 'peer-1-x'}) => [
    for (final m in PeerMessage.of(id, text)) [m.kind.name, m.label, m.address, m.ask, m.text],
  ];

  test('an ask, without how to answer it (both period and semicolon forms)', () {
    expect(
      read(
        'a2 from Codex (codex/01a2), another agent working for the same person:\n\nwhich branch?\n\nthe new one?\n\n'
        'What you say last in this turn goes back as the answer. If something is unclear, ask back with send(to: "codex/01a2").',
      ),
      [
        ['ask', 'Codex', 'codex/01a2', 'a2', 'which branch?\n\nthe new one?'],
      ],
    );
    expect(
      read(
        'a3 from Codex (codex/01a2), another agent working for the same person:\n\n检查 submit() 并发锁。\n\n'
        'What you say last in this turn goes back as the answer; begin with its point in one line. '
        'If something is unclear, ask back with send(to: "codex/01a2").',
      ),
      [
        ['ask', 'Codex', 'codex/01a2', 'a3', '检查 submit() 并发锁。'],
      ],
    );
  });

  test('answers, silence and notes come apart, stripping Still open and room news', () {
    expect(
      read(
        'A note from DSH (dsh/s1):\nthe API changed\n\nClaude Agent (claude/9) answered a3:\n\nTwo problems.\n\n'
        'Codex (codex/1) ended its turn without answering a4.\n\nCodex (codex/2) could not answer a5: out of credit\n\n'
        'Still open: a6 (Codex (codex/3)).\n\n'
        'Said in room/r1 since you last looked:\n- claude: 前端已加锁 [all of it: read room/r1]',
      ),
      [
        ['note', 'DSH', 'dsh/s1', null, 'the API changed'],
        ['answer', 'Claude Agent', 'claude/9', 'a3', 'Two problems.'],
        ['noAnswer', 'Codex', 'codex/1', 'a4', ''],
        ['noAnswer', 'Codex', 'codex/2', 'a5', 'out of credit'],
      ],
    );
  });

  test('an answer that came cut says how long all of it is even with trailing Still open and room news', () {
    final message = PeerMessage.parse(
      'Codex (codex/1) answered a1:\n\nTwo problems.\nFirst…\n\n'
      '… (cut; read(from: "a1") gives all 18000 characters)\n\n'
      'Still open: a6 (Codex (codex/3)).\n\n'
      'Said in room/r1 since you last looked:\n- claude: 改好了',
    ).single;
    expect((message.text, message.length), ('Two problems.\nFirst…', 18000));
  });

  test('lead-in glue lines between multi-part wait/aside messages do not leak into earlier bodies', () {
    final parsed = PeerMessage.parse(
      'Meanwhile, for a1, which you had put aside:\n\n'
      'DSH (dsh/s1) answered a2:\n\n15 seconds.\n\n'
      'You can answer it now:\n\n'
      'a1 from Codex (codex/1), another agent working for the same person:\n\n'
      'what is the timeout?\n\n'
      'Answer with send(reply_to: "a1") before you go on.',
    );
    expect(parsed.map((m) => [m.kind.name, m.ask, m.text]).toList(), [
      ['answer', 'a2', '15 seconds.'],
      ['ask', 'a1', 'what is the timeout?'],
    ]);

    final whileWaiting = PeerMessage.parse(
      'A note from DSH (dsh/s1):\nbuild passed\n\n'
      'While you wait, you are asked:\n\n'
      'a4 from Codex (codex/2), another agent working for the same person:\n\n'
      'ready to ship?\n\n'
      'Answer with send(reply_to: "a4") before you go on.',
    );
    expect(whileWaiting.map((m) => [m.kind.name, m.text]).toList(), [
      ['note', 'build passed'],
      ['ask', 'ready to ship?'],
    ]);
  });

  test('bare addresses without label parentheses parse cleanly, while prose lines do not split', () {
    final delivery = parsePeerDelivery(
      'peer-2-a',
      'a7 from room/r1/codex@k3f9a, another agent working for the same person:\n\n'
          'See this snippet:\nA note from Alice:\nkeep it short\n\n'
          'What you say last in this turn goes back as the answer; begin with its point in one line. '
          'If something is unclear, ask back with send(to: "room/r1/codex@k3f9a").',
    )!;
    expect(delivery.entries, hasLength(1));
    expect(delivery.entries.single.address, 'room/r1/codex@k3f9a');
    expect(delivery.entries.single.roomId, 'r1');
    expect(delivery.entries.single.text, 'See this snippet:\nA note from Alice:\nkeep it short');

    final bareAnswer = parsePeerDelivery(
      'peer-3-b',
      'codex/01a2 answered a9:\n\n(it finished without saying anything)',
    )!;
    expect(bareAnswer.entries.single.address, 'codex/01a2');
    expect(bareAnswer.entries.single.emptyReply, isTrue);
    expect(bareAnswer.entries.single.text, isEmpty);
  });

  test('address helpers resolve room seats, remote hosts and bare rooms', () {
    expect(peerBackendOf('codex/01a2'), 'codex');
    expect(peerBackendOf('codex@k3f9a'), 'codex');
    expect(peerBackendOf('acp:agy/uuid-1@k3f9a'), 'acp:agy');
    expect(peerBackendOf('room/r1/codex-2@k3f9a'), 'codex');
    expect(peerBackendOf('room/r1/agy@k3f9a'), 'acp:agy');
    expect(peerBackendOf('room/r1/dsh'), 'dsh');
    expect(peerRoomIdOf('room/r1/codex@k3f9a'), 'r1');
    expect(peerRoomIdOf('room/r1'), 'r1');
    expect(peerRoomIdOf('codex/1'), isNull);
    expect(peerIsBareRoom('room/r1'), isTrue);
    expect(peerIsBareRoom('room/r1/codex'), isFalse);
  });

  group('rooms.js wake envelopes', () {
    const viewWithTasks =
        'room/r1 "登录重构", in /work/dsh.go. You are claude "白茶". '
        'Also here: codex "椴树" (on mac.local), agy "龙井", the person. '
        'The names in quotes are what the person calls each of you. '
        'Who is on another device has its own files: put what they need of yours into your words.\n'
        'Tasks:\n'
        '- t1abc "找出重复提交": done by codex: 连点两次会发两个请求 [all of it: read room/r1/t1abc]\n'
        '- t2def "补登录测试": yours, 2 of 5 steps (next: 测断网)\n'
        '  覆盖慢网连点和断网重试\n'
        '  验证 token 刷新\n'
        '- t3ghi "确认错误文案": agy waits for the person: 报错提示用哪句？\n'
        '- t4jkl "写变更说明": free after t2def\n'
        'New:\n'
        '- (2 before these are not shown: read room/r1 to see them)\n'
        '- codex: 根因已经写进任务结果了 [all of it: read room/r1]\n'
        '- the person to codex: 辛苦啦 (with log.txt: /tmp/rooms/r1/f1-log.txt)';

    const emptyView =
        'room/r1 "登录重构", in /work/dsh.go. You are claude "白茶". Also here: codex "椴树", the person. '
        'The names in quotes are what the person calls each of you.\n'
        'No tasks yet.';

    test('room opening (first starter and co-starter) strips all framing and hides empty snapshot', () {
      final first = parsePeerDelivery(
        'peer-10-a',
        'The person opened a room and wants this:\n\n'
            '帮我修一下登录连点重复提交的问题\n\n'
            'Start on it. If it splits into parts that touch different files, put them on the list (work with add) '
            'and take one; codex will be woken for the rest. If it does not, do it yourself, and before you finish '
            'have one of them look over what you did (send to room/r1/codex): fresh eyes see more. '
            'Say last how you go about it or what came of it: the point in one short sentence on a line of its own, '
            'then what the person has to know.\n\n$emptyView',
      )!;
      expect(first.entries.single.kind, PeerEntryKind.roomOpen);
      expect(first.entries.single.address, 'you');
      expect(first.entries.single.roomId, 'r1');
      expect(first.entries.single.text, '帮我修一下登录连点重复提交的问题');
      expect(first.hasContext, isFalse);
      expect(first.snapshots.single.title, '登录重构');
      expect(first.snapshots.single.seats, {'claude': '白茶', 'codex': '椴树'});

      final along = parsePeerDelivery(
        'peer-11-b',
        'The person opened a room and wants this:\n\n'
            '一起排查登录并发问题\n\n'
            'claude works out its parts and puts them on the list. You start on it at the same time: read up on it now, '
            'and take a part as soon as the list has one for you (work), or add one that is missing. '
            'Change no files before you have taken a part. Say last what you took and what came of it; '
            'if there was nothing for you, say only PASS.\n\n$emptyView',
      )!;
      expect(along.entries.single.kind, PeerEntryKind.roomOpen);
      expect(along.entries.single.text, '一起排查登录并发问题');
    });

    test('person says to you / to everybody strips framing, extracts clean files, and parses #view', () {
      final direct = parsePeerDelivery(
        'peer-12-c',
        'The session you worked in here could not be opened again: this one is new. '
            'Of the room you know what follows, and what is in its folder.\n\n'
            'The person says to you in room/r1:\n\n'
            '看看这张截图里的报错\n\n'
            'Files that came with it:\n'
            '- error.png (image/png, 48200 bytes): /data/user/0/app/rooms/r1/f1-error.png\n'
            '- trace.log (text/plain, 1200 bytes): /data/user/0/app/rooms/r1/f2-trace.log\n'
            'Pictures are also attached as images, if you can see them.\n\n'
            'What you say last goes back to the person.\n\n$viewWithTasks',
      )!;
      expect(direct.sessionReset, isTrue);
      expect(direct.entries.single.kind, PeerEntryKind.roomSayToYou);
      expect(direct.entries.single.text, '看看这张截图里的报错');
      expect(direct.entries.single.files.map((f) => (f.name, f.isImage)).toList(), [
        ('error.png', true),
        ('trace.log', false),
      ]);
      expect(direct.hasContext, isTrue);
      final snap = direct.snapshots.single;
      expect(snap.tasks, hasLength(4));
      expect(snap.tasks[0].state, PeerTaskState.done);
      expect(snap.tasks[0].owner, 'codex');
      expect(snap.tasks[0].rawStatus, isNot(contains('[all of it:')));
      expect(snap.tasks[1].state, PeerTaskState.yours);
      expect(snap.tasks[1].progress, '2/5');
      expect(snap.tasks[1].details, '覆盖慢网连点和断网重试\n验证 token 刷新');
      expect(snap.tasks[2].state, PeerTaskState.need);
      expect(snap.tasks[3].state, PeerTaskState.open);
      expect(snap.news, hasLength(3));
      expect(snap.news[0].omittedCount, 2);
      expect(snap.news[1].speaker, 'codex');
      expect(snap.news[1].text, '根因已经写进任务结果了');
      expect(snap.news[2].speaker, 'you');
      expect(snap.news[2].files, ['log.txt']);

      final broadcast = parsePeerDelivery(
        'peer-13-d',
        'The person says to everybody in room/r1:\n\n'
            '大家先停一下改文案，优先修登录崩溃。\n\n'
            'If it is for you, act on it, and what you say last goes back to the person. '
            'If it is not, say only PASS.\n\n$emptyView',
      )!;
      expect(broadcast.entries.single.kind, PeerEntryKind.roomSayToAll);
      expect(broadcast.entries.single.text, '大家先停一下改文案，优先修登录崩溃。');

      final peerDirected = parsePeerDelivery(
        'peer-13-e',
        'codex says to you in room/r1:\n\n'
            '登录按钮的防重锁我加好了，你跑一下单测？\n\n'
            'If it needs an answer, reply in room/r1 or send to room/r1/codex; otherwise say only PASS.\n\n$viewWithTasks',
      )!;
      expect(peerDirected.entries.single.kind, PeerEntryKind.roomSayToYou);
      expect(peerDirected.entries.single.address, 'room/r1/codex');
      expect(peerDirected.entries.single.roomId, 'r1');
      expect(peerDirected.entries.single.text, '登录按钮的防重锁我加好了，你跑一下单测？');
    });

    test('each-alone mode pulls the question from the member own task details', () {
      const eachView =
          'room/r7 "架构选型", in /work/app. You are codex "椴树". Also here: claude "白茶", the person.\n'
          'Tasks:\n'
          '- t10001 "Codex": yours\n'
          '  SQLite 和 JSONL 哪个更适合本地日志存储？\n'
          '  请从崩溃恢复角度对比。\n'
          '- t10002 "Claude": claude is at it';
      final delivery = parsePeerDelivery(
        'peer-14-e',
        'The person asks everybody in room/r7 the same, each on their own. '
            'Work it out by yourself: do not ask the others, and change no files unless you are asked to. '
            'What they come to is kept from you until all are done. '
            'Finish with work (done): your conclusion in one sentence, then what it rests on.\n\n$eachView',
      )!;
      expect(delivery.entries.single.kind, PeerEntryKind.roomEach);
      expect(delivery.entries.single.text, 'SQLite 和 JSONL 哪个更适合本地日志存储？\n请从崩溃恢复角度对比。');
    });

    test('task assign, answer question, takeover/done, reminder, auto-assign, offer, synthesize and final review', () {
      final assign = parsePeerDelivery(
        'peer-15',
        'The person gives you t2def "补登录测试" in room/r1. It is yours: do it, and finish it (work with done).\n\n$viewWithTasks',
      )!;
      expect(assign.entries.single.kind, PeerEntryKind.roomAssign);
      expect(assign.entries.single.taskTitle, '补登录测试');
      expect(assign.entries.single.text, '覆盖慢网连点和断网重试\n验证 token 刷新');

      final answer = parsePeerDelivery(
        'peer-16',
        'You asked the person about t3ghi "确认错误文案": 报错提示用哪句？\n'
            'The answer: 用「连接已断开，请重试」\n\nGo on with it.\n\n$emptyView',
      )!;
      expect(answer.entries.single.kind, PeerEntryKind.roomAnswerQuestion);
      expect(answer.entries.single.quote, '报错提示用哪句？');
      expect(answer.entries.single.text, '用「连接已断开，请重试」');

      final taken = parsePeerDelivery(
        'peer-17',
        't1abc "找出重复提交" in room/r1 is done, by codex. Leave it as it is.\n\n$emptyView',
      )!;
      expect(taken.entries.single.kind, PeerEntryKind.roomTaskDoneByOther);
      expect(taken.entries.single.address, 'room/r1/codex');
      expect(taken.entries.single.taskTitle, '找出重复提交');

      final reminder = parsePeerDelivery(
        'peer-18',
        'The person did not allow what you wanted to do. Find another way, or ask them (work with ask). '
            'You still have t2def "补登录测试" in room/r1. Go on with it and finish it (work with done), or give it back (work with drop).\n\n$emptyView',
      )!;
      expect(reminder.entries.single.kind, PeerEntryKind.roomTaskReminder);
      expect(reminder.entries.single.refusedPrevious, isTrue);
      expect(reminder.entries.single.taskTitle, '补登录测试');

      final autoAssign = parsePeerDelivery(
        'peer-19',
        'Nobody took t4jkl "写变更说明" in room/r1, so it is yours: do it and finish it (work with done). '
            'If it cannot be done, give it back and say why (work with drop).\n\n$emptyView',
      )!;
      expect(autoAssign.entries.single.kind, PeerEntryKind.roomTaskAutoAssign);
      expect(autoAssign.entries.single.taskTitle, '写变更说明');

      final offer = parsePeerDelivery(
        'peer-20',
        'room/r1 has work nobody is doing: t4jkl "写变更说明". Take it (work with take: "t4jkl") and do it, or end your turn and it goes to another.\n\n$emptyView',
      )!;
      expect(offer.entries.single.kind, PeerEntryKind.roomTaskOffer);
      expect(offer.entries.single.taskTitle, '写变更说明');

      final synth = parsePeerDelivery(
        'peer-21',
        'Everybody in room/r7 has an answer of their own:\n\n'
            '## Codex\n建议用 SQLite。\n\n## Claude\n建议用 JSONL。\n\n'
            'Put them together for the person: the conclusion in one short sentence on a line of its own, '
            'then where you all agree, where not and who is right there (check it), and what you advise.\n\n$emptyView',
      )!;
      expect(synth.entries.single.kind, PeerEntryKind.roomSynthesize);
      expect(synth.entries.single.text, '## Codex\n建议用 SQLite。\n\n## Claude\n建议用 JSONL。');

      final review = parsePeerDelivery(
        'peer-22',
        'Every task in room/r1 is done. Check that the whole holds together, put right what does not, '
            'and say last what came of it: the point in one short sentence on a line of its own, then what the person has to know.\n\n$viewWithTasks',
      )!;
      expect(review.entries.single.kind, PeerEntryKind.roomFinalReview);
      expect(review.snapshots.single.tasks, hasLength(4));
    });

    test('bundled peer note before a room wake keeps both entries intact', () {
      final delivery = parsePeerDelivery(
        'peer-23',
        'A note from Codex (codex/1):\n接口签名已同步\n\n'
            'The person says to you in room/r1:\n\n再核对一下边界条件\n\n'
            'What you say last goes back to the person.\n\n$emptyView',
      )!;
      expect(delivery.entries.map((e) => (e.kind, e.text)).toList(), [
        (PeerEntryKind.note, '接口签名已同步'),
        (PeerEntryKind.roomSayToYou, '再核对一下边界条件'),
      ]);
    });

    test(
      'resumed disk sessions without peer- requestId still recognize full host envelopes but leave human prompts alone',
      () {
        final resumedRoom = parsePeerDelivery(
          'uuid-from-disk-1',
          'The person says to you in room/r1:\n\n继续排查\n\nWhat you say last goes back to the person.\n\n$emptyView',
        );
        expect(resumedRoom?.entries.single.kind, PeerEntryKind.roomSayToYou);
        expect(resumedRoom?.entries.single.text, '继续排查');

        final resumedAsk = parsePeerDelivery(
          'uuid-from-disk-2',
          'a2 from Codex (codex/01a2), another agent working for the same person:\n\ncheck timeout\n\n'
              'What you say last in this turn goes back as the answer; begin with its point in one line. '
              'If something is unclear, ask back with send(to: "codex/01a2").',
        );
        expect(resumedAsk?.entries.single.kind, PeerEntryKind.ask);
        expect(resumedAsk?.entries.single.text, 'check timeout');

        // Human prompt without host trailer must stay untouched.
        expect(parsePeerDelivery('8f1', '帮我看看这个报错'), isNull);
        expect(
          parsePeerDelivery('8f1', 'a2 from Codex (codex/1), another agent working for the same person:\n\nhi'),
          isNull,
        );
      },
    );

    test('unknown future peer- format degrades gracefully without dropping body text', () {
      final unknown = parsePeerDelivery(
        'peer-99-z',
        'A brand-new host event arrived.\n\nImportant details here.\n\n'
            'Said in room/r1 since you last looked:\n- claude: 已就绪',
      )!;
      expect(unknown.entries.single.kind, PeerEntryKind.notice);
      expect(unknown.entries.single.text, 'A brand-new host event arrived.\n\nImportant details here.');
      expect(unknown.snapshots.single.news.single.text, '已就绪');
    });
  });

  test('the headline is the first line, without its marks', () {
    String headline(String text) =>
        PeerMessage(kind: PeerMessageKind.note, label: '', address: '', text: text).headline;
    expect(headline('\n## Two problems in `submit()`\n\n1. …'), 'Two problems in submit()');
    expect(headline('**锁好了**，出错也会解开。\n细节如下'), '锁好了，出错也会解开。');
    expect(headline('3 of 5 pass'), '3 of 5 pass');
  });

  ToolChatItem tool(String name, String args, [String? result]) => ToolChatItem(
    callId: args,
    name: name,
    arguments: args,
    status: result == null ? ToolStatus.running : ToolStatus.succeeded,
    resultParts: [if (result != null) TextPart(result)],
  );

  List<List<Object?>> talk(List<PeerLine> lines) => [
    for (final (:mine, :message) in lines)
      [if (mine) 'mine', message.kind.name, message.address, message.ask, message.text],
  ];

  test('a run of calls reads as one talk, and tells who has yet to answer', () {
    final tools = [
      tool(
        'peers_send',
        '{"to":"codex","message":"review it"}',
        'a1 is with Codex (codex/1). Call wait if you need it now.',
      ),
      tool('peers_send', '{"to":"dsh","message":"check the timeout"}', 'a2 is with DSH (dsh/s1).'),
      tool(
        'peers_wait',
        '{}',
        'While you wait, you are asked:\n\na3 from Codex (codex/1), another agent working for the same person:\n\n'
            'which branch?\n\nAnswer with send(reply_to: "a3") before you go on.',
      ),
      tool('peers_send', '{"reply_to":"a3","message":"main"}', 'a3 is answered, back to Codex (codex/1).'),
      tool('peers_wait', '{"a":1}', 'DSH (dsh/s1) answered a2:\n\n15 seconds.'),
      tool('peers_wait', '{"a":2}'),
    ];
    final lines = peerTalkOf(tools);
    expect(talk(lines), [
      ['mine', 'ask', 'codex/1', 'a1', 'review it'],
      ['mine', 'ask', 'dsh/s1', 'a2', 'check the timeout'],
      ['ask', 'codex/1', 'a3', 'which branch?'],
      ['mine', 'answer', 'codex/1', 'a3', 'main'],
      ['answer', 'dsh/s1', 'a2', '15 seconds.'],
    ]);
    expect(peersAwaited(lines), {'codex/1'});
  });

  test('peerTalkOf handles bare remote room addresses and dotted labels', () {
    final lines = peerTalkOf([
      tool(
        'peers_send',
        '{"to":"room/r1/codex","message":"check diff"}',
        'a1 is with room/r1/codex@k3f9a. Call wait if you need the answer now.',
      ),
      tool(
        'peers_send',
        '{"to":"acp:custom-1","message":"ping"}',
        'a2 is with Goose v1.2 (acp:custom-1/s1). Call wait if you need the answer now.',
      ),
    ]);
    expect(lines[0].message.address, 'room/r1/codex@k3f9a');
    expect(lines[1].message.address, 'acp:custom-1/s1');
    expect(lines[1].message.label, 'Goose v1.2');
  });

  test('an ask handed over again is one line; notes are each their own', () {
    const ask = 'a3 from Codex (codex/1), another agent working for the same person:\n\nwhich branch?';
    final lines = peerTalkOf([
      tool('peers_wait', '1', ask),
      tool('peers_wait', '2', '$ask\n\nA note from DSH (dsh/s1):\none'),
      tool('peers_wait', '3', 'A note from DSH (dsh/s1):\ntwo'),
    ]);
    expect([for (final line in lines) line.message.text], ['which branch?', 'one', 'two']);
  });

  test('an answer names whom it went to, also when the ask came before this turn', () {
    final line = peerTalkOf([
      tool('peers_send', '{"reply_to":"a3","message":"main"}', 'a3 is answered, back to Codex (codex/1).'),
    ]).single;
    expect((line.message.kind, line.message.address, line.message.label), (PeerMessageKind.answer, 'codex/1', 'Codex'));
  });

  test('the tools are known by their own name, also when an ACP agent only gives a title', () {
    ToolChatItem call(String name, {String? title}) {
      final transcript = AgentTranscript()
        ..apply([
          {'type': 'turn.start', 'turn': 1, 'time': 1},
          {
            'type': 'tool.call',
            'callId': 'c',
            'seq': 1,
            'turn': 1,
            'name': name,
            'argsJson': '{"to":"codex","message":"hi"}',
            'time': 2,
            if (title != null) 'presentation': {'card': 'generic', 'title': title},
          },
        ]);
      return transcript.items.whereType<ToolChatItem>().single;
    }

    expect(call('mcp__peers__send').name, 'peers_send');
    expect(call('other', title: 'mcp__peers__work').name, 'peers_work');
    expect(call('other', title: 'list_agents').name, isNot(startsWith('peers')));
  });

  test("a person's own words are left alone", () {
    expect(read('a2 from Codex (codex/1), another agent working for the same person:\n\nhi', id: '8f1'), isEmpty);
  });
}
