// NativeRootTerminalBackend: native PTY frames through the real
// TerminalAttachment checks (order, acks, UTF-8 across batches, revocation).

import 'dart:async';
import 'dart:convert';

import 'package:dsh_app/root/root_terminal_backend.dart';
import 'package:dsh_app/state/android_features.dart';
import 'package:dsh_app/state/plugins_state.dart' show localSafeModeProvider;
import 'package:dsh_app/state/root_state.dart';
import 'package:dsh_app/state/terminal_state.dart';
import 'package:dsh_client/dsh_client.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support.dart';

Map<Object?, Object?> _output(int sequence, List<int> bytes, {String attachmentId = 'a1'}) => {
  'kind': 'pty',
  'type': 'output',
  'id': 't1',
  'attachmentId': attachmentId,
  'sequence': sequence,
  'bytes': Uint8List.fromList(bytes),
};

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late FakeRootChannel channel;
  late NativeRootTerminalBackend backend;

  setUp(() {
    channel = FakeRootChannel()
      ..attachReply = {
        'attachmentId': 'a1',
        'sequence': 2,
        'snapshot': Uint8List.fromList(utf8.encode('# ')),
        'info': ptyInfo('t1'),
        'writable': true,
      };
    backend = NativeRootTerminalBackend(channel, supported: true);
  });

  test('snapshot, then only this attachment\'s newer output; split code points join', () async {
    final attachment = backend.attach('t1', TerminalEnvironment.defaults);
    final frames = <TerminalFrame>[];
    final sub = attachment.frames.listen(frames.add);
    await pumpEventQueue();
    final snapshot = frames.single as TerminalSnapshot;
    expect(snapshot.screen, '# ');
    expect(snapshot.sequence, 2);
    expect(snapshot.info.title, 'root@sh');
    expect(attachment.writable, isTrue);

    final han = utf8.encode('中');
    channel
      ..emit(_output(2, utf8.encode('stale')))
      ..emit(_output(3, utf8.encode('other'), attachmentId: 'old'))
      ..emit(_output(3, han.sublist(0, 2)))
      ..emit(_output(4, han.sublist(2)))
      ..emit({'kind': 'pty', 'type': 'output', 'id': 't2', 'attachmentId': 'a1', 'sequence': 5, 'bytes': Uint8List(1)});
    await pumpEventQueue();
    expect([for (final f in frames.whereType<TerminalOutput>()) f.data], ['', '中']);
    await sub.cancel();
  });

  test('output that raced the attach reply is kept, in order', () async {
    channel.attachGate = Completer<void>();
    final attachment = backend.attach('t1', TerminalEnvironment.defaults);
    final frames = <TerminalFrame>[];
    final sub = attachment.frames.listen(frames.add, onError: (Object e) => fail('$e'));
    await pumpEventQueue();
    channel
      ..emit(_output(2, utf8.encode('already in snapshot')))
      ..emit(_output(3, utf8.encode('ls\r\n')));
    await pumpEventQueue();
    expect(frames, isEmpty);
    channel.attachGate!.complete();
    await pumpEventQueue();
    expect(frames.first, isA<TerminalSnapshot>());
    expect([for (final f in frames.whereType<TerminalOutput>()) f.data], ['ls\r\n']);
    await sub.cancel();
  });

  test('writes go out in order and are acknowledged; a refused write drops input', () async {
    final attachment = backend.attach('t1', TerminalEnvironment.defaults);
    final acks = <TerminalAck>[];
    final sub = attachment.frames.listen((f) {
      if (f is TerminalAck) acks.add(f);
    });
    await pumpEventQueue();
    attachment.write('l');
    attachment.write('s');
    attachment.resize(100, 30);
    await pumpEventQueue();
    expect(channel.writes, ['l', 's']);
    expect(channel.calls, contains('ptyResize:100 x 30'));
    expect([for (final a in acks) a.sequence], [1, 2, 3]);
    expect(acks.every((a) => a.refusal == null), isTrue);
    channel.writeOk = false;
    attachment.write('x');
    await pumpEventQueue();
    expect(acks.last.refusal, 'not-running');
    expect(attachment.writable, isFalse);
    await sub.cancel();
  });

  test('a native close (revocation included) ends the attachment; detaching tells the native side', () async {
    final attachment = backend.attach('t1', TerminalEnvironment.defaults);
    var done = false;
    final frames = <TerminalFrame>[];
    attachment.frames.listen(frames.add, onDone: () => done = true);
    await pumpEventQueue();
    channel
      ..emit({'kind': 'pty', 'type': 'state', 'id': 't1', 'info': ptyInfo('t1', state: 'exited', error: 'revoked'), 'writable': false, 'reason': 'revoked'})
      ..emit({'kind': 'pty', 'type': 'closed', 'id': 't1', 'reason': 'revoked'});
    await pumpEventQueue();
    final status = frames.whereType<TerminalStatus>().single;
    expect(status.info.running, isFalse);
    expect(status.info.error, 'revoked');
    expect(done, isTrue);
    expect(channel.calls, contains('ptyDetach:t1:a1'));
  });

  test('native codes map onto the workspace\'s terminal codes', () async {
    channel.createError = PlatformException(code: 'maxPtysReached');
    await expectLater(
      backend.create('t9', cols: 80, rows: 24),
      throwsA(isA<DshRemoteException>().having((e) => e.code, 'code', 'terminal/limit-reached')),
    );
    channel.createError = PlatformException(code: 'denied');
    await expectLater(
      backend.create('t9', cols: 80, rows: 24),
      throwsA(isA<DshRemoteException>().having((e) => e.code, 'code', 'root/denied')),
    );
    channel.attachReply = const {};
    final attachment = backend.attach('gone', TerminalEnvironment.defaults);
    await expectLater(
      attachment.frames,
      emitsError(isA<DshRemoteException>().having((e) => e.code, 'code', 'terminal/unavailable')),
    );
  });

  test('the backend for the Root owner exists only while Root is unlocked on Android', () async {
    ProviderContainer make(String os, bool unlocked) {
      final c = ProviderContainer(
        overrides: [
          operatingSystemProvider.overrideWithValue(os),
          localSafeModeProvider.overrideWithValue(false),
          rootChannelProvider.overrideWithValue(channel),
        ],
      );
      addTearDown(c.dispose);
      c.read(localRootStateProvider.notifier).apply(RootGateStatus.fromMap(gateMap(unlocked: unlocked)));
      return c;
    }

    TerminalBackend? backendOf(ProviderContainer c) {
      final sub = c.listen(terminalBackendProvider(rootTerminalOwner), (_, _) {});
      addTearDown(sub.close);
      return sub.read();
    }

    expect(backendOf(make('android', true))?.supported, isTrue);
    expect(backendOf(make('android', false))?.supported, isFalse);
    expect(backendOf(make('linux', true))?.supported, isFalse);
    expect(backendOf(make('android', true)), isA<NativeRootTerminalBackend>());
  });
}
