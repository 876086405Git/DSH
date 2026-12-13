import 'json.dart';
import 'mcp_import.dart';
import 'mcp_server_draft.dart';
import 'mcp_stream.dart';
import 'session_api.dart';

export 'mcp_import.dart';
export 'mcp_server_draft.dart';

/// The experimental bundle whose Host service answers `connectors/*`. Shipped
/// profiles leave it off; the servers it saved keep running without it.
const connectorsBundle = '@deepseek-ai/dsh-client-ui-connectors';

class CustomMcpServer {
  const CustomMcpServer({
    required this.id,
    required this.name,
    required this.inherited,
    required this.state,
    this.raw,
    this.error,
  });

  factory CustomMcpServer.fromJson(Object? value) {
    final map = asMap(value);
    if (map case {
      'id': final String id,
      'name': final String name,
      'inherited': final bool inherited,
      'state': final String state,
    }) {
      return CustomMcpServer(
        id: id,
        name: name,
        inherited: inherited,
        state: state,
        raw: asMap(map['raw']),
        error: asString(map['error']),
      );
    }
    throw const FormatException('connectors/watchServers: invalid row');
  }

  final String id;
  final String name;

  /// An inherited row may be switched or edited, but the Host refuses removal.
  final bool inherited;

  /// on / off / failed describes whether the profile row runs, not its network connection.
  final String state;
  final String? error;

  /// Absent when the official form cannot edit this configuration.
  final Map<String, Object?>? raw;

  McpServerDraft? get draft => raw == null ? null : McpServerDraft.fromEntry(name, raw!);
}

class CustomMcpServerList {
  const CustomMcpServerList({required this.available, this.revision, this.servers = const []});

  factory CustomMcpServerList.fromJson(Object? value) {
    final map = asMap(value);
    if (map?['available'] == false) return const CustomMcpServerList(available: false);
    if (map case {'available': true, 'revision': final String revision, 'servers': final List<Object?> servers}) {
      return CustomMcpServerList(
        available: true,
        revision: revision,
        servers: servers.map(CustomMcpServer.fromJson).toList(growable: false),
      );
    }
    throw const FormatException('connectors/watchServers: invalid list');
  }

  final bool available;
  final String? revision;
  final List<CustomMcpServer> servers;
}

extension CustomMcpApi on DshClient {
  /// Null denotes an absent export/carrier restriction; available:false is the
  /// Host's explicit report that this profile cannot hold custom servers.
  Stream<CustomMcpServerList?> watchCustomMcpServers() =>
      watchMcpRemote(this, 'connectors/watchServers', CustomMcpServerList.fromJson);

  Future<CustomMcpServerList?> listCustomMcpServers() => watchCustomMcpServers().first;

  /// Omit [id] to add; pass the row id to edit. Every write names the revision
  /// last shown by watch. A conflict requires a fresh snapshot, not a retry.
  /// The Host may stop at a refused credential/configuration step; success is
  /// only claimed after its full call returns.
  Future<void> saveCustomMcpServer(McpServerDraft draft, {required String revision, String? id}) async {
    await rpc.call('connectors/saveServer', {'draft': draft.toJson(), 'revision': revision, 'id': ?id});
  }

  Future<void> removeCustomMcpServer(String id, {required String revision}) async {
    await rpc.call('connectors/removeServer', {'id': id, 'revision': revision});
  }

  Future<void> setCustomMcpServerEnabled(String id, bool enabled, {required String revision}) async {
    await rpc.call('connectors/setServerEnabled', {'id': id, 'enabled': enabled, 'revision': revision});
  }

  /// The Codex `config.toml` and the Claude Code `.claude.json` the Host
  /// reads, in that order, with the servers each holds. Writes nothing.
  Future<List<McpImportSource>> scanMcpImports() async =>
      asListOrEmpty(await rpc.call('connectors/scanImports')).map(McpImportSource.fromJson).toList(growable: false);

  /// Imports previewed [items], one outcome each in their order. The Host
  /// reads the files again and skips an item whose entry changed since.
  Future<List<McpImportResult>> importMcpServers(List<McpImportItem> items) async => asListOrEmpty(
    await rpc.call('connectors/importServers', {'picks': [for (final item in items) item.pick]}),
  ).map(McpImportResult.fromJson).toList(growable: false);
}
