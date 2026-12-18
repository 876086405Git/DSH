// Windows native desktop integration tests:
// - Windows Firewall elevation channel & LocalComputerController refresh wiring
// - Native Windows tray menu lifecycle, language refresh via DesktopChannels, and close/quit behavior
// - winmm PlaySoundW feel channel validation, async flags, and error handling
//
// Never invokes real UAC, never mutates host firewall rules, and never emits speaker audio.

import 'dart:convert';
import 'dart:io';

import 'package:dsh_app/desktop/channels.dart';
import 'package:dsh_app/desktop/local_computer.dart';
import 'package:dsh_app/desktop/native/feel_channel.dart';
import 'package:dsh_app/desktop/platform.dart';
import 'package:dsh_app/desktop/this_computer.dart';
import 'package:dsh_app/desktop/window.dart';
import 'package:dsh_app/desktop/windows_firewall.dart';
import 'package:dsh_app/l10n/l10n.dart';
import 'package:dsh_app/remote/ssh/agent_host_package.dart';
import 'package:dsh_client/dsh_client.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

Uint8List _minimalWav() => Uint8List.fromList([
  // 'RIFF' + size + 'WAVE' + minimal fmt chunk
  0x52, 0x49, 0x46, 0x46, 0x24, 0x00, 0x00, 0x00,
  0x57, 0x41, 0x56, 0x45, 0x66, 0x6D, 0x74, 0x20,
]);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  group('WindowsFirewallChannel', () {
    const channel = MethodChannel('dsh/windows');

    tearDown(() => messenger.setMockMethodCallHandler(channel, null));

    test('returns unavailable off Windows without invoking the native channel', () async {
      var called = false;
      messenger.setMockMethodCallHandler(channel, (_) async {
        called = true;
        return {'status': 'allowed'};
      });
      const fw = WindowsFirewallChannel(isWindows: false);
      final result = await fw.allowHost(program: r'C:\DSH Go\data\node\node.exe');
      expect(result.outcome, WindowsFirewallOutcome.unavailable);
      expect(called, isFalse);
    });

    test('maps allowed, cancelled, missing plugin, and native error codes cleanly', () async {
      final calls = <MethodCall>[];
      var mode = 'allowed';
      messenger.setMockMethodCallHandler(channel, (call) async {
        calls.add(call);
        return switch (mode) {
          'allowed' => {'status': 'allowed'},
          'cancelled-map' => {'status': 'cancelled'},
          'cancelled-exc' => throw PlatformException(code: 'cancelled', message: 'UAC cancelled'),
          'not-found' => throw PlatformException(code: 'not_found', message: 'bundled node.exe was not found'),
          'busy' => throw PlatformException(code: 'busy', message: 'already running'),
          'missing-plugin' => throw MissingPluginException(),
          _ => {'status': 'unexpected'},
        };
      });

      const fw = WindowsFirewallChannel(isWindows: true);

      final allowed = await fw.allowHost(program: r'D:\DSH Go\data\node\node.exe');
      expect(allowed.isAllowed, isTrue);
      expect(calls.last.method, 'allowFirewall');
      expect(calls.last.arguments, {'program': r'D:\DSH Go\data\node\node.exe'});

      // Omitting program passes an empty map so the runner resolves `<exe dir>\data\node\node.exe`.
      await fw.allowHost();
      expect(calls.last.arguments, isEmpty);

      mode = 'cancelled-map';
      expect((await fw.allowHost()).isCancelled, isTrue);

      mode = 'cancelled-exc';
      expect((await fw.allowHost()).isCancelled, isTrue);

      mode = 'not-found';
      final missing = await fw.allowHost();
      expect(missing.outcome, WindowsFirewallOutcome.failed);
      expect(missing.code, 'not_found');

      mode = 'busy';
      final busy = await fw.allowHost();
      expect(busy.outcome, WindowsFirewallOutcome.failed);
      expect(busy.code, 'busy');

      mode = 'missing-plugin';
      expect((await fw.allowHost()).outcome, WindowsFirewallOutcome.unavailable);
    });
  });

  group('LocalComputerController firewall wiring', () {
    test('allowFirewall elevates bundled node.exe and refreshes gateway firewall status', () async {
      // TestWidgetsFlutterBinding stubs HttpOverrides with HTTP 400; bypass it for our loopback mock server.
      final savedHttp = HttpOverrides.current;
      HttpOverrides.global = null;
      addTearDown(() => HttpOverrides.global = savedHttp);

      // Minimal fake host HTTP server: GET /dsh-go/v1/gateway, SSE ?watch=1, POST action=firewall.
      var currentFirewall = 'missing';
      final actions = <String>[];
      final sseClients = <HttpResponse>[];
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() async {
        for (final res in sseClients) {
          await res.close();
        }
        await server.close(force: true);
      });

      Map<String, Object?> snapshot() => {
        'v': 1,
        'id': '0123456789abcdef',
        'name': 'Desk',
        'listening': true,
        'port': 47120,
        'addresses': ['192.168.1.9:47120'],
        'firewall': currentFirewall,
        'pairing': null,
        'devices': const <Object?>[],
      };

      server.listen((req) async {
        if (req.uri.path == '/dsh-go/v1/gateway' && req.method == 'GET') {
          if (req.uri.queryParameters['watch'] == '1') {
            req.response.bufferOutput = false;
            req.response.headers.contentType = ContentType('text', 'event-stream', charset: 'utf-8');
            req.response.write('data: ${jsonEncode(snapshot())}\n\n');
            await req.response.flush();
            sseClients.add(req.response);
            return;
          }
          req.response.headers.contentType = ContentType.json;
          req.response.write(jsonEncode(snapshot()));
          await req.response.close();
          return;
        }
        if (req.uri.path == '/dsh-go/v1/gateway' && req.method == 'POST') {
          final body = jsonDecode(await utf8.decoder.bind(req).join()) as Map<String, Object?>;
          final action = body['action'] as String;
          actions.add(action);
          if (action == 'firewall') {
            currentFirewall = 'allowed';
          }
          req.response.headers.contentType = ContentType.json;
          req.response.write(jsonEncode(snapshot()));
          await req.response.close();
          return;
        }
        req.response.statusCode = 404;
        await req.response.close();
      });

      final tempHome = Directory.systemTemp.createTempSync('dsh-fw-ctrl-');
      addTearDown(() => tempHome.deleteSync(recursive: true));

      final bundledNode = '${tempHome.path}\\data\\node\\node.exe';
      final fakePlace = LocalHostPlace(home: tempHome, bundledNode: bundledNode);
      final fakeHost = _ReadyLocalHost(
        place: fakePlace,
        ready: AgentHostPlace(port: server.port, token: 'test-token'),
      );

      String? elevatedProgram;
      var nextOutcome = const WindowsFirewallResult.cancelled();
      final fakeFirewall = _FakeWindowsFirewall((program) async {
        elevatedProgram = program;
        return nextOutcome;
      });

      final container = ProviderContainer(
        overrides: [
          localHostPlaceProvider.overrideWithValue(fakePlace),
          localHostProvider.overrideWithValue(fakeHost),
          windowsFirewallProvider.overrideWithValue(fakeFirewall),
        ],
      );
      addTearDown(container.dispose);

      // Wait until controller reaches ready with firewall == 'missing'.
      container.listen(localComputerProvider, (_, _) {});
      for (var i = 0; i < 100 && container.read(localComputerProvider).phase != ThisComputerPhase.ready; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 20));
      }
      expect(container.read(localComputerProvider).gateway?.firewall, 'missing');

      // 1. User declines UAC -> returns cancelled, does NOT hit host firewall refresh.
      final cancelled = await container.read(localComputerProvider.notifier).allowFirewall();
      expect(cancelled.isCancelled, isTrue);
      expect(elevatedProgram, bundledNode);
      expect(actions, isEmpty);
      expect(container.read(localComputerProvider).gateway?.firewall, 'missing');

      // 2. User accepts UAC -> returns allowed and immediately refreshes gateway firewall to 'allowed'.
      nextOutcome = const WindowsFirewallResult.allowed();
      final allowed = await container.read(localComputerProvider.notifier).allowFirewall();
      expect(allowed.isAllowed, isTrue);
      expect(actions, ['firewall']);
      expect(container.read(localComputerProvider).gateway?.firewall, 'allowed');

      // 3. Direct refreshFirewall() posts action=firewall without elevating.
      await container.read(localComputerProvider.notifier).refreshFirewall();
      expect(actions, ['firewall', 'firewall']);
    });
  });

  group('DesktopWindow native Windows tray & lifecycle', () {
    const windowsChannel = MethodChannel('dsh/windows');
    const windowManagerChannel = MethodChannel('window_manager');

    late List<MethodCall> winCalls;
    late List<MethodCall> wmCalls;
    late List<int> exitCodes;

    setUp(() {
      SharedPreferences.setMockInitialValues({});
      AppLocale.use(AppLocale.zhCN);
      DesktopWindow.instance.debugReset();
      DesktopWindow.instance.debugUseNativeWindowsTray = true;
      DesktopWindow.instance.debugQuitGrace = Duration.zero;
      winCalls = [];
      wmCalls = [];
      exitCodes = [];
      DesktopWindow.instance.debugExit = exitCodes.add;

      messenger.setMockMethodCallHandler(windowsChannel, (call) async {
        winCalls.add(call);
        if (call.method == 'getRenderMode') {
          return {'mode': 'auto', 'effective': 'hardware', 'source': 'default', 'anglePlatform': ''};
        }
        if (call.method == 'trayInit' ||
            call.method == 'trayUpdate' ||
            call.method == 'trayDestroy' ||
            call.method == 'setRenderMode') {
          return true;
        }
        return null;
      });
      messenger.setMockMethodCallHandler(windowManagerChannel, (call) async {
        wmCalls.add(call);
        if (call.method == 'isMinimized' || call.method == 'isMaximized') return false;
        return null;
      });
    });

    tearDown(() {
      DesktopWindow.instance.debugReset();
      AppLocale.use(AppLocale.zhCN);
      debugDesktop = null;
      messenger.setMockMethodCallHandler(windowsChannel, null);
      messenger.setMockMethodCallHandler(windowManagerChannel, null);
    });

    test('initializes native tray with localized labels and refreshes on locale switch via DesktopChannels', () async {
      await DesktopWindow.instance.debugInitTray();
      expect(DesktopWindow.instance.isTrayReady, isTrue);

      final initCall = winCalls.firstWhere((c) => c.method == 'trayInit');
      final initArgs = initCall.arguments! as Map;
      expect(initArgs['toolTip'], 'DSH Go');
      expect((initArgs['iconPath'] as String).endsWith(r'data\flutter_assets\desktop\app_icon.ico'), isTrue);
      final zhItems = (initArgs['items'] as List).cast<Map>();
      expect(zhItems.map((e) => e['label']).whereType<String>().toList(), ['打开', '配对手机', '检查更新', '使用软件渲染重启', '退出']);

      // DesktopChannels handles `dsh/notify` `updateChannels` by refreshing the tray menu,
      // while leaving `status` unimplemented so NotifyChannel reports unavailable on desktop.
      final statusRes = await DesktopChannels.handlers['dsh/notify']!('status', null);
      expect(identical(statusRes, DesktopChannels.notAvailable), isTrue);

      await DesktopChannels.handlers['dsh/notify']!('updateChannels', const {'locale': 'en'});
      final updateCall = winCalls.last;
      expect(updateCall.method, 'trayUpdate');
      final enItems = ((updateCall.arguments! as Map)['items'] as List).cast<Map>();
      expect(
        enItems.map((e) => e['label']).whereType<String>().toList(),
        ['Open', 'Pair a phone', 'Check for updates', 'Restart with software rendering', 'Quit'],
      );

      // Switching back to AppLanguage.system sends `locale: null` before MaterialApp updates AppLocale.current;
      // channels.dart must resolve the system locale directly instead of keeping the previous `en` labels.
      AppLocale.use(AppLocale.en);
      final binding = TestWidgetsFlutterBinding.instance;
      binding.platformDispatcher.localesTestValue = const [AppLocale.zhCN];
      addTearDown(binding.platformDispatcher.clearLocalesTestValue);

      await DesktopChannels.handlers['dsh/notify']!('updateChannels', const <String, Object?>{});
      final sysItems = ((winCalls.last.arguments! as Map)['items'] as List).cast<Map>();
      expect(sysItems.map((e) => e['label']).whereType<String>().toList(), ['打开', '配对手机', '检查更新', '使用软件渲染重启', '退出']);
    });

    test('native tray render-mode toggle persists mode and restarts cleanly (#3893)', () async {
      await DesktopWindow.instance.debugInitTray();
      expect(DesktopWindow.instance.isSoftwareRender, isFalse);

      const codec = StandardMethodCodec();
      await messenger.handlePlatformMessage(
        'dsh/windows',
        codec.encodeMethodCall(const MethodCall('onTrayAction', 'toggle_render_mode')),
        (_) {},
      );
      await pumpEventQueue();

      final setCall = winCalls.singleWhere((c) => c.method == 'setRenderMode');
      expect(setCall.arguments, {'mode': 'software', 'restart': true});
      expect(exitCodes, [0]);

      // In software mode, the tray offers restoring hardware rendering and toggles back to `auto`.
      DesktopWindow.instance.debugReset();
      DesktopWindow.instance.debugUseNativeWindowsTray = true;
      DesktopWindow.instance.debugQuitGrace = Duration.zero;
      winCalls.clear();
      exitCodes.clear();
      DesktopWindow.instance.debugExit = exitCodes.add;
      messenger.setMockMethodCallHandler(windowsChannel, (call) async {
        winCalls.add(call);
        if (call.method == 'getRenderMode') {
          return {'mode': 'software', 'effective': 'software', 'source': 'config', 'anglePlatform': 'swiftshader'};
        }
        return true;
      });

      await DesktopWindow.instance.debugInitTray();
      expect(DesktopWindow.instance.isSoftwareRender, isTrue);
      final swItems = ((winCalls.firstWhere((c) => c.method == 'trayInit').arguments! as Map)['items'] as List)
          .cast<Map>();
      expect(swItems.map((e) => e['label']).whereType<String>().toList(), ['打开', '配对手机', '检查更新', '恢复硬件渲染并重启', '退出']);

      await messenger.handlePlatformMessage(
        'dsh/windows',
        codec.encodeMethodCall(const MethodCall('onTrayAction', 'toggle_render_mode')),
        (_) {},
      );
      await pumpEventQueue();
      expect(winCalls.singleWhere((c) => c.method == 'setRenderMode').arguments, {'mode': 'auto', 'restart': true});
      expect(exitCodes, [0]);
    });

    test('failed setRenderMode keeps the app running instead of quitting (#3893)', () async {
      messenger.setMockMethodCallHandler(windowsChannel, (call) async {
        winCalls.add(call);
        if (call.method == 'getRenderMode') {
          return {'mode': 'auto', 'effective': 'hardware', 'source': 'default', 'anglePlatform': ''};
        }
        if (call.method == 'setRenderMode') {
          throw PlatformException(code: 'restart_failed', message: 'cannot relaunch');
        }
        return true;
      });
      await DesktopWindow.instance.debugInitTray();

      const codec = StandardMethodCodec();
      await messenger.handlePlatformMessage(
        'dsh/windows',
        codec.encodeMethodCall(const MethodCall('onTrayAction', 'toggle_render_mode')),
        (_) {},
      );
      await pumpEventQueue();
      expect(exitCodes, isEmpty);
      expect(DesktopWindow.instance.isSoftwareRender, isFalse);
    });

    test('tray actions open, pair, and quit drive window lifecycle and clean up tray once', () async {
      await DesktopWindow.instance.debugInitTray();

      // Close with closeToTray=true hides instead of quitting.
      DesktopWindow.instance.close();
      await pumpEventQueue();
      expect(wmCalls.map((c) => c.method), contains('hide'));
      expect(exitCodes, isEmpty);

      // Pair action before any listener sets pending flag and brings window forward.
      const codec = StandardMethodCodec();
      await messenger.handlePlatformMessage(
        'dsh/windows',
        codec.encodeMethodCall(const MethodCall('onTrayAction', 'pair')),
        (_) {},
      );
      await pumpEventQueue();
      expect(DesktopWindow.instance.consumePairRequest(), isTrue);
      expect(DesktopWindow.instance.consumePairRequest(), isFalse);
      expect(wmCalls.map((c) => c.method), containsAll(['show', 'focus']));

      // Quit removes tray icon cleanly once, disables preventClose, destroys window, and exits.
      await DesktopWindow.instance.quit();
      // Second quit call is a no-op (no double trayDestroy).
      await DesktopWindow.instance.quit();
      expect(winCalls.where((c) => c.method == 'trayDestroy'), hasLength(1));
      expect(wmCalls.map((c) => c.method), containsAll(['setPreventClose', 'destroy']));
      expect(exitCodes, [0]);
      expect(DesktopWindow.instance.isTrayReady, isFalse);
    });

    test('an initial Shell failure can recover, refreshes locale on restore, and a lost tray cannot hide the window', () async {
      messenger.setMockMethodCallHandler(windowsChannel, (call) async {
        winCalls.add(call);
        if (call.method == 'trayInit') throw PlatformException(code: 'tray_unavailable');
        return true;
      });
      await DesktopWindow.instance.debugInitTray();
      Future<void> notify(String event) => messenger.handlePlatformMessage(
        'dsh/windows',
        const StandardMethodCodec().encodeMethodCall(MethodCall('onTrayAction', event)),
        (_) {},
      );
      expect(DesktopWindow.instance.isTrayReady, isFalse);

      // Locale changed while the tray was unavailable: restoring must push the latest labels.
      await DesktopChannels.handlers['dsh/notify']!('updateChannels', const {'locale': 'en'});
      expect(winCalls.where((c) => c.method == 'trayUpdate'), isEmpty);

      await notify('restored');
      await pumpEventQueue();
      expect(DesktopWindow.instance.isTrayReady, isTrue);
      final restoredUpdates = winCalls.where((c) => c.method == 'trayUpdate').toList();
      expect(restoredUpdates, hasLength(1));
      final restoredItems = ((restoredUpdates.single.arguments! as Map)['items'] as List).cast<Map>();
      expect(
        restoredItems.map((e) => e['label']).whereType<String>().toList(),
        ['Open', 'Pair a phone', 'Check for updates', 'Restart with software rendering', 'Quit'],
      );

      await notify('unavailable');
      expect(DesktopWindow.instance.isTrayReady, isFalse);
      await notify('restored');
      await pumpEventQueue();
      expect(DesktopWindow.instance.isTrayReady, isTrue);
    });

    test('when tray initialization fails, close quits immediately instead of staying alive', () async {
      messenger.setMockMethodCallHandler(windowsChannel, (call) async {
        winCalls.add(call);
        if (call.method == 'trayInit') {
          throw PlatformException(code: 'tray_unavailable', message: 'no shell');
        }
        return true;
      });
      await DesktopWindow.instance.debugInitTray();
      expect(DesktopWindow.instance.isTrayReady, isFalse);

      DesktopWindow.instance.close();
      await pumpEventQueue();
      expect(wmCalls.map((c) => c.method), containsAllInOrder(['hide', 'setPreventClose', 'destroy']));
      expect(winCalls.where((c) => c.method == 'trayDestroy'), isEmpty);
      expect(exitCodes, [0]);
    });

    test('close-to-tray skips onBeforeQuit; quit hides first and runs it once before window destroy', () async {
      await DesktopWindow.instance.debugInitTray();
      final events = <String>[];
      var calls = 0;
      DesktopWindow.instance.onBeforeQuit = () async {
        calls++;
        events.add('beforeQuit');
        expect(wmCalls.map((c) => c.method), contains('hide'));
        expect(winCalls.where((c) => c.method == 'trayDestroy'), hasLength(1));
        expect(wmCalls.where((c) => c.method == 'destroy'), isEmpty);
      };

      DesktopWindow.instance.close();
      await pumpEventQueue();
      expect(calls, 0);
      expect(exitCodes, isEmpty);
      expect(wmCalls.where((c) => c.method == 'hide'), hasLength(1));

      await DesktopWindow.instance.quit();
      await DesktopWindow.instance.quit();
      expect(calls, 1);
      expect(events, ['beforeQuit']);
      expect(wmCalls.where((c) => c.method == 'hide'), hasLength(2));
      expect(wmCalls.map((c) => c.method), contains('destroy'));
      expect(exitCodes, [0]);
    });

    test('failing or hanging onBeforeQuit still destroys the window and exits', () async {
      await DesktopWindow.instance.debugInitTray();
      DesktopWindow.instance.onBeforeQuit = () async => throw StateError('boom');
      await DesktopWindow.instance.quit();
      expect(wmCalls.map((c) => c.method), contains('destroy'));
      expect(exitCodes, [0]);

      DesktopWindow.instance.debugReset();
      DesktopWindow.instance.debugUseNativeWindowsTray = true;
      DesktopWindow.instance.debugQuitGrace = Duration.zero;
      DesktopWindow.instance.debugBeforeQuitTimeout = const Duration(milliseconds: 50);
      wmCalls.clear();
      exitCodes.clear();
      DesktopWindow.instance.debugExit = exitCodes.add;
      await DesktopWindow.instance.debugInitTray();
      DesktopWindow.instance.onBeforeQuit = () => Future<void>.delayed(const Duration(seconds: 5));

      await DesktopWindow.instance.quit();
      expect(wmCalls.map((c) => c.method), contains('destroy'));
      expect(exitCodes, [0]);
    });
  });

  group('winmm feel_channel', () {
    late Directory tempDir;
    late List<({int addr, int flags})> calls;

    setUp(() {
      tempDir = Directory.systemTemp.createTempSync('dsh-feel-test-');
      calls = [];
      debugResetFeelChannel(
        playSound: (sound, module, flags) {
          calls.add((addr: sound.address, flags: flags));
          return 1;
        },
      );
    });

    tearDown(() {
      debugResetFeelChannel();
      if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
    });

    test('loads valid WAV, plays async non-blocking with SND_NODEFAULT, and stops on stop/stopPending', () async {
      final probe = await handleFeelChannel('probe', null) as Map;
      expect(probe, {'haptics': false, 'sounds': true});

      final wav = File('${tempDir.path}/press.wav')..writeAsBytesSync(_minimalWav());
      // Concurrent load of the same cue succeeds without double-allocating.
      await Future.wait([
        handleFeelChannel('load', {'press': wav.path}),
        handleFeelChannel('load', {'press': wav.path}),
      ]);

      await handleFeelChannel('play', 'press');
      expect(calls, hasLength(1));
      expect(calls.single.addr, isNot(0));
      // SND_MEMORY (0x04) | SND_ASYNC (0x01) | SND_NODEFAULT (0x02) == 0x07
      expect(calls.single.flags, 0x07);

      // Stopping an unrelated cue leaves the playing sound untouched.
      await handleFeelChannel('stop', 'other');
      expect(calls, hasLength(1));

      // stopPending cuts an active sound when the window hides.
      await handleFeelChannel('stopPending', null);
      expect(calls, hasLength(2));
      expect(calls.last, (addr: 0, flags: 0));

      // Playing an unknown cue is a silent no-op.
      await handleFeelChannel('play', 'missing');
      expect(calls, hasLength(2));
    });

    test('rejects missing or non-WAV files with clean PlatformException', () async {
      await expectLater(
        handleFeelChannel('load', {'gone': '${tempDir.path}/does-not-exist.wav'}),
        throwsA(isA<PlatformException>().having((e) => e.code, 'code', 'load_failed')),
      );

      final empty = File('${tempDir.path}/empty.wav')..writeAsBytesSync(const []);
      await expectLater(
        handleFeelChannel('load', {'empty': empty.path}),
        throwsA(isA<PlatformException>().having((e) => e.code, 'code', 'invalid_wav')),
      );

      final corrupt = File('${tempDir.path}/corrupt.wav')..writeAsBytesSync(utf8.encode('not a wave file!'));
      await expectLater(
        handleFeelChannel('load', {'corrupt': corrupt.path}),
        throwsA(isA<PlatformException>().having((e) => e.code, 'code', 'invalid_wav')),
      );
    });

    test('every checked-in assets/sounds/*.wav passes WAV validation and plays', () async {
      final soundFiles = Directory('assets/sounds').listSync().whereType<File>().toList();
      expect(soundFiles, isNotEmpty);
      final map = <String, String>{
        for (final f in soundFiles) f.uri.pathSegments.last.replaceAll('.wav', ''): f.path,
      };
      await handleFeelChannel('load', map);
      await handleFeelChannel('play', 'launch');
      expect(calls, hasLength(1));
      expect(calls.single.flags, 0x07);
      expect(calls.single.addr, isNot(0));
    });
  });
}

class _ReadyLocalHost extends LocalHost {
  _ReadyLocalHost({required super.place, required this.ready})
    : super(loadPackage: () async => AgentHostPackage(id: '2.0.0', files: const {}));

  final AgentHostPlace ready;

  @override
  Future<AgentHostPlace> ensure() async => ready;
}

class _FakeWindowsFirewall extends WindowsFirewallChannel {
  const _FakeWindowsFirewall(this._handler);

  final Future<WindowsFirewallResult> Function(String? program) _handler;

  @override
  Future<WindowsFirewallResult> allowHost({String? program}) => _handler(program);
}
