// A screenshot tool, not a test: a room she opened as a card under her words and in her log
// (at work, a decision, done, its device away), and whom she asks by default, light and dark.
//
//   DSH_TEST_FONT_DIR=<fonts> DSH_COMPANION_HIVE_OUT=<folder> \
//     flutter test --no-pub test/companion/companion_hive_gallery_dump_test.dart

import 'dart:io';
import 'dart:ui' as ui;

import 'package:dsh_app/companion/companion_agent.dart';
import 'package:dsh_app/companion/companion_hive.dart';
import 'package:dsh_app/companion/companion_keeper.dart';
import 'package:dsh_app/companion/companion_pack.dart';
import 'package:dsh_app/l10n/gen/app_localizations.dart';
import 'package:dsh_app/state/companion_agent_state.dart';
import 'package:dsh_app/state/companion_appearance_state.dart';
import 'package:dsh_app/state/connection_state.dart';
import 'package:dsh_app/state/hive_state.dart';
import 'package:dsh_app/state/hosts_state.dart';
import 'package:dsh_app/themes/accent.dart';
import 'package:dsh_app/ui/companion/companion_backdrop.dart';
import 'package:dsh_app/ui/companion/companion_hive_helpers.dart';
import 'package:dsh_app/ui/companion/companion_log.dart';
import 'package:dsh_app/ui/companion/companion_page.dart';
import 'package:dsh_app/ui/companion/companion_stage.dart';
import 'package:dsh_app/ui/hive/hive_page.dart' show hiveClockProvider;
import 'package:dsh_app/ui/theme/app_theme.dart';
import 'package:dsh_client/dsh_client.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../hive/hive_sample.dart';
import '../support/test_fonts.dart';
import 'companion_hive_support.dart';
import 'phone_keeper_fake.dart';

final _out = Platform.environment['DSH_COMPANION_HIVE_OUT'];

const _pc = HostRef.ssh('pc');

CompanionHiveRoom _kept(String id, String title, List<String> agents, {HostRef host = _pc, bool finished = false}) =>
    CompanionHiveRoom(
      id: id,
      host: host,
      device: host == _pc ? '书房电脑' : 'MacBook',
      title: title,
      agents: [for (final agent in agents) (agent: agent, name: agent)],
      last: hiveNow,
      source: 'line-$id',
      finished: finished,
    );

class _Hive extends CompanionHive {
  @override
  CompanionHiveState build() => CompanionHiveState(
    rooms: [
      _kept('r1', '登录重构', ['claude', 'codex', 'dsh']),
      _kept('r2', '发版检查', ['dsh', 'acp:agy']),
      _kept('r3', '更新说明', ['claude', 'codex'], finished: true),
      _kept('r4', '整理截图', ['claude', 'codex'], host: const HostRef.ssh('mac')),
    ],
  );

  void speakOf(String room) => state = CompanionHiveState(rooms: state.rooms, card: (room: room, at: 1));
}

List<HiveSource> _devices() {
  final [phone, pc] = hiveSample();
  final done = TestRoom('r3', '更新说明', ['claude', 'codex'], () => DateTime.fromMillisecondsSinceEpoch(hiveNow))
    ..say('you', '写更新说明')
    ..add('t1', '写草稿')
    ..add('t2', '核对改动')
    ..take('claude', 't1')
    ..finish('claude', 't1', '写好了')
    ..take('codex', 't2')
    ..finish('codex', 't2', '都对得上')
    ..say('claude', '更新说明写好了，放在 CHANGELOG.md。', to: ['you']);
  return [
    phone,
    HiveSource(
      host: pc.host,
      name: pc.name,
      phone: false,
      watch: pc.watch,
      view: HiveHostView(
        id: 'pc',
        name: 'pc',
        agents: pc.view.agents,
        sessions: pc.view.sessions,
        rooms: {...pc.view.rooms, 'r3': done.log},
        talk: const [],
      ),
    ),
  ];
}

/// Where her model would stand.
class _StandIn extends StatelessWidget {
  const _StandIn();

  @override
  Widget build(BuildContext context) => const Align(
    alignment: Alignment(0, -0.35),
    child: SizedBox(
      width: 150,
      height: 340,
      child: DecoratedBox(
        decoration: BoxDecoration(color: Color(0x33FFFFFF), borderRadius: BorderRadius.all(Radius.circular(75))),
      ),
    ),
  );
}

void main() {
  group('companion hive gallery', skip: _out == null ? 'set DSH_COMPANION_HIVE_OUT=<folder>' : false, () {
    setUpAll(() async {
      await loadTestFonts();
      Directory(_out!).createSync(recursive: true);
    });

    for (final brightness in Brightness.values) {
      final appearance = CompanionAppearance(
        brightness: brightness == Brightness.dark ? CompanionBrightness.dark : CompanionBrightness.light,
      );
      final base = brightness == Brightness.dark ? buildDarkTheme() : buildLightTheme();
      final theme = withTestFonts(base.copyWith(textTheme: base.textTheme.apply(fontFamilyFallback: const [cjkFamily])));
      final shot = GlobalKey();

      Future<void> settle(WidgetTester tester, [int rounds = 8]) async {
        for (var i = 0; i < rounds; i++) {
          await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
          await tester.pump(const Duration(milliseconds: 100));
        }
      }

      Future<void> dump(WidgetTester tester, String name) async {
        await tester.runAsync(() async {
          for (final element in find.byType(Image).evaluate().toList()) {
            await precacheImage((element.widget as Image).image, element);
          }
        });
        await settle(tester, 3);
        final boundary = shot.currentContext!.findRenderObject()! as RenderRepaintBoundary;
        await tester.runAsync(() async {
          final image = await boundary.toImage(pixelRatio: 2);
          final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
          image.dispose();
          await File('$_out/$name-${brightness.name}.png').writeAsBytes(bytes!.buffer.asUint8List(), flush: true);
        });
        expect(tester.takeException(), isNull);
      }

      Future<void> open(WidgetTester tester, Widget home) async {
        tester.view.physicalSize = const Size(390 * 2, 844 * 2);
        tester.view.devicePixelRatio = 2;
        addTearDown(tester.view.reset);
        SharedPreferences.setMockInitialValues({
          'companion_touch_hint_done': true,
          'companion_home_hint_done': true,
          'companion_initiative_enabled': true,
          'companion_hive_helpers': ['claude', 'codex', 'acp:gemini'],
        });
        await tester.pumpWidget(
          RepaintBoundary(
            key: shot,
            child: ProviderScope(
              overrides: [
                activeConnectionProvider.overrideWithValue(const AsyncData<HostConnection?>(null)),
                companionPhoneKeeperProvider.overrideWithValue((_) => FakePhoneKeeper()),
                companionAppearanceProvider.overrideWith(() => _Appearance(appearance)),
                companionHiveProvider.overrideWith(_Hive.new),
                hiveSourcesProvider.overrideWithValue(_devices()),
                hiveClockProvider.overrideWithValue(() => hiveNow),
              ],
              child: MaterialApp(
                debugShowCheckedModeBanner: false,
                theme: theme,
                localizationsDelegates: L10n.localizationsDelegates,
                supportedLocales: L10n.supportedLocales,
                locale: const Locale('zh'),
                home: home,
              ),
            ),
          ),
        );
      }

      testWidgets('on her stage ${brightness.name}', (tester) async {
        final root = Directory.systemTemp.createTempSync('companion-hive-gallery');
        for (final (path, text) in [
          ('pack/runtime/live2dcubismcore.min.js', 'core'),
          ('pack/character/index.json', '[]'),
          ('pack/character/character.json', '{"name":"鲸鱼娘"}'),
        ]) {
          File('${root.path}/$path')
            ..createSync(recursive: true)
            ..writeAsStringSync(text);
        }
        CompanionStageEvents? events;
        await open(
          tester,
          CompanionPage(
            storeOverride: CompanionPackStore(root),
            sections: true,
            stageBuilder: (controller, e) {
              events = e;
              return const _StandIn();
            },
          ),
        );
        for (var i = 0; i < 100 && events == null; i++) {
          await settle(tester);
        }
        tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
        events!.onReady();
        await settle(tester, 30);
        final container = ProviderScope.containerOf(tester.element(find.byType(CompanionPage)));
        final hive = container.read(companionHiveProvider.notifier) as _Hive;
        for (final (room, name, line) in [
          ('r1', '1-working', '好，我让 Claude 和 Codex 去修了，做完叫你。'),
          ('r2', '2-decision', '发版那边问你：这次签名用正式密钥，还是测试密钥？'),
          ('r3', '3-done', '更新说明写好啦，就放在 CHANGELOG 里，去看看？'),
          ('r4', '4-away', 'MacBook 现在没连上，等它回来我再去问问。'),
        ]) {
          await tester.pump(const Duration(seconds: 14));
          await settle(tester);
          final telling = container
              .read(companionAgentProvider)
              .tell((id: room, text: line, note: line, emotion: 'calm'));
          await settle(tester);
          expect(await telling, isTrue);
          hive.speakOf(room);
          await settle(tester, 14);
          await dump(tester, name);
        }
        await tester.tap(find.text('她').last);
        await settle(tester, 12);
        await tester.scrollUntilVisible(
          find.byKey(const ValueKey('companion-helpers')),
          200,
          scrollable: find.byType(Scrollable).last,
        );
        await settle(tester, 4);
        await dump(tester, '6-setting');
        await tester.pumpWidget(const SizedBox());
        await tester.pump(const Duration(seconds: 20));
      });

      testWidgets('in her log ${brightness.name}', (tester) async {
        final room = companionRoomTheme(
          appearance: appearance,
          appAccent: AppAccent.mist,
          platformBrightness: brightness,
          blur: false,
          fluid: false,
        );
        await open(
          tester,
          Theme(
            data: room,
            child: Scaffold(
              body: CompanionLog(
                name: '鲸鱼娘',
                layout: CompanionLogLayout.half,
                halfTop: 0.06,
                onClose: () {},
                entries: const [
                  CompanionLogEntry.you('让电脑上的 Claude 和 Codex 把登录修了，好了叫我'),
                  CompanionLogEntry.her('好，我拉了个群，他们已经开始了。'),
                  CompanionLogEntry.room('r1'),
                  CompanionLogEntry.you('发版前也帮我过一遍'),
                  CompanionLogEntry.her('交给 DSH 和 Antigravity 了。'),
                  CompanionLogEntry.room('r2'),
                  CompanionLogEntry.room('r3'),
                  CompanionLogEntry.room('r4'),
                ],
              ),
            ),
          ),
        );
        await settle(tester, 14);
        await dump(tester, '5-log');
      });

      testWidgets('whom she asks ${brightness.name}', (tester) async {
        await open(tester, const Scaffold(body: SizedBox.expand()));
        showCompanionHelpersSheet(tester.element(find.byType(Scaffold)));
        await settle(tester, 14);
        await dump(tester, '7-helpers');
      });
    }
  });
}

class _Appearance extends CompanionAppearanceController {
  _Appearance(this._look);
  final CompanionAppearance _look;
  @override
  CompanionAppearance build() => _look;
}
