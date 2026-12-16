// A live card's countdown leaves its 时间到 with the system (`scheduleTimer` /
// `cancelTimer` on `dsh/notify`) so it comes with the app away; the card on
// screen takes it back just before the end, so there is one alert, not two.
// "On screen" means in sight, not just built. Notifications that are off are
// asked for once, and an alarm refused meanwhile is set once they are on.
// Also: a `countdown` counts calendar days across a clock change, and fits a
// narrow column.

import 'dart:async';
import 'dart:convert';

import 'package:clock/clock.dart';
import 'package:dsh_app/feel/feel.dart';
import 'package:dsh_app/notify/timer_alarms.dart';
import 'package:dsh_app/state/hosts_state.dart';
import 'package:dsh_app/ui/chat/dsh_ui/dsh_ui.dart';
import 'package:dsh_app/ui/chat/dsh_ui/dsh_ui_timer.dart';
import 'package:dsh_app/ui/theme/app_icons.dart';
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../support/harness.dart';

const _notify = MethodChannel('dsh/notify');
const _feel = MethodChannel('dsh/feel');

void main() {
  late List<MethodCall> calls;
  late List<Object?> haptics;
  var status = <String, Object?>{'enabled': true};

  /// `scheduleTimer` is refused, as iOS and HarmonyOS do with notifications off.
  var refuse = false;

  /// Holds `status` / `requestPermission` until the test lets them answer.
  Completer<void>? statusGate;
  Completer<bool>? permission;

  List<Map<Object?, Object?>> sent(String method) => [
    for (final call in calls)
      if (call.method == method) call.arguments as Map<Object?, Object?>,
  ];

  setUp(() {
    resetDshUiTimers();
    calls = [];
    haptics = [];
    status = {'enabled': true};
    refuse = false;
    statusGate = null;
    permission = null;
    SharedPreferences.setMockInitialValues({});
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(_notify, (call) async {
      calls.add(call);
      switch (call.method) {
        case 'status':
          await statusGate?.future;
          return status;
        case 'requestPermission':
          return await permission?.future ?? false;
        case 'scheduleTimer' when refuse:
          throw PlatformException(code: 'failed');
        case 'openSettings':
          return false;
      }
      return null;
    });
    Feel.debugReset(native: true);
    messenger.setMockMethodCallHandler(_feel, (call) async {
      if (call.method == 'haptic') haptics.add(call.arguments);
      return null;
    });
  });

  tearDown(() {
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(_notify, null);
    messenger.setMockMethodCallHandler(_feel, null);
    Feel.debugReset();
    timerAlarms = TimerAlarms();
  });

  // The answer to `askOnce` takes a few platform round trips; a running timer
  // never settles.
  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 4; i++) {
      await tester.pump();
    }
    await tester.pump(const Duration(milliseconds: 600));
  }

  Widget card(Object source) => testApp(
    Scaffold(
      body: DshUiScope(
        sessionId: 's1',
        messageId: 'a1',
        state: DshUiState.live,
        child: DshUiBlock(source: jsonEncode(source)),
      ),
    ),
  );

  testWidgets('a started countdown leaves its end with the system; pausing and resetting take it back', (tester) async {
    var now = DateTime(2026, 12, 11, 20);
    await withClock(Clock(() => now), () async {
      usePhoneView(tester);
      await tester.pumpWidget(card({'type': 'timer', 'label': '泡茶', 'seconds': 90}));
      await tester.pump();
      await tester.tap(find.text('开始'));
      await tester.pump();
      final alarm = sent('scheduleTimer').single;
      expect(alarm['atMs'], now.add(const Duration(seconds: 90)).millisecondsSinceEpoch);
      expect((alarm['title'], alarm['text'], alarm['sessionId']), ('泡茶', '1 分钟 30 秒到了', 's1'));
      expect(HostRef.decode(alarm['host'] as String?), HostRef.local);

      now = now.add(const Duration(seconds: 30));
      await tester.pump(const Duration(milliseconds: 100));
      await tester.tap(find.text('暂停'));
      await tester.pump();
      expect(sent('cancelTimer').single['id'], alarm['id']);

      await tester.tap(find.text('继续'));
      await tester.pump();
      final resumed = sent('scheduleTimer').last;
      expect(
        (resumed['id'], resumed['atMs']),
        (alarm['id'], now.add(const Duration(seconds: 60)).millisecondsSinceEpoch),
      );

      await tester.tap(find.byIcon(AppIcons.restart));
      await tester.pump();
      expect(sent('cancelTimer'), hasLength(2));
      expect(sent('scheduleTimer'), hasLength(2));
    });
  });

  testWidgets('the card on screen says 时间到 itself, once; the alarm is the card title\'s', (tester) async {
    var now = DateTime(2026, 12, 11, 20);
    await withClock(Clock(() => now), () async {
      usePhoneView(tester);
      await tester.pumpWidget(
        card({
          'v': 2,
          'type': 'stack',
          'title': '番茄',
          'children': [
            {'type': 'timer', 'seconds': 5},
          ],
        }),
      );
      await tester.pump();
      await tester.tap(find.text('开始'));
      await tester.pump();
      expect((sent('scheduleTimer').single['title'], sent('scheduleTimer').single['text']), ('番茄', '5 秒到了'));

      now = now.add(const Duration(milliseconds: 3500));
      await tester.pump(const Duration(milliseconds: 60));
      expect(sent('cancelTimer'), hasLength(1), reason: 'taken back just before the end');

      now = now.add(const Duration(seconds: 2));
      await tester.pump(const Duration(milliseconds: 60));
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.text('时间到'), findsOneWidget);
      expect(haptics.where((h) => h == 'success'), hasLength(1));
      expect(sent('scheduleTimer'), hasLength(1));
      expect(sent('cancelTimer'), hasLength(1));
    });
  });

  testWidgets('leaving the app just before the end hands 时间到 back to the alarm', (tester) async {
    var now = DateTime(2026, 12, 11, 20);
    await withClock(Clock(() => now), () async {
      usePhoneView(tester);
      addTearDown(() => tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed));
      await tester.pumpWidget(card({'type': 'timer', 'seconds': 5}));
      await tester.pump();
      await tester.tap(find.text('开始'));
      await tester.pump();
      now = now.add(const Duration(seconds: 4));
      await tester.pump(const Duration(milliseconds: 60));
      expect(sent('cancelTimer'), hasLength(1));

      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      await tester.pump();
      final again = sent('scheduleTimer');
      expect(again, hasLength(2));
      expect(again.last['atMs'], again.first['atMs']);
      expect(again.last['title'], '时间到');
    });
  });

  testWidgets('a countdown that ran out unseen is the alarm\'s: no withdrawal, no late buzz', (tester) async {
    var now = DateTime(2026, 12, 11, 20);
    await withClock(Clock(() => now), () async {
      usePhoneView(tester);
      await tester.pumpWidget(card({'type': 'timer', 'seconds': 5}));
      await tester.pump();
      await tester.tap(find.text('开始'));
      await tester.pump();
      now = now.add(const Duration(minutes: 3));
      await tester.pump(const Duration(milliseconds: 16));
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.text('时间到'), findsOneWidget);
      expect(sent('cancelTimer'), isEmpty);
      expect(haptics.where((h) => h == 'success'), isEmpty);
    });
  });

  testWidgets('a card shown with another source takes its old timer\'s alarm with it', (tester) async {
    final view = (parseDshUiUncached(jsonEncode({'type': 'timer', 'seconds': 60})) as DshUiParsed).view;
    Widget at(String key, String memory) => testApp(
      Scaffold(
        body: DshUiCard(key: ValueKey(key), view: view, memoryKey: memory),
      ),
    );
    usePhoneView(tester);
    await tester.pumpWidget(at('first', 'k2'));
    await tester.pumpWidget(at('second', 'k1'));
    await tester.tap(find.text('开始'));
    await tester.pump();
    final id = sent('scheduleTimer').single['id'];
    await tester.pumpWidget(at('second', 'k2'));
    expect(sent('cancelTimer').single['id'], id);
    expect(find.text('开始'), findsOneWidget);
  });

  testWidgets('notifications off: the system asks once, on the first start', (tester) async {
    status = {'enabled': false};
    usePhoneView(tester);
    await tester.pumpWidget(card({'type': 'timer', 'seconds': 90}));
    await tester.pump();
    for (final label in ['开始', '暂停', '继续']) {
      await tester.tap(find.text(label));
      await settle(tester);
    }
    expect(calls.where((c) => c.method == 'requestPermission'), hasLength(1));
    expect(find.byType(SnackBar), findsNothing);
  });

  testWidgets('notifications off on Android: a note with the way to settings, once', (tester) async {
    status = {'enabled': false};
    timerAlarms = TimerAlarms(android: true);
    usePhoneView(tester);
    await tester.pumpWidget(card({'type': 'timer', 'seconds': 90}));
    await tester.pump();
    await tester.tap(find.text('开始'));
    await settle(tester);
    expect(find.text('通知没开，App 在后台时计时到点不会提醒你'), findsOneWidget);
    await tester.tap(find.text('去打开'));
    await settle(tester);
    expect(calls.where((c) => c.method == 'openSettings'), hasLength(1));
    expect(find.byType(SnackBar), findsNothing);

    await tester.tap(find.text('暂停'));
    await tester.pump();
    await tester.tap(find.text('继续'));
    await settle(tester);
    expect(find.byType(SnackBar), findsNothing);
    expect(calls.where((c) => c.method == 'requestPermission'), isEmpty);
  });

  testWidgets('notifications on: nothing is asked', (tester) async {
    usePhoneView(tester);
    await tester.pumpWidget(card({'type': 'timer', 'seconds': 90}));
    await tester.pump();
    await tester.tap(find.text('开始'));
    await settle(tester);
    expect(calls.where((c) => c.method == 'status'), isNotEmpty);
    expect(calls.where((c) => c.method == 'requestPermission'), isEmpty);
    expect(find.byType(SnackBar), findsNothing);
  });

  testWidgets('a timer built but scrolled out of sight keeps its alarm; in sight, the card takes it', (tester) async {
    var now = DateTime(2026, 12, 11, 20);
    await withClock(Clock(() => now), () async {
      usePhoneView(tester);
      final scroll = ScrollController();
      addTearDown(scroll.dispose);
      // Everything in a SingleChildScrollView stays built, as chat rows do
      // well past the list's edges.
      await tester.pumpWidget(
        testApp(
          Scaffold(
            body: DshUiScope(
              sessionId: 's1',
              messageId: 'a1',
              state: DshUiState.live,
              child: SingleChildScrollView(
                controller: scroll,
                child: Column(
                  children: [
                    const SizedBox(height: 2000),
                    DshUiBlock(source: jsonEncode({'type': 'timer', 'seconds': 5})),
                  ],
                ),
              ),
            ),
          ),
        ),
      );
      // A tick reads the last frame's layout: a scroll shows in the next one.
      Future<void> jump(double to) async {
        scroll.jumpTo(to);
        await tester.pump(const Duration(milliseconds: 16));
        await tester.pump(const Duration(milliseconds: 16));
      }

      await jump(scroll.position.maxScrollExtent);
      await tester.tap(find.text('开始'));
      await tester.pump();
      await jump(0);
      now = now.add(const Duration(seconds: 4));
      await tester.pump(const Duration(milliseconds: 16));
      expect(sent('cancelTimer'), isEmpty, reason: 'built, but out of sight');

      await jump(scroll.position.maxScrollExtent);
      expect(sent('cancelTimer'), hasLength(1));
      await jump(0);
      expect(sent('scheduleTimer'), hasLength(2), reason: 'scrolled off again: handed back');

      now = now.add(const Duration(seconds: 2));
      // Offscreen countdown uses a single one-shot completion timer (1 s remaining at scroll-off).
      await tester.pump(const Duration(seconds: 1));
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.text('时间到', skipOffstage: false), findsOneWidget);
      expect(haptics.where((h) => h == 'success'), isEmpty);
    });
  });

  testWidgets('an alarm refused with notifications off is set once they are allowed', (tester) async {
    status = {'enabled': false};
    refuse = true;
    permission = Completer<bool>();
    usePhoneView(tester);
    await tester.pumpWidget(card({'type': 'timer', 'seconds': 90}));
    await tester.pump();
    await tester.tap(find.text('开始'));
    await settle(tester);
    expect(sent('scheduleTimer'), hasLength(1));
    expect(calls.where((c) => c.method == 'requestPermission'), hasLength(1));

    refuse = false;
    status = {'enabled': true};
    permission!.complete(true);
    await settle(tester);
    expect(sent('scheduleTimer'), hasLength(2));
    await settle(tester);
    expect(sent('scheduleTimer'), hasLength(2), reason: 'set now, and not again');
  });

  testWidgets('a timer paused before notifications are allowed sets no alarm', (tester) async {
    status = {'enabled': false};
    refuse = true;
    permission = Completer<bool>();
    usePhoneView(tester);
    await tester.pumpWidget(card({'type': 'timer', 'seconds': 90}));
    await tester.pump();
    await tester.tap(find.text('开始'));
    await settle(tester);
    await tester.tap(find.text('暂停'));
    await settle(tester);
    refuse = false;
    permission!.complete(true);
    await settle(tester);
    expect(sent('scheduleTimer'), hasLength(1));
    expect(sent('cancelTimer'), isEmpty, reason: 'nothing was set to withdraw');
  });

  testWidgets('the app coming and going, a refused alarm is tried again', (tester) async {
    refuse = true;
    usePhoneView(tester);
    addTearDown(() => tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed));
    await tester.pumpWidget(card({'type': 'timer', 'seconds': 90}));
    await tester.pump();
    await tester.tap(find.text('开始'));
    await settle(tester);
    final refused = sent('scheduleTimer').length;
    refuse = false;
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await settle(tester);
    expect(sent('scheduleTimer'), hasLength(refused + 1));
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await settle(tester);
    expect(sent('scheduleTimer'), hasLength(refused + 1), reason: 'set now, and not again');
  });

  testWidgets('an ask that never got shown is not counted as asked', (tester) async {
    status = {'enabled': false};
    statusGate = Completer<void>();
    usePhoneView(tester);
    await tester.pumpWidget(card({'type': 'timer', 'seconds': 90}));
    await tester.pump();
    await tester.tap(find.text('开始'));
    await tester.pump();
    // The card goes while the status is still being read.
    await tester.pumpWidget(const SizedBox());
    statusGate!.complete();
    await settle(tester);
    expect(calls.where((c) => c.method == 'requestPermission'), isEmpty);

    statusGate = null;
    await tester.pumpWidget(card({'type': 'timer', 'seconds': 91}));
    await tester.pump();
    await tester.tap(find.text('开始'));
    await settle(tester);
    expect(calls.where((c) => c.method == 'requestPermission'), hasLength(1));
  });

  testWidgets('a card gone while its ask waited lets the next timer ask', (tester) async {
    status = {'enabled': false};
    statusGate = Completer<void>();
    usePhoneView(tester);
    await tester.pumpWidget(card({'type': 'timer', 'seconds': 90}));
    await tester.pump();
    await tester.tap(find.text('开始'));
    await tester.pump();
    // The first card goes while its status is still being read; another
    // timer starts meanwhile.
    await tester.pumpWidget(card({'type': 'timer', 'seconds': 91}));
    await tester.pump();
    await tester.tap(find.text('开始'));
    await tester.pump();
    statusGate!.complete();
    await settle(tester);
    expect(calls.where((c) => c.method == 'requestPermission'), hasLength(1));
  });

  testWidgets('a timer on screen is never the one forgotten, however many come after it', (tester) async {
    final view = (parseDshUiUncached(jsonEncode({'type': 'timer', 'seconds': 60})) as DshUiParsed).view;
    // A card with one timer, then a part that opens with 64 more.
    Widget cards(int count) => testApp(
      Scaffold(
        body: SingleChildScrollView(
          child: Column(
            children: [for (var i = 0; i < count; i++) DshUiCard(key: ValueKey(i), view: view, memoryKey: 'k$i')],
          ),
        ),
      ),
    );
    usePhoneView(tester);
    addTearDown(() => tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed));
    await tester.pumpWidget(cards(1));
    await tester.tap(find.text('开始'));
    await tester.pump();
    await tester.pumpWidget(cards(65));
    await tester.pump();
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    await tester.pump();
    expect(sent('cancelTimer'), isEmpty);
    expect(sent('scheduleTimer'), hasLength(1));
    expect(find.text('暂停'), findsOneWidget);
  });

  testWidgets('a timer forgotten among too many others takes its alarm with it', (tester) async {
    final view = (parseDshUiUncached(jsonEncode({'type': 'timer', 'seconds': 60})) as DshUiParsed).view;
    Widget at(int i) => testApp(
      Scaffold(
        body: DshUiCard(key: ValueKey(i), view: view, memoryKey: 'k$i'),
      ),
    );
    usePhoneView(tester);
    await tester.pumpWidget(at(0));
    await tester.tap(find.text('开始'));
    await tester.pump();
    final id = sent('scheduleTimer').single['id'];
    for (var i = 1; i < 64; i++) {
      await tester.pumpWidget(at(i));
    }
    expect(sent('cancelTimer'), isEmpty, reason: 'still among the 64 remembered');
    await tester.pumpWidget(at(64));
    expect(sent('cancelTimer').single['id'], id);
  });

  test('a countdown counts calendar days where the phone is, across a clock change', () {
    // New York in 2027: forward at 07:00 UTC on 14 March, back at 06:00 UTC on 7 November.
    Duration york(DateTime t) => t.isBefore(DateTime.utc(2027, 3, 14, 7)) || !t.isBefore(DateTime.utc(2027, 11, 7, 6))
        ? const Duration(hours: -5)
        : const Duration(hours: -4);
    // Noon to noon two days on, over the short day: 47 hours, still two days.
    expect(dshUiCalendarSpan(DateTime.utc(2027, 3, 13, 17), DateTime.utc(2027, 3, 15, 16), offset: york), (
      days: 2,
      rest: Duration.zero,
    ));
    expect(dshUiCalendarSpan(DateTime.utc(2027, 3, 13, 17), DateTime.utc(2027, 3, 15, 17, 30, 15), offset: york), (
      days: 2,
      rest: const Duration(hours: 1, minutes: 30, seconds: 15),
    ));
    // 11:00 two days on is a day and 23 hours, though only 46 hours away.
    expect(dshUiCalendarSpan(DateTime.utc(2027, 3, 13, 17), DateTime.utc(2027, 3, 15, 15), offset: york), (
      days: 1,
      rest: const Duration(hours: 23),
    ));
    // Over the long day: 49 hours, two days.
    expect(dshUiCalendarSpan(DateTime.utc(2027, 11, 6, 16), DateTime.utc(2027, 11, 8, 17), offset: york), (
      days: 2,
      rest: Duration.zero,
    ));
    // Inside the hour New York goes through twice: counted from [from] itself,
    // not from that hour's first pass.
    expect(dshUiCalendarSpan(DateTime.utc(2027, 11, 7, 6, 30), DateTime.utc(2027, 11, 7, 6, 45), offset: york), (
      days: 0,
      rest: const Duration(minutes: 15),
    ));
    expect(dshUiCalendarSpan(DateTime.utc(2027, 11, 7, 6, 30), DateTime.utc(2027, 11, 7, 6, 30), offset: york), (
      days: 0,
      rest: Duration.zero,
    ));
    expect(dshUiCalendarSpan(DateTime.utc(2027, 11, 7, 5, 30), DateTime.utc(2027, 11, 7, 6, 45), offset: york), (
      days: 0,
      rest: const Duration(hours: 1, minutes: 15),
    ));
    expect(
      dshUiCalendarSpan(DateTime.utc(2027, 1, 1), DateTime.utc(2027, 1, 3, 1, 2, 3), offset: (_) => Duration.zero),
      (days: 2, rest: const Duration(hours: 1, minutes: 2, seconds: 3)),
    );
  });

  testWidgets('a countdown fits a narrow column: the time goes under the days', (tester) async {
    final now = DateTime.utc(2026, 12, 11, 12);
    await withClock(Clock.fixed(now), () async {
      usePhoneView(tester);
      final node = DshUiTimer(
        path: 'r',
        mode: DshUiTimerMode.until,
        label: '毕业',
        until: now.add(const Duration(days: 365, hours: 12, minutes: 34, seconds: 56)),
      );
      Future<void> at(double width) => tester.pumpWidget(
        testApp(
          Scaffold(
            body: Center(
              child: SizedBox(
                width: width,
                child: DshUiTimerView(node: node),
              ),
            ),
          ),
        ),
      );

      // 128 px inside its padding, as in a two-column card.
      await at(160);
      expect(tester.takeException(), isNull);
      final box = tester.getRect(find.byType(DshUiTimerView)).deflate(16);
      final days = tester.getRect(find.text('365'));
      final rest = tester.getRect(find.text('12:34:56'));
      expect(rest.top, greaterThanOrEqualTo(days.bottom));
      for (final rect in [days, rest, tester.getRect(find.text('天'))]) {
        expect(rect.right, lessThanOrEqualTo(box.right + 0.5));
      }

      await at(400);
      expect(tester.takeException(), isNull);
      expect(tester.getRect(find.text('12:34:56')).top, lessThan(tester.getRect(find.text('365')).bottom));
    });
  });

  testWidgets('a running timer uses no 120 Hz Ticker and pauses UI updates when scrolled offscreen', (tester) async {
    var now = DateTime(2026, 12, 11, 20);
    await withClock(Clock(() => now), () async {
      usePhoneView(tester);
      final scroll = ScrollController();
      addTearDown(scroll.dispose);
      await tester.pumpWidget(
        testApp(
          Scaffold(
            body: SingleChildScrollView(
              controller: scroll,
              child: Column(
                children: [
                  const SizedBox(height: 2000),
                  DshUiBlock(source: jsonEncode({'type': 'timer', 'mode': 'up'})),
                ],
              ),
            ),
          ),
        ),
      );
      scroll.jumpTo(scroll.position.maxScrollExtent);
      await tester.pump();
      await tester.tap(find.text('开始'));
      // Let button press / label switch finish; the running timer itself uses no Ticker.
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      await tester.pump(const Duration(milliseconds: 500));
      expect(SchedulerBinding.instance.transientCallbackCount, 0);

      // Scroll offscreen: stopwatch pauses UI ticking completely.
      scroll.jumpTo(0);
      await tester.pump();
      await tester.pump();
      now = now.add(const Duration(seconds: 3));
      await tester.pump(const Duration(milliseconds: 200));
      expect(find.text('00:00.0', skipOffstage: false), findsOneWidget);

      // Scroll back into sight: syncs immediately to elapsed time.
      scroll.jumpTo(scroll.position.maxScrollExtent);
      await tester.pump();
      await tester.pump();
      expect(find.text('00:03.0'), findsOneWidget);
    });
  });

  testWidgets('covering the timer with a pushed route during takeOver hands 时间到 back to the alarm', (tester) async {
    var now = DateTime(2026, 12, 11, 20);
    await withClock(Clock(() => now), () async {
      usePhoneView(tester);
      late BuildContext rootContext;
      await tester.pumpWidget(
        testApp(
          Builder(
            builder: (context) {
              rootContext = context;
              return Scaffold(
                body: DshUiScope(
                  sessionId: 's1',
                  messageId: 'a1',
                  state: DshUiState.live,
                  child: DshUiBlock(source: jsonEncode({'type': 'timer', 'seconds': 5})),
                ),
              );
            },
          ),
        ),
      );
      await tester.pump();
      await tester.tap(find.text('开始'));
      await tester.pump();
      expect(sent('scheduleTimer'), hasLength(1));

      // Enter the final _takeOver window while on screen: card withdraws the OS alarm.
      now = now.add(const Duration(seconds: 4));
      await tester.pump(const Duration(milliseconds: 60));
      expect(sent('cancelTimer'), hasLength(1));

      // Push another route over the timer: OS alarm must be re-armed immediately.
      unawaited(
        Navigator.of(rootContext).push<void>(
          MaterialPageRoute<void>(builder: (_) => const Scaffold(body: Text('covered'))),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('covered'), findsOneWidget);
      expect(sent('scheduleTimer'), hasLength(2), reason: 'route push hands alarm back to OS');

      // Timer expires while covered: settles quietly with no in-app haptic buzz.
      now = now.add(const Duration(seconds: 2));
      await tester.pump(const Duration(seconds: 1));
      await tester.pump(const Duration(milliseconds: 400));
      expect(haptics.where((h) => h == 'success'), isEmpty);

      // Pop back: card already shows 时间到.
      Navigator.of(rootContext).pop();
      await tester.pumpAndSettle();
      expect(find.text('时间到'), findsOneWidget);
    });
  });
}
