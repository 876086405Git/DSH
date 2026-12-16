// Custom MCP servers (DSH 0.3): the profile's MCP server rows, which the
// Host edits only through the `connectors` service of the experimental
// Connectors bundle. Shipped profiles leave that bundle off, so the app
// switches it on the first time someone manages a server here; the servers
// themselves run whether it is on or not.

import 'dart:convert';

import 'package:dsh_client/dsh_client.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'connection_state.dart' show activeConnectionProvider;

/// The rows, live; null while the Host has no `connectors` service (the
/// bundle is off, or its DSH predates it).
final customMcpServersProvider = StreamProvider.autoDispose<CustomMcpServerList?>((ref) {
  final client = ref.watch(activeConnectionProvider.select((c) => c.value?.client));
  return client == null ? Stream.value(null) : client.watchCustomMcpServers();
}, retry: (_, _) => null);

/// The Connectors bundle as the Host lists it; null without it (or a list).
/// DSH ships it with the installation (`installed` stays false: no profile
/// dependency), so being listed as available is what counts.
final connectorsBundleProvider = FutureProvider.autoDispose<PluginBundle?>((ref) async {
  final client = ref.watch(activeConnectionProvider.select((c) => c.value?.client));
  if (client == null || !client.supportsEndpoint('pluginManager/listBundles')) return null;
  return (await client.listBundles())
      .where((b) => b.name == connectorsBundle && b.availability != 'missing')
      .firstOrNull;
}, retry: (_, _) => null);

/// Whether servers can be managed here: the service runs and the profile can
/// keep them, or the Host carries the bundle the app can switch on (or that
/// is on and its service not up yet: the first change waits for it).
final customMcpManageableProvider = Provider.autoDispose<bool>((ref) {
  final client = ref.watch(activeConnectionProvider.select((c) => c.value?.client));
  if (client == null || !client.supportsEndpoint('connectors/watchServers')) return false;
  final list = ref.watch(customMcpServersProvider).value;
  if (list != null) return list.available;
  if (!client.supportsEndpoint('pluginManager/setBundleEnabled')) return false;
  return ref.watch(connectorsBundleProvider).value != null;
});

/// Why [CustomMcpActions.ensure] did not get a list.
enum CustomMcpUnavailable { disconnected, refused, unsupported }

class CustomMcpUnavailableException implements Exception {
  const CustomMcpUnavailableException(this.reason, [this.message]);
  final CustomMcpUnavailable reason;

  /// The Host's own words, when it refused the switch.
  final String? message;
}

/// The server changed on the Host (elsewhere) since its form opened.
class CustomMcpChangedException implements Exception {
  const CustomMcpChangedException();
}

final customMcpActionsProvider = Provider<CustomMcpActions>(CustomMcpActions.new);

/// Every change names the revision of the list it was made on; a stale one
/// comes back as `connectors/conflict`, and the next press reads the list
/// again.
class CustomMcpActions {
  CustomMcpActions(this._ref, {this.poll = const Duration(milliseconds: 300)});

  final Ref _ref;
  final Duration poll;

  DshClient get _client {
    final client = _ref.read(activeConnectionProvider).value?.client;
    if (client == null) throw const CustomMcpUnavailableException(CustomMcpUnavailable.disconnected);
    return client;
  }

  /// The current list, read afresh: the page's watch pauses while a form
  /// covers it, and a revision from then would conflict on every press. The
  /// Connectors bundle is switched on first when its service is not up.
  Future<CustomMcpServerList> ensure() async {
    final client = _client;
    final list = await client.listCustomMcpServers() ?? await _enable(client);
    if (!list.available) throw const CustomMcpUnavailableException(CustomMcpUnavailable.unsupported);
    return list;
  }

  Future<CustomMcpServerList> _enable(DshClient client) async {
    final result = await client.setBundleEnabled(connectorsBundle, true);
    // Only `applied` means the service is there now: a restart-required
    // switch is saved for the next start.
    if (result.application != PluginApplication.applied) {
      throw CustomMcpUnavailableException(CustomMcpUnavailable.refused, result.error?.diagnostic);
    }
    _ref.invalidate(connectorsBundleProvider);
    // The service mounts with the composition reload that follows.
    for (var i = 0; i < 20; i++) {
      await Future<void>.delayed(poll);
      if (await client.listCustomMcpServers() case final list?) {
        _ref.invalidate(customMcpServersProvider);
        return list;
      }
    }
    throw const CustomMcpUnavailableException(CustomMcpUnavailable.unsupported);
  }

  /// Saves [draft] as a new server, or over [base], the row its form opened
  /// with. The list revision covers every row, so a form open while another
  /// client changed the same server would pass it and put the old values
  /// back: the row itself is compared first.
  Future<void> save(McpServerDraft draft, {CustomMcpServer? base}) async =>
      _client.saveCustomMcpServer(draft, revision: (await _current(base)).revision!, id: base?.id);

  Future<void> setEnabled(String id, bool enabled) async =>
      _client.setCustomMcpServerEnabled(id, enabled, revision: (await ensure()).revision!);

  Future<void> remove(CustomMcpServer base) async =>
      _client.removeCustomMcpServer(base.id, revision: (await _current(base)).revision!);

  Future<CustomMcpServerList> _current(CustomMcpServer? base) async {
    final list = await ensure();
    if (base == null) return list;
    final now = list.servers.where((row) => row.id == base.id).firstOrNull;
    if (now == null || jsonEncode(now.raw) != jsonEncode(base.raw)) throw const CustomMcpChangedException();
    return list;
  }

  Future<List<McpImportSource>> scan() async {
    await ensure();
    return _client.scanMcpImports();
  }

  Future<List<McpImportResult>> import(List<McpImportItem> items) => _client.importMcpServers(items);
}
