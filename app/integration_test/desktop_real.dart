// The desktop app as it really starts (lib/main.dart: thisComputerOverrides, the real host, the real
// DshApp), walked from the inside, with nothing sent through the operating system: pointer events go
// to the Flutter binding, as in desktop_tour.dart. The window stays off the screen.
//
//   tooling/desktop/run-real.ps1        builds this entry, gives it a throwaway profile and runs it
//
// It reads, from the environment the script sets:
//   DSH_REAL_OUT    folder for the pictures and real.json (every step and every error)
//   DSH_REAL_REPO   this checkout: the second host is its runtime/agent-host
//   DSH_REAL_SPARE  a folder for the second host's home and data
//   DSH_REAL_SEND   set to 1 to let it send one short message when an agent is signed in already
//
// The gateways listen on 127.0.0.1 (DSH_GO_GATEWAY_HOST, set by the script), so the firewall is not asked.

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:dsh_app/app.dart';
import 'package:dsh_app/desktop/local_computer.dart';
import 'package:dsh_app/desktop/dsh_presence.dart';
import 'package:dsh_app/desktop/this_computer.dart';
import 'package:dsh_app/desktop/window.dart';
import 'package:dsh_app/desktop/ui/window_controls.dart' show windowControlsProvider;
import 'package:dsh_app/launch/launch_state.dart';
import 'package:dsh_app/runtime/local_paths.dart';
import 'package:dsh_app/state/agent_backend_state.dart';
import 'package:dsh_app/state/connection_state.dart' show activeConnectionProvider;
import 'package:dsh_app/state/locale_state.dart';
import 'package:dsh_app/ui/chat/agent/agent_mark.dart' show AgentGlyph;
import 'package:dsh_app/ui/hive/hive_map.dart' show HiveMap;
import 'package:dsh_app/ui/hive/hive_panel.dart' show HivePanel;
import 'package:dsh_app/ui/theme/frame_clock.dart';
import 'package:dsh_client/dsh_client.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart' show find, Finder;
import 'package:window_manager/window_manager.dart';

const _size = Size(1440, 900);
final _env = Platform.environment;
final _out = _env['DSH_REAL_OUT'] ?? (throw StateError('DSH_REAL_OUT'));
final _key = GlobalKey();
final _steps = <Map<String, Object?>>[];
final _errors = <String>[];
final _facts = <String, Object?>{};
Process? _second;

Future<void> main() async {
  SteadyFrameBinding();
  WidgetsFlutterBinding.ensureInitialized();
  Directory(_out).createSync(recursive: true);
  FlutterError.onError = (details) => _errors.add('${details.exceptionAsString()}\n${details.stack}');
  ui.PlatformDispatcher.instance.onError = (error, stack) {
    _errors.add('$error\n$stack');
    return true;
  };
  await windowManager.ensureInitialized();
  await windowManager.setTitleBarStyle(TitleBarStyle.hidden, windowButtonVisibility: false);
  await windowManager.setSize(_size);
  await windowManager.setPosition(const Offset(-20000, -20000));
  await windowManager.show(inactive: true);
  await Future.wait([AppLanguageController.load(), LaunchController.begin(), LocalPaths.load()]);
  runApp(
    RepaintBoundary(
      key: _key,
      child: ProviderScope(
        overrides: [...thisComputerOverrides(), windowControlsProvider.overrideWithValue(DesktopWindow.instance)],
        child: const DshApp(),
      ),
    ),
  );
  var alive = false;
  try {
    alive = await _walk();
  } catch (error, stack) {
    _errors.add('walk: $error\n$stack');
  }
  await _cleanup();
  _write();
  exit(alive && _errors.isEmpty ? 0 : 1);
}

// ── what it does ────────────────────────────────────────────────────────────

Future<bool> _walk() async {
  var alive = true;
  Future<void> step(String name, Future<Object?> Function() body, {bool needed = true}) async {
    if (!alive) {
      _steps.add({'step': name, 'ok': false, 'skipped': 'a step before it failed'});
      return;
    }
    final entry = <String, Object?>{'step': name};
    _steps.add(entry);
    final clock = Stopwatch()..start();
    try {
      final note = await body();
      entry['ok'] = true;
      if (note != null) entry['note'] = note;
    } catch (error, stack) {
      entry['ok'] = false;
      entry['error'] = '$error';
      entry['stack'] = '$stack'.split('\n').take(6).join('\n');
      await _shot('failed-${_steps.length}');
      if (needed) alive = false;
    }
    entry['seconds'] = (clock.elapsedMilliseconds / 100).round() / 10;
    _write();
  }

  await step('the app starts and the first run opens', () async {
    _facts['bundled node'] = LocalHostPlace.ofThisComputer().bundledNode;
    await _until(() => _texts().contains('欢迎使用 DSH Go'), 60, 'the welcome of the first run');
    return {'language': Platform.localeName};
  });

  await step('the first run lists what is on this computer', () async {
    await _until(() => _container.read(thisComputerProvider).phase != ThisComputerPhase.starting, 150, 'the host');
    final phase = _container.read(thisComputerProvider);
    if (phase.phase != ThisComputerPhase.ready) throw StateError('the host did not start: ${phase.error}');
    // The scan lights its rows one by one: give it time to finish.
    await _wait(6000);
    final backends = await _container.read(agentBackendsProvider.future);
    final dsh = await _container.read(dshPresenceProvider.future);
    await _shot('01-first-run-computer');
    return {
      'dsh': dsh == null ? null : {'installed': dsh.installed, 'version': dsh.version, 'running': dsh.running},
      'backends': [
        for (final b in backends?.backends ?? const <AgentBackendInfo>[])
          {'id': b.id, 'installed': b.installed, 'auth': b.auth, 'version': b.version},
      ],
      'on screen': _texts(),
    };
  });

  await step('skip the phone', () async {
    await _tap('下一步');
    await _until(() => _texts().contains('连上手机'), 10, 'the phone step');
    await _shot('02-first-run-phone');
    await _tap('跳过');
    await _until(() => _texts().contains('准备好了'), 10, 'the last step');
    await _shot('03-first-run-ready');
    return {'on screen': _texts()};
  });

  await step('the frame', () async {
    await _tap('开始', last: true);
    await _until(() => !_texts().contains('准备好了'), 10, 'the first run to close');
    await _wait(1500);
    await _wait(8000);
    _facts['dsh answering after the frame (s)'] = await _waitFor(() => _connection()['has dsh'] == true, 90);
    await _shot('04-frame');
    return {'connection': _connection(), 'on screen': _texts()};
  });

  await step('设备 shows a pairing code', () async {
    await _tap('设备');
    await _until(() => _computer.pairing != null, 30, 'a pairing link');
    await _wait(1500);
    final gateway = _computer;
    await _shot('05-devices-code');
    return {
      'listening': gateway.listening,
      'addresses': gateway.addresses,
      'link': gateway.pairing!.link.replaceAll(RegExp(r's=[^&]+'), 's=…'),
      'on screen': _texts(),
    };
  });

  late final DshConnection second;
  await step('a second host joins by the link', () async {
    second = await _startSecond();
    final link = _computer.pairing!.link;
    final state = await second.gatewayDo('join', link: link);
    _facts['second host id'] = state.id;
    await _until(() => _computer.devices.isNotEmpty, 30, 'the device in the list');
    await _wait(1500);
    await _shot('06-device-arrived');
    return {
      'devices': [
        for (final d in _computer.devices) {'id': d.id, 'name': d.name, 'platform': d.platform, 'online': d.online},
      ],
      'on screen': _texts(),
    };
  });

  await step('蜂巢 shows this computer and its agents', () async {
    await _tap('蜂巢');
    await _wait(4000);
    await _shot('07-hive');
    return {'on screen': _texts()};
  });

  await step('a conversation with one agent opens', () async {
    final hiveAgents = find.descendant(of: find.byType(HiveMap), matching: find.byType(AgentGlyph));
    await _until(() => _sized(hiveAgents).isNotEmpty, 15, 'an agent cell on the hive map');
    await _click(_center(_sized(hiveAgents).first));
    final newChat = find.descendant(of: find.byType(HivePanel), matching: find.text('新对话'));
    await _until(() => _sized(newChat).isNotEmpty, 10, 'the agent panel');
    await _wait(1200);
    await _shot('08-hive-agent');
    await _click(_center(_sized(newChat).last));
    await _wait(2500);
    await _shot('08b-conversation');
    // Nothing is sent: no agent here is signed in (the profile is new), and a message would be for nothing.
    return {'connection': _connection(), 'on screen': _texts()};
  });

  await step('the device is removed', () async {
    await _tap('设备');
    await _wait(1500);
    final name = _computer.devices.first.name;
    await _tapIcon('移除');
    await _wait(1200);
    await _shot('09-remove-ask');
    await _tap('移除', last: true);
    await _until(() => _computer.devices.isEmpty, 15, 'the device to be gone');
    await _wait(1200);
    await _shot('10-removed');
    return {'removed': name, 'on screen': _texts()};
  }, needed: false);
  return alive;
}

Future<void> _cleanup() async {
  try {
    _second?.kill();
  } on Object catch (error) {
    _errors.add('cleanup second: $error');
  }
  try {
    final place = await _container.read(localComputerProvider.notifier).place().timeout(const Duration(seconds: 2));
    final connection = place.connection(Uri(scheme: 'http', host: '127.0.0.1', port: place.port));
    await connection.changeAgentHost(action: 'stop');
    connection.close();
  } on Object catch (error) {
    _errors.add('cleanup host: $error');
  }
}

/// The host of the spare folder, from this checkout: another computer.
Future<DshConnection> _startSecond() async {
  final repo = _env['DSH_REAL_REPO'] ?? (throw StateError('DSH_REAL_REPO'));
  final spare = _env['DSH_REAL_SPARE'] ?? (throw StateError('DSH_REAL_SPARE'));
  final home = Directory('$spare/home')..createSync(recursive: true);
  final node = LocalHostPlace.ofThisComputer().bundledNode ?? 'node';
  final process = _second = await Process.start(
    node,
    ['$repo/runtime/agent-host/bin/dsh-go-agents.js', 'serve', '--data', '$spare/data', '--host', '127.0.0.1'],
    environment: {
      'HOME': home.path,
      'USERPROFILE': home.path,
      'APPDATA': '${home.path}/appdata',
      'LOCALAPPDATA': '${home.path}/localappdata',
      'DSH_GO_GATEWAY_HOST': '127.0.0.1',
    },
  );
  final seen = StringBuffer();
  final url = Completer<String>();
  process.stdout.transform(utf8.decoder).listen((text) {
    seen.write(text);
    final found = RegExp(r'http://\S+').firstMatch(seen.toString());
    if (found != null && !url.isCompleted) url.complete(found.group(0));
  });
  process.stderr
      .transform(utf8.decoder)
      .listen((text) => _facts['second host stderr'] = '${_facts['second host stderr'] ?? ''}$text');
  final uri = Uri.parse(await url.future.timeout(const Duration(seconds: 40)));
  final place = AgentHostPlace(port: uri.port, token: uri.queryParameters['token']!);
  return place.connection(Uri(scheme: 'http', host: '127.0.0.1', port: place.port));
}

/// What the app's own connection to this computer is, and what the host says of DSH.
Map<String, Object?> _connection() {
  final active = _container.read(activeConnectionProvider);
  final dsh = _container.read(dshPresenceProvider);
  return {
    'has dsh': active.value?.hasDsh,
    'error': active.hasError ? '${active.error}' : null,
    'loading': active.isLoading,
    'presence': dsh.value == null ? null : {'installed': dsh.value!.installed, 'running': dsh.value!.running},
  };
}

// ── looking and pressing, from the inside ───────────────────────────────────

ProviderContainer get _container => ProviderScope.containerOf(find.byType(DshApp).evaluate().first);

GatewayState get _computer => _container.read(thisComputerProvider).gateway ?? const GatewayState(id: '', name: '');

Future<void> _wait([int ms = 500]) => Future<void>.delayed(Duration(milliseconds: ms));

/// Seconds until [done], or null if it did not come.
Future<double?> _waitFor(bool Function() done, int seconds) async {
  final clock = Stopwatch()..start();
  while (clock.elapsed.inSeconds < seconds) {
    if (done()) return clock.elapsedMilliseconds / 1000;
    await _wait(250);
  }
  return null;
}

Future<void> _until(bool Function() done, int seconds, String what) async {
  for (var i = 0; i < seconds * 10; i++) {
    if (done()) return;
    await _wait(100);
  }
  throw StateError('waited $seconds s for $what');
}

/// Every text on the screen, in the order the tree has them.
List<String> _texts() {
  final found = <String>[];
  void visit(Element element) {
    final widget = element.widget;
    if (widget is Text) {
      final text = widget.data ?? widget.textSpan?.toPlainText();
      if (text != null && text.trim().isNotEmpty) found.add(text.trim());
    }
    element.visitChildren(visit);
  }

  final root = WidgetsBinding.instance.rootElement;
  if (root != null) visit(root);
  return found;
}

Future<void> _shot(String name) async {
  await WidgetsBinding.instance.endOfFrame;
  final boundary = _key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
  final image = await boundary.toImage(pixelRatio: View.of(_key.currentContext!).devicePixelRatio);
  final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
  image.dispose();
  File('$_out/$name.png').writeAsBytesSync(bytes!.buffer.asUint8List());
  _steps.isEmpty
      ? null
      : (_steps.last['pictures'] = <Object?>[...(_steps.last['pictures'] as List? ?? const []), '$name.png']);
}

/// The widget showing [text] (the first one, or the last), and the centre of it.
Offset _at(String text, {bool last = false}) {
  final all = find
      .text(text)
      .evaluate()
      .where((e) => e.renderObject is RenderBox && (e.renderObject! as RenderBox).hasSize);
  if (all.isEmpty) throw StateError('no "$text" on the screen (there is: ${_texts().take(40).toList()})');
  final box = (last ? all.last : all.first).renderObject! as RenderBox;
  return box.localToGlobal(box.size.center(Offset.zero));
}

var _pointer = 100;

void _send(PointerEvent event) => GestureBinding.instance.handlePointerEvent(event);

Future<void> _tap(String text, {bool last = false}) => _click(_at(text, last: last));

/// A button that has a tooltip and no text.
Future<void> _tapIcon(String tooltip) async {
  final Finder finder = find.byTooltip(tooltip);
  final box = finder.evaluate().first.renderObject! as RenderBox;
  await _click(box.localToGlobal(box.size.center(Offset.zero)));
}

Iterable<Element> _sized(Finder finder) =>
    finder.evaluate().where((e) => e.renderObject is RenderBox && (e.renderObject! as RenderBox).hasSize);

Offset _center(Element element) {
  final box = element.renderObject! as RenderBox;
  return box.localToGlobal(box.size.center(Offset.zero));
}

Future<void> _click(Offset at) async {
  final pointer = _pointer++;
  _send(PointerHoverEvent(kind: PointerDeviceKind.mouse, position: at));
  await _wait(120);
  _send(PointerDownEvent(pointer: pointer, kind: PointerDeviceKind.mouse, position: at, buttons: kPrimaryMouseButton));
  await _wait(70);
  _send(PointerUpEvent(pointer: pointer, kind: PointerDeviceKind.mouse, position: at));
  await _wait(700);
}

void _write() {
  final view = WidgetsBinding.instance.platformDispatcher.views.firstOrNull;
  File('$_out/real.json').writeAsStringSync(
    const JsonEncoder.withIndent('  ').convert({
      'steps': _steps,
      'errors': _errors,
      'facts': _facts,
      'window': view == null ? null : {'dpr': view.devicePixelRatio, 'width': view.physicalSize.width},
    }),
  );
}
