import 'package:dsh_app/phone/operator/phone_operator_receipts.dart';
import 'package:dsh_app/phone/operator/phone_operator_request_log.dart';
import 'package:flutter_test/flutter_test.dart';

PhoneOperatorRequestReceipt _receipt(int task, String request, {int? inputTokens}) => PhoneOperatorRequestReceipt(
  requestId: request,
  nativeTaskId: task,
  startedAt: Duration.zero,
  endedAt: const Duration(milliseconds: 1),
  outcome: PhoneOperatorRequestOutcome.success,
  inputTokens: inputTokens,
  outputTokens: null,
  cachedInputTokens: null,
  cachedInputSource: null,
);

void main() {
  test('retains the latest 50 task identities, regardless of how many requests each made', () {
    final log = PhoneOperatorRequestLog();
    addTearDown(log.dispose);
    for (var i = 0; i < 50; i++) {
      log.record(_receipt(7, 'r$i'), traceProcessId: 'process$i');
    }
    final snapshot = log.peek(7, traceProcessId: 'process0');
    for (var i = 0; i < 60; i++) {
      log.record(_receipt(7, 'later$i', inputTokens: 0), traceProcessId: 'process49');
    }
    log.record(_receipt(7, 'also earlier'), traceProcessId: 'process0');
    log.record(_receipt(8, 'new'), traceProcessId: 'process50');

    expect(log.peek(7, traceProcessId: 'process0'), isEmpty);
    expect(snapshot.single.requestId, 'r0');
    expect(snapshot.single.inputTokens, isNull);
    expect(snapshot.clear, throwsUnsupportedError);
    final retained = log.peek(7, traceProcessId: 'process49');
    expect(retained, hasLength(61));
    expect(retained.last.inputTokens, 0);
    expect(log.peek(7, traceProcessId: 'process49'), retained);

    log.record(_receipt(7, 'late'), traceProcessId: 'process0');
    expect(log.peek(7, traceProcessId: 'process0').single.requestId, 'late');
    expect(log.peek(7, traceProcessId: 'process1'), isEmpty);
    expect(log.peek(8, traceProcessId: 'process50').single.requestId, 'new');
  });

  test('peek requires the matching process and take keeps legacy arrival order', () async {
    final log = PhoneOperatorRequestLog();
    final events = log.events.toList();
    final receipts = [for (var i = 0; i < 4; i++) _receipt(3, 'r$i')];
    log.record(receipts[0]);
    log.record(receipts[1], traceProcessId: 'current');
    log.record(receipts[2], traceProcessId: 'other');
    log.record(receipts[3], traceProcessId: 'current');

    expect(log.peek(3, traceProcessId: 'missing'), isEmpty);
    expect(log.peek(3, traceProcessId: 'current'), [receipts[1], receipts[3]]);
    expect(log.take(3), receipts);
    expect(log.peek(3, traceProcessId: 'current'), isEmpty);
    expect(log.take(3), isEmpty);
    log.dispose();
    expect(await events, receipts);
  });
}
