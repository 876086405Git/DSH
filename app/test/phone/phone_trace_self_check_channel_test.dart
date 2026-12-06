import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:dsh_app/phone/trace/phone_trace_channel.dart';
import 'package:dsh_app/phone/trace/phone_trace_self_check_commands.dart';

import 'phone_trace_self_check_test.dart' show report;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const actionChannel = MethodChannel('dsh/phone');
  const readChannel = MethodChannel('dsh/phone/trace');
  const commands = PhoneTraceSelfCheckCommands();
  const trace = PhoneTraceChannel();
  final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  tearDown(() {
    messenger.setMockMethodCallHandler(actionChannel, null);
    messenger.setMockMethodCallHandler(readChannel, null);
  });

  test('local commands and persisted result reads use separate existing channels', () async {
    final calls = <String>[];
    messenger.setMockMethodCallHandler(actionChannel, (call) async {
      calls.add(call.method);
      if (call.method == 'startPhoneTraceSelfCheck') {
        expect(call.arguments, {'v': 1});
        return {'v': 1, 'accepted': true, 'run_handle': 'local-run'};
      }
      expect(call.method, 'cancelPhoneTraceSelfCheck');
      expect(call.arguments, {'v': 1, 'run_handle': 'local-run'});
      return true;
    });
    messenger.setMockMethodCallHandler(readChannel, (call) async {
      calls.add(call.method);
      expect(call.method, 'readSelfCheck');
      expect(call.arguments, {'run_handle': 'local-run'});
      return report();
    });
    final started = await commands.start();
    expect((await trace.readSelfCheck(started.runHandle!))!.sumMs, 5);
    expect(await commands.cancel(started.runHandle!), isTrue);
    expect(calls, ['startPhoneTraceSelfCheck', 'readSelfCheck', 'cancelPhoneTraceSelfCheck']);
  });

  test('a different run cannot satisfy this readback', () async {
    messenger.setMockMethodCallHandler(readChannel, (_) async => report());
    expect(() => trace.readSelfCheck('another-run'), throwsFormatException);
    messenger.setMockMethodCallHandler(readChannel, (_) async => null);
    expect(await trace.readSelfCheck('local-run'), isNull);
  });
}
