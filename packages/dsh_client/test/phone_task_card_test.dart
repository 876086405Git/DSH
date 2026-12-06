import 'package:dsh_client/dsh_client.dart';
import 'package:test/test.dart';

const task = 'mcp__phone__task';
const arguments = '{"phoneRunId":"forged"}';

SessionLogEvent start(int seq, {Object? runId, String name = task, String callId = 'same'}) =>
    SessionLogEvent.fromJson({
      'seq': seq,
      'type': 'tool/call',
      'data': {'callId': callId, 'name': name, 'arguments': arguments, 'phoneRunId': ?runId},
    });

SessionLogEvent result(int seq, {int? source, String callId = 'same'}) => SessionLogEvent.fromJson({
  'seq': seq,
  'type': 'tool/result',
  if (source != null) 'sourceEventSeqs': [source],
  'data': {
    'message': {
      'role': 'tool',
      'toolCallId': callId,
      'content': [
        {'type': 'text', 'text': 'result-$seq'},
      ],
    },
  },
});

void main() {
  test('only a real direct call updates an already materialized draft', () {
    final t = ChatTranscript();
    t.apply(
      SessionLogEvent.fromJson({
        'seq': 0,
        'type': 'assistant/message',
        'data': {
          'message': {
            'id': 'a',
            'role': 'assistant',
            'content': [
              {'type': 'tool-call', 'id': 'same', 'name': task, 'arguments': arguments},
            ],
          },
        },
      }),
    );
    ToolChatItem row() => t.items.whereType<ToolChatItem>().single;
    expect(row().phoneRunId, isNull);
    t.apply(start(1, runId: 'host-A'));
    expect(row().phoneRunId, 'host-A');
    expect(row().status, ToolStatus.running);
    for (final event in [
      start(2),
      start(2, runId: 1),
      start(2, runId: ' '),
      start(2, runId: 'host', name: 'run_code'),
    ]) {
      final other = ChatTranscript()..apply(event);
      expect(other.items.whereType<ToolChatItem>().single.phoneRunId, isNull);
    }
  });

  test('a result uses its referenced start across history pages and repeated call IDs', () {
    final t = ChatTranscript()..apply(start(3, runId: 'host-B'));
    List<ToolChatItem> rows() => t.items.whereType<ToolChatItem>().toList();
    final key = rows().single.key;
    t.apply(result(4, source: 0));
    expect(rows().single.status, ToolStatus.running);
    t.apply(result(5));
    expect(rows().single.status, ToolStatus.running);
    t.prependHistory(HistoryPage([start(0, runId: 'host-A')], false));
    expect(rows().map((e) => e.status), [ToolStatus.succeeded, ToolStatus.running]);
    expect(rows().last.key, key);
    expect(rows().first.key, isNot(key));
    t.apply(result(6, source: 3));
    expect(rows().map((e) => e.resultText), ['result-4', 'result-6']);
  });

  test('different call IDs within one run retain separate cards and results', () {
    final t = ChatTranscript()
      ..apply(start(0, runId: 'same-run', callId: 'one'))
      ..apply(start(1, runId: 'same-run', callId: 'two'))
      ..apply(result(2, source: 1, callId: 'two'));
    final rows = t.items.whereType<ToolChatItem>();
    expect(rows.map((v) => v.callId), ['one', 'two']);
    expect(rows.map((v) => v.phoneRunId), ['same-run', 'same-run']);
    expect(rows.map((v) => v.status), [ToolStatus.running, ToolStatus.succeeded]);
    expect(rows.map((v) => v.key).toSet(), hasLength(2));
  });

  test('split phone cards keep pending approvals and late decisions with their owner', () {
    final t = ChatTranscript()..apply(start(0, runId: 'A'));
    SessionLogEvent decision(String type, int seq, String id) => SessionLogEvent.fromJson({
      'seq': seq,
      'type': type,
      'data': {'id': id, 'callId': 'same', 'toolName': task, 'outcome': 'rejected'},
    });
    t.apply(decision('approval/asked', 1, 'old'));
    t.apply(result(2, source: 0));
    t.apply(start(3, runId: 'B'));
    final request = ApprovalRequest(eventId: 'current', sessionId: 's', toolName: task, callId: 'same');
    t.apply(ApprovalRequestedEvent(request));
    List<ToolChatItem> rows() => t.items.whereType<ToolChatItem>().toList();
    expect(rows().map((r) => r.pendingApproval), [null, request]);
    t.apply(decision('approval/decided', 4, 'old'));
    expect(rows().last.approvalOutcome, isNull);
    expect(rows().first.approvalOutcome, ApprovalOutcome.rejected);
    t.apply(start(5, runId: 'C'));
    expect(rows().every((r) => r.pendingApproval == null), isTrue);
    expect(t.pendingApprovals['current'], same(request));
  });

  test('old records stay readable and repeated old phone cards have distinct keys', () {
    final t = ChatTranscript()
      ..apply(start(0))
      ..apply(result(1))
      ..apply(start(2))
      ..apply(result(3, source: 2));
    final rows = t.items.whereType<ToolChatItem>();
    expect(rows.map((v) => v.status), [ToolStatus.succeeded, ToolStatus.succeeded]);
    expect(rows.map((v) => v.phoneRunId), [null, null]);
    expect(rows.map((v) => v.key).toSet(), hasLength(2));
    final paged = ChatTranscript()
      ..apply(start(2))
      ..apply(result(4, source: 0));
    expect(paged.items.whereType<ToolChatItem>().single.status, ToolStatus.running);
  });
}
