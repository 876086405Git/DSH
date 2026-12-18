// Agent CLI scan contract v1: extended AgentBackendInfo fields, WSL snapshot
// models, mode/wsl query params, backend-path-set and scanWsl settings.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:dsh_client/dsh_client.dart';
import 'package:test/test.dart';

class _Socket extends StreamView<dynamic> implements WebSocket {
  _Socket() : this._(StreamController<dynamic>(sync: true));
  _Socket._(this.incoming) : super(incoming.stream);
  final StreamController<dynamic> incoming;
  final sent = <Map<String, Object?>>[];
  Object? result;
  void push(Map<String, Object?> frame) => incoming.add(jsonEncode(frame));
  @override
  void add(dynamic data) {
    final request = jsonDecode(data as String) as Map<String, Object?>;
    sent.add(request);
    push({'id': request['id'], 'ok': true, 'result': result});
  }

  @override
  Future<void> close([int? code, String? reason]) => incoming.close();
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _RemoteCarrier extends DshCarrier {
  _RemoteCarrier(this.onCall);
  final Object? Function(String endpoint, Map<String, Object?> args) onCall;

  @override
  String get kind => 'fake-remote-scan';

  @override
  DshTracer? get tracer => null;

  @override
  Future<RpcResult> call(String endpoint, Map<String, Object?> args, {Duration? timeout}) async =>
      RpcOk(onCall(endpoint, args));

  @override
  Future<DshMuxLink> openLink(MuxOptions options) => Completer<DshMuxLink>().future;

  @override
  Future<void> close() async {}
}

void main() {
  test('AgentBackendInfo parses v1 scan fields, getters, WSL matches and summary roundtrip', () {
    final full = AgentBackendInfo.fromJson({
      'id': 'claude',
      'label': 'Claude Code',
      'kind': 'native',
      'installed': false,
      'version': '2.1.346',
      'hint': 'install sdk',
      'install': {'kind': 'claude-sdk', 'version': '0.3.346'},
      'status': 'needs-component',
      'executablePath': r'C:\Users\dev\.local\bin\claude.exe',
      'source': 'local-bin',
      'offPath': true,
      'diagnostic': 'SDK missing',
      'overridePath': r'C:\custom\claude.exe',
      'cliFound': true,
      'wslMatches': [
        {
          'distro': 'Ubuntu',
          'executablePath': '/home/dev/.local/bin/claude',
          'version': '2.1.346',
          'source': 'local-bin',
          'state': 'running',
        },
        {
          'distro': 'Debian',
          'executablePath': '/usr/local/bin/claude',
          'state': 'asleep',
        },
      ],
    });
    expect(full.effectiveStatus, 'needs-component');
    expect(full.isNeedsComponent, isTrue);
    expect(full.isReady, isFalse);
    expect(full.isBroken, isFalse);
    expect(full.isChecking, isFalse);
    expect(full.cliFound, isTrue);
    expect(full.executablePath, r'C:\Users\dev\.local\bin\claude.exe');
    expect(full.source, 'local-bin');
    expect(full.offPath, isTrue);
    expect(full.diagnostic, 'SDK missing');
    expect(full.overridePath, r'C:\custom\claude.exe');
    expect(full.hasWslMatches, isTrue);
    expect(full.wslMatches.length, 2);
    expect((full.wslMatches[0].distro, full.wslMatches[0].isRunning, full.wslMatches[0].version),
        ('Ubuntu', true, '2.1.346'));
    expect((full.wslMatches[1].distro, full.wslMatches[1].isAsleep, full.wslMatches[1].version),
        ('Debian', true, null));

    final roundtrip = AgentBackendInfo.fromJson(full.toSummaryJson());
    expect(roundtrip.id, full.id);
    expect(roundtrip.status, full.status);
    expect(roundtrip.executablePath, full.executablePath);
    expect(roundtrip.source, full.source);
    expect(roundtrip.offPath, full.offPath);
    expect(roundtrip.overridePath, full.overridePath);
    expect(roundtrip.wslMatches.length, 2);
  });

  test('AgentBackendInfo stays compatible with legacy Hosts omitting status and WSL fields', () {
    final legacyClaudeWithCli = AgentBackendInfo.fromJson({
      'id': 'claude',
      'label': 'Claude Code',
      'kind': 'native',
      'installed': false,
      'version': '2.1.346',
      'install': {'kind': 'claude-sdk', 'version': '0.3.346'},
    });
    expect(legacyClaudeWithCli.status, isNull);
    expect(legacyClaudeWithCli.cliFound, isTrue);
    expect(legacyClaudeWithCli.isNeedsComponent, isTrue);
    expect(legacyClaudeWithCli.wslMatches, isEmpty);

    final legacyAbsent = AgentBackendInfo.fromJson({
      'id': 'codex',
      'label': 'Codex',
      'kind': 'native',
      'installed': false,
      'install': {'kind': 'npm-global', 'version': '0.177.4'},
    });
    expect(legacyAbsent.cliFound, isFalse);
    expect(legacyAbsent.isNotInstalled, isTrue);

    final broken = AgentBackendInfo.fromJson({
      'id': 'codex',
      'label': 'Codex',
      'kind': 'native',
      'installed': false,
      'status': 'broken',
      'executablePath': r'C:\tools\codex.cmd',
      'diagnostic': 'node not found',
    });
    expect(broken.isBroken, isTrue);
    expect(broken.cliFound, isTrue);

    final checking = AgentBackendInfo.fromJson({
      'id': 'acp:gemini',
      'label': 'Gemini CLI',
      'kind': 'acp',
      'installed': false,
      'status': 'checking',
      'executablePath': r'C:\Users\dev\AppData\Roaming\npm\gemini.cmd',
      'source': 'npm',
    });
    expect(checking.isChecking, isTrue);
    expect(checking.cliFound, isTrue);
  });

  test('AgentBackendsSnapshot parses optional WSL snapshot and strips live sessions in summary', () {
    final legacy = AgentBackendsSnapshot.fromJson({'backends': const <Object?>[], 'live': const <Object?>[]});
    expect(legacy.wsl, isNull);

    final snapshot = AgentBackendsSnapshot.fromJson({
      'backends': [
        {'id': 'claude', 'label': 'Claude Code', 'kind': 'native', 'installed': true, 'status': 'ready'},
      ],
      'live': [
        {'key': 'claude/s1', 'backendId': 'claude', 'sessionId': 's1', 'cwd': '/w', 'status': 'running'},
      ],
      'wsl': {
        'available': true,
        'enabled': true,
        'distros': [
          {
            'name': 'Ubuntu',
            'state': 'running',
            'probedAt': 1734500000000,
            'clis': [
              {
                'backendId': 'claude',
                'command': 'claude',
                'executablePath': '/home/dev/.local/bin/claude',
                'version': '2.1.346',
                'source': 'local-bin',
              },
            ],
          },
          {
            'name': 'Arch',
            'state': 'asleep',
            'clis': const <Object?>[],
          },
        ],
      },
    });
    final wsl = snapshot.wsl!;
    expect((wsl.available, wsl.enabled, wsl.hasRunningDistros, wsl.hasClis), (true, true, true, true));
    expect(wsl.distros.length, 2);
    expect(wsl.distros[0].isRunning, isTrue);
    expect(wsl.distros[0].probedAt, DateTime.fromMillisecondsSinceEpoch(1734500000000));
    expect(wsl.distros[0].clis.single.backendId, 'claude');
    expect(wsl.distros[1].isAsleep, isTrue);

    final summary = AgentBackendsSnapshot.fromJson(snapshot.toSummaryJson());
    expect(summary.live, isEmpty);
    expect(summary.backends.single.id, 'claude');
    expect(summary.wsl?.distros.length, 2);
  });

  test('agentBackends passes mode and wsl over HTTP and Remote carriers', () async {
    final queries = <Map<String, String>>[];
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    server.listen((req) {
      queries.add(Map<String, String>.from(req.uri.queryParameters));
      req.response
        ..statusCode = 200
        ..headers.contentType = ContentType.json
        ..write(jsonEncode({
          'v': 1,
          'backends': [
            {'id': 'codex', 'label': 'Codex', 'kind': 'native', 'installed': false, 'status': 'checking'},
          ],
          'live': const <Object?>[],
          'wsl': {'available': false, 'enabled': false, 'distros': const <Object?>[]},
        }))
        ..close();
    });

    final httpClient = DshClient(DshConnection(Uri.parse('http://127.0.0.1:${server.port}')));
    addTearDown(httpClient.close);
    final fast = await httpClient.agentBackends(lang: 'en', refresh: true, mode: 'fast', wsl: false, only: ['codex']);
    expect(fast.backends.single.isChecking, isTrue);
    expect(fast.wsl?.available, isFalse);
    expect(queries.single, {
      'lang': 'en',
      'refresh': '1',
      'only': '["codex"]',
      'mode': 'fast',
      'wsl': '0',
    });

    final remoteCalls = <Map<String, Object?>>[];
    final carrier = _RemoteCarrier((endpoint, args) {
      expect(endpoint, agentBackendsCallEndpoint);
      final req = (args['request']! as Map).cast<String, Object?>();
      remoteCalls.add(req);
      if (req['op'] == 'backend-path-set') {
        return {
          'ok': true,
          'result': {
            'backend': req['backend'],
            'overridePath': req['path'],
            'item': {
              'id': req['backend'],
              'label': 'Codex',
              'kind': 'native',
              'installed': true,
              'status': 'ready',
              'executablePath': req['path'],
              'overridePath': req['path'],
              'source': 'override',
            },
          },
        };
      }
      if (req['op'] == 'settings') {
        return {
          'ok': true,
          'result': {'idleMinutes': 30, 'maxLive': 4, 'scanWsl': req['scanWsl']},
        };
      }
      return {
        'ok': true,
        'result': {'backends': const <Object?>[], 'live': const <Object?>[]},
      };
    });
    final remoteClient = DshClient.withCarrier(carrier);
    addTearDown(remoteClient.close);

    await remoteClient.agentBackends(lang: 'zh', refresh: false, mode: 'full', wsl: true, only: ['claude']);
    final setPath = await remoteClient.setAgentBackendPath('codex', r'D:\bin\codex.exe');
    expect(setPath.backend, 'codex');
    expect(setPath.overridePath, r'D:\bin\codex.exe');
    expect(setPath.item?.source, 'override');

    final cleared = await remoteClient.setAgentBackendPath('codex', null);
    expect(cleared.overridePath, isNull);

    final wslSettings = await remoteClient.setAgentHostScanWsl(false);
    expect(wslSettings.scanWsl, isFalse);

    expect(remoteCalls, [
      {'op': 'list', 'lang': 'zh', 'refresh': false, 'only': ['claude'], 'mode': 'full', 'wsl': true},
      {'op': 'backend-path-set', 'backend': 'codex', 'path': r'D:\bin\codex.exe'},
      {'op': 'backend-path-set', 'backend': 'codex', 'path': null},
      {'op': 'settings', 'scanWsl': false},
    ]);
  });

  test('AgentChannel sends list mode/wsl, backend-path-set and settings scanWsl', () async {
    final socket = _Socket();
    final channel = AgentChannel(() async => socket);
    addTearDown(channel.dispose);

    socket.result = {'backends': const <Object?>[], 'live': const <Object?>[]};
    await channel.list(lang: 'en', refresh: true, only: ['claude'], mode: 'fast', wsl: true);

    socket.result = {
      'backend': 'claude',
      'overridePath': '/opt/claude',
      'item': {'id': 'claude', 'label': 'Claude Code', 'kind': 'native', 'installed': true, 'status': 'ready'},
    };
    final pathResult = await channel.setAgentBackendPath('claude', '/opt/claude');
    expect(pathResult.item?.isReady, isTrue);

    socket.result = {'idleMinutes': 30, 'maxLive': 4, 'scanWsl': true};
    final settings = await channel.setAgentHostScanWsl(true);
    expect(settings.scanWsl, isTrue);

    expect(socket.sent.map((r) => {...r}..remove('id')), [
      {'op': 'list', 'lang': 'en', 'refresh': true, 'only': ['claude'], 'mode': 'fast', 'wsl': true},
      {'op': 'backend-path-set', 'backend': 'claude', 'path': '/opt/claude'},
      {'op': 'settings', 'scanWsl': true},
    ]);
  });
}
