// The Root terminal on the shared TerminalPage: its own title and badge, its
// own remembered shell, and a revoked state that offers nothing to reopen.

import 'package:dsh_app/l10n/l10n.dart';
import 'package:dsh_app/root/root_terminal_backend.dart';
import 'package:dsh_app/state/terminal_state.dart';
import 'package:dsh_app/ui/terminal/terminal_page.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../shell/golden_harness.dart';
import 'support.dart';

Future<void> _pumpRoot(WidgetTester tester, FakeTerminalBackend backend) async {
  usePhoneSurface(tester);
  await tester.pumpWidget(
    goldenApp(
      brightness: Brightness.light,
      overrides: terminalOverrides(backend),
      home: const TerminalPage(sessionId: rootTerminalOwner),
    ),
  );
  await settleTerminal(tester);
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    TerminalWorkspace.viewSizeWait = Duration.zero;
    TerminalWorkspace.resizeSettle = Duration.zero;
  });

  testWidgets('titled Root terminal with a ROOT badge', (tester) async {
    await _pumpRoot(tester, FakeTerminalBackend(terminals: [infoJson('t1', title: 'root@sh')]));
    expect(find.text(appL10n.rootTerminalTitle), findsOneWidget);
    expect(find.byKey(const ValueKey('root-terminal-badge')), findsOneWidget);
    expect(find.text(appL10n.botsTerminal), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('revoked: says why, and offers no new terminal', (tester) async {
    await _pumpRoot(tester, FakeTerminalBackend(supported: false));
    expect(find.byKey(const ValueKey('root-terminal-revoked')), findsOneWidget);
    expect(find.text(appL10n.rootTerminalRevokedTitle), findsOneWidget);
    expect(find.text(appL10n.botsTerminalNew), findsNothing);
    expect(find.text(appL10n.botsTerminalUnsupported), findsNothing);
  });

  testWidgets('a revoked PTY frame ends the page with no reopen controls', (tester) async {
    final backend = FakeTerminalBackend(terminals: [infoJson('t1', title: 'root@sh')]);
    await _pumpRoot(tester, backend);
    backend.attachOf('t1').state({...infoJson('t1', title: 'root@sh', state: 'exited'), 'error': 'revoked'}, writable: false);
    await settleTerminal(tester);
    expect(find.byKey(const ValueKey('root-terminal-revoked')), findsOneWidget);
    expect(find.byKey(const ValueKey('terminal-more')), findsNothing);
    expect(find.text(appL10n.botsTerminalNew), findsNothing);
  });

  test('a shell picked in the Root terminal is remembered apart from a Host\'s', () async {
    final backend = FakeTerminalBackend();
    final container = ProviderContainer(overrides: terminalOverrides(backend));
    addTearDown(container.dispose);
    final sub = container.listen(terminalWorkspaceProvider(rootTerminalOwner), (_, _) {});
    addTearDown(sub.close);
    await pumpEventQueue();
    await container.read(terminalWorkspaceProvider(rootTerminalOwner).notifier).newTerminal(shellPath: '/system/bin/sh');
    await pumpEventQueue();
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getString('terminal.root.shell'), '/system/bin/sh');
    expect(prefs.getString('terminal.shell'), isNull);
  });
}
