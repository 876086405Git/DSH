import 'dart:convert';
import 'dart:io';

import 'package:dsh_app/share_code/share_code_state.dart';
import 'package:dsh_app/share_code/share_codec.dart';
import 'package:dsh_app/share_code/share_import.dart';
import 'package:dsh_app/share_code/share_link.dart';
import 'package:dsh_app/share_code/share_models.dart';
import 'package:dsh_app/state/market_stats.dart';
import 'package:dsh_app/ui/share_code/import_sheet.dart';
import 'package:dsh_app/ui/share_code/profile_share_sheet.dart';
import 'package:dsh_app/workshop/workshop_models.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../shell/golden_harness.dart';
import '../state/workshop_state_support.dart';
import 'support/sheet_support.dart';

WorkshopEntry _catalogEntry({
  String kind = 'pet',
  String id = 'dafeiyu',
  String version = '1.0.0',
  String zh = '大肥鱼',
  String en = 'Big Fish',
}) => WorkshopEntry.fromJson({
  'kind': kind,
  'id': id,
  'version': version,
  'minApp': '1.0.0',
  'title': {'zh': zh, 'en': en},
  'author': 'Creator',
  'license': 'CC0-1.0',
  'source': 'https://github.com/creator/$id',
  'sha256': 'a' * 64,
  'size': 1024,
  'url': '/market/workshop/$kind/$id/$version/${'a' * 64}.zip',
  'blockedVersions': <String>[],
});

class _SpyMarketEngagement extends MarketEngagementController {
  final reported = <String>[];

  @override
  MarketEngagementState build() => const MarketEngagementState(loaded: true);

  @override
  Future<void> reportInstall(String target) async {
    reported.add(target);
  }
}

class _FakeWorkshopRunner implements ImportWorkshopRunner {
  _FakeWorkshopRunner(this.states, {this.failIds = const {}});

  final Map<String, WorkshopImportItemState> states;
  final Set<String> failIds;
  final installed = <WorkshopEntry>[];

  @override
  Future<Map<String, WorkshopImportItemState>> inspect(List<SharedWorkshopItem> items) async => {
    for (final item in items) item.identity: ?states[item.identity],
  };

  @override
  Future<PluginStepOutcome> install(WorkshopEntry entry) async {
    if (failIds.contains(entry.metadata.identity)) {
      return const PluginStepOutcome.failed('模拟安装失败');
    }
    installed.add(entry);
    return const PluginStepOutcome.ok();
  }
}

Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 6; i++) {
    await tester.pump(const Duration(milliseconds: 250));
  }
}

void main() {
  group('ProfileShare workshop codec & backward compatibility', () {
    test('omits workshop key when empty and preserves wire compatibility with legacy v1', () {
      const legacy = ProfileShare(plugins: [notesPlugin]);
      final json = legacy.toJson();
      expect(json.containsKey('workshop'), isFalse);
      final decoded = decodeShareCode(encodeShareCode(legacy)) as ProfileShare;
      expect(decoded.workshop, isEmpty);
      expect(decoded.isEmpty, isFalse);
      expect(const ProfileShare().isEmpty, isTrue);
    });

    test('round-trips workshop items, deduplicates identities, and strips untrusted url/sha fields', () {
      final raw = {
        'v': 1,
        'kind': 'profile',
        'name': '我的桌搭',
        'workshop': [
          {
            'kind': 'pet',
            'id': 'dafeiyu',
            'version': '1.0.6',
            'title': '大肥鱼',
            'author': '林小满',
            'url': 'https://evil.example/payload.zip',
            'sha256': 'b' * 64,
          },
          {
            'kind': 'pet',
            'id': 'dafeiyu',
            'version': '2.0.0',
            'title': '重复条目应被去重',
          },
          {
            'kind': 'theme',
            'id': 'claude-paper',
            'title': '陶土书页',
          },
        ],
      };
      final parsed = SharePayload.fromJson(raw) as ProfileShare;
      expect(parsed.isEmpty, isFalse);
      expect(parsed.workshop.length, 2);
      expect(parsed.workshop.first.identity, 'pet/dafeiyu');
      expect(parsed.workshop.first.version, '1.0.6');
      expect(parsed.workshop.first.toJson().containsKey('url'), isFalse);
      expect(parsed.workshop.first.toJson().containsKey('sha256'), isFalse);

      final wire = encodeShareCode(parsed);
      final roundTrip = decodeShareCode(wire) as ProfileShare;
      expect(roundTrip.workshop, parsed.workshop);
      expect(roundTrip.name, '我的桌搭');
    });

    test('rejects invalid workshop kind, id, version, or more than 32 items', () {
      expect(
        () => SharedWorkshopItem.fromJson({'kind': 'wallpaper', 'id': 'abc'}),
        throwsA(isA<ShareFormatException>()),
      );
      expect(
        () => SharedWorkshopItem.fromJson({'kind': 'pet', 'id': 'BAD_ID'}),
        throwsA(isA<ShareFormatException>()),
      );
      expect(
        () => SharedWorkshopItem.fromJson({'kind': 'pet', 'id': 'good-id', 'version': 'not-semver'}),
        throwsA(isA<ShareFormatException>()),
      );
      expect(
        () => ProfileShare.fromJson({
          'v': 1,
          'kind': 'profile',
          'workshop': [
            for (var i = 0; i < 33; i++) {'kind': 'pet', 'id': 'pet-$i'},
          ],
        }),
        throwsA(isA<ShareFormatException>()),
      );
    });
  });

  group('planImport & applyImport with Workshop items and nullable engine target', () {
    test('plans and installs workshop items when no engine host is connected (target == null)', () async {
      final petEntry = _catalogEntry(kind: 'pet', id: 'dafeiyu', version: '1.0.6', zh: '大肥鱼');
      final themeEntry = _catalogEntry(kind: 'theme', id: 'claude-paper', version: '1.0.0', zh: '陶土书页');
      final compEntry = _catalogEntry(kind: 'companion', id: 'chtholly', version: '1.0.1', zh: '珂朵莉');

      const share = ProfileShare(
        name: '我的桌搭',
        plugins: [notesPlugin],
        workshop: [
          SharedWorkshopItem(kind: 'pet', id: 'dafeiyu', title: '大肥鱼'),
          SharedWorkshopItem(kind: 'theme', id: 'claude-paper', title: '陶土书页'),
          SharedWorkshopItem(kind: 'companion', id: 'chtholly', title: '珂朵莉'),
          SharedWorkshopItem(kind: 'pet', id: 'missing-pet', title: '已下架宠物'),
        ],
      );

      final workshopRunner = _FakeWorkshopRunner({
        'pet/dafeiyu': WorkshopImportItemState(entry: petEntry),
        'theme/claude-paper': WorkshopImportItemState(
          entry: themeEntry,
          installedVersion: '1.0.0',
          installedSameOrNewer: true,
        ),
        'companion/chtholly': WorkshopImportItemState(
          entry: compEntry,
          installedVersion: '1.0.0',
        ),
      });

      final plan = await planImport(share, null, net: sampleNet(), workshopRunner: workshopRunner);
      final pluginRow = plan.section(ImportSection.plugins).single;
      expect(pluginRow.kind, ChangeKind.unavailable);
      expect(pluginRow.blocked, isNotNull);

      final workshopRows = {for (final c in plan.section(ImportSection.workshop)) c.id: c};
      expect(workshopRows['workshop:pet/dafeiyu']!.kind, ChangeKind.install);
      expect(workshopRows['workshop:theme/claude-paper']!.kind, ChangeKind.unchanged);
      expect(workshopRows['workshop:companion/chtholly']!.kind, ChangeKind.upgrade);
      expect(workshopRows['workshop:pet/missing-pet']!.kind, ChangeKind.unavailable);

      expect(plan.defaultSelection, {'workshop:pet/dafeiyu', 'workshop:companion/chtholly'});

      final result = await applyImport(plan, plan.defaultSelection, workshopRunner: workshopRunner);
      expect(result.failed, 0);
      expect(result.done, 2);
      expect(result.restorePoint, isFalse);
      expect(workshopRunner.installed.map((e) => e.metadata.identity), ['pet/dafeiyu', 'companion/chtholly']);

      // Verify failure propagation for an individual Workshop item without aborting remaining items.
      final failingRunner = _FakeWorkshopRunner(
        {
          'pet/dafeiyu': WorkshopImportItemState(entry: petEntry),
          'companion/chtholly': WorkshopImportItemState(entry: compEntry),
        },
        failIds: const {'pet/dafeiyu'},
      );
      final plan2 = await planImport(share, null, net: sampleNet(), workshopRunner: failingRunner);
      final res2 = await applyImport(plan2, plan2.defaultSelection, workshopRunner: failingRunner);
      expect(res2.failed, 1);
      expect(res2.done, 1);
      expect(res2.statuses['workshop:pet/dafeiyu']?.state, ImportStepState.failed);
      expect(res2.statuses['workshop:companion/chtholly']?.state, ImportStepState.done);
    });

    test('DefaultWorkshopRunner.install triggers workshopPackageChangedProvider and reports install telemetry', () async {
      final packages = StatePackages();
      final client = StateClient();
      final repo = StateRepository(client, packages);
      final engagement = _SpyMarketEngagement();
      final changed = <(String identity, bool removed)>[];
      final container = stateContainer(
        packages: packages,
        sources: [StateSource(client, repo)],
        changed: (item, {required removed}) async => changed.add((item.receipt.identity, removed)),
        extraOverrides: [
          marketEngagementProvider.overrideWith(() => engagement),
        ],
      );
      addTearDown(container.dispose);

      final petEntry = _catalogEntry(kind: 'pet', id: 'dafeiyu', version: '1.0.6', zh: '大肥鱼');
      final outcome = await DefaultWorkshopRunner(container).install(petEntry);
      await Future<void>.delayed(Duration.zero);

      expect(outcome.ok, isTrue);
      expect(changed, [('pet/dafeiyu', false)]);
      expect(engagement.reported, ['workshop:pet/dafeiyu']);
    });
  });

  group('ShareImportSheet & showWorkshopSetupShareSheet UI', () {
    late Directory cache;
    setUp(() => cache = Directory.systemTemp.createTempSync('workshop-share-ui-'));
    tearDown(() => cache.deleteSync(recursive: true));

    testWidgets('ShareImportSheet allows installing workshop setup items even with no connected engine', (tester) async {
      usePhoneSurface(tester);
      final petEntry = _catalogEntry(kind: 'pet', id: 'dafeiyu', version: '1.0.6', zh: '大肥鱼');
      final workshopRunner = _FakeWorkshopRunner({'pet/dafeiyu': WorkshopImportItemState(entry: petEntry)});
      const share = ProfileShare(
        name: '小鱼桌搭',
        plugins: [notesPlugin],
        workshop: [SharedWorkshopItem(kind: 'pet', id: 'dafeiyu', title: '大肥鱼')],
      );

      await tester.pumpWidget(
        goldenApp(
          home: SheetHost(open: (c) => showShareImportSheet(c, share)),
          brightness: Brightness.light,
          overrides: [
            ...shareOverrides(net: sampleNet(), targets: const []),
            workshopRunnerFactoryProvider.overrideWithValue((_) => workshopRunner),
          ],
        ),
      );
      await tester.tap(find.text('open'));
      await _settle(tester);

      expect(find.text('小鱼桌搭'), findsOneWidget);
      expect(find.text('创意工坊作品'), findsOneWidget);
      expect(find.text('需要连接可安装插件的主机'), findsOneWidget);
      expect(find.text('导入 1 项'), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('share-import-primary')));
      await _settle(tester);

      expect(workshopRunner.installed.single.metadata.identity, 'pet/dafeiyu');
      expect(find.text('已导入 1 项'), findsOneWidget);
    });

    testWidgets('showWorkshopSetupShareSheet builds a decodable setup share code with workshop items and plugins', (
      tester,
    ) async {
      usePhoneSurface(tester);
      final out = RecordingShareOut(cache);
      const petItem = SharedWorkshopItem(kind: 'pet', id: 'dafeiyu', version: '1.0.6', title: '大肥鱼', author: '林小满');
      const themeItem = SharedWorkshopItem(kind: 'theme', id: 'claude-paper', version: '1.0.0', title: '陶土书页');

      await tester.pumpWidget(
        goldenApp(
          home: SheetHost(
            open: (c) => showWorkshopSetupShareSheet(
              c,
              preselected: const [petItem, themeItem],
              plugins: const [notesPlugin],
            ),
          ),
          brightness: Brightness.light,
          overrides: [
            ...shareOverrides(net: sampleNet(), out: out),
            profileExportProvider.overrideWith((ref) async => null),
          ],
        ),
      );
      await tester.tap(find.text('open'));
      await _settle(tester);

      expect(find.text('分享桌搭'), findsOneWidget);
      expect(find.text('大肥鱼'), findsOneWidget);
      expect(find.text('陶土书页'), findsOneWidget);
      expect(find.text('读书笔记'), findsOneWidget);
      expect(find.text('已选 3 项 · 可生成二维码'), findsOneWidget);

      await tester.enterText(find.byKey(const ValueKey('share-workshop-setup-name')), '海边桌搭');
      await tester.tap(find.byKey(const ValueKey('share-workshop-setup-next')));
      await _settle(tester);

      expect(find.text('海边桌搭'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('share-code-copy')));
      await tester.pump();
      final link = out.copied.single;
      final decoded = decodeShareCode(ShareLink.parse(Uri.parse(link))!.code!) as ProfileShare;
      expect(decoded.name, '海边桌搭');
      expect(decoded.workshop.map((w) => w.identity), ['pet/dafeiyu', 'theme/claude-paper']);
      expect(decoded.plugins.map((p) => p.name), ['@acme/dsh-notes']);
      // Verify JSON bytes stay compact and clean.
      expect(jsonDecode(jsonEncode(decoded.toJson()))['kind'], 'profile');
    });
  });
}
