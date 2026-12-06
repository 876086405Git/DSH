import 'dart:io';

import 'package:dsh_client/companion.dart';
import 'package:sqlite3/sqlite3.dart';
import 'package:test/test.dart';

void _charge(CompanionMemoryStore owner, String turn) {
  final id = owner.reserveAgentMaintenanceRequest(
    turnId: turn,
    provider: 'deepseek',
    model: 'deepseek-flash',
    inputTokens: 6,
    outputTokens: 6,
  )!;
  owner.markRequestSent(id);
  owner.recordUsage(id, {'input_uncached': 6, 'input_cache_read': 0, 'input_cache_write': 0, 'output_tokens': 6});
  owner.finishRequest(id, terminal: 'complete');
}

void main() {
  test('organize can retain its turn when even a new call receipt exceeds the page limit', () {
    final directory = Directory.systemTemp.createTempSync('organize-capacity-');
    addTearDown(() => directory.deleteSync(recursive: true));
    final path = '${directory.path}/archive.sqlite';
    final start = DateTime.utc(2026, 11, 21, 1).millisecondsSinceEpoch;
    final database = sqlite3.open(path);
    final store = CompanionMemoryStore(database, nowMilliseconds: () => start);
    store.submitMessage(
      id: 'source',
      sessionId: store.lightSessionId,
      text: '渡口在旧楼东边。',
      saidAtUtc: start - Duration.millisecondsPerDay,
      offsetMinutes: 480,
    );
    MemoryRow? next(CompanionMemoryStore owner) =>
        owner.nextAgentMaintenance(kind: 'organize', offsetMinutes: 480, estimateTokens: (_) => 1);
    String begin(CompanionMemoryStore owner, MemoryRow claim) =>
        owner.beginAgentMaintenance(kind: 'organize', claimId: claim['id'] as String)['id'] as String;
    final claim = next(store)!;
    final turn = begin(store, claim);
    _charge(store, turn);
    // Fill the call table with normal read receipts. The failing write and
    // its recovery metadata both need an additional page in this database.
    final pages = database.select('PRAGMA page_count').single.values.single as int;
    database.execute('PRAGMA max_page_count=$pages');
    var reachedLimit = false;
    for (var i = 0; i < 1000; i++) {
      try {
        store.applyAgentMemoryTool(
          turnId: turn,
          callId: 'provider-receipt-loading-only-$i',
          toolName: 'recall',
          input: {'query': '渡口'},
        );
      } on SqliteException catch (error) {
        expect(error.resultCode, SqlError.SQLITE_FULL);
        reachedLimit = true;
        break;
      }
    }
    expect(reachedLimit, isTrue);
    const diary = {
      'text': '今天提到了渡口的方向。',
      'sources': ['source'],
    };
    expect(
      () => store.applyAgentMemoryTool(
        turnId: turn,
        callId: 'provider-receipt-missing-diary-0001',
        toolName: 'diary',
        input: diary,
      ),
      throwsA(isA<SqliteException>().having((error) => error.resultCode, 'resultCode', SqlError.SQLITE_FULL)),
    );
    expect(store.cards(), isEmpty);
    store.finishAgentMaintenance(turnId: turn, complete: true);
    store.close();

    final cold = CompanionMemoryStore(sqlite3.open(path), nowMilliseconds: () => start + Duration.millisecondsPerDay);
    addTearDown(cold.close);
    final recovered = next(cold);
    expect(recovered?['id'], claim['id']);
    final sameTurn = begin(cold, recovered!);
    expect(sameTurn, turn);
    _charge(cold, sameTurn);
    expect(
      cold.applyAgentMemoryTool(turnId: sameTurn, callId: 'next-day', toolName: 'diary', input: diary).applied,
      isTrue,
    );
    cold.finishAgentMaintenance(turnId: sameTurn, complete: true);
    expect(cold.cards().single['text'], diary['text']);
    expect(cold.requests().map((row) => [row['terminal'], row['input_uncached']]), [
      ['complete', 6],
      ['complete', 6],
    ]);
  });
  for (final legacy in [false, true]) {
    for (final kind in ['same', 'cancel', 'pin']) {
      test('organize replays a reference only at its captured revision ($kind, legacy: $legacy)', () {
        final dir = Directory.systemTemp.createTempSync('organize-proof-');
        addTearDown(() => dir.deleteSync(recursive: true));
        final path = '${dir.path}/archive.sqlite';
        var now = DateTime.utc(2026, 11, 21, 1).millisecondsSinceEpoch;
        var db = sqlite3.open(path);
        var store = CompanionMemoryStore(db, nowMilliseconds: () => now);
        store.submitMessage(
          id: 'meeting',
          sessionId: store.lightSessionId,
          text: '我明天要在码头碰面，我把纪念票压在蓝信封里。',
          saidAtUtc: now - Duration.millisecondsPerDay,
          offsetMinutes: 480,
        );
        String begin() {
          final claim = store.nextAgentMaintenance(kind: 'organize', offsetMinutes: 480, estimateTokens: (_) => 1)!;
          return store.beginAgentMaintenance(kind: 'organize', claimId: claim['id'] as String)['id'] as String;
        }

        final turn = begin();
        _charge(store, turn);
        CompanionAgentMemoryResult write(String id, String name, MemoryRow input) =>
            store.applyAgentMemoryTool(turnId: turn, callId: id, toolName: name, input: input);
        final plan = write('plan', 'remember', {
          'kind': 'episode',
          'text': '我明天要在码头碰面。',
          'source': 'meeting',
        }).targetId!;
        final input = {
          'text': '纪念票放在蓝信封中。',
          'source': 'meeting',
          'references': [plan],
        };
        final original = write('initial', 'remember', input).targetId!;
        db.execute('CREATE TABLE pressure(data BLOB)');
        db.execute(
          "CREATE TEMP TRIGGER full_diary BEFORE INSERT ON memory_cards WHEN NEW.collection='diary' "
          'BEGIN INSERT INTO pressure VALUES(zeroblob(4194304)); END',
        );
        final pages = db.select('PRAGMA page_count').single.values.single as int;
        db.execute('PRAGMA max_page_count=${pages + 12}');
        expect(
          () => write('daily', 'diary', {
            'text': '今天提到了码头。',
            'sources': ['meeting'],
          }),
          throwsA(isA<SqliteException>().having((error) => error.resultCode, 'resultCode', SqlError.SQLITE_FULL)),
        );
        if (kind == 'cancel') {
          expect(write('cancel', 'cancel', {'card': plan}).applied, isTrue);
        }
        store.finishAgentMaintenance(turnId: turn, complete: true);
        store.close();
        now += Duration.millisecondsPerDay + 1;
        db = sqlite3.open(path);
        if (legacy) {
          // This is the earlier candidate's call journal: it had no frozen
          // per-call reference table. Keep all its real cards and receipts.
          db.execute('DROP TABLE IF EXISTS memory_agent_organize_references');
        }
        store = CompanionMemoryStore(db, nowMilliseconds: () => now);
        addTearDown(store.close);
        if (kind == 'pin') {
          store.setPinned(id: plan, expectedRowRev: 1, pinned: true);
        }
        expect(begin(), turn);
        _charge(store, turn);
        // Pinning can update a stored card reference without invalidating the
        // parent. Read the current card just as a fresh recall grant would.
        final revision = store.cards().singleWhere((r) => r['id'] == plan)['row_rev'] as int;
        store.grantAgentCards(turnId: turn, cardRevisions: {plan: revision});
        final result = write('next-day', 'remember', input);
        expect(result.applied, isTrue);
        expect(result.replayed, kind == 'same');
        expect(result.targetId == original, kind == 'same');
        final ref = db.select(
          'SELECT parent_row_rev FROM memory_card_references WHERE card_id=? AND parent_card_id=?',
          [result.targetId, plan],
        ).single;
        expect(ref['parent_row_rev'], revision);
      });
    }
  }

  test('a daily edit commits in retry order when reusing an earlier call ID', () {
    final db = sqlite3.openInMemory();
    final now = DateTime.utc(2026, 11, 21, 1).millisecondsSinceEpoch;
    final store = CompanionMemoryStore(db, nowMilliseconds: () => now);
    addTearDown(store.close);
    store.submitMessage(
      id: 's',
      sessionId: 'light',
      text: '信封在窗边，后来搬到了桌角。',
      saidAtUtc: now - Duration.millisecondsPerDay,
      offsetMinutes: 0,
    );
    final claim = store.nextAgentMaintenance(kind: 'organize', offsetMinutes: 0, estimateTokens: (_) => 1)!;
    final turn = store.beginAgentMaintenance(kind: 'organize', claimId: claim['id'] as String)['id'] as String;
    _charge(store, turn);
    CompanionAgentMemoryResult write(String id, String tool, MemoryRow input) =>
        store.applyAgentMemoryTool(turnId: turn, callId: id, toolName: tool, input: input);
    final card = write('seed', 'remember', {'source': 's', 'text': '信封的位置待定。'}).targetId!;
    final y = {'card': card, 'source': 's', 'text': '信封在窗边。'};
    final x = {'card': card, 'source': 's', 'text': '信封在桌角。'};
    _fillTool(db, 'BEFORE UPDATE ON memory_cards');
    expect(() => write('old-y', 'revise', y), throwsA(_full));
    db.execute('DROP TRIGGER fill_tool');
    expect(write('new-x', 'revise', x).applied, isTrue);
    expect(store.cards().single['text'], x['text']);
    expect(write('old-y', 'revise', y).applied, isTrue);
    expect(store.cards().single['text'], y['text']);
    expect(write('latest-x', 'revise', x).applied, isTrue);
    expect(store.cards().single['text'], x['text']);
  });

  for (final sameId in [false, true]) {
    test('a retried daily control quiets a restored topic (same call: $sameId)', () {
      final db = sqlite3.openInMemory();
      final now = DateTime.utc(2026, 11, 21, 1).millisecondsSinceEpoch;
      final store = CompanionMemoryStore(db, nowMilliseconds: () => now);
      addTearDown(store.close);
      store.submitMessage(
        id: 's',
        sessionId: 'light',
        text: '我们想去看星星。',
        saidAtUtc: now - Duration.millisecondsPerDay,
        offsetMinutes: 0,
      );
      final claim = store.nextAgentMaintenance(kind: 'organize', offsetMinutes: 0, estimateTokens: (_) => 1)!;
      final turn = store.beginAgentMaintenance(kind: 'organize', claimId: claim['id'] as String)['id'] as String;
      _charge(store, turn);
      CompanionAgentMemoryResult write(String id, String tool, MemoryRow input) =>
          store.applyAgentMemoryTool(turnId: turn, callId: id, toolName: tool, input: input);
      final card = write('first', 'remember', {
        'text': '想去看星星。',
        'keywords': ['星星'],
        'source': 's',
      }).targetId!;
      final quiet = {'card': card, 'mode': 'less'};
      expect(write('quiet-card', 'quiet', quiet).applied, isTrue);
      final topic = write('read', 'recall', {'query': '星星'}).recalledControl?['topic_id'];
      expect(topic, isNotNull);
      expect(write('restore-topic', 'quiet', {'topic': topic, 'mode': 'normal'}).applied, isTrue);
      expect(store.cards().single['topic_mode'], 'normal');
      _fillTool(db, 'BEFORE UPDATE ON memory_cards');
      expect(() => write('quiet-failed', 'quiet', quiet), throwsA(_full));
      db.execute('DROP TRIGGER fill_tool');
      final result = write(sameId ? 'quiet-failed' : 'quiet-new', 'quiet', quiet);
      expect(result.applied, isTrue);
      expect(store.cards(includeInactive: true).single['topic_mode'], 'less');
      store.finishAgentMaintenance(turnId: turn, complete: true);
    });
  }

  for (final sameId in [false, true]) {
    test('recovery receipts preserve a superseded creation (same failed call: $sameId)', () {
      final db = sqlite3.openInMemory();
      final now = DateTime.utc(2026, 11, 21, 1).millisecondsSinceEpoch;
      final store = CompanionMemoryStore(db, nowMilliseconds: () => now);
      addTearDown(store.close);
      store.submitMessage(
        id: 's',
        sessionId: 'light',
        text: '蓝信封里放着船票。',
        saidAtUtc: now - Duration.millisecondsPerDay,
        offsetMinutes: 0,
      );
      final claim = store.nextAgentMaintenance(kind: 'organize', offsetMinutes: 0, estimateTokens: (_) => 1)!;
      final turn = store.beginAgentMaintenance(kind: 'organize', claimId: claim['id'] as String)['id'] as String;
      _charge(store, turn);
      CompanionAgentMemoryResult write(String id, String tool, MemoryRow input) =>
          store.applyAgentMemoryTool(turnId: turn, callId: id, toolName: tool, input: input);
      const create = {'text': '票在蓝信封里。', 'source': 's'};
      final card = write('first', 'remember', create).targetId!;
      expect(write('edit', 'revise', {'card': card, 'text': '船票收在蓝信封。', 'source': 's'}).applied, isTrue);
      _fillTool(db, "BEFORE INSERT ON memory_cards");
      expect(() => write('failed', 'remember', create), throwsA(_full));
      db.execute('DROP TRIGGER fill_tool');
      final id = sameId ? 'failed' : 'alias';
      final recovered = write(id, 'remember', create);
      expect([recovered.applied, recovered.replayed, recovered.callId, recovered.targetId], [true, true, id, card]);
      expect(store.cards().map((row) => row['text']), ['船票收在蓝信封。']);
      store.finishAgentMaintenance(turnId: turn, complete: true);
      // The retry has its own physical identity even after the turn is closed.
      final replay = write(id, 'remember', create);
      expect([replay.applied, replay.replayed, replay.callId, replay.targetId], [true, true, id, card]);
      expect(
        db.select('SELECT state FROM memory_agent_maintenance_claims WHERE id=?', [claim['id']]).single['state'],
        'finished',
      );
    });
  }

  for (final (blockJournal, retry, cold) in [
    (false, 'crash', true),
    (true, 'crash', true),
    for (final cold in [false, true])
      for (final retry in ['none', 'same', 'other']) (true, retry, cold),
  ]) {
    test('a diary resumes only with a confirmed outstanding FULL (blocked: $blockJournal, retry: $retry, cold: $cold)', () {
      final dir = Directory.systemTemp.createTempSync('organize-unrelated-');
      addTearDown(() => dir.deleteSync(recursive: true));
      final path = '${dir.path}/archive.sqlite';
      var now = DateTime.utc(2026, 11, 21, 1).millisecondsSinceEpoch;
      var db = sqlite3.open(path);
      var store = CompanionMemoryStore(db, nowMilliseconds: () => now);
      store.submitMessage(
        id: 's',
        sessionId: 'light',
        text: '我保留了蓝信封。',
        saidAtUtc: now - Duration.millisecondsPerDay,
        offsetMinutes: 0,
      );
      MemoryRow? next() => store.nextAgentMaintenance(kind: 'organize', offsetMinutes: 0, estimateTokens: (_) => 1);
      final claim = next()!;
      final turn = store.beginAgentMaintenance(kind: 'organize', claimId: claim['id'] as String)['id'] as String;
      _charge(store, turn);
      var attempted = false;
      db.createFunction(
        functionName: 'attempted',
        argumentCount: const AllowedArgumentCount(0),
        function: (_) => attempted ? 1 : 0,
      );
      db.createFunction(
        functionName: 'record_attempt',
        argumentCount: const AllowedArgumentCount(0),
        function: (_) {
          attempted = true;
          return 1;
        },
      );
      _fillTool(db, 'BEFORE INSERT ON memory_cards', before: 'SELECT record_attempt();');
      if (blockJournal) {
        for (final (name, target) in [
          ('receipt', 'INSERT ON memory_agent_calls'),
          for (final table in ['memory_organize_repair', 'memory_organize_write_outcomes'])
            if (db.select("SELECT 1 FROM sqlite_master WHERE name=?", [table]).isNotEmpty)
              ('repair_$table', 'UPDATE ON $table'),
        ]) {
          db.execute(
            'CREATE TEMP TRIGGER full_$name BEFORE $target WHEN attempted()=1 '
            'BEGIN INSERT INTO pressure VALUES(zeroblob(4194304)); END',
          );
        }
      }
      const diary = {
        'text': '今天收好了信封。',
        'sources': ['s'],
      };
      expect(
        () => store.applyAgentMemoryTool(turnId: turn, callId: 'daily', toolName: 'diary', input: diary),
        throwsA(_full),
      );
      expect(attempted, isTrue);
      if (retry != 'crash') {
        db.execute('DROP TRIGGER full_receipt');
        db.execute('DROP TRIGGER full_repair_memory_organize_write_outcomes');
        db.execute('DROP TRIGGER IF EXISTS full_repair_memory_organize_repair');
        db.execute('DROP TRIGGER fill_tool');
        expect(store.hasFullOrganizeWrite(turn), isTrue);
        if (retry != 'none') {
          final result = store.applyAgentMemoryTool(
            turnId: turn,
            callId: 'retry',
            toolName: 'diary',
            input: retry == 'same' ? diary : {...diary, 'text': '今天去了另一个地方。'},
          );
          expect(result.applied, isTrue);
        }
        store.finishAgentMaintenance(turnId: turn, complete: true);
        if (cold) {
          store.close();
          db = sqlite3.open(path);
          store = CompanionMemoryStore(db, nowMilliseconds: () => now);
        }
        addTearDown(store.close);
        now += Duration.millisecondsPerDay + 1;
        expect(next()?['id'], retry == 'same' ? isNot(claim['id']) : equals(claim['id']));
        return;
      }
      // End the process without a normal finish. Neither post-rollback record
      // could be written in the second case.
      store.close();
      now += Duration.millisecondsPerDay + 1;
      db = sqlite3.open(path);
      store = CompanionMemoryStore(db, nowMilliseconds: () => now);
      addTearDown(store.close);
      store.submitMessage(id: 'other', sessionId: 'light', text: '另一件事。', saidAtUtc: now, offsetMinutes: 0);
      store.editMessage(id: 'other', expectedSourceRev: 1, text: '另一件已经办好的事。');
      final recovered = next();
      if (blockJournal) {
        expect(recovered?['id'], isNot(claim['id']));
        expect(store.cards(), isEmpty);
        expect(store.requests().map((row) => row['input_uncached']), [6]);
        return;
      }
      expect(recovered?['id'], claim['id']);
      expect(recovered?['local_day'], claim['local_day']);
      final resumed = store.beginAgentMaintenance(kind: 'organize', claimId: claim['id'] as String);
      expect(resumed['id'], turn);
      expect((resumed['sources'] as List<MemoryRow>).map((row) => row['id']), ['s']);
      _charge(store, turn);
      expect(
        store.applyAgentMemoryTool(turnId: turn, callId: 'restored', toolName: 'diary', input: diary).applied,
        isTrue,
      );
      store.finishAgentMaintenance(turnId: turn, complete: true);
      expect(store.cards().single['local_day'], claim['local_day']);
    });
  }

  test('a confirmed full slot can be consumed by the previous v24 reader', () {
    final db = sqlite3.openInMemory();
    final now = DateTime.utc(2026, 11, 21, 1).millisecondsSinceEpoch;
    final store = CompanionMemoryStore(db, nowMilliseconds: () => now);
    addTearDown(store.close);
    store.submitMessage(id: 's', sessionId: 'light', text: '今天看到了渡口。',
        saidAtUtc: now - Duration.millisecondsPerDay, offsetMinutes: 0);
    final claim = store.nextAgentMaintenance(kind: 'organize', offsetMinutes: 0, estimateTokens: (_) => 1)!;
    final turn = store.beginAgentMaintenance(kind: 'organize', claimId: claim['id'] as String)['id'] as String;
    _charge(store, turn);
    // Reproduce the prior reader's schema, including when this file was
    // first created with the new version.
    db.execute("CREATE TABLE IF NOT EXISTS memory_organize_repair (turn_id TEXT PRIMARY KEY, phase TEXT NOT NULL)");
    var entered = false;
    db.createFunction(functionName: 'enter_tool', argumentCount: const AllowedArgumentCount(0), function: (_) {
      entered = true;
      return 1;
    });
    db.createFunction(functionName: 'tool_failed', argumentCount: const AllowedArgumentCount(0),
        function: (_) => entered ? 1 : 0);
    _fillTool(db, 'BEFORE INSERT ON memory_cards', before: 'SELECT enter_tool();');
    db.execute('CREATE TEMP TRIGGER full_receipt BEFORE INSERT ON memory_agent_calls WHEN tool_failed()=1 '
        'BEGIN INSERT INTO pressure VALUES(zeroblob(4194304)); END');
    expect(() => store.applyAgentMemoryTool(turnId: turn, callId: 'daily', toolName: 'diary',
        input: {'text': '今天记住了渡口。', 'sources': ['s']}), throwsA(_full));
    expect(entered, isTrue);
    expect(db.select("SELECT 1 FROM memory_agent_calls WHERE code='storage_full'"), isEmpty);
    expect(db.select("SELECT 1 FROM memory_organize_repair WHERE turn_id=? AND phase='full'", [turn]), hasLength(1));
    // A v24 reader deletes its slot after serving or discarding this turn.
    db.execute('DELETE FROM memory_organize_repair WHERE turn_id=?', [turn]);
    expect(db.select('SELECT 1 FROM memory_organize_write_outcomes WHERE turn_id=?', [turn]), isEmpty);
  });

  test('a full receipt journal can settle the repaired diary before the worker closes', () {
    final db = sqlite3.openInMemory();
    final now = DateTime.utc(2026, 11, 21, 1).millisecondsSinceEpoch;
    final store = CompanionMemoryStore(db, nowMilliseconds: () => now);
    addTearDown(store.close);
    store.submitMessage(
      id: 's',
      sessionId: 'light',
      text: '今天一起去了渡口。',
      saidAtUtc: now - Duration.millisecondsPerDay,
      offsetMinutes: 0,
    );
    final claim = store.nextAgentMaintenance(kind: 'organize', estimateTokens: (_) => 1, offsetMinutes: 0)!;
    final turn = store.beginAgentMaintenance(kind: 'organize', claimId: claim['id'] as String)['id'] as String;
    _charge(store, turn);
    var attempted = false;
    db.createFunction(
      functionName: 'record_attempt',
      argumentCount: const AllowedArgumentCount(0),
      function: (_) {
        attempted = true;
        return 1;
      },
    );
    db.createFunction(
      functionName: 'attempted',
      argumentCount: const AllowedArgumentCount(0),
      function: (_) => attempted ? 1 : 0,
    );
    _fillTool(db, 'BEFORE INSERT ON memory_cards', before: 'SELECT record_attempt();');
    db.execute(
      'CREATE TEMP TRIGGER full_receipt BEFORE INSERT ON memory_agent_calls WHEN attempted()=1 '
      'BEGIN INSERT INTO pressure VALUES(zeroblob(4194304)); END',
    );
    CompanionAgentMemoryResult write(String id) => store.applyAgentMemoryTool(
      turnId: turn,
      callId: id,
      toolName: 'diary',
      input: {
        'text': '今天一起去了渡口。',
        'sources': ['s'],
      },
    );
    expect(() => write('first'), throwsA(_full));
    expect(attempted, isTrue);
    db.execute('DROP TRIGGER full_receipt; DROP TRIGGER fill_tool;');
    expect(write('retry').applied, isTrue);
    store.finishAgentMaintenance(turnId: turn, complete: true);
    expect(db.select('SELECT state FROM memory_agent_maintenance_claims').single['state'], 'finished');
    expect(store.cards().map((row) => row['text']), ['今天一起去了渡口。']);
  });

  test('a busy phase update still leaves the failed diary available for retry', () {
    final dir = Directory.systemTemp.createTempSync('organize-busy-phase-');
    addTearDown(() => dir.deleteSync(recursive: true));
    final path = '${dir.path}/archive.sqlite';
    final db = sqlite3.open(path);
    final peer = sqlite3.open(path);
    addTearDown(peer.close);
    var now = DateTime.utc(2026, 11, 21, 1).millisecondsSinceEpoch;
    final store = CompanionMemoryStore(db, nowMilliseconds: () => now);
    addTearDown(store.close);
    store.submitMessage(
      id: 's',
      sessionId: 'light',
      text: '今天去了渡口。',
      saidAtUtc: now - Duration.millisecondsPerDay,
      offsetMinutes: 0,
    );
    MemoryRow? next() => store.nextAgentMaintenance(kind: 'organize', estimateTokens: (_) => 1, offsetMinutes: 0);
    final claim = next()!;
    final turn = store.beginAgentMaintenance(kind: 'organize', claimId: claim['id'] as String)['id'] as String;
    _charge(store, turn);
    // Both the diary call and its failure receipt need a page. A second
    // writer takes the file between that rollback and the phase update.
    _fillTool(db, 'BEFORE INSERT ON memory_agent_calls');
    db.execute('PRAGMA busy_timeout=0');
    db.trace = SqliteTraceCallback(
      (event) {
        if (event is SqliteTraceStatement &&
            (event.sql ?? '').startsWith("UPDATE memory_organize_write_outcomes SET phase='full'")) {
          peer.execute('BEGIN IMMEDIATE');
        }
        return 0;
      },
      row: false,
      profile: false,
    );
    expect(
      () => store.applyAgentMemoryTool(
        turnId: turn,
        callId: 'daily',
        toolName: 'diary',
        input: {
          'text': '今天记住了渡口。',
          'sources': ['s'],
        },
      ),
      throwsA(isA<SqliteException>().having((e) => e.resultCode, 'resultCode', SqlError.SQLITE_BUSY)),
    );
    db.trace = null;
    peer.execute('ROLLBACK');
    db.execute('DROP TRIGGER fill_tool');
    expect(store.finishAgentMaintenance(turnId: turn, complete: true), isFalse);
    now += Duration.millisecondsPerDay + 1;
    expect(next()?['id'], claim['id']);
  });

  test('the resumed first request prices a previously created card before offering it', () {
    final db = sqlite3.openInMemory();
    var now = DateTime.utc(2026, 11, 21, 1).millisecondsSinceEpoch;
    final store = CompanionMemoryStore(db, nowMilliseconds: () => now);
    addTearDown(store.close);
    store.submitMessage(
      id: 's',
      sessionId: 'light',
      text: '船票收在蓝信封。',
      saidAtUtc: now - Duration.millisecondsPerDay,
      offsetMinutes: 0,
    );
    int price(MemoryRow context) => (context['cards'] as List).isEmpty ? 10 : memoryBatchInputTokens + 1;
    MemoryRow? next() => store.nextAgentMaintenance(
      kind: 'organize',
      offsetMinutes: 0,
      estimateTokens: (_) => 1,
      estimateContextTokens: price,
    );
    final claim = next()!;
    MemoryRow begin() => store.beginAgentMaintenance(kind: 'organize', claimId: claim['id'] as String);
    final turn = begin()['id'] as String;
    _charge(store, turn);
    expect(
      store
          .applyAgentMemoryTool(
            turnId: turn,
            callId: 'fact',
            toolName: 'remember',
            input: {'text': '蓝信封里的船票。', 'source': 's'},
          )
          .applied,
      isTrue,
    );
    _fillTool(db, "BEFORE INSERT ON memory_cards WHEN NEW.collection='diary'");
    expect(
      () => store.applyAgentMemoryTool(
        turnId: turn,
        callId: 'daily',
        toolName: 'diary',
        input: {
          'text': '今天聊了船票。',
          'sources': ['s'],
        },
      ),
      throwsA(_full),
    );
    store.finishAgentMaintenance(turnId: turn, complete: true);
    now += Duration.millisecondsPerDay + 1;
    expect(next()?['id'], claim['id']);
    final resumed = begin();
    expect(resumed['id'], turn);
    expect(price(resumed), lessThanOrEqualTo(memoryBatchInputTokens));
    expect((resumed['sources'] as List<MemoryRow>).single['id'], 's');
    expect(store.cards().single['text'], '蓝信封里的船票。');
  });

  test('an interrupted diary with an armed legacy slot has no confirmed full write', () {
    final dir = Directory.systemTemp.createTempSync('organize-before-tool-');
    addTearDown(() => dir.deleteSync(recursive: true));
    final path = '${dir.path}/archive.sqlite';
    var now = DateTime.utc(2026, 11, 21, 1).millisecondsSinceEpoch;
    final db = sqlite3.open(path);
    var store = CompanionMemoryStore(db, nowMilliseconds: () => now);
    store.submitMessage(id: 'source', sessionId: 'light', text: '信封里有一张船票。',
        saidAtUtc: now - Duration.millisecondsPerDay, offsetMinutes: 0);
    MemoryRow? next() => store.nextAgentMaintenance(kind: 'organize', offsetMinutes: 0, estimateTokens: (_) => 1);
    final claim = next()!;
    final turn = store.beginAgentMaintenance(kind: 'organize', claimId: claim['id']! as String)['id']! as String;
    _charge(store, turn);
    // A v24 writer committed this slot immediately before its tool transaction.
    db.execute("CREATE TABLE IF NOT EXISTS memory_organize_repair (turn_id TEXT PRIMARY KEY, phase TEXT NOT NULL)");
    db.execute("INSERT OR REPLACE INTO memory_organize_repair VALUES(?,'full')", [turn]);
    expect(db.select("SELECT 1 FROM memory_agent_calls WHERE code='storage_full'"), isEmpty);
    store.close();

    now += Duration.millisecondsPerDay + 1;
    final reopened = sqlite3.open(path);
    store = CompanionMemoryStore(reopened, nowMilliseconds: () => now);
    addTearDown(store.close);
    expect(next()?['id'], isNot(claim['id']));
    expect(reopened.select('SELECT 1 FROM memory_organize_repair WHERE turn_id=?', [turn]), isEmpty);
    expect(store.requests().map((row) => row['input_uncached']), [6]);
  });

  test('a private scope removed with screen memory is not resumed over a finished claim', () {
    final db = sqlite3.openInMemory();
    var now = DateTime.utc(2026, 11, 21, 1).millisecondsSinceEpoch;
    final store = CompanionMemoryStore(db, nowMilliseconds: () => now);
    addTearDown(store.close);
    final role = store.ensureCompanionCharacter(sourceKey: 'local:screen-diary')['id'] as String;
    final yesterday = now - Duration.millisecondsPerDay;
    store.submitMessage(id: 's', sessionId: 'light', text: '船票收在蓝信封。', saidAtUtc: yesterday, offsetMinutes: 0);
    store.submitMessage(
      id: 'screen:boat',
      sessionId: 'light',
      text: '屏幕上有一艘蓝色的船。',
      role: 'assistant',
      saidAtUtc: yesterday,
      offsetMinutes: 0,
      characterId: role,
    );
    MemoryRow? next() => store.nextAgentMaintenance(kind: 'organize', offsetMinutes: 0, estimateTokens: (_) => 1);
    final claim = next()!;
    expect(claim['scope_characters'], [null, role]);
    MemoryRow begin([String? character]) =>
        store.beginAgentMaintenance(kind: 'organize', claimId: claim['id'] as String, characterId: character);
    final shared = begin()['id'] as String;
    _charge(store, shared);
    store.finishAgentMaintenance(turnId: shared, complete: true);
    final private = begin(role)['id'] as String;
    _charge(store, private);
    _fillTool(db, "BEFORE INSERT ON memory_cards WHEN NEW.collection='diary'");
    expect(
      () => store.applyAgentMemoryTool(
        turnId: private,
        callId: 'daily',
        toolName: 'diary',
        input: {
          'text': '今天一起看了蓝色的船。',
          'sources': ['screen:boat'],
        },
      ),
      throwsA(_full),
    );
    store.finishAgentMaintenance(turnId: private, complete: true);
    store.setScreenMemoryEnabled(false);
    expect(store.nextAgentMaintenance(kind: 'organize', offsetMinutes: 0, estimateTokens: (_) => 1), isNull);

    now += Duration.millisecondsPerDay + 1;
    store.submitMessage(id: 'later', sessionId: 'light', text: '后来把信封交给了船长。', saidAtUtc: now - 1, offsetMinutes: 0);
    now += Duration.millisecondsPerDay;
    final later = next();
    expect(later?['id'], isNot(claim['id']));
    expect(later?['scope_characters'], [null]);
    for (final table in ['memory_organize_repair', 'memory_organize_write_outcomes']) {
      if (db.select("SELECT 1 FROM sqlite_master WHERE name=?", [table]).isNotEmpty) {
        expect(db.select('SELECT 1 FROM $table WHERE turn_id=?', [private]), isEmpty);
      }
    }
  });
}

Matcher get _full => isA<SqliteException>().having((error) => error.resultCode, 'resultCode', SqlError.SQLITE_FULL);

void _fillTool(Database db, String event, {String before = ''}) {
  db.execute('CREATE TABLE pressure(data BLOB)');
  final pages = db.select('PRAGMA page_count').single.values.single as int;
  db.execute('PRAGMA max_page_count=${pages + 12}');
  db.execute('CREATE TEMP TRIGGER fill_tool $event BEGIN $before INSERT INTO pressure VALUES(zeroblob(4194304)); END');
}
