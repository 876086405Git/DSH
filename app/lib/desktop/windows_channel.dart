// Shared `dsh/windows` MethodChannel dispatcher.
//
// Multiple desktop subsystems receive native callbacks from `flutter_window.cpp`
// over `dsh/windows` (`onTrayAction`, `onDropHover`, `onDropFiles`). Keeping a
// single handler table avoids tray init/teardown overwriting drop listeners.

import 'package:flutter/services.dart';

const windowsChannel = MethodChannel('dsh/windows');

typedef WindowsCallHandler = Future<Object?> Function(Object? arguments);

final _handlers = <String, WindowsCallHandler>{};
bool _attached = false;

Future<Object?> _dispatch(MethodCall call) async {
  final handler = _handlers[call.method];
  if (handler == null) return null;
  return handler(call.arguments);
}

void addWindowsCallHandler(String method, WindowsCallHandler handler) {
  _handlers[method] = handler;
  if (!_attached) {
    windowsChannel.setMethodCallHandler(_dispatch);
    _attached = true;
  }
}

void removeWindowsCallHandler(String method) {
  _handlers.remove(method);
  if (_handlers.isEmpty && _attached) {
    windowsChannel.setMethodCallHandler(null);
    _attached = false;
  }
}
