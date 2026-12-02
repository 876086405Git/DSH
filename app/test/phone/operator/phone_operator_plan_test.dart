import 'dart:convert';

import 'package:dsh_app/phone/operator/phone_operator_plan.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  PhoneOperatorCommand parse(String text) => PhoneOperatorCommand.parse(jsonDecode(text));

  test('accepts literal, scoped and numbered selectors and nested conditions', () {
    final command = parse(
      '{"do":"type","on":{"text":"Search","role":"input","in":{"view_id":"box"},"index":0},'
      '"text":"","submit":false,"timeout_ms":1,"optional":false,'
      '"expect":{"all":[{"exists":{"screen":"s7","id":2}},{"app":"example.shop"},'
      '{"any":[{"text_equals":{"on":{"desc":"name"},"text":""}},{"gone":{"role":"tab"}},{"changed":true}]}]}}',
    ) as PhoneOperatorStep;
    expect(command.action, 'type');
    expect(command.json['text'], '');
    expect(command.json['submit'], false);
    expect(command.json.containsKey('expect'), isTrue);
  });

  test('preserves literal input and evidence, including indentation', () {
    final command = parse(r'{"do":"type","text":"  a\nb\"c  "}');
    expect((command as PhoneOperatorStep).json['text'], '  a\nb"c  ');
    final done = parse('{"done":true,"evidence":["  [4] Stored"]}') as PhoneOperatorFinish;
    expect(done.evidence, ['  [4] Stored']);
    expect((parse('{"handoff":"User action required"}') as PhoneOperatorHandoff).reason, 'User action required');
  });

  test('accepts an explicit alternative for numbered evidence without changing its text', () {
    final done = parse('{"done":true,"evidence_rows":["  [4] Stored  "]}') as PhoneOperatorFinish;
    expect(done.evidence, ['  [4] Stored  ']);
    for (final invalid in [
      '{"done":true,"evidence_rows":["[1] Saved"],"evidence":["[1] Saved"]}',
      '{"done":true,"evidence_rows":null}',
      '{"done":true,"evidence_rows":[]}',
      '{"done":true,"evidence_rows":[1]}',
      '{"done":true,"evidence_rows":[{"row":"[1] Saved"}]}',
      '{"done":true,"evidence_rows":[" "]}',
      r'{"done":true,"evidence_rows":["[1] Saved\n[2] Other"]}',
      r'{"done":true,"evidence_rows":["[1] Saved\r[2] Other"]}',
      r'{"done":true,"evidence_rows":["[1] \uDC00"]}',
      '{"done":false,"evidence_rows":["[1] Saved"]}',
      '{"done":true,"evidence_rows":["[1] Saved"],"do":"read"}',
    ]) {
      expect(() => parse(invalid), throwsFormatException, reason: invalid);
    }
  });

  test('numbered evidence shares the existing per-response text budget', () {
    PhoneOperatorPlanReader reader() => PhoneOperatorPlanReader()..read({'do': 'read'});
    final row = '[1] ${'x' * (PhoneOperatorPlanReader.maxTextChars - 8)}';
    expect(
      reader().read({
        'done': true,
        'evidence_rows': [row],
      }),
      isA<PhoneOperatorFinish>(),
    );
    expect(
      () => reader().read({
        'done': true,
        'evidence_rows': ['${row}x'],
      }),
      throwsFormatException,
    );
  });

  test('recognizes the native actions and draft read and wait', () {
    for (final text in [
      '{"do":"open","app":"example.shop"}',
      '{"do":"open","url":"https://example.org"}',
      '{"do":"tap","on":{"screen":"s1","id":1},"long":true}',
      '{"do":"type","text":"x","submit":true}',
      '{"do":"scroll","dir":"up"}',
      '{"do":"key","key":"notifications"}',
      '{"do":"wait","until":{"changed":true}}',
      '{"do":"collect","on":{"role":"list"},"max_pages":30}',
      '{"do":"read"}',
    ]) {
      expect(parse(text), isA<PhoneOperatorStep>(), reason: text);
    }
  });

  test('rejects unsupported actions, mixed selectors, extra keys and malformed conditions', () {
    for (final text in [
      '[]',
      '{"do":"repeat"}',
      '{"do":"open","app":"one","url":"two"}',
      '{"do":"open","app":" "}',
      '{"do":"tap"}',
      '{"do":"tap","on":{"screen":"s7","id":12,"text":"Buy"}}',
      '{"do":"tap","on":{"screen":"s7","id":1.5}}',
      '{"do":"tap","on":{"screen":"s7"}}',
      '{"do":"tap","on":{"screen":"other","id":1}}',
      '{"do":"tap","on":{"index":0}}',
      '{"do":"tap","on":{"in":{"text":"x"}}}',
      '{"do":"tap","on":{"text":"x","index":-1}}',
      '{"do":"tap","on":{"text":"x","regex":true}}',
      '{"do":"type","text":1}',
      '{"do":"type","text":"x","submit":"true"}',
      '{"do":"scroll","dir":"sideways"}',
      '{"do":"key","key":"enter"}',
      '{"do":"wait","until":{"any":[]}}',
      '{"do":"read","expect":{"changed":false}}',
      '{"do":"wait","until":{"changed":true,"app":"example.shop"}}',
      '{"do":"wait","until":{"text_equals":{"on":{"role":"input"},"text":null}}}',
      '{"do":"wait","until":{"eval":"system()"}}',
      '{"do":"collect","on":{"role":"list"},"max_pages":31}',
      '{"do":"read","timeout_ms":-1}',
      '{"do":"read","optional":1}',
      '{"do":"read","if":true}',
      '{"done":false,"evidence":["x"]}',
      '{"done":true,"evidence":[]}',
      '{"done":true,"evidence":[" "]}',
      r'{"done":true,"evidence":["a\nb"]}',
      '{"done":true,"evidence":["x"],"do":"read"}',
      '{"handoff":" "}',
    ]) {
      expect(() => parse(text), throwsFormatException, reason: text);
    }
  });

  test('refuses excessively nested external predicates before dispatch', () {
    var condition = '{"changed":true}';
    for (var i = 0; i < 65; i++) {
      condition = '{"all":[$condition]}';
    }
    expect(() => parse('{"do":"wait","until":$condition}'), throwsFormatException);
  });
  test('v1 routes every numbered selector including nested conditions and within selectors', () {
    PhoneOperatorCommand routed(String id, bool background) => PhoneOperatorCommand.parse({
      'do': 'wait',
      'until': {
        'all': [
          {
            'exists': {
              'role': 'button',
              'in': {'screen': id, 'id': 2147483647},
            },
          },
        ],
      },
    }, background: background);
    for (final background in [false, true]) {
      final prefix = background ? 'b' : 's';
      expect(routed('${prefix}1', background), isA<PhoneOperatorStep>());
      expect(routed(prefix + '9' * 63, background), isA<PhoneOperatorStep>());
      for (final invalid in [
        '${prefix}0',
        '${prefix}01',
        prefix + '9' * 64,
        background ? 's1' : 'b1',
        '${prefix}1\n',
      ]) {
        expect(() => routed(invalid, background), throwsFormatException, reason: invalid);
      }
    }
  });

  test('the v1 action, label and id limits retain exact UTF-16 and integer boundaries', () {
    void accepts(Map<String, Object?> step, {bool background = false}) =>
        expect(PhoneOperatorCommand.parse(step, background: background), isA<PhoneOperatorStep>());
    void rejects(Map<String, Object?> step, {bool background = false}) =>
        expect(() => PhoneOperatorCommand.parse(step, background: background), throwsFormatException);
    for (final background in [false, true]) {
      final text = '🐈' * (background ? 250 : 1000);
      accepts({'do': 'type', 'text': text}, background: background);
      rejects({'do': 'type', 'text': '${text}a'}, background: background);
    }
    accepts({'do': 'type', 'text': 'a\u0000b'});
    rejects({'do': 'type', 'text': 'a\u0000b'}, background: true);
    for (final (name, limit) in [('app', 512), ('url', 2048)]) {
      accepts({'do': 'open', name: 'a' * limit});
      rejects({'do': 'open', name: 'a' * (limit + 1)});
    }
    for (final (name, limit) in [('text', 300), ('desc', 300), ('view_id', 300), ('role', 64)]) {
      accepts({
        'do': 'tap',
        'on': {name: 'x' * limit, 'index': 2147483647},
      });
      rejects({
        'do': 'tap',
        'on': {name: 'x' * (limit + 1)},
      });
    }
    accepts({'do': 'read', 'timeout_ms': 60000});
    for (final invalid in [0, 60001, 1.0]) {
      rejects({'do': 'read', 'timeout_ms': invalid});
    }
    rejects({
      'do': 'tap',
      'on': {'text': 'x', 'index': 2147483648},
    });
    rejects({
      'do': 'tap',
      'on': {'screen': 's1', 'id': 2147483648},
    });
    accepts({
      'do': 'wait',
      'until': {'app': 'x' * 512},
    });
    rejects({
      'do': 'wait',
      'until': {'app': 'x' * 513},
    });
    Map<String, Object?> comparison(String text) => {
      'do': 'wait',
      'until': {
        'text_equals': {
          'on': {'role': 'input'},
          'text': text,
        },
      },
    };
    for (final background in [false, true]) {
      final limit = '🐈' * 1000;
      Map<String, Object?> collect(Object? until) => {
        'do': 'collect',
        'on': {'role': 'list'},
        'until': until,
      };
      accepts(collect(limit), background: background);
      for (final invalid in [
        '${limit}x',
        null,
        3,
        {'changed': true},
      ]) {
        rejects(collect(invalid), background: background);
      }
    }
    accepts(comparison('x' * 2000), background: true);
    rejects(comparison('x' * 2001), background: true);
  });

  test('v1 counts condition and selector depths independently, each starting at one', () {
    Map<String, Object?> step(int conditions, int selectors) {
      Map<String, Object?> sel = {'text': 'target'};
      for (var i = 1; i < selectors; i++) {
        sel = {'role': 'list', 'in': sel};
      }
      Map<String, Object?> condition = {'exists': sel};
      for (var i = 1; i < conditions; i++) {
        condition = {
          'all': [condition],
        };
      }
      return {'do': 'wait', 'until': condition};
    }

    expect(PhoneOperatorCommand.parse(step(8, 8)), isA<PhoneOperatorStep>());
    expect(() => PhoneOperatorCommand.parse(step(9, 8)), throwsFormatException);
    expect(() => PhoneOperatorCommand.parse(step(8, 9)), throwsFormatException);
  });
}
