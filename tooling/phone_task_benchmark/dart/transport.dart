import 'dart:async';
import 'dart:convert';
import 'dart:io';

/// Test transport only. Production bridge methods and their returned maps pass unchanged.
class BenchmarkRpc {
  var _nextId = 0;
  final _pending = <int, Completer<Object?>>{};

  Future<Object?> request(String method, [Object? arguments]) {
    final id = ++_nextId;
    final result = Completer<Object?>();
    _pending[id] = result;
    _write({'id': id, 'method': method, 'arguments': arguments});
    return result.future;
  }

  void _write(Map<String, Object?> message) => stdout.writeln(jsonEncode(message));

  Future<void> _answer(Map<String, dynamic> message, Future<Object?> Function(String, Object?) handle) async {
    try {
      final result = await handle(message['method'] as String, message['arguments']);
      _write({'id': message['id'], 'result': result});
    } catch (error) {
      _write({'id': message['id'], 'error': '$error'});
    }
  }

  Future<void> listen(Future<Object?> Function(String, Object?) handle) async {
    try {
      await for (final line in stdin.transform(utf8.decoder).transform(const LineSplitter())) {
        final message = jsonDecode(line) as Map<String, dynamic>;
        if (message.containsKey('method')) {
          unawaited(_answer(message, handle));
        } else {
          final result = _pending.remove(message['id'] as int)!;
          if (message.containsKey('error')) {
            result.completeError(StateError(message['error'] as String));
          } else {
            result.complete(message['result']);
          }
        }
      }
    } finally {
      for (final result in _pending.values) {
        result.completeError(StateError('Benchmark transport closed'));
      }
      _pending.clear();
    }
  }
}
