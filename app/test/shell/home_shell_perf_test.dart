import 'package:dsh_app/runtime/runtime_state.dart';
import 'package:dsh_app/state/sessions_state.dart';
import 'package:dsh_app/state/settings_state.dart';
import 'package:dsh_app/ui/shell/home_shell.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'golden_harness.dart';

void main() {
  testWidgets('HomeShell drawer and quick-panel swipes do not rebuild chatBuilder on frame 1', (tester) async {
    usePhoneSurface(tester);
    var chatBuilds = 0;
    VoidCallback? openDrawer;

    await tester.pumpWidget(
      goldenApp(
        home: HomeShell(
          chatBuilder: (open) {
            chatBuilds++;
            openDrawer = open;
            return const SizedBox.expand(child: Center(child: Text('chat-body')));
          },
        ),
        brightness: Brightness.light,
        overrides: [
          localRuntimeProvider.overrideWith(
            () => FakeRuntime(const LocalRuntimeState(loaded: true, status: runningStatus)),
          ),
          settingsProvider.overrideWith(() => FakeSettings(const AppSettings(loaded: true))),
          sessionsProvider.overrideWith(() => FakeSessions(sampleSessions())),
        ],
      ),
    );
    await tester.pump();
    expect(openDrawer, isNotNull);
    final initialBuilds = chatBuilds;

    // Opening the sessions drawer via callback crosses 0 -> >0 without rebuilding chatBuilder.
    openDrawer!();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 120));
    await tester.pumpAndSettle();
    expect(chatBuilds, initialBuilds);

    // Dragging the drawer closed crosses >0 -> 0 without rebuilding chatBuilder.
    await tester.drag(find.byType(HomeShell), const Offset(-260, 0));
    await tester.pumpAndSettle();
    expect(chatBuilds, initialBuilds);

    // Dragging left to pull open QuickPanel crosses 0 -> >0 without rebuilding chatBuilder.
    await tester.drag(find.byType(HomeShell), const Offset(-180, 0));
    await tester.pump();
    await tester.pumpAndSettle();
    expect(chatBuilds, initialBuilds);

    // Dragging right closes QuickPanel without rebuilding chatBuilder.
    await tester.drag(find.byType(HomeShell), const Offset(220, 0));
    await tester.pumpAndSettle();
    expect(chatBuilds, initialBuilds);
    expect(tester.takeException(), isNull);
  });

  testWidgets('HomeShell toggling AppMotion.fluid preserves chat child State identity', (tester) async {
    usePhoneSurface(tester);
    var inits = 0;
    var disposes = 0;
    final disableAnimations = ValueNotifier<bool>(false);
    addTearDown(disableAnimations.dispose);

    await tester.pumpWidget(
      ValueListenableBuilder<bool>(
        valueListenable: disableAnimations,
        builder: (context, disabled, _) => MediaQuery(
          data: MediaQueryData(size: const Size(390, 844), disableAnimations: disabled),
          child: goldenApp(
            home: HomeShell(
              chatBuilder: (_) => _StatefulChatProbe(
                onInit: () => inits++,
                onDispose: () => disposes++,
              ),
            ),
            brightness: Brightness.light,
            overrides: [
              localRuntimeProvider.overrideWith(
                () => FakeRuntime(const LocalRuntimeState(loaded: true, status: runningStatus)),
              ),
              settingsProvider.overrideWith(() => FakeSettings(const AppSettings(loaded: true))),
              sessionsProvider.overrideWith(() => FakeSessions(sampleSessions())),
            ],
          ),
        ),
      ),
    );
    await tester.pump();
    expect(inits, 1);
    expect(disposes, 0);

    // Toggle fluid motion off and back on: chat child State must never unmount.
    disableAnimations.value = true;
    await tester.pump();
    disableAnimations.value = false;
    await tester.pump();
    expect(inits, 1, reason: 'toggling motion mode must not unmount and recreate ChatScreen');
    expect(disposes, 0);
  });
}

class _StatefulChatProbe extends StatefulWidget {
  const _StatefulChatProbe({required this.onInit, required this.onDispose});
  final VoidCallback onInit;
  final VoidCallback onDispose;

  @override
  State<_StatefulChatProbe> createState() => _StatefulChatProbeState();
}

class _StatefulChatProbeState extends State<_StatefulChatProbe> {
  @override
  void initState() {
    super.initState();
    widget.onInit();
  }

  @override
  void dispose() {
    widget.onDispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => const SizedBox.expand();
}
