// A screenshot tool, not a test: the hive, its panel and a room over an hour of sample
// work (hive_sample.dart), light and dark, as PNGs to be judged by eye.
//
//   DSH_TEST_FONT_DIR=<fonts> DSH_HIVE_GALLERY_OUT=<folder> \
//     flutter test --no-pub test/hive/hive_gallery_dump_test.dart

import 'dart:io';
import 'dart:ui' as ui;

import 'package:dsh_app/state/agent_backend_state.dart' show agentNewChatCwdProvider;
import 'package:dsh_app/state/agent_known_state.dart';
import 'package:dsh_app/state/hive_state.dart';
import 'package:dsh_app/ui/common/side_insets.dart';
import 'package:dsh_app/ui/hive/hive_bits.dart';
import 'package:dsh_app/ui/hive/hive_map.dart';
import 'package:dsh_app/ui/hive/hive_page.dart';
import 'package:dsh_app/ui/hive/hive_recipient.dart';
import 'package:dsh_app/ui/hive/hive_timeline.dart';
import 'package:dsh_app/ui/hive/room_page.dart';
import 'package:dsh_app/ui/hive/second_look_sheet.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../chat/support/harness.dart';
import 'hive_sample.dart';

final _out = Platform.environment['DSH_HIVE_GALLERY_OUT'];

class _More extends Notifier<int> {
  @override
  int build() => 0;

  void tell() => state++;
}

class _Known extends KnownAgents {
  @override
  List<KnownAgent> build() => const [
    KnownAgent(id: 'claude', label: 'Claude Code'),
    KnownAgent(id: 'codex', label: 'Codex'),
    KnownAgent(id: 'acp:agy', label: 'Antigravity'),
  ];
}

/// How much more has happened since the page opened.
final _more = NotifierProvider<_More, int>(_More.new);

void main() {
  group('hive gallery', skip: _out == null ? 'set DSH_HIVE_GALLERY_OUT=<folder> to render the PNGs' : false, () {
    setUpAll(() async {
      await loadTestFonts();
      Directory(_out!).createSync(recursive: true);
    });

    for (final brightness in Brightness.values) {
      void shot(
        String name,
        Widget home, {
        bool quiet = false,
        List<HiveSource> Function()? sources,
        Future<void> Function(WidgetTester tester)? act,
      }) {
        testWidgets('$name ${brightness.name}', (tester) async {
          usePhoneView(tester);
          mockClipboard(tester);
          final key = GlobalKey();
          await tester.pumpWidget(
            RepaintBoundary(
              key: key,
              child: ProviderScope(
                overrides: [
                  hiveSourcesProvider.overrideWith(
                    (ref) => sources?.call() ?? hiveSample(quiet: quiet, more: ref.watch(_more)),
                  ),
                  knownAgentsProvider.overrideWith(_Known.new),
                  hiveClockProvider.overrideWithValue(() => hiveNow),
                  agentNewChatCwdProvider.overrideWithValue('/work/dsh-app'),
                ],
                child: MaterialApp(
                  debugShowCheckedModeBanner: false,
                  theme: testTheme(brightness),
                  locale: const Locale('zh', 'CN'),
                  supportedLocales: const [Locale('zh', 'CN'), Locale('en')],
                  localizationsDelegates: GlobalMaterialLocalizations.delegates,
                  builder: (context, child) => MirroredSideInsets(child: child!),
                  home: home,
                ),
              ),
            ),
          );
          await pumpFrames(tester, 12);
          await tester.runAsync(() async {
            for (final element in find.byType(Image).evaluate().toList()) {
              await precacheImage((element.widget as Image).image, element);
            }
          });
          await pumpFrames(tester, 30);
          await act?.call(tester);
          final boundary = key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
          await tester.runAsync(() async {
            final image = await boundary.toImage(pixelRatio: 2);
            final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
            image.dispose();
            await File('$_out/$name-${brightness.name}.png').writeAsBytes(bytes!.buffer.asUint8List(), flush: true);
          });
          expect(tester.takeException(), isNull);
        });
      }

      Future<void> run(WidgetTester tester, int milliseconds) async {
        for (var passed = 0; passed < milliseconds; passed += 16) {
          await tester.pump(const Duration(milliseconds: 16));
        }
      }

      Future<void> tell(WidgetTester tester) async =>
          ProviderScope.containerOf(tester.element(find.byType(HiveMap))).read(_more.notifier).tell();

      shot('1-hive', const HivePage());
      shot('1-hive-quiet', const HivePage(), quiet: true);
      shot(
        '2-flying',
        const HivePage(),
        act: (tester) async {
          await tell(tester);
          await run(tester, 620);
        },
      );
      shot(
        '2-arrived',
        const HivePage(),
        act: (tester) async {
          await tell(tester);
          await tell(tester);
          await run(tester, 1500);
        },
      );
      shot(
        '3-agent',
        const HivePage(),
        act: (tester) async {
          final context = tester.element(find.byType(HiveMap));
          final map = context.widget as HiveMap;
          map.onPick!(map.model.cells.values.firstWhere((cell) => cell.agent == 'codex').id);
          await run(tester, 900);
        },
      );
      shot(
        '3-device',
        const HivePage(),
        act: (tester) async {
          await tester.tap(find.text('书房电脑'));
          await run(tester, 900);
        },
      );
      shot('7-each', const RoomPage(room: 'r7'), sources: hiveSampleEach);
      shot('7-each-over', const RoomPage(room: 'r7'), sources: () => hiveSampleEach(over: true));
      shot('8-across', const HivePage(), sources: hiveSampleAcross);
      shot('8-across-room', const RoomPage(room: 'r9'), sources: hiveSampleAcross);
      shot('8-across-away', const RoomPage(room: 'r9'), sources: () => hiveSampleAcross(away: true));
      shot(
        '8-across-device',
        const HivePage(),
        sources: hiveSampleAcross,
        act: (tester) async {
          await tester.tap(find.text('书房电脑'));
          await run(tester, 900);
        },
      );
      shot(
        '8-across-new',
        const HivePage(),
        sources: hiveSampleAcross,
        act: (tester) async {
          await tester.tap(find.byTooltip('拉一个群'));
          await run(tester, 900);
          await tester.tap(find.text('各想各的'));
          await tester.tap(find.text('DSH').last);
          await run(tester, 900);
        },
      );
      shot(
        '9-look',
        Builder(
          builder: (context) => Scaffold(
            body: Center(
              child: TextButton(
                onPressed: () => showSecondLookSheet(context, self: 'claude'),
                child: const Text('open'),
              ),
            ),
          ),
        ),
        act: (tester) async {
          await tester.tap(find.text('open'));
          await run(tester, 900);
        },
      );
      shot(
        '4-past',
        const HivePage(),
        act: (tester) async {
          final bar = tester.getRect(find.byType(HiveTimeline));
          final drag = await tester.startGesture(Offset(bar.left + 200, bar.bottom - 20));
          await drag.moveTo(Offset(bar.left + 110, bar.bottom - 20));
          await drag.moveTo(Offset(bar.left + 85, bar.bottom - 20));
          await run(tester, 600);
          await drag.cancel();
          await run(tester, 300);
          addTearDown(() {});
        },
      );
      shot(
        '1-hive-below',
        const HivePage(),
        act: (tester) async {
          await tester.drag(find.byType(HiveTimeline), const Offset(0, -560));
          await run(tester, 900);
        },
      );
      shot('5-room', const RoomPage(room: 'r1'));
      shot('5-room-named', const RoomPage(room: 'r1'), sources: () => hiveSample(named: true));
      shot('1-hive-named', const HivePage(), sources: () => hiveSample(named: true));
      shot('10-ask-hive', const HivePage(), sources: () => hiveSample(asking: true));
      shot('10-ask-room', const RoomPage(room: 'r1'), sources: () => hiveSample(asking: true));
      shot(
        '5-room-task',
        const RoomPage(room: 'r1'),
        act: (tester) async {
          // Folded, the first tap lays the cards out.
          await tester.tap(find.text('2/5'), warnIfMissed: false);
          await run(tester, 900);
          await tester.tap(find.text('2/5'));
          await run(tester, 600);
          await tester.tap(find.text('补登录测试').first);
          await run(tester, 600);
        },
      );
      shot(
        '5-room-whole',
        const RoomPage(room: 'r1'),
        act: (tester) async {
          await tester.tap(find.textContaining('看原文').first);
          await run(tester, 600);
        },
      );
      shot(
        '5-room-board',
        const RoomPage(room: 'r1'),
        act: (tester) async {
          // Folded, the first tap lays the cards out.
          await tester.tap(find.text('2/5'), warnIfMissed: false);
          await run(tester, 900);
          await tester.tap(find.text('2/5'));
          await run(tester, 600);
        },
      );
      shot(
        '5-room-live',
        const RoomPage(room: 'r1'),
        act: (tester) async {
          await tester.tap(find.text('2/5'), warnIfMissed: false);
          await run(tester, 900);
          await tester.tap(find.text('编辑 login_test.dart'));
          await run(tester, 600);
        },
      );
      shot(
        '5-room-to',
        const RoomPage(room: 'r1'),
        act: (tester) async {
          // Held, and slid along the dial to Codex.
          final key = tester.getCenter(find.byType(HiveDial));
          final finger = await tester.startGesture(key);
          await run(tester, 800);
          await finger.moveTo(tester.getCenter(find.bySemanticsLabel('Codex').last));
          await run(tester, 400);
        },
      );
      shot('5-room-plus', const RoomPage(room: 'r1'), sources: hiveSampleFiles);
      shot(
        '5-room-side',
        const RoomPage(room: 'r1'),
        sources: hiveSampleFiles,
        act: (tester) async {
          // Pulled to the left, from the middle of the page.
          final finger = await tester.startGesture(const Offset(300, 400));
          for (var i = 0; i < 12; i++) {
            await finger.moveBy(const Offset(-16, 0));
            await tester.pump(const Duration(milliseconds: 16));
          }
          await finger.up();
          await run(tester, 900);
        },
      );
      shot(
        '5-room-side-below',
        const RoomPage(room: 'r1'),
        sources: hiveSampleFiles,
        act: (tester) async {
          final finger = await tester.startGesture(const Offset(300, 400));
          for (var i = 0; i < 12; i++) {
            await finger.moveBy(const Offset(-16, 0));
            await tester.pump(const Duration(milliseconds: 16));
          }
          await finger.up();
          await run(tester, 900);
          await tester.drag(find.text('成员'), const Offset(0, -640));
          await run(tester, 900);
        },
      );
      shot(
        '6-question-side',
        const RoomPage(room: 'r2'),
        act: (tester) async {
          final finger = await tester.startGesture(const Offset(300, 400));
          for (var i = 0; i < 12; i++) {
            await finger.moveBy(const Offset(-16, 0));
            await tester.pump(const Duration(milliseconds: 16));
          }
          await finger.up();
          await run(tester, 900);
        },
      );
      shot('6-question', const RoomPage(room: 'r2'));
      shot(
        '7-new',
        const HivePage(),
        act: (tester) async {
          await tester.tap(find.byTooltip('拉一个群'));
          await run(tester, 900);
          expect(find.byType(HiveKey), findsWidgets);
        },
      );
      shot(
        '7-new-first',
        const HivePage(),
        act: (tester) async {
          await tester.tap(find.byTooltip('拉一个群'));
          await run(tester, 900);
          final codex = find.descendant(of: find.byKey(const ValueKey('new-room-first')), matching: find.text('Codex'));
          await tester.ensureVisible(codex);
          await tester.tap(codex);
          await run(tester, 600);
        },
      );
    }
  });
}
