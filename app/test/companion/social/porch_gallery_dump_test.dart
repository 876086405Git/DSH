// A screenshot tool, not a test: renders 门廊 (the porch page, its postcard,
// packing, pairing and pace sheets, and the room with her away) to PNGs in
// light and dark, so the porch can be judged by eye on a machine with no phone.
//
// Skipped unless DSH_PORCH_GALLERY_OUT names the output folder:
//
//   DSH_TEST_FONT_DIR=<fonts> DSH_PORCH_GALLERY_OUT=<folder> \
//     flutter test test/companion/social/porch_gallery_dump_test.dart

import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:dsh_app/companion/companion_appearance.dart';
import 'package:dsh_app/companion/companion_keeper.dart';
import 'package:dsh_app/companion/companion_pack.dart';
import 'package:dsh_app/companion/social/social_models.dart';
import 'package:dsh_app/l10n/gen/app_localizations.dart';
import 'package:dsh_app/state/connection_state.dart';
import 'package:dsh_app/themes/accent.dart';
import 'package:dsh_app/ui/companion/companion_backdrop.dart';
import 'package:dsh_app/ui/companion/companion_page.dart';
import 'package:dsh_app/ui/companion/social/porch_page.dart';
import 'package:dsh_app/ui/companion/companion_stage.dart';
import 'package:dsh_app/ui/remote/pairing_page.dart';
import 'package:dsh_app/ui/theme/app_theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../support/test_fonts.dart';
import '../phone_keeper_fake.dart';
import 'social_fakes.dart';

final _outDir = Platform.environment['DSH_PORCH_GALLERY_OUT'];

class _StandIn extends StatelessWidget {
  const _StandIn();

  @override
  Widget build(BuildContext context) => const DecoratedBox(
    decoration: BoxDecoration(
      gradient: LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: [Color(0xFF1B4E7E), Color(0xFF0D2F55), Color(0xFF09223F)],
      ),
    ),
    child: Align(
      alignment: Alignment(0, 0.1),
      child: SizedBox(
        width: 180,
        height: 420,
        child: DecoratedBox(
          decoration: BoxDecoration(color: Color(0x33FFFFFF), borderRadius: BorderRadius.all(Radius.circular(90))),
        ),
      ),
    ),
  );
}

Future<void> _dump(WidgetTester tester, GlobalKey shot, String name) async {
  final boundary = shot.currentContext!.findRenderObject()! as RenderRepaintBoundary;
  await tester.runAsync(() async {
    final image = await boundary.toImage(pixelRatio: 2);
    final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
    image.dispose();
    await File('$_outDir/$name').writeAsBytes(bytes!.buffer.asUint8List(), flush: true);
  });
}

Future<void> _settle(WidgetTester tester, [int rounds = 6]) async {
  for (var i = 0; i < rounds; i++) {
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 40)));
    await tester.pump(const Duration(milliseconds: 120));
  }
}

Future<GlobalKey> _room(
  WidgetTester tester,
  Directory root, {
  required CompanionSocialState social,
  required bool light,
}) async {
  SharedPreferences.setMockInitialValues({
    'companion_touch_hint_done': true,
    'companion_home_hint_done': true,
    if (light)
      'companion_room_appearance_v1': jsonEncode(
        const CompanionAppearance(brightness: CompanionBrightness.light).toJson(),
      ),
  });
  final shot = GlobalKey();
  CompanionStageEvents? events;
  final base = buildDarkTheme();
  await tester.pumpWidget(
    RepaintBoundary(
      key: shot,
      child: ProviderScope(
        overrides: [
          activeConnectionProvider.overrideWithValue(const AsyncData<HostConnection?>(null)),
          companionPhoneKeeperProvider.overrideWithValue((_) => FakePhoneKeeper()),
          companionSocialProvider.overrideWith(() => FakeSocialController(social)),
          oceanPulseProvider.overrideWith((ref) => Stream.value(const OceanPulse(online: 128, today: 1024))),
          pairingScannerProvider.overrideWithValue(
            (context, onCode) => const ColoredBox(color: Color(0xFF1C2430), child: SizedBox.expand()),
          ),
        ],
        child: MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: withTestFonts(base.copyWith(textTheme: base.textTheme.apply(fontFamilyFallback: const [cjkFamily]))),
          localizationsDelegates: L10n.localizationsDelegates,
          supportedLocales: L10n.supportedLocales,
          locale: const Locale('zh'),
          home: CompanionPage(
            storeOverride: CompanionPackStore(root),
            sections: true,
            stageBuilder: (controller, e) {
              events = e;
              return const _StandIn();
            },
          ),
        ),
      ),
    ),
  );
  for (var i = 0; i < 100 && events == null; i++) {
    await _settle(tester);
  }
  events!.onReady();
  await _settle(tester, 20);
  return shot;
}

/// The porch page alone, under the room's own theme with the test fonts
/// mapped onto it (the whole room builds its theme itself, so its buttons
/// would fall to the test engine's box font).
Future<GlobalKey> _porch(
  WidgetTester tester, {
  required CompanionSocialState social,
  required bool light,
  FakeSocialController? controller,
}) async {
  SharedPreferences.setMockInitialValues({});
  final appearance = CompanionAppearance(brightness: light ? CompanionBrightness.light : CompanionBrightness.dark);
  final room = companionRoomTheme(
    appearance: appearance,
    appAccent: AppAccent.mist,
    platformBrightness: light ? Brightness.light : Brightness.dark,
    blur: true,
    fluid: false,
  );
  final shot = GlobalKey();
  await tester.pumpWidget(
    RepaintBoundary(
      key: shot,
      child: ProviderScope(
        overrides: [
          companionSocialProvider.overrideWith(() => controller ?? FakeSocialController(social)),
          oceanPulseProvider.overrideWith((ref) => Stream.value(const OceanPulse(online: 128, today: 1024))),
          pairingScannerProvider.overrideWithValue(
            (context, onCode) => const ColoredBox(color: Color(0xFF1C2430), child: SizedBox.expand()),
          ),
        ],
        child: MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: withTestFonts(room.copyWith(textTheme: room.textTheme.apply(fontFamilyFallback: const [cjkFamily]))),
          localizationsDelegates: L10n.localizationsDelegates,
          supportedLocales: L10n.supportedLocales,
          locale: const Locale('zh'),
          home: Scaffold(
            body: CompanionRoomBackdrop(
              appearance: appearance,
              forSubpage: true,
              child: const PorchPage(herName: '鲸鱼娘'),
            ),
          ),
        ),
      ),
    ),
  );
  await _settle(tester, 12);
  return shot;
}

Future<void> _openPorch(WidgetTester tester) async {
  await tester.tap(find.text('门廊').last);
  await _settle(tester, 12);
}

Future<void> _closeSheet(WidgetTester tester) async {
  await tester.tapAt(const Offset(200, 40));
  await _settle(tester, 8);
}

void main() {
  group('porch gallery', skip: _outDir == null ? 'set DSH_PORCH_GALLERY_OUT=<folder>' : false, () {
    late Directory root;

    setUpAll(() async {
      await loadTestFonts();
      Directory(_outDir!).createSync(recursive: true);
    });
    setUp(() {
      root = Directory.systemTemp.createTempSync('porch-gallery');
      Directory('${root.path}/pack/runtime').createSync(recursive: true);
      Directory('${root.path}/pack/character').createSync(recursive: true);
      File('${root.path}/pack/runtime/live2dcubismcore.min.js').writeAsStringSync('core');
      File('${root.path}/pack/character/index.json').writeAsStringSync('[]');
      File('${root.path}/pack/character/character.json').writeAsStringSync('{"name":"鲸鱼娘"}');
    });

    for (final light in [false, true]) {
      final mode = light ? 'light' : 'dark';

      testWidgets('porch $mode', (tester) async {
        tester.view.physicalSize = const Size(390 * 2, 844 * 2);
        tester.view.devicePixelRatio = 2;
        addTearDown(tester.view.reset);
        final shot = await _porch(tester, social: sampleSocialState(), light: light);
        await _dump(tester, shot, 'porch-$mode.png');
        await tester.drag(find.byType(CustomScrollView).last, const Offset(0, -560));
        await _settle(tester, 6);
        await _dump(tester, shot, 'porch-$mode-2.png');
        await tester.drag(find.byType(CustomScrollView).last, const Offset(0, -900));
        await _settle(tester, 6);
        await _dump(tester, shot, 'porch-$mode-3.png');

        await tester.drag(find.byType(CustomScrollView).last, const Offset(0, 1600));
        await _settle(tester, 6);
        await tester.tap(find.text('小汐 来串门了'));
        await _settle(tester, 12);
        await _dump(tester, shot, 'postcard-$mode.png');
        await tester.tap(find.textContaining('翻看它俩的对话'));
        await _settle(tester, 10);
        await tester.drag(find.byType(SingleChildScrollView).last, const Offset(0, -500));
        await _settle(tester, 6);
        await _dump(tester, shot, 'postcard-$mode-open.png');
        await _closeSheet(tester);

        await tester.drag(find.byType(CustomScrollView).last, const Offset(0, -560));
        await _settle(tester, 6);
        await tester.tap(find.text('串门').first);
        await _settle(tester, 12);
        await _dump(tester, shot, 'visit-$mode.png');
        await _closeSheet(tester);

        await tester.tap(find.text('结契新邻居'));
        await _settle(tester, 12);
        await tester.tap(find.text('我的结契码'));
        await _settle(tester, 12);
        await _dump(tester, shot, 'pair-$mode.png');
        await _closeSheet(tester);

        await tester.tap(find.text('串门节奏'));
        await _settle(tester, 12);
        await _dump(tester, shot, 'pace-$mode.png');
        await _closeSheet(tester);

        await tester.tap(find.text('小汐').first);
        await _settle(tester, 12);
        await _dump(tester, shot, 'neighbor-$mode.png');

        await tester.pumpWidget(const SizedBox());
        await tester.pump(const Duration(seconds: 10));
      });

      testWidgets('pending $mode', (tester) async {
        tester.view.physicalSize = const Size(390 * 2, 844 * 2);
        tester.view.devicePixelRatio = 2;
        addTearDown(tester.view.reset);
        final social = sampleSocialState(
          pendingPairs: [
            SocialPendingPair(card: sampleStrangers[1], sentAt: DateTime(2026, 12, 9, 9)),
            SocialPendingPair(
              card: sampleStrangers[0],
              sentAt: DateTime(2026, 12, 8, 21),
              refused: SocialFailure.inviteExpired,
            ),
          ],
        );
        final fake = FakeSocialController(social);
        final shot = await _porch(tester, social: social, light: light, controller: fake);
        await tester.drag(find.byType(CustomScrollView).last, const Offset(0, -560));
        await _settle(tester, 6);
        await _dump(tester, shot, 'pending-rows-$mode.png');

        await tester.tap(find.text('结契新邻居'));
        await _settle(tester, 12);
        await tester.enterText(find.byType(TextField).last, 'https://go.chimneys.ai/f#v1.sample');
        await tester.tap(find.widgetWithText(FilledButton, '结契'));
        await _settle(tester, 12);
        await _dump(tester, shot, 'pair-waiting-$mode.png');
        fake.refuse(sampleStrangers[0].fishId, SocialFailure.inviteExpired);
        await _settle(tester, 12);
        await _dump(tester, shot, 'pair-refused-$mode.png');

        await tester.pumpWidget(const SizedBox());
        await tester.pump(const Duration(seconds: 10));
      });

      testWidgets('many neighbors $mode', (tester) async {
        tester.view.physicalSize = const Size(390 * 2, 844 * 2);
        tester.view.devicePixelRatio = 2;
        addTearDown(tester.view.reset);
        final social = CompanionSocialState(
          ready: true,
          card: sampleMyCard,
          postcards: samplePostcards,
          neighbors: [
            ...sampleNeighbors,
            for (final (i, name) in ['海盐', '珊瑚', '小雾', '石榴'].indexed)
              SocialNeighbor(
                card: SocialCard(fishId: 'f$i', fishName: name, ownerAlias: '阿$name', publicPersona: '喜欢在礁石边打盹。'),
                pairedAt: DateTime(2026, 12, 9),
              ),
          ],
        );
        final fake = FakeSocialController(social);
        final shot = await _porch(tester, social: social, light: light, controller: fake);
        await fake.setPinned('f1', pinned: true);
        await fake.setPinned(sampleNeighbors.last.card.fishId, pinned: true);
        await _settle(tester, 6);
        await tester.drag(find.byType(CustomScrollView).last, const Offset(0, -560));
        await _settle(tester, 6);
        await _dump(tester, shot, 'neighbors-many-$mode.png');
        await tester.enterText(find.byType(TextField).first, '阿珊');
        await _settle(tester, 6);
        await _dump(tester, shot, 'neighbors-search-$mode.png');
        await tester.enterText(find.byType(TextField).first, '没有这个人');
        await _settle(tester, 6);
        await _dump(tester, shot, 'neighbors-search-empty-$mode.png');
        await tester.enterText(find.byType(TextField).first, '');
        await _settle(tester, 6);

        await tester.ensureVisible(find.text('结契新邻居'));
        await _settle(tester, 6);
        await tester.tap(find.text('结契新邻居'));
        await _settle(tester, 12);
        await tester.tap(find.text('我的结契码'));
        await _settle(tester, 12);
        fake
          ..arrive(sampleStrangers[0])
          ..arrive(sampleStrangers[1]);
        await _settle(tester, 12);
        await _dump(tester, shot, 'pair-code-arrivals-$mode.png');

        await tester.pumpWidget(const SizedBox());
        await tester.pump(const Duration(seconds: 10));
      });

      testWidgets('empty card fields $mode', (tester) async {
        tester.view.physicalSize = const Size(390 * 2, 844 * 2);
        tester.view.devicePixelRatio = 2;
        addTearDown(tester.view.reset);
        final social = CompanionSocialState(
          ready: true,
          card: sampleMyCard.copyWith(tags: const [], greetingLine: ''),
          postcards: samplePostcards,
          neighbors: sampleNeighbors,
        );
        final shot = await _porch(tester, social: social, light: light, controller: FakeSocialController(social));
        await _settle(tester, 6);
        await _dump(tester, shot, 'card-empty-fields-$mode.png');
        await tester.pumpWidget(const SizedBox());
        await tester.pump(const Duration(seconds: 10));
      });

      testWidgets('live visit $mode', (tester) async {
        tester.view.physicalSize = const Size(390 * 2, 844 * 2);
        tester.view.devicePixelRatio = 2;
        addTearDown(tester.view.reset);
        final social = CompanionSocialState(
          ready: true,
          card: sampleMyCard,
          postcards: samplePostcards,
          neighbors: sampleNeighbors,
          outing: SocialOuting(neighbor: sampleNeighbors.first, gift: VisitGift.tea, startedAt: DateTime(2026, 12, 9, 15)),
        );
        final fake = FakeSocialController(social);
        final shot = await _porch(tester, social: social, light: light, controller: fake);
        fake.converse(const [
          VisitLine(VisitSpeaker.guest, '我带了点茶来，你家的灯好暖。'),
          VisitLine(VisitSpeaker.host, '快进来坐，刚好烧了水。窗边那张椅子最软。'),
          VisitLine(VisitSpeaker.guest, '你窗台上那盆是什么？叶子好香。'),
        ], waiting: true);
        await _settle(tester, 12);
        await _dump(tester, shot, 'visit-live-$mode.png');
        fake.stall();
        await _settle(tester, 6);
        await _dump(tester, shot, 'visit-stalled-$mode.png');
        await tester.dragUntilVisible(
          find.text('串门时可以聊起你们的事'),
          find.byType(CustomScrollView).last,
          const Offset(0, -300),
        );
        await _settle(tester, 6);
        await _dump(tester, shot, 'visit-settings-$mode.png');
        await tester.pumpWidget(const SizedBox());
        await tester.pump(const Duration(seconds: 10));
      });

      testWidgets('first visit $mode', (tester) async {
        tester.view.physicalSize = const Size(390 * 2, 844 * 2);
        tester.view.devicePixelRatio = 2;
        addTearDown(tester.view.reset);
        final shot = await _porch(tester, social: sampleSocialState(published: false, empty: true), light: light);
        await _dump(tester, shot, 'draft-$mode.png');
        await tester.pumpWidget(const SizedBox());
        await tester.pump(const Duration(seconds: 10));
      });

      testWidgets('away $mode', (tester) async {
        tester.view.physicalSize = const Size(390 * 2, 844 * 2);
        tester.view.devicePixelRatio = 2;
        addTearDown(tester.view.reset);
        final outing = SocialOuting(
          neighbor: sampleNeighbors.first,
          gift: VisitGift.tea,
          startedAt: DateTime(2026, 12, 9, 15),
        );
        final shot = await _room(
          tester,
          root,
          social: sampleSocialState(outing: outing),
          light: light,
        );
        await _dump(tester, shot, 'room-away-$mode.png');
        await _openPorch(tester);
        await _dump(tester, shot, 'room-porch-$mode.png');
        await tester.pumpWidget(const SizedBox());
        await tester.pump(const Duration(seconds: 10));
      });

      testWidgets('homecoming $mode', (tester) async {
        tester.view.physicalSize = const Size(390 * 2, 844 * 2);
        tester.view.devicePixelRatio = 2;
        addTearDown(tester.view.reset);
        final shot = await _room(
          tester,
          root,
          social: sampleSocialState(homecoming: samplePostcards[1]),
          light: light,
        );
        await _settle(tester, 6);
        await _dump(tester, shot, 'room-home-$mode.png');
        await tester.pumpWidget(const SizedBox());
        await tester.pump(const Duration(seconds: 10));
      });
    }
  });
}
