import 'package:dsh_tavern/src/regex/regex_types.dart';
import 'package:dsh_tavern/src/worldinfo/world_info.dart';
import 'package:test/test.dart';

void main() {
  test('warm whole-word patterns keep literal metacharacters escaped', () async {
    expect(await _matches(['a.b'], 'a.b'), isTrue);
    expect(await _matches(['a.b'], 'aXb'), isFalse);
    expect(await _matches(['a.b'], 'xa.by'), isFalse);
    expect(await _matches(['a.b'], '[a.b]'), isTrue);
    expect(await _matches(['c++'], 'c++!'), isTrue);
    expect(await _matches(['c++'], 'c++word'), isFalse);
  });

  test('warm patterns respect each entry case mode and do not reuse match results', () async {
    expect(await _matches(['Alpha'], 'ALPHA'), isTrue);
    expect(await _matches(['Alpha'], 'ALPHA', caseSensitive: true), isFalse);
    expect(await _matches(['Alpha'], 'Alpha', caseSensitive: true), isTrue);
    expect(await _matches(['alpha'], 'ALPHA', caseSensitive: true), isFalse);
    expect(await _matches(['alpha'], 'ALPHA'), isTrue);
    expect(await _matches(['alpha'], 'different'), isFalse);
  });

  test('whole-word and multiword bypass choices remain per input after warming', () async {
    expect(await _matches(['cat'], 'a cat!'), isTrue);
    expect(await _matches(['cat'], 'concatenate'), isFalse);
    expect(await _matches(['cat'], 'concatenate', wholeWords: false), isTrue);
    expect(await _matches(['cat'], 'concatenate'), isFalse);
    expect(await _matches(['red fox'], 'red foxes'), isTrue);
    expect(await _matches(['red fox'], 'red  foxes'), isFalse);
  });

  test('macro-expanded plain keys expand again even when a compiled pattern is warm', () async {
    var key = 'alpha';
    var expansions = 0;
    String expand(String text) {
      if (text != '{{key}}') return text;
      expansions++;
      return key;
    }

    expect(await _matches(['{{key}}'], 'alpha', expand: expand), isTrue);
    key = 'beta';
    expect(await _matches(['{{key}}'], 'alpha', expand: expand), isFalse);
    key = 'alpha';
    expect(await _matches(['{{key}}'], 'alpha', expand: expand), isTrue);
    expect(expansions, 3);
  });

  test('more than one cache capacity of plain keys keeps semantics and consumes no worker rule allowance', () async {
    final keys = [for (var index = 0; index < 1100; index++) 'needle$index'];
    expect(await _matches(keys, 'needle1099'), isTrue);
    expect(await _matches(['needle0'], 'needle0'), isTrue);
    expect(await _matches(['needle0'], 'needle00'), isFalse);
    expect(await _matches(['needle1099'], 'needle1099'), isTrue);
  });

  test('scan buffer cache isolates depth, global flags, recursion and minActivations, and bigram prefilter has no false negatives', () async {
    final filler = 'ordinary padding text without matches ' * 8;
    final book = WorldInfoBook.cached(
      id: 'cache-isolation',
      source: WorldInfoSource.global,
      json: {
        'entries': <String, Object?>{
          '0': <String, Object?>{
            'uid': 0,
            'key': ['seed'],
            'content': 'recursive_secret_token',
            'position': 0,
            'order': 100,
            'scanDepth': 1,
            'useProbability': false,
          },
          '1': <String, Object?>{
            'uid': 1,
            'key': ['old_only'],
            'content': 'from_old',
            'position': 0,
            'order': 90,
            'scanDepth': 1,
            'useProbability': false,
          },
          '2': <String, Object?>{
            'uid': 2,
            'key': ['persona_flag_only'],
            'content': 'from_persona',
            'position': 0,
            'order': 80,
            'matchPersonaDescription': true,
            'useProbability': false,
          },
          '3': <String, Object?>{
            'uid': 3,
            'key': ['persona_flag_only'],
            'content': 'no_persona_flag',
            'position': 0,
            'order': 70,
            'matchPersonaDescription': false,
            'useProbability': false,
          },
          '4': <String, Object?>{
            'uid': 4,
            'key': ['recursive_secret_token'],
            'content': 'from_recursion',
            'position': 0,
            'order': 60,
            'useProbability': false,
          },
          '5': <String, Object?>{
            'uid': 5,
            'key': ['龙族', 'z'],
            'content': 'cjk_and_single_char',
            'position': 0,
            'order': 50,
            'useProbability': false,
          },
          '6': <String, Object?>{
            'uid': 6,
            'key': ['CASE_ONLY'],
            'content': 'case_hit',
            'position': 0,
            'order': 40,
            'caseSensitive': true,
            'useProbability': false,
          },
        },
      },
    );
    // Shared book keys are cached and unmodifiable.
    expect(identical(book.entries.first.keys, book.entries.first.keys), isTrue);
    expect(() => book.entries.first.keys.add('mutated'), throwsUnsupportedError);

    final result = await const WorldInfoEngine(worker: _RejectUserRegex()).evaluate(
      WorldInfoInput(
        books: [book],
        messages: [
          WorldInfoMessage('old_only $filler'),
          WorldInfoMessage('$filler seed 龙族 case_only'),
        ],
        personaDescription: 'persona_flag_only',
        maxContext: 10000,
        tokenCount: (value) => value.length,
        random: () => 0.5,
        settings: const WorldInfoSettings(scanDepth: 1, includeNames: false, recursive: true, maxRecursionSteps: 3),
      ),
    );
    final activatedUids = result.activated.map((hit) => hit.uid).toSet();
    expect(activatedUids, containsAll(['0', '2', '4', '5']));
    expect(activatedUids, isNot(contains('1')), reason: 'scanDepth 1 must not see older message');
    expect(activatedUids, isNot(contains('3')), reason: 'entry without matchPersonaDescription must not reuse persona buffer');
    expect(activatedUids, isNot(contains('6')), reason: 'caseSensitive true must not match lowercase haystack');

    // Mutable WorldInfoBook.fromJson must not return stale cached keys if raw is mutated.
    final mutableBook = WorldInfoBook.fromJson(
      id: 'mutable',
      source: WorldInfoSource.global,
      json: {
        'entries': <String, Object?>{
          '0': <String, Object?>{'uid': 0, 'key': ['before'], 'content': 'c'},
        },
      },
    );
    expect(mutableBook.entries.single.keys, ['before']);
    ((mutableBook.raw['entries']! as Map)['0']! as Map)['key'] = ['after'];
    expect(mutableBook.entries.single.keys, ['after']);
  });
}

Future<bool> _matches(
  List<String> keys,
  String text, {
  bool caseSensitive = false,
  bool wholeWords = true,
  String Function(String)? expand,
}) async {
  final book = WorldInfoBook.fromJson(
    id: 'plain-cache',
    source: WorldInfoSource.global,
    json: {
      'entries': <String, Object?>{
        '0': <String, Object?>{
          'uid': 0,
          'key': keys,
          'content': 'kept',
          'position': 0,
          'order': 100,
          'caseSensitive': caseSensitive,
          'matchWholeWords': wholeWords,
          'useProbability': false,
        },
      },
    },
  );
  final result = await const WorldInfoEngine(worker: _RejectUserRegex()).evaluate(
    WorldInfoInput(
      books: [book],
      messages: [WorldInfoMessage(text)],
      maxContext: 10000,
      tokenCount: (value) => value.length,
      random: () => throw StateError('No probability/group random draw is expected'),
      settings: const WorldInfoSettings(includeNames: false),
      expand: expand ?? (value) => value,
    ),
  );
  expect(result.regexDiagnostics, isEmpty);
  return result.activated.isNotEmpty;
}

class _RejectUserRegex implements RegexExecutor {
  const _RejectUserRegex();

  @override
  RegexLimits get limits => const RegexLimits(maxRules: 0);

  @override
  Future<RegexCompileResult> compile(
    String pattern, {
    RegexDialect dialect = RegexDialect.script,
    bool caseSensitive = true,
  }) => throw StateError('Plain keywords must not compile through the worker');

  @override
  Future<RegexMatchResult> hasMatch(
    String pattern,
    String text, {
    RegexDialect dialect = RegexDialect.script,
    bool caseSensitive = true,
  }) => throw StateError('Plain keywords must not match through the worker');
}
