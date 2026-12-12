import 'package:dsh_app/l10n/l10n.dart';
import 'package:dsh_app/state/settings_state.dart';
import 'package:dsh_app/ui/settings/chat_text_size_tile.dart';
import 'package:dsh_app/ui/settings/settings_widgets.dart';
import 'package:dsh_app/ui/theme/theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _key = 'chat_text_scale';
const _invalidScales = [7.99 / 16, 32.01 / 16, double.nan, double.infinity, double.negativeInfinity];

class _SystemScale extends TextScaler {
  const _SystemScale();

  @override
  double scale(double size) => size * (size <= 16 ? 1.5 : 1.25);

  @override
  double get textScaleFactor => 1.5;
}

Future<ProviderContainer> _pump(WidgetTester tester, {Locale locale = AppLocale.zhCN}) async {
  await tester.pumpWidget(
    ProviderScope(
      child: MaterialApp(
        locale: locale,
        localizationsDelegates: L10n.localizationsDelegates,
        supportedLocales: AppLocale.supported,
        theme: buildLightTheme(),
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(textScaler: const _SystemScale(), disableAnimations: true),
          child: child!,
        ),
        home: const Scaffold(body: ChatTextSizeTile(tint: 1)),
      ),
    ),
  );
  await tester.pumpAndSettle();
  final container = ProviderScope.containerOf(tester.element(find.byType(ChatTextSizeTile)), listen: false);
  expect(container.read(settingsProvider).loaded, isTrue);
  return container;
}

Future<void> _open(WidgetTester tester) async {
  await tester.tap(find.byKey(SpotKey(Spots.chatTextSize.id)));
  await tester.pumpAndSettle();
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({});
  });

  testWidgets('old ratios, limits and malformed preferences load without rewriting the key', (tester) async {
    final container = await _pump(tester);
    final prefs = await SharedPreferences.getInstance();
    expect(AppType.chatBody(tester.element(find.byType(ChatTextSizeTile))).fontSize, ChatTextSize.base);
    expect(find.text('16'), findsOneWidget);
    expect(prefs.containsKey(_key), isFalse);

    for (final (ratio, label) in const [
      (8 / 16, '8'),
      (9.5 / 16, '9.5'),
      (10 / 16, '10'),
      (32 / 16, '32'),
      (0.9, '14.4'),
      (1.0, '16'),
      (1.15, '18.4'),
      (1.3, '20.8'),
    ]) {
      await prefs.setDouble(_key, ratio);
      container.invalidate(settingsProvider);
      await tester.pumpAndSettle();
      expect(container.read(settingsProvider).chatTextScale, ratio);
      expect(find.text(label), findsOneWidget);
    }
    for (final scale in _invalidScales) {
      await container.read(settingsProvider.notifier).setChatTextScale(scale);
      expect(container.read(settingsProvider).chatTextScale, 1.3);
      expect(prefs.getDouble(_key), 1.3);
    }
    for (final scale in _invalidScales) {
      await prefs.setDouble(_key, scale);
      container.invalidate(settingsProvider);
      await tester.pumpAndSettle();
      expect(container.read(settingsProvider).loaded, isTrue);
      expect(container.read(settingsProvider).chatTextScale, 1.0);
    }
    await prefs.setString(_key, 'bad');
    container.invalidate(settingsProvider);
    await tester.pumpAndSettle();
    expect(container.read(settingsProvider).loaded, isTrue);
    expect(container.read(settingsProvider).chatTextScale, 1.0);
    expect(prefs.getString(_key), 'bad');
  });

  testWidgets('preview uses the system curve before chat scaling; only Save commits the draft', (tester) async {
    final container = await _pump(tester);
    final prefs = await SharedPreferences.getInstance();
    final l10n = lookupL10n(AppLocale.zhCN);
    final field = find.byType(TextField);
    await _open(tester);
    expect(tester.widget<TextField>(field).controller!.text, '16');
    expect(tester.widget<TextField>(field).keyboardType, const TextInputType.numberWithOptions(decimal: true));
    await tester.enterText(field, '20.75');
    await tester.pump();
    final preview = tester.widget<RichText>(
      find.descendant(of: find.text(l10n.viewEmptySubtitle), matching: find.byType(RichText)),
    );
    expect(preview.textScaler.scale(preview.text.style!.fontSize!), 16 * 1.5 * (20.75 / 16));
    expect(MediaQuery.textScalerOf(tester.element(field)), isA<_SystemScale>());
    expect(container.read(settingsProvider).chatTextScale, 1.0);
    expect(prefs.containsKey(_key), isFalse);

    await tester.tap(find.text(l10n.commonSave));
    await tester.pumpAndSettle();
    expect(prefs.getDouble(_key), 20.75 / 16);
    container.invalidate(settingsProvider);
    await tester.pumpAndSettle();
    expect(find.text('20.75'), findsOneWidget);
    await _open(tester);
    expect(tester.widget<TextField>(field).controller!.text, '20.75');
    await tester.tap(find.text(l10n.remoteRestoreDefault));
    await tester.pump();
    expect(tester.widget<TextField>(field).controller!.text, '16');
    await tester.tap(find.text(l10n.commonCancel));
    await tester.pumpAndSettle();
    expect(prefs.getDouble(_key), 20.75 / 16);
    await _open(tester);
    await tester.tap(find.text(l10n.remoteRestoreDefault));
    await tester.pump();
    await tester.tap(find.text(l10n.commonSave));
    await tester.pumpAndSettle();
    expect(prefs.getDouble(_key), 1.0);
    expect(find.text('16'), findsOneWidget);
  });

  testWidgets('invalid input disables Save; both limits work above a narrow phone keyboard', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(320, 640);
    addTearDown(tester.view.reset);
    final container = await _pump(tester, locale: AppLocale.en);
    final l10n = lookupL10n(AppLocale.en);
    await _open(tester);
    tester.view.viewInsets = const FakeViewPadding(bottom: 300);
    await tester.pumpAndSettle();
    final field = find.byType(TextField);
    final save = find.widgetWithText(FilledButton, l10n.commonSave);
    for (final input in ['', 'bad', '21..5', '1e1', 'NaN', 'Infinity', '7.99', '32.01']) {
      await tester.enterText(field, input);
      await tester.pump();
      expect(tester.widget<TextField>(field).decoration!.errorText, l10n.tavernNumberRange('8', '32'));
      expect(tester.widget<FilledButton>(save).onPressed, isNull);
    }
    expect((await SharedPreferences.getInstance()).containsKey(_key), isFalse);
    for (final input in ['8', '9.5', '32']) {
      await tester.enterText(field, input);
      await tester.pumpAndSettle();
      expect(tester.widget<FilledButton>(save).onPressed, isNotNull);
      expect(tester.getBottomLeft(save).dy, lessThanOrEqualTo(340));
    }
    await tester.tap(save);
    await tester.pumpAndSettle();
    expect(container.read(settingsProvider).chatTextScale, 2.0);
  });
}
