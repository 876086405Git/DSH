import 'dart:convert';
import 'dart:io';

import 'package:dsh_client/companion.dart';
import 'package:sqlite3/sqlite3.dart';
import 'package:test/test.dart';

void main() {
  for (final conflict in [false, true]) {
    test('an unsent proof must match the first deferred usage (conflict $conflict)', () {
      final directory = Directory.systemTemp.createTempSync('companion-deferred-conflict-');
      addTearDown(() => directory.deleteSync(recursive: true));
      final path = '${directory.path}/memory.sqlite';
      var store = CompanionMemoryStore(sqlite3.open(path), nowMilliseconds: () => 1800000000000);
      final archive = store.archive['id']! as String;
      final request = store.reserveRequest(
        category: 'chat',
        provider: 'p',
        model: 'm',
        inputTokens: 7,
        outputTokens: 3,
      )!;
      store.markRequestUncertain(request);
      const first = {'usage_semantics': 'unknown', 'terminal': 'provider_error', 'phase': 'preflight'};
      const other = {'usage_semantics': 'unknown', 'terminal': 'provider_error', 'phase': 'different'};
      bool save(Map<String, Object?> usage, {bool notSent = false}) => store.deferScreenUsage(
        archiveId: archive,
        requestId: request,
        provider: 'p',
        model: 'm',
        usage: usage,
        notSent: notSent,
      );
      final held = sqlite3.open(path)..execute('BEGIN IMMEDIATE');
      try {
        expect(save(first), isTrue);
        expect(save(first), isTrue);
        expect(save(conflict ? other : first, notSent: true), !conflict);
        final journal = sqlite3.open('$path.screen-usage.sqlite');
        try {
          expect(journal.select('SELECT raw_usage FROM receipts').single['raw_usage'], jsonEncode(first));
          if (journal.select("SELECT 1 FROM sqlite_master WHERE name='unsent_receipts'").isNotEmpty) {
            expect(journal.select('SELECT * FROM unsent_receipts'), hasLength(conflict ? 0 : 1));
          }
        } finally {
          journal.close();
        }
        expect(save(first, notSent: true), isTrue);
      } finally {
        held.execute('ROLLBACK');
        held.close();
        store.close();
      }
      store = CompanionMemoryStore(sqlite3.open(path), nowMilliseconds: () => 1800000000000);
      addTearDown(() => store.close());
      store.retryDeferredScreenUsage();
      final row = store.requests().single;
      expect(
        [row['id'], row['state'], row['terminal'], row['raw_usage'], row['sent_at_ms']],
        [request, 'released', 'not_sent', first, null],
      );
    });
  }

  test('a conflicting older proof stays durable until the original request is settled', () {
    final directory = Directory.systemTemp.createTempSync('companion-older-conflict-');
    addTearDown(() => directory.deleteSync(recursive: true));
    final path = '${directory.path}/memory.sqlite';
    final store = CompanionMemoryStore(sqlite3.open(path), nowMilliseconds: () => 1800000000000);
    addTearDown(() => store.close());
    final request = store.reserveRequest(category: 'chat', provider: 'p', model: 'm', inputTokens: 7, outputTokens: 3)!;
    store.markRequestUncertain(request);
    const original = {'terminal': 'provider_error', 'phase': 'first'};
    const later = {'terminal': 'provider_error', 'phase': 'different'};
    store.recordUsage(request, original);
    // An older reader can consume its bare journal row before the later writer.
    expect(
      store.deferScreenUsage(
        archiveId: store.archive['id'] as String,
        requestId: request,
        provider: 'p',
        model: 'm',
        usage: later,
        notSent: true,
      ),
      isTrue,
    );
    final journal = sqlite3.open('$path.screen-usage.sqlite');
    addTearDown(() => journal.close());
    for (var attempt = 0; attempt < 2; attempt++) {
      store.retryDeferredScreenUsage();
      final row = store.requests().single;
      expect([row['terminal'], row['raw_usage']], ['dispatch_unknown', original]);
      expect(journal.select('SELECT raw_usage FROM unsent_receipts').single['raw_usage'], jsonEncode([false, later]));
    }
    store.recordUnsentUsage(request, original);
    store.retryDeferredScreenUsage();
    expect(store.requests().single['state'], 'released');
    expect(journal.select('SELECT * FROM unsent_receipts'), isEmpty);
  });

  for (final route in ['bare journal', 'existing primary receipt', 'already released']) {
    test('an equivalent provider object can add its unsent proof via $route', () {
      final directory = Directory.systemTemp.createTempSync('companion-ordered-usage-');
      addTearDown(() => directory.deleteSync(recursive: true));
      final path = '${directory.path}/memory.sqlite';
      final database = sqlite3.open(path);
      final store = CompanionMemoryStore(database, nowMilliseconds: () => 1800000000000);
      addTearDown(() => store.close());
      final request = store.reserveRequest(
        category: 'chat',
        provider: 'p',
        model: 'm',
        inputTokens: 7,
        outputTokens: 3,
      )!;
      store.markRequestUncertain(request);
      // Two decoders can return the same object in different insertion orders.
      const original = '{"terminal":"provider_error","vendor":{"out":0,"parts":[{"a":1,"b":2},3]},"complete":false}';
      const reordered = '{"complete":false,"vendor":{"parts":[{"b":2,"a":1},3],"out":0},"terminal":"provider_error"}';
      const changed = '{"complete":false,"vendor":{"parts":[3,{"b":2,"a":1}],"out":0},"terminal":"provider_error"}';
      final first = jsonDecode(original) as Map<String, Object?>;
      final retry = jsonDecode(reordered) as Map<String, Object?>;
      final different = jsonDecode(changed) as Map<String, Object?>;
      bool defer(Map<String, Object?> value, {bool unsent = false}) => store.deferScreenUsage(
        archiveId: store.archive['id'] as String,
        requestId: request,
        provider: 'p',
        model: 'm',
        usage: value,
        notSent: unsent,
      );
      if (route == 'bare journal') {
        expect(defer(first), isTrue);
        expect(defer(different, unsent: true), isFalse);
        expect(defer(retry, unsent: true), isTrue);
        store.retryDeferredScreenUsage();
      } else if (route == 'existing primary receipt') {
        store.recordUsage(request, first);
        expect(defer(retry, unsent: true), isTrue);
        store.retryDeferredScreenUsage();
      } else {
        store.recordUnsentUsage(request, first);
        store.recordUnsentUsage(request, retry);
      }
      expect(() => store.recordUnsentUsage(request, different), throwsA(isA<DshRemoteException>()));
      final row = database.select('SELECT raw_usage,state,terminal,sent_at_ms FROM memory_requests').single;
      expect(
        [row['raw_usage'], row['state'], row['terminal'], row['sent_at_ms']],
        [original, 'released', 'not_sent', null],
      );
    });
  }
}
