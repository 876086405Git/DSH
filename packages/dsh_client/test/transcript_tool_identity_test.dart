import 'package:dsh_client/dsh_client.dart';
import 'package:test/test.dart';

import 'support/fixtures.dart';

// Actual rc.1 Mistral parser, AgentLoop and Tool Batch, with a loopback model peer.
// The native provider synthesizes the same nonempty ID for each step's index 0.
void main() {
  final frames = loadJsonl('follow_tool_call_identity.jsonl');
  const sessionId = 'tool-call-identity-fixture';
  final snapshot = parseFollowFrame(sessionId, frames.last) as SessionSnapshotEvent;
  final calls = snapshot.events.whereType<ToolCallEvent>().toList();
  final results = snapshot.events.whereType<ToolResultEvent>().toList();
  final expected = [
    ['toolcall0', 'fixture_probe', '{"label":"A"}', 'result-A', ToolStatus.succeeded],
    ['toolcall0', 'fixture_probe', '{"label":"B"}', 'result-B', ToolStatus.succeeded],
  ];
  List<ToolChatItem> rows(ChatTranscript t) => t.items.whereType<ToolChatItem>().toList();
  List<List<Object>> values(ChatTranscript t) => [
    for (final row in rows(t)) [row.callId, row.name, row.arguments, row.resultText, row.status],
  ];

  test('successive native calls with a reused provider ID retain their own cards and results', () {
    expect(calls.map((call) => call.seq), [10, 15]);
    expect(results.map((result) => result.callSeq), [10, 15]);
    final t = ChatTranscript();
    final starts = <int>[], dispatchKeys = <String>[], resultKeys = <String>[];
    ToolChatItem? first;
    for (final frame in frames.take(frames.length - 1)) {
      final event = parseFollowFrame(sessionId, frame);
      t.apply(event);
      if (event is AssistantMessageEvent && event.message.toolCalls.isNotEmpty) starts.add(rows(t).length);
      if (event is ToolCallEvent) dispatchKeys.add(rows(t).last.key);
      if (event is ToolResultEvent) {
        resultKeys.add(rows(t).last.key);
        if (event.seq == results.first.seq) first = rows(t).single;
      }
    }
    expect(values(t), expected);
    expect(rows(t).first, same(first));
    expect(starts, [1, 2]);
    expect(dispatchKeys, resultKeys);
    expect(rows(t).map((row) => row.key).toSet(), hasLength(2));
    expect(rows(t).map((row) => row.key), rows(ChatTranscript()..apply(snapshot)).map((row) => row.key));
    expect(t.cursor, snapshot.cursor);
    expect(t.events.map((event) => event.seq), snapshot.events.map((event) => event.seq));
  });

  test('opening and reconnect snapshots rebuild both instances in Host order', () {
    final cold = ChatTranscript()..apply(snapshot);
    final resync = ChatTranscript()..apply(parseFollowFrame(sessionId, frames.first));
    resync.apply(parseFollowFrame(sessionId, frames.last, isResync: true));
    expect([values(cold), values(resync)], [expected, expected]);
    expect(rows(cold).map((row) => row.key).toSet(), hasLength(2));
    expect(rows(resync).map((row) => row.key), rows(cold).map((row) => row.key));
    expect(resync.cursor, snapshot.cursor);
  });

  test('ordinary results still settle when a legacy Host omits source metadata', () {
    final records = ((frames.last as Map)['records'] as List).cast<Map<Object?, Object?>>();
    for (final legacy in [false, true]) {
      final t = ChatTranscript();
      for (final record in records) {
        final wire = Map<String, Object?>.from(record['event'] as Map);
        if ((wire['seq'] as int) > results.first.seq) break;
        if (legacy) {
          wire.remove('sourceEventSeqs');
          wire.remove('surfaceOp');
        }
        t.apply(SessionLogEvent.fromJson(wire));
      }
      expect(values(t), [expected.first]);
    }
    const standalone = ToolChatItem(callId: 'legacy', name: 'read', arguments: '{}', status: ToolStatus.running);
    expect(standalone.key, 'tlegacy');
  });
}
