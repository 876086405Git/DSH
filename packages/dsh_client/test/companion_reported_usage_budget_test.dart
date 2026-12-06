import 'dart:io';

import 'package:dsh_client/companion.dart';
import 'package:sqlite3/sqlite3.dart';
import 'package:test/test.dart';

void main() {
  for (final (label, reported, nextInput, nextOutput, allowed) in <(String, Map<String, Object?>, int, int, bool)>[
    ('output for the earlier response frame', {'outputTokens': 14000}, 0, 1, false),
    ('input for the earlier response frame', {'inputTokens': 30000}, 1, 0, false),
    ('cache evidence is also an input bound', {'cacheReadTokens': 30000}, 1, 0, false),
    ('independent input partitions are not added', {'inputTokens': 15000, 'cacheReadTokens': 15000}, 9000, 0, true),
    ('the exact output boundary is accepted', {'outputTokens': 2500}, 0, 500, true),
    ('one token over the output boundary is refused', {'outputTokens': 2500}, 0, 501, false),
    (
      'invalid counts and unrecognized fields have no budget weight',
      {'inputTokens': -1, 'outputTokens': 4.5, 'totalTokens': 50000},
      1,
      1,
      true,
    ),
  ]) {
    test('an existing extraction receipt preserves $label after reopening', () {
      final directory = Directory.systemTemp.createTempSync('companion-reported-usage-');
      addTearDown(() => directory.deleteSync(recursive: true));
      final path = '${directory.path}/memory.sqlite';
      CompanionMemoryStore open() => CompanionMemoryStore(sqlite3.open(path), nowMilliseconds: () => 1800000000000)
        ..setRequestBudget(
          const CompanionMemoryBudget(
            dailyExtractRequests: 10,
            dailyInputTokens: 24000,
            dailyOutputTokens: 3000,
            monthlyCny: 3,
          ),
        );
      var store = open();
      String? reserve(int input, int output) => store.reserveRequest(
        category: 'extract',
        provider: 'chosen',
        model: 'selected-model',
        inputTokens: input,
        outputTokens: output,
      );
      final request = reserve(1, 1)!;
      store.markRequestUncertain(request);
      final usage = {
        'provider': 'chosen',
        'model': 'selected-model',
        'usage_semantics': 'unknown',
        'runtime_normalized_usage_semantics': 'runtime-normalized-events',
        'runtime_normalized_usage': [
          {'inputTokens': 5, 'outputTokens': 0, 'reported': reported},
        ],
        'start_usage': null,
        'final_usage': null,
        'input_uncached': null,
        'input_cache_read': null,
        'input_cache_write': null,
        'output_tokens': null,
        'terminal': 'complete',
        'complete': true,
      };
      store.recordUsage(request, usage);
      store.finishRequest(request, terminal: 'complete');
      store.close();
      store = open();
      addTearDown(() => store.close());
      final saved = store.requests().single;
      expect(saved['raw_usage'], usage);
      for (final column in [
        'input_uncached',
        'input_cache_read',
        'input_cache_write',
        'output_tokens',
        'estimated_cny',
      ]) {
        expect(saved[column], isNull);
      }
      expect(reserve(nextInput, nextOutput) != null, allowed);
    });
  }
}
