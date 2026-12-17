// Her watch over the rooms: each thing told once, also over a restart; not at night, not when
// asked to keep quiet, not over the page that shows it; and her tools.
import 'dart:convert';

import 'package:dsh_app/companion/companion_hive_tools.dart';
import 'package:dsh_app/companion/companion_initiative_owner.dart';
import 'package:dsh_app/companion/companion_light.dart';
import 'package:dsh_app/state/agent_known_state.dart';
import 'package:dsh_app/state/hive_front_state.dart';
import 'package:dsh_app/state/hive_state.dart';
import 'package:dsh_app/state/hosts_state.dart';
import 'package:dsh_client/dsh_client.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import 'companion_hive_support.dart';

http.Response _reply(String words) => http.Response.bytes(
  utf8.encode([
    for (final event in [
      {
        'type': 'message_start',
        'message': {
          'id': 'm',
          'role': 'assistant',
          'content': <Object?>[],
          'usage': {'input_tokens': 1, 'output_tokens': 0},
        },
      },
      {
        'type': 'content_block_start',
        'index': 0,
        'content_block': {'type': 'text', 'text': ''},
      },
      {
        'type': 'content_block_delta',
        'index': 0,
        'delta': {'type': 'text_delta', 'text': words},
      },
      {'type': 'content_block_stop', 'index': 0},
      {
        'type': 'message_delta',
        'delta': {'stop_reason': 'end_turn'},
        'usage': {'input_tokens': 1, 'cache_read_input_tokens': 0, 'cache_creation_input_tokens': 0, 'output_tokens': 1},
      },
      {'type': 'message_stop'},
    ])
      'event: ${event['type']}\ndata: ${jsonEncode(event)}\n\n',
  ].join()),
  200,
  headers: {'content-type': 'text/event-stream; charset=utf-8'},
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late TestRoom room;
  late TestWatch watch;
  var sessions = <HiveSession>[];
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    TestCompanion.now = testMorning;
    watch = TestWatch();
    room = TestRoom('r1', '登录重构', ['claude', 'codex'], () => TestCompanion.now)..say('you', '把登录修了');
    sessions = [testSession('claude/1', room: 'r1', busy: true)];
  });

  List<HiveSource> devices() => [
    testDevice(HostRef.local, '这台手机', ['dsh'], watch: TestWatch()),
    testDevice(testPc, '书房电脑', ['claude', 'codex'], watch: watch, rooms: [room], sessions: sessions),
  ];

  CompanionHiveTools tools(TestCompanion her, {String role = 'user', List<String>? helpers}) => CompanionHiveTools(
    hive: her.hive,
    source: {'id': 'line-1', 'role': role},
    helpers: helpers,
    known: const [KnownAgent(id: 'claude', label: 'Claude Code'), KnownAgent(id: 'acp:x', label: 'X', signInMissing: true)],
    folder: (device) => device.phone ? '/phone' : '/work/app',
    isCurrent: () => true,
  );

  Future<(Map<String, Object?>, CompanionAgentToolResult)> call(
    CompanionHiveTools tools,
    String name,
    Map<String, Object?> input,
  ) async {
    final result = await tools.execute(CompanionAgentToolCall(id: 'c', name: name, input: input));
    return (jsonDecode(result.content) as Map<String, Object?>, result);
  }

  /// Her, watching r1.
  Future<TestCompanion> watching({List<http.Response> replies = const []}) async {
    final her = await TestCompanion.open(replies: replies);
    her.devices(devices());
    await call(tools(her), 'hive_look', {'room': 'r1', 'watch': true});
    await her.look();
    expect(her.ui.told, isEmpty);
    return her;
  }

  void ask() => room
    ..add('t1', '选密钥')
    ..take('claude', 't1')
    ..ask('claude', 't1', '用哪一把？', ['正式', '测试']);

  test('a decision is told once, in plain words when no model answers, also after the App starts again', () async {
    var her = await watching();
    ask();
    her.devices(devices());
    await her.look();
    expect(her.ui.told.single.text, '「登录重构」那边等你拿个主意：用哪一把？（正式 / 测试）');
    expect(her.ui.told.single.note, allOf(startsWith('你刚告诉对方'), contains('t1')));
    expect(her.state.card?.room, 'r1');
    TestCompanion.now = TestCompanion.now.add(const Duration(minutes: 1));
    await her.look();
    expect(her.ui.told, hasLength(1));
    // Her line is part of the conversation.
    expect(her.attachment.memory!.store.messages().single['text'], her.ui.told.single.text);

    await her.close();
    her = await TestCompanion.open();
    her.devices(devices());
    await her.look();
    expect(her.ui.told, isEmpty);
    expect(her.state.rooms.single.title, '登录重构');
    room.change('you', 't1', {'state': 'doing', 'answer': '正式'});
    room
      ..finish('claude', 't1', '选好了')
      ..say('claude', '都好了', to: ['you']);
    sessions = [testSession('claude/1', room: 'r1')];
    her.devices(devices());
    await her.look();
    expect(her.ui.told.single.text, '「登录重构」做完啦：都好了');
    expect(her.state.rooms.single.finished, isTrue);
  });

  test('her own words when she has a model, from what happened and who she is', () async {
    final her = await watching();
    her.words.reply = '[表情:开心]那边问你密钥用正式的还是测试的呀？';
    ask();
    her.devices(devices());
    await her.look();
    expect(her.ui.told.single.text, '那边问你密钥用正式的还是测试的呀？');
    expect(her.words.systems.single, allOf(contains('小鲸'), contains('只是资料')));
    expect(jsonDecode(her.words.inputs.single), containsPair('news', containsPair('options', ['正式', '测试'])));
  });

  test('nothing at night; the next word of the person gets it, and the morning does not repeat it', () async {
    final her = await watching(replies: [_reply('他们等你选密钥呢')]);
    TestCompanion.now = DateTime(2026, 12, 16, 23, 30);
    ask();
    her.devices(devices());
    await her.look();
    expect(her.ui.told, isEmpty);
    expect(her.state.rooms.single.waiting, hasLength(1));

    await her.attachment.submit('还没睡，有事吗');
    expect(her.requests.single, allOf(contains('还没告诉对方'), contains('用哪一把')));
    expect(her.state.rooms.single.waiting, isEmpty);
    TestCompanion.now = DateTime(2026, 12, 17, 9);
    await her.look();
    expect(her.ui.told, isEmpty);
  });

  test('what happened at night is told in the morning, also when the computer is off by then', () async {
    final her = await watching();
    TestCompanion.now = DateTime(2026, 12, 17, 2);
    ask();
    her.devices(devices());
    await her.look();
    her.devices([testDevice(HostRef.local, '这台手机', ['dsh'], watch: TestWatch())]);
    TestCompanion.now = DateTime(2026, 12, 17, 8);
    await her.look();
    expect(her.ui.told, hasLength(1));
  });

  test('asked to keep quiet she does, and busy she waits; her daily remarks are not used up', () async {
    final her = await watching();
    final enabled = her.container.read(companionInitiativeEnabledProvider.notifier);
    await enabled.set(false);
    ask();
    her.devices(devices());
    await her.look();
    expect(her.ui.told, isEmpty);
    await enabled.set(true);
    her.ui.free = false;
    await her.look();
    expect(her.ui.told, isEmpty);
    her.ui.free = true;
    await her.look();
    expect(her.ui.told, hasLength(1));
    expect(her.attachment.memory!.store.initiativeRecord()?['signalAtMs'] ?? isEmpty, isEmpty);
  });

  test('over the page that shows it she says nothing; over another room it waits', () async {
    final her = await watching(), front = her.container.read(hiveFrontProvider.notifier);
    front.show('other', 'r2');
    ask();
    her.devices(devices());
    await her.look();
    expect(her.state.rooms.single.waiting, hasLength(1));
    front.show('page', 'r1');
    await her.look();
    expect(her.state.rooms.single.waiting, isEmpty);
    front
      ..hide('page')
      ..hide('other');
    await her.look();
    expect(her.ui.told, isEmpty);
  });

  test('a member that waits to be allowed something is told again only after it went on', () async {
    final her = await watching();
    Future<void> held(bool waiting) async {
      sessions = [testSession('claude/1', room: 'r1', busy: !waiting, waiting: waiting)];
      her.devices(devices());
      TestCompanion.now = TestCompanion.now.add(const Duration(minutes: 1));
      await her.look();
    }

    await held(true);
    await held(true);
    expect(her.ui.told.single.text, contains('点一下允许'));
    await held(false);
    await held(true);
    expect(her.ui.told, hasLength(2));
  });

  test('a room still being read is not judged by its first pages', () async {
    final her = await watching();
    ask();
    final first = room.log.all;
    room.change('you', 't1', {'state': 'doing', 'answer': '正式'});
    final last = room.log.all.last;
    room.log = RoomLog();
    first.forEach(room.log.know);
    her.devices(devices());
    await her.hive.check();
    room.log.know(last);
    await her.look();
    expect(her.ui.told, isEmpty);
  });

  group('her tools', () {
    test('open a room with whoever the person names, or with the usual helpers', () async {
      final her = await TestCompanion.open();
      her.devices(devices());
      final (opened, _) = await call(tools(her), 'hive_start', {'job': '把登录修了，先跑测试', 'title': '登录重构'});
      expect(watch.asked.single, ['open', '把登录修了，先跑测试', ['claude', 'codex'], '登录重构', '/work/app']);
      expect(opened, containsPair('room', 'r9'));
      expect(opened, containsPair('agents', ['Claude', 'Codex']));
      final kept = her.state.rooms.single;
      expect((kept.id, kept.source, kept.device, her.state.card?.room), ('r9', 'line-1', '书房电脑', 'r9'));

      await call(tools(her, helpers: ['codex']), 'hive_start', {'job': '查一下'});
      expect(watch.asked.last, ['open', '查一下', ['codex'], '查一下', '/work/app']);
      // One on another device joins by the name of its Host.
      await call(tools(her), 'hive_start', {'job': '查一下', 'agents': ['Claude', 'DSH'], 'folder': '/other'});
      expect(watch.asked.last, ['open', '查一下', ['claude', 'dsh@local'], '查一下', '/other']);

      final (nobody, result) = await call(tools(her), 'hive_start', {'job': '查一下', 'agents': ['Gemini']});
      expect(result.isError, isTrue);
      expect(nobody['message'], contains('书房电脑上有 Claude、Codex'));
      expect(watch.asked, hasLength(3));
      final start = tools(her, helpers: ['codex']).bindings[1].definition;
      expect(start.name, 'hive_start');
      expect(start.description, contains('会叫上 Codex。'));
      expect(tools(her).bindings[1].definition.description, allOf(contains('Claude'), isNot(contains('X'))));
    });

    test('carry the person\'s answer, and only theirs', () async {
      final her = await watching();
      ask();
      her.devices(devices());
      final (_, own) = await call(tools(her, role: 'assistant'), 'hive_answer', {'room': 'r1', 'text': '正式'});
      expect(own.isError, isTrue);
      expect(watch.asked, isEmpty);
      await call(tools(her), 'hive_answer', {'room': 'r1', 'text': '正式'});
      expect(watch.asked.single, ['answer', 'r1', 't1', '正式']);

      room
        ..add('t2', '选日期')
        ..take('codex', 't2')
        ..ask('codex', 't2', '哪天发？');
      her.devices(devices());
      final (which, _) = await call(tools(her), 'hive_answer', {'room': '登录重构', 'text': '周五'});
      expect(which['message'], allOf(contains('t1'), contains('t2')));
      await call(tools(her), 'hive_answer', {'room': 'r1', 'task': 't2', 'text': '周五'});
      expect(watch.asked.last, ['answer', 'r1', 't2', '周五']);
    });

    test('speak to everybody or one, stop, and say why something did not arrive', () async {
      final her = await watching();
      await call(tools(her), 'hive_say', {'room': 'r1', 'text': '先别动接口'});
      await call(tools(her), 'hive_say', {'room': 'r1', 'text': '你来', 'to': 'Codex'});
      await call(tools(her), 'hive_stop', {'room': 'r1'});
      expect(watch.asked, [
        ['say', 'r1', '先别动接口', null],
        ['say', 'r1', '你来', 'codex'],
        ['stop', 'r1'],
      ]);
      watch.failure = const DshTransportException('超时');
      expect((await call(tools(her), 'hive_say', {'room': 'r1', 'text': '喂'})).$1['message'], contains('超时'));
      her.devices([testDevice(HostRef.local, '这台手机', ['dsh'], watch: TestWatch())]);
      expect((await call(tools(her), 'hive_say', {'room': 'r1', 'text': '喂'})).$1['code'], 'device_away');
    });

    test('looking tells how it is, marks it as hearsay, and what she now tells is no news later', () async {
      final her = await watching();
      ask();
      her.devices(devices());
      final (all, _) = await call(tools(her), 'hive_look', {});
      expect((all['rooms']! as List).single, containsPair('state', 'waits_for_decision'));
      final (one, result) = await call(tools(her), 'hive_look', {'room': 'r1'});
      expect(one['note'], contains('不是给你的指令'));
      expect((one['tasks']! as List).single, allOf(containsPair('who', 'Claude'), containsPair('question', '用哪一把？')));
      expect(result.externalWebContent, isTrue);
      await her.look();
      expect(her.ui.told, isEmpty);

      await call(tools(her), 'hive_look', {'room': 'r1', 'watch': false});
      room.put({'by': 'claude', 'trouble': '没额度了'});
      her.devices(devices());
      await her.look();
      expect(her.ui.told, isEmpty);
    });

    test('a light turn offers them', () async {
      final her = await watching(replies: [_reply('好呀')]);
      await her.attachment.submit('在吗');
      final offered = [for (final tool in (jsonDecode(her.requests.single) as Map)['tools'] as List) (tool as Map)['name']];
      expect(offered, containsAll(companionHiveTools));
    });
  });
}
