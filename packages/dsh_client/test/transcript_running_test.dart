import 'package:dsh_client/dsh_client.dart';
import 'package:test/test.dart';

SessionLogEvent event(int seq, String type, Map<String, Object?> data) =>
    SessionLogEvent.fromJson({'seq': seq, 'time': 1000 + seq, 'type': type, 'data': data});

// Synthetic protocol windows cover running after turn/start leaves the opening.
SessionSnapshotEvent snapshot(List<SessionLogEvent> events) => SessionSnapshotEvent(
  sessionId: 's',
  header: SessionHeader.fromJson({'id': 's', 'version': 4, 'createdAt': 1000}),
  cursor: events.isEmpty ? -1 : events.last.seq,
  events: events,
  hasMore: true,
  projections: const SessionProjections(-1, {}),
  assistantRevision: 0,
);

void main() {
  final start = event(10, 'step/start', {'turn': 1, 'step': 2});
  final end = event(12, 'turn/end', {
    'turn': 1,
    'reason': {'kind': 'completed'},
  });

  test('bounded opening derives running from a retained step until turn end', () {
    final transcript = ChatTranscript()..apply(snapshot([start]));
    expect(transcript.running, isTrue);
    transcript.apply(event(11, 'step/end', {'turn': 1, 'step': 2}));
    expect(transcript.running, isTrue);
    transcript.apply(end);
    expect(transcript.running, isFalse);

    transcript.apply(snapshot([start, end]));
    expect(transcript.running, isFalse);
  });

  test('reading before a step arrives does not leave derived running stale', () {
    final eager = ChatTranscript()..apply(snapshot([]));
    final deferred = ChatTranscript()..apply(snapshot([]));
    expect(eager.running, isFalse);
    eager.apply(start);
    deferred.apply(start);
    expect(eager.running, isTrue);
    expect(deferred.running, isTrue);

    eager.apply(end);
    deferred.apply(end);
    expect(eager.running, isFalse);
    expect(deferred.running, isFalse);
  });

  test('Host status remains authoritative over retained step starts', () {
    final transcript = ChatTranscript()..apply(snapshot([start]));
    transcript.apply(const SessionStatusEvent('s', false));
    expect(transcript.running, isFalse);
    transcript.apply(event(13, 'step/start', {'turn': 1, 'step': 3}));
    expect(transcript.running, isFalse);
    transcript.apply(const SessionStatusEvent('s', true));
    expect(transcript.running, isTrue);
  });
}
