import 'dart:async';

import 'package:dsh_client/dsh_client.dart';
import 'package:test/test.dart';

import 'support/fake_dsh.dart';

const _root = 'root-session';
const _mux = MuxOptions(readyTimeout: Duration(seconds: 2), retryCaps: [Duration(milliseconds: 5)]);

Map<String, Object?> _team({bool enabled = true, int revision = 1}) => {
  'enabled': enabled,
  'tasks': [
    {
      'id': 'task-2',
      'revision': revision,
      'subject': 'Review changes',
      'description': 'Wait for task-1',
      'status': 'pending',
      'ownerId': 'child',
      'ownerName': 'lead/reviewer',
      'blockedBy': ['task-1'],
      'writeScopes': ['lib/'],
      'ready': false,
      'writeScopeWarnings': ['overlaps task-3'],
    },
  ],
};

void main() {
  late FakeDsh host;
  setUp(() async => host = await FakeDsh.start());
  tearDown(() async => host.close());

  Future<DshClient> connect() async {
    final client = await DshClient.connect(baseUri: host.baseUri, token: FakeDsh.token, muxOptions: _mux);
    addTearDown(client.close);
    return client;
  }

  test('reads the root projection without activating or prompting a Session', () async {
    host.handlers['session/projections'] = (args) {
      expect(args, {
        'request': {'sessionId': _root},
      });
      return {
        'ok': true,
        'value': {
          'asOfSeq': 42,
          'values': {'agentTeam': _team()},
        },
      };
    };
    final client = await connect();
    final board = (await client.readAgentTeam(_root))!;
    expect(board.rootSessionId, _root);
    expect(board.asOfSeq, 42);
    expect(board.team!.enabled, isTrue);
    expect(board.team!.tasks.single.ownerId, 'child');
    expect(board.team!.tasks.single.blockedBy, ['task-1']);
    expect(board.team!.tasks.single.warnings, ['overlaps task-3']);
    expect(host.rpcCalls.map((call) => call['method']), ['session/projections']);
  });

  test('old roster stays readable and an absent projection returns null', () async {
    var value = <String, Object?>{'asOfSeq': 8, 'values': <String, Object?>{}};
    host.handlers['session/projections'] = (_) => {'ok': true, 'value': value};
    final client = await connect();
    expect(await client.readAgentTeam(_root), isNull);
    value = {
      'asOfSeq': 9,
      'values': {
        'agentTeam': {
          'members': [
            {'id': _root, 'name': 'lead', 'role': 'lead', 'phase': 'active'},
            {'id': 'child', 'name': 'reviewer', 'role': 'teammate', 'phase': 'active'},
          ],
          'tasks': [],
        },
      },
    };
    final board = (await client.readAgentTeam(_root))!;
    expect(board.team!.enabled, isNull);
    expect(board.team!.teammates.single.id, 'child');
    host.handlers['session/projections'] = (_) => {
      'ok': false,
      'error': {'code': 'session/forbidden', 'message': 'denied', 'details': {}},
    };
    await expectLater(client.readAgentTeam(_root), throwsA(isA<DshRemoteException>()));
  });

  test('filters control keys and other Sessions, carries null, then cancels the stream', () async {
    String? controlId;
    host.onOpen = (socket, id, endpoint, payload) {
      expect(endpoint, 'session/control');
      expect(payload, {'args': {}});
      controlId = id;
      socket.item(id, {
        'type': 'baseline',
        'value': {
          'projections': {
            _root: {
              'asOfSeq': 10,
              'values': {'agentTeam': _team()},
            },
          },
        },
      });
      socket.item(id, {'sessionId': 'other', 'seq': 11, 'key': 'agentTeam', 'value': _team()});
      socket.item(id, {
        'sessionId': _root,
        'seq': 12,
        'changes': [
          {'key': 'title', 'val': 'Ignore this key'},
          {'key': 'agentTeam', 'val': _team(enabled: false, revision: 2)},
        ],
      });
      socket.item(id, {'sessionId': _root, 'seq': 13, 'key': 'agentTeam', 'value': null});
    };
    final client = await connect();
    final boards = await client.watchAgentTeam(_root).take(3).toList().timeout(const Duration(seconds: 3));
    expect(boards.map((b) => b.asOfSeq), [10, 12, 13]);
    expect(boards.map((b) => b.isBaseline), [true, false, false]);
    expect(boards[1].team!.enabled, isFalse);
    expect(boards.last.team, isNull);
    await Future<void>.delayed(const Duration(milliseconds: 30));
    expect(
      host.sockets.single.received.where((frame) => frame['type'] == 'cancel' && frame['streamId'] == controlId),
      hasLength(1),
    );
  });

  test('a new connection baseline replaces the old sequence and can clear the root', () async {
    var opens = 0;
    host.onOpen = (socket, id, endpoint, _) {
      if (endpoint != 'session/control') return;
      opens++;
      socket.item(id, {
        'type': 'baseline',
        'value': {
          'projections': opens == 1
              ? {
                  _root: {
                    'asOfSeq': 99,
                    'values': {'agentTeam': _team()},
                  },
                }
              : {},
        },
      });
    };
    final client = await connect();
    final result = <AgentTeamBoard>[];
    final done = Completer<void>();
    final subscription = client.watchAgentTeam(_root).listen((board) {
      result.add(board);
      if (result.length == 1) unawaited(host.sockets.single.ws.close());
      if (result.length == 2) done.complete();
    });
    addTearDown(subscription.cancel);
    await done.future.timeout(const Duration(seconds: 3));
    expect(result.map((b) => b.asOfSeq), [99, -1]);
    expect(result.last.isBaseline, isTrue);
    expect(result.last.team, isNull);
  });
}
