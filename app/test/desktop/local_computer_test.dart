// This computer's host, installed and started from the app's own files with no shell
// (lib/desktop/local_computer.dart), against the real host in a temporary home.

@Timeout(Duration(minutes: 3))
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dsh_app/desktop/local_computer.dart';
import 'package:dsh_app/desktop/this_computer.dart';
import 'package:dsh_app/desktop/windows_firewall.dart';
import 'package:dsh_app/remote/ssh/agent_host_package.dart';
import 'package:dsh_app/state/agent_host_state.dart';
import 'package:dsh_app/state/connection_state.dart' show thisHostPlaceProvider;
import 'package:dsh_app/state/hosts_state.dart' show HostRef, activeHostProvider;
import 'package:dsh_client/dsh_client.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../remote/support/agent_host_sources.dart';
import 'support/real_host.dart';

class _RestartingHost extends LocalHost {
  _RestartingHost(Directory home, this.up)
    : super(
        place: LocalHostPlace(home: home),
        loadPackage: () => throw StateError('unused'),
      );

  final AgentHostPlace up;
  final failed = Completer<AgentHostPlace>();
  final resumed = Completer<AgentHostPlace>();
  var attempts = 0;

  @override
  Future<AgentHostPlace> ensure() async => switch (++attempts) {
    1 => up,
    2 => failed.future,
    _ => resumed.future,
  };
}

class _StoppableHost extends LocalHost {
  _StoppableHost(Directory home, this.up)
    : super(
        place: LocalHostPlace(home: home),
        loadPackage: () => throw StateError('unused'),
      );

  final AgentHostPlace up;
  var ensures = 0;
  var stops = 0;

  @override
  Future<AgentHostPlace> ensure() async {
    ensures++;
    return up;
  }

  @override
  Future<void> stop({Duration timeout = const Duration(milliseconds: 1500)}) async {
    stops++;
  }
}

class _CapturingFirewall extends WindowsFirewallChannel {
  const _CapturingFirewall(this.elevated);

  final List<String?> elevated;

  @override
  Future<WindowsFirewallResult> allowHost({String? program}) async {
    elevated.add(program);
    return const WindowsFirewallResult.allowed();
  }
}

void main() {
  final skip = missingForRealHost();
  late Directory home;

  setUp(() => home = Directory.systemTemp.createTempSync('local computer '));
  Future<void> discard(LocalHost host) async {
    try {
      final place = await host.ensure();
      final connection = place.connection(Uri(scheme: 'http', host: '127.0.0.1', port: place.port));
      await connection.changeAgentHost(action: 'stop');
      connection.close();
    } on Object {
      // Not running.
    }
    for (var i = 0; home.existsSync() && i < 20; i++) {
      try {
        home.deleteSync(recursive: true);
      } on FileSystemException {
        await Future<void>.delayed(const Duration(milliseconds: 250));
      }
    }
  }

  test('all place waiters survive a failed attempt after the gateway watch ends', () async {
    addTearDown(() => home.deleteSync());
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    final host = _RestartingHost(home, AgentHostPlace(port: server.port, token: 'test'));
    late HttpResponse watch;
    server.listen((request) async {
      watch = request.response..bufferOutput = false;
      watch.write('data: {"id":"a","name":"desk"}\n\n');
      await watch.flush();
    });
    final container = ProviderContainer(
      overrides: [
        localHostProvider.overrideWithValue(host),
        localComputerRetryProvider.overrideWithValue(Duration.zero),
      ],
    );
    addTearDown(container.dispose);
    final controller = container.read(localComputerProvider.notifier);
    await _until(() => container.read(localComputerProvider).phase == ThisComputerPhase.ready);
    await watch.close();
    await _until(() => host.attempts == 2);
    expect(container.read(localComputerProvider).phase, ThisComputerPhase.starting);
    expect(container.read(localComputerProvider).gateway, isNull);
    final first = controller.place();
    host.failed.completeError(const SocketException('restarting'));
    await _until(() => host.attempts == 3);
    final second = controller.place();
    expect(second, same(first));
    host.resumed.complete(host.up);
    expect(await Future.wait([first, second]).timeout(const Duration(seconds: 2)), [host.up, host.up]);
    await _until(() => container.read(localComputerProvider).phase == ThisComputerPhase.ready);
    expect((await controller.allowFirewall()).outcome, WindowsFirewallOutcome.unavailable);
  });

  test('allowFirewall uses program from host.json for an already-running host and falls back to bundledNode', () async {
    final sseClients = <HttpResponse>[];
    final firewallRefreshes = <String>[];
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() async {
      for (final res in sseClients) {
        await res.close();
      }
      await server.close(force: true);
      if (home.existsSync()) home.deleteSync(recursive: true);
    });
    server.listen((request) async {
      if (request.uri.path == '/dsh-go/v1/agent-host') {
        request.response
          ..statusCode = 200
          ..headers.contentType = ContentType.json
          ..write(jsonEncode({'v': 1, 'version': '2.1.0', 'build': 'h1'}));
        await request.response.close();
        return;
      }
      if (request.uri.path == '/dsh-go/v1/gateway' && request.method == 'GET') {
        request.response
          ..bufferOutput = false
          ..headers.contentType = ContentType('text', 'event-stream', charset: 'utf-8')
          ..write('data: ${jsonEncode({'id': 'a', 'name': 'desk', 'firewall': 'missing'})}\n\n');
        await request.response.flush();
        sseClients.add(request.response);
        return;
      }
      if (request.uri.path == '/dsh-go/v1/gateway' && request.method == 'POST') {
        final body = jsonDecode(await utf8.decoder.bind(request).join()) as Map<String, Object?>;
        firewallRefreshes.add(body['action'] as String);
        request.response
          ..headers.contentType = ContentType.json
          ..write(jsonEncode({'id': 'a', 'name': 'desk', 'firewall': 'allowed'}));
        await request.response.close();
        return;
      }
      request.response.statusCode = 404;
      await request.response.close();
    });

    const reportedNode = r'C:\Program Files\nodejs\node.exe';
    const bundledNode = r'C:\Program Files\DSH Go\data\node\node.exe';

    Future<({WindowsFirewallResult result, List<String?> elevated})> runCase({
      required String? bundled,
      required Map<String, Object?> hostJson,
    }) async {
      final caseHome = Directory('${home.path}/case-${DateTime.now().microsecondsSinceEpoch}')..createSync();
      final place = LocalHostPlace(home: caseHome, bundledNode: bundled);
      Directory('${place.root.path}/host').createSync(recursive: true);
      File('${place.root.path}/host/state.json').writeAsStringSync(
        jsonEncode({
          'current': {'id': '2.1.0+1', 'hash': 'h1'},
        }),
      );
      place.data.createSync(recursive: true);
      File('${place.data.path}/host.json').writeAsStringSync(jsonEncode(hostJson));
      final host = LocalHost(
        place: place,
        packageId: '2.1.0+1',
        loadPackage: () => throw StateError('unused'),
      );
      final elevated = <String?>[];
      final container = ProviderContainer(
        overrides: [
          localHostPlaceProvider.overrideWithValue(place),
          localHostProvider.overrideWithValue(host),
          windowsFirewallProvider.overrideWithValue(_CapturingFirewall(elevated)),
        ],
      );
      addTearDown(container.dispose);
      final controller = container.read(localComputerProvider.notifier);
      await _until(() => container.read(localComputerProvider).phase == ThisComputerPhase.ready);
      final result = await controller.allowFirewall();
      return (result: result, elevated: elevated);
    }

    // 1. Running host reports program in host.json -> reported program takes precedence over bundledNode.
    final withProgram = await runCase(
      bundled: bundledNode,
      hostJson: {'url': 'http://127.0.0.1:${server.port}', 'token': 'tok-1', 'program': reportedNode},
    );
    expect(withProgram.result.isAllowed, isTrue);
    expect(withProgram.elevated, [reportedNode]);

    // 2. Older running host omits program in host.json -> falls back to bundledNode instead of unavailable.
    final withBundledFallback = await runCase(
      bundled: bundledNode,
      hostJson: {'url': 'http://127.0.0.1:${server.port}', 'token': 'tok-2'},
    );
    expect(withBundledFallback.result.isAllowed, isTrue);
    expect(withBundledFallback.elevated, [bundledNode]);

    // 3. Running host omits program and no bundledNode exists -> returns unavailable without elevating.
    final withoutEither = await runCase(
      bundled: null,
      hostJson: {'url': 'http://127.0.0.1:${server.port}', 'token': 'tok-3'},
    );
    expect(withoutEither.result.outcome, WindowsFirewallOutcome.unavailable);
    expect(withoutEither.elevated, isEmpty);
    expect(firewallRefreshes, ['firewall', 'firewall']);
  });

  for (final missing in ['versions/old/bin/dsh-go-agents.js', 'run.mjs']) {
    test('a cold start repairs missing $missing even at the current version', () async {
      final place = RealHost.placeIn(home);
      final root = '${place.root.path}/host';
      Directory('$root/versions/old/bin').createSync(recursive: true);
      File('$root/state.json').writeAsStringSync(
        jsonEncode({
          'current': {'id': '2.0.0+1', 'hash': 'old'},
        }),
      );
      for (final file in ['versions/old/bin/dsh-go-agents.js', 'run.mjs']) {
        if (file != missing) File('$root/$file').createSync();
      }
      final host = LocalHost(
        place: place,
        packageId: '2.0.0+1',
        loadPackage: () async => AgentHostPackage(id: '2.0.0+1', files: agentHostSources()),
      );
      addTearDown(() => discard(host));
      await host.ensure();
      final installed = AgentHostInstalled.parse(File('$root/state.json').readAsStringSync())!;
      expect(File('$root/versions/${installed.hash}/bin/dsh-go-agents.js').existsSync(), isTrue);
      expect(File('$root/run.mjs').existsSync(), isTrue);
      expect(host.program, '${Process.runSync('node', ['-p', 'process.execPath']).stdout}'.trim());
      expect(place.root.listSync().where((f) => f.path.contains('incoming-')), isEmpty);
    }, skip: skip);
  }

  test('installs and starts the host, and finds it running the next time', () async {
    final host = RealHost.hostIn(home);
    addTearDown(() => discard(host));
    final first = await host.ensure();
    expect(File('${home.path}/.dsh-go/host/state.json').existsSync(), isTrue);
    final second = await host.ensure();
    expect((second.port, second.token), (first.port, first.token), reason: 'the one that runs is used');
    final connection = first.connection(Uri(scheme: 'http', host: '127.0.0.1', port: first.port));
    addTearDown(connection.close);
    expect((await connection.agentHostService()).build, isNotNull);
  }, skip: skip);

  test('a newer app brings its version over, and the same one is left alone', () async {
    final first = RealHost.hostIn(home, id: '2.0.0+1');
    addTearDown(() => discard(first));
    await first.ensure();
    File state() => File('${home.path}/.dsh-go/host/state.json');
    final before = state().readAsStringSync();
    await RealHost.hostIn(home, id: '2.0.0+1').ensure();
    expect(state().readAsStringSync(), before);
    final newer = LocalHost(
      place: RealHost.placeIn(home),
      loadPackage: () async => AgentHostPackage(
        id: '2.0.1+2',
        files: {...agentHostSources(), 'lib/id.js': Uint8List.fromList('2.0.1'.codeUnits)},
      ),
    );
    await newer.ensure();
    expect(state().readAsStringSync(), contains('2.0.1+2'));
  }, skip: skip);

  test('the desktop overrides make this computer the host the app starts on', () async {
    final container = ProviderContainer(overrides: thisComputerOverrides());
    addTearDown(container.dispose);
    expect(container.read(activeHostProvider), HostRef.thisComputer);
    expect(container.read(thisHostPlaceProvider), isNotNull);
    container.dispose();
  });

  test('the controller follows the gateway and does what it is asked', () async {
    final container = ProviderContainer(
      overrides: [
        localHostPlaceProvider.overrideWithValue(RealHost.placeIn(home)),
        agentHostPackageProvider.overrideWith(
          (ref) async => AgentHostPackage(id: '2.0.0+1', files: agentHostSources()),
        ),
      ],
    );
    addTearDown(() async {
      final place = await container.read(localComputerProvider.notifier).place();
      container.dispose();
      final connection = place.connection(Uri(scheme: 'http', host: '127.0.0.1', port: place.port));
      await connection.changeAgentHost(action: 'stop');
      connection.close();
      await discard(RealHost.hostIn(home));
    });
    final controller = container.read(localComputerProvider.notifier);
    expect(container.read(localComputerProvider).phase, ThisComputerPhase.starting);
    await _until(() => container.read(localComputerProvider).phase == ThisComputerPhase.ready);
    final gateway = container.read(localComputerProvider).gateway!;
    expect(gateway.id, matches(RegExp(r'^[0-9a-f]{16}$')));
    expect(gateway.listening, isFalse, reason: 'it listens when pairing starts');

    await controller.pair();
    final pairing = container.read(localComputerProvider).gateway!.pairing!;
    expect(pairing.link, startsWith('dshgo://pair?'));
    expect(container.read(localComputerProvider).gateway!.listening, isTrue);
    expect(container.read(localComputerProvider).gateway!.firewall, isNull, reason: 'on the loopback it is not asked');
    await controller.rename('Desk');
    expect(container.read(localComputerProvider).gateway!.name, 'Desk');
    await controller.cancelPairing();
    expect(container.read(localComputerProvider).gateway!.pairing, isNull);
    expect((await controller.place()).port, greaterThan(0));
  }, skip: skip);

  test('warm ensure skips loadPackage and Node probe when version is current and host answers ping', () async {
    final queries = <Map<String, String>>[];
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    server.listen((request) async {
      queries.add(request.uri.queryParameters);
      request.response.statusCode = 200;
      request.response.headers.contentType = ContentType.json;
      request.response.write(jsonEncode({'v': 1, 'version': '0.1.0', 'build': 'h1', 'startedAt': 1, 'restarting': false}));
      await request.response.close();
    });

    final place = LocalHostPlace(home: home, bundledNode: '${home.path}/missing-node');
    Directory('${place.root.path}/host').createSync(recursive: true);
    File('${place.root.path}/host/state.json').writeAsStringSync(
      jsonEncode({
        'current': {'id': '2.0.0+1', 'hash': 'h1'},
      }),
    );
    place.data.createSync(recursive: true);
    File('${place.data.path}/host.json').writeAsStringSync(
      jsonEncode({'url': 'http://127.0.0.1:${server.port}', 'token': 'tok-1'}),
    );
    addTearDown(() {
      if (home.existsSync()) home.deleteSync(recursive: true);
    });

    var packageLoads = 0;
    final host = LocalHost(
      place: place,
      packageId: '2.0.0+1',
      loadPackage: () async {
        packageLoads++;
        throw StateError('loadPackage must not be called on warm start');
      },
    );

    final found = await host.ensure();
    expect(found.port, server.port);
    expect(found.token, 'tok-1');
    expect(packageLoads, 0);
    expect(queries, [
      {'ping': '1'},
    ]);
  });

  test('stop writes stop marker when installed, posts action=stop with auth cookie, and waits for exit', () async {
    final received = <({String method, String path, String? cookie, String body})>[];
    late HttpServer server;
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    addTearDown(() {
      if (home.existsSync()) home.deleteSync(recursive: true);
    });

    final place = LocalHostPlace(home: home);
    Directory('${place.root.path}/host').createSync(recursive: true);
    File('${place.root.path}/host/state.json').writeAsStringSync(
      jsonEncode({
        'current': {'id': '2.1.1+1', 'hash': 'h1'},
      }),
    );
    place.data.createSync(recursive: true);
    File('${place.data.path}/host.json').writeAsStringSync(
      jsonEncode({'url': 'http://127.0.0.1:${server.port}', 'token': 'tok-stop'}),
    );

    server.listen((request) async {
      final body = await utf8.decoder.bind(request).join();
      received.add((
        method: request.method,
        path: request.uri.path,
        cookie: request.headers.value(HttpHeaders.cookieHeader),
        body: body,
      ));
      request.response.statusCode = 200;
      request.response.headers.contentType = ContentType.json;
      request.response.write(jsonEncode({'v': 1, 'version': '0.1.0', 'build': 'h1'}));
      await request.response.close();
      if (request.method == 'POST') {
        unawaited(server.close(force: true));
      }
    });

    final host = LocalHost(place: place, loadPackage: () => throw StateError('unused'));
    await host.stop();

    final stopFile = File('${place.root.path}/host/stop');
    expect(stopFile.existsSync(), isTrue);
    expect(stopFile.readAsStringSync(), isEmpty);
    expect(received, hasLength(1));
    expect(received.single.method, 'POST');
    expect(received.single.path, '/dsh-go/v1/agent-host');
    expect(received.single.cookie, 'dsh-go-agents-auth=tok-stop');
    expect(jsonDecode(received.single.body), {'action': 'stop'});
  });

  test('stop tolerates missing, invalid, or dead host.json without throwing', () async {
    addTearDown(() {
      if (home.existsSync()) home.deleteSync(recursive: true);
    });
    final place = LocalHostPlace(home: home);
    final host = LocalHost(place: place, loadPackage: () => throw StateError('unused'));

    await host.stop();
    expect(File('${place.root.path}/host/stop').existsSync(), isFalse);

    place.data.createSync(recursive: true);
    final hostFile = File('${place.data.path}/host.json')..writeAsStringSync('{not json');
    await host.stop();

    final probe = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final deadPort = probe.port;
    await probe.close(force: true);
    hostFile.writeAsStringSync(jsonEncode({'url': 'http://127.0.0.1:$deadPort', 'token': 'tok-dead'}));
    await host.stop(timeout: const Duration(milliseconds: 500));
  });

  test('stopForQuit cancels gateway watch, stops host, and prevents retry restarts', () async {
    addTearDown(() {
      if (home.existsSync()) home.deleteSync(recursive: true);
    });
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    final host = _StoppableHost(home, AgentHostPlace(port: server.port, token: 'test'));
    late HttpResponse watch;
    HttpResponse? remoteWatch;
    var watchRequests = 0;
    var remoteWatchRequests = 0;
    server.listen((request) async {
      if (request.uri.path == '/dsh-go/v1/remote-account') {
        remoteWatchRequests++;
        final res = remoteWatch = request.response..bufferOutput = false;
        res.write('data: {"signedIn":false,"status":"signed_out"}\n\n');
        await res.flush();
        return;
      }
      watchRequests++;
      watch = request.response..bufferOutput = false;
      watch.write('data: {"id":"a","name":"desk"}\n\n');
      await watch.flush();
    });
    final container = ProviderContainer(
      overrides: [
        localHostProvider.overrideWithValue(host),
        localComputerRetryProvider.overrideWithValue(Duration.zero),
      ],
    );
    addTearDown(container.dispose);
    final controller = container.read(localComputerProvider.notifier);
    await _until(() => container.read(localComputerProvider).phase == ThisComputerPhase.ready);
    expect(host.ensures, 1);

    await controller.stopForQuit();
    await controller.stopForQuit();
    await controller.retry();
    // Simulate the stopping host dropping both SSE streams while retry delay is zero.
    await watch.close();
    await remoteWatch?.close();
    await Future<void>.delayed(const Duration(milliseconds: 50));

    expect(host.stops, 1);
    expect(host.ensures, 1);
    expect(watchRequests, 1);
    expect(remoteWatchRequests, lessThanOrEqualTo(1));
    expect(controller.connection, isNull);
  });

  test('remote-account SSE self-heals after transient drop/503 and stops on 404', () async {
    addTearDown(() {
      if (home.existsSync()) home.deleteSync(recursive: true);
    });
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    final host = _StoppableHost(home, AgentHostPlace(port: server.port, token: 'test'));
    final openWatches = <HttpResponse>[];
    var remoteAttempts = 0;
    server.listen((request) async {
      if (request.uri.path == '/dsh-go/v1/remote-account') {
        remoteAttempts++;
        if (remoteAttempts == 1) {
          // 1st attempt: transient 503 error -> should auto-retry.
          request.response.statusCode = 503;
          await request.response.close();
          return;
        }
        if (remoteAttempts == 2) {
          // 2nd attempt: delivers state then closes cleanly (onDone) -> should auto-retry.
          final res = request.response
            ..bufferOutput = false
            ..headers.contentType = ContentType('text', 'event-stream', charset: 'utf-8');
          res.write('data: {"signedIn":false,"status":"signed_out"}\n\n');
          await res.flush();
          await res.close();
          return;
        }
        // 3rd attempt: stays open and delivers signed-in update.
        final res = request.response
          ..bufferOutput = false
          ..headers.contentType = ContentType('text', 'event-stream', charset: 'utf-8');
        res.write('data: {"signedIn":true,"account":"alice","status":"connected"}\n\n');
        await res.flush();
        openWatches.add(res);
        return;
      }
      final res = request.response..bufferOutput = false;
      res.write('data: {"id":"a","name":"desk"}\n\n');
      await res.flush();
      openWatches.add(res);
    });

    final container = ProviderContainer(
      overrides: [
        localHostProvider.overrideWithValue(host),
        localComputerRetryProvider.overrideWithValue(const Duration(milliseconds: 20)),
      ],
    );
    addTearDown(() async {
      for (final res in openWatches) {
        await res.close();
      }
      container.dispose();
    });
    container.read(localComputerProvider);
    await _until(() => container.read(localComputerProvider).remoteAccount?.account == 'alice');
    expect(remoteAttempts, 3);
    expect(container.read(localComputerProvider).remoteAccount?.signedIn, isTrue);

    // Separate server returning 404 for /dsh-go/v1/remote-account must NOT retry.
    final legacyServer = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => legacyServer.close(force: true));
    var legacyRemoteHits = 0;
    legacyServer.listen((request) async {
      if (request.uri.path == '/dsh-go/v1/remote-account') {
        legacyRemoteHits++;
        request.response.statusCode = 404;
        await request.response.close();
        return;
      }
      final res = request.response..bufferOutput = false;
      res.write('data: {"id":"b","name":"legacy"}\n\n');
      await res.flush();
      openWatches.add(res);
    });
    final legacyHost = _StoppableHost(home, AgentHostPlace(port: legacyServer.port, token: 'test'));
    final legacyContainer = ProviderContainer(
      overrides: [
        localHostProvider.overrideWithValue(legacyHost),
        localComputerRetryProvider.overrideWithValue(const Duration(milliseconds: 20)),
      ],
    );
    addTearDown(legacyContainer.dispose);
    legacyContainer.read(localComputerProvider);
    await _until(() => legacyContainer.read(localComputerProvider).phase == ThisComputerPhase.ready);
    await Future<void>.delayed(const Duration(milliseconds: 120));
    expect(legacyRemoteHits, 1);
    expect(legacyContainer.read(localComputerProvider).remoteAccount, isNull);
  });
}

Future<void> _until(bool Function() done) async {
  for (var i = 0; i < 400 && !done(); i++) {
    await Future<void>.delayed(const Duration(milliseconds: 100));
  }
  expect(done(), isTrue, reason: 'waited 40 s');
}
