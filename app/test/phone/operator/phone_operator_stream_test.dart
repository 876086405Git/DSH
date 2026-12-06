import 'dart:async';
import 'dart:convert';

import 'package:dsh_app/phone/operator/phone_operator_plan.dart';
import 'package:dsh_app/phone/operator/phone_operator_stream.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('reassembles split records, escaped newlines, CRLF and an unterminated final line', () async {
    final commands = await parsePhoneOperatorStream(
      Stream.fromIterable(['{"do":"ty', r'pe","text":"hello\n', r'world\"!"}', '\r', '\n{"do":"read"}']),
    ).toList();
    expect((commands[0] as PhoneOperatorStep).json['text'], 'hello\nworld"!');
    expect((commands[1] as PhoneOperatorStep).action, 'read');
  });

  test('emits a complete step while the provider is still producing the response', () async {
    final chunks = StreamController<String>();
    final next = StreamIterator(parsePhoneOperatorStream(chunks.stream));
    chunks.add('{"do":"read"}\n{"do":"ke');
    expect(await next.moveNext(), isTrue);
    expect((next.current as PhoneOperatorStep).action, 'read');
    chunks.add('y","key":"home"}\n');
    expect(await next.moveNext(), isTrue);
    expect((next.current as PhoneOperatorStep).action, 'key');
    unawaited(chunks.close());
    expect(await next.moveNext(), isFalse);
  });

  test('finish and handoff require a clean end and no trailing records', () async {
    for (final terminal in ['{"done":true,"evidence":["  [1] Saved"]}', '{"handoff":"paused"}']) {
      final chunks = StreamController<String>();
      final result = expectLater(
        parsePhoneOperatorStream(chunks.stream),
        emitsInOrder([emitsError(isFormatException), emitsDone]),
      );
      chunks
        ..add('$terminal\n')
        ..add('{"do":"read"}\n');
      unawaited(chunks.close());
      await result;
    }
  });

  test('a transport error after a finish line cannot yield completion', () async {
    final chunks = StreamController<String>();
    final result = expectLater(
      parsePhoneOperatorStream(chunks.stream),
      emitsInOrder([emitsError(isStateError), emitsDone]),
    );
    chunks
      ..add('{"done":true,"evidence":["  [4] Done"]}\n')
      ..addError(StateError('missing provider stop'));
    unawaited(chunks.close());
    await result;
  });

  test('refuses incomplete JSON and prose without dispatching later records', () async {
    for (final bad in ['{"do":"ta', 'not json\n{"do":"read"}', '', '  \r\n']) {
      await expectLater(
        parsePhoneOperatorStream(Stream.value(bad)),
        emitsInOrder([emitsError(isFormatException), emitsDone]),
      );
    }
    await expectLater(
      parsePhoneOperatorStream(Stream.value('{"do":"read"}\n{"do":"tap"')),
      emitsInOrder([isA<PhoneOperatorStep>(), emitsError(isFormatException), emitsDone]),
    );
  });

  test('keeps original evidence after a valid terminal', () async {
    final done = await parsePhoneOperatorStream(Stream.value('{"done":true,"evidence":["  [4] Saved"]}\n\n')).single;
    expect((done as PhoneOperatorFinish).evidence, ['  [4] Saved']);
  });
  test('strict JSON rejects escaped duplicate keys and isolated surrogate halves while preserving pairs', () async {
    final pair = await parsePhoneOperatorStream(Stream.value(r'{"do":"type","text":"\uD83D\uDC08"}')).single;
    expect((pair as PhoneOperatorStep).json['text'], '🐈');
    for (final invalid in [
      r'{"do":"tap","on":{"text":"first","te\u0078t":"second"}}',
      r'{"do":"type","text":"\uDC00"}',
      r'{"do":"type","text":"a\uD800b"}',
      '{"do":"type","text":"${String.fromCharCode(0xdc00)}"}',
      r'{"do":"read","timeout_ms":01}',
      '{"do":${'[' * 32}"read"${']' * 32}}',
      '\u00a0\n{"do":"read"}',
    ]) {
      await expectLater(
        parsePhoneOperatorStream(Stream.value('{"do":"read"}\n$invalid\n{"do":"read"}')),
        emitsInOrder([isA<PhoneOperatorStep>(), emitsError(isFormatException), emitsDone]),
      );
    }
  });

  test('one response accepts thirty steps and stops at the next without replaying earlier commands', () async {
    final lines = '{"do":"read"}\n' * 30;
    expect(await parsePhoneOperatorStream(Stream.value(lines)).length, 30);
    await expectLater(
      parsePhoneOperatorStream(Stream.value('$lines{"do":"read"}\n')),
      emitsInOrder([...List.filled(30, isA<PhoneOperatorStep>()), emitsError(isFormatException), emitsDone]),
    );
  });

  test('one response counts every condition in all steps, including both until and expect', () async {
    Map<String, Object?> group(int n) => {
      'all': List.filled(n, {'changed': true}),
    };
    String read(int n) => '${jsonEncode({'do': 'read', 'expect': group(n)})}\n';
    final first = read(30) * 8; // Eight parent nodes plus 240 leaf nodes.
    final last = jsonEncode({'do': 'wait', 'until': group(3), 'expect': group(3)}); // Adds eight.
    expect(await parsePhoneOperatorStream(Stream.value(first + last)).length, 9);
    await expectLater(
      parsePhoneOperatorStream(Stream.value('$first$last\n${read(1)}')),
      emitsInOrder([...List.filled(9, isA<PhoneOperatorStep>()), emitsError(isFormatException), emitsDone]),
    );
    await expectLater(parsePhoneOperatorStream(Stream.value(read(31))), emitsError(isFormatException));
  });

  test('total decoded strings count action names, selectors, and an explicit route across all records', () async {
    String plan(int extra) {
      return List.generate(
        30,
        (i) => jsonEncode({
          'do': 'type',
          'text': 'x' * 2000,
          if (i < 18) 'on': {'desc': 'x' * 300},
          if (i == 29) 'on': {'text': 'x' * extra},
        }),
      ).join('\n');
    }

    // No route on wire: 60,120 UTF-16 units in actions/text plus 5,400 in descriptions.
    expect(await parsePhoneOperatorStream(Stream.value(plan(16))).length, 30);
    await expectLater(parsePhoneOperatorStream(Stream.value(plan(17))).toList(), throwsFormatException);
    expect(await parsePhoneOperatorStream(Stream.value(plan(12)), background: false).length, 30);
    await expectLater(
      parsePhoneOperatorStream(Stream.value(plan(13)), background: false).toList(),
      throwsFormatException,
    );
  });

  test('raw UTF-16 cap is enforced before an unterminated line can grow across chunks', () async {
    const max = 65536 * 6;
    const read = '{"do":"read"}\n';
    final padding = ' ' * (max - read.length);
    expect(await parsePhoneOperatorStream(Stream.value(read + padding)).length, 1);
    for (final chunks in [
      ['$read${padding}x'],
      [read, padding, 'x'],
    ]) {
      await expectLater(
        parsePhoneOperatorStream(Stream.fromIterable(chunks)),
        emitsInOrder([isA<PhoneOperatorStep>(), emitsError(isFormatException), emitsDone]),
      );
    }
  });
}
