import 'dart:convert';

import 'package:dsh_client/dsh_client.dart';
import 'package:test/test.dart';

import 'support/fake_dsh.dart';

void main() {
  late FakeDsh host;
  setUp(() async => host = await FakeDsh.start());
  tearDown(() async => host.close());

  Future<DshClient> connect({List<DshTraceEntry>? traces}) async {
    final client = await DshClient.connect(baseUri: host.baseUri, token: FakeDsh.token, tracer: traces?.add);
    addTearDown(client.close);
    return client;
  }

  test('official catalog uses Host bundle states and existing plugin management', () async {
    host.handlers['pluginManager/listBundles'] = (args) {
      expect(args, isEmpty);
      return _ok([
        {'name': '@deepseek-ai/dsh-feishu', 'installed': true, 'enabled': false},
        {'name': '@deepseek-ai/dsh-linear', 'installed': true, 'enabled': true},
        {'name': 'unrelated-package', 'installed': true, 'enabled': true},
      ]);
    };
    final client = await connect();
    final connectors = (await client.listOfficialConnectors())!;
    expect(connectors.map((e) => e.id), [
      'feishu',
      'wecom',
      'dingtalk',
      'tencent-meeting',
      'notion',
      'tencent-docs',
      'linear',
    ]);
    expect(connectors.first.installed, isTrue);
    expect(connectors.first.enabled, isFalse);
    expect(connectors.last.enabled, isTrue);
    expect(connectors[1].bundle, isNull);
  });

  test('custom rows retain revision, editability and inherited ownership', () async {
    host.onOpen = (socket, id, endpoint, payload) {
      expect(endpoint, 'connectors/watchServers');
      expect(payload, {'args': <String, Object?>{}});
      socket.item(id, {'available': false});
      socket.item(id, _customList);
    };
    final traces = <DshTraceEntry>[];
    final client = await connect(traces: traces);
    final lists = await client.watchCustomMcpServers().take(2).toList();
    expect(lists.first!.available, isFalse);
    final list = lists.last!;
    expect(list.revision, 'revision-1');
    expect(list.servers.first.inherited, isTrue);
    expect(list.servers.first.state, 'off');
    expect(list.servers.last.raw, isNull);
    expect(list.servers.last.draft, isNull);
    final draft = list.servers.first.draft!;
    expect(draft.auth, McpAuthentication.token);
    expect(draft.token, isEmpty);
    expect(draft.tokenRef, 'MCP_EXAMPLE_TOKEN');
    expect(draft.headers.single.ref, 'MCP_EXISTING_HEADER');
    expect(draft.headers.single.value, isEmpty);
    expect(draft.headers.single.secret, isTrue);
    expect(draft.toJson()['tokenRef'], 'MCP_EXAMPLE_TOKEN');
    expect(traces.any((e) => e.channel == 'mux' && e.data is Map && (e.data! as Map)['type'] == 'cancel'), isTrue);
  });

  test('CRUD forwards the observed revision and complete form, with id omitted on add', () async {
    final calls = <String>[];
    host.handlers['connectors/saveServer'] = (args) {
      expect(args['revision'], 'revision-1');
      final draft = args['draft']! as Map;
      expect(draft, _stdioDraft.toJson());
      if (calls.isEmpty) {
        expect(args.containsKey('id'), isFalse);
      } else {
        expect(args['id'], 'mcp-server-example');
      }
      calls.add('save');
      return _ok(null);
    };
    host.handlers['connectors/setServerEnabled'] = (args) {
      expect(args, {'id': 'mcp-server-example', 'enabled': false, 'revision': 'revision-2'});
      calls.add('switch');
      return _ok(null);
    };
    host.handlers['connectors/removeServer'] = (args) {
      expect(args, {'id': 'mcp-server-example', 'revision': 'revision-3'});
      calls.add('remove');
      return _ok(null);
    };
    final client = await connect();
    await client.saveCustomMcpServer(_stdioDraft, revision: 'revision-1');
    await client.saveCustomMcpServer(_stdioDraft, revision: 'revision-1', id: 'mcp-server-example');
    await client.setCustomMcpServerEnabled('mcp-server-example', false, revision: 'revision-2');
    await client.removeCustomMcpServer('mcp-server-example', revision: 'revision-3');
    expect(calls, ['save', 'save', 'switch', 'remove']);
  });

  test('stale revision, inherited removal and credential refusal propagate without retry', () async {
    var calls = 0;
    host.handlers['connectors/saveServer'] = (_) {
      calls++;
      return _error('connectors/conflict', {'server': 'example'});
    };
    host.handlers['connectors/removeServer'] = (_) => _error('connectors/refused', {'server': 'inherited-row'});
    host.handlers['connectors/setServerEnabled'] = (_) => _error('connectors/refused', {'server': 'example'});
    final client = await connect();
    await expectLater(
      client.saveCustomMcpServer(_stdioDraft, revision: 'stale'),
      throwsA(isA<DshRemoteException>().having((e) => e.code, 'code', 'connectors/conflict')),
    );
    await expectLater(
      client.removeCustomMcpServer('inherited-row', revision: 'current'),
      throwsA(isA<DshRemoteException>().having((e) => e.details['server'], 'server', 'inherited-row')),
    );
    await expectLater(
      client.setCustomMcpServerEnabled('example', true, revision: 'current'),
      throwsA(isA<DshRemoteException>()),
    );
    expect(calls, 1);
  });

  test('import scan keeps each file state, blocked reasons and the command line', () async {
    host.handlers['connectors/scanImports'] = (args) {
      expect(args, isEmpty);
      return _ok(_importSources);
    };
    final client = await connect();
    final sources = await client.scanMcpImports();
    expect(sources.map((s) => s.kind), [McpImportSourceKind.codex, McpImportSourceKind.claudeCode]);
    expect(sources.first.state, 'unreadable');
    expect(sources.first.reason, 'syntax');
    final servers = sources.last.servers;
    expect(servers.map((s) => s.name), ['docs', 'local', 'sse-only']);
    expect(servers[1].command, 'node server.mjs --port 1');
    expect(servers[1].project, '/work/app');
    expect(servers[1].disabled, isTrue);
    expect(servers[2].blocked!.kind, 'transport');
    expect(servers[2].blocked!.detail, 'sse');
    expect(servers[0].blocked, isNull);
  });

  test('import sends id and digest per pick and returns outcomes in pick order', () async {
    host.handlers['connectors/scanImports'] = (_) => _ok(_importSources);
    host.handlers['connectors/importServers'] = (args) {
      expect(args, {
        'picks': [
          {'id': 'docs-id', 'digest': 'd1'},
          {'id': 'local-id', 'digest': 'd2'},
        ],
      });
      return _ok([
        {'id': 'docs-id', 'status': 'imported'},
        {'id': 'local-id', 'status': 'failed', 'message': 'refused'},
      ]);
    };
    final traces = <DshTraceEntry>[];
    final client = await connect(traces: traces);
    final servers = (await client.scanMcpImports()).last.servers;
    final results = await client.importMcpServers(servers.take(2).toList());
    expect(results.map((r) => (r.id, r.imported, r.message)), [('docs-id', true, null), ('local-id', false, 'refused')]);
    // The previewed command lines and Host refusals stay out of the trace.
    expect(jsonEncode(traces.map((e) => e.toJson()).toList()).contains('server.mjs'), isFalse);
  });

  test('a missing connectors service is a Remote error the page can recognize', () async {
    host.handlers['connectors/scanImports'] = (_) => {
      'ok': false,
      'error': {
        'code': 'gateway/invocation-unavailable',
        'message': 'absent',
        'details': {'endpoint': 'connectors/scanImports'},
      },
    };
    final client = await connect();
    await expectLater(
      client.scanMcpImports(),
      throwsA(predicate((Object e) => client.isOptionalEndpointAbsent(e, 'connectors/scanImports'))),
    );
  });

  test('manager list is the first watch snapshot; status retains cleanup and OAuth', () async {
    host.onOpen = (socket, id, endpoint, payload) {
      expect(endpoint, 'mcpManager/watch');
      socket.item(id, _managedServers);
    };
    final client = await connect();
    final servers = (await client.listMcpServers())!;
    expect(servers[0].status.state, 'connected');
    expect(servers[0].status.toolCount, 3);
    expect(servers[1].configured, isFalse);
    expect(servers[1].status.reason, 'cleanup');
    expect(servers[1].status.cleanup!.closeConfirmed, isFalse);
    expect(servers[2].authorization!.id, 'attempt-1');
    expect(servers[2].authorization!.phase, 'waiting-browser');
  });

  test('probe failure is a result and cleanup is independent of probe success', () async {
    host.handlers['mcpManager/probe'] = (args) {
      expect(args, {'name': 'example'});
      return _ok({
        'ok': true,
        'serverInfo': {'name': 'example', 'version': '1'},
        'toolNames': ['search'],
        'truncated': true,
        'durationMs': 12.5,
        'closeConfirmed': false,
        'cleanupError': 'not closed',
      });
    };
    host.handlers['mcpManager/restart'] = (args) {
      expect(args, {'name': 'example'});
      return _ok(null);
    };
    final client = await connect();
    final probe = await client.probeMcpServer('example');
    expect(probe.ok, isTrue);
    expect(probe.durationMs, 12.5);
    expect(probe.cleanup.closeConfirmed, isFalse);
    expect(probe.cleanup.cleanupError, 'not closed');
    expect(probe.truncated, isTrue);
    expect(probe.toolNames, ['search']);
    host.handlers['mcpManager/probe'] = (_) =>
        _ok({'ok': false, 'stage': 'connect', 'message': 'refused', 'durationMs': 5, 'closeConfirmed': true});
    expect((await client.probeMcpServer('example')).stage, 'connect');
    await client.restartMcpServer('example');
  });

  test('account operations use the registry key, advertised operation and returned id', () async {
    host.onOpen = (socket, id, endpoint, payload) {
      expect(endpoint, 'connectorAccounts/watch');
      socket.item(id, {
        'accounts': [_account],
      });
    };
    host.handlers['connectorAccounts/start'] = (args) {
      expect(args, {'key': 'mcp:example', 'operation': 'connect'});
      return _ok('op-2');
    };
    host.handlers['connectorAccounts/cancel'] = (args) {
      expect(args, {'key': 'mcp:example', 'id': 'op-2'});
      return _ok(null);
    };
    final client = await connect();
    final account = (await client.listConnectorAccounts())!.single;
    expect(account.key, 'mcp:example');
    expect(account.status!.resolve('zh'), '等待授权');
    expect(account.operationId, 'op-1');
    expect(account.authorizationUrl, 'https://example.invalid/authorize?state=fixture');
    expect(account.display['buttons'], isNotEmpty);
    final id = await client.startConnectorAccountOperation(account.key, 'connect');
    await client.cancelConnectorAccountOperation(account.key, id);
  });

  test('exact missing streams yield null; permission and lifecycle errors are visible', () async {
    var code = 'gateway/invocation-unavailable';
    String? missingEndpoint;
    host.onOpen = (socket, id, endpoint, payload) => socket.send({
      'type': 'error',
      'streamId': id,
      'error': {
        'code': code,
        'message': 'refused',
        'details': {'endpoint': missingEndpoint ?? endpoint},
      },
    });
    final client = await connect();
    expect(await client.listCustomMcpServers(), isNull);
    expect(await client.listMcpServers(), isNull);
    expect(await client.listConnectorAccounts(), isNull);
    missingEndpoint = 'unrelated/endpoint';
    await expectLater(client.listMcpServers(), throwsA(isA<DshRemoteException>()));
    missingEndpoint = null;
    for (final failure in ['METHOD_NOT_ALLOWED', 'gateway/service-unavailable', 'connectors/refused']) {
      code = failure;
      await expectLater(
        client.listCustomMcpServers(),
        throwsA(isA<DshRemoteException>().having((e) => e.code, 'code', failure)),
      );
    }
  });

  test('known carrier restrictions return null before touching transport', () async {
    final client = DshClient.withCarrier(_DeniedCarrier());
    addTearDown(client.close);
    expect(await client.listMcpServers(), isNull);
    expect(await client.listCustomMcpServers(), isNull);
    expect(await client.listConnectorAccounts(), isNull);
    expect(await client.listOfficialConnectors(), isNull);
  });

  test('HTTP trace omits draft secrets and legacy inline server configuration', () async {
    const secret = 'fixture-credential-must-not-be-recorded';
    host.handlers['connectors/saveServer'] = (args) {
      expect((args['draft']! as Map)['token'], secret);
      return _ok(null);
    };
    host.onOpen = (socket, id, endpoint, payload) => socket.item(id, {
      'available': true,
      'revision': 'r',
      'servers': [
        {
          'id': 'row',
          'name': 'row',
          'inherited': false,
          'state': 'on',
          'raw': {
            'serverName': 'row',
            'transport': 'streamable-http',
            'headers': {'Authorization': secret},
          },
        },
      ],
    });
    final traces = <DshTraceEntry>[];
    final client = await connect(traces: traces);
    await client.saveCustomMcpServer(
      const McpServerDraft(name: 'row', auth: McpAuthentication.token, token: secret),
      revision: 'r',
    );
    final listed = (await client.listCustomMcpServers())!;
    expect((listed.servers.single.raw!['headers']! as Map)['Authorization'], secret);
    expect(jsonEncode(traces.map((e) => e.toJson()).toList()).contains(secret), isFalse);
    host.handlers['connectors/saveServer'] = (_) => {
      'ok': false,
      'error': {
        'code': 'connectors/refused',
        'message': secret,
        'details': {'server': 'row'},
      },
    };
    await expectLater(
      client.saveCustomMcpServer(const McpServerDraft(name: 'row'), revision: 'r'),
      throwsA(isA<DshRemoteException>()),
    );
    expect(jsonEncode(traces.map((e) => e.toJson()).toList()).contains(secret), isFalse);
  });

  test('remote RPC envelopes and both authorization snapshot shapes are trace-safe', () {
    const secret = 'fixture-authorization-must-not-be-recorded';
    final payloads = [
      (
        'out',
        'rpc',
        {
          'endpoint': 'connectors/saveServer',
          'args': {
            'draft': {'token': secret},
            'revision': 'r',
          },
        },
      ),
      (
        'in',
        'rpc',
        {
          'endpoint': 'connectors/saveServer',
          'body': {
            'ok': false,
            'error': {'code': 'connectors/refused', 'message': secret},
          },
        },
      ),
      (
        'in',
        'rpc',
        {
          'endpoint': 'mcpManager/probe',
          'body': {
            'ok': true,
            'value': {'message': secret},
          },
        },
      ),
      (
        'in',
        'mux',
        {
          'type': 'item',
          'streamId': 's1',
          'value': {
            'accounts': [
              {
                ..._account,
                'operation': {'id': 'op', 'authorizationUrl': secret},
              },
            ],
          },
        },
      ),
      (
        'in',
        'mux',
        {
          'type': 'item',
          'streamId': 's2',
          'value': [
            {
              ..._managedServers.first,
              'authorization': {'id': 'op', 'phase': 'waiting-browser', 'authorizationUrl': secret},
            },
          ],
        },
      ),
    ];
    for (final (direction, channel, payload) in payloads) {
      final before = jsonEncode(payload);
      final trace = DshTraceEntry(direction, channel, payload);
      expect(jsonEncode(trace.data).contains(secret), isFalse);
      expect(jsonEncode(payload), before); // Trace copies must never mutate wire traffic.
    }
    final ordinary = {
      'type': 'item',
      'streamId': 's3',
      'value': {'body': 'normal chat content'},
    };
    expect(DshTraceEntry('in', 'mux', ordinary).data, same(ordinary));
  });
}

Map<String, Object?> _ok(Object? value) => {'ok': true, 'value': value};
Map<String, Object?> _error(String code, Map<String, Object?> details) => {
  'ok': false,
  'error': {'code': code, 'message': 'refused', 'details': details},
};

const _stdioDraft = McpServerDraft(
  name: 'example',
  transport: McpTransport.stdio,
  command: 'node',
  args: ['server.mjs'],
  cwd: '/srv',
  env: [
    McpDraftRow(key: 'API_KEY', value: 'fixture-new-value', secret: true),
    McpDraftRow(key: 'REGION', value: 'test'),
  ],
);

const _customList = {
  'available': true,
  'revision': 'revision-1',
  'servers': [
    {
      'id': 'bundle-example',
      'name': 'example',
      'inherited': true,
      'state': 'off',
      'raw': {
        'serverName': 'example',
        'transport': 'streamable-http',
        'url': 'https://example.invalid/mcp',
        'headers': {
          'Authorization': r'Bearer ${credential:MCP_EXAMPLE_TOKEN}',
          'X-Secret': r'${credential:MCP_EXISTING_HEADER}',
        },
      },
    },
    {'id': 'bad-row', 'name': 'bad-row', 'inherited': false, 'state': 'failed', 'error': 'not editable'},
  ],
};
const _importSources = [
  {'kind': 'codex', 'path': '/home/me/.codex/config.toml', 'state': 'unreadable', 'reason': 'syntax'},
  {
    'kind': 'claude-code',
    'path': '/home/me/.claude.json',
    'state': 'read',
    'servers': [
      {'id': 'docs-id', 'digest': 'd1', 'name': 'docs', 'disabled': false},
      {
        'id': 'local-id',
        'digest': 'd2',
        'name': 'local',
        'project': '/work/app',
        'command': 'node server.mjs --port 1',
        'disabled': true,
      },
      {
        'id': 'sse-id',
        'digest': 'd3',
        'name': 'sse-only',
        'disabled': false,
        'blocked': {'kind': 'transport', 'detail': 'sse'},
      },
    ],
  },
];
const _managedServers = [
  {
    'name': 'active',
    'configured': true,
    'status': {'state': 'connected', 'toolCount': 3, 'connectedAt': 1},
  },
  {
    'name': 'removed',
    'configured': false,
    'status': {
      'state': 'failed',
      'reason': 'cleanup',
      'result': {'closeConfirmed': false, 'cleanupError': 'not closed'},
    },
  },
  {
    'name': 'oauth',
    'configured': true,
    'status': {'state': 'waiting-authorization', 'reason': 'missing', 'lastError': 'no grant'},
    'authorization': {
      'id': 'attempt-1',
      'phase': 'waiting-browser',
      'authorizationUrl': 'https://example.invalid/authorize?state=fixture',
    },
  },
];
const _account = {
  'key': 'mcp:example',
  'copy': {
    'title': {'zh': '连接器', 'en': 'Connector'},
    'hint': {'zh': '授权', 'en': 'Authorize'},
    'activation': {
      'title': {'zh': '连接', 'en': 'Connect'},
      'body': {'zh': '请授权', 'en': 'Please authorize'},
      'connect': {'zh': '继续', 'en': 'Continue'},
    },
  },
  'display': {
    'phase': 'connecting',
    'status': {'zh': '等待授权', 'en': 'Waiting for authorization'},
    'buttons': [
      {
        'label': {'zh': '取消', 'en': 'Cancel'},
        'command': {'kind': 'cancel'},
      },
    ],
    'notes': [],
  },
  'operation': {'id': 'op-1', 'authorizationUrl': 'https://example.invalid/authorize?state=fixture'},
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
