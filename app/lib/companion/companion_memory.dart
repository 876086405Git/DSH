// One database per phone folder, shared by both room modes and the memories
// page. Relationship facts and maintenance belong to this same phone owner.

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:dsh_client/dsh_client.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqlite3/sqlite3.dart';

import 'companion_agent_tools.dart';
import 'companion_local.dart';
import 'companion_host_tasks.dart';
import 'companion_memory_embeddings.dart';
import 'companion_memory_worker.dart';
import 'companion_public_lookup.dart';
import 'companion_state.dart' show companionScreenOriginsProvider;
import 'companion_widget.dart';

const _screenMemoryKey = 'companion_screen_memory';
const _hostUsageRefresh = Duration(seconds: 15);
const _memoryBudgetKey = 'companion_memory_budget';

// All phone folders share this preference. Its cache changes before a platform
// write settles, so another owner must wait for the save or its rollback.
// Cleared once idle, so a later caller starts in its own zone instead of
// chaining onto a future from one that has already ended.
Future<void>? _budgetPreferencesTail;

Future<T> _withBudgetPreferences<T>(FutureOr<T> Function() operation) {
  final previous = _budgetPreferencesTail;
  final next = previous == null ? Future<T>.sync(operation) : previous.then<T>((_) => operation());
  final tail = next.then<void>((_) {}, onError: (Object _, StackTrace _) {});
  _budgetPreferencesTail = tail;
  tail.whenComplete(() {
    if (identical(_budgetPreferencesTail, tail)) _budgetPreferencesTail = null;
  });
  return next;
}

/// Key by the absolute folder path, not Directory object identity. This
/// provider stays alive across room visits; it owns the Dart connection. The
/// reminder executor uses the same database from its private native process.
final companionMemoryOwnerProvider = FutureProvider.family<CompanionMemoryOwner, String>((ref, rootPath) async {
  final root = Directory(rootPath);
  await root.create(recursive: true);
  final preferences = await SharedPreferences.getInstance();
  final requestBudget = await _withBudgetPreferences(() {
    final savedBudget = preferences.getString(_memoryBudgetKey);
    return savedBudget == null
        ? const CompanionMemoryBudget()
        : CompanionMemoryBudget.fromJson(jsonDecode(savedBudget) as Map<String, Object?>);
  });
  if (!ref.mounted) throw const DshClosedException('Memory owner closed');
  final origins = ref.read(companionScreenOriginsProvider)..attach(preferences);
  final memory = CompanionMemoryOwner(
    CompanionMemoryStore(
      sqlite3.open('${root.path}/memory.sqlite'),
      nowMilliseconds: () => DateTime.now().millisecondsSinceEpoch,
      screenMemoryEnabled: preferences.getBool(_screenMemoryKey) ?? true,
      requestBudget: requestBudget,
      legacyScreenHost: origins.recordedHost,
    ),
    CompanionLocal.at(root),
  );
  ref.onDispose(memory.dispose);
  return memory;
});

class CompanionMemoryOwner extends ChangeNotifier {
  CompanionMemoryOwner(
    this.store,
    this.legacy, {
    int Function()? nowMilliseconds,
    CompanionMemoryEmbeddings? embeddings,
  }) : _now = nowMilliseconds ?? (() => DateTime.now().millisecondsSinceEpoch),
       embeddings = embeddings ?? CompanionMemoryEmbeddings() {
    store.onParkedHostChatUsage = _retryUnwrittenHostUsage;
    store.onHostChatUsageImported = changed;
    _retryUnwrittenHostUsage();
  }

  final CompanionMemoryStore store;
  final CompanionLocal legacy;
  final CompanionMemoryEmbeddings embeddings;
  final int Function() _now;
  late final lookups = CompanionLookups(
    store: store,
    nowMilliseconds: _now,
    changed: changed,
    retainReceipt: retainReceipt,
  );
  late final hostTasks = CompanionHostTasks(store: store, changed: changed, retainReceipt: retainReceipt);
  // A newly opened owner can share this exact archive with an older draining one.
  static final _pendingChatOwners = <Object, CompanionMemoryOwner>{};
  late final Object _chatArchive = store.databasePath.isEmpty ? this : (store.databasePath, store.archiveId);
  final _chatWrites = <void Function()>[];
  final _queuedReplyJournals = <void Function(), bool Function(bool retrySeparately)>{};
  final _unwrittenChatReplies = <String, bool Function()>{};
  Future<void>? _chatWriteRetry;
  bool _flushingChatWrites = false;
  Future<bool>? _localMigration;
  Future<bool>? _widgetClear;
  final Map<DshClient, Future<bool>> _hostMigrations = {};
  final Set<Future<void>> _receipts = {};
  // Another owner can reopen this archive before an observed receipt has reached either file.
  static final _pendingHostUsageSaves = <Object, Future<void>>{};
  final Map<String, void Function()> _drainedScreenReceipts = {};
  final _queuedUsageReads = <String>{};
  final _usageReads = <String, ({DshClient client, Completer<void> done})>{};
  Timer? _hostUsageRetry;
  final Map<String, ({String host, int at, int delay})> _usageAttempts = {};
  CompanionMemoryWorker? _worker;
  FutureOr<CompanionMemoryTransport?> Function()? _route;
  Object? _room;
  bool _roomReady = false;
  bool _disposed = false;
  /// The latest maintenance attempt in this room, its own notifier: a status
  /// alone is not a memory change for the visit listening to this owner.
  final maintenanceWork = ValueNotifier<CompanionMemoryWork?>(null);
  Timer? _rawEraseExpiryTimer;
  String? _rawEraseTimerId;
  int? _rawEraseTimerDeadline;
  int? _rawEraseTimerControlRevision;

  final _shownScreenLines = <({
    void Function() save, String? phoneId, CompanionShownScreenLine? original, int? displayGrant,
  })>[];
  // Only the contiguous prefix is durable. Followers cannot pass a receipt
  // whose auxiliary database was briefly busy too.
  int _durableShownLines = 0;
  // Settled callbacks and their text can go while the receipt file is busy.
  final _shownReceiptsToDiscard = <({String archiveId, String sourceId})>{};

  final _presentingPhoneScreenIds = <String>{};

  Future<T> duringPhoneScreenPresentation<T>(String id, Future<T> Function() present) async {
    _presentingPhoneScreenIds.add(id);
    try {
      return await present();
    } finally {
      _presentingPhoneScreenIds.remove(id);
    }
  }

  Set<String> get pendingPhoneScreenIds => {
    ..._presentingPhoneScreenIds,
    for (final line in _shownScreenLines) ?line.phoneId,
  };
  Completer<void>? _shownLinesDrained;
  Timer? _shownLineRetry;
  int _shownRetrySeconds = 1;
  bool _savingShownLines = false;

  bool get working => _worker?.busy == true;

  /// The latest attempt in this room, including configuration and transient
  /// failures. A readiness probe below can recheck after settings change.
  CompanionMemoryWork? get lastMaintenanceWork => maintenanceWork.value;

  Future<CompanionMemoryReadiness> maintenanceReadiness() async {
    final room = _room;
    if (_disposed || room == null) return (available: false, reason: 'inactive');
    if (!_roomReady) return (available: false, reason: 'opening');
    final result = await _worker!.readiness();
    if (_disposed || !identical(_room, room) || !_roomReady) {
      return (available: false, reason: 'room_changed');
    }
    return result;
  }

  bool get screenMemoryEnabled => store.screenMemoryEnabled;

  CompanionMemoryBudget get requestBudget => store.requestBudget;

  /// After saving, applies to the next reservation without clearing usage.
  Future<void> setRequestBudget(CompanionMemoryBudget budget) async {
    budget.validate();
    await _withBudgetPreferences(() async {
      final preferences = await SharedPreferences.getInstance();
      final previous = preferences.getString(_memoryBudgetKey);
      final saved = jsonEncode(budget.toJson());
      try {
        if (!await preferences.setString(_memoryBudgetKey, saved)) {
          throw StateError('memory allowance not saved');
        }
      } on Object {
        // Roll back this attempt before another owner reads the preference.
        if (preferences.getString(_memoryBudgetKey) != saved) rethrow;
        try {
          if (previous == null) {
            await preferences.remove(_memoryBudgetKey);
          } else {
            await preferences.setString(_memoryBudgetKey, previous);
          }
        } on Object {
          // Storage still unavailable: the original save error is the one to report.
        }
        rethrow;
      }
      store.setRequestBudget(budget);
      changed();
    });
  }

  /// Applies at once; throws when the choice could not be kept for the next
  /// launch (Android's commit() can report false instead of throwing).
  Future<void> setScreenMemoryEnabled(bool enabled) async {
    store.setScreenMemoryEnabled(enabled);
    changed();
    final preferences = await SharedPreferences.getInstance();
    if (!await preferences.setBool(_screenMemoryKey, enabled)) throw StateError('screen memory choice not saved');
  }

  /// The Store owns the one plan. A projection never offers it or notifies
  /// listeners from inside a widget build.
  CompanionPendingRawErase? pendingRawErase(Object room, {required String? characterId}) =>
      _disposed || !identical(_room, room) ? null : store.pendingRawErase(characterId: characterId);

  CompanionRawEraseResult markRawEraseOffered(Object room, String id, {required String? characterId}) {
    _checkRawEraseRoom(room);
    final result = store.markRawEraseOffered(id, characterId: characterId);
    if (result.state == 'awaiting') {
      final pending = store.pendingRawErase(characterId: characterId);
      if (pending != null && pending.id == id) _watchRawEraseExpiry(pending);
    }
    return _rawEraseChanged(result);
  }

  CompanionRawEraseResult confirmRawErase(Object room, String id, {required String? characterId}) {
    _checkRawEraseRoom(room);
    return _rawEraseChanged(store.confirmRawErase(id, characterId: characterId));
  }

  CompanionRawEraseResult declineRawErase(Object room, String id, {required String? characterId}) {
    _checkRawEraseRoom(room);
    return _rawEraseChanged(store.declineRawErase(id, characterId: characterId));
  }

  void _checkRawEraseRoom(Object room) {
    if (_disposed || !identical(_room, room)) throw const DshClosedException('Companion memory room closed');
  }

  CompanionRawEraseResult _rawEraseChanged(CompanionRawEraseResult result) {
    if (result.id == _rawEraseTimerId && result.state != 'awaiting' && result.state != 'deferred') {
      _cancelRawEraseExpiry();
    }
    // Confirmation is the person's external control commit, never an
    // acknowledgement on behalf of a closed model/tool turn.
    changed();
    return result;
  }

  void _watchRawEraseExpiry(CompanionPendingRawErase pending) {
    final deadline = pending.expiresAtUtcMs;
    if (deadline == null || (pending.id == _rawEraseTimerId && deadline == _rawEraseTimerDeadline)) return;
    _cancelRawEraseExpiry();
    final id = _rawEraseTimerId = pending.id;
    _rawEraseTimerDeadline = deadline;
    _rawEraseTimerControlRevision = store.archive['control_revision']! as int;
    final delay = deadline - _now();
    _rawEraseExpiryTimer = Timer(Duration(milliseconds: delay > 0 ? delay : 0), () {
      if (_disposed || _rawEraseTimerId != id || _rawEraseTimerDeadline != deadline) return;
      _cancelRawEraseExpiry();
      // The real getter/action still validates the clock and every Store
      // fence. This timer only asks the current UI to refresh its projection.
      changed();
    });
  }

  void _cancelRawEraseExpiry() {
    _rawEraseExpiryTimer?.cancel();
    _rawEraseExpiryTimer = null;
    _rawEraseTimerId = null;
    _rawEraseTimerDeadline = null;
    _rawEraseTimerControlRevision = null;
  }

  bool invalidateRawErase(Object room, {bool notify = true}) {
    // An old Visit may close after another Visit entered this phone Owner.
    // Do not even cancel the later plan's timer before checking its identity.
    if (_disposed || !identical(_room, room)) return false;
    final invalidated = store.invalidateRawErase();
    _cancelRawEraseExpiry();
    if (invalidated && notify) changed();
    return invalidated;
  }

  void enter(
    Object room, {
    required FutureOr<CompanionMemoryTransport?> Function() transport,
    required int Function(String) estimateTokens,
    String? characterId,
    bool ready = true,
  }) {
    if (!identical(_room, room)) {
      _worker?.cancel();
      maintenanceWork.value = null;
    }
    _room = room;
    _roomReady = ready;
    _route = transport;
    // A deferred record may outlive an external window's Visit. Reuse only
    // its original id and the current real role; entering does not offer it.
    if (store.pendingRawErase(characterId: characterId) == null) _cancelRawEraseExpiry();
    _worker ??= CompanionMemoryWorker(
      store: store,
      transport: () => _route!(),
      nowMilliseconds: _now,
      estimateTokens: estimateTokens,
      onLocalMerge: changed,
      maintenanceTools: (turn, current, onCommitted) => CompanionAgentMemoryTools.maintenance(
        memory: this,
        turn: turn,
        isCurrent: current,
        onMaintenanceCommitted: onCommitted,
        forgottenNotice: '',
        semanticRecall: (query) => recallIds(query, characterId: turn['character_id'] as String?, isCurrent: current),
      ),
    );
  }

  /// A Visit owns its close/invalidation identity before initialization awaits,
  /// but maintenance keeps its original start point after those awaits finish.
  void finishOpening(Object room) {
    if (_disposed || !identical(_room, room)) return;
    _roomReady = true;
    changed();
  }

  bool acceptsMaintenanceControl(Object room, int revision) =>
      identical(_room, room) && _roomReady && _worker?.acceptsControl(revision) == true;

  Future<CompanionMemoryWork> extract(Object room, {bool forceTail = false, int? offsetMinutes}) async {
    if (!identical(_room, room) || !_roomReady) return CompanionMemoryWork.idle;
    final result = await _worker!.extract(forceTail: forceTail, offsetMinutes: offsetMinutes);
    _recordMaintenanceWork(room, result, memoryChanged: result == CompanionMemoryWork.committed);
    return result;
  }

  Future<String?> followup(
    Object room,
    MemoryRow captured, {
    required String persona,
    required int offsetMinutes,
    required bool Function() isCurrent,
  }) => identical(_room, room) && _roomReady
      ? _worker!.followup(captured, persona: persona, offsetMinutes: offsetMinutes, isCurrent: isCurrent)
      : Future.value(null);

  Future<String?> memoryInitiative(
    Object room,
    MemoryRow captured, {
    required String persona,
    required int offsetMinutes,
    required bool Function() isCurrent,
  }) => identical(_room, room) && _roomReady
      ? _worker!.memoryInitiative(captured, persona: persona, offsetMinutes: offsetMinutes, isCurrent: isCurrent)
      : Future.value(null);

  Future<CompanionMemoryWork> consolidate(Object room, {int? offsetMinutes}) async {
    if (!identical(_room, room) || !_roomReady) return CompanionMemoryWork.idle;
    // The Agent adapter and local merge callback notify at actual commits.
    final result = await _worker!.consolidate(offsetMinutes: offsetMinutes);
    _recordMaintenanceWork(room, result, memoryChanged: false);
    return result;
  }

  void _recordMaintenanceWork(Object room, CompanionMemoryWork? result, {required bool memoryChanged}) {
    if (_disposed) return;
    if (result != null && identical(_room, room)) maintenanceWork.value = result;
    if (memoryChanged) changed();
  }

  void leave(Object room, {String? characterId, bool actualRoomLeave = false}) {
    if (_disposed || !identical(_room, room)) return;
    // A notification/float that never offered confirmation may retire while
    // this phone Owner survives. The next real room reads the same deferred
    // id. Actual room departure and an already offered record both revoke it.
    final pending = actualRoomLeave ? null : store.pendingRawErase(characterId: characterId);
    final invalidated = (actualRoomLeave || pending == null || pending.expiresAtUtcMs != null) &&
        store.invalidateRawErase();
    _cancelRawEraseExpiry();
    _roomReady = false;
    _worker?.cancel();
    _room = null;
    maintenanceWork.value = null;
    // A Visit leaves from inside its Page's dispose, while other pages over it
    // may be coming down in the same frame. Only a plan actually revoked here
    // is news to the listeners that remain; an ordinary leave stays quiet.
    if (invalidated) changed();
  }

  Future<void>? get cancelledWorkDrain => _worker?.cancellationDrain;

  void cancelWork() => _worker?.cancel();

  /// A physical screen request can finish while another connection holds the archive.
  /// Replaying the receipt updates local accounting without sending another request.
  void settleScreenReceipt(String id, void Function() settle) {
    _drainedScreenReceipts[id] = settle;
    retryScreenReceipts();
  }

  void retryScreenReceipts({bool closing = false}) {
    for (final id in _drainedScreenReceipts.keys.toList()) {
      final settle = _drainedScreenReceipts.remove(id);
      if (settle == null) continue;
      try {
        settle();
      } on SqliteException catch (error) {
        if (error.resultCode != SqlError.SQLITE_BUSY && error.resultCode != SqlError.SQLITE_LOCKED) rethrow;
        _drainedScreenReceipts[id] = settle;
        // On close, later callbacks can still journal their usage while this archive is locked.
        if (!closing) return;
      }
    }
    store.retryDeferredScreenUsage();
  }

  /// A completed chat still owns its local writes after the window leaves.
  void finishChatWrite(void Function() write, {void Function()? onQueued, bool Function(bool retrySeparately)? journalReply}) {
    final writer = _pendingChatOwners[_chatArchive] ?? this;
    // Older queued writes are reported and skipped, but the caller still sees
    // its own write fail on this first attempt, as before the queue existed.
    var immediate = true;
    (Object, StackTrace)? failure;
    void queued() {
      try {
        write();
      } on Object catch (error, stack) {
        if (immediate && !(error is SqliteException && _chatWriteBusy(error))) failure = (error, stack);
        rethrow;
      }
    }

    if (journalReply != null) writer._queuedReplyJournals[queued] = journalReply;
    writer._chatWrites.add(queued);
    try {
      writer._attemptChatWrites();
    } finally {
      immediate = false;
    }
    // An earlier busy write can prevent this reply from reaching its own callback.
    if (onQueued != null && writer._chatWrites.contains(queued)) {
      onQueued();
    }
    final retry = writer._chatWriteRetry;
    if (!identical(writer, this) && retry != null) retainReceipt(retry);
    if (failure case (final error, final stack)) Error.throwWithStackTrace(error, stack);
  }

  bool journalChatReply(String requestId, bool Function() persist, {Map<String, Object?>? retryUsage}) {
    final saved = persist();
    if (saved) {
      _unwrittenChatReplies.remove(requestId);
    } else if (retryUsage != null && store.databasePath.isNotEmpty) {
      // BUSY writes retain their FIFO retry. FULL and READONLY release the failed write.
      var needsUsage = true;
      _unwrittenChatReplies[requestId] = () {
        if (persist()) return true;
        if (needsUsage) {
          // The archive can recover before the journal. Billing takes no message sequence.
          try {
            store.recordUsage(requestId, retryUsage);
            store.finishRequest(requestId, terminal: retryUsage['terminal']! as String);
            needsUsage = false;
          } on SqliteException catch (error) {
            if (!_chatWriteBusy(error) && error.resultCode != SqlError.SQLITE_FULL &&
                error.resultCode != SqlError.SQLITE_READONLY) {
              rethrow;
            }
          } on DshRemoteException catch (error) {
            if (error.code != 'companion/conflict') rethrow;
            return true;
          }
        }
        return false;
      };
    }
    return saved;
  }

  // These receipts do not keep later inputs waiting in the write queue.
  void _retryUnwrittenChatReplies() => _unwrittenChatReplies.removeWhere((_, persist) => persist());

  void retryChatWrites() {
    _retryUnwrittenChatReplies();
    (_pendingChatOwners[_chatArchive] ?? this)._attemptChatWrites();
  }

  void _attemptChatWrites() {
    try {
      _flushChatWrites();
    } on SqliteException catch (error) {
      if (!_chatWriteBusy(error)) rethrow;
      _pendingChatOwners[_chatArchive] = this;
      if (_chatWriteRetry == null) retainReceipt(_chatWriteRetry = _retryChatWrites());
    }
  }

  void flushChatWrites() {
    _retryUnwrittenChatReplies();
    (_pendingChatOwners[_chatArchive] ?? this)._flushChatWrites();
  }

  void _flushChatWrites() {
    if (_flushingChatWrites) return;
    _flushingChatWrites = true;
    try {
      while (_chatWrites.isNotEmpty) {
        final write = _chatWrites.removeAt(0);
        try {
          write();
        } on SqliteException catch (error) {
          if (_chatWriteBusy(error)) {
            _chatWrites.insert(0, write);
            // Another blocked item can precede a completed reply. Give every
            // undelivered receipt its own chance without changing archive FIFO.
            _queuedReplyJournals.removeWhere((_, journal) => journal(false));
            rethrow;
          }
          // The complete reply and its usage may still fit in the separate receipt journal.
          if (error.resultCode == SqlError.SQLITE_FULL || error.resultCode == SqlError.SQLITE_READONLY) {
            _queuedReplyJournals[write]?.call(true);
          }
          // SQLite exception messages can include the user's words in bound parameters.
          debugPrint('Companion could not finish a queued chat write (SqliteException ${error.extendedResultCode}).');
        } on DshRemoteException {
          debugPrint('Companion could not finish a queued chat write (DshRemoteException).');
        } on Object {
          _queuedReplyJournals.remove(write);
          rethrow;
        }
        _queuedReplyJournals.remove(write);
      }
    } finally {
      _flushingChatWrites = false;
      if (_chatWrites.isEmpty && identical(_pendingChatOwners[_chatArchive], this)) {
        _pendingChatOwners.remove(_chatArchive);
      }
    }
  }

  Future<void> _retryChatWrites() async {
    var delay = Duration.zero;
    try {
      while (_chatWrites.isNotEmpty) {
        await Future<void>.delayed(delay);
        try {
          _flushChatWrites();
        } on SqliteException catch (error) {
          if (!_chatWriteBusy(error)) rethrow;
          delay = Duration(seconds: (delay.inSeconds * 2).clamp(1, 60));
        }
      }
    } finally {
      _chatWriteRetry = null;
    }
  }

  bool _chatWriteBusy(SqliteException error) =>
      error.resultCode == SqlError.SQLITE_BUSY || error.resultCode == SqlError.SQLITE_LOCKED;

  /// Chat usage and explicit task commands can finish after leaving the
  /// room. Register their drain before dispatch so disposal cannot close
  /// SQLite before the final receipt is read or recorded.
  void retainReceipt(Future<void> settled) {
    _receipts.add(settled);
    unawaited(
      settled.then<void>(
        (_) {
          _receipts.remove(settled);
        },
        onError: (Object _) {
          _receipts.remove(settled);
        },
      ),
    );
  }

  /// Pull metadata for saved deliveries, including an old Session or bridge
  /// instance. Never rediscover its identity or resend its model prompt.
  Future<void> refreshHostChatUsage(DshClient client, String hostKey) {
    if (_disposed) return Future.value();
    _queuedUsageReads.add(hostKey);
    final previous = _usageReads[hostKey];
    if (previous != null && identical(previous.client, client)) return previous.done.future;
    final read = (client: client, done: Completer<void>());
    _usageReads[hostKey] = read;
    read.done.complete(_drainHostChatUsage(hostKey, read, previous?.done.future));
    retainReceipt(read.done.future);
    return read.done.future;
  }

  Future<void> _drainHostChatUsage(
    String hostKey,
    ({DshClient client, Completer<void> done}) read,
    Future<void>? previous,
  ) async {
    if (previous != null) {
      try {
        await previous;
      } on Object {
        // The old reader reports its own failure. A new connection gets a fresh pass.
      }
    }
    bool current() => !_disposed && identical(_usageReads[hostKey]?.done, read.done);
    ({Object error, StackTrace stack})? failure;
    try {
      while (current() && _queuedUsageReads.remove(hostKey)) {
        try {
          await _readHostChatUsage(read.client, hostKey, current);
        } on Object catch (error, stack) {
          failure ??= (error: error, stack: stack);
        }
      }
      if (failure != null) Error.throwWithStackTrace(failure.error, failure.stack);
    } finally {
      if (identical(_usageReads[hostKey]?.done, read.done)) {
        _queuedUsageReads.remove(hostKey);
        _usageReads.remove(hostKey);
      }
    }
  }

  Future<void> _readHostChatUsage(DshClient client, String hostKey, bool Function() current) async {
    if (store.retryDeferredHostChatUsage()) changed();
    final now = _now();
    final deliveries = store.pendingHostChatDeliveries(hostKey);
    final pending =
        deliveries.where((row) {
          final attempt = _usageAttempts[row['id']];
          return attempt == null || now < attempt.at || now - attempt.at >= attempt.delay;
        }).toList()..sort((a, b) {
          final first = _usageAttempts[a['id']]?.at ?? -1;
          final second = _usageAttempts[b['id']]?.at ?? -1;
          return first != second
              ? first.compareTo(second)
              : (a['observed_at_ms'] as int).compareTo(b['observed_at_ms'] as int);
        });
    // An issued GET still settles. Leave unstarted deliveries to the new connection.
    for (final delivery in pending) {
      if (!current()) break;
      final id = delivery['id']! as String;
      final attempted = _now();
      _usageAttempts[id] = (host: hostKey, at: attempted, delay: 5 * 60000);
      try {
        final snapshot = await client.readCompanionChatUsage(
          instanceId: delivery['instance_id']! as String,
          sessionId: delivery['session_id']! as String,
          requestId: delivery['request_id']! as String,
        );
        if (snapshot == null) continue;
        _saveObservedHostChatUsage(delivery, snapshot.toJson());
        _usageAttempts[id] = (
          host: hostKey,
          at: attempted,
          delay: snapshot.state == 'unknown' ? 5 * 60000 : _hostUsageRefresh.inMilliseconds,
        );
      } on Object {
        // A failed read proves neither a free request nor a new bridge identity.
        // Known receipts remain; a later read opportunity may obtain more.
      }
    }
    // A settled reply can be older than a running receipt already in SQLite.
    // Keep the backoff only for deliveries the store can still poll on this host.
    try {
      final remaining = pending.isEmpty ? deliveries : store.pendingHostChatDeliveries(hostKey);
      final active = remaining.map((row) => row['id']).toSet();
      _usageAttempts.removeWhere((id, attempt) => attempt.host == hostKey && !active.contains(id));
    } on SqliteException {
      // The next refresh can prune after a concurrent writer releases SQLite.
    }
  }

  void _saveObservedHostChatUsage(MemoryRow delivery, Map<String, Object?> snapshot) {
    final observedAt = _now();
    bool save() {
      var partialCommit = false;
      final bool? saved;
      try {
        saved = store.retainObservedHostChatUsage(
          delivery, snapshot, observedAt, onPartialCommit: () => partialCommit = true,
        );
      } catch (_) {
        try {
          _retryUnwrittenHostUsage();
          if (partialCommit) changed();
        } finally {
          rethrow;
        }
      }
      if (saved != null) _retryUnwrittenHostUsage();
      if (saved == true || partialCommit) changed();
      return saved != null;
    }

    final previous = _pendingHostUsageSaves[_chatArchive];
    // Only file-backed stores queue observations across busy writes.
    if ((previous == null || store.databasePath.isNotEmpty) && save()) return;
    Future<void> persist() async {
      var usedAttempts = 1;
      if (previous != null) {
        final waiting = Stopwatch()..start();
        // The same physical receipt can arrive under two deliveries, even across a clock change.
        try {
          await previous;
        } on Object {
          // A rejected observation has finished and cannot hold up the next receipt.
        }
        // Count the retry intervals spent in the queue, but always try once at the front.
        usedAttempts += waiting.elapsed.inSeconds;
        if (save()) return;
      }
      for (; usedAttempts < _hostUsageRefresh.inSeconds; usedAttempts++) {
        await Future<void>.delayed(const Duration(seconds: 1));
        if (save()) return;
      }
      _retryUnwrittenHostUsage();
    }

    final pending = _pendingHostUsageSaves[_chatArchive] = persist();
    retainReceipt(pending.whenComplete(() {
      if (identical(_pendingHostUsageSaves[_chatArchive], pending)) _pendingHostUsageSaves.remove(_chatArchive);
    }));
  }

  // The read's bounded retry budget need not keep its owner or bridge alive.
  // This owner can also pick up a previous owner's outstanding observations.
  void _retryUnwrittenHostUsage([Duration delay = const Duration(seconds: 1)]) {
    if (_disposed || _hostUsageRetry != null || !store.hasPendingHostChatUsage) return;
    _hostUsageRetry = Timer(delay, () {
      _hostUsageRetry = null;
      final saved = store.retryDeferredHostChatUsage();
      _retryUnwrittenHostUsage(_hostUsageRefresh);
      if (saved) changed();
    });
  }

  final _pendingFinalPresence = <String, void Function()>{};
  bool get hasPendingFinalPresence => _pendingFinalPresence.isNotEmpty;

  /// The room measured this final interval before leaving or changing role.
  void saveFinalPresence(String segmentId, void Function() save) {
    try {
      save();
    } on SqliteException catch (error) {
      if (error.resultCode == SqlError.SQLITE_BUSY || error.resultCode == SqlError.SQLITE_LOCKED) {
        _pendingFinalPresence[segmentId] = save;
        return;
      }
    } on Object {
      // Optional presence cannot be reapplied to a different or missing character.
    }
    _pendingFinalPresence.remove(segmentId);
  }

  void retryFinalPresence() {
    while (_pendingFinalPresence.isNotEmpty) {
      final checkpoint = _pendingFinalPresence.entries.first;
      saveFinalPresence(checkpoint.key, checkpoint.value);
      if (_pendingFinalPresence.containsKey(checkpoint.key)) return;
    }
  }

  /// A missing old file stays missing. Corrupt or changed sources throw and
  /// remain intact; callers can show that migration needs attention.
  Future<bool> migrateLocal() => _localMigration ??= _migrateLocal().whenComplete(() => _localMigration = null);

  Future<bool> _migrateLocal() async {
    final source = await legacy.probeForMigration();
    if (source == null) return true;
    final ids = store.importLegacy(source, realityKnownIds: {for (final memory in source.memories) memory.id});
    store.finishMissingLegacyCleanup(source);
    changed();
    if (ids.isEmpty) return !_cleanupPending(source.storeId);
    if (!store.verifyLegacyImport(source, ids)) throw StateError('Memory migration readback failed');
    await legacy.removeMigratedMemories(source.storeId, source.revision, ids.toSet());
    store.finishLegacyCleanup(source.storeId, ids, expectedReadRevision: source.revision);
    return !_cleanupPending(source.storeId);
  }

  /// Every card is first imported and read back from the original snapshot.
  /// Each subsequent delete uses only the revision in our own strict receipt.
  Future<bool> migrateHost(DshClient client) => _hostMigrations.putIfAbsent(
    client,
    () => _migrateHost(client).whenComplete(() {
      _hostMigrations.remove(client);
    }),
  );

  Future<bool> _migrateHost(DshClient client) async {
    final source = await client.companionMemoriesForMigration();
    final ids = store.importLegacy(source, realityKnownIds: {for (final memory in source.memories) memory.id});
    store.finishMissingLegacyCleanup(source);
    changed();
    if (ids.isEmpty) return !_cleanupPending(source.storeId);
    if (!store.verifyLegacyImport(source, ids)) throw StateError('Memory migration readback failed');
    var read = source;
    for (final id in ids) {
      read = await client.deleteMigratedCompanionMemory(read, id);
      store.finishLegacyCleanup(source.storeId, [id], expectedReadRevision: source.revision);
    }
    return !_cleanupPending(source.storeId);
  }

  bool _cleanupPending(String id) => store.migrationCleanup().any((row) => row['legacy_store_id'] == id);

  MemorySelection select(String input) {
    final cards = store.cards();
    return selectMemoryContext(
      cards,
      input: input,
      nowMs: _now(),
      controlRevision: store.archive['control_revision']! as int,
      explicitTopicIds: explicitMemoryTopics(input, cards),
    );
  }

  Future<List<String>?> recallIds(
    String query, {
    String? explicitUserInput,
    required String? characterId,
    required bool Function() isCurrent,
  }) async {
    final revision = store.archive['control_revision'];
    bool current() => !_disposed && isCurrent() && store.archive['control_revision'] == revision;
    final ranked = await embeddings.rank(
      store: store,
      characterId: characterId,
      query: query,
      explicitInput: explicitUserInput,
      isCurrent: current,
    );
    if (!current()) throw const CompanionMemoryRetrievalCancelled();
    return ranked == null ? null : [for (final row in ranked) row['id']! as String];
  }

  /// Fixed impression and the last two completed diary dates are separate
  /// from card ranking. A vector result cannot crowd those layers out.
  /// Observation text can guide relevance; only an actual user source supplies
  /// [explicitUserInput] for the one-selection quiet exception.
  Future<MemorySelection> selectForAgent(
    String input, {
    required String? characterId,
    required int offsetMinutes,
    required bool Function() isCurrent,
    String? explicitUserInput,
    bool screenObservation = false,
  }) async {
    final revision = store.archive['control_revision']! as int;
    bool current() => !_disposed && isCurrent() && store.archive['control_revision'] == revision;
    // Without the model rank would read every candidate only to tell [] from
    // null; the read below is the one the selection uses, so skip the first.
    final ranked = embeddings.knownUnavailable
        ? null
        : await embeddings.rank(
            store: store,
            characterId: characterId,
            query: input,
            explicitInput: explicitUserInput,
            isCurrent: current,
          );
    if (!current()) throw const CompanionMemoryRetrievalCancelled();
    final cards = store.memoryRetrievalCandidates(characterId: characterId, input: explicitUserInput);
    // Scope resolved the invitation in the whole domain. Its matching row
    // can belong to a fixed layer, outside these returned ordinary candidates.
    final explicit = <String>{
      for (final card in cards)
        if (card['topic_mode'] == 'never') card['topic_id']! as String,
    };
    var selection = ranked == null
        ? selectMemoryContext(cards, input: input, nowMs: _now(), controlRevision: revision, explicitTopicIds: explicit)
        : selectRankedMemoryContext(
            cards,
            rankedIds: [for (final row in ranked) row['id']! as String],
            nowMs: _now(),
            controlRevision: revision,
            explicitTopicIds: explicit,
          );
    if (screenObservation) {
      // A ranking always returns its nearest candidates, even for an unrelated
      // screen. Match stored keywords or a visible app/title/name line in the
      // story itself; older cards may have no separate keywords.
      final stories = selectMemoryContext(
        cards.where((card) => card['collection'] == 'our_story').toList(),
        input: input, nowMs: _now(), controlRevision: revision, explicitTopicIds: explicit,
        limit: 2, includePinnedPreferences: false, literalTerms: input.split('\n'),
      );
      final ordinary = {for (final card in cards) if (card['collection'] != 'our_story') card['id']};
      selection = selectRankedMemoryContext(
        cards, rankedIds: [...stories.ids, ...selection.ids.where(ordinary.contains)],
        nowMs: _now(), controlRevision: revision, explicitTopicIds: explicit, limit: 3,
      );
    }
    final local = DateTime.fromMillisecondsSinceEpoch(_now() + offsetMinutes * 60000, isUtc: true);
    final today = DateTime.utc(local.year, local.month, local.day);
    final firstDay = today.subtract(const Duration(days: 2)).toIso8601String().substring(0, 10);
    final todayKey = today.toIso8601String().substring(0, 10);
    final fixed = screenObservation ? const <MemoryRow>[] : store.memoryFixedLayerCards(
      characterId: characterId,
      fromDay: firstDay,
      beforeDay: todayKey,
      explicitUserInput: explicitUserInput,
    );
    final diaries = fixed.where((row) => row['layer'] == 'diary').toList()
      ..sort((a, b) => (a['local_day']! as String).compareTo(b['local_day']! as String));
    final selected = [
      ...fixed.where((row) => row['layer'] == 'impression'),
      for (final id in selection.ids) cards.singleWhere((row) => row['id'] == id),
      ...diaries,
    ];
    return MemorySelection(
      block: jsonEncode({
        'type': 'companion_memory',
        'version': 3,
        'scope': 'real',
        'items': [
          for (final row in selected)
            {
              'id': row['id'],
              'kind': row['kind'],
              'layer': row['layer'],
              'collection': row['collection'],
              'text': row['text'],
              if (row['source'] != null) 'source': row['source'],
              if (row['local_day'] != null) 'local_day': row['local_day'],
            },
        ],
      }),
      ids: [for (final row in selected) row['id']! as String],
      controlRevision: revision,
    );
  }

  /// The SDK supplies the stage and recovery fact. Tone follows real shared
  /// history and the person's preferred form of address; initiative consent stays.
  String relationshipContext(String? characterId, {bool forInitiative = false}) {
    if (characterId == null) return '';
    final affinity = store.companionAffinity(characterId: characterId);
    final tier = affinity?['tier'] as int? ?? 0;
    return '\n${jsonEncode({
      'type': 'companion_relationship',
      'stage': const ['just_met', 'familiar', 'friends', 'close', 'very_close', 'inseparable'][tier],
      'recovering': affinity != null && (affinity['score_milli']! as int) < (affinity['peak_milli']! as int),
      'guidance': 'Let familiarity shape warmth, playfulness and how much of your own day you share. '
          'Respect the person\'s preferred form of address. You may naturally choose a nickname based on real interactions, '
          'but do not present a new nickname as previously agreed or invent shared events. '
          'When returning after absence, acknowledge it gently; no fixed stage unlocks a scripted sentence.',
      if (forInitiative) 'initiative': 'This is an optional opportunity, not a demand to speak. '
            'When newly acquainted, prefer silent if asking now would presume familiarity. '
            'As genuine familiarity grows, be more willing to make a natural small approach. '
            'Still choose silent when the question would intrude or repeat what was already said. '
            'The person\'s chosen pace, quiet hours and invitation limits always remain in force.',
    })}';
  }

  /// A control transaction leaves this pending until native storage confirms
  /// both fields cleared. Room and memory page share the same draining write.
  Future<bool> clearWidget(CompanionWidget widget) =>
      _widgetClear ??= _clearWidget(widget).whenComplete(() => _widgetClear = null);

  Future<bool> _clearWidget(CompanionWidget widget) async {
    while (true) {
      final archive = store.archive;
      if (archive['widget_clear_pending'] != 1) return true;
      final revision = archive['control_revision']! as int;
      if (!await widget.clearMemoryLine(archiveId: archive['id']! as String, controlRevision: revision)) return false;
      store.acknowledgeWidgetClear(controlRevision: revision);
      changed();
    }
  }

  Map<String, Object?> phoneContext(MemorySelection selection) {
    final archive = store.archive;
    if (selection.controlRevision != archive['control_revision']) {
      throw const DshRemoteException('companion/conflict', 'Memory control changed', {'status': 409});
    }
    return {
      'archiveId': archive['id'],
      'controlRevision': selection.controlRevision,
      'historyAfterSeq': archive['history_after_seq'],
      'block': selection.block,
    };
  }

  /// Once shown, the phone copy belongs to this archive even after the room closes.
  Future<void> saveShownScreenLine(
    void Function() save, {String? phoneId, CompanionShownScreenLine? original, int? displayGrant}
  ) async {
    (SqliteException, StackTrace)? writeFailure;
    if (_shownScreenLines.isEmpty) {
      try {
        save();
        return;
      } on SqliteException catch (error, stack) {
        if (error.resultCode == SqlError.SQLITE_FULL ||
            (error.resultCode == SqlError.SQLITE_READONLY && original != null)) {
          writeFailure = (error, stack);
        } else if (error.resultCode != SqlError.SQLITE_BUSY && error.resultCode != SqlError.SQLITE_LOCKED) {
          rethrow;
        }
      }
      if (_shownLinesDrained == null) {
        _shownLinesDrained = Completer<void>();
        retainReceipt(_shownLinesDrained!.future);
      }
    }
    _shownScreenLines.add((save: save, phoneId: phoneId, original: original, displayGrant: displayGrant));
    if (writeFailure?.$1.resultCode != SqlError.SQLITE_READONLY) {
      _journalShownScreenLines();
      await Future<void>.delayed(Duration.zero);
    }
    flushShownScreenLines();
    // Keep the observation, but preserve the failure of the caller's own write.
    if (writeFailure case (final error, final stack)) Error.throwWithStackTrace(error, stack);
  }

  void _journalShownScreenLines() {
    while (_durableShownLines < _shownScreenLines.length) {
      final queued = _shownScreenLines[_durableShownLines];
      final line = queued.original;
      if (line != null && !store.deferShownScreenOriginal(
        line, displayGrant: queued.displayGrant, retryAfterIsolation: true,
      )) {
        return;
      }
      _durableShownLines++;
    }
  }

  void flushShownScreenLines({bool beforeUserMessage = false}) {
    if (_savingShownLines || _shownLinesDrained == null) return;
    _savingShownLines = true;
    try {
      while (_shownScreenLines.isNotEmpty) {
        final queued = _shownScreenLines.first;
        var settled = true;
        try {
          queued.save();
        } on Object catch (error) {
          if (error is SqliteException &&
              (error.resultCode == SqlError.SQLITE_BUSY ||
                  error.resultCode == SqlError.SQLITE_LOCKED ||
                  error.resultCode == SqlError.SQLITE_FULL)) {
            rethrow;
          }
          if (error is SqliteException && error.resultCode == SqlError.SQLITE_READONLY &&
              queued.original != null && _durableShownLines == 0) {
            // This owner still holds the only copy. A writable journal can accept it
            // even while the archive remains read-only.
            _journalShownScreenLines();
            if (_durableShownLines == 0) rethrow;
          }
          settled = error is DshRemoteException;
          // A line the archive permanently rejects must
          // not hold back the lines after it or the next user message.
          debugPrint('Companion could not finish saving its shown line (${error.runtimeType})');
        }
        if (_durableShownLines > 0) {
          _durableShownLines--;
          final original = queued.original;
          if (settled && original != null) {
            _shownReceiptsToDiscard.add((archiveId: original.history.id, sourceId: original.id));
          }
        }
        _shownScreenLines.removeAt(0);
      }
    } on SqliteException {
      // Uncommitted originals keep their order ahead of the next user message.
      if (beforeUserMessage) rethrow;
    } finally {
      _savingShownLines = false;
      while (_shownReceiptsToDiscard.isNotEmpty) {
        final id = _shownReceiptsToDiscard.first;
        try {
          if (!store.discardShownScreenReceipt(archiveId: id.archiveId, sourceId: id.sourceId)) break;
        } on SqliteException catch (error) {
          debugPrint('Companion could not clean up a settled screen receipt (SQLite ${error.extendedResultCode}).');
        } on FileSystemException catch (error) {
          debugPrint('Companion could not open a settled screen receipt (OS ${error.osError?.errorCode}).');
        }
        _shownReceiptsToDiscard.remove(id);
      }
      if (_shownScreenLines.isEmpty && _shownReceiptsToDiscard.isEmpty) {
        _shownLineRetry?.cancel();
        _shownLineRetry = null;
        _shownRetrySeconds = 1;
        _shownLinesDrained!.complete();
        _shownLinesDrained = null;
      } else {
        _shownLineRetry ??= Timer(Duration(seconds: _shownRetrySeconds), () {
          _shownLineRetry = null;
          _shownRetrySeconds = (_shownRetrySeconds * 2).clamp(1, 60);
          _journalShownScreenLines();
          flushShownScreenLines();
        });
      }
    }
  }

  void clearNoticeMemories() {
    store.clearNoticeMemories();
    changed();
  }

  void changed() {
    if (_disposed) return;
    if (_rawEraseTimerControlRevision != null &&
        store.archive['control_revision'] != _rawEraseTimerControlRevision) {
      _cancelRawEraseExpiry();
    }
    notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    store.onParkedHostChatUsage = null;
    store.onHostChatUsageImported = null;
    _hostUsageRetry?.cancel();
    maintenanceWork.dispose();
    store.invalidateRawErase();
    _cancelRawEraseExpiry();
    _room = null;
    _roomReady = false;
    embeddings.dispose();
    hostTasks.closeForegrounds();
    final pending = <Future<void>>[
      ..._receipts,
      if (_localMigration != null) _localMigration!.then<void>((_) {}),
      if (_widgetClear != null) _widgetClear!.then<void>((_) {}),
      for (final task in _hostMigrations.values) task.then<void>((_) {}),
      if (_worker != null) _worker!.stop(),
    ];
    void closeStore() {
      // A draining request can enqueue another write after dispose captured pending.
      if (_receipts.isNotEmpty) {
        unawaited(Future.wait([for (final task in _receipts) task.catchError((Object _) {})]).then((_) => closeStore()));
        return;
      }
      try {
        _retryUnwrittenChatReplies();
        retryFinalPresence();
        retryScreenReceipts(closing: true);
      } finally {
        _pendingFinalPresence.clear();
        _drainedScreenReceipts.clear();
        // A later owner of this archive must not hand its writes to a closed store.
        _chatWrites.clear();
        _queuedReplyJournals.clear();
        _unwrittenChatReplies.clear();
        _pendingChatOwners.removeWhere((_, owner) => identical(owner, this));
        store.close();
      }
    }

    if (pending.isEmpty) {
      closeStore();
    } else {
      // Receipts from a cancelled request finish before its connection closes.
      unawaited(Future.wait([for (final task in pending) task.catchError((Object _) {})]).then((_) => closeStore()));
    }
    super.dispose();
  }
}
