// Native `session.actions` mounted in `DrawerSessionList`'s long-press/context
// action sheet (shared by mobile/tablet `SessionsDrawer` and `DesktopSidebar`):
// grouped by plugin under its display title after built-in actions, dispatched
// with the tapped tile's `sessionId` (including non-active sessions), isolated
// per session in `nativeControlKey`, and guarded against stale host switches.

import 'dart:async';

import 'package:dsh_app/plugins/native/native_model.dart';
import 'package:dsh_app/state/composer_insert.dart';
import 'package:dsh_app/state/connection_state.dart';
import 'package:dsh_app/state/drawer_view_state.dart';
import 'package:dsh_app/state/hosts_state.dart';
import 'package:dsh_app/state/sessions_state.dart';
import 'package:dsh_app/state/workspaces_state.dart';
import 'package:dsh_app/ui/common/app_sheet.dart';
import 'package:dsh_app/ui/plugins/native/native_taps.dart';
import 'package:dsh_app/ui/shell/sessions_drawer.dart';
import 'package:dsh_app/ui/theme/app_icons.dart';
import 'package:dsh_client/dsh_client.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../chat/support/harness.dart';
import '../../workspace/support.dart';
import 'support.dart';

Map<String, Object?> _sessionPlugin(
  String pkg, {
  required String title,
  required List<Map<String, Object?>> actions,
}) {
  final row = plugin(pkg, title: title);
  row['contributes'] = <String, Object?>{
    ...(row['contributes']! as Map<String, Object?>),
    'session.actions': [
      for (final a in actions) {'ready': true, ...a},
    ],
  };
  return row;
}

Future<({ProviderContainer container, int Function() closedCount})> _pumpDrawer(
  WidgetTester tester,
  FakeBridge bridge, {
  String activeSession = 's1',
}) async {
  usePhoneView(tester);
  final host = FakeWorkspaceHost()
    ..seedSession('s1', '当前对话', DateTime(2026, 10, 24, 9, 0))
    ..seedSession('s2', '后台对话', DateTime(2026, 10, 24, 8, 0));
  final ui = ChatHarness(session: activeSession);
  final connection = workspaceHost(host);
  addTearDown(connection.client.close);
  var closed = 0;

  await tester.pumpWidget(
    testApp(
      Scaffold(
        body: SizedBox(
          width: 320,
          height: 700,
          child: DrawerSessionList(onClose: () => closed++, now: DateTime(2026, 10, 24, 10, 0)),
        ),
      ),
      overrides: [
        for (final o in ui.overrides)
          if (o.origin != activeConnectionProvider && o.origin != sessionsProvider && o.origin != activeHostProvider) o,
        ...nativeOverrides(bridge),
        activeConnectionProvider.overrideWithValue(AsyncData(connection)),
        workspacePrefsProvider.overrideWith(() => FixedWorkspacePrefs(const WorkspacePrefs(loaded: true))),
      ],
    ),
  );
  final container = ProviderScope.containerOf(tester.element(find.byType(DrawerSessionList)));
  for (var i = 0; i < 50 && container.read(drawerScopeProvider)?.readOnly != false; i++) {
    await tester.pump(const Duration(milliseconds: 50));
  }
  expect(container.read(drawerScopeProvider)?.readOnly, isFalse);
  // Let SessionsController's initial 400 ms refresh debounce settle before long-pressing.
  await pumpFrames(tester);
  await tester.pumpAndSettle();
  return (container: container, closedCount: () => closed);
}

void main() {
  setUpAll(loadTestFonts);
  setUp(() => SharedPreferences.setMockInitialValues({}));

  testWidgets('shows no extra SheetGroup when nativeSessionActionsProvider is empty', (tester) async {
    final bridge = FakeBridge(contributions([plugin('empty-plugin', title: '空插件')]));
    await _pumpDrawer(tester, bridge);

    await tester.longPress(find.widgetWithText(SessionTile, '当前对话'));
    await tester.pumpAndSettle();

    final groups = tester.widgetList<SheetGroup>(find.byType(SheetGroup)).toList();
    expect(groups.map((g) => g.title), [null]);
    expect(find.text('空插件'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('renders session.actions grouped by plugin under plugin title after built-in group', (tester) async {
    final bridge = FakeBridge(
      contributions([
        _sessionPlugin(
          'toolbox',
          title: '工具箱',
          actions: [
            {'id': 'export', 'label': '导出对话', 'icon': 'share'},
            {'id': 'tag', 'label': '打标签'},
          ],
        ),
        _sessionPlugin(
          'notes',
          title: '笔记助手',
          actions: [
            {'id': 'summary', 'label': '生成纪要'},
          ],
        ),
      ]),
    );
    await _pumpDrawer(tester, bridge);

    await tester.longPress(find.widgetWithText(SessionTile, '当前对话'));
    await tester.pumpAndSettle();

    final groups = tester.widgetList<SheetGroup>(find.byType(SheetGroup)).toList();
    expect(groups.map((g) => g.title), [null, '工具箱', '笔记助手']);
    expect(find.byKey(const ValueKey('drawer-session-action|toolbox|export')), findsOneWidget);
    expect(find.byKey(const ValueKey('drawer-session-action|toolbox|tag')), findsOneWidget);
    expect(find.byKey(const ValueKey('drawer-session-action|notes|summary')), findsOneWidget);
    // Built-in group appears above plugin groups.
    expect(tester.getTopLeft(find.text('导出对话')).dy, greaterThan(tester.getTopLeft(find.text('重命名')).dy));
    expect(tester.getTopLeft(find.text('生成纪要')).dy, greaterThan(tester.getTopLeft(find.text('打标签')).dy));
    // An action with no icon falls back to the generic plugin icon.
    final tagTile = tester.widget<ListTile>(find.byKey(const ValueKey('drawer-session-action|toolbox|tag')));
    expect((tagTile.leading as Icon?)?.icon, AppIcons.plugin);
    expect(tester.takeException(), isNull);
  });

  testWidgets('dispatches runNativeAction with the tapped NON-active sessionId and reveals chat on insert', (
    tester,
  ) async {
    final bridge = FakeBridge(
      contributions([
        _sessionPlugin(
          'toolbox',
          title: '工具箱',
          actions: [
            {'id': 'export', 'label': '导出对话'},
          ],
        ),
      ]),
    )
      ..answer = (inv) => DshGoInvokeResult.fromJson({
        'effects': [
          {'type': 'insert', 'text': '来自 ${inv.scope.sessionId}'},
        ],
      });
    final harness = await _pumpDrawer(tester, bridge, activeSession: 's1');

    await tester.longPress(find.widgetWithText(SessionTile, '后台对话'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('drawer-session-action|toolbox|export')));
    await tester.pumpAndSettle();

    expect(bridge.invocations, hasLength(1));
    final call = bridge.invocations.single;
    expect((call.pkg, call.id, call.surface), ('toolbox', 'export', 'session.actions'));
    expect(call.scope, const DshGoScope(sessionId: 's2'));
    expect(harness.container.read(composerInsertProvider), const ComposerInsert(token: '来自 s2', sessionId: 's2'));
    expect(harness.closedCount(), 1);
    expect(tester.takeException(), isNull);
  });

  testWidgets('isolates busy state per session so the same session.actions item can run on another tile', (
    tester,
  ) async {
    final first = Completer<DshGoInvokeResult>();
    final second = Completer<DshGoInvokeResult>();
    final bridge = FakeBridge(
      contributions([
        _sessionPlugin(
          'toolbox',
          title: '工具箱',
          actions: [
            {'id': 'export', 'label': '导出对话'},
          ],
        ),
      ]),
    )
      ..answer = (inv) => inv.scope.sessionId == 's1' ? first.future : second.future;
    final harness = await _pumpDrawer(tester, bridge, activeSession: 's1');

    // Start in-flight invocation on s1.
    await tester.longPress(find.widgetWithText(SessionTile, '当前对话'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('drawer-session-action|toolbox|export')));
    await tester.pumpAndSettle();
    expect(bridge.invocations.map((i) => i.scope.sessionId), ['s1']);
    final keyS1 = nativeControlKey('toolbox', NativeSurface.sessionActions, 'export', sessionId: 's1');
    final keyS2 = nativeControlKey('toolbox', NativeSurface.sessionActions, 'export', sessionId: 's2');
    expect(keyS1, isNot(keyS2));
    expect(harness.container.read(nativeWorkProvider.notifier).busy(keyS1), isTrue);
    expect(harness.container.read(nativeWorkProvider.notifier).busy(keyS2), isFalse);

    // Re-open s1's sheet: tile is disabled while busy (spinner animates, so pump fixed frames).
    await tester.longPress(find.widgetWithText(SessionTile, '当前对话'));
    await pumpFrames(tester);
    final busyTile = tester.widget<ListTile>(find.byKey(const ValueKey('drawer-session-action|toolbox|export')));
    expect(busyTile.enabled, isFalse);
    Navigator.of(tester.element(find.byKey(const ValueKey('drawer-session-action|toolbox|export')))).pop();
    await pumpFrames(tester);

    // Open s2's sheet: same action is enabled and invokes with scope.sessionId == 's2'.
    await tester.longPress(find.widgetWithText(SessionTile, '后台对话'));
    await tester.pumpAndSettle();
    final s2Tile = tester.widget<ListTile>(find.byKey(const ValueKey('drawer-session-action|toolbox|export')));
    expect(s2Tile.enabled, isTrue);
    await tester.tap(find.byKey(const ValueKey('drawer-session-action|toolbox|export')));
    await tester.pumpAndSettle();
    expect(bridge.invocations.map((i) => i.scope.sessionId), ['s1', 's2']);
    expect(harness.container.read(nativeWorkProvider.notifier).busy(keyS2), isTrue);

    first.complete(const DshGoInvokeResult());
    second.complete(const DshGoInvokeResult());
    await tester.pumpAndSettle();
    expect(harness.container.read(nativeWorkProvider.notifier).busy(keyS1), isFalse);
    expect(harness.container.read(nativeWorkProvider.notifier).busy(keyS2), isFalse);
    expect(tester.takeException(), isNull);
  });

  testWidgets('blocks session.actions dispatch if host switches while the action sheet is open', (tester) async {
    final bridge = FakeBridge(
      contributions([
        _sessionPlugin(
          'toolbox',
          title: '工具箱',
          actions: [
            {'id': 'export', 'label': '导出对话'},
          ],
        ),
      ]),
    );
    final harness = await _pumpDrawer(tester, bridge, activeSession: 's1');

    await tester.longPress(find.widgetWithText(SessionTile, '后台对话'));
    await tester.pumpAndSettle();

    // Switch host while sheet is open: stale deletionOwner must prevent dispatch.
    harness.container.read(activeHostProvider.notifier).select(const HostRef.ssh('other'));
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const ValueKey('drawer-session-action|toolbox|export')));
    await tester.pumpAndSettle();
    expect(bridge.invocations, isEmpty);
    expect(tester.takeException(), isNull);
  });

  testWidgets('keeps context and ref mounted for async invoke effects even after mobile drawer hides', (tester) async {
    usePhoneView(tester);
    final answer = Completer<DshGoInvokeResult>();
    final bridge = FakeBridge(
      contributions([
        _sessionPlugin(
          'toolbox',
          title: '工具箱',
          actions: [
            {'id': 'export', 'label': '导出对话'},
          ],
        ),
      ]),
    )..answer = (_) => answer.future;
    final host = FakeWorkspaceHost()
      ..seedSession('s1', '当前对话', DateTime(2026, 10, 24, 9, 0))
      ..seedSession('s2', '后台对话', DateTime(2026, 10, 24, 8, 0));
    final ui = ChatHarness(session: 's1');
    final connection = workspaceHost(host);
    addTearDown(connection.client.close);
    final open = ValueNotifier<bool>(true);
    addTearDown(open.dispose);

    await tester.pumpWidget(
      testApp(
        Scaffold(
          body: ValueListenableBuilder<bool>(
            valueListenable: open,
            builder: (_, visible, child) => Visibility(visible: visible, maintainState: true, child: child!),
            child: SizedBox(
              width: 320,
              height: 700,
              child: DrawerSessionList(onClose: () => open.value = false, now: DateTime(2026, 10, 24, 10, 0)),
            ),
          ),
        ),
        overrides: [
          for (final o in ui.overrides)
            if (o.origin != activeConnectionProvider && o.origin != sessionsProvider && o.origin != activeHostProvider)
              o,
          ...nativeOverrides(bridge),
          activeConnectionProvider.overrideWithValue(AsyncData(connection)),
          workspacePrefsProvider.overrideWith(() => FixedWorkspacePrefs(const WorkspacePrefs(loaded: true))),
        ],
      ),
    );
    final container = ProviderScope.containerOf(
      tester.element(find.byType(DrawerSessionList, skipOffstage: false)),
    );
    for (var i = 0; i < 50 && container.read(drawerScopeProvider)?.readOnly != false; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
    await pumpFrames(tester);
    await tester.pumpAndSettle();

    await tester.longPress(find.widgetWithText(SessionTile, '后台对话'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('drawer-session-action|toolbox|export')));
    await tester.pumpAndSettle();
    expect(bridge.invocations.single.scope, const DshGoScope(sessionId: 's2'));

    // Simulate mobile drawer closing (Visibility maintainState: true) while invoke is still in flight.
    open.value = false;
    await tester.pumpAndSettle();

    answer.complete(
      DshGoInvokeResult.fromJson({
        'effects': [
          {'type': 'insert', 'text': '关闭抽屉后到达'},
        ],
      }),
    );
    await tester.pumpAndSettle();
    expect(
      container.read(composerInsertProvider),
      const ComposerInsert(token: '关闭抽屉后到达', sessionId: 's2'),
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('static drawer action stops remaining effects if active host changes mid-sequence', (tester) async {
    usePhoneView(tester);
    final bridge = FakeBridge(
      contributions([
        _sessionPlugin(
          'toolbox',
          title: '工具箱',
          actions: [
            {
              'id': 'switch-then-insert',
              'label': '打开并插入',
              'effect': [
                {'type': 'open', 'page': 'settings'},
                {'type': 'insert', 'text': '不应跨主机写入'},
              ],
            },
          ],
        ),
      ]),
    );
    final host = FakeWorkspaceHost()..seedSession('s2', '远端对话', DateTime(2026, 10, 24, 8, 0));
    final ui = ChatHarness(session: 's1');
    final connection = workspaceHost(host);
    addTearDown(connection.client.close);

    await tester.pumpWidget(
      testApp(
        Scaffold(
          body: SizedBox(
            width: 320,
            height: 700,
            child: DrawerSessionList(onClose: () {}, now: DateTime(2026, 10, 24, 10, 0)),
          ),
        ),
        overrides: [
          for (final o in ui.overrides)
            if (o.origin != activeConnectionProvider && o.origin != sessionsProvider && o.origin != activeHostProvider)
              o,
          ...nativeOverrides(bridge),
          activeConnectionProvider.overrideWithValue(AsyncData(connection)),
          workspacePrefsProvider.overrideWith(() => FixedWorkspacePrefs(const WorkspacePrefs(loaded: true))),
        ],
      ),
    );
    final container = ProviderScope.containerOf(tester.element(find.byType(DrawerSessionList)));
    for (var i = 0; i < 50 && container.read(drawerScopeProvider)?.readOnly != false; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
    await pumpFrames(tester);
    await tester.pumpAndSettle();

    await tester.longPress(find.widgetWithText(SessionTile, '远端对话'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('drawer-session-action|toolbox|switch-then-insert')));
    await tester.pumpAndSettle();

    // While the opened page (settings) is on top, switch active host before popping back.
    final nav = Navigator.of(tester.element(find.byType(DrawerSessionList, skipOffstage: false)));
    expect(nav.canPop(), isTrue);
    container.read(activeHostProvider.notifier).select(const HostRef.ssh('other-host'));
    nav.pop();
    await tester.pumpAndSettle();

    expect(container.read(composerInsertProvider), isNull);
    expect(tester.takeException(), isNull);
  });
}
