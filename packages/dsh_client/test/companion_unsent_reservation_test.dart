import 'dart:convert';
import 'dart:io';

import 'package:dsh_client/companion.dart';
import 'package:sqlite3/sqlite3.dart';
import 'package:test/test.dart';

void main() {
  for (final route in ['direct', 'same owner replay', 'cold replay']) {
    test('Host proof on an ordinary reserved request settles through $route', () {
      final directory = Directory.systemTemp.createTempSync('companion-unsent-reserved-');
      addTearDown(() => directory.deleteSync(recursive: true));
      final path = '${directory.path}/memory.sqlite';
      CompanionMemoryStore open() => CompanionMemoryStore(sqlite3.open(path), nowMilliseconds: () => 1800000000000);
      var store = open();
      final id = store.reserveRequest(category: 'chat', provider: 'p', model: 'm', inputTokens: 8, outputTokens: 2)!;
      const usage = {'usage_semantics': 'unknown', 'terminal': 'provider_error', 'detail': 'not dispatched'};
      expect(() => store.recordUsage(id, usage), throwsA(isA<DshRemoteException>()));
      if (route == 'direct') {
        store.recordUnsentUsage(id, usage);
      } else {
        final held = sqlite3.open(path)..execute('BEGIN IMMEDIATE');
        try {
          expect(
            store.deferScreenUsage(
              archiveId: store.archive['id']! as String,
              requestId: id,
              provider: 'p',
              model: 'm',
              usage: usage,
              notSent: true,
            ),
            isTrue,
          );
        } finally {
          held.execute('ROLLBACK');
          held.close();
        }
        if (route == 'cold replay') {
          store.close();
          store = open();
        } else {
          store.retryDeferredScreenUsage();
        }
      }
      addTearDown(() => store.close());
      final first = store.requests().single;
      expect(
        [first['state'], first['terminal'], first['sent_at_ms'], first['uncertain_at_ms'], first['raw_usage']],
        ['released', 'not_sent', null, null, usage],
      );
      store.recordUnsentUsage(id, usage);
      expect(() => store.recordUnsentUsage(id, {...usage, 'detail': 'different'}), throwsA(isA<DshRemoteException>()));
      store.close();
      store = open();
      expect(store.requests().single['raw_usage'], usage);
    });
  }

  test('an unsent proof for a request already released with another terminal does not stop the archive opening', () {
    final directory = Directory.systemTemp.createTempSync('companion-unsent-released-');
    addTearDown(() => directory.deleteSync(recursive: true));
    final path = '${directory.path}/memory.sqlite';
    CompanionMemoryStore open() => CompanionMemoryStore(sqlite3.open(path), nowMilliseconds: () => 1800000000000);
    var store = open();
    final id = store.reserveRequest(category: 'chat', provider: 'p', model: 'm', inputTokens: 8, outputTokens: 2)!;
    const usage = {'usage_semantics': 'unknown', 'terminal': 'provider_error', 'detail': 'not dispatched'};
    final held = sqlite3.open(path)..execute('BEGIN IMMEDIATE');
    try {
      expect(
        store.deferScreenUsage(
          archiveId: store.archive['id']! as String,
          requestId: id,
          provider: 'p',
          model: 'm',
          usage: usage,
          notSent: true,
        ),
        isTrue,
      );
    } finally {
      held.execute('ROLLBACK');
      held.close();
    }
    // Released before dispatch on another path while the proof waited.
    store.finishRequest(id, terminal: 'provider_error');
    store.close();
    store = open();
    addTearDown(() => store.close());
    final row = store.requests().single;
    expect([row['state'], row['terminal'], row['sent_at_ms']], ['released', 'provider_error', null]);
  });

  for (final cold in [false, true]) {
    test('a reordered unsent proof retains the reserved request’s first receipt (cold $cold)', () {
      final directory = Directory.systemTemp.createTempSync('companion-unsent-ordered-');
      addTearDown(() => directory.deleteSync(recursive: true));
      final path = '${directory.path}/memory.sqlite';
      CompanionMemoryStore open() => CompanionMemoryStore(sqlite3.open(path), nowMilliseconds: () => 1800000000000);
      var store = open();
      addTearDown(() => store.close());
      final id = store.reserveRequest(category: 'chat', provider: 'p', model: 'm', inputTokens: 8, outputTokens: 2)!;
      const first = {'terminal': 'provider_error', 'detail': 'preflight'};
      const retry = {'detail': 'preflight', 'terminal': 'provider_error'};
      bool defer(Map<String, Object?> usage, {bool notSent = false}) => store.deferScreenUsage(
        archiveId: store.archive['id']! as String,
        requestId: id,
        provider: 'p',
        model: 'm',
        usage: usage,
        notSent: notSent,
      );
      expect(defer(first), isTrue);
      expect(defer(retry, notSent: true), isTrue);
      if (cold) {
        store.close();
        store = open();
      } else {
        store.retryDeferredScreenUsage();
      }
      final db = sqlite3.open(path);
      addTearDown(db.close);
      final row = db.select('SELECT state,terminal,raw_usage,sent_at_ms FROM memory_requests WHERE id=?', [id]).single;
      expect([row['state'], row['terminal'], row['raw_usage'], row['sent_at_ms']],
          ['released', 'not_sent', jsonEncode(first), null]);
    });
  }

  for (final cold in [false, true]) {
    test('a legacy unsent proof conflicting with the first reserved receipt stays pending (cold $cold)', () {
      final directory = Directory.systemTemp.createTempSync('companion-unsent-upgrade-');
      addTearDown(() => directory.deleteSync(recursive: true));
      final path = '${directory.path}/memory.sqlite';
      CompanionMemoryStore open() => CompanionMemoryStore(sqlite3.open(path), nowMilliseconds: () => 1800000000000);
      var store = open();
      addTearDown(() => store.close());
      final archive = store.archive['id']! as String;
      final id = store.reserveRequest(category: 'chat', provider: 'p', model: 'm', inputTokens: 8, outputTokens: 2)!;
      const first = {'terminal': 'provider_error', 'revision': 'U1'};
      const later = {'terminal': 'provider_error', 'revision': 'U2'};
      bool defer(Map<String, Object?> usage, {bool notSent = false}) =>
          store.deferScreenUsage(archiveId: archive, requestId: id, provider: 'p', model: 'm', usage: usage, notSent: notSent);

      // Recreate both checksummed rows written by the older INSERT OR IGNORE implementation.
      expect(defer(first), isTrue);
      final journal = sqlite3.open('$path.screen-usage.sqlite');
      addTearDown(journal.close);
      final bare = journal.select('SELECT * FROM receipts').single;
      journal.execute('DELETE FROM receipts');
      expect(defer(later, notSent: true), isTrue);
      journal.execute('UPDATE receipts SET raw_usage=?,checksum=?', [bare['raw_usage'], bare['checksum']]);
      if (cold) {
        store.close();
        store = open();
      }
      for (var attempt = 0; attempt < 2; attempt++) {
        store.retryDeferredScreenUsage();
        final row = store.requests().single;
        expect(row['state'], cold ? 'released' : 'reserved');
        expect(row['raw_usage'], isNull);
        expect(journal.select('SELECT raw_usage FROM receipts').single['raw_usage'], jsonEncode(first));
        expect(journal.select('SELECT raw_usage FROM unsent_receipts').single['raw_usage'], jsonEncode([false, later]));
      }
      store.recordUnsentUsage(id, first);
      store.retryDeferredScreenUsage();
      expect(store.requests().single['raw_usage'], first);
      expect(journal.select('SELECT * FROM receipts'), isEmpty);
      expect(journal.select('SELECT * FROM unsent_receipts'), isEmpty);
    });
  }
}
