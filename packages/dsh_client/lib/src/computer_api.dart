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

  /// [action]: `pair`, `cancel`, `join` (with [link] and optional [relayToken]),
  /// `rename` (with [name]), `remove` (with [id]) or `relay`.
  Future<GatewayState> gatewayDo(String action, {String? link, String? relayToken, String? name, String? id}) async {
    final json = _answer(
      await postJson(_gateway, {
        'action': action,
        'link': ?link,
        'relayToken': ?relayToken,
        'name': ?name,
        'id': ?id,
      }, timeout: const Duration(seconds: 30)),
    );
    return json.containsKey('id') ? GatewayState.fromJson(json) : gatewayState();
  }

  /// Updates the host's gateway relay settings (`POST /dsh-go/v1/gateway` with `action: 'relay'`).
  ///
  /// Omit [token] to keep the existing relay token; pass [clearToken] `true` to clear it.
  /// Pass [clearUrl] `true` to clear the configured relay URL.
  Future<GatewayState> gatewayRelay({
    bool? enabled,
    String? url,
    bool clearUrl = false,
    String? token,
    bool clearToken = false,
  }) async {
    final json = _answer(
      await postJson(_gateway, {
        'action': 'relay',
        'enabled': ?enabled,
        if (clearUrl) 'url': null else 'url': ?url,
        if (clearToken) 'token': null else 'token': ?token,
      }, timeout: const Duration(seconds: 30)),
    );
    return json.containsKey('id') ? GatewayState.fromJson(json) : gatewayState();
  }

  Future<DshOnComputer> dshOnComputer() async =>
      DshOnComputer.fromJson(_answer(await get(_dsh, timeout: const Duration(seconds: 20))));

  /// Finds the DSH on the computer and starts it, or uses the one that runs.
  Future<DshOnComputer> startDshOnComputer() => _dshDo('start', const Duration(seconds: 75));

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
