import 'dart:async';

import 'package:dsh_client/dsh_client.dart';
import 'package:dsh_remote/src/carrier/tunnel_carrier.dart';
import 'package:dsh_remote/src/channel/rpc_client.dart';
import 'package:dsh_remote/src/channel/secure_channel.dart';
import 'package:test/test.dart';

void main() {
  for (final (version, models, office) in <(String?, bool, bool)>[
    (null, false, false),
    ('unknown', false, false),
    ('0.2.1-rc.2', false, false),
    ('0.2.2-rc.1', false, false),
    ('0.2.2-rc.2', false, true),
    ('0.2.2-rc.5', false, true),
    ('0.2.2', false, true),
    ('0.2.3-alpha.3', false, true),
    ('0.2.3-alpha.4', true, true),
    ('0.3.0-alpha.1+custom', true, true),
    ('0.3.0', true, true),
  ]) {
    test('fresh unary calls select available endpoints on $version', () async {
      final catalog = models ? 'models/catalog' : 'session/modelCatalog';
      final initialize = models ? 'models/initializeDefaultModel' : 'session/initializeDefaultModel';
      final render = office ? 'officeKit/render' : 'officeToPdf/render';
      final host = _Rpc({catalog, initialize, render});
      var opened = 0;
      final carrier = RemoteTunnelCarrier(
        hostId: 'host',
        open: (_) async {
          opened++;
          return RemoteHostSession(rpc: host, capabilities: [], harnessVersion: version);
        },
      );
      addTearDown(carrier.close);
      expect(carrier.hostVersion, isNull);
      final rpc = DshRpc(carrier);
      await rpc.call('models/catalog');
      await rpc.call('models/initializeDefaultModel');
      final args = {'workspaceFileScopeId': 'workspace', 'path': '/report.docx', 'priority': 'foreground'};
      await rpc.call('officeKit/render', args, const Duration(minutes: 3));
      expect(opened, 1);
      expect(host.calls.map((call) => call.$2['endpoint']), [catalog, initialize, render]);
      expect(host.calls.last.$2['payload'], {'args': args});
      expect(host.calls.last.$3, const Duration(minutes: 3));
    });
  }

  test('reconnection selects the newly authenticated Host version', () async {
    final old = _Rpc({'session/modelCatalog'});
    final current = _Rpc({'models/catalog'});
    var opened = 0;
    final carrier = RemoteTunnelCarrier(
      hostId: 'host',
      open: (_) async => ++opened == 1
          ? RemoteHostSession(rpc: old, capabilities: [], harnessVersion: '0.2.2-rc.1')
          : RemoteHostSession(rpc: current, capabilities: [], harnessVersion: '0.3.0-alpha.1'),
    );
    addTearDown(carrier.close);
    await DshRpc(carrier).call('models/catalog');
    carrier.reconnect();
    await DshRpc(carrier).call('models/catalog');
    expect(opened, 2);
    expect(old.calls.single.$2['endpoint'], 'session/modelCatalog');
    expect(current.calls.single.$2['endpoint'], 'models/catalog');
  });

  for (final (version, endpoint) in [
    ('0.2.2-rc.1', 'officeToPdf/generation'),
    ('0.3.0-alpha.1', 'officeKit/generation'),
  ]) {
    test('Office generation stream uses the $version namespace', () async {
      final host = _Rpc({endpoint});
      final carrier = RemoteTunnelCarrier(
        hostId: 'host',
        open: (_) async => RemoteHostSession(rpc: host, capabilities: [], harnessVersion: version),
      );
      addTearDown(carrier.close);
      final link = await carrier.openLink(const MuxOptions());
      final frames = <Map<String, Object?>>[];
      link.start(onFrame: frames.add, onLost: (_, _) {});
      link.open('generation', 'officeKit/generation', {'args': <String, Object?>{}});
      await Future<void>.delayed(Duration.zero);
      expect(host.calls.single.$1, 'harness.remote.stream.open');
      expect(host.calls.single.$2['endpoint'], endpoint);
      expect(frames, isEmpty);
      await link.close(1000, 'test finished');
    });
  }

  test('Host refusal is preserved without retrying a different endpoint', () async {
    final host = _Rpc({});
    final carrier = RemoteTunnelCarrier(
      hostId: 'host',
      open: (_) async => RemoteHostSession(rpc: host, capabilities: [], harnessVersion: '0.3.0-alpha.1'),
    );
    addTearDown(carrier.close);
    await expectLater(
      DshRpc(carrier).call('models/initializeDefaultModel'),
      throwsA(isA<DshRemoteException>().having((e) => e.code, 'code', 'METHOD_NOT_ALLOWED')),
    );
    expect(host.calls, hasLength(1));
    expect(host.calls.single.$2['endpoint'], 'models/initializeDefaultModel');
  });

  test('user interrupt keeps its child-only arguments', () async {
    final host = _Rpc({'subagents/interruptByUser'});
    final carrier = RemoteTunnelCarrier(
      hostId: 'host',
      open: (_) async => RemoteHostSession(rpc: host, capabilities: [], harnessVersion: '0.3.0-alpha.1'),
    );
    addTearDown(carrier.close);
    await DshRpc(carrier).call('subagents/interruptByUser', {'childSessionId': 'child'});
    expect(host.calls.single.$2, {
      'endpoint': 'subagents/interruptByUser',
      'payload': {
        'args': {'childSessionId': 'child'},
      },
    });
  });
}

class _Rpc implements RemoteRpcClient {
  _Rpc(this.allowed);

  final Set<String> allowed;
  final calls = <(String, Map<String, Object?>, Duration?)>[];
  final _done = Completer<SecureChannelClosed>();
  final _events = StreamController<RemoteEvent>.broadcast();

  @override
  Future<SecureChannelClosed> get done => _done.future;
  @override
  Stream<RemoteEvent> get events => _events.stream;
  @override
  bool get isClosed => _done.isCompleted;

  @override
  Future<Object?> call(String method, Object? params, {Duration? timeout}) async {
    final request = params! as Map<String, Object?>;
    calls.add((method, request, timeout));
    if (!allowed.contains(request['endpoint'])) {
      throw const RemoteRpcException('METHOD_NOT_ALLOWED', 'This Host does not expose the endpoint.');
    }
    return {'ok': true, 'value': <String, Object?>{}};
  }

  @override
  Future<void> close() async {
    if (isClosed) return;
    _done.complete(const SecureChannelClosed('CLIENT_CLOSED', 'test finished', retryable: false));
    await _events.close();
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
