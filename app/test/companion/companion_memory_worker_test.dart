// Fixed provider bytes, real stream adapter -> worker -> SQLite queue/receipt.
// These tests use no keys, model, host, or real clock.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:dsh_app/companion/companion_agent_tools.dart';
import 'package:dsh_app/companion/companion_context.dart';
import 'package:dsh_app/companion/companion_local.dart';
import 'package:dsh_app/companion/companion_light.dart' show CompanionMind, companionLightModels;
import 'package:dsh_app/companion/companion_lines.dart';
import 'package:dsh_app/companion/companion_memory.dart';
import 'package:dsh_app/companion/companion_memory_worker.dart';
import 'package:dsh_client/companion.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqlite3/sqlite3.dart';

/// The phone model picked while a test runs.
var _lightModel = companionLightModels.first;

void _changeModelAfterDispatch(String wireModel, Object? reservedModel) {
  final original = _lightModel;
  expect(wireModel, original);
  expect(reservedModel, wireModel);
  addTearDown(() => _lightModel = original);
  _lightModel = companionLightModels.firstWhere((model) => model != original);
}

const _usage = {
  'input_tokens': 20,
  'cache_read_input_tokens': 0,
  'cache_creation_input_tokens': 0,
  'output_tokens': 12,
};

http.Response _reply(String text, {String stop = 'end_turn', bool complete = true}) => http.Response(
  [
    {
      'type': 'message_start',
      'message': {
        'usage': {'input_tokens': 900},
      },
    },
    {
      'type': 'content_block_delta',
      'index': 0,
      'delta': {'type': 'text_delta', 'text': text},
    },
    {
      'type': 'message_delta',
      'delta': {'stop_reason': stop},
      'usage': _usage,
    },
    if (complete) {'type': 'message_stop'},
  ].map((event) => 'data: ${jsonEncode(event)}\n\n').join(),
  200,
  headers: {'content-type': 'text/event-stream; charset=utf-8'},
);

Map<String, Object?> _input(http.Request request) {
  final body = jsonDecode(request.body) as Map<String, Object?>;
  expect(body['thinking'], {'type': 'disabled'});
  expect(body['max_tokens'], 800);
  expect((body['tools'] as List).map((tool) => (tool as Map)['name']), containsAll(['remember', 'merge']));
  final messages = body['messages']! as List;
  return jsonDecode((messages.first as Map)['content'] as String) as Map<String, Object?>;
}

http.Response _tool(String name, String arguments, {String? text, String id = 'maintenance-call'}) => http.Response(
  [
    {
      'type': 'message_start',
      'message': {
        'usage': {'input_tokens': 900},
      },
    },
    if (text != null) ...[
      {
        'type': 'content_block_start',
        'index': 0,
        'content_block': {'type': 'text', 'text': text},
      },
      {'type': 'content_block_stop', 'index': 0},
    ],
    {
      'type': 'content_block_start',
      'index': text == null ? 0 : 1,
      'content_block': {'type': 'tool_use', 'id': id, 'name': name, 'input': <String, Object?>{}},
    },
    {
      'type': 'content_block_delta',
      'index': text == null ? 0 : 1,
      'delta': {'type': 'input_json_delta', 'partial_json': arguments},
    },
    {'type': 'content_block_stop', 'index': text == null ? 0 : 1},
    {
      'type': 'message_delta',
      'delta': {'stop_reason': 'tool_use'},
      'usage': _usage,
    },
    {'type': 'message_stop'},
  ].map((event) => 'data: ${jsonEncode(event)}\n\n').join(),
  200,
  headers: {'content-type': 'text/event-stream; charset=utf-8'},
);

http.Response _merge(Map<String, Object?> input) {
  final rows = (input['cards']! as List).cast<Map>();
  return _tool(
    'merge',
    jsonEncode({
      'card': rows.first['id'],
      'from': [rows.last['id']],
    }),
  );
}

class _ReadCountingStore extends CompanionMemoryStore {
  _ReadCountingStore(super.database, {required super.nowMilliseconds});

  var cardReads = 0, messageReads = 0;
  @override
  List<MemoryRow> cards({bool includeInactive = false}) {
    cardReads++;
    return super.cards(includeInactive: includeInactive);
  }

  @override
  List<MemoryRow> messages({String? sessionId, bool forModel = false, int? limit}) {
    messageReads++;
    return super.messages(sessionId: sessionId, forModel: forModel, limit: limit);
  }
}

class _Phone {
  _Phone([Database? database, int? initialTime]) : db = database ?? sqlite3.openInMemory() {
    if (initialTime != null) now = initialTime;
    store = _ReadCountingStore(db, nowMilliseconds: () => now);
    memory = CompanionMemoryOwner(
      store,
      CompanionLocal.at(Directory('/unused-memory-worker-test')),
      nowMilliseconds: () => now,
    );
    addTearDown(() async {
      await worker?.stop();
      dispose();
    });
  }

  final Database db;
  int now = DateTime.utc(2026, 11, 21, 1).millisecondsSinceEpoch;
  late final _ReadCountingStore store;
  late final CompanionMemoryOwner memory;
  CompanionMemoryWorker? worker;
  final maintenanceControlAccepted = <bool>[];
  bool disposed = false;

  void dispose() {
    if (disposed) return;
    disposed = true;
    memory.dispose();
  }

  void say(String id, String text) =>
      store.submitMessage(id: id, sessionId: 'light', text: text, saidAtUtc: now, offsetMinutes: 480);

  MemoryRow invite({bool waitForCompletion = false}) {
    final raw = waitForCompletion ? '册子校对的事，等我说结束再问我想不想聊。' : '今天去修琴，今天可以问我琴修好没。';
    say('invitation', raw);
    final batch = store.nextBatch(forceTail: true, estimateTokens: (text) => text.runes.length)!;
    final proposal = parseExtractionProposal(
      jsonEncode({
        'schema_version': 2,
        'batch_id': batch.id,
        'covered_message_ids': ['invitation'],
        'completion': 'complete',
        'operations': [
          {
            'op': 'create',
            'kind': 'episode',
            'text': waitForCompletion ? '我在校对册子' : '今天去修琴',
            'keywords': waitForCompletion ? ['册子'] : ['修琴'],
            'evidence': [
              {'message_id': 'invitation', 'quote': raw},
            ],
            'followup': {
              'local_date': waitForCompletion ? null : '2026-11-21',
              'precision': waitForCompletion ? 'unspecified' : 'day',
              'wording': waitForCompletion ? raw : '今天可以问我琴修好没',
              'basis': 'explicit_invitation',
            },
          },
        ],
      }),
      batch,
    );
    expect(store.commitExtraction(batch, proposal), isTrue);
    if (waitForCompletion) {
      now += const Duration(hours: 1).inMilliseconds;
      say('completion', '那本册子的校对结束了。');
    }
    return store.nextFollowup(nowMs: now)!;
  }

  MemoryRow sharedTopic() {
    final character = store.ensureCompanionCharacter(sourceKey: 'local:shared-topic')['id']! as String;
    final source = store.submitMessage(id: 'shared-topic-source', sessionId: store.lightSessionId,
      text: '一起看了海边灯塔那一集。', saidAtUtc: now - 86400000, offsetMinutes: 480, characterId: character);
    final turn = store.beginAgentTurn(messageId: source['id']! as String, expectedSourceRev: 1, shownCardRevisions: const {});
    final remembered = store.applyAgentMemoryTool(turnId: turn['id']! as String, callId: 'shared-topic',
      toolName: 'remember', input: {'collection': 'our_story', 'kind': 'episode', 'text': '一起看了海边灯塔那一集。'});
    expect(remembered.applied, isTrue);
    store.closeAgentTurn(turn['id']! as String);
    return store.nextMemoryInitiative(nowMs: now, offsetMinutes: 480, characterId: character)!;
  }

  void pair({bool exact = false}) {
    say('s1', '酸奶我只买原味。');
    if (!exact) say('s2', '我买酸奶一直只选原味。');
    final batch = store.nextBatch(forceTail: true, estimateTokens: (text) => text.runes.length)!;
    final proposal = parseExtractionProposal(
      jsonEncode({
        'schema_version': 2,
        'batch_id': batch.id,
        'covered_message_ids': [for (final source in batch.sources) source['id']],
        'completion': 'complete',
        'operations': [
          for (var i = 0; i < 2; i++)
            {
              'op': 'create',
              'kind': 'preference',
              'text': exact || i == 0 ? '你买酸奶只选原味。' : '酸奶你只买原味的。',
              'keywords': ['酸奶'],
              'evidence': [
                {'message_id': batch.sources[exact ? 0 : i]['id'], 'quote': batch.sources[exact ? 0 : i]['text']},
              ],
            },
        ],
      }),
      batch,
    );
    expect(store.commitExtraction(batch, proposal), isTrue);
    expect(store.cards(), hasLength(2));
  }

  CompanionMemoryWorker withHttp(
    Future<http.Response> Function(http.Request) answer, {
    String key = 'test',
    int Function(String)? estimate,
  }) {
    final route = CompanionLightMemoryTransport(mind: CompanionMind.deepseek(apiKey: key), client: () => MockClient(answer));
    return worker = CompanionMemoryWorker(
      store: store,
      transport: () => route,
      nowMilliseconds: () => now,
      estimateTokens: estimate ?? estimateCompanionMemoryTokens,
      maintenanceTools: (turn, current, committed) => CompanionAgentMemoryTools.maintenance(
        memory: memory,
        turn: turn,
        isCurrent: current,
        forgottenNotice: '',
        onMaintenanceCommitted: ({required memory, required turnId, required beforeRevision, required revision}) {
          committed(memory: memory, turnId: turnId, beforeRevision: beforeRevision, revision: revision);
          final accepted = worker!.acceptsControl(revision);
          maintenanceControlAccepted.add(accepted);
          expect(
            accepted,
            isTrue,
            reason: 'the real own commit advances this live claim before changed',
          );
        },
      ),
    );
  }
}

void main() {
  for (final end in ['tool_use', 'max_tokens', 'connection closed']) {
    test('a memory tool split over Messages data lines keeps its original terminal: $end', () async {
      final phone = _Phone();
      const source = 'envelope-source';
      const words = '车票收进了蓝信封。';
      phone.say(source, words);
      var posts = 0;
      final worker = phone.withHttp((request) async {
        posts++;
        if (posts > 1) return _reply('记好了。');
        final tool = _tool('remember', jsonEncode({'source': source, 'text': words}));
        final stream = StringBuffer();
        for (final line in const LineSplitter().convert(tool.body)) {
          if (!line.startsWith('data: ')) continue;
          final event = jsonDecode(line.substring(6)) as Map<String, Object?>;
          if (event['type'] == 'message_delta' && end == 'max_tokens') {
            (event['delta'] as Map)['stop_reason'] = end;
          }
          if (event['type'] == 'message_stop' && end == 'connection closed') continue;
          for (final data in const JsonEncoder.withIndent(' ').convert(event).split('\n')) {
            stream.writeln('data: $data');
          }
          stream.writeln();
        }
        return http.Response.bytes(utf8.encode(stream.toString()), 200, headers: {'content-type': 'text/event-stream'});
      });
      await worker.extract(forceTail: true, offsetMinutes: 480);
      final complete = end == 'tool_use';
      expect(posts, complete ? 2 : 1);
      expect(phone.store.cards().map((card) => card['text']), complete ? [words] : isEmpty);
      final requests = phone.store.requests();
      expect(requests, hasLength(posts));
      final expectedTerminal = end == 'max_tokens' ? 'max_tokens' : (complete ? 'complete' : 'incomplete');
      expect(requests.map((row) => row['terminal']), everyElement(expectedTerminal));
      for (final row in requests) {
        expect(row['input_uncached'], 20);
        expect(row['output_tokens'], 12);
      }
    });
  }

  // Retained legacy Store API: use the actual app input estimator.
  test('legacy replacement retires an edited pending original outside its complete batch', () async {
    final directory = await Directory.systemTemp.createTemp('companion-legacy-replaced-source-');
    const now = 1800000000000;
    var nextId = 0;
    String createId() => '00000000-0000-4000-8000-${(++nextId).toString().padLeft(12, '0')}';
    CompanionMemoryStore open() => CompanionMemoryStore(
      sqlite3.open('${directory.path}/memory.sqlite'),
      nowMilliseconds: () => now,
      createId: createId,
    );
    var store = open();
    addTearDown(() async {
      store.close();
      await directory.delete(recursive: true);
    });

    MemoryRow say(String id, String text) => store.submitMessage(
      id: id,
      sessionId: 'light:legacy-replacement',
      text: text,
      saidAtUtc: now,
      offsetMinutes: 0,
    );
    MemoryRow message(String id) => store.messages().singleWhere((row) => row['id'] == id);
    MemoryRow card(String id) => store.cards(includeInactive: true).singleWhere((row) => row['id'] == id);
    String begin(MemoryRow source, [Iterable<MemoryRow> shown = const []]) =>
        store.beginAgentTurn(
              messageId: source['id']! as String,
              expectedSourceRev: source['source_rev']! as int,
              shownCardRevisions: {for (final row in shown) row['id']! as String: row['row_rev']! as int},
            )['id']!
            as String;
    CompanionAgentMemoryResult call(String turn, String id, String tool, MemoryRow input) =>
        store.applyAgentMemoryTool(turnId: turn, callId: id, toolName: tool, input: input);
    void commit(MemoryBatch batch, List<MemoryRow> operations) {
      final proposal = parseExtractionProposal(
        jsonEncode({
          'schema_version': 2,
          'batch_id': batch.id,
          'covered_message_ids': [for (final source in batch.sources) source['id']],
          'completion': 'complete',
          'operations': operations,
        }),
        batch,
      );
      expect(store.commitExtraction(batch, proposal), isTrue);
    }

    const oldFact = '我喝咖啡不加糖。';
    const newFact = '我现在喝咖啡加一块糖。';
    const independentFact = '我开始学长笛。';
    final padding = List.filled(300, 'I am reading and keeping ordinary notes. ').join();

    // One completed independent proof keeps the merged card current while the
    // other source is edited. Complete C through the real legacy claim/parser.
    final c = say('legacy-c', oldFact);
    final cTurn = begin(c);
    final p = call(cTurn, 'remember-c', 'remember', {
      'text': oldFact,
      'keywords': ['咖啡'],
    });
    expect(p.applied, isTrue);
    final pId = p.targetId!;
    store.closeAgentTurn(cTurn);
    final cBatch = store.nextBatch(forceTail: true, estimateTokens: estimateCompanionMemoryTokens)!;
    expect(cBatch.sources.map((row) => row['id']), [c['id']]);
    commit(cBatch, const []);
    expect(message(c['id']! as String)['extraction_state'], 'done');

    // This real chat turn creates X and merges P into it: two distinct changed
    // card IDs, within the existing limit of three. The proofs are OR groups.
    final a = say('legacy-a', '$oldFact\n$padding');
    final aTurn = begin(a, [card(pId)]);
    final saved = call(aTurn, 'remember-a', 'remember', {
      'text': oldFact,
      'keywords': ['咖啡'],
    });
    expect(saved.applied, isTrue);
    final xId = saved.targetId!;
    final merged = call(aTurn, 'merge-independent-proof', 'merge', {
      'card': xId,
      'from': [pId],
    });
    expect(merged.applied, isTrue);
    expect(merged.changedCardIds.toSet(), {xId, pId});
    store.closeAgentTurn(aTurn);
    final joinedProof = (card(xId)['evidence']! as List).cast<MemoryRow>();
    expect(joinedProof, hasLength(2));
    expect(joinedProof.map((proof) => proof['message_id']), unorderedEquals([a['id'], c['id']]));
    expect(joinedProof.map((proof) => proof['support_group']).toSet(), hasLength(2));
    expect(message(a['id']! as String)['extraction_state'], 'pending');

    final b = say('legacy-b', '$newFact\n$padding');
    final edited = store.editMessage(
      id: a['id']! as String,
      expectedSourceRev: a['source_rev']! as int,
      text: '${a['text']} ',
    );
    final z = say('legacy-z', independentFact);
    final before = card(xId);
    expect(edited['source_rev'], (a['source_rev']! as int) + 1);
    expect(edited['first_seq'], a['first_seq']);
    expect(edited['event_seq']! as int, greaterThan(b['event_seq']! as int));
    expect(normalizeMemoryText(edited['text']! as String), normalizeMemoryText(a['text']! as String));
    expect(message(a['id']! as String)['extraction_state'], 'pending');
    expect(message(z['id']! as String)['extraction_state'], 'pending');
    expect(before['eligible'], isTrue);
    expect(before['status'], 'current');
    expect(b['first_seq']! as int, greaterThan(before['current_basis_seq']! as int));
    // Equivalent-edit implementations may retain A's current proof or keep
    // only C. Do not freeze that internal choice into this legacy regression.

    final batch = store.nextBatch(forceTail: true, estimateTokens: estimateCompanionMemoryTokens)!;
    expect(batch.sources.map((row) => row['id']), [b['id']]);
    final supplied = batch.existing.singleWhere((row) => row['id'] == xId);
    expect(supplied['row_rev'], before['row_rev']);
    expect(store.isBatchCurrent(batch), isTrue);

    // Measure the same complete payload used by nextBatch with the actual app
    // estimator. These candidate objects are only for packing measurements;
    // every commit below uses a batch returned by the real Store.
    int inputSize(List<MemoryRow> sources, List<MemoryRow> existing) => estimateCompanionMemoryTokens(
      '$companionMemoryExtractionPrompt\n${jsonEncode(extractionInput(
        MemoryBatch(
          id: batch.id,
          controlRevision: batch.controlRevision,
          sources: sources,
          existing: existing,
        ),
        processedAtUtc: now,
      ))}',
    );
    expect(inputSize([b], [supplied]), lessThanOrEqualTo(memoryBatchInputTokens));
    expect(inputSize([edited], const []), lessThanOrEqualTo(memoryBatchInputTokens));
    expect(inputSize([b, edited], const []), greaterThan(memoryBatchInputTokens));

    commit(batch, [
      {
        'op': 'replace',
        'target_id': xId,
        'expected_row_rev': supplied['row_rev'],
        'kind': 'fact',
        'text': newFact,
        'keywords': ['咖啡'],
        'evidence': [
          {'message_id': b['id'], 'quote': newFact},
        ],
      },
    ]);
    final replaced = card(xId);
    expect(replaced['text'], newFact);
    expect(replaced['current_basis_seq'], b['first_seq']);
    expect((replaced['evidence']! as List).cast<MemoryRow>().map((proof) => proof['message_id']), [b['id']]);

    // Target business RED on the frozen baseline: A is still pending after its
    // last old cleanup identity has been removed by the legacy replacement.
    expect(message(a['id']! as String)['extraction_state'], 'skipped');
    expect(message(a['id']! as String)['extraction_reason'], 'history_cutoff');
    expect(message(a['id']! as String)['source_rev'], edited['source_rev']);
    expect(message(a['id']! as String)['text'], edited['text']);
    expect(message(b['id']! as String)['extraction_state'], 'done');
    expect(message(b['id']! as String)['extraction_reason'], isNull);
    expect(message(c['id']! as String)['extraction_state'], 'done');
    expect(message(z['id']! as String)['extraction_state'], 'pending');

    store.deleteCard(id: xId, expectedRowRev: replaced['row_rev']! as int);
    expect(store.cards(), isEmpty);
    expect(message(b['id']! as String)['extraction_state'], 'done');
    expect(message(b['id']! as String)['extraction_reason'], isNull);
    expect(message(z['id']! as String)['extraction_state'], 'pending');
    store.close();
    store = open();

    expect(message(a['id']! as String)['extraction_state'], 'skipped');
    expect(message(a['id']! as String)['extraction_reason'], 'history_cutoff');
    expect(message(a['id']! as String)['text'], edited['text']);
    expect(message(b['id']! as String)['extraction_state'], 'done');
    expect(message(z['id']! as String)['extraction_state'], 'pending');
    final following = store.nextBatch(forceTail: true, estimateTokens: estimateCompanionMemoryTokens)!;
    expect(following.sources.map((row) => row['id']), [z['id']]);
    commit(following, [
      {
        'op': 'create',
        'kind': 'fact',
        'text': independentFact,
        'keywords': ['长笛'],
        'evidence': [
          {'message_id': z['id'], 'quote': independentFact},
        ],
      },
    ]);
    expect(store.cards().map((row) => row['text']), [independentFact]);
    expect(message(z['id']! as String)['extraction_state'], 'done');
    expect(message(a['id']! as String)['extraction_state'], 'skipped');
    expect(message(b['id']! as String)['extraction_state'], 'done');
    expect(store.nextBatch(forceTail: true, estimateTokens: estimateCompanionMemoryTokens), isNull);
  });

  for (final kind in ['extract', 'organize']) {
    test('the $kind opportunity recovers a shown line without a new chat message or room restart', () async {
      final day = DateTime.utc(2026, 10, 2, 12).millisecondsSinceEpoch;
      final root = Directory.systemTemp.createTempSync('shown-maintenance-');
      addTearDown(() => root.deleteSync(recursive: true));
      final path = '${root.path}/memory.sqlite';
      final db = sqlite3.open(path);
      final producer = CompanionMemoryStore(db, nowMilliseconds: () => day);
      final role = producer.ensureCompanionCharacter(sourceKey: 'local:open-maintenance')['id']! as String;
      final archive = producer.archive;
      const id = 'screen::still-visible', words = '航海图上那座白塔还亮着。';
      final line = (
        history: (id: archive['id']! as String, cutoff: archive['history_after_seq']! as int),
        id: id, sessionId: producer.lightSessionId, characterId: role, hostKey: null,
        words: words, saidAtUtc: day - Duration.millisecondsPerDay, offsetMinutes: 0,
        saw: '白塔', appLabel: '航海图',
      );
      final writer = sqlite3.open(path);
      db.execute('PRAGMA busy_timeout=0');
      writer.execute('BEGIN IMMEDIATE');
      try {
        expect(() => producer.saveShownScreenOriginal(line),
            throwsA(isA<SqliteException>().having((e) => e.resultCode, 'code', SqlError.SQLITE_BUSY)));
        expect(producer.deferShownScreenOriginal(line), isTrue);
      } finally {
        writer.close();
        producer.close();
      }
      final guard = sqlite3.open('$path.screen-usage.sqlite');
      guard.execute('BEGIN EXCLUSIVE');
      final phone = _Phone(sqlite3.open(path), day);
      final room = Object();
      final requests = <Map<String, Object?>>[];
      final route = CompanionLightMemoryTransport(mind: const CompanionMind.deepseek(apiKey: 'test'), client: () => MockClient((request) async {
        requests.add(_input(request));
        return _reply('Nothing further to save.');
      }));
      phone.memory.enter(room, transport: () => route, estimateTokens: estimateCompanionMemoryTokens, characterId: role);
      Future<CompanionMemoryWork> poll() => kind == 'extract'
          ? phone.memory.extract(room, forceTail: true, offsetMinutes: 0)
          : phone.memory.consolidate(room, offsetMinutes: 0);
      try {
        expect(phone.store.messages(), isEmpty);
        expect(await poll(), CompanionMemoryWork.idle);
        expect(requests, isEmpty);
      } finally {
        guard.close();
      }
      await poll();
      await poll(); // Organizing serves one role per opportunity.
      // Daily organizing has a shared diary lane and the speaker's private lane.
      // Extraction uses the speaker's lane alone. Neither may receive a duplicate.
      expect(requests.map((request) => request['character_id']), [if (kind == 'organize') null, role]);
      for (final request in requests) {
        final original = (request['sources']! as List).cast<Map>().single;
        expect(original['id'], id);
        expect(original['character_id'], role);
        expect(original['source_rev'], 1);
        expect(original['source_kind'], 'screen_utterance');
        expect(original['text'], words);
      }
      expect(phone.store.messages().map((row) => row['id']), [id]);
    });
  }

  test('a role offered yesterday’s screen line after HTTP 429 keeps the receipt and can try on the next day', () async {
    final phone = _Phone();
    phone.now = DateTime.utc(2026, 10, 1, 12).millisecondsSinceEpoch;
    final role = phone.store.ensureCompanionCharacter(sourceKey: 'local:limited')['id']! as String;
    phone.store.setScreenMemoryEnabled(true);
    final source = phone.store.submitMessage(
      id: 'screen:host:limited', sessionId: 'light:screen', role: 'assistant',
      text: '阅读页上有一本纸质书。', saidAtUtc: phone.now, offsetMinutes: 0, characterId: role,
    );
    phone.now += Duration.millisecondsPerDay;
    final requests = <http.Request>[];
    final worker = phone.withHttp((request) async {
      requests.add(request);
      return requests.length == 2 ? http.Response('rate limit', 429) : _reply('Nothing further to save.');
    });
    expect(await worker.consolidate(offsetMinutes: 0), CompanionMemoryWork.committed);
    expect(await worker.consolidate(offsetMinutes: 0), CompanionMemoryWork.waiting);
    expect(await worker.consolidate(offsetMinutes: 0), CompanionMemoryWork.idle);
    expect(requests, hasLength(2));
    final limited = phone.store.requests().singleWhere((r) => r['terminal'] == 'http_error');
    expect(limited['sent_at_ms'], phone.now);
    expect((limited['raw_usage'] as Map)['http_status'], 429);
    phone.now += Duration.millisecondsPerDay;
    expect(await worker.consolidate(offsetMinutes: 0), CompanionMemoryWork.committed);
    expect(requests, hasLength(3));
    for (final request in requests.skip(1)) {
      final context = _input(request);
      expect(context['character_id'], role);
      expect((context['sources'] as List).single, containsPair('id', source['id']));
    }
    expect(phone.store.requests().singleWhere((r) => r['id'] == limited['id']), limited);
    expect(await worker.consolidate(offsetMinutes: 0), CompanionMemoryWork.idle);
  });

  for (final (name, kind, prior, retry) in [
    ('early rate limit', 'rate_limit_error', null, true),
    ('busy after a heartbeat', 'overloaded_error', {'type': 'ping'}, true),
    ('rate limit after starting', 'rate_limit_error', {'type': 'message_start', 'message': {}}, false),
    ('rate limit after text', 'rate_limit_error',
        {'type': 'content_block_delta', 'index': 0, 'delta': {'type': 'text_delta', 'text': '已看过'}}, false),
    ('rate limit after unrecognized data', 'rate_limit_error', 'unknown', false),
    ('provider error', 'api_error', null, false),
  ]) {
    test('organizing a screen line after an in-stream $name keeps its receipt', () async {
      final phone = _Phone();
      phone.now = DateTime.utc(2026, 10, 1, 12).millisecondsSinceEpoch;
      final role = phone.store.ensureCompanionCharacter(sourceKey: 'local:limited')['id']! as String;
      phone.store.setScreenMemoryEnabled(true);
      final source = phone.store.submitMessage(
        id: 'screen:host:limited', sessionId: 'light:screen', role: 'assistant',
        text: '阅读页上有一本纸质书。', saidAtUtc: phone.now, offsetMinutes: 0, characterId: role,
      );
      phone.now += Duration.millisecondsPerDay;
      final requests = <http.Request>[];
      final worker = phone.withHttp((request) async {
        requests.add(request);
        if (requests.length != 2) return _reply('Nothing further to save.');
        final frames = [
          ?prior,
          {'type': 'error', 'error': {'type': kind}},
        ];
        return http.Response(frames.map((frame) => 'data: ${jsonEncode(frame)}\n\n').join(), 200,
            headers: {'content-type': 'text/event-stream; charset=utf-8'});
      });
      expect(await worker.consolidate(offsetMinutes: 0), CompanionMemoryWork.committed);
      expect(await worker.consolidate(offsetMinutes: 0), CompanionMemoryWork.waiting);
      expect(await worker.consolidate(offsetMinutes: 0), CompanionMemoryWork.idle);
      expect(requests, hasLength(2));
      final receipt = phone.store.requests().singleWhere((row) => row['terminal'] == 'provider_error');
      expect(receipt['sent_at_ms'], phone.now);
      expect((receipt['raw_usage'] as Map)['http_status'], 200);
      phone.now += Duration.millisecondsPerDay;
      expect(await worker.consolidate(offsetMinutes: 0), retry ? CompanionMemoryWork.committed : CompanionMemoryWork.idle);
      expect(requests, hasLength(retry ? 3 : 2));
      for (final request in requests.skip(1)) {
        final input = _input(request);
        expect(input['character_id'], role);
        expect((input['sources'] as List).single, containsPair('id', source['id']));
      }
      expect(phone.store.requests().singleWhere((row) => row['id'] == receipt['id']), receipt);
    });
  }

  test('screen maintenance sends actual assistant provenance and saves a shared moment without confirmation', () async {
    final phone = _Phone();
    final role = phone.store.ensureCompanionCharacter(sourceKey: 'local:screen-whale')['id']! as String;
    const line = '今晚我们一起看 DSH Go 的 star 又涨了。';
    phone.store.submitMessage(
      id: 'screen:host:shown',
      sessionId: 'light:screen',
      role: 'assistant',
      text: line,
      saidAtUtc: phone.now,
      offsetMinutes: 480,
      characterId: role,
    );
    var calls = 0;
    final prompts = <String>[];
    final worker = phone.withHttp((request) async {
      final body = jsonDecode(request.body) as Map;
      prompts.add((body['system']! as String).replaceAll(RegExp(r'\s+'), ' '));
      final context = _input(request);
      final source = (context['sources'] as List).single as Map;
      expect(source['id'], 'screen:host:shown');
      expect(source['role'], 'assistant');
      expect(source['source_kind'], 'screen_utterance');
      expect(source['session_id'], 'light:screen');
      expect(source['said_at_utc'], phone.now);
      expect(source['text'], line);
      final system = (body['system']! as String).replaceAll(RegExp(r'\s+'), ' ').toLowerCase();
      expect(system, contains('background only'));
      expect(system, contains('a brief acknowledgement does not confirm third-party facts'));
      if (++calls == 1) {
        return _tool('remember', jsonEncode({
          'collection': 'our_story',
          'source': 'screen:host:shown',
          'kind': 'episode',
          'text': '今晚一起看 DSH Go 的 star 上涨。',
        }));
      }
      return _reply('已经记下这段一起看屏的经历。');
    });
    expect(await worker.extract(forceTail: true, offsetMinutes: 480), CompanionMemoryWork.committed);
    expect(prompts, everyElement(allOf(
      contains('Actively preserve worthwhile facts, preferences, experiences, plans and feelings'),
      contains('Do not wait for an explicit request to remember.'),
      contains('Prefer keeping a useful detail over losing it.'),
      contains('merge duplicates and update changed information'),
    )));
    expect(phone.maintenanceControlAccepted, [true]);
    expect(calls, 2);
    final card = phone.store.cards().single;
    expect(card['collection'], 'our_story');
    expect(card['character_id'], role);
    expect(card['text'], '今晚一起看 DSH Go 的 star 上涨。');
    expect(card['status'], 'current');
    expect(phone.store.messages().single['extraction_state'], 'done');
    expect(phone.store.pendingRawErase(characterId: role), isNull);
  });

  test('screen conversation sends six complete rounds and saves their shared story through the real tool', () async {
    final phone = _Phone();
    final role = phone.store.ensureCompanionCharacter(sourceKey: 'local:screen-conversation')['id']! as String;
    const exchanges = [
      (user: '你刚才也盯着灯塔看，别只笑我。', assistant: '被发现了，我是在等那束回头的光。'),
      (user: '我第一次去海边也等过，结果先困了。', assistant: '那次最后看到日出了吗？'),
      (user: '没有，和朋友蹲在堤边吃了一包饼干。', assistant: '饼干倒成了你们的日出纪念品。'),
      (user: '现在这个片尾让我想起那包咸饼干。', assistant: '今晚有灯塔，也有跨时空的饼干味。'),
      (user: '以后我们就叫它饼干灯塔吧。', assistant: '好，下次出现它，我就用这个暗号。'),
      (user: '说定了，下集接着一起看。', assistant: '饼干灯塔，下一集见。'),
    ];
    final originals = <MemoryRow>[];
    void say(String id, String text, String speaker) {
      originals.add(phone.store.submitMessage(
        id: id,
        sessionId: 'light:screen',
        role: speaker,
        text: text,
        saidAtUtc: phone.now,
        offsetMinutes: 480,
        characterId: role,
      ));
      phone.now += const Duration(minutes: 6).inMilliseconds;
    }
    say('screen:host:part:lighthouse', '灯塔都熄灯了，你还在替片尾加班。', 'assistant');
    for (var i = 0; i < exchanges.length; i++) {
      final user = companionUserMessageId('host:part', 'round-$i');
      say(user, exchanges[i].user, 'user');
      say('reply:$user:model-$i', exchanges[i].assistant, 'assistant');
      if (i == 2) {
        // These first rounds really finished before the remaining originals
        // arrived. No artificial presentations make their replies selectable.
        final parent = phone.store.nextAgentMaintenance(
          kind: 'extract', offsetMinutes: 480, estimateTokens: estimateCompanionMemoryTokens, forceTail: true,
        )!;
        final turn = phone.store.beginAgentMaintenance(
          kind: 'extract', claimId: parent['id']! as String, characterId: role,
        );
        phone.store.finishAgentMaintenance(turnId: turn['id']! as String, complete: true);
      }
    }
    const story = '一起看片尾的灯塔，她笑他替片尾加班，他反吐槽她也在看；聊起海边等日出和咸饼干，约好把灯塔叫饼干灯塔，下集接着看。';
    final posts = <http.Request>[];
    final worker = phone.withHttp((request) async {
      posts.add(request);
      return posts.length == 1
          ? _tool('remember', jsonEncode({
              'sources': originals.map((row) => row['id']).toList(),
              'collection': 'our_story',
              'kind': 'episode',
              'text': story,
            }))
          : _reply('记住了今晚一起看的灯塔和后来聊起的饼干暗号。');
    });
    expect(await worker.extract(forceTail: true, offsetMinutes: 480), CompanionMemoryWork.committed);
    expect(posts, hasLength(2));
    for (final post in posts) {
      final body = jsonDecode(post.body) as Map;
      final context = _input(post);
      final sources = (context['sources'] as List).cast<Map>();
      expect(context['source_coverage'], 'selected_original_messages');
      expect(sources.map((row) => row['id']), originals.map((row) => row['id']));
      expect(context['presentations'], isEmpty);
      for (var i = 0; i < originals.length; i++) {
        for (final field in ['text', 'role', 'said_at_utc', 'source_rev', 'session_id', 'character_id']) {
          expect(sources[i][field], originals[i][field], reason: '${originals[i]['id']}: $field');
        }
        expect(sources[i]['source_kind'], i == 0 ? 'screen_utterance' : isNull);
      }
      final prompt = (body['system'] as String).replaceAll(RegExp(r'\s+'), ' ').toLowerCase();
      expect(prompt, contains('shared screen conversation'));
      expect(prompt, contains('later exchanges'));
      expect(prompt, contains('changes the subject'));
      expect(prompt, contains('more involved'));
      expect(prompt, contains('may skip an unanswered screen comment'));
      expect(prompt, contains('a brief acknowledgement does not confirm third-party facts'));
    }
    final card = phone.store.cards().single;
    expect(card['collection'], 'our_story');
    expect(card['character_id'], role);
    expect(card['text'], story);
    final evidence = (card['evidence'] as List).cast<Map>();
    expect(evidence.map((row) => row['message_id']), unorderedEquals(originals.map((row) => row['id'])));
    for (final original in originals) {
      final proof = evidence.singleWhere((row) => row['message_id'] == original['id']);
      expect(proof['quote'], original['text']);
      expect(proof['source_rev'], original['source_rev']);
    }
    expect(phone.maintenanceControlAccepted, [true]);
    expect(phone.store.requests().map((row) => row['state']), everyElement('finished'));
    expect(phone.store.messages().where((row) => row['role'] == 'user').map((row) => row['extraction_state']),
        everyElement('done'));
  });

  test('an unanswered screen comment can finish with no card and no extra opportunity', () async {
    final phone = _Phone();
    final role = phone.store.ensureCompanionCharacter(sourceKey: 'local:screen-unanswered')['id']! as String;
    phone.store.submitMessage(
      id: 'screen:host:unanswered', sessionId: 'light:screen', role: 'assistant',
      text: '这片尾的灯塔也想早点下班。', saidAtUtc: phone.now, offsetMinutes: 480, characterId: role,
    );
    final posts = <http.Request>[];
    final worker = phone.withHttp((request) async {
      posts.add(request);
      return _reply('没有需要保存的新记忆。');
    });
    expect(await worker.extract(forceTail: true, offsetMinutes: 480), CompanionMemoryWork.committed);
    expect(posts, hasLength(1));
    final context = _input(posts.single);
    expect((context['sources'] as List).map((row) => (row as Map)['id']), ['screen:host:unanswered']);
    final prompt = ((jsonDecode(posts.single.body) as Map)['system'] as String)
        .replaceAll(RegExp(r'\s+'), ' ').toLowerCase();
    expect(prompt, contains('may skip an unanswered screen comment'));
    expect(phone.store.cards(), isEmpty);
    expect(phone.store.messages().single['extraction_state'], 'done');
    expect(await worker.extract(forceTail: true, offsetMinutes: 480), CompanionMemoryWork.idle);
    expect(posts, hasLength(1));
  });

  const forgottenScreenDetail = '灯塔又亮了';
  for (final fixture in [
    (card: forgottenScreenDetail, name: 'observation detail', saw: forgottenScreenDetail, app: '星河视频', edit: false,
      expectedSaw: null, expectedApp: '星河视频'),
    (card: '$forgottenScreenDetail。', name: 'observation detail with another ending', saw: '$forgottenScreenDetail！', app: '星河视频', edit: false,
      expectedSaw: null, expectedApp: '星河视频'),
    (card: forgottenScreenDetail, name: 'application label', saw: '长笛演奏', app: forgottenScreenDetail, edit: false,
      expectedSaw: '长笛演奏', expectedApp: null),
    (card: forgottenScreenDetail, name: 'observation detail after an unrelated speech edit', saw: forgottenScreenDetail,
      app: '星河视频', edit: true, expectedSaw: null, expectedApp: '星河视频'),
    (card: forgottenScreenDetail, name: 'independent observation', saw: '长笛演奏', app: '星河视频', edit: false,
      expectedSaw: '长笛演奏', expectedApp: '星河视频'),
  ]) {
    test('maintenance keeps forgotten screen metadata out and independent details intact: ${fixture.name}', () async {
      final phone = _Phone();
      final role = phone.store.ensureCompanionCharacter(sourceKey: 'local:screen-detail-forget')['id']! as String;
      final original = phone.store.submitMessage(
        id: 'user:host:original-detail', sessionId: 'light:screen', text: '$forgottenScreenDetail。',
        saidAtUtc: phone.now, offsetMinutes: 480, characterId: role,
      );
      final turn = phone.store.beginAgentTurn(
        messageId: original['id']! as String, expectedSourceRev: 1, shownCardRevisions: const {},
      );
      final remembered = phone.store.applyAgentMemoryTool(
        turnId: turn['id']! as String, callId: 'remember-original', toolName: 'remember',
        input: {'collection': 'our_story', 'kind': 'episode', 'text': fixture.card},
      );
      expect(remembered.applied, isTrue, reason: remembered.code);
      phone.store.closeAgentTurn(turn['id']! as String);
      final card = phone.store.cards().single;

      phone.now += 1000;
      const spoken = '这个画面真熟悉。';
      final screen = phone.store.submitMessage(
        id: 'screen:host:unlinked-detail', sessionId: 'light:screen', role: 'assistant', text: spoken,
        saidAtUtc: phone.now, offsetMinutes: 480, characterId: role,
        screenSaw: fixture.saw, screenAppLabel: fixture.app,
      );
      // This later line was never evidence for the old card. Its spoken words
      // contain none of the forgotten detail; only the observation may repeat it.
      phone.store.deleteCard(id: card['id']! as String, expectedRowRev: card['row_rev']! as int);
      expect(phone.store.cards(), isEmpty);
      expect(phone.store.messages().singleWhere((row) => row['id'] == original['id'])['extraction_state'], 'skipped');
      expect(phone.store.messages().singleWhere((row) => row['id'] == screen['id'])['extraction_state'], 'pending');
      expect(phone.store.archive['history_after_seq'], greaterThanOrEqualTo(screen['first_seq']! as int));

      const editedSpoken = '这个画面我仍然记得很清楚。';
      if (fixture.edit) {
        phone.now += 1000;
        phone.store.editMessage(id: screen['id']! as String, expectedSourceRev: 1, text: editedSpoken);
      }
      final posts = <http.Request>[];
      final worker = phone.withHttp((request) async {
        posts.add(request);
        return _reply('没有需要新增的回忆。');
      });
      expect(await worker.extract(forceTail: true, offsetMinutes: 480), CompanionMemoryWork.committed);
      expect(posts, hasLength(1));
      final context = _input(posts.single);
      final sources = (context['sources'] as List).cast<Map>();
      expect(sources, hasLength(1));
      final source = sources.single;
      expect(source['id'], screen['id']);
      expect(source['source_kind'], 'screen_utterance');
      expect(source['text'], fixture.edit ? editedSpoken : spoken);
      expect(source['source_rev'], fixture.edit ? 2 : 1);
      // Inspect the actual first HTTP input outside the provider callback.
      // Keeping the speech while leaking the same fact through saw/app_label
      // is not forgetting; dropping the whole independent source is not a fix.
      expect(jsonEncode(context), isNot(contains(forgottenScreenDetail)));
      expect(source['saw'], fixture.expectedSaw);
      expect(source['app_label'], fixture.expectedApp);

      final saved = phone.store.messages().singleWhere((row) => row['id'] == screen['id']);
      expect(saved['extraction_state'], 'done');
      expect(saved['text'], fixture.edit ? editedSpoken : spoken);
      expect(saved['source_rev'], fixture.edit ? 2 : 1);
      expect(saved['first_seq'], screen['first_seq']);
      expect(saved['said_at_utc'], screen['said_at_utc']);
      expect(saved['screen_saw'], fixture.saw, reason: 'model forgetting does not rewrite the local observation');
      expect(saved['screen_app_label'], fixture.app);
      expect(phone.store.cards(), isEmpty);
      expect(phone.store.requests().single['state'], 'finished');
    });
  }

  test('a private screen fact stays forgotten in its old source while another role and a new observation keep it', () async {
    final phone = _Phone();
    final store = phone.store;
    final first = store.ensureCompanionCharacter(sourceKey: 'local:screen-first')['id']! as String;
    final other = store.ensureCompanionCharacter(sourceKey: 'local:screen-other')['id']! as String;
    final original = store.submitMessage(id: 'user:host:original', sessionId: 'light:screen',
        text: forgottenScreenDetail, saidAtUtc: phone.now, offsetMinutes: 480, characterId: first);
    final turn = store.beginAgentTurn(messageId: original['id']! as String, expectedSourceRev: 1,
        shownCardRevisions: const {});
    final result = store.applyAgentMemoryTool(turnId: turn['id']! as String, callId: 'save-fact',
        toolName: 'remember', input: {'collection': 'our_story', 'kind': 'episode', 'text': forgottenScreenDetail});
    expect(result.applied, isTrue);
    store.closeAgentTurn(turn['id']! as String);
    void observe(String id, String role, String spoken) {
      store.submitMessage(id: id, sessionId: 'light:screen', role: 'assistant', text: spoken,
          saidAtUtc: ++phone.now, offsetMinutes: 480, characterId: role,
          screenSaw: '新的一首歌', screenAppLabel: forgottenScreenDetail);
    }
    const oldId = 'screen:host:before', otherId = 'screen:host:other', newId = 'screen:host:after';
    observe(oldId, first, '$forgottenScreenDetail。新的一首歌。');
    observe(otherId, other, '她也听到歌了。');
    final card = store.cards().single;
    store.deleteCard(id: card['id']! as String, expectedRowRev: card['row_rev']! as int);
    observe(newId, first, '她后来又听到歌。');

    final posts = <http.Request>[];
    final worker = phone.withHttp((request) async {
      posts.add(request);
      return _reply('没有需要新增的回忆。');
    });
    for (var i = 0; i < 2; i++) {
      expect(await worker.extract(forceTail: true, offsetMinutes: 480), CompanionMemoryWork.committed);
    }
    final contexts = {for (final request in posts) _input(request)['character_id']: _input(request)};
    expect(contexts.keys, unorderedEquals([first, other]));
    Map<String, Map> byId(String role) => {
      for (final row in (contexts[role]!['sources']! as List).cast<Map>()) row['id']! as String: row,
    };
    final a = byId(first), b = byId(other);
    expect(a.keys, unorderedEquals([oldId, newId]));
    expect(b.keys, [otherId]);
    expect(a[oldId]!['text'], contains('新的一首歌'));
    expect(a[oldId]!['text'], isNot(contains(forgottenScreenDetail)));
    expect(a[oldId]!['app_label'], isNull);
    expect(a[oldId]!['saw'], '新的一首歌');
    expect(a[newId]!['app_label'], forgottenScreenDetail);
    expect(b[otherId]!['app_label'], forgottenScreenDetail);
    final stored = store.messages().where((row) => [oldId, newId, otherId].contains(row['id']));
    expect(stored, hasLength(3));
    expect(stored.map((row) => row['screen_app_label']), everyElement(forgottenScreenDetail));
  });

  test('screen opt-out sends no episode background while an ordinary user fact still saves', () async {
    final phone = _Phone();
    final role = phone.store.ensureCompanionCharacter(sourceKey: 'local:screen-disabled')['id']! as String;
    void say(String id, String text, String speaker) => phone.store.submitMessage(
      id: id, sessionId: 'light:screen', role: speaker, text: text,
      saidAtUtc: phone.now, offsetMinutes: 480, characterId: role,
    );
    say('screen:host:disabled', '这片尾的灯塔也想早点下班。', 'assistant');
    say('user:host:first', '你刚才也看得舍不得走。', 'user');
    say('reply:user:host:first:model', '对，我还想看它下一次亮起来。', 'assistant');
    final parent = phone.store.nextAgentMaintenance(
      kind: 'extract', offsetMinutes: 480, estimateTokens: estimateCompanionMemoryTokens, forceTail: true,
    )!;
    final turn = phone.store.beginAgentMaintenance(
      kind: 'extract', claimId: parent['id']! as String, characterId: role,
    );
    phone.store.finishAgentMaintenance(turnId: turn['id']! as String, complete: true);
    phone.store.setScreenMemoryEnabled(false);
    phone.now += 1000;
    say('user:host:ordinary', '我明天开始学笛子。', 'user');
    say('reply:user:host:ordinary:model', '那明天就是第一课了。', 'assistant');
    final posts = <http.Request>[];
    final worker = phone.withHttp((request) async {
      posts.add(request);
      return posts.length == 1
          ? _tool('remember', jsonEncode({'source': 'user:host:ordinary', 'text': '他明天开始学笛子。'}))
          : _reply('记住了。');
    });
    expect(await worker.extract(forceTail: true, offsetMinutes: 480), CompanionMemoryWork.committed);
    expect(posts, hasLength(2));
    for (final post in posts) {
      final sources = (_input(post)['sources'] as List).cast<Map>();
      expect(sources.map((row) => row['id']), ['user:host:ordinary']);
      expect(sources.single.containsKey('saw'), isFalse);
      expect(post.body, isNot(contains('这片尾的灯塔也想早点下班')));
      expect(post.body, isNot(contains('你刚才也看得舍不得走')));
    }
    expect(phone.store.cards().single['text'], '他明天开始学笛子。');
    expect(phone.store.cards().single['collection'], 'about_you');
  });

  test(
    'B03 actual followup POST carries original invitation support and persona with a separate usage receipt',
    () async {
      final phone = _Phone();
      final capture = phone.invite(waitForCompletion: true);
      const persona = '你叫鲸鱼娘，说话自然简短。';
      final posts = <http.Request>[];
      final sentReceipts = <MemoryRow>[];
      final worker = phone.withHttp((request) async {
        posts.add(request);
        sentReceipts.addAll(phone.store.requests());
        return _reply('{"action":"line","text":"那本册子校对完了，想聊聊吗？"}');
      });
      phone.store
        ..cardReads = 0
        ..messageReads = 0;
      expect(
        await worker.followup(capture, persona: persona, offsetMinutes: -240, isCurrent: () => true),
        '那本册子校对完了，想聊聊吗？',
      );
      expect(posts, hasLength(1));
      final body = jsonDecode(posts.single.body) as Map;
      expect(body['system'], companionMemoryFollowupPrompt);
      expect(body['max_tokens'], 128);
      expect(body.containsKey('tools'), isFalse);
      final messages = body['messages'] as List;
      expect(messages, hasLength(1));
      final input = jsonDecode((messages.single as Map)['content'] as String) as Map;
      expect(input['card'], {'text': '我在校对册子'});
      expect(input['persona'], persona);
      expect(input['invitation'], {
        'message_id': 'invitation',
        'source_rev': 1,
        'said_at_utc': DateTime.fromMillisecondsSinceEpoch(phone.now - 3600000, isUtc: true).toIso8601String(),
        'offset_minutes': 480,
        'quote': '册子校对的事，等我说结束再问我想不想聊。',
      });
      expect(input['support'], [
        {
          'message_id': 'completion',
          'source_rev': 1,
          'said_at_utc': DateTime.fromMillisecondsSinceEpoch(phone.now, isUtc: true).toIso8601String(),
          'offset_minutes': 480,
          'quote': '那本册子的校对结束了。',
        },
      ]);
      expect(input['offset_minutes'], -240, reason: 'the current offset does not reinterpret the original source');
      expect(sentReceipts, hasLength(1));
      expect(sentReceipts.single['category'], 'followup');
      expect(sentReceipts.single['batch_id'], 'followup:${capture['id']}:${capture['row_rev']}');
      expect(phone.store.cardReads, 0, reason: 'wording only needs the selected card');
      expect(phone.store.messageReads, 0, reason: 'wording only needs its invitation and support clocks');
      expect(phone.store.followups().single['state'], 'pending', reason: 'generation is not presentation');
      final receipt = phone.store.requests().single;
      expect(receipt['state'], 'finished');
      expect((receipt['raw_usage']! as Map)['final_usage'], _usage);
    },
  );

  test(
    'B03 extraction and wording share one actual request lane while a late cancelled answer is still charged',
    () async {
      final phone = _Phone();
      final capture = phone.invite();
      phone.say('next-message', '我还学了长笛。');
      final started = Completer<void>();
      final reply = Completer<http.Response>();
      var calls = 0;
      final worker = phone.withHttp((_) {
        calls++;
        started.complete();
        return reply.future;
      });
      final wording = worker.followup(capture, persona: '温柔简短', offsetMinutes: 480, isCurrent: () => true);
      await started.future;
      expect(await worker.extract(forceTail: true), CompanionMemoryWork.idle);
      expect(await worker.followup(capture, persona: '温柔简短', offsetMinutes: 480, isCurrent: () => true), isNull);
      expect(calls, 1);
      worker.cancel();
      reply.complete(_reply('{"action":"line","text":"那把琴修好了吗？"}'));
      expect(await wording, isNull);
      expect(phone.store.requests().single['sent_at_ms'], isNotNull);
      expect((phone.store.requests().single['raw_usage']! as Map)['final_usage'], _usage);
      expect(phone.store.followups().single['state'], 'pending');
      expect(
        phone.db.select("SELECT state FROM memory_events WHERE message_id='next-message'").single['state'],
        'pending',
      );
    },
  );

  test('B03 oversize whole input and an absent key never create a request or truncate evidence', () async {
    final phone = _Phone();
    final capture = phone.invite();
    final worker = phone.withHttp((_) async => throw StateError('no request expected'));
    expect(await worker.followup(capture, persona: '长人设' * 2000, offsetMinutes: 480, isCurrent: () => true), isNull);
    final noKey = phone.withHttp((_) async => throw StateError('no request expected'), key: '');
    expect(await noKey.followup(capture, persona: '简短', offsetMinutes: 480, isCurrent: () => true), isNull);
    expect(phone.store.requests(), isEmpty);
    expect(phone.store.followups().single['state'], 'pending');
  });

  test('followup stays pending when the full room has no model route', () async {
    final phone = _Phone();
    final capture = phone.invite();
    final worker = phone.worker = CompanionMemoryWorker(
      store: phone.store,
      transport: () => null,
      nowMilliseconds: () => phone.now,
      estimateTokens: (text) => text.runes.length,
    );
    expect(await worker.followup(capture, persona: '简短', offsetMinutes: 480, isCurrent: () => true), isNull);
    expect(phone.store.requests(), isEmpty);
    expect(phone.store.followups().single['state'], 'pending');
    expect(phone.store.isFollowupCurrent(capture, nowMs: phone.now), isTrue);
  });

  for (final invitation in [true, false]) {
    for (final (locked, changeModel, readOnly) in [
      (false, false, false), (true, false, false), (true, true, false), (false, false, true),
    ]) {
      final archiveMode = readOnly ? ' on a read-only archive' : '';
      final modelChange = changeModel ? ' after changing the Light model' : '';
      for (final retired in [true, false]) {
        test(
          'a wording request keeps its receipt after closing (invitation: $invitation, locked: $locked, retired: $retired)$modelChange$archiveMode',
          () async {
            final directory = Directory.systemTemp.createTempSync('companion-wording-');
            addTearDown(() => directory.deleteSync(recursive: true));
            final path = '${directory.path}/memory.sqlite';
            final phone = _Phone(sqlite3.open(path));
            phone.db.execute('PRAGMA busy_timeout=0');
            final selected = invitation ? phone.invite() : phone.sharedTopic();
            final started = Completer<void>();
            final answer = Completer<http.Response>();
            var posts = 0;
            late String wireModel;
            CompanionLightMemoryTransport route() => CompanionLightMemoryTransport(
              mind: CompanionMind.deepseek(apiKey: 'test', model: _lightModel),
              client: () => MockClient((request) {
                posts++;
                wireModel = (jsonDecode(request.body) as Map)['model'] as String;
                started.complete();
                return answer.future;
              }),
            );
            final room = Object();
            phone.memory.enter(room, transport: route, estimateTokens: estimateCompanionMemoryTokens);
            final wording = invitation
                ? phone.memory.followup(room, selected, persona: '自然', offsetMinutes: 480, isCurrent: () => true)
                : phone.memory.memoryInitiative(
                    room,
                    selected,
                    persona: '自然',
                    offsetMinutes: 480,
                    isCurrent: () => true,
                  );
            await started.future.timeout(const Duration(seconds: 5));
            final original = phone.store.requests().single;
            expect(original['sent_at_ms'], isNotNull);
            if (changeModel) _changeModelAfterDispatch(wireModel, original['model']);
            if (retired) {
              phone.store.deleteMessage(id: invitation ? 'invitation' : 'shared-topic-source', expectedSourceRev: 1);
            }
            final writer = sqlite3.open(path);
            String? proposed;
            SqliteException? failure;
            try {
              if (locked) writer.execute('BEGIN IMMEDIATE');
              if (readOnly) phone.db.execute('PRAGMA query_only=ON');
              answer.complete(_reply('{"action":"line","text":"那件事怎样了？"}'));
              try {
                proposed = await wording;
              } on SqliteException catch (error) {
                failure = error;
              }
              phone.dispose();
              await pumpEventQueue();
              expect(() => phone.db.select('SELECT 1'), throwsStateError);
            } finally {
              if (locked) writer.execute('ROLLBACK');
              writer.close();
            }

            final coldDb = sqlite3.open(path);
            final cold = CompanionMemoryStore(coldDb, nowMilliseconds: () => phone.now);
            try {
              final receipt = cold.requests().single;
              expect(
                [receipt['id'], receipt['category'], receipt['batch_id'], receipt['sent_at_ms']],
                [original['id'], 'followup', original['batch_id'], original['sent_at_ms']],
              );
              expect(
                [receipt['state'], receipt['terminal'], receipt['input_uncached'], receipt['output_tokens']],
                ['finished', 'complete', 20, 12],
              );
              expect((receipt['raw_usage']! as Map)['final_usage'], _usage);
              expect(posts, 1);
              // Under the lock the optional question is dropped; only its receipt survives.
              expect(failure?.resultCode, readOnly ? SqlError.SQLITE_READONLY : (locked ? SqlError.SQLITE_BUSY : null));
              expect(proposed, retired || locked || readOnly ? null : '那件事怎样了？');
              expect(cold.cards().isEmpty, retired);
              expect(cold.messages().isEmpty, retired);
              expect(coldDb.select('SELECT * FROM memory_initiative_spends'), isEmpty);
            } finally {
              cold.close();
            }
          },
        );
      }
    }
  }

  for (final kind in ['invitation', 'topic', 'extract', 'organize']) {
    for (final initialModel in [companionLightModels.first, companionLightModels.last]) {
      test('a worker sends its reserved model across a settings microtask ($kind, $initialModel)', () async {
        final previous = _lightModel;
        addTearDown(() => _lightModel = previous);
        _lightModel = initialModel;
        final replacement = companionLightModels.firstWhere((value) => value != initialModel);
        final directory = Directory.systemTemp.createTempSync('worker-reserved-model-');
        addTearDown(() => directory.deleteSync(recursive: true));
        final path = '${directory.path}/memory.sqlite';
        final phone = _Phone(sqlite3.open(path));
        phone.db.execute('PRAGMA busy_timeout=0');
        final capture = switch (kind) {
          'invitation' => phone.invite(),
          'topic' => phone.sharedTopic(),
          _ => null,
        };
        if (capture == null) phone.say('ticket', '车票在蓝色信封里。');
        if (kind == 'organize') phone.now += Duration.millisecondsPerDay;
        final arrived = Completer<String>(), answer = Completer<http.Response>();
        var posts = 0;
        CompanionLightMemoryTransport route() => CompanionLightMemoryTransport(mind: CompanionMind.deepseek(apiKey: 'test', model: _lightModel), client: () {
          final reserved = phone.store.requests().single;
          expect([reserved['model'], reserved['sent_at_ms']], [initialModel, null]);
          scheduleMicrotask(() => _lightModel = replacement);
          return MockClient((request) {
            posts++;
            arrived.complete((jsonDecode(request.body) as Map)['model'] as String);
            return answer.future;
          });
        });
        final room = Object();
        phone.memory.enter(room, transport: route, estimateTokens: estimateCompanionMemoryTokens);
        final running = switch (kind) {
          'invitation' => phone.memory.followup(room, capture!, persona: '自然', offsetMinutes: 480, isCurrent: () => true),
          'topic' => phone.memory.memoryInitiative(room, capture!, persona: '自然', offsetMinutes: 480, isCurrent: () => true),
          'extract' => phone.memory.extract(room, forceTail: true, offsetMinutes: 480),
          _ => phone.memory.consolidate(room, offsetMinutes: 480),
        };
        final wire = await arrived.future.timeout(const Duration(seconds: 5));
        final original = phone.store.requests().single;
        expect(original['sent_at_ms'], isNotNull);
        final sourceId = kind == 'invitation' ? 'invitation' : (kind == 'topic' ? 'shared-topic-source' : 'ticket');
        phone.store.deleteMessage(id: sourceId, expectedSourceRev: 1);
        final writer = sqlite3.open(path)..execute('BEGIN IMMEDIATE');
        try {
          answer.complete(capture != null ? _reply('{"action":"line","text":"还去海边吗？"}') :
              _tool('remember', jsonEncode({'text': '车票在蓝色信封里。', 'source': 'ticket'})));
          try {
            await running;
          } on SqliteException catch (error) {
            expect(error.resultCode, SqlError.SQLITE_BUSY);
          }
          phone.dispose();
          await pumpEventQueue();
          expect(() => phone.db.select('SELECT 1'), throwsStateError);
        } finally {
          writer.close();
        }
        final cold = CompanionMemoryStore(sqlite3.open(path), nowMilliseconds: () => phone.now);
        try {
          final row = cold.requests().single;
          expect([wire, original['model'], row['model']], [initialModel, initialModel, initialModel]);
          expect((row['raw_usage']! as Map)['model'], initialModel);
          expect([row['id'], row['sent_at_ms'], row['terminal'], row['input_uncached'], row['output_tokens']],
              [original['id'], original['sent_at_ms'], 'complete', 20, 12]);
          expect(_lightModel, replacement);
          expect(posts, 1);
          expect(cold.messages(), isEmpty);
        } finally {
          cold.close();
        }
      });
    }
  }

  for (final wording in [false, true]) {
    for (final placement in ['start', 'start and delta', 'delta']) {
      test('a Light ${wording ? 'memory suggestion' : 'persona line'} keeps text sent in $placement', () async {
        const line = '风吹开了青色信封。';
        final json = jsonEncode(wording ? {'action': 'line', 'text': line} : {'pat': [line]});
        final split = placement == 'start' ? json.length : (placement == 'delta' ? 0 : json.indexOf(line));
        final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
        addTearDown(() => server.close(force: true));
        var posts = 0;
        server.listen((request) async {
          await request.drain<void>();
          posts++;
          final frames = [
            {'type': 'message_start', 'message': {'usage': {'input_tokens': 28}}},
            {'type': 'content_block_start', 'index': 0, 'content_block': {'type': 'text', 'text': json.substring(0, split)}},
            if (split < json.length)
              {'type': 'content_block_delta', 'index': 0, 'delta': {'type': 'text_delta', 'text': json.substring(split)}},
            {'type': 'content_block_stop', 'index': 0},
            {'type': 'message_delta', 'delta': {'stop_reason': 'end_turn'}, 'usage': {'output_tokens': 6}},
            {'type': 'message_stop'},
          ];
          request.response.headers.contentType = ContentType('text', 'event-stream', charset: 'utf-8');
          for (final event in frames) {
            request.response.writeln('data: ${jsonEncode(event)}\n');
          }
          await request.response.close();
        });
        final uri = Uri.parse('http://127.0.0.1:${server.port}/v1/messages');
        Future<http.Response> forward(http.Request r) => http.post(uri, headers: r.headers, body: r.bodyBytes);
        if (wording) {
          final phone = _Phone();
          final capture = phone.sharedTopic();
          final worker = phone.withHttp(forward);
          final result = await worker.memoryInitiative(capture, persona: '自然简短', offsetMinutes: 480, isCurrent: () => true);
          final row = phone.store.requests().single;
          expect([row['terminal'], row['output_tokens']], ['complete', 6]);
          final raw = row['raw_usage'] as Map<String, Object?>;
          expect(raw['start_usage'], {'input_tokens': 28});
          expect(raw['final_usage'], {'output_tokens': 6});
          expect(result, line);
        } else {
          SharedPreferences.setMockInitialValues({});
          final client = MockClient(forward);
          addTearDown(client.close);
          final lines = await companionLinesWrite(client: client, mind: const CompanionMind.deepseek(apiKey: 'local'), character: 'reader',
              fingerprint: 'rain', persona: '自然简短', language: 'zh');
          expect(lines?['pat'], [line]);
          expect((await companionLinesCached('reader', 'rain'))?['pat'], [line]);
        }
        expect(posts, 1);
      });
    }
  }

  for (final silent in [false, true]) {
    test('shared memory wording sends current memory without a user invitation: silent=$silent', () async {
      final phone = _Phone();
      final captured = phone.sharedTopic();
      final worker = phone.withHttp((request) async {
        final body = jsonDecode(request.body) as Map;
        expect(body['system'], companionMemoryInitiativePrompt);
        expect(body['max_tokens'], 128);
        expect(body.containsKey('tools'), isFalse);
        final input = jsonDecode(((body['messages']! as List).single as Map)['content']! as String) as Map;
        expect((input['memory']! as Map)['text'], '一起看了海边灯塔那一集。');
        expect((input['memory']! as Map)['collection'], 'our_story');
        expect(input.containsKey('invitation'), isFalse);
        expect(input.containsKey('message_id'), isFalse);
        expect(input.containsKey('support'), isFalse);
        return _reply(silent ? '{"action":"silent","text":""}' : '{"action":"line","text":"那集的灯塔镜头还挺特别的。"}');
      });
      expect(await worker.memoryInitiative(captured, persona: '自然简短', offsetMinutes: 480, isCurrent: () => true),
        silent ? null : '那集的灯塔镜头还挺特别的。');
      expect(phone.store.followups(), isEmpty);
      expect(phone.db.select('SELECT * FROM memory_initiative_spends'), isEmpty, reason: 'wording is not presentation');
      final receipt = phone.store.requests().single;
      expect(receipt['category'], 'followup');
      expect(receipt['batch_id'], 'memory:${captured['key']}:${captured['card_rev']}');
      expect(receipt['state'], 'finished');
      expect((receipt['raw_usage']! as Map)['final_usage'], _usage);
    });
  }

  for (final change in ['correction', 'deletion', 'recipient']) {
    test('shared memory wording discards a late response after $change', () async {
      final phone = _Phone();
      final captured = phone.sharedTopic();
      final started = Completer<void>();
      final reply = Completer<http.Response>();
      var recipientCurrent = true;
      final worker = phone.withHttp((request) {
        started.complete();
        return reply.future;
      });
      final wording = worker.memoryInitiative(captured, persona: '自然简短', offsetMinutes: 480,
        isCurrent: () => recipientCurrent);
      await started.future;
      if (change == 'recipient') {
        recipientCurrent = false;
      } else {
        final card = phone.store.cards().single;
        if (change == 'deletion') {
          phone.store.deleteCard(id: card['id']! as String, expectedRowRev: card['row_rev']! as int);
        } else {
          phone.store.saveManual(CompanionMemory(id: card['id']! as String, text: '一起看的是港口那一集。', kind: 'episode', keywords: const []),
            expectedRowRev: card['row_rev']! as int, currentValueChange: true, realityKnown: true);
        }
      }
      reply.complete(_reply('{"action":"line","text":"昨天那集的灯塔后来怎么样了？"}'));
      expect(await wording, isNull);
      expect(phone.db.select('SELECT * FROM memory_initiative_spends'), isEmpty);
      expect(phone.store.requests().single['sent_at_ms'], isNotNull);
      expect((phone.store.requests().single['raw_usage']! as Map)['final_usage'], _usage);
    });
  }

  test('A2 safe exact local consolidation needs no credentials and an oversized model envelope leaves other cards untouched', () async {
    final exact = _Phone()..pair(exact: true);
    var calls = 0;
    Future<http.Response> unexpected(http.Request _) async {
      calls++;
      throw StateError('no request expected');
    }

    final noKey = exact.withHttp(unexpected, key: '');
    expect(await noKey.consolidate(), CompanionMemoryWork.committed);
    expect(exact.store.cards(), hasLength(1));
    expect(exact.store.requests(), isEmpty);
    expect(exact.db.select('SELECT * FROM memory_agent_maintenance_claims'), isEmpty);
    final phone = _Phone()..pair();
    final tooLarge = phone.withHttp(unexpected, estimate: (_) => memoryBatchInputTokens + 1);
    expect(await tooLarge.consolidate(), CompanionMemoryWork.idle);
    expect(phone.store.cards(), hasLength(2), reason: 'different wording is not a local exact merge');
    expect(phone.store.requests(), isEmpty);
    expect(phone.db.select('SELECT * FROM memory_agent_maintenance_claims'), isEmpty);
    expect(calls, 0);
  });

  test('ADD46 character extraction completes two remembered originals with a fully metered continuation', () async {
    final phone = _Phone();
    final role = phone.store.ensureCompanionCharacter(sourceKey: 'local:maintenance-continuation')['id']! as String;
    // The actual owner Page fixture 2 originals and remember arguments. This
    // focused Worker entry does not replace that Page/SQLite reopening case.
    const words = ['我改学长笛了', '老师约在周六'];
    final originals = <MemoryRow>[
      for (var i = 0; i < words.length; i++)
        phone.store.submitMessage(
          id: 'continuation-source-${i + 1}',
          sessionId: 'light',
          text: words[i],
          saidAtUtc: phone.now,
          offsetMinutes: 480,
          characterId: role,
        ),
    ];
    final captured = <({String body, MemoryRow receipt})>[];
    final worker = phone.withHttp((request) async {
      captured.add((
        body: request.body,
        receipt: Map<String, Object?>.from(phone.store.requests().singleWhere((row) => row['state'] == 'sent')),
      ));
      if (captured.length != 1) return _reply('Done.');
      final body = jsonDecode(request.body) as Map;
      final input = jsonDecode(((body['messages'] as List).first as Map)['content'] as String) as Map;
      final sources = (input['sources'] as List).cast<Map>().where((row) => row['role'] == 'user').toList()
        ..sort((a, b) => (a['first_seq']! as int).compareTo(b['first_seq']! as int));
      return http.Response(
        [
          {
            'type': 'message_start',
            'message': {
              'usage': {'input_tokens': 900},
            },
          },
          for (var i = 0; i < sources.length; i++) ...[
            {
              'type': 'content_block_start',
              'index': i,
              'content_block': {
                'type': 'tool_use',
                'id': 'fixture2-${i + 1}',
                'name': 'remember',
                'input': <String, Object?>{},
              },
            },
            {
              'type': 'content_block_delta',
              'index': i,
              'delta': {
                'type': 'input_json_delta',
                'partial_json': jsonEncode({'source': sources[i]['id'], 'kind': 'fact', 'text': sources[i]['text']}),
              },
            },
            {'type': 'content_block_stop', 'index': i},
          ],
          {
            'type': 'message_delta',
            'delta': {'stop_reason': 'tool_use'},
            'usage': _usage,
          },
          {'type': 'message_stop'},
        ].map((event) => 'data: ${jsonEncode(event)}\n\n').join(),
        200,
        headers: {'content-type': 'text/event-stream; charset=utf-8'},
      );
    });

    expect(await worker.extract(forceTail: true, offsetMinutes: 480), CompanionMemoryWork.committed);
    expect(captured, hasLength(2));
    final bodies = [for (final request in captured) jsonDecode(request.body) as Map];
    final contexts = [
      for (final body in bodies) jsonDecode(((body['messages'] as List).first as Map)['content'] as String) as Map,
    ];
    for (final request in captured) {
      expect(request.receipt['category'], 'extract');
      expect(request.receipt['reserved_input'], estimateCompanionMemoryTokens(request.body));
    }
    expect(estimateCompanionMemoryTokens(captured.first.body), lessThanOrEqualTo(memoryBatchInputTokens));
    expect(bodies.last['tools'], bodies.first['tools'], reason: 'selection and continuation use one fixed profile');
    expect(
      (bodies.first['tools'] as List).map((tool) => (tool as Map)['name']),
      unorderedEquals([
        'remember',
        'forget',
        'revise',
        'related',
        'merge',
        'person',
        'impression',
        'relationship',
        'quiet',
        'cancel',
        'postpone',
        'ask_later',
        'recall',
      ]),
      reason: 'compaction does not silently remove a maintenance capability',
    );
    for (final input in contexts) {
      expect(input['kind'], 'extract');
      expect(input['character_id'], role);
      final sources = (input['sources'] as List).cast<Map>();
      expect(sources, hasLength(2));
      for (final original in originals) {
        final source = sources.singleWhere((row) => row['id'] == original['id']);
        for (final field in [
          'id',
          'first_seq',
          'source_rev',
          'text',
          'said_at_utc',
          'offset_minutes',
          'character_id',
        ]) {
          expect(source[field], original[field], reason: field);
        }
      }
    }
    expect(contexts.first['cards'], isEmpty);
    expect(contexts.last['cards'], hasLength(2), reason: 'the actual writes are reread before the continuation');
    final messages = bodies.last['messages'] as List;
    final calls = ((messages[1] as Map)['content'] as List).cast<Map>();
    expect(calls.map((call) => call['id']), ['fixture2-1', 'fixture2-2']);
    expect(calls.map((call) => (call['input'] as Map)['text']), words);
    final results = ((messages.last as Map)['content'] as List).cast<Map>();
    expect(results.map((result) => result['tool_use_id']), ['fixture2-1', 'fixture2-2']);
    expect(results.first['content'], contains('retired after memory changed'));
    expect((jsonDecode(results.last['content'] as String) as Map)['applied'], isTrue);

    final restored = phone.store.messages();
    final cards = phone.store.cards();
    expect(restored, hasLength(2));
    expect(cards, hasLength(2));
    for (final original in originals) {
      final source = restored.singleWhere((row) => row['id'] == original['id']);
      expect(source['text'], original['text']);
      expect(source['extraction_state'], 'done');
      expect(source['format_failures'], 0);
      final proof = (cards.singleWhere((row) => row['text'] == original['text'])['evidence'] as List).single as Map;
      expect(proof['message_id'], original['id']);
      expect(proof['source_rev'], original['source_rev']);
      expect(proof['quote'], original['text']);
    }
    final receipts = phone.store.requests();
    expect(receipts, hasLength(2));
    expect(receipts.map((row) => row['id']).toSet(), hasLength(2));
    expect(receipts.map((row) => row['batch_id']).toSet(), hasLength(1));
    for (final receipt in receipts) {
      expect(receipt['batch_id'], isA<String>());
      expect(receipt['state'], 'finished');
      expect(receipt['terminal'], 'complete');
      expect(receipt['sent_at_ms'], isNotNull);
      expect((receipt['raw_usage'] as Map)['final_usage'], _usage);
    }
  });

  for (final physicalInput in [6500, 11501]) {
    test('ADD47 maintenance continuation input $physicalInput keeps full accounting and a bounded increment', () async {
      final phone = _Phone();
      phone.say('increment-source', '我的咖啡喝无糖。');
      final allowed = physicalInput == 6500;
      final sent = <MemoryRow>[];
      // Use the existing estimator seam for exact budget boundaries. These
      // controlled costs are not claimed as provider or production estimates;
      // the two-original case above checks the real estimator and wire body.
      int estimate(String text) {
        Object? value;
        try {
          value = jsonDecode(text);
        } on FormatException {
          return estimateCompanionMemoryTokens(text);
        }
        if (value is! Map || value['messages'] is! List || value['tools'] is! List) {
          return estimateCompanionMemoryTokens(text);
        }
        return (value['messages'] as List).length == 1 ? 5500 : physicalInput;
      }

      final worker = phone.withHttp((request) async {
        sent.add(Map<String, Object?>.from(phone.store.requests().singleWhere((row) => row['state'] == 'sent')));
        expect(sent.last['reserved_input'], estimate(request.body));
        if (sent.length == 1) {
          final source = (_input(request)['sources'] as List).single as Map;
          return _tool('remember', jsonEncode({'source': source['id'], 'text': source['text'], 'kind': 'fact'}));
        }
        final body = jsonDecode(request.body) as Map;
        final messages = body['messages'] as List;
        final context = jsonDecode((messages.first as Map)['content'] as String) as Map;
        expect((context['sources'] as List).single, containsPair('text', '我的咖啡喝无糖。'));
        expect(context['cards'], hasLength(1));
        expect(messages, hasLength(3), reason: 'the real tool call/result pair stays on the continuation');
        expect((messages[1] as Map)['role'], 'assistant');
        expect((messages[2] as Map)['role'], 'user');
        return _reply('Done.');
      }, estimate: estimate);

      expect(
        await worker.extract(forceTail: true, offsetMinutes: 480),
        allowed ? CompanionMemoryWork.committed : CompanionMemoryWork.waiting,
      );
      expect(sent, hasLength(allowed ? 2 : 1));
      expect(sent.first['reserved_input'], 5500);
      if (allowed) {
        expect(sent.last['reserved_input'], 6500, reason: 'the full physical cost is reserved, not the 1000 increment');
        expect(phone.store.messages().single['extraction_state'], 'done');
      } else {
        expect(phone.store.messages().single['extraction_state'], 'pending');
      }
      expect(phone.store.cards().single['text'], '我的咖啡喝无糖。');
      final receipts = phone.store.requests();
      expect(receipts, hasLength(allowed ? 2 : 1));
      for (final receipt in receipts) {
        expect(receipt['state'], 'finished');
        expect((receipt['raw_usage'] as Map)['final_usage'], _usage);
      }
    });
  }

  test(
    'maintenance forget keeps independent local proof out of later HTTP input while fresh OR proof remains usable',
    () async {
      final phone = _Phone();
      const original = '我住杭州，也养猫。';
      const support = '养猫这件事没有变化。';
      phone.say('home-and-cat', original);
      phone.say('cat-support', support);
      final batch = phone.store.nextBatch(forceTail: true, estimateTokens: estimateCompanionMemoryTokens)!;
      final proposal = parseExtractionProposal(
        jsonEncode({
          'schema_version': 2,
          'batch_id': batch.id,
          'covered_message_ids': [for (final source in batch.sources) source['id']],
          'completion': 'complete',
          'operations': [
            {
              'op': 'create',
              'kind': 'fact',
              'text': '我住杭州。',
              'keywords': ['杭州'],
              'evidence': [
                {'message_id': 'home-and-cat', 'quote': original},
              ],
            },
            {
              'op': 'create',
              'kind': 'fact',
              'text': '我养猫。',
              'keywords': ['养猫'],
              'evidence': [
                {'message_id': 'home-and-cat', 'quote': original},
                {'message_id': 'cat-support', 'quote': support},
              ],
            },
          ],
        }),
        batch,
      );
      expect(phone.store.commitExtraction(batch, proposal), isTrue);
      final home = phone.store.cards().singleWhere((row) => row['text'] == '我住杭州。');
      final cat = phone.store.cards().singleWhere((row) => row['text'] == '我养猫。');
      final originalProof = (cat['evidence'] as List).cast<MemoryRow>();
      expect(originalProof.map((proof) => proof['support_group']).toSet(), hasLength(1));
      expect(originalProof.map((proof) => proof['message_id']), unorderedEquals(['home-and-cat', 'cat-support']));
      phone.say('forget-home', '不要记住我的住处，养猫这件事保留。');
      phone.now += const Duration(days: 1).inMilliseconds;
      final bodies = <Map<String, Object?>>[];
      final measured = <int>[];
      final worker = phone.withHttp((request) async {
        bodies.add(Map<String, Object?>.from(jsonDecode(request.body) as Map));
        measured.add(estimateCompanionMemoryTokens(request.body));
        return bodies.length == 1
            ? _tool('forget', jsonEncode({'card': home['id']}), text: '我会忘掉杭州的住处，只保留养猫这件事。')
            : _reply('Done.');
      });
      expect(await worker.consolidate(offsetMinutes: 480), CompanionMemoryWork.committed);
      expect(bodies, hasLength(2));
      expect(jsonEncode(bodies.first), contains(original));
      expect(jsonEncode(bodies.last), isNot(contains('杭州')));
      final continuation = jsonDecode(((bodies.last['messages'] as List).first as Map)['content'] as String) as Map;
      expect(continuation['sources'], isEmpty);
      final kept = (continuation['cards'] as List).single as Map;
      expect(kept['id'], cat['id']);
      expect(kept['row_rev'], cat['row_rev']);
      expect(kept['text'], '我养猫。');
      expect(kept['evidence'], isEmpty);
      final messages = bodies.last['messages'] as List;
      expect(messages, hasLength(3));
      expect((messages[1] as Map)['role'], 'assistant');
      final calls = ((messages[1] as Map)['content'] as List).cast<Map>();
      expect(calls, hasLength(1), reason: 'the pre-forget assistant text is no longer model input');
      expect(calls.single['type'], 'tool_use');
      expect(calls.single['id'], 'maintenance-call');
      expect(calls.single['name'], 'forget');
      expect(calls.single['input'], {'_retired_after_memory_change': true});
      final result = ((messages.last as Map)['content'] as List).single as Map;
      expect(result['tool_use_id'], 'maintenance-call');
      expect((jsonDecode(result['content'] as String) as Map)['applied'], isTrue);
      final keptLocal = phone.store.cards().single;
      expect(keptLocal['id'], cat['id']);
      expect(keptLocal['row_rev'], cat['row_rev']);
      expect(keptLocal['text'], cat['text']);
      expect(keptLocal['evidence'], originalProof, reason: 'the complete independent AND proof remains local');
      expect(phone.store.messages().singleWhere((row) => row['id'] == 'home-and-cat')['text'], original);
      expect(phone.store.requests(), hasLength(2));
      expect(phone.store.requests().map((row) => row['batch_id']).toSet(), hasLength(1));

      // A real later source may independently support the retained fact. Keep
      // the old two-source AND group locally and add a new, valid OR group via
      // the real semantic-merge tool; do not forge rows or trim a quote.
      phone.say('fresh-cat', '我现在仍然养猫。');
      final source = phone.store.messages().singleWhere((row) => row['id'] == 'fresh-cat');
      expect(source['first_seq'], greaterThan(phone.store.archive['history_after_seq']! as int));
      final turn =
          phone.store.beginAgentTurn(
                messageId: source['id']! as String,
                expectedSourceRev: source['source_rev']! as int,
                shownCardRevisions: {cat['id']! as String: cat['row_rev']! as int},
              )['id']!
              as String;
      final fresh = phone.store.applyAgentMemoryTool(
        turnId: turn,
        callId: 'fresh-proof',
        toolName: 'remember',
        input: {'text': '我养猫。'},
      );
      expect(fresh.applied, isTrue);
      expect(
        phone.store
            .applyAgentMemoryTool(
              turnId: turn,
              callId: 'merge-fresh-proof',
              toolName: 'merge',
              input: {
                'card': cat['id'],
                'from': [fresh.targetId],
              },
            )
            .applied,
        isTrue,
      );
      phone.store.closeAgentTurn(turn);
      final retained = phone.store.cards().single;
      final localProof = (retained['evidence'] as List).cast<MemoryRow>();
      final localGroups = <String, Set<Object?>>{};
      for (final proof in localProof) {
        (localGroups[proof['support_group']! as String] ??= {}).add(proof['message_id']);
      }
      expect(
        localGroups.values,
        unorderedEquals([
          {'home-and-cat', 'cat-support'},
          {'fresh-cat'},
        ]),
      );
      expect(await worker.extract(forceTail: true, offsetMinutes: 480), CompanionMemoryWork.committed);
      expect(bodies, hasLength(3));
      final renewed = jsonDecode(((bodies.last['messages'] as List).first as Map)['content'] as String) as Map;
      final renewedCard = (renewed['cards'] as List).single as Map;
      expect(renewedCard['id'], cat['id']);
      expect(renewedCard['row_rev'], retained['row_rev']);
      final visibleProof = (renewedCard['evidence'] as List).single as Map;
      expect(visibleProof['message_id'], 'fresh-cat');
      expect(visibleProof['quote'], source['text']);
      expect(
        visibleProof['support_group'],
        localProof.singleWhere((proof) => proof['message_id'] == 'fresh-cat')['support_group'],
      );
      expect(jsonEncode(bodies.last), isNot(contains('杭州')));
      final finalCard = phone.store.cards().single;
      expect(finalCard['id'], retained['id']);
      expect(finalCard['row_rev'], retained['row_rev']);
      expect(finalCard['text'], retained['text']);
      expect(finalCard['evidence'], localProof);
      expect(phone.store.messages().singleWhere((row) => row['id'] == 'home-and-cat')['text'], original);
      final receipts = phone.store.requests();
      expect(receipts, hasLength(3));
      expect(receipts.map((row) => row['id']).toSet(), hasLength(3));
      expect(receipts.map((row) => row['reserved_input']), unorderedEquals(measured));
      expect(receipts.map((row) => row['batch_id']).toSet(), hasLength(2));
      for (final receipt in receipts) {
        expect(receipt['state'], 'finished');
        expect(receipt['terminal'], 'complete');
        expect((receipt['raw_usage'] as Map)['final_usage'], _usage);
      }
    },
  );

  for (final operation in ['diary', 'merge', 'diary then merge']) {
    for (final correct in [false, true]) {
      test('organize keeps a rolled-back $operation across a cold next day (correct: $correct)', () async {
        final dir = Directory.systemTemp.createTempSync('organize-full-');
        addTearDown(() => dir.deleteSync(recursive: true));
        final path = '${dir.path}/memory.sqlite';
        final phone = _Phone(sqlite3.open(path));
        const day = Duration.millisecondsPerDay;
        const entry = '今天聊到了挑选原味酸奶。';
        if (operation == 'diary') {
          phone.say('s1', '买酸奶时我只挑原味。');
        } else {
          phone.pair();
        }
        final at = phone.now + day;
        phone.now = at;
        phone.db.execute('CREATE TABLE space_pressure(data BLOB)');
        final target = operation == 'diary'
            ? "BEFORE INSERT ON memory_cards WHEN NEW.text='$entry'"
            : 'BEFORE UPDATE OF row_rev ON memory_cards';
        phone.db.execute('CREATE TEMP TRIGGER fill_on_write $target '
            'BEGIN INSERT INTO space_pressure VALUES(zeroblob(4194304)); END');
        final pages = phone.db.select('PRAGMA page_count').single.values.single as int;
        phone.db.execute('PRAGMA max_page_count=${pages + 12}');
        var requests = 0;
        final results = <Map>[];
        http.Response merge(Map<String, Object?> input) {
          final rows = (input['cards'] as List).cast<Map>().where((c) => c['text'] != entry).toList();
          return _tool('merge', jsonEncode({'card': rows.first['id'], 'from': [rows.last['id']]}), id: 'merge-$requests');
        }
        http.Response answer(http.Request request) {
          requests++;
          final input = _input(request);
          final messages = (jsonDecode(request.body) as Map)['messages'] as List;
          if (messages.length > 1) {
            final result = ((messages.last as Map)['content'] as List).last as Map;
            results.add(jsonDecode(result['content'] as String) as Map);
            if (operation == 'diary then merge' && messages.length == 3) return merge(input);
            return _reply('整理结束。');
          }
          if (operation == 'merge') return merge(input);
          return _tool('diary', jsonEncode({
            'text': entry, 'sources': [for (final row in input['sources'] as List) (row as Map)['id']],
          }), id: 'diary-$requests');
        }
        final first = await phone.withHttp((request) async => answer(request)).consolidate(offsetMinutes: 480);
        final prior = phone.store.cards().where((c) => c['text'] == entry).toList();
        final bills = phone.store.requests().map((r) => r['id']).toSet();
        expect(() => phone.db.execute('INSERT INTO space_pressure VALUES(zeroblob(4194304))'),
            throwsA(isA<SqliteException>().having((error) => error.resultCode, 'resultCode', SqlError.SQLITE_FULL)));
        expect(results.last['ok'], false);
        expect(phone.store.requests().every((r) => r['terminal'] == 'complete'), isTrue);
        expect(prior, hasLength(operation == 'diary then merge' ? 1 : 0));
        await phone.worker!.stop();
        phone.dispose();
        final reopened = _Phone(sqlite3.open(path), at + day + 1);
        if (correct) {
          reopened.store.editMessage(id: 's1', expectedSourceRev: 1, text: '我更新了这个说法。');
        }
        final retry = reopened.withHttp((request) async => answer(request));
        await retry.consolidate(offsetMinutes: 480);
        final checked = reopened.store.cards();
        if (!correct) {
          expect(checked.where((c) => c['text'] != entry), hasLength(operation == 'diary' ? 0 : 1));
          expect(checked.where((c) => c['text'] == entry), hasLength(operation == 'merge' ? 0 : 1));
          if (prior.isNotEmpty) {
            final original = checked.singleWhere((c) => c['id'] == prior.single['id']);
            expect(original['row_rev'], prior.single['row_rev']);
          }
        } else if (operation == 'diary') {
          expect(checked.where((c) => c['text'] == entry), isEmpty);
        }
        expect(reopened.store.requests().map((r) => r['id']).toSet(), containsAll(bills));
        final count = requests;
        await retry.consolidate(offsetMinutes: 480);
        reopened.now += day + 1;
        await retry.consolidate(offsetMinutes: 480);
        expect(requests, count);
        expect(first, CompanionMemoryWork.waiting);
      });
    }
  }

  for (final review in ['replace the wording', 'nothing to write', 'full again']) {
    test('the original organize scope finishes after a new assessment: $review', () async {
      final dir = Directory.systemTemp.createTempSync('organize-reassess-');
      addTearDown(() => dir.deleteSync(recursive: true));
      final path = '${dir.path}/memory.sqlite';
      const day = Duration.millisecondsPerDay, initial = '给阳台的花浇了水。', revised = '今天照料了阳台上的植物。';
      final at = DateTime.utc(2026, 11, 21, 1).millisecondsSinceEpoch;
      var requests = 0;
      final parents = <String>{};
      for (var step = 0; step < 4; step++) {
        final phone = _Phone(sqlite3.open(path), at + (step + 1) * (day + 1));
        if (step == 0) {
          phone.store.submitMessage(id: 'plants', sessionId: 'light', text: '我今天给阳台的花浇水了。',
              saidAtUtc: at, offsetMinutes: 480);
          phone.db.execute('CREATE TABLE pressure(data BLOB)');
        }
        if (step == 0 || (step == 1 && review == 'full again')) {
          phone.db.execute("CREATE TEMP TRIGGER full_on_diary BEFORE INSERT ON memory_cards WHEN NEW.collection='diary' "
              'BEGIN INSERT INTO pressure VALUES(zeroblob(4194304)); END');
          final pages = phone.db.select('PRAGMA page_count').single.values.single as int;
          phone.db.execute('PRAGMA max_page_count=${pages + 12}');
        }
        final before = requests;
        final worker = phone.withHttp((request) async {
          requests++;
          final messages = (jsonDecode(request.body) as Map)['messages'] as List;
          if (messages.length > 1 || (step > 0 && review == 'nothing to write')) return _reply('整理结束。');
          final sources = _input(request)['sources'] as List;
          return _tool('diary', jsonEncode({
            'text': step == 0 ? initial : revised,
            'sources': [for (final m in sources) (m as Map)['id']],
          }), id: 'draft-$requests');
        });
        final done = await worker.consolidate(offsetMinutes: 480);
        parents.addAll(phone.store.requests().map((p) => p['batch_id'] as String));
        if (step == 0 || (step == 1 && review == 'full again')) {
          expect(done, CompanionMemoryWork.waiting);
          expect(phone.store.cards(), isEmpty);
        } else {
          final last = review == 'full again' ? 2 : 1;
          if (step == last) expect(done, CompanionMemoryWork.committed);
          if (step > last) {
            expect(done, CompanionMemoryWork.idle);
            expect(requests, before);
          }
          expect(phone.store.cards().map((c) => c['text']), review == 'nothing to write' ? isEmpty : [revised]);
        }
        await worker.stop();
        phone.dispose();
      }
      expect(parents, hasLength(1));
    });
  }

  test('organize finishes when a second tool in the same run stores the missing diary', () async {
    final phone = _Phone();
    phone.say('s', '我把船票装进了蓝信封。');
    phone.now += Duration.millisecondsPerDay;
    phone.db.execute('CREATE TABLE pressure(data BLOB)');
    phone.db.execute("CREATE TEMP TRIGGER full_diary BEFORE INSERT ON memory_cards WHEN NEW.collection='diary' "
        'BEGIN INSERT INTO pressure VALUES(zeroblob(4194304)); END');
    final pages = phone.db.select('PRAGMA page_count').single.values.single as int;
    phone.db.execute('PRAGMA max_page_count=${pages + 12}');
    final results = <bool>[];
    var requests = 0;
    final worker = phone.withHttp((request) async {
      requests++;
      final messages = (jsonDecode(request.body) as Map<String, Object?>)['messages'] as List<Object?>;
      if (messages.length > 1) {
        final message = messages.last as Map<String, Object?>;
        final result = (message['content'] as List<Object?>).last as Map<String, Object?>;
        results.add((jsonDecode(result['content'] as String) as Map<String, Object?>)['applied'] == true);
      }
      if (requests == 2) phone.db.execute('DROP TRIGGER full_diary');
      if (requests > 2) return _reply('整理结束。');
      return _tool('diary', jsonEncode({'text': '今天聊到了船票。', 'sources': ['s']}), id: 'daily-$requests');
    });
    final outcome = await worker.consolidate(offsetMinutes: 480);
    expect(results, [false, true]);
    expect(phone.store.cards().map((row) => row['text']), ['今天聊到了船票。']);
    expect(outcome, CompanionMemoryWork.committed);
    expect(phone.db.select('SELECT state FROM memory_agent_maintenance_claims').single['state'], 'finished');
  });

  test('organize reuses an applied memory after the missing diary has recovered', () async {
    final dir = Directory.systemTemp.createTempSync('organize-replay-');
    addTearDown(() => dir.deleteSync(recursive: true));
    final path = '${dir.path}/archive.sqlite';
    final first = _Phone(sqlite3.open(path));
    first.pair();
    first.now += Duration.millisecondsPerDay;
    first.db.execute('CREATE TABLE pressure(data BLOB)');
    first.db.execute("CREATE TEMP TRIGGER full_diary BEFORE INSERT ON memory_cards WHEN NEW.collection='diary' "
        'BEGIN INSERT INTO pressure VALUES(zeroblob(4194304)); END');
    final pages = first.db.select('PRAGMA page_count').single.values.single as int;
    first.db.execute('PRAGMA max_page_count=${pages + 12}');
    const fact = '酸奶我只买原味';
    final results = <Map>[];
    var recovering = false, requests = 0;
    http.Response answer(http.Request request) {
      final messages = (jsonDecode(request.body) as Map)['messages'] as List;
      requests++;
      if (messages.length > 1) {
        final tools = (messages.last as Map)['content'] as List;
        results.add(jsonDecode((tools.last as Map)['content'] as String) as Map);
        if (messages.length > 3) return _reply('整理结束。');
      }
      if ((messages.length == 1) == recovering) {
        return _tool('diary', jsonEncode({'text': '今天记下原味酸奶。', 'sources': ['s1']}), id: 'daily-$requests');
      }
      return _tool('remember', jsonEncode({'text': fact, 'source': 's1'}), id: 'fact-$requests');
    }
    final worker = first.withHttp((request) async => answer(request));
    expect(await worker.consolidate(offsetMinutes: 480), CompanionMemoryWork.waiting);
    final original = first.store.cards().singleWhere((card) => card['text'] == fact);
    expect(results.map((row) => row['applied'] == true), [true, false]);
    await worker.stop();
    first.dispose();
    recovering = true;
    final next = _Phone(sqlite3.open(path), first.now + Duration.millisecondsPerDay + 1);
    final retry = next.withHttp((request) async => answer(request));
    expect(await retry.consolidate(offsetMinutes: 480), CompanionMemoryWork.committed);
    expect(next.store.cards().where((card) => card['collection'] == 'diary'), hasLength(1));
    final kept = next.store.cards().where((card) => card['text'] == fact).single;
    expect([kept['id'], kept['row_rev']], [original['id'], original['row_rev']]);
    expect(results.last['replayed'], true);
    expect(results.map((row) => row['applied'] == true), [true, false, true, true]);
    expect(next.store.requests().map((row) => row['batch_id']).toSet(), hasLength(1));
  });

  test('A2 organize uses completed tool results, one parent, and one receipt for each physical request', () async {
    final phone = _Phone()..pair();
    phone.now += const Duration(days: 1).inMilliseconds;
    var calls = 0;
    final worker = phone.withHttp((request) async {
      calls++;
      final input = _input(request);
      expect(input['kind'], 'organize');
      final sent = phone.store.requests().singleWhere((row) => row['state'] == 'sent');
      expect(sent['category'], 'organize');
      expect(
        sent['reserved_input'],
        estimateCompanionMemoryTokens(request.body),
        reason: 'accounting measures the very same complete body that was dispatched',
      );
      if (calls == 1) return _merge(input);
      if (calls == 2) {
        final messages = (jsonDecode(request.body) as Map)['messages'] as List;
        final result = ((messages.last as Map)['content'] as List).single as Map;
        expect(result['tool_use_id'], 'maintenance-call');
        expect((jsonDecode(result['content'] as String) as Map)['applied'], isTrue);
        expect((input['cards'] as List), hasLength(1), reason: 'own commit was reread, not cancelled by its notice');
      }
      return _reply('Done.');
    });
    expect(await worker.consolidate(offsetMinutes: 480), CompanionMemoryWork.committed);
    expect(phone.store.cards(), hasLength(1));
    final receipts = phone.store.requests();
    expect(receipts, hasLength(2));
    expect(receipts.map((row) => row['id']).toSet(), hasLength(2));
    expect(receipts.map((row) => row['batch_id']).toSet(), hasLength(1));
    for (final row in receipts) {
      expect(row['state'], 'finished');
      expect((row['raw_usage']! as Map)['final_usage'], _usage);
    }
    expect(phone.db.select('SELECT closed FROM memory_agent_turns').single['closed'], 1);
    final card = phone.store.cards().single;
    phone.store.setPinned(id: card['id'] as String, expectedRowRev: card['row_rev'] as int, pinned: true);
    expect(await worker.consolidate(offsetMinutes: 480), CompanionMemoryWork.idle);
    expect(calls, 2, reason: 'a changed card cannot buy a second daily parent');
    phone.now += 86400001;
    expect(await worker.consolidate(offsetMinutes: 480), CompanionMemoryWork.committed);
    expect(calls, 3);
  });

  test(
    'A2 organize does not trigger itself across an unchanged day but accepts a later day with real new sources',
    () async {
      final phone = _Phone()..pair();
      // The first organization covers an already complete source day. Merely
      // moving today's raw sources into yesterday would be legitimate new work.
      phone.now += const Duration(days: 1).inMilliseconds;
      var calls = 0;
      final worker = phone.withHttp((request) async {
        calls++;
        final input = _input(request);
        if (calls == 1) return _merge(input);
        if (calls == 3) {
          expect((input['sources']! as List).map((row) => (row as Map)['id']), ['new-day-source']);
        }
        return _reply('Done.');
      });
      expect(await worker.consolidate(offsetMinutes: 480), CompanionMemoryWork.committed);
      expect(phone.store.cards(), hasLength(1));
      expect(calls, 2);
      final unchanged = Map<String, Object?>.from(phone.store.cards().single);
      phone.now += 86400001;
      expect(await worker.consolidate(offsetMinutes: 480), CompanionMemoryWork.idle);
      expect(calls, 2, reason: 'the date and the prior maintenance write are not new evidence');
      expect(phone.store.cards().single, unchanged);
      expect(phone.db.select('SELECT id FROM memory_agent_maintenance_claims'), hasLength(1));
      phone.say('new-day-source', '今天练了新的一首小曲。');
      expect(
        await worker.consolidate(offsetMinutes: 480),
        CompanionMemoryWork.idle,
        reason: 'the new source day is not complete yet',
      );
      expect(calls, 2);
      phone.now += const Duration(days: 1).inMilliseconds;
      expect(await worker.consolidate(offsetMinutes: 480), CompanionMemoryWork.committed);
      expect(calls, 3, reason: 'an unprocessed completed day with a real source is a new diary opportunity');
      expect(phone.db.select('SELECT id FROM memory_agent_maintenance_claims'), hasLength(2));
      final receipts = phone.store.requests();
      expect(receipts, hasLength(3));
      expect(receipts.map((row) => row['batch_id']).toSet(), hasLength(2));
      expect(receipts.every((row) => row['state'] == 'finished'), isTrue);
    },
  );

  test('A2 extract and organize share the lane and cancellation preserves the original receipt', () async {
    final phone = _Phone()..pair();
    final started = Completer<Map<String, Object?>>();
    final answer = Completer<http.Response>();
    final worker = phone.withHttp((request) {
      started.complete(_input(request));
      return answer.future;
    });
    final running = worker.consolidate();
    addTearDown(() async {
      if (!answer.isCompleted) answer.complete(_reply('Stopped.'));
      await running;
    });
    final input = await started.future;
    phone.say('s3', '今天练了一会儿琴。');
    expect(await worker.extract(forceTail: true), CompanionMemoryWork.idle);
    expect(await worker.consolidate(), CompanionMemoryWork.idle);
    final stop = worker.stop();
    phone.store.deleteMessage(id: 's1', expectedSourceRev: 1);
    answer.complete(_merge(input));
    expect(await running, CompanionMemoryWork.stale);
    await stop;
    expect(phone.store.cards(), hasLength(1));
    expect(phone.store.requests().single['state'], 'finished');
    expect(phone.store.requests().single['sent_at_ms'], phone.now);
    final later = phone.db.select("SELECT state,reason FROM memory_events WHERE message_id='s3'").single;
    expect(later['state'], 'pending');
    expect(later['reason'], isNull);
    expect(phone.store.messages().singleWhere((row) => row['id'] == 's3')['text'], '今天练了一会儿琴。');
    late http.Request nextRequest;
    final next = phone.withHttp((request) async {
      nextRequest = request;
      return _reply('整理完成。');
    });
    expect(await next.extract(forceTail: true), CompanionMemoryWork.committed);
    expect((_input(nextRequest)['sources']! as List).cast<Map>().map((source) => source['id']), ['s3']);
    expect(phone.db.select("SELECT state FROM memory_events WHERE message_id='s3'").single['state'], 'done');
    expect(phone.store.requests(), hasLength(2));
    expect(phone.store.messages(forModel: true), isEmpty);
  });

  test('a recovered extraction keeps one card when the model repeats its write with a new call id', () async {
    final directory = Directory.systemTemp.createTempSync('companion-extract-retry-');
    addTearDown(() => directory.deleteSync(recursive: true));
    final path = '${directory.path}/memory.sqlite';
    final phone = _Phone(sqlite3.open(path));
    phone.db.execute('PRAGMA busy_timeout=0');
    final writer = sqlite3.open(path);
    addTearDown(writer.close);
    const text = '读书时先手写章节提纲。';
    phone.say('reading', text);
    var calls = 0;
    final worker = phone.withHttp((_) async {
      calls++;
      if (calls == 1 || calls == 3) {
        return _tool('remember', jsonEncode({'text': text, 'source': 'reading'}), id: 'remember-$calls');
      }
      if (calls == 2) writer.execute('BEGIN IMMEDIATE');
      return _reply('整理好了。');
    });

    try {
      await expectLater(worker.extract(forceTail: true), throwsA(isA<SqliteException>()));
      expect(phone.store.cards().map((row) => row['text']), [text]);
      expect(phone.store.messages().single['extraction_state'], 'pending');
      await expectLater(worker.extract(forceTail: true), throwsA(isA<SqliteException>()));
      expect(calls, 2);
    } finally {
      writer.execute('ROLLBACK');
    }
    expect(await worker.extract(forceTail: true), CompanionMemoryWork.committed);
    expect(calls, 4);
    expect(phone.store.cards().map((row) => row['text']), [text]);
    expect(phone.store.messages().single['extraction_state'], 'done');
  });

  for (final outcome in ['full', 'partly saved', 'recovered', 'nothing to save', 'rejected']) {
    test('extract keeps a source after a full store with no committed write ($outcome)', () async {
      final phone = _Phone();
      const first = '读书时先手写章节提纲。', second = '想追问的细节记在右侧。';
      phone.say('reading', '$first$second');
      // Exhaust only this test database, inside the failing card INSERT. Small
      // receipts and the source can still be updated on their existing pages.
      phone.db.execute('CREATE TABLE storage_pressure(data BLOB)');
      phone.db.execute("""
        CREATE TEMP TRIGGER fill_on_detail BEFORE INSERT ON memory_cards WHEN NEW.text='$second'
        BEGIN INSERT INTO storage_pressure VALUES(zeroblob(1048576)); END
      """);
      final pages = phone.db.select('PRAGMA page_count').single.values.single as int;
      phone.db.execute('PRAGMA max_page_count=${pages + 8}');
      var calls = 0;
      final worker = phone.withHttp((request) async {
        calls++;
        final detail = {'text': second, 'sources': ['reading']};
        if (calls == 1 && outcome == 'partly saved') {
          return _tool('remember', jsonEncode({...detail, 'text': first}), id: 'outline');
        }
        if (calls == 1 && outcome == 'rejected') return _tool('remember', jsonEncode({'text': second}));
        if ((calls == 1 && (outcome == 'full' || outcome == 'recovered')) ||
            (calls == 2 && outcome == 'partly saved')) {
          return _tool('remember', jsonEncode(detail), id: 'detail');
        }
        if (calls == 2 && outcome == 'recovered') {
          phone.db.execute('DROP TRIGGER fill_on_detail');
          return _tool('remember', jsonEncode(detail), id: 'retry-detail');
        }
        return _reply('整理结束。');
      });
      final deferred = outcome == 'full' || outcome == 'partly saved';
      expect(await worker.extract(forceTail: true, offsetMinutes: 480),
          deferred ? CompanionMemoryWork.waiting : CompanionMemoryWork.committed);
      expect(phone.store.messages().single['extraction_state'], deferred ? 'pending' : 'done');
      expect(phone.store.cards().map((row) => row['text']),
          [if (outcome == 'partly saved') first, if (outcome == 'recovered') second]);
      expect(phone.store.requests(), hasLength(calls));
      expect(phone.store.requests().every((row) => row['sent_at_ms'] != null && row['terminal'] == 'complete'), isTrue);
      if (!deferred) {
        expect(await worker.extract(forceTail: true, offsetMinutes: 480), CompanionMemoryWork.idle);
        return;
      }
      phone.db.execute('DROP TRIGGER fill_on_detail');
      var retries = 0;
      final recovered = phone.withHttp((request) async {
        retries++;
        if (outcome == 'partly saved' && retries == 1) {
          return _tool('remember', jsonEncode({'text': first, 'sources': ['reading']}), id: 'outline-again');
        }
        if (retries == (outcome == 'partly saved' ? 2 : 1)) {
          return _tool('remember', jsonEncode({'text': second, 'sources': ['reading']}), id: 'retry-detail');
        }
        return _reply('整理结束。');
      });
      expect(await recovered.extract(forceTail: true, offsetMinutes: 480), CompanionMemoryWork.committed);
      expect(phone.store.cards().map((row) => row['text']), unorderedEquals([if (outcome == 'partly saved') first, second]));
      expect(phone.store.messages().single['extraction_state'], 'done');
      expect(phone.store.requests(), hasLength(calls + retries));
    });
  }

  test('A2 a sent malformed tool turn closes without an automatic format retry or mutation', () async {
    final phone = _Phone()..pair();
    var calls = 0;
    late http.Request sent;
    final worker = phone.withHttp((request) async {
      calls++;
      sent = request;
      return _tool('merge', '{broken');
    });
    expect(await worker.consolidate(), CompanionMemoryWork.waiting);
    // Check the captured body outside the transport's network-error handler.
    _input(sent);
    expect(phone.store.requests().single['terminal'], 'provider_error');
    expect(phone.store.cards(), hasLength(2));
    expect(phone.db.select('SELECT closed FROM memory_agent_turns').single['closed'], 1);
    phone.say('new-source', '我还开始学手风琴。');
    expect(await worker.consolidate(), CompanionMemoryWork.idle);
    expect(calls, 1);
    expect(
      phone.db.select("SELECT state,format_failures FROM memory_events WHERE message_id='new-source'").single,
      allOf(containsPair('state', 'pending'), containsPair('format_failures', 0)),
    );
  });

  test(
    'A2 a failed held extract keeps captured and newer sources for the next request',
    () async {
      final phone = _Phone();
      phone.say('u1', '今天咖啡喝无糖。');
      final original = phone.store.messages().single;
      final reached = Completer<void>();
      final answer = Completer<http.Response>();
      final sent = <http.Request>[];
      final worker = phone.withHttp((request) async {
        sent.add(request);
        if (sent.length == 1) {
          reached.complete();
          return answer.future;
        }
        return _reply('There is nothing durable to save.');
      });
      final first = worker.extract(forceTail: true);
      addTearDown(() async {
        if (!answer.isCompleted) answer.complete(_reply('Stopped.'));
        await first;
      });
      await reached.future;
      final firstSources = (_input(sent.single)['sources']! as List).cast<Map>();
      expect(firstSources, hasLength(1));
      expect(firstSources.single['id'], original['id']);
      expect(firstSources.single['source_rev'], original['source_rev']);
      expect(firstSources.single['event_seq'], original['event_seq']);
      phone.say('u2', '我还开始学手风琴。');
      final newer = phone.store.messages().singleWhere((row) => row['id'] == 'u2');
      expect(newer['source_rev'], 1);
      expect(newer['event_seq'], greaterThan(original['event_seq']! as int));
      answer.complete(_tool('remember', '{broken'));
      expect(await first, CompanionMemoryWork.waiting);
      final events = phone.db.select('SELECT * FROM memory_events ORDER BY seq');
      expect(events, hasLength(2));
      for (final (index, source) in [original, newer].indexed) {
        expect(
          events[index],
          allOf(
            containsPair('message_id', source['id']),
            containsPair('seq', source['event_seq']),
            containsPair('source_rev', source['source_rev']),
            containsPair('state', 'pending'),
            containsPair('reason', null),
            containsPair('format_failures', 0),
          ),
        );
      }
      expect(phone.store.archive['cursor_seq'], 0);
      expect(phone.store.requests().single['state'], 'finished');
      expect(sent, hasLength(1), reason: 'failure waits for the next maintenance opportunity');
      expect(await worker.extract(forceTail: true), CompanionMemoryWork.committed);
      expect(sent, hasLength(2));
      final retried = (_input(sent.last)['sources']! as List).cast<Map>();
      expect(retried.map((row) => row['id']), [original['id'], newer['id']]);
      expect(retried.map((row) => row['event_seq']), [original['event_seq'], newer['event_seq']]);
      final receipts = phone.store.requests();
      expect(receipts, hasLength(2));
      expect(receipts.map((row) => row['id']).toSet(), hasLength(2));
      expect(receipts.map((row) => row['batch_id']).toSet(), hasLength(2));
      expect(receipts.every((row) => row['state'] == 'finished'), isTrue);
      expect(phone.db.select('SELECT id FROM memory_agent_maintenance_claims'), hasLength(2));
      expect(phone.db.select('SELECT closed FROM memory_agent_turns').every((row) => row['closed'] == 1), isTrue);
      expect(phone.store.messages().map((row) => row['extraction_state']), everyElement('done'));
      expect(phone.store.archive['cursor_seq'], newer['event_seq']);
      expect(phone.store.cards(), isEmpty);
      expect(phone.store.messages().map((row) => row['text']).toList(), ['今天咖啡喝无糖。', '我还开始学手风琴。']);
    },
  );

  test('A2 a complete no-tool answer processes the exact original sources and preserves provider usage', () async {
    final phone = _Phone();
    phone.say('u1', '  今天就随便聊聊。\n');
    final worker = phone.withHttp((request) async {
      final input = _input(request);
      final source = (input['sources']! as List).single as Map;
      expect(source['id'], 'u1');
      expect(source['text'], '  今天就随便聊聊。\n');
      expect(source['said_at_utc'], phone.now);
      expect(source['offset_minutes'], 480);
      expect(input['presentations'], isEmpty);
      expect(phone.store.requests().single['reserved_input'], estimateCompanionMemoryTokens(request.body));
      return _reply('There is nothing durable to save.');
    });
    expect(await worker.extract(forceTail: true), CompanionMemoryWork.committed);
    expect(phone.db.select('SELECT state FROM memory_events').single['state'], 'done');
    expect(phone.store.cards(), isEmpty);
    expect(phone.store.messages(), hasLength(1), reason: 'maintenance output is not fabricated user/assistant chat');
    final raw = phone.store.requests().single['raw_usage']! as Map;
    expect(raw['final_usage'], _usage);
    expect(raw['input_uncached'], 20);
    expect(raw['start_usage'], {'input_tokens': 900});
  });

  for (final status in [401, 400, 404, 413, 422]) {
    test('A2 HTTP $status configuration failure settles its sent receipt without a format retry', () async {
      final phone = _Phone();
      phone.say('u1', '我的咖啡喝无糖。');
      final worker = phone.withHttp((_) async => http.Response('unsupported or unauthorized', status));
      expect(await worker.extract(forceTail: true), CompanionMemoryWork.configuration);
      expect(phone.store.requests().single['sent_at_ms'], phone.now);
      expect(phone.store.requests().single['state'], 'finished');
      expect(
        phone.db.select('SELECT state,reason,format_failures FROM memory_events').single,
        allOf(
          containsPair('state', 'pending'),
          containsPair('reason', null),
          containsPair('format_failures', 0),
        ),
      );
      expect(phone.store.archive['cursor_seq'], 0);
      final noKey = phone.withHttp((_) async => throw StateError('must not send'), key: ' ');
      expect(await noKey.extract(forceTail: true), CompanionMemoryWork.configuration);
      expect(phone.store.requests(), hasLength(1));
      late http.Request retried;
      final recovered = phone.withHttp((request) async {
        retried = request;
        return _reply('There is nothing durable to save.');
      });
      expect(await recovered.extract(forceTail: true), CompanionMemoryWork.committed);
      expect((_input(retried)['sources']! as List).single, containsPair('id', 'u1'));
      expect(phone.store.messages().single['extraction_state'], 'done');
      expect(phone.store.requests(), hasLength(2));
    });
  }

  for (final terminal in ['incomplete', 'max_tokens', 'refusal']) {
    test('A2 $terminal keeps its actual usage and cannot complete source processing', () async {
      final phone = _Phone();
      phone.say('u1', '聊两句吧。');
      late http.Request sent;
      final worker = phone.withHttp((request) async {
        sent = request;
        return _reply(
          'Not a completed maintenance decision.',
          complete: terminal != 'incomplete',
          stop: terminal == 'incomplete' ? 'end_turn' : terminal,
        );
      });
      expect(
        await worker.extract(forceTail: true),
        terminal == 'incomplete' ? CompanionMemoryWork.waiting : CompanionMemoryWork.invalid,
      );
      _input(sent);
      expect(phone.store.requests().single['terminal'], terminal);
      expect(
        phone.db.select('SELECT state,reason,format_failures FROM memory_events').single,
        allOf(
          containsPair('state', 'pending'),
          containsPair('reason', null),
          containsPair('format_failures', 0),
        ),
      );
      expect(phone.store.archive['cursor_seq'], 0);
      expect(phone.store.requests(), hasLength(1), reason: 'no immediate retry inside the failed opportunity');
      late http.Request retried;
      final recovered = phone.withHttp((request) async {
        retried = request;
        return _reply('There is nothing durable to save.');
      });
      expect(await recovered.extract(forceTail: true), CompanionMemoryWork.committed);
      expect((_input(retried)['sources']! as List).single, containsPair('id', 'u1'));
      expect(phone.store.messages().single['extraction_state'], 'done');
      expect(phone.store.requests(), hasLength(2));
      expect(phone.store.cards(), isEmpty);
    });
  }

  for (final (kind, erase) in [('extract', false), ('organize', false), ('extract', true), ('organize', true)]) {
    for (final (locked, changeModel, readOnlyMode) in [
      (false, false, null), (true, false, null), (true, true, null),
      (false, false, 'connection'), (false, false, 'directory'), (true, false, 'damaged journal'),
    ]) {
      final damagedJournal = readOnlyMode == 'damaged journal';
      final readOnly = readOnlyMode == 'connection' || readOnlyMode == 'directory';
      final directoryReadOnly = readOnlyMode == 'directory';
      final archiveMode = readOnly ? ' on a read-only archive ($readOnlyMode)' : damagedJournal ? ' with a damaged usage journal' : '';
      final modelChange = changeModel ? ' after changing the Light model' : '';
      test('a retired $kind keeps its late usage across archive close (locked: $locked, deleted: $erase)$modelChange$archiveMode', () async {
        final directory = Directory.systemTemp.createTempSync('companion-late-usage-');
        addTearDown(() => directory.deleteSync(recursive: true));
        final path = '${directory.path}/memory.sqlite';
        final phone = _Phone(sqlite3.open(path));
        phone.db.execute('PRAGMA busy_timeout=0');
        phone.say('ticket', '蓝色信封装着车票。');
        if (kind == 'organize') phone.now += Duration.millisecondsPerDay;
        final started = Completer<void>();
        final answer = Completer<http.Response>();
        var posts = 0;
        late String wireModel;
        CompanionLightMemoryTransport route() => CompanionLightMemoryTransport(mind: CompanionMind.deepseek(apiKey: 'test', model: _lightModel), client: () => MockClient((request) {
          posts++;
          wireModel = (jsonDecode(request.body) as Map)['model'] as String;
          expect(_input(request)['kind'], kind);
          started.complete();
          return answer.future;
        }));
        final room = Object();
        phone.memory.enter(room, transport: route, estimateTokens: estimateCompanionMemoryTokens);
        final running = kind == 'extract'
            ? phone.memory.extract(room, forceTail: true, offsetMinutes: 480)
            : phone.memory.consolidate(room, offsetMinutes: 480);
        await started.future.timeout(const Duration(seconds: 5));
        final original = phone.store.requests().single;
        expect(original['sent_at_ms'], isNotNull);
        if (changeModel) _changeModelAfterDispatch(wireModel, original['model']);
        if (erase) {
          phone.store.deleteMessage(id: 'ticket', expectedSourceRev: 1);
        } else {
          phone.store.editMessage(id: 'ticket', expectedSourceRev: 1, text: '车票在绿色信封里。');
        }
        final originalMode = directory.statSync().mode & 511;
        final journal = directoryReadOnly ? sqlite3.open('$path.screen-usage.sqlite') : null;
        if (damagedJournal) {
          // Create the historical layout through the production writer. Damage
          // only its table page while both SQLite handles are closed.
          phone.store.deferAgentMaintenanceUsage(archiveId: phone.store.archiveId, turnId: 'older-turn',
              requestId: 'older-request', provider: 'deepseek', model: wireModel, usage: {'terminal': 'complete'});
          final side = File('$path.screen-usage.sqlite');
          final probe = sqlite3.open(side.path);
          final page = probe.select("SELECT rootpage FROM sqlite_schema WHERE name='maintenance_receipts'").single['rootpage'] as int;
          final size = probe.select('PRAGMA page_size').single.values.single as int;
          probe.close();
          final file = side.openSync(mode: FileMode.writeOnlyAppend);
          try {
            file.setPositionSync((page - 1) * size);
            file.writeByteSync(0xa5);
          } finally {
            file.closeSync();
          }
          final damaged = sqlite3.open(side.path, mode: OpenMode.readOnly);
          try {
            expect(() => damaged.select('SELECT * FROM maintenance_receipts NOT INDEXED'),
                throwsA(isA<SqliteException>().having((error) => error.resultCode, 'code', SqlError.SQLITE_CORRUPT)));
          } finally {
            damaged.close();
          }
        }
        final writer = sqlite3.open(path);
        CompanionMemoryWork? work;
        SqliteException? readonlyFailure;
        try {
          if (locked) writer.execute('BEGIN IMMEDIATE');
          if (readOnlyMode == 'connection') phone.db.execute('PRAGMA query_only=ON');
          if (journal != null) {
            journal.select('PRAGMA journal_mode=WAL');
            journal.execute('CREATE TABLE receipt_test_probe (n INTEGER)');
            expect(Process.runSync('chmod', ['0555', directory.path]).exitCode, 0);
            expect(() => phone.db.execute('UPDATE memory_archive SET memory_revision=memory_revision+1'),
                throwsA(isA<SqliteException>().having((e) => e.resultCode, 'resultCode', SqlError.SQLITE_READONLY)));
            final peer = sqlite3.open('$path.screen-usage.sqlite');
            try {
              peer.execute('INSERT INTO receipt_test_probe VALUES(1)');
            } finally {
              peer.close();
            }
          }
          answer.complete(_tool('remember', jsonEncode({'text': '蓝色信封装着车票。', 'source': 'ticket'})));
          try {
            work = await running;
          } on SqliteException catch (error) {
            if (readOnly && error.resultCode == SqlError.SQLITE_READONLY) {
              readonlyFailure = error;
            } else if (error.resultCode != SqlError.SQLITE_BUSY) {
              rethrow;
            }
          }
          phone.dispose();
          await pumpEventQueue();
          expect(() => phone.db.select('SELECT 1'), throwsStateError);
        } finally {
          if (journal != null) {
            Process.runSync('chmod', [originalMode.toRadixString(8), directory.path]);
            journal.close();
          }
          if (locked) writer.execute('ROLLBACK');
          writer.close();
        }

        final cold = CompanionMemoryStore(sqlite3.open(path), nowMilliseconds: () => phone.now);
        try {
          final row = cold.requests().single;
          expect([row['id'], row['category'], row['sent_at_ms']], [original['id'], kind, original['sent_at_ms']]);
          expect([row['state'], row['terminal'], row['input_uncached'], row['output_tokens']], ['finished', 'complete', 20, 12]);
          expect((row['raw_usage']! as Map)['final_usage'], _usage);
          expect(readonlyFailure?.resultCode, readOnly ? SqlError.SQLITE_READONLY : null);
          expect(work, readOnly ? null : CompanionMemoryWork.stale);
          expect(posts, 1);
          expect(cold.cards(), isEmpty);
          final pending = cold.nextBatch(forceTail: true, estimateTokens: (text) => text.length);
          if (erase) {
            expect(cold.messages(), isEmpty);
            expect(pending, isNull);
          } else {
            expect(cold.messages().single, allOf(containsPair('source_rev', 2), containsPair('text', '车票在绿色信封里。')));
            expect(pending!.sources.single['source_rev'], 2);
          }
        } finally {
          cold.close();
        }
      }, skip: directoryReadOnly && (Platform.isWindows ||
        Process.runSync('id', ['-u']).stdout.toString().trim() == '0') ? 'Requires enforced POSIX permissions' : false);
    }
  }

  for (final kind in ['extract', 'organize', 'wording']) {
    test('a returned $kind receipt survives a full primary archive after a source edit', () async {
      final directory = Directory.systemTemp.createTempSync('companion-full-returned-');
      addTearDown(() => directory.deleteSync(recursive: true));
      final path = '${directory.path}/archive.sqlite';
      final phone = _Phone(sqlite3.open(path));
      const source = 'ticket', words = '我把车票放进了蓝信封。', corrected = '我把车票放进了绿信封。';
      final invitation = kind == 'wording' ? phone.invite() : null;
      if (invitation == null) phone.say(source, words);
      if (kind == 'organize') phone.now += Duration.millisecondsPerDay;

      final started = Completer<void>();
      final answer = Completer<http.Response>();
      var posts = 0;
      final worker = phone.withHttp((request) {
        posts++;
        if (invitation == null && posts == 1) {
          return Future.value(_tool('remember', jsonEncode({'source': source, 'text': words})));
        }
        started.complete();
        return answer.future;
      });
      final running = invitation != null
          ? worker.followup(invitation, persona: '自然简短', offsetMinutes: 480, isCurrent: () => true)
          : kind == 'extract' ? worker.extract(forceTail: true) : worker.consolidate(offsetMinutes: 480);
      await started.future.timeout(const Duration(seconds: 5));
      final sent = phone.store.requests().singleWhere((row) => row['state'] == 'sent');
      if (invitation == null) expect(phone.store.cards().single['text'], words);
      final editedId = invitation == null ? source : 'invitation';
      phone.store.editMessage(id: editedId, expectedSourceRev: 1, text: corrected);

      // Exhaust just the primary file on usage writes. The separate journal is writable.
      phone.db.execute('CREATE TABLE pressure(data BLOB)');
      phone.db.execute('CREATE TEMP TRIGGER full_returned_usage BEFORE UPDATE OF raw_usage ON memory_requests '
          'BEGIN INSERT INTO pressure VALUES(zeroblob(4194304)); END');
      final pages = phone.db.select('PRAGMA page_count').single.values.single as int;
      phone.db.execute('PRAGMA max_page_count=${pages + 8}');
      expect(() => phone.db.execute('INSERT INTO pressure VALUES(zeroblob(4194304))'),
          throwsA(isA<SqliteException>().having((error) => error.resultCode, 'resultCode', SqlError.SQLITE_FULL)));
      answer.complete(invitation == null
          ? _tool('remember', jsonEncode({'source': source, 'text': '迟到的旧车票回复。'}), id: 'late')
          : _reply('{"action":"line","text":"琴修好了吗？"}'));
      Object? failure;
      try {
        await running;
      } catch (error) {
        failure = error;
      }
      await worker.stop();
      phone.worker = null;
      phone.dispose();
      await pumpEventQueue();

      final cold = CompanionMemoryStore(sqlite3.open(path), nowMilliseconds: () => phone.now);
      try {
        final row = cold.requests().singleWhere((item) => item['id'] == sent['id']);
        expect([row['state'], row['terminal'], row['input_uncached'], row['output_tokens']],
            ['finished', 'complete', 20, 12]);
        expect((row['raw_usage']! as Map)['final_usage'], _usage);
        expect(row['sent_at_ms'], sent['sent_at_ms']);
        expect(cold.requests(), hasLength(posts));
        expect(posts, invitation == null ? 2 : 1);
        expect(cold.messages().singleWhere((message) => message['id'] == editedId)['text'], corrected);
        expect(cold.cards(includeInactive: true).where((card) => card['text'] == '迟到的旧车票回复。'), isEmpty);
        if (invitation == null) {
          expect(failure, isNull);
        } else {
          expect(failure, isA<SqliteException>().having((error) => error.resultCode, 'resultCode', SqlError.SQLITE_FULL));
        }
      } finally {
        cold.close();
      }
    });
  }

  test('A2 editing an original source retires a late tool response without changing its original clock', () async {
    final phone = _Phone();
    phone.say('u1', '明天面试。');
    final started = Completer<void>();
    final answer = Completer<http.Response>();
    final worker = phone.withHttp((request) {
      _input(request);
      started.complete();
      return answer.future;
    });
    final running = worker.extract(forceTail: true);
    addTearDown(() async {
      if (!answer.isCompleted) answer.complete(_reply('Stopped.'));
      await running;
    });
    await started.future;
    phone.now += const Duration(days: 2).inMilliseconds;
    phone.store.editMessage(id: 'u1', expectedSourceRev: 1, text: '明天上午面试。');
    answer.complete(_tool('remember', jsonEncode({'text': '明天面试', 'source': 'u1'})));
    expect(await running, CompanionMemoryWork.stale);
    final source = phone.store.messages().single;
    expect(source['first_seq'], 1);
    expect(source['source_rev'], 2);
    expect(source['said_at_utc'], phone.now - const Duration(days: 2).inMilliseconds);
    expect(phone.store.cards(), isEmpty);
    expect(phone.store.requests().single['state'], 'finished');
    expect(phone.db.select('SELECT SUM(format_failures) AS n FROM memory_events').single['n'], 0);
    expect(
      phone.db.select('SELECT state,reason FROM memory_events WHERE source_rev=2').single,
      allOf(containsPair('state', 'pending'), containsPair('reason', isNull)),
      reason: 'retiring the original scope cannot retire a newly edited source revision',
    );
  });

  for (final savedOther in [false, true]) {
    test('a full write keeps its own pending source (saved another: $savedOther)', () async {
      final phone = _Phone();
      const sketch = '出门画画前带上水彩。', train = '我把火车票放在蓝色信封里。';
      if (savedOther) phone.say('sketch', sketch);
      phone.say('train', train);
      phone.say('greeting', '早上好。');
      phone.db.execute('CREATE TABLE storage_pressure(data BLOB)');
      phone.db.execute('''
        CREATE TEMP TRIGGER full_on_ticket BEFORE INSERT ON memory_cards WHEN NEW.text='$train'
        BEGIN INSERT INTO storage_pressure VALUES(zeroblob(1048576)); END
      ''');
      final pages = phone.db.select('PRAGMA page_count').single.values.single as int;
      phone.db.execute('PRAGMA max_page_count=${pages + 8}');

      var calls = 0;
      final worker = phone.withHttp((request) async {
        calls++;
        if (savedOther && calls == 1) return _tool('remember', jsonEncode({'text': sketch, 'source': 'sketch'}), id: 'sketch');
        if (calls == (savedOther ? 2 : 1)) {
          return _tool('remember', jsonEncode({'text': train, 'sources': ['train']}), id: 'train');
        }
        return _reply('整理结束。');
      });
      await worker.extract(forceTail: true, offsetMinutes: 480);
      expect(phone.store.cards().map((card) => card['text']), [if (savedOther) sketch]);
      expect({for (final row in phone.store.messages()) row['id']: row['extraction_state']},
          {if (savedOther) 'sketch': 'done', 'train': 'pending', 'greeting': 'done'});
      expect(calls, savedOther ? 3 : 2);

      phone.db.execute('DROP TRIGGER full_on_ticket');
      final retrySources = <Object?>[];
      var retries = 0;
      final recovered = phone.withHttp((request) async {
        if (++retries == 1) {
          retrySources.addAll((_input(request)['sources']! as List).cast<Map>().map((row) => row['id']));
          return _tool('remember', jsonEncode({'text': train, 'source': 'train'}), id: 'retry-train');
        }
        return _reply('整理结束。');
      });
      expect(await recovered.extract(forceTail: true, offsetMinutes: 480), CompanionMemoryWork.committed);
      expect(retrySources, ['train']);
      expect(phone.store.cards().map((card) => card['text']).toSet(), {if (savedOther) sketch, train});
      expect(phone.store.messages().every((row) => row['extraction_state'] == 'done'), isTrue);
      expect(phone.store.requests(), hasLength(calls + 2));
    });
  }

  for (final oldReceipt in [false, true]) {
    test('a full fact write survives a committed invitation from the same message (old receipt: $oldReceipt)', () async {
      final directory = await Directory.systemTemp.createTemp('companion-ticket-');
      addTearDown(() => directory.delete(recursive: true));
      final path = '${directory.path}/memory.sqlite';
      final first = _Phone(sqlite3.open(path));
      const plan = '明天去坐火车。', fact = '我把火车票放在蓝色信封里。';
      first.say('plan', plan);
      first.say('ticket', '$fact明天再问我。');
      final claim = first.store.nextAgentMaintenance(
        kind: 'extract', offsetMinutes: 480, forceTail: true, estimateTokens: estimateCompanionMemoryTokens,
      )!;
      final turn = first.store.beginAgentMaintenance(kind: 'extract', claimId: claim['id']! as String)['id']! as String;
      final card = first.store.applyAgentMemoryTool(
        turnId: turn, callId: 'plan', toolName: 'remember', input: {'source': 'plan', 'text': plan},
      ).targetId!;
      final ask = {'card': card, 'source': 'ticket', 'whenMs': first.now + 60000};
      final invitation = first.store.applyAgentMemoryTool(turnId: turn, callId: 'ask', toolName: 'ask_later', input: ask);
      expect(invitation.applied, isTrue);
      if (oldReceipt) {
        first.db.execute("UPDATE memory_events SET applied_extraction_turn=NULL WHERE message_id='ticket'");
      }
      first.dispose();

      final phone = _Phone(sqlite3.open(path));
      phone.db.execute('CREATE TABLE storage_pressure(data BLOB)');
      phone.db.execute("CREATE TEMP TRIGGER full_on_fact BEFORE INSERT ON memory_cards WHEN NEW.text='$fact' "
          'BEGIN INSERT INTO storage_pressure VALUES(zeroblob(1048576)); END');
      final pages = phone.db.select('PRAGMA page_count').single.values.single as int;
      phone.db.execute('PRAGMA max_page_count=${pages + 8}');
      var calls = 0;
      http.Response saveFact() => _tool('remember', jsonEncode({'text': fact, 'source': 'ticket'}), id: 'save-fact');
      final full = phone.withHttp((_) async => ++calls == 1 ? saveFact() : _reply('整理结束。'));
      expect(await full.extract(forceTail: true, offsetMinutes: 480), CompanionMemoryWork.waiting);
      expect({for (final row in phone.store.messages()) row['id']: row['extraction_state']},
          {'plan': 'done', 'ticket': 'pending'});
      expect(phone.store.cards().map((row) => row['text']), [plan]);

      phone.db.execute('DROP TRIGGER full_on_fact');
      var retries = 0;
      final retry = phone.withHttp((_) async => switch (++retries) {
        1 => _tool('ask_later', jsonEncode(ask), id: 'ask-again'),
        2 => saveFact(),
        _ => _reply('整理结束。'),
      });
      expect(await retry.extract(forceTail: true, offsetMinutes: 480), CompanionMemoryWork.committed);
      expect(phone.store.cards().map((row) => row['text']), unorderedEquals([plan, fact]));
      expect(phone.store.followups().map((row) => row['id']), [invitation.targetId]);
      expect(phone.store.messages().every((row) => row['extraction_state'] == 'done'), isTrue);
      expect(await retry.extract(forceTail: true), CompanionMemoryWork.idle);
    });
  }

  for (final operation in ['revise', 'group', 'ask_later', 'retried followup']) {
    test('a full revision preserves its source across tool results ($operation)', () async {
      final phone = _Phone();
      const sketch = '出门画画前带上水彩。', train = '明天可以问我火车票的事。';
      phone.say('sketch', sketch);
      phone.say('train', train);
      phone.say('greeting', '早上好。');
      final followup = operation == 'ask_later' || operation == 'retried followup';
      final retry = operation == 'retried followup';
      final write = followup ? 'INSERT ON memory_followups' : "UPDATE OF text ON memory_cards WHEN NEW.text='$train'";
      phone.db.execute('CREATE TABLE storage_pressure(data BLOB)');
      phone.db.execute('CREATE TEMP TRIGGER full_on_ticket BEFORE $write '
          'BEGIN INSERT INTO storage_pressure VALUES(zeroblob(1048576)); END');
      final pages = phone.db.select('PRAGMA page_count').single.values.single as int;
      phone.db.execute('PRAGMA max_page_count=${pages + 8}');
      var calls = 0;
      final worker = phone.withHttp((request) async {
        if (++calls == 1) return _tool('remember', jsonEncode({'text': sketch, 'source': 'sketch'}), id: 'sketch');
        if (calls == 2 || (retry && calls == 3)) {
          final card = phone.store.cards().single['id'];
          if (calls == 3) phone.db.execute('DROP TRIGGER full_on_ticket');
          if (followup) {
            return _tool('ask_later', jsonEncode({'card': card, 'source': 'train', 'cue': '问问火车票。', 'whenMs': phone.now + 60000}), id: 'ask-$calls');
          }
          final change = {'card': card, 'text': train, 'source': 'train'};
          return _tool('revise', jsonEncode(operation == 'group' ? {'changes': [change]} : change), id: 'revise-train');
        }
        return _reply('整理结束。');
      });
      await worker.extract(forceTail: true, offsetMinutes: 480);
      expect(calls, retry ? 4 : 3);
      expect(phone.store.cards().single['text'], sketch);
      final states = {for (final row in phone.store.messages()) row['id']: row['extraction_state']};
      expect(states['train'], retry ? 'done' : 'pending');
      expect(states['greeting'], 'done');
      if (followup) {
        expect(phone.db.select('SELECT message_id FROM memory_followups').map((row) => row['message_id']),
            [if (retry) 'train']);
      }
    });
  }

  test('A2 owner disposal waits for the first cancellation drain before closing its receipt database', () async {
    final phone = _Phone();
    phone.say('u1', '你好。');
    final listening = Completer<void>();
    final cancelling = Completer<void>();
    final release = Completer<void>();
    late final StreamController<List<int>> wire;
    wire = StreamController<List<int>>(
      onListen: () {
        wire.add(
          utf8.encode(
            'data: ${jsonEncode({
              'type': 'content_block_delta',
              'index': 0,
              'delta': {'type': 'text_delta', 'text': 'Still considering.'},
            })}\n\n',
          ),
        );
        listening.complete();
      },
      onCancel: () {
        cancelling.complete();
        return release.future;
      },
    );
    final route = CompanionLightMemoryTransport(
      mind: const CompanionMind.deepseek(apiKey: 'test'),
      client: () => MockClient.streaming((request, body) async {
        await body.drain<void>();
        return http.StreamedResponse(wire.stream, 200);
      }),
    );
    final room = Object();
    phone.memory.enter(room, transport: () => route, estimateTokens: estimateCompanionMemoryTokens);
    var settled = false;
    final running = phone.memory.extract(room, forceTail: true).whenComplete(() => settled = true);
    addTearDown(() async {
      if (!release.isCompleted) release.complete();
      await running;
      await wire.close();
    });
    await listening.future;
    phone.dispose();
    await cancelling.future;
    await Future<void>.delayed(Duration.zero);
    expect(settled, isFalse);
    expect(phone.store.cards(), isEmpty, reason: 'the original SQLite owner is still draining');
    expect(phone.store.requests().single['state'], 'sent');
    release.complete();
    expect(await running, CompanionMemoryWork.stale);
    expect(settled, isTrue);
  });
}
