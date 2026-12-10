import 'dart:async';
import 'dart:collection';

import 'package:dsh_app/runtime/runtime_bridge.dart';
import 'package:dsh_app/runtime/runtime_state.dart';
import 'package:dsh_app/state/android_features.dart';
import 'package:dsh_app/state/hosts_state.dart';
import 'package:dsh_app/state/onboarding_state.dart';
import 'package:dsh_app/state/phone_skills_state.dart';
import 'package:dsh_app/state/phone_state.dart';
import 'package:dsh_app/state/sessions_state.dart';
import 'package:dsh_app/ui/chat/widgets/phone_skill_banner.dart';
import 'package:dsh_app/ui/phone/phone_skills_page.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../shell/golden_harness.dart';
import 'harness.dart' show containerOf;
import 'support.dart';

const _io = <String, Object?>{'error': 'io', 'detail': 'The local skill home is not ready.'};
const _remoteHost = HostRef.ssh('remote');
const _remoteSession = 'remote-session';
const _localSession = 'local-session';

Map<String, Object?> _draft(String id, String display, {String session = _localSession}) => {
  'id': id,
  'name': 'phone-$id',
  'display': display,
  'description': '在应用里搜索',
  'whenToUse': '需要搜索时',
  'apps': <String>[],
  'kind': 'new',
  'sections': {
    'entry': '打开搜索页',
    'steps': '1. 输入搜索词\n2. 搜索',
    'pitfalls': '- 等待结果',
    'success': '出现搜索结果',
    'handoff': '找不到输入框时',
  },
  'body': '# 搜索\n\n打开搜索页，输入搜索词并确认出现结果。',
  'from': {'sessionId': session, 'taskId': 7},
  'createdAt': 101,
};

Map<String, Object?> _outcome(String display, {String session = _remoteSession, String change = 'promoted'}) => {
  'type': 'skillOutcome',
  'name': 'phone-sample',
  'display': display,
  'state': change == 'suspended' ? 'suspended' : 'active',
  'change': change,
  'from': {'sessionId': session, 'taskId': 7},
};

Map<String, Object?> _listing([List<Map<String, Object?>> drafts = const []]) => {
  'learn': true,
  'skills': <Object?>[],
  'drafts': drafts,
  'legacy': <Object?>[],
  'archived': <String>[],
};

// Native wire replies only. The real PhoneChannel, skill controller and event
// decoding run; this does not implement the native Store or claim a disk save.
class _Native extends FakePhoneNative {
  Map<String, Object?> listing = _listing();
  final _replies = Queue<Future<Map<String, Object?>>>();
  final _pending = <Completer<Map<String, Object?>>>[];

  int get reads => callsOf('skills.list').length;

  Completer<Map<String, Object?>> holdRead() {
    final reply = Completer<Map<String, Object?>>();
    _pending.add(reply);
    _replies.add(reply.future);
    return reply;
  }

  void releasePending() {
    for (final reply in _pending) {
      if (!reply.isCompleted) reply.complete(_io);
    }
  }

  @override
  void install() {
    super.install();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(phoneMethods, (
      call,
    ) async {
      calls.add(call);
      return switch (call.method) {
        'skills.list' => _replies.isEmpty ? listing : await _replies.removeFirst(),
        'appInfo' => <String, Object?>{},
        _ => throw MissingPluginException(call.method),
      };
    });
  }
}

class _Runtime extends RuntimeBridge {
  _Runtime([this.current = const RuntimeStatus(phase: RuntimePhase.notInstalled)]);

  RuntimeStatus current;
  final stream = StreamController<RuntimeEvent>.broadcast(sync: true);
  int installs = 0;

  @override
  Stream<RuntimeEvent> get events => stream.stream;

  @override
  Future<RuntimeStatus> status() async => current;

  @override
  Future<RuntimeLogSnapshot> logSnapshot({int lines = 300}) async => const RuntimeLogSnapshot([], 0);

  @override
  Future<void> install({bool dropKept = false}) async {
    installs++;
    report(RuntimeStatus(phase: RuntimePhase.installing, installedVersion: current.installedVersion));
  }

  void report(RuntimeStatus status) {
    current = status;
    stream.add(RuntimeStatusEvent(status));
  }
}

class _ChatBanner extends ConsumerWidget {
  const _ChatBanner();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final session = ref.watch(currentSessionProvider);
    return session == null ? const SizedBox.shrink() : PhoneSkillBanner(sessionId: session);
  }
}

Future<void> _flush(WidgetTester tester) async {
  // Let real channel futures and provider rebuilds settle without advancing a
  // retry timer. Each default retry interval is advanced separately below.
  for (var i = 0; i < 4; i++) {
    await tester.pump();
  }
}

class _Harness {
  _Harness(this.native, this.runtime, this.visible, this.container);

  final _Native native;
  final _Runtime runtime;
  final ValueNotifier<bool> visible;
  final ProviderContainer container;

  Future<void> close(WidgetTester tester) async {
    native.releasePending();
    await _flush(tester);
    await tester.pumpWidget(const SizedBox.shrink());
    await _flush(tester);
    await runtime.stream.close();
    visible.dispose();
  }
}

Future<_Harness> _pump(
  WidgetTester tester, {
  required _Native native,
  _Runtime? runtime,
  bool showBanner = true,
  bool phonePlugin = true,
}) async {
  SharedPreferences.setMockInitialValues({ActiveHostController.prefsKey: _remoteHost.encode()});
  if (phonePlugin) {
    native.install();
  } else {
    removePhoneNative();
  }
  final bridge = runtime ?? _Runtime();
  final visible = ValueNotifier(false);
  // Keep the real runtime, host/session and skills controllers. The surrounding
  // host picker/navigation is outside this regression; only its public select
  // calls and the real Banner are exercised in the same root container.
  await tester.pumpWidget(
    goldenApp(
      brightness: Brightness.light,
      prefs: const OnboardingPrefs(loaded: true, welcomeSeen: true, officialChannelsSeen: true, localDeclined: true),
      overrides: [
        operatingSystemProvider.overrideWithValue('android'),
        if (phonePlugin) phoneChannelProvider.overrideWithValue(PhoneChannel(events: phoneEvents)),
        runtimeBridgeProvider.overrideWithValue(bridge),
      ],
      home: ValueListenableBuilder<bool>(
        valueListenable: visible,
        builder: (_, show, _) => Scaffold(body: show ? const _ChatBanner() : const SizedBox.shrink()),
      ),
    ),
  );
  final container = containerOf(tester);
  container.read(localRuntimeProvider);
  container.read(activeHostProvider.notifier).select(_remoteHost);
  container.read(currentSessionProvider.notifier).select(_remoteSession);
  await _flush(tester);
  visible.value = showBanner;
  await _flush(tester);
  return _Harness(native, bridge, visible, container);
}

void main() {
  testWidgets('an Android UI without the phone plugin leaves the native event channel inactive', (tester) async {
    final control = MethodChannel(phoneEvents.name, phoneEvents.codec);
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    final handshakes = <String>[];
    messenger.setMockMethodCallHandler(control, (call) async {
      handshakes.add(call.method);
      throw MissingPluginException(call.method);
    });
    addTearDown(() => messenger.setMockMethodCallHandler(control, null));
    final h = await _pump(tester, native: _Native(), phonePlugin: false);
    try {
      await tester.pump(const Duration(milliseconds: 200));
      await _flush(tester);
      expect(handshakes, isEmpty);
      expect(tester.takeException(), isNull);
    } finally {
      await h.close(tester);
    }
  });

  testWidgets('installation restores an exhausted initial read, retries and the local chat banner', (tester) async {
    final native = _Native()..listing = _io;
    final h = await _pump(tester, native: native);
    try {
      expect(native.reads, 1);
      expect(native.listening, isFalse);
      var expected = 1;
      // Riverpod 3.4.3 defaultRetry: initial request plus ten real retries.
      for (final ms in [200, 400, 800, 1600, 3200, 6400, 6400, 6400, 6400, 6400]) {
        await tester.pump(Duration(milliseconds: ms));
        await _flush(tester);
        expect(native.reads, ++expected);
      }
      final exhausted = h.container.read(phoneSkillsProvider);
      expect(exhausted.hasError, isTrue);
      expect(exhausted.isLoading, isFalse);
      expect(exhausted.error, isA<PhoneSkillException>());
      await tester.pump(const Duration(milliseconds: 6400));
      await _flush(tester);
      expect(native.reads, 11);

      h.visible.value = false;
      await _flush(tester);
      h.visible.value = true;
      await _flush(tester);
      expect(containerOf(tester), same(h.container));
      expect(h.container.read(phoneSkillsProvider).hasError, isTrue);
      expect(native.reads, 11);

      // The installation page can cover the chat. Leave no active skill
      // consumer while the version changes, then resume in a new local chat.
      h.visible.value = false;
      await _flush(tester);
      await h.container.read(localRuntimeProvider.notifier).install();
      await _flush(tester);
      expect(h.runtime.installs, 1);
      expect(native.reads, 11); // Installing alone has not changed the version.
      h.runtime.report(const RuntimeStatus(phase: RuntimePhase.installed, installedVersion: 'v1'));
      await _flush(tester);
      h.container.read(activeHostProvider.notifier).select(HostRef.local);
      expect(h.container.read(currentSessionProvider), isNull);
      h.container.read(currentSessionProvider.notifier).select(_localSession);
      h.visible.value = true;
      await _flush(tester);
      expect(containerOf(tester), same(h.container));
      expect(native.reads, 12); // Recovery still encounters one normal IO failure.

      native.listing = _listing();
      await tester.pump(const Duration(milliseconds: 200));
      await _flush(tester);
      expect(native.reads, 13);
      expect(h.container.read(phoneSkillsProvider).hasError, isFalse);
      expect(h.container.read(phoneSkillsProvider).value!.drafts, isEmpty);

      final local = _draft('local', '本机草稿');
      native.listing = _listing([_draft('remote', '远程草稿', session: _remoteSession), local]);
      native.pushSkill({'type': 'skillDraft', 'draft': local});
      await _flush(tester);
      expect(native.reads, 14);
      expect(find.byType(PhoneSkillDraftCard), findsOneWidget);
      expect(find.text('本机草稿'), findsOneWidget);
      expect(find.text('远程草稿'), findsNothing);
      expect(h.container.read(activeHostProvider), HostRef.local);

      for (final phase in [
        RuntimePhase.starting,
        RuntimePhase.running,
        RuntimePhase.stopping,
        RuntimePhase.installed,
      ]) {
        h.runtime.report(RuntimeStatus(phase: phase, installedVersion: 'v1'));
        await _flush(tester);
        expect(native.reads, 14);
      }
      expect(tester.takeException(), isNull);
    } finally {
      await h.close(tester);
    }
  });

  testWidgets('an exhausted installed chat lists its saved draft when the app returns', (tester) async {
    final native = _Native()..listing = _io;
    final h = await _pump(
      tester,
      native: native,
      runtime: _Runtime(const RuntimeStatus(phase: RuntimePhase.installed, installedVersion: 'v1')),
    );
    Future<void> background() async {
      for (final state in [AppLifecycleState.inactive, AppLifecycleState.hidden, AppLifecycleState.paused]) {
        tester.binding.handleAppLifecycleStateChanged(state);
      }
      await _flush(tester);
    }

    Future<void> foreground() async {
      for (final state in [AppLifecycleState.hidden, AppLifecycleState.inactive, AppLifecycleState.resumed]) {
        tester.binding.handleAppLifecycleStateChanged(state);
      }
      await _flush(tester);
    }

    try {
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      h.container.read(activeHostProvider.notifier).select(HostRef.local);
      await _flush(tester);
      h.container.read(currentSessionProvider.notifier).select(_localSession);
      await _flush(tester);
      await background();
      await foreground();
      expect(native.reads, 1); // The scheduled first retry still owns this read.
      for (final ms in [200, 400, 800, 1600, 3200, 6400, 6400, 6400, 6400, 6400]) {
        await tester.pump(Duration(milliseconds: ms));
        await _flush(tester);
      }
      expect(native.reads, 11);
      expect(native.listening, isFalse);
      await background();
      final memo = _draft('memo', 'Weekly notes');
      native.listing = _listing([memo]);
      native.pushSkill({'type': 'skillDraft', 'draft': memo});
      await _flush(tester);
      expect(native.reads, 11);
      await foreground();
      expect(native.reads, 12);
      expect(native.listening, isTrue);
      expect(find.byKey(const ValueKey('phone-skill-banner-memo')), findsOneWidget);
      await background();
      await foreground();
      expect(native.reads, 12);
    } finally {
      await h.close(tester);
    }
  });

  testWidgets('drafts saved during the initial list request refresh the chat banner once', (tester) async {
    final native = _Native();
    final snapshot = native.holdRead();
    final h = await _pump(tester, native: native);
    try {
      final other = _draft('other', '其他会话的草稿');
      final draft = _draft('new', '刚生成的草稿', session: _remoteSession);
      native.listing = _listing([other, draft]);
      native.pushSkill({'type': 'skillDraft', 'draft': other});
      native.pushSkill({'type': 'skillDraft', 'draft': draft});
      await _flush(tester);
      expect(native.reads, 1);
      snapshot.complete(_listing());
      await _flush(tester);
      expect(native.reads, 2);
      expect(find.text('刚生成的草稿'), findsOneWidget);
      expect(find.text('其他会话的草稿'), findsNothing);
      expect(tester.takeException(), isNull);
    } finally {
      await h.close(tester);
    }
  });

  for (final (session, visible, change) in [
    (_remoteSession, true, 'promoted'),
    (_remoteSession, true, 'suspended'),
    (_localSession, true, 'promoted'),
    (_remoteSession, false, 'promoted'),
  ]) {
    testWidgets('outcome during the first listing reaches only its active chat ($session, $visible, $change)', (
      tester,
    ) async {
      final native = _Native();
      final snapshot = native.holdRead();
      final h = await _pump(tester, native: native);
      try {
        expect(native.reads, 1);
        expect(native.listening, isTrue);
        if (!visible) {
          h.visible.value = false;
          await _flush(tester);
        }
        native.pushSkill(_outcome('计时技能', session: session, change: change));
        await _flush(tester);
        h.visible.value = true;
        await _flush(tester);
        final expected = visible && session == _remoteSession ? findsOneWidget : findsNothing;
        expect(find.byType(SnackBar), expected);
        expect(find.textContaining('计时技能'), expected);
        expect(find.byType(SnackBarAction), change == 'suspended' ? findsOneWidget : findsNothing);
        expect(native.reads, 1);

        snapshot.complete(_listing());
        await _flush(tester);
        expect(native.reads, 2);
        expect(find.byType(SnackBar), expected);
        expect(tester.takeException(), isNull);
      } finally {
        await h.close(tester);
      }
    });
  }

  testWidgets('an outcome delivered alongside the first result creates exactly one notice', (tester) async {
    final native = _Native();
    final first = native.holdRead();
    final h = await _pump(tester, native: native);
    try {
      native.pushSkill(_outcome('名单返回时的提示'));
      first.complete(_listing());
      await _flush(tester);
      expect(native.reads, 2);
      expect(find.textContaining('名单返回时的提示'), findsOneWidget);
      ScaffoldMessenger.of(tester.element(find.byType(PhoneSkillBanner))).removeCurrentSnackBar();
      await tester.pump(const Duration(milliseconds: 300));
      await _flush(tester);
      expect(find.byType(SnackBar), findsNothing);
      expect(native.reads, 2);
    } finally {
      await h.close(tester);
    }
  });

  testWidgets('a chat receives outcomes while retrying a first list that has never succeeded', (tester) async {
    final native = _Native()..listing = _io;
    final h = await _pump(tester, native: native);
    try {
      expect(native.listening, isFalse);
      final retry = native.holdRead();
      await tester.pump(const Duration(milliseconds: 200));
      await _flush(tester);
      expect(native.reads, 2);
      native.pushSkill(_outcome('首次读取重试中的提示'));
      await _flush(tester);
      expect(find.textContaining('首次读取重试中的提示'), findsOneWidget);
      expect(native.reads, 2);
      native.listing = _listing();
      retry.complete(native.listing);
      await _flush(tester);
      expect(native.reads, 3);
    } finally {
      await h.close(tester);
    }
  });

  testWidgets('a chat with a successful listing still receives outcomes while the next installation read fails', (
    tester,
  ) async {
    final native = _Native();
    final h = await _pump(
      tester,
      native: native,
      runtime: _Runtime(const RuntimeStatus(phase: RuntimePhase.installed, installedVersion: 'one')),
    );
    try {
      expect(native.reads, 1);
      native.listing = _io;
      h.runtime.report(const RuntimeStatus(phase: RuntimePhase.installed, installedVersion: 'two'));
      await _flush(tester);
      expect(native.reads, 2);
      native.pushSkill(_outcome('读取失败期间的提示'));
      await _flush(tester);
      expect(find.textContaining('读取失败期间的提示'), findsOneWidget);
      expect(native.listening, isTrue);
      expect(native.reads, 2);
      for (final ms in [200, 400, 800, 1600, 3200, 6400, 6400, 6400, 6400, 6400]) {
        await tester.pump(Duration(milliseconds: ms));
        await _flush(tester);
      }
      expect(native.reads, 12);
      expect(h.container.read(phoneSkillsProvider).isLoading, isFalse);
      native.pushSkill(_outcome('重试耗尽后的提示'));
      await _flush(tester);
      expect(find.textContaining('重试耗尽后的提示'), findsOneWidget);
      expect(native.reads, 12);
      h.visible.value = false;
      await _flush(tester);
      expect(native.listening, isFalse);
    } finally {
      await h.close(tester);
    }
  });

  testWidgets('a retained banner receives outcomes only from its current container', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final native = _Native()..install();
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    final sinks = <String, MockStreamHandlerEventSink>{};
    final handshakes = <String>[];
    final runtime = _Runtime();
    ProviderContainer scope(String name) {
      final events = EventChannel('test/skill-outcomes/$name');
      messenger.setMockStreamHandler(
        events,
        MockStreamHandler.inline(
          onListen: (_, sink) {
            handshakes.add('listen:$name');
            sinks[name] = sink;
          },
          onCancel: (_) => handshakes.add('cancel:$name'),
        ),
      );
      addTearDown(() => messenger.setMockStreamHandler(events, null));
      return ProviderContainer(
        overrides: [
          phoneChannelProvider.overrideWithValue(PhoneChannel(events: events)),
          runtimeBridgeProvider.overrideWithValue(runtime),
        ],
      );
    }

    final old = scope('old'), current = scope('current');
    final selected = ValueNotifier(old);
    try {
      old.read(phoneSkillsProvider);
      current.read(phoneSkillsProvider);
      await tester.pumpWidget(
        goldenApp(
          brightness: Brightness.light,
          home: Scaffold(
            body: ValueListenableBuilder<ProviderContainer>(
              valueListenable: selected,
              builder: (_, container, child) => UncontrolledProviderScope(container: container, child: child!),
              child: const PhoneSkillBanner(sessionId: _remoteSession),
            ),
          ),
        ),
      );
      await _flush(tester);
      final banner = tester.element(find.byType(PhoneSkillBanner));
      expect(handshakes, unorderedEquals(['listen:old', 'listen:current']));
      expect(native.reads, 2);
      selected.value = current;
      await _flush(tester);
      expect(tester.element(find.byType(PhoneSkillBanner)), same(banner));
      expect(native.reads, 2);

      Future<bool> visibleFrom(String name) async {
        sinks[name]!.success(_outcome(name));
        await _flush(tester);
        final shown = find.textContaining(name).evaluate().isNotEmpty;
        if (shown) {
          ScaffoldMessenger.of(banner).removeCurrentSnackBar();
          await _flush(tester);
        }
        return shown;
      }

      final oldShown = await visibleFrom('old');
      final currentShown = await visibleFrom('current');
      expect((oldShown, currentShown), (false, true));
      expect(handshakes, unorderedEquals(['listen:old', 'listen:current']));
      expect(native.reads, 4);
      expect(tester.takeException(), isNull);
    } finally {
      await tester.pumpWidget(const SizedBox.shrink());
      old.dispose();
      current.dispose();
      await _flush(tester);
      selected.dispose();
      native.uninstall();
      await runtime.stream.close();
    }
  });

  testWidgets('a retired initial read cannot add another skill event subscription', (tester) async {
    final native = _Native();
    final old = native.holdRead();
    final h = await _pump(
      tester,
      native: native,
      runtime: _Runtime(const RuntimeStatus(phase: RuntimePhase.installing)),
    );
    try {
      expect(native.reads, 1);
      final current = native.holdRead();
      h.runtime.report(const RuntimeStatus(phase: RuntimePhase.installed, installedVersion: 'v1'));
      await _flush(tester);
      expect(native.reads, 2);

      // Native installation and list reads share a worker. Its version event
      // can reach Dart before the older queued list response; keep list replies
      // FIFO, with the replacement build pending when the old response arrives.
      old.complete(_listing([_draft('old', '旧草稿', session: _remoteSession)]));
      await _flush(tester);
      expect(h.container.read(phoneSkillsProvider).isLoading, isTrue);
      final draft = _draft('current', '当前草稿', session: _remoteSession);
      native.listing = _listing([draft]);
      current.complete(native.listing);
      await _flush(tester);
      expect(find.text('当前草稿'), findsOneWidget);
      expect(find.text('旧草稿'), findsNothing);

      native.pushSkill({'type': 'skillDraft', 'draft': draft});
      await _flush(tester);
      expect(native.reads, 3); // One event, one live controller subscription.
      expect(tester.takeException(), isNull);
    } finally {
      await h.close(tester);
    }
  });

  testWidgets('a retired event reload cannot replace the new build while it is pending', (tester) async {
    final native = _Native();
    final h = await _pump(
      tester,
      native: native,
      runtime: _Runtime(const RuntimeStatus(phase: RuntimePhase.installed, installedVersion: 'v1')),
    );
    try {
      final reads = native.reads;
      expect(reads, 1);
      h.runtime.report(const RuntimeStatus(phase: RuntimePhase.installing, installedVersion: 'v1'));
      final old = native.holdRead();
      final oldDraft = _draft('old', '旧草稿', session: _remoteSession);
      native.pushSkill({'type': 'skillDraft', 'draft': oldDraft});
      native.pushSkill({'type': 'skillDraft', 'draft': _draft('another-old', 'Earlier draft')});
      await _flush(tester);
      expect(native.reads, reads + 1);

      final current = native.holdRead();
      h.runtime.report(const RuntimeStatus(phase: RuntimePhase.installed, installedVersion: 'v2'));
      await _flush(tester);
      expect(native.reads, reads + 2);
      old.complete(_listing([oldDraft])); // The older native reply still arrives first.
      await _flush(tester);
      final waiting = h.container.read(phoneSkillsProvider);
      expect(waiting.isLoading, isTrue);
      expect(waiting.value?.drafts ?? const [], isEmpty);
      expect(find.text('旧草稿'), findsNothing);

      final draft = _draft('current', '当前草稿', session: _remoteSession);
      native.listing = _listing([draft]);
      current.complete(native.listing);
      await _flush(tester);
      expect(find.text('当前草稿'), findsOneWidget);
      native.pushSkill({'type': 'skillDraft', 'draft': draft});
      await _flush(tester);
      expect(native.reads, reads + 3);
      expect(tester.takeException(), isNull);
    } finally {
      await h.close(tester);
    }
  });

  testWidgets('a burst of skill events catches up once while a manual reload keeps its own reply', (tester) async {
    final native = _Native();
    final h = await _pump(tester, native: native);
    try {
      final baseline = native.reads;
      expect(baseline, 1);
      final first = native.holdRead();
      final explicit = native.holdRead();
      final catchUp = native.holdRead();
      final drafts = [
        for (final id in ['a', 'b', 'c', 'd']) _draft(id, 'Draft $id'),
      ];
      for (final draft in drafts) {
        native.pushSkill({'type': 'skillDraft', 'draft': draft});
      }
      final latest = _listing(drafts.reversed.toList());
      await _flush(tester);
      expect(native.reads, baseline + 1);

      final manual = h.container.read(phoneSkillsProvider.notifier).reload();
      await _flush(tester);
      expect(native.reads, baseline + 2);
      first.complete(latest);
      await _flush(tester);
      expect(native.reads, baseline + 3);
      explicit.complete(_io);
      await manual;
      final error = h.container.read(phoneSkillsProvider).error as PhoneSkillException;
      expect(error.code, 'io');
      catchUp.complete(latest);
      await _flush(tester);
      expect(h.container.read(phoneSkillsProvider).requireValue.drafts.map((d) => d.id), ['d', 'c', 'b', 'a']);
      expect(native.reads, baseline + 3);
    } finally {
      await h.close(tester);
    }
  });

  testWidgets('installation without a skill consumer does not create its controller', (tester) async {
    final native = _Native();
    final h = await _pump(tester, native: native, showBanner: false);
    try {
      expect(h.container.exists(phoneSkillsProvider), isFalse);
      h.runtime.report(const RuntimeStatus(phase: RuntimePhase.installed, installedVersion: 'v1'));
      await _flush(tester);
      expect(h.container.exists(phoneSkillsProvider), isFalse);
      expect(native.reads, 0);
      expect(tester.takeException(), isNull);
    } finally {
      await h.close(tester);
    }
  });
}
