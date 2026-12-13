// MIT protocol vectors from ds-harness-remote 4392d759, packages/protocol/fixtures/protocol/v1.
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dsh_remote/src/protocol/control.dart';
import 'package:dsh_remote/src/protocol/messages.dart';
import 'package:dsh_remote/src/util/bytes.dart';
import 'package:test/test.dart';

JsonMap _fixture(String name) =>
    jsonDecode(File('test/fixtures/protocol-v1/$name.json').readAsStringSync()) as JsonMap;

void main() {
  test('negotiation uses the existing JSON envelope', () {
    final fixture = _fixture('negotiation/secure-message-limit');
    for (final key in ['request', 'accepted']) {
      final json = fixture[key]! as JsonMap;
      final message = RemoteMessage.decode(utf8.encode(jsonEncode(json)));
      expect(RemoteMessage.decode(message.encode()).toJson(), json);
      final payload = message.payload! as JsonMap;
      expect(payload[key == 'request' ? 'params' : 'result'], {'maxMessageBytes': largeSecureMessageBytes});
    }
  });

  test('binary workspace frame matches the wire vector in both directions, also at a nonzero offset', () {
    final fixture = _fixture('workspace/binary-read');
    final hex = fixture['frameHex']! as String;
    final frame = Uint8List.fromList([
      for (var i = 0; i < hex.length; i += 2) int.parse(hex.substring(i, i + 2), radix: 16),
    ]);
    final expected = fixture['message']! as JsonMap;
    final result = (expected['payload']! as JsonMap)['result']! as JsonMap;
    result['data'] = Uint8List.fromList((result['data']! as List).cast<int>());
    final message = RemoteMessage('rpc.response', expected['payload'], id: 'response-1', timestamp: 1);
    expect(message.encode(), frame);
    final buffer = Uint8List(frame.length + 7)..setAll(7, frame);
    final decoded = RemoteMessage.decode(Uint8List.sublistView(buffer, 7));
    expect(decoded.toJson(), expected);
    expect(((decoded.payload! as JsonMap)['result']! as JsonMap)['data'], isA<Uint8List>());

    final longHeader = Uint8List.fromList(frame);
    ByteData.sublistView(longHeader).setUint32(8, 4097);
    for (final malformed in [
      for (final end in [5, 11, frame.length - 3]) Uint8List.sublistView(frame, 0, end),
      Uint8List.fromList(frame)..[5] = 2,
      longHeader,
      Uint8List(1024 * 1024 + frame.length)..setAll(0, frame),
    ]) {
      expect(() => RemoteMessage.decode(malformed), throwsA(isA<ProtocolError>()));
    }
  });

  test('large messages require the upgrade, cap parallel reservations at 32 MiB and reset per channel', () {
    final sender = SecureMessageCodec();
    final receiver = SecureMessageCodec();
    expect(sender.maxMessageBytes, 4 * 1024 * 1024);
    const limit = 16 * 1024 * 1024;
    final data = Uint8List(limit)..last = 255;
    expect(() => sender.encode(data), throwsA(isA<ProtocolError>()));
    sender.enableLargeMessages();
    final frames = sender.encode(data);
    expect(() => receiver.decode(frames.first), throwsA(isA<ProtocolError>()));
    expect(() => sender.encode(Uint8List(limit + 1)), throwsA(isA<ProtocolError>()));
    receiver.enableLargeMessages();
    for (final frame in frames.take(frames.length - 1)) {
      expect(receiver.decode(frame), isNull);
    }
    final bytes = receiver.decode(frames.last)!;
    expect(bytes.length, limit);
    expect(bytes.last, 255);
    Uint8List firstFragment(int id) {
      final first = Uint8List.fromList(frames.first);
      ByteData.sublistView(first).setUint32(5, id);
      return first;
    }

    expect(receiver.decode(firstFragment(2)), isNull);
    expect(receiver.decode(firstFragment(3)), isNull);
    expect(() => receiver.decode(firstFragment(4)), throwsA(isA<ProtocolError>()));
    receiver.reset();
    expect(receiver.maxMessageBytes, maxSecureMessageBytes);
    expect(() => receiver.decode(frames.first), throwsA(isA<ProtocolError>()));
  });
}
