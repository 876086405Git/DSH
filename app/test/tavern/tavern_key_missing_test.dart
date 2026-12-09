import 'package:dsh_app/state/connection_state.dart';
import 'package:dsh_app/state/providers_state.dart';
import 'package:dsh_app/tavern/deferred_tavern.dart';
import 'package:dsh_app/tavern/tavern_preview.dart';
import 'package:dsh_app/tavern/tavern_provider.dart';
import 'package:dsh_app/tavern/tavern_settings.dart';
import 'package:dsh_app/ui/onboarding/api_key_page.dart';
import 'package:dsh_app/ui/tavern/tavern_channels_page.dart';
import 'package:dsh_app/ui/tavern/tavern_chat_page.dart';
import 'package:dsh_app/ui/theme/theme.dart';
import 'package:dsh_tavern/dsh_tavern.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../support/test_fonts.dart';

/// The chat on a real (deferred) engine, not the preview, with or without a
/// DeepSeek key stored; [appProviders]: the engine's own, with their keys on the phone.
Future<ProviderContainer> _open(
  WidgetTester tester, {
  required bool key,
  bool preview = false,
  List<CustomProvider>? appProviders,
  Map<String, String> providerKeys = const {},
  bool local = true,
}) async {
  SharedPreferences.setMockInitialValues({});
  FlutterSecureStorage.setMockInitialValues({
    if (key) 'deepseek_api_key': 'sk-test',
    for (final MapEntry(key: id, value: k) in providerKeys.entries) 'provider_key_$id': k,
  });
  final inner = PreviewTavern(tick: Duration.zero);
  final chat = (await tester.runAsync(() => inner.createChat('sample-innkeeper')))!;
  final Tavern tavern = preview ? inner : DeferredTavern(Future.value(inner));
  tester.view.physicalSize = const Size(390, 844) * 2;
  tester.view.devicePixelRatio = 2;
  addTearDown(tester.view.reset);
  final container = ProviderContainer(
    overrides: [
      tavernProvider.overrideWith((ref) => tavern),
      if (appProviders != null) ...[
        activeConnectionProvider.overrideWithValue(const AsyncData(null)),
        customProvidersProvider.overrideWith(
          (ref) async => ProvidersSnapshot(supported: true, providers: appProviders, local: local),
        ),
      ],
    ],
  );
  addTearDown(container.dispose);
  // The app's shell has its connection up before the tavern opens.
  if (appProviders != null) container.read(activeConnectionProvider);
  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: MaterialApp(
        theme: withTestFonts(buildLightTheme()),
        locale: const Locale('zh', 'CN'),
        supportedLocales: const [Locale('zh', 'CN'), Locale('en')],
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        home: TavernChatPage(chatId: chat),
      ),
    ),
  );
  await tester.pumpAndSettle();
  return container;
}

const _relay = CustomProvider(
  id: 'custom-relay',
  displayName: '中转',
  api: ProviderApi.openaiCompletions,
  baseUrl: 'https://relay.example.com/v1',
  models: [ProviderModelSpec(id: 'deepseek/deepseek-v4.1-flash')],
  apiKeyEnv: 'CUSTOM_RELAY_API_KEY',
);

void main() {
  testWidgets('without a key, the chat says so before the first line, and where it goes', (tester) async {
    await _open(tester, key: false);
    expect(find.byKey(const ValueKey('tavern-key-missing')), findsOneWidget);
    await tester.tap(find.text('去配置'));
    await tester.pumpAndSettle();
    // A DeepSeek key is one way; a channel of one's own is the other.
    expect(find.byKey(const ValueKey('tavern-setup-channel')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('tavern-setup-deepseek')));
    await tester.pumpAndSettle();
    expect(find.byType(ApiKeyPage), findsOneWidget);
  });

  testWidgets('without a key, adding a channel of one\'s own is offered beside it', (tester) async {
    await _open(tester, key: false);
    await tester.tap(find.text('去配置'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('tavern-setup-channel')));
    await tester.pumpAndSettle();
    expect(find.byType(TavernChannelEditPage), findsOneWidget);
  });

  testWidgets('without a DeepSeek key, a third-party model the app already has takes over', (tester) async {
    final container = await _open(
      tester,
      key: false,
      appProviders: const [_relay],
      providerKeys: const {'custom-relay': 'sk-relay'},
    );
    await tester.pumpAndSettle();
    final channel = container.read(tavernSettingsProvider).activeChannel;
    expect(channel?.baseUrl, 'https://relay.example.com/v1');
    expect(channel?.model, 'deepseek/deepseek-v4.1-flash');
    expect(find.byKey(const ValueKey('tavern-key-missing')), findsNothing);
    expect(find.text('酒馆改用 App 里的「中转」'), findsOneWidget);
  });

  testWidgets("a remote host's provider never gets the phone's key of the same id", (tester) async {
    final container = await _open(
      tester,
      key: false,
      appProviders: const [_relay],
      providerKeys: const {'custom-relay': 'sk-relay'},
      local: false,
    );
    expect(container.read(tavernSettingsProvider).activeChannel, isNull);
    expect(find.byKey(const ValueKey('tavern-key-missing')), findsOneWidget);
  });

  testWidgets('a provider whose key only the engine has is left alone', (tester) async {
    final container = await _open(tester, key: false, appProviders: const [_relay]);
    expect(container.read(tavernSettingsProvider).activeChannel, isNull);
    expect(find.byKey(const ValueKey('tavern-key-missing')), findsOneWidget);
  });

  testWidgets('with a key there is nothing to say', (tester) async {
    await _open(tester, key: true);
    expect(find.byKey(const ValueKey('tavern-key-missing')), findsNothing);
  });

  testWidgets('the preview needs no key', (tester) async {
    await _open(tester, key: false, preview: true);
    expect(find.byKey(const ValueKey('tavern-key-missing')), findsNothing);
    expect(find.text('配好模型就能开始'), findsNothing);
  });

  testWidgets('without a key the box says to add one, and sending goes there, the line kept', (tester) async {
    await _open(tester, key: false);
    expect(find.text('配好模型就能开始'), findsOneWidget);
    await tester.enterText(find.byType(TextField), '你好');
    await tester.pump();
    await tester.tap(find.bySemanticsLabel('发送'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('tavern-setup-deepseek')));
    await tester.pumpAndSettle();
    expect(find.byType(ApiKeyPage), findsOneWidget);
    Navigator.of(tester.element(find.byType(ApiKeyPage))).pop();
    await tester.pumpAndSettle();
    expect(find.text('你好'), findsOneWidget);
  });

  testWidgets('with a key the box invites a line as before', (tester) async {
    await _open(tester, key: true);
    expect(find.text('配好模型就能开始'), findsNothing);
    expect(find.text('对林晚说…'), findsOneWidget);
  });
}
