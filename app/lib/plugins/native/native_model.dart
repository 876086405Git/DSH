// What the native UI shows of each plugin's native contributions
// (docs/design/native-plugins-protocol.md §1, §4.1), after the app's own
// guards. Pure: the bridge's answer in, the app's view out. The bridge already
// validated and trimmed; the app keeps a second line of limits, drops entries
// that aren't ready, and turns issue codes into its own words.

import 'package:dsh_client/dsh_client.dart';
import 'package:flutter/foundation.dart' show immutable, listEquals, setEquals;
import 'package:flutter/widgets.dart' show IconData;

import '../../l10n/l10n.dart';
import 'native_icons.dart';

/// Places a native plugin can contribute to.
enum NativeSurface {
  composerActions(DshGoSurfaces.composerActions, DshGoSurfaces.composerActions),
  messageActions(DshGoSurfaces.messageActions, DshGoSurfaces.messageActions),
  composerStrip(DshGoSurfaces.composerStrip, DshGoSurfaces.composerStrip),
  panel(DshGoSurfaces.panels, DshGoSurfaces.panel),
  composerTools(DshGoSurfaces.composerTools, DshGoSurfaces.composerTools),
  sessionActions(DshGoSurfaces.sessionActions, DshGoSurfaces.sessionActions),
  turnNote(DshGoSurfaces.turnNote, DshGoSurfaces.turnNote),
  settingsItems(DshGoSurfaces.settingsItems, DshGoSurfaces.settingsItems),
  chatHeaderActions(DshGoSurfaces.chatHeaderActions, DshGoSurfaces.chatHeaderActions),
  emptyStateStarters(DshGoSurfaces.emptyStateStarters, DshGoSurfaces.emptyStateStarters),
  quickPanelEntries(DshGoSurfaces.quickPanelEntries, DshGoSurfaces.quickPanelEntries),
  drawerShortcuts(DshGoSurfaces.drawerShortcuts, DshGoSurfaces.drawerShortcuts),
  drawerSessionBadge(DshGoSurfaces.drawerSessionBadge, DshGoSurfaces.drawerSessionBadge),
  overviewCards(DshGoSurfaces.overviewCards, DshGoSurfaces.overviewCards),
  filesActions(DshGoSurfaces.filesActions, DshGoSurfaces.filesActions),
  diffActions(DshGoSurfaces.diffActions, DshGoSurfaces.diffActions),
  artifactsActions(DshGoSurfaces.artifactsActions, DshGoSurfaces.artifactsActions),
  terminalToolbar(DshGoSurfaces.terminalToolbar, DshGoSurfaces.terminalToolbar),
  composerCommands(DshGoSurfaces.composerCommands, DshGoSurfaces.composerCommands),
  composerMentions(DshGoSurfaces.composerMentions, DshGoSurfaces.composerMentions),
  messageFences(DshGoSurfaces.messageFences, DshGoSurfaces.messageFences),
  composerDocks(DshGoSurfaces.composerDocks, DshGoSurfaces.composerDocks),
  themes(DshGoSurfaces.themes, DshGoSurfaces.themes),
  canvases(DshGoSurfaces.canvases, DshGoSurfaces.canvas);

  const NativeSurface(this.wire, this.invoke);

  /// The `contributes` key (`panels` for panels).
  final String wire;

  /// The invoke `surface` (`panel` for a tap inside a panel, `canvas` inside a canvas).
  final String invoke;

  /// Whether this high-visibility surface supports user pinning with a global cap.
  bool get pinnable => this == composerDocks || this == chatHeaderActions || this == drawerShortcuts;

  /// Maximum pinned plugins for [pinnable] surfaces (0 otherwise).
  int get maxPins => switch (this) {
    composerDocks => NativeLimits.docksPinnedMax,
    chatHeaderActions => NativeLimits.headerPinnedMax,
    drawerShortcuts => NativeLimits.drawerShortcutsTotal,
    _ => 0,
  };

  String get label => switch (this) {
    composerActions => appL10n.plugslotsSurfaceComposerActions,
    messageActions => appL10n.plugslotsSurfaceMessageActions,
    composerStrip => appL10n.plugslotsSurfaceComposerStrip,
    panel => appL10n.plugslotsSurfacePanel,
    composerTools => appL10n.plugslotsSurfaceComposerTools,
    sessionActions => appL10n.plugslotsSurfaceSessionActions,
    turnNote => appL10n.plugslotsSurfaceTurnNote,
    settingsItems => appL10n.plugslotsSurfaceSettingsItems,
    chatHeaderActions => appL10n.plugslotsSurfaceChatHeaderActions,
    emptyStateStarters => appL10n.plugslotsSurfaceEmptyStateStarters,
    quickPanelEntries => appL10n.plugslotsSurfaceQuickPanelEntries,
    drawerShortcuts => appL10n.plugslotsSurfaceDrawerShortcuts,
    drawerSessionBadge => appL10n.plugslotsSurfaceDrawerSessionBadge,
    overviewCards => appL10n.plugslotsSurfaceOverviewCards,
    filesActions => appL10n.plugslotsSurfaceFilesActions,
    diffActions => appL10n.plugslotsSurfaceDiffActions,
    artifactsActions => appL10n.plugslotsSurfaceArtifactsActions,
    terminalToolbar => appL10n.plugslotsSurfaceTerminalToolbar,
    composerCommands => appL10n.plugslotsSurfaceComposerCommands,
    composerMentions => appL10n.plugslotsSurfaceComposerMentions,
    messageFences => appL10n.plugslotsSurfaceMessageFences,
    composerDocks => appL10n.plugslotsSurfaceComposerDocks,
    themes => appL10n.plugslotsSurfaceThemes,
    canvases => appL10n.plugslotsSurfaceCanvases,
  };

  static NativeSurface? byWire(String wire) => values.where((s) => s.wire == wire).firstOrNull;
}

/// One plugin's badge on a drawer session row (`drawer.sessionBadge`).
typedef NativeSessionBadgeEntry = ({String text, String? icon, String? tone});

/// One plugin's word on a turn (`turn.note`), in the tone it asked for.
typedef NativeTurnNote = ({String text, String? tone});

/// The notes on one turn. Compares by content, so a push that changes nothing here redraws nothing.
@immutable
class NativeTurnNotes {
  const NativeTurnNotes(this.notes);

  final List<NativeTurnNote> notes;

  String get text => notes.map((note) => note.text).join(' · ');

  @override
  bool operator ==(Object other) => other is NativeTurnNotes && listEquals(other.notes, notes);

  @override
  int get hashCode => Object.hashAll(notes);
}

/// The app's limits (protocol §7; the bridge enforces them first).
abstract final class NativeLimits {
  /// Composer buttons and message-menu items, per plugin.
  static const actionsPerPlugin = 2;

  /// Capsules above the composer, ui.json's included.
  static const capsulesTotal = 8;

  /// A capsule's label.
  static const capsuleLabelMax = 10;

  /// A message-menu item's label.
  static const menuLabelMax = 12;

  /// A panel's title.
  static const panelTitleMax = 16;

  /// A ＋ panel tool's name, under its tile.
  static const toolLabelMax = 8;

  /// ＋ panel tools on the panel, every plugin's.
  static const toolsTotal = 8;

  /// Plugins whose note follows one turn's footnote.
  static const turnNotesShown = 2;

  /// Note plugins one conversation follows. The stream allows 32 subscriptions a connection, and
  /// panels and strips must still get theirs however many note plugins are installed.
  static const turnNoteFeeds = 8;

  /// Panels per plugin.
  static const panelsPerPlugin = 4;

  /// The status line's text.
  static const stripTextMax = 24;

  /// A toast.
  static const toastMax = 40;

  /// Effects run only this soon after the tap.
  static const tapWindow = Duration(seconds: 3);

  /// NA v1.5 surface budgets (second line of limits on the app side).
  static const settingsPerPlugin = 4;
  static const settingsLabelMax = 16;
  static const settingsSubtitleMax = 40;
  static const headerActionsPerPlugin = 1;
  static const headerLabelMax = 8;
  static const headerPinnedMax = 2;
  static const startersPerPlugin = 2;
  static const starterTitleMax = 20;
  static const starterSubtitleMax = 40;
  static const startersTotal = 6;
  static const quickEntriesPerPlugin = 2;
  static const quickEntriesTotal = 8;
  static const drawerShortcutsPerPlugin = 1;
  static const drawerShortcutsTotal = 3;
  static const sessionBadgeTextMax = 8;
  static const sessionBadgeFeeds = 8;
  static const overviewCardsPerPlugin = 1;
  static const overviewCardsTotal = 3;
  static const terminalToolbarPerPlugin = 2;
  static const terminalToolbarTotal = 6;
  static const terminalLabelMax = 8;
  static const commandsPerPlugin = 4;
  static const mentionsPerPlugin = 2;
  static const fencesPerPlugin = 2;
  static const fencesAutoExpanded = 4;
  static const docksPerPlugin = 1;
  static const docksPinnedMax = 2;
  static const themesPerPlugin = 2;
  static const canvasesPerPlugin = 2;
  static const attachMaxFiles = 4;
  static const attachMaxBytes = dshGoAttachmentMaxBytes;
}

/// Something wrong with a plugin's native part, where it is.
@immutable
class NativeIssue {
  const NativeIssue(this.pointer, this.message, {this.code = '', this.error = false, this.at});

  /// From the bridge: [DshGoIssue.path], its code put in the app's words.
  factory NativeIssue.fromBridge(DshGoIssue issue, {DateTime? at}) => NativeIssue(
    issue.path,
    nativeIssueText(issue.code, count: issue.count),
    code: issue.code,
    error: issue.isError,
    at: at,
  );

  /// JSON Pointer (`/dshGo/contributes/composer.actions/2/label`,
  /// `/runtime/translate`).
  final String pointer;

  /// In the app's language.
  final String message;

  /// The protocol's code (`too-long`); empty for the app's own findings.
  final String code;

  /// The entry or field was dropped (else kept, maybe cut).
  final bool error;

  /// When it happened (runtime problems: taps, data, effects).
  final DateTime? at;

  @override
  bool operator ==(Object other) =>
      other is NativeIssue && other.pointer == pointer && other.message == message && other.code == code;

  @override
  int get hashCode => Object.hash(pointer, message, code);

  @override
  String toString() => pointer.isEmpty ? message : '$pointer：$message';
}

/// The app's words for a protocol issue or error [code] (§3.2, §3.3).
String nativeIssueText(String code, {int? count}) {
  final l10n = appL10n;
  return switch (code) {
    'invalid-manifest' => l10n.plugslotsCodeInvalidManifest,
    'unsupported-version' || 'needs-app' => l10n.plugslotsIssueNewerProtocol,
    'missing-field' => l10n.plugslotsIssueMissing,
    'invalid-field' || 'bad-request' => l10n.plugslotsCodeInvalidField,
    'duplicate-id' => l10n.plugslotsIssueDuplicate,
    'unknown-field' => l10n.plugslotsCodeUnknownField,
    'unknown-surface' => l10n.plugslotsCodeUnknownSurface,
    'too-many' => l10n.plugslotsCodeTooMany,
    'too-long' || 'too-large' => l10n.plugslotsCodeTooLong,
    'no-handler' => l10n.plugslotsCodeNoHandler,
    'undeclared' => l10n.plugslotsCodeUndeclared,
    'view-file' => l10n.plugslotsCodeViewFile,
    'bad-effect' => l10n.plugslotsCodeBadEffect,
    'unknown-effect' => l10n.plugslotsCodeUnknownEffect,
    'violation' => l10n.plugslotsCodeViolation(count ?? 1),
    'degraded' || 'not-native' => l10n.plugslotsCodeDegraded,
    'timeout' => l10n.plugslotsCodeTimeout,
    'rate-limited' => l10n.plugslotsCodeRateLimited,
    'not-found' => l10n.plugslotsCodeNotFound,
    'plugin-error' || 'error' => l10n.plugslotsCodePluginError,
    'invalid-view' => l10n.plugslotsCodeInvalidView,
    'limit' => l10n.plugslotsCodeLimit,
    'too-many-pending' => l10n.plugslotsCodeTooManyPending,
    'no-stream' || 'disconnected' => l10n.plugslotsCodeNoStream,
    _ => l10n.plugslotsCodeOther,
  };
}

/// A button (a capsule above the composer, an item in a message menu, or a v1.5 action).
@immutable
class NativeAction {
  const NativeAction({
    required this.package,
    required this.surface,
    required this.id,
    required this.label,
    this.icon,
    this.subtitle,
    this.panel,
    this.effects = const [],
    this.extensions = const [],
    this.backends = dshGoDefaultBackends,
  });

  final String package;
  final NativeSurface surface;
  final String id;
  final String label;

  /// Null: no icon (a capsule) or the generic plugin glyph (a menu item).
  final IconData? icon;
  final String? subtitle;

  /// Optional panel opened directly on tap.
  final String? panel;

  /// Static effects: the app runs them on a tap and never invokes.
  final List<Map<String, Object?>> effects;

  /// Optional file extension filter (`.md`, `.json`, …).
  final List<String> extensions;

  /// Backends on which this action appears (`['dsh']` by default).
  final List<String> backends;

  bool supportsBackend(String backend) => dshGoMatchesBackend(backends, backend);

  bool matchesExtension(String path) {
    if (extensions.isEmpty) return true;
    final lower = path.toLowerCase();
    return extensions.any((ext) => lower.endsWith(ext.toLowerCase()));
  }

  @override
  bool operator ==(Object other) =>
      other is NativeAction &&
      other.package == package &&
      other.surface == surface &&
      other.id == id &&
      other.label == label &&
      other.icon == icon &&
      other.subtitle == subtitle &&
      other.panel == panel &&
      listEquals(other.extensions, extensions) &&
      listEquals(other.backends, backends) &&
      listEquals(other.effects.map((e) => '$e').toList(), effects.map((e) => '$e').toList());

  @override
  int get hashCode =>
      Object.hash(package, surface, id, label, icon, subtitle, panel, Object.hashAll(backends), Object.hashAll(extensions));
}

/// A status line a plugin keeps above the composer.
@immutable
class NativeStrip {
  const NativeStrip({
    required this.package,
    required this.id,
    this.icon,
    this.text,
    this.panel,
    this.tappable = false,
    this.live = false,
    this.backends = dshGoDefaultBackends,
  });

  final String package;
  final String id;

  /// IconName; the plugin's data may name another.
  final String? icon;

  /// Shown until the plugin pushes data.
  final String? text;

  /// The plugin's panel a tap opens.
  final String? panel;

  /// A tap does something: opens [panel], else goes to the plugin.
  final bool tappable;

  /// The plugin pushes data: subscribe.
  final bool live;
  final List<String> backends;

  bool supportsBackend(String backend) => dshGoMatchesBackend(backends, backend);

  @override
  bool operator ==(Object other) =>
      other is NativeStrip &&
      other.package == package &&
      other.id == id &&
      other.icon == icon &&
      other.text == text &&
      other.panel == panel &&
      other.tappable == tappable &&
      other.live == live &&
      listEquals(other.backends, backends);

  @override
  int get hashCode => Object.hash(package, id, icon, text, panel, tappable, live, Object.hashAll(backends));
}

/// A native panel and where it may appear.
@immutable
class NativePanel {
  const NativePanel({
    required this.package,
    required this.id,
    required this.title,
    this.icon,
    this.placement = const {},
    this.live = false,
    this.micro,
    this.sheet = false,
    this.backends = dshGoDefaultBackends,
  });

  final String package;
  final String id;
  final String title;

  /// Opens as a sheet instead of a pushed page.
  final bool sheet;

  /// IconName.
  final String? icon;

  /// [DshGoPanel.sessionTab], [DshGoPanel.features].
  final Set<String> placement;

  /// The plugin pushes data after the view.
  final bool live;

  /// v1.2: the plugin's micro channel drawn as one caption line under the view.
  final String? micro;
  final List<String> backends;

  bool supportsBackend(String backend) => dshGoMatchesBackend(backends, backend);

  @override
  bool operator ==(Object other) =>
      other is NativePanel &&
      other.package == package &&
      other.id == id &&
      other.title == title &&
      other.icon == icon &&
      other.live == live &&
      other.micro == micro &&
      other.sheet == sheet &&
      listEquals(other.backends, backends) &&
      setEquals(other.placement, placement);

  @override
  int get hashCode =>
      Object.hash(package, id, title, icon, live, micro, sheet, Object.hashAll(backends), Object.hashAllUnordered(placement));
}

/// One per-turn footnote feed declared on `turn.note` with backend filter.
@immutable
class NativeTurnNoteFeed {
  const NativeTurnNoteFeed({
    required this.package,
    required this.id,
    this.backends = dshGoDefaultBackends,
  });

  final String package;
  final String id;
  final List<String> backends;

  bool supportsBackend(String backend) => dshGoMatchesBackend(backends, backend);

  @override
  bool operator ==(Object other) =>
      other is NativeTurnNoteFeed &&
      other.package == package &&
      other.id == id &&
      listEquals(other.backends, backends);

  @override
  int get hashCode => Object.hash(package, id, Object.hashAll(backends));
}

/// One settings row contributed by a plugin (`settings.items`).
@immutable
class NativeSettingsItem {
  const NativeSettingsItem({
    required this.package,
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
    this.backends = dshGoDefaultBackends,
  });

  final String package;
  final String id;
  final String group;
  final String kind;
  final String label;
  final String? subtitle;
  final IconData? icon;
  final List<DshGoOption> options;
  final String? panel;
  final List<Map<String, Object?>> effects;
  final Object? defaultValue;
  final bool live;
  final List<String> backends;

  bool supportsBackend(String backend) => dshGoMatchesBackend(backends, backend);

  @override
  bool operator ==(Object other) =>
      other is NativeSettingsItem &&
      other.package == package &&
      other.id == id &&
      other.group == group &&
      other.kind == kind &&
      other.label == label &&
      other.subtitle == subtitle &&
      other.icon == icon &&
      other.panel == panel &&
      other.defaultValue == defaultValue &&
      other.live == live &&
      listEquals(other.options, options) &&
      listEquals(other.backends, backends);

  @override
  int get hashCode => Object.hash(
    package,
    id,
    group,
    kind,
    label,
    subtitle,
    icon,
    panel,
    defaultValue,
    live,
    Object.hashAll(options),
    Object.hashAll(backends),
  );
}

/// One starter suggestion on the empty chat screen (`emptyState.starters`).
@immutable
class NativeStarter {
  const NativeStarter({
    required this.package,
    required this.id,
    required this.title,
    this.subtitle,
    this.icon,
    this.panel,
    this.effects = const [],
    this.backends = dshGoDefaultBackends,
  });

  final String package;
  final String id;
  final String title;
  final String? subtitle;
  final IconData? icon;
  final String? panel;
  final List<Map<String, Object?>> effects;
  final List<String> backends;

  bool supportsBackend(String backend) => dshGoMatchesBackend(backends, backend);

  @override
  bool operator ==(Object other) =>
      other is NativeStarter &&
      other.package == package &&
      other.id == id &&
      other.title == title &&
      other.subtitle == subtitle &&
      other.icon == icon &&
      other.panel == panel &&
      listEquals(other.backends, backends);

  @override
  int get hashCode => Object.hash(package, id, title, subtitle, icon, panel, Object.hashAll(backends));
}

/// One host-level badge feed for drawer session rows (`drawer.sessionBadge`).
@immutable
class NativeSessionBadge {
  const NativeSessionBadge({required this.package, required this.id, this.backends = dshGoDefaultBackends});

  final String package;
  final String id;
  final List<String> backends;

  bool supportsBackend(String backend) => dshGoMatchesBackend(backends, backend);

  @override
  bool operator ==(Object other) =>
      other is NativeSessionBadge && other.package == package && other.id == id && listEquals(other.backends, backends);

  @override
  int get hashCode => Object.hash(package, id, Object.hashAll(backends));
}

/// One declarative card in conversation overview (`overview.cards`).
@immutable
class NativeOverviewCard {
  const NativeOverviewCard({
    required this.package,
    required this.id,
    required this.title,
    this.icon,
    this.live = false,
    this.backends = dshGoDefaultBackends,
  });

  final String package;
  final String id;
  final String title;
  final String? icon;
  final bool live;
  final List<String> backends;

  bool supportsBackend(String backend) => dshGoMatchesBackend(backends, backend);

  @override
  bool operator ==(Object other) =>
      other is NativeOverviewCard &&
      other.package == package &&
      other.id == id &&
      other.title == title &&
      other.icon == icon &&
      other.live == live &&
      listEquals(other.backends, backends);

  @override
  int get hashCode => Object.hash(package, id, title, icon, live, Object.hashAll(backends));
}

/// One slash command contributed to the composer (`composer.commands`).
@immutable
class NativeCommand {
  const NativeCommand({
    required this.package,
    required this.id,
    required this.name,
    required this.label,
    required this.description,
    this.hint,
    this.icon,
    this.panel,
    this.effects = const [],
    this.takesInput = false,
    this.backends = dshGoDefaultBackends,
  });

  final String package;
  final String id;
  final String name;
  final String label;
  final String description;
  final String? hint;
  final IconData? icon;
  final String? panel;
  final List<Map<String, Object?>> effects;
  final bool takesInput;
  final List<String> backends;

  bool supportsBackend(String backend) => dshGoMatchesBackend(backends, backend);

  @override
  bool operator ==(Object other) =>
      other is NativeCommand &&
      other.package == package &&
      other.id == id &&
      other.name == name &&
      other.label == label &&
      other.description == description &&
      other.hint == hint &&
      other.icon == icon &&
      other.panel == panel &&
      other.takesInput == takesInput &&
      listEquals(other.backends, backends);

  @override
  int get hashCode =>
      Object.hash(package, id, name, label, description, hint, icon, panel, takesInput, Object.hashAll(backends));
}

/// One `@` mention source contributed to the composer (`composer.mentions`).
@immutable
class NativeMentionSource {
  const NativeMentionSource({
    required this.package,
    required this.id,
    required this.prefix,
    required this.label,
    this.icon,
    this.backends = dshGoDefaultBackends,
  });

  final String package;
  final String id;
  final String prefix;
  final String label;
  final IconData? icon;
  final List<String> backends;

  bool supportsBackend(String backend) => dshGoMatchesBackend(backends, backend);

  @override
  bool operator ==(Object other) =>
      other is NativeMentionSource &&
      other.package == package &&
      other.id == id &&
      other.prefix == prefix &&
      other.label == label &&
      other.icon == icon &&
      listEquals(other.backends, backends);

  @override
  int get hashCode => Object.hash(package, id, prefix, label, icon, Object.hashAll(backends));
}

/// One declarative fence renderer (`message.fences`).
@immutable
class NativeFence {
  const NativeFence({
    required this.package,
    required this.id,
    required this.languages,
    required this.label,
    this.icon,
    this.backends = dshGoDefaultBackends,
  });

  final String package;
  final String id;
  final List<String> languages;
  final String label;
  final String? icon;
  final List<String> backends;

  bool supportsBackend(String backend) => dshGoMatchesBackend(backends, backend);

  @override
  bool operator ==(Object other) =>
      other is NativeFence &&
      other.package == package &&
      other.id == id &&
      other.label == label &&
      other.icon == icon &&
      listEquals(other.languages, languages) &&
      listEquals(other.backends, backends);

  @override
  int get hashCode => Object.hash(package, id, label, icon, Object.hashAll(languages), Object.hashAll(backends));
}

/// One collapsible dock bar above the composer (`composer.docks`).
@immutable
class NativeDock {
  const NativeDock({
    required this.package,
    required this.id,
    required this.title,
    this.icon,
    this.collapsible = true,
    this.defaultCollapsed = false,
    this.live = false,
    this.backends = dshGoDefaultBackends,
  });

  final String package;
  final String id;
  final String title;
  final String? icon;
  final bool collapsible;
  final bool defaultCollapsed;
  final bool live;
  final List<String> backends;

  bool supportsBackend(String backend) => dshGoMatchesBackend(backends, backend);

  @override
  bool operator ==(Object other) =>
      other is NativeDock &&
      other.package == package &&
      other.id == id &&
      other.title == title &&
      other.icon == icon &&
      other.collapsible == collapsible &&
      other.defaultCollapsed == defaultCollapsed &&
      other.live == live &&
      listEquals(other.backends, backends);

  @override
  int get hashCode =>
      Object.hash(package, id, title, icon, collapsible, defaultCollapsed, live, Object.hashAll(backends));
}

/// One declarative theme contributed by a plugin (`themes`).
@immutable
class NativeTheme {
  const NativeTheme({required this.package, required this.contribution, this.pluginTitle});

  final String package;
  final DshGoThemeContribution contribution;
  final String? pluginTitle;

  String get id => contribution.id;
  String get qualifiedId => 'plugin:$package:${contribution.id}';
  String get label => contribution.label;

  @override
  bool operator ==(Object other) =>
      other is NativeTheme &&
      other.package == package &&
      other.id == id &&
      other.label == label &&
      other.pluginTitle == pluginTitle;

  @override
  int get hashCode => Object.hash(package, id, label, pluginTitle);
}

/// One offline sandbox canvas contributed by a plugin (`canvases`).
@immutable
class NativeCanvas {
  const NativeCanvas({
    required this.package,
    required this.id,
    required this.title,
    this.icon,
    this.entry = 'index.html',
    this.placement = const {},
    this.sheet = false,
    this.fallbackPanel,
    this.live = false,
    this.backends = dshGoDefaultBackends,
  });

  final String package;
  final String id;
  final String title;
  final String? icon;
  final String entry;
  final Set<String> placement;
  final bool sheet;
  final String? fallbackPanel;
  final bool live;
  final List<String> backends;

  bool supportsBackend(String backend) => dshGoMatchesBackend(backends, backend);

  @override
  bool operator ==(Object other) =>
      other is NativeCanvas &&
      other.package == package &&
      other.id == id &&
      other.title == title &&
      other.icon == icon &&
      other.entry == entry &&
      other.sheet == sheet &&
      other.fallbackPanel == fallbackPanel &&
      other.live == live &&
      listEquals(other.backends, backends) &&
      setEquals(other.placement, placement);

  @override
  int get hashCode => Object.hash(
    package,
    id,
    title,
    icon,
    entry,
    sheet,
    fallbackPanel,
    live,
    Object.hashAll(backends),
    Object.hashAllUnordered(placement),
  );
}

/// One plugin's native part as the app shows it.
@immutable
class NativePlugin {
  const NativePlugin({
    required this.package,
    this.title,
    this.icon,
    this.version,
    this.state = 'ok',
    this.wants = const {},
    this.composerActions = const [],
    this.messageActions = const [],
    this.strips = const [],
    this.panels = const [],
    this.composerTools = const [],
    this.sessionActions = const [],
    this.turnNotes = const [],
    this.turnNoteFeeds = const [],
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
    this.declared = const {},
    this.capabilities = const {},
    this.media = const [],
    this.micro = const [],
    this.overlays = const [],
  });

  final String package;

  /// The plugin's display name (already in the app's language).
  final String? title;

  /// IconName.
  final String? icon;
  final String? version;

  /// `ok`, `degraded`, `unsupported`, `needs-app`, `invalid`.
  final String state;

  /// `draft`, `clipboard`, `message`, `diff`.
  final Set<String> wants;
  final List<NativeAction> composerActions;
  final List<NativeAction> messageActions;
  final List<NativeStrip> strips;
  final List<NativePanel> panels;
  final List<NativeAction> composerTools;
  final List<NativeAction> sessionActions;

  /// Ids of its per-turn notes.
  final List<String> turnNotes;

  /// Per-turn note feeds with backend filter metadata.
  final List<NativeTurnNoteFeed> turnNoteFeeds;

  /// NA v1.5 contributions.
  final List<NativeSettingsItem> settingsItems;
  final List<NativeAction> chatHeaderActions;
  final List<NativeStarter> emptyStateStarters;
  final List<NativeAction> quickPanelEntries;
  final List<NativeAction> drawerShortcuts;
  final List<NativeSessionBadge> drawerSessionBadges;
  final List<NativeOverviewCard> overviewCards;
  final List<NativeAction> filesActions;
  final List<NativeAction> diffActions;
  final List<NativeAction> artifactsActions;
  final List<NativeAction> terminalToolbar;
  final List<NativeCommand> composerCommands;
  final List<NativeMentionSource> composerMentions;
  final List<NativeFence> messageFences;
  final List<NativeDock> composerDocks;
  final List<NativeTheme> themes;
  final List<NativeCanvas> canvases;

  /// The bridge's and the app's findings.
  final List<NativeIssue> issues;

  /// Surfaces it shows something on (the switches in 设置).
  final Set<NativeSurface> declared;

  /// Capabilities it declares (`audio`, `voice`, `micro`, `overlay`, `files`,
  /// `host-root`, `canvas`, `hooks`, `before-send`, `attach`), plus media,
  /// micro channel and overlay declarations.
  final Set<String> capabilities;
  final List<String> media;
  final List<String> micro;
  final List<DshGoOverlay> overlays;

  /// The native part shows ([state] is `ok`).
  bool get native => state == 'ok';

  bool get wantsDraft => wants.contains('draft');
  bool get wantsClipboard => wants.contains('clipboard');
  bool get wantsMessage => wants.contains('message');
  bool get wantsDiff => wants.contains('diff');

  /// Whether this plugin supports [backend] (`'dsh'` or an external agent id)
  /// across its declared contribution `backends`. A hook-only plugin with no
  /// backend-scoped entries defaults to `dshGoDefaultBackends` (`['dsh']`).
  bool supportsBackend(String backend) {
    final allBackends = <List<String>>[
      for (final a in composerActions) a.backends,
      for (final a in messageActions) a.backends,
      for (final s in strips) s.backends,
      for (final p in panels) p.backends,
      for (final a in composerTools) a.backends,
      for (final a in sessionActions) a.backends,
      if (turnNoteFeeds.isNotEmpty)
        for (final f in turnNoteFeeds) f.backends
      else
        for (final _ in turnNotes) dshGoDefaultBackends,
      for (final s in settingsItems) s.backends,
      for (final a in chatHeaderActions) a.backends,
      for (final s in emptyStateStarters) s.backends,
      for (final a in quickPanelEntries) a.backends,
      for (final a in drawerShortcuts) a.backends,
      for (final b in drawerSessionBadges) b.backends,
      for (final c in overviewCards) c.backends,
      for (final a in filesActions) a.backends,
      for (final a in diffActions) a.backends,
      for (final a in artifactsActions) a.backends,
      for (final a in terminalToolbar) a.backends,
      for (final c in composerCommands) c.backends,
      for (final m in composerMentions) m.backends,
      for (final f in messageFences) f.backends,
      for (final d in composerDocks) d.backends,
      for (final c in canvases) c.backends,
    ];
    if (allBackends.isEmpty) return dshGoMatchesBackend(dshGoDefaultBackends, backend);
    return allBackends.any((b) => dshGoMatchesBackend(b, backend));
  }

  bool get hasV15Surface =>
      settingsItems.isNotEmpty ||
      chatHeaderActions.isNotEmpty ||
      emptyStateStarters.isNotEmpty ||
      quickPanelEntries.isNotEmpty ||
      drawerShortcuts.isNotEmpty ||
      drawerSessionBadges.isNotEmpty ||
      overviewCards.isNotEmpty ||
      filesActions.isNotEmpty ||
      diffActions.isNotEmpty ||
      artifactsActions.isNotEmpty ||
      terminalToolbar.isNotEmpty ||
      composerCommands.isNotEmpty ||
      composerMentions.isNotEmpty ||
      messageFences.isNotEmpty ||
      composerDocks.isNotEmpty ||
      themes.isNotEmpty ||
      canvases.isNotEmpty;

  bool get isEmpty =>
      composerTools.isEmpty &&
      sessionActions.isEmpty &&
      turnNotes.isEmpty &&
      composerActions.isEmpty &&
      messageActions.isEmpty &&
      strips.isEmpty &&
      panels.isEmpty &&
      !hasV15Surface;

  @override
  bool operator ==(Object other) =>
      other is NativePlugin &&
      other.package == package &&
      other.title == title &&
      other.icon == icon &&
      other.version == version &&
      other.state == state &&
      setEquals(other.wants, wants) &&
      listEquals(other.composerActions, composerActions) &&
      listEquals(other.messageActions, messageActions) &&
      listEquals(other.strips, strips) &&
      listEquals(other.panels, panels) &&
      listEquals(other.composerTools, composerTools) &&
      listEquals(other.sessionActions, sessionActions) &&
      listEquals(other.turnNotes, turnNotes) &&
      listEquals(other.turnNoteFeeds, turnNoteFeeds) &&
      listEquals(other.settingsItems, settingsItems) &&
      listEquals(other.chatHeaderActions, chatHeaderActions) &&
      listEquals(other.emptyStateStarters, emptyStateStarters) &&
      listEquals(other.quickPanelEntries, quickPanelEntries) &&
      listEquals(other.drawerShortcuts, drawerShortcuts) &&
      listEquals(other.drawerSessionBadges, drawerSessionBadges) &&
      listEquals(other.overviewCards, overviewCards) &&
      listEquals(other.filesActions, filesActions) &&
      listEquals(other.diffActions, diffActions) &&
      listEquals(other.artifactsActions, artifactsActions) &&
      listEquals(other.terminalToolbar, terminalToolbar) &&
      listEquals(other.composerCommands, composerCommands) &&
      listEquals(other.composerMentions, composerMentions) &&
      listEquals(other.messageFences, messageFences) &&
      listEquals(other.composerDocks, composerDocks) &&
      listEquals(other.themes, themes) &&
      listEquals(other.canvases, canvases) &&
      listEquals(other.issues, issues) &&
      setEquals(other.declared, declared) &&
      setEquals(other.capabilities, capabilities) &&
      listEquals(other.media, media) &&
      listEquals(other.micro, micro) &&
      listEquals(other.overlays, overlays);

  @override
  int get hashCode => Object.hash(
    package,
    title,
    state,
    Object.hashAll(composerActions),
    Object.hashAll(messageActions),
    Object.hashAll(strips),
    Object.hashAll(panels),
    Object.hashAll(settingsItems),
    Object.hashAll(chatHeaderActions),
    Object.hashAll(composerCommands),
    Object.hashAll(composerDocks),
    Object.hashAll(themes),
    Object.hashAll(canvases),
    Object.hashAll(issues),
  );
}

/// Every plugin's native part on one host, in the bridge's order.
@immutable
class NativeContributions {
  const NativeContributions({this.rev, this.plugins = const []});

  static const empty = NativeContributions();

  /// The bridge's content hash.
  final String? rev;
  final List<NativePlugin> plugins;

  NativePlugin? plugin(String package) => plugins.where((p) => p.package == package).firstOrNull;

  bool get isEmpty => plugins.every((p) => p.isEmpty);

  @override
  bool operator ==(Object other) =>
      other is NativeContributions && other.rev == rev && listEquals(other.plugins, plugins);

  @override
  int get hashCode => Object.hash(rev, Object.hashAll(plugins));
}

/// [raw] as the app shows it.
///
/// - A plugin whose state isn't `ok` shows nothing (its issues stay).
/// - Entries that aren't `ready` are left out.
/// - Second line of limits: 2 buttons a plugin, labels 10 / 12, 4 panels,
///   panel titles 16, only the 对话详情 and 全部功能 placements.
/// - v1.2: a button that `requires` a capability shows only when [features]
///   (what this app supports now) has it.
NativeContributions nativeContributionsFrom(DshGoContributions raw, {Set<String> features = const {}}) {
  final seen = <String>{};
  return NativeContributions(
    rev: raw.rev,
    plugins: [
      for (final p in raw.plugins)
        if (seen.add(p.pkg)) _plugin(p, features),
    ],
  );
}

NativePlugin _plugin(DshGoPlugin p, Set<String> features) {
  final issues = [for (final i in p.issues) NativeIssue.fromBridge(i)];
  if (!p.native) {
    return NativePlugin(
      package: p.pkg,
      title: p.title,
      icon: p.icon,
      version: p.version,
      state: p.state == 'ok' ? 'invalid' : p.state,
      issues: issues,
    );
  }

  String cut(String text, int max) {
    final clean = text.replaceAll(RegExp(r'[\u0000-\u001f\u007f]+'), ' ').trim();
    final runes = clean.runes.toList();
    return runes.length <= max ? clean : String.fromCharCodes(runes.take(max));
  }

  List<NativeAction> actions(
    NativeSurface surface,
    List<DshGoAction> declared,
    int labelMax, {
    int limit = NativeLimits.actionsPerPlugin,
    int subtitleMax = 24,
  }) => [
    for (final a in declared.where((a) => a.ready && a.requires.every(features.contains)).take(limit))
      if (cut(a.label, labelMax) case final label when label.isNotEmpty)
        NativeAction(
          package: p.pkg,
          surface: surface,
          id: a.id,
          label: label,
          icon: nativeIcon(a.icon),
          subtitle: a.subtitle == null ? null : cut(a.subtitle!, subtitleMax),
          panel: a.panel,
          effects: a.effects,
          extensions: a.extensions,
          backends: a.backends,
        ),
  ];

  final strips = [
    for (final s in p.strips.where((s) => s.ready && s.requires.every(features.contains)).take(1))
      NativeStrip(
        package: p.pkg,
        id: s.id,
        icon: s.icon,
        text: s.text,
        panel: s.panel,
        tappable: s.tappable || s.panel != null,
        live: s.live,
        backends: s.backends,
      ),
  ];

  Set<String> validPlacement(List<String> raw) => {
    for (final where in raw)
      if (where == DshGoPanel.sessionTab ||
          where == DshGoPanel.features ||
          where == DshGoPanel.chatPanel ||
          where == DshGoPanel.pluginPage)
        where,
  };

  final panels = [
    for (final panel
        in p.panels.where((x) => x.ready && x.requires.every(features.contains)).take(NativeLimits.panelsPerPlugin))
      if (validPlacement(panel.placement) case final placement when placement.isNotEmpty)
        NativePanel(
          package: p.pkg,
          id: panel.id,
          title: cut(panel.title, NativeLimits.panelTitleMax),
          icon: panel.icon,
          placement: placement,
          live: panel.live,
          micro: p.capabilities.contains('micro') && p.micro.contains(panel.micro) ? panel.micro : null,
          sheet: panel.presentation == DshGoPanel.sheet,
          backends: panel.backends,
        ),
  ];

  final settingsItems = [
    for (final item
        in p.settingsItems
            .where((x) => x.ready && x.requires.every(features.contains))
            .take(NativeLimits.settingsPerPlugin))
      if (cut(item.label, NativeLimits.settingsLabelMax) case final label when label.isNotEmpty)
        NativeSettingsItem(
          package: p.pkg,
          id: item.id,
          group: item.group,
          kind: item.kind,
          label: label,
          subtitle: item.subtitle == null ? null : cut(item.subtitle!, NativeLimits.settingsSubtitleMax),
          icon: nativeIcon(item.icon),
          options: item.options,
          panel: item.panel,
          effects: item.effects,
          defaultValue: item.defaultValue,
          live: item.live,
          backends: item.backends,
        ),
  ];

  final chatHeaderActions = actions(
    NativeSurface.chatHeaderActions,
    p.chatHeaderActions,
    NativeLimits.headerLabelMax,
    limit: NativeLimits.headerActionsPerPlugin,
  );
  final emptyStateStarters = [
    for (final s
        in p.emptyStateStarters
            .where((x) => x.ready && x.requires.every(features.contains))
            .take(NativeLimits.startersPerPlugin))
      if (cut(s.title, NativeLimits.starterTitleMax) case final title when title.isNotEmpty)
        NativeStarter(
          package: p.pkg,
          id: s.id,
          title: title,
          subtitle: s.subtitle == null ? null : cut(s.subtitle!, NativeLimits.starterSubtitleMax),
          icon: nativeIcon(s.icon),
          panel: s.panel,
          effects: s.effects,
          backends: s.backends,
        ),
  ];
  final quickPanelEntries = actions(
    NativeSurface.quickPanelEntries,
    p.quickPanelEntries,
    NativeLimits.menuLabelMax,
    limit: NativeLimits.quickEntriesPerPlugin,
  );
  final drawerShortcuts = actions(
    NativeSurface.drawerShortcuts,
    p.drawerShortcuts,
    NativeLimits.menuLabelMax,
    limit: NativeLimits.drawerShortcutsPerPlugin,
  );
  final drawerSessionBadges = [
    for (final b in p.drawerSessionBadges.where((x) => x.ready && x.requires.every(features.contains)).take(1))
      NativeSessionBadge(package: p.pkg, id: b.id, backends: b.backends),
  ];
  final overviewCards = [
    for (final c
        in p.overviewCards
            .where((x) => x.ready && x.requires.every(features.contains))
            .take(NativeLimits.overviewCardsPerPlugin))
      NativeOverviewCard(
        package: p.pkg,
        id: c.id,
        title: cut(c.title, NativeLimits.panelTitleMax),
        icon: c.icon,
        live: c.live,
        backends: c.backends,
      ),
  ];
  final filesActions = actions(NativeSurface.filesActions, p.filesActions, NativeLimits.menuLabelMax);
  final diffActions = actions(NativeSurface.diffActions, p.diffActions, NativeLimits.menuLabelMax);
  final artifactsActions = actions(NativeSurface.artifactsActions, p.artifactsActions, NativeLimits.menuLabelMax);
  final terminalToolbar = actions(
    NativeSurface.terminalToolbar,
    p.terminalToolbar,
    NativeLimits.terminalLabelMax,
    limit: NativeLimits.terminalToolbarPerPlugin,
  );
  final composerCommands = [
    for (final c
        in p.composerCommands
            .where((x) => x.ready && x.requires.every(features.contains))
            .take(NativeLimits.commandsPerPlugin))
      if (cut(c.label, NativeLimits.menuLabelMax) case final label when label.isNotEmpty)
        NativeCommand(
          package: p.pkg,
          id: c.id,
          name: c.name,
          label: label,
          description: cut(c.description, 48),
          hint: c.hint == null ? null : cut(c.hint!, 32),
          icon: nativeIcon(c.icon),
          panel: c.panel,
          effects: c.effects,
          takesInput: c.takesInput,
          backends: c.backends,
        ),
  ];
  final composerMentions = [
    for (final m
        in p.composerMentions
            .where((x) => x.ready && x.requires.every(features.contains))
            .take(NativeLimits.mentionsPerPlugin))
      NativeMentionSource(
        package: p.pkg,
        id: m.id,
        prefix: m.prefix,
        label: cut(m.label, NativeLimits.menuLabelMax),
        icon: nativeIcon(m.icon),
        backends: m.backends,
      ),
  ];
  final messageFences = [
    for (final f
        in p.messageFences
            .where((x) => x.ready && x.requires.every(features.contains))
            .take(NativeLimits.fencesPerPlugin))
      NativeFence(
        package: p.pkg,
        id: f.id,
        languages: f.languages,
        label: cut(f.label, NativeLimits.panelTitleMax),
        icon: f.icon,
        backends: f.backends,
      ),
  ];
  final composerDocks = [
    for (final d
        in p.composerDocks
            .where((x) => x.ready && x.requires.every(features.contains))
            .take(NativeLimits.docksPerPlugin))
      NativeDock(
        package: p.pkg,
        id: d.id,
        title: cut(d.title, NativeLimits.panelTitleMax),
        icon: d.icon,
        collapsible: d.collapsible,
        defaultCollapsed: d.defaultCollapsed,
        live: d.live,
        backends: d.backends,
      ),
  ];
  final themes = [
    for (final t in p.themes.take(NativeLimits.themesPerPlugin))
      NativeTheme(package: p.pkg, contribution: t, pluginTitle: p.title),
  ];
  final canvases = [
    if (p.capabilities.contains('canvas'))
      for (final c
          in p.canvases
              .where(
                (x) =>
                    x.ready &&
                    x.requires.every((f) => features.contains(f) || (f == 'canvas' && x.fallbackPanel != null)),
              )
              .take(NativeLimits.canvasesPerPlugin))
        if (validPlacement(c.placement) case final placement when placement.isNotEmpty)
          NativeCanvas(
            package: p.pkg,
            id: c.id,
            title: cut(c.title, NativeLimits.panelTitleMax),
            icon: c.icon,
            entry: c.entry,
            placement: placement,
            sheet: c.isSheet,
            fallbackPanel: c.fallbackPanel,
            live: c.live,
            backends: c.backends,
          ),
  ];

  final composer = actions(NativeSurface.composerActions, p.composerActions, NativeLimits.capsuleLabelMax);
  final menu = actions(NativeSurface.messageActions, p.messageActions, NativeLimits.menuLabelMax);
  final tools = actions(NativeSurface.composerTools, p.composerTools, NativeLimits.toolLabelMax);
  final sessionActions = actions(NativeSurface.sessionActions, p.sessionActions, NativeLimits.menuLabelMax);
  final turnNoteFeeds = p.turnNoteItems.isNotEmpty
      ? [
          for (final n in p.turnNoteItems.where((x) => x.ready).take(1))
            NativeTurnNoteFeed(package: p.pkg, id: n.id, backends: n.backends),
        ]
      : [
          for (final id in p.turnNotes.take(1)) NativeTurnNoteFeed(package: p.pkg, id: id),
        ];
  final turnNotes = [for (final n in turnNoteFeeds) n.id];
  return NativePlugin(
    package: p.pkg,
    title: p.title,
    icon: p.icon,
    version: p.version,
    wants: {
      for (final w in p.wants)
        if (w == 'draft' || w == 'clipboard' || w == 'message' || w == 'diff') w,
    },
    composerActions: List.unmodifiable(composer),
    messageActions: List.unmodifiable(menu),
    strips: List.unmodifiable(strips),
    panels: List.unmodifiable(panels),
    composerTools: List.unmodifiable(tools),
    sessionActions: List.unmodifiable(sessionActions),
    turnNotes: List.unmodifiable(turnNotes),
    turnNoteFeeds: List.unmodifiable(turnNoteFeeds),
    settingsItems: List.unmodifiable(settingsItems),
    chatHeaderActions: List.unmodifiable(chatHeaderActions),
    emptyStateStarters: List.unmodifiable(emptyStateStarters),
    quickPanelEntries: List.unmodifiable(quickPanelEntries),
    drawerShortcuts: List.unmodifiable(drawerShortcuts),
    drawerSessionBadges: List.unmodifiable(drawerSessionBadges),
    overviewCards: List.unmodifiable(overviewCards),
    filesActions: List.unmodifiable(filesActions),
    diffActions: List.unmodifiable(diffActions),
    artifactsActions: List.unmodifiable(artifactsActions),
    terminalToolbar: List.unmodifiable(terminalToolbar),
    composerCommands: List.unmodifiable(composerCommands),
    composerMentions: List.unmodifiable(composerMentions),
    messageFences: List.unmodifiable(messageFences),
    composerDocks: List.unmodifiable(composerDocks),
    themes: List.unmodifiable(themes),
    canvases: List.unmodifiable(canvases),
    issues: List.unmodifiable(issues),
    declared: {
      if (composer.isNotEmpty) NativeSurface.composerActions,
      if (menu.isNotEmpty) NativeSurface.messageActions,
      if (strips.isNotEmpty) NativeSurface.composerStrip,
      if (panels.isNotEmpty) NativeSurface.panel,
      if (tools.isNotEmpty) NativeSurface.composerTools,
      if (sessionActions.isNotEmpty) NativeSurface.sessionActions,
      if (turnNotes.isNotEmpty) NativeSurface.turnNote,
      if (settingsItems.isNotEmpty) NativeSurface.settingsItems,
      if (chatHeaderActions.isNotEmpty) NativeSurface.chatHeaderActions,
      if (emptyStateStarters.isNotEmpty) NativeSurface.emptyStateStarters,
      if (quickPanelEntries.isNotEmpty) NativeSurface.quickPanelEntries,
      if (drawerShortcuts.isNotEmpty) NativeSurface.drawerShortcuts,
      if (drawerSessionBadges.isNotEmpty) NativeSurface.drawerSessionBadge,
      if (overviewCards.isNotEmpty) NativeSurface.overviewCards,
      if (filesActions.isNotEmpty) NativeSurface.filesActions,
      if (diffActions.isNotEmpty) NativeSurface.diffActions,
      if (artifactsActions.isNotEmpty) NativeSurface.artifactsActions,
      if (terminalToolbar.isNotEmpty) NativeSurface.terminalToolbar,
      if (composerCommands.isNotEmpty) NativeSurface.composerCommands,
      if (composerMentions.isNotEmpty) NativeSurface.composerMentions,
      if (messageFences.isNotEmpty) NativeSurface.messageFences,
      if (composerDocks.isNotEmpty) NativeSurface.composerDocks,
      if (themes.isNotEmpty) NativeSurface.themes,
      if (canvases.isNotEmpty) NativeSurface.canvases,
    },
    capabilities: p.capabilities,
    media: p.capabilities.contains('audio') ? p.media : const [],
    micro: p.capabilities.contains('micro') ? p.micro : const [],
    overlays: p.capabilities.contains('overlay') ? p.overlays : const [],
  );
}
