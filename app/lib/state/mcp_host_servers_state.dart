// The MCP servers the Host's own settings configure (`mcp-manager.servers`,
// DSH 0.3), beside the profile's custom servers (custom_mcp_state.dart): the
// place a server's tool loading, timeouts, reconnect policy and OAuth options
// are set. Live fields, read and written through the engine settings, which
// validate each entry and say which field they refuse.

import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../l10n/l10n.dart';
import 'engine_settings_state.dart';

const mcpManagerNs = 'mcp-manager';

/// A server name the manager accepts (it is also the tools' namespace).
final mcpServerNamePattern = RegExp(r'^[A-Za-z0-9_-]{1,32}$');

/// One configured server as the Host resolved it.
@immutable
class McpHostServer {
  const McpHostServer(this.name, this.entry, {required this.own});

  final String name;

  /// Every field, defaults filled in.
  final Map<String, Object?> entry;

  /// The profile added it (so it can be deleted); otherwise it comes from
  /// beneath the profile and can only be changed or switched off.
  final bool own;

  bool get http => entry['transport'] == 'streamable-http';
  bool get enabled => entry['enabled'] != false;
}

/// The Host's configured servers by name; null when its DSH has no MCP
/// manager settings.
final mcpHostServersProvider = Provider<List<McpHostServer>?>((ref) {
  final view = ref.watch(engineSettingsProvider.select((s) => s.value?[mcpManagerNs]));
  if (view == null) return null;
  Map<String, Object?> servers(Map<String, Object?>? layer) => switch (layer?['servers']) {
    final Map map => map.cast<String, Object?>(),
    _ => const {},
  };
  final own = servers(view.user);
  final base = servers(view.base);
  return [
    for (final MapEntry(:key, :value) in servers(view.value).entries)
      if (value is Map)
        McpHostServer(key, value.cast<String, Object?>(), own: own.containsKey(key) && !base.containsKey(key)),
  ];
});

/// Whether the profile takes writes to the MCP manager's settings.
final mcpHostWritableProvider = Provider<bool>(
  (ref) => ref.watch(engineSettingsProvider.select((s) => s.value?.canWrite(mcpManagerNs) ?? false)),
);

final mcpHostActionsProvider = Provider<McpHostServerActions>(McpHostServerActions.new);

/// Writes to `mcp-manager.servers`. Each goes through an edit session, which
/// writes only to the Host it was opened on; an edit also checks that the
/// server is still what the editor opened with.
class McpHostServerActions {
  McpHostServerActions(this._ref);

  final Ref _ref;

  /// A session on the Host shown now; an editor takes one when it opens.
  SettingsEditSession? session() {
    final settings = _ref.read(engineSettingsProvider).value;
    return settings == null ? null : _ref.read(engineSettingsProvider.notifier).edit(settings);
  }

  FieldRef _field(String name, [List<String> rest = const []]) => FieldRef(mcpManagerNs, ['servers', name, ...rest]);

  /// Writes [name]'s whole entry over [base] (what the editor opened with;
  /// null to add it). The reason when it does not, else null.
  Future<String?> save(SettingsEditSession session, String name, Map<String, Object?> entry, {Map<String, Object?>? base}) =>
      _guarded(session, name, base, adding: base == null, () => _write(session, [SettingsOp.set(['servers', name], entry)], _field(name)));

  Future<String?> remove(SettingsEditSession session, String name, {required Map<String, Object?> base}) =>
      _guarded(session, name, base, () => _write(session, [SettingsOp.unset(['servers', name])], _field(name)));

  Future<String?> setEnabled(String name, bool on) async {
    final session = this.session();
    if (session == null) return appL10n.commonEngineUnreachable;
    return _write(session, [SettingsOp.set(['servers', name, 'enabled'], on)], _field(name, ['enabled']));
  }

  Future<String?> _guarded(
    SettingsEditSession session,
    String name,
    Map<String, Object?>? base,
    Future<String?> Function() write, {
    bool adding = false,
  }) async {
    if (!session.active) return appL10n.pluginsOperationHostChanged;
    final now = _ref.read(mcpHostServersProvider)?.where((s) => s.name == name).firstOrNull;
    if (adding && now != null) return appL10n.mcpProblemNameTaken;
    if (!adding && (now == null || jsonEncode(now.entry) != jsonEncode(base))) return appL10n.mcpChangedElsewhere;
    return write();
  }

  Future<String?> _write(SettingsEditSession session, List<SettingsOp> ops, FieldRef field) async {
    if (await session.write(mcpManagerNs, ops, fields: [field])) return null;
    if (!session.active) return appL10n.pluginsOperationHostChanged;
    return _ref.read(engineSettingsProvider).value?.errorOf(field) ?? appL10n.commonSaveFailed;
  }
}
