import 'json.dart';
import 'mcp_stream.dart';
import 'session_api.dart';

class McpCleanupResult {
  const McpCleanupResult({required this.closeConfirmed, this.cleanupError});

  factory McpCleanupResult.fromJson(Object? value) {
    final map = asMap(value);
    if (map case {'closeConfirmed': final bool confirmed}) {
      return McpCleanupResult(closeConfirmed: confirmed, cleanupError: asString(map['cleanupError']));
    }
    throw const FormatException('MCP: invalid cleanup result');
  }

  final bool closeConfirmed;
  final String? cleanupError;
}

/// Manager states extend the connection supervisor's states. Keep the original
/// fields so a new Host's reason is not confused with a successful connection.
class McpServerStatus {
  McpServerStatus._(this.state, this.fields);

  factory McpServerStatus.fromJson(Object? value) {
    final map = asMap(value);
    if (map case {'state': final String state}) return McpServerStatus._(state, Map.unmodifiable(map));
    throw const FormatException('MCP: invalid status');
  }

  final String state;
  final Map<String, Object?> fields;
  String? get reason => asString(fields['reason']);
  String? get lastError => asString(fields['lastError']);
  int? get attempt => asInt(fields['attempt']);
  int? get maxAttempts => asInt(fields['maxAttempts']);
  int? get toolCount => asInt(fields['toolCount']);
  int? get connectedAt => asInt(fields['connectedAt']);
  int? get nextRetryAtMs => asInt(fields['nextRetryAtMs']);
  McpCleanupResult? get cleanup => fields['result'] == null ? null : McpCleanupResult.fromJson(fields['result']);
}

class McpAuthorizationAttempt {
  const McpAuthorizationAttempt({required this.id, required this.phase, this.authorizationUrl, this.lastError});

  factory McpAuthorizationAttempt.fromJson(Object? value) {
    final map = asMap(value);
    if (map case {'id': final String id, 'phase': final String phase}) {
      return McpAuthorizationAttempt(
        id: id,
        phase: phase,
        authorizationUrl: asString(map['authorizationUrl']),
        lastError: asString(map['lastError']),
      );
    }
    throw const FormatException('MCP: invalid authorization attempt');
  }

  final String id;
  final String phase;
  final String? authorizationUrl;
  final String? lastError;
}

class McpManagedServer {
  const McpManagedServer({required this.name, required this.configured, required this.status, this.authorization});

  factory McpManagedServer.fromJson(Object? value) {
    final map = asMap(value);
    if (map case {'name': final String name, 'configured': final bool configured, 'status': final Object? status}) {
      return McpManagedServer(
        name: name,
        configured: configured,
        status: McpServerStatus.fromJson(status),
        authorization: map['authorization'] == null ? null : McpAuthorizationAttempt.fromJson(map['authorization']),
      );
    }
    throw const FormatException('mcpManager/watch: invalid server');
  }

  final String name;

  /// False for a removed row whose failed cleanup still needs attention.
  final bool configured;
  final McpServerStatus status;
  final McpAuthorizationAttempt? authorization;
}

class McpProbeResult {
  const McpProbeResult({
    required this.ok,
    required this.durationMs,
    required this.cleanup,
    this.serverInfo,
    this.toolNames = const [],
    this.truncated,
    this.stage,
    this.message,
  });

  factory McpProbeResult.fromJson(Object? value) {
    final map = asMap(value);
    if (map case {'ok': final bool ok, 'durationMs': final num duration}) {
      if (ok &&
          (map['toolNames'] is! List<Object?> ||
              (map['toolNames']! as List<Object?>).any((e) => e is! String) ||
              map['truncated'] is! bool)) {
        throw const FormatException('mcpManager/probe: invalid success');
      }
      if (!ok && (map['stage'] is! String || map['message'] is! String)) {
        throw const FormatException('mcpManager/probe: invalid failure');
      }
      return McpProbeResult(
        ok: ok,
        durationMs: duration.toDouble(),
        cleanup: McpCleanupResult.fromJson(map),
        serverInfo: asMap(map['serverInfo']),
        toolNames: asStringList(map['toolNames']),
        truncated: map['truncated'] as bool?,
        stage: asString(map['stage']),
        message: asString(map['message']),
      );
    }
    throw const FormatException('mcpManager/probe: invalid result');
  }

  final bool ok;
  final double durationMs;

  /// A successful probe can still have incomplete closure or cleanup.
  final McpCleanupResult cleanup;
  final Map<String, Object?>? serverInfo;
  final List<String> toolNames;
  final bool? truncated;
  final String? stage;
  final String? message;
}

extension McpServersApi on DshClient {
  /// Complete snapshots. Null is exact endpoint absence or a known carrier
  /// restriction; cancelling sends Mux cancel. Resubscribe after carrier loss.
  Stream<List<McpManagedServer>?> watchMcpServers() => watchMcpRemote(this, 'mcpManager/watch', (value) {
    if (value is! List<Object?>) throw const FormatException('mcpManager/watch: invalid list');
    return value.map(McpManagedServer.fromJson).toList(growable: false);
  });

  /// There is no unary list export; cancel after the initial watch snapshot.
  Future<List<McpManagedServer>?> listMcpServers() => watchMcpServers().first;

  Future<void> restartMcpServer(String name) async {
    await rpc.call('mcpManager/restart', {'name': name});
  }

  /// Probes even a disabled server without replacing its live instance.
  Future<McpProbeResult> probeMcpServer(String name) async =>
      McpProbeResult.fromJson(await rpc.call('mcpManager/probe', {'name': name}));
}
