import 'json.dart';

/// A tool whose MCP server configuration the Host's import reads.
enum McpImportSourceKind {
  codex('codex'),
  claudeCode('claude-code');

  const McpImportSourceKind(this.wire);
  final String wire;

  static McpImportSourceKind? parse(Object? value) => values.where((kind) => kind.wire == value).firstOrNull;
}

/// Why a found server cannot be imported: [kind] is one of app-entry,
/// template, directory, transport, environment, entry, name-taken or draft.
/// [detail] is the unsupported transport, environment id, field or the
/// holder's name; [problems] are the form's refusals of a draft.
class McpImportBlock {
  const McpImportBlock({required this.kind, this.detail, this.problems = const []});

  final String kind;
  final String? detail;
  final List<String> problems;
}

/// One server a source file holds, as the Host previews it. Its URL stays on
/// the Host; [command] is the full command line a local command would run.
class McpImportItem {
  const McpImportItem({
    required this.id,
    required this.digest,
    required this.name,
    required this.disabled,
    this.project,
    this.command,
    this.blocked,
  });

  factory McpImportItem.fromJson(Object? value) {
    final map = asMap(value);
    if (map case {
      'id': final String id,
      'digest': final String digest,
      'name': final String name,
      'disabled': final bool disabled,
    }) {
      final blocked = asMap(map['blocked']);
      return McpImportItem(
        id: id,
        digest: digest,
        name: name,
        disabled: disabled,
        project: asString(map['project']),
        command: asString(map['command']),
        blocked: blocked == null
            ? null
            : McpImportBlock(
                kind: asString(blocked['kind']) ?? '',
                detail: asString(blocked['detail']),
                problems: asStringList(blocked['problems']),
              ),
      );
    }
    throw const FormatException('connectors/scanImports: invalid server');
  }

  final String id;

  /// The Host's keyed digest of what the import would write; an import of a
  /// changed entry is skipped rather than written.
  final String digest;
  final String name;

  /// The project directory of a Claude Code local-scope server.
  final String? project;
  final String? command;

  /// Whether the source tool has it switched off.
  final bool disabled;
  final McpImportBlock? blocked;

  Map<String, Object?> get pick => {'id': id, 'digest': digest};
}

/// One configuration file of a scan. [state] is missing, unreadable (with
/// [reason] access or syntax) or read (with its [servers]).
class McpImportSource {
  const McpImportSource({required this.kind, required this.path, required this.state, this.reason, this.servers = const []});

  factory McpImportSource.fromJson(Object? value) {
    final map = asMap(value);
    final kind = McpImportSourceKind.parse(map?['kind']);
    if (map case {'path': final String path, 'state': final String state} when kind != null) {
      return McpImportSource(
        kind: kind,
        path: path,
        state: state,
        reason: asString(map['reason']),
        servers: asListOrEmpty(map['servers']).map(McpImportItem.fromJson).toList(growable: false),
      );
    }
    throw const FormatException('connectors/scanImports: invalid source');
  }

  final McpImportSourceKind kind;
  final String path;
  final String state;
  final String? reason;
  final List<McpImportItem> servers;
}

/// What became of one picked item: imported, skipped (gone, changed since the
/// preview, or not importable), or failed with the Host's [message].
class McpImportResult {
  const McpImportResult({required this.id, required this.status, this.message});

  factory McpImportResult.fromJson(Object? value) {
    final map = asMap(value);
    if (map case {'id': final String id, 'status': final String status}) {
      return McpImportResult(id: id, status: status, message: asString(map['message']));
    }
    throw const FormatException('connectors/importServers: invalid result');
  }

  final String id;
  final String status;
  final String? message;

  bool get imported => status == 'imported';
}
