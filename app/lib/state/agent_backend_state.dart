import 'dart:async';
import 'dart:convert';
import 'dart:io' show IOException;
import 'dart:math';

import 'package:dsh_client/dsh_client.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../desktop/dsh_presence.dart';
import '../l10n/l10n.dart';
import '../share_code/image_shrink.dart';
import 'agent_backends_scan_state.dart';
import 'agent_known_state.dart';
import 'agent_settings_state.dart';
import 'agent_transcript_cache.dart';
import 'attachments.dart' show DraftAttachment, withUploadedFiles;
import 'chat_state.dart' show PendingPrompt, SendMode;
import 'connection_state.dart';
import 'hosts_state.dart';
import 'sessions_state.dart';
import 'workspaces_state.dart';

export 'agent_backends_scan_state.dart'
    show
        AgentBackendsScanController,
        AgentBackendsScanState,
        agentBackendsConnectionProvider,
        agentBackendsScanProvider,
        agentDetectErrorReason,
        agentScanClockProvider;

String get _lang => appL10n.localeName.startsWith('zh') ? 'zh' : 'en';

/// Sentinel stored in `startup_agent.<kind>.<id>` to always launch into native DSH.
const dshStartupAgentId = 'dsh';

/// Per-host default startup engine preference:
/// - `null` (default): follow the last used engine (`agent_backend.<kind>.<id>`).
/// - [dshStartupAgentId] (`'dsh'`): always launch into native DSH.
/// - any other backend id (`'acp:agy'`, `'codex'`, `'claude'`…): always launch into it.
class StartupAgentController extends Notifier<String?> {
  static String keyFor(HostRef host) => 'startup_agent.${host.kind.name}.${host.id}';
  String _key = '';
  int _seq = 0;

  @override
  String? build() {
    final host = ref.watch(activeHostProvider);
    final key = keyFor(host);
    _key = key;
    if (AgentBackendChoiceController._preloadedHosts.contains(host)) {
      return AgentBackendChoiceController._initialStartups[key];
    }
    unawaited(_load(key, ++_seq));
    return null;
  }

  Future<void> _load(String key, int seq) async {
    try {
      final stored = (await SharedPreferences.getInstance()).getString(key);
      if (ref.mounted && _key == key && _seq == seq) {
        state = (stored == null || stored.isEmpty) ? null : stored;
      }
    } catch (_) {}
  }

  Future<void> set(String? startupId) async {
    ++_seq;
    final key = _key;
    final clean = (startupId == null || startupId.isEmpty) ? null : startupId;
    state = clean;
    if (clean == null) {
      AgentBackendChoiceController._initialStartups.remove(key);
    } else {
      AgentBackendChoiceController._initialStartups[key] = clean;
    }
    try {
      final prefs = await SharedPreferences.getInstance();
      clean == null ? await prefs.remove(key) : await prefs.setString(key, clean);
      // When switching back to "follow last used", persist the currently active engine
      // so the next launch returns here instead of an older pre-override choice.
      if (clean == null && ref.mounted) {
        final active = ref.read(agentBackendChoiceProvider);
        final choiceKey = AgentBackendChoiceController.keyFor(ref.read(activeHostProvider));
        if (active == null) {
          AgentBackendChoiceController._initialChoices.remove(choiceKey);
          await prefs.remove(choiceKey);
        } else {
          AgentBackendChoiceController._initialChoices[choiceKey] = active;
          await prefs.setString(choiceKey, active);
        }
      }
    } catch (_) {}
  }
}

final startupAgentProvider = NotifierProvider<StartupAgentController, String?>(
  StartupAgentController.new,
);

/// The agent engine the chat uses on the active Host: null is DSH itself,
/// else an external backend id (`claude`, `codex`, `acp:agy`…). Kept per Host.
///
/// Separate from [startupAgentProvider]: switching chats or opening a DSH
/// session updates only `agent_backend.<kind>.<id>` and never overwrites the
/// configured startup engine.
class AgentBackendChoiceController extends Notifier<String?> {
  static String keyFor(HostRef host) => 'agent_backend.${host.kind.name}.${host.id}';

  static final Set<HostRef> _preloadedHosts = {};
  static final Map<String, String> _initialChoices = {};
  static final Map<String, String> _initialStartups = {};

  /// Resolves the engine to enter on launch from per-host startup and last-used prefs.
  static String? resolveInitialChoice({required String? startup, required String? lastUsed}) =>
      startup == dshStartupAgentId ? null : (startup ?? lastUsed);

  /// Preloads the startup host's startup/last-used preferences before `runApp()`
  /// so frame 1 enters the chosen engine directly without flashing DSH.
  static Future<void> preload({required HostRef defaultHost}) async {
    _preloadedHosts.clear();
    _initialChoices.clear();
    _initialStartups.clear();
    try {
      final prefs = await SharedPreferences.getInstance();
      final autoConnect = prefs.getBool(RemoteAutoConnectController.prefsKey) ?? true;
      final decoded = HostRef.decode(prefs.getString(ActiveHostController.prefsKey), defaultHost);
      final normalized = decoded.isLocal && defaultHost.isThisComputer ? defaultHost : decoded;
      final hosts = <HostRef>{defaultHost, if (autoConnect) normalized};
      for (final host in hosts) {
        _preloadedHosts.add(host);
        final startupKey = StartupAgentController.keyFor(host);
        final choiceKey = keyFor(host);
        final startup = prefs.getString(startupKey);
        final choice = prefs.getString(choiceKey);
        if (startup != null && startup.isNotEmpty) _initialStartups[startupKey] = startup;
        if (choice != null && choice.isNotEmpty) _initialChoices[choiceKey] = choice;
      }
    } catch (_) {}
  }

  @visibleForTesting
  static void resetPreload() {
    _preloadedHosts.clear();
    _initialChoices.clear();
    _initialStartups.clear();
  }

  final Set<String> _appliedStartupKeys = {};
  String _key = '';
  int _seq = 0;

  @override
  String? build() {
    final host = ref.watch(activeHostProvider);
    final key = keyFor(host);
    final startupKey = StartupAgentController.keyFor(host);
    _key = key;
    final applyStartup = _appliedStartupKeys.add(startupKey);
    if (_preloadedHosts.contains(host)) {
      final lastUsed = _initialChoices[key];
      final startup = applyStartup ? _initialStartups[startupKey] : null;
      final resolved = applyStartup ? resolveInitialChoice(startup: startup, lastUsed: lastUsed) : lastUsed;
      if (startup != null && resolved != lastUsed) {
        unawaited(_persistLastUsed(key, resolved));
      }
      return resolved;
    }
    unawaited(_load(key, startupKey, applyStartup, ++_seq));
    return null;
  }

  Future<void> _persistLastUsed(String key, String? backendId) async {
    if (backendId == null) {
      _initialChoices.remove(key);
    } else {
      _initialChoices[key] = backendId;
    }
    try {
      final prefs = await SharedPreferences.getInstance();
      backendId == null ? await prefs.remove(key) : await prefs.setString(key, backendId);
    } catch (_) {}
  }

  Future<void> _load(String key, String startupKey, bool applyStartup, int seq) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final lastUsed = prefs.getString(key);
      final cleanLast = (lastUsed == null || lastUsed.isEmpty) ? null : lastUsed;
      final rawStartup = applyStartup ? prefs.getString(startupKey) : null;
      final cleanStartup = (rawStartup == null || rawStartup.isEmpty) ? null : rawStartup;
      final resolved = applyStartup
          ? resolveInitialChoice(startup: cleanStartup, lastUsed: cleanLast)
          : cleanLast;
      if (cleanStartup != null && resolved != cleanLast) {
        await _persistLastUsed(key, resolved);
      }
      if (ref.mounted && _key == key && _seq == seq) {
        state = resolved;
      }
    } catch (_) {}
  }

  Future<void> select(String? backendId) async {
    ++_seq;
    final key = _key;
    state = backendId;
    if (backendId == null) {
      _initialChoices.remove(key);
    } else {
      _initialChoices[key] = backendId;
    }
    try {
      final prefs = await SharedPreferences.getInstance();
      backendId == null ? await prefs.remove(key) : await prefs.setString(key, backendId);
    } catch (_) {}
  }
}

final agentBackendChoiceProvider = NotifierProvider<AgentBackendChoiceController, String?>(
  AgentBackendChoiceController.new,
);

/// Bumped to look again past the Host's detection cache (after an install).
class AgentBackendsRefresh extends Notifier<int> {
  @override
  int build() => 0;

  void refresh() => state++;
}

final agentBackendsRefreshProvider = NotifierProvider<AgentBackendsRefresh, int>(AgentBackendsRefresh.new);

/// What the active Host has: null when it cannot run external agents (an
/// older bridge, a relay Host for now, not connected).
///
/// Backed by [agentBackendsScanProvider] for Stale-While-Revalidate instant
/// display and two-phase progressive per-backend probing.
final agentBackendsProvider = FutureProvider.autoDispose<AgentBackendsSnapshot?>((ref) {
  final connection = ref.watch(agentBackendsConnectionProvider);
  if (connection == null || !connection.client.canReachAgentBackends) return null;
  final controller = ref.read(agentBackendsScanProvider.notifier);
  controller.ensureActivated();
  final scan = ref.watch(agentBackendsScanProvider);
  if (!scan.supported) return null;
  if (scan.snapshot != null) return scan.snapshot;
  if (scan.error != null) {
    return Future<AgentBackendsSnapshot?>.error(scan.error!, scan.stackTrace ?? StackTrace.current);
  }
  return Completer<AgentBackendsSnapshot?>().future;
}, retry: (_, _) => null);

/// Whether the active Host offers native DSH web, without eagerly opening
/// [activeConnectionProvider] (`dsh web`) on `HostRef.thisComputer`.
final activeHostHasNativeDshProvider = Provider<bool>((ref) {
  final host = ref.watch(activeHostProvider);
  if (host.isThisComputer) {
    if (ref.exists(activeConnectionProvider)) {
      final connHasDsh = ref.watch(activeConnectionProvider.select((c) => c.value?.hasDsh));
      if (connHasDsh == true) return true;
    }
    return hostHasNativeDsh(connectionHasDsh: ref.watch(dshPresenceProvider).value?.installed);
  }
  return hostHasNativeDsh(
    connectionHasDsh: ref.watch(activeConnectionProvider.select((c) => c.value?.hasDsh)),
  );
});

/// The external backend the chat shows, when one is chosen (or automatically picked on an
/// agents-only SSH host that has no native DSH) and the Host either can run external
/// agents or is still connecting (avoiding a cold-start DSH flash).
final activeAgentBackendProvider = Provider<String?>((ref) {
  final choice = ref.watch(agentBackendChoiceProvider);
  final connection = ref.watch(agentBackendsConnectionProvider);
  if (choice != null) {
    if (connection == null) return choice;
    return connection.client.canReachAgentBackends ? choice : null;
  }
  final host = ref.watch(activeHostProvider);
  if (host.kind != HostKind.ssh) return null;
  final agentsOnly = ref.watch(hostsProvider.select((s) => s.sshById(host.id)?.dshMode == SshDshMode.none));
  if (!agentsOnly) return null;
  if (connection != null && !connection.client.canReachAgentBackends) return null;
  final backends = ref.watch(agentBackendsProvider.select((s) => s.value?.backends));
  if (backends != null) {
    final ready = backends.where((b) => b.installed && !b.signInMissing).firstOrNull;
    if (ready != null) return ready.id;
    final installed = backends.where((b) => b.installed).firstOrNull;
    if (installed != null) return installed.id;
  }
  return ref.watch(knownAgentsProvider).firstOrNull?.id;
});

/// The folder a new agent session starts in: the drawer's workspace, else the
/// Host's default (null: the Host's home).
final agentNewChatCwdProvider = Provider<String?>((ref) {
  final workspace = ref.watch(selectedWorkspaceProvider);
  if (workspace != null) return workspace.path;
  // On this computer the connection has no working directory; avoid triggering
  // ComputerLink.open() (and dsh web boot) from an external agent's empty state.
  if (ref.watch(activeHostProvider).isThisComputer) return null;
  final connection = ref.watch(activeConnectionProvider).value;
  if (connection?.isLocal == true) return localWorkspaceDir;
  return connection?.workingDirectory;
});

/// A saved conversation of an agent, as its session list names it.
typedef AgentConversation = ({String sessionId, String cwd, String title});

/// What [AgentChatScreen] draws: a snapshot of the session's transcript.
@immutable
class AgentChatView {
  AgentChatView({
    required this.backendId,
    AgentTranscript? transcript,
    this.revision = 0,
    this.pending,
    this.session,
    this.saved,
    this.pendingMode,
    this.capabilities = const AgentSessionCapabilities(),
    this.opening = false,
    this.waking = false,
    this.loading = false,
    this.stopping = false,
    this.connected = true,
    this.error,
    this.retryable = false,
    this.conversation = 0,
  }) : transcript = transcript ?? AgentTranscript(),
       items = (transcript ?? AgentTranscript()).items,
       turns = (transcript ?? AgentTranscript()).turns,
       approvals = (transcript ?? AgentTranscript()).approvals,
       questions = (transcript ?? AgentTranscript()).questions;

  final String backendId;

  /// The live transcript (lanes, tasks, compactions…); [revision] changes
  /// whenever it does.
  final AgentTranscript transcript;
  final int revision;
  final List<ChatItem> items;
  final List<TurnTrace> turns;
  final List<ApprovalRequest> approvals;
  final List<UserQuestionRequest> questions;

  /// The message sent but not yet recorded by the backend.
  final PendingPrompt? pending;
  final AgentLiveSession? session;

  /// The conversation on screen while its session is not attached: it is
  /// opening, or it does not run on the Host (what the phone kept of it
  /// shows: see [asleep]). Null with [session], and on a new chat.
  final AgentConversation? saved;

  /// Per-conversation permission mode chosen while [asleep], applied on resume.
  final String? pendingMode;
  final AgentSessionCapabilities capabilities;

  /// Starting the session (the agent process is launching), or attaching to it.
  final bool opening;

  /// [opening] a conversation that was asleep: its agent is being started
  /// again, for a message or because it was asked to.
  final bool waking;

  /// Nothing of the conversation is here yet: its log is on the way.
  final bool loading;
  final bool stopping;
  final bool connected;

  /// The last failure to show above the composer (cleared by the next action).
  final String? error;

  /// [error] is an open that can be tried again ([AgentChatController.retry]).
  final bool retryable;

  /// Changes when another conversation takes the screen; a new chat getting
  /// its session, or a saved one its live session, goes on being the same.
  final int conversation;

  bool get started => session != null;

  /// A conversation with no process on the Host: what the phone kept of it
  /// is on screen, and its agent starts again with the next message. Looking
  /// at a conversation never starts one.
  bool get asleep => session == null && saved != null && !opening;

  /// The conversation's id among the agent's sessions (null: a new chat).
  String? get sessionId => session?.sessionId ?? saved?.sessionId;

  /// As [AgentLiveSession.key], known before the session is attached.
  String? get conversationKey => session?.key ?? (saved == null ? null : '$backendId/${saved!.sessionId}');

  /// The folder the conversation runs in.
  String? get cwd {
    final cwd = transcript.cwd ?? session?.cwd ?? saved?.cwd;
    return cwd == null || cwd.isEmpty ? null : cwd;
  }

  /// This view with [capabilities] in place of the session's (the controls
  /// of a chat that has none yet: agentChatControlsProvider).
  AgentChatView withCapabilities(AgentSessionCapabilities capabilities) => AgentChatView(
    backendId: backendId,
    transcript: transcript,
    revision: revision,
    pending: pending,
    session: session,
    saved: saved,
    pendingMode: pendingMode,
    capabilities: capabilities,
    opening: opening,
    waking: waking,
    loading: loading,
    stopping: stopping,
    connected: connected,
    error: error,
    retryable: retryable,
    conversation: conversation,
  );
  bool get running => transcript.running;

  /// The session's own title; until its log says one, the list's.
  String? get title {
    final title = transcript.title;
    if (title != null && title.isNotEmpty) return title;
    return session?.title ?? saved?.title;
  }

  String? get model => transcript.model ?? capabilities.model;
  String? get mode => pendingMode ?? transcript.mode ?? capabilities.mode;
  String? get effort => transcript.effort ?? capabilities.effort;
  bool get isBypassMode => agentModeIsBypass(mode);
  bool get syntheticBypass => isBypassMode && (transcript.syntheticBypass || capabilities.syntheticBypass);

  /// Told at its next step while a turn runs: Claude and Codex. An ACP agent
  /// runs one prompt at a time.
  bool get steersWhileRunning => !backendId.startsWith('acp:');

  /// A message sent while a turn runs waits for it: in the agent's own queue,
  /// or in the Host's for an ACP agent (an older Host keeps none).
  bool get queuesWhileRunning => steersWhileRunning || capabilities.queues;

  double? get contextFraction {
    final used = transcript.contextUsed;
    final max = transcript.contextMax;
    if (used == null || max == null || max <= 0) return null;
    return (used / max).clamp(0.0, 1.0);
  }
}

/// One external-agent conversation on the active Host. The session lives on
/// the Host: leaving the screen or losing the socket only detaches, and the
/// controller attaches again to read what happened meanwhile.
///
/// A conversation opens on screen at once, from what the phone kept of it
/// ([AgentTranscriptCache]); where it still runs on the Host, the Host's log
/// takes its place when it arrives. A later open, new chat or engine
/// supersedes one still on its way.
///
/// Looking never starts an agent: a conversation that does not run on the
/// Host stays asleep on screen ([AgentChatView.asleep]) and is resumed by
/// the next message ([wake]: or when asked), and only where the phone kept
/// nothing of it is it resumed to be read. Only [newChat] starts another
/// session. While the app is in the background an idle conversation is
/// detached, so the Host can count it idle and close it.
class AgentChatController extends Notifier<AgentChatView> {
  static String _keyPref(HostRef host, String backend) => 'agent_session.${host.kind.name}.${host.id}.$backend';

  /// The remembered conversations as last read or written (by [_keyPref]):
  /// going back to an engine shows its conversation without a wait.
  static final _recalled = <String, AgentConversation?>{};

  final _transcript = AgentTranscript();
  final _toasts = StreamController<String>.broadcast();
  /// Coalescing window for pure streaming deltas, matching [ChatController].
  static const _streamBatchWindow = Duration(milliseconds: 32);

  AgentChannel? _channel;
  StreamSubscription<AgentChannelPush>? _pushes;
  PendingPrompt? _pending;
  Timer? _retryTimer;
  Timer? _flushTimer;
  var _revision = 0;
  var _commandsRevision = 0;
  Completer<void>? _idle;

  /// The running turn as last seen: what 停止 names.
  AgentTurnTarget? _turn;
  late HostRef _host;
  late String _backend;
  late AgentTranscriptCache _cache;

  /// The log [_transcript] was made of, and the conversation it is of (as
  /// [AgentLiveSession.key]; null: a new chat).
  List<AgentEvent> _events = [];
  String? _key;

  /// [_events] has grown since the cache took it; its length when the deltas
  /// it no longer needs were last dropped.
  var _unsaved = false;
  var _settledAt = 0;

  /// [_transcript] says something its log does not (a status set here).
  var _touched = false;

  /// The open in charge of the screen: a later one makes the answer to an
  /// earlier one stale.
  var _generation = 0;
  var _conversation = 0;
  var _reattaching = false;
  Future<bool>? _attaching;

  /// Detached while the app is away ([_park]); attached again on the way back.
  var _parked = false;

  /// What 重试 does.
  Future<void> Function()? _again;

  /// Per-conversation mode override picked while asleep; cleared on adopt or chat switch.
  String? _pendingMode;

  /// Transient lines (a retry, a reconnect) for a snack bar.
  Stream<String> get toasts => _toasts.stream;

  String get _hostKey => '${_host.kind.name}.${_host.id}';

  @override
  AgentChatView build() {
    final backend = ref.watch(activeAgentBackendProvider);
    final connection = ref.watch(agentBackendsConnectionProvider);
    _host = ref.watch(activeHostProvider);
    _backend = backend ?? '';
    _cache = ref.read(agentTranscriptCacheProvider);
    // The notifier outlives a rebuild: nothing of the last engine or Host stays.
    final generation = ++_generation;
    _conversation++;
    _parked = false;
    _attaching = null;
    _blank();
    if (backend == null || connection == null) return _fresh();

    final channel = connection.client.openAgentChannel();
    _channel = channel;
    _pushes = channel.pushes.listen(_onPush);
    final lifecycle = AppLifecycleListener(onResume: () => unawaited(_reattach()), onPause: _park);
    ref.onDispose(() {
      lifecycle.dispose();
      _retryTimer?.cancel();
      _cancelFlush();
      _save();
      unawaited(_cache.flush());
      unawaited(_pushes?.cancel());
      unawaited(channel.dispose());
      if (identical(_channel, channel)) _channel = null;
    });
    final name = _keyPref(_host, backend);
    final known = _recalled.containsKey(name);
    final saved = _recalled[name];
    if (known && saved == null) return _fresh();
    unawaited(Future.microtask(() => _restore(channel, generation)));
    // Remembered and known already: there in the first frame. Not read yet:
    // nothing shows for the moment that takes, rather than a new chat.
    return saved == null ? _fresh(loading: true) : _shown(saved);
  }

  /// Nothing of a conversation in hand.
  void _blank() {
    _cancelFlush();
    _transcript.reset(const []);
    _events = [];
    _key = null;
    _unsaved = false;
    _settledAt = 0;
    _touched = false;
    _pending = null;
    _turn = null;
    _again = null;
    _pendingMode = null;
    _commandsRevision = 0;
  }

  /// A new chat.
  AgentChatView _fresh({bool loading = false, bool connected = true, String? error}) => AgentChatView(
    backendId: _backend,
    transcript: _transcript,
    revision: ++_revision,
    loading: loading,
    connected: connected,
    error: error,
    conversation: _conversation,
  );

  /// [saved] takes the screen, with what memory kept of it, while the Host is
  /// asked for its session ([_open]).
  AgentChatView _shown(AgentConversation saved, {bool connected = true}) {
    _blank();
    final key = _key = '$_backend/${saved.sessionId}';
    final kept = _cache.peek(_hostKey, key);
    if (kept != null && kept.isNotEmpty) _take(kept);
    return AgentChatView(
      backendId: _backend,
      transcript: _transcript,
      revision: ++_revision,
      saved: saved,
      opening: true,
      loading: _events.isEmpty,
      connected: connected,
      conversation: _conversation,
    );
  }

  void _take(List<AgentEvent> events) {
    _transcript.reset(events);
    _events = events;
    _settledAt = events.length;
    _touched = false;
    _commandsRevision = _transcript.commandsRevision;
    // Kept, not attached: whatever it was doing when it was kept, it shows at rest.
    _rest();
  }

  /// What the disk kept of the conversation on its way, unless the Host has
  /// answered first.
  Future<void> _fill(int generation) async {
    final key = _key;
    if (key == null || _events.isNotEmpty) return;
    final kept = await _cache.read(_hostKey, key);
    if (!ref.mounted || generation != _generation || key != _key) return;
    if (kept == null || kept.isEmpty || _events.isNotEmpty || state.session != null) return;
    _take(kept);
    state = _view(opening: state.opening, waking: state.waking, error: state.error, retryable: state.retryable);
  }

  /// The conversation this engine was last on, back on screen: attached where
  /// it still runs, else asleep.
  Future<void> _restore(AgentChannel channel, int generation) async {
    final backend = _backend;
    final name = _keyPref(_host, backend);
    if (!_recalled.containsKey(name)) {
      try {
        final stored = (await SharedPreferences.getInstance()).getString(name);
        _recalled.putIfAbsent(name, () => _decode(stored, backend));
      } catch (_) {
        // No preferences here, or an unreadable value: nothing is remembered.
      }
    }
    if (!ref.mounted || generation != _generation || !identical(channel, _channel)) return;
    final saved = _recalled[name];
    if (saved == null) {
      if (state.loading) state = _view();
      return;
    }
    if (state.saved != saved) state = _shown(saved);
    // Asleep with nothing kept to show is a new chat: it is in the list still.
    await _open(saved, generation, wake: _Wake.never, quiet: true);
  }

  static AgentConversation? _decode(String? stored, String backend) {
    if (stored == null || stored.isEmpty) return null;
    if (!stored.startsWith('{')) {
      // From before the folder and title were kept beside it: the session's key.
      final prefix = '$backend/';
      return stored.startsWith(prefix) ? (sessionId: stored.substring(prefix.length), cwd: '', title: '') : null;
    }
    final map = jsonDecode(stored) as Map;
    final id = map['sessionId'];
    if (id is! String || id.isEmpty) return null;
    return (sessionId: id, cwd: map['cwd'] as String? ?? '', title: map['title'] as String? ?? '');
  }

  Future<void> _remember(AgentConversation? saved) async {
    final name = _keyPref(_host, _backend);
    if (_recalled.containsKey(name) && _recalled[name] == saved) return;
    _recalled[name] = saved;
    try {
      final prefs = await SharedPreferences.getInstance();
      saved == null
          ? await prefs.remove(name)
          : await prefs.setString(
              name,
              jsonEncode({'sessionId': saved.sessionId, 'cwd': saved.cwd, 'title': saved.title}),
            );
    } catch (_) {}
  }

  /// [session] as its list would name it, to open it again.
  AgentConversation _conversationOf(AgentLiveSession session) {
    final known = _recalled[_keyPref(_host, _backend)];
    final same = known != null && known.sessionId == session.sessionId;
    final title = _transcript.title;
    return (
      sessionId: session.sessionId,
      // The folder it was opened from: where the agent keeps it.
      cwd: same && known.cwd.isNotEmpty ? known.cwd : session.cwd,
      title: title != null && title.isNotEmpty ? title : session.title ?? (same ? known.title : ''),
    );
  }

  /// [saved]'s session where it runs on the Host; null where it does not (the
  /// ordinary answer for a conversation left a while ago).
  Future<AgentAttachment?> _attach(AgentChannel channel, AgentConversation saved) async {
    try {
      return await channel.attach('$_backend/${saved.sessionId}');
    } on DshRemoteException catch (error) {
      if (!_notLive(error)) rethrow;
      return null;
    }
  }

  /// [saved]'s recent history without starting its agent; null where the
  /// Host has none to give (an agent that keeps no readable history, an older
  /// Host, a file it cannot read), and the conversation is resumed instead.
  Future<AgentSessionPreview?> _preview(AgentChannel channel, AgentConversation saved) async {
    try {
      return await channel.preview(_backend, saved.sessionId, cwd: saved.cwd.isEmpty ? null : saved.cwd);
    } catch (_) {
      return null;
    }
  }

  /// Starts [saved]'s agent again on the Host, with its history.
  Future<AgentAttachment> _resume(AgentChannel channel, AgentConversation saved, {String? mode}) =>
      channel.resume(_backend, saved.sessionId, cwd: saved.cwd.isEmpty ? null : saved.cwd, lang: _lang, mode: mode);

  /// Settles [saved] on screen: attached where it runs on the Host; where it
  /// does not, asleep with what the phone kept of it, or resumed as [wake]
  /// says. False when that failed: the screen says why, unless another
  /// conversation has taken it meanwhile. [quiet]: with nothing to show (not
  /// running and nothing kept, or gone from the Host) it is a new chat
  /// without a word.
  Future<bool> _open(AgentConversation saved, int generation, {required _Wake wake, bool quiet = false}) async {
    final channel = _channel;
    if (channel == null) return false;
    // What the disk kept of it says whether its history has to be fetched.
    final filling = _fill(generation);
    try {
      var attachment = await _attach(channel, saved);
      if (attachment == null) {
        await filling;
        if (!ref.mounted || !identical(channel, _channel) || generation != _generation) return false;
        if (wake == _Wake.never || (wake == _Wake.unlessKept && _events.isNotEmpty)) {
          if (_events.isEmpty && quiet) {
            _conversation++;
            _blank();
            state = _fresh();
            unawaited(_remember(null));
          } else {
            _sleep(saved);
          }
          return true;
        }
        if (wake == _Wake.unlessKept) {
          // Nothing kept of it: the Host reads its history off the disk, and
          // its agent stays asleep until there is something to tell it.
          final preview = await _preview(channel, saved);
          if (!ref.mounted || !identical(channel, _channel) || generation != _generation) return false;
          if (preview != null && preview.events.isNotEmpty) {
            _take(List.of(preview.events));
            _unsaved = true;
            _sleep(saved);
            _save();
            return true;
          }
        }
        if (_events.isNotEmpty && !state.waking) state = _view(opening: true, waking: true);
        attachment = await _resume(channel, saved, mode: _pendingMode);
      }
      if (!ref.mounted || !identical(channel, _channel)) return false;
      // An older open of the conversation the screen still waits for will do.
      if (generation != _generation && !(state.session == null && state.saved?.sessionId == saved.sessionId)) {
        _letGo(channel, attachment);
        return false;
      }
      final pendingMode = _pendingMode;
      _adopt(attachment);
      if (pendingMode != null && state.mode != pendingMode) await setMode(pendingMode);
      return true;
    } catch (error) {
      if (!ref.mounted || !identical(channel, _channel) || generation != _generation) return false;
      _openFailed(saved, error, wake: wake, quiet: quiet);
      return false;
    }
  }

  /// [saved] does not run on the Host: it stays on screen as the phone has it.
  void _sleep(AgentConversation saved) {
    _rest();
    _again = null;
    state = _view(session: null, saved: saved, connected: true);
  }

  /// Starts the asleep conversation's agent again without a message (its
  /// whole history comes with it).
  Future<void> wake() async {
    final saved = state.saved;
    if (saved == null || state.session != null || state.opening) return;
    state = _view(opening: true, waking: true, loading: true);
    await _open(saved, _generation, wake: _Wake.always);
  }

  /// An answer nobody waits for any more: its attachment goes back.
  void _letGo(AgentChannel channel, AgentAttachment attachment) {
    final key = attachment.session.key;
    if (key != state.conversationKey) unawaited(channel.detach(key).catchError((_) {}));
  }

  void _openFailed(AgentConversation saved, Object error, {required _Wake wake, required bool quiet}) {
    // What shows of it is no longer moving.
    _rest();
    switch (_problemOf(error)) {
      case final problem && (_Problem.offline || _Problem.timeout):
        // Still wanted: it stays remembered and is tried again.
        _again = () => _open(saved, _generation, wake: wake);
        final late = problem == _Problem.timeout;
        state = _view(
          session: null,
          saved: saved,
          connected: false,
          error: late ? appL10n.agentOpenTimeout : null,
          retryable: late,
        );
        if (!_reattaching) _retry(const Duration(seconds: 2));
      case _Problem.gone:
        unawaited(_remember(null));
        _cache.drop(_hostKey, '$_backend/${saved.sessionId}');
        if (_events.isEmpty) {
          _conversation++;
          _blank();
          state = _fresh(error: quiet ? null : appL10n.agentOpenGone);
        } else {
          // Still there to read; a new chat is the way on.
          state = _view(session: null, saved: saved, connected: true, error: appL10n.agentOpenGone);
        }
      default:
        _again = () => _open(saved, _generation, wake: wake);
        state = _view(session: null, saved: saved, connected: true, error: _describe(error), retryable: true);
    }
  }

  /// The banner's 重试: the open that failed, again.
  Future<void> retry() async {
    final again = _again;
    if (again == null) return;
    state = _view(opening: true, loading: true);
    await again();
  }

  /// The app goes to the background: what is on screen is kept (it may not
  /// come back), and a conversation nothing is happening in lets go of its
  /// session, so the Host sees it idle and may close it. A running turn, or
  /// one waiting for an answer, stays attached: its events keep coming.
  void _park() {
    if (!ref.mounted) return;
    _save();
    unawaited(_cache.flush());
    final session = state.session;
    final channel = _channel;
    if (session == null || channel == null || _parked || !state.connected) return;
    if (_transcript.running || _pending != null || state.approvals.isNotEmpty || state.questions.isNotEmpty) return;
    _parked = true;
    _retryTimer?.cancel();
    unawaited(channel.detach(session.key).catchError((_) {}));
  }

  void _adopt(AgentAttachment attachment) {
    final session = attachment.session;
    _turn = session.turn;
    // The log already on screen (kept from last time) changes nothing there,
    // and is in the cache as it is.
    if (_touched || _key != session.key || !_sameLog(_events, attachment.events)) {
      _transcript.reset(attachment.events);
      _touched = false;
      _unsaved = true;
    }
    _reconcileRunning(attachment.events);
    _events = List.of(attachment.events);
    _settledAt = _events.length;
    _key = session.key;
    _again = null;
    _pendingMode = null;
    _commandsRevision = _transcript.commandsRevision;
    if (attachment.capabilities.mode case final mode?) _transcript.mode = mode;
    _transcript.syntheticBypass = attachment.capabilities.syntheticBypass;
    _settlePending();
    state = _view(session: session, saved: null, capabilities: attachment.capabilities, connected: true);
    unawaited(_remember(_conversationOf(session)));
    _save();
    // The agent's settings page offers what its sessions offer.
    unawaited(ref.read(agentChatDefaultsProvider(_backend).notifier).learn(attachment.capabilities));
  }

  /// Whether [a] and [b] are one log: as long, and alike at both ends.
  static bool _sameLog(List<AgentEvent> a, List<AgentEvent> b) {
    if (a.length != b.length || a.isEmpty) return false;
    for (var i = a.length - 1; i >= 0 && i >= a.length - 16; i--) {
      if (jsonEncode(a[i]) != jsonEncode(b[i])) return false;
    }
    return jsonEncode(a.first) == jsonEncode(b.first);
  }

  /// Hands the conversation's log to the cache, without the deltas its
  /// settled messages no longer need.
  void _save() {
    final key = _key;
    if (key == null || !_unsaved || _events.isEmpty) return;
    _events = settleAgentEvents(_events);
    _settledAt = _events.length;
    _unsaved = false;
    _cache.write(_hostKey, key, _events);
  }

  /// A conversation shown without its session does not run.
  void _rest() {
    if (_transcript.status == 'idle') return;
    _transcript.status = 'idle';
    _touched = true;
  }

  /// When a trimmed log lost `turn.start` while the Host still reports an
  /// active turn (and the tail did not end or idle the turn), keep running.
  void _reconcileRunning(List<AgentEvent> events) {
    if (_turn == null || _transcript.running || _explicitlyStopped(events)) return;
    _transcript.status = 'running';
    _touched = true;
  }

  static bool _explicitlyStopped(List<AgentEvent> events) {
    for (var i = events.length - 1; i >= 0; i--) {
      final event = events[i];
      if (event['parentCallId'] != null) continue;
      switch (event['type']) {
        case 'turn.end':
          return true;
        case 'session.status':
          final status = event['status'];
          return status != 'running' && status != 'requires-action';
        case 'turn.start' || 'assistant.attempt.start' || 'assistant.delta' || 'tool.call' || 'tool.output':
          return false;
      }
    }
    return false;
  }

  /// The session is gone from the Host (it ended there, or was closed to make
  /// room): the conversation stays, and the next message brings it back.
  void _ended() {
    final session = state.session;
    if (session == null) return;
    _transcript.status = 'disposed';
    _touched = true;
    _turn = null;
    state = _view(session: null, saved: _conversationOf(session));
    _save();
  }

  /// A session for the conversation on screen, to send into: its own, woken
  /// where it sleeps (never a new one in its place), else a new chat's.
  Future<void> _session(AgentChannel channel, int generation) async {
    final saved = state.saved;
    if (saved == null) return _create(channel, generation);
    final attachment = await _attach(channel, saved) ?? await _resume(channel, saved, mode: _pendingMode);
    if (!ref.mounted || !identical(channel, _channel)) throw const _Superseded();
    if (generation != _generation) {
      _letGo(channel, attachment);
      throw const _Superseded();
    }
    final pendingMode = _pendingMode;
    _adopt(attachment);
    if (pendingMode != null && state.mode != pendingMode) await setMode(pendingMode);
  }

  /// Opens a new session, set up as the agent's settings choose for new chats.
  Future<void> _create(AgentChannel channel, int generation) async {
    final defaults = await readAgentChatDefaults(_host, _backend);
    if (!ref.mounted || !identical(channel, _channel) || generation != _generation) throw const _Superseded();
    final attachment = await channel.create(_backend, cwd: _cwd(), lang: _lang, mode: defaults.mode);
    if (!ref.mounted || !identical(channel, _channel)) throw const _Superseded();
    if (generation != _generation) {
      // Nobody will ever talk to it: its process goes too.
      unawaited(channel.close(attachment.session.key).catchError((_) {}));
      throw const _Superseded();
    }
    _adopt(attachment);
    bool differs(List<AgentOption> options, String? current, String? pick) =>
        pick != null && pick != current && options.any((option) => option.id == pick);
    final caps = state.capabilities;
    final needMode =
        defaults.mode != null &&
        defaults.mode != state.mode &&
        (caps.modes.any((option) => option.id == defaults.mode) || agentModeIsBypass(defaults.mode));
    // Together: the first message waits for the slowest of them, not their sum.
    await Future.wait([
      () async {
        if (differs(caps.models, caps.model, defaults.model)) await setModel(defaults.model!);
        // After the model: its thinking levels are the ones that count.
        final now = state.capabilities;
        if (differs(now.efforts, now.effort, defaults.effort)) await setEffort(defaults.effort);
      }(),
      if (needMode) setMode(defaults.mode!),
    ]);
  }

  void _retry(Duration delay) {
    _retryTimer?.cancel();
    _retryTimer = Timer(delay, () async {
      // Away: the way back attaches.
      if (!ref.mounted || state.connected || _parked) return;
      if (!await _reattach() && ref.mounted) _retry(delay < const Duration(seconds: 30) ? delay * 2 : delay);
    });
  }

  /// Whether the conversation is attached again where it runs (or there is
  /// none to attach): after the socket dropped, or the app was away. It is
  /// not woken for this: where it no longer runs, it sleeps.
  Future<bool> _reattach() => _attaching ??= _attachAgain().whenComplete(() => _attaching = null);

  Future<bool> _attachAgain() async {
    if ((state.connected && !_parked) || _channel == null) return true;
    _parked = false;
    final session = state.session;
    final shown = session == null ? state.saved : _conversationOf(session);
    if (shown == null) {
      // A new chat holds nothing on the Host: the next request connects.
      state = _view(opening: state.opening, connected: true);
      return true;
    }
    _reattaching = true;
    try {
      if (await _open(shown, _generation, wake: _Wake.never)) return true;
    } finally {
      _reattaching = false;
    }
    if (!ref.mounted) return true;
    // An answer from the Host, even a refusal, is not a lost connection; a
    // lost one is tried again, whoever asked.
    if (!state.connected && !(_retryTimer?.isActive ?? false)) _retry(const Duration(seconds: 2));
    return state.connected;
  }

  void _cancelFlush() {
    _flushTimer?.cancel();
    _flushTimer = null;
  }

  void _scheduleFlush() {
    _flushTimer ??= Timer(_streamBatchWindow, () {
      _flushTimer = null;
      if (ref.mounted) state = _view(stopping: state.stopping && _transcript.running);
    });
  }

  static bool _isStreamDelta(AgentEvent event) => switch (event['type']) {
    'assistant.delta' || 'tool.output' || 'task.output' => true,
    _ => false,
  };

  void _onPush(AgentChannelPush push) {
    switch (push) {
      case AgentEventsPush(:final key, :final events, :final turn, :final reset) when key == state.session?.key:
        final wasRunning = _transcript.running;
        _turn = turn;
        if (reset) {
          _transcript.reset(events);
          _touched = false;
          _reconcileRunning(events);
          _events = List.of(events);
          _settledAt = _events.length;
        } else {
          _transcript.apply(events);
          _events.addAll(events);
        }
        _unsaved = true;
        final hadPending = _pending != null;
        _settlePending();
        final pendingSettled = hadPending && _pending == null;
        var hasToast = false;
        for (final toast in _transcript.takeToasts()) {
          hasToast = true;
          _toasts.add(toast.text);
        }
        final commandsChanged = _transcript.commandsRevision != _commandsRevision;
        final stopping = state.stopping && _transcript.running;
        // Coalesce bursty streaming deltas so fast output does not rebuild the
        // transcript on every socket frame; flush immediately for structural or
        // terminal events.
        final pureDelta =
            !reset &&
            events.isNotEmpty &&
            events.every(_isStreamDelta) &&
            wasRunning == _transcript.running &&
            _transcript.running &&
            !pendingSettled &&
            !hasToast &&
            !commandsChanged &&
            stopping == state.stopping &&
            state.error == null &&
            !state.opening &&
            !state.loading &&
            !state.waking;
        if (pureDelta) {
          _scheduleFlush();
        } else {
          state = _view(stopping: stopping);
        }
        if (!_transcript.running) {
          // A turn ended, or a fact arrived between turns (the title): kept.
          _save();
          unawaited(_remember(_conversationOf(state.session!)));
          if (_idle != null && !_idle!.isCompleted) _idle!.complete();
        } else if (_events.length - _settledAt > 4096) {
          _events = settleAgentEvents(_events);
          _settledAt = _events.length;
        }
        if (commandsChanged) {
          _commandsRevision = _transcript.commandsRevision;
          unawaited(_refreshCommands());
        }
      case AgentClosedPush(:final key) when key == state.session?.key:
        _ended();
      case AgentChannelDown():
        state = _view(opening: state.opening, loading: state.loading, connected: false);
        _retry(const Duration(seconds: 2));
      default:
        break;
    }
  }

  void _settlePending() {
    final pending = _pending;
    if (pending != null && _transcript.recorded(pending.requestId)) _pending = null;
  }

  AgentChatView _view({
    Object? session = _same,
    Object? saved = _same,
    AgentSessionCapabilities? capabilities,
    bool? connected,
    bool? opening,
    bool waking = false,
    bool? loading,
    bool? stopping,
    String? error,
    bool retryable = false,
  }) {
    _cancelFlush();
    return AgentChatView(
      backendId: _backend,
      transcript: _transcript,
      revision: ++_revision,
      pending: _pending,
      session: identical(session, _same) ? state.session : session as AgentLiveSession?,
      saved: identical(saved, _same) ? state.saved : saved as AgentConversation?,
      pendingMode: _pendingMode,
      capabilities: capabilities ?? state.capabilities,
      opening: opening ?? false,
      waking: waking && (opening ?? false),
      loading: (loading ?? false) && _events.isEmpty,
      stopping: stopping ?? false,
      connected: connected ?? state.connected,
      error: error,
      retryable: retryable && error != null,
      conversation: _conversation,
    );
  }

  String? _cwd() => ref.read(agentNewChatCwdProvider);

  /// Sends [text] with [images] (fitted to what the session takes, see
  /// [fitAgentImages]). While a turn runs it waits for that turn ([steer]:
  /// told at its next step instead). False only when it surely did not go
  /// out: the composer takes it back, as DSH's does.
  /// [images]: the composer's tray, pictures and files alike.
  Future<bool> send(String text, {bool steer = false, List<DraftAttachment> images = const []}) async {
    final channel = _channel;
    final trimmed = text.trim();
    if (channel == null || (trimmed.isEmpty && images.isEmpty) || _pending != null) return false;
    if (images.isEmpty && trimmed == '/login' && await _login(channel)) return true;
    final running = state.running;
    if (running && !state.queuesWhileRunning) {
      state = _view(error: appL10n.agentBackendBusy);
      return false;
    }
    final generation = _generation;
    if (!await _reattach()) {
      if (ref.mounted && generation == _generation) state = _view(error: appL10n.agentBackendOffline);
      return false;
    }
    if (!ref.mounted || generation != _generation) return false;
    final id = 'm${DateTime.now().microsecondsSinceEpoch.toRadixString(36)}${Random().nextInt(1 << 20)}';
    _pending = PendingPrompt(
      requestId: id,
      text: trimmed,
      time: DateTime.now(),
      mode: running ? (steer && state.steersWhileRunning ? SendMode.steer : SendMode.queue) : SendMode.now,
      attachments: images,
    );
    state = _view(opening: state.session == null, waking: state.saved != null);
    var submitted = false;
    try {
      // An asleep conversation wakes first: the message goes into its own session.
      if (state.session == null) await _session(channel, generation);
      final key = state.session!.key;
      final shots = [
        for (final draft in images)
          if (draft.isImage) draft,
      ];
      final pictures = shots.isEmpty ? const <AgentInputImage>[] : await _fit(shots);
      // Files go into the session's folder on the Host; the message names them.
      final files = [
        for (final draft in images)
          if (!draft.isImage) await channel.putFile(key, draft.name, draft.bytes),
      ];
      Future<AgentSubmitReceipt> submit(String key) => channel.submit(
        key,
        withUploadedFiles(trimmed, files),
        clientMessageId: id,
        // The Host runs an ACP agent's follow-up at once when nothing is in its
        // way, so a turn that began meanwhile cannot refuse it.
        placement: !state.steersWhileRunning && state.capabilities.queues
            ? 'followup'
            : running
            ? (steer ? 'steer' : 'followup')
            : 'turn',
        images: pictures,
      );
      AgentSubmitReceipt receipt;
      try {
        submitted = true;
        receipt = await submit(key);
      } on DshRemoteException catch (error) {
        if (!_notLive(error)) rethrow;
        // The Host closed it meanwhile (to make room): it never got the
        // message. Woken, then sent.
        submitted = false;
        if (!ref.mounted || generation != _generation) return false;
        _ended();
        state = _view(opening: true, waking: true);
        await _session(channel, generation);
        submitted = true;
        receipt = await submit(state.session!.key);
      }
      if (!receipt.accepted) {
        _pending = null;
        state = _view(error: receipt.reason ?? appL10n.agentBackendBusy);
        return false;
      }
      if (running) {
        // A queued message shows in the backend's own queue from here.
        _pending = null;
        state = _view();
      }
      return true;
    } on _Superseded {
      // Another conversation has the screen: this message was not for it.
      return false;
    } on AgentImageProblem catch (problem) {
      _pending = null;
      state = _view(error: problem.message);
      return false;
    } catch (error) {
      // An unknown outcome stays unknown: the bubble goes, nothing is resent
      // (true: it may have gone). Failing before that, the draft comes back.
      if (!ref.mounted || generation != _generation) return submitted;
      _pending = null;
      if (_notLive(error)) _ended();
      if (state.session == null) _rest();
      final unsure =
          submitted &&
          switch (_problemOf(error)) {
            _Problem.unsure || _Problem.timeout || _Problem.offline => true,
            _ => false,
          };
      state = _view(error: unsure ? appL10n.agentSubmitUnsure : _describe(error));
      return submitted;
    }
  }

  /// [images] as the open session takes them.
  Future<List<AgentInputImage>> _fit(List<DraftAttachment> images) async {
    final limits = state.capabilities.imageLimits;
    if (limits == null) throw AgentImageProblem(appL10n.agentImagesUnsupported(_label));
    return fitAgentImages(images, limits);
  }

  /// The agent's name, as the Host lists it.
  String get _label =>
      ref.read(agentBackendsProvider).value?.backends.where((b) => b.id == _backend).firstOrNull?.label ?? _backend;

  /// `/login` runs the backend's own sign-in (its steps arrive as a card)
  /// instead of going to the model; false when the backend has none.
  Future<bool> _login(AgentChannel channel) async {
    try {
      if (state.session == null) {
        if (!await _reattach()) return false;
        state = _view(opening: true, waking: state.saved != null);
        await _session(channel, _generation);
      }
      if (!state.capabilities.login) return false;
      unawaited(
        channel.login(state.session!.key).catchError((Object error) {
          if (ref.mounted) state = _view(error: _describe(error));
        }),
      );
    } on _Superseded {
      return true;
    } catch (error) {
      if (ref.mounted) state = _view(error: _describe(error));
    }
    return true;
  }

  Future<void> stop() async {
    final key = state.session?.key;
    if (key == null) return;
    state = _view(stopping: true);
    await _guard(() => _channel!.cancel(key, turn: _turn));
  }

  /// Stops the running turn, then starts a new one with [text] once it has
  /// ended (or after a few seconds, whatever the agent says).
  Future<bool> interruptAndSend(String text, {List<DraftAttachment> images = const []}) async {
    if (state.running) {
      final ended = Completer<void>();
      _idle = ended;
      await stop();
      await ended.future.timeout(const Duration(seconds: 8), onTimeout: () {});
      if (identical(_idle, ended)) _idle = null;
    }
    return send(text, images: images);
  }

  /// The banner's ×.
  void dismissError() {
    if (state.error != null) state = _view(opening: state.opening, loading: state.loading, stopping: state.stopping);
  }

  /// DSH's approval card answered: the backend's own option of that kind.
  Future<void> respond(ApprovalRequest request, ApprovalDecision decision, {String? message}) async {
    final kind = switch (decision) {
      ApprovalDecision.allowOnce => 'allow-once',
      _ => 'reject',
    };
    await _respond(request, kind, message: message);
  }

  Future<void> allowAlways(ApprovalRequest request, {String? optionId}) =>
      _respond(request, 'allow-always', optionId: optionId);

  /// Switches this conversation into its backend's bypass mode so subsequent
  /// tool calls run without prompting, settling [request] immediately (with an
  /// `allow-once` fallback for older Hosts). Returns null on success, or an
  /// error message if switching failed.
  Future<String?> allowForSession(ApprovalRequest request) async {
    final key = state.session?.key;
    final channel = _channel;
    if (key == null || channel == null) return null;
    final bypassMode = agentBypassModeFor(state.backendId, state.capabilities.modes);
    final error = await setMode(bypassMode);
    if (error != null) return error;
    if (!ref.mounted || state.session?.key != key) return null;
    // Updated Hosts settle parked permissions inside `setMode`; older Hosts do not.
    if (state.approvals.any((a) => a.eventId == request.eventId)) {
      final option = request.agentOptions.where((o) => o.kind == 'allow-once').firstOrNull;
      await _guard(() => channel.respondPermission(key, request.eventId, 'allow-once', optionId: option?.id));
    }
    return null;
  }

  Future<void> _respond(ApprovalRequest request, String kind, {String? optionId, String? message}) async {
    final key = state.session?.key;
    if (key == null) return;
    final option = optionId == null
        ? request.agentOptions.where((o) => o.kind == kind).firstOrNull
        : request.agentOptions.where((o) => o.id == optionId).firstOrNull;
    final fallback = kind == 'allow-always' && option == null ? 'allow-once' : kind;
    await _guard(() async {
      final already = await _channel!.respondPermission(
        key,
        request.eventId,
        fallback,
        optionId: option?.id,
        message: kind == 'reject' ? message : null,
      );
      if (already == null) return;
      _toasts.add(already.startsWith('allow') ? appL10n.agentAlreadyAllowed : appL10n.agentAlreadyRefused);
    });
  }

  Future<void> answer(UserQuestionRequest request, List<QuestionAnswer> answers) async {
    final key = state.session?.key;
    if (key == null) return;
    final byId = {for (final answer in answers) answer.id: answer};
    await _guard(
      () => _channel!.answerQuestion(key, request.eventId, [
        for (final question in request.questions)
          (selected: byId[question.id]?.selected ?? const <String>[], custom: byId[question.id]?.custom),
      ]),
    );
  }

  Future<void> dismissQuestion(UserQuestionRequest request) async {
    final key = state.session?.key;
    if (key == null) return;
    await _guard(() => _channel!.answerQuestion(key, request.eventId, null));
  }

  // The transcript's value wins in the view, so a change shows at once.
  Future<void> setModel(String model) => _control((key) async {
    if (!await _channel!.setModel(key, model)) return;
    _transcript.model = model;
    state = _view(capabilities: state.capabilities.copyWith(model: model));
  });

  /// Stores a permission mode to apply when this asleep conversation wakes,
  /// without mutating global new-chat defaults.
  void setPendingMode(String? mode) {
    if (state.started || state.saved == null) return;
    _pendingMode = mode;
    state = _view(
      opening: state.opening,
      waking: state.waking,
      loading: state.loading,
      stopping: state.stopping,
      error: state.error,
      retryable: state.retryable,
    );
  }

  /// Switches the open session's permission mode. Returns null on success,
  /// or a user-facing error message when switching fails.
  Future<String?> setMode(String mode) async {
    final key = state.session?.key;
    final channel = _channel;
    if (key == null || channel == null) return null;
    try {
      final result = await channel.setMode(key, mode);
      if (!ref.mounted || state.session?.key != key) return null;
      _transcript.mode = result.mode;
      _transcript.syntheticBypass = result.synthetic;
      state = _view(
        capabilities: state.capabilities.copyWith(mode: result.mode, syntheticBypass: result.synthetic),
        stopping: state.stopping,
      );
      return null;
    } catch (error) {
      if (!ref.mounted) return null;
      if (_notLive(error)) _ended();
      final message = _describe(error);
      state = _view(error: message);
      return message;
    }
  }

  Future<void> setEffort(String? effort) => _control((key) async {
    await _channel!.setEffort(key, effort);
    _transcript.effort = effort;
    state = _view(capabilities: state.capabilities.copyWith(effort: effort));
  });

  Future<void> compact() => _control((key) => _channel!.compact(key));

  Future<void> init() => _control((key) => _channel!.init(key));

  /// What this session leaves for another agent (see [continueInAgent]).
  Future<AgentHandoff> handoff() => _channel!.handoff(state.session!.key);

  Future<void> stopTask(String taskId) => _control((key) => _channel!.stopTask(key, taskId));

  Future<String?> taskOutput(String taskId) async {
    final key = state.session?.key;
    if (key == null || _channel == null) return null;
    try {
      return await _channel!.taskOutput(key, taskId);
    } catch (_) {
      return null;
    }
  }

  Future<void> setGoal(String objective) => _control((key) => _channel!.setGoal(key, objective));
  Future<void> pauseGoal() => _control(_channel!.pauseGoal);
  Future<void> resumeGoal() => _control(_channel!.resumeGoal);
  Future<void> clearGoal() => _control(_channel!.clearGoal);

  Future<void> stopSubagent(String agentId) => _control((key) async => _channel!.stopSubagent(key, agentId));

  /// A page of a subagent's saved conversation, the newest without [before].
  Future<AgentSubagentPage?> subagentHistory(String agentId, {AgentSubagentPage? before}) async {
    final key = state.session?.key;
    if (key == null || _channel == null || !state.capabilities.subagentHistory) return null;
    try {
      return await _channel!.subagentHistory(key, agentId, before: before);
    } catch (_) {
      return null;
    }
  }

  Future<void> renameSession(String title) => _control((key) => _channel!.rename(key, title));

  /// Throws what the Host answers: the page says it beside the server.
  Future<void> reconnectMcp(String server) => _channel!.reconnectMcpServer(state.session!.key, server);
  Future<void> setMcpEnabled(String server, {required bool enabled}) =>
      _channel!.setMcpServerEnabled(state.session!.key, server, enabled: enabled);

  /// With what fills each part, where the agent can tell.
  Future<AgentContextUsage?> contextUsage() async {
    final key = state.session?.key;
    if (key == null || _channel == null || !state.capabilities.context) return null;
    try {
      return await _channel!.contextUsage(key, full: true);
    } catch (_) {
      return null;
    }
  }

  Future<Map<String, Object?>?> account() async {
    final key = state.session?.key;
    if (key == null || _channel == null || !state.capabilities.account) return null;
    try {
      return await _channel!.account(key);
    } catch (_) {
      return null;
    }
  }

  /// What the open session has loaded; null without one. Throws what the
  /// Host answers (an older one: `agent-backends/unknown-op`).
  Future<AgentInventory?> inventory() async {
    final key = state.session?.key;
    if (key == null || _channel == null) return null;
    return _channel!.inventory(key);
  }

  /// One of [inventory]'s instruction files, as the Host reads it.
  Future<String> instructionFile(String path) => _channel!.instructionFile(state.session!.key, path);

  Future<void> saveInstructionFile(String path, String text) =>
      _channel!.saveInstructionFile(state.session!.key, path, text);

  Future<List<int>?> image(String id) async {
    final key = state.session?.key;
    final connection = ref.read(agentBackendsConnectionProvider);
    if (key == null || connection == null) return null;
    try {
      return await connection.client.agentImage(key, id);
    } catch (_) {
      return null;
    }
  }

  Future<void> _refreshCommands() async {
    final key = state.session?.key;
    if (key == null || _channel == null) return;
    try {
      final commands = await _channel!.commands(key);
      if (!ref.mounted || key != state.session?.key) return;
      state = _view(
        capabilities: state.capabilities.copyWith(commands: commands),
        opening: state.opening,
        stopping: state.stopping,
        error: state.error,
        retryable: state.retryable,
      );
      if (commands.isNotEmpty) {
        unawaited(ref.read(agentChatDefaultsProvider(_backend).notifier).learnCommands(commands));
      }
    } catch (_) {}
  }

  Future<void> _control(Future<void> Function(String key) action) async {
    final key = state.session?.key;
    if (key == null || _channel == null) return;
    await _guard(() => action(key));
  }

  /// Leaves the session running on the Host and starts a new conversation.
  Future<void> newChat() async {
    final key = state.session?.key;
    _generation++;
    _save();
    _conversation++;
    _blank();
    state = _fresh(connected: state.connected);
    await _remember(null);
    if (key != null) await _guard(() => _channel!.detach(key), quiet: true);
  }

  /// Opens one of the backend's saved sessions: on screen at once, from what
  /// the phone kept of it. Attached where it runs on the Host; where it does
  /// not, it stays asleep, and its agent is only started here when the phone
  /// kept nothing of it (its history has to come from somewhere).
  Future<void> resume(AgentSessionSummary summary) async {
    final channel = _channel;
    if (channel == null) return;
    final here = summary.id == state.sessionId;
    // Already here (attached, or asleep with something to read), or on its way.
    if (here && (state.session != null || state.opening || _events.isNotEmpty)) return;
    final previous = state.session?.key;
    final generation = ++_generation;
    final saved = (sessionId: summary.id, cwd: summary.cwd, title: summary.title);
    if (here) {
      // Its last open failed: again, in place.
      _pending = null;
      state = _view(saved: saved, opening: true, loading: true);
    } else {
      _save();
      _conversation++;
      state = _shown(saved, connected: state.connected);
    }
    unawaited(_remember(saved));
    if (previous != null) unawaited(channel.detach(previous).catchError((_) {}));
    await _open(saved, generation, wake: _Wake.unlessKept);
  }

  Future<void> _guard(Future<void> Function() action, {bool quiet = false}) async {
    try {
      await action();
    } catch (error) {
      if (!ref.mounted) return;
      // Asked of a session the Host has closed meanwhile.
      if (_notLive(error)) _ended();
      if (!quiet) state = _view(error: _describe(error));
    }
  }

  static bool _notLive(Object error) => error is DshRemoteException && error.code == 'agent-backends/not-live';

  /// What went wrong, in the user's words; the Host's own where the App has none.
  String _describe(Object error) => switch (_problemOf(error)) {
    _Problem.tooMany => appL10n.agentOpenTooMany,
    _Problem.notInstalled => appL10n.agentOpenNotInstalled(_label),
    _Problem.signIn => appL10n.agentOpenSignIn(_label),
    _Problem.timeout => appL10n.agentOpenTimeout,
    _Problem.offline => appL10n.agentBackendOffline,
    _Problem.gone => appL10n.agentOpenGone,
    _Problem.ended => appL10n.agentSessionEnded,
    _Problem.unsure => appL10n.agentSubmitUnsure,
    _Problem.other => switch (error) {
      DshException(:final message) when message.isNotEmpty => message,
      _ => '$error',
    },
  };
}

/// What to do with a conversation that does not run on the Host: leave it
/// asleep, resume it only when the phone kept nothing of it to show, or
/// resume it.
enum _Wake { never, unlessKept, always }

/// Another conversation took the screen while this one's session was coming.
class _Superseded implements Exception {
  const _Superseded();
}

enum _Problem { tooMany, notInstalled, signIn, timeout, offline, gone, ended, unsure, other }

final _saysGone = RegExp(
  r'(找不到|未找到).*(会话|转录)|(session|thread|conversation|transcript)[^.]* not found|no conversation found',
  caseSensitive: false,
);
final _saysNotInstalled = RegExp(r'未安装|未找到|not installed|was not found|command not found|ENOENT', caseSensitive: false);
final _saysSignIn = RegExp(
  r'未登录|请先登录|not (logged|signed) in|log ?in required|sign in to|unauthori[sz]ed|authentication (failed|required)',
  caseSensitive: false,
);

/// What an error on the Host's agent channel amounts to. The Host names its
/// own refusals by code; an agent's own failure only has its words.
_Problem _problemOf(Object error) {
  if (error is DshRemoteException) {
    switch (error.code.substring(error.code.indexOf('/') + 1)) {
      case 'too-many-sessions':
        return _Problem.tooMany;
      case 'not-installed':
        return _Problem.notInstalled;
      case 'login-required':
        return _Problem.signIn;
      case 'not-found':
        return _Problem.gone;
      case 'not-live':
        return _Problem.ended;
      case 'submission-unknown':
        return _Problem.unsure;
      case 'failed' || 'agents-unavailable':
        final message = error.message;
        if (_saysGone.hasMatch(message)) return _Problem.gone;
        if (_saysNotInstalled.hasMatch(message)) return _Problem.notInstalled;
        if (_saysSignIn.hasMatch(message)) return _Problem.signIn;
    }
    return _Problem.other;
  }
  if (error is TimeoutException || (error is DshTransportException && error.message.contains('timed out'))) {
    return _Problem.timeout;
  }
  if (error is DshProtocolException) return _Problem.other;
  if (error is DshException || error is IOException) return _Problem.offline;
  return _Problem.other;
}

const _same = Object();

/// Why pictures could not go with an input, in the user's words.
class AgentImageProblem implements Exception {
  const AgentImageProblem(this.message);
  final String message;
}

/// The longest side a picture is sent at, however much more a session takes:
/// a model gains nothing past it.
const _agentImageSide = 2048;

/// Pictures smaller than this side are not worth sending: fewer of them must go.
const _agentImageMinSide = 512;

/// [images] as [limits] admit them: scaled down together, a step at a time,
/// until each is within the session's sides and pixels and all of them share
/// the bytes one input may carry. Throws [AgentImageProblem].
Future<List<AgentInputImage>> fitAgentImages(List<DraftAttachment> images, AgentImageLimits limits) async {
  if (images.length > limits.maxImagesPerMessage) {
    throw AgentImageProblem(appL10n.chatAttachmentLimit(limits.maxImagesPerMessage));
  }
  final share = min(limits.maxImageBytes, limits.maxMessageImageBytes ~/ max(1, images.length));
  var side = min(_agentImageSide, min(limits.maxImageDimension, sqrt(limits.maxImagePixels).floor()));
  while (true) {
    final fitted = <AgentInputImage>[];
    for (final image in images) {
      final shrunk = await shrinkImage(image.bytes, maxSide: side);
      if (shrunk == null) throw AgentImageProblem(appL10n.chatReadImageFailed);
      if (shrunk.bytes.length > share) break;
      fitted.add((mediaType: shrunk.mediaType, bytes: shrunk.bytes, name: image.name.length > 256 ? null : image.name));
    }
    if (fitted.length == images.length) return fitted;
    if (side <= _agentImageMinSide) throw AgentImageProblem(appL10n.agentImagesTooLarge);
    side = max(_agentImageMinSide, (side * 0.75).round());
  }
}

final agentChatProvider = NotifierProvider<AgentChatController, AgentChatView>(AgentChatController.new);

/// Text waiting for the agent composer (a handoff); the chat screen takes it once.
class AgentDraft extends Notifier<String?> {
  @override
  String? build() => null;

  void put(String? text) => state = text;
}

final agentDraftProvider = NotifierProvider<AgentDraft, String?>(AgentDraft.new);

/// Opens [backend] on a fresh chat with [text] in the composer; nothing is
/// sent until the user sends it.
Future<void> continueInAgent(WidgetRef ref, String backend, String text) async {
  final name = AgentChatController._keyPref(ref.read(activeHostProvider), backend);
  AgentChatController._recalled[name] = null;
  try {
    (await SharedPreferences.getInstance()).remove(name);
  } catch (_) {}
  ref.read(agentDraftProvider.notifier).put(text);
  await ref.read(agentBackendChoiceProvider.notifier).select(backend);
}
