// This computer's host, installed and started from the app's own files with no shell
// (lib/desktop/local_computer.dart), against the real host in a temporary home.

@Timeout(Duration(minutes: 3))
library;

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dsh_app/desktop/local_computer.dart';
import 'package:dsh_app/desktop/this_computer.dart';
import 'package:dsh_app/remote/ssh/agent_host_package.dart';
import 'package:dsh_app/state/agent_host_state.dart';
import 'package:dsh_app/state/connection_state.dart' show thisHostPlaceProvider;
import 'package:dsh_app/state/hosts_state.dart' show HostRef, activeHostProvider;
import 'package:dsh_client/dsh_client.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../remote/support/agent_host_sources.dart';
import 'support/real_host.dart';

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
}

Future<void> _until(bool Function() done) async {
  for (var i = 0; i < 400 && !done(); i++) {
    await Future<void>.delayed(const Duration(milliseconds: 100));
  }
  expect(done(), isTrue, reason: 'waited 40 s');
}
