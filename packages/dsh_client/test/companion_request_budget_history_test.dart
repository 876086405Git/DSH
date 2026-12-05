import 'dart:io';

import 'package:dsh_client/companion.dart';
import 'package:sqlite3/sqlite3.dart';
import 'package:test/test.dart';

void main() {
  for (final category in ['chat', 'extract']) {
    test('shared request allowance reads stay bounded with old $category history', () {
      const now = 1800000000000;
      const day = Duration.millisecondsPerDay;
      final dir = Directory.systemTemp.createTempSync('memory-budget-');
      addTearDown(() => dir.deleteSync(recursive: true));

      int measure(int history) {
        final path = '${dir.path}/archive-$history.sqlite';
        var db = sqlite3.open(path);
        db.execute('PRAGMA page_size=512');
        CompanionMemoryStore owner() => CompanionMemoryStore(
          db,
          nowMilliseconds: () => now,
          requestBudget: const CompanionMemoryBudget(dailyOutputTokens: 5),
        );
        var store = owner();
        // Reopen a populated archive without the new lookup, as on upgrade.
        db.execute('DROP INDEX IF EXISTS memory_request_budget_clock');
        db.execute('''
          WITH RECURSIVE ids(i) AS (VALUES(1) UNION ALL SELECT i+1 FROM ids WHERE i<?)
          INSERT INTO memory_requests(id,category,provider,model,reserved_at_ms,sent_at_ms,
            reserved_input,reserved_output,state,terminal)
          SELECT 'old-'||i,?,'deepseek','deepseek-flash',?+i,?+i,1,1,'finished','complete' FROM ids
        ''', [history, category, now - 100 * day, now - 100 * day]);
        for (var i = 0; i < 4; i++) {
          db.execute('''
            INSERT INTO memory_requests(id,category,provider,model,reserved_at_ms,sent_at_ms,
              reserved_input,reserved_output,state,terminal)
            VALUES(?,'extract','deepseek','deepseek-flash',?,?,1,1,'finished','complete')
          ''', ['recent-$i', now - i, now - i]);
        }
        store.close();
        db = sqlite3.open(path);
        store = owner();
        try {
          db.execute('ANALYZE');
          db.execute('PRAGMA cache_size=8');
          db.execute('PRAGMA shrink_memory');
          int reads() => db.status(StatusParameter.cacheHit).current + db.status(StatusParameter.cacheMiss).current;
          String? reserve(int output) => store.reserveRequest(
            category: 'followup', provider: 'deepseek', model: 'deepseek-flash', inputTokens: 1, outputTokens: output,
          );
          final before = reads();
          expect(reserve(2), isNull);
          expect(reserve(1), isNotNull);
          return reads() - before;
        } finally {
          store.close();
        }
      }

      final small = measure(32);
      final large = measure(8192);
      expect(large, lessThanOrEqualTo(small + 64), reason: '32 old rows: $small pages, 8192 old rows: $large');
    });
  }
}
