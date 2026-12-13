import 'package:dsh_app/l10n/l10n.dart';
import 'package:dsh_app/plugins/seams/seams.dart';
import 'package:dsh_app/state/engine_settings_state.dart';
import 'package:dsh_app/state/hosts_state.dart';
import 'package:dsh_app/state/locale_state.dart';
import 'package:dsh_app/state/plugin_config/plugin_config_state.dart';
import 'package:dsh_app/ui/common/list_page_row.dart';
import 'package:dsh_app/ui/plugins/config/plugin_config_page.dart';
import 'package:dsh_app/ui/plugins/plugin_detail_sheet.dart';
import 'package:dsh_app/ui/plugins/seats/plugin_seat_page.dart';
import 'package:dsh_app/ui/plugins/seats/plugin_settings_tiles.dart';
import 'package:dsh_app/ui/theme/theme.dart';
import 'package:dsh_client/dsh_client.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../plugin_config/plugin_config_memory.dart';
import '../../support/test_fonts.dart' show withTestFonts;
import '../seats/support.dart';
import '../support/fake_plugin_host.dart' show FakePluginCarrier, bundleJson, fakeHost, pluginOverrides;

const _first = 'native-a';
const _second = 'native-b';
const _titles = {
  _first: {'zh': '第一项', 'en': 'First entry'},
  _second: {'zh': '第二项', 'en': 'Second entry'},
};

class _Settings extends EngineSettingsController {
  _Settings(this.settings);
  final EngineSettings settings;

  @override
  Future<EngineSettings?> build() async => settings;
}

class _FailedConfig extends MemoryPluginConfigApi {
  _FailedConfig() : super(const []);

  @override
  Future<PluginConfigCatalog> describe() async =>
      throw const PluginConfigFailure(PluginConfigFailureKind.unreachable, 'Plugin configuration unavailable');
}

Future<ProviderContainer> _pump(WidgetTester tester, List<String> namespaces, {bool settingsSection = false}) async {
  final bundle = PluginBundle.fromJson({
    ...bundleJson(probe, title: {'zh': '插件设置', 'en': 'Plugin settings'}),
    'rows': [
      for (final ns in namespaces)
        {
          'rowId': ns,
          'moduleName': probe,
          'entryId': 'include:$ns',
          'meta': {'title': _titles[ns]},
        },
    ],
  });
  final views = {
    for (final ns in namespaces)
      ns: SettingsNamespaceView.fromJson({
        'ns': ns,
        'schema': {
          'type': 'object',
          'dict': {
            'enabled': {'type': 'boolean'},
          },
        },
        'value': {'enabled': true},
        'revision': 1,
      }),
  };
  // A missing occupancy report still permits the bundle-config inference.
  // Settings sections use a reported cell, whose label is a plain string.
  final inventory = SeatInventory.from(
    ClientInventory.combine(
      bundles: [bundle],
      boot: const WebBootGraph(
        rev: 'test-boot',
        entries: [WebBootEntry(id: probe)],
      ),
      bridge: settingsSection
          ? BridgeInventory.fromJson({
              'v': 1,
              'bootRev': 'test-boot',
              'slots': {
                Slots.settingsSection: [
                  {'package': probe, 'cell': probe, 'label': 'Settings group'},
                ],
              },
            })
          : null,
    ),
    namespaces: views,
    webReachable: true,
  );
  final client = DshClient.withCarrier(FakePluginCarrier());
  addTearDown(client.close);
  final container = ProviderContainer(
    overrides: [
      ...pluginOverrides(fakeHost(client, kind: HostKind.ssh, label: 'Fixture host'), selectHost: false),
      ...seatOverrides(
        inventory: inventory,
        host: const HostRef.ssh('fake-host'),
        bundles: [bundle],
        engineSettings: false,
      ),
      engineSettingsProvider.overrideWith(
        () => _Settings(EngineSettings(namespaces: views, local: false, hostLabel: 'Fixture host')),
      ),
      seatOverridesProvider.overrideWithValue(SeatOverrides.none),
      pluginConfigApiProvider.overrideWithValue(_FailedConfig()),
    ],
  );
  addTearDown(container.dispose);
  await container.read(appLanguageProvider.notifier).set(AppLanguage.en);
  // The independent settings read can already have schemas when the first
  // plugin-config catalog read fails; keep that failure visible on the page.
  await container.read(engineSettingsProvider.future);
  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: Consumer(
        builder: (context, ref, child) {
          final locale = ref.watch(appLanguageProvider).locale!;
          AppLocale.use(locale);
          return MaterialApp(
            theme: withTestFonts(buildLightTheme()),
            locale: locale,
            supportedLocales: AppLocale.supported,
            localizationsDelegates: L10n.localizationsDelegates,
            home: Scaffold(
              body: settingsSection
                  ? Consumer(builder: (context, ref, _) => Column(children: pluginSettingsTiles(ref)))
                  : BundleSheet(name: probe, initial: bundle),
            ),
          );
        },
      ),
    ),
  );
  await tester.pumpAndSettle();
  return container;
}

Finder _rows() => find.descendant(of: find.byType(SchemaConfigSeat), matching: find.byType(ListPageRow));

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));
  tearDown(() => AppLocale.use(AppLocale.zhCN));

  testWidgets('a failed catalog keeps the localized bundle title and the visible read failure', (tester) async {
    final container = await _pump(tester, [_first]);
    for (final (language, title) in [(AppLanguage.en, 'Plugin settings'), (AppLanguage.zh, '插件设置')]) {
      await container.read(appLanguageProvider.notifier).set(language);
      await tester.pumpAndSettle();
      expect(container.read(pluginConfigProvider).hasError, isTrue);
      expect(container.read(pluginConfigProvider).isLoading, isFalse);
      await tester.scrollUntilVisible(_rows().first, 150, scrollable: find.byType(Scrollable).first);
      expect(_rows(), findsOneWidget);
      await tester.tap(_rows());
      await tester.pumpAndSettle();
      final page = tester.widget<PluginConfigPage>(find.byType(PluginConfigPage));
      expect((page.ns, page.title), (_first, title));
      expect(find.text(title), findsWidgets);
      expect(find.text(lookupL10n(language.locale!).engineSettingsReadFailed), findsOneWidget);
      expect(container.read(pluginConfigProvider).hasError, isTrue);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
    }
    expect(tester.takeException(), isNull);
  });

  testWidgets('a settings tile opens namespace groups in the current app language', (tester) async {
    final container = await _pump(tester, [_first, _second], settingsSection: true);
    for (final (language, titles) in [
      (AppLanguage.en, ['First entry', 'Second entry']),
      (AppLanguage.zh, ['第一项', '第二项']),
    ]) {
      await container.read(appLanguageProvider.notifier).set(language);
      await tester.pumpAndSettle();
      await tester.tap(find.byType(PluginSettingsTile));
      await tester.pumpAndSettle();
      expect(tester.widget<PluginSeatPage>(find.byType(PluginSeatPage)).request.slot, Slots.settingsSection);
      expect(tester.widget<SchemaConfigSeat>(find.byType(SchemaConfigSeat)).placement, SeatPlacement.page);
      for (final title in titles) {
        expect(find.descendant(of: find.byType(SchemaConfigSeat), matching: find.text(title)), findsOneWidget);
      }
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
    }
    expect(tester.takeException(), isNull);
  });
}
