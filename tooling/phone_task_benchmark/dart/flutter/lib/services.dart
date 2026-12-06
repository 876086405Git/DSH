/// A benchmark port for MethodChannel; Flutter's binary codec is not executed.
class MethodCall {
  const MethodCall(this.method, [this.arguments]);
  final String method;
  final dynamic arguments;
}

class MissingPluginException implements Exception {
  const MissingPluginException();
}

class MethodChannel {
  const MethodChannel(this.name);
  final String name;
  static final incoming = <String, Future<dynamic> Function(MethodCall)?>{};
  static Future<dynamic> Function(MethodCall)? outgoing;

  void setMethodCallHandler(Future<dynamic> Function(MethodCall)? handler) => incoming[name] = handler;

  Future<T?> invokeMethod<T>(String method, [dynamic arguments]) async =>
      (await outgoing!(MethodCall(method, arguments))) as T?;

  static Future<dynamic> deliver(String name, MethodCall call) => incoming[name]!(call);
}
