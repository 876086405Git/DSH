import 'package:dsh_client/dsh_client.dart';
import 'package:test/test.dart';

import 'support/fake_dsh.dart';

void main() {
  late FakeDsh host;
  setUp(() async => host = await FakeDsh.start());
  tearDown(() async => host.close());

  Future<DshClient> connect() async {
    final client = await DshClient.connect(baseUri: host.baseUri, token: FakeDsh.token);
    addTearDown(client.close);
    return client;
  }

  test('state is session-scoped; a null selection is local execution', () async {
    host.handlers['execHostOption/state'] = (args) {
      expect(args, {'sessionId': 's1'});
      return {
        'ok': true,
        'value': {
          'hosts': [
            {'handle': 'ssh:work', 'displayName': '工作主机'},
            {'handle': 'ssh:lab', 'displayName': '实验室'},
          ],
          'selection': null,
        },
      };
    };
    final client = await connect();
    final state = (await client.execHostState('s1'))!;
    expect(state.hosts.map((e) => e.handle), ['ssh:work', 'ssh:lab']);
    expect(state.hosts.first.displayName, '工作主机');
    expect(state.selection, isNull);
    host.handlers['execHostOption/state'] = (_) => {
      'ok': true,
      'value': {
        'hosts': [],
        'selection': {'host': 'ssh:old', 'cwd': '/work'},
      },
    };
    expect((await client.execHostState('s1'))!.selection!.host, 'ssh:old');
  });

  test('directory browsing preserves execution-host path syntax and omissions', () async {
    var count = 0;
    host.handlers['execHostOption/listDirectories'] = (args) {
      expect(args, count++ == 0 ? {'handle': 'ssh:work'} : {'handle': 'ssh:work', 'path': r'C:\Users\person'});
      return {
        'ok': true,
        'value': {
          'path': r'C:\Users\person',
          'root': r'C:\',
          'home': r'C:\Users\person',
          'crumbs': [
            {'name': r'C:\', 'path': r'C:\', 'hidden': false},
          ],
          'directories': [
            {'name': '.private', 'path': r'C:\Users\person\.private', 'hidden': true},
          ],
          'truncated': true,
        },
      };
    };
    final client = await connect();
    final home = await client.listExecHostDirectories('ssh:work');
    expect(home.root, r'C:\');
    expect(home.home, r'C:\Users\person');
    expect(home.path, r'C:\Users\person');
    expect(home.crumbs.single.path, r'C:\');
    expect(home.directories.single.hidden, isTrue);
    expect(home.truncated, isTrue);
    await client.listExecHostDirectories('ssh:work', path: home.path);
  });

  test('writes use Host commit results and exact selection arguments', () async {
    host.handlers['execHostOption/setSelection'] = (args) {
      expect(args, {'sessionId': 's1', 'handle': 'ssh:work', 'cwd': '/home/me/link'});
      return {
        'ok': true,
        'value': {'host': 'ssh:work', 'cwd': '/srv/project'},
      };
    };
    host.handlers['execHostOption/clearSelection'] = (args) {
      expect(args, {'sessionId': 's1'});
      return {'ok': true};
    };
    final client = await connect();
    final selection = await client.setExecHostSelection('s1', handle: 'ssh:work', cwd: '/home/me/link');
    expect(selection.cwd, '/srv/project');
    await client.clearExecHostSelection('s1');
    expect(host.rpcCalls, hasLength(2));
  });

  test('old endpoints return null only on exact absence', () async {
    final client = await connect();
    expect(await client.execHostState('s1'), isNull);
    host.handlers['execHostOption/state'] = (_) =>
        _error('gateway/invocation-unavailable', {'endpoint': 'execHostOption/state'});
    expect(await client.execHostState('s1'), isNull);
    host.handlers['execHostOption/state'] = (_) =>
        _error('gateway/invocation-unavailable', {'endpoint': 'session/get'});
    await expectLater(client.execHostState('s1'), throwsA(isA<DshRemoteException>()));
    for (final code in ['METHOD_NOT_ALLOWED', 'execHostOption/unavailable', 'gateway/service-unavailable']) {
      host.handlers['execHostOption/state'] = (_) =>
          _error(code, {'host': 'ssh:work', 'reason': 'sshHostKeyUntrusted'});
      await expectLater(
        client.execHostState('s1'),
        throwsA(isA<DshRemoteException>().having((e) => e.code, 'code', code)),
      );
    }
  });

  test('selection and directory refusals preserve recovery details', () async {
    final client = await connect();
    host.handlers['execHostOption/setSelection'] = (_) =>
        _error('execHostOption/refused', {'host': 'ssh:work', 'reason': 'sessionLocked'});
    await expectLater(
      client.setExecHostSelection('s1', handle: 'ssh:work', cwd: '/work'),
      throwsA(isA<DshRemoteException>().having((e) => e.details['reason'], 'reason', 'sessionLocked')),
    );
    host.handlers['execHostOption/listDirectories'] = (_) =>
        _error('execHostOption/not-a-directory', {'path': '/work/file', 'parent': '/work'});
    await expectLater(
      client.listExecHostDirectories('ssh:work', path: '/work/file'),
      throwsA(isA<DshRemoteException>().having((e) => e.details['parent'], 'parent', '/work')),
    );
    host.handlers['execHostOption/state'] = (_) => {
      'ok': true,
      'value': {'selection': null},
    };
    await expectLater(client.execHostState('s1'), throwsA(isA<FormatException>()));
  });

  test('a known carrier restriction hides the option without making calls', () async {
    final client = DshClient.withCarrier(_DeniedCarrier());
    addTearDown(client.close);
    expect(await client.execHostState('s1'), isNull);
  });
}

Map<String, Object?> _error(String code, Map<String, Object?> details) => {
  'ok': false,
  'error': {'code': code, 'message': 'refused', 'details': details},
};

class _DeniedCarrier extends DshCarrier {
  @override
  String get kind => 'remote-relay';
  @override
  DshTracer? get tracer => null;
  @override
  bool allowsEndpoint(String endpoint) => false;
  @override
  Future<RpcResult> call(String endpoint, Map<String, Object?> args, {Duration? timeout}) async =>
      throw StateError('unexpected call');
  @override
  Future<DshMuxLink> openLink(MuxOptions options) async => throw StateError('unexpected stream');
  @override
  Future<void> close() async {}
}
