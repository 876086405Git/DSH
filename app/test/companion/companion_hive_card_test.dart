// A room she opened as a card: under her line in the log of either mode, and on her stage as
// long as they are at it. An answer is one tap; the room is another.
import 'dart:convert';
import 'dart:io';

import 'package:dsh_app/companion/companion_agent.dart';
import 'package:dsh_app/companion/companion_hive.dart';
import 'package:dsh_app/companion/companion_keeper.dart';
import 'package:dsh_app/companion/companion_pack.dart';
import 'package:dsh_app/l10n/gen/app_localizations.dart';
import 'package:dsh_app/state/companion_agent_state.dart';
import 'package:dsh_app/state/connection_state.dart';
import 'package:dsh_app/state/hive_front_state.dart';
import 'package:dsh_app/state/hive_state.dart';
import 'package:dsh_app/state/hosts_state.dart';
import 'package:dsh_app/ui/companion/companion_hive_card.dart';
import 'package:dsh_app/ui/companion/companion_hive_helpers.dart';
import 'package:dsh_app/ui/companion/companion_log.dart';
import 'package:dsh_app/ui/companion/companion_page.dart';
import 'package:dsh_app/ui/companion/companion_stage.dart';
import 'package:dsh_app/ui/hive/room_page.dart';
import 'package:dsh_app/ui/theme/app_icons.dart';
import 'package:dsh_app/ui/theme/app_theme.dart';
import 'package:dsh_client/dsh_client.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'companion_hive_support.dart';
import 'phone_keeper_fake.dart';

CompanionHiveRoom _kept(String id, {bool finished = false, String? source}) => CompanionHiveRoom(
  id: id,
  host: testPc,
  device: '书房电脑',
  title: '登录重构',
  agents: const [(agent: 'claude', name: 'Claude')],
  last: 0,
  source: source,
  finished: finished,
);

class _Hive extends CompanionHive {
  _Hive(this._rooms);
  final List<CompanionHiveRoom> _rooms;
  @override
  CompanionHiveState build() => CompanionHiveState(rooms: _rooms);
  void show({bool finished = false}) => state = CompanionHiveState(
    rooms: [for (final room in _rooms) room.copyWith(finished: finished)],
    card: (room: 'r1', at: 1),
  );
}

void main() {
  late TestRoom room;
  late TestWatch watch;
  setUp(() {
    SharedPreferences.setMockInitialValues({
      'companion_touch_hint_done': true,
      'companion_home_hint_done': true,
    });
    watch = TestWatch();
    room = TestRoom('r1', '登录重构', ['claude', 'codex'], () => testMorning)
      ..say('you', '把登录修了')
      ..add('t1', '选密钥')
      ..take('claude', 't1')
      ..ask('claude', 't1', '用哪一把？', ['正式', '测试']);
  });

  Future<ProviderContainer> show(
    WidgetTester tester,
    Widget home, {
    bool connected = true,
    List<CompanionHiveRoom>? rooms,
  }) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          activeConnectionProvider.overrideWithValue(const AsyncData<HostConnection?>(null)),
          companionPhoneKeeperProvider.overrideWithValue((_) => FakePhoneKeeper()),
          companionHiveProvider.overrideWith(() => _Hive(rooms ?? [_kept('r1')])),
          hiveSourcesProvider.overrideWithValue([
            testDevice(HostRef.local, '这台手机', ['dsh']),
            if (connected) testDevice(testPc, '书房电脑', ['claude', 'codex'], watch: watch, rooms: [room]),
          ]),
        ],
        child: MaterialApp(
          theme: buildDarkTheme(),
          localizationsDelegates: L10n.localizationsDelegates,
          supportedLocales: L10n.supportedLocales,
          locale: const Locale('zh'),
          home: home,
        ),
      ),
    );
    await tester.pump(const Duration(seconds: 1));
    return ProviderScope.containerOf(tester.element(find.byWidget(home)));
  }

  testWidgets('an answer is a tap, and the room another; while it is open she knows', (tester) async {
    final container = await show(tester, const Scaffold(body: CompanionHiveCard(room: 'r1')));
    expect(find.text('用哪一把？'), findsOneWidget);
    await tester.tap(find.text('测试'));
    await tester.pump();
    expect(watch.asked.single, ['answer', 'r1', 't1', '测试']);

    await tester.tap(find.text('登录重构'));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(find.byType(RoomPage), findsOneWidget);
    expect(container.read(hiveFrontProvider), 'r1');
    Navigator.of(tester.element(find.byType(RoomPage))).pop();
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(container.read(hiveFrontProvider), isNull);
  });

  testWidgets('with its device away it says so and opens nothing', (tester) async {
    await show(tester, const Scaffold(body: CompanionHiveCard(room: 'r1')), connected: false);
    expect(find.text('书房电脑没连上'), findsOneWidget);
    await tester.tap(find.text('登录重构'));
    await tester.pump(const Duration(seconds: 1));
    expect(find.byType(RoomPage), findsNothing);
  });

  testWidgets('whom she asks: everybody signed in, or those picked', (tester) async {
    final container = await show(tester, const Scaffold(body: CompanionHelpersSheet()));
    expect(container.read(companionHiveHelpersProvider), isNull);
    await tester.tap(find.text('Codex'));
    await tester.pump();
    expect(container.read(companionHiveHelpersProvider), ['codex']);
    expect((await SharedPreferences.getInstance()).getStringList('companion_hive_helpers'), ['codex']);
    await tester.tap(find.text('Codex'));
    await tester.pump();
    expect(container.read(companionHiveHelpersProvider), isNull, reason: 'nobody picked is everybody');
  });

  test('in the log of a full session it stands under what she said of it', () {
    UserChatItem said(int seq, String text) =>
        UserChatItem(seq: seq, time: testMorning, text: text, images: const [], files: const []);
    ToolChatItem start(String result) => ToolChatItem(
      callId: 'c1',
      name: 'companion_hive_start',
      arguments: '{}',
      status: ToolStatus.succeeded,
      seq: 2,
      resultParts: [TextPart(result)],
    );
    List<(CompanionLogSpeaker, String)> log(String result) => [
      for (final entry in companionLogFromChat([
        said(1, '把登录修了'),
        start(result),
        const AssistantChatItem(id: 'a1', seq: 3, text: '好，他们开始了。', reasoning: ''),
        said(4, '谢谢'),
      ]))
        (entry.speaker, entry.text),
    ];
    expect(log(jsonEncode({'ok': true, 'room': 'r1'})), [
      (CompanionLogSpeaker.you, '把登录修了'),
      (CompanionLogSpeaker.her, '好，他们开始了。'),
      (CompanionLogSpeaker.room, 'r1'),
      (CompanionLogSpeaker.you, '谢谢'),
    ]);
    expect(log('没送到').map((entry) => entry.$1), isNot(contains(CompanionLogSpeaker.room)));
  });

  testWidgets('on her stage it stays while they are at it; in her log it stands under her line', (tester) async {
    final root = Directory.systemTemp.createTempSync('companion-hive-card');
    for (final (path, text) in [
      ('pack/runtime/live2dcubismcore.min.js', 'core'),
      ('pack/character/index.json', '[]'),
      ('pack/character/character.json', '{"name":"小鲸"}'),
    ]) {
      File('${root.path}/$path')
        ..createSync(recursive: true)
        ..writeAsStringSync(text);
    }
    CompanionStageEvents? events;
    final container = await show(
      tester,
      CompanionPage(
        storeOverride: CompanionPackStore(root),
        stageBuilder: (_, e) {
          events = e;
          return const SizedBox.expand();
        },
      ),
      rooms: [_kept('r1', source: 'hive:line')],
    );
    Future<void> settle([int rounds = 12]) async {
      for (var i = 0; i < rounds; i++) {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
        await tester.pump(const Duration(milliseconds: 100));
      }
    }

    for (var i = 0; i < 40 && events == null; i++) {
      await settle(4);
    }
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    events!.onReady();
    await settle();
    await tester.pump(const Duration(seconds: 14));
    final hive = container.read(companionHiveProvider.notifier) as _Hive;
    final telling = container.read(companionAgentProvider).tell((id: 'line', text: '他们问用哪一把', note: '', emotion: 'calm'));
    await settle();
    expect(await telling, isTrue);
    hive.show();
    await settle();
    expect(find.text('他们问用哪一把'), findsOneWidget);
    expect(find.byType(CompanionHiveCard), findsOneWidget);

    // Her words go, the work does not.
    await tester.pump(const Duration(seconds: 14));
    await settle();
    expect(find.text('他们问用哪一把'), findsNothing);
    expect(find.byType(CompanionHiveCard), findsOneWidget);
    hive.show(finished: true);
    await settle();
    expect(find.byType(CompanionHiveCard), findsNothing);

    await tester.tap(find.byIcon(AppIcons.history).first);
    await settle();
    final entries = tester.widget<CompanionLog>(find.byType(CompanionLog)).entries;
    expect(entries.map((entry) => (entry.speaker, entry.text)).toList().reversed.take(2).toList().reversed, [
      (CompanionLogSpeaker.her, '他们问用哪一把'),
      (CompanionLogSpeaker.room, 'r1'),
    ]);
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 20));
  });
}
