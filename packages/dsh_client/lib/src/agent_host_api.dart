import 'connection.dart';
import 'errors.dart';
import 'json.dart';

/// What the agent host of a computer says of itself (`/dsh-go/v1/agent-host`,
/// docs/design/agent-host.md).
class AgentHostService {
  const AgentHostService({
    this.build,
    this.updating = false,
    this.autostartSupported = false,
    this.autostart = false,
    this.autostartNeedsLogin = false,
  });

  factory AgentHostService.fromJson(Map<String, Object?> json) {
    final autostart = asMapOrEmpty(json['autostart']);
    return AgentHostService(
      build: asString(json['build']),
      updating: json['restarting'] == true,
      autostartSupported: autostart['supported'] == true,
      autostart: autostart['on'] == true,
      autostartNeedsLogin: autostart['needsLogin'] == true,
    );
  }

  /// Content hash of the version that runs; null for one started by hand (`serve`).
  final String? build;

  /// A newer version is in place and takes over once no agent works.
  final bool updating;
  final bool autostartSupported;
  final bool autostart;

  /// It waits for the user to sign in to the computer and ends when they sign out.
  final bool autostartNeedsLogin;
}

/// The version installed on a computer, as its `state.json` says.
class AgentHostInstalled {
  const AgentHostInstalled({required this.id, required this.hash, this.failed});

  static AgentHostInstalled? parse(String? text) {
    final json = asMapOrEmpty(tryDecodeJson(text ?? '')), current = asMapOrEmpty(json['current']);
    final id = asString(current['id']), hash = asString(current['hash']);
    return id == null || hash == null ? null : AgentHostInstalled(id: id, hash: hash, failed: asString(json['failed']));
  }

  /// The app version that brought it.
  final String id;

  /// Of its content.
  final String hash;

  /// The [hash] of one that did not come up and was put back.
  final String? failed;
}

/// Where a running host is, as its `host.json` says.
class AgentHostPlace {
  const AgentHostPlace({required this.port, required this.token});

  static AgentHostPlace? parse(String? text) {
    final json = asMapOrEmpty(tryDecodeJson(text ?? ''));
    final uri = Uri.tryParse(asString(json['url']) ?? ''), token = asString(json['token']);
    return uri == null || !uri.hasPort || token == null ? null : AgentHostPlace(port: uri.port, token: token);
  }

  /// On the computer's own loopback.
  final int port;
  final String token;

  /// To the host through [forward], a local address that leads to [port].
  DshConnection connection(Uri forward) {
    final authority = '127.0.0.1:$port';
    return DshConnection(
      forward,
      hostHeader: authority,
      cookie: DshCookie(name: 'dsh-go-agents-auth', value: token, authority: authority),
    );
  }
}

extension AgentHostApi on DshConnection {
  static const _path = '/dsh-go/v1/agent-host';

  Future<AgentHostService> agentHostService() async =>
      _answer(await get(_path, timeout: const Duration(seconds: 20)));

  /// Liveness check without asking the host to query installed state or OS login items.
  Future<void> agentHostPing({Duration timeout = const Duration(seconds: 10)}) async {
    final response = await get(_path, query: const {'ping': '1'}, timeout: timeout);
    final json = asMapOrEmpty(tryDecodeJson(response.text));
    if (response.statusCode == 200) {
      if (json['v'] is int && json['version'] is String) return;
      throw const DshProtocolException('invalid agent host ping');
    }
    throw DshHttpException(
      response.statusCode,
      asString(asMapOrEmpty(json['error'])['message']) ?? 'the agent host refused',
    );
  }

  /// [action]: `stop`, `restart`, or `restart-idle` once no agent works.
  Future<AgentHostService> changeAgentHost({String? action, bool? autostart}) async => _answer(
    await postJson(_path, {'action': ?action, 'autostart': ?autostart}, timeout: const Duration(seconds: 30)),
  );

  static AgentHostService _answer(DshHttpResponse response) {
    final json = asMapOrEmpty(tryDecodeJson(response.text));
    if (response.statusCode == 200) return AgentHostService.fromJson(json);
    throw DshHttpException(
      response.statusCode,
      asString(asMapOrEmpty(json['error'])['message']) ?? 'the agent host refused',
    );
  }
}
