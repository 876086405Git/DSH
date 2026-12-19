// `dsh/root` / `dsh/root/events` against the wire of RootPlugin.kt:
// method names, argument keys, reply fields and error codes.

import 'dart:async';

import 'package:dsh_app/root/root_channel.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const methods = MethodChannel('dsh/root');
  const channel = RootChannel();
  final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  late List<MethodCall> calls;

  void answer(Future<Object?> Function(MethodCall call) handler) {
    calls = [];
    messenger.setMockMethodCallHandler(methods, (call) {
      calls.add(call);
      return handler(call);
    });
    addTearDown(() => messenger.setMockMethodCallHandler(methods, null));
  }

  test('status parses every field RootController.status() sends', () async {
    answer((call) async => gateMap(authorized: true, bridgeEnabled: true, policy: 'timedSession', sessionExpiresAt: 1700000900000, activePtyCount: 2, revision: 7));
    final status = (await channel.status())!;
    expect(calls.single.method, 'status');
    expect(status.unlocked, isTrue);
    expect(status.providers, ['@acme/dsh-root']);
    expect(status.revision, 7);
    expect(status.authorized, isTrue);
    expect(status.bridgeEnabled, isTrue);
    expect(status.bridgeListening, isTrue);
    expect(status.policy, RootApprovalPolicy.timedSession);
    expect(status.sessionExpiresAt, DateTime.fromMillisecondsSinceEpoch(1700000900000));
    expect(status.activePtyCount, 2);
    expect(status.ptyHelperAvailable, isTrue);
    expect(status.audit.single.method, 'root.exec');
    expect(status.audit.single.outcome, 'allowed');
  });

  test('a locked or unknown gate stays locked; a missing native side answers null', () async {
    answer((call) async => {'unlocked': 'yes', 'policy': 'bogus', 'reasonCode': 'safe mode!'});
    final odd = (await channel.refreshGate())!;
    expect(calls.single.method, 'refreshGate');
    expect(odd.unlocked, isFalse);
    expect(odd.policy, RootApprovalPolicy.askEveryTime);
    expect(odd.reasonCode, isNull);
    answer((call) async => throw MissingPluginException());
    expect(await channel.status(), isNull);
    answer((call) async => throw PlatformException(code: 'rootError'));
    expect(await channel.refreshGate(), isNull);
  });

  test('actions send the argument keys RootPlugin.kt reads and surface stable codes', () async {
    answer((call) async => switch (call.method) {
      'authorize' => {'ok': false, 'errorCode': 'denied', 'status': gateMap()},
      'setBridgeEnabled' => {'ok': true, 'errorCode': null, 'status': gateMap(bridgeEnabled: true)},
      'setPolicy' => {'ok': false, 'errorCode': 'rootPluginRequired', 'status': gateMap(unlocked: false)},
      _ => {'ok': true, 'status': gateMap()},
    });
    final authorized = await channel.authorize();
    expect(authorized.ok, isFalse);
    expect(authorized.errorCode, 'denied');
    expect(authorized.status?.unlocked, isTrue);
    final bridge = await channel.setBridgeEnabled(true);
    expect(calls.last.arguments, {'enabled': true});
    expect(bridge.status?.bridgeEnabled, isTrue);
    final policy = await channel.setPolicy(RootApprovalPolicy.timedSession, ttl: const Duration(minutes: 5));
    expect(calls.last.arguments, {'policy': 'timedSession', 'ttlMs': 300000});
    expect(policy.errorCode, 'rootPluginRequired');
    await channel.setPolicy(RootApprovalPolicy.askForWrites);
    expect(calls.last.arguments, {'policy': 'askForWrites'});
    expect((await channel.revokeAll()).ok, isTrue);
    expect(calls.map((c) => c.method), ['authorize', 'setBridgeEnabled', 'setPolicy', 'setPolicy', 'revokeAll']);
    answer((call) async => throw PlatformException(code: 'invalidArguments', message: 'raw native text'));
    expect((await channel.revokeAll()).errorCode, 'invalidArguments');
    answer((call) async => throw MissingPluginException());
    expect((await channel.authorize()).errorCode, 'nativeUnavailable');
  });

  test('pty calls carry id, size, shell, cwd and data under the Kotlin keys', () async {
    answer((call) async => switch (call.method) {
      'ptyCreate' => ptyInfo('t1'),
      'ptyAttach' => {'attachmentId': 'a1', 'sequence': 0, 'snapshot': Uint8List(0), 'info': ptyInfo('t1'), 'writable': true},
      'ptyShells' || 'ptyList' => [ptyInfo('t1')],
      'ptyEnvironment' => {'cwd': '/data/local/tmp'},
      _ => true,
    });
    await channel.ptyCreate('t1', cols: 90, rows: 30, shellPath: '/system/bin/sh');
    expect(calls.last.arguments, {'id': 't1', 'cols': 90, 'rows': 30, 'shellPath': '/system/bin/sh'});
    await channel.ptyWrite('t1', 'ls\r');
    expect(calls.last.arguments, {'id': 't1', 'data': 'ls\r'});
    await channel.ptyResize('t1', 100, 40);
    expect(calls.last.arguments, {'id': 't1', 'cols': 100, 'rows': 40});
    await channel.ptySignal('t1', 2);
    expect(calls.last.arguments, {'id': 't1', 'signal': 2});
    await channel.ptyRename('t1', 'logs');
    expect(calls.last.arguments, {'id': 't1', 'title': 'logs'});
    await channel.ptyDetach('t1', 'a1');
    expect(calls.last.arguments, {'id': 't1', 'attachmentId': 'a1'});
    expect((await channel.ptyAttach('t1'))['attachmentId'], 'a1');
    for (final method in ['ptyRetain', 'ptyClose']) {
      method == 'ptyRetain' ? await channel.ptyRetain('t1') : await channel.ptyClose('t1');
      expect(calls.last.arguments, {'id': 't1'});
    }
    expect(await channel.ptyList(), hasLength(1));
    expect((await channel.ptyEnvironment())['cwd'], '/data/local/tmp');
    answer((call) async => throw PlatformException(code: 'maxPtysReached'));
    await expectLater(channel.ptyCreate('t2', cols: 80, rows: 24), throwsA(isA<PlatformException>()));
  });

  test('events: one native subscription shared by every listener', () async {
    final sink = StreamController<Object?>();
    var listens = 0;
    messenger.setMockStreamHandler(
      const EventChannel('dsh/root/events'),
      MockStreamHandler.inline(
        onListen: (_, events) {
          listens++;
          sink.stream.listen(events.success);
        },
      ),
    );
    addTearDown(() => messenger.setMockStreamHandler(const EventChannel('dsh/root/events'), null));
    final a = <Map<Object?, Object?>>[];
    final b = <Map<Object?, Object?>>[];
    final subA = channel.events.listen(a.add);
    final subB = channel.events.listen(b.add);
    sink.add({'kind': 'gate', ...gateMap()});
    sink.add('not a map');
    await pumpEventQueue();
    expect(listens, 1);
    expect(a.single['kind'], 'gate');
    expect(b.single['kind'], 'gate');
    await subA.cancel();
    await subB.cancel();
    await sink.close();
  });
}
