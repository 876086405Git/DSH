/// dsh-go native plugins: the app's end of the bridge's `dshGo` service
/// (docs/design/native-plugins-protocol.md, protocol v1).
///
/// * `GET  /dsh-go/v1/contributions`: every enabled plugin's native
///   contributions ([DshGoContributions]), asked with the app's capabilities
///   ([DshGoCaps]); `ETag` / `If-None-Match` make a re-read cheap.
/// * `GET  /dsh-go/v1/capabilities`: protocol major and implemented route
///   families ([DshGoBridgeCapabilities]), independent of resource availability.
/// * `GET  /dsh-go/v1/views/<pkg>/<id>`: one panel's view, initial data and
///   data revision ([DshGoView]).
/// * `WS   /dsh-go/v1/stream`: one socket per Host, subscriptions by
///   `{pkg, id, scope}` ([DshGoStream]). The stream keeps each subscription's
///   data model (JSON Merge Patch on `base` → `rev`), so a subscriber only
///   ever sees whole snapshots. It closes 60 s after the app goes to the
///   background and comes back with every subscription's `rev` (catch-up).
/// * `POST /dsh-go/v1/invoke`: a tap → the plugin's effects
///   ([DshGoInvokeResult]). Effects are data here; the app keeps its own
///   whitelist and runs them only within 3 s of the tap.
///
/// v1.2 adds optional capabilities (§11): `features` in the caps and in
/// `hello`, declared media / micro / overlays per plugin, a small `micro`
/// channel on the stream and `cap.event` upward. Nothing of it is sent unless
/// the app lists features.
///
/// Within a supported protocol major, unknown fields are ignored and malformed
/// contribution entries dropped. The routes are HTTP pages, so over the relay
/// tunnel none of this exists ([DshGoApi.canReachDshGo]).
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'carrier.dart';
import 'connection.dart';
import 'errors.dart';
import 'json.dart';
import 'session_api.dart';

/// Protocol major version the app speaks.
const dshGoProtocol = 1;

const dshGoCapabilitiesPath = '/dsh-go/v1/capabilities';
const dshGoContributionsPath = '/dsh-go/v1/contributions';
const dshGoViewsPath = '/dsh-go/v1/views';
const dshGoStreamPath = '/dsh-go/v1/stream';
const dshGoInvokePath = '/dsh-go/v1/invoke';
const dshGoMentionsQueryPath = '/dsh-go/v1/mentions/query';
const dshGoFenceRenderPath = '/dsh-go/v1/fence/render';
const dshGoBeforeSendPath = '/dsh-go/v1/hooks/before-send';
const dshGoHooksEventPath = '/dsh-go/v1/hooks/event';
const dshGoAttachmentsPath = '/dsh-go/v1/attachments';
const dshGoAssetsPath = '/dsh-go/v1/assets';
const dshGoCanvasPath = '/dsh-go/v1/canvas';
const dshGoStoragePath = '/dsh-go/v1/storage';

const dshGoAttachmentMaxBytes = 8 * 1024 * 1024;
const dshGoCanvasFileMaxBytes = 2 * 1024 * 1024;
const dshGoCanvasTotalMaxBytes = 4 * 1024 * 1024;
const dshGoBeforeSendDefaultTimeout = Duration(milliseconds: 300);

/// Default `backends` list when a contribution omits `backends`.
const dshGoDefaultBackends = <String>['dsh'];

final _dshGoBackendId = RegExp(r'^(?:\*|[a-z0-9][a-z0-9_.:-]{0,63})$');

/// Parses an optional `backends` field; absent defaults to `['dsh']`.
List<String> dshGoParseBackends(Object? value) {
  if (value == null) return dshGoDefaultBackends;
  if (value is! List) return dshGoDefaultBackends;
  final out = <String>[];
  final seen = <String>{};
  for (final item in value) {
    if (item is String && _dshGoBackendId.hasMatch(item) && seen.add(item)) {
      out.add(item);
      if (out.length >= 16) break;
    }
  }
  return out.isEmpty ? dshGoDefaultBackends : List.unmodifiable(out);
}

/// Whether [backends] allows rendering on [backend] (`'dsh'` or an external agent id).
bool dshGoMatchesBackend(List<String> backends, String backend) {
  for (final entry in backends) {
    if (entry == '*' || entry == backend) return true;
    if (entry == 'external' && backend != 'dsh') return true;
  }
  return false;
}

String _encodeSegments(String s) => s.split('/').map((p) => Uri.encodeComponent(p).replaceAll('%40', '@')).join('/');

bool _validRelPath(String path) {
  if (path.isEmpty || path.length > 512 || path.startsWith('/') || path.contains('\\')) return false;
  if (RegExp(r'[\u0000-\u001f\u007f]').hasMatch(path)) return false;
  for (final seg in path.split('/')) {
    if (seg.isEmpty || seg == '.' || seg == '..') return false;
  }
  return true;
}

String _pickedFilePath(String request, String operation) {
  if (!RegExp(r'^[A-Za-z0-9_-]{32}$').hasMatch(request)) throw ArgumentError('invalid file request');
  return '/dsh-go/v1/files/$request/$operation';
}

/// Bridge capability route families advertised by `GET /dsh-go/v1/capabilities`.
abstract final class DshGoRouteCapabilities {
  static const nativeUi = 'native-ui';
  static const nativeMentions = 'native-mentions';
  static const nativeFences = 'native-fences';
  static const nativeHooks = 'native-hooks';
  static const nativeStorage = 'native-storage';
  static const nativeCanvas = 'native-canvas';
  static const nativeAttachments = 'native-attachments';
}

/// Surface names: the keys of `contributes`, and (for invoke) `panel` / `canvas`.
abstract final class DshGoSurfaces {
  static const composerActions = 'composer.actions';
  static const messageActions = 'message.actions';
  static const composerStrip = 'composer.strip';

  /// The `contributes` key and the `surfaces` capability.
  static const panels = 'panels';

  /// The invoke `surface` of a tap inside a panel.
  static const panel = 'panel';

  /// The invoke `surface` of an action raised from an offline canvas.
  static const canvas = 'canvas';

  static const v1 = [composerActions, messageActions, composerStrip, panels];

  static const composerTools = 'composer.tools';
  static const sessionActions = 'session.actions';
  static const turnNote = 'turn.note';

  static const settingsItems = 'settings.items';
  static const chatHeaderActions = 'chat.header.actions';
  static const emptyStateStarters = 'emptyState.starters';
  static const quickPanelEntries = 'quickPanel.entries';
  static const drawerShortcuts = 'drawer.shortcuts';
  static const drawerSessionBadge = 'drawer.sessionBadge';
  static const overviewCards = 'overview.cards';
  static const filesActions = 'files.actions';
  static const diffActions = 'diff.actions';
  static const artifactsActions = 'artifacts.actions';
  static const terminalToolbar = 'terminal.toolbar';
  static const composerCommands = 'composer.commands';
  static const composerMentions = 'composer.mentions';
  static const messageFences = 'message.fences';
  static const composerDocks = 'composer.docks';
  static const themes = 'themes';
  static const canvases = 'canvases';

  static const v15 = [
    settingsItems,
    chatHeaderActions,
    emptyStateStarters,
    quickPanelEntries,
    drawerShortcuts,
    drawerSessionBadge,
    overviewCards,
    filesActions,
    diffActions,
    artifactsActions,
    terminalToolbar,
    composerCommands,
    composerMentions,
    messageFences,
    composerDocks,
    themes,
    canvases,
  ];

  /// What an app that draws the newer places says in [DshGoCaps.surfaces]. A bridge moves a panel
  /// that asked only for [DshGoPanel.pluginPage] somewhere else for an app that doesn't list it.
  static const all = [...v1, composerTools, sessionActions, turnNote, DshGoPanel.pluginPage, ...v15];
}

// -----------------------------------------------------------------------------
// Capabilities and scope
// -----------------------------------------------------------------------------

/// Implemented route families, not permission to act on a resource. Session
/// deletion, recall and signals still require their own fresh capability checks.
class DshGoBridgeCapabilities {
  const DshGoBridgeCapabilities({required this.v, required this.bridge, required this.capabilities});

  final int v;

  /// Implementation version for diagnostics; [v] determines protocol support.
  final String bridge;
  final Set<String> capabilities;
}

/// What the app can draw (§3.1 能力参数): sent as query parameters with every
/// read so a plugin can leave out what this app would only draw as a
/// placeholder.
class DshGoCaps {
  const DshGoCaps({
    this.versions = const [dshGoProtocol],
    this.app,
    this.locale,
    this.surfaces = DshGoSurfaces.v1,
    this.components = const [],
    this.features = const [],
  });

  final List<int> versions;

  /// App version `x.y.z`, compared with a plugin's `minApp`.
  final String? app;

  /// BCP 47 (`zh-CN`, `en`): the bridge picks plugin texts with it.
  final String? locale;
  final List<String> surfaces;
  final List<String> components;

  /// v1.2 capabilities this app supports right now ([dshGoFeatures]); empty
  /// sends nothing, which is the v1.1 request.
  final List<String> features;

  Map<String, String> get query => {
    'v': versions.join(','),
    'app': ?app,
    'locale': ?locale,
    if (surfaces.isNotEmpty) 'surfaces': surfaces.join(','),
    if (components.isNotEmpty) 'components': components.join(','),
    if (features.isNotEmpty) 'features': features.join(','),
  };

  @override
  bool operator ==(Object other) =>
      other is DshGoCaps &&
      other.app == app &&
      other.locale == locale &&
      other.versions.join(',') == versions.join(',') &&
      other.surfaces.join(',') == surfaces.join(',') &&
      other.components.join(',') == components.join(',') &&
      other.features.join(',') == features.join(',');

  @override
  int get hashCode =>
      Object.hash(app, locale, versions.join(','), surfaces.join(','), components.join(','), features.join(','));
}

/// Where a tap or a subscription belongs (§3.1): ids and contextual locators.
class DshGoScope {
  const DshGoScope({
    this.sessionId,
    this.turnId,
    this.messageId,
    this.callId,
    this.path,
    this.artifactId,
    this.hunk,
    this.cwd,
    this.backend,
  });

  static const none = DshGoScope();

  final String? sessionId;
  final String? turnId;
  final String? messageId;
  final String? callId;
  final String? path;
  final String? artifactId;
  final String? hunk;
  final String? cwd;
  final String? backend;

  DshGoScope copyWith({
    String? sessionId,
    String? turnId,
    String? messageId,
    String? callId,
    String? path,
    String? artifactId,
    String? hunk,
    String? cwd,
    String? backend,
  }) => DshGoScope(
    sessionId: sessionId ?? this.sessionId,
    turnId: turnId ?? this.turnId,
    messageId: messageId ?? this.messageId,
    callId: callId ?? this.callId,
    path: path ?? this.path,
    artifactId: artifactId ?? this.artifactId,
    hunk: hunk ?? this.hunk,
    cwd: cwd ?? this.cwd,
    backend: backend ?? this.backend,
  );

  /// Normalised: empty values dropped, keys in name order.
  Map<String, String> toJson() => {
    if (artifactId case final v? when v.isNotEmpty) 'artifactId': v,
    if (backend case final v? when v.isNotEmpty) 'backend': v,
    if (callId case final v? when v.isNotEmpty) 'callId': v,
    if (cwd case final v? when v.isNotEmpty) 'cwd': v,
    if (hunk case final v? when v.isNotEmpty) 'hunk': v,
    if (messageId case final v? when v.isNotEmpty) 'messageId': v,
    if (path case final v? when v.isNotEmpty) 'path': v,
    if (sessionId case final v? when v.isNotEmpty) 'sessionId': v,
    if (turnId case final v? when v.isNotEmpty) 'turnId': v,
  };

  @override
  bool operator ==(Object other) =>
      other is DshGoScope &&
      other.sessionId == sessionId &&
      other.turnId == turnId &&
      other.messageId == messageId &&
      other.callId == callId &&
      other.path == path &&
      other.artifactId == artifactId &&
      other.hunk == hunk &&
      other.cwd == cwd &&
      other.backend == backend;

  @override
  int get hashCode => Object.hash(sessionId, turnId, messageId, callId, path, artifactId, hunk, cwd, backend);

  @override
  String toString() => 'DshGoScope(${jsonEncode(toJson())})';
}

// -----------------------------------------------------------------------------
// Contributions
// -----------------------------------------------------------------------------

/// A problem the bridge found (§3.3): `path` is a JSON Pointer from the
/// plugin's `package.json` root (`/runtime/<id>` for runtime problems).
class DshGoIssue {
  const DshGoIssue({required this.path, required this.code, this.severity = 'warn', this.message = '', this.count});

  static DshGoIssue? fromJson(Object? json) {
    final map = asMap(json);
    final code = asString(map?['code']);
    if (map == null || code == null || code.isEmpty) return null;
    return DshGoIssue(
      path: asString(map['path']) ?? '',
      code: code,
      severity: asString(map['severity']) ?? 'warn',
      message: asString(map['message']) ?? '',
      count: asInt(map['count']),
    );
  }

  final String path;

  /// `too-long`, `no-handler`, `violation` … (§3.3).
  final String code;

  /// `error` (dropped) or `warn` (kept).
  final String severity;

  /// For developers, in English; the app shows its own text for [code].
  final String message;

  /// Violations so far (`violation`).
  final int? count;

  bool get isError => severity == 'error';

  @override
  bool operator ==(Object other) =>
      other is DshGoIssue && other.path == path && other.code == code && other.severity == severity;

  @override
  int get hashCode => Object.hash(path, code, severity);

  @override
  String toString() => '$path $code';
}

List<JsonMap> _effects(Object? value) => [
  if (asMap(value) case final one?) one else for (final item in asListOrEmpty(value)) ?asMap(item),
];

/// A button a plugin adds (`composer.actions`, `message.actions`, and v1.5 action slots).
class DshGoAction {
  const DshGoAction({
    required this.id,
    required this.label,
    this.icon,
    this.subtitle,
    this.panel,
    this.effects = const [],
    this.ready = true,
    this.requires = const [],
    this.extensions = const [],
    this.backends = dshGoDefaultBackends,
  });

  static DshGoAction? fromJson(Object? json) {
    final map = asMap(json);
    final id = asString(map?['id']);
    final label = asString(map?['label']);
    if (map == null || id == null || id.isEmpty || label == null || label.isEmpty) return null;
    return DshGoAction(
      id: id,
      label: label,
      icon: asString(map['icon']),
      subtitle: asString(map['subtitle']),
      panel: asString(map['panel']),
      effects: _effects(map['effect']),
      ready: asBool(map['ready']) ?? true,
      requires: asStringList(map['requires']),
      extensions: asStringList(map['extensions']),
      backends: dshGoParseBackends(map['backends']),
    );
  }

  final String id;
  final String label;
  final String? icon;
  final String? subtitle;

  /// Optional panel id opened directly on tap (mutually exclusive with [effects]).
  final String? panel;

  /// Static effects: the app runs these itself and never invokes.
  final List<JsonMap> effects;

  /// v1.2: capabilities the app must support for this button to show.
  final List<String> requires;

  /// Optional file extension filter (`.md`, `.json`, …) for `files.actions` / `artifacts.actions`.
  final List<String> extensions;

  /// Allowed chat backends (`['dsh']` by default).
  final List<String> backends;

  /// Has a static effect or a handler on the Host.
  final bool ready;

  bool supportsBackend(String backend) => dshGoMatchesBackend(backends, backend);
}

/// A status line above the composer (`composer.strip`).
class DshGoStrip {
  const DshGoStrip({
    required this.id,
    this.icon,
    this.text,
    this.panel,
    this.ready = true,
    this.tappable = false,
    this.live = false,
    this.requires = const [],
    this.backends = dshGoDefaultBackends,
  });

  static DshGoStrip? fromJson(Object? json) {
    final map = asMap(json);
    final id = asString(map?['id']);
    if (map == null || id == null || id.isEmpty) return null;
    final panel = asString(map['panel']);
    return DshGoStrip(
      id: id,
      icon: asString(map['icon']),
      text: asString(map['text']),
      panel: panel,
      ready: asBool(map['ready']) ?? true,
      tappable: asBool(map['tappable']) ?? panel != null,
      live: asBool(map['live']) ?? false,
      requires: asStringList(map['requires']),
      backends: dshGoParseBackends(map['backends']),
    );
  }

  final String id;
  final String? icon;

  /// Shown until the plugin pushes data.
  final String? text;

  /// The plugin's panel a tap opens.
  final String? panel;
  final bool ready;

  /// A tap does something (opens [panel], or invokes).
  final bool tappable;

  /// The plugin pushes data: subscribe.
  final bool live;
  final List<String> requires;
  final List<String> backends;

  bool supportsBackend(String backend) => dshGoMatchesBackend(backends, backend);
}

/// A native panel (`panels`).
class DshGoPanel {
  const DshGoPanel({
    required this.id,
    required this.title,
    this.icon,
    this.placement = const [sessionTab],
    this.ready = true,
    this.live = false,
    this.micro,
    this.presentation = page,
    this.requires = const [],
    this.backends = dshGoDefaultBackends,
  });

  static DshGoPanel? fromJson(Object? json) {
    final map = asMap(json);
    final id = asString(map?['id']);
    if (map == null || id == null || id.isEmpty) return null;
    final placement = map['placement'];
    return DshGoPanel(
      id: id,
      title: asString(map['title']) ?? id,
      icon: asString(map['icon']),
      placement: placement == null
          ? const [sessionTab]
          : placement is String
          ? [placement]
          : asStringList(placement),
      ready: asBool(map['ready']) ?? true,
      live: asBool(map['live']) ?? false,
      micro: asString(map['micro']),
      presentation: asString(map['presentation']) == sheet ? sheet : page,
      requires: asStringList(map['requires']),
      backends: dshGoParseBackends(map['backends']),
    );
  }

  static const sessionTab = 'session.tab';
  static const features = 'features';
  static const chatPanel = 'chat.panel';

  /// The plugin's own detail page, under its settings.
  static const pluginPage = 'plugin';

  /// How it opens: a pushed page, or a sheet over what the person was doing.
  static const page = 'page';
  static const sheet = 'sheet';

  final String presentation;

  final String id;
  final String title;
  final String? icon;
  final List<String> placement;
  final bool ready;

  /// The plugin pushes data: subscribe after the view.
  final bool live;

  /// v1.2: the plugin's micro channel shown as one caption line under the view.
  final String? micro;
  final List<String> requires;
  final List<String> backends;

  bool supportsBackend(String backend) => dshGoMatchesBackend(backends, backend);
}

/// Allowed `settings.items[].group` values.
const dshGoSettingsGroups = {'ai', 'appearance', 'general', 'phone', 'host', 'plugins'};

/// Allowed `settings.items[].kind` values.
const dshGoSettingsKinds = {'toggle', 'select', 'action', 'panel'};

/// One option of a `select` setting item or `prompt` select field.
class DshGoOption {
  const DshGoOption({required this.value, required this.label});

  static DshGoOption? fromJson(Object? json) {
    if (json is String && json.isNotEmpty) return DshGoOption(value: json, label: json);
    final map = asMap(json);
    final value = asString(map?['value']);
    final label = asString(map?['label']) ?? value;
    if (value == null || value.isEmpty || label == null || label.isEmpty) return null;
    return DshGoOption(value: value, label: label);
  }

  final String value;
  final String label;

  @override
  bool operator ==(Object other) => other is DshGoOption && other.value == value && other.label == label;

  @override
  int get hashCode => Object.hash(value, label);
}

/// One per-turn footnote feed declared on `turn.note`.
class DshGoTurnNote {
  const DshGoTurnNote({
    required this.id,
    this.ready = false,
    this.backends = dshGoDefaultBackends,
  });

  static DshGoTurnNote? fromJson(Object? json) {
    final map = asMap(json);
    final id = asString(map?['id']);
    if (map == null || id == null || id.isEmpty) return null;
    return DshGoTurnNote(
      id: id,
      ready: asBool(map['ready']) ?? false,
      backends: dshGoParseBackends(map['backends']),
    );
  }

  final String id;
  final bool ready;
  final List<String> backends;

  bool supportsBackend(String backend) => dshGoMatchesBackend(backends, backend);
}

/// A settings row contributed to `settings.items`.
class DshGoSettingsItem {
  const DshGoSettingsItem({
    required this.id,
    required this.group,
    required this.kind,
    required this.label,
    this.subtitle,
    this.icon,
    this.options = const [],
    this.panel,
    this.effects = const [],
    this.defaultValue,
    this.live = false,
    this.ready = true,
    this.requires = const [],
    this.backends = dshGoDefaultBackends,
  });

  static DshGoSettingsItem? fromJson(Object? json) {
    final map = asMap(json);
    final id = asString(map?['id']);
    final group = asString(map?['group']);
    final kind = asString(map?['kind']);
    final label = asString(map?['label']);
    if (map == null ||
        id == null ||
        id.isEmpty ||
        group == null ||
        !dshGoSettingsGroups.contains(group) ||
        kind == null ||
        !dshGoSettingsKinds.contains(kind) ||
        label == null ||
        label.isEmpty) {
      return null;
    }
    final options = [for (final item in asListOrEmpty(map['options'])) ?DshGoOption.fromJson(item)];
    final panel = asString(map['panel']);
    if (kind == 'select' && options.isEmpty) return null;
    if (kind == 'panel' && (panel == null || panel.isEmpty)) return null;
    return DshGoSettingsItem(
      id: id,
      group: group,
      kind: kind,
      label: label,
      subtitle: asString(map['subtitle']),
      icon: asString(map['icon']),
      options: List.unmodifiable(options),
      panel: panel,
      effects: _effects(map['effect']),
      defaultValue: map['defaultValue'],
      live: asBool(map['live']) ?? false,
      ready: asBool(map['ready']) ?? true,
      requires: asStringList(map['requires']),
      backends: dshGoParseBackends(map['backends']),
    );
  }

  final String id;
  final String group;
  final String kind;
  final String label;
  final String? subtitle;
  final String? icon;
  final List<DshGoOption> options;
  final String? panel;
  final List<JsonMap> effects;
  final Object? defaultValue;
  final bool live;
  final bool ready;
  final List<String> requires;
  final List<String> backends;

  bool supportsBackend(String backend) => dshGoMatchesBackend(backends, backend);
}

/// A starter card on the empty chat screen (`emptyState.starters`).
class DshGoStarter {
  const DshGoStarter({
    required this.id,
    required this.title,
    this.subtitle,
    this.icon,
    this.panel,
    this.effects = const [],
    this.ready = true,
    this.requires = const [],
    this.backends = dshGoDefaultBackends,
  });

  static DshGoStarter? fromJson(Object? json) {
    final map = asMap(json);
    final id = asString(map?['id']);
    final title = asString(map?['title']);
    if (map == null || id == null || id.isEmpty || title == null || title.isEmpty) return null;
    return DshGoStarter(
      id: id,
      title: title,
      subtitle: asString(map['subtitle']),
      icon: asString(map['icon']),
      panel: asString(map['panel']),
      effects: _effects(map['effect']),
      ready: asBool(map['ready']) ?? true,
      requires: asStringList(map['requires']),
      backends: dshGoParseBackends(map['backends']),
    );
  }

  final String id;
  final String title;
  final String? subtitle;
  final String? icon;
  final String? panel;
  final List<JsonMap> effects;
  final bool ready;
  final List<String> requires;
  final List<String> backends;

  bool supportsBackend(String backend) => dshGoMatchesBackend(backends, backend);
}

/// A host-level badge feed for drawer session rows (`drawer.sessionBadge`).
class DshGoSessionBadge {
  const DshGoSessionBadge({
    required this.id,
    this.ready = true,
    this.requires = const [],
    this.backends = dshGoDefaultBackends,
  });

  static DshGoSessionBadge? fromJson(Object? json) {
    final map = asMap(json);
    final id = asString(map?['id']);
    if (map == null || id == null || id.isEmpty) return null;
    return DshGoSessionBadge(
      id: id,
      ready: asBool(map['ready']) ?? true,
      requires: asStringList(map['requires']),
      backends: dshGoParseBackends(map['backends']),
    );
  }

  final String id;
  final bool ready;
  final List<String> requires;
  final List<String> backends;

  bool supportsBackend(String backend) => dshGoMatchesBackend(backends, backend);
}

/// A declarative card rendered in conversation overview (`overview.cards`).
class DshGoOverviewCard {
  const DshGoOverviewCard({
    required this.id,
    required this.title,
    this.icon,
    this.ready = true,
    this.live = false,
    this.requires = const [],
    this.backends = dshGoDefaultBackends,
  });

  static DshGoOverviewCard? fromJson(Object? json) {
    final map = asMap(json);
    final id = asString(map?['id']);
    if (map == null || id == null || id.isEmpty) return null;
    return DshGoOverviewCard(
      id: id,
      title: asString(map['title']) ?? id,
      icon: asString(map['icon']),
      ready: asBool(map['ready']) ?? true,
      live: asBool(map['live']) ?? false,
      requires: asStringList(map['requires']),
      backends: dshGoParseBackends(map['backends']),
    );
  }

  final String id;
  final String title;
  final String? icon;
  final bool ready;
  final bool live;
  final List<String> requires;
  final List<String> backends;

  bool supportsBackend(String backend) => dshGoMatchesBackend(backends, backend);
}

/// A slash command contributed to the composer palette (`composer.commands`).
class DshGoCommand {
  const DshGoCommand({
    required this.id,
    required this.name,
    required this.label,
    required this.description,
    this.hint,
    this.icon,
    this.panel,
    this.effects = const [],
    this.takesInput = false,
    this.ready = true,
    this.requires = const [],
    this.backends = dshGoDefaultBackends,
  });

  static DshGoCommand? fromJson(Object? json) {
    final map = asMap(json);
    final id = asString(map?['id']);
    final name = asString(map?['name']);
    final label = asString(map?['label']) ?? name;
    final description = asString(map?['description']) ?? '';
    if (map == null || id == null || id.isEmpty || name == null || name.isEmpty || label == null || label.isEmpty) {
      return null;
    }
    final hint = asString(map['hint']);
    return DshGoCommand(
      id: id,
      name: name,
      label: label,
      description: description,
      hint: hint,
      icon: asString(map['icon']),
      panel: asString(map['panel']),
      effects: _effects(map['effect']),
      takesInput: asBool(map['takesInput']) ?? (hint != null && hint.isNotEmpty),
      ready: asBool(map['ready']) ?? true,
      requires: asStringList(map['requires']),
      backends: dshGoParseBackends(map['backends']),
    );
  }

  final String id;
  final String name;
  final String label;
  final String description;
  final String? hint;
  final String? icon;
  final String? panel;
  final List<JsonMap> effects;
  final bool takesInput;
  final bool ready;
  final List<String> requires;
  final List<String> backends;

  bool supportsBackend(String backend) => dshGoMatchesBackend(backends, backend);
}

/// A `@` mention provider (`composer.mentions`).
class DshGoMentionSource {
  const DshGoMentionSource({
    required this.id,
    required this.prefix,
    required this.label,
    this.icon,
    this.ready = true,
    this.requires = const [],
    this.backends = dshGoDefaultBackends,
  });

  static DshGoMentionSource? fromJson(Object? json) {
    final map = asMap(json);
    final id = asString(map?['id']);
    final prefix = asString(map?['prefix']);
    final label = asString(map?['label']) ?? prefix;
    if (map == null || id == null || id.isEmpty || prefix == null || prefix.isEmpty || label == null || label.isEmpty) {
      return null;
    }
    return DshGoMentionSource(
      id: id,
      prefix: prefix,
      label: label,
      icon: asString(map['icon']),
      ready: asBool(map['ready']) ?? true,
      requires: asStringList(map['requires']),
      backends: dshGoParseBackends(map['backends']),
    );
  }

  final String id;
  final String prefix;
  final String label;
  final String? icon;
  final bool ready;
  final List<String> requires;
  final List<String> backends;

  bool supportsBackend(String backend) => dshGoMatchesBackend(backends, backend);
}

/// A declarative code-fence renderer (`message.fences`).
class DshGoFence {
  const DshGoFence({
    required this.id,
    required this.languages,
    required this.label,
    this.icon,
    this.ready = true,
    this.requires = const [],
    this.backends = dshGoDefaultBackends,
  });

  static DshGoFence? fromJson(Object? json) {
    final map = asMap(json);
    final id = asString(map?['id']);
    final languages = asStringList(map?['languages']).map((l) => l.toLowerCase()).where((l) => l.isNotEmpty).toList();
    if (map == null || id == null || id.isEmpty || languages.isEmpty) return null;
    return DshGoFence(
      id: id,
      languages: List.unmodifiable(languages),
      label: asString(map['label']) ?? id,
      icon: asString(map['icon']),
      ready: asBool(map['ready']) ?? true,
      requires: asStringList(map['requires']),
      backends: dshGoParseBackends(map['backends']),
    );
  }

  final String id;
  final List<String> languages;
  final String label;
  final String? icon;
  final bool ready;
  final List<String> requires;
  final List<String> backends;

  bool supportsBackend(String backend) => dshGoMatchesBackend(backends, backend);
}

/// A collapsible dock bar above the composer (`composer.docks`).
class DshGoDock {
  const DshGoDock({
    required this.id,
    required this.title,
    this.icon,
    this.collapsible = true,
    this.defaultCollapsed = false,
    this.ready = true,
    this.live = false,
    this.requires = const [],
    this.backends = dshGoDefaultBackends,
  });

  static DshGoDock? fromJson(Object? json) {
    final map = asMap(json);
    final id = asString(map?['id']);
    if (map == null || id == null || id.isEmpty) return null;
    return DshGoDock(
      id: id,
      title: asString(map['title']) ?? id,
      icon: asString(map['icon']),
      collapsible: asBool(map['collapsible']) ?? true,
      defaultCollapsed: asBool(map['defaultCollapsed']) ?? false,
      ready: asBool(map['ready']) ?? true,
      live: asBool(map['live']) ?? false,
      requires: asStringList(map['requires']),
      backends: dshGoParseBackends(map['backends']),
    );
  }

  final String id;
  final String title;
  final String? icon;
  final bool collapsible;
  final bool defaultCollapsed;
  final bool ready;
  final bool live;
  final List<String> requires;
  final List<String> backends;

  bool supportsBackend(String backend) => dshGoMatchesBackend(backends, backend);
}

/// A declarative color/style theme contributed by a plugin (`themes`).
class DshGoThemeContribution {
  const DshGoThemeContribution({
    required this.id,
    required this.label,
    this.description,
    this.extendsTheme,
    this.seed,
    this.seedDark,
    this.tintHue,
    this.tintChroma,
    this.glowOpacity,
    this.light = const {},
    this.dark = const {},
    this.surface,
    this.bubble,
  });

  static Map<String, String> _colorMap(Object? value) {
    final map = asMap(value);
    if (map == null || map.isEmpty) return const {};
    return Map.unmodifiable({
      for (final MapEntry(:key, :value) in map.entries)
        if (value is String && value.isNotEmpty) key: value,
    });
  }

  static double? _double(Object? value) => value is num && value.isFinite ? value.toDouble() : null;

  static DshGoThemeContribution? fromJson(Object? json) {
    final map = asMap(json);
    final id = asString(map?['id']);
    final label = asString(map?['label']);
    if (map == null || id == null || id.isEmpty || label == null || label.isEmpty) return null;
    final surface = asMap(map['surface']);
    final bubble = asMap(map['bubble']);
    return DshGoThemeContribution(
      id: id,
      label: label,
      description: asString(map['description']),
      extendsTheme: asString(map['extends']),
      seed: asString(map['seed']),
      seedDark: asString(map['seedDark']),
      tintHue: _double(map['tintHue']),
      tintChroma: _double(map['tintChroma']),
      glowOpacity: _double(map['glowOpacity']),
      light: _colorMap(map['light']),
      dark: _colorMap(map['dark']),
      surface: surface == null ? null : Map.unmodifiable(surface),
      bubble: bubble == null ? null : Map.unmodifiable(bubble),
    );
  }

  final String id;
  final String label;
  final String? description;
  final String? extendsTheme;
  final String? seed;
  final String? seedDark;
  final double? tintHue;
  final double? tintChroma;
  final double? glowOpacity;
  final Map<String, String> light;
  final Map<String, String> dark;
  final JsonMap? surface;
  final JsonMap? bubble;
}

/// An offline local-sandbox HTML canvas (`canvases`).
class DshGoCanvasContribution {
  const DshGoCanvasContribution({
    required this.id,
    required this.title,
    this.icon,
    this.entry = 'index.html',
    this.placement = const [DshGoPanel.sessionTab],
    this.presentation = DshGoPanel.page,
    this.fallbackPanel,
    this.live = false,
    this.ready = true,
    this.requires = const [],
    this.backends = dshGoDefaultBackends,
  });

  static DshGoCanvasContribution? fromJson(Object? json) {
    final map = asMap(json);
    final id = asString(map?['id']);
    if (map == null || id == null || id.isEmpty) return null;
    final placement = map['placement'];
    return DshGoCanvasContribution(
      id: id,
      title: asString(map['title']) ?? id,
      icon: asString(map['icon']),
      entry: asString(map['entry']) ?? 'index.html',
      placement: placement == null
          ? const [DshGoPanel.sessionTab]
          : placement is String
          ? [placement]
          : asStringList(placement),
      presentation: asString(map['presentation']) == DshGoPanel.sheet ? DshGoPanel.sheet : DshGoPanel.page,
      fallbackPanel: asString(map['fallbackPanel']),
      live: asBool(map['live']) ?? false,
      ready: asBool(map['ready']) ?? true,
      requires: asStringList(map['requires']),
      backends: dshGoParseBackends(map['backends']),
    );
  }

  final String id;
  final String title;
  final String? icon;
  final String entry;
  final List<String> placement;
  final String presentation;
  final String? fallbackPanel;
  final bool live;
  final bool ready;
  final List<String> requires;
  final List<String> backends;

  bool get isSheet => presentation == DshGoPanel.sheet;
  bool supportsBackend(String backend) => dshGoMatchesBackend(backends, backend);
}

/// One plugin's native part as the bridge read it.
class DshGoPlugin {
  const DshGoPlugin({
    required this.pkg,
    this.version,
    this.title,
    this.icon,
    this.wants = const {},
    this.state = 'ok',
    this.native = true,
    this.composerActions = const [],
    this.messageActions = const [],
    this.strips = const [],
    this.panels = const [],
    this.composerTools = const [],
    this.sessionActions = const [],
    this.turnNotes = const [],
    this.turnNoteItems = const [],
    this.settingsItems = const [],
    this.chatHeaderActions = const [],
    this.emptyStateStarters = const [],
    this.quickPanelEntries = const [],
    this.drawerShortcuts = const [],
    this.drawerSessionBadges = const [],
    this.overviewCards = const [],
    this.filesActions = const [],
    this.diffActions = const [],
    this.artifactsActions = const [],
    this.terminalToolbar = const [],
    this.composerCommands = const [],
    this.composerMentions = const [],
    this.messageFences = const [],
    this.composerDocks = const [],
    this.themes = const [],
    this.canvases = const [],
    this.issues = const [],
    this.capabilities = const {},
    this.media = const [],
    this.micro = const [],
    this.overlays = const [],
  });

  static DshGoPlugin? fromJson(Object? json) {
    final map = asMap(json);
    final pkg = asString(map?['pkg']);
    if (map == null || pkg == null || pkg.isEmpty) return null;
    final contributes = asMapOrEmpty(map['contributes']);
    List<T> list<T>(String key, T? Function(Object?) parse) => [
      for (final item in asListOrEmpty(contributes[key])) ?parse(item),
    ];
    final state = asString(map['state']) ?? 'ok';
    final turnNoteItems = list(DshGoSurfaces.turnNote, DshGoTurnNote.fromJson);
    return DshGoPlugin(
      pkg: pkg,
      version: asString(map['version']),
      title: asString(map['title']),
      icon: asString(map['icon']),
      wants: asStringList(map['wants']).toSet(),
      state: state,
      native: asBool(map['native']) ?? state == 'ok',
      composerActions: list(DshGoSurfaces.composerActions, DshGoAction.fromJson),
      messageActions: list(DshGoSurfaces.messageActions, DshGoAction.fromJson),
      strips: list(DshGoSurfaces.composerStrip, DshGoStrip.fromJson),
      panels: list(DshGoSurfaces.panels, DshGoPanel.fromJson),
      composerTools: list(DshGoSurfaces.composerTools, DshGoAction.fromJson),
      sessionActions: list(DshGoSurfaces.sessionActions, DshGoAction.fromJson),
      turnNotes: [
        for (final note in turnNoteItems)
          if (note.ready) note.id,
      ],
      turnNoteItems: turnNoteItems,
      settingsItems: list(DshGoSurfaces.settingsItems, DshGoSettingsItem.fromJson),
      chatHeaderActions: list(DshGoSurfaces.chatHeaderActions, DshGoAction.fromJson),
      emptyStateStarters: list(DshGoSurfaces.emptyStateStarters, DshGoStarter.fromJson),
      quickPanelEntries: list(DshGoSurfaces.quickPanelEntries, DshGoAction.fromJson),
      drawerShortcuts: list(DshGoSurfaces.drawerShortcuts, DshGoAction.fromJson),
      drawerSessionBadges: list(DshGoSurfaces.drawerSessionBadge, DshGoSessionBadge.fromJson),
      overviewCards: list(DshGoSurfaces.overviewCards, DshGoOverviewCard.fromJson),
      filesActions: list(DshGoSurfaces.filesActions, DshGoAction.fromJson),
      diffActions: list(DshGoSurfaces.diffActions, DshGoAction.fromJson),
      artifactsActions: list(DshGoSurfaces.artifactsActions, DshGoAction.fromJson),
      terminalToolbar: list(DshGoSurfaces.terminalToolbar, DshGoAction.fromJson),
      composerCommands: list(DshGoSurfaces.composerCommands, DshGoCommand.fromJson),
      composerMentions: list(DshGoSurfaces.composerMentions, DshGoMentionSource.fromJson),
      messageFences: list(DshGoSurfaces.messageFences, DshGoFence.fromJson),
      composerDocks: list(DshGoSurfaces.composerDocks, DshGoDock.fromJson),
      themes: list(DshGoSurfaces.themes, DshGoThemeContribution.fromJson),
      canvases: list(DshGoSurfaces.canvases, DshGoCanvasContribution.fromJson),
      issues: [for (final item in asListOrEmpty(map['issues'])) ?DshGoIssue.fromJson(item)],
      capabilities: asStringList(map['capabilities']).where(dshGoManifestCapabilities.contains).toSet(),
      media: list('media', dshGoResourceId).take(2).toList(),
      micro: list('micro', dshGoResourceId).take(2).toList(),
      overlays: list('overlays', DshGoOverlay.fromJson).take(2).toList(),
    );
  }

  final String pkg;
  final String? version;

  /// Display name in the app's locale; the package name when null.
  final String? title;
  final String? icon;

  /// `draft`, `clipboard`, `message`, `diff` (§1.4).
  final Set<String> wants;

  /// `ok`, `degraded`, `unsupported`, `needs-app`, `invalid`.
  final String state;

  /// The ＋ panel's tools, the conversation's actions, and the ready per-turn notes' ids.
  final List<DshGoAction> composerTools;
  final List<DshGoAction> sessionActions;
  final List<String> turnNotes;
  final List<DshGoTurnNote> turnNoteItems;

  /// NA v1.5 contributions.
  final List<DshGoSettingsItem> settingsItems;
  final List<DshGoAction> chatHeaderActions;
  final List<DshGoStarter> emptyStateStarters;
  final List<DshGoAction> quickPanelEntries;
  final List<DshGoAction> drawerShortcuts;
  final List<DshGoSessionBadge> drawerSessionBadges;
  final List<DshGoOverviewCard> overviewCards;
  final List<DshGoAction> filesActions;
  final List<DshGoAction> diffActions;
  final List<DshGoAction> artifactsActions;
  final List<DshGoAction> terminalToolbar;
  final List<DshGoCommand> composerCommands;
  final List<DshGoMentionSource> composerMentions;
  final List<DshGoFence> messageFences;
  final List<DshGoDock> composerDocks;
  final List<DshGoThemeContribution> themes;
  final List<DshGoCanvasContribution> canvases;

  /// [state] is `ok`: the native part shows. Otherwise the contributions are
  /// empty and the app falls back to the web.
  final bool native;
  final List<DshGoAction> composerActions;
  final List<DshGoAction> messageActions;
  final List<DshGoStrip> strips;
  final List<DshGoPanel> panels;
  final List<DshGoIssue> issues;

  /// Declared capabilities (`audio`, `voice`, `micro`, `overlay`, `files`,
  /// `host-root`, `canvas`, `hooks`, `before-send`, `attach`), plus media,
  /// micro channel and overlay declarations.
  final Set<String> capabilities;
  final List<String> media;
  final List<String> micro;
  final List<DshGoOverlay> overlays;
}

/// The Host's native contributions.
class DshGoContributions {
  const DshGoContributions({
    this.v = dshGoProtocol,
    this.bridge,
    this.rev,
    this.bootRev,
    this.limits = const {},
    this.plugins = const [],
  });

  static DshGoContributions? fromJson(Object? json) {
    final map = asMap(json);
    final plugins = map?['plugins'];
    if (map == null || plugins is! List) return null;
    return DshGoContributions(
      v: asInt(map['v']) ?? dshGoProtocol,
      bridge: asString(map['bridge']),
      rev: asString(map['rev']),
      bootRev: asString(map['bootRev']),
      limits: asMapOrEmpty(map['limits']),
      plugins: [for (final item in plugins) ?DshGoPlugin.fromJson(item)],
    );
  }

  final int v;

  /// The bridge implementation version, for diagnostics rather than protocol comparison.
  final String? bridge;

  /// Content hash: the `ETag`. Unchanged for the same answer.
  final String? rev;
  final String? bootRev;

  /// The limits table (§7), machine-readable.
  final JsonMap limits;
  final List<DshGoPlugin> plugins;
}

// -----------------------------------------------------------------------------
// Views and taps
// -----------------------------------------------------------------------------

/// A panel's view tree, initial data and data revision (§4.2).
class DshGoView {
  const DshGoView({
    required this.pkg,
    required this.id,
    this.title,
    this.view,
    this.data,
    this.rev,
    this.live = false,
    this.issues = const [],
    this.bytes = 0,
  });

  static DshGoView fromJson(Object? json, {required String pkg, required String id, int bytes = 0}) {
    final map = asMapOrEmpty(json);
    return DshGoView(
      pkg: asString(map['pkg']) ?? pkg,
      id: asString(map['id']) ?? id,
      title: asString(map['title']),
      view: map['view'],
      data: map['data'],
      rev: asString(map['rev']),
      live: asBool(map['live']) ?? false,
      issues: [for (final item in asListOrEmpty(map['issues'])) ?DshGoIssue.fromJson(item)],
      bytes: asInt(asMap(map['stats'])?['bytes']) ?? bytes,
    );
  }

  final String pkg;
  final String id;
  final String? title;
  final Object? view;
  final Object? data;

  /// Version of [data]; null while there is none.
  final String? rev;

  /// More data follows on the stream: subscribe with [rev].
  final bool live;
  final List<DshGoIssue> issues;

  /// The view's size (the bridge's count, else the body's).
  final int bytes;
}

/// One tap sent to a plugin (§4.4).
class DshGoInvocation {
  const DshGoInvocation({
    required this.pkg,
    required this.id,
    required this.surface,
    this.action,
    this.value,
    this.scope = DshGoScope.none,
    this.draft,
    this.clipboard,
    this.message,
    this.diff,
    this.locale,
    this.stream,
    this.promptId,
    this.userGesture,
  });

  final String pkg;

  /// The contribution's id (the panel's id for a tap inside a panel).
  final String id;

  /// Surface wire name (`composer.actions`, `panel`, `canvas`, …).
  final String surface;

  /// A panel control's action name, or the prompt callback action.
  final String? action;

  /// A panel control's value (a choice, `{confirmed}`, the button's args, prompt values).
  final Object? value;
  final DshGoScope scope;

  /// `context.draft` (`wants: draft`, composer taps only).
  final String? draft;

  /// `context.clipboard` (`wants: clipboard`, composer taps only).
  final String? clipboard;

  /// `context.message` (`wants: message`, message-menu taps only).
  final String? message;

  /// `context.diff` (`wants: diff`, `diff.actions` taps only, ≤ 16 KiB).
  final String? diff;
  final String? locale;

  /// The stream connection (`welcome.conn`) a deferred result comes back on
  /// (v1.1).
  final String? stream;

  /// Bridge-issued single-use prompt callback id (v1.5).
  final String? promptId;

  /// v1.3: direct tap/submit only, never throttled changes or callbacks.
  final bool? userGesture;

  Map<String, Object?> toJson() {
    final context = {'draft': ?draft, 'clipboard': ?clipboard, 'message': ?message, 'diff': ?diff};
    return {
      'v': dshGoProtocol,
      'pkg': pkg,
      'id': id,
      'surface': surface,
      'action': ?action,
      'value': ?value,
      'scope': scope.toJson(),
      if (context.isNotEmpty) 'context': context,
      'locale': ?locale,
      'stream': ?stream,
      'promptId': ?promptId,
      'userGesture': ?userGesture,
    };
  }
}

/// A deferred result (v1.1, §4.7): the plugin will answer on the stream.
class DshGoPending {
  const DshGoPending({required this.id, this.label, this.timeout = const Duration(seconds: 30)});

  static DshGoPending? fromJson(Object? json) {
    final map = asMap(json);
    final id = asString(map?['id']);
    if (map == null || id == null || id.isEmpty) return null;
    final ms = asInt(map['timeoutMs']) ?? 30000;
    return DshGoPending(
      id: id,
      label: asString(map['label']),
      timeout: Duration(milliseconds: ms.clamp(1000, 60000)),
    );
  }

  final String id;

  /// What the plugin is doing (≤ 16 characters), for the control.
  final String? label;
  final Duration timeout;
}

/// What a tap asks the app to do: effect objects, to be filtered by the
/// app's whitelist — or, from a v1.1 bridge, a [pending] result to wait for.
class DshGoInvokeResult {
  const DshGoInvokeResult({
    this.effects = const [],
    this.issues = const [],
    this.pending,
    this.elapsed = Duration.zero,
  });

  static DshGoInvokeResult fromJson(Object? json, {Duration elapsed = Duration.zero}) {
    final map = asMap(json);
    return DshGoInvokeResult(
      effects: _effects(map?['effects']),
      issues: [for (final item in asListOrEmpty(map?['issues'])) ?DshGoIssue.fromJson(item)],
      pending: DshGoPending.fromJson(map?['pending']),
      elapsed: elapsed,
    );
  }

  final List<JsonMap> effects;

  /// The plugin answers later, on the stream (v1.1).
  final DshGoPending? pending;

  /// Effects the bridge dropped.
  final List<DshGoIssue> issues;

  /// Round trip of the call.
  final Duration elapsed;
}

// -----------------------------------------------------------------------------
// Calls
// -----------------------------------------------------------------------------

extension DshGoApi on DshClient {
  /// The bridge's routes are reachable over this carrier (HTTP, SSH tunnel).
  bool get canReachDshGo => carrier is DshHttpCarrier;

  /// Null means the Host has no negotiation endpoint (legacy/unknown), not
  /// that every bridge route is absent. An empty capabilities set is an
  /// explicit declaration. No result is cached across bridge reloads.
  Future<DshGoBridgeCapabilities?> readDshGoBridgeCapabilities({Duration timeout = const Duration(seconds: 8)}) async {
    final response = await _dshGoConnection(dshGoCapabilitiesPath).get(dshGoCapabilitiesPath, timeout: timeout);
    if (response.statusCode == 404) {
      final code = asString(_dshGoErrorBody(response)?['code']);
      if (code == null || code == 'route-not-found') return null;
    }
    if (response.statusCode != 200) throw _dshGoHttpError(dshGoCapabilitiesPath, response);
    final body = asMap(tryDecodeJson(response.text));
    final version = _dshGoVersion(dshGoCapabilitiesPath, body?['v']);
    final bridge = asString(body?['bridge']);
    final capabilities = asList(body?['capabilities']);
    if (bridge == null || capabilities == null || capabilities.any((value) => value is! String)) {
      throw const DshProtocolException('$dshGoCapabilitiesPath: not a capabilities object');
    }
    return DshGoBridgeCapabilities(
      v: version,
      bridge: bridge,
      capabilities: Set<String>.unmodifiable(capabilities.cast<String>()),
    );
  }

  /// `GET /dsh-go/v1/contributions`. Null for an explicitly missing route or
  /// a legacy 404 with no advertised native-ui capability. Resource errors
  /// propagate. Only an ambiguous 404 triggers negotiation; a successful read
  /// does not add a round trip. With [previous] from an earlier successful read, asks
  /// `If-None-Match` and returns [previous] itself when nothing changed (304).
  Future<DshGoContributions?> readDshGoContributions({
    DshGoCaps caps = const DshGoCaps(),
    DshGoContributions? previous,
    Duration timeout = const Duration(seconds: 8),
  }) async {
    final rev = previous?.rev;
    final response = await _dshGoConnection(dshGoContributionsPath).get(
      dshGoContributionsPath,
      query: caps.query,
      headers: rev == null ? null : {'if-none-match': '"$rev"'},
      timeout: timeout,
    );
    if (response.statusCode == 304 && previous != null) return previous;
    if (response.statusCode == 404) {
      final code = asString(_dshGoErrorBody(response)?['code']);
      if (code == 'route-not-found') return null;
      if (code == null) {
        final bridge = await readDshGoBridgeCapabilities(timeout: timeout);
        if (bridge == null || !bridge.capabilities.contains('native-ui')) return null;
      }
    }
    if (response.statusCode != 200) throw _dshGoHttpError(dshGoContributionsPath, response);
    final body = tryDecodeJson(response.text);
    _dshGoVersion(dshGoContributionsPath, asMap(body)?['v']);
    final contributions = DshGoContributions.fromJson(body);
    if (contributions == null) {
      throw const DshProtocolException('$dshGoContributionsPath: not a contributions object');
    }
    return contributions;
  }

  /// `GET /dsh-go/v1/views/<pkg>/<id>`: a panel's view and initial data.
  Future<DshGoView> readDshGoView(
    String pkg,
    String id, {
    DshGoScope scope = DshGoScope.none,
    DshGoCaps caps = const DshGoCaps(),
    Duration timeout = const Duration(seconds: 8),
  }) async {
    final path = dshGoViewPath(pkg, id);
    final response = await _dshGoConnection(
      path,
    ).get(path, query: {...caps.query, ...scope.toJson()}, timeout: timeout);
    if (response.statusCode != 200) throw _dshGoHttpError(path, response);
    final json = tryDecodeJson(response.text);
    if (asMap(json) == null) throw DshProtocolException('$path: not a view object');
    return DshGoView.fromJson(json, pkg: pkg, id: id, bytes: response.body.length);
  }

  /// `POST /dsh-go/v1/invoke`. Throws [DshRemoteException] with the bridge's
  /// code (`dsh-go/timeout`, `dsh-go/no-handler` …) when it refuses.
  Future<DshGoInvokeResult> invokeDshGo(
    DshGoInvocation invocation, {
    Duration timeout = const Duration(seconds: 8),
  }) async {
    final watch = Stopwatch()..start();
    final response = await _dshGoConnection(
      dshGoInvokePath,
    ).postJson(dshGoInvokePath, invocation.toJson(), timeout: timeout);
    watch.stop();
    if (response.statusCode != 200) throw _dshGoHttpError(dshGoInvokePath, response);
    final json = tryDecodeJson(response.text);
    if (json != null && asMap(json) == null) throw const DshProtocolException('$dshGoInvokePath: not an object');
    return DshGoInvokeResult.fromJson(json, elapsed: watch.elapsed);
  }

  /// v1.3 selected-file snapshot. Reuses this Host's authenticated HTTP
  /// carrier (including an SSH tunnel), with no redirects and a bounded reply.
  Future<void> uploadDshGoPickedFile(
    String request,
    Uint8List bytes, {
    required String stream,
    required String name,
    String mediaType = 'application/octet-stream',
  }) async {
    final path = _pickedFilePath(request, 'upload');
    if (bytes.length > 8 * 1024 * 1024) throw ArgumentError('picked file exceeds 8 MiB');
    final response = await _dshGoConnection(path).postBytes(
      path,
      bytes,
      query: {'stream': stream, 'name': name, 'mediaType': mediaType},
      followRedirects: false,
      maxResponseBytes: 4096,
      timeout: const Duration(seconds: 30),
    );
    if (response.statusCode != 200) throw _dshGoHttpError(path, response);
    final body = asMap(tryDecodeJson(response.text));
    if (body?['v'] != 1 || asMap(body?['file']) == null) throw DshProtocolException('$path: invalid file receipt');
  }

  /// Completes once; handles belong to the bridge and are never accepted
  /// from the client as callback arguments. The reply only carries data/toast effects.
  Future<DshGoInvokeResult> completeDshGoFileSelection(
    String request, {
    required String stream,
    required String status,
  }) async {
    if (!{'selected', 'cancelled', 'error'}.contains(status)) throw ArgumentError.value(status, 'status');
    final path = _pickedFilePath(request, 'complete');
    final watch = Stopwatch()..start();
    final response = await _dshGoConnection(path).postBytes(
      path,
      utf8.encode(jsonEncode({'status': status})),
      query: {'stream': stream},
      contentType: 'application/json',
      followRedirects: false,
      maxResponseBytes: 96 * 1024,
      timeout: const Duration(seconds: 8),
    );
    watch.stop();
    if (response.statusCode != 200) throw _dshGoHttpError(path, response);
    final json = tryDecodeJson(response.text);
    if (asMap(json) == null) throw DshProtocolException('$path: invalid callback response');
    return DshGoInvokeResult.fromJson(json, elapsed: watch.elapsed);
  }

  /// The stream of this Host (not connected until something subscribes).
  /// [locale] goes in `hello`: the same one the view reads use, so a
  /// subscription joins the data source a view read started.
  /// [features] (v1.2) go in `hello` too; the bridge answers with the ones
  /// it shares ([DshGoStream.negotiatedFeatures]).
  DshGoStream openDshGoStream({String? locale, List<String> features = const []}) {
    final connection = _dshGoConnection(dshGoStreamPath);
    return DshGoStream(
      () async => DshGoSocket.io(await connection.connectWebSocket(dshGoStreamPath)),
      locale: locale,
      features: features,
    );
  }

  /// v1.2 `GET /dsh-go/v1/media/<pkg>/<id>?lease=…&key=…`: a finite audio
  /// clip the plugin made on the Host, read whole with a byte cap, no
  /// redirects and one deadline ([DshConnection.getBounded]). Throws
  /// [DshRemoteException] (`dsh-go/<code>`) for an error answer and
  /// [DshProtocolException] for anything but a supported audio type.
  Future<DshGoMedia> readDshGoMedia(
    String pkg,
    String id, {
    required String lease,
    String? key,
    int maxBytes = dshGoMediaMaxBytes,
    Duration timeout = const Duration(seconds: 35),
  }) async {
    if (!dshGoValidId(id) || lease.isEmpty || lease.length > 256) {
      throw ArgumentError('invalid media reference');
    }
    final path = '/dsh-go/v1/media/${_encodeSegments(pkg)}/${Uri.encodeComponent(id)}';
    final response = await _dshGoConnection(
      path,
    ).getBounded(path, query: {'lease': lease, 'key': ?key}, maxBytes: maxBytes, timeout: timeout);
    if (response.statusCode != 200) throw _dshGoHttpError(path, response);
    final type = response.contentType;
    if (response.body.isEmpty || !dshGoAudioTypes.contains(type)) {
      throw DshProtocolException('$path: not a supported audio clip');
    }
    return DshGoMedia(response.body, type);
  }

  /// `POST /dsh-go/v1/mentions/query`: fetches `@` mention candidates from
  /// matching plugins. Returns empty results on 404 (older bridge).
  Future<DshGoMentionResult> queryDshGoMentions({
    required String query,
    String? prefix,
    DshGoScope scope = DshGoScope.none,
    String? locale,
    Duration timeout = const Duration(milliseconds: 1500),
  }) async {
    final response = await _dshGoConnection(dshGoMentionsQueryPath).postJson(dshGoMentionsQueryPath, {
      'v': dshGoProtocol,
      'query': query,
      'prefix': ?prefix,
      'scope': scope.toJson(),
      'locale': ?locale,
    }, timeout: timeout);
    if (response.statusCode == 404) return DshGoMentionResult.empty;
    if (response.statusCode != 200) throw _dshGoHttpError(dshGoMentionsQueryPath, response);
    final body = asMap(tryDecodeJson(response.text));
    if (body == null) throw const DshProtocolException('$dshGoMentionsQueryPath: not an object');
    _dshGoVersion(dshGoMentionsQueryPath, body['v']);
    return DshGoMentionResult.fromJson(body);
  }

  /// `POST /dsh-go/v1/fence/render`: renders one closed fenced block into a
  /// declarative v2 view snapshot.
  Future<DshGoFenceResult> renderDshGoFence({
    required String pkg,
    required String id,
    required String language,
    required String content,
    DshGoScope scope = DshGoScope.none,
    String? locale,
    Duration timeout = const Duration(seconds: 3),
  }) async {
    if (!dshGoValidId(id)) throw ArgumentError('invalid fence id');
    final response = await _dshGoConnection(dshGoFenceRenderPath).postJson(dshGoFenceRenderPath, {
      'v': dshGoProtocol,
      'pkg': pkg,
      'id': id,
      'language': language,
      'content': content,
      'scope': scope.toJson(),
      'locale': ?locale,
    }, timeout: timeout);
    if (response.statusCode != 200) throw _dshGoHttpError(dshGoFenceRenderPath, response);
    final body = asMap(tryDecodeJson(response.text));
    if (body == null) throw const DshProtocolException('$dshGoFenceRenderPath: not an object');
    _dshGoVersion(dshGoFenceRenderPath, body['v']);
    return DshGoFenceResult.fromJson(body, pkg: pkg, id: id, bytes: response.body.length);
  }

  /// `POST /dsh-go/v1/hooks/before-send`: runs explicitly authorized
  /// before-send hooks with a strict client-side timeout (default 300 ms).
  /// Any timeout, transport failure or malformed answer fails open so chat
  /// sending is never blocked by a misbehaving plugin.
  Future<DshGoBeforeSendResult> runDshGoBeforeSend({
    required List<String> plugins,
    required String text,
    DshGoScope scope = DshGoScope.none,
    List<DshGoAttachmentMeta> attachments = const [],
    String? locale,
    Duration timeout = dshGoBeforeSendDefaultTimeout,
  }) async {
    if (plugins.isEmpty) return DshGoBeforeSendResult.allowed;
    final bounded = plugins.take(4).toList(growable: false);
    try {
      final response = await _dshGoConnection(dshGoBeforeSendPath)
          .postJson(dshGoBeforeSendPath, {
            'v': dshGoProtocol,
            'plugins': bounded,
            'scope': scope.toJson(),
            'text': text,
            if (attachments.isNotEmpty) 'attachments': [for (final a in attachments.take(16)) a.toJson()],
            'locale': ?locale,
          }, timeout: timeout)
          .timeout(timeout);
      if (response.statusCode != 200) return DshGoBeforeSendResult.allowed;
      final body = asMap(tryDecodeJson(response.text));
      if (body == null || asInt(body['v']) != dshGoProtocol || body['allow'] is! bool) {
        return DshGoBeforeSendResult.allowed;
      }
      return DshGoBeforeSendResult.fromJson(body);
    } on TimeoutException {
      return DshGoBeforeSendResult(allow: true, timedOut: bounded);
    } on DshTransportException catch (e) {
      if (e.cause is TimeoutException) return DshGoBeforeSendResult(allow: true, timedOut: bounded);
      return DshGoBeforeSendResult.allowed;
    } catch (_) {
      return DshGoBeforeSendResult.allowed;
    }
  }

  /// `POST /dsh-go/v1/hooks/event`: HTTP fallback for read-only app lifecycle
  /// events (`session.opened`, `app.foreground`). Fails silently.
  Future<bool> sendDshGoLifecycleEvent(
    String event, {
    DshGoScope scope = DshGoScope.none,
    Duration timeout = const Duration(seconds: 3),
  }) async {
    if (!dshGoLifecycleEvents.contains(event)) return false;
    try {
      final scopeJson = scope.toJson();
      final response = await _dshGoConnection(dshGoHooksEventPath).postJson(dshGoHooksEventPath, {
        'v': dshGoProtocol,
        'event': event,
        if (scopeJson.isNotEmpty) 'scope': scopeJson,
      }, timeout: timeout);
      return response.statusCode == 204 || response.statusCode == 200;
    } catch (_) {
      return false;
    }
  }

  /// Reads bytes for an `attach` effect (`stage:<token>` or `asset:<rel>`),
  /// strictly bounded (default 8 MiB) with no redirects.
  Future<DshGoBinary> readDshGoAttachment(
    String pkg, {
    required String src,
    String? stream,
    int maxBytes = dshGoAttachmentMaxBytes,
    Duration timeout = const Duration(seconds: 30),
  }) async {
    final String path;
    Map<String, String>? query;
    if (src.startsWith('stage:')) {
      final token = src.substring(6);
      if (!RegExp(r'^[A-Za-z0-9_-]{32}$').hasMatch(token) || stream == null || stream.isEmpty) {
        throw ArgumentError('invalid staged attachment reference');
      }
      path = '$dshGoAttachmentsPath/${_encodeSegments(pkg)}/$token';
      query = {'stream': stream};
    } else if (src.startsWith('asset:')) {
      final rel = src.substring(6);
      if (!_validRelPath(rel)) throw ArgumentError('invalid asset attachment path');
      path = '$dshGoAssetsPath/${_encodeSegments(pkg)}/${_encodeSegments(rel)}';
    } else {
      throw ArgumentError('unsupported attachment src');
    }
    final response = await _dshGoConnection(path).getBounded(path, query: query, maxBytes: maxBytes, timeout: timeout);
    if (response.statusCode != 200) throw _dshGoHttpError(path, response);
    if (response.body.isEmpty) throw DshProtocolException('$path: empty attachment');
    return DshGoBinary(
      response.body,
      response.contentType.isEmpty ? 'application/octet-stream' : response.contentType,
    );
  }

  /// `GET /dsh-go/v1/canvas/<pkg>/<id>/_manifest`: lists all static files in a
  /// plugin's offline canvas bundle.
  Future<DshGoCanvasManifest> fetchCanvasManifest(
    String pkg,
    String id, {
    Duration timeout = const Duration(seconds: 8),
  }) async {
    if (!dshGoValidId(id)) throw ArgumentError('invalid canvas id');
    final path = '$dshGoCanvasPath/${_encodeSegments(pkg)}/${Uri.encodeComponent(id)}/_manifest';
    final response = await _dshGoConnection(
      path,
    ).getBounded(path, maxBytes: 256 * 1024, autoUncompress: true, timeout: timeout);
    if (response.statusCode != 200) throw _dshGoHttpError(path, response);
    final body = asMap(tryDecodeJson(response.text));
    if (body == null) throw DshProtocolException('$path: not a canvas manifest');
    _dshGoVersion(path, body['v']);
    final parsed = DshGoCanvasManifest.fromJson(body, pkg: pkg, id: id);
    if (parsed == null) throw DshProtocolException('$path: invalid canvas manifest');
    return parsed;
  }

  /// `GET /dsh-go/v1/canvas/<pkg>/<id>/<relPath>`: downloads one static asset
  /// of an offline canvas bundle (bounded, no redirects).
  Future<DshGoBinary> fetchCanvasAsset(
    String pkg,
    String id,
    String relPath, {
    int maxBytes = dshGoCanvasFileMaxBytes,
    Duration timeout = const Duration(seconds: 15),
  }) async {
    if (!dshGoValidId(id) || !_validRelPath(relPath)) throw ArgumentError('invalid canvas asset path');
    final path = '$dshGoCanvasPath/${_encodeSegments(pkg)}/${Uri.encodeComponent(id)}/${_encodeSegments(relPath)}';
    final response = await _dshGoConnection(path).getBounded(path, maxBytes: maxBytes, timeout: timeout);
    if (response.statusCode != 200) throw _dshGoHttpError(path, response);
    return DshGoBinary(
      response.body,
      response.contentType.isEmpty ? 'application/octet-stream' : response.contentType,
    );
  }

  /// `DELETE /dsh-go/v1/storage/<pkg>`: clears a plugin's private KV storage.
  Future<bool> deleteDshGoStorage(String pkg, {Duration timeout = const Duration(seconds: 8)}) async {
    if (pkg.isEmpty) throw ArgumentError('empty pkg');
    final path = '$dshGoStoragePath/${_encodeSegments(pkg)}';
    final connection = _dshGoConnection(path);
    final response = await _deleteBounded(connection, path, timeout: timeout);
    if (response.statusCode == 404) return false;
    if (response.statusCode != 200 && response.statusCode != 204) throw _dshGoHttpError(path, response);
    final body = asMap(tryDecodeJson(response.text));
    return asBool(body?['deleted']) ?? true;
  }

  DshConnection _dshGoConnection(String path) {
    final carrier = this.carrier;
    if (carrier is! DshHttpCarrier) {
      throw DshRemoteException('dsh-go/unsupported', 'This connection cannot reach the dsh-go bridge', {'path': path});
    }
    return carrier.connection;
  }
}

/// Authenticated single-shot DELETE without touching [DshConnection] internals.
Future<DshHttpResponse> _deleteBounded(
  DshConnection connection,
  String path, {
  required Duration timeout,
  int maxBytes = 16 * 1024,
}) async {
  final uri = connection.resolve(path);
  final http = HttpClient()
    ..connectionTimeout = connection.connectTimeout
    ..autoUncompress = true;
  var timedOut = false;
  final deadline = Timer(timeout, () {
    timedOut = true;
    http.close(force: true);
  });
  try {
    final req = await http.openUrl('DELETE', uri);
    req.followRedirects = false;
    req.persistentConnection = false;
    final host = connection.hostHeader ?? (uri.hasPort ? '${uri.host}:${uri.port}' : uri.host);
    req.headers.set(HttpHeaders.hostHeader, host);
    if (connection.cookie != null) req.headers.set(HttpHeaders.cookieHeader, connection.cookie!.header);
    final response = await req.close();
    if (response.statusCode >= 300 && response.statusCode < 400) {
      throw DshHttpException(response.statusCode, 'DELETE ${uri.path}: redirects are not followed');
    }
    final builder = BytesBuilder(copy: false);
    await for (final chunk in response) {
      if (builder.length + chunk.length > maxBytes) {
        throw DshProtocolException('DELETE ${uri.path}: body exceeds $maxBytes bytes');
      }
      builder.add(chunk);
    }
    if (timedOut) throw TimeoutException('DELETE timed out', timeout);
    final type = response.headers.contentType;
    return DshHttpResponse(
      response.statusCode,
      type == null ? '' : '${type.primaryType}/${type.subType}'.toLowerCase(),
      builder.takeBytes(),
    );
  } on DshException {
    rethrow;
  } catch (error) {
    if (timedOut || error is TimeoutException) throw DshTransportException('DELETE ${uri.path} timed out', error);
    if (error is SocketException) throw DshTransportException('DELETE ${uri.path} failed: ${error.message}', error);
    if (error is HttpException) throw DshTransportException('DELETE ${uri.path} failed: ${error.message}', error);
    if (error is HandshakeException) throw DshTransportException('TLS handshake failed: ${error.message}', error);
    rethrow;
  } finally {
    deadline.cancel();
    http.close(force: true);
  }
}

/// `/dsh-go/v1/views/<pkg>/<id>`: a scoped package takes two segments
/// (`/views/@acme/usage-meter/usage`).
String dshGoViewPath(String pkg, String id) {
  String segment(String s) => Uri.encodeComponent(s).replaceAll('%40', '@');
  return '$dshGoViewsPath/${pkg.split('/').map(segment).join('/')}/${segment(id)}';
}

int _dshGoVersion(String path, Object? value) {
  final version = asInt(value);
  if (version == null) throw DshProtocolException('$path: missing or invalid protocol version');
  if (version != dshGoProtocol) {
    throw DshRemoteException('dsh-go/unsupported-version', '$path: unsupported protocol version $version', {
      'path': path,
      'v': version,
    });
  }
  return version;
}

Map<String, Object?>? _dshGoErrorBody(DshHttpResponse response) {
  final body = asMap(tryDecodeJson(response.text));
  return asMap(body?['error']) ?? body;
}

DshRemoteException _dshGoHttpError(String path, DshHttpResponse response) {
  final error = _dshGoErrorBody(response);
  final code = asString(error?['code']);
  return DshRemoteException(
    code == null ? 'dsh-go/http-${response.statusCode}' : 'dsh-go/$code',
    asString(error?['message']) ?? '$path: HTTP ${response.statusCode}',
    {'path': path, 'status': response.statusCode},
  );
}

// -----------------------------------------------------------------------------
// Stream
// -----------------------------------------------------------------------------

/// What one subscription sees.
sealed class DshGoEvent {
  const DshGoEvent();
}

/// The whole data model now ([data] may be null: nothing yet), at [rev].
final class DshGoData extends DshGoEvent {
  const DshGoData(this.data, this.rev, {this.bytes = 0});

  final Object? data;
  final String? rev;

  /// Size of the frame that brought it.
  final int bytes;
}

/// The plugin's view changed: read it again (the subscription stays).
final class DshGoStale extends DshGoEvent {
  const DshGoStale();
}

/// The bridge ended the subscription: `not-found` (plugin turned off),
/// `degraded`, `not-native`, `limit`, `error`.
final class DshGoEnded extends DshGoEvent {
  const DshGoEnded(this.reason, {this.code});

  final String reason;
  final String? code;
}

/// How a deferred result ended (v1.1).
sealed class DshGoOutcome {
  const DshGoOutcome();
}

/// The plugin's effects (only `insert`, `copy`, `toast`, `patch`).
final class DshGoDone extends DshGoOutcome {
  const DshGoDone(this.effects, {this.issues = const []});

  final List<JsonMap> effects;
  final List<DshGoIssue> issues;
}

/// No result will come: `timeout`, `error`, `cancelled`, or (the app's own)
/// `disconnected`.
final class DshGoVoid extends DshGoOutcome {
  const DshGoVoid(this.reason);

  final String reason;
}

/// The socket under a [DshGoStream] (a `dart:io` WebSocket in the app; a
/// fake in tests).
abstract interface class DshGoSocket {
  factory DshGoSocket.io(WebSocket socket) = _IoSocket;

  /// Text frames (other frames are ignored).
  Stream<Object?> get messages;
  void send(String text);

  /// Closes with [code] (1000: going away on purpose).
  Future<void> close([int? code]);
}

class _IoSocket implements DshGoSocket {
  _IoSocket(this._socket);

  final WebSocket _socket;

  @override
  Stream<Object?> get messages => _socket;

  @override
  void send(String text) => _socket.add(text);

  @override
  Future<void> close([int? code]) => _socket.close(code).catchError((Object _) => null);
}

// -----------------------------------------------------------------------------
// v1.2 capabilities (§11): optional, only with features
// -----------------------------------------------------------------------------

/// Capabilities a plugin may declare in `manifest.capabilities`.
const dshGoManifestCapabilities = {
  'audio',
  'voice',
  'micro',
  'overlay',
  'files',
  'host-root',
  'canvas',
  'hooks',
  'before-send',
  'attach',
};

/// All negotiated `features` (`contributions?features=` & WS `hello.features`):
/// manifest capabilities plus app-only render flags (`prompt`, `open-params`).
const dshGoFeatures = {...dshGoManifestCapabilities, 'prompt', 'open-params'};

/// Allowed read-only upward lifecycle events sent over WS or `POST /hooks/event`.
const dshGoLifecycleEvents = {'session.opened', 'app.foreground'};

/// Allowed `prompt` field kinds (password fields are forbidden by protocol).
const dshGoPromptFieldKinds = {'text', 'number', 'toggle', 'select'};

/// Binary payload read from a bounded bridge route (attachments, canvas assets).
class DshGoBinary {
  const DshGoBinary(this.bytes, this.contentType);

  final Uint8List bytes;
  final String contentType;
}

/// One candidate returned by `POST /dsh-go/v1/mentions/query`.
class DshGoMentionItem {
  const DshGoMentionItem({
    required this.pkg,
    required this.id,
    required this.prefix,
    required this.label,
    required this.insertText,
    this.detail,
    this.icon,
  });

  static DshGoMentionItem? fromJson(Object? json) {
    final map = asMap(json);
    final pkg = asString(map?['pkg']);
    final id = asString(map?['id']);
    final prefix = asString(map?['prefix']);
    final label = asString(map?['label']);
    final insertText = asString(map?['insertText']);
    if (map == null ||
        pkg == null ||
        pkg.isEmpty ||
        id == null ||
        id.isEmpty ||
        prefix == null ||
        prefix.isEmpty ||
        label == null ||
        label.isEmpty ||
        insertText == null ||
        insertText.isEmpty) {
      return null;
    }
    return DshGoMentionItem(
      pkg: pkg,
      id: id,
      prefix: prefix,
      label: label,
      insertText: insertText,
      detail: asString(map['detail']),
      icon: asString(map['icon']),
    );
  }

  final String pkg;
  final String id;
  final String prefix;
  final String label;
  final String insertText;
  final String? detail;
  final String? icon;
}

/// Aggregated response of `POST /dsh-go/v1/mentions/query`.
class DshGoMentionResult {
  const DshGoMentionResult({this.items = const [], this.timedOut = const []});

  static const empty = DshGoMentionResult();

  static DshGoMentionResult fromJson(JsonMap map) => DshGoMentionResult(
    items: List.unmodifiable([for (final item in asListOrEmpty(map['items'])) ?DshGoMentionItem.fromJson(item)]),
    timedOut: List.unmodifiable(asStringList(map['timedOut'])),
  );

  final List<DshGoMentionItem> items;
  final List<String> timedOut;
}

/// Response of `POST /dsh-go/v1/fence/render`.
class DshGoFenceResult {
  const DshGoFenceResult({
    required this.pkg,
    required this.id,
    this.view,
    this.data,
    this.rev,
    this.bytes = 0,
    this.nodes = 0,
    this.depth = 0,
    this.issues = const [],
  });

  static DshGoFenceResult fromJson(JsonMap map, {required String pkg, required String id, int bytes = 0}) {
    final stats = asMap(map['stats']);
    return DshGoFenceResult(
      pkg: asString(map['pkg']) ?? pkg,
      id: asString(map['id']) ?? id,
      view: map['view'],
      data: map['data'],
      rev: asString(map['rev']),
      bytes: asInt(stats?['bytes']) ?? bytes,
      nodes: asInt(stats?['nodes']) ?? 0,
      depth: asInt(stats?['depth']) ?? 0,
      issues: List.unmodifiable([for (final item in asListOrEmpty(map['issues'])) ?DshGoIssue.fromJson(item)]),
    );
  }

  final String pkg;
  final String id;
  final Object? view;
  final Object? data;
  final String? rev;
  final int bytes;
  final int nodes;
  final int depth;
  final List<DshGoIssue> issues;
}

/// Attachment metadata (never raw bytes) sent to `POST /dsh-go/v1/hooks/before-send`.
class DshGoAttachmentMeta {
  const DshGoAttachmentMeta({required this.name, required this.bytes, this.mediaType});

  final String name;
  final int bytes;
  final String? mediaType;

  JsonMap toJson() => {'name': name, 'bytes': bytes, 'mediaType': ?mediaType};
}

/// Response of `POST /dsh-go/v1/hooks/before-send`.
class DshGoBeforeSendResult {
  const DshGoBeforeSendResult({
    required this.allow,
    this.modifiedText,
    this.warning,
    this.confirmPrompt,
    this.byPkg,
    this.timedOut = const [],
  });

  static const allowed = DshGoBeforeSendResult(allow: true);

  static DshGoBeforeSendResult fromJson(JsonMap map) {
    final allow = asBool(map['allow']);
    if (allow == null) return allowed;
    return DshGoBeforeSendResult(
      allow: allow,
      modifiedText: asString(map['modifiedText']),
      warning: asString(map['warning']),
      confirmPrompt: asString(map['confirmPrompt']),
      byPkg: asString(map['byPkg']),
      timedOut: List.unmodifiable(asStringList(map['timedOut'])),
    );
  }

  final bool allow;
  final String? modifiedText;
  final String? warning;
  final String? confirmPrompt;
  final String? byPkg;
  final List<String> timedOut;
}

/// One static file entry in a canvas `_manifest`.
class DshGoCanvasFile {
  const DshGoCanvasFile({required this.path, required this.bytes, required this.mediaType});

  static DshGoCanvasFile? fromJson(Object? json) {
    final map = asMap(json);
    final path = asString(map?['path']);
    final bytes = asInt(map?['bytes']);
    if (map == null || path == null || !_validRelPath(path) || bytes == null || bytes < 0) return null;
    return DshGoCanvasFile(
      path: path,
      bytes: bytes,
      mediaType: asString(map['mediaType']) ?? 'application/octet-stream',
    );
  }

  final String path;
  final int bytes;
  final String mediaType;
}

/// Response of `GET /dsh-go/v1/canvas/<pkg>/<id>/_manifest`.
class DshGoCanvasManifest {
  const DshGoCanvasManifest({
    required this.pkg,
    required this.id,
    required this.entry,
    required this.files,
    required this.totalBytes,
  });

  static DshGoCanvasManifest? fromJson(JsonMap map, {required String pkg, required String id}) {
    final entry = asString(map['entry']);
    final rawFiles = asList(map['files']);
    if (entry == null || !_validRelPath(entry) || rawFiles == null) return null;
    final files = [for (final item in rawFiles) ?DshGoCanvasFile.fromJson(item)];
    if (files.length != rawFiles.length || files.isEmpty || files.length > 50) return null;
    final sum = files.fold<int>(0, (acc, f) => acc + f.bytes);
    final total = asInt(map['totalBytes']) ?? sum;
    if (total < 0 || total > dshGoCanvasTotalMaxBytes || sum > dshGoCanvasTotalMaxBytes) return null;
    return DshGoCanvasManifest(
      pkg: asString(map['pkg']) ?? pkg,
      id: asString(map['id']) ?? id,
      entry: entry,
      files: List.unmodifiable(files),
      totalBytes: total,
    );
  }

  final String pkg;
  final String id;
  final String entry;
  final List<DshGoCanvasFile> files;
  final int totalBytes;
}

/// Wire model for a v1.5 `attach` effect (`{ type: "attach", src, name, mediaType?, bytes? }`).
class DshGoAttachEffect {
  const DshGoAttachEffect({required this.src, required this.name, this.mediaType, this.bytes});

  static DshGoAttachEffect? fromJson(Object? value) {
    final map = asMap(value);
    if (map == null || asString(map['type']) != 'attach') return null;
    final src = asString(map['src']);
    final name = asString(map['name']);
    final bytes = asInt(map['bytes']);
    final trimmedName = name?.trim();
    if (src == null || trimmedName == null || trimmedName.isEmpty || trimmedName.runes.length > 128) return null;
    if (bytes != null && (bytes < 1 || bytes > dshGoAttachmentMaxBytes)) return null;
    if (src.startsWith('stage:')) {
      if (!RegExp(r'^[A-Za-z0-9_-]{32}$').hasMatch(src.substring(6))) return null;
    } else if (src.startsWith('asset:')) {
      if (!_validRelPath(src.substring(6))) return null;
    } else {
      return null;
    }
    return DshGoAttachEffect(src: src, name: trimmedName, mediaType: asString(map['mediaType']), bytes: bytes);
  }

  final String src;
  final String name;
  final String? mediaType;
  final int? bytes;

  bool get isStage => src.startsWith('stage:');
  bool get isAsset => src.startsWith('asset:');

  JsonMap toJson() => {'type': 'attach', 'src': src, 'name': name, 'mediaType': ?mediaType, 'bytes': ?bytes};

  @override
  bool operator ==(Object other) =>
      other is DshGoAttachEffect &&
      other.src == src &&
      other.name == name &&
      other.mediaType == mediaType &&
      other.bytes == bytes;

  @override
  int get hashCode => Object.hash(src, name, mediaType, bytes);
}

/// Wire model for a parameterized v1.5 `open` effect (`page`, `panel:<id>`, `canvas:<id>`).
class DshGoOpenEffect {
  const DshGoOpenEffect({this.page, this.panel, this.canvas, this.params = const {}});

  static DshGoOpenEffect? fromJson(Object? value) {
    final map = asMap(value);
    if (map == null) return null;
    final Object? rawTarget;
    if (asString(map['type']) == 'open') {
      rawTarget = map;
    } else if (map.length == 1 && map.containsKey('open')) {
      final inner = map['open'];
      rawTarget = inner is String ? {'page': inner} : asMap(inner);
    } else {
      return null;
    }
    final target = asMap(rawTarget);
    if (target == null) return null;
    final rawParams = asMap(target['params']);
    final params = <String, Object?>{};
    if (rawParams != null) {
      for (final MapEntry(:key, :value) in rawParams.entries) {
        if (value is String || value is num || value is bool) params[key] = value;
      }
    }
    final panel = asString(target['panel']);
    if (panel != null && panel.isNotEmpty) {
      return DshGoOpenEffect(panel: panel, params: Map.unmodifiable(params));
    }
    final canvas = asString(target['canvas']);
    if (canvas != null && canvas.isNotEmpty) {
      return DshGoOpenEffect(canvas: canvas, params: Map.unmodifiable(params));
    }
    final page = asString(target['page']);
    if (page == null || page.isEmpty) return null;
    if (page.startsWith('panel:') && page.length > 6) {
      return DshGoOpenEffect(panel: page.substring(6), params: Map.unmodifiable(params));
    }
    if (page.startsWith('canvas:') && page.length > 7) {
      return DshGoOpenEffect(canvas: page.substring(7), params: Map.unmodifiable(params));
    }
    return DshGoOpenEffect(page: page, params: Map.unmodifiable(params));
  }

  final String? page;
  final String? panel;
  final String? canvas;
  final Map<String, Object?> params;
}

/// One field inside a v1.5 `prompt` effect (1–3 fields; no password fields).
class DshGoPromptField {
  const DshGoPromptField({
    required this.name,
    required this.kind,
    required this.label,
    this.placeholder,
    this.required = false,
    this.defaultValue,
    this.maxLength,
    this.min,
    this.max,
    this.options = const [],
  });

  static DshGoPromptField? fromJson(Object? json) {
    final map = asMap(json);
    final name = asString(map?['name']);
    final kind = asString(map?['type']);
    final label = asString(map?['label']);
    if (map == null ||
        name == null ||
        !RegExp(r'^[A-Za-z0-9][A-Za-z0-9_.-]{0,31}$').hasMatch(name) ||
        kind == null ||
        !dshGoPromptFieldKinds.contains(kind) ||
        label == null ||
        label.trim().isEmpty) {
      return null;
    }
    final options = [for (final item in asListOrEmpty(map['options'])) ?DshGoOption.fromJson(item)];
    if (kind == 'select' && (options.isEmpty || options.length > 12)) return null;
    final maxLength = asInt(map['maxLength']);
    return DshGoPromptField(
      name: name,
      kind: kind,
      label: label.trim(),
      placeholder: asString(map['placeholder']),
      required: asBool(map['required']) ?? false,
      defaultValue: map['default'],
      maxLength: maxLength?.clamp(1, 500),
      min: map['min'] is num ? (map['min'] as num).toDouble() : null,
      max: map['max'] is num ? (map['max'] as num).toDouble() : null,
      options: List.unmodifiable(options),
    );
  }

  final String name;
  final String kind;
  final String label;
  final String? placeholder;
  final bool required;
  final Object? defaultValue;
  final int? maxLength;
  final double? min;
  final double? max;
  final List<DshGoOption> options;
}

/// Wire model for a v1.5 `prompt` effect (`{ type: "prompt", action, title, fields[1..3], promptId? }`).
class DshGoPromptEffect {
  const DshGoPromptEffect({
    required this.action,
    required this.title,
    required this.fields,
    this.description,
    this.submitLabel,
    this.promptId,
  });

  static DshGoPromptEffect? fromJson(Object? value) {
    final map = asMap(value);
    if (map == null || asString(map['type']) != 'prompt') return null;
    final action = asString(map['action']);
    final title = asString(map['title']);
    final rawFields = asList(map['fields']);
    if (action == null ||
        !RegExp(r'^[A-Za-z0-9][A-Za-z0-9_.:-]{0,63}$').hasMatch(action) ||
        title == null ||
        title.trim().isEmpty ||
        rawFields == null ||
        rawFields.isEmpty ||
        rawFields.length > 3) {
      return null;
    }
    final fields = <DshGoPromptField>[];
    final seen = <String>{};
    for (final raw in rawFields) {
      final parsed = DshGoPromptField.fromJson(raw);
      if (parsed == null || !seen.add(parsed.name)) return null;
      fields.add(parsed);
    }
    final promptId = asString(map['promptId']);
    if (promptId != null && !RegExp(r'^[A-Za-z0-9_-]{16,64}$').hasMatch(promptId)) return null;
    return DshGoPromptEffect(
      action: action,
      title: title.trim(),
      description: asString(map['description'])?.trim(),
      submitLabel: asString(map['submitLabel'])?.trim(),
      fields: List.unmodifiable(fields),
      promptId: promptId,
    );
  }

  final String action;
  final String title;
  final String? description;
  final String? submitLabel;
  final List<DshGoPromptField> fields;
  final String? promptId;
}

/// Closed set of allowed `op` values for a v1.4 `hostRoot` effect.
const dshGoHostRootOps = {'authorize', 'terminal', 'settings'};

/// A v1.4 `hostRoot` immediate UI-handoff effect (`{ type: "hostRoot", op }`).
///
/// Unknown ops or malformed payloads parse to null so callers drop them safely.
class DshGoHostRootEffect {
  const DshGoHostRootEffect(this.op);

  static const authorize = 'authorize';
  static const terminal = 'terminal';
  static const settings = 'settings';

  static DshGoHostRootEffect? fromJson(Object? value) {
    final map = asMap(value);
    if (map == null || asString(map['type']) != 'hostRoot') return null;
    final op = asString(map['op']);
    if (op == null || !dshGoHostRootOps.contains(op)) return null;
    return DshGoHostRootEffect(op);
  }

  final String op;

  JsonMap toJson() => {'type': 'hostRoot', 'op': op};

  @override
  bool operator ==(Object other) => other is DshGoHostRootEffect && other.op == op;

  @override
  int get hashCode => op.hashCode;

  @override
  String toString() => 'DshGoHostRootEffect($op)';
}

/// Media types a clip may have.
const dshGoAudioTypes = {'audio/mpeg', 'audio/wav', 'audio/ogg', 'audio/mp4', 'audio/aac'};

/// The largest clip (16 MiB).
const dshGoMediaMaxBytes = 16 * 1024 * 1024;

/// Upward capability events (`cap.event`).
const dshGoCapabilityEvents = {
  'audio.ended',
  'audio.stopped',
  'audio.error',
  'voice.speechStart',
  'voice.speechEnd',
  'voice.stopped',
  'voice.error',
  'overlay.closed',
};

final _dshGoId = RegExp(r'^[A-Za-z0-9][A-Za-z0-9_.-]{0,39}$');

/// A contribution or instance id (§1.1 Id).
bool dshGoValidId(String value) => _dshGoId.hasMatch(value);

/// `{id}` of a media or micro declaration, or null.
String? dshGoResourceId(Object? value) {
  final id = asString(asMap(value)?['id']);
  return id != null && dshGoValidId(id) ? id : null;
}

/// A declared caption overlay: its micro [channel] and/or static [text].
class DshGoOverlay {
  const DshGoOverlay(this.id, {this.channel, this.text});

  static DshGoOverlay? fromJson(Object? value) {
    final map = asMap(value);
    final id = dshGoResourceId(value);
    final channel = asString(map?['channel']);
    final text = asString(map?['text']);
    if (id == null || (channel != null && !dshGoValidId(channel))) return null;
    if (text != null && (text.runes.length > 240 || utf8.encode(text).length > 1024)) return null;
    if (channel == null && text == null) return null;
    return DshGoOverlay(id, channel: channel, text: text);
  }

  final String id;
  final String? channel;
  final String? text;

  @override
  bool operator ==(Object other) =>
      other is DshGoOverlay && other.id == id && other.channel == channel && other.text == text;

  @override
  int get hashCode => Object.hash(id, channel, text);
}

/// A clip read from the media route.
class DshGoMedia {
  const DshGoMedia(this.bytes, this.contentType);

  final Uint8List bytes;
  final String contentType;
}

/// A micro value checked: the complete small model `{text?, progress?}`
/// (text ≤ 240 code points, progress 0..1 or null, ≤ 1 KiB), or null.
JsonMap? dshGoMicroData(Object? value) {
  final map = asMap(value);
  if (map == null || map.isEmpty || map.keys.any((k) => k != 'text' && k != 'progress')) return null;
  final text = map['text'];
  if (map.containsKey('text') && (text is! String || text.runes.length > 240)) return null;
  final progress = map['progress'];
  if (progress != null && (progress is! num || !progress.isFinite || progress < 0 || progress > 1)) return null;
  if (utf8.encode(jsonEncode(map)).length > 1024) return null;
  return Map.unmodifiable(map);
}

final _microRev = RegExp(r'^([0-9a-f]{16})\.([1-9][0-9]{0,15})$');

/// One micro subscription: newest value only, at most 10 a second, never a
/// queue. Its revisions are `<epoch>.<seq>`; a lower seq or another epoch on
/// the same subscription is stale.
class _MicroSubscription {
  _MicroSubscription(this.sid, this.pkg, this.id, this.scope, this.controller);

  final String sid;
  final String pkg;
  final String id;
  final DshGoScope scope;
  final StreamController<DshGoEvent> controller;

  /// The socket epoch the `micro.sub` went out on (-1: not sent).
  int sentEpoch = -1;
  String? _epoch;
  int _seq = 0;
  String? _delivered;
  DateTime? _last;
  DshGoData? _pending;
  Timer? _timer;

  void reset() {
    _timer?.cancel();
    _timer = null;
    _pending = null;
    _epoch = null;
    _seq = 0;
    _delivered = null;
    _last = null;
    sentEpoch = -1;
  }

  void accept(DshGoData event) {
    final match = _microRev.firstMatch(event.rev ?? '');
    final seq = match == null ? null : int.tryParse(match.group(2)!);
    if (match == null || seq == null || seq > 9007199254740991) return;
    if ((_epoch != null && _epoch != match.group(1)) || seq <= _seq) return;
    _epoch = match.group(1);
    _seq = seq;
    _pending = event;
    final last = _last;
    final wait = last == null ? Duration.zero : const Duration(milliseconds: 100) - DateTime.now().difference(last);
    if (wait <= Duration.zero) {
      _flush();
    } else {
      _timer ??= Timer(wait, _flush);
    }
  }

  void _flush() {
    _timer = null;
    final event = _pending;
    _pending = null;
    if (event == null || controller.isClosed) return;
    final encoded = jsonEncode(event.data);
    if (encoded == _delivered) return;
    _delivered = encoded;
    _last = DateTime.now();
    controller.add(event);
  }
}

/// What the connection under a [DshGoStream] is doing.
enum DshGoLink { idle, connecting, open, backoff, background, closed }

/// The Host's news: contributions changed (a plugin turned on or off).
class DshGoChanged {
  const DshGoChanged();
}

class _Subscription {
  _Subscription(this.sid, this.pkg, this.id, this.scope, this.controller, {this.data, this.rev});

  final String sid;
  final String pkg;
  final String id;
  final DshGoScope scope;
  final StreamController<DshGoEvent> controller;

  /// The data model as last delivered, and its version.
  Object? data;
  String? rev;

  Map<String, Object?> get message => {
    't': 'sub',
    'sub': sid,
    'pkg': pkg,
    'id': id,
    if (scope.toJson().isNotEmpty) 'scope': scope.toJson(),
    'rev': ?rev,
  };
}

/// One WebSocket to the Host's `/dsh-go/v1/stream` (§4.3), subscriptions
/// multiplexed by `sub`.
///
/// - Connects (`hello`) on the first subscription; closes when the last one
///   is cancelled.
/// - [background]: the socket closes (1000) after [backgroundGrace] (60 s)
///   unless [foreground] comes first. [foreground] reconnects and subscribes
///   again with each subscription's `rev`: the bridge answers `sync` or a
///   whole `data`, which is the catch-up.
/// - A dropped or silent socket (no frame for [silence], 60 s) reconnects
///   with backoff 1, 2, 4, 8, 16, 30 … s while anything is subscribed.
/// - A `patch` on a base the app doesn't hold re-sends `sub` with the app's
///   `rev`, which brings the whole data.
class DshGoStream {
  DshGoStream(
    this._connect, {
    this.locale,
    this.features = const [],
    this.backgroundGrace = const Duration(seconds: 60),
    this.silence = const Duration(seconds: 60),
    Duration Function(int attempt)? backoff,
  }) : _backoff = backoff ?? _defaultBackoff;

  final Future<DshGoSocket> Function() _connect;

  /// Sent in `hello` (BCP 47); the plugin's data speaks it.
  final String? locale;

  /// v1.2 features offered in `hello` (empty: a v1.1 `hello`).
  final List<String> features;

  /// What `welcome` agreed to of [features]; empty without a socket.
  Set<String> negotiatedFeatures = const {};
  final Duration backgroundGrace;
  final Duration silence;
  final Duration Function(int attempt) _backoff;

  static Duration _defaultBackoff(int attempt) => Duration(seconds: attempt >= 5 ? 30 : 1 << attempt);

  final _subs = <String, _Subscription>{};
  final _microSubs = <String, _MicroSubscription>{};
  final _changes = StreamController<DshGoChanged>.broadcast();
  final _links = StreamController<DshGoLink>.broadcast();
  DshGoSocket? _socket;
  StreamSubscription<Object?>? _socketSub;
  Timer? _graceTimer;
  Timer? _retryTimer;
  Timer? _silenceTimer;
  Timer? _probeTimer;
  int _attempt = 0;
  int _nextSid = 0;
  int _epoch = 0;
  bool _inBackground = false;
  bool _closed = false;
  bool _welcomed = false;
  DshGoLink _link = DshGoLink.idle;

  /// The bridge's version from `welcome`.
  String? bridge;

  /// This connection's id from `welcome` (bridge ≥ 0.3.0): what an invoke
  /// names to get a deferred result back. Null before `welcome`, after a
  /// drop, and on older bridges.
  String? conn;

  /// Taps waiting on the socket (deferred results, or a connection for an
  /// invoke): the socket stays while there are any.
  int _holds = 0;
  final _welcome = <Completer<String?>>[];
  final _pendings = <String, Completer<DshGoOutcome>>{};

  /// Results that came before their invoke's answer (kept 5 s, §4.7 乱序).
  final _early = <String, (DshGoOutcome, DateTime)>{};

  DshGoLink get link => _link;
  Stream<DshGoLink> get links => _links.stream;

  /// Contributions changed on the Host (`changed`).
  Stream<DshGoChanged> get changes => _changes.stream;

  int get subscriptionCount => _subs.length;

  /// Data of one panel or strip (`{pkg, id, scope}`). [rev] and [data] are
  /// what the app already holds (from a view read): the bridge answers
  /// `sync` when they are current. Cancelling unsubscribes.
  Stream<DshGoEvent> subscribe({
    required String pkg,
    required String id,
    DshGoScope scope = DshGoScope.none,
    String? rev,
    Object? data,
  }) {
    if (_closed) return const Stream.empty();
    final sid = 's${++_nextSid}';
    late final StreamController<DshGoEvent> controller;
    controller = StreamController<DshGoEvent>(
      onListen: () {
        final sub = _Subscription(sid, pkg, id, scope, controller, data: data, rev: rev);
        _subs[sid] = sub;
        if (_link == DshGoLink.open) {
          _send(sub.message);
        } else {
          _ensureConnected();
        }
      },
      onCancel: () {
        if (_subs.remove(sid) == null) return;
        if (_link == DshGoLink.open) _send({'t': 'unsub', 'sub': sid});
        if (_subs.isEmpty && _holds == 0) _disconnect(DshGoLink.idle);
      },
    );
    return controller.stream;
  }

  /// v1.2: one micro channel (`{pkg, id, scope}`), a stream of [DshGoData]
  /// with the small model, ending with [DshGoEnded]. Independent of
  /// [subscribe]: it never touches a panel's data. Holds the socket while
  /// listened to; at most 8 per connection and 2 per plugin.
  Stream<DshGoEvent> subscribeMicro({required String pkg, required String id, DshGoScope scope = DshGoScope.none}) {
    if (_closed || !features.contains('micro') || !dshGoValidId(id)) {
      return Stream.value(const DshGoEnded('unsupported'));
    }
    final sid = 'm${++_nextSid}';
    late final StreamController<DshGoEvent> controller;
    controller = StreamController<DshGoEvent>(
      onListen: () {
        if (_microSubs.length >= 8 || _microSubs.values.where((s) => s.pkg == pkg).length >= 2) {
          controller.add(const DshGoEnded('limit'));
          unawaited(controller.close());
          return;
        }
        final sub = _MicroSubscription(sid, pkg, id, scope, controller);
        _microSubs[sid] = sub;
        unawaited(
          hold().then((_) {
            if (_microSubs[sid] == sub) _sendMicro(sub);
          }),
        );
      },
      onCancel: () {
        final sub = _microSubs.remove(sid);
        if (sub == null) return;
        sub.reset();
        if (_link == DshGoLink.open) _send({'t': 'micro.unsub', 'sub': sid});
        release();
      },
    );
    return controller.stream;
  }

  void _sendMicro(_MicroSubscription sub) {
    if (conn == null || sub.sentEpoch == _epoch) return;
    if (!negotiatedFeatures.contains('micro')) {
      _endMicro(sub, const DshGoEnded('unsupported'));
      return;
    }
    sub.sentEpoch = _epoch;
    _send({
      't': 'micro.sub',
      'sub': sub.sid,
      'pkg': sub.pkg,
      'id': sub.id,
      if (sub.scope.toJson().isNotEmpty) 'scope': sub.scope.toJson(),
    });
  }

  void _endMicro(_MicroSubscription sub, DshGoEnded event) {
    if (_microSubs.remove(sub.sid) == null) return;
    sub.reset();
    if (!sub.controller.isClosed) sub.controller.add(event);
    unawaited(sub.controller.close());
    release();
  }

  void _onMicro(JsonMap map, int bytes) {
    if (bytes > 4096 || !negotiatedFeatures.contains('micro')) return;
    final sub = _microSubs[asString(map['sub'])];
    if (sub == null || sub.sentEpoch != _epoch) return;
    if (map['t'] == 'micro.end') {
      _endMicro(sub, DshGoEnded(asString(map['reason']) ?? 'error'));
      return;
    }
    final data = dshGoMicroData(map['data']);
    final rev = asString(map['rev']);
    if (data == null || rev == null) return;
    sub.accept(DshGoData(data, rev, bytes: bytes));
  }

  /// v1.2: tells the plugin what happened to a capability lease (`cap.event`).
  /// False when there is no socket or the event is not one this connection
  /// negotiated; nothing is queued for a later socket.
  bool capabilityEvent(String lease, int seq, String event, {String? reason}) {
    if (_link != DshGoLink.open ||
        conn == null ||
        lease.isEmpty ||
        lease.length > 256 ||
        seq < 1 ||
        !dshGoCapabilityEvents.contains(event) ||
        !negotiatedFeatures.contains(event.split('.').first)) {
      return false;
    }
    final short = reason == null ? null : String.fromCharCodes(reason.runes.take(120));
    _send({'t': 'cap.event', 'lease': lease, 'seq': seq, 'event': event, 'reason': ?short});
    return true;
  }

  /// v1.5: sends one read-only app lifecycle event (`session.opened`,
  /// `app.foreground`) over the open stream when `hooks` was negotiated.
  bool lifecycleEvent(String event, {DshGoScope scope = DshGoScope.none}) {
    if (_link != DshGoLink.open ||
        conn == null ||
        !dshGoLifecycleEvents.contains(event) ||
        !negotiatedFeatures.contains('hooks')) {
      return false;
    }
    final scopeJson = scope.toJson();
    _send({'t': 'lifecycle.event', 'event': event, if (scopeJson.isNotEmpty) 'scope': scopeJson});
    return true;
  }

  /// Holds the socket open and returns its connection id once `welcome`
  /// says it (null: no connection within [timeout], or an older bridge).
  /// Every call needs a [release].
  Future<String?> hold({Duration timeout = const Duration(seconds: 2)}) {
    if (_closed) return Future.value();
    _holds++;
    if (_link == DshGoLink.open && conn != null) return Future.value(conn);
    final waiter = Completer<String?>();
    _welcome.add(waiter);
    _ensureConnected();
    return waiter.future.timeout(
      timeout,
      onTimeout: () {
        _welcome.remove(waiter);
        return null;
      },
    );
  }

  /// Lets go of a [hold].
  void release() {
    if (_holds == 0) return;
    _holds--;
    if (_holds == 0 && _subs.isEmpty && !_closed) _disconnect(DshGoLink.idle);
  }

  /// Waits for deferred result [id] (from an invoke's `pending`): `done`,
  /// `void`, `disconnected` when the socket drops (the bridge voids it too,
  /// and never re-sends), or `timeout` after [timeout].
  Future<DshGoOutcome> outcome(String id, {required Duration timeout}) {
    final early = _early.remove(id);
    if (early != null) return Future.value(early.$1);
    final completer = _pendings[id] ??= Completer<DshGoOutcome>();
    return completer.future.timeout(
      timeout,
      onTimeout: () {
        _pendings.remove(id);
        return const DshGoVoid('timeout');
      },
    );
  }

  /// Asks the bridge to drop deferred result [id] (`void cancelled` follows).
  void cancel(String id) {
    if (_link == DshGoLink.open) _send({'t': 'cancel', 'pending': id});
  }

  void _settle(String id, DshGoOutcome outcome) {
    final waiter = _pendings.remove(id);
    if (waiter != null) {
      if (!waiter.isCompleted) waiter.complete(outcome);
      return;
    }
    final now = DateTime.now();
    _early.removeWhere((_, v) => now.difference(v.$2) > const Duration(seconds: 5));
    _early[id] = (outcome, now);
  }

  /// The socket went: every result it was to bring is void.
  void _voidAll() {
    conn = null;
    _welcomed = false;
    negotiatedFeatures = const {};
    for (final sub in _microSubs.values) {
      sub.reset();
    }
    final waiting = [..._pendings.values];
    _pendings.clear();
    _early.clear();
    for (final w in waiting) {
      if (!w.isCompleted) w.complete(const DshGoVoid('disconnected'));
    }
  }

  /// The app went to the background: drop the socket after [backgroundGrace].
  void background() {
    if (_closed || _inBackground) return;
    _inBackground = true;
    _backgroundAt = DateTime.now();
    _scheduleBackgroundClose();
  }

  DateTime? _backgroundAt;
  DateTime? _systemSelectionUntil;

  /// The system chooser covers the app. Keep only this connection alive for
  /// its bounded selection, without resetting ordinary background lifetimes.
  /// The caller must release it in finally; the five-minute ceiling also works
  /// if the chooser or caller never returns.
  void Function() holdSystemSelection({Duration timeout = const Duration(minutes: 5)}) {
    final bounded = timeout > const Duration(minutes: 5) ? const Duration(minutes: 5) : timeout;
    final deadline = DateTime.now().add(bounded);
    if (_systemSelectionUntil != null || _closed) return () {};
    _systemSelectionUntil = deadline;
    if (_inBackground) _scheduleBackgroundClose();
    return () {
      if (_systemSelectionUntil != deadline) return;
      _systemSelectionUntil = null;
      if (_inBackground) _scheduleBackgroundClose();
    };
  }

  void _scheduleBackgroundClose() {
    _graceTimer?.cancel();
    if (_closed || !_inBackground || _backgroundAt == null) return;
    var deadline = _backgroundAt!.add(backgroundGrace);
    if (_systemSelectionUntil case final until? when until.isAfter(deadline)) deadline = until;
    final remaining = deadline.difference(DateTime.now());
    _graceTimer = Timer(remaining.isNegative ? Duration.zero : remaining, () {
      _graceTimer = null;
      if (_inBackground) _disconnect(DshGoLink.background);
    });
  }

  /// Back in the foreground: reconnect (and so catch up) if the socket went.
  void foreground() {
    if (_closed) return;
    _inBackground = false;
    _backgroundAt = null;
    _graceTimer?.cancel();
    _graceTimer = null;
    if (_subs.isEmpty && _holds == 0) {
      if (_link == DshGoLink.background) _setLink(DshGoLink.idle);
    } else if (_link != DshGoLink.open && _link != DshGoLink.connecting) {
      _retryTimer?.cancel();
      _attempt = 0;
      _setLink(DshGoLink.idle);
      _ensureConnected();
    }
  }

  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    _graceTimer?.cancel();
    _retryTimer?.cancel();
    for (final sub in _microSubs.values.toList()) {
      sub.reset();
      unawaited(sub.controller.close());
    }
    _microSubs.clear();
    final subs = [..._subs.values];
    _subs.clear();
    _disconnect(DshGoLink.closed);
    for (final w in _welcome) {
      if (!w.isCompleted) w.complete(null);
    }
    _welcome.clear();
    for (final sub in subs) {
      await sub.controller.close();
    }
    await _changes.close();
    await _links.close();
  }

  void _setLink(DshGoLink link) {
    if (_link == link) return;
    _link = link;
    if (!_links.isClosed) _links.add(link);
  }

  void _ensureConnected() {
    if (_closed || _inBackground && _graceTimer == null) return;
    if (_link == DshGoLink.open || _link == DshGoLink.connecting) return;
    _retryTimer?.cancel();
    _retryTimer = null;
    _setLink(DshGoLink.connecting);
    final epoch = ++_epoch;
    _connect().then(
      (socket) {
        if (epoch != _epoch || _closed || _subs.isEmpty && _holds == 0) {
          unawaited(socket.close(1000));
          if (epoch == _epoch && !_closed) _setLink(DshGoLink.idle);
          return;
        }
        _socket = socket;
        _attempt = 0;
        _setLink(DshGoLink.open);
        _socketSub = socket.messages.listen(
          (raw) => _onMessage(raw, epoch),
          onDone: () => _onDropped(epoch),
          onError: (Object _) => _onDropped(epoch),
          cancelOnError: true,
        );
        _send({
          't': 'hello',
          'v': [dshGoProtocol],
          'locale': ?locale,
          if (features.isNotEmpty) 'features': features,
        });
        for (final sub in _subs.values) {
          _send(sub.message);
        }
        _armSilence(epoch);
      },
      onError: (Object _) {
        if (epoch == _epoch) _scheduleRetry();
      },
    );
  }

  void _armSilence(int epoch) {
    _silenceTimer?.cancel();
    _probeTimer?.cancel();
    // dart:io consumes control ping/pong internally. Ask for a text reply
    // without moving the existing deadline or prolonging an unused socket.
    _probeTimer = Timer(silence ~/ 2, () {
      if (epoch != _epoch || _link != DshGoLink.open || !_welcomed || _subs.isEmpty && _holds == 0) return;
      _send({'t': 'ping'});
    });
    _silenceTimer = Timer(silence, () {
      if (epoch != _epoch || _link != DshGoLink.open) return;
      // No text (including a probe reply) arrived within the original window.
      _disconnect(DshGoLink.idle);
      _scheduleRetry();
    });
  }

  void _onDropped(int epoch) {
    if (epoch != _epoch) return;
    _voidAll();
    _silenceTimer?.cancel();
    _probeTimer?.cancel();
    _socketSub = null;
    _socket = null;
    _scheduleRetry();
  }

  void _scheduleRetry() {
    if (_closed) return;
    if (_subs.isEmpty && _holds == 0) {
      _setLink(DshGoLink.idle);
      return;
    }
    if (_inBackground && _graceTimer == null) {
      _setLink(DshGoLink.background);
      return;
    }
    _setLink(DshGoLink.backoff);
    final delay = _backoff(_attempt++);
    _retryTimer?.cancel();
    _retryTimer = Timer(delay, () {
      _retryTimer = null;
      if (_link == DshGoLink.backoff) {
        _setLink(DshGoLink.idle);
        _ensureConnected();
      }
    });
  }

  void _disconnect(DshGoLink to) {
    _epoch++;
    _voidAll();
    _retryTimer?.cancel();
    _retryTimer = null;
    _silenceTimer?.cancel();
    _silenceTimer = null;
    _probeTimer?.cancel();
    _probeTimer = null;
    unawaited(_socketSub?.cancel());
    _socketSub = null;
    final socket = _socket;
    _socket = null;
    if (socket != null) unawaited(socket.close(1000));
    _setLink(to);
  }

  void _send(Map<String, Object?> message) {
    try {
      _socket?.send(jsonEncode(message));
    } catch (_) {
      // The drop arrives as onDone.
    }
  }

  void _emit(_Subscription sub, DshGoEvent event) {
    if (!sub.controller.isClosed) sub.controller.add(event);
  }

  void _onMessage(Object? raw, int epoch) {
    if (raw is! String || epoch != _epoch) return;
    _armSilence(epoch);
    final map = asMap(tryDecodeJson(raw));
    if (map == null) return;
    final type = asString(map['t']);
    switch (type) {
      case 'welcome':
        _welcomed = map['v'] == dshGoProtocol;
        bridge = asString(map['bridge']);
        conn = asString(map['conn']);
        negotiatedFeatures = asStringList(map['features']).where(features.contains).toSet();
        for (final sub in _microSubs.values.toList()) {
          _sendMicro(sub);
        }
        final waiting = [..._welcome];
        _welcome.clear();
        for (final w in waiting) {
          if (!w.isCompleted) w.complete(conn);
        }
        return;
      case 'done':
        if (asString(map['pending']) case final id?) {
          _settle(
            id,
            DshGoDone(
              _effects(map['effects']),
              issues: [for (final item in asListOrEmpty(map['issues'])) ?DshGoIssue.fromJson(item)],
            ),
          );
        }
        return;
      case 'void':
        if (asString(map['pending']) case final id?) _settle(id, DshGoVoid(asString(map['reason']) ?? 'error'));
        return;
      case 'changed':
        if (!_changes.isClosed) _changes.add(const DshGoChanged());
        return;
      case 'ping':
        _send({'t': 'pong', 'at': ?map['at']});
        return;
      case 'micro.data' || 'micro.end':
        _onMicro(map, utf8.encode(raw).length);
        return;
      case 'data' || 'patch' || 'sync' || 'stale' || 'end':
        break;
      default:
        // pong, error and anything newer.
        return;
    }
    final sub = _subs[asString(map['sub'])];
    if (sub == null) return;
    switch (type) {
      case 'data':
        sub
          ..data = map['data']
          ..rev = asString(map['rev']);
        _emit(sub, DshGoData(sub.data, sub.rev, bytes: utf8.encode(raw).length));
      case 'patch':
        final base = asString(map['base']);
        if (base == null || base != sub.rev) {
          // Not the version this patch builds on: ask for the whole data.
          _send(sub.message);
          return;
        }
        sub
          ..data = mergePatch(sub.data, map['merge'])
          ..rev = asString(map['rev']);
        _emit(sub, DshGoData(sub.data, sub.rev, bytes: utf8.encode(raw).length));
      case 'stale':
        _emit(sub, const DshGoStale());
      case 'end':
        _subs.remove(sub.sid);
        _emit(sub, DshGoEnded(asString(map['reason']) ?? 'error', code: asString(map['code'])));
        unawaited(sub.controller.close());
        if (_subs.isEmpty && _holds == 0) _disconnect(DshGoLink.idle);
      default:
        // sync: already current, nothing to deliver.
        break;
    }
  }
}

/// RFC 7386 JSON Merge Patch: objects merge key by key, `null` deletes a
/// key, anything else (arrays included) replaces.
Object? mergePatch(Object? target, Object? patch) {
  final p = asMap(patch);
  if (p == null) return patch;
  final out = <String, Object?>{...?asMap(target)};
  for (final MapEntry(:key, :value) in p.entries) {
    if (value == null) {
      out.remove(key);
    } else {
      out[key] = mergePatch(out[key], value);
    }
  }
  return out;
}
