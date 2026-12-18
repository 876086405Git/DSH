import 'package:dsh_app/desktop/ui/desktop_layout_state.dart';
import 'package:dsh_app/desktop/ui/desktop_sidebar.dart';
import 'package:dsh_app/desktop/ui/first_run.dart';
import 'package:dsh_app/desktop/windows_firewall.dart';
import 'package:dsh_app/l10n/l10n.dart';
import 'package:dsh_app/state/settings_state.dart';
import 'package:dsh_app/state/update_state.dart';
import 'package:dsh_app/update/release.dart';
import 'package:dsh_app/update/version.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../chat/support/harness.dart' show testTheme;
import 'support.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  testWidgets('4-step setup wizard previews theme live, allows stepping back, and summarizes choices', (tester) async {
    useDesktop(tester, const Size(1180, 760));
    AppLocale.use(AppLocale.zhCN);
    var finished = false;
    final firewall = _FakeFirewallChannel();

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          ...desktopOverrides(firstRunDone: false),
          windowsFirewallProvider.overrideWithValue(firewall),
        ],
        child: Consumer(
          builder: (context, ref, _) {
            final mode = ref.watch(settingsProvider.select((s) => s.themeMode));
            return MaterialApp(
              theme: testTheme(Brightness.light),
              darkTheme: testTheme(Brightness.dark),
              themeMode: mode,
              locale: AppLocale.zhCN,
              supportedLocales: AppLocale.supported,
              localizationsDelegates: const [L10n.delegate, ...GlobalMaterialLocalizations.delegates],
              home: Scaffold(body: DesktopFirstRun(onDone: () => finished = true)),
            );
          },
        ),
      ),
    );
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 250));
    }

    // Step 1: Agent scan + summary chips + step counter badge.
    expect(find.text('1 / 4'), findsOneWidget);
    expect(find.byKey(const ValueKey('first-run-rescan')), findsOneWidget);

    // Step 2: Live theme preview + habits toggles.
    await tester.tap(find.text('下一步'));
    await tester.pumpAndSettle();
    expect(find.text('2 / 4'), findsOneWidget);
    expect(find.byKey(const ValueKey('wizard-theme-dark')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('wizard-theme-dark')));
    await tester.pumpAndSettle();

    final container = ProviderScope.containerOf(tester.element(find.byType(DesktopFirstRun)));
    expect(container.read(settingsProvider).themeMode, ThemeMode.dark);

    // Step 3: Phone pairing + 3-step guide + Windows firewall card.
    await tester.tap(find.text('下一步'));
    await tester.pumpAndSettle();
    expect(find.text('3 / 4'), findsOneWidget);
    expect(find.text('三步完成配对'), findsOneWidget);

    // Clicking Back returns cleanly to Step 2.
    await tester.tap(find.text('上一步'));
    await tester.pumpAndSettle();
    expect(find.text('2 / 4'), findsOneWidget);

    // Advance to Step 3 and Step 4 Ready receipt.
    await tester.tap(find.text('下一步'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('跳过'));
    await tester.pumpAndSettle();
    expect(find.text('4 / 4'), findsOneWidget);
    expect(find.text('本机 Agent'), findsOneWidget);
    expect(find.text('桌面偏好'), findsOneWidget);
    expect(find.text('手机配对'), findsOneWidget);

    await tester.tap(find.widgetWithText(FilledButton, '开始'));
    await tester.pumpAndSettle();
    expect(finished, isTrue);
  });

  testWidgets('DesktopSidebar shows update pill when desktop update is available and invokes onUpdate', (tester) async {
    useDesktop(tester, const Size(1180, 760));
    AppLocale.use(AppLocale.zhCN);
    var tapped = false;

    final state = AppUpdateState(
      loaded: true,
      installable: true,
      desktopInstaller: true,
      current: const AppVersion(2, 1, 1),
      check: UpdateCheckPhase.available,
      latest: ReleaseInfo(
        version: const AppVersion(2, 2, 0),
        tag: 'v2.2.0',
        apks: const {},
        desktopAsset: ReleaseAsset(
          name: 'dsh-go-windows-x64-2.2.0-setup.exe',
          url: Uri.parse('https://dl.chimneys.ai/download/2.2.0/dsh-go-windows-x64-2.2.0-setup.exe'),
        ),
      ),
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          ...desktopOverrides(),
          appUpdateProvider.overrideWith(() => _FixedUpdate(state)),
        ],
        child: MaterialApp(
          theme: testTheme(Brightness.light),
          locale: AppLocale.zhCN,
          supportedLocales: AppLocale.supported,
          localizationsDelegates: const [L10n.delegate, ...GlobalMaterialLocalizations.delegates],
          home: Scaffold(
            body: SizedBox(
              width: DesktopLayout.defaultWidth,
              child: DesktopSidebar(
                openWidth: DesktopLayout.defaultWidth,
                section: DesktopSection.chat,
                onSection: (_) {},
                onNewChat: () {},
                onChatShown: () {},
                onFeatures: () {},
                onSettings: () {},
                onManageWorkspaces: () {},
                onUpdate: () => tapped = true,
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final pill = find.byKey(const ValueKey('desktop-sidebar-update'));
    expect(pill, findsOneWidget);
    expect(find.text('发现新版本 2.2.0'), findsOneWidget);
    await tester.tap(pill);
    expect(tapped, isTrue);
  });
}

class _FakeFirewallChannel extends WindowsFirewallChannel {
  @override
  Future<WindowsFirewallResult> allowHost({String? program}) async => const WindowsFirewallResult.allowed();
}

class _FixedUpdate extends AppUpdateController {
  _FixedUpdate(this._state);
  final AppUpdateState _state;

  @override
  AppUpdateState build() => _state;
}
