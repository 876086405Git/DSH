import 'package:dsh_app/state/connection_state.dart';
import 'package:dsh_app/state/exec_host_state.dart';
import 'package:dsh_app/state/hosts_state.dart' show HostKind;
import 'package:dsh_app/ui/session/exec_host_sheet.dart';
import 'package:dsh_client/dsh_client.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../plugins/support/fake_plugin_host.dart' show FakePluginCarrier, fakeHost;
import '../providers/support.dart' show settle;
import '../shell/golden_harness.dart' show goldenApp, loadGoldenFonts;

const _session = 's1';
const _build = ExecHostInfo(handle: 'ssh-build', displayName: 'build');

Map<String, Object?> _listing(String path, List<(String, bool)> folders) => {
  'path': path,
  'root': '/',
  'home': '/home/me',
  'crumbs': [
    {'name': '/', 'path': '/'},
    for (final (i, part) in path.split('/').skip(1).indexed)
      {'name': part, 'path': '/${path.split('/').skip(1).take(i + 1).join('/')}'},
  ],
  'directories': [
    for (final (name, hidden) in folders) {'name': name, 'path': '$path/$name', 'hidden': hidden},
  ],
  'truncated': false,
};

Future<FakePluginCarrier> _pump(
  WidgetTester tester, {
  required Widget child,
  ExecHostState? state,
  HostKind kind = HostKind.local,
}) async {
  await tester.runAsync(loadGoldenFonts);
  tester.view.devicePixelRatio = 2;
  tester.view.physicalSize = const Size(780, 1688);
  addTearDown(tester.view.reset);
  final carrier = FakePluginCarrier();
  await tester.pumpWidget(
    goldenApp(
      brightness: Brightness.light,
      home: Scaffold(body: child),
      overrides: [
        activeConnectionProvider.overrideWithValue(
          AsyncData<HostConnection?>(fakeHost(DshClient.withCarrier(carrier), kind: kind)),
        ),
        execHostStateProvider.overrideWith((ref, id) async => state),
      ],
    ),
  );
  await settle(tester);
  return carrier;
}

DshRemoteException _unavailable(String message) => DshRemoteException('execHostOption/unavailable', message);

void main() {
  group('execHostProblem', () {
    test('names the Host refusals by their code', () {
      expect(
        execHostProblem(const DshRemoteException('execHostOption/not-a-directory', 'x')),
        ExecHostProblem.noFolder,
      );
      expect(
        execHostProblem(const DshRemoteException('execHostOption/unknown-host', 'x')),
        ExecHostProblem.unknownHost,
      );
      expect(execHostProblem(const DshRemoteException('execHostOption/refused', 'x')), ExecHostProblem.refused);
      expect(execHostProblem(const DshRemoteException('gateway/timeout', 'x')), ExecHostProblem.other);
      expect(execHostProblem(StateError('x')), ExecHostProblem.other);
    });

    test('reads the common OpenSSH causes out of an unreachable host', () {
      expect(execHostProblem(_unavailable('Host key verification failed.')), ExecHostProblem.hostKey);
      expect(execHostProblem(_unavailable('me@build: Permission denied (publickey).')), ExecHostProblem.auth);
      expect(
        execHostProblem(_unavailable('ssh: Could not resolve hostname build: Name or service not known')),
        ExecHostProblem.noHost,
      );
      expect(
        execHostProblem(_unavailable('ssh: connect to host 10.0.0.2 port 22: Connection refused')),
        ExecHostProblem.connectionRefused,
      );
      expect(
        execHostProblem(_unavailable('ssh: connect to host 10.0.0.2 port 22: Operation timed out')),
        ExecHostProblem.network,
      );
      // The computer was reached; it could not fetch Node.
      expect(execHostProblem(_unavailable('curl: (6) Could not resolve host: nodejs.org')), ExecHostProblem.prepare);
      expect(execHostProblem(_unavailable('node download failed: HTTP 503')), ExecHostProblem.prepare);
      // 「tar」 is a word, not part of 「start」.
      expect(execHostProblem(_unavailable('daemon did not start')), ExecHostProblem.unavailable);
    });
  });

  group('ExecHostRow', () {
    testWidgets('hidden where the Host offers no execution hosts', (tester) async {
      await _pump(tester, child: const ExecHostRow(sessionId: _session, under: false, readOnly: false));
      expect(find.byKey(const ValueKey('overview-exec-host')), findsNothing);
    });

    testWidgets('shown with no computer yet, naming this phone', (tester) async {
      await _pump(
        tester,
        state: const ExecHostState(hosts: [], selection: null),
        child: const ExecHostRow(sessionId: _session, under: false, readOnly: false),
      );
      expect(find.byKey(const ValueKey('overview-exec-host')), findsOneWidget);
      expect(find.text('这台手机'), findsOneWidget);
    });

    testWidgets('names the computer and folder chosen', (tester) async {
      await _pump(
        tester,
        state: const ExecHostState(
          hosts: [_build],
          selection: ExecHostSelection(host: 'ssh-build', cwd: '/home/me/api'),
        ),
        child: const ExecHostRow(sessionId: _session, under: false, readOnly: false),
      );
      expect(find.text('build · api'), findsOneWidget);
    });
  });

  group('ExecHostSheet', () {
    testWidgets('on the phone, no computer yet offers to add one', (tester) async {
      await _pump(
        tester,
        state: const ExecHostState(hosts: [], selection: null),
        child: const ExecHostSheet(sessionId: _session),
      );
      expect(find.text('还没有可以用来执行的电脑'), findsOneWidget);
      expect(find.byKey(const ValueKey('exec-host-add')), findsOneWidget);
      expect(find.textContaining('~/.ssh/config'), findsNothing);
    });

    testWidgets('on a computer, no host yet shows the SSH config lines', (tester) async {
      await _pump(
        tester,
        kind: HostKind.ssh,
        state: const ExecHostState(hosts: [], selection: null),
        child: const ExecHostSheet(sessionId: _session),
      );
      expect(find.text('这台主机'), findsOneWidget);
      expect(find.textContaining('Host build'), findsOneWidget);
      expect(find.byKey(const ValueKey('exec-host-add')), findsNothing);
    });

    testWidgets('folds hidden folders away until asked', (tester) async {
      final carrier = await _pump(
        tester,
        state: const ExecHostState(hosts: [_build], selection: null),
        child: const ExecHostSheet(sessionId: _session),
      );
      carrier.handlers['execHostOption/listDirectories'] = (args) =>
          _listing('/home/me', [('api', false), ('.config', false), ('Library', true)]);
      await tester.tap(find.byKey(const ValueKey('exec-host-ssh-build')));
      await settle(tester);
      expect(find.text('api'), findsOneWidget);
      expect(find.text('.config'), findsNothing);
      expect(find.text('Library'), findsNothing);
      await tester.tap(find.byKey(const ValueKey('exec-host-show-hidden')));
      await settle(tester);
      expect(find.text('.config'), findsOneWidget);
      expect(find.text('Library'), findsOneWidget);
    });

    testWidgets('a refused sign-in says so, and trying again reads the folder', (tester) async {
      final carrier = await _pump(
        tester,
        state: const ExecHostState(hosts: [_build], selection: null),
        child: const ExecHostSheet(sessionId: _session),
      );
      var refuse = true;
      carrier.handlers['execHostOption/listDirectories'] = (args) {
        if (refuse) throw _unavailable('me@build: Permission denied (publickey).');
        return _listing('/home/me', [('api', false)]);
      };
      await tester.tap(find.byKey(const ValueKey('exec-host-ssh-build')));
      await settle(tester);
      expect(find.text('登录被拒绝，检查用户名和密钥'), findsOneWidget);
      expect(find.textContaining('Permission denied'), findsOneWidget);
      refuse = false;
      await tester.tap(find.byKey(const ValueKey('exec-host-retry')));
      await settle(tester);
      expect(find.text('api'), findsOneWidget);
      expect(carrier.argsOf('execHostOption/listDirectories'), hasLength(2));
    });

    testWidgets('a typed path opens that folder', (tester) async {
      final carrier = await _pump(
        tester,
        state: const ExecHostState(hosts: [_build], selection: null),
        child: const ExecHostSheet(sessionId: _session),
      );
      carrier.handlers['execHostOption/listDirectories'] = (args) =>
          _listing(args['path'] as String? ?? '/home/me', [('src', false)]);
      await tester.tap(find.byKey(const ValueKey('exec-host-ssh-build')));
      await settle(tester);
      await tester.tap(find.byTooltip('输入路径'));
      await settle(tester);
      await tester.enterText(find.byKey(const ValueKey('exec-host-path')), '/srv/app');
      await tester.testTextInput.receiveAction(TextInputAction.go);
      await settle(tester);
      expect(carrier.argsOf('execHostOption/listDirectories').last['path'], '/srv/app');
      expect(find.text('在「app」执行'), findsOneWidget);
    });
  });
}
