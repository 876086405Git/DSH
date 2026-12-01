import 'dart:async';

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
}
