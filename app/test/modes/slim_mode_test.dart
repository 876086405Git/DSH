// 精简模式 (lib/state/slim_mode_state.dart): what is put away stays put away
// across launches, leaves 模式 and the tips, takes the pet out of the chat,
// stops 她一直在 with her room, and comes back from 设置 › 界面.

import 'package:dsh_app/companion/companion_residency.dart';
import 'package:dsh_app/pets/pet_signals.dart';
import 'package:dsh_app/state/app_mode_state.dart';
import 'package:dsh_app/state/slim_mode_state.dart';
import 'package:dsh_app/tavern/tavern_preview.dart';
import 'package:dsh_app/tavern/tavern_provider.dart';
import 'package:dsh_app/ui/chat/empty_state.dart';
import 'package:dsh_app/l10n/l10n.dart';
import 'package:dsh_app/ui/modes/mode_switch.dart';
import 'package:dsh_app/ui/settings/slim_mode_section.dart';
import 'package:dsh_app/ui/tavern/tavern_home_page.dart';
import 'package:dsh_app/ui/theme/theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../support/test_fonts.dart';

/// 她一直在, on or off, recording what it was asked.
class _Residency extends CompanionResidency {
  _Residency({required this.on});

  final bool on;
  final asked = <bool>[];

  @override
  CompanionAlwaysOnStatus build() => CompanionAlwaysOnStatus(available: true, enabled: on);

  @override
  Future<void> setEnabled(bool enabled) async {
    asked.add(enabled);
    state = CompanionAlwaysOnStatus(available: true, enabled: enabled);
  }
}

Widget _app(Widget home) => ProviderScope(
  overrides: [tavernProvider.overrideWith((ref) => PreviewTavern(tick: const Duration(milliseconds: 1)))],
  child: MaterialApp(
    debugShowCheckedModeBanner: false,
    theme: withTestFonts(buildLightTheme()),
    locale: const Locale('zh', 'CN'),
    supportedLocales: const [Locale('zh', 'CN'), Locale('en')],
    localizationsDelegates: GlobalMaterialLocalizations.delegates,
    home: home,
  ),
);

Future<ProviderContainer> _loaded() async {
  final container = ProviderContainer();
  addTearDown(container.dispose);
  container.read(slimModeProvider);
  await container.read(slimModeProvider.notifier).ready;
  return container;
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  group('the choice', () {
    test('nothing is put away until the person says so', () async {
      final slim = (await _loaded()).read(slimModeProvider);
      expect(slim.loaded, isTrue);
      expect(slim.on, isFalse);
      expect(slim.modes, AppMode.values);
    });

    test('kept across launches, in the order it lists them; an unknown name is let go', () async {
      final container = await _loaded();
      await container.read(slimModeProvider.notifier).set({SlimFeature.community, SlimFeature.tavern});
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getStringList(SlimModeController.key), ['tavern', 'community']);

      SharedPreferences.setMockInitialValues({
        SlimModeController.key: ['tavern', 'gone', 'pets'],
      });
      final next = (await _loaded()).read(slimModeProvider);
      expect(next.hidden, {SlimFeature.tavern, SlimFeature.pets});
      expect(next.modes, [AppMode.work, AppMode.companion]);
    });

    test('one switch at a time leaves the rest as they are', () async {
      final container = await _loaded();
      final notifier = container.read(slimModeProvider.notifier);
      await notifier.show(SlimFeature.companion, false);
      await notifier.show(SlimFeature.pets, false);
      await notifier.show(SlimFeature.companion, true);
      expect(container.read(slimModeProvider).hidden, {SlimFeature.pets});
    });
  });

  group('her room put away', () {
    for (final on in [true, false]) {
      test('她一直在 ${on ? 'on stops' : 'off is left alone'}', () async {
        final residency = _Residency(on: on);
        final container = ProviderContainer(overrides: [companionResidencyProvider.overrideWith(() => residency)]);
        addTearDown(container.dispose);
        await container.read(slimModeProvider.notifier).ready;
        await container.read(slimModeProvider.notifier).show(SlimFeature.companion, false);
        await Future<void>.delayed(Duration.zero);
        expect(residency.asked, on ? [false] : isEmpty);

        // Back again: hers to turn on, not the switch's.
        await container.read(slimModeProvider.notifier).show(SlimFeature.companion, true);
        expect(residency.asked, on ? [false] : isEmpty);
      });
    }
  });

  test('the pet leaves the chat', () async {
    final container = await _loaded();
    await container.read(slimModeProvider.notifier).show(SlimFeature.pets, false);
    expect(container.read(currentPetPackProvider), isNull);
  });

  test('no tips about what is put away', () {
    final all = defaultTips();
    final slim = defaultTips(hidden: {SlimFeature.pets, SlimFeature.companion});
    for (final tip in [appL10n.viewTipPetBubble, appL10n.viewTipPetPlay, appL10n.viewTipCompanion]) {
      expect(all, contains(tip));
      expect(slim, isNot(contains(tip)));
    }
    expect(all.length - slim.length, 3);
  });

  group('模式', () {
    testWidgets('a launch into 酒馆 put away opens 工作', (tester) async {
      SharedPreferences.setMockInitialValues({
        AppModeController.key: 'tavern',
        SlimModeController.key: ['tavern'],
      });
      await tester.pumpWidget(_app(const ModeLaunch(child: Text('工作首页'))));
      await tester.pumpAndSettle();
      expect(find.byType(TavernHomePage), findsNothing);
      expect(find.text('工作首页'), findsOneWidget);
    });

    testWidgets('the sheet leaves out what is put away, startup choice included', (tester) async {
      SharedPreferences.setMockInitialValues({
        AppModeController.key: 'tavern',
        SlimModeController.key: ['tavern'],
      });
      await tester.pumpWidget(
        _app(
          Scaffold(
            body: SingleChildScrollView(
              child: ModeSheet(current: AppMode.work, onOpen: (_) {}),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('mode-row-tavern')), findsNothing);
      expect(find.byKey(const ValueKey('mode-row-companion')), findsOneWidget);
      final startup = find.byKey(const ValueKey('mode-startup'));
      expect(find.descendant(of: startup, matching: find.text('酒馆')), findsNothing);
      expect(find.descendant(of: startup, matching: find.text('伙伴')), findsOneWidget);

      // 工作 only stands in for 酒馆; tapping it makes 工作 the choice, so
      // bringing 酒馆 back doesn't bring back launching into it.
      expect((await SharedPreferences.getInstance()).getString(AppModeController.key), 'tavern');
      await tester.tap(find.descendant(of: startup, matching: find.text('工作')));
      await tester.pumpAndSettle();
      expect((await SharedPreferences.getInstance()).getString(AppModeController.key), 'work');
    });
  });

  testWidgets('设置 › 界面: a switch puts it away and brings it back', (tester) async {
    await tester.pumpWidget(_app(const Scaffold(body: SingleChildScrollView(child: SlimModeSection()))));
    await tester.pumpAndSettle();
    final container = ProviderScope.containerOf(tester.element(find.byType(SlimModeSection)));
    expect(find.text('精简模式'), findsOneWidget);
    for (final feature in SlimFeature.values) {
      expect(find.byKey(ValueKey('slim-${feature.name}')), findsOneWidget);
    }

    await tester.tap(find.byKey(const ValueKey('slim-tavern')));
    await tester.pumpAndSettle();
    expect(container.read(slimModeProvider).hidden, {SlimFeature.tavern});
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getStringList(SlimModeController.key), ['tavern']);

    await tester.tap(find.byKey(const ValueKey('slim-tavern')));
    await tester.pumpAndSettle();
    expect(container.read(slimModeProvider).on, isFalse);
  });
}
