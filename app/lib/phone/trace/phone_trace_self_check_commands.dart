import 'package:flutter/services.dart';

import 'phone_trace_self_check.dart';

/// Local start/cancel only; results are read separately through PhoneTraceChannel.
class PhoneTraceSelfCheckCommands {
  const PhoneTraceSelfCheckCommands();
  static const _channel = MethodChannel('dsh/phone');

  Future<PhoneTraceSelfCheckStart> start() async {
    final value = await _channel.invokeMapMethod<Object?, Object?>('startPhoneTraceSelfCheck', {'v': 1});
    if (value == null) throw const FormatException('Missing local read trace');
    return PhoneTraceSelfCheckStart.fromMap(value);
  }

  Future<bool> cancel(String runHandle) async =>
      await _channel.invokeMethod<bool>('cancelPhoneTraceSelfCheck', {'v': 1, 'run_handle': runHandle}) == true;
}
