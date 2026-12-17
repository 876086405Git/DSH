// What a computer's agent host says of the gateway and of the DSH on that computer
// (docs/design/desktop.md): `/dsh-go/v1/gateway` and `/dsh-go/v1/dsh`.

import 'connection.dart';
import 'errors.dart';
import 'gateway_api.dart';
import 'json.dart';

/// The DSH of a computer, as its host sees it. DSH is optional there.
class DshOnComputer {
  const DshOnComputer({this.installed = false, this.version, this.running = false, this.port, this.token});

  factory DshOnComputer.fromJson(JsonMap json) => DshOnComputer(
    installed: json['installed'] == true,
    version: asString(json['version']),
    running: json['running'] == true,
    port: json['port'] is int ? json['port'] as int : null,
    token: asString(json['token']),
  );

  final bool installed;
  final String? version;
  final bool running;

  /// On that computer's loopback; with [token], only when it runs.
  final int? port;
  final String? token;

  bool get usable => running && port != null && token != null;
}

extension ComputerApi on DshConnection {
  static const _gateway = '/dsh-go/v1/gateway';
  static const _dsh = '/dsh-go/v1/dsh';

  Future<GatewayState> gatewayState() async =>
      GatewayState.fromJson(_answer(await get(_gateway, timeout: const Duration(seconds: 20))));

  /// [action]: `pair`, `cancel`, `join` (with [link]), `rename` (with [name]) or `remove` (with [id]).
  Future<GatewayState> gatewayDo(String action, {String? link, String? name, String? id}) async {
    final json = _answer(
      await postJson(_gateway, {
        'action': action,
        'link': ?link,
        'name': ?name,
        'id': ?id,
      }, timeout: const Duration(seconds: 30)),
    );
    return json.containsKey('id') ? GatewayState.fromJson(json) : gatewayState();
  }

  Future<DshOnComputer> dshOnComputer() async =>
      DshOnComputer.fromJson(_answer(await get(_dsh, timeout: const Duration(seconds: 20))));

  /// Finds the DSH on the computer and starts it, or uses the one that runs.
  Future<DshOnComputer> startDshOnComputer() => _dshDo('start', const Duration(seconds: 60));

  Future<DshOnComputer> installDshOnComputer() => _dshDo('install', const Duration(minutes: 5));

  Future<DshOnComputer> _dshDo(String action, Duration timeout) async =>
      DshOnComputer.fromJson(_answer(await postJson(_dsh, {'action': action}, timeout: timeout)));

  static JsonMap _answer(DshHttpResponse response) {
    final json = asMapOrEmpty(tryDecodeJson(response.text));
    if (response.statusCode == 200) return json;
    throw DshHttpException(
      response.statusCode,
      asString(asMapOrEmpty(json['error'])['message']) ?? 'the agent host refused',
    );
  }
}
