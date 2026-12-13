import 'dart:convert';

import 'package:dsh_remote/dsh_remote.dart';
import 'package:test/test.dart';

import 'support/fake_remote.dart';

Map<String, Object?> _ok([Object? value]) => {'ok': true, 'value': ?value};

Matcher _error(String code) => isA<DshRemoteException>().having((error) => error.code, 'code', code);

void main() {
  late FakeRemoteServer server;
  late FakeRemoteHost host;
  late RemoteAccount account;
  late DshClient client;

  setUp(() async {
    server = await FakeRemoteServer.start();
    host = await FakeRemoteHost.start(server);
    account = RemoteAccount(secrets: MemorySecretStore(), serverUrl: server.url);
    await account.loginWithPassword(FakeRemoteServer.account, FakeRemoteServer.password);
    client = await account.connectHost((await account.listHosts()).single);
  });

  tearDown(() async {
    await account.close();
    await host.close();
    await server.close();
    expect(server.protocolErrors, isEmpty);
  });

  Map<String, Object?> argsOf(String endpoint) => host.calls.singleWhere((call) => call.$1 == endpoint).$2;

  test('goal activation and optional translation use the active session', () async {
    host.handlers['goals/get'] = (_) => _ok({
      'id': 'g',
      'revision': 2,
      'objective': 'Review the draft',
      'phase': 'active',
      'activation': 'disarmed',
    });
    host.handlers['cotTranslation/limits'] = (_) => _ok({
      'maxTextChars': 2000,
      'preferences': {'provider': 'bing', 'targetLanguage': 'zh'},
      'availableProviders': ['bing'],
    });
    host.handlers['cotTranslation/translate'] = (_) => _ok('草稿');
    expect(client.canReadGoal, isTrue);
    expect((await client.goal('s'))?.activation, GoalActivation.disarmed);
    expect(argsOf('goals/get'), {'agentId': 's'});
    final limits = await client.cotTranslationLimits();
    expect(limits.usable, isTrue);
    expect(argsOf('cotTranslation/limits'), isEmpty);
    final text = await client.translateReasoning(
      'draft',
      provider: limits.provider,
      targetLanguage: limits.targetLanguage,
      sessionId: 's',
    );
    expect(text, '草稿');
    expect(argsOf('cotTranslation/translate'), {
      'request': {'text': 'draft', 'provider': 'bing', 'targetLanguage': 'zh', 'sessionId': 's'},
    });
  });

  test('MCP snapshots and session recovery use streams; actions are unary', () async {
    host.onOpen = (stream) {
      expect(stream.args, isEmpty);
      switch (stream.endpoint) {
        case 'mcpManager/watch':
          stream.push([
            {
              'name': 'example',
              'configured': true,
              'status': {'state': 'connected', 'toolCount': 2},
            },
          ]);
        case 'sessionAutoResume/watch':
          stream.push({
            'previousRun': 'unsettled',
            'selectionLimit': 5,
            'items': [
              {'sessionId': 's', 'status': 'awaiting-decision'},
            ],
            'earlierRuns': [],
          });
        default:
          fail('Unexpected stream: ${stream.endpoint}');
      }
    };
    host.handlers['mcpManager/probe'] = (_) => _ok({
      'ok': false,
      'stage': 'connect',
      'message': 'Not reachable',
      'durationMs': 12,
      'closeConfirmed': true,
    });
    host.handlers['mcpManager/restart'] = (_) => _ok();
    host.handlers['sessionAutoResume/decide'] = (_) => _ok();
    final server = (await client.watchMcpServers().first)!.single;
    expect(server.status.toolCount, 2);
    expect((await client.probeMcpServer(server.name)).stage, 'connect');
    await client.restartMcpServer(server.name);
    expect(argsOf('mcpManager/probe'), {'name': 'example'});
    expect(argsOf('mcpManager/restart'), {'name': 'example'});
    final recovery = (await client.watchSessionAutoResume().first)!;
    expect(recovery.items.single.status, 'awaiting-decision');
    final decision = SessionAutoResumeDecision(resume: [recovery.items.single.sessionId]);
    expect(await client.decideSessionAutoResume(decision), isTrue);
    expect(argsOf('sessionAutoResume/decide'), {
      'decision': {
        'resume': ['s'],
        'dismiss': [],
      },
    });
  });

  test('custom MCP servers and connector accounts pass the tunnel', () async {
    host.onOpen = (stream) {
      switch (stream.endpoint) {
        case 'connectors/watchServers':
          stream.push({'available': true, 'revision': 'r1', 'servers': []});
        case 'connectorAccounts/watch':
          stream.push({'accounts': []});
        default:
          fail('Unexpected stream: ${stream.endpoint}');
      }
    };
    host.handlers['connectors/saveServer'] = (_) => _ok();
    host.handlers['connectors/setServerEnabled'] = (_) => _ok();
    host.handlers['connectors/removeServer'] = (_) => _ok();
    host.handlers['connectors/scanImports'] = (_) => _ok([]);
    host.handlers['connectors/importServers'] = (_) => _ok([]);
    host.handlers['connectorAccounts/start'] = (_) => _ok('op');
    host.handlers['connectorAccounts/cancel'] = (_) => _ok();
    expect((await client.listCustomMcpServers())!.revision, 'r1');
    expect(await client.listConnectorAccounts(), isEmpty);
    await client.saveCustomMcpServer(const McpServerDraft(name: 'docs'), revision: 'r1');
    await client.setCustomMcpServerEnabled('mcp-server-docs', false, revision: 'r1');
    await client.removeCustomMcpServer('mcp-server-docs', revision: 'r1');
    expect(await client.scanMcpImports(), isEmpty);
    expect(await client.importMcpServers(const []), isEmpty);
    expect(await client.startConnectorAccountOperation('mcp:docs', 'connect'), 'op');
    await client.cancelConnectorAccountOperation('mcp:docs', 'op');
    expect(argsOf('connectors/setServerEnabled'), {'id': 'mcp-server-docs', 'enabled': false, 'revision': 'r1'});
  });

  test('only explicit tunnel refusal disables an optional endpoint', () async {
    host.deniedEndpoints.addAll({
      'goals/get',
      'mcpManager/watch',
      'sessionAutoResume/watch',
      'sessionAutoResume/decide',
      'job/kill',
    });
    expect(client.canReadGoal, isTrue);
    expect(await client.goal('s'), isNull);
    expect(await client.watchMcpServers().toList(), [null]);
    expect(await client.watchSessionAutoResume().toList(), [null]);
    expect(await client.decideSessionAutoResume(const SessionAutoResumeDecision()), isNull);
    await expectLater(client.killJob('s', 'j'), throwsA(_error('METHOD_NOT_ALLOWED')));
    expect(host.calls, isEmpty);

    host.deniedEndpoints.clear();
    host.onOpen = (stream) => stream.fail('METHOD_NOT_ALLOWED', 'service refusal');
    await expectLater(client.watchMcpServers().first, throwsA(_error('METHOD_NOT_ALLOWED')));
    await expectLater(client.watchSessionAutoResume().first, throwsA(_error('METHOD_NOT_ALLOWED')));
    for (final code in ['METHOD_NOT_ALLOWED', 'PERMISSION_DENIED', 'RPC_TIMEOUT']) {
      host.handlers['sessionAutoResume/decide'] = (_) => {
        'ok': false,
        'error': {
          'code': code,
          'message': 'service error',
          'details': {'endpoint': 'sessionAutoResume/decide'},
        },
      };
      await expectLater(client.decideSessionAutoResume(const SessionAutoResumeDecision()), throwsA(_error(code)));
    }
    expect(host.calls, hasLength(3));
  });

  test('the target revision survives a conflict; only legacy jobs queue a prompt', () async {
    const revision = '2026-11-05T00:00:00.000Z';
    host.handlers['schedule/catalog'] = (_) => _ok([
      {
        'id': 'current',
        'target': {'kind': 'new'},
        'prompt': 'Create a draft',
        'updatedAt': revision,
        'status': 'active',
      },
      {'id': 'legacy', 'sessionId': 's', 'prompt': 'Check the draft'},
    ]);
    host.handlers['schedule/edit'] = (_) => _ok({'id': 'current', 'code': 'schedule_conflict'});
    host.handlers['schedule/run'] = (_) => _ok({'id': 'current'});
    host.handlers['session/prompt'] = (_) => _ok();
    final tasks = await client.scheduleCatalog();
    final result = await client.editSchedule(tasks.first, title: 'Updated');
    expect(result.code, 'schedule_conflict');
    expect(argsOf('schedule/edit'), {
      'request': {
        'id': 'current',
        'action': 'update',
        'expectedUpdatedAt': revision,
        'patch': {'title': 'Updated'},
      },
    });
    await client.runScheduledTask(tasks.first);
    expect(argsOf('schedule/run'), {
      'request': {'id': 'current'},
    });
    await client.runScheduledTask(tasks.last);
    final prompt = argsOf('session/prompt')['request']! as Map;
    expect(prompt['sessionId'], 's');
    expect(prompt['mode'], 'queue');
    expect(prompt['content'], [
      {'type': 'text', 'text': 'Check the draft'},
    ]);
  });

  test('a job can finish between listing and stopping', () async {
    const job = {'id': 'j', 'status': 'running'};
    host.onOpen = (stream) {
      if (stream.endpoint == 'job/list') {
        stream.push({'jobs': [job]});
      } else {
        expect(stream.endpoint, 'job/follow');
        stream.push({'type': 'opened', 'job': job});
      }
    };
    host.handlers['job/kill'] = (_) => _ok({'outcome': 'already-finished'});
    final live = (await client.watchJobs('s').first).single;
    expect(live.live, isTrue);
    expect(await client.followJob('s', live.id).first, isA<JobOpened>());
    expect(await client.killJob('s', live.id), isFalse);
    expect(argsOf('job/kill'), {
      'request': {'sessionId': 's', 'jobId': 'j'},
    });
    host.handlers['job/kill'] = (_) => _ok({});
    await expectLater(client.killJob('s', live.id), throwsA(isA<DshProtocolException>()));
  });

  test('Remote directories require current listing evidence and return the canonical Host path', () async {
    host.handlers['directoryPicker/list'] = (args) => _ok({
      'path': args['path'] ?? '/home',
      if (args['path'] == '/home/dev') 'canCreateDirectory': true,
      if (args['path'] == '/home/dev/folder') 'canCreateDirectory': false,
    });
    host.handlers['directoryPicker/createDirectory'] = (_) => _ok('/srv/project/folder');
    expect(client.canCreateDirectories, isTrue);
    expect((await client.browseDirectory()).canCreateDirectory, isFalse);
    final level = await client.browseDirectory('/home/dev');
    expect(level.canCreateDirectory, isTrue);
    expect(await client.createDirectory(level.path, 'folder'), '/srv/project/folder');
    expect(argsOf('directoryPicker/createDirectory'), {'path': '/home/dev', 'name': 'folder'});
    expect((await client.browseDirectory('/home/dev/folder')).canCreateDirectory, isFalse);
    for (final code in ['ALREADY_EXISTS', 'DIRECTORY_CREATE_FAILED', 'INVALID_MESSAGE']) {
      host.handlers['directoryPicker/createDirectory'] = (_) => {
        'ok': false,
        'error': {'code': code, 'message': 'Host rejection'},
      };
      await expectLater(client.createDirectory(level.path, 'other'), throwsA(_error(code)));
    }
  });

  test('session/list keeps all 25 children and their typed projections above 4 KiB', () async {
    final catalog = [
      for (var i = 0; i < 25; i++)
        {
          'id': 'child-$i',
          'createdAt': i,
          'mode': 'continuable',
          'label': 'child $i: ${'review the draft ' * 7}',
        },
    ];
    expect(utf8.encode(jsonEncode(catalog)).length, greaterThan(4096));
    host.handlers['session/list'] = (_) => _ok({
      'items': [
        {
          'sessionId': 'root',
          'updatedAt': 1,
          'projections': {
            'asOfSeq': 1,
            'values': {'subagentCatalog': catalog},
          },
        },
        {
          'sessionId': 'child-24',
          'parentSessionId': 'root',
          'origin': 'subagent',
          'updatedAt': 2,
          'projections': {
            'asOfSeq': 2,
            'values': {
              'subagentTiming': {'settledMs': 1000, 'lastTurnCompleted': true},
              'subagent': {'mode': 'continuable', 'label': 'child', 'seq': 3},
            },
          },
        },
      ],
    });
    final rows = await client.listSessions();
    expect(argsOf('session/list'), {'_request': <String, Object?>{}});
    final children = rows.first.projections.subagentCatalog!;
    expect(children, hasLength(25));
    expect(children.map((child) => child.id), catalog.map((row) => row['id']));
    final last = rows.last;
    expect(last.isSubagent, isTrue);
    expect(last.parentSessionId, rows.first.sessionId);
    expect(last.projections.subagentTiming?.settled, const Duration(seconds: 1));
    expect(last.projections.subagentTiming?.lastTurnCompleted, isTrue);
    expect(last.projections.subagentIdentity?.mode, SubagentMode.continuable);
    expect(last.projections.subagentIdentity?.label, 'child');
  });

  test('wrong invocation kinds never leave the carrier', () async {
    for (final endpoint in ['mcpManager/watch', 'sessionAutoResume/watch']) {
      await expectLater(client.rpc.call(endpoint), throwsA(_error('METHOD_NOT_ALLOWED')));
    }
    final initialStreams = host.openedStreamParams.length;
    for (final endpoint in [
      'goals/get',
      'mcpManager/probe',
      'mcpManager/restart',
      'sessionAutoResume/decide',
      'schedule/edit',
      'schedule/run',
      'job/kill',
      'cotTranslation/limits',
      'cotTranslation/translate',
      'directoryPicker/createDirectory',
    ]) {
      await expectLater(client.mux.open(endpoint, const {}).items.first, throwsA(_error('METHOD_NOT_ALLOWED')));
    }
    expect(host.calls, isEmpty);
    expect(host.openedStreamParams, hasLength(initialStreams));
  });
}
