// The DSH of this computer as the app learns it from the real host (lib/desktop/local_computer.dart):
// a temporary home and a fake `dsh` on PATH.

@Timeout(Duration(minutes: 3))
library;

import 'dart:async';
import 'dart:io';

import 'package:dsh_app/desktop/dsh_presence.dart';
import 'package:dsh_app/desktop/local_computer.dart';
import 'package:dsh_app/desktop/this_computer.dart';
import 'package:dsh_app/remote/ssh/agent_host_package.dart';
import 'package:dsh_app/state/agent_host_state.dart';
import 'package:dsh_client/dsh_client.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../remote/support/agent_host_sources.dart';
import 'support/real_host.dart';

const _fake = '''
const args = process.argv.slice(2);
if (args.includes('--version')) { console.log('0.9.9'); process.exit(0); }
if (args[0] === 'web') {
  const server = require('node:http').createServer((req, res) => {
    const url = new URL(req.url, 'http://127.0.0.1');
    if (req.method === 'GET' && url.pathname === '/' && url.searchParams.get('token') === 'fake-token') {
      res.writeHead(303, { location: './', 'set-cookie': 'dsh-auth-fake=v1.fake; Path=/; HttpOnly; SameSite=Strict' });
      res.end();
      return;
    }
    res.statusCode = 401;
    res.end('unauthorized');
  });
  server.listen(0, '127.0.0.1', () => console.log('DSH web: http://127.0.0.1:' + server.address().port + '/?token=fake-token'));
}
''';

const _brokenFake = '''
const args = process.argv.slice(2);
if (args.includes('--version')) { console.log('0.9.9'); process.exit(0); }
if (args[0] === 'web') {
  console.log('dsh web: http://127.0.0.1:9/?token=leaked-secret-token');
  process.exit(1);
}
''';

/// A `dsh` in [folder]: `--version` answers, `web` serves until it is killed.
void _installFakeDsh(Directory folder, {String script = _fake}) {
  folder.createSync(recursive: true);
  File('${folder.path}/fake-dsh.js').writeAsStringSync(script);
  if (Platform.isWindows) {
    File('${folder.path}/dsh.cmd').writeAsStringSync('@node "%~dp0\\fake-dsh.js" %*\r\n');
  } else {
    final file = File('${folder.path}/dsh')
      ..writeAsStringSync('#!/bin/sh\nexec node "${folder.path}/fake-dsh.js" "\$@"\n');
    Process.runSync('chmod', ['+x', file.path]);
  }
}

void main() {
  test('the firewall of this computer can be read without asking for anything', () async {
    final result = await Process.run('node', [
      '--input-type=module',
      '-e',
      "import { firewallState } from './../runtime/agent-host/lib/gateway/firewall.js'; console.log(String(await firewallState()))",
    ]);
    expect(result.exitCode, 0, reason: '${result.stderr}');
    expect('${result.stdout}'.trim(), Platform.isWindows ? anyOf('allowed', 'blocked', 'missing', 'null') : 'null');
  }, skip: missingForRealHost());

  final skip = missingForRealHost();
  late Directory home;
  setUp(() => home = Directory.systemTemp.createTempSync('local dsh '));

  ProviderContainer open(LocalHostPlace place) {
    final container = ProviderContainer(
      overrides: [
        ...thisComputerOverrides(),
        localHostPlaceProvider.overrideWithValue(place),
        localComputerRetryProvider.overrideWithValue(const Duration(milliseconds: 200)),
        agentHostPackageProvider.overrideWith(
          (ref) async => AgentHostPackage(id: '2.0.0+1', files: agentHostSources()),
        ),
      ],
    );
    addTearDown(() async {
      // The controller would bring a stopped host up again: it goes first.
      AgentHostPlace? place;
      try {
        place = await (container.read(thisComputerProvider.notifier) as LocalComputerController).place().timeout(
          const Duration(seconds: 90),
        );
      } on TimeoutException {
        // It never came up.
      }
      container.dispose();
      if (place != null) {
        final connection = place.connection(Uri(scheme: 'http', host: '127.0.0.1', port: place.port));
        try {
          await connection.changeAgentHost(action: 'stop');
        } on Object {
          // Gone already.
        }
        connection.close();
      }
      // The DSH the host started outlives it by design.
      final pid = File('${home.path}/.dsh-go/agents/dsh/web.pid');
      if (pid.existsSync()) Process.killPid(int.tryParse(pid.readAsStringSync()) ?? 0);
      for (var i = 0; home.existsSync() && i < 40; i++) {
        try {
          home.deleteSync(recursive: true);
        } on FileSystemException {
          await Future<void>.delayed(const Duration(milliseconds: 250));
        }
      }
    });
    return container;
  }

  test('a computer without DSH says so, and one with it can start it', () async {
    final bin = Directory('${home.path}/bin');
    final container = open(RealHost.placeIn(home, onPath: [bin.path]));
    final computer = container.read(thisComputerProvider.notifier) as LocalComputerController;
    container.listen(dshPresenceProvider, (_, _) {});
    await _until(() => container.read(dshPresenceProvider).value != null, 'first answer');
    final none = container.read(dshPresenceProvider).value!;
    expect((none.installed, none.running, none.version), (false, false, null));

    // It turns up on PATH and the host is another one: the answer is read again.
    _installFakeDsh(bin);
    final before = computer.hostKey;
    await computer.connection!.changeAgentHost(action: 'stop');
    await _until(() => computer.hostKey != null && computer.hostKey != before, 'host again');
    await _until(() => container.read(dshPresenceProvider).value?.installed == true, 'installed seen');
    final found = container.read(dshPresenceProvider).value!;
    expect((found.version, found.running), ('0.9.9', false));

    await container.read(dshPresenceProvider.notifier).start();
    final started = container.read(dshPresenceProvider).value!;
    expect((started.installed, started.running), (true, true));
  }, skip: skip);

  test('installing without a way to install keeps what was known and says why', () async {
    final container = open(RealHost.placeIn(home));
    container.listen(dshPresenceProvider, (_, _) {});
    await _until(() => container.read(dshPresenceProvider).value != null);
    await container.read(dshPresenceProvider.notifier).start();
    final state = container.read(dshPresenceProvider);
    expect(state.hasError, isTrue, reason: 'there is no DSH to start');
    expect(state.value?.installed, isFalse);
  }, skip: skip);

  test('a broken DSH that exits after printing a URL reports failure and redacts the token', () async {
    final bin = Directory('${home.path}/bin');
    _installFakeDsh(bin, script: _brokenFake);
    final container = open(RealHost.placeIn(home, onPath: [bin.path]));
    container.listen(dshPresenceProvider, (_, _) {});
    await _until(() => container.read(dshPresenceProvider).value?.installed == true, 'installed seen');
    await container.read(dshPresenceProvider.notifier).start();
    final state = container.read(dshPresenceProvider);
    expect(state.hasError, isTrue, reason: 'start must fail instead of returning running=false');
    expect('${state.error}', isNot(contains('leaked-secret-token')));
    expect(state.value?.running, isFalse);
  }, skip: skip);

  test('it is unknown while the host is not up', () async {
    final container = open(RealHost.placeIn(home));
    expect(await container.read(dshPresenceProvider.future), isNull);
    expect(container.read(thisComputerProvider).phase, ThisComputerPhase.starting);
  }, skip: skip);
}

Future<void> _until(bool Function() done, [String what = 'the wait']) async {
  for (var i = 0; i < 400 && !done(); i++) {
    await Future<void>.delayed(const Duration(milliseconds: 100));
  }
  expect(done(), isTrue, reason: '$what: waited 40 s');
}
