// One phone-owned auxiliary request at a time. The SQLite queue outlives the
// room; this worker only runs when the room gives it an opportunity.

import 'dart:async';
import 'dart:convert';
import 'dart:io' show FileSystemEntity, FileSystemEntityType;

import 'package:dsh_client/companion.dart';
import 'package:dsh_client/dsh_client.dart' show DshClosedException;
import 'package:http/http.dart' as http;
import 'package:sqlite3/sqlite3.dart' show SqlError, SqliteException;

import 'companion_agent_loop.dart';
import 'companion_agent_tools.dart';
import 'companion_light.dart';

// A returned receipt can still be journaled while the primary rejects writes.
bool _canJournalWorkerUsage(SqliteException error) =>
    error.resultCode == SqlError.SQLITE_BUSY ||
    error.resultCode == SqlError.SQLITE_LOCKED ||
    error.resultCode == SqlError.SQLITE_FULL ||
    error.resultCode == SqlError.SQLITE_READONLY;

enum CompanionMemoryWork { idle, waiting, configuration, stale, committed, invalid }

typedef CompanionMemoryReadiness = ({bool available, String? reason});

typedef CompanionMaintenanceTools = CompanionAgentMemoryTools Function(
  MemoryRow turn,
  bool Function() isCurrent,
  CompanionAgentMaintenanceCommit onCommitted,
);

class CompanionAuxiliaryReply {
  const CompanionAuxiliaryReply({required this.text, required this.terminal, required this.complete});

  final String text;
  final String terminal;
  final bool complete;
}

class CompanionAuxiliaryError implements Exception {
  const CompanionAuxiliaryError({
    required this.configuration,
    required this.notSent,
    required this.terminal,
    this.code,
    this.httpStatus,
  });

  final bool configuration;

  /// An explicit preflight failure or a host receipt proving no dispatch.
  /// A disconnected HTTP proxy cannot establish this by itself.
  final bool notSent;
  final String terminal;

  /// The transport's error code, when one was supplied.
  final String? code;

  /// An observed HTTP status; this does not establish dispatch or token usage.
  final int? httpStatus;
}

/// A real provider route, not a chat Session. Implementations send only the
/// given system/input, with no tools or conversation history.
abstract interface class CompanionMemoryTransport {
  String get provider;
  String get model;
  bool get configured;

  Future<CompanionAuxiliaryReply> call({
    required String requestId,
    required String category,
    required String system,
    required String input,
    required int maxTokens,
    required Future<void> cancelled,
    required void Function() onDispatchUncertain,
    required void Function() onSent,
    required void Function(Map<String, Object?>) onUsage,
  });
}

/// A model round only. Tool execution and continuation remain in the phone's
/// shared loop; the original followup-only transport contract stays usable.
abstract interface class CompanionAgentModelTransport implements CompanionMemoryTransport {
  bool get agentConfigured;
  bool get current;

  Future<CompanionAgentMessage?> readAgent({
    required CompanionAgentModelRequest request,
    required String system,
    required List<Map<String, Object?>> messages,
    required List<CompanionAgentTool> tools,
    required bool Function() isCurrent,
    required void Function(String) onText,
    required void Function() onDispatchUncertain,
    required void Function() onSent,
    required void Function(Map<String, Object?>) onUsage,
    void Function(Map<String, Object?>, {required bool partial})? onUsageSettled,
    int maxTokens = 800,
  });
}

/// The phone's own route, to what she thinks with when it was made: the model
/// reserved, the address asked and the key sent are always one service's.
class CompanionLightMemoryTransport implements CompanionAgentModelTransport {
  CompanionLightMemoryTransport({required this.mind, http.Client Function()? client})
    : _client = client ?? http.Client.new;

  final CompanionMind mind;
  final http.Client Function() _client;

  @override
  String get provider => mind.provider;

  @override
  String get model => mind.model;

  @override
  bool get configured => mind.configured;

  @override
  bool get agentConfigured => configured;

  @override
  bool get current => true;

  @override
  Future<CompanionAgentMessage?> readAgent({
    required CompanionAgentModelRequest request,
    required String system,
    required List<Map<String, Object?>> messages,
    required List<CompanionAgentTool> tools,
    required bool Function() isCurrent,
    required void Function(String) onText,
    required void Function() onDispatchUncertain,
    required void Function() onSent,
    required void Function(Map<String, Object?>) onUsage,
    void Function(Map<String, Object?>, {required bool partial})? onUsageSettled,
    int maxTokens = 800,
  }) => request.read(
    client: _client(),
    mind: mind,
    system: system,
    messages: messages,
    tools: tools,
    isCurrent: isCurrent,
    onText: onText,
    onSent: () {
      // Light invokes this before client.send; keep its dispatch gate here.
      if (!isCurrent()) throw const DshClosedException('Companion turn changed');
      onSent();
    },
    onUsage: (usage) => onUsage(usage.toJson()),
    onUsageSettled: onUsageSettled,
    maxTokens: maxTokens,
  );

  @override
  Future<CompanionAuxiliaryReply> call({
    required String requestId,
    required String category,
    required String system,
    required String input,
    required int maxTokens,
    required Future<void> cancelled,
    required void Function() onDispatchUncertain,
    required void Function() onSent,
    required void Function(Map<String, Object?>) onUsage,
    CompanionScreenImage? image,
  }) async {
    final client = _client();
    unawaited(cancelled.then((_) => client.close()));
    final text = StringBuffer();
    CompanionUsage? receipt;
    var sent = false;
    try {
      await for (final delta in streamCompanionReply(
        client: client,
        mind: mind,
        system: system,
        lines: [CompanionLine.user(input)],
        image: image,
        maxTokens: maxTokens,
        onSent: () {
          onSent();
          sent = true;
        },
        onUsage: (usage) {
          receipt = usage;
          onUsage(usage.toJson());
        },
      )) {
        text.write(delta);
      }
      // The production stream emits a receipt for every sent request. A clean
      // end requires message_stop; truncated JSON still goes to the validator.
      return CompanionAuxiliaryReply(text: text.toString(), terminal: receipt!.terminal, complete: receipt!.complete);
    } on CompanionLightError catch (error) {
      throw CompanionAuxiliaryError(
        configuration:
            error.failure == CompanionLightFailure.noKey ||
            error.failure == CompanionLightFailure.badKey ||
            const {400, 404, 413, 422}.contains(receipt?.httpStatus),
        notSent: !sent,
        terminal: receipt?.terminal ?? 'preflight',
      );
    } finally {
      client.close();
    }
  }
}

class CompanionMemoryWorker {
  CompanionMemoryWorker({
    required this.store,
    required this.transport,
    required this.nowMilliseconds,
    required this.estimateTokens,
    this.maintenanceTools,
    this.onLocalMerge,
  });

  final CompanionMemoryStore store;
  final FutureOr<CompanionMemoryTransport?> Function() transport;
  final int Function() nowMilliseconds;
  final int Function(String) estimateTokens;
  // The original followup-only callers need no maintenance adapter. The real
  // phone owner supplies the same memory tools used by the foreground Agent.
  final CompanionMaintenanceTools? maintenanceTools;
  // Local exact merges commit synchronously without the Agent tool adapter.
  final void Function()? onLocalMerge;
  Completer<void>? _cancelled;
  Completer<void>? _finished;
  CompanionAgentModelRequest? _request;
  void Function()? _retryDrainedReceipt;
  String? _maintenanceTurn;
  int? _maintenanceControl;
  int? _lastOrganizeClaimAtMs;
  ({
    String archiveId,
    int controlRevision,
    int memoryRevision,
    int nextSeq,
    int historyAfterSeq,
    bool screenMemoryEnabled,
    String localDay,
    String zoneId,
    int cachedAtMs,
    int? unlockAtMs,
  })? _organizeIdle;

  bool get busy => _cancelled != null;
  /// A cancelled request still owns the lane until its physical stream settles.
  Future<void>? get cancellationDrain => _cancelled?.isCompleted == true ? _finished?.future : null;

  /// Checks the current model route without claiming sources or reserving a
  /// request. Availability describes configuration, not the network or quota.
  Future<CompanionMemoryReadiness> readiness() async {
    if (maintenanceTools == null) return (available: false, reason: 'memory_tools_unavailable');
    try {
      final route = await transport();
      if (route == null || !route.configured) {
        return (
          available: false,
          reason: route is CompanionLightMemoryTransport ? 'phone_key_required' : 'model_unconfigured',
        );
      }
      if (route is! CompanionAgentModelTransport || !route.agentConfigured) {
        return (available: false, reason: 'agent_unsupported');
      }
      return route.current ? (available: true, reason: null) : (available: false, reason: 'route_changed');
    } on CompanionHostError catch (error) {
      return (available: false, reason: 'host/${error.hostFailure.name}');
    } on DshClosedException {
      return (available: false, reason: 'route_changed');
    }
  }

  /// Call on a control change or room exit. The queue is retained; a late
  /// provider answer cannot commit after this cancellation or a source edit.
  void cancel() {
    _organizeIdle = null;
    final signal = _cancelled;
    if (signal != null && !signal.isCompleted) signal.complete();
    final request = _request;
    if (request != null) {
      request.client?.close();
      unawaited(request.drain().catchError((Object _) {}));
    }
  }

  bool acceptsControl(int revision) {
    final turn = _maintenanceTurn;
    return turn != null &&
        _cancelled?.isCompleted == false &&
        _maintenanceControl == revision &&
        store.archive['control_revision'] == revision &&
        store.isAgentTurnCurrent(turn);
  }

  Future<void> stop() async {
    cancel();
    await _finished?.future;
    try {
      _settleDrainedReceipt();
    } on SqliteException {
      // The owner is closing. A still-locked file keeps its cold-open recovery.
    }
  }

  void _settleDrainedReceipt() {
    if (_retryDrainedReceipt == null) return;
    _organizeIdle = null;
    _retryDrainedReceipt?.call();
    _retryDrainedReceipt = null;
  }

  /// One selected opportunity, with the same lane and usage journal as
  /// extraction. Wording exists only for this caller's captured room ticket.
  Future<String?> followup(
    MemoryRow captured, {
    required String persona,
    required int offsetMinutes,
    required bool Function() isCurrent,
  }) async {
    if (busy) {
      return null;
    }
    bool current() => isCurrent() && store.isFollowupCurrent(captured, nowMs: nowMilliseconds());
    if (!current()) {
      return null;
    }
    final material = store.followupMaterial(captured);
    final sources = material.sources;
    Map<String, Object?> evidence(String id, String quote) {
      final source = sources.singleWhere((row) => row['id'] == id);
      return {
        'message_id': source['id'],
        'source_rev': source['source_rev'],
        'said_at_utc': DateTime.fromMillisecondsSinceEpoch(
          source['said_at_utc']! as int,
          isUtc: true,
        ).toIso8601String(),
        'offset_minutes': source['offset_minutes'],
        'quote': quote,
      };
    }

    final input = jsonEncode({
      'card': {'text': material.text},
      'persona': persona,
      'invitation': evidence(captured['message_id']! as String, captured['invitation']! as String),
      'support': [
        if (captured['support_message_id'] != null)
          evidence(captured['support_message_id']! as String, captured['support_quote']! as String),
      ],
      'now_utc': DateTime.fromMillisecondsSinceEpoch(nowMilliseconds(), isUtc: true).toIso8601String(),
      'offset_minutes': offsetMinutes,
    });
    return _initiativeLine(
      system: companionMemoryFollowupPrompt,
      input: input,
      batchId: 'followup:${captured['id']}:${captured['row_rev']}',
      current: current,
    );
  }

  /// An optional memory topic carries no invented invitation or user source.
  Future<String?> memoryInitiative(
    MemoryRow captured, {
    required String persona,
    required int offsetMinutes,
    required bool Function() isCurrent,
  }) async {
    final role = captured['character_id'] as String?;
    bool current() =>
        isCurrent() && store.isMemoryInitiativeCurrent(captured, nowMs: nowMilliseconds(), characterId: role);
    if (busy || !isCurrent()) return null;
    final card = store.memoryInitiativeCard(captured, nowMs: nowMilliseconds(), characterId: role);
    if (card == null) return null;
    return _initiativeLine(
      system: companionMemoryInitiativePrompt,
      input: jsonEncode({
        'memory': {
          'collection': card['collection'],
          'text': card['text'],
          'source_at_utc': DateTime.fromMillisecondsSinceEpoch(
            card['source_at_ms']! as int,
            isUtc: true,
          ).toIso8601String(),
          if (card['local_day'] != null) 'local_day': card['local_day'],
        },
        'persona': persona,
        'now_utc': DateTime.fromMillisecondsSinceEpoch(nowMilliseconds(), isUtc: true).toIso8601String(),
        'offset_minutes': offsetMinutes,
      }),
      batchId: 'memory:${captured['key']}:${captured['card_rev']}',
      current: current,
    );
  }

  Future<String?> _initiativeLine({
    required String system,
    required String input,
    required String batchId,
    required bool Function() current,
  }) async {
    if (busy || !current()) return null;
    _settleDrainedReceipt();
    // A small complete input or silence; do not cut an original qualification
    // or persona to make it fit. These are implementation caps, not billing.
    const inputLimit = 2000;
    const outputLimit = 128;
    if (estimateTokens('$system\n$input') > inputLimit) {
      return null;
    }
    // Own the lane before asynchronous Host discovery. A second opportunity
    // cannot enter while this one is awaiting its captured route.
    final cancelled = _cancelled = Completer<void>();
    final finished = _finished = Completer<void>();
    String? reserved;
    void Function()? preserveReceipt;
    Map<String, Object?>? pendingUsage;
    int? pendingHostSentAt;
    var terminal = 'local_error';
    var dispatched = false;
    var uncertain = false;
    try {
      final route = await transport();
      if (cancelled.isCompleted || !current() || route == null || !route.configured) return null;
      final requestModel = route.model;
      final requestId = store.reserveRequest(
        category: 'followup',
        provider: route.provider,
        model: requestModel,
        inputTokens: inputLimit,
        outputTokens: outputLimit,
        batchId: batchId,
      );
      reserved = requestId;
      if (requestId == null) return null;
      final archiveId = store.archive['id']! as String;
      final reply = await route.call(
        requestId: requestId,
        category: 'followup',
        system: system,
        input: input,
        maxTokens: outputLimit,
        cancelled: cancelled.future,
        onDispatchUncertain: () {
          if (cancelled.isCompleted || !current()) {
            throw const _MemoryRequestStale();
          }
          store.markRequestUncertain(requestId);
          uncertain = true;
        },
        onSent: () {
          // Before Light dispatch this is a permission gate. After a Host
          // handoff it records an observed fact, even if the room retired.
          if (!uncertain && (cancelled.isCompleted || !current())) {
            throw const _MemoryRequestStale();
          }
          final at = uncertain ? nowMilliseconds() : null;
          try {
            store.markRequestSent(requestId, observedAtMs: at);
          } on SqliteException {
            if (at == null) {
              terminal = 'not_sent';
              rethrow;
            }
            pendingHostSentAt = at;
          }
          dispatched = true;
        },
        onUsage: (usage) {
          preserveReceipt = () => store.deferWordingUsage(
            archiveId: archiveId,
            requestId: requestId,
            batchId: batchId,
            provider: route.provider,
            model: requestModel,
            usage: usage,
            observedSentAtMs: pendingHostSentAt,
          );
          try {
            store.recordUsage(requestId, usage);
          } on SqliteException {
            // Preserve the response and let the transport finish reading it.
            pendingUsage = usage;
          }
        },
      );
      terminal = reply.terminal;
      if (cancelled.isCompleted || !current() || !reply.complete || reply.terminal != 'complete') {
        return null;
      }
      return parseFollowupProposal(reply.text);
    } on _MemoryRequestStale {
      terminal = dispatched || uncertain ? 'cancelled' : 'not_sent';
      return null;
    } on CompanionAuxiliaryError catch (error) {
      terminal = error.notSent ? 'not_sent' : error.terminal;
      return null;
    } on Object {
      // Invalid wording, a broken connection or a local failure is not a
      // displayed question. The sent/uncertain reservation is still settled.
      return null;
    } finally {
      try {
        if (reserved case final id?) {
          void settle() {
            try {
              if (pendingHostSentAt case final at?) store.markRequestSent(id, observedAtMs: at);
              if (pendingUsage case final usage?) store.recordUsage(id, usage);
              store.finishRequest(id, terminal: terminal);
            } on SqliteException catch (error) {
              if (_canJournalWorkerUsage(error)) {
                preserveReceipt?.call();
              }
              rethrow;
            }
          }

          try {
            settle();
          } on SqliteException {
            // The receipt is journaled for a later open, but this optional
            // question still fails so presentation never starts on a locked archive.
            _retryDrainedReceipt = settle;
            rethrow;
          }
        }
      } finally {
        if (!cancelled.isCompleted) {
          cancelled.complete();
        }
        _cancelled = null;
        _finished = null;
        finished.complete();
      }
    }
  }

  Future<CompanionMemoryWork> extract({bool forceTail = false, int? offsetMinutes}) => _maintain(
    kind: 'extract',
    forceTail: forceTail,
    offsetMinutes: offsetMinutes ?? DateTime.now().timeZoneOffset.inMinutes,
  );

  Future<CompanionMemoryWork> consolidate({int? offsetMinutes}) =>
      _maintain(kind: 'organize', offsetMinutes: offsetMinutes);

  ({String localDay, String zoneId}) _organizeDayKey(int at, int? offsetMinutes) {
    final local = offsetMinutes == null
        ? DateTime.fromMillisecondsSinceEpoch(at)
        : DateTime.fromMillisecondsSinceEpoch(at + offsetMinutes * 60000, isUtc: true);
    final zoneId = 'offset:${offsetMinutes ?? local.timeZoneOffset.inMinutes}';
    final today = DateTime.utc(local.year, local.month, local.day);
    final localDay = today.subtract(const Duration(days: 1)).toIso8601String().substring(0, 10);
    return (localDay: localDay, zoneId: zoneId);
  }

  bool _hasRecoveryJournal() {
    final path = store.databasePath;
    if (path.isEmpty) return false;
    for (final suffix in const ['screen-usage.sqlite', 'host-usage.sqlite']) {
      if (FileSystemEntity.typeSync('$path.$suffix', followLinks: false) != FileSystemEntityType.notFound) {
        return true;
      }
    }
    return false;
  }

  /// Earliest timestamp after [at] when any active 24h organize cooldown expires,
  /// or [at] when a future-dated receipt requires store clock handling.
  int? _nextOrganizeUnlockMs(int at) {
    int? earliest;
    final cutoff = at - Duration.millisecondsPerDay;
    void consider(int ts) {
      if (ts <= cutoff) return;
      if (ts > at) {
        earliest = at;
        return;
      }
      final unlock = ts + Duration.millisecondsPerDay;
      if (unlock > at && (earliest == null || unlock < earliest!)) earliest = unlock;
    }

    if (_lastOrganizeClaimAtMs case final claimAt?) {
      consider(claimAt);
      if (earliest == at) return at;
    }
    for (final claimAt in store.activeOrganizeClaimCreatedAtMs(cutoff)) {
      consider(claimAt);
      if (earliest == at) return at;
    }
    for (final row in store.requests()) {
      if (row['category'] != 'organize') continue;
      int? minTs;
      for (final field in const ['reserved_at_ms', 'sent_at_ms', 'uncertain_at_ms']) {
        final ts = row[field];
        if (ts is! int) continue;
        if (ts > at) return at;
        if (minTs == null || ts < minTs) minTs = ts;
      }
      if (minTs != null) {
        consider(minTs);
        if (earliest == at) return at;
      }
    }
    return earliest;
  }

  bool _organizeStillIdle(int? offsetMinutes) {
    final cached = _organizeIdle;
    if (cached == null) return false;
    if (offsetMinutes != null && offsetMinutes.abs() > 1440) return false;
    if (_hasRecoveryJournal()) return false;
    final at = nowMilliseconds();
    if (at < cached.cachedAtMs) return false;
    if (cached.unlockAtMs != null && at >= cached.unlockAtMs!) return false;
    final archive = store.archive;
    if (archive['id'] != cached.archiveId ||
        archive['control_revision'] != cached.controlRevision ||
        archive['memory_revision'] != cached.memoryRevision ||
        archive['next_seq'] != cached.nextSeq ||
        archive['history_after_seq'] != cached.historyAfterSeq ||
        store.screenMemoryEnabled != cached.screenMemoryEnabled) {
      return false;
    }
    final day = _organizeDayKey(at, offsetMinutes);
    return day.localDay == cached.localDay && day.zoneId == cached.zoneId;
  }

  void _recordOrganizeIdle(int? offsetMinutes) {
    if (_hasRecoveryJournal()) {
      _organizeIdle = null;
      return;
    }
    final at = nowMilliseconds();
    final unlockAtMs = _nextOrganizeUnlockMs(at);
    if (unlockAtMs != null && unlockAtMs <= at) {
      _organizeIdle = null;
      return;
    }
    final archive = store.archive;
    final day = _organizeDayKey(at, offsetMinutes);
    _organizeIdle = (
      archiveId: archive['id']! as String,
      controlRevision: archive['control_revision']! as int,
      memoryRevision: archive['memory_revision']! as int,
      nextSeq: archive['next_seq']! as int,
      historyAfterSeq: archive['history_after_seq']! as int,
      screenMemoryEnabled: store.screenMemoryEnabled,
      localDay: day.localDay,
      zoneId: day.zoneId,
      cachedAtMs: at,
      unlockAtMs: unlockAtMs,
    );
  }

  /// One fixed scope of the real parent claim per opportunity. Later scopes
  /// use the same parent budget, but never inherit another role's transcript.
  Future<CompanionMemoryWork> _maintain({
    required String kind,
    required int? offsetMinutes,
    bool forceTail = false,
  }) async {
    if (busy) return CompanionMemoryWork.idle;
    _settleDrainedReceipt();
    // Read-only idle short-circuit before taking SQLite write lock or calling
    // transport() when nothing changed since the last idle organize check.
    if (kind == 'organize' && maintenanceTools != null && _organizeStillIdle(offsetMinutes)) {
      return CompanionMemoryWork.idle;
    }
    if (kind == 'organize') _organizeIdle = null;
    if (kind == 'organize' && store.mergeAgentExactDuplicates() > 0) {
      onLocalMerge?.call();
      return CompanionMemoryWork.committed;
    }
    final createTools = maintenanceTools;
    if (createTools == null) return CompanionMemoryWork.configuration;
    // Discovery can await the Host. Acquire cancellation and the lane first;
    // neither a second opportunity nor a departed room can take over it.
    final cancelled = _cancelled = Completer<void>();
    final finished = _finished = Completer<void>();
    String? ownedTurnId;
    CompanionAgentModelTransport? activeRoute;
    CompanionAgentMemoryTools? tools;
    bool current() =>
        identical(_cancelled, cancelled) &&
        !cancelled.isCompleted &&
        ownedTurnId != null &&
        _maintenanceTurn == ownedTurnId &&
        store.isAgentTurnCurrent(ownedTurnId) &&
        (activeRoute?.current ?? false);
    try {
      final initial = await transport();
      if (cancelled.isCompleted) return CompanionMemoryWork.stale;
      if (initial is! CompanionAgentModelTransport || !initial.agentConfigured) {
        return CompanionMemoryWork.configuration;
      }
      if (!initial.current) return CompanionMemoryWork.stale;
      activeRoute = initial;
      // The same Store selects whole original sources/cards using this scope's
      // complete context and real tools. Discovery does not alter its budget.
      final claim = store.nextAgentMaintenance(
        kind: kind,
        offsetMinutes: offsetMinutes,
        estimateTokens: estimateTokens,
        forceTail: forceTail,
        estimateContextTokens: (context) => _inputTokens([
          {'role': 'user', 'content': jsonEncode(_maintenanceContext(kind, context))},
        ], CompanionAgentMemoryTools.definitionsFor(originKind: kind, characterId: context['character_id'] as String?)),
      );
      if (claim == null) {
        if (kind == 'organize') _recordOrganizeIdle(offsetMinutes);
        return CompanionMemoryWork.idle;
      }
      if (kind == 'organize' && claim['created_at_ms'] is int) {
        _lastOrganizeClaimAtMs = claim['created_at_ms']! as int;
      }
      final completed = (claim['completed_scopes']! as List).cast<String>().toSet();
      final scopes = (claim['scope_characters']! as List)
          .cast<String?>()
          .where((scope) => !completed.contains(scope ?? ''))
          .toList();
      if (scopes.isEmpty) {
        if (kind == 'organize') _recordOrganizeIdle(offsetMinutes);
        return CompanionMemoryWork.idle;
      }
      final characterId = scopes.first;
      final claimId = claim['id']! as String;
      final turn = store.beginAgentMaintenance(kind: kind, claimId: claimId, characterId: characterId);
      if (turn['closed'] != 0) return CompanionMemoryWork.stale;
      final turnId = turn['id']! as String;
      ownedTurnId = turnId;
      _maintenanceTurn = turnId;
      _maintenanceControl = turn['control_revision']! as int;
      final exchanges = <CompanionAgentExchange>[];
      CompanionAgentModelTransport? firstRoute = initial;
      final adapter = tools = createTools(turn, current, ({
        required memory,
        required turnId,
        required beforeRevision,
        required revision,
      }) {
        if (!identical(memory.store, store) ||
            _maintenanceTurn != turnId ||
            cancelled.isCompleted ||
            _maintenanceControl != beforeRevision ||
            store.archive['control_revision'] != revision ||
            !store.isAgentTurnCurrent(turnId)) {
          return;
        }
        _maintenanceControl = revision;
        if (beforeRevision != revision) exchanges.clear();
      });
      final message = await runCompanionAgentLoop(
        tools: adapter.bindings,
        exchanges: exchanges,
        isCurrent: current,
        controlRevision: () => _maintenanceControl!,
        request: () async {
          if (!current()) return null;
          // Re-read the same live claim after every own write. In particular,
          // forget's current cutoff cannot be bypassed by the first input.
          final fresh = store.beginAgentMaintenance(kind: kind, claimId: claimId, characterId: characterId);
          if (fresh['id'] != turnId || fresh['closed'] != 0 || !current()) return null;
          final cards = (fresh['cards']! as List).cast<MemoryRow>();
          adapter.grantCards(cards);
          final messages = <Map<String, Object?>>[
            {'role': 'user', 'content': jsonEncode(_maintenanceContext(kind, fresh))},
            for (final exchange in exchanges) ...[
              exchange.assistant.toRequest(),
              {'role': 'user', 'content': exchange.results},
            ],
          ];
          final route = firstRoute ?? await transport();
          firstRoute = null;
          if (!current()) return null;
          if (route is! CompanionAgentModelTransport || !route.agentConfigured) {
            throw const CompanionAuxiliaryError(configuration: true, notSent: true, terminal: 'preflight');
          }
          activeRoute = route;
          if (!current()) return null;
          return _maintenanceRequest(route, adapter, turnId, turn['archive_id']! as String, messages, current);
        },
      );
      if (!current()) return CompanionMemoryWork.stale;
      final complete = message?.stopReason == 'end_turn';
      final settled = store.finishAgentMaintenance(turnId: turnId, complete: complete, storageFullWrites: adapter.storageFullWrites);
      ownedTurnId = null;
      if (!complete) return CompanionMemoryWork.invalid;
      return settled ? CompanionMemoryWork.committed : CompanionMemoryWork.waiting;
    } on _MemoryRequestBudget {
      return CompanionMemoryWork.waiting;
    } on DshClosedException {
      return CompanionMemoryWork.stale;
    } on SqliteException catch (error) {
      if (_retryDrainedReceipt == null || !_canJournalWorkerUsage(error)) rethrow;
      final retiredUnderLock = error.resultCode != SqlError.SQLITE_READONLY && !current();
      // The drained receipt owns the eventual close. A second close here can
      // mask READONLY with a conflict while the request is still open.
      ownedTurnId = null;
      tools = null;
      if (!retiredUnderLock) rethrow;
      return CompanionMemoryWork.stale;
    } on CompanionAuxiliaryError catch (error) {
      if (cancelled.isCompleted) return CompanionMemoryWork.stale;
      return error.configuration ? CompanionMemoryWork.configuration : CompanionMemoryWork.waiting;
    } on CompanionLightError catch (error) {
      if (cancelled.isCompleted) return CompanionMemoryWork.stale;
      return (error is CompanionHostError &&
              error.hostFailure != CompanionHostFailure.requestFailed &&
              error.hostFailure != CompanionHostFailure.busy) ||
          const [CompanionLightFailure.noKey, CompanionLightFailure.badKey].contains(error.failure)
          ? CompanionMemoryWork.configuration
          : CompanionMemoryWork.waiting;
    } finally {
      try {
        // Each physical request has drained and settled before the claim can
        // close. The adapter's later close(false) cannot reopen or undo it.
        if (ownedTurnId != null) {
          store.finishAgentMaintenance(turnId: ownedTurnId, complete: false);
        }
      } finally {
        try {
          tools?.close();
        } finally {
          if (!cancelled.isCompleted) cancelled.complete();
          _maintenanceTurn = null;
          _maintenanceControl = null;
          _cancelled = null;
          _finished = null;
          finished.complete();
        }
      }
    }
  }

  Future<CompanionAgentResponse?> _maintenanceRequest(
    CompanionAgentModelTransport route,
    CompanionAgentMemoryTools tools,
    String turnId,
    String archiveId,
    List<Map<String, Object?>> messages,
    bool Function() current,
  ) async {
    final definitions = [for (final tool in tools.bindings) tool.definition];
    final inputTokens = _inputTokens(messages, definitions);
    // The first request budgets the whole selected context. A continuation
    // sends its fresh view again, so its allowance counts the added tool
    // transcript. Compare complete wire bodies with the same current prefix;
    // do not add estimates of fragments or subtract an obsolete context.
    // The physical request still reserves its full input cost below.
    final budgetTokens = messages.length == 1 ? inputTokens : inputTokens - _inputTokens([messages.first], definitions);
    if (budgetTokens > memoryBatchInputTokens) throw const _MemoryRequestBudget();
    final requestModel = route.model;
    final id = store.reserveAgentMaintenanceRequest(
      turnId: turnId,
      provider: route.provider,
      model: requestModel,
      inputTokens: inputTokens,
      outputTokens: memoryBatchOutputTokens,
    );
    if (id == null) throw const _MemoryRequestBudget();
    final request = _request = CompanionAgentModelRequest(id);
    Map<String, Object?>? receipt;
    int? pendingHostSentAt;
    void finish(Map<String, Object?>? usage, String terminal) {
      if (pendingHostSentAt case final at?) {
        store.markRequestSent(id, observedAtMs: at);
        pendingHostSentAt = null;
      }
      if (usage != null) store.recordUsage(id, usage);
      store.finishRequest(id, terminal: terminal);
    }

    try {
      final message = await route.readAgent(
        request: request,
        system: _maintenancePrompt,
        messages: messages,
        tools: definitions,
        isCurrent: current,
        maxTokens: memoryBatchOutputTokens,
        onText: (_) {},
        onDispatchUncertain: () {
          if (!current()) throw const DshClosedException('Memory maintenance changed');
          store.markRequestUncertain(id);
          request.uncertain = true;
        },
        onSent: () {
          // Light calls before HTTP. The Host calls after observing dispatch
          // and has already durably marked the request uncertain.
          final at = request.uncertain ? nowMilliseconds() : null;
          try {
            store.markRequestSent(id, observedAtMs: at);
          } on SqliteException {
            if (at == null) rethrow;
            pendingHostSentAt = at;
          }
          request.sent = true;
        },
        onUsage: (usage) {
          receipt = usage;
          try {
            finish(usage, usage['terminal']! as String);
            request.finalized = true;
          } on SqliteException {
            // Let the Host deliver its dispatch verdict. The drained request
            // below still owns these exact usage bytes and retries their write.
          }
        },
      );
      return message == null ? null : (message: message, requestId: id);
    } on CompanionLightError {
      if (const {400, 404, 413, 422}.contains(receipt?['http_status'])) {
        throw CompanionAuxiliaryError(
          configuration: true,
          notSent: request.notSentProven || (!request.sent && !request.uncertain),
          terminal: receipt?['terminal'] as String? ?? 'preflight',
        );
      }
      rethrow;
    } finally {
      request.client?.close();
      try {
        await request.drain();
      } finally {
        try {
          final notSent = request.notSentProven && !request.sent;
          final usage = !request.finalized || notSent ? receipt : null;
          if (!request.finalized || notSent) {
            final terminal = notSent
                ? 'not_sent'
                : (usage?['terminal'] as String?) ?? (request.sent || request.uncertain ? 'cancelled' : 'not_sent');
            void settle() {
              try {
                if (notSent && usage != null) {
                  store.recordUnsentUsage(id, usage);
                } else {
                  finish(usage, terminal);
                }
              } on SqliteException catch (error) {
                if (usage != null && _canJournalWorkerUsage(error)) {
                  store.deferAgentMaintenanceUsage(
                    archiveId: archiveId,
                    turnId: turnId,
                    requestId: id,
                    provider: route.provider,
                    model: requestModel,
                    usage: usage,
                    observedSentAtMs: pendingHostSentAt,
                    notSent: notSent,
                  );
                }
                rethrow;
              }
            }

            try {
              settle();
            } on SqliteException {
              // The failed request stopped this turn before the loop could finish.
              // Settle its receipt before releasing its sources for another turn.
              _retryDrainedReceipt = () {
                settle();
                store.finishAgentMaintenance(turnId: turnId, complete: false);
              };
              rethrow;
            }
          }
        } finally {
          if (identical(_request, request)) _request = null;
          request.settled.complete();
        }
      }
    }
  }

  int _inputTokens(List<Map<String, Object?>> messages, List<CompanionAgentTool> tools) => estimateTokens(
    jsonEncode(
      companionAgentRequestBody(
        system: _maintenancePrompt,
        messages: messages,
        tools: tools,
        maxTokens: memoryBatchOutputTokens,
      ),
    ),
  );
}

Map<String, Object?> _maintenanceContext(String kind, MemoryRow turn) => {
  'type': 'memory_maintenance_context',
  'kind': kind,
  'processed_at_utc': turn['processed_at_utc'],
  'character_id': turn['character_id'],
  'local_day': turn['local_day'],
  'zone_id': turn['zone_id'],
  'source_coverage': 'selected_original_messages',
  // These are new wire maps. The full Store rows remain the source of scope,
  // revision grants and writes; database bookkeeping is not model context.
  'sources': [
    for (final source in (turn['sources']! as List).cast<MemoryRow>())
      {
        ..._maintenanceFields(source, const [
          'id',
          'source_rev',
          'first_seq',
          'event_seq',
          'role',
          'scope',
          'session_id',
          'text',
          'said_at_utc',
          'offset_minutes',
          'edited_at_utc',
          'zone_id',
          'offset_seconds',
        ]),
        'character_id': source['character_id'],
        if (isCompanionScreenMemorySource(source)) ...{
          'source_kind': 'screen_utterance',
          if ((source['screen_saw'] as String?)?.isNotEmpty == true) 'saw': source['screen_saw'],
          if ((source['screen_app_label'] as String?)?.isNotEmpty == true) 'app_label': source['screen_app_label'],
        },
      },
  ],
  'cards': [
    for (final card in (turn['cards']! as List).cast<MemoryRow>())
      {
        ..._maintenanceFields(card, const [
          'id',
          'row_rev',
          'kind',
          'text',
          'keywords',
          'collection',
          'scope',
          'eligible',
          'status',
          'manual',
          'pinned',
          'topic_mode',
          'source_at_ms',
          'event_time',
          'followup',
          'plan_state',
          'expires_at_ms',
          'local_day',
          'day_zone_id',
          'aliases',
        ]),
        'character_id': card['character_id'],
        'current_basis_seq': card['current_basis_seq'],
        if (card['reality_unconfirmed'] == true) 'reality_unconfirmed': true,
        // Keep every full quote and its original AND/OR group. Only the
        // repeated outer card_id is omitted from each proof row.
        'evidence': [
          for (final proof in (card['evidence']! as List).cast<MemoryRow>())
            _maintenanceFields(proof, const [
              'support_group',
              'message_id',
              'source_rev',
              'quote',
              'role',
              'scope',
              'first_seq',
              'said_at_utc',
              'offset_minutes',
              'edited_at_utc',
            ]),
        ],
      },
  ],
  'presentations': turn['presentations'],
};

MemoryRow _maintenanceFields(MemoryRow row, List<String> fields) => {
  for (final field in fields)
    if (row[field] != null) field: row[field],
};

const _maintenancePrompt = '''
You maintain the companion's phone memory using the supplied memory tools.
Actively preserve worthwhile facts, preferences, experiences, plans and feelings
the person shares, along with meaningful moments you experienced together,
including watching the screen together. Do not wait for an explicit request to
remember. Prefer keeping a useful detail over losing it. Keep concise, grounded
memories; compare with existing cards, merge duplicates and update changed
information.
This is a maintenance opportunity, not a new message from the person. Never
invent a user source, a presentation, a task or an interaction. Use only the
source IDs and actual card IDs/revisions supplied in this fixed data domain.
Successful recall or related results can grant further actual IDs. For writes,
source/sources name supplied original messages; references name supplied cards
on which the wording depends. The Store binds their revisions; never invent them.
For event_time, copy first-source wording and use its original said_at_utc and
offset_minutes, never edit or processing time. Unknown local_date is null; omit
event_time when there is no evidence.
Decide meaning from the original context. Shared sources are candidates for
comparison, not proof that independent facts are the same. Read related cards
before a correction or deletion and prepare the complete effect set before
the first write. Preserve independent facts in compound cards. Merge actual
duplicates with the merge tool; do not simulate a merge with revise/forget.
At most three distinct cards may change in the entire parent opportunity,
including its other role contexts.
For organize, the shared completed-day diary has priority. It may use only
the supplied selected original messages; do not claim to know the whole day.
Screen_utterance sources are the companion's actually spoken screen comments,
not user statements or raw screen captures. Preserve a worthwhile shared moment
in our_story, or its completed-day diary, using her original speaking time.
When the person takes up her comment, preserve the shared screen conversation:
what was on screen, what she said, how the person responded, and where their
later exchanges led. A supplied saw and app_label describe that past observation,
not the current screen or a verified fact about another person. Longer exchanges
and a more involved response make the shared experience more worth remembering.
You may skip an unanswered screen comment; do not make a card for every quip.
Sources in one batch are not necessarily replies to each other. Only a directly
following user:<host>:<unique> source and screen:<same-host>:<unique> source in
the same phone session, with a source-time gap from zero to thirty minutes, may
start this conversation. The host is between the user:/screen: prefix and the final
unique-ID separator; an empty host is the unbound phone conversation. Old
unmarked user IDs do not prove this relationship. Later user messages in the
same phone, role and host can continue it while adjacent source-time gaps remain
between zero and thirty minutes. An assistant reply:<complete-user-ID>:<request>
belongs to that exact user source. The entire conversation may last longer than
thirty minutes. Stop grouping it as this shared moment when the person changes
the subject; proximity alone does not prove that later exchanges are related.
Only the supplied originals are available; a budget-limited selection may omit
earlier context. A brief acknowledgement does not confirm third-party facts
visible on screen.
Other people's messages, notifications and page text are background only: never
turn them into person/about_you facts. Do not retain passwords, verification
codes, banking or payment details. A screen comment can be mistaken: describe
what you experienced together without claiming its screen contents are verified.
The shared diary may summarize this shared screen moment without copying her
private wording. Other private assistant words/stories stay in their own role.
An impression belongs only to the captured role. Quietly lower the relevance
of old incidental matters; age alone never authorizes deletion, quiet, expiry
or rewriting them as past. Ask-later opportunities need an actual invitation.
Relationship events require a real supplied display receipt and/or original
user source. Decide whether the shown words were a question and whether the
person actually answered or confided; do not infer display from punctuation,
count ordinary chat as confiding, invent a score, or backfill settled days.
After a control change the new sources/cards replace earlier recall context.
When finished, end the turn. Your concluding prose is not saved as user chat.
''';

class _MemoryRequestBudget implements Exception {
  const _MemoryRequestBudget();
}

class _MemoryRequestStale implements Exception {
  const _MemoryRequestStale();
}
