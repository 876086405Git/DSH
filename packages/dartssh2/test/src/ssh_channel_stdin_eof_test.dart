import 'dart:async';
import 'dart:typed_data';

import 'package:dartssh2/src/message/msg_channel.dart';
import 'package:dartssh2/src/ssh_channel.dart';
import 'package:dartssh2/src/ssh_message.dart';
import 'package:dartssh2/src/ssh_session.dart';
import 'package:test/test.dart';

// Real Session -> Channel -> StreamConsumer flow. The peer grants byte credit;
// EOF is a control message and must not require an extra byte of that credit.
void main() {
  group('SSH session stdin EOF', () {
    test('empty stdin sends EOF with an initial zero window', () async {
      final f = _Upload(window: 0);
      addTearDown(f.dispose);

      final closing = f.session.stdin.close();
      await _pump();

      expect(f.packets, isEmpty);
      expect(f.eofCount, 1);
      await closing.timeout(const Duration(seconds: 1));
    });

    test(
      'a zero-length input chunk does not hide EOF at a zero window',
      () async {
        final f = _Upload(window: 0);
        addTearDown(f.dispose);
        f.session.stdin.add(Uint8List(0));
        final closing = f.session.stdin.close();
        await _pump();

        expect(f.packets, isEmpty);
        expect(f.eofCount, 1);
        await closing.timeout(const Duration(seconds: 1));
      },
    );

    test('EOF follows data that exactly exhausts the initial window', () async {
      final f = _Upload(window: 5);
      addTearDown(f.dispose);

      await f.session.stdin.addStream(
        Stream.value(Uint8List.fromList([0, 255, 128, 3, 4])),
      );
      final closing = f.session.stdin.close();
      await _pump();

      expect(f.bytes, [0, 255, 128, 3, 4]);
      expect(f.eofCount, 1);
      await closing.timeout(const Duration(seconds: 1));
    });

    test(
      'partial grants preserve queued bytes until EOF can follow them',
      () async {
        final f = _Upload(window: 0);
        addTearDown(f.dispose);
        f.session.stdin.add(Uint8List.fromList([1, 2, 3, 4, 5]));
        final closing = f.session.stdin.close();
        await _pump();
        expect(f.bytes, isEmpty);
        expect(f.eofCount, 0);

        f.grant(2);
        await _pump();
        expect(f.bytes, [1, 2]);
        expect(f.eofCount, 0);

        f.grant(3);
        await _pump();
        expect(f.bytes, [1, 2, 3, 4, 5]);
        expect(f.eofCount, 1);
        await closing.timeout(const Duration(seconds: 1));
      },
    );

    test(
      'credit arriving during a read keeps two chunks ordered and bounded',
      () async {
        final f = _Upload(window: 0, packetSize: 2);
        addTearDown(f.dispose);
        // The zero-window read is waiting for input when this grant arrives.
        f.grant(2);
        f.session.stdin.add(Uint8List.fromList([1, 2, 3]));
        f.session.stdin.add(Uint8List.fromList([4, 5, 6, 7]));
        final closing = f.session.stdin.close();
        await _pump();
        expect(f.packets, [
          [1, 2],
        ]);
        expect(f.eofCount, 0);

        f.grant(1);
        await _pump();
        expect(f.bytes, [1, 2, 3]);
        expect(f.eofCount, 0);

        f.grant(4);
        await _pump();
        expect(f.packets, [
          [1, 2],
          [3],
          [4, 5],
          [6, 7],
        ]);
        expect(f.eofCount, 1);
        await closing.timeout(const Duration(seconds: 1));
      },
    );

    test(
      'destroy cancels zero-window input and completes pending stdin close',
      () async {
        final f = _Upload(window: 0);
        addTearDown(f.dispose);
        f.session.stdin.add(Uint8List.fromList([1, 2, 3]));
        final closing = f.session.stdin.close();
        await _pump();
        expect(f.bytes, isEmpty);
        expect(f.eofCount, 0);

        f.controller.destroy();
        await f.session.done.timeout(const Duration(seconds: 1));
        await closing.timeout(const Duration(seconds: 1));
        f.grant(3);
        await _pump();
        expect(f.bytes, isEmpty);
        expect(f.eofCount, 1);
        expect(f.sent.whereType<SSH_Message_Channel_Close>(), hasLength(1));
      },
    );
  });
}

class _Upload {
  _Upload({required int window, int packetSize = 32 * 1024})
    : _credit = window {
    controller = SSHChannelController(
      localId: 1,
      localMaximumPacketSize: 32 * 1024,
      localInitialWindowSize: 1024 * 1024,
      remoteId: 42,
      remoteMaximumPacketSize: packetSize,
      remoteInitialWindowSize: window,
      sendMessage: (message) {
        if (message is SSH_Message_Channel_Data) {
          expect(message.data, isNotEmpty);
          expect(message.data.length, lessThanOrEqualTo(packetSize));
          expect(message.data.length, lessThanOrEqualTo(_credit));
          expect(eofCount, 0);
          _credit -= message.data.length;
        }
        sent.add(message);
      },
    );
    session = SSHSession(controller.channel);
    _stdout = session.stdout.listen((_) {});
    _stderr = session.stderr.listen((_) {});
  }

  late final SSHChannelController controller;
  late final SSHSession session;
  late final StreamSubscription<Uint8List> _stdout;
  late final StreamSubscription<Uint8List> _stderr;
  final sent = <SSHMessage>[];
  int _credit;

  List<List<int>> get packets => [
    for (final message in sent.whereType<SSH_Message_Channel_Data>())
      message.data.toList(),
  ];
  List<int> get bytes => [for (final packet in packets) ...packet];
  int get eofCount => sent.whereType<SSH_Message_Channel_EOF>().length;

  void grant(int bytes) {
    _credit += bytes;
    controller.handleMessage(
      SSH_Message_Channel_Window_Adjust(
        recipientChannel: controller.localId,
        bytesToAdd: bytes,
      ),
    );
  }

  Future<void> dispose() async {
    controller.destroy();
    await session.done;
    await _stdout.cancel();
    await _stderr.cancel();
  }
}

Future<void> _pump() async {
  for (var i = 0; i < 10; i++) {
    await Future<void>.delayed(Duration.zero);
  }
}
