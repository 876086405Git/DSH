import 'dart:convert';

import 'package:dsh_app/tavern/tavern_island_story.dart';
import 'package:dsh_tavern/dsh_tavern.dart';
import 'package:flutter_test/flutter_test.dart';

const _selected = TavernScriptMessageRef(chatId: 'chat', nodeId: 'selected');
const _sibling = TavernScriptMessageRef(chatId: 'chat', nodeId: 'sibling');

TavernScriptSwipe _swipe(TavernScriptMessageRef ref, int id, Object? value, {bool present = true}) =>
    TavernScriptSwipe(ref: ref, swipeId: id, text: 'reply', hasData: present, rawData: value);

TavernScriptMessage _message(Object? value, {List<TavernScriptSwipe> swipes = const []}) => TavernScriptMessage(
  messageId: 0,
  ref: _selected,
  name: 'Speaker',
  role: TavernScriptRole.assistant,
  nativeRole: TavernRole.character,
  message: 'reply',
  hasData: true,
  rawData: value,
  swipes: swipes,
);

void main() {
  test('floor data keeps detached nested values and live map views', () {
    final input = {
      'rows': [
        {'name': 'original'},
      ],
      'keep': null,
    };
    final message = _message(input);
    final swipe = _swipe(_selected, 0, input);
    for (final read in [message.deferredData, swipe.deferredData]) {
      final first = read()!;
      final second = read()!;
      final keys = first.keys;
      final entries = first.entries;
      final cast = first.cast<String, Object?>();
      final rows = first['rows']! as List<Object?>;
      (rows.single! as Map<String, Object?>)['name'] = 'edited';
      cast['new'] = 2;
      first.remove('keep');
      expect(keys, ['rows', 'new']);
      expect(entries.map((e) => e.key), ['rows', 'new']);
      expect(jsonDecode(jsonEncode(second)), input);
      expect(read(), input);
      cast.clear();
      expect(first, isEmpty);
      expect(second.keys, ['rows', 'keep']);
    }
    expect(message.rawData, input);
    expect(swipe.rawData, input);
  });

  test('first writes, clearing and custom swipe getters keep normal Map behavior', () {
    final swipe = _swipe(_selected, 0, {'old': 1, 'word': 'text'});
    final cleared = swipe.deferredData()!;
    cleared.clear();
    cleared.clear();
    cleared['added'] = 2;
    expect(cleared, {'added': 2});
    final map = swipe.deferredData()!;
    final inserted = <int>[];
    map['added'] = inserted;
    inserted.add(3);
    expect(map['added'], same(inserted));
    final numbers = map.cast<String, int>();
    numbers.remove('old');
    expect(map.containsKey('old'), isFalse);
    expect(() => numbers['word'], throwsA(isA<TypeError>()));
    expect(swipe.data, {'old': 1, 'word': 'text'});
    expect(_CustomSwipe().deferredData(), {'custom': true});
  });

  test('absent and invalid data retain their distinct shapes', () {
    final absent = _swipe(_sibling, 1, null, present: false);
    final empty = _swipe(_sibling, 1, <String, Object?>{});
    for (final swipe in [absent, empty]) {
      swipe.deferredData()!['local'] = true;
      expect(swipe.deferredData(), isEmpty);
    }
    expect(_swipe(_sibling, 1, ['invalid']).deferredData(), isNull);
    expect(_message(null).deferredData(), isNull);
  });

  test('an island keeps selected and sibling variables separate at the same floor', () {
    final message = _message({'score': 1}, swipes: [
      _swipe(_selected, 0, {'score': 1}),
      _swipe(_sibling, 1, {'score': 9}),
    ]);
    final snapshot = TavernScriptSnapshot(
      context: const TavernScriptContext(id: 'c', engineEpoch: 'e', instanceId: 'islands'),
      engineEpoch: 'e',
      lastSeq: 0,
      pathRevision: 'p',
      messages: [message],
      capabilities: TavernScriptCapabilities(adapterVersion: 'test', methods: {}, scopes: {}, hostAttached: true),
    );
    final story = TavernIslandStory.of(snapshot);
    expect(jsonDecode(jsonEncode(story.floors['sibling']!.data)), {'score': 9});
    expect(jsonDecode(jsonEncode(story.last.data)), {'score': 1});
    story.floors['selected']!.data['score'] = 4;
    expect(story.words[0]!.data['score'], 1);
    expect(story.last.data['score'], 1);
    expect(story.floors['sibling']!.data['score'], 9);
    expect(message.data, {'score': 1});
    expect(TavernIslandStory.of(snapshot).floors['selected']!.data['score'], 1);
  });
}

class _CustomSwipe extends TavernScriptSwipe {
  _CustomSwipe() : super(ref: _sibling, swipeId: 1, text: 'reply');

  @override
  TavernJsonObject get data => {'custom': true};
}
