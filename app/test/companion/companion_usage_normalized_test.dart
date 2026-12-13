import 'package:flutter_test/flutter_test.dart';

import 'package:dsh_app/companion/companion_light.dart';

void main() {
  for (final (name, receipt, expected) in <(String, Map<String, Object?>, Map<String, Object?>?)>[
    (
      'the last reported cumulative snapshot',
      {
        'runtime_normalized_usage': [
          {
            'reported': {'inputTokens': 17, 'outputTokens': 2},
          },
          {
            'reported': {'inputTokens': 17, 'outputTokens': 9, 'cacheReadTokens': 2, 'cacheWriteTokens': 3},
          },
        ],
      },
      {'inputTokens': 17, 'outputTokens': 9, 'cacheReadTokens': 2, 'cacheWriteTokens': 3},
    ),
    (
      'reported zero and invalid counts as given',
      {
        'runtime_normalized_usage': [
          {
            'inputTokens': 0,
            'outputTokens': 0,
            'reported': {'inputTokens': 0, 'outputTokens': -1},
          },
        ],
      },
      {'inputTokens': 0, 'outputTokens': -1},
    ),
    (
      'legacy counts without their default zeros',
      {
        'runtime_normalized_usage': [
          {'inputTokens': 12, 'outputTokens': 4, 'cacheReadTokens': 0, 'cacheWriteTokens': 0},
        ],
      },
      {'inputTokens': 12, 'outputTokens': 4},
    ),
    (
      'an empty reported snapshot as empty',
      {
        'runtime_normalized_usage': [
          {'inputTokens': 0, 'outputTokens': 0, 'reported': <String, Object?>{}},
        ],
      },
      {},
    ),
    (
      'nothing for raw Messages counts',
      {
        'start_usage': {'input_tokens': 17},
        'final_usage': {'output_tokens': 9},
      },
      null,
    ),
  ]) {
    test('normalized Host usage reads $name', () {
      expect(CompanionUsage.normalizedTelemetry(receipt), expected);
    });
  }
}
