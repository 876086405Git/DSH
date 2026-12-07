import 'dart:async';
import 'dart:convert';

import 'package:dsh_app/tavern/tavern_bookmarks.dart';
import 'package:dsh_tavern/dsh_tavern.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_platform_interface.dart';

class _ColdStore extends InMemorySharedPreferencesStore {
  _ColdStore(Map<String, List<String>> chats)
    : super.withData({
        for (final chat in chats.entries)
          'flutter.tavern.bookmarks.${chat.key}': jsonEncode([
            for (final id in chat.value) TavernBookmark.of(_message(id)).toJson(),
          ]),
      });

  final read = Completer<void>();
  final release = Completer<void>();

  @override
  Future<Map<String, Object>> getAll() async {
    if (!read.isCompleted) read.complete();
    await release.future;
    return super.getAll();
  }

  Future<List<String>> persisted(String chat) async {
    final value = (await super.getAll())['flutter.tavern.bookmarks.$chat'] as String?;
    if (value == null) return [];
    return [for (final row in jsonDecode(value) as List) row['nodeId'] as String];
  }
}

TavernMessage _message(String id) =>
    TavernMessage(nodeId: id, role: TavernRole.user, speaker: 'You', text: id, at: DateTime.utc(2026, 1));

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late _ColdStore store;
  late ProviderContainer container;
  setUp(() {
    final previous = SharedPreferencesStorePlatform.instance;
    SharedPreferences.resetStatic();
    store = _ColdStore({
      'a': ['one', 'two', 'three'],
      'b': ['other', 'saved'],
    });
    SharedPreferencesStorePlatform.instance = store;
    container = ProviderContainer();
    addTearDown(() {
      container.dispose();
      SharedPreferences.resetStatic();
      SharedPreferencesStorePlatform.instance = previous;
    });
  });

  List<String> visible(String chat) => [for (final mark in container.read(tavernBookmarksProvider(chat))) mark.nodeId];

  for (final (target, added, expected) in [
    ('new', true, ['new', 'one', 'two', 'three']),
    ('one', false, ['two', 'three']),
  ]) {
    test('cold toggle of $target uses the saved list and preserves its order', () async {
      final marks = container.read(tavernBookmarksProvider('a').notifier);
      final toggle = marks.toggle(_message(target));
      await store.read.future;
      store.release.complete();

      expect(await toggle, added);
      expect(visible('a'), expected);
      expect(await store.persisted('a'), expected);
      expect(await store.persisted('b'), ['other', 'saved']);
    });
  }

  for (final (target, expected) in [
    ('two', ['one', 'three']),
    ('absent', ['one', 'two', 'three']),
  ]) {
    test('cold remove of $target preserves all other bookmarks', () async {
      final marks = container.read(tavernBookmarksProvider('a').notifier);
      final remove = marks.remove(target);
      await store.read.future;
      store.release.complete();

      await remove;
      expect(visible('a'), expected);
      expect(await store.persisted('a'), expected);
    });
  }

  for (final warm in [false, true]) {
    test('dispose during ${warm ? 'warm' : 'cold'} edits leaves an owned result', () async {
      final owner = ProviderContainer();
      final marks = owner.read(tavernBookmarksProvider('a').notifier);
      await store.read.future;
      if (warm) {
        store.release.complete();
        await marks.remove('absent');
      }
      final added = marks.toggle(_message('new'));
      final remove = marks.remove('one');
      owner.dispose();
      if (!warm) store.release.complete();

      expect(await added, warm);
      await remove;
      expect(await store.persisted('a'), warm ? ['new', 'two', 'three'] : ['one', 'two', 'three']);
    });
  }

  test('overlapping cold operations preserve each chat and toggle in invocation order', () async {
    final a = container.read(tavernBookmarksProvider('a').notifier);
    final b = container.read(tavernBookmarksProvider('b').notifier);
    final first = a.toggle(_message('two'));
    final second = a.toggle(_message('two'));
    final other = b.remove('other');
    await store.read.future;
    store.release.complete();

    expect(await first, isFalse);
    expect(await second, isTrue);
    await other;
    expect(visible('a'), ['two', 'one', 'three']);
    expect(visible('b'), ['saved']);
    expect(await store.persisted('a'), visible('a'));
    expect(await store.persisted('b'), visible('b'));
  });
}
