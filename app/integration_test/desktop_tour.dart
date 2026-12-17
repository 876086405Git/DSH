// The desktop window for real, over the sample data of test/desktop: the system's own
// fonts, blur and shaders, a mouse that hovers and a wheel that turns, which the rendered
// gallery (test/desktop/desktop_gallery_dump_test.dart) cannot show. It walks through the
// screens by itself and writes a picture of each.
//
//   flutter run -d windows -t integration_test/desktop_tour.dart --dart-define=OUT=<folder>
//
// The window stays off the screen unless `--dart-define=SHOW=true`; nothing of the person's
// is read or started (no host, no agents, no network).

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:dsh_app/desktop/ui/pair_card.dart';
import 'package:dsh_app/l10n/l10n.dart';
import 'package:dsh_app/ui/chat/chat_screen.dart';
import 'package:dsh_app/ui/common/side_insets.dart';
import 'package:dsh_app/ui/shell/home_shell.dart';
import 'package:dsh_app/ui/theme/theme.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart' show find, Finder;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:window_manager/window_manager.dart';

import '../test/desktop/support.dart';
import '../test/shell/adaptive/support.dart' show freezeClocks;

const _out = String.fromEnvironment('OUT');
const _show = bool.fromEnvironment('SHOW');

/// Only the first screen: for looking into one thing.
const _brief = bool.fromEnvironment('BRIEF');
const _size = Size(1440, 900);

final _key = GlobalKey();
final _stage = ValueNotifier<({Brightness brightness, List<Override> overrides, int run})>((
  brightness: Brightness.light,
  overrides: const [],
  run: 0,
));
final _log = <String, Object?>{};

Future<void> main() async {
  SteadyFrameBinding();
  WidgetsFlutterBinding.ensureInitialized();
  // ignore: invalid_use_of_visible_for_testing_member
  SharedPreferences.setMockInitialValues({});
  await windowManager.ensureInitialized();
  await windowManager.setTitleBarStyle(TitleBarStyle.hidden, windowButtonVisibility: false);
  await windowManager.setSize(_size);
  if (!_show) await windowManager.setPosition(const Offset(-20000, -20000));
  await windowManager.show(inactive: true);
  freezeClocks();
  pairClock = () => desktopNow;
  AppLocale.use(AppLocale.zhCN);
  FlutterError.onError = (details) => (_log['errors'] ??= <String>[]) as List..add(details.exceptionAsString());
  _set(Brightness.light, desktopOverrides());
  runApp(
    ValueListenableBuilder(
      valueListenable: _stage,
      builder: (context, stage, _) => RepaintBoundary(
        key: _key,
        child: ProviderScope(
          key: ValueKey(stage.run),
          overrides: stage.overrides,
          child: MaterialApp(
            debugShowCheckedModeBanner: false,
            theme: buildLightTheme(),
            darkTheme: buildDarkTheme(),
            themeMode: stage.brightness == Brightness.dark ? ThemeMode.dark : ThemeMode.light,
            locale: AppLocale.zhCN,
            supportedLocales: AppLocale.supported,
            localizationsDelegates: const [L10n.delegate, ...GlobalMaterialLocalizations.delegates],
            builder: (context, child) => MirroredSideInsets(child: child!),
            home: HomeShell(chatBuilder: (openDrawer) => ChatScreen(onOpenDrawer: openDrawer, backdrop: false)),
          ),
        ),
      ),
    ),
  );
  try {
    await _tour();
  } catch (error, stack) {
    _log['failed'] = '$error\n$stack';
  }
  final view = WidgetsBinding.instance.platformDispatcher.views.first;
  _log['window'] = {'dpr': view.devicePixelRatio, 'width': view.physicalSize.width, 'height': view.physicalSize.height};
  File('$_out/tour.json').writeAsStringSync(const JsonEncoder.withIndent('  ').convert(_log));
  exit(0);
}

void _set(Brightness brightness, List<Override> overrides) =>
    _stage.value = (brightness: brightness, overrides: overrides, run: _stage.value.run + 1);

Future<void> _wait([int ms = 500]) => Future<void>.delayed(Duration(milliseconds: ms));

Future<void> _shot(String name) async {
  await WidgetsBinding.instance.endOfFrame;
  final boundary = _key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
  final image = await boundary.toImage(pixelRatio: View.of(_key.currentContext!).devicePixelRatio);
  final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
  image.dispose();
  File('$_out/$name.png').writeAsBytesSync(bytes!.buffer.asUint8List());
}

Offset _at(Finder finder) {
  final box = finder.evaluate().first.renderObject! as RenderBox;
  return box.localToGlobal(box.size.center(Offset.zero));
}

var _pointer = 100;

void _send(PointerEvent event) => GestureBinding.instance.handlePointerEvent(event);

Future<void> _hover(Offset at) async {
  _send(PointerHoverEvent(kind: PointerDeviceKind.mouse, position: at));
  await _wait(260);
}

Future<void> _click(Offset at, {int buttons = kPrimaryMouseButton}) async {
  final pointer = _pointer++;
  _send(PointerHoverEvent(kind: PointerDeviceKind.mouse, position: at));
  _send(PointerDownEvent(pointer: pointer, kind: PointerDeviceKind.mouse, position: at, buttons: buttons));
  await _wait(60);
  _send(PointerUpEvent(pointer: pointer, kind: PointerDeviceKind.mouse, position: at));
}

Future<void> _key_(LogicalKeyboardKey key, PhysicalKeyboardKey physical) async {
  final at = Duration(milliseconds: DateTime.now().millisecondsSinceEpoch);
  HardwareKeyboard.instance.handleKeyEvent(KeyDownEvent(physicalKey: physical, logicalKey: key, timeStamp: at));
  HardwareKeyboard.instance.handleKeyEvent(KeyUpEvent(physicalKey: physical, logicalKey: key, timeStamp: at));
}

/// Turns the wheel [notches] over [at] and notes where the scrollable under it is on every
/// frame: a glide shows as many small steps, a jump as one.
Future<void> _wheel(String name, Offset at, int notches) async {
  final positions = <double>[];
  ScrollableState? list;
  for (final element in find.byType(Scrollable).evaluate()) {
    final box = element.renderObject! as RenderBox;
    if (box.hasSize && (box.localToGlobal(Offset.zero) & box.size).contains(at)) {
      list = (element as StatefulElement).state as ScrollableState;
    }
  }
  var watching = true;
  void note(Duration _) {
    if (!watching) return;
    if (list case final list? when list.mounted) positions.add(list.position.pixels);
    SchedulerBinding.instance.scheduleFrameCallback(note);
  }

  SchedulerBinding.instance.scheduleFrameCallback(note);
  for (var i = 0; i < notches.abs(); i++) {
    _send(
      PointerScrollEvent(kind: PointerDeviceKind.mouse, position: at, scrollDelta: Offset(0, notches.sign * 100.0)),
    );
    await _wait(90);
  }
  await _wait(500);
  watching = false;
  final steps = [
    for (var i = 1; i < positions.length; i++)
      if (positions[i] != positions[i - 1]) (positions[i] - positions[i - 1]).abs(),
  ];
  _log['wheel $name'] = {
    'moved': positions.isEmpty ? 0 : (positions.last - positions.first).roundToDouble(),
    'frames that moved': steps.length,
    'largest step': steps.isEmpty ? 0 : steps.reduce((a, b) => a > b ? a : b).roundToDouble(),
  };
}

Future<void> _tour() async {
  Directory(_out).createSync(recursive: true);
  for (final brightness in Brightness.values) {
    final b = brightness.name;
    _set(brightness, desktopOverrides());
    await _wait(2200);
    await _shot('01-chat-$b');
    // The bars above the composer stack up on the second opening: that is the one to look at.
    if (_brief && brightness == Brightness.light) return;
    if (_brief) continue;
    if (brightness == Brightness.light) {
      // The window as the system shows it, taken from outside meanwhile (tooling/desktop/shot-window.ps1).
      File('$_out/hold').writeAsStringSync('$pid');
      await _wait(6000);
    }

    // What a mouse sees: a row under the pointer, a key under the pointer.
    await _hover(_at(find.text('给设置页加深色模式')));
    await _shot('02-hover-row-$b');
    await _hover(_at(find.text('设备')));
    await _shot('03-hover-nav-$b');

    if (brightness == Brightness.light) {
      final chat = Offset(_size.width / 2, _size.height / 2);
      await _wheel('chat up', chat, -3);
      await _shot('04-chat-scrolled-$b');
      await _wheel('chat down', chat, 3);
    }

    await _click(_at(find.text('蜂巢')));
    await _wait(1400);
    await _shot('10-hive-$b');
    if (brightness == Brightness.light) await _wheel('activity', Offset(_size.width - 180, 500), 4);
    await _hover(_at(find.text('登录重构').first));
    await _shot('11-hive-hover-$b');

    // A sheet on a computer is a dialog in the middle.
    await _click(_at(find.text('拉一个群')));
    await _wait(900);
    await _shot('12-new-room-$b');
    await _key_(LogicalKeyboardKey.escape, PhysicalKeyboardKey.escape);
    await _wait(500);

    await _wait(600);
    await _click(_at(find.text('发版检查').first));
    await _wait(1600);
    await _shot('13-room-$b');
    await _key_(LogicalKeyboardKey.escape, PhysicalKeyboardKey.escape);
    await _wait(500);

    await _click(_at(find.text('设备')));
    await _wait(1200);
    await _shot('20-devices-$b');

    await _click(_at(find.text('Agent').first));
    await _wait(1200);
    await _shot('30-agents-$b');

    _set(brightness, desktopOverrides(firstRunDone: false));
    await _wait(2600);
    await _shot('40-first-run-$b');
  }
}
