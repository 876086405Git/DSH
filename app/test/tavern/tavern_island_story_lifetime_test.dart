import 'dart:async';

import 'package:dsh_app/tavern/tavern_island_story.dart';
import 'package:dsh_app/tavern/tavern_preview.dart';
import 'package:dsh_app/tavern/tavern_provider.dart';
import 'package:dsh_tavern/dsh_tavern.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

class _StoryBridge implements TavernScriptBridge {
  final openings = <Completer<TavernScriptContext>>[];
  final reads = <String>[];
  final pending = <String, Completer<TavernScriptSnapshot>>{};
  final closed = <String>[];
  var watched = 0;
  var unwatched = 0;

  @override
  Future<TavernScriptContext> openContext(TavernScriptContextSpec spec) {
    expect(spec.chatId, 'story');
    final gate = Completer<TavernScriptContext>();
    openings.add(gate);
    return gate.future;
  }

  @override
  Stream<TavernScriptEvent> watchEvents({String? chatId}) {
    watched++;
    return StreamController<TavernScriptEvent>.broadcast(onCancel: () => unwatched++).stream;
  }

  @override
  Future<TavernScriptSnapshot> snapshot(String contextId) {
    reads.add(contextId);
    return (pending[contextId] = Completer<TavernScriptSnapshot>()).future;
  }

  @override
  Future<void> closeContext(String contextId) async => closed.add(contextId);

  TavernScriptContext opened(int index, String id) {
    final value = TavernScriptContext(id: id, engineEpoch: 'test', instanceId: 'islands', chatId: 'story');
    openings[index].complete(value);
    return value;
  }

  void succeed(TavernScriptContext context) {
    pending[context.id]!.complete(TavernScriptSnapshot(
      context: context,
      engineEpoch: 'test',
      lastSeq: 0,
      pathRevision: 'r1',
      messages: const [],
      variableSnapshots: const [],
      presetId: 'test-preset',
      personaId: 'test-persona',
      memberCharacterIds: const [],
      resourceRefs: const {},
      capabilities: PreviewTavern().scripts.capabilities,
    ));
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Tavern extends PreviewTavern {
  _Tavern(this.bridge);
  final _StoryBridge bridge;
  @override
  TavernScriptBridge get scripts => bridge;
}

void main() {
  late _StoryBridge bridge;
  late ProviderContainer container;
  final provider = tavernIslandStoryProvider('story');

  Future<void> flush() async {
    await container.pump();
    await Future<void>.delayed(Duration.zero);
  }

  setUp(() {
    bridge = _StoryBridge();
    container = ProviderContainer(overrides: [tavernProvider.overrideWith((ref) => _Tavern(bridge))]);
    addTearDown(container.dispose);
  });

  test('a story context returned after the last reader left is closed without a snapshot', () async {
    final reader = container.listen(provider, (_, _) {});
    expect(bridge.openings, hasLength(1));
    reader.close();
    await flush();
    expect(bridge.unwatched, 1);

    bridge.opened(0, 'A');
    await Future<void>.delayed(Duration.zero);
    expect(bridge.reads, isEmpty);
    expect(bridge.closed, ['A']);
  });

  test('a snapshot already in flight before disposal can fail without a second close', () async {
    final reader = container.listen(provider, (_, _) {});
    bridge.opened(0, 'A');
    await Future<void>.delayed(Duration.zero);
    expect(bridge.reads, ['A']);
    reader.close();
    await flush();
    expect(bridge.closed, ['A']);

    bridge.pending['A']!.completeError(StateError('The old context is closed.'));
    await Future<void>.delayed(Duration.zero);
    expect(bridge.closed, ['A']);
    expect(bridge.unwatched, 1);
  });

  test('removing one of two readers keeps the shared story open for the other', () async {
    final left = container.listen(provider, (_, _) {});
    final right = container.listen(provider, (_, _) {});
    left.close();
    await flush();
    expect([bridge.openings.length, bridge.watched, bridge.unwatched], [1, 1, 0]);

    final a = bridge.opened(0, 'A');
    await Future<void>.delayed(Duration.zero);
    bridge.succeed(a);
    await container.read(provider.future);
    expect(right.read().requireValue.last.floor, -1);
    expect(bridge.closed, isEmpty);
    right.close();
    await flush();
    expect(bridge.closed, ['A']);
  });

  test('reopening the same chat keeps the new story when the old open arrives late', () async {
    final first = container.listen(provider, (_, _) {});
    first.close();
    await flush();
    final next = container.listen(provider, (_, _) {});
    expect(bridge.openings, hasLength(2));

    final b = bridge.opened(1, 'B');
    await Future<void>.delayed(Duration.zero);
    bridge.succeed(b);
    await container.read(provider.future);
    bridge.opened(0, 'A');
    await Future<void>.delayed(Duration.zero);
    expect(bridge.reads, ['B']);
    expect(bridge.closed, ['A']);
    expect(next.read().requireValue.last.floor, -1);
    next.close();
    await flush();
    expect(bridge.closed, ['A', 'B']);
    expect([bridge.watched, bridge.unwatched], [2, 2]);
  });
}
