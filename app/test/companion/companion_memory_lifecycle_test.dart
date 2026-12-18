// Actual SQLite, worker, and light SSE cleanup. Only provider bytes and the
// point at which a transport finishes are controlled by the tests.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:dsh_app/companion/companion_context.dart';
import 'package:dsh_app/companion/companion_host_memory_transport.dart';
import 'package:dsh_app/companion/companion_light.dart';
import 'package:dsh_app/companion/companion_local.dart';
import 'package:dsh_app/companion/companion_memory.dart';
import 'package:dsh_app/companion/companion_memory_worker.dart';
import 'package:dsh_client/companion.dart';
import 'package:dsh_client/dsh_client.dart' show DshClient;
import 'package:flutter/foundation.dart' show debugPrint;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_platform_interface.dart';
import 'package:sqlite3/sqlite3.dart';

import '../support/companion_notes_peer.dart';

const _at = 1795260000123;
const _usage = <String, Object?>{
  'provider': 'deepseek',
  'model': 'deepseek-flash',
  'start_usage': {'input_tokens': 90},
  'final_usage': {'input_tokens': 9, 'output_tokens': 3},
  'usage_semantics': 'cumulative',
  'input_uncached': 9,
  'input_cache_read': null,
  'input_cache_write': null,
  'output_tokens': 3,
  'terminal': 'complete',
  'complete': true,
};

const _savedBudget = CompanionMemoryBudget(
  dailyExtractRequests: 1,
  dailyInputTokens: 10,
  dailyOutputTokens: 1,
  monthlyCny: 1,
);
const _higherBudget = CompanionMemoryBudget(
  dailyExtractRequests: 2,
  dailyInputTokens: 20,
  dailyOutputTokens: 2,
  monthlyCny: 1,
);

/// A failed platform commit may have updated its cache already. The real
/// SharedPreferences cache and the real Owner remain above this boundary.
class _BudgetPreferences extends SharedPreferencesStorePlatform {
  _BudgetPreferences({bool storedBudget = true})
    : durable = {if (storedBudget) 'flutter.companion_memory_budget': jsonEncode(_savedBudget.toJson())},
      cached = {if (storedBudget) 'flutter.companion_memory_budget': jsonEncode(_savedBudget.toJson())};

  final Map<String, Object> durable;
  final Map<String, Object> cached;
  final writes = <(String, String, Object?)>[];
  final started = Completer<void>();
  final release = Completer<bool>();
  Future<bool> Function(Object? value)? persist;

  @override
  Future<Map<String, Object>> getAll() async => Map.of(cached);

  @override
  Future<bool> clear() => throw UnsupportedError('not used by budget settings');

  @override
  Future<bool> remove(String key) => _commit('remove', key, null);

  @override
  Future<bool> setValue(String type, String key, Object value) => _commit(type, key, value);

  Future<bool> _commit(String type, String key, Object? value) async {
    writes.add((type, key, value));
    if (value == null) {
      cached.remove(key);
    } else {
      cached[key] = value;
    }
    if (!started.isCompleted) started.complete();
    if (!await (persist?.call(value) ?? release.future)) return false;
    if (value == null) {
      durable.remove(key);
    } else {
      durable[key] = value;
    }
    return true;
  }
}

_BudgetPreferences _budgetPreferences({bool storedBudget = true}) {
  final previous = SharedPreferencesStorePlatform.instance;
  final preferences = _BudgetPreferences(storedBudget: storedBudget);
  SharedPreferences.resetStatic();
  SharedPreferencesStorePlatform.instance = preferences;
  addTearDown(() {
    SharedPreferences.resetStatic();
    SharedPreferencesStorePlatform.instance = previous;
  });
  return preferences;
}

String? _budgetRequest(CompanionMemoryStore store) => store.reserveRequest(
  category: 'extract',
  provider: 'deepseek',
  model: 'deepseek-flash',
  inputTokens: 10,
  outputTokens: 1,
);

class _ClosingStore extends CompanionMemoryStore {
  _ClosingStore([Database? database, int Function()? clock])
      : super(database ?? sqlite3.openInMemory(), nowMilliseconds: clock ?? (() => _at));
  final closed = Completer<void>();
  List<MemoryRow> receiptsAtClose = [];
  @override
  void close() {
    receiptsAtClose = requests();
    super.close();
    closed.complete();
  }
}

class _DelayedRoute {
  _DelayedRoute() {
    wire = StreamController<List<int>>(
      onListen: () {
        wire.add(
          _frames([
            {
              'type': 'message_start',
              'message': {'usage': _usage['start_usage']},
            },
            {
              'type': 'content_block_delta',
              'index': 0,
              'delta': {'type': 'text_delta', 'text': 'Still considering.'},
            },
          ]),
        );
        started.complete();
      },
      onCancel: () {
        cancelling.complete();
        return release.future;
      },
    );
    transport = CompanionLightMemoryTransport(
      mind: const CompanionMind.deepseek(apiKey: 'fixture'),
      client: () => MockClient.streaming((request, body) async {
        calls++;
        final sent = jsonDecode(await utf8.decoder.bind(body).join()) as MemoryRow;
        expect((sent['tools'] as List).map((tool) => (tool as Map)['name']), contains('remember'));
        inputs.add(jsonDecode(((sent['messages'] as List).first as Map)['content'] as String) as MemoryRow);
        return http.StreamedResponse(wire.stream, 200, headers: {'content-type': 'text/event-stream; charset=utf-8'});
      }),
    );
    addTearDown(() async {
      if (!release.isCompleted) release.complete();
      if (!started.isCompleted) unawaited(wire.stream.drain<void>());
      await wire.close();
    });
  }

  final started = Completer<void>();
  final cancelling = Completer<void>();
  final release = Completer<void>();
  late final StreamController<List<int>> wire;
  late final CompanionLightMemoryTransport transport;
  final inputs = <MemoryRow>[];
  int calls = 0;

  Future<void> finish() async {
    release.complete();
    wire.add(
      _frames([
        {
          'type': 'message_delta',
          'delta': {'stop_reason': 'end_turn'},
          'usage': _usage['final_usage'],
        },
        {'type': 'message_stop'},
      ]),
    );
    await wire.close();
  }
}

List<int> _frames(List<MemoryRow> events) =>
    utf8.encode(events.map((event) => 'data: ${jsonEncode(event)}\n\n').join());

CompanionMemoryOwner _owner(CompanionMemoryStore store) =>
    CompanionMemoryOwner(store, CompanionLocal.at(Directory('/unused-memory-lifecycle')), nowMilliseconds: () => _at);

void _source(CompanionMemoryStore store, {int at = _at}) => store.submitMessage(
  id: 'source',
  sessionId: store.lightSessionId,
  text: '今天咖啡喝无糖。',
  saidAtUtc: at,
  offsetMinutes: 480,
);

void main() {
  test('an unavailable maintenance route notifies the memory owner without consuming its source', () async {
    final store = _ClosingStore();
    final owner = _owner(store);
    addTearDown(() async {
      owner.dispose();
      await store.closed.future;
    });
    final room = Object();
    var key = '';
    _source(store);
    owner.enter(
      room,
      transport: () => CompanionLightMemoryTransport(mind: CompanionMind.deepseek(apiKey: key)),
      estimateTokens: estimateCompanionMemoryTokens,
    );
    var changes = 0;
    owner.maintenanceWork.addListener(() => changes++);
    expect(await owner.extract(room, forceTail: true, offsetMinutes: 480), CompanionMemoryWork.configuration);
    expect(changes, greaterThan(0), reason: 'the current room must be able to show that maintenance cannot run');
    expect(owner.lastMaintenanceWork, CompanionMemoryWork.configuration);
    expect(await owner.maintenanceReadiness(), (available: false, reason: 'phone_key_required'));
    key = 'fixture';
    expect(await owner.maintenanceReadiness(), (available: true, reason: null));
    expect(store.messages().single['extraction_state'], 'pending');
    expect(store.requests(), isEmpty);
  });

  test('a late maintenance readiness probe cannot describe the replacement room', () async {
    final store = _ClosingStore();
    final owner = _owner(store);
    addTearDown(() async {
      owner.dispose();
      await store.closed.future;
    });
    expect(await owner.maintenanceReadiness(), (available: false, reason: 'inactive'));
    final oldRoute = Completer<CompanionMemoryTransport?>();
    final oldRoom = Object(), currentRoom = Object();
    owner.enter(oldRoom, transport: () => oldRoute.future, estimateTokens: estimateCompanionMemoryTokens);
    final pending = owner.maintenanceReadiness();
    owner.enter(
      currentRoom,
      transport: () => CompanionLightMemoryTransport(mind: const CompanionMind.deepseek(apiKey: 'fixture')),
      estimateTokens: estimateCompanionMemoryTokens,
      ready: false,
    );
    oldRoute.complete(CompanionLightMemoryTransport(mind: const CompanionMind.deepseek(apiKey: 'fixture')));
    expect(await pending, (available: false, reason: 'room_changed'));
    expect(await owner.maintenanceReadiness(), (available: false, reason: 'opening'));
    owner.finishOpening(currentRoom);
    expect(await owner.maintenanceReadiness(), (available: true, reason: null));
    owner.leave(currentRoom);
    expect(await owner.maintenanceReadiness(), (available: false, reason: 'inactive'));
    expect(owner.lastMaintenanceWork, isNull);
    expect(store.requests(), isEmpty);
  });

  test('maintenance readiness preserves an actionable host failure without dispatch', () async {
    final store = _ClosingStore();
    final owner = _owner(store);
    addTearDown(() async {
      owner.dispose();
      await store.closed.future;
    });
    owner.enter(
      Object(),
      transport: () => throw const CompanionHostError(CompanionHostFailure.disconnected),
      estimateTokens: estimateCompanionMemoryTokens,
    );
    expect(await owner.maintenanceReadiness(), (available: false, reason: 'host/disconnected'));
    expect(store.requests(), isEmpty);
  });

  test('a cancelled consolidation does not notify for the replacement room write', () async {
    final store = _ClosingStore();
    final owner = _owner(store);
    addTearDown(() async {
      owner.dispose();
      await store.closed.future;
    });
    final entered = Completer<void>();
    final oldRoute = Completer<CompanionMemoryTransport?>();
    final oldRoom = Object(), currentRoom = Object();
    owner.enter(
      oldRoom,
      transport: () {
        entered.complete();
        return oldRoute.future;
      },
      estimateTokens: estimateCompanionMemoryTokens,
    );
    var changes = 0;
    owner.addListener(() => changes++);
    final pending = owner.consolidate(oldRoom, offsetMinutes: 480);
    try {
      await entered.future;
      owner.enter(
        currentRoom,
        transport: () => CompanionLightMemoryTransport(mind: const CompanionMind.deepseek(apiKey: 'fixture')),
        estimateTokens: estimateCompanionMemoryTokens,
      );
      expect(await owner.extract(currentRoom, forceTail: true), CompanionMemoryWork.idle);
      expect(owner.lastMaintenanceWork, CompanionMemoryWork.idle);
      store.saveManual(
        const CompanionMemory(id: 'bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb', text: '新房间记下的独立事实。'),
        expectedRowRev: null, currentValueChange: true, realityKnown: true,
      );
      owner.changed();
      expect(changes, 1);
      final cards = store.cards();

      oldRoute.complete(CompanionLightMemoryTransport(mind: const CompanionMind.deepseek(apiKey: 'fixture')));
      expect(await pending, CompanionMemoryWork.stale);
      expect(changes, 1, reason: 'the departed operation cannot take credit for the new room write');
      expect(owner.lastMaintenanceWork, CompanionMemoryWork.idle);
      expect(store.cards(), cards);
      expect(store.requests(), isEmpty);
    } finally {
      if (!oldRoute.isCompleted) oldRoute.complete(null);
      await pending;
    }
  });

  test('a no-tool consolidation reports completion without a memory notification', () async {
    final store = _ClosingStore();
    final owner = _owner(store);
    addTearDown(() async {
      owner.dispose();
      await store.closed.future;
    });
    _source(store, at: _at - 86400000);
    final route = _DelayedRoute();
    final room = Object();
    owner.enter(room, transport: () => route.transport, estimateTokens: estimateCompanionMemoryTokens);
    var changes = 0;
    owner.addListener(() => changes++);
    final pending = owner.consolidate(room, offsetMinutes: 480);
    await route.started.future;
    await route.finish();
    expect(await pending, CompanionMemoryWork.committed);
    expect(route.calls, 1);
    expect(route.inputs.single['kind'], 'organize');
    expect((route.inputs.single['sources'] as List).map((row) => (row as Map)['id']), ['source']);
    expect(owner.lastMaintenanceWork, CompanionMemoryWork.committed);
    expect(store.cards(), isEmpty);
    expect(changes, 0, reason: 'end_turn is a maintenance result, not a confirmed card write');
    expect(store.requests().single['state'], 'finished');
  });

  test('a local exact consolidation notifies for its merge without a model route', () async {
    final store = _ClosingStore();
    final owner = _owner(store);
    addTearDown(() async {
      owner.dispose();
      await store.closed.future;
    });
    _source(store);
    final batch = store.nextBatch(forceTail: true, estimateTokens: estimateCompanionMemoryTokens)!;
    final source = batch.sources.single;
    final proposal = parseExtractionProposal(jsonEncode({
      'schema_version': 2,
      'batch_id': batch.id,
      'covered_message_ids': [source['id']],
      'completion': 'complete',
      'operations': [
        for (var i = 0; i < 2; i++)
          {
            'op': 'create', 'kind': 'preference', 'text': source['text'], 'keywords': ['咖啡'],
            'evidence': [{'message_id': source['id'], 'quote': source['text']}],
          },
      ],
    }), batch);
    expect(store.commitExtraction(batch, proposal), isTrue);
    expect(store.cards(), hasLength(2));
    final room = Object();
    var discoveries = 0;
    owner.enter(
      room,
      transport: () {
        discoveries++;
        return null;
      },
      estimateTokens: estimateCompanionMemoryTokens,
    );
    var changes = 0;
    owner.addListener(() => changes++);
    expect(await owner.consolidate(room, offsetMinutes: 480), CompanionMemoryWork.committed);
    expect(store.cards(), hasLength(1));
    expect(store.cards().single['text'], source['text']);
    expect(changes, 1);
    expect(discoveries, 0);
    expect(store.requests(), isEmpty);
    expect(owner.lastMaintenanceWork, CompanionMemoryWork.committed);
  });

  test('a consolidation notifies its tool write even when the next request fails', () async {
    final store = _ClosingStore();
    final owner = _owner(store);
    addTearDown(() async {
      owner.dispose();
      await store.closed.future;
    });
    _source(store, at: _at - 86400000);
    final changes = <List<String>>[];
    owner.addListener(() => changes.add([for (final row in store.cards()) row['text']! as String]));
    final bodies = <MemoryRow>[];
    var changesBeforeFailure = -1;
    final route = CompanionLightMemoryTransport(
      mind: const CompanionMind.deepseek(apiKey: 'fixture'),
      client: () => MockClient((request) async {
        final body = jsonDecode(request.body) as MemoryRow;
        bodies.add(body);
        if (bodies.length > 1) {
          changesBeforeFailure = changes.length;
          return http.Response('temporary model failure', 503);
        }
        final context = jsonDecode(((body['messages'] as List).first as Map)['content'] as String) as MemoryRow;
        final source = (context['sources'] as List).single as Map;
        return http.Response.bytes(_frames([
          {'type': 'message_start', 'message': {'usage': _usage['start_usage']}},
          {
            'type': 'content_block_start', 'index': 0,
            'content_block': {'type': 'tool_use', 'id': 'remember-source', 'name': 'remember', 'input': <String, Object?>{}},
          },
          {
            'type': 'content_block_delta', 'index': 0,
            'delta': {
              'type': 'input_json_delta',
              'partial_json': jsonEncode({'source': source['id'], 'text': source['text'], 'kind': 'fact'}),
            },
          },
          {'type': 'content_block_stop', 'index': 0},
          {'type': 'message_delta', 'delta': {'stop_reason': 'tool_use'}, 'usage': _usage['final_usage']},
          {'type': 'message_stop'},
        ]), 200, headers: {'content-type': 'text/event-stream; charset=utf-8'});
      }),
    );
    final room = Object();
    owner.enter(room, transport: () => route, estimateTokens: estimateCompanionMemoryTokens);
    expect(await owner.consolidate(room, offsetMinutes: 480), CompanionMemoryWork.waiting);
    expect(bodies, hasLength(2));
    expect(changesBeforeFailure, 1, reason: 'the real tool committed and notified before the failing continuation');
    expect(store.cards().single['text'], '今天咖啡喝无糖。');
    expect(changes, [['今天咖啡喝无糖。']], reason: 'one actual write needs no extra completion notification');
    expect(owner.lastMaintenanceWork, CompanionMemoryWork.waiting);
    expect(store.requests(), hasLength(2));
    expect(store.requests().every((row) => row['state'] == 'finished'), isTrue);
    expect(store.requests().map((row) => row['batch_id']).toSet(), hasLength(1));
  });

  test('disposal cancels the worker but waits for its late receipt before closing SQLite', () async {
    final store = _ClosingStore();
    final owner = _owner(store);
    final route = _DelayedRoute();
    final room = Object();
    _source(store);
    owner.enter(room, transport: () => route.transport, estimateTokens: estimateCompanionMemoryTokens);
    final active = owner.extract(room, forceTail: true, offsetMinutes: 480);
    await route.started.future;
    owner.dispose();
    await route.cancelling.future;
    expect(store.closed.isCompleted, isFalse);
    expect(store.requests().single['state'], 'sent');
    route.release.complete();
    expect(await active, CompanionMemoryWork.stale);
    await store.closed.future;
    expect(store.receiptsAtClose, hasLength(1));
    expect(store.receiptsAtClose.single['state'], 'finished');
    final raw = store.receiptsAtClose.single['raw_usage']! as Map;
    expect(raw['terminal'], 'cancelled');
    expect(raw['complete'], isFalse);
    expect(raw['final_usage'], isNull, reason: 'cancelled real SSE does not invent unseen final provider usage');
    expect(raw['output_tokens'], isNull);
  });

  test('a later extraction settles its own receipt after a competing writer releases the memory file', () async {
    final directory = Directory.systemTemp.createTempSync('companion-memory-writer-');
    addTearDown(() => directory.deleteSync(recursive: true));
    final path = '${directory.path}/memory.sqlite';
    final db = sqlite3.open(path);
    final store = _ClosingStore(db);
    final owner = _owner(store);
    final writer = sqlite3.open(path);
    addTearDown(() async {
      writer.close();
      owner.dispose();
      await store.closed.future;
    });
    db.execute('PRAGMA busy_timeout=0');
    final role = store.ensureCompanionCharacter(sourceKey: 'local:reader')['id']! as String;
    const screen = 'screen::lighthouse';
    final reply = companionUserMessageId('room', 'lighthouse');
    store.submitMessage(id: screen, sessionId: store.lightSessionId, role: 'assistant',
        text: '灯塔又亮起来了。', saidAtUtc: _at, offsetMinutes: 480, characterId: role);
    store.submitMessage(id: reply, sessionId: store.lightSessionId, role: 'user',
        text: '下次我们一起看这盏灯。', saidAtUtc: _at + 1, offsetMinutes: 480, characterId: role);
    final room = Object();
    final first = _DelayedRoute(), second = _DelayedRoute();
    var route = first;
    owner.enter(room, transport: () => route.transport, estimateTokens: estimateCompanionMemoryTokens);
    final initial = owner.extract(room, forceTail: true, offsetMinutes: 480).then<Object?>(
        (work) => work, onError: (Object error) => error);
    await first.started.future;
    final sent = store.requests().single;
    expect(sent['sent_at_ms'], isNotNull);
    writer.execute('BEGIN IMMEDIATE');
    try {
      await first.finish();
      final outcome = await initial;
      expect(outcome, anyOf(isA<SqliteException>(), CompanionMemoryWork.waiting));
      expect(store.messages().map((row) => row['extraction_state']), ['pending', 'pending']);
    } finally {
      writer.execute('ROLLBACK');
    }
    route = second;
    final retry = owner.extract(room, forceTail: true, offsetMinutes: 480).then<Object?>(
        (work) => work, onError: (Object error) => error);
    await Future.any<void>([second.started.future, retry.then<void>((_) {})]);
    if (second.started.isCompleted) await second.finish();
    expect(await retry, CompanionMemoryWork.committed,
        reason: 'the released file can finish the same two sources without a process restart');
    expect((second.inputs.single['sources'] as List).map((row) => (row as Map)['id']), [screen, reply]);
    expect(store.messages().map((row) => row['extraction_state']), ['done', 'done']);
    final receipts = store.requests();
    expect(receipts, hasLength(2));
    final original = receipts.singleWhere((row) => row['id'] == sent['id']);
    expect(original['sent_at_ms'], sent['sent_at_ms']);
    expect(original['terminal'], 'complete');
    expect(original['output_tokens'], 3);
    expect(receipts.every((row) => row['terminal'] != null), isTrue);
  });

  for (final releaseBeforeClose in [true, false]) {
    test('closing memory after a drained receipt with the writer released: $releaseBeforeClose', () async {
      final directory = Directory.systemTemp.createTempSync('companion-memory-close-');
      addTearDown(() => directory.deleteSync(recursive: true));
      final path = '${directory.path}/memory.sqlite';
      final db = sqlite3.open(path);
      final store = _ClosingStore(db);
      final owner = _owner(store);
      final writer = sqlite3.open(path);
      addTearDown(writer.close);
      db.execute('PRAGMA busy_timeout=0');
      final route = _DelayedRoute();
      final room = Object();
      _source(store);
      owner.enter(room, transport: () => route.transport, estimateTokens: estimateCompanionMemoryTokens);
      final active = owner.extract(room, forceTail: true);
      await route.started.future;
      final sent = store.requests().single;
      writer.execute('BEGIN IMMEDIATE');
      final blocked = expectLater(active, throwsA(isA<SqliteException>()));
      await route.finish();
      await blocked;
      if (releaseBeforeClose) writer.execute('ROLLBACK');
      owner.dispose();
      await store.closed.future;
      if (!releaseBeforeClose) writer.execute('ROLLBACK');

      final reopened = CompanionMemoryStore(sqlite3.open(path), nowMilliseconds: () => _at);
      addTearDown(reopened.close);
      final original = reopened.requests().single;
      expect(original['id'], sent['id']);
      expect(original['sent_at_ms'], sent['sent_at_ms']);
      // A receipt still locked at close is kept beside the archive and replayed on open.
      expect(original['terminal'], 'complete');
      expect(original['output_tokens'], 3);
      expect(reopened.messages().single['extraction_state'], 'pending');
      expect(route.calls, 1);
    });
  }

  test('a confirmed Host dispatch keeps its observation time and final usage across a blocked write', () async {
    final directory = Directory.systemTemp.createTempSync('companion-host-receipt-');
    addTearDown(() => directory.deleteSync(recursive: true));
    final path = '${directory.path}/memory.sqlite';
    final db = sqlite3.open(path);
    var now = _at;
    final store = _ClosingStore(db, () => now);
    final owner = CompanionMemoryOwner(store, CompanionLocal.at(directory), nowMilliseconds: () => now);
    final writer = sqlite3.open(path);
    db.execute('PRAGMA busy_timeout=0');
    final host = HostModelRoute();
    final client = DshClient(hostModelConnection(host));
    addTearDown(() async {
      writer.close();
      owner.dispose();
      await store.closed.future;
      await client.close();
    });
    const observed = _at + 1000;
    var calls = 0;
    host.model = () {
      if (calls++ == 0) {
        now = observed;
        writer.execute('BEGIN IMMEDIATE');
      }
      return MockClient((_) async => http.Response.bytes(_frames([
        {'type': 'message_start', 'message': {'usage': _usage['start_usage']}},
        {'type': 'content_block_start', 'index': 0, 'content_block': {'type': 'text', 'text': '记下了。'}},
        {'type': 'content_block_stop', 'index': 0},
        {'type': 'message_delta', 'delta': {'stop_reason': 'end_turn'}, 'usage': _usage['final_usage']},
        {'type': 'message_stop'},
      ]), 200));
    };
    final route = CompanionHostMemoryTransport(
      client: client,
      capability: (await client.readCompanionAuxiliaryCapability('room'))!,
    );
    final room = Object();
    _source(store);
    owner.enter(room, transport: () => route, estimateTokens: estimateCompanionMemoryTokens);
    try {
      await expectLater(owner.extract(room, forceTail: true), throwsA(isA<SqliteException>()));
    } finally {
      writer.execute('ROLLBACK');
    }
    final id = store.requests().single['id'];
    now = observed + const Duration(days: 1).inMilliseconds;
    expect(await owner.extract(room, forceTail: true), CompanionMemoryWork.committed);
    final original = store.requests().singleWhere((row) => row['id'] == id);
    expect(original['sent_at_ms'], observed);
    expect(original['terminal'], 'complete');
    expect(original['output_tokens'], 3);
    expect((original['raw_usage'] as Map)['host_dispatch_at_ms'], isA<int>());
    expect(calls, 2);
  });

  test('a Host preflight rejected before dispatch releases its original reservation after a blocked write', () async {
    final directory = Directory.systemTemp.createTempSync('companion-host-preflight-');
    addTearDown(() => directory.deleteSync(recursive: true));
    final path = '${directory.path}/memory.sqlite';
    final db = sqlite3.open(path);
    final store = _ClosingStore(db);
    final owner = _owner(store);
    final writer = sqlite3.open(path);
    db.execute('PRAGMA busy_timeout=0');
    final host = await NotesPeer.open();
    addTearDown(() async {
      writer.close();
      owner.dispose();
      await store.closed.future;
      await host.close();
    });
    var requests = 0;
    host.respond = (request, body) async {
      if (request.method == 'GET') {
        await NotesPeer.json(request, HostModelRoute().capability);
        return;
      }
      requests++;
      writer.execute('BEGIN IMMEDIATE');
      await NotesPeer.json(request, {
        'error': {'code': 'companion/auxiliary-busy'}, 'dispatched': false,
      }, status: 409);
    };
    final route = CompanionHostMemoryTransport(
      client: host.client,
      capability: (await host.client.readCompanionAuxiliaryCapability('room'))!,
    );
    final room = Object();
    var connected = true;
    _source(store);
    owner.enter(room, transport: () => connected ? route : null, estimateTokens: estimateCompanionMemoryTokens);
    try {
      await expectLater(owner.extract(room, forceTail: true), throwsA(isA<SqliteException>()));
    } finally {
      writer.execute('ROLLBACK');
    }
    connected = false;
    expect(await owner.extract(room, forceTail: true), CompanionMemoryWork.configuration);
    final original = store.requests().single;
    expect(original['terminal'], 'not_sent');
    expect(original['state'], 'released');
    expect(original['sent_at_ms'], isNull);
    expect(original['uncertain_at_ms'], isNotNull);
    expect(requests, 1);
  });

  test('changing rooms never starts a second worker until the first has settled', () async {
    final store = _ClosingStore();
    final owner = _owner(store);
    final a = _DelayedRoute(), b = _DelayedRoute();
    final roomA = Object(), roomB = Object();
    _source(store);
    owner.enter(roomA, transport: () => a.transport, estimateTokens: estimateCompanionMemoryTokens);
    final old = owner.extract(roomA, forceTail: true, offsetMinutes: 480);
    await a.started.future;
    owner.enter(roomB, transport: () => b.transport, estimateTokens: estimateCompanionMemoryTokens);
    await a.cancelling.future;
    store.submitMessage(
      id: 'source-two',
      sessionId: store.lightSessionId,
      text: '今天还想聊聊练琴。',
      saidAtUtc: _at,
      offsetMinutes: 480,
    );
    expect(await owner.extract(roomB, forceTail: true, offsetMinutes: 480), CompanionMemoryWork.idle);
    expect(b.calls, 0);
    a.release.complete();
    expect(await old, CompanionMemoryWork.stale);
    expect(await owner.extract(roomA, forceTail: true, offsetMinutes: 480), CompanionMemoryWork.idle);
    final fresh = owner.extract(roomB, forceTail: true, offsetMinutes: 480);
    await b.started.future;
    expect((b.inputs.single['sources'] as List).map((row) => (row as Map)['id']), ['source', 'source-two']);
    await b.finish();
    expect(await fresh, CompanionMemoryWork.committed);
    expect(store.requests(), hasLength(2));
    expect(store.messages().map((row) => row['id']), ['source', 'source-two']);
    expect(store.messages().first['extraction_state'], 'done');
    expect(store.messages().last['extraction_state'], 'done');
    expect(store.cards(), isEmpty);
    owner.dispose();
    await store.closed.future;
  });

  for (final badMessage in [false, true]) {
    test('a rejected queued chat write is reported and later writes finish in the same flush (bad message: $badMessage)', () async {
      final directory = Directory.systemTemp.createTempSync('chat-fifo-');
      addTearDown(() => directory.deleteSync(recursive: true));
      final path = '${directory.path}/memory.sqlite';
      final db = sqlite3.open(path), blocker = sqlite3.open(path);
      final store = _ClosingStore(db), owner = _owner(store);
      addTearDown(() async {
        blocker.close();
        owner.dispose();
        await store.closed.future;
      });
      db.execute('PRAGMA busy_timeout=0');
      db.execute('CREATE TABLE chat_log(value TEXT UNIQUE)');
      blocker.execute('BEGIN IMMEDIATE');

      final reports = <String>[];
      final printBefore = debugPrint;
      debugPrint = (message, {wrapWidth}) {
        if (message != null) reports.add(message);
      };
      addTearDown(() => debugPrint = printBefore);
      void insert(String value) => db.execute('INSERT INTO chat_log VALUES(?)', [value]);
      owner.finishChatWrite(() => insert('private-first'));
      owner.finishChatWrite(() {
        if (badMessage) {
          store.submitMessage(id: 'bad', sessionId: store.lightSessionId, text: 'private\u0000message',
            saidAtUtc: 0, offsetMinutes: 0);
        } else {
          insert('private-first');
        }
      });
      owner.finishChatWrite(() => insert('private-last'));
      expect(db.select('SELECT value FROM chat_log'), isEmpty);
      expect(reports, isEmpty);
      blocker.execute('COMMIT');

      owner.flushChatWrites();
      expect(db.select('SELECT value FROM chat_log ORDER BY rowid').map((row) => row['value']),
        ['private-first', 'private-last']);
      expect(reports, hasLength(1));
      expect(reports.single, contains(badMessage ? 'DshRemoteException' : 'SqliteException'));
      expect(reports.single, isNot(contains('private')));
      owner.flushChatWrites();
      expect(reports, hasLength(1));
    });
  }

  test('a chat write rejected on its own first attempt still fails its caller', () async {
    final directory = Directory.systemTemp.createTempSync('chat-own-failure-');
    addTearDown(() => directory.deleteSync(recursive: true));
    final path = '${directory.path}/memory.sqlite';
    final db = sqlite3.open(path), blocker = sqlite3.open(path);
    final store = _ClosingStore(db), owner = _owner(store);
    addTearDown(() async {
      blocker.close();
      owner.dispose();
      await store.closed.future;
    });
    db.execute('PRAGMA busy_timeout=0');
    db.execute('CREATE TABLE chat_log(value TEXT UNIQUE)');
    final printBefore = debugPrint;
    debugPrint = (message, {wrapWidth}) {};
    addTearDown(() => debugPrint = printBefore);
    void insert(String value) => db.execute('INSERT INTO chat_log VALUES(?)', [value]);
    insert('taken');

    blocker.execute('BEGIN IMMEDIATE');
    owner.finishChatWrite(() => insert('taken'));
    blocker.execute('COMMIT');
    // The older queued write is skipped; it is not this caller's failure.
    owner.finishChatWrite(() => insert('mine'));
    expect(
      () => owner.finishChatWrite(() => insert('mine')),
      throwsA(isA<SqliteException>().having((error) => error.resultCode, 'resultCode', SqlError.SQLITE_CONSTRAINT)),
    );
    owner.finishChatWrite(() => insert('last'));
    expect(db.select('SELECT value FROM chat_log ORDER BY rowid').map((row) => row['value']), ['taken', 'mine', 'last']);
  });

  test('ordinary light chat drains its real SSE finally receipt before owner disposal closes SQLite', () async {
    final store = _ClosingStore();
    final owner = _owner(store);
    final releaseCancel = Completer<void>();
    final body = StreamController<List<int>>(onCancel: () => releaseCancel.future);
    final client = MockClient.streaming((_, _) async => http.StreamedResponse(body.stream, 200));
    final id = store.reserveRequest(
      category: 'chat',
      provider: 'deepseek',
      model: companionLightModels.first,
      inputTokens: 100,
      outputTokens: 800,
    )!;
    final drained = Completer<void>(), received = Completer<void>();
    owner.retainReceipt(drained.future);
    final subscription =
        streamCompanionReply(
          client: client,
          mind: const CompanionMind.deepseek(apiKey: 'fixture'),
          system: 'fixture',
          lines: const [CompanionLine.user('原话')],
          onSent: () => store.markRequestSent(id),
          onUsage: (usage) {
            store.recordUsage(id, usage.toJson());
            store.finishRequest(id, terminal: usage.terminal);
          },
        ).listen((_) {
          if (!received.isCompleted) received.complete();
        });
    body.add(
      utf8.encode(
        'data: {"type":"message_start","message":{"usage":{"input_tokens":90}}}\n\n'
        'data: {"type":"content_block_delta","delta":{"type":"text_delta","text":"半句"}}\n\n',
      ),
    );
    await received.future;
    final cancelled = subscription.cancel().whenComplete(drained.complete);
    owner.dispose();
    expect(store.closed.isCompleted, isFalse);
    releaseCancel.complete();
    await cancelled;
    await store.closed.future;
    final raw = store.receiptsAtClose.single['raw_usage']! as Map;
    expect(raw['start_usage'], {'input_tokens': 90});
    expect(raw['final_usage'], isNull);
    expect(raw['complete'], isFalse);
    expect(raw['output_tokens'], isNull);
    await body.close();
    client.close();
  });

  for (final throwsError in [false, true]) {
    test('a ${throwsError ? 'thrown' : 'refused'} budget save keeps the live and reopened allowance', () async {
      final preferences = _budgetPreferences();
      final root = Directory.systemTemp.createTempSync('companion-budget-failure');
      var container = ProviderContainer();
      addTearDown(() {
        container.dispose();
        root.deleteSync(recursive: true);
      });
      final owner = await container.read(companionMemoryOwnerProvider(root.absolute.path).future);
      expect(owner.requestBudget.toJson(), _savedBudget.toJson());
      final spent = _budgetRequest(owner.store)!;
      owner.store.markRequestSent(spent);
      owner.store.finishRequest(spent, terminal: 'complete');
      final receipts = owner.store.requests();
      expect(_budgetRequest(owner.store), isNull);
      var changes = 0;
      owner.addListener(() => changes++);

      final saving = owner.setRequestBudget(_higherBudget).then<Object?>((_) => null, onError: (Object error) => error);
      await preferences.started.future;
      const diskError = FileSystemException('budget preferences write failed');
      if (throwsError) {
        preferences.release.completeError(diskError);
      } else {
        preferences.release.complete(false);
      }
      final error = await saving;
      expect(error, throwsError ? same(diskError) : isA<StateError>());
      expect(_budgetRequest(owner.store), isNull, reason: 'a failed higher allowance cannot authorize another request');
      expect(owner.requestBudget.toJson(), _savedBudget.toJson());
      expect(owner.store.requests(), receipts);
      expect(changes, 0, reason: 'a failed setting did not change the live allowance');
      expect(preferences.writes.first.$2, 'flutter.companion_memory_budget');
      expect(jsonDecode(preferences.durable['flutter.companion_memory_budget']! as String), _savedBudget.toJson());

      // Reuse the actual preferences instance, including its process cache.
      // Neither resetStatic nor a fresh fake backend may hide a failed save.
      container.dispose();
      container = ProviderContainer();
      final reopened = await container.read(companionMemoryOwnerProvider(root.absolute.path).future);
      expect(_budgetRequest(reopened.store), isNull, reason: 'reopening must not activate a rejected cached setting');
      expect(reopened.requestBudget.toJson(), _savedBudget.toJson());
      expect(reopened.store.requests(), receipts);
    });
  }

  test('two refused allowance changes cannot save the first rejected value while rolling back the second', () async {
    final preferences = _budgetPreferences();
    final root = Directory.systemTemp.createTempSync('companion-budget-overlap');
    final container = ProviderContainer();
    addTearDown(() {
      container.dispose();
      root.deleteSync(recursive: true);
    });
    final first = await container.read(companionMemoryOwnerProvider('${root.path}/first').future);
    final second = await container.read(companionMemoryOwnerProvider('${root.path}/second').future);
    const other = CompanionMemoryBudget(dailyExtractRequests: 0);
    final higher = jsonEncode(_higherBudget.toJson());
    final lower = jsonEncode(other.toJson());
    final firstReply = Completer<bool>();
    final secondReply = Completer<bool>();
    var highAttempts = 0;
    preferences.persist = (value) {
      if (value == higher && ++highAttempts == 1) return firstReply.future;
      if (value == lower) return secondReply.future;
      return Future.value(true);
    };
    final a = expectLater(first.setRequestBudget(_higherBudget), throwsStateError);
    await preferences.started.future;
    final b = expectLater(second.setRequestBudget(other), throwsStateError);
    // A pending platform write already changed the shared preferences cache.
    // Let the second setter enter before delivering either negative receipt.
    await Future<void>.delayed(Duration.zero);
    firstReply.complete(false);
    await a;
    secondReply.complete(false);
    await b;
    expect(first.requestBudget.toJson(), _savedBudget.toJson());
    expect(second.requestBudget.toJson(), _savedBudget.toJson());
    final saved = jsonEncode(_savedBudget.toJson());
    expect(preferences.durable['flutter.companion_memory_budget'], saved);
    expect((await SharedPreferences.getInstance()).getString('companion_memory_budget'), saved);
    final reopened = await container.read(companionMemoryOwnerProvider('${root.path}/reopened').future);
    expect(reopened.requestBudget.toJson(), _savedBudget.toJson());
  });

  test('a higher memory allowance activates only after the durable save completes', () async {
    final preferences = _budgetPreferences();
    final root = Directory.systemTemp.createTempSync('companion-budget-delay');
    var container = ProviderContainer();
    addTearDown(() {
      container.dispose();
      root.deleteSync(recursive: true);
    });
    final owner = await container.read(companionMemoryOwnerProvider(root.absolute.path).future);
    final spent = _budgetRequest(owner.store)!;
    owner.store.markRequestSent(spent);
    owner.store.finishRequest(spent, terminal: 'complete');
    final receipts = owner.store.requests();
    var changes = 0;
    owner.addListener(() => changes++);
    final saving = owner.setRequestBudget(_higherBudget).then<Object?>((_) => null, onError: (Object error) => error);
    try {
      await preferences.started.future;
      expect(_budgetRequest(owner.store), isNull, reason: 'pending persistence is not permission to spend more');
      expect(owner.requestBudget.toJson(), _savedBudget.toJson());
      expect(owner.store.requests(), receipts);
      expect(changes, 0);
      expect(jsonDecode(preferences.durable['flutter.companion_memory_budget']! as String), _savedBudget.toJson());

      preferences.release.complete(true);
      expect(await saving, isNull);
      expect(owner.requestBudget.toJson(), _higherBudget.toJson());
      expect(changes, 1);
      final next = _budgetRequest(owner.store);
      expect(next, isNotNull);
      owner.store.markRequestSent(next!);
      owner.store.finishRequest(next, terminal: 'complete');
      expect(owner.store.requests().singleWhere((row) => row['id'] == spent), receipts.single);
      expect(_budgetRequest(owner.store), isNull, reason: 'the successfully saved allowance is still finite');
      expect(jsonDecode(preferences.durable['flutter.companion_memory_budget']! as String), _higherBudget.toJson());

      container.dispose();
      container = ProviderContainer();
      final reopened = await container.read(companionMemoryOwnerProvider(root.absolute.path).future);
      expect(reopened.requestBudget.toJson(), _higherBudget.toJson());
      expect(reopened.store.requests(), hasLength(2));
      expect(_budgetRequest(reopened.store), isNull);
    } finally {
      if (!preferences.release.isCompleted) preferences.release.complete(false);
      await saving;
    }
  });

  test('a failed first budget setting keeps the default and the original save error', () async {
    final preferences = _budgetPreferences(storedBudget: false);
    const originalError = FileSystemException('budget save failed');
    const recoveryError = FileSystemException('budget cache recovery failed');
    preferences.persist = (value) => value == null ? Future<bool>.error(recoveryError) : preferences.release.future;
    final root = Directory.systemTemp.createTempSync('companion-budget-first-failure');
    var container = ProviderContainer();
    addTearDown(() {
      container.dispose();
      root.deleteSync(recursive: true);
    });
    final owner = await container.read(companionMemoryOwnerProvider(root.absolute.path).future);
    const defaults = CompanionMemoryBudget();
    final higher = CompanionMemoryBudget(dailyInputTokens: defaults.dailyInputTokens + 1);
    final saving = owner.setRequestBudget(higher).then<Object?>((_) => null, onError: (Object error) => error);
    await preferences.started.future;
    preferences.release.completeError(originalError);
    expect(await saving, same(originalError));
    expect(owner.requestBudget.toJson(), defaults.toJson());
    expect(preferences.durable, isEmpty);
    expect((await SharedPreferences.getInstance()).getString('companion_memory_budget'), isNull);

    container.dispose();
    container = ProviderContainer();
    final reopened = await container.read(companionMemoryOwnerProvider(root.absolute.path).future);
    expect(reopened.requestBudget.toJson(), defaults.toJson());
  });

  test('an invalid memory allowance is rejected before any preferences write', () async {
    final preferences = _budgetPreferences();
    preferences.release.complete(true);
    final store = _ClosingStore()..setRequestBudget(_savedBudget);
    final owner = _owner(store);
    addTearDown(owner.dispose);
    final spent = _budgetRequest(store)!;
    store.markRequestSent(spent);
    store.finishRequest(spent, terminal: 'complete');
    final receipts = store.requests();
    var changes = 0;
    owner.addListener(() => changes++);
    for (final invalid in [
      const CompanionMemoryBudget(dailyExtractRequests: -1),
      const CompanionMemoryBudget(dailyInputTokens: -1),
      const CompanionMemoryBudget(dailyOutputTokens: -1),
      const CompanionMemoryBudget(monthlyCny: -1),
      const CompanionMemoryBudget(dailyExtractRequests: 9007199254740992),
      const CompanionMemoryBudget(dailyInputTokens: 9007199254740992),
      const CompanionMemoryBudget(dailyOutputTokens: 9007199254740992),
      const CompanionMemoryBudget(monthlyCny: 90071993),
    ]) {
      await expectLater(owner.setRequestBudget(invalid), throwsArgumentError);
      expect(owner.requestBudget.toJson(), _savedBudget.toJson());
      expect(_budgetRequest(store), isNull);
      expect(store.requests(), receipts);
      expect(preferences.writes, isEmpty);
      expect(changes, 0);
    }
    expect(jsonDecode(preferences.durable['flutter.companion_memory_budget']! as String), _savedBudget.toJson());
  });

  test('saved memory allowance settings survive an owner restart', () async {
    SharedPreferences.setMockInitialValues({});
    final root = Directory.systemTemp.createTempSync('companion-budget-reopen');
    final first = ProviderContainer();
    final owner = await first.read(companionMemoryOwnerProvider(root.absolute.path).future);
    expect(owner.requestBudget.toJson(), const CompanionMemoryBudget().toJson());
    const budget = CompanionMemoryBudget(
      dailyExtractRequests: 3,
      dailyInputTokens: 12345,
      dailyOutputTokens: 1234,
      monthlyCny: 5,
    );
    await owner.setRequestBudget(budget);
    expect(owner.store.requestBudget.toJson(), budget.toJson());
    expect(
      owner.store.reserveRequest(
        category: 'extract',
        provider: 'configured',
        model: 'configured',
        inputTokens: 12346,
        outputTokens: 0,
      ),
      isNull,
    );
    first.dispose();
    final second = ProviderContainer();
    try {
      final reopened = await second.read(companionMemoryOwnerProvider(root.absolute.path).future);
      expect(reopened.requestBudget.toJson(), budget.toJson());
      expect(
        reopened.store.reserveRequest(
          category: 'extract',
          provider: 'configured',
          model: 'configured',
          inputTokens: 12345,
          outputTokens: 1234,
        ),
        isNotNull,
      );
    } finally {
      second.dispose();
      root.deleteSync(recursive: true);
    }
  });

  test('one path gives one owner across visits, and an ordinary container restart reopens its archive', () async {
    SharedPreferences.setMockInitialValues({});
    final root = Directory.systemTemp.createTempSync('companion-owner-reopen');
    final first = ProviderContainer();
    final a = await first.read(companionMemoryOwnerProvider(root.absolute.path).future);
    final b = await first.read(companionMemoryOwnerProvider(Directory(root.path).absolute.path).future);
    expect(identical(a, b), isTrue);
    expect(a.screenMemoryEnabled, isTrue);
    await a.setScreenMemoryEnabled(false);
    _source(a.store);
    final archive = a.store.archive['id'];
    first.dispose();
    final second = ProviderContainer();
    try {
      final reopened = await second.read(companionMemoryOwnerProvider(root.absolute.path).future);
      expect(reopened.store.archive['id'], archive);
      expect(reopened.store.messages().single['id'], 'source');
      expect(reopened.screenMemoryEnabled, isFalse);
      await reopened.setScreenMemoryEnabled(true);
      expect((await SharedPreferences.getInstance()).getBool('companion_screen_memory'), isTrue);
    } finally {
      second.dispose();
      root.deleteSync(recursive: true);
    }
  });
}
