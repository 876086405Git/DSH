import 'dart:async';
import 'dart:io';

import 'package:dsh_app/remote/ssh/local_forward.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/fake_ssh.dart';

class _Blocked extends FakeChannel {
  final first = Completer<void>();
  final credit = Completer<void>();
  final second = Completer<void>();

  @override
  Future<void> write(List<int> bytes) async {
    if (!first.isCompleted) {
      first.complete();
      await credit.future;
    } else if (!second.isCompleted) {
      second.complete();
    }
  }
}

class _FailingWrite extends FakeChannel {
  final written = Completer<void>();

  @override
  Future<void> write(List<int> bytes) async {
    if (!written.isCompleted) written.complete();
    throw const SocketException('tunnel broken');
  }
}

void main() {
  test('a stalled tunnel stops reading TCP and can be dropped while paused', () async {
    for (final drop in [false, true]) {
      final channel = _Blocked();
      final forward = await LocalForwarder.bind(() async => channel);
      addTearDown(forward.close);
      final socket = await Socket.connect(InternetAddress.loopbackIPv4, forward.port);
      addTearDown(socket.destroy);
      socket.add([1]);
      await channel.first.future;
      socket.add([2]);
      await socket.flush();
      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(channel.second.isCompleted, isFalse);
      if (drop) forward.dropConnections();
      channel.credit.complete();
      if (drop) {
        await Future<void>.delayed(Duration.zero);
        expect(channel.destroyed, isTrue);
        expect(channel.second.isCompleted, isFalse);
      } else {
        await channel.second.future.timeout(const Duration(seconds: 2));
      }
    }
  });

  test('a failing tunnel write tears down the pair cleanly', () async {
    final channel = _FailingWrite();
    final forward = await LocalForwarder.bind(() async => channel);
    addTearDown(forward.close);
    final socket = await Socket.connect(InternetAddress.loopbackIPv4, forward.port);
    addTearDown(socket.destroy);
    socket.add([1, 2, 3]);
    await channel.written.future;
    await Future<void>.delayed(const Duration(milliseconds: 50));
    expect(channel.destroyed, isTrue);
    expect(forward.activeConnections, 0);
  });
}
