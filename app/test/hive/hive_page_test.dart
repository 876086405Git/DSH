// The hive page and a room in a person's hands.
import 'dart:async';
import 'dart:convert';

import 'package:dsh_app/desktop/platform.dart';
import 'package:dsh_app/state/agent_backend_state.dart'
    show AgentBackendChoiceController, agentBackendChoiceProvider, agentNewChatCwdProvider;
import 'package:dsh_app/state/attachments.dart';
import 'package:dsh_app/state/hive_state.dart';
import 'package:dsh_app/state/hosts_state.dart';
import 'package:dsh_app/state/settings_state.dart';
import 'package:dsh_app/ui/hive/hive_files.dart';
import 'package:dsh_app/ui/hive/hive_key.dart';
import 'package:dsh_app/ui/hive/hive_panel.dart';
import 'package:dsh_app/ui/hive/hive_map.dart';
import 'package:dsh_app/ui/hive/hive_page.dart';
import 'package:dsh_app/ui/hive/hive_timeline.dart';
import 'package:dsh_app/ui/hive/room_page.dart';
import 'package:dsh_app/ui/hive/hive_recipient.dart';
import 'package:dsh_app/ui/hive/room_dock.dart';
import 'package:dsh_app/ui/hive/room_side.dart';
import 'package:dsh_client/dsh_client.dart';
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../chat/support/harness.dart';
import 'hive_sample.dart';

class _More extends Notifier<int> {
  @override
  int build() => 0;

  void tell() => state++;
}

final _more = NotifierProvider<_More, int>(_More.new);

class _Settings extends SettingsController {
  _Settings(this.across);

  final bool across;

  @override
  AppSettings build() => AppSettings(loaded: true, hiveAcross: across);
}

/// An agent among those who may join a new room.
Finder joins(String name) => find.descendant(of: find.byKey(const ValueKey('new-room-who')), matching: find.text(name));

/// What a room was opened with.
class _Watch extends HiveWatch {
  _Watch({HiveHostView? initial}) : super(AgentChannel(() => throw const DshClosedException('a test'))) {
    if (initial != null) view = initial;
  }

  final opened = <(List<String>, bool, Map<String, String>)>[];

  /// Who was to start, room by room.
  final first = <List<String>>[];

  @override
  Future<String> openRoom({
    required String text,
    required List<String> agents,
    String? title,
    String? cwd,
    Map<String, String> folders = const {},
    Map<String, String> modes = const {},
    bool each = false,
    List<String> first = const [],
  }) async {
    this.first.add(first);
    opened.add((agents, each, folders));
    return 'r9';
  }
}

/// What was answered through the hive.
class _Asked extends HiveWatch {
  _Asked(this.given) : super(AgentChannel(() => throw const DshClosedException('a test')));

  final List<(String, String, String?)> given;

  @override
  Future<void> answerAsk(String session, String ask, {String? option, String? text}) async =>
      given.add((session, ask, option));
}

/// What was said in a room, and how much came with it.
class _Said extends HiveWatch {
  _Said(this.said, [this.gate]) : super(AgentChannel(() => throw const DshClosedException('a test')));

  final List<(String, int, String)> said;
  final Completer<void>? gate;

  @override
  Future<void> say(String room, String text, {String? to, List<HiveAttachment> attachments = const []}) async {
    said.add((room, attachments.length, text));
    await gate?.future;
  }
}

/// Hands over one small picture.
class _Picker implements AttachmentPicker {
  _Picker([this.gate]);
  final Completer<void>? gate;

  @override
  Future<List<DraftAttachment>> pickImages({required int limit}) async {
    await gate?.future;
    return [DraftAttachment(name: 'shot.png', bytes: base64Decode(_png), mediaType: 'image/png')];
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

const _png = 'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg==';

/// Down the page until [what] is there to be seen.
Future<void> reach(WidgetTester tester, Finder what) async {
  await tester.dragUntilVisible(what, find.byType(CustomScrollView).first, const Offset(0, -160));
  await tester.pump(const Duration(milliseconds: 300));
}

void main() {
  setUpAll(loadTestFonts);

  Future<void> open(
    WidgetTester tester,
    Widget home, {
    bool quiet = false,
    Locale locale = const Locale('zh', 'CN'),
    double scale = 1,
    bool still = false,
    List<HiveSource>? sources,
    bool across = true,
    List<Override> more = const [],
  }) async {
    usePhoneView(tester);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          hiveSourcesProvider.overrideWith((ref) => sources?.toList() ?? hiveSample(quiet: quiet, more: ref.watch(_more))),
          settingsProvider.overrideWith(() => _Settings(across)),
          hiveClockProvider.overrideWithValue(() => hiveNow),
          agentNewChatCwdProvider.overrideWithValue('/work/dsh-app'),
          ...more,
        ],
        child: MaterialApp(
          theme: testTheme(Brightness.light),
          locale: locale,
          supportedLocales: const [Locale('zh', 'CN'), Locale('en')],
          localizationsDelegates: GlobalMaterialLocalizations.delegates,
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(scale), disableAnimations: still),
            child: child!,
          ),
          home: home,
        ),
      ),
    );
    await run(tester, 300);
  }

  testWidgets('a hive at rest draws nothing more', (tester) async {
    await open(tester, const HivePage(), quiet: true);
    await run(tester, 2000);
    expect(SchedulerBinding.instance.transientCallbackCount, 0);
    expect(find.text('书房电脑'), findsOneWidget);
    expect(find.text('还没有一起做过事'), findsOneWidget);
  });

  testWidgets('with animations off news simply is there', (tester) async {
    await open(tester, const HivePage(), still: true);
    ProviderScope.containerOf(tester.element(find.byType(HiveMap))).read(_more.notifier).tell();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    expect(find.text('我看过了，这样改没问题。'), findsOneWidget, reason: 'over the map');
    await run(tester, 4000);
    expect(find.text('我看过了，这样改没问题。'), findsNothing);
    // And it stays in the list, further down the page.
    await reach(tester, find.text('我看过了，这样改没问题。'));
    expect(find.text('我看过了，这样改没问题。'), findsOneWidget);
  });

  testWidgets('a cell opens what it is about, its room is one tap away', (tester) async {
    await open(tester, const HivePage());
    final semantics = tester.ensureSemantics();
    await tester.tap(find.bySemanticsLabel(RegExp('^Codex，书房电脑，补登录测试')));
    await run(tester, 600);
    expect(find.text('测出错重试'), findsOneWidget);
    expect(find.text('进入对话'), findsOneWidget, reason: 'the first thing the panel offers');
    await tester.tap(find.byTooltip('关闭'));
    await run(tester, 600);
    // Who is at work is named under the map, with what it does.
    expect(find.text('编辑 login_test.dart'), findsWidgets);
    await reach(tester, find.text('登录重构'));
    await tester.drag(find.text('登录重构'), const Offset(-260, 0));
    await run(tester, 600);
    await tester.tap(find.text('发版检查'));
    await run(tester, 900);
    expect(find.byType(RoomPage), findsOneWidget);
    expect(find.text('正式密钥'), findsOneWidget);
    semantics.dispose();
  });

  testWidgets('the cell in hand, tapped again, is entered; from there one step leads back to the hive as it was', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    final semantics = tester.ensureSemantics();
    await open(
      tester,
      Builder(
        builder: (context) =>
            TextButton(onPressed: () => Navigator.of(context).push(HivePage.route()), child: const Text('chat')),
      ),
    );
    await tester.tap(find.text('chat'));
    await run(tester, 600);
    final codex = find.bySemanticsLabel(RegExp('^Codex，书房电脑，补登录测试'));
    await tester.tap(codex);
    await run(tester, 600);
    expect(find.byType(HivePage), findsOneWidget);
    await tester.tap(codex);
    await run(tester, 900);
    // Its conversation lies over the hive, which is still there under it.
    expect(find.byType(HiveOver), findsOneWidget);
    expect(find.byType(HivePage, skipOffstage: false), findsOneWidget);
    await tester.tap(find.text('蜂巢').last);
    await run(tester, 900);
    expect(find.byType(HiveOver), findsNothing);
    expect(find.text('测出错重试'), findsOneWidget, reason: 'the panel that was open is open');
    semantics.dispose();
  });

  testWidgets('a room takes agents from any device, each on their own when asked', (tester) async {
    final watch = _Watch();
    await open(tester, const HivePage(), sources: hiveSampleAcross(watch: watch));
    await tester.tap(find.byTooltip('拉一个群'));
    await run(tester, 600);
    await tester.enterText(find.byType(TextField).last, '这样改安全吗？');
    await tester.tap(find.text('各想各的'));
    await run(tester, 200);
    for (final tapped in ['Antigravity', 'DSH']) {
      await tester.ensureVisible(joins(tapped));
      await tester.tap(joins(tapped));
      await run(tester, 200);
    }
    await run(tester, 400);
    expect(find.text('别的设备上用同名的文件夹，没有就用主目录'), findsOneWidget);
    await tester.ensureVisible(find.text('开始'));
    await tester.tap(find.text('开始'));
    await run(tester, 600);
    expect(watch.opened.single.$1, ['claude', 'codex', 'dsh@phone']);
    expect(watch.opened.single.$2, isTrue);
    expect(find.byType(RoomPage), findsOneWidget);
  });

  testWidgets('who starts on it is the first who joins, or those the person picks', (tester) async {
    final watch = _Watch();
    await open(tester, const HivePage(), sources: hiveSampleAcross(watch: watch));
    await tester.tap(find.byTooltip('拉一个群'));
    await run(tester, 600);
    await tester.enterText(find.byType(TextField).last, '把登录重做一下');
    await run(tester, 200);
    expect(find.text('由谁开头'), findsOneWidget);
    expect(find.textContaining('Claude 先看怎么分，别的来认领'), findsOneWidget);
    Finder starts(String name) =>
        find.descendant(of: find.byKey(const ValueKey('new-room-first')), matching: find.text(name));
    await tester.ensureVisible(starts('Codex'));
    await tester.tap(starts('Codex'));
    await run(tester, 400);
    expect(find.textContaining('Claude 先看怎么分，Codex 同时开始熟悉情况'), findsOneWidget);
    await tester.tap(starts('Claude'));
    await run(tester, 300);
    expect(find.textContaining('Codex 先看怎么分，别的来认领'), findsOneWidget);
    // The only one left cannot be taken out.
    await tester.tap(starts('Codex'));
    await run(tester, 300);
    expect(find.textContaining('Codex 先看怎么分，别的来认领'), findsOneWidget);
    await tester.tap(starts('Claude'));
    await run(tester, 300);
    await tester.ensureVisible(find.text('开始'));
    await tester.tap(find.text('开始'));
    await run(tester, 600);
    expect(watch.opened.single.$1, ['claude', 'codex', 'acp:agy']);
    expect(watch.first.single, ['claude', 'codex']);
  });

  testWidgets('with devices kept apart a room stays on one of them', (tester) async {
    final watch = _Watch();
    await open(tester, const HivePage(), sources: hiveSampleAcross(watch: watch), across: false);
    await tester.tap(find.byTooltip('拉一个群'));
    await run(tester, 600);
    await tester.enterText(find.byType(TextField).last, '看看');
    await tester.tap(joins('DSH'));
    await run(tester, 400);
    await tester.ensureVisible(find.text('开始'));
    await tester.tap(find.text('开始'));
    await run(tester, 600);
    expect(watch.opened.single.$1, ['dsh']);
  });

  testWidgets('what an agent waits to be allowed is answered from the hive and from its room', (tester) async {
    final given = <(String, String, String?)>[];
    final sources = hiveSample(asking: true);
    final watched = [
      for (final source in sources)
        HiveSource(
          host: source.host,
          name: source.name,
          phone: source.phone,
          view: source.view,
          client: source.client,
          watch: source.watch == null ? null : _Asked(given),
        ),
    ];
    await open(tester, const HivePage(), sources: watched);
    expect(find.text('等你决定'), findsWidgets);
    expect(find.text('flutter test test/auth/login_controller_test.dart'), findsOneWidget);
    await tester.tap(find.text('允许'));
    await run(tester, 300);
    expect(given, [('claude/1', 'p1', 'a')]);

    await reach(tester, find.text('登录重构'));
    await tester.tap(find.text('登录重构'));
    await run(tester, 900);
    expect(find.byType(RoomPage), findsOneWidget);
    await tester.tap(find.text('拒绝'));
    await run(tester, 300);
    expect(given.last, ('claude/1', 'p1', 'c'));
  });

  List<HiveSource> withFiles(_Said watch) => [
    for (final source in hiveSample())
      HiveSource(
        host: source.host,
        name: source.name,
        phone: source.phone,
        client: source.client,
        watch: source.watch == null ? null : watch,
        view: HiveHostView(
          id: source.view.id,
          name: source.view.name,
          agents: source.view.agents,
          sessions: source.view.sessions,
          rooms: source.view.rooms,
          talk: source.view.talk,
          attachments: (maxFiles: 6, maxFileBytes: 2 << 20, maxMessageBytes: 5 << 19),
        ),
      ),
  ];

  testWidgets('pictures go with the words from the + at the composer, and alone too', (tester) async {
    final said = <(String, int, String)>[];
    await open(
      tester,
      const RoomPage(room: 'r1'),
      sources: withFiles(_Said(said)),
      more: [attachmentPickerProvider.overrideWithValue(_Picker())],
    );
    await tester.tap(find.byTooltip('加图片或文件'));
    await run(tester, 600);
    await tester.tap(find.text('图片'));
    await run(tester, 800);
    expect(find.byTooltip('发送'), findsOneWidget);
    await tester.tap(find.byTooltip('发送'));
    await run(tester, 500);
    expect(said, [('r1', 1, '见附件')]);
    // The tray is empty again: another send has nothing to go with.
    await tester.tap(find.byTooltip('发送'));
    await run(tester, 300);
    expect(said, hasLength(1));
  });

  test('an explicit choice beats late preferences and writes to the selected computer', () async {
    const desk = HostRef.computer('desk'), other = HostRef.computer('other');
    final key = AgentBackendChoiceController.keyFor(desk), otherKey = AgentBackendChoiceController.keyFor(other);
    SharedPreferences.setMockInitialValues({key: 'codex', otherKey: 'dsh'});
    final container = ProviderContainer();
    addTearDown(container.dispose);
    final hosts = container.read(activeHostProvider.notifier);
    hosts.select(desk);
    await container.read(agentBackendChoiceProvider.notifier).select('claude');
    expect(container.read(agentBackendChoiceProvider), 'claude');
    final saving = container.read(agentBackendChoiceProvider.notifier).select('codex');
    hosts.select(other);
    container.read(agentBackendChoiceProvider);
    await saving;
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getString(key), 'codex');
    expect(prefs.getString(otherKey), 'dsh');
  });

  testWidgets('a room keeps its draft and selection across both layout changes', (tester) async {
    await open(tester, const RoomPage(room: 'r1'));
    TextEditingController input() => tester.widget<TextField>(find.byType(TextField).last).controller!;
    const draft = TextEditingValue(text: 'one two', selection: TextSelection(baseOffset: 2, extentOffset: 5));
    input().value = draft;
    for (final width in [1100.0, 940.0]) {
      tester.view.physicalSize = Size(width * 2, 1688);
      await run(tester, 500);
      expect(input().value, draft);
    }
  });

  Future<void> pick(WidgetTester tester) async {
    await tester.tap(find.byTooltip('加图片或文件'));
    await run(tester, 600);
    await tester.tap(find.text('图片'));
    await run(tester, 800);
  }

  testWidgets('a late receipt keeps the next words and only the newly added attachment', (tester) async {
    final gate = Completer<void>(), said = <(String, int, String)>[];
    await open(
      tester,
      const RoomPage(room: 'r1'),
      sources: withFiles(_Said(said, gate)),
      more: [attachmentPickerProvider.overrideWithValue(_Picker())],
    );
    await pick(tester);
    final input = find.byType(TextField).last;
    await tester.enterText(input, 'first');
    await tester.pump();
    await tester.tap(find.byTooltip('发送'));
    await run(tester, 200);
    await tester.enterText(input, 'first and more');
    await pick(tester);
    final files = tester.widget<HiveFileTray>(find.byType(HiveFileTray)).files;
    expect(files, hasLength(2));
    final newest = files.last;
    gate.complete();
    await run(tester, 400);
    expect(files, [newest]);
    expect(tester.widget<TextField>(input).controller!.text, 'first and more');
    await tester.tap(find.byTooltip('发送'));
    await run(tester, 400);
    expect(said, [('r1', 1, 'first'), ('r1', 1, 'first and more')]);
    expect(tester.widget<TextField>(input).controller!.text, isEmpty);
  });

  testWidgets('returning from the picker after leaving a room is ignored', (tester) async {
    final gate = Completer<void>();
    await open(
      tester,
      const RoomPage(room: 'r1'),
      sources: withFiles(_Said([])),
      more: [attachmentPickerProvider.overrideWithValue(_Picker(gate))],
    );
    await pick(tester);
    await tester.pumpWidget(const SizedBox());
    gate.complete();
    await tester.pump();
    expect(tester.takeException(), isNull);
  });

  testWidgets('a long device panel keeps its close button and follows the host, not the index', (tester) async {
    final desk = HiveSource(
      host: const HostRef.computer('desk'),
      name: 'Desk',
      phone: false,
      view: HiveHostView(
        id: 'desk',
        name: 'Desk',
        agents: [for (var i = 0; i < 25; i++) (id: 'a$i', label: 'Agent $i')],
        sessions: const [],
        rooms: const {},
        talk: const [],
      ),
    );
    final phone = hiveSample(quiet: true).first;
    final sources = [phone, desk];
    await open(tester, const HivePage(), sources: sources);
    final map = find.byType(HiveMap);
    final container = ProviderScope.containerOf(tester.element(map));
    tester.widget<HiveMap>(map).onPickDevice!(1);
    await run(tester, 600);
    final close = find.byTooltip('关闭').hitTestable();
    expect(close, findsOneWidget);
    final top = tester.getTopLeft(close);
    final list = find.descendant(of: find.byType(HivePanel), matching: find.byType(SingleChildScrollView));
    await tester.drag(list, const Offset(0, -400));
    await run(tester, 400);
    expect(tester.getTopLeft(close), top);
    sources.setAll(0, [desk, phone]);
    container.invalidate(hiveSourcesProvider);
    await run(tester, 400);
    expect(tester.widget<HivePanel>(find.byType(HivePanel)).device, 0);
    sources.removeAt(0);
    container.invalidate(hiveSourcesProvider);
    await run(tester, 600);
    expect(close, findsNothing);
    expect(tester.widget<HivePanel>(find.byType(HivePanel)).device, isNull);
  });

  testWidgets('over the composer: who is at what in front, the tasks behind; each opens upwards once laid out', (
    tester,
  ) async {
    await open(tester, const RoomPage(room: 'r1'));
    // A task that is done names what it made, the first few of it.
    expect(find.text('submit_button.dart'), findsOneWidget);
    // Nobody has said a word about it, and still it is there: one of them on the line, the rest counted.
    expect(find.text('编辑 login_test.dart'), findsOneWidget);
    final more = find.descendant(of: find.byType(RoomDock), matching: find.text('+1'));
    expect(more, findsOneWidget);
    expect(find.text('读取 api.dart'), findsNothing);
    // Folded, a tap lays the two cards out; then each answers for itself.
    await tester.tap(find.text('编辑 login_test.dart'), warnIfMissed: false);
    await run(tester, 900);
    expect(find.text('写更新说明').hitTestable(), findsNothing);
    await tester.tap(find.text('2/5'));
    await run(tester, 600);
    expect(find.text('写更新说明').hitTestable(), findsOneWidget);
    expect(find.byType(RoomSide), findsNothing, reason: 'where they are, not at the side');
    await tester.tap(find.text('2/5'));
    await run(tester, 600);
    expect(find.text('写更新说明').hitTestable(), findsNothing);

    await tester.tap(more);
    await run(tester, 600);
    expect(find.text('读取 api.dart').hitTestable(), findsOneWidget, reason: 'everybody at work, a line each');
  });

  testWidgets('the rest of a room is a pull to the left away, and "back" puts it away first', (tester) async {
    await open(tester, const RoomPage(room: 'r1'));
    Future<void> pull() async {
      final finger = await tester.startGesture(const Offset(300, 400));
      for (var i = 0; i < 12; i++) {
        await finger.moveBy(const Offset(-16, 0));
        await tester.pump(const Duration(milliseconds: 16));
      }
      await finger.up();
      await run(tester, 900);
    }

    expect(find.byType(RoomSide), findsNothing);
    await pull();
    expect(find.byType(RoomSide), findsOneWidget);
    expect(find.text('工作目录'), findsOneWidget);
    expect(find.text('57 分钟'), findsOneWidget);
    // Where it stands, worked out from the records: what got done first.
    expect(find.text('进展'), findsOneWidget);
    // What the tasks came to is all there: what was said of each, and the files it named.
    expect(find.text('产出'), findsOneWidget);
    expect(find.text('trace.png'), findsOneWidget);
    expect(find.text('submit_button.dart'), findsWidgets);

    await tester.binding.handlePopRoute();
    await run(tester, 600);
    expect(find.byType(RoomSide), findsNothing);
    expect(find.byType(RoomPage), findsOneWidget, reason: 'the room itself stays');

    // Further down, its hours on an axis: work and talk, the latest first.
    await pull();
    await tester.dragUntilVisible(find.text('时间脉络'), find.byType(RoomSide), const Offset(0, -200));
    await run(tester, 300);
    expect(find.text('时间脉络'), findsOneWidget);
    await tester.binding.handlePopRoute();
    await run(tester, 600);

    // From a member there, the next words are that one's.
    await pull();
    await tester.tap(find.byTooltip('对Codex说'));
    await run(tester, 600);
    expect(find.byType(RoomSide), findsNothing);
    expect(find.text('对 Codex 说…'), findsOneWidget);
  });

  testWidgets('sliding left over the dial picks, and does not pull the side out', (tester) async {
    await open(tester, const RoomPage(room: 'r1'));
    final finger = await tester.startGesture(tester.getCenter(find.byType(HiveDial)));
    await tester.pump(const Duration(milliseconds: 500));
    for (var i = 0; i < 8; i++) {
      await finger.moveBy(const Offset(-15, 0));
      await tester.pump(const Duration(milliseconds: 16));
    }
    await run(tester, 600);
    expect(find.byType(RoomSide), findsNothing, reason: 'the finger belongs to the dial');
    await finger.up();
    await run(tester, 900);
    expect(find.byType(RoomSide), findsNothing);
  });

  testWidgets('a room says who waits for a permission', (tester) async {
    await open(tester, const RoomPage(room: 'r1'));
    final container = ProviderScope.containerOf(tester.element(find.byType(RoomPage)));
    expect(find.text('Claude 在等你允许一个操作'), findsNothing);
    for (var i = 0; i < 4; i++) {
      container.read(_more.notifier).tell();
    }
    await run(tester, 500);
    expect(find.text('Claude 在等你允许一个操作'), findsWidgets);
    expect(find.text('去看看'), findsOneWidget);
  });

  testWidgets('the last hour can be looked at again, and plays on by itself', (tester) async {
    await open(tester, const HivePage());
    final bars = tester.getRect(find.byType(HiveTimeline));
    await tester.tapAt(Offset(110, bars.bottom - 20));
    await run(tester, 200);
    expect(find.textContaining('回到现在'), findsOneWidget);
    expect(find.bySemanticsLabel(RegExp('^发版检查')), findsNothing, reason: 'it was not there yet');
    await run(tester, 30000, step: 400);
    expect(find.textContaining('回到现在'), findsNothing);
    await reach(tester, find.text('登录重构'));
    await tester.drag(find.text('登录重构'), const Offset(-260, 0));
    await run(tester, 600);
    expect(find.text('发版检查'), findsOneWidget);
  });

  for (final (name, home) in [('hive', const HivePage() as Widget), ('room', const RoomPage(room: 'r1'))]) {
    testWidgets('$name: in English and at a large text size everything still fits', (tester) async {
      await open(tester, home, locale: const Locale('en'), scale: 1.6);
      await run(tester, 500);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets(
    'desktop HivePage shows bridged neighbour phone (2 devices), opens cross-device room with <agent>@<phoneHostId>, and tapping neighbour cell never crashes',
    (tester) async {
      debugDesktop = true;
      addTearDown(() => debugDesktop = false);
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(1180, 760);
      addTearDown(tester.view.reset);

      final pcView = HiveHostView(
        id: 'pc-1',
        name: 'StudyPC',
        agents: const [
          (id: 'claude', label: 'Claude'),
          (id: 'codex', label: 'Codex'),
          (id: 'acp:dsh', label: 'DSH'),
        ],
        sessions: const [],
        rooms: const {},
        talk: const [],
      );
      final phoneView = HiveHostView(
        id: 'phone-1',
        name: 'localhost',
        isPhone: true,
        agents: const [(id: 'dsh', label: 'DSH')],
        sessions: const [],
        rooms: const {},
        talk: const [],
      );
      final watch = _Watch(initial: pcView);
      final sources = [
        HiveSource(host: HostRef.thisComputer, name: '这台电脑', phone: true, view: pcView, watch: watch),
        HiveSource(
          host: const HostRef.computer('phone-1'),
          name: '小米 14',
          phone: false,
          mobileDevice: true,
          direct: false,
          view: phoneView,
          watch: watch,
        ),
      ];

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            hiveSourcesProvider.overrideWithValue(sources),
            settingsProvider.overrideWith(() => _Settings(true)),
            hiveClockProvider.overrideWithValue(() => hiveNow),
            agentNewChatCwdProvider.overrideWithValue('/work/dsh-app'),
          ],
          child: MaterialApp(
            theme: testTheme(Brightness.light),
            locale: const Locale('zh', 'CN'),
            supportedLocales: const [Locale('zh', 'CN'), Locale('en')],
            localizationsDelegates: GlobalMaterialLocalizations.delegates,
            home: const HivePage(),
          ),
        ),
      );
      await run(tester, 400);

      expect(find.text('2 台设备 · 4 个 Agent'), findsOneWidget);
      expect(find.text('这台电脑'), findsOneWidget);
      expect(find.text('小米 14'), findsOneWidget);

      // Tapping the neighbour phone cell opens its panel without a broken "进入对话"/"新对话" button,
      // and tapping it a second time never crashes or switches activeHostProvider.
      final semantics = tester.ensureSemantics();
      final phoneDsh = find.bySemanticsLabel(RegExp('^DSH，小米 14'));
      await tester.tap(phoneDsh);
      await run(tester, 500);
      expect(find.text('对 DSH 说…'), findsOneWidget);
      expect(find.text('新对话'), findsNothing);
      expect(find.text('进入对话'), findsNothing);
      await tester.tap(phoneDsh);
      await run(tester, 400);
      expect(tester.takeException(), isNull);
      expect(find.byTooltip('关闭').hitTestable(), findsNothing);
      semantics.dispose();

      // Open a cross-device room targeting the phone agent even when picked first/alone.
      await tester.tap(find.text('拉一个群'));
      await run(tester, 500);
      await tester.enterText(find.byType(TextField).last, '检查手机端日志');
      // Deselect desktop agents so phone DSH is first (verifies hostId resolution on non-direct home).
      // Scope to new-room-who so chips do not collide with the "who starts" picker below.
      final who = find.byKey(const ValueKey('new-room-who'));
      for (final label in ['Claude', 'Codex']) {
        await tester.tap(find.descendant(of: who, matching: find.text(label)));
        await run(tester, 150);
      }
      // First DSH pill belongs to 这台电脑; last DSH pill belongs to 小米 14.
      final dshPills = find.descendant(of: who, matching: find.text('DSH'));
      expect(dshPills, findsNWidgets(2));
      await tester.tap(dshPills.first);
      await run(tester, 150);
      await tester.tap(dshPills.last);
      await run(tester, 150);
      await tester.ensureVisible(find.text('开始'));
      await tester.tap(find.text('开始'));
      await run(tester, 500);
      expect(watch.opened.single.$1, ['dsh@phone-1']);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('desktop HivePage renders online paired phones without a hive feed cleanly and opens their device panel', (
    tester,
  ) async {
    debugDesktop = true;
    addTearDown(() => debugDesktop = false);
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1180, 760);
    addTearDown(tester.view.reset);

    final pcView = HiveHostView(
      id: 'pc-1',
      name: 'StudyPC',
      agents: const [
        (id: 'claude', label: 'Claude'),
        (id: 'codex', label: 'Codex'),
        (id: 'acp:dsh', label: 'DSH'),
      ],
      sessions: const [],
      rooms: const {},
      talk: const [],
    );
    final sources = [
      HiveSource(host: HostRef.thisComputer, name: '这台电脑', phone: true, view: pcView, watch: _Watch(initial: pcView)),
      const HiveSource(
        host: HostRef.computer('device:gw-p1'),
        name: '小米 14',
        phone: false,
        mobileDevice: true,
        direct: false,
        view: HiveHostView.empty,
      ),
      const HiveSource(
        host: HostRef.computer('device:gw-p2'),
        name: 'Pixel 9',
        phone: false,
        mobileDevice: true,
        direct: false,
        view: HiveHostView.empty,
      ),
    ];

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          hiveSourcesProvider.overrideWithValue(sources),
          settingsProvider.overrideWith(() => _Settings(true)),
          hiveClockProvider.overrideWithValue(() => hiveNow),
          agentNewChatCwdProvider.overrideWithValue('/work/dsh-app'),
        ],
        child: MaterialApp(
          theme: testTheme(Brightness.light),
          locale: const Locale('zh', 'CN'),
          supportedLocales: const [Locale('zh', 'CN'), Locale('en')],
          localizationsDelegates: GlobalMaterialLocalizations.delegates,
          home: const HivePage(),
        ),
      ),
    );
    await run(tester, 1800);
    expect(tester.takeException(), isNull);
    expect(SchedulerBinding.instance.transientCallbackCount, 0);
    expect(find.text('3 台设备 · 3 个 Agent'), findsOneWidget);
    expect(find.text('小米 14'), findsOneWidget);
    expect(find.text('Pixel 9'), findsOneWidget);

    await tester.tap(find.text('小米 14'));
    await run(tester, 500);
    expect(find.text('已连接'), findsOneWidget);
    expect(find.text('这里还没有 Agent'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}

Future<void> run(WidgetTester tester, int milliseconds, {int step = 16}) async {
  for (var passed = 0; passed < milliseconds; passed += step) {
    await tester.pump(Duration(milliseconds: step));
  }
}
