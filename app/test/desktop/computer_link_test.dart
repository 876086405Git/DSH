// The link to a computer, over a stand-in for its host (an HTTP server) and for the way to it.

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:dsh_app/remote/computer/computer_link.dart';
import 'package:dsh_app/remote/computer/computer_road.dart';
import 'package:dsh_app/remote/link_status.dart';
import 'package:dsh_client/dsh_client.dart';
import 'package:dsh_remote/dsh_remote.dart' show GatewayException;
import 'package:flutter_test/flutter_test.dart';

/// The routes of a computer's host that the link uses.
class _Host {
  _Host._(this.server);

  final HttpServer server;
  Map<String, Object?> dsh = {'v': 1, 'installed': false};
  Map<String, Object?> started = {'v': 1, 'installed': true, 'running': true, 'port': 4000, 'token': 'dsh-token'};
  int hostAnswers = 200;
  int dshMuxStatus = 404;
  Completer<void>? blockDshStart;
  bool dropDshStartSocket = false;
  final seen = <String>[];
  final dshStartEntered = Completer<void>();

  static Future<_Host> start() async {
    final host = _Host._(await HttpServer.bind(InternetAddress.loopbackIPv4, 0));
    host.server.listen((request) async {
      final path = request.uri.path;
      host.seen.add('${request.method} $path');
      await request.drain<void>();
      Object? body;
      var status = 200;
      if (path == '/dsh-go/v1/agent-host') {
        status = host.hostAnswers;
        body = {'v': 1, 'version': '2.1.0', 'build': 'abc'};
      } else if (path == '/dsh-go/v1/dsh') {
        if (request.method == 'POST') {
          if (!host.dshStartEntered.isCompleted) host.dshStartEntered.complete();
          if (host.dropDshStartSocket) {
            final socket = await request.response.detachSocket(writeHeaders: false);
            socket.destroy();
            return;
          }
          if (host.blockDshStart case final gate?) await gate.future;
          host.dsh = host.started;
        }
        body = host.dsh;
      } else {
        status = host.dshMuxStatus;
        if (status == 401) host.dshMuxStatus = 404;
      }
      request.response
        ..statusCode = status
        ..headers.contentType = ContentType.json
        ..write(jsonEncode(body ?? {}));
      await request.response.close();
    });
    return host;
  }

  Uri get uri => Uri(scheme: 'http', host: '127.0.0.1', port: server.port);
}

class _Road implements ComputerRoad {
  _Road(this.host);

  final _Host host;
  final failures = <Object>[];
  var connects = 0;
  var agentDrops = 0;
  var dshDrops = 0;
  var closed = false;

  @override
  void Function(GatewayException reason)? onBroken;

  @override
  Future<AgentsAddress> connectAgents() async {
    connects++;
    if (failures.isNotEmpty) throw failures.removeAt(0);
    return AgentsAddress(uri: host.uri, token: 'agents-token');
  }

  @override
  Future<Uri> dshAddress(int port) async => host.uri;

  @override
  void dropAgents() => agentDrops++;

  @override
  void dropDsh() => dshDrops++;

  @override
  void onConnected() {}

  @override
  Future<void> close() async => closed = true;
}

void main() {
  late _Host host;
  late _Road road;
  final clients = <String>[];
  final links = <ComputerLink>[];

  ComputerLink link({
    bool retryFirstOpen = true,
    bool autoStartDsh = true,
    bool Function()? shouldStartDsh,
    Stream<void>? kicks,
  }) {
    final made = ComputerLink(
      road: road,
      name: 'Desk',
      retryFirstOpen: retryFirstOpen,
      autoStartDsh: autoStartDsh,
      shouldStartDsh: shouldStartDsh,
      kicks: kicks,
      probeEvery: const Duration(milliseconds: 100),
      backoff: Backoff(
        initial: const Duration(milliseconds: 10),
        max: const Duration(milliseconds: 20),
        maxAttempts: 3,
      ),
      connectClient: ({required baseUri, required token, required hostHeader}) async {
        clients.add('$token $hostHeader');
        return DshClient(DshConnection(baseUri, hostHeader: hostHeader));
      },
    );
    links.add(made);
    return made;
  }

  setUp(() async {
    host = await _Host.start();
    road = _Road(host);
    clients.clear();
  });

  tearDown(() async {
    for (final each in links) {
      await each.close();
    }
    links.clear();
    await host.server.close(force: true);
  });

  test('a computer without DSH is connected for its agents and says it has none', () async {
    final l = link();
    final client = await l.open();
    expect(l.status.isConnected, isTrue);
    expect(l.hasDsh, isFalse);
    expect(l.dshInstalled, isFalse);
    expect(clients, isEmpty, reason: 'no DSH to log in to');
    expect(await client.agentHost!.call(), isNotNull);
    expect(l.agents, isNotNull);
    expect(host.seen, containsAll(['GET /dsh-go/v1/agent-host', 'GET /dsh-go/v1/dsh']));
    expect(host.seen.where((s) => s.startsWith('POST')), isEmpty, reason: 'nothing is started that is not there');
  });

  test('DSH that is installed is started, and the client is of it', () async {
    host.dsh = {'v': 1, 'installed': true, 'running': false};
    final l = link();
    await l.open();
    expect(l.hasDsh, isTrue);
    expect(clients, ['dsh-token 127.0.0.1:4000']);
    expect(host.seen, contains('POST /dsh-go/v1/dsh'));
  });

  test('a running DSH is used as it is', () async {
    host.dsh = host.started;
    final l = link();
    await l.open();
    expect(l.hasDsh, isTrue);
    expect(host.seen.where((s) => s.startsWith('POST')), isEmpty);
  });

  test('DSH can be started later, and the new client is published', () async {
    final l = link();
    await l.open();
    expect(l.hasDsh, isFalse);
    host.dsh = {'v': 1, 'installed': true, 'running': false};
    final replaced = l.clients.first;
    await l.useDsh();
    expect(l.hasDsh, isTrue);
    expect(await replaced, same(l.currentClient));
  });

  test('installing first when it is not there', () async {
    final l = link();
    await l.open();
    await l.useDsh(install: true);
    expect(host.seen, contains('POST /dsh-go/v1/dsh'));
    expect(l.dshInstalled, isTrue);
    expect(l.hasDsh, isTrue);
  });

  test('statuses go through the steps to connected', () async {
    final l = link();
    final seen = <HostLinkPhase>[];
    l.statuses.listen((s) => seen.add(s.phase));
    await l.open();
    expect(seen.first, HostLinkPhase.connecting);
    expect(seen.last, HostLinkPhase.connected);
  });

  test('a way that breaks is taken again, with a new try after a wait', () async {
    final l = link();
    await l.open();
    final phases = <HostLinkPhase>[];
    l.statuses.listen((s) => phases.add(s.phase));
    road.onBroken!(const GatewayException('closed'));
    await _until(() => phases.contains(HostLinkPhase.reconnecting) && l.status.isConnected);
    expect(road.connects, 2);
    expect(road.agentDrops, greaterThan(0));
    expect(road.dshDrops, greaterThan(0));
  });

  test('agents are reachable while DSH is still starting', () async {
    host.dsh = {'v': 1, 'installed': true, 'running': false};
    host.blockDshStart = Completer<void>();
    final l = link();
    final opening = l.open();
    await host.dshStartEntered.future.timeout(const Duration(seconds: 5));
    expect(l.agents, isNotNull);
    expect(await l.agentHost(), same(l.agents));
    expect(l.status.phase, HostLinkPhase.connecting);
    host.blockDshStart!.complete();
    await opening;
    expect(l.hasDsh, isTrue);
    expect(l.status.isConnected, isTrue);
  });

  test('DSH start transport failure falls back to agents-only and keeps dshInstalled', () async {
    host.dsh = {'v': 1, 'installed': true, 'running': false};
    host.dropDshStartSocket = true;
    final l = link();
    await l.open();
    expect(l.status.isConnected, isTrue);
    expect(l.agents, isNotNull);
    expect(l.hasDsh, isFalse);
    expect(l.dshInstalled, isTrue);
    expect(l.dshStartSkipped, isFalse);
    expect(road.agentDrops, 0);
  });

  test('DSH login 401 falls back to agents-only without dropping agents', () async {
    host.dsh = host.started;
    final l = ComputerLink(
      road: road,
      name: 'Desk',
      retryFirstOpen: false,
      connectClient: ({required baseUri, required token, required hostHeader}) async {
        throw const DshHttpException(401, 'stale');
      },
    );
    links.add(l);
    await l.open();
    expect(l.status.isConnected, isTrue);
    expect(l.agents, isNotNull);
    expect(l.hasDsh, isFalse);
    expect(l.dshInstalled, isTrue);
    expect(road.dshDrops, 1);
    expect(road.agentDrops, 0);
  });

  test('stopped DSH restarts alone without dropping healthy agents', () async {
    host.dsh = host.started;
    final l = link();
    final original = await l.open();
    final agentsBefore = l.agents;
    final replaced = l.clients.first;
    host.started = {'v': 1, 'installed': true, 'running': true, 'port': 4001, 'token': 'dsh-token-2'};
    host.dsh = {'v': 1, 'installed': true, 'running': false};
    original.mux.ready().ignore();
    final next = await replaced.timeout(const Duration(seconds: 5));
    expect(next, isNot(same(original)));
    expect(l.hasDsh, isTrue);
    expect(l.status.isConnected, isTrue);
    expect(l.agents, same(agentsBefore));
    expect(road.connects, 1);
    expect(road.agentDrops, 0);
    expect(road.dshDrops, greaterThan(0));
    expect(clients.last, 'dsh-token-2 127.0.0.1:4001');
  });

  test('unauthorized DSH mux re-logs in alone without dropping healthy agents', () async {
    host.dsh = host.started;
    host.dshMuxStatus = 401;
    final l = link();
    final original = await l.open();
    final agentsBefore = l.agents;
    final replaced = l.clients.first;
    host.dsh = host.started = {'v': 1, 'installed': true, 'running': true, 'port': 4002, 'token': 'dsh-token-fresh'};
    original.mux.ready().ignore();
    final next = await replaced.timeout(const Duration(seconds: 5));
    expect(next, isNot(same(original)));
    expect(l.hasDsh, isTrue);
    expect(l.status.isConnected, isTrue);
    expect(l.agents, same(agentsBefore));
    expect(road.connects, 1);
    expect(road.agentDrops, 0);
    expect(road.dshDrops, greaterThan(0));
    expect(clients.last, 'dsh-token-fresh 127.0.0.1:4002');
  });

  test('an unreachable computer is retried until it answers', () async {
    road.failures.addAll([const GatewayException('unreachable'), const GatewayException('unreachable')]);
    final l = link();
    await l.open();
    expect(road.connects, 3);
    expect(l.status.isConnected, isTrue);
  });

  test('one that does not know this device fails at once, and retrying does not help', () async {
    road.failures.add(const GatewayException('unknown'));
    final l = link();
    await expectLater(l.open(), throwsA(isA<HostLinkError>()));
    expect(l.status.phase, HostLinkPhase.failed);
    expect(l.status.error!.kind, HostLinkErrorKind.authFailed);
    expect(l.status.error!.retryable, isFalse);
    expect(road.connects, 1);
  });

  test('relay-auth fails immediately with an actionable auth error instead of unreachable', () async {
    road.failures.add(const GatewayException('relay-auth', 'invalid relay token'));
    final l = link();
    await expectLater(l.open(), throwsA(isA<HostLinkError>()));
    expect(l.status.phase, HostLinkPhase.failed);
    expect(l.status.error!.kind, HostLinkErrorKind.authFailed);
    expect(l.status.error!.retryable, isFalse);
    expect(l.status.error!.message, contains('中继访问令牌'));
    expect(road.connects, 1);
  });

  test('relay busy maps to a retryable unavailable error and recovers when the relay frees up', () async {
    road.failures.add(const GatewayException('busy', 'host is busy'));
    final seen = <HostLinkStatus>[];
    final l = link();
    l.statuses.listen(seen.add);
    await l.open();
    expect(l.status.isConnected, isTrue);
    expect(road.connects, 2);
    final busyStatus = seen.firstWhere((s) => s.phase == HostLinkPhase.reconnecting);
    expect(busyStatus.error!.kind, HostLinkErrorKind.unavailable);
    expect(busyStatus.error!.retryable, isTrue);
    expect(busyStatus.error!.message, contains('中继'));
  });

  test('gives up after the retries and says how often', () async {
    road.failures.addAll(List.filled(10, const GatewayException('unreachable')));
    final l = link();
    await expectLater(l.open(), throwsA(isA<HostLinkError>()));
    expect(l.status.phase, HostLinkPhase.failed);
    expect(l.status.error!.retryable, isTrue);
    expect(road.connects, 4);
  });

  test('"test the connection" reports the first failure', () async {
    road.failures.add(const GatewayException('unreachable'));
    final l = link(retryFirstOpen: false);
    await expectLater(l.open(), throwsA(isA<HostLinkError>()));
    expect(road.connects, 1);
  });

  test('a host that stops answering is noticed and reconnected', () async {
    final l = link();
    await l.open();
    host.hostAnswers = 500;
    await _until(() => l.status.phase == HostLinkPhase.reconnecting);
    host.hostAnswers = 200;
    await _until(() => l.status.isConnected);
  });

  test('a kick while reconnecting skips the wait', () async {
    final kicks = StreamController<void>.broadcast();
    addTearDown(kicks.close);
    road.failures.add(const GatewayException('unreachable'));
    final l = ComputerLink(
      road: road,
      name: 'Desk',
      kicks: kicks.stream,
      backoff: Backoff(initial: const Duration(seconds: 30), max: const Duration(seconds: 30)),
    );
    links.add(l);
    final opened = l.open();
    await _until(() => l.status.phase == HostLinkPhase.reconnecting);
    kicks.add(null);
    await opened.timeout(const Duration(seconds: 5));
    expect(l.status.isConnected, isTrue);
  });

  test('closing closes the way', () async {
    final l = link();
    await l.open();
    await l.close();
    expect(road.closed, isTrue);
    expect(l.status.phase, HostLinkPhase.idle);
  });

  test('autoStartDsh=false skips starting stopped DSH and lets useDsh start it on demand', () async {
    host.dsh = {'v': 1, 'installed': true, 'running': false};
    final l = link(retryFirstOpen: false, autoStartDsh: false);
    await l.open();
    expect(l.status.isConnected, isTrue);
    expect(l.agents, isNotNull);
    expect(l.hasDsh, isFalse);
    expect(l.dshInstalled, isTrue);
    expect(l.dshStartSkipped, isTrue);
    expect(host.seen, contains('GET /dsh-go/v1/dsh'));
    expect(host.seen.where((s) => s.startsWith('POST')), isEmpty);

    final replaced = l.clients.first;
    await l.useDsh();
    expect(await replaced, same(l.currentClient));
    expect(l.hasDsh, isTrue);
    expect(host.seen, contains('POST /dsh-go/v1/dsh'));
  });

  test('autoStartDsh=false still reuses an already-running DSH', () async {
    host.dsh = host.started;
    final l = link(retryFirstOpen: false, autoStartDsh: false);
    await l.open();
    expect(l.status.isConnected, isTrue);
    expect(l.hasDsh, isTrue);
    expect(host.seen.where((s) => s.startsWith('POST')), isEmpty);
  });

  test('shouldStartDsh predicate starts DSH when flipped to true before reconnect or connect completes', () async {
    host.dsh = {'v': 1, 'installed': true, 'running': false};
    var wantDsh = false;
    final l = link(retryFirstOpen: false, autoStartDsh: false, shouldStartDsh: () => wantDsh);
    await l.open();
    expect(l.hasDsh, isFalse);

    wantDsh = true;
    final phases = <HostLinkPhase>[];
    l.statuses.listen((s) => phases.add(s.phase));
    road.onBroken!(const GatewayException('closed'));
    await _until(() => phases.contains(HostLinkPhase.reconnecting) && l.status.isConnected);
    expect(l.hasDsh, isTrue);
    expect(host.seen, contains('POST /dsh-go/v1/dsh'));
  });

  test('useDsh re-probes and starts DSH even when initial dshInstalled was false', () async {
    host.dsh = {'v': 1, 'installed': false, 'running': false};
    final l = link(retryFirstOpen: false, autoStartDsh: false);
    await l.open();
    expect(l.dshInstalled, isFalse);
    expect(l.hasDsh, isFalse);

    host.dsh = {'v': 1, 'installed': true, 'running': false};
    await l.useDsh();
    expect(l.dshInstalled, isTrue);
    expect(l.hasDsh, isTrue);
  });

  test('failed useDsh clears in-flight lock so a subsequent retry succeeds', () async {
    host.dsh = {'v': 1, 'installed': true, 'running': false};
    host.dropDshStartSocket = true;
    final l = link(retryFirstOpen: false, autoStartDsh: false);
    await l.open();
    expect(l.hasDsh, isFalse);

    await expectLater(l.useDsh(), throwsA(isA<DshException>()));
    expect(l.hasDsh, isFalse);

    host.dropDshStartSocket = false;
    await l.useDsh();
    expect(l.hasDsh, isTrue);
  });
}

Future<void> _until(bool Function() done) async {
  for (var i = 0; i < 200 && !done(); i++) {
    await Future<void>.delayed(const Duration(milliseconds: 50));
  }
  expect(done(), isTrue);
}
