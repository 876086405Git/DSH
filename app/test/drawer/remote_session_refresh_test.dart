import 'dart:async';

import 'package:dsh_app/runtime/runtime_state.dart';
import 'package:dsh_app/state/connection_state.dart';
import 'package:dsh_app/state/hosts_state.dart';
import 'package:dsh_app/state/read_list_identity.dart';
import 'package:dsh_app/state/sessions_state.dart';
import 'package:dsh_app/state/settings_state.dart';
import 'package:dsh_app/state/workspaces_state.dart';
import 'package:dsh_app/ui/shell/session_search_page.dart';
import 'package:dsh_app/ui/shell/sessions_drawer.dart';
import 'package:dsh_client/dsh_client.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../plugins/support/fake_plugin_host.dart';
import '../shell/golden_harness.dart';
import '../state/read_list_refresh_test.dart'
    show SwitchConnection, SwitchWorkspaces, SwitchWorkspacePrefs, switchConnectionProvider;

Map<String, Object?> _row(String id, {String? parent, String? title}) => {
  'sessionId': id,
  'updatedAt': sampleNow.millisecondsSinceEpoch,
  'parentSessionId': ?parent,
  if (parent != null) 'origin': 'subagent',
  'projections': {
    'values': {'title': title ?? id},
  },
};

class _Host extends FakePluginCarrier implements SessionListCarrier {
  _Host({this.events = false, this.label = 'live'}) {
    handlers['session/list'] = (_) => {
      'items': [_row(label), _row('old'), _row('child', parent: 'old'), _row('nested', parent: 'child')],
    };
  }

  final bool events;
  final String label;
  final filters = <SessionArchiveFilter>[];
  Completer<void>? hold;

  @override
  Set<String> get peerCapabilities => {
    if (events) 'remote.session.events.v1',
    SessionArchiveFilter.capability,
  };

  @override
  Future<RpcResult> callSessionList(SessionArchiveFilter archivedFilter) async {
    filters.add(archivedFilter);
    await hold?.future;
    return RpcOk({
      'items': [archivedFilter == SessionArchiveFilter.active ? _row(label) : _row('old', title: 'archived title')],
    });
  }
}

Future<HostConnection> _connect(_Host host) async {
  final client = DshClient.withCarrier(host);
  addTearDown(client.close);
  await client.mux.ready();
  return fakeHost(client, kind: HostKind.relay);
}

Future<ProviderContainer> _mount(WidgetTester tester, _Host host, ValueNotifier<bool> visible) async {
  // Pumping the drawer does not deliver Android's initial foreground event.
  tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
  usePhoneSurface(tester);
  final connection = await _connect(host);
  await tester.pumpWidget(
    goldenApp(
      brightness: Brightness.light,
      home: Scaffold(
        body: ValueListenableBuilder<bool>(
          valueListenable: visible,
          builder: (_, shown, child) => Visibility(visible: shown, maintainState: true, child: child!),
          child: SessionsDrawer(onClose: () {}, onOpen: (_) {}),
        ),
      ),
      overrides: [
        activeHostProvider.overrideWithBuild((ref, _) => const HostRef.relay('fake-host')),
        switchConnectionProvider.overrideWith(() => SwitchConnection(connection)),
        activeConnectionProvider.overrideWith((ref) => ref.watch(switchConnectionProvider)),
        readListIdentityProvider.overrideWithValue(null),
        hostLinkProvider.overrideWith((ref, host) => null),
        hostNameProvider.overrideWith((ref, host) => 'Studio'),
        localRuntimeProvider.overrideWith(() => FakeRuntime(const LocalRuntimeState(loaded: true, status: runningStatus))),
        settingsProvider.overrideWith(() => FakeSettings(const AppSettings(loaded: true))),
        workspacesProvider.overrideWith(
          () => SwitchWorkspaces(const WorkspacesState(status: WorkspacesStatus.ready, archivedSessionIds: ['old'])),
        ),
        workspacePrefsProvider.overrideWith(() => SwitchWorkspacePrefs()),
        currentSessionProvider.overrideWith(() => FakeCurrentSession(null)),
      ],
    ),
  );
  await tester.pumpAndSettle();
  return ProviderScope.containerOf(tester.element(find.byType(Scaffold).first));
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  testWidgets('only a visible foreground drawer polls; a slow read cannot overlap the next tick', (tester) async {
    final host = _Host();
    final visible = ValueNotifier(false);
    final container = await _mount(tester, host, visible);
    await tester.pump(const Duration(seconds: 16));
    expect(host.filters, isEmpty);
    expect(host.argsOf('session/list'), hasLength(1));
    visible.value = true;
    await tester.pumpAndSettle();
    expect(host.filters, [SessionArchiveFilter.active]);
    final controller = container.read(sessionsProvider.notifier);
    expect(controller.allSessions.map((s) => s.sessionId), unorderedEquals(['live', 'old', 'child', 'nested']));
    expect(controller.archivedSessions.single.sessionId, 'old');

    host.hold = Completer<void>();
    await tester.pump(const Duration(seconds: 8));
    expect(host.filters, hasLength(2));
    expect(tester.widget<SessionTile>(find.byType(SessionTile)).onLongPress, isNotNull);
    await tester.pump(const Duration(seconds: 16));
    expect(host.filters, hasLength(2));
    host.hold!.completeError(const DshRemoteException('RPC_TIMEOUT', 'slow poll'));
    host.hold = null;
    await tester.pump();
    expect(tester.widget<SessionTile>(find.byType(SessionTile)).onLongPress, isNotNull);
    expect(find.text('live'), findsOneWidget);

    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    await tester.pump(const Duration(seconds: 16));
    expect(host.filters, hasLength(2));
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pump();
    expect(host.filters, hasLength(3));
    visible.value = false;
    await tester.pump();
    await tester.pump(const Duration(seconds: 16));
    expect(host.filters, hasLength(3));
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('event Host updates in place and archive browsing retains the active inventory', (tester) async {
    final host = _Host(events: true);
    final container = await _mount(tester, host, ValueNotifier(true));
    host.emit('api-session/added', _row('new'));
    await tester.pump(const Duration(seconds: 24));
    await tester.pump();
    expect(host.filters, isEmpty);
    expect(host.argsOf('session/list'), hasLength(1));
    expect(find.text('new'), findsOneWidget);
    final context = tester.element(find.byType(SessionsDrawer));
    final page = showSessionSearch(context, archivedOnly: true);
    await tester.pumpAndSettle();
    await tester.pump(const Duration(seconds: 16));
    expect(host.filters, [SessionArchiveFilter.archived]);
    expect(find.text('archived title'), findsOneWidget);
    expect(find.text('live'), findsNothing);
    final all = container.read(sessionsProvider.notifier).allSessions;
    expect(all.map((s) => s.sessionId), unorderedEquals(['live', 'new', 'old', 'child', 'nested']));
    Navigator.of(context).pop();
    await tester.pumpAndSettle();
    await page;
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('a replaced connection cannot land its old filtered reply or keep polling', (tester) async {
    final host = _Host()..hold = Completer<void>();
    final visible = ValueNotifier(false);
    final container = await _mount(tester, host, visible);
    visible.value = true;
    await tester.pumpAndSettle();
    expect(host.filters, [SessionArchiveFilter.active]);
    final next = _Host(events: true, label: 'replacement');
    container.read(switchConnectionProvider.notifier).set(await _connect(next));
    await tester.pumpAndSettle();
    host.hold!.complete();
    await tester.pump(const Duration(seconds: 16));
    expect(container.read(sessionsProvider).requireValue.single.sessionId, 'replacement');
    expect(host.filters, hasLength(1));
    expect(next.filters, isEmpty);
    await tester.pumpWidget(const SizedBox());
  });
}
