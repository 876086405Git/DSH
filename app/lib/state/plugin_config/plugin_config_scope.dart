// Deny-by-default allowlist of profile entries configurable as user plugins.
// An entry is listed/read/written only when BOTH sources agree (either refusing
// is a refusal); DSH core rows, app-mounted rows, and unknown rows are excluded:
//
//   * Confirmed plugin list (`pluginManager/listBundles`): only the Host's last
//     confirmed answer on this connection counts ([PluginScopeStatus]); stale,
//     refreshing, failed, or optimistic lists admit nothing. A bundle owns its
//     uniquely declared rows when enabled, error-free, and optional or installed.
//   * Host entry list (`GET /dsh-go/v1/plugin-config`): `package` must match the
//     row's module; when present, `owner` must be `optional` or `installed`,
//     `kind` must be `plugin`, and `bundle` must match the owning bundle.
//     Older bridges omitting ownership metadata fall back to bundle-list scoping;
//     `writable == false` (e.g. host/CLI overlay) keeps the entry read-only.

import 'package:dsh_client/dsh_client.dart' show PluginBundle;
import 'package:flutter/foundation.dart';

import '../../l10n/l10n.dart';
import 'plugin_config_api.dart' show PluginConfigEntry, PluginConfigFailure, PluginConfigFailureKind;

/// What the plugin list a scope comes from can be trusted for.
enum PluginScopeStatus {
  /// The Host's latest successful answer on this connection, confirmed.
  confirmed,

  /// Not read yet, being read again, or an optimistic switch not answered.
  pending,

  /// The last read failed (an older list may still be on screen).
  failed,

  /// No plugin manager to ask: not connected.
  offline,
}

/// A row in scope: the package its module comes from (null for a path) and
/// the bundle that carries it.
typedef PluginConfigRow = ({String? package, String bundle});

/// The entries whose configuration belongs to a plugin the person chose.
@immutable
class PluginConfigScope {
  const PluginConfigScope._(this._rows, this.status);

  /// Nothing is a plugin until the plugin list is confirmed.
  static const none = PluginConfigScope._({}, PluginScopeStatus.pending);

  /// Nothing is a plugin: the plugin list could not be read.
  static const failed = PluginConfigScope._({}, PluginScopeStatus.failed);

  /// Nothing is a plugin: no plugin manager to ask.
  static const offline = PluginConfigScope._({}, PluginScopeStatus.offline);

  /// The rows of every bundle that [owns] its configuration, by row id, from
  /// a list the Host confirmed ([none] without one).
  factory PluginConfigScope.of(Iterable<PluginBundle>? bundles) {
    if (bundles == null) return none;
    // Every switched-on declaration counts, core layers included: an id
    // declared twice is not one bundle's alone (and the Host cannot address
    // it either, `ambiguous-id`), so it is nobody's here.
    final declared = <String, int>{};
    for (final bundle in bundles) {
      if (!bundle.enabled) continue;
      for (final row in bundle.rows) {
        declared[row.rowId] = (declared[row.rowId] ?? 0) + 1;
      }
    }
    final rows = <String, PluginConfigRow>{};
    for (final bundle in bundles) {
      if (!owns(bundle)) continue;
      for (final row in bundle.rows) {
        if (row.rowId.isEmpty || declared[row.rowId] != 1) continue;
        rows[row.rowId] = (package: modulePackage(row.moduleName), bundle: bundle.name);
      }
    }
    return PluginConfigScope._(Map.unmodifiable(rows), PluginScopeStatus.confirmed);
  }

  /// A bundle the person chose and whose rows are theirs to configure:
  /// switched on, loaded without a problem, and either an official optional
  /// bundle (shipped for the person to switch on: the voice-input kit, ...)
  /// or a package the profile installed itself (market, local path, an
  /// official on-demand one), which is what `source` marks.
  ///
  /// Not: the installation's own layers (`dsh-base`, `dsh-web-app`, ...:
  /// neither optional nor installed), alternatives not selected
  /// (`dsh-sdk-minimal` repeats core row ids), rows only patched by a bundle
  /// (`overrides`), rows the App inserts with `--patch` (in no bundle).
  static bool owns(PluginBundle bundle) =>
      bundle.enabled &&
      bundle.error == null &&
      ((bundle.official && bundle.optional) || (bundle.installed && bundle.source != null));

  /// Host `owner` values eligible as user plugins (`core`, `overlay`, and
  /// unknown values are rejected).
  static const pluginOwners = {'optional', 'installed'};

  /// Whether Host ownership metadata permits this entry as a plugin (null
  /// values come from older bridges and defer to bundle-list scoping).
  static bool hostAllows({String? owner, String? kind}) =>
      (owner == null || pluginOwners.contains(owner)) && (kind == null || kind == 'plugin');

  final Map<String, PluginConfigRow> _rows;

  /// Whether the list behind it can be trusted ([allows] only when confirmed).
  final PluginScopeStatus status;

  bool get confirmed => status == PluginScopeStatus.confirmed;

  bool get isEmpty => _rows.isEmpty;

  /// Every entry id in scope.
  Iterable<String> get entryIds => _rows.keys;

  /// The bundle carrying [entryId], when it is in scope.
  String? bundleOf(String entryId) => _rows[entryId]?.bundle;

  /// [entryId] is a plugin's entry, by a confirmed list. What the Host says
  /// of it narrows this: a [package] it names must be the one the bundle's
  /// row loads (an id alone does not make a core entry a plugin), a [bundle]
  /// it names the one carrying the row, and its [owner] and [kind] must be a
  /// plugin's ([hostAllows]).
  bool allows(String entryId, {String? package, String? bundle, String? owner, String? kind}) {
    final row = _rows[entryId];
    if (!confirmed || row == null) return false;
    if (package != null && row.package != package) return false;
    if (bundle != null && row.bundle != bundle) return false;
    return hostAllows(owner: owner, kind: kind);
  }

  /// [allows], with what the Host [listed] for [entryId] (null: not listed).
  bool admits(String entryId, PluginConfigEntry? listed) => allows(
    entryId,
    package: listed?.package,
    bundle: listed?.bundle,
    owner: listed?.owner,
    kind: listed?.kind,
  );

  /// Why a read or write out of scope did not go out, in words.
  PluginConfigFailure refusal() => switch (status) {
    PluginScopeStatus.confirmed => PluginConfigFailure(
      PluginConfigFailureKind.rejected,
      appL10n.pluginConfigUnsupported,
    ),
    PluginScopeStatus.pending => PluginConfigFailure(
      PluginConfigFailureKind.rejected,
      appL10n.pluginConfigListUpdating,
    ),
    PluginScopeStatus.failed => PluginConfigFailure(PluginConfigFailureKind.rejected, appL10n.pluginConfigListFailed),
    PluginScopeStatus.offline => PluginConfigFailure(
      PluginConfigFailureKind.unreachable,
      appL10n.commonEngineUnreachable,
    ),
  };

  @override
  bool operator ==(Object other) =>
      other is PluginConfigScope && other.status == status && mapEquals(other._rows, _rows);

  @override
  int get hashCode =>
      Object.hash(status, Object.hashAllUnordered(_rows.entries.map((e) => Object.hash(e.key, e.value))));
}

/// The package a module specifier loads, as the bridge reports it:
/// `@scope/name/sub` → `@scope/name`, `name/sub` → `name`; a path, a
/// `file:` URL or a `cordis:` row → null.
String? modulePackage(String specifier) {
  if (specifier.isEmpty || RegExp(r'^(\.|/|file:|cordis:|[A-Za-z]:)').hasMatch(specifier)) return null;
  final parts = specifier.split('/');
  return parts.take(specifier.startsWith('@') ? 2 : 1).join('/');
}
