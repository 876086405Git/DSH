// A screenshot tool, not a test: the desktop window at four sizes, its parts, the first run
// and a few frames of each movement, light and dark, Chinese and English, as PNGs to be
// judged by eye.
//
//   DSH_TEST_FONT_DIR=<fonts> DSH_DESKTOP_GALLERY_OUT=<folder> \
//     flutter test --no-pub test/desktop/desktop_gallery_dump_test.dart
//
// DSH_DESKTOP_GALLERY_ONLY=<substring> renders only the shots whose name has it.

import 'dart:io';
import 'dart:ui' as ui;

import 'package:dsh_app/desktop/this_computer.dart';
import 'package:dsh_app/desktop/ui/desktop_layout_state.dart';
import 'package:dsh_app/desktop/ui/desktop_shortcuts.dart';
import 'package:dsh_app/l10n/l10n.dart';
import 'package:dsh_app/ui/hive/hive_map.dart';
import 'package:dsh_app/ui/hive/room_page.dart';
import 'package:dsh_client/dsh_client.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../chat/support/harness.dart';
import '../hive/hive_sample.dart';
import '../shell/adaptive/support.dart';
import 'support.dart';

final _out = Platform.environment['DSH_DESKTOP_GALLERY_OUT'];
final _only = Platform.environment['DSH_DESKTOP_GALLERY_ONLY'];

const _small = Size(880, 600);
const _laptop = Size(1280, 800);
const _large = Size(1680, 1000);
const _huge = Size(2560, 1300);

Future<void> _run(WidgetTester tester, int milliseconds) async {
  for (var passed = 0; passed < milliseconds; passed += 16) {
    await tester.pump(const Duration(milliseconds: 16));
  }
}

Future<void> _save(WidgetTester tester, GlobalKey key, String name) async {
  final boundary = key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
  await tester.runAsync(() async {
    final image = await boundary.toImage(pixelRatio: 1);
    final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
    image.dispose();
    await File('$_out/$name.png').writeAsBytes(bytes!.buffer.asUint8List(), flush: true);
  });
}

void main() {
  group('desktop gallery', skip: _out == null ? 'set DSH_DESKTOP_GALLERY_OUT=<folder> to render the PNGs' : false, () {
    setUpAll(() async {
      Directory(_out!).createSync(recursive: true);
      await loadDesktopFonts();
    });
    setUp(() {
      SharedPreferences.setMockInitialValues({});
      freezeClocks();
    });
    tearDown(thawClocks);

    /// [frames]: more pictures [act] takes along the way, by name.
    void shot(
      String name,
      Size size, {
      List<Override> Function()? overrides,
      Locale locale = AppLocale.zhCN,
      List<Brightness> brightness = Brightness.values,
      Future<void> Function(WidgetTester tester, Future<void> Function(String) frame)? act,
    }) {
      for (final b in brightness) {
        final full = '$name-${b.name}';
        if (_only != null && !full.contains(_only!)) continue;
        testWidgets(full, (tester) async {
          useDesktop(tester, size);
          mockClipboard(tester);
          final key = GlobalKey();
          await tester.pumpWidget(
            RepaintBoundary(
              key: key,
              child: desktopApp(brightness: b, locale: locale, overrides: overrides?.call() ?? desktopOverrides()),
            ),
          );
          await pumpFrames(tester, 4);
          await tester.runAsync(() async {
            for (final element in find.byType(Image).evaluate().toList()) {
              await precacheImage((element.widget as Image).image, element);
            }
          });
          await pumpFrames(tester, 12);
          await act?.call(tester, (step) async => _save(tester, key, '$full-$step'));
          await _save(tester, key, full);
          expect(tester.takeException(), isNull);
        });
      }
    }

    Future<void> section(WidgetTester tester, String label) async {
      await tester.tap(find.text(label).first);
      await _run(tester, 300);
      await tester.runAsync(() async {
        for (final element in find.byType(Image).evaluate().toList()) {
          await precacheImage((element.widget as Image).image, element);
        }
      });
      await _run(tester, 300);
    }

    // The frame, the conversation in front.
    shot('01-chat-1280', _laptop);
    shot('01-chat-880', _small);
    shot('01-chat-1680', _large);
    shot('01-chat-2560', _huge);
    shot('01-chat-1280-en', _laptop, locale: AppLocale.en);
    shot('01-chat-new-1280', _laptop, overrides: () => desktopOverrides(session: null));
    shot(
      '02-folded-1280',
      _laptop,
      overrides: () => desktopOverrides(layout: const DesktopLayout(loaded: true, folded: true)),
    );
    shot(
      '03-fold-frames',
      _laptop,
      brightness: const [Brightness.light],
      act: (tester, frame) async {
        await tester.tap(find.byTooltip('收起侧栏'));
        for (final at in [60, 120, 180, 260]) {
          await tester.pump(Duration(milliseconds: at == 60 ? 60 : 60 + (at == 260 ? 20 : 0)));
          await frame('$at');
        }
        await _run(tester, 400);
      },
    );
    shot(
      '04-starting',
      _laptop,
      brightness: const [Brightness.light],
      overrides: () => desktopOverrides(computer: const ThisComputer()),
    );

    // 蜂巢 wide.
    for (final (name, size) in [('1280', _laptop), ('1680', _large), ('2560', _huge)]) {
      shot('10-hive-$name', size, act: (tester, frame) => section(tester, '蜂巢'));
    }
    shot('10-hive-880', _small, act: (tester, frame) => section(tester, '蜂巢'));
    shot('10-hive-1280-en', _laptop, locale: AppLocale.en, act: (tester, frame) => section(tester, 'Hive'));
    shot(
      '11-section-frames',
      _laptop,
      brightness: const [Brightness.light],
      act: (tester, frame) async {
        await tester.tap(find.text('蜂巢').first);
        for (final at in [40, 100, 180]) {
          await tester.pump(Duration(milliseconds: at == 40 ? 40 : (at == 100 ? 60 : 80)));
          await frame('$at');
        }
        await _run(tester, 400);
      },
    );
    for (final (name, size) in [('1280', _laptop), ('1680', _large)]) {
      shot(
        '12-room-$name',
        size,
        act: (tester, frame) async {
          await section(tester, '蜂巢');
          final navigator = Navigator.of(tester.element(find.byType(HiveMap)));
          navigator.push(RoomPage.route('r1'));
          await _run(tester, 700);
        },
      );
    }

    // 设备.
    for (final (name, size) in [('1280', _laptop), ('880', _small), ('1680', _large)]) {
      shot('20-devices-$name', size, act: (tester, frame) => section(tester, '设备'));
    }
    shot('20-devices-1280-en', _laptop, locale: AppLocale.en, act: (tester, frame) => section(tester, 'Devices'));
    shot(
      '21-devices-empty',
      _laptop,
      overrides: () => desktopOverrides(
        computer: ThisComputer(
          phase: ThisComputerPhase.ready,
          gateway: sampleGateway(pairing: samplePairing(), devices: const []),
        ),
      ),
      act: (tester, frame) => section(tester, '设备'),
    );
    shot(
      '22-devices-arrived',
      _laptop,
      act: (tester, frame) async {
        await section(tester, '设备');
        final fake = ProviderScope.containerOf(
          tester.element(find.byType(Scaffold).first),
        ).read(thisComputerProvider.notifier) as FakeComputer;
        fake.arrive(
          GatewayDevice(
            id: 'p9',
            name: 'Pixel 9',
            platform: 'android',
            online: true,
            path: GatewayPath.lan,
            lastSeen: desktopNow,
          ),
        );
        for (final at in [80, 200, 320]) {
          await tester.pump(const Duration(milliseconds: 80));
          if (at > 80) await tester.pump(Duration(milliseconds: at == 200 ? 40 : 40));
          await frame('$at');
        }
        await _run(tester, 800);
      },
    );
    shot(
      '23-devices-expired',
      _laptop,
      brightness: const [Brightness.light],
      overrides: () => desktopOverrides(
        computer: ThisComputer(
          phase: ThisComputerPhase.ready,
          gateway: sampleGateway(pairing: samplePairing(const Duration(seconds: -5))),
        ),
      ),
      act: (tester, frame) => section(tester, '设备'),
    );

    // Agent.
    shot('30-agents-1280', _laptop, act: (tester, frame) => section(tester, 'Agent'));

    // The first run.
    List<Override> first() => desktopOverrides(firstRunDone: false);
    shot(
      '40-first-scan',
      _laptop,
      overrides: first,
      act: (tester, frame) async {
        await frame('0');
        await _run(tester, 300);
        await frame('1');
        await _run(tester, 1200);
      },
    );
    shot('40-first-scan-en', _laptop, locale: AppLocale.en, overrides: first, act: (t, f) => _run(t, 1500));
    shot(
      '41-first-prefs',
      _laptop,
      overrides: first,
      act: (tester, frame) async {
        await _run(tester, 1500);
        await tester.tap(find.text('下一步'));
        await _run(tester, 800);
      },
    );
    shot(
      '42-first-phone',
      _laptop,
      overrides: first,
      act: (tester, frame) async {
        await _run(tester, 1500);
        await tester.tap(find.text('下一步'));
        await _run(tester, 800);
        await tester.tap(find.text('下一步'));
        await _run(tester, 800);
      },
    );
    shot(
      '43-first-ready',
      _laptop,
      overrides: first,
      act: (tester, frame) async {
        await _run(tester, 1500);
        await tester.tap(find.text('下一步'));
        await _run(tester, 800);
        await tester.tap(find.text('下一步'));
        await _run(tester, 800);
        await tester.tap(find.text('跳过'));
        await _run(tester, 800);
      },
    );
    shot('44-first-small', _small, overrides: first, act: (t, f) => _run(t, 1500));

    // Keys.
    shot(
      '50-shortcuts',
      _laptop,
      act: (tester, frame) async {
        showDesktopShortcuts(tester.element(find.byType(Scaffold).first));
        await _run(tester, 600);
      },
    );
    shot(
      '51-settings-pushed',
      _laptop,
      brightness: const [Brightness.light],
      act: (tester, frame) async {
        await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
        await tester.sendKeyEvent(LogicalKeyboardKey.comma);
        await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
        for (final at in [80, 160]) {
          await tester.pump(const Duration(milliseconds: 80));
          await frame('$at');
        }
        await _run(tester, 600);
      },
    );
    // The hive sample's other hours, to see the panes with more and less in them.
    shot(
      '13-hive-across',
      _large,
      brightness: const [Brightness.dark],
      overrides: () => desktopOverrides(hive: hiveSampleAcross),
      act: (tester, frame) => section(tester, '蜂巢'),
    );
  });
}
