import 'dart:convert';

import 'package:dsh_app/phone/operator/phone_operator_plan.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  PhoneOperatorCommand parse(String text) => PhoneOperatorCommand.parse(jsonDecode(text));

  test('accepts literal, scoped and numbered selectors and nested conditions', () {
    final command = parse(
      '{"do":"type","on":{"text":"Search","role":"input","in":{"view_id":"box"},"index":0},'
      '"text":"","submit":false,"timeout_ms":0,"optional":false,'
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

  test('recognizes the native actions and draft read and wait', () {
    for (final text in [
      '{"do":"open","app":"example.shop"}',
      '{"do":"open","url":"https://example.org"}',
      '{"do":"tap","on":{"screen":"b1","id":1},"long":true}',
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
}
