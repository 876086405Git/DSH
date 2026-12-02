import 'dart:async';
import 'dart:convert';

import 'package:dsh_app/state/compose_inbox.dart';
import 'package:dsh_app/state/draft_store.dart';
import 'package:dsh_app/state/sessions_state.dart';
import 'package:dsh_app/ui/chat/chat_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_platform_interface.dart';

import 'support/harness.dart';

class _ReadFailurePreferences extends InMemorySharedPreferencesStore {
  _ReadFailurePreferences()
    : super.withData({
        'flutter.${DraftStore.preferenceKey}': jsonEncode({
          'a': {'t': 'saved A', 'at': 1},
          'b': {'t': 'saved B', 'at': 2},
        }),
      });

  bool failRead = true;
  Completer<void>? readGate;
  int reads = 0;
  int writes = 0;

  @override
  Future<Map<String, Object>> getAll() async {
    reads++;
    await readGate?.future;
    if (failRead) throw StateError('preferences unreadable');
    return super.getAll();
  }

  @override
  Future<bool> setValue(String valueType, String key, Object value) {
    writes++;
    return super.setValue(valueType, key, value);
  }

  Future<Map<String, dynamic>> saved() async =>
      jsonDecode((await super.getAll())['flutter.${DraftStore.preferenceKey}']! as String) as Map<String, dynamic>;
}

Future<void> _initialLoad(ProviderContainer container) async {
  final done = Completer<void>();
  final subscription = container.listen(draftStoreProvider, (_, state) {
    if (state.loaded && !done.isCompleted) done.complete();
  }, fireImmediately: true);
  try {
    await done.future;
  } finally {
    subscription.close();
  }
}

void main() {
  late SharedPreferencesStorePlatform previous;
  late _ReadFailurePreferences backend;

  setUp(() {
    previous = SharedPreferencesStorePlatform.instance;
    SharedPreferences.resetStatic();
    backend = _ReadFailurePreferences();
    SharedPreferencesStorePlatform.instance = backend;
  });

  tearDown(() {
    SharedPreferences.resetStatic();
    SharedPreferencesStorePlatform.instance = previous;
  });

  Future<ProviderContainer> failedLoad() async {
    final container = ProviderContainer();
    addTearDown(container.dispose);
    await _initialLoad(container);
    expect(container.read(draftStoreProvider).loaded, isTrue);
    return container;
  }

  test('a write after an initial read failure keeps the saved drafts', () async {
    final container = await failedLoad();
    final store = container.read(draftStoreProvider.notifier);
    backend.failRead = false;
    store.save('c', 'new C', const []);
    await store.flush();

    final saved = await backend.saved();
    expect(saved.keys, unorderedEquals(['a', 'b', 'c']));
    expect(saved['a']['t'], 'saved A');
    expect(saved['b']['t'], 'saved B');
    expect(saved['c']['t'], 'new C');
  });

  test('another failed read leaves disk alone and a later flush can recover', () async {
    final container = await failedLoad();
    final store = container.read(draftStoreProvider.notifier);
    store.save('c', 'new C', const []);
    await store.flush();
    expect(backend.writes, 0);
    expect((await backend.saved()).keys, unorderedEquals(['a', 'b']));
    expect(container.read(draftStoreProvider).drafts['c']!.text, 'new C');
    expect(container.read(draftStoreProvider).loaded, isTrue);

    backend.failRead = false;
    await store.flush();
    expect((await backend.saved()).keys, unorderedEquals(['a', 'b', 'c']));
  });

  test('clearing a draft before recovery does not revive its saved text', () async {
    final container = await failedLoad();
    final store = container.read(draftStoreProvider.notifier);
    store.save('a', 'typed before recovery', const []);
    store.clear('a');
    store.save('c', 'new C', const []);
    backend.failRead = false;
    await store.flush();
    expect((await backend.saved()).keys, unorderedEquals(['b', 'c']));

    store.save('a', 'a later draft', const []);
    await store.flush();
    expect((await backend.saved())['a']['t'], 'a later draft');
  });

  test('a deleted session stays forgotten when the initial read recovers', () async {
    final container = await failedLoad();
    final store = container.read(draftStoreProvider.notifier);
    store.forget('a');
    store.save('c', 'new C', const []);
    backend.failRead = false;
    await store.flush();
    expect((await backend.saved()).keys, unorderedEquals(['b', 'c']));
    store.save('a', 'late outgoing screen', const []);
    await store.flush();
    expect((await backend.saved()).containsKey('a'), isFalse);
  });

  test('concurrent flushes wait for recovery before writing', () async {
    final container = await failedLoad();
    final store = container.read(draftStoreProvider.notifier);
    backend
      ..failRead = false
      ..readGate = Completer<void>();
    store.save('c', 'new C', const []);
    final first = store.flush();
    final second = store.flush();
    await Future<void>.value();
    expect(backend.writes, 0);
    backend.readGate!.complete();
    await Future.wait([first, second]);
    expect((await backend.saved()).keys, unorderedEquals(['a', 'b', 'c']));
  });

  for (final recovers in [false, true]) {
    test('a flush waiting for the first read retries once when recovers=$recovers', () async {
      final firstRead = Completer<void>();
      backend
        ..failRead = !recovers
        ..readGate = firstRead;
      final container = ProviderContainer();
      addTearDown(container.dispose);
      final store = container.read(draftStoreProvider.notifier);
      store.save('c', 'new C', const []);
      final saving = store.flush();
      expect(backend.reads, 1);
      expect(backend.writes, 0);

      backend.readGate = null;
      firstRead.completeError(StateError('initial preferences read failed'));
      await saving;

      expect(backend.reads, 2);
      expect(backend.writes, recovers ? 1 : 0);
      expect((await backend.saved()).keys, unorderedEquals(recovers ? ['a', 'b', 'c'] : ['a', 'b']));
      expect(container.read(draftStoreProvider).drafts['c']!.text, 'new C');
      expect(container.read(draftStoreProvider).loaded, isTrue);
    });
  }

  testWidgets('recovery fills an untouched current composer before switching away', (tester) async {
    usePhoneView(tester);
    final harness = ChatHarness(session: 'a');
    await tester.pumpWidget(testApp(const ChatScreen(), overrides: harness.overrides));
    await pumpFrames(tester);
    final container = ProviderScope.containerOf(tester.element(find.byType(ChatScreen)));
    expect(container.read(draftStoreProvider).loaded, isTrue);
    expect(tester.widget<TextField>(find.byType(TextField)).controller!.text, isEmpty);

    await tester.enterText(find.byType(TextField), 'new A');
    container.read(currentSessionProvider.notifier).select('b');
    await tester.pump();
    expect(tester.widget<TextField>(find.byType(TextField)).controller!.text, isEmpty);
    backend.failRead = false;
    await container.read(draftStoreProvider.notifier).flush();
    await tester.pump();
    expect(tester.widget<TextField>(find.byType(TextField)).controller!.text, 'saved B');

    container.read(currentSessionProvider.notifier).select('a');
    await tester.pump();
    await container.read(draftStoreProvider.notifier).flush();
    expect((await backend.saved())['b']['t'], 'saved B');
    expect(tester.widget<TextField>(find.byType(TextField)).controller!.text, 'new A');
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(milliseconds: 500));
  });

  for (final readFails in [false, true]) {
    testWidgets('a share waiting during recovery reaches the composer when readFails=$readFails', (tester) async {
      usePhoneView(tester);
      final harness = ChatHarness(session: 'a');
      await tester.pumpWidget(testApp(const ChatScreen(), overrides: harness.overrides));
      await pumpFrames(tester);
      final container = ProviderScope.containerOf(tester.element(find.byType(ChatScreen)));
      final store = container.read(draftStoreProvider.notifier);
      await tester.enterText(find.byType(TextField), 'new A');
      backend
        ..failRead = readFails
        ..readGate = Completer<void>();
      final saving = store.flush();
      await tester.pump();
      container.read(composeInboxProvider.notifier).push(const ComposeRequest(text: 'shared text'));
      await tester.pump();
      backend.readGate!.complete();
      await saving;
      await tester.pump();

      expect(container.read(composeInboxProvider), isEmpty);
      expect(container.read(currentSessionProvider), isNull);
      expect(tester.widget<TextField>(find.byType(TextField)).controller!.text, 'shared text');
      expect(container.read(draftStoreProvider).drafts['a']!.text, 'new A');
      expect(container.read(draftStoreProvider).drafts['b']?.text, readFails ? isNull : 'saved B');
      if (readFails) {
        expect(backend.writes, 0);
        expect((await backend.saved())['b']['t'], 'saved B');
      }
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(milliseconds: 500));
    });
  }
}
