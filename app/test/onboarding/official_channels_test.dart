import 'package:dsh_app/l10n/l10n.dart';
import 'package:dsh_app/runtime/runtime_bridge.dart';
import 'package:dsh_app/runtime/runtime_state.dart';
import 'package:dsh_app/state/notify_state.dart' show launchNoticeShownProvider;
import 'package:dsh_app/state/onboarding_state.dart';
import 'package:dsh_app/state/settings_state.dart';
import 'package:dsh_app/state/star_prompt.dart' show starLinkOpenerProvider;
import 'package:dsh_app/ui/onboarding/appearance_step.dart';
import 'package:dsh_app/ui/onboarding/official_channels_page.dart';
import 'package:dsh_app/ui/onboarding/onboarding_flow.dart';
import 'package:dsh_app/ui/onboarding/onboarding_scaffold.dart';
import 'package:dsh_app/ui/onboarding/runtime_setup_page.dart';
import 'package:dsh_app/ui/onboarding/welcome_page.dart';
import 'package:dsh_app/ui/shell/root_gate.dart';
import 'package:dsh_app/ui/theme/theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../support/test_fonts.dart';
import 'local_optional_support.dart';
import 'parallel_setup_support.dart';

const _expectedLinks = [
  ('official-channel-github', 'https://github.com/ccch1mneyyy/dsh-go'),
  ('official-channel-website', 'https://go.chimneys.ai'),
  ('official-channel-bilibili', 'https://b23.tv/9WBns6Y'),
  ('official-channel-x', 'https://x.com/cccch1mneyyyy'),
  ('official-channel-author-github', 'https://github.com/ccch1mneyyy'),
];

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    useSavedHost();
  });

  tearDown(() => AppLocale.use(AppLocale.zhCN));

  group('initialOnboardingStep with officialChannelsSeen', () {
    const fresh = OnboardingPrefs(loaded: true);
    const welcomeOnly = OnboardingPrefs(loaded: true, welcomeSeen: true);
    const seenAll = OnboardingPrefs(loaded: true, welcomeSeen: true, officialChannelsSeen: true);

    test('fresh install starts at welcome, interrupted notice resumes at officialChannels', () {
      expect(initialOnboardingStep(status: missingStatus, hasApiKey: false, prefs: fresh), OnboardingStep.welcome);
      expect(
        initialOnboardingStep(status: missingStatus, hasApiKey: false, prefs: welcomeOnly),
        OnboardingStep.officialChannels,
      );
      expect(initialOnboardingStep(status: missingStatus, hasApiKey: false, prefs: seenAll), OnboardingStep.runtime);
    });

    test('upgrading existing users see officialChannels once across local, remote, rootfs upgrade and setup resume', () {
      expect(
        initialOnboardingStep(status: stoppedStatus, hasApiKey: true, prefs: welcomeOnly),
        OnboardingStep.officialChannels,
      );
      expect(
        initialOnboardingStep(
          status: missingStatus,
          hasApiKey: false,
          prefs: welcomeOnly.copyWith(localDeclined: true),
        ),
        OnboardingStep.officialChannels,
      );
      const olderRootfs = RuntimeStatus(
        phase: RuntimePhase.notInstalled,
        bundledVersion: bundled,
        installedVersion: 'r4-old',
      );
      expect(
        initialOnboardingStep(status: olderRootfs, hasApiKey: true, prefs: welcomeOnly),
        OnboardingStep.officialChannels,
      );
      expect(
        initialOnboardingStep(
          status: missingStatus,
          hasApiKey: false,
          prefs: welcomeOnly.copyWith(setupStep: SetupStep.appearance),
        ),
        OnboardingStep.officialChannels,
      );
    });

    test('an unpack already underway stays on runtime instead of hiding progress', () {
      expect(
        initialOnboardingStep(status: installingStatus, hasApiKey: false, prefs: welcomeOnly),
        OnboardingStep.runtime,
      );
    });
  });

  test('OnboardingPrefsController persists officialChannelsSeen in SharedPreferences', () async {
    final container = ProviderContainer();
    addTearDown(container.dispose);

    container.read(onboardingPrefsProvider);
    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(container.read(onboardingPrefsProvider).loaded, isTrue);
    expect(container.read(onboardingPrefsProvider).officialChannelsSeen, isFalse);

    await container.read(onboardingPrefsProvider.notifier).markOfficialChannelsSeen();
    expect(container.read(onboardingPrefsProvider).officialChannelsSeen, isTrue);

    final reloaded = ProviderContainer();
    addTearDown(reloaded.dispose);
    reloaded.read(onboardingPrefsProvider);
    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(reloaded.read(onboardingPrefsProvider).officialChannelsSeen, isTrue);
  });

  group('RootGate official channels transitions', () {
    testWidgets('fresh install: welcome -> officialChannels -> runtime setup', (tester) async {
      final rig = await pumpGate(tester, prefs: const OnboardingPrefs(loaded: true));
      expect(find.byType(WelcomePage), findsOneWidget);

      await tester.tap(find.widgetWithText(FilledButton, '开始'));
      await frames(tester);
      expect(find.byType(OfficialChannelsPage), findsOneWidget);
      expect(find.byType(OnboardingStepBar), findsNothing);
      expect(rig.prefs.welcomeSeen, isTrue);
      expect(rig.prefs.officialChannelsSeen, isFalse);

      await tester.tap(find.byKey(const ValueKey('official-channels-continue')));
      await frames(tester);
      expect(find.byType(RuntimeSetupPage), findsOneWidget);
      expect(rig.prefs.officialChannelsSeen, isTrue);
    });

    testWidgets('upgrading local user sees notice once, then lands home and auto-starts engine', (tester) async {
      final rig = await pumpGate(
        tester,
        runtime: const LocalRuntimeState(loaded: true, status: stoppedStatus),
        prefs: const OnboardingPrefs(loaded: true, welcomeSeen: true),
        settings: const AppSettings(loaded: true, apiKey: 'sk-test', autoStartLocal: true),
      );
      expect(find.byType(OfficialChannelsPage), findsOneWidget);
      expect(find.text('home'), findsNothing);
      expect(find.byType(OnboardingStepBar), findsNothing);
      expect(rig.runtime.calls, isEmpty);

      await tester.tap(find.byKey(const ValueKey('official-channels-continue')));
      await frames(tester);
      expect(find.text('home'), findsOneWidget);
      expect(rig.prefs.officialChannelsSeen, isTrue);
      expect(rig.container.read(launchNoticeShownProvider), isTrue);
      expect(rig.runtime.calls, ['start']);
    });

    testWidgets('upgrading remote/tavern user sees notice once, then lands home without installing', (tester) async {
      final rig = await pumpGate(
        tester,
        runtime: const LocalRuntimeState(loaded: true, status: missingStatus),
        prefs: const OnboardingPrefs(loaded: true, welcomeSeen: true, localDeclined: true),
      );
      expect(find.byType(OfficialChannelsPage), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('official-channels-continue')));
      await frames(tester);
      expect(find.text('home'), findsOneWidget);
      expect(rig.prefs.officialChannelsSeen, isTrue);
      expect(rig.container.read(launchNoticeShownProvider), isTrue);
      expect(rig.runtime.calls, isEmpty);
    });

    testWidgets('upgrading user with older rootfs proceeds to runtime upgrade after notice', (tester) async {
      const olderRootfs = RuntimeStatus(
        phase: RuntimePhase.notInstalled,
        bundledVersion: bundled,
        installedVersion: 'r4-old',
      );
      final rig = await pumpGate(
        tester,
        runtime: const LocalRuntimeState(loaded: true, status: olderRootfs),
        prefs: const OnboardingPrefs(loaded: true, welcomeSeen: true),
        settings: const AppSettings(loaded: true, apiKey: 'sk-test'),
      );
      expect(find.byType(OfficialChannelsPage), findsOneWidget);
      expect(rig.runtime.calls, isEmpty);

      await tester.tap(find.byKey(const ValueKey('official-channels-continue')));
      await frames(tester);
      expect(find.byType(RuntimeSetupPage), findsOneWidget);
      expect(find.text('DSH 在哪里运行？'), findsNothing);
      expect(rig.runtime.calls, ['install']);
    });

    testWidgets('upgrading mid-parallel-setup keeps setupStep and resumes it after notice', (tester) async {
      final rig = await pumpGate(
        tester,
        runtime: const LocalRuntimeState(loaded: true, status: missingStatus),
        prefs: const OnboardingPrefs(loaded: true, welcomeSeen: true, setupStep: SetupStep.appearance),
      );
      expect(find.byType(OfficialChannelsPage), findsOneWidget);
      expect(rig.prefs.setupStep, SetupStep.appearance);

      await tester.tap(find.byKey(const ValueKey('official-channels-continue')));
      await frames(tester);
      expect(find.byType(AppearanceStepPage), findsOneWidget);
      expect(rig.prefs.setupStep, SetupStep.appearance);
      expect(rig.prefs.officialChannelsSeen, isTrue);
    });
  });

  group('OfficialChannelsPage UI and links', () {
    late List<Uri> opened;
    late Future<bool> Function(Uri) opener;

    setUp(() {
      opened = [];
      opener = (uri) async {
        opened.add(uri);
        return true;
      };
    });

    Future<void> pumpPage(
      WidgetTester tester, {
      VoidCallback? onContinue,
      Locale locale = AppLocale.zhCN,
      Brightness brightness = Brightness.light,
      Size size = const Size(390, 844),
      double scale = 1.0,
    }) async {
      AppLocale.use(locale);
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = size;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [starLinkOpenerProvider.overrideWithValue((uri) => opener(uri))],
          child: MaterialApp(
            theme: withTestFonts(buildLightTheme()),
            darkTheme: withTestFonts(buildDarkTheme()),
            themeMode: brightness == Brightness.dark ? ThemeMode.dark : ThemeMode.light,
            locale: locale,
            supportedLocales: AppLocale.supported,
            localizationsDelegates: L10n.localizationsDelegates,
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(context).copyWith(
                disableAnimations: true,
                textScaler: TextScaler.linear(scale),
              ),
              child: child!,
            ),
            home: OfficialChannelsPage(onContinue: onContinue ?? () {}),
          ),
        ),
      );
      await tester.pumpAndSettle();
    }

    testWidgets('all 5 official and author channel links open expected URLs and continue fires callback', (tester) async {
      var continued = 0;
      await pumpPage(tester, onContinue: () => continued++);

      expect(find.text('认准官方下载渠道'), findsOneWidget);
      expect(find.textContaining('盗版网站'), findsOneWidget);
      expect(find.text('github.com/ccch1mneyyy/dsh-go'), findsOneWidget);
      expect(find.text('go.chimneys.ai'), findsOneWidget);
      expect(find.text('ccchimneyyy'), findsOneWidget);
      expect(find.text('@cccch1mneyyyy'), findsOneWidget);
      expect(find.text('@ccch1mneyyy'), findsOneWidget);

      for (final (key, url) in _expectedLinks) {
        final finder = find.byKey(ValueKey(key));
        await tester.ensureVisible(finder);
        await tester.tap(finder);
        await tester.pumpAndSettle();
        expect(opened.last.toString(), url);
      }
      expect(opened.length, _expectedLinks.length);

      final button = find.byKey(const ValueKey('official-channels-continue'));
      await tester.ensureVisible(button);
      await tester.tap(button);
      await tester.pump();
      expect(continued, 1);
    });

    testWidgets('falls back to copying URL and SnackBar when browser fails to open', (tester) async {
      opener = (_) async => false;
      String? copiedText;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        (call) async {
          if (call.method == 'Clipboard.setData') {
            copiedText = (call.arguments as Map)['text'] as String?;
          }
          return null;
        },
      );
      addTearDown(
        () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
          SystemChannels.platform,
          null,
        ),
      );

      await pumpPage(tester);
      await tester.tap(find.byKey(const ValueKey('official-channel-website')));
      await tester.pumpAndSettle();

      expect(copiedText, 'https://go.chimneys.ai');
      expect(find.text('没能打开浏览器，网址已复制'), findsOneWidget);
    });

    for (final locale in AppLocale.supported) {
      for (final brightness in Brightness.values) {
        testWidgets('fits small 320x568 screen at 1.5x text scale without overflow ($locale $brightness)', (
          tester,
        ) async {
          await pumpPage(tester, locale: locale, brightness: brightness, size: const Size(320, 568), scale: 1.5);
          expect(tester.takeException(), isNull);
          final button = find.byKey(const ValueKey('official-channels-continue'));
          await tester.ensureVisible(button);
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull);
        });
      }
    }
  });
}
