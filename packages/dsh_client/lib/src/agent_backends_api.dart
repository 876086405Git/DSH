/// External agent backends on a Host — Claude Code, Codex and agents that
/// speak ACP (Antigravity, OpenCode, Gemini CLI…) — served by the bridge next
/// to DSH (`runtime/bridge/dsh-go-bridge/lib/agents/`).
///
/// * `GET /dsh-go/v1/agent-backends`: every backend with what detection found
///   on the Host, and the sessions running there ([AgentBackendsSnapshot]).
/// * `GET /dsh-go/v1/agent-backends/sessions`: a backend's saved sessions.
/// * `WS  /dsh-go/v1/agent-backends/channel`: open or attach a session, its
///   events ([AgentChannelPush]), input, cancel and decisions ([AgentChannel]).
/// * Remote carriers use `agentBackends/call` and the read-only
///   `agentBackends/watch` stream through the same [AgentChannel] API.
///
/// A session belongs to the Host, not to this socket: closing the channel
/// detaches, the turn keeps running, and attaching again returns its log.
/// Nothing here resends: an input whose answer was lost stays unknown.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'carrier.dart';
import 'connection.dart';
import 'errors.dart';
import 'hive/feed.dart';
import 'hive/node.dart';
import 'json.dart';
import 'mux.dart';
import 'peer_message.dart';
import 'hive/room.dart';
import 'session_api.dart';

part 'agent_backends_feeds.dart';
part 'agent_backends_remote.dart';
part 'agent_host_ops.dart';
part 'hive_watch.dart';

const agentBackendsPath = '/dsh-go/v1/agent-backends';
const agentBackendsChannelPath = '$agentBackendsPath/channel';
const agentBackendsCallEndpoint = 'agentBackends/call';
const agentBackendsWatchEndpoint = 'agentBackends/watch';
const agentBackendsImageEndpoint = 'agentBackends/image';

/// One backend as the Host sees it.
class AgentBackendInfo {
  const AgentBackendInfo({
    required this.id,
    required this.label,
    required this.acp,
    required this.installed,
    this.auth,
    this.version,
    this.hint,
    this.stale = false,
    this.loginInSession = false,
    this.installVersion,
    this.resumable = false,
    this.apiKey,
  });

  factory AgentBackendInfo.fromJson(Object? json) {
    final map = asMapOrEmpty(json);
    final id = asString(map['id']);
    if (id == null || id.isEmpty) throw const FormatException('agent-backends: backend without id');
    return AgentBackendInfo(
      id: id,
      label: asString(map['label']) ?? id,
      acp: map['kind'] == 'acp',
      installed: asBool(map['installed']) ?? false,
      auth: asString(map['auth']),
      version: asString(map['version']),
      hint: asString(map['hint']),
      stale: asBool(map['stale']) ?? false,
      loginInSession: asBool(map['loginInSession']) ?? false,
      installVersion: asString(asMapOrEmpty(map['install'])['version']),
      resumable: asBool(map['resumable']) ?? false,
      apiKey: map['apiKey'] == null ? null : AgentApiKey.fromJson(map['apiKey']),
    );
  }

  /// `claude`, `codex`, `acp:<agent>`.
  final String id;
  final String label;

  /// Reached through the generic ACP client rather than a native adapter.
  final bool acp;
  final bool installed;

  /// `ok` / `missing` / `unknown`, when detection could tell.
  final String? auth;
  final String? version;

  /// How to install or sign in, in the language the list was asked in.
  final String? hint;

  /// Installed, but older than the adapter supports.
  final bool stale;

  /// A missing sign-in can be done after the session opens.
  final bool loginInSession;

  /// The Host can install the missing component itself (the Claude SDK).
  final String? installVersion;
  final bool resumable;

  /// The API key new sessions run on instead of the account sign-in (no tail here).
  final AgentApiKey? apiKey;

  bool get signInMissing => auth == 'missing' && apiKey == null;
}

/// A session running on the Host.
/// The running turn a client saw, which a cancel names so it cannot stop a
/// later one.
typedef AgentTurnTarget = ({String instanceId, int turnToken});

AgentTurnTarget? _turnOf(JsonMap map) {
  final instanceId = asString(map['instanceId']);
  final token = asInt(asMap(map['activeTurn'])?['turnToken']);
  return instanceId == null || token == null ? null : (instanceId: instanceId, turnToken: token);
}

/// The Host's latest whole session report; replace it rather than adding it.
class AgentSessionCost {
  const AgentSessionCost({required this.amount, required this.currency, required this.source});

  static AgentSessionCost? fromJson(Object? json) {
    final map = asMapOrEmpty(json);
    final amount = asNum(map['amount']);
    final currency = asString(map['currency']);
    final source = asString(map['source']);
    if (amount == null || currency == null || source == null) return null;
    return AgentSessionCost(amount: amount, currency: currency, source: source);
  }

  final num amount;
  final String currency;
  final String source;
}

class AgentLiveSession {
  const AgentLiveSession({
    required this.key,
    required this.backendId,
    required this.sessionId,
    required this.cwd,
    required this.status,
    this.model,
    this.title,
    this.turn,
    this.cost,
    this.startedAt,
    this.lastActive,
    this.clients,
  });

  factory AgentLiveSession.fromJson(Object? json) {
    final map = asMapOrEmpty(json);
    return AgentLiveSession(
      key: asString(map['key']) ?? '',
      backendId: asString(map['backendId']) ?? '',
      sessionId: asString(map['sessionId']) ?? '',
      cwd: asString(map['cwd']) ?? '',
      status: asString(map['status']) ?? 'idle',
      model: asString(map['model']),
      title: asString(map['title']),
      turn: _turnOf(map),
      cost: AgentSessionCost.fromJson(map['cost']),
      startedAt: _instant(map['startedAt']),
      lastActive: _instant(map['lastActive']),
      clients: asInt(map['clients']),
    );
  }

  static DateTime? _instant(Object? ms) => switch (asInt(ms)) {
    final value? when value > 0 => DateTime.fromMillisecondsSinceEpoch(value),
    _ => null,
  };

  /// When its process started, when it last did anything, and how many
  /// observers are attached; null from a Host that does not say.
  final DateTime? startedAt;
  final DateTime? lastActive;
  final int? clients;

  /// The turn running when this was read.
  final AgentTurnTarget? turn;

  /// Null when the Host has no report, including older Hosts that omit it.
  final AgentSessionCost? cost;

  /// `<backendId>/<sessionId>`: the handle the channel addresses it by.
  final String key;
  final String backendId;
  final String sessionId;
  final String cwd;

  /// `idle` / `running` / `requires-action` / `disposed`.
  final String status;
  final String? model;
  final String? title;
}

class AgentBackendsSnapshot {
  const AgentBackendsSnapshot({required this.backends, required this.live});

  factory AgentBackendsSnapshot.fromJson(Object? json) {
    final map = asMapOrEmpty(json);
    return AgentBackendsSnapshot(
      backends: asListOrEmpty(map['backends']).map(AgentBackendInfo.fromJson).toList(growable: false),
      live: asListOrEmpty(map['live']).map(AgentLiveSession.fromJson).toList(growable: false),
    );
  }

  final List<AgentBackendInfo> backends;
  final List<AgentLiveSession> live;
}

/// How long the Host keeps an idle session nobody watches before ending it
/// (0: at once), and how many may be live together.
class AgentHostSettings {
  const AgentHostSettings({required this.idleMinutes, required this.maxLive, this.phone = false});

  factory AgentHostSettings.fromJson(Object? json) {
    final map = asMapOrEmpty(json);
    return AgentHostSettings(
      idleMinutes: asInt(map['idleMinutes']) ?? 10,
      maxLive: asInt(map['maxLive']) ?? 2,
      phone: asBool(map['phone']) ?? false,
    );
  }

  static const idleChoices = [0, 5, 10, 30, 60];

  final int idleMinutes;
  final int maxLive;

  /// The Host is this phone's own runtime.
  final bool phone;
}

/// A saved session of one backend (the resume list).
class AgentSessionSummary {
  const AgentSessionSummary({required this.id, required this.title, required this.cwd, this.updatedAt, this.model});

  factory AgentSessionSummary.fromJson(Object? json) {
    final map = asMapOrEmpty(json);
    return AgentSessionSummary(
      id: asString(map['id']) ?? '',
      title: asString(map['title']) ?? '',
      cwd: asString(map['cwd']) ?? '',
      updatedAt: asEpochMs(map['updatedAt']),
      model: asString(map['model']),
    );
  }

  final String id;
  final String title;
  final String cwd;
  final DateTime? updatedAt;
  final String? model;
}

/// A selectable option (a model, a mode, an effort level).
class AgentOption {
  const AgentOption({required this.id, required this.label, this.description});

  factory AgentOption.fromJson(Object? json) {
    final map = asMapOrEmpty(json);
    final id = asString(map['id']) ?? '';
    return AgentOption(id: id, label: asString(map['label']) ?? id, description: asString(map['description']));
  }

  final String id;
  final String label;
  final String? description;
}

/// A slash command the backend offers.
class AgentCommand {
  const AgentCommand({required this.name, this.description, this.argumentHint});

  factory AgentCommand.fromJson(Object? json) {
    final map = asMapOrEmpty(json);
    return AgentCommand(
      name: (asString(map['name']) ?? '').replaceFirst(RegExp(r'^/'), ''),
      description: asString(map['description']),
      argumentHint: asString(map['argumentHint']),
    );
  }

  final String name;
  final String? description;
  final String? argumentHint;
}

/// The pictures one input may carry, as the Host admits them (already within
/// what its channel can carry, which may be less than the backend takes).
class AgentImageLimits {
  const AgentImageLimits({
    required this.mediaTypes,
    required this.maxImageBytes,
    required this.maxMessageImageBytes,
    required this.maxImagesPerMessage,
    required this.maxImageDimension,
    required this.maxImagePixels,
  });

  /// Null without limits, or with any of them missing.
  static AgentImageLimits? fromJson(Object? json) {
    final map = asMap(json);
    if (map == null) return null;
    final bytes = asInt(map['maxImageBytes']);
    final total = asInt(map['maxMessageImageBytes']);
    final count = asInt(map['maxImagesPerMessage']);
    final side = asInt(map['maxImageDimension']);
    final pixels = asInt(map['maxImagePixels']);
    if (bytes == null || total == null || count == null || side == null || pixels == null) return null;
    return AgentImageLimits(
      mediaTypes: [for (final type in asListOrEmpty(map['mediaTypes'])) ?asString(type)],
      maxImageBytes: bytes,
      maxMessageImageBytes: total,
      maxImagesPerMessage: count,
      maxImageDimension: side,
      maxImagePixels: pixels,
    );
  }

  final List<String> mediaTypes;
  final int maxImageBytes;
  final int maxMessageImageBytes;
  final int maxImagesPerMessage;
  final int maxImageDimension;
  final int maxImagePixels;
}

/// A picture sent with an input; [bytes] are an image of [mediaType].
typedef AgentInputImage = ({String mediaType, List<int> bytes, String? name});

/// What one open session supports; anything absent is not offered.
class AgentSessionCapabilities {
  const AgentSessionCapabilities({
    this.permissions = false,
    this.questions = false,
    this.imageLimits,
    this.model,
    this.models = const [],
    this.mode,
    this.modes = const [],
    this.syntheticBypass = false,
    this.effort,
    this.efforts = const [],
    this.commands = const [],
    this.compact = false,
    this.init = false,
    this.context = false,
    this.tasks = false,
    this.account = false,
    this.login = false,
    this.queues = false,
    this.goals = false,
    this.subagents = false,
    this.subagentHistory = false,
    this.mcpReconnect = false,
    this.mcpToggle = false,
    this.rename = false,
    this.fork = false,
    this.rewind = false,
  });

  factory AgentSessionCapabilities.fromJson(Object? json) {
    final map = asMapOrEmpty(json);
    final models = asMap(map['models']);
    final modes = asMap(map['modes']);
    final effort = asMap(map['effort']);
    return AgentSessionCapabilities(
      permissions: asBool(map['permissions']) ?? false,
      questions: asBool(map['questions']) ?? false,
      imageLimits: AgentImageLimits.fromJson(map['images']),
      model: asString(models?['current']),
      models: asListOrEmpty(models?['options']).map(AgentOption.fromJson).toList(growable: false),
      mode: asString(modes?['current']) ?? asString(map['mode']),
      modes: asListOrEmpty(modes?['options']).map(AgentOption.fromJson).toList(growable: false),
      syntheticBypass: asBool(map['syntheticBypass']) ?? asBool(modes?['syntheticBypass']) ?? false,
      effort: asString(effort?['current']),
      efforts: asListOrEmpty(effort?['levels']).map(AgentOption.fromJson).toList(growable: false),
      commands: asListOrEmpty(map['commands']).map(AgentCommand.fromJson).toList(growable: false),
      compact: asBool(map['compact']) ?? false,
      init: asBool(map['init']) ?? false,
      context: asBool(map['context']) ?? false,
      tasks: asBool(map['tasks']) ?? false,
      account: asBool(map['account']) ?? false,
      login: asBool(asMap(map['auth'])?['login']) ?? false,
      queues: asBool(map['queues']) ?? false,
      goals: asBool(map['goals']) ?? false,
      subagents: asBool(map['subagents']) ?? false,
      subagentHistory: asBool(map['subagentHistory']) ?? false,
      mcpReconnect: asBool(map['mcpReconnect']) ?? false,
      mcpToggle: asBool(map['mcpToggle']) ?? false,
      rename: asBool(map['rename']) ?? false,
      fork: asBool(map['fork']) ?? false,
      rewind: asBool(map['rewind']) ?? false,
    );
  }

  final bool permissions;
  final bool questions;

  /// Null: the session takes no pictures.
  final AgentImageLimits? imageLimits;
  bool get images => imageLimits != null;

  /// Null when the backend cannot switch models (the model is its call).
  final String? model;
  final List<AgentOption> models;
  final String? mode;
  final List<AgentOption> modes;

  /// True when bypass runs via Host-side synthetic auto-approval rather than
  /// the backend's native bypass mode.
  final bool syntheticBypass;

  /// Reasoning effort; empty [efforts] when the model has no such knob.
  final String? effort;
  final List<AgentOption> efforts;
  final List<AgentCommand> commands;
  final bool compact;
  final bool init;
  final bool context;
  final bool tasks;
  final bool account;

  /// The backend runs its own sign-in (`/login`); its prompts arrive as questions.
  final bool login;

  /// Input sent while a turn runs waits for it (announced as `pending.changed`)
  /// instead of being refused. False from a Host too old to say.
  final bool queues;

  /// A goal can be set, paused, resumed and cleared ([AgentChannel.setGoal]).
  final bool goals;

  /// One subagent can be stopped ([AgentChannel.stopSubagent]); with
  /// [subagentHistory], its older transcript read ([AgentChannel.subagentHistory]).
  final bool subagents;
  final bool subagentHistory;

  /// MCP servers can be reconnected ([AgentChannel.reconnectMcpServer]; Codex
  /// reconnects them all) and turned on or off ([AgentChannel.setMcpServerEnabled]).
  final bool mcpReconnect;
  final bool mcpToggle;

  /// The session can be renamed ([AgentChannel.rename]).
  final bool rename;

  /// The backend can fork or rewind the session; the Host has no op for either yet.
  final bool fork;
  final bool rewind;

  bool get canSwitchModel => models.isNotEmpty;

  /// [effort] null clears it (the backend's default); omitted keeps it.
  AgentSessionCapabilities copyWith({
    String? model,
    String? mode,
    bool? syntheticBypass,
    Object? effort = _keep,
    List<AgentCommand>? commands,
  }) => AgentSessionCapabilities(
    permissions: permissions,
    questions: questions,
    imageLimits: imageLimits,
    model: model ?? this.model,
    models: models,
    mode: mode ?? this.mode,
    modes: modes,
    syntheticBypass: syntheticBypass ?? this.syntheticBypass,
    effort: identical(effort, _keep) ? this.effort : effort as String?,
    efforts: efforts,
    commands: commands ?? this.commands,
    compact: compact,
    init: init,
    context: context,
    tasks: tasks,
    account: account,
    login: login,
    queues: queues,
    goals: goals,
    subagents: subagents,
    subagentHistory: subagentHistory,
    mcpReconnect: mcpReconnect,
    mcpToggle: mcpToggle,
    rename: rename,
    fork: fork,
    rewind: rewind,
  );
}

/// How full the context is, by category when the backend can tell. The
/// other lists come only with the full detail, from a backend that itemizes.
class AgentContextUsage {
  const AgentContextUsage({
    required this.used,
    this.max,
    this.categories = const [],
    this.sections = const [],
    this.files = const [],
    this.skills = const [],
    this.tools = const [],
  });

  factory AgentContextUsage.fromJson(Object? json) {
    final map = asMapOrEmpty(json);
    List<({String name, int tokens})> items(String name) => [
      for (final c in asListOrEmpty(map[name]).map(asMapOrEmpty))
        (name: asString(c['name']) ?? '', tokens: asInt(c['tokens']) ?? 0),
    ];
    return AgentContextUsage(
      used: asInt(map['used']) ?? 0,
      max: asInt(map['max']),
      categories: items('categories'),
      sections: items('sections'),
      files: [
        for (final f in asListOrEmpty(map['files']).map(asMapOrEmpty))
          (path: asString(f['path']) ?? '', tokens: asInt(f['tokens']) ?? 0),
      ],
      skills: items('skills'),
      tools: [
        for (final t in asListOrEmpty(map['tools']).map(asMapOrEmpty))
          (name: asString(t['name']) ?? '', tokens: asInt(t['tokens']) ?? 0, server: asString(t['server'])),
      ],
    );
  }

  final int used;
  final int? max;
  final List<({String name, int tokens})> categories;

  /// System prompt sections.
  final List<({String name, int tokens})> sections;

  /// Instruction and memory files loaded for the folder.
  final List<({String path, int tokens})> files;
  final List<({String name, int tokens})> skills;

  /// [server] names an MCP tool's server; null for the agent's own tools.
  final List<({String name, int tokens, String? server})> tools;
}

/// An attached session: its identity, capabilities and the log so far.
class AgentAttachment {
  const AgentAttachment({required this.session, required this.capabilities, required this.events});

  factory AgentAttachment.fromJson(Object? json) {
    final map = asMapOrEmpty(json);
    final caps = AgentSessionCapabilities.fromJson(map['capabilities']);
    return AgentAttachment(
      session: AgentLiveSession.fromJson(map),
      capabilities: asBool(map['syntheticBypass']) == true && !caps.syntheticBypass
          ? caps.copyWith(syntheticBypass: true)
          : caps,
      events: asListOrEmpty(map['events']).map(asMapOrEmpty).toList(growable: false),
    );
  }

  final AgentLiveSession session;
  final AgentSessionCapabilities capabilities;

  /// The session's settled log plus whatever is still streaming, in order.
  final List<JsonMap> events;
}

/// A saved session's recent history as the Host's disk has it, read without
/// starting its agent.
class AgentSessionPreview {
  const AgentSessionPreview({required this.events, required this.hasEarlier});

  factory AgentSessionPreview.fromJson(Object? json) {
    final map = asMapOrEmpty(json);
    return AgentSessionPreview(
      events: asListOrEmpty(map['events']).map(asMapOrEmpty).toList(growable: false),
      hasEarlier: map['hasEarlier'] == true,
    );
  }

  /// The same events an attachment's log would begin with; the main thread
  /// only, and their images cannot be fetched until the session runs.
  final List<JsonMap> events;

  /// The session has older history the preview left out.
  final bool hasEarlier;
}

/// How a submission went. [dropped]: the backend is sure it never ran it.
class AgentSubmitReceipt {
  const AgentSubmitReceipt({required this.accepted, this.reason, this.dropped = false});

  factory AgentSubmitReceipt.fromJson(Object? json) {
    final map = asMapOrEmpty(json);
    return AgentSubmitReceipt(
      accepted: asBool(map['accepted']) ?? false,
      reason: asString(map['reason']),
      dropped: asBool(map['dropped']) ?? false,
    );
  }

  final bool accepted;
  final String? reason;
  final bool dropped;
}

/// Something the Host pushed on the channel.
sealed class AgentChannelPush {
  const AgentChannelPush();
}

/// New events of an attached session.
final class AgentEventsPush extends AgentChannelPush {
  const AgentEventsPush(this.key, this.events, {this.turn, this.cost, this.reset = false});
  final String key;
  final List<JsonMap> events;

  /// The turn running after these events (null: none).
  final AgentTurnTarget? turn;
  final AgentSessionCost? cost;

  /// [events] are the whole log again, not what came after the last ones.
  final bool reset;
}

/// The session ended on the Host (`ended`) or was closed (`closed`).
final class AgentClosedPush extends AgentChannelPush {
  const AgentClosedPush(this.key, this.reason);
  final String key;
  final String reason;
}

/// The socket went away: every attachment on it is gone, the sessions are not.
final class AgentChannelDown extends AgentChannelPush {
  const AgentChannelDown();
}

/// One connection to the Host's agent channel. Connects on first use; after
/// it drops, the next request connects again (attachments must be renewed).
class AgentChannel {
  /// [node]: links as this one instead of as a node of its own. Hosts linked to the same
  /// node reach each other through it.
  AgentChannel(this._connect, {HiveNode? node}) : _remote = null, _node = node;
  AgentChannel._viaRemote(DshClient client, {HiveNode? node})
    : _connect = null,
      _remote = _AgentRemoteChannel(client),
      _node = node {
    _remote!._onUnlinked = () {
      _linked = null;
      _linkedValue = null;
      _feeds.down();
    };
  }

  final Future<WebSocket> Function()? _connect;
  final _AgentRemoteChannel? _remote;
  final HiveNode? _node;
  final _pushes = StreamController<AgentChannelPush>.broadcast();
  final _installProgress = StreamController<AgentInstallProgress>.broadcast();
  final _pending = <int, Completer<Object?>>{};
  late final _feeds = _AgentFeeds((push) {
    if (!_closed) _remote == null ? _pushes.add(push) : _remote._pushes.add(push);
  }, _node);

  /// Whether the Host links as a node; asked once per connection, when a
  /// session is first read. False for good once an older Host has said no.
  Future<bool>? _linked;
  bool? _linkedValue;
  final _detachSeq = <String, int>{};
  Future<WebSocket>? _socket;
  var _nextId = 1;
  var _closed = false;

  Stream<AgentChannelPush> get pushes => _remote?.pushes ?? _pushes.stream;

  /// WS installation updates; Remote installs currently return only their final result.
  Stream<AgentInstallProgress> get installProgress => _installProgress.stream;

  Future<AgentBackendsSnapshot> list({String lang = 'zh', bool refresh = false}) async =>
      AgentBackendsSnapshot.fromJson(await request('list', {'lang': lang, 'refresh': refresh}));

  /// A null [cwd] starts in the Host's home folder.
  Future<AgentAttachment> create(String backend, {String? cwd, String lang = 'zh', String? mode}) =>
      _attachment('open', {
        'backend': backend,
        'target': {'kind': 'create', 'cwd': ?cwd},
        'lang': lang,
        'mode': ?mode,
      });

  Future<AgentAttachment> resume(String backend, String sessionId, {String? cwd, String lang = 'zh', String? mode}) =>
      _attachment('open', {
        'backend': backend,
        'target': {'kind': 'resume', 'sessionId': sessionId, 'cwd': ?cwd},
        'lang': lang,
        'mode': ?mode,
      });

  /// [sessionId]'s recent history without starting its agent. Null when the
  /// Host cannot read it: resuming it is the way to its history then. Throws
  /// `unsupported` for a backend that keeps no readable history.
  Future<AgentSessionPreview?> preview(String backend, String sessionId, {String? cwd, int? limit}) async {
    final result = await request('preview', {
      'backend': backend,
      'sessionId': sessionId,
      'cwd': ?cwd,
      'limit': ?limit,
    }, timeout: const Duration(seconds: 20));
    return result == null ? null : AgentSessionPreview.fromJson(result);
  }

  Future<AgentAttachment> attach(String key) => _attachment('attach', {'key': key});

  Future<void> detach(String key) async {
    _detachSeq[key] = (_detachSeq[key] ?? 0) + 1;
    _feeds.leave(key);
    await request('detach', {'key': key});
  }

  /// A session as [op] answers it: read as a feed where the Host links, else
  /// with its whole log in the answer.
  Future<AgentAttachment> _attachment(String op, Map<String, Object?> args) async {
    var linked = _linkedValue;
    if (linked == null) {
      final key = op == 'attach' ? asString(args['key']) : null;
      final seq = key == null ? null : _detachSeq[key];
      linked = await (_linked ??= _link());
      if (_closed) throw const DshClosedException('agent channel closed');
      if (key != null && _detachSeq[key] != seq) {
        throw const DshClosedException('agent attachment detached');
      }
    }
    if (!linked) return AgentAttachment.fromJson(await request(op, args));
    return _feeds.follow(asMapOrEmpty(await request(op, {...args, 'feed': true})), const Duration(seconds: 90));
  }

  Future<bool> _link() async {
    try {
      final bool ok;
      if (_remote case final remote?) {
        ok = await remote.link(_feeds);
      } else {
        final host = asString(asMap(await request('link', {'node': _feeds.node.id}))?['node']);
        if (host == null) {
          ok = false;
        } else {
          final socket = await _socket;
          if (socket == null) throw const DshTransportException('agent channel dropped');
          _feeds.linked(host, (frame) => socket.add(jsonEncode(frame)));
          ok = true;
        }
      }
      _linkedValue = ok;
      return ok;
    } on DshRemoteException {
      _linkedValue = false;
      return false; // a Host from before links
    } catch (_) {
      _linked = null;
      _linkedValue = null;
      rethrow;
    }
  }

  /// Ends the session on the Host (its process stops).
  Future<void> close(String key) => request('close', {'key': key});

  /// Ends every live session of [backend] (all backends when null), working
  /// ones too; how many there were.
  Future<int> closeAll({String? backend}) async =>
      asInt(asMapOrEmpty(await request('close-all', {'backend': ?backend}))['closed']) ?? 0;

  /// The Host's session limits; given a value, sets it first.
  Future<AgentHostSettings> settings({int? idleMinutes, int? maxLive}) async =>
      AgentHostSettings.fromJson(await request('settings', {'idleMinutes': ?idleMinutes, 'maxLive': ?maxLive}));

  /// [placement] while a turn runs: `steer` (told at its next step) or
  /// `followup` (after it); `turn` when idle. [images] must already be within
  /// the session's [AgentImageLimits]; the Host refuses the input otherwise.
  Future<AgentSubmitReceipt> submit(
    String key,
    String text, {
    required String clientMessageId,
    String placement = 'turn',
    List<AgentInputImage> images = const [],
  }) async => AgentSubmitReceipt.fromJson(
    await request('submit', {
      'key': key,
      'input': {
        'text': text,
        'clientMessageId': clientMessageId,
        if (images.isNotEmpty)
          'images': [
            for (final image in images)
              {'mediaType': image.mediaType, 'base64': base64Encode(image.bytes), 'name': ?image.name},
          ],
      },
      'placement': placement,
    }),
  );

  /// Stops [turn] (the one this client saw running); a turn that has
  /// already ended is left alone. Throws when the Host could not confirm the
  /// cancellation; a confirmed one still ends with the turn's own `turn.end`.
  Future<void> cancel(String key, {AgentTurnTarget? turn}) async {
    final receipt = asMapOrEmpty(
      await request('cancel', {
        'key': key,
        if (turn != null) 'target': {'instanceId': turn.instanceId, 'turnToken': turn.turnToken},
      }),
    );
    final outcome = asString(receipt['outcome']);
    if (outcome != 'unknown' && outcome != 'failed') return;
    throw DshRemoteException(
      outcome == 'unknown' ? 'agent-backends/cancel-result-unknown' : 'agent-backends/cancel-failed',
      asString(asMap(receipt['error'])?['message']) ?? 'The Host reported the cancellation as $outcome',
      receipt,
    );
  }

  /// [decision]: `allow-once`, `allow-always` (with the backend's [optionId]
  /// when it offers several) or `reject`.
  /// Null when this answer was the first; else the outcome another client's had.
  Future<String?> respondPermission(
    String key,
    String requestId,
    String decision, {
    String? optionId,
    String? message,
  }) async {
    final trimmed = message?.trim();
    final result = await request('permission', {
      'key': key,
      'requestId': requestId,
      'decision': {
        'kind': decision,
        'optionId': ?optionId,
        if (trimmed != null && trimmed.isNotEmpty) 'message': trimmed,
      },
    });
    return asString(asMap(result)?['already']);
  }

  /// One answer per question, in order (labels picked, free text); null
  /// cancels the ask.
  Future<void> answerQuestion(String key, String requestId, List<({List<String> selected, String? custom})>? answers) =>
      request('question', {
        'key': key,
        'requestId': requestId,
        'answers': answers == null
            ? null
            : {
                'answers': [
                  for (final answer in answers) {'selected': answer.selected, 'custom': ?answer.custom},
                ],
              },
      });

  /// Whether the switch happened; the backend may refuse.
  Future<bool> setModel(String key, String model) async =>
      asMapOrEmpty(await request('model', {'key': key, 'model': model}))['kind'] == 'switched';

  /// Switches permission mode and returns the effective mode plus whether the
  /// Host enabled synthetic auto-approval fallback (defaults for older Hosts).
  Future<({String mode, bool synthetic})> setMode(String key, String mode) async {
    final reply = asMap(await request('mode', {'key': key, 'mode': mode}));
    return (
      mode: asString(reply?['mode']) ?? mode,
      synthetic: asBool(reply?['synthetic']) ?? asBool(reply?['syntheticBypass']) ?? false,
    );
  }

  /// Null goes back to the backend's default.
  Future<void> setEffort(String key, String? effort) => request('effort', {'key': key, 'effort': effort});

  Future<void> compact(String key) => request('compact', {'key': key}, timeout: const Duration(minutes: 5));

  Future<void> init(String key) => request('init', {'key': key});

  Future<AgentHandoff> handoff(String key) async => AgentHandoff.fromJson(await request('handoff', {'key': key}));

  /// Runs the backend's sign-in; resolves once the user has finished or left it.
  Future<void> login(String key) =>
      request('auth', {'key': key, 'action': 'login'}, timeout: const Duration(minutes: 15));

  /// [full]: every section, file, skill and tool too, where the backend itemizes them.
  Future<AgentContextUsage> contextUsage(String key, {bool full = false}) async =>
      AgentContextUsage.fromJson(await request('context', {'key': key, if (full) 'detail': 'full'}));

  /// Sets or replaces the goal; the agent reports it back as goal events.
  Future<void> setGoal(String key, String objective, {int? tokenBudget}) =>
      request('goal', {'key': key, 'action': 'set', 'objective': objective, 'tokenBudget': ?tokenBudget});

  Future<void> pauseGoal(String key) => request('goal', {'key': key, 'action': 'pause'});

  Future<void> resumeGoal(String key) => request('goal', {'key': key, 'action': 'resume'});

  Future<void> clearGoal(String key) => request('goal', {'key': key, 'action': 'clear'});

  /// Whether the backend took the stop; false when it did not know [agentId].
  Future<bool> stopSubagent(String key, String agentId) async =>
      asBool(asMapOrEmpty(await request('subagent-stop', {'key': key, 'agentId': agentId}))['stopped']) ?? false;

  /// The newest page of [agentId]'s own transcript, or with [before] the
  /// [count] messages older than that page.
  Future<AgentSubagentPage> subagentHistory(
    String key,
    String agentId, {
    AgentSubagentPage? before,
    int count = 400,
  }) async => AgentSubagentPage.fromJson(
    await request('subagent-history', {
      'key': key,
      'agentId': agentId,
      if (before != null)
        'window': {'count': count, 'skipFromStart': before.skippedFromStart, 'sourceCursor': ?before.sourceCursor},
    }),
  );

  Future<void> reconnectMcpServer(String key, String server) =>
      request('mcp-reconnect', {'key': key, 'server': server});

  Future<void> setMcpServerEnabled(String key, String server, {required bool enabled}) =>
      request('mcp-toggle', {'key': key, 'server': server, 'enabled': enabled});

  /// The new title comes back as a `session.title` event.
  Future<void> rename(String key, String title) => request('rename', {'key': key, 'title': title});

  Future<void> stopTask(String key, String taskId) => request('task-stop', {'key': key, 'taskId': taskId});

  Future<String?> taskOutput(String key, String taskId) async =>
      asString(asMapOrEmpty(await request('task-output', {'key': key, 'taskId': taskId}))['text']);

  Future<JsonMap> account(String key) async => asMapOrEmpty(await request('account', {'key': key}));

  Future<AgentInventory> inventory(String key) async =>
      AgentInventory.fromJson(await request('inventory', {'key': key}));

  /// One of [inventory]'s instruction files; empty when it does not exist yet.
  Future<String> instructionFile(String key, String path) async =>
      asString(asMapOrEmpty(await request('instruction-file', {'key': key, 'path': path}))['text']) ?? '';

  Future<void> saveInstructionFile(String key, String path, String text) =>
      request('instruction-file-save', {'key': key, 'path': path, 'text': text});

  /// Puts a file into the session's folder on the Host (its `.dsh-go/uploads`)
  /// and returns its path there, for the agent to read. Sent in chunks a
  /// channel frame carries.
  Future<String> putFile(String key, String name, Uint8List bytes) async {
    const chunk = 2 * 1024 * 1024;
    String? upload;
    for (var at = 0; ; at += chunk) {
      final end = math.min(at + chunk, bytes.length);
      final more = end < bytes.length;
      final reply = asMapOrEmpty(
        await request('put-file', {
          'key': key,
          'name': name,
          'data': base64Encode(Uint8List.sublistView(bytes, at, end)),
          'upload': ?upload,
          if (more) 'more': true,
        }),
      );
      if (!more) return asString(reply['path']) ?? '';
      upload = asString(reply['upload']);
    }
  }

  Future<List<AgentCommand>> commands(String key) async => asListOrEmpty(
    asMapOrEmpty(await request('commands', {'key': key}))['commands'],
  ).map(AgentCommand.fromJson).toList(growable: false);

  /// Polls explicitly; the client does not start a login or repeat it on reconnect.
  Future<AgentBackendAuthView> backendAuthStatus(String backend, {String? loginId}) async =>
      AgentBackendAuthView.fromJson(
        await request('auth', {'backend': backend, 'action': 'status', 'loginId': ?loginId}),
      );

  /// [force] signs the current account out first (switching accounts); without it a signed-in CLI refuses.
  /// For an agent that takes many services (pi): [provider] is the one to connect, [type] `oauth` (its
  /// account sign-in) or `api_key`.
  Future<AgentBackendAuthView> loginBackend(
    String backend, {
    bool force = false,
    String? provider,
    String? type,
  }) async => AgentBackendAuthView.fromJson(
    await request('auth', {
      'backend': backend,
      'action': 'login',
      if (force) 'force': true,
      'provider': ?provider,
      'type': ?type,
    }),
  );

  /// Forgets what the Host stored for [provider] (pi); an environment variable on the Host stays.
  Future<AgentBackendAuthView> logoutBackendProvider(String backend, String provider) async =>
      AgentBackendAuthView.fromJson(
        await request('auth', {'backend': backend, 'action': 'logout', 'provider': provider}),
      );

  Future<AgentBackendAuthView> cancelBackendLogin(String backend, String loginId) async =>
      AgentBackendAuthView.fromJson(
        await request('auth', {'backend': backend, 'action': 'cancel', 'loginId': loginId}),
      );

  /// Hands a login waiting for `input: 'code'` what the user brought back from the browser
  /// (agy: the code or the whole callback URL); answers once the CLI has taken or refused it.
  Future<AgentBackendAuthView> submitBackendLoginCode(String backend, String loginId, String code) async =>
      AgentBackendAuthView.fromJson(
        await request('auth', {'backend': backend, 'action': 'submit', 'loginId': loginId, 'code': code}),
      );

  Future<AgentApiKeys> apiKeys(String backend) async =>
      AgentApiKeys.fromJson(await request('api-keys', {'backend': backend}));

  /// The Host's model channels and the agents they can be handed to.
  Future<ModelChannels> modelChannels() async => ModelChannels.fromJson(await request('channels', {}));

  /// Creates a channel (no [id]; [key] required) or replaces one whole: name, addresses, models and
  /// [piProvider] as given, the stored key kept when [key] is null. A change reaches every agent that uses it.
  Future<ModelChannel> saveModelChannel({
    String? id,
    required String name,
    required Map<String, String> endpoints,
    List<String> models = const [],
    String? key,
    String? piProvider,
  }) async => ModelChannel.fromJson(
    asMapOrEmpty(
      await request('channel-save', {
        'channelId': ?id,
        'name': name,
        'endpoints': endpoints,
        'models': models,
        'key': ?key,
        'piProvider': ?piProvider,
      }, timeout: const Duration(minutes: 2)),
    )['channel'],
  );

  /// Hands the channel to [backend], or takes it back. An agent that runs on one route switches to it; taken
  /// back, it returns to its account sign-in.
  Future<ModelChannel> useModelChannel(String id, String backend, {required bool on}) async => ModelChannel.fromJson(
    asMapOrEmpty(
      await request('channel-use', {
        'channelId': id,
        'backend': backend,
        'on': on,
      }, timeout: const Duration(minutes: 2)),
    )['channel'],
  );

  /// Forgets the channel, taking it back from every agent first.
  Future<void> removeModelChannel(String id) =>
      request('channel-remove', {'channelId': id}, timeout: const Duration(minutes: 2));

  /// The models the service at [endpoints] lists, asked by the Host with [key], or with the key of the saved
  /// channel [id] when none is typed. Throws `agent-backends/models-unavailable` when the service lists none.
  Future<List<String>> listChannelModels(Map<String, String> endpoints, {String? key, String? id}) async => [
    ...?asList(
      asMapOrEmpty(
        await request('channel-models', {
          'channelId': ?id,
          'endpoints': endpoints,
          'key': ?key,
        }, timeout: const Duration(seconds: 40)),
      )['models'],
    )?.whereType<String>(),
  ];

  /// Records the DSH engine route the App also gave the channel to (null: none any more).
  Future<ModelChannel> noteModelChannelDsh(String id, String? route) async =>
      ModelChannel.fromJson(asMapOrEmpty(await request('channel-dsh', {'channelId': id, 'route': route}))['channel']);

  /// Saves [key] (one already saved under [name] is replaced) and runs new sessions on it.
  /// An agy (Gemini) key has no [baseUrl] or [model].
  /// pi: a custom endpoint, whose [model] ids (comma-separated) are required and [api] is its protocol.
  Future<AgentApiKeys> saveApiKey(
    String backend, {
    required String name,
    String? baseUrl,
    required String key,
    String? model,
    String? api,
  }) async => AgentApiKeys.fromJson(
    await request('api-key-save', {
      'backend': backend,
      'name': name,
      'baseUrl': ?baseUrl,
      'key': key,
      'model': ?model,
      'api': ?api,
    }),
  );

  /// New sessions run on the key [id]; null goes back to the account sign-in.
  Future<AgentApiKeys> useApiKey(String backend, String? id) async =>
      AgentApiKeys.fromJson(await request('api-key-use', {'backend': backend, 'keyId': id}));

  Future<AgentApiKeys> removeApiKey(String backend, String id) async =>
      AgentApiKeys.fromJson(await request('api-key-remove', {'backend': backend, 'keyId': id}));

  Future<List<AgentCustomAgent>> customAgents() async => asListOrEmpty(
    asMapOrEmpty(await request('custom-agents', {}))['agents'],
  ).map(AgentCustomAgent.fromJson).toList(growable: false);

  Future<AgentCustomAgent> addCustomAgent({
    required String label,
    required String command,
    required List<String> args,
  }) async => AgentCustomAgent.fromJson(
    await request('custom-agent-add', {
      'agent': {'label': label, 'command': command, 'args': args},
    }),
  );

  Future<void> removeCustomAgent(String id) => request('custom-agent-remove', {'backend': id});

  Future<AgentInstallResult> installBackend(String backend) async =>
      AgentInstallResult.fromJson(await request('install', {'backend': backend}, timeout: const Duration(minutes: 10)));

  Future<Object?> request(
    String op,
    Map<String, Object?> args, {
    Duration timeout = const Duration(seconds: 90),
  }) async {
    if (_closed) throw const DshClosedException('agent channel closed');
    final remote = _remote;
    if (remote != null) return remote.request(op, args, timeout: timeout);
    final socket = await (_socket ??= _open());
    final id = _nextId++;
    final reply = Completer<Object?>();
    _pending[id] = reply;
    socket.add(jsonEncode({'id': id, 'op': op, ...args}));
    try {
      return await reply.future.timeout(timeout);
    } on TimeoutException {
      throw DshTransportException('agent channel: $op timed out');
    } finally {
      _pending.remove(id);
    }
  }

  Future<WebSocket> _open() async {
    try {
      final socket = await _connect!();
      socket.listen(_receive, onDone: _down, onError: (Object _) => _down(), cancelOnError: true);
      return socket;
    } catch (_) {
      _socket = null;
      rethrow;
    }
  }

  void _receive(Object? data) {
    final json = data is String ? tryDecodeJson(data) : null;
    if (json is List<Object?>) return _feeds.receive(json);
    final message = asMap(json);
    if (message == null) return;
    final id = asInt(message['id']);
    if (id != null) {
      final reply = _pending.remove(id);
      if (reply == null) return;
      if (message['ok'] == true) {
        reply.complete(message['result']);
      } else {
        final error = asMapOrEmpty(message['error']);
        reply.completeError(
          DshRemoteException('agent-backends/${asString(error['code']) ?? 'failed'}', asString(error['message']) ?? ''),
        );
      }
      return;
    }
    switch (message['op']) {
      case 'events':
        _pushes.add(
          AgentEventsPush(
            asString(message['key']) ?? '',
            asListOrEmpty(message['events']).map(asMapOrEmpty).toList(growable: false),
            turn: _turnOf(message),
            cost: AgentSessionCost.fromJson(message['cost']),
          ),
        );
      case 'closed':
        _pushes.add(AgentClosedPush(asString(message['key']) ?? '', asString(message['reason']) ?? 'closed'));
      case 'install-progress':
        _installProgress.add(AgentInstallProgress.fromJson(message));
    }
  }

  void _down() {
    _socket = null;
    _linked = null;
    _linkedValue = null;
    _feeds.down();
    for (final reply in _pending.values) {
      if (!reply.isCompleted) reply.completeError(const DshTransportException('agent channel dropped'));
    }
    _pending.clear();
    if (!_closed) _pushes.add(const AgentChannelDown());
  }

  Future<void> dispose() async {
    _closed = true;
    _feeds.dispose();
    await _remote?.dispose();
    final socket = _socket;
    _socket = null;
    try {
      await (await socket)?.close();
    } catch (_) {
      // It never connected: nothing to close.
    }
    await Future.wait([_pushes.close(), _installProgress.close()]);
  }
}

extension AgentBackendsApi on DshClient {
  /// Local routing capability. A remote Host plugin may still refuse the
  /// formal endpoints until its allowlist is upgraded.
  bool get canReachAgentBackends =>
      carrier is DshHttpCarrier ||
      (supportsEndpoint(agentBackendsCallEndpoint) && supportsEndpoint(agentBackendsWatchEndpoint));

  /// [only]: detect just these backends (the rest keep what the Host last
  /// found); empty detects none, which is how to read [AgentBackendsSnapshot.live]
  /// without starting anything. An older Host ignores it and detects them all.
  Future<AgentBackendsSnapshot> agentBackends({String lang = 'zh', bool refresh = false, List<String>? only}) async {
    if (carrier is! DshHttpCarrier) {
      return AgentBackendsSnapshot.fromJson(
        await _agentRemoteCall(this, {
          'op': 'list',
          'lang': lang,
          'refresh': refresh,
          'only': ?only,
        }, const Duration(seconds: 45)),
      );
    }
    final response = await (await _agentConnection()).get(
      agentBackendsPath,
      query: {'lang': lang, if (refresh) 'refresh': '1', if (only != null) 'only': jsonEncode(only)},
      timeout: const Duration(seconds: 45),
    );
    return AgentBackendsSnapshot.fromJson(_agentJson(agentBackendsPath, response));
  }

  Future<List<AgentSessionSummary>> agentBackendSessions(String backend, {String? cwd, String lang = 'zh'}) async {
    if (carrier is! DshHttpCarrier) {
      final result = asMapOrEmpty(
        await _agentRemoteCall(this, {
          'op': 'sessions',
          'backend': backend,
          'cwd': ?cwd,
          'lang': lang,
        }, const Duration(seconds: 45)),
      );
      return asListOrEmpty(result['sessions']).map(AgentSessionSummary.fromJson).toList(growable: false);
    }
    const path = '$agentBackendsPath/sessions';
    final response = await (await _agentConnection()).get(
      path,
      query: {'backend': backend, 'cwd': ?cwd, 'lang': lang},
      timeout: const Duration(seconds: 45),
    );
    return asListOrEmpty(
      asMapOrEmpty(_agentJson(path, response))['sessions'],
    ).map(AgentSessionSummary.fromJson).toList(growable: false);
  }

  /// An image an agent event carries (see `AgentImage`).
  Future<List<int>> agentImage(String key, String id) async {
    if (carrier is! DshHttpCarrier) return _agentRemoteImage(this, key, id);
    final response = await (await _agentConnection()).get(
      '$agentBackendsPath/image',
      query: {'key': key, 'id': id},
      timeout: const Duration(seconds: 60),
      maxResponseBytes: 26 << 20,
    );
    if (response.statusCode != 200) {
      throw DshRemoteException('agent-backends/image', 'image $id answered ${response.statusCode}');
    }
    return response.body;
  }

  AgentChannel openAgentChannel({HiveNode? node}) {
    if (carrier is! DshHttpCarrier && canReachAgentBackends) return AgentChannel._viaRemote(this, node: node);
    return AgentChannel(() async => (await _agentConnection()).connectWebSocket(agentBackendsChannelPath), node: node);
  }

  Future<DshConnection> _agentConnection() async {
    if (await agentHost?.call() case final host?) return host;
    final carrier = this.carrier;
    if (carrier is! DshHttpCarrier) {
      throw const DshRemoteException('agent-backends/unsupported', 'This connection cannot reach agent backends');
    }
    return carrier.connection;
  }
}

Object? _agentJson(String path, DshHttpResponse response) {
  final json = tryDecodeJson(response.text);
  if (response.statusCode == 200 && asMap(json) != null) return json;
  final error = asMapOrEmpty(asMapOrEmpty(json)['error']);
  if (response.statusCode == 404 && error.isEmpty) {
    throw const DshRemoteException('agent-backends/unsupported', 'This Host has no agent backends');
  }
  throw DshRemoteException(
    'agent-backends/${asString(error['code']) ?? 'http-${response.statusCode}'}',
    asString(error['message']) ?? '$path answered ${response.statusCode}',
  );
}

const _keep = Object();
