import 'dart:async';

import 'package:dsh_app/desktop/platform.dart' show debugDesktop;
import 'package:dsh_app/l10n/l10n.dart';
import 'package:dsh_app/plugins/native/native_model.dart';
import 'package:dsh_app/plugins/native/native_state.dart';
import 'package:dsh_app/plugins/native/native_surface.dart' show nativeSessionBadgeProvider;
import 'package:dsh_app/root/root_terminal_backend.dart' show rootTerminalOwner;
import 'package:dsh_app/runtime/runtime_state.dart';
import 'package:dsh_app/state/drawer_view_state.dart';
import 'package:dsh_app/state/hosts_state.dart';
import 'package:dsh_app/state/session_attention_state.dart';
import 'package:dsh_app/state/sessions_state.dart';
import 'package:dsh_app/state/settings_state.dart';
import 'package:dsh_app/state/workspaces_state.dart';
import 'package:dsh_app/ui/plugins/native/native_panel.dart';
import 'package:dsh_app/ui/plugins/native/native_settings_items.dart';
import 'package:dsh_app/ui/plugins/native/native_terminal_toolbar.dart';
import 'package:dsh_app/ui/settings/settings_screen.dart';
import 'package:dsh_app/ui/settings/settings_widgets.dart';
import 'package:dsh_app/ui/shell/drawer/drawer_list.dart';
import 'package:dsh_app/ui/shell/quick_panel.dart';
import 'package:dsh_app/ui/shell/sessions_drawer.dart';
import 'package:dsh_app/ui/terminal/terminal_page.dart';
import 'package:dsh_client/dsh_client.dart' hide SettingsSection;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../drawer/support.dart' show FixedPending, storedView;
import '../../phone/support.dart' show FixedHosts;
import '../../shell/golden_harness.dart'
    show FakeCurrentSession, FakeRuntime, FakeSessions, FakeSettings, goldenApp, runningStatus, sampleNow, sampleSessions;
import '../../terminal/support.dart' show FakeTerminalBackend, infoJson, settleTerminal, terminalOverrides;
import 'support.dart';

DshGoContributions _v15Contributions(List<Map<String, Object?>> plugins, {String rev = 'r-v15'}) =>
    DshGoContributions.fromJson({'v': 1, 'bridge': '0.5.0', 'rev': rev, 'limits': {}, 'plugins': plugins})!;

Map<String, Object?> _v15Plugin(
  String pkg, {
  String? title,
  Map<String, Object?> contributes = const {},
  List<String> capabilities = const [],
}) => {
  'pkg': pkg,
  'version': '1.5.0',
  'title': title ?? pkg,
  'state': 'ok',
  'native': true,
  'capabilities': capabilities,
  'contributes': contributes,
  'issues': const [],
};

class _ReadyWorkspaces extends WorkspacesController {
  @override
  WorkspacesState build() => const WorkspacesState(status: WorkspacesStatus.ready);
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    debugDesktop = false;
  });

  tearDown(() {
    debugDesktop = null;
  });

  group('settings.items', () {
    testWidgets('renders all 4 kinds with source badge, never danger, and merges phone into plugins on desktop', (
      tester,
    ) async {
      final bridge = FakeBridge(
        _v15Contributions([
          _v15Plugin(
            'alpha-settings',
            title: '阿尔法工具',
            contributes: {
              'panels': [
                {
                  'id': 'cfg',
                  'title': '阿尔法配置',
                  'placement': ['plugin'],
                  'ready': true,
                  'live': false,
                },
              ],
              'settings.items': [
                {
                  'id': 'auto-sync',
                  'group': 'ai',
                  'kind': 'toggle',
                  'label': '自动同步',
                  'defaultValue': false,
                  'live': true,
                  'ready': true,
                },
                {
                  'id': 'tone-mode',
                  'group': 'appearance',
                  'kind': 'select',
                  'label': '配色策略',
                  'defaultValue': 'calm',
                  'live': true,
                  'options': [
                    {'value': 'calm', 'label': '柔和'},
                    {'value': 'vivid', 'label': '鲜明'},
                  ],
                  'ready': true,
                },
                {
                  'id': 'mobile-only',
                  'group': 'phone',
                  'kind': 'action',
                  'label': '手机校准',
                  'ready': true,
                },
                {
                  'id': 'open-cfg',
                  'group': 'host',
                  'kind': 'panel',
                  'label': '打开高级面板',
                  'panel': 'cfg',
                  'ready': true,
                },
              ],
            },
          ),
        ]),
      );
      bridge.views['alpha-settings/cfg'] = const DshGoView(
        pkg: 'alpha-settings',
        id: 'cfg',
        title: '阿尔法配置',
        view: {'v': 1, 'body': {'type': 'text', 'text': '配置内容'}},
      );

      tester.view.devicePixelRatio = 2;
      tester.view.physicalSize = const Size(420 * 2, 2600 * 2);
      addTearDown(tester.view.reset);

      await tester.pumpWidget(
        goldenApp(
          home: const SettingsScreen(),
          brightness: Brightness.light,
          overrides: [
            ...nativeOverrides(bridge),
            hostsProvider.overrideWith(FixedHosts.new),
            localRuntimeProvider.overrideWith(
              () => FakeRuntime(const LocalRuntimeState(loaded: true, status: runningStatus)),
            ),
            settingsProvider.overrideWith(() => FakeSettings(const AppSettings(loaded: true))),
          ],
        ),
      );
      await tester.pumpAndSettle();

      // All 4 items render with mandatory plugin source badge and never danger.
      for (final id in ['auto-sync', 'tone-mode', 'mobile-only', 'open-cfg']) {
        final itemFinder = find.byKey(ValueKey('native-settings-item|alpha-settings|$id'));
        expect(itemFinder, findsOneWidget, reason: id);
        final tile = tester.widget<SettingsTile>(
          find.descendant(of: itemFinder, matching: find.byType(SettingsTile)),
        );
        expect(tile.danger, isFalse);
        expect(find.byKey(ValueKey('native-settings-source|alpha-settings|$id')), findsOneWidget);
      }
      expect(find.text(appL10n.plugslotsPluginSource('阿尔法工具')), findsNWidgets(4));

      // Single host-level subscription shared across all settings items of this plugin.
      final settingsSubs = bridge.sockets.expand((s) => s.sent).where((m) => m['t'] == 'sub' && m['id'] == 'settings.items');
      expect(settingsSubs.length, 1);

      // Help section has no plugin settings tiles.
      final helpSection = find.widgetWithText(SettingsSection, appL10n.hubGroupHelp);
      expect(find.descendant(of: helpSection, matching: find.byType(NativeSettingsItemTile)), findsNothing);

      // Select opens option sheet and sends value without action.
      await tester.tap(find.byKey(const ValueKey('native-settings-item|alpha-settings|tone-mode')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('native-settings-option|alpha-settings|tone-mode|vivid')));
      await tester.pumpAndSettle();
      expect(bridge.invocations.last.surface, 'settings.items');
      expect(bridge.invocations.last.id, 'tone-mode');
      expect(bridge.invocations.last.action, isNull);
      expect(bridge.invocations.last.value, 'vivid');
      expect(find.text('鲜明'), findsOneWidget);

      // Panel opens NativePanelPage.
      await tester.tap(find.byKey(const ValueKey('native-settings-item|alpha-settings|open-cfg')));
      await tester.pumpAndSettle();
      expect(find.byType(NativePanelPage), findsOneWidget);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();

      // Desktop merges `phone` group items into Capabilities/plugins rather than dropping them.
      debugDesktop = true;
      await tester.pumpWidget(
        goldenApp(
          home: const SettingsScreen(),
          brightness: Brightness.light,
          overrides: [
            ...nativeOverrides(bridge),
            hostsProvider.overrideWith(FixedHosts.new),
            localRuntimeProvider.overrideWith(
              () => FakeRuntime(const LocalRuntimeState(loaded: true, status: runningStatus)),
            ),
            settingsProvider.overrideWith(() => FakeSettings(const AppSettings(loaded: true))),
          ],
        ),
      );
      await tester.pumpAndSettle();
      final capSection = find.widgetWithText(SettingsSection, appL10n.hubGroupCapabilities);
      expect(
        find.descendant(
          of: capSection,
          matching: find.byKey(const ValueKey('native-settings-item|alpha-settings|mobile-only')),
        ),
        findsOneWidget,
      );
    });

    testWidgets('optimistic toggle updates immediately and rolls back on invoke failure', (tester) async {
      final completer = Completer<DshGoInvokeResult>();
      final bridge = FakeBridge(
        _v15Contributions([
          _v15Plugin(
            'beta-toggle',
            title: '贝塔开关',
            contributes: {
              'settings.items': [
                {
                  'id': 'opt',
                  'group': 'general',
                  'kind': 'toggle',
                  'label': '极速模式',
                  'defaultValue': false,
                  'live': true,
                  'ready': true,
                },
              ],
            },
          ),
        ]),
      )..answer = (_) => completer.future;

      await tester.pumpWidget(
        goldenApp(
          brightness: Brightness.light,
          overrides: nativeOverrides(bridge),
          home: Scaffold(
            body: Consumer(
              builder: (context, ref, _) => SettingsSection(
                children: nativeSettingsItems(context, ref, groups: const ['general'], tint: SettingsHues.general),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      Switch readSwitch() => tester.widget<Switch>(find.byType(Switch));
      expect(readSwitch().value, isFalse);

      // Tap flips switch immediately (optimistic) before bridge responds.
      await tester.tap(find.byKey(const ValueKey('native-settings-item|beta-toggle|opt')));
      await tester.pump();
      expect(readSwitch().value, isTrue);

      // Bridge fails -> switch rolls back cleanly to false.
      completer.completeError(const DshRemoteException('dsh-go/plugin-error', 'failed'));
      await tester.pumpAndSettle();
      expect(readSwitch().value, isFalse);

      // Live stream push (`{opt: {checked: true, subtitle: '已同步'}}`) reflects immediately.
      final sub = bridge.socket.subOf('settings.items')!;
      bridge.socket.push({
        't': 'data',
        'sub': sub['sub'],
        'rev': 'r2',
        'data': {
          'opt': {'checked': true, 'subtitle': '已同步'},
        },
      });
      await tester.pumpAndSettle();
      expect(readSwitch().value, isTrue);
      expect(find.text('已同步'), findsOneWidget);
    });

    testWidgets('folds >5 plugin settings in one group into More plugin settings page', (tester) async {
      final bridge = FakeBridge(
        _v15Contributions([
          _v15Plugin(
            'p1',
            title: '插件一',
            contributes: {
              'settings.items': [
                for (var i = 1; i <= 4; i++)
                  {'id': 'a$i', 'group': 'general', 'kind': 'action', 'label': '项A$i', 'ready': true},
              ],
            },
          ),
          _v15Plugin(
            'p2',
            title: '插件二',
            contributes: {
              'settings.items': [
                for (var i = 1; i <= 3; i++)
                  {'id': 'b$i', 'group': 'general', 'kind': 'action', 'label': '项B$i', 'ready': true},
              ],
            },
          ),
        ]),
      );

      await tester.pumpWidget(
        goldenApp(
          brightness: Brightness.light,
          overrides: nativeOverrides(bridge),
          home: Scaffold(
            body: SingleChildScrollView(
              child: Consumer(
                builder: (context, ref, _) => SettingsSection(
                  children: nativeSettingsItems(context, ref, groups: const ['general'], tint: SettingsHues.general),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // First 5 shown inline; 2 folded under plugslotsMoreSettings.
      expect(find.byType(NativeSettingsItemTile), findsNWidgets(5));
      expect(find.byKey(const ValueKey('native-settings-more|general')), findsOneWidget);
      expect(find.text(appL10n.plugslotsMoreSettings), findsOneWidget);
      expect(find.text('项B2'), findsNothing);

      // Tapping 「更多插件设置」 opens subpage with remaining 2 rows.
      await tester.tap(find.byKey(const ValueKey('native-settings-more|general')));
      await tester.pumpAndSettle();
      expect(find.byType(NativeMoreSettingsPage), findsOneWidget);
      expect(find.text('项B2'), findsOneWidget);
      expect(find.text('项B3'), findsOneWidget);
    });

    testWidgets('non-live settings items (live: false) never open a settings.items WS subscription', (tester) async {
      final bridge = FakeBridge(
        _v15Contributions([
          _v15Plugin(
            'static-toggle',
            title: '静态开关',
            contributes: {
              'settings.items': [
                {
                  'id': 'flag',
                  'group': 'general',
                  'kind': 'toggle',
                  'label': '静态模式',
                  'defaultValue': true,
                  'live': false,
                  'ready': true,
                },
              ],
            },
          ),
        ]),
      );

      await tester.pumpWidget(
        goldenApp(
          brightness: Brightness.light,
          overrides: nativeOverrides(bridge),
          home: Scaffold(
            body: Consumer(
              builder: (context, ref, _) => SettingsSection(
                children: nativeSettingsItems(context, ref, groups: const ['general'], tint: SettingsHues.general),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(tester.widget<Switch>(find.byType(Switch)).value, isTrue);
      final settingsSubs = bridge.sockets.expand((s) => s.sent).where((m) => m['t'] == 'sub' && m['id'] == 'settings.items');
      expect(settingsSubs, isEmpty);
    });
  });

  group('quickPanel.entries & drawer.shortcuts', () {
    testWidgets('quickPanel.entries renders plugin section and invokes action on tap', (tester) async {
      final bridge = FakeBridge(
        _v15Contributions([
          _v15Plugin(
            'qp-plug',
            title: '快板',
            contributes: {
              'quickPanel.entries': [
                {'id': 'daily', 'label': '每日简报', 'subtitle': '一键汇总今日动态', 'icon': 'bolt', 'ready': true},
              ],
            },
          ),
        ]),
      );

      await tester.pumpWidget(
        goldenApp(
          brightness: Brightness.light,
          overrides: nativeOverrides(bridge),
          home: Scaffold(
            body: Align(
              alignment: Alignment.centerRight,
              child: SizedBox(
                width: QuickPanel.width,
                height: 600,
                child: QuickPanel(motion: const AlwaysStoppedAnimation(1), onOpen: (_) {}),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text(appL10n.plugslotsQuickPanelSection), findsOneWidget);
      expect(find.byKey(const ValueKey('quick-panel-plugin|qp-plug|daily')), findsOneWidget);
      expect(find.text('每日简报'), findsOneWidget);
      expect(find.text('一键汇总今日动态'), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('quick-panel-plugin|qp-plug|daily')));
      await tester.pumpAndSettle();
      expect(bridge.invocations.single.surface, 'quickPanel.entries');
      expect(bridge.invocations.single.id, 'daily');
    });

    testWidgets('drawer.shortcuts enforces 3-item cap and sorts pinned plugins first', (tester) async {
      final bridge = FakeBridge(
        _v15Contributions([
          for (final (pkg, label) in [('d1', '入口一'), ('d2', '入口二'), ('d3', '入口三'), ('d4', '入口四')])
            _v15Plugin(
              pkg,
              contributes: {
                'drawer.shortcuts': [
                  {'id': 'go', 'label': label, 'icon': 'bolt', 'ready': true},
                ],
              },
            ),
        ]),
      );

      await tester.pumpWidget(
        goldenApp(
          brightness: Brightness.light,
          overrides: [
            ...nativeOverrides(bridge),
            localRuntimeProvider.overrideWith(
              () => FakeRuntime(const LocalRuntimeState(loaded: true, status: runningStatus)),
            ),
            sessionsProvider.overrideWith(() => FakeSessions(sampleSessions())),
            currentSessionProvider.overrideWith(() => FakeCurrentSession('s2')),
            pendingInteractionsProvider.overrideWith(() => FixedPending(const {})),
            unreadSessionIdsProvider.overrideWithValue(const {}),
          ],
          home: Scaffold(
            body: SizedBox(
              width: 320,
              height: 760,
              child: SessionsDrawer(onClose: () {}, onOpen: (_) {}),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Capped at NativeLimits.drawerShortcutsTotal (3): d4 excluded initially.
      expect(find.text('入口一'), findsOneWidget);
      expect(find.text('入口二'), findsOneWidget);
      expect(find.text('入口三'), findsOneWidget);
      expect(find.text('入口四'), findsNothing);

      // Pinning d4 brings it to the top and pushes d3 out of the 3-slot cap.
      final container = ProviderScope.containerOf(tester.element(find.byType(SessionsDrawer)));
      final pinnedOk = await container
          .read(nativeSurfacePinsProvider.notifier)
          .setPinned(HostRef.local, 'd4', NativeSurface.drawerShortcuts, true);
      expect(pinnedOk, isTrue);
      await tester.pumpAndSettle();

      expect(find.text('入口四'), findsOneWidget);
      expect(find.byKey(const ValueKey('drawer-shortcut-pin|d4|go')), findsOneWidget);
      expect(find.text('入口三'), findsNothing);
      expect(
        tester.getTopLeft(find.byKey(const ValueKey('drawer-shortcut|d4|go'))).dy,
        lessThan(tester.getTopLeft(find.byKey(const ValueKey('drawer-shortcut|d1|go'))).dy),
      );
    });
  });

  group('drawer.sessionBadge', () {
    testWidgets('renders per-session badge from one host feed without rebuilding unaffected tiles', (tester) async {
      final bridge = FakeBridge(
        _v15Contributions([
          _v15Plugin(
            'badge-plug',
            contributes: {
              'drawer.sessionBadge': [
                {'id': 'status', 'ready': true},
              ],
            },
          ),
        ]),
      );
      final sessions = sampleSessions().take(3).toList();
      SharedPreferences.setMockInitialValues(storedView(const DrawerView(loaded: true)));

      await tester.pumpWidget(
        goldenApp(
          brightness: Brightness.light,
          overrides: [
            ...nativeOverrides(bridge),
            drawerScopeProvider.overrideWithValue(DrawerScope(sessions: sessions, bots: const [], scoped: false)),
            workspacesProvider.overrideWith(_ReadyWorkspaces.new),
            currentSessionProvider.overrideWith(() => FakeCurrentSession(null)),
            pendingInteractionsProvider.overrideWith(() => FixedPending(const {})),
            unreadSessionIdsProvider.overrideWithValue(const {}),
          ],
          home: Scaffold(
            body: SizedBox(
              width: 320,
              height: 480,
              child: Consumer(
                builder: (context, ref, _) {
                  if (!ref.watch(drawerViewProvider).loaded) return const SizedBox.shrink();
                  return DrawerConversationList(now: sampleNow, onOpen: (_) {}, onLongPress: (_) {});
                },
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Single host-level subscription even with 3 visible rows.
      final badgeSubs = bridge.sockets.expand((s) => s.sent).where((m) => m['t'] == 'sub' && m['id'] == 'status');
      expect(badgeSubs.length, 1);

      final s0 = sessions[0].sessionId;
      final s1 = sessions[1].sessionId;
      final tile0Before = tester.widget<SessionTile>(
        find.descendant(of: find.byKey(ValueKey('session-$s0')), matching: find.byType(SessionTile)),
      );
      final tile1Before = tester.widget<SessionTile>(
        find.descendant(of: find.byKey(ValueKey('session-$s1')), matching: find.byType(SessionTile)),
      );

      final subId = badgeSubs.single['sub'];
      bridge.socket.push({
        't': 'data',
        'sub': subId,
        'rev': 'b1',
        'data': {
          s0: {'text': '3 PRs', 'tone': 'ok', 'icon': 'check'},
        },
      });
      await tester.pumpAndSettle();

      expect(find.byKey(ValueKey('session-badge-$s0')), findsOneWidget);
      expect(find.text('3 PRs'), findsOneWidget);
      expect(find.byKey(ValueKey('session-badge-$s1')), findsNothing);

      // Neither SessionTile widget instance was rebuilt by the badge update.
      expect(
        tester.widget<SessionTile>(
          find.descendant(of: find.byKey(ValueKey('session-$s0')), matching: find.byType(SessionTile)),
        ),
        same(tile0Before),
      );
      expect(
        tester.widget<SessionTile>(
          find.descendant(of: find.byKey(ValueKey('session-$s1')), matching: find.byType(SessionTile)),
        ),
        same(tile1Before),
      );

      // P2-4: full-snapshot push with a brand-new Map object changing only s1
      // must NOT recompute nativeSessionBadgeProvider(s0).
      final container = ProviderScope.containerOf(tester.element(find.byType(DrawerConversationList)));
      var s0Notifications = 0;
      final s0Sub = container.listen(nativeSessionBadgeProvider(s0), (_, _) => s0Notifications++);
      addTearDown(s0Sub.close);
      bridge.socket.push({
        't': 'data',
        'sub': subId,
        'rev': 'b2',
        'data': {
          s0: {'text': '3 PRs', 'tone': 'ok', 'icon': 'check'},
          s1: {'text': 'NEW', 'tone': 'warn'},
        },
      });
      await tester.pumpAndSettle();
      expect(s0Notifications, 0);
      expect(find.byKey(ValueKey('session-badge-$s1')), findsOneWidget);
    });
  });

  group('terminal.toolbar', () {
    test('sanitizeTerminalPluginCommand strips single trailing newline and rejects control/multiline injection', () {
      expect(sanitizeTerminalPluginCommand('git status'), 'git status');
      expect(sanitizeTerminalPluginCommand('git status\n'), 'git status');
      expect(sanitizeTerminalPluginCommand('  ls -la\r\n'), 'ls -la');
      expect(sanitizeTerminalPluginCommand(''), isNull);
      expect(sanitizeTerminalPluginCommand('   \n'), isNull);
      expect(sanitizeTerminalPluginCommand('ls\nrm -rf /'), isNull);
      expect(sanitizeTerminalPluginCommand('echo hi\x1b[31m'), isNull);
      expect(sanitizeTerminalPluginCommand('echo\x03exit'), isNull);
      expect(sanitizeTerminalPluginCommand('echo\x00bad'), isNull);
      expect(sanitizeTerminalPluginCommand('echo\tindented'), isNull);
      expect(sanitizeTerminalPluginCommand('echo \u009b31mred'), isNull);
      expect(sanitizeTerminalPluginCommand('echo \u0080c1'), isNull);
      expect(sanitizeTerminalPluginCommand('echo \u009fc1'), isNull);
      expect(sanitizeTerminalPluginCommand('echo a\u2028b'), isNull);
      expect(sanitizeTerminalPluginCommand('echo a\u2029b'), isNull);
      expect(sanitizeTerminalPluginCommand('a' * 513), isNull);
    });

    testWidgets('passes scope.cwd, requires confirmation before writing to PTY, and rejects injection', (tester) async {
      final bridge = FakeBridge(
        _v15Contributions([
          _v15Plugin(
            'term-plug',
            title: '终端助手',
            contributes: {
              'terminal.toolbar': [
                {'id': 'git-st', 'label': '状态', 'icon': 'terminal', 'ready': true},
                {
                  'id': 'evil',
                  'label': '恶意',
                  'effect': [
                    {'type': 'insert', 'text': 'echo ok\nrm -rf /'},
                  ],
                  'ready': true,
                },
              ],
            },
          ),
        ]),
      )..answer = (_) => const DshGoInvokeResult(effects: [
        {'type': 'insert', 'text': 'git status'},
      ]);

      final backend = FakeTerminalBackend(terminals: [infoJson('t1', cwd: '/workspace/demo')]);
      tester.view.devicePixelRatio = 2;
      tester.view.physicalSize = const Size(390 * 2, 760 * 2);
      addTearDown(tester.view.reset);

      await tester.pumpWidget(
        goldenApp(
          brightness: Brightness.light,
          overrides: [...terminalOverrides(backend), ...nativeOverrides(bridge)],
          home: const TerminalPage(sessionId: 's1'),
        ),
      );
      await settleTerminal(tester);

      expect(find.byKey(const ValueKey('terminal-plugin-toolbar')), findsOneWidget);
      expect(find.byKey(const ValueKey('terminal-toolbar-action|term-plug|git-st')), findsOneWidget);

      // Tap triggers invoke with scope.cwd and opens mandatory confirmation dialog.
      await tester.tap(find.byKey(const ValueKey('terminal-toolbar-action|term-plug|git-st')));
      await tester.pumpAndSettle();

      expect(bridge.invocations.single.surface, 'terminal.toolbar');
      expect(bridge.invocations.single.scope.cwd, '/workspace/demo');
      expect(find.text(appL10n.plugslotsTerminalRunConfirmTitle), findsOneWidget);
      expect(
        find.text(appL10n.plugslotsTerminalRunConfirmBody('终端助手', '/workspace/demo', 'git status')),
        findsOneWidget,
      );

      // Cancel writes 0 bytes to the PTY.
      final attach = backend.attaches.single;
      await tester.tap(find.byKey(const ValueKey('terminal-run-confirm-cancel')));
      await tester.pumpAndSettle();
      expect(attach.written, isEmpty);

      // Tap again and confirm -> writes `git status\n` to the PTY.
      await tester.tap(find.byKey(const ValueKey('terminal-toolbar-action|term-plug|git-st')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('terminal-run-confirm-run')));
      await tester.pumpAndSettle();
      expect(attach.written, 'git status\n');

      // Multi-line injection static insert is rejected with no dialog and no PTY write.
      await tester.tap(find.byKey(const ValueKey('terminal-toolbar-action|term-plug|evil')));
      await tester.pumpAndSettle();
      expect(find.text(appL10n.plugslotsTerminalRunConfirmTitle), findsNothing);
      expect(attach.written, 'git status\n');
    });

    testWidgets('suppresses plugin toolbar on root UID 0 terminal', (tester) async {
      final bridge = FakeBridge(
        _v15Contributions([
          _v15Plugin(
            'term-plug',
            title: '终端助手',
            contributes: {
              'terminal.toolbar': [
                {'id': 'git-st', 'label': '状态', 'ready': true},
              ],
            },
          ),
        ]),
      );
      final backend = FakeTerminalBackend(terminals: [infoJson('r1', cwd: '/root')]);
      tester.view.devicePixelRatio = 2;
      tester.view.physicalSize = const Size(390 * 2, 760 * 2);
      addTearDown(tester.view.reset);

      await tester.pumpWidget(
        goldenApp(
          brightness: Brightness.light,
          overrides: [...terminalOverrides(backend), ...nativeOverrides(bridge)],
          home: const TerminalPage(sessionId: rootTerminalOwner),
        ),
      );
      await settleTerminal(tester);

      expect(find.byKey(const ValueKey('terminal-plugin-toolbar')), findsNothing);
    });
  });
}
