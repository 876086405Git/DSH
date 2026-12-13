import 'json.dart';

// These management replies can repeat a draft, legacy inline credentials or
// authorization URLs. Hide only these RPCs and their full snapshot shapes;
// no stream-id cache is needed to protect late frames after cancellation.
Object? redactMcpTrace(String channel, Object? value) {
  final frame = asMap(value);
  if (frame == null) return value;
  if (channel == 'rpc' && _privateRpc.contains(frame['method'] ?? frame['endpoint'])) {
    return {
      for (final entry in frame.entries)
        entry.key: const {'payload', 'args', 'body'}.contains(entry.key) ? '<redacted>' : entry.value,
    };
  }
  if (channel != 'mux' || frame['type'] != 'item') return value;
  final item = frame['value'];
  final sensitive = switch (item) {
    {'available': true, 'revision': String(), 'servers': List<Object?>()} => true,
    {'accounts': final List<Object?> accounts} => accounts.any(
      (account) =>
          account is Map && account.containsKey('key') && account.containsKey('display') && account.containsKey('copy'),
    ),
    final List<Object?> servers => servers.any(
      (server) => server is Map && server['name'] is String && server['configured'] is bool && server['status'] is Map,
    ),
    _ => false,
  };
  return sensitive ? {...frame, 'value': '<redacted>'} : value;
}

const _privateRpc = {
  'connectors/saveServer',
  'connectors/removeServer',
  'connectors/setServerEnabled',
  // Picked command lines run as written and may carry a secret argument.
  'connectors/scanImports',
  'connectors/importServers',
  'mcpManager/probe',
  'mcpManager/restart',
  'connectorAccounts/start',
  'connectorAccounts/cancel',
};
