import 'dart:async';

import 'phone_operator_receipts.dart';

class PhoneOperatorRequestLog {
  static const _maxTasks = 50;
  final _tasks = <int, List<({String? traceProcessId, PhoneOperatorRequestReceipt receipt})>>{};
  final _taskOrder = <({int id, String? process})>{};
  final _events = StreamController<PhoneOperatorRequestReceipt>.broadcast();
  // The same native task can invoke the operator again, including after a handler rebuild.
  final _clock = Stopwatch()..start();

  Stream<PhoneOperatorRequestReceipt> get events => _events.stream;
  Duration now() => _clock.elapsed;

  void record(PhoneOperatorRequestReceipt receipt, {String? traceProcessId}) {
    if (_events.isClosed) return;
    final id = receipt.nativeTaskId;
    // Order by the first receipt observed for each retained task, independent of export reads.
    if (_taskOrder.add((id: id, process: traceProcessId)) && _taskOrder.length > _maxTasks) {
      final oldest = _taskOrder.first;
      _taskOrder.remove(oldest);
      final rows = _tasks[oldest.id]!;
      rows.removeWhere((row) => row.traceProcessId == oldest.process);
      if (rows.isEmpty) _tasks.remove(oldest.id);
    }
    (_tasks[id] ??= []).add((traceProcessId: traceProcessId, receipt: receipt));
    _events.add(receipt);
  }

  /// A stable, non-consuming view. An old native task number alone is not an identity.
  List<PhoneOperatorRequestReceipt> peek(int nativeTaskId, {required String traceProcessId}) => List.unmodifiable([
    for (final row in _tasks[nativeTaskId] ?? const [])
      if (row.traceProcessId == traceProcessId) row.receipt,
  ]);

  /// Removes only the receipts already recorded for this native task. Later requests can still arrive.
  List<PhoneOperatorRequestReceipt> take(int nativeTaskId) {
    _taskOrder.removeWhere((task) => task.id == nativeTaskId);
    return [for (final row in _tasks.remove(nativeTaskId) ?? const []) row.receipt];
  }

  void dispose() {
    _tasks.clear();
    _taskOrder.clear();
    unawaited(_events.close());
  }
}
