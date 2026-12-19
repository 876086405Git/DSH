/// Folds an external agent session's events (dsh-TUI's `AgentEvent`
/// vocabulary, as the bridge relays them) into what a DSH conversation
/// renders from: [ChatItem]s whose tools use DSH's names and arguments (so a
/// Claude `Bash`, a Codex `shell` and an ACP `execute` all draw as DSH's
/// command card), [TurnTrace]s for folding and footnotes, approvals and
/// questions in DSH's request types, plus what only these agents have:
/// subagent lanes, background tasks, compaction, goals, rate limits, cost.
///
/// Feed the attach snapshot to [AgentTranscript.reset] and every later batch
/// to [AgentTranscript.apply]. Durable facts replace the streamed draft of
/// the same attempt, so a replay and the live stream converge.
library;

import 'dart:convert';

import 'json.dart';
import 'models.dart';
import 'transcript.dart';

/// A subagent's lane: its own transcript under the tool call that started it.
class AgentLane {
  AgentLane(this.callId);

  final String callId;
  final transcript = AgentTranscript(lane: true);
  String? agentId;

  /// The subagent that sent this one out; null when the main agent did.
  String? parentAgentId;

  /// How deep it was sent from: 1 by the main agent, 2 by one of its subagents.
  int depth = 1;
  String description = '';
  String? kind;
  String? model;
  bool background = false;

  /// `running` / `completed` / `failed` / `cancelled` / `unknown`.
  String status = 'running';
  String? summary;
  String? lastTool;
  int? tokens;
  int? toolUses;
  int? durationMs;
}

/// A message one agent sent another (Claude's SendMessage), as far as the
/// sender's side shows it.
class AgentRelay {
  AgentRelay(this.id);

  final String id;

  /// An agent id, `user`, or null when only the lane is known.
  String? from;

  /// An agent id, or the name it was addressed by.
  String? to;
  String text = '';

  /// `sending` / `delivered` / `failed` / `unknown`, as the backend names it.
  String state = 'unknown';
  DateTime? time;
}

/// A plan the agent put up for approval; [open] while it still waits.
class AgentPlan {
  AgentPlan(this.id, this.text, this.time);

  final String id;
  final String text;
  final DateTime? time;
  bool open = true;
}

/// A background job (a shell left running, a monitor, a workflow).
class AgentTask {
  AgentTask(this.id);

  final String id;
  String kind = 'shell';
  String description = '';
  String? command;

  /// `pending` / `running` / `completed` / `failed` / `stopped`.
  String status = 'running';
  String? progress;
  String? error;
  String output = '';
  bool background = true;
  bool hidden = false;
  DateTime? started;
  DateTime? ended;

  bool get live => status == 'running' || status == 'pending';
}

/// One context compaction, placed where it happened.
class AgentCompaction {
  AgentCompaction(this.seq, {required this.trigger});

  final int seq;
  final String trigger;
  bool done = false;
  bool ok = true;
  String? summary;
  String? error;
  int? preTokens;
  int? postTokens;
}

/// A slash command's printed answer (`/diff`, `/usage`, `!cmd`).
class AgentCommandOutput {
  const AgentCommandOutput({required this.seq, required this.label, required this.text});

  final int seq;
  final String label;
  final String text;
}

/// A message waiting for the running turn (`steer`: told at the next step;
/// `followup`: after this turn). [dropped]: the backend let it go unsent.
class AgentQueued {
  const AgentQueued({required this.id, required this.text, required this.placement, this.dropped = false});

  final String id;
  final String text;
  final String placement;
  final bool dropped;
}

class AgentGoal {
  const AgentGoal({
    required this.objective,
    required this.phase,
    this.tokensUsed,
    this.tokenBudget,
    this.seconds,
    this.blocked,
  });

  final String objective;

  /// `active` / `paused` / `blocked` / `complete`.
  final String phase;
  final int? tokensUsed;
  final int? tokenBudget;
  final int? seconds;
  final String? blocked;
}

class AgentRateWindow {
  const AgentRateWindow({required this.name, required this.utilization, this.resetsAt});

  /// `five_hour`, `seven_day`, `seven_day_opus`…
  final String name;

  /// 0..1.
  final double utilization;
  final DateTime? resetsAt;
}

/// An image the agent's events carry; the bridge serves its bytes.
class AgentImage {
  const AgentImage({required this.id, this.width, this.height, this.mediaType, this.name});

  static AgentImage? fromJson(Object? json) {
    final map = asMap(json);
    final id = asString(map?['id']);
    if (map == null || id == null) return null;
    return AgentImage(
      id: id,
      width: asInt(map['width']),
      height: asInt(map['height']),
      mediaType: asString(map['mediaType']),
      name: asString(map['name']),
    );
  }

  final String id;
  final int? width;
  final int? height;
  final String? mediaType;
  final String? name;
}

/// A transient line the screen shows once (a retry, a reconnect).
class AgentToast {
  const AgentToast(this.id, this.text);

  final int id;
  final String text;
}

class AgentTranscript {
  AgentTranscript({this.lane = false});

  /// A subagent's transcript: its events all carry the lane's call id.
  final bool lane;

  /// Backend seqs are spread this far apart so rows the transcript adds
  /// itself (notices, compactions, turn bounds) fit between them in order.
  static const _gap = 1024;

  final _order = <String>[];
  final _items = <String, ChatItem>{};
  final _attemptRow = <String, String>{};
  final _toolRow = <String, String>{};
  final _approvals = <String, ApprovalRequest>{};
  final _questions = <String, UserQuestionRequest>{};
  final _userIds = <String>{};
  final _claimed = <String>{};
  final _noticeKeys = <String, String>{};
  final _turns = <int, _Turn>{};
  final _lanes = <String, AgentLane>{};
  final _laneByAgent = <String, String>{};
  final _tasks = <String, AgentTask>{};
  final _relays = <String, AgentRelay>{};
  final _plans = <String, AgentPlan>{};
  final _compactions = <AgentCompaction>[];
  final _outputs = <AgentCommandOutput>[];
  final _images = <String, List<AgentImage>>{};
  final _toasts = <AgentToast>[];
  var _queued = <AgentQueued>[];
  var _cursor = 0;
  var _toastId = 0;
  int? _openTurn;

  /// `idle` / `running` / `requires-action` / `disposed`.
  String status = 'idle';
  String? model;
  String? title;
  String? mode;
  bool syntheticBypass = false;
  String? effort;
  String? cwd;
  String? backendVersion;
  List<({String content, String status})> todos = const [];
  int? contextUsed;
  int? contextMax;
  AgentGoal? goal;
  List<AgentRateWindow> rateLimits = const [];

  /// Claude reports the session's running total; others leave it null.
  ({double amount, String currency})? cost;

  /// Bumped when the command list changed: the screen reads it again.
  int commandsRevision = 0;

  List<ChatItem> get items => [for (final key in _order) _items[key]!];
  List<TurnTrace> get turns => [for (final turn in _turns.values) turn.trace()];
  List<ApprovalRequest> get approvals => _approvals.values.toList(growable: false);
  List<UserQuestionRequest> get questions => _questions.values.toList(growable: false);
  Map<String, AgentLane> get lanes => _lanes;
  List<AgentTask> get tasks => [
    for (final task in _tasks.values)
      if (!task.hidden) task,
  ];
  List<AgentRelay> get relays => _relays.values.toList(growable: false);

  /// The plans put up for approval, oldest first.
  List<AgentPlan> get plans => _plans.values.toList(growable: false);

  /// The subagents as a tree, each after the one that sent it out, with how
  /// far to indent it. One whose sender is not listed sits at the top.
  List<({AgentLane lane, int indent})> get laneTree {
    final byAgent = {for (final lane in _lanes.values) ?lane.agentId: lane};
    final children = <AgentLane?, List<AgentLane>>{};
    for (final lane in _lanes.values) {
      final parent = byAgent[lane.parentAgentId];
      (children[identical(parent, lane) ? null : parent] ??= []).add(lane);
    }
    final out = <({AgentLane lane, int indent})>[];
    void walk(AgentLane? parent, int indent) {
      for (final lane in children[parent] ?? const <AgentLane>[]) {
        out.add((lane: lane, indent: indent));
        if (indent < 8) walk(lane, indent + 1);
      }
    }

    walk(null, 0);
    return out;
  }

  List<AgentCompaction> get compactions => _compactions;
  List<AgentCommandOutput> get outputs => _outputs;
  List<AgentQueued> get queued => _queued;
  AgentCompaction? get compacting => _compactions.lastOrNull?.done == false ? _compactions.last : null;

  /// Images of a row (by [ChatItem.key]): a user message's, a reply's, a tool result's.
  List<AgentImage> imagesOf(String key) => _images[key] ?? const [];

  /// Transient lines not yet shown, handed over once.
  List<AgentToast> takeToasts() {
    final out = List.of(_toasts);
    _toasts.clear();
    return out;
  }

  bool get running => status == 'running' || status == 'requires-action';

  /// Whether the backend has taken this input (by its client message id): as
  /// a user message, or claimed without one (Codex's local `/diff`, `/usage`).
  bool recorded(String clientMessageId) => _userIds.contains(clientMessageId) || _claimed.contains(clientMessageId);

  /// Another session (or the same one read again): nothing carries over.
  void reset(List<JsonMap> events) {
    _clear();
    status = 'idle';
    model = title = mode = effort = cwd = backendVersion = null;
    syntheticBypass = false;
    contextUsed = contextMax = null;
    todos = const [];
    goal = null;
    rateLimits = const [];
    cost = null;
    commandsRevision = 0;
    apply(events);
    _toasts.clear();
  }

  void _clear() {
    _order.clear();
    _items.clear();
    _attemptRow.clear();
    _toolRow.clear();
    _approvals.clear();
    _questions.clear();
    _userIds.clear();
    _claimed.clear();
    _noticeKeys.clear();
    _turns.clear();
    _lanes.clear();
    _laneByAgent.clear();
    _tasks.clear();
    _relays.clear();
    _plans.clear();
    _compactions.clear();
    _outputs.clear();
    _images.clear();
    _queued = [];
    _cursor = 0;
    _openTurn = null;
  }

  void apply(List<JsonMap> events) {
    for (final event in events) {
      // A subagent's own lifecycle names its lane: the owner keeps it.
      final lifecycle = asString(event['type'])?.startsWith('subagent.') ?? false;
      final parent = lane || lifecycle ? null : asString(event['parentCallId']);
      if (parent != null) {
        _lane(parent).transcript.apply([event]);
      } else {
        _apply(event);
      }
    }
  }

  AgentLane _lane(String callId) => _lanes.putIfAbsent(callId, () => AgentLane(callId));

  // ── positions ─────────────────────────────────────────────────────────────

  int _at(Object? seq) {
    final backend = asInt(seq);
    if (backend == null) return ++_cursor;
    final scaled = backend * _gap;
    if (scaled > _cursor) _cursor = scaled;
    return scaled;
  }

  _Turn? get _open => _openTurn == null ? null : _turns[_openTurn];

  _Turn? _turnOf(JsonMap event) => _turns[asInt(event['turn']) ?? _openTurn ?? -1];

  void _put(String key, ChatItem item) {
    if (!_items.containsKey(key)) _order.add(key);
    _items[key] = item;
  }

  void _remove(String key) {
    if (_items.remove(key) != null) _order.remove(key);
  }

  void _notice(String kind, String text, {String? key}) {
    final existing = key == null ? null : _noticeKeys[key];
    if (existing != null && _items[existing] is NoticeChatItem) {
      _put(existing, NoticeChatItem(seq: (_items[existing]! as NoticeChatItem).seq, kind: kind, text: text));
      return;
    }
    final seq = ++_cursor;
    final row = 'n$seq';
    if (key != null) _noticeKeys[key] = row;
    _put(row, NoticeChatItem(seq: seq, kind: kind, text: text));
  }

  DateTime _time(JsonMap event) => asEpochMs(event['time']) ?? DateTime.now();

  // ── events ────────────────────────────────────────────────────────────────

  void _apply(JsonMap event) {
    switch (asString(event['type'])) {
      case 'session.ready':
        model = asString(event['model']) ?? model;
        cwd = asString(event['cwd']) ?? cwd;
        mode = asString(event['permissionMode']) ?? asString(event['mode']) ?? mode;
        if (event.containsKey('syntheticBypass') || event.containsKey('synthetic')) {
          syntheticBypass = (event['syntheticBypass'] ?? event['synthetic']) == true;
        }
        effort = asString(event['effort']) ?? effort;
        backendVersion = asString(event['backendVersion']) ?? backendVersion;
        contextMax = asInt(event['contextWindow']) ?? contextMax;
        final ready = asString(event['title']);
        if (ready != null && ready.isNotEmpty) title = ready;
      case 'session.title':
        title = asString(event['title']);
      case 'session.cwd':
        cwd = asString(event['cwd']) ?? cwd;
      case 'session.reset':
        _clear();
        contextUsed = null;
        todos = const [];
        goal = null;
      case 'session.status':
        status = asString(event['status']) ?? status;
      case 'model.changed':
        model = asString(event['model']) ?? model;
      case 'effort.changed':
        effort = asString(event['effort']);
      case 'mode.changed':
        mode = asString(event['modeId']) ?? asString(event['mode']) ?? mode;
        if (event.containsKey('syntheticBypass') || event.containsKey('synthetic')) {
          syntheticBypass = (event['syntheticBypass'] ?? event['synthetic']) == true;
        } else if (mode != null && !const {'bypassPermissions', 'full-access', 'danger-full-access'}.contains(mode)) {
          syntheticBypass = false;
        }
      case 'commands.changed':
        commandsRevision++;
      case 'turn.start':
        final number = asInt(event['turn']) ?? (_turns.keys.lastOrNull ?? 0) + 1;
        _openTurn = number;
        _turns[number] = _Turn(number, ++_cursor, _time(event));
        if (status != 'requires-action') status = 'running';
      case 'turn.end':
        _turnEnd(event);
      case 'user.message':
        _userMessage(event);
      case 'pending.changed':
        _claimed.addAll(asStringList(event['claimed']));
        final dropped = asStringList(event['dropped']).toSet();
        final items = [
          for (final item in asListOrEmpty(event['items']).map(asMapOrEmpty))
            AgentQueued(
              id: asString(item['id']) ?? '',
              text: asString(item['text']) ?? '',
              placement: asString(item['placement']) ?? 'followup',
              dropped: dropped.contains(item['id']),
            ),
        ];
        final waiting = {for (final item in items) item.id};
        _queued = [
          // One the backend let go has left its list; it stays here, to be
          // sent again, until the same words go out.
          for (final old in _queued)
            if (!waiting.contains(old.id) && (old.dropped || dropped.contains(old.id)))
              AgentQueued(id: old.id, text: old.text, placement: old.placement, dropped: true),
          ...items,
        ];
      case 'assistant.attempt.start':
        _draft(asString(event['attemptId']) ?? '');
        _markRunning();
      case 'assistant.delta':
        _delta(event);
      case 'assistant.message':
        _assistantMessage(event);
      case 'assistant.attempt.end':
        final attempt = asString(event['attemptId']) ?? '';
        final row = _attemptRow[attempt];
        if (row != null && event['outcome'] != 'committed' && (_items[row] as AssistantChatItem?)?.streaming == true) {
          _remove(row);
          _attemptRow.remove(attempt);
        }
      case 'usage':
        _turnOf(event)?.span(
          seq: _at(event['seq']),
          time: _time(event),
          usage: _usage(event['usage']),
          model: asString(event['model']) ?? model,
        );
      case 'tool.call':
        _toolCall(event);
      case 'tool.output':
        _toolOutput(event);
      case 'tool.result':
        _toolResult(event);
      case 'permission.request':
        _permission(asMapOrEmpty(event['request']));
      case 'permission.settled':
        final ask = _approvals.remove(asString(event['requestId']));
        final rejected = event['outcome'] == 'rejected' || event['outcome'] == 'cancelled';
        _setTool(
          ask?.callId,
          (tool) => _tool(
            tool,
            status: tool.status == ToolStatus.awaitingApproval
                ? (rejected ? ToolStatus.denied : ToolStatus.running)
                : null,
            approval: null,
          ),
        );
      case 'question.request':
        _question(asMapOrEmpty(event['request']), asEpochMs(event['time']));
      case 'question.settled':
        final requestId = asString(event['requestId']);
        _questions.remove(requestId);
        _plans[requestId]?.open = false;
      case 'agent.message':
        _relay(asMapOrEmpty(event['message']));
      case 'subagent.start':
        _subagentStart(event);
      case 'subagent.progress':
        final lane = _laneOfAgent(asString(event['agentId']));
        if (lane != null) {
          lane.summary = asString(event['summary']) ?? lane.summary;
          lane.lastTool = asString(event['lastTool']) ?? lane.lastTool;
          _laneUsage(lane, event['usage']);
        }
      case 'subagent.end':
        final lane = _laneOfAgent(asString(event['agentId']));
        if (lane != null) {
          lane.status = asString(event['status']) ?? 'unknown';
          lane.summary = asString(event['summary']) ?? lane.summary;
          _laneUsage(lane, event['usage']);
        }
      case 'task.start':
        final id = asString(event['taskId']) ?? '';
        _tasks.putIfAbsent(id, () => AgentTask(id))
          ..kind = asString(event['kind']) ?? 'shell'
          ..description = asString(event['description']) ?? ''
          ..command = asString(event['command'])
          ..background = event['background'] != false
          ..hidden = event['hidden'] == true
          ..started = _time(event)
          ..status = 'running';
      case 'task.update':
        final task = _tasks[asString(event['taskId'])];
        final patch = asMapOrEmpty(event['patch']);
        if (task != null) {
          task.status = asString(patch['status']) ?? task.status;
          task.description = asString(patch['description']) ?? task.description;
          task.error = asString(patch['error']) ?? task.error;
          task.progress = asString(patch['progress']) ?? task.progress;
          task.background = asBool(patch['background']) ?? task.background;
        }
      case 'task.output':
        final task = _tasks[asString(event['taskId'])];
        if (task != null) task.output = _tail(task.output + (asString(event['text']) ?? ''), 65536);
      case 'task.end':
        final task = _tasks[asString(event['taskId'])];
        if (task != null) {
          task.status = asString(event['status']) ?? 'completed';
          task.progress = asString(event['summary']) ?? task.progress;
          task.ended = _time(event);
        }
      case 'tasks.snapshot':
        final live = asStringList(event['taskIds']).toSet();
        for (final task in _tasks.values) {
          if (!live.contains(task.id) && task.live) task.status = 'completed';
        }
      case 'compaction.start':
        _compactions.add(AgentCompaction(++_cursor, trigger: asString(event['trigger']) ?? 'auto'));
      case 'compaction.end':
        var compaction = compacting;
        if (compaction == null) _compactions.add(compaction = AgentCompaction(++_cursor, trigger: 'auto'));
        compaction
          ..done = true
          ..ok = event['ok'] != false
          ..summary = asString(event['summary']) ?? compaction.summary
          ..error = asString(event['error'])
          ..preTokens = asInt(event['preTokens'])
          ..postTokens = asInt(event['postTokens']);
        if (compaction.postTokens != null) contextUsed = compaction.postTokens;
      case 'context.capacity':
        contextMax = asInt(event['contextWindow']) ?? contextMax;
      case 'context.usage':
        contextUsed = asInt(event['used']);
        contextMax = asInt(event['max']) ?? contextMax;
      case 'todo.write':
        todos = [
          for (final item in asListOrEmpty(event['items']).map(asMapOrEmpty))
            (content: asString(item['content']) ?? '', status: asString(item['status']) ?? 'pending'),
        ];
      case 'goal.change':
        final next = asMap(event['goal']);
        if (event['operation'] == 'clear') {
          goal = null;
        } else if (next != null) {
          final budget = asMapOrEmpty(next['budget']);
          goal = AgentGoal(
            objective: asString(next['objective']) ?? '',
            phase: asString(next['phase']) ?? 'active',
            tokensUsed: asInt(budget['tokensUsed']),
            tokenBudget: asInt(budget['tokenBudget']),
            seconds: asInt(budget['timeUsedSeconds']),
            blocked: asString(asMap(next['blockedReason'])?['message']),
          );
        }
      case 'rate-limit':
        rateLimits = [
          for (final window in asListOrEmpty(asMapOrEmpty(event['info'])['windows']).map(asMapOrEmpty))
            AgentRateWindow(
              name: asString(window['name']) ?? '',
              utilization: asNum(window['utilization'])?.toDouble() ?? 0,
              resetsAt: asEpochMs(window['resetsAt']),
            ),
        ];
      case 'notice':
        final text = asString(event['text']) ?? '';
        final key = asString(event['key']);
        switch (asString(event['level'])) {
          case 'error':
            _notice('error', text, key: key);
          case 'warning':
            _notice('warning', text, key: key);
          case 'info':
            _notice('info', text, key: key);
          default:
            if (text.isNotEmpty) _toasts.add(AgentToast(++_toastId, text));
        }
    }
  }

  // ── turns ─────────────────────────────────────────────────────────────────

  void _turnEnd(JsonMap event) {
    if (status == 'running' || status == 'requires-action') status = 'idle';
    final turn = _turnOf(event);
    _openTurn = null;
    for (final key in _attemptRow.values.toList()) {
      final item = _items[key];
      if (item is AssistantChatItem && item.streaming) _put(key, _assistant(item, streaming: false, interrupted: true));
    }
    final reason = asMapOrEmpty(event['reason']);
    final kind = asString(reason['kind']) ?? 'completed';
    final cost = asMap(event['cost']);
    final amount = asNum(cost?['amount']);
    if (amount != null) this.cost = (amount: amount.toDouble(), currency: asString(cost!['currency']) ?? 'USD');
    final usage = _usage(event['usage']);
    if (turn != null && usage != null && !turn.spans.any((s) => s.kind == TraceKind.model)) {
      turn.span(seq: _cursor, time: _time(event), usage: usage, model: model);
    }
    switch (kind) {
      case 'error':
        _notice('error', asString(reason['message']) ?? '');
      case 'interrupted' || 'aborted':
        _notice('interrupted', '');
      case 'blocked':
        _notice('blocked', asString(reason['detail']) ?? '');
      case 'other':
        final label = asString(reason['label']) ?? '';
        _notice(label.contains('max') ? 'max-tokens' : 'error', label);
    }
    turn?.close(++_cursor, _time(event), TurnEndReason(kind == 'aborted' ? 'interrupted' : kind, raw: reason));
  }

  // ── messages ──────────────────────────────────────────────────────────────

  void _userMessage(JsonMap event) {
    final source = asString(event['source']) ?? 'user';
    final seq = _at(event['seq']);
    final text = asString(event['text']) ?? '';
    // Words that were let go and have now gone out wait no longer.
    _queued.removeWhere((item) => item.dropped && item.text.trim() == text.trim());
    switch (source) {
      case 'injected' || 'goal' || 'notification':
        return;
      case 'compaction':
        var compaction = _compactions.lastOrNull;
        if (compaction == null) _compactions.add(compaction = AgentCompaction(seq, trigger: 'auto')..done = true);
        compaction.summary = text;
        return;
      case 'command-output':
        _outputs.add(AgentCommandOutput(seq: seq, label: asString(event['label']) ?? '', text: text));
        return;
    }
    final id = asString(event['id']) ?? '';
    _userIds.add(id);
    // The prompt that opened the turn sits before it, not inside as a steer.
    final open = _open;
    if (open != null && !open.hasContent) open.startSeq = seq + 1;
    final images = [for (final image in asListOrEmpty(event['images'])) ?AgentImage.fromJson(image)];
    if (images.isNotEmpty) _images['u$seq'] = images;
    final sender = asString(event['sender']);
    _put(
      'u:$id',
      UserChatItem(
        seq: seq,
        time: _time(event),
        text: sender == null ? text : '**$sender**\n\n$text',
        images: const [],
        files: const [],
        requestId: id,
        sourceKind: source,
      ),
    );
  }

  String _draft(String attempt) {
    final existing = _attemptRow[attempt];
    if (existing != null) return existing;
    final key = 'a:$attempt';
    _attemptRow[attempt] = key;
    _put(key, AssistantChatItem(id: 'd$attempt', rowKey: key, text: '', reasoning: '', streaming: true));
    _open?.hasContent = true;
    return key;
  }

  void _markRunning() {
    if (status == 'idle') status = 'running';
  }

  void _delta(JsonMap event) {
    final delta = asMapOrEmpty(event['delta']);
    final kind = asString(delta['kind']);
    if (kind == 'tool-args') {
      _streamingTool(asString(delta['callId']), asString(delta['name']), asString(delta['partialJson']));
      return;
    }
    if (kind != 'text' && kind != 'reasoning') return;
    final key = _draft(asString(event['attemptId']) ?? '');
    final item = _items[key]! as AssistantChatItem;
    if (!item.streaming) return;
    _markRunning();
    final text = asString(delta['text']) ?? '';
    _put(
      key,
      _assistant(
        item,
        text: kind == 'text' ? item.text + text : null,
        reasoning: kind == 'reasoning' ? item.reasoning + text : null,
      ),
    );
  }

  void _assistantMessage(JsonMap event) {
    final attempt = asString(event['attemptId']) ?? '';
    final key = _draft(attempt);
    final blocks = asListOrEmpty(event['blocks']).map(asMapOrEmpty);
    String join(String type) => blocks.where((b) => b['type'] == type).map((b) => asString(b['text']) ?? '').join();
    final seq = _at(event['seq']);
    final previous = _items[key] as AssistantChatItem?;
    final replace = event['canonical'] != false || previous == null || previous.text.isEmpty;
    final usage = _usage(event['usage']);
    final model = asString(event['model']);
    _put(
      key,
      AssistantChatItem(
        id: 'a$seq',
        rowKey: key,
        seq: seq,
        time: _time(event),
        text: replace ? join('text') : previous.text,
        reasoning: replace ? join('reasoning') : previous.reasoning,
        interrupted: event['interrupted'] == true,
        usage: usage,
        // A message that names no model (ACP) was written by the session's.
        model: model ?? this.model,
      ),
    );
    final images = [for (final image in asListOrEmpty(event['images'])) ?AgentImage.fromJson(image)];
    if (images.isNotEmpty) _images[key] = images;
    if (usage != null) _turnOf(event)?.span(seq: seq, time: _time(event), usage: usage, model: model ?? this.model);
  }

  // ── tools ─────────────────────────────────────────────────────────────────

  void _streamingTool(String? callId, String? name, String? partial) {
    if (callId == null || name == null) return;
    final key = 'tool:$callId';
    final existing = _items[key] as ToolChatItem?;
    if (existing != null && existing.status != ToolStatus.streaming) return;
    _markRunning();
    final normal = _normalize(name, partial ?? '{}', null);
    if (normal.hidden) return;
    _toolRow[callId] = key;
    _open?.hasContent = true;
    _put(
      key,
      ToolChatItem(
        callId: callId,
        name: normal.name,
        // Half-written JSON stays as it is: DSH's card scrapes it.
        arguments: (normal.args?.isEmpty ?? true) ? (partial ?? '') : normal.encoded,
        status: ToolStatus.streaming,
      ),
    );
  }

  void _toolCall(JsonMap event) {
    _markRunning();
    final callId = asString(event['callId']) ?? '';
    final seq = _at(event['seq']);
    final key = 'tool:$callId';
    final normal = _normalize(
      asString(event['name']) ?? '',
      asString(event['argsJson']) ?? '{}',
      asMap(event['presentation']),
    );
    if (normal.hidden) {
      _remove(key);
      return;
    }
    _toolRow[callId] = key;
    final turn = _turns[asInt(event['turn']) ?? _openTurn];
    turn?.hasContent = true;
    turn?.tool(seq, _time(event), callId, normal.name, normal.encoded);
    final pending = _approvals.values.where((a) => a.callId == callId).firstOrNull;
    _put(
      key,
      ToolChatItem(
        callId: callId,
        name: normal.name,
        arguments: normal.encoded,
        status: pending != null ? ToolStatus.awaitingApproval : ToolStatus.running,
        seq: seq,
        // No callSeq: the row keeps the key it had while its arguments
        // streamed in (`t<callId>`), so the list sees the same call grow up
        // instead of one call going and another coming. A call id is one
        // row here already.
        pendingApproval: pending,
        meta: {...?normal.meta, if (normal.name == 'subagent' && normal.meta?['collab'] == null) 'subagentId': callId},
      ),
    );
  }

  void _toolOutput(JsonMap event) {
    _setTool(asString(event['callId']), (tool) {
      if (tool.status != ToolStatus.running) return tool;
      _markRunning();
      return _tool(tool, parts: [TextPart(_tail(tool.resultText + (asString(event['text']) ?? ''), 4096))]);
    });
  }

  void _toolResult(JsonMap event) {
    final callId = asString(event['callId']);
    final failed = event['isError'] == true;
    _turns[asInt(event['turn']) ?? _openTurn]?.toolEnd(callId, _time(event), failed);
    _setTool(callId, (tool) {
      final result = _resultOf(tool, event);
      final images = [for (final image in asListOrEmpty(event['images'])) ?AgentImage.fromJson(image)];
      if (images.isNotEmpty) _images[tool.key] = images;
      return _tool(
        tool,
        status: failed
            ? (tool.status == ToolStatus.denied ? ToolStatus.denied : ToolStatus.failed)
            : ToolStatus.succeeded,
        parts: result.text.isEmpty ? const [] : [TextPart(result.text)],
        meta: {...?asMap(tool.meta), ...result.meta},
        approval: null,
      );
    });
    // A subagent's call ends its lane even if its end event never came.
    final lane = callId == null ? null : _lanes[callId];
    if (lane != null && lane.status == 'running') lane.status = failed ? 'failed' : 'completed';
  }

  static ({String text, Map<String, Object?> meta}) _resultOf(ToolChatItem tool, JsonMap event) {
    final failed = event['isError'] == true;
    final view = asMap(event['presentation']);
    final raw = asString(failed ? event['errorText'] : event['text']) ?? asString(event['text']) ?? '';
    final meta = <String, Object?>{};
    final diffs = _diffs(view?['card'] == 'diff' ? view!['diffs'] : asMap(event['structured'])?['diffs']);
    // An edit's own old/new strings are the snippet DSH shows; a whole-file
    // result diff would draw the entire file.
    if (diffs.isNotEmpty && !(tool.name == 'edit' && _hasSnippet(tool.arguments))) {
      meta['diffs'] = [
        for (final d in diffs) {'oldText': ?d.oldText, 'newText': d.newText},
      ];
      if (tool.name == 'write' && diffs.every((d) => d.oldText == null)) meta['operation'] = 'create';
    }
    if (failed) return (text: raw, meta: meta);
    switch (view?['card']) {
      case 'terminal':
        final output = asString(view!['output']) ?? raw;
        final exit = asInt(view['exitCode']);
        final signal = asString(view['signal']);
        return (
          text: output + (exit != null && exit != 0 ? '\n[exit $exit]' : (signal != null ? '\n[$signal]' : '')),
          meta: meta,
        );
      case 'read':
        final text = _blocksText(view!['content']) ?? raw;
        final lines = _numbered(text);
        if (lines != null) meta['lines'] = lines;
        return (text: text, meta: meta);
      case 'search':
        return (text: _searchText(view!) ?? raw, meta: meta);
    }
    if (tool.name == 'read') {
      final lines = _numbered(raw);
      if (lines != null) meta['lines'] = lines;
    }
    return (text: raw, meta: meta);
  }

  void _setTool(String? callId, ToolChatItem Function(ToolChatItem tool) change) {
    final key = callId == null ? null : _toolRow[callId];
    final tool = key == null ? null : _items[key];
    if (tool is ToolChatItem) _put(key!, change(tool));
  }

  // ── asks ──────────────────────────────────────────────────────────────────

  void _permission(JsonMap request) {
    final requestId = asString(request['requestId']) ?? '';
    final callId = asString(request['callId']);
    final key = callId == null ? null : _toolRow[callId];
    final tool = key == null ? null : _items[key] as ToolChatItem?;
    final input = asMap(request['input']);
    final normal = _normalize(asString(request['toolName']) ?? 'tool', jsonEncode(input ?? const {}), null);
    final approval = ApprovalRequest(
      eventId: requestId,
      sessionId: '',
      toolName: tool?.name ?? normal.name,
      callId: callId,
      reason: asString(request['description']) ?? asString(request['reason']),
      raw: {...request, 'arguments': tool?.arguments ?? normal.encoded},
    );
    _approvals[requestId] = approval;
    _setTool(callId, (tool) => _tool(tool, status: ToolStatus.awaitingApproval, approval: approval));
  }

  void _question(JsonMap request, DateTime? at) {
    final requestId = asString(request['requestId']) ?? '';
    final raw = asListOrEmpty(request['questions']).map(asMapOrEmpty).toList();
    _questions[requestId] = UserQuestionRequest(
      eventId: requestId,
      sessionId: '',
      questions: [
        for (final (index, question) in raw.indexed)
          UserQuestion(
            id: 'q$index',
            question: asString(question['question']) ?? '',
            detail: asString(question['detail']),
            header: asString(question['header']),
            options: [
              for (final option in asListOrEmpty(question['options']).map(asMapOrEmpty))
                QuestionOption(asString(option['label']) ?? '', asString(option['description'])),
            ],
            multiSelect: question['multiSelect'] == true,
            intent: asMap(question['intent']),
          ),
      ],
      raw: request,
    );
    // A plan stays on record after its card is answered.
    final first = raw.firstOrNull;
    if (asMap(first?['intent'])?['kind'] == 'plan-review') {
      final text = asString(first?['detail']) ?? '';
      if (text.trim().isNotEmpty) {
        _plans[requestId] = AgentPlan(requestId, text, _plans[requestId]?.time ?? at);
      }
    }
  }

  /// A relay is told twice: when it is sent, then how it went.
  void _relay(JsonMap message) {
    final id = asString(message['messageId']) ?? '';
    if (id.isEmpty) return;
    final relay = _relays[id] ??= AgentRelay(id);
    relay
      ..from = asString(message['from']) ?? relay.from
      ..to = asString(message['to']) ?? relay.to
      ..state = asString(message['state']) ?? relay.state;
    final text = asString(message['text']) ?? '';
    if (text.isNotEmpty) relay.text = text;
    final at = asInt(message['observedAt']);
    relay.time ??= at == null ? null : DateTime.fromMillisecondsSinceEpoch(at);
  }

  // ── subagents ─────────────────────────────────────────────────────────────

  AgentLane? _laneOfAgent(String? agentId) {
    if (agentId == null) return null;
    return _lanes[_laneByAgent[agentId] ?? agentId];
  }

  void _subagentStart(JsonMap event) {
    final agentId = asString(event['agentId']) ?? '';
    // A second start on the same lane re-keys it (Claude: call id → task id).
    final callId = asString(event['parentCallId']) ?? _laneByAgent[agentId] ?? agentId;
    _lane(callId)
      ..agentId = agentId
      ..parentAgentId = asString(event['parentAgentId'])
      ..depth = asInt(event['depth']) ?? 1
      ..description = asString(event['description']) ?? ''
      ..kind = asString(event['kind'])
      ..model = asString(event['model'])
      ..background = event['background'] == true
      ..status = 'running';
    _laneByAgent[agentId] = callId;
  }

  void _laneUsage(AgentLane lane, Object? usage) {
    final map = asMap(usage);
    if (map == null) return;
    lane.tokens = asInt(map['total']) ?? lane.tokens;
    lane.toolUses = asInt(map['toolUses']) ?? lane.toolUses;
    lane.durationMs = asInt(map['durationMs']) ?? lane.durationMs;
  }

  // ── helpers ───────────────────────────────────────────────────────────────

  static TokenUsage? _usage(Object? json) {
    final map = asMap(json);
    if (map == null || map.isEmpty) return null;
    return TokenUsage(
      inputTokens: asInt(map['input']) ?? 0,
      outputTokens: asInt(map['output']) ?? 0,
      cacheReadTokens: asInt(map['cacheRead']),
      cacheWriteTokens: asInt(map['cacheWrite']),
    );
  }

  static String _tail(String text, int max) => text.length > max ? text.substring(text.length - max) : text;

  static String? _blocksText(Object? content) {
    final blocks = asList(content);
    if (blocks == null) return null;
    return blocks.map(asMapOrEmpty).map((b) => asString(b['text']) ?? '').join();
  }

  /// `cat -n`-style lines (`   12→text`, `12\ttext`) as DSH's read window.
  static List<Map<String, Object?>>? _numbered(String text) {
    final pattern = RegExp(r'^\s*(\d+)(?:→|\t)(.*)$');
    final lines = const LineSplitter().convert(text);
    if (lines.isEmpty) return null;
    final out = <Map<String, Object?>>[];
    for (final line in lines) {
      final match = pattern.firstMatch(line);
      if (match == null) return null;
      out.add({'number': int.parse(match.group(1)!), 'text': match.group(2)});
    }
    return out;
  }

  static String? _searchText(JsonMap view) {
    final lines = <String>[];
    final files = asList(view['files']);
    if (files != null) {
      for (final file in files.map(asMapOrEmpty)) {
        lines.add(asString(file['path']) ?? '');
        for (final match in asListOrEmpty(file['matches']).map(asMapOrEmpty)) {
          lines.add('  ${asInt(match['lineNumber']) ?? ''}: ${asString(match['line']) ?? ''}');
        }
      }
    } else {
      lines.addAll(asStringList(view['paths']));
    }
    if (lines.isEmpty) return null;
    final total = asInt(view['total']);
    if (view['truncated'] == true && total != null) lines.add('… $total');
    return lines.join('\n');
  }

  static bool _hasSnippet(String arguments) {
    final args = asMap(tryDecodeJson(arguments));
    return args?['old_string'] is String && args?['new_string'] is String;
  }

  /// `{path, oldText, newText}` as given, or `{path, patch}` (Codex) turned
  /// into one old/new block per hunk so DSH's diff view and counts work.
  static List<({String path, String? oldText, String newText})> _diffs(Object? json) {
    final out = <({String path, String? oldText, String newText})>[];
    for (final diff in asListOrEmpty(json).map(asMapOrEmpty)) {
      final path = asString(diff['path']) ?? '';
      final patch = asString(diff['patch']);
      if (patch != null) {
        out.addAll([for (final (before, after) in _hunks(patch)) (path: path, oldText: before, newText: after)]);
        continue;
      }
      final newText = asString(diff['newText']);
      if (newText != null) out.add((path: path, oldText: asString(diff['oldText']), newText: newText));
    }
    return out;
  }

  static List<(String?, String)> _hunks(String patch) {
    final hunks = <(String?, String)>[];
    var before = <String>[];
    var after = <String>[];
    var started = false;
    void flush() {
      if (started) hunks.add((before.isEmpty ? null : before.join('\n'), after.join('\n')));
    }

    for (final line in const LineSplitter().convert(patch)) {
      if (line.startsWith('@@')) {
        flush();
        before = [];
        after = [];
        started = true;
        continue;
      }
      if (line.startsWith('---') || line.startsWith('+++') || line.startsWith(r'\')) continue;
      started = true;
      if (line.startsWith('+')) {
        after.add(line.substring(1));
      } else if (line.startsWith('-')) {
        before.add(line.substring(1));
      } else {
        final text = line.startsWith(' ') ? line.substring(1) : line;
        before.add(text);
        after.add(text);
      }
    }
    flush();
    return hunks;
  }

  static ToolChatItem _tool(
    ToolChatItem tool, {
    ToolStatus? status,
    List<Part>? parts,
    Map<String, Object?>? meta,
    Object? approval = _keep,
  }) => ToolChatItem(
    callId: tool.callId,
    name: tool.name,
    arguments: tool.arguments,
    status: status ?? tool.status,
    seq: tool.seq,
    callSeq: tool.callSeq,
    resultParts: parts ?? tool.resultParts,
    pendingApproval: identical(approval, _keep) ? tool.pendingApproval : approval as ApprovalRequest?,
    meta: meta ?? tool.meta,
  );

  static const _keep = Object();

  static AssistantChatItem _assistant(
    AssistantChatItem item, {
    String? text,
    String? reasoning,
    bool? streaming,
    bool? interrupted,
  }) => AssistantChatItem(
    id: item.id,
    rowKey: item.rowKey,
    seq: item.seq,
    time: item.time,
    text: text ?? item.text,
    reasoning: reasoning ?? item.reasoning,
    streaming: streaming ?? item.streaming,
    interrupted: interrupted ?? item.interrupted,
    usage: item.usage,
    model: item.model,
  );

  /// A backend's tool in DSH's vocabulary: Claude's names, Codex's items and
  /// ACP kinds map onto `bash` / `read` / `write` / `edit` / `grep` / `glob` /
  /// `web_fetch` / `web_search` / `subagent` / `todo_write` /
  /// `ask_user_question` / `skill` / `read_image` (MCP tools keep their
  /// `mcp__…` names) with the arguments DSH's cards read. [_Normal.hidden]:
  /// drawn elsewhere (Claude's Task* list feeds the todo dock).
  /// A call as it would show in a chat, for a place that has nothing but its name and
  /// what it is about.
  static ToolChatItem callOf(String name, JsonMap args, {String? title}) {
    final normal = _normalize(name, jsonEncode(args), title == null ? null : {'title': title});
    return ToolChatItem(
      callId: '',
      name: normal.name,
      arguments: jsonEncode(normal.args),
      status: ToolStatus.running,
      meta: normal.meta,
    );
  }

  static _Normal _normalize(String name, String argsJson, JsonMap? view) {
    final args = asMapOrEmpty(tryDecodeJson(argsJson));
    final title = asString(view?['title']);
    final display = asString(view?['displayKey']) ?? '';
    String? first(List<String> keys) => keys.map((k) => asString(args[k])).nonNulls.firstOrNull;
    _Normal to(String name, Map<String, Object?> args, {Map<String, Object?>? meta}) => _Normal(name, {
      for (final entry in args.entries)
        if (entry.value != null) entry.key: entry.value,
    }, meta);

    // The Host's own tools for talking to other agents, as a DSH session has them.
    // An ACP agent names the tool in the title.
    if ([name, title ?? ''].where((each) => each.startsWith('mcp__peers__')).firstOrNull case final own?) {
      final tool = own.substring('mcp__peers__'.length);
      return _Normal(tool == 'peers' ? tool : 'peers_$tool', args, null);
    }
    switch (name) {
      case 'Bash' || 'PowerShell' || 'execute':
        return to('bash', {
          'command': first(['command', 'cmd']) ?? title,
          'description': args['description'],
        });
      case 'Read' || 'read':
        return to('read', {
          'file_path': first(['file_path', 'path']) ?? title,
          'offset': args['offset'],
          'limit': args['limit'],
        });
      case 'Write':
        return to('write', {
          'file_path': first(['file_path', 'path']),
          'content': args['content'],
        });
      case 'Edit' || 'edit':
        return to('edit', {
          'file_path': first(['file_path', 'path']) ?? title,
          'old_string': args['old_string'],
          'new_string': args['new_string'],
        }, meta: _diffMeta(view));
      case 'MultiEdit':
        return to('edit', {
          'file_path': first(['file_path']),
        }, meta: _diffMeta(view));
      case 'NotebookEdit':
        return to('edit', {
          'file_path': first(['notebook_path', 'file_path']),
        });
      case 'Glob':
        return to('glob', {
          'pattern': first(['pattern']) ?? title,
          'path': args['path'],
        });
      case 'Grep' || 'search':
        return to('grep', {
          'pattern': first(['pattern', 'query']) ?? title,
          'path': args['path'],
        });
      case 'WebFetch' || 'fetch':
        return to('web_fetch', {
          'url': first(['url']) ?? title,
          'prompt': args['prompt'],
        });
      case 'WebSearch' || 'web_search':
        return to('web_search', {
          'query': first(['query']) ?? title,
        });
      case 'Agent' || 'Task':
        return to('subagent', {
          'description': first(['description', 'nickname']) ?? title,
          'prompt': first(['prompt', 'message']),
        });
      case 'collab_agent':
        // Codex: only a spawn starts a lane of its own; a wait, a message or
        // a close is about lanes that exist, and opens none.
        final tool = asString(args['tool']) ?? '';
        return to('subagent', {
          'description': title,
          'prompt': first(['prompt', 'message']),
        }, meta: tool.isEmpty || tool == 'spawnAgent' ? null : {'collab': tool});
      case 'update_steps':
        // agy's step list feeds the to-do dock, as Claude's Task* tools do.
        return const _Normal.hidden();
      case 'TodoWrite':
        return to('todo_write', {'todos': args['todos']});
      case 'TaskCreate' || 'TaskUpdate' || 'TaskList' || 'TaskGet':
        return const _Normal.hidden();
      case 'AskUserQuestion':
        return to('ask_user_question', {
          'questions': [
            for (final (i, q) in asListOrEmpty(args['questions']).map(asMapOrEmpty).indexed) {...q, 'id': 'q$i'},
          ],
        });
      case 'Skill':
        return to('skill', {
          'name': first(['skill', 'name']) ?? title,
        });
      case 'view_image':
        return to('read_image', {
          'path': first(['path']) ?? title,
        });
      case 'apply_patch':
        final diffs = _diffs(view?['diffs']);
        if (diffs.length == 1 && diffs.single.oldText == null) {
          return to('write', {'file_path': diffs.single.path, 'content': diffs.single.newText});
        }
        return to('edit', {'file_path': diffs.firstOrNull?.path ?? title}, meta: _diffMeta(view));
      case 'shell' || 'user_shell':
        if (display.contains('read')) return to('read', {'file_path': title});
        if (display.contains('grep')) return to('grep', {'pattern': title});
        if (display.contains('glob')) return to('glob', {'pattern': title});
        final command = asList(args['command'])?.whereType<String>().join(' ') ?? first(['command']);
        return to('bash', {'command': view?['card'] == 'terminal' ? title ?? command : command ?? title});
    }
    return _Normal(name, args.isEmpty && title != null ? {'description': title} : args, null);
  }

  static Map<String, Object?>? _diffMeta(JsonMap? view) {
    final diffs = _diffs(view?['card'] == 'diff' ? view!['diffs'] : null);
    if (diffs.isEmpty) return null;
    return {
      'diffs': [
        for (final d in diffs) {'oldText': ?d.oldText, 'newText': d.newText},
      ],
    };
  }
}

class _Normal {
  const _Normal(this.name, this.args, this.meta) : hidden = false;
  const _Normal.hidden() : name = '', args = null, meta = null, hidden = true;

  final String name;
  final Map<String, Object?>? args;
  final Map<String, Object?>? meta;
  final bool hidden;

  String get encoded => jsonEncode(args ?? const {});
}

/// One turn as it builds: bounds in the transcript's seq space, a model
/// span per reported usage, a tool span per call.
class _Turn {
  _Turn(this.number, this.startSeq, this.start);

  final int number;
  int startSeq;
  final DateTime start;
  bool hasContent = false;
  int? endSeq;
  DateTime? end;
  TurnEndReason? reason;
  final spans = <TraceSpan>[];
  final _tools = <String, int>{};

  void span({required int seq, required DateTime time, required TokenUsage? usage, String? model}) {
    final models = spans.where((s) => s.kind == TraceKind.model);
    spans.add(
      TraceSpan(
        kind: TraceKind.model,
        step: models.length,
        seq: seq,
        start: models.lastOrNull?.end ?? start,
        end: time,
        usage: usage,
        model: model,
      ),
    );
  }

  void tool(int seq, DateTime time, String callId, String name, String arguments) {
    _tools[callId] = spans.length;
    spans.add(
      TraceSpan(
        kind: TraceKind.tool,
        step: spans.length,
        seq: seq,
        start: time,
        callId: callId,
        toolName: name,
        arguments: arguments,
      ),
    );
  }

  void toolEnd(String? callId, DateTime time, bool failed) {
    final index = callId == null ? null : _tools[callId];
    if (index == null) return;
    final span = spans[index];
    spans[index] = TraceSpan(
      kind: span.kind,
      step: span.step,
      seq: span.seq,
      start: span.start,
      end: time,
      callId: span.callId,
      toolName: span.toolName,
      arguments: span.arguments,
      failed: failed,
    );
  }

  void close(int seq, DateTime time, TurnEndReason reason) {
    endSeq = seq;
    end = time;
    this.reason = reason;
  }

  TurnTrace trace() => TurnTrace(
    turn: number,
    startSeq: startSeq,
    start: start,
    spans: List.unmodifiable(spans),
    endSeq: endSeq,
    end: end,
    endReason: reason,
  );
}

/// One of an agent's own answers to a permission request.
typedef AgentPermissionOption = ({String id, String kind, String label});

/// What an agent's permission request and question carry beyond DSH's own.
extension AgentApprovalRequest on ApprovalRequest {
  /// The backend's answers (`allow-once`, `allow-always`, `reject`…).
  List<AgentPermissionOption> get agentOptions => [
    for (final option in asListOrEmpty(raw['options']).map(asMapOrEmpty))
      (
        id: asString(option['id']) ?? '',
        kind: asString(option['kind']) ?? '',
        label: asString(option['label']) ?? asString(option['name']) ?? '',
      ),
  ];

  bool get offersAllowAlways => agentOptions.any((o) => o.kind == 'allow-always');

  /// Human-readable label of the first `allow-always` option when non-empty.
  String? get allowAlwaysLabel {
    final label = agentOptions.where((o) => o.kind == 'allow-always').firstOrNull?.label.trim();
    return label == null || label.isEmpty ? null : label;
  }
}

/// How an agent's question is answered: a plan to approve, a sign-in step,
/// or an ordinary question.
extension AgentQuestionRequest on UserQuestionRequest {
  JsonMap get _first => asMapOrEmpty(asListOrEmpty(raw['questions']).firstOrNull);

  bool get isPlanReview => questions.firstOrNull?.intent?['kind'] == 'plan-review';

  /// The plan's 「go ahead」 label, the other ways to go ahead, and 「keep planning」.
  ({String approve, List<String> also, String? decline}) get planChoices {
    final intent = questions.firstOrNull?.intent ?? const {};
    return (
      approve: asString(intent['approve']) ?? questions.firstOrNull?.options.firstOrNull?.label ?? '',
      also: asStringList(intent['approveAlso']),
      decline: asString(intent['decline']),
    );
  }

  bool get isSignIn => _first['purpose'] == 'auth' || _first['secret'] == true || _first['link'] is String;

  /// A key or code that is never shown again.
  bool get isSecret => _first['secret'] == true;
  String? get link => asString(_first['link']);
  bool get allowsFreeText => _first['hideCustomInput'] != true;
}
