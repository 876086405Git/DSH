import 'package:dsh_client/dsh_client.dart';
import 'package:test/test.dart';

import 'support/fixtures.dart';

// Captured from the actual rc.1 pruner, HistoryController and WebController.
// Pruning changes model input; the human tool card retains its append-origin result.
void main() {
  final frames = loadJsonl('follow_tool_pruned.jsonl');
  final opening = parseFollowFrame('tool-result-surface-fixture', frames.first) as SessionSnapshotEvent;
  final original = opening.events.whereType<ToolResultEvent>().single;
  final expected = original.message.text;
  ToolChatItem result(ChatTranscript transcript) => transcript.items.whereType<ToolChatItem>().single;

  test('a live model-only replacement keeps the original tool card and complete log', () {
    final transcript = ChatTranscript()..apply(opening);
    final items = transcript.items;
    final first = result(transcript);
    expect(first.resultText, expected);
    for (final frame in frames.skip(1).take(2)) {
      transcript.apply(parseFollowFrame(opening.sessionId, frame));
    }
    expect(result(transcript).resultText, expected);
    expect(result(transcript), same(first));
    expect(transcript.items, same(items));
    final results = transcript.events.whereType<ToolResultEvent>().toList();
    expect(results, hasLength(2));
    expect(results.last.message.text, isNot(expected));
    expect(transcript.cursor, results.last.seq);
    expect(transcript.events.map((event) => event.seq), List.generate(transcript.cursor + 1, (seq) => seq));
  });

  test('a full opening and a reconnect snapshot preserve the same original tool result', () {
    final snapshot = parseFollowFrame(opening.sessionId, frames.last) as SessionSnapshotEvent;
    final cold = ChatTranscript()..apply(snapshot);
    expect(result(cold).resultText, expected);
    final transcript = ChatTranscript()..apply(opening);
    final key = result(transcript).key;
    transcript.apply(parseFollowFrame(opening.sessionId, frames.last, isResync: true));
    expect(result(transcript).resultText, expected);
    expect(result(transcript).key, key);
    expect(transcript.items.map((item) => item.key), cold.items.map((item) => item.key));
    expect(transcript.events.map((event) => event.seq), snapshot.events.map((event) => event.seq));
    expect(transcript.cursor, snapshot.cursor);
  });

  test('ordinary append results and legacy records without surface metadata still settle the card', () {
    final records = ((frames.first as Map)['records'] as List).cast<Map<Object?, Object?>>();
    for (final legacy in [false, true]) {
      final transcript = ChatTranscript();
      for (final record in records) {
        final wire = Map<String, Object?>.from(record['event'] as Map);
        if (legacy) wire.remove('surfaceOp');
        final event = SessionLogEvent.fromJson(wire);
        if (event.seq == original.seq) expect(result(transcript).status, ToolStatus.running);
        transcript.apply(event);
      }
      expect(result(transcript).status, ToolStatus.succeeded);
      expect(result(transcript).resultText, expected);
      expect(transcript.events.whereType<ToolResultEvent>().single.callSeq, original.callSeq);
    }
  });
}
