import 'json.dart';

enum McpTransport {
  streamableHttp('streamable-http'),
  stdio('stdio');

  const McpTransport(this.wire);
  final String wire;
}

enum McpAuthentication { none, token, oauth }

class McpDraftRow {
  const McpDraftRow({required this.key, this.value = '', this.secret = false, this.ref});

  final String key;
  final String value;
  final bool secret;

  /// Keep this reference when editing a secret without entering a replacement.
  final String? ref;

  Map<String, Object?> toJson() => {'key': key, 'value': value, 'secret': secret, 'ref': ?ref};
}

/// The official form's wire draft. The Host owns validation, reference naming,
/// credential writes and cleanup; this object must not be persisted or logged.
class McpServerDraft {
  const McpServerDraft({
    required this.name,
    this.transport = McpTransport.streamableHttp,
    this.url = '',
    this.headers = const [],
    this.command = '',
    this.args = const [],
    this.env = const [],
    this.cwd = '',
    this.auth = McpAuthentication.none,
    this.token = '',
    this.tokenRef,
    this.clientId = '',
    this.scope = '',
  });

  /// Mirrors the Host form's draftFromEntry. Stored credential references stay
  /// references; leaving their values blank keeps them during an edit.
  factory McpServerDraft.fromEntry(String name, Map<String, Object?> raw) {
    final headers = asMapOrEmpty(raw['headers']);
    final authorization = headers.keys.where((key) => key.toLowerCase() == 'authorization').firstOrNull;
    final bearer = authorization == null ? null : _bearerRef.firstMatch(asString(headers[authorization]) ?? '');
    final oauth = asMapOrEmpty(raw['oauth']);
    return McpServerDraft(
      name: name,
      transport: raw['transport'] == 'stdio' ? McpTransport.stdio : McpTransport.streamableHttp,
      url: asString(raw['url']) ?? '',
      headers: _rows({
        for (final entry in headers.entries)
          if (bearer == null || entry.key != authorization) entry.key: entry.value,
      }),
      command: asString(raw['command']) ?? '',
      args: [for (final arg in asListOrEmpty(raw['args'])) asString(arg) ?? ''],
      env: _rows(asMapOrEmpty(raw['env'])),
      cwd: asString(raw['cwd']) ?? '',
      auth: bearer != null
          ? McpAuthentication.token
          : raw.containsKey('oauth')
          ? McpAuthentication.oauth
          : McpAuthentication.none,
      tokenRef: bearer?.group(1),
      clientId: asString(oauth['clientId']) ?? '',
      scope: asString(oauth['scope']) ?? '',
    );
  }

  final String name;
  final McpTransport transport;
  final String url;
  final List<McpDraftRow> headers;
  final String command;
  final List<String> args;
  final List<McpDraftRow> env;
  final String cwd;
  final McpAuthentication auth;
  final String token;
  final String? tokenRef;
  final String clientId;
  final String scope;

  Map<String, Object?> toJson() => {
    'name': name,
    'transport': transport.wire,
    'url': url,
    'headers': headers.map((row) => row.toJson()).toList(growable: false),
    'command': command,
    'args': args,
    'env': env.map((row) => row.toJson()).toList(growable: false),
    'cwd': cwd,
    'auth': auth.name,
    'token': token,
    'tokenRef': ?tokenRef,
    'clientId': clientId,
    'scope': scope,
  };
}

final _credentialRef = RegExp(r'^\$\{credential:([A-Za-z_][A-Za-z0-9_]*)\}$');
final _bearerRef = RegExp(r'^Bearer \$\{credential:([A-Za-z_][A-Za-z0-9_]*)\}$');

List<McpDraftRow> _rows(Map<String, Object?> values) => [
  for (final entry in values.entries) _row(entry.key, asString(entry.value) ?? ''),
];

McpDraftRow _row(String key, String value) {
  final match = _credentialRef.firstMatch(value);
  return match == null ? McpDraftRow(key: key, value: value) : McpDraftRow(key: key, secret: true, ref: match.group(1));
}
