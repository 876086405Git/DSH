// Desktop clipboard paste & file drag-and-drop tests:
// - Windows `dsh/windows` clipboard channel mapping & platform gating
// - Real local-file path reading (images, documents, directories, imagesOnly, limits)
// - DesktopFileDrop / DesktopDropOverlay active-scope routing (TickerMode, pushed routes, tray coexistence)
// - Composer (normal + fullscreen) and HiveInput Ctrl+V, IME safety, text fallback, and context-menu Paste

import 'dart:async';
import 'dart:io';

import 'package:dsh_app/desktop/clipboard_attachments.dart';
import 'package:dsh_app/desktop/file_drop.dart';
import 'package:dsh_app/desktop/platform.dart';
import 'package:dsh_app/desktop/ui/file_drop_overlay.dart';
import 'package:dsh_app/desktop/window.dart';
import 'package:dsh_app/l10n/l10n.dart';
import 'package:dsh_app/state/attachments.dart';
import 'package:dsh_app/ui/chat/composer.dart';
import 'package:dsh_app/ui/hive/hive_bits.dart';
import 'package:dsh_app/ui/hive/hive_files.dart';
import 'package:dsh_client/dsh_client.dart' show HiveAttachmentLimits;
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../chat/support/harness.dart';

Uint8List _minimalPng() => Uint8List.fromList([
  0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, // PNG signature
  0x00, 0x00, 0x00, 0x0D, 0x49, 0x48, 0x44, 0x52, // IHDR
  0x00, 0x00, 0x00, 0x01, 0x00, 0x00, 0x00, 0x01,
  0x08, 0x06, 0x00, 0x00, 0x00, 0x1F, 0x15, 0xC4, 0x89,
]);

Widget _host(Widget child) => MaterialApp(
  locale: AppLocale.zhCN,
  localizationsDelegates: const [L10n.delegate, ...GlobalMaterialLocalizations.delegates],
  supportedLocales: AppLocale.supported,
  theme: testTheme(Brightness.light),
  home: Scaffold(body: child),
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  setUp(() {
    AppLocale.use(AppLocale.zhCN);
  });

  tearDown(() {
    debugDesktop = null;
    DesktopFileDrop.instance.debugReset();
    DesktopWindow.instance.debugReset();
    messenger.setMockMethodCallHandler(const MethodChannel('dsh/windows'), null);
    messenger.setMockMethodCallHandler(SystemChannels.platform, null);
  });

  group('WindowsDesktopClipboardReader', () {
    const channel = MethodChannel('dsh/windows');

    test('returns none / false off Windows without touching the channel', () async {
      var called = false;
      messenger.setMockMethodCallHandler(channel, (_) async {
        called = true;
        return true;
      });
      const reader = WindowsDesktopClipboardReader(isWindows: false);
      expect(await reader.hasAttachment(), isFalse);
      expect(await reader.readAttachment(), isA<DesktopClipboardNone>());
      expect(called, isFalse);
    });

    test('maps image, files, image_too_large, none, and MissingPluginException', () async {
      final calls = <MethodCall>[];
      var mode = 'image';
      messenger.setMockMethodCallHandler(channel, (call) async {
        calls.add(call);
        if (call.method == 'hasClipboardAttachment') return mode != 'none';
        return switch (mode) {
          'image' => {'kind': 'image', 'bytes': _minimalPng(), 'mimeType': 'image/png'},
          'files' => {
            'kind': 'files',
            'paths': [r'C:\a.png', r'C:\b.pdf'],
          },
          'too_large' => {'kind': 'image_too_large'},
          'none' => {'kind': 'none'},
          'missing' => throw MissingPluginException(),
          _ => null,
        };
      });

      const reader = WindowsDesktopClipboardReader(isWindows: true);
      expect(await reader.hasAttachment(), isTrue);

      final img = await reader.readAttachment(maxImageBytes: 12345);
      expect(img, isA<DesktopClipboardImage>());
      expect((img as DesktopClipboardImage).bytes, _minimalPng());
      expect(calls.last.arguments, {'maxImageBytes': 12345});

      mode = 'files';
      final files = await reader.readAttachment();
      expect(files, isA<DesktopClipboardFiles>());
      expect((files as DesktopClipboardFiles).paths, [r'C:\a.png', r'C:\b.pdf']);

      mode = 'too_large';
      expect(await reader.readAttachment(), isA<DesktopClipboardImageTooLarge>());

      mode = 'none';
      expect(await reader.hasAttachment(), isFalse);
      expect(await reader.readAttachment(), isA<DesktopClipboardNone>());

      mode = 'missing';
      expect(await reader.readAttachment(), isA<DesktopClipboardNone>());
    });
  });

  group('readAttachmentFilePaths & readDesktopClipboardAttachments', () {
    late Directory tempDir;

    setUp(() {
      tempDir = Directory.systemTemp.createTempSync('dsh-paste-drop-');
    });

    tearDown(() {
      if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
    });

    test('sniffs images vs files, skips directories with notice, and enforces imagesOnly', () async {
      final imgFile = File('${tempDir.path}/shot.png')..writeAsBytesSync(_minimalPng());
      final docFile = File('${tempDir.path}/notes.txt')..writeAsStringSync('hello world 12345');
      final subDir = Directory('${tempDir.path}/folder')..createSync();

      final mixed = await readAttachmentFilePaths([subDir.path, imgFile.path, docFile.path]);
      expect(mixed.attachments, hasLength(2));
      expect(mixed.attachments[0].name, 'shot.png');
      expect(mixed.attachments[0].isImage, isTrue);
      expect(mixed.attachments[1].name, 'notes.txt');
      expect(mixed.attachments[1].isImage, isFalse);
      expect(mixed.problem, appL10n.desktopFoldersNotSupported);

      final imagesOnly = await readAttachmentFilePaths([docFile.path, imgFile.path], imagesOnly: true);
      expect(imagesOnly.attachments, hasLength(1));
      expect(imagesOnly.attachments.single.name, 'shot.png');
      expect(imagesOnly.problem, appL10n.stateShareImagesOnly);
    });

    test('clipboard none returns null even when tray is full so plain text still pastes', () async {
      final none = await readDesktopClipboardAttachments(
        const _FakeClipboardReader(DesktopClipboardNone()),
        limit: 0,
        heldBytes: 0,
      );
      expect(none, isNull);

      final full = await readDesktopClipboardAttachments(
        _FakeClipboardReader(DesktopClipboardImage(_minimalPng())),
        limit: 0,
        heldBytes: 0,
      );
      expect(full, isNotNull);
      expect(full!.attachments, isEmpty);
      expect(full.problem, appL10n.chatAttachmentLimit(maxAttachments));
    });

    test('admitHiveDrafts enforces HiveAttachmentLimits consistently', () {
      const HiveAttachmentLimits limits = (maxFiles: 2, maxFileBytes: 100, maxMessageBytes: 150);
      final a = DraftAttachment(name: 'a.txt', bytes: Uint8List(80));
      final b = DraftAttachment(name: 'b.txt', bytes: Uint8List(80)); // exceeds maxMessageBytes with a
      final c = DraftAttachment(name: 'c.txt', bytes: Uint8List(50));
      final d = DraftAttachment(name: 'd.txt', bytes: Uint8List(10)); // exceeds maxFiles

      final res = admitHiveDrafts(limits, const [], [a, b, c, d]);
      expect(res.ok.map((e) => e.name), ['a.txt', 'c.txt']);
      expect(res.problem, isNotNull);
    });
  });

  group('DesktopFileDrop & DesktopDropOverlay', () {
    const channel = MethodChannel('dsh/windows');
    const codec = StandardMethodCodec();

    testWidgets('shows hover curtain, routes drops only to active visible route, and coexists with tray', (
      tester,
    ) async {
      debugDesktop = true;
      DesktopFileDrop.instance.debugIsWindows = true;
      SharedPreferences.setMockInitialValues({});
      DesktopWindow.instance.debugUseNativeWindowsTray = true;

      final dropEnabledCalls = <bool>[];
      messenger.setMockMethodCallHandler(channel, (call) async {
        if (call.method == 'setDropEnabled') {
          dropEnabledCalls.add(call.arguments as bool);
          return true;
        }
        if (call.method == 'trayInit' || call.method == 'trayDestroy') return true;
        return null;
      });
      messenger.setMockMethodCallHandler(const MethodChannel('window_manager'), (call) async {
        if (call.method == 'isMinimized' || call.method == 'isMaximized') return false;
        return null;
      });

      await DesktopWindow.instance.debugInitTray();
      final droppedFirst = <List<String>>[];
      final droppedSecond = <List<String>>[];
      var firstVisible = true;

      late StateSetter rebuild;
      await tester.pumpWidget(
        _host(
          StatefulBuilder(
            builder: (context, setState) {
              rebuild = setState;
              return Stack(
                children: [
                  TickerMode(
                    enabled: firstVisible,
                    child: DesktopDropOverlay(
                      enabled: true,
                      onDrop: droppedFirst.add,
                      child: const SizedBox.expand(child: Text('tab-1')),
                    ),
                  ),
                  TickerMode(
                    enabled: !firstVisible,
                    child: DesktopDropOverlay(
                      enabled: true,
                      imagesOnly: true,
                      onDrop: droppedSecond.add,
                      child: const SizedBox.expand(child: Text('tab-2')),
                    ),
                  ),
                ],
              );
            },
          ),
        ),
      );
      await tester.pump();

      expect(dropEnabledCalls, [true]);

      // Hover shows localized count overlay on tab-1.
      await messenger.handlePlatformMessage(
        'dsh/windows',
        codec.encodeMethodCall(const MethodCall('onDropHover', {'active': true, 'count': 2})),
        (_) {},
      );
      await tester.pumpAndSettle();
      expect(find.text(appL10n.desktopDropTitleCount(2)), findsOneWidget);
      expect(find.text(appL10n.desktopDropHint), findsOneWidget);

      // Drop lands in tab-1 and clears overlay.
      await messenger.handlePlatformMessage(
        'dsh/windows',
        codec.encodeMethodCall(const MethodCall('onDropFiles', [r'C:\pic.png'])),
        (_) {},
      );
      await tester.pumpAndSettle();
      expect(droppedFirst, [
        [r'C:\pic.png'],
      ]);
      expect(droppedSecond, isEmpty);
      expect(find.text(appL10n.desktopDropTitleCount(2)), findsNothing);

      // Switch active tab via TickerMode -> tab-2 gets hover (imagesOnly hint) and drop.
      rebuild(() => firstVisible = false);
      await tester.pump();
      await messenger.handlePlatformMessage(
        'dsh/windows',
        codec.encodeMethodCall(const MethodCall('onDropHover', {'active': true, 'count': 1})),
        (_) {},
      );
      await tester.pumpAndSettle();
      expect(find.text(appL10n.desktopDropImagesOnlyHint), findsOneWidget);

      await messenger.handlePlatformMessage(
        'dsh/windows',
        codec.encodeMethodCall(const MethodCall('onDropFiles', [r'C:\second.png'])),
        (_) {},
      );
      await tester.pumpAndSettle();
      expect(droppedSecond, [
        [r'C:\second.png'],
      ]);

      // Tray action over the same `dsh/windows` channel still works alongside drop.
      await messenger.handlePlatformMessage(
        'dsh/windows',
        codec.encodeMethodCall(const MethodCall('onTrayAction', 'pair')),
        (_) {},
      );
      await tester.pump();
      expect(DesktopWindow.instance.consumePairRequest(), isTrue);

      // Pushing a page over the chat disables native drop until popped.
      final navigator = Navigator.of(tester.element(find.text('tab-2')));
      unawaited(navigator.push(MaterialPageRoute<void>(builder: (_) => const Scaffold(body: Text('settings')))));
      await tester.pumpAndSettle();
      expect(dropEnabledCalls.last, isFalse);

      navigator.pop();
      await tester.pumpAndSettle();
      expect(dropEnabledCalls.last, isTrue);

      messenger.setMockMethodCallHandler(const MethodChannel('window_manager'), null);
    });
  });

  group('Composer & HiveInput desktop paste', () {
    testWidgets('Composer intercepts Ctrl+V for attachments, falls back to text, and works in fullscreen', (
      tester,
    ) async {
      debugDesktop = true;
      final controller = TextEditingController();
      final focus = FocusNode();
      addTearDown(() {
        controller.dispose();
        focus.dispose();
      });

      var clipboardText = 'plain clipboard text';
      messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
        if (call.method == 'Clipboard.getData') return <String, Object?>{'text': clipboardText};
        if (call.method == 'Clipboard.hasStrings') return <String, Object?>{'value': clipboardText.isNotEmpty};
        return null;
      });

      var attachmentAvailable = true;
      var pasteCalls = 0;
      var fullscreen = false;
      late StateSetter rebuild;

      await tester.pumpWidget(
        _host(
          StatefulBuilder(
            builder: (context, setState) {
              rebuild = setState;
              return Align(
                alignment: Alignment.bottomCenter,
                child: Composer(
                  controller: controller,
                  focusNode: focus,
                  fullscreen: fullscreen,
                  onFullscreenChanged: (v) => setState(() => fullscreen = v),
                  connected: true,
                  running: false,
                  onSend: () {},
                  onStop: () {},
                  onDesktopPaste: () async {
                    pasteCalls++;
                    return attachmentAvailable;
                  },
                  hasDesktopClipboardAttachment: () async => attachmentAvailable,
                ),
              );
            },
          ),
        ),
      );

      await tester.tap(find.byType(TextField));
      await tester.pump();

      // 1. Clipboard has an image/file -> handled by onDesktopPaste, no text inserted.
      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.keyV);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.keyV);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await tester.pump();
      expect(pasteCalls, 1);
      expect(controller.text, isEmpty);

      // 2. IME composing -> Ctrl+V is ignored.
      controller.value = const TextEditingValue(
        text: 'ni',
        selection: TextSelection.collapsed(offset: 2),
        composing: TextRange(start: 0, end: 2),
      );
      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.keyV);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.keyV);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await tester.pump();
      expect(pasteCalls, 1);

      // 3. No attachment on clipboard -> falls back cleanly to Flutter text paste.
      controller.value = TextEditingValue.empty;
      attachmentAvailable = false;
      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.keyV);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.keyV);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await tester.pump();
      expect(pasteCalls, 2);
      expect(controller.text, 'plain clipboard text');

      // 4. Fullscreen draft mode also intercepts Ctrl+V for attachments.
      attachmentAvailable = true;
      rebuild(() => fullscreen = true);
      await tester.pumpAndSettle();
      focus.requestFocus();
      await tester.pump();
      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.keyV);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.keyV);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await tester.pump();
      expect(pasteCalls, 3);
    });

    testWidgets('Composer right-click context menu shows Paste when clipboard only has an image', (tester) async {
      debugDesktop = true;
      final controller = TextEditingController();
      final focus = FocusNode();
      addTearDown(() {
        controller.dispose();
        focus.dispose();
      });

      // Clipboard has NO text (simulates screenshot / Explorer file copy).
      messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
        if (call.method == 'Clipboard.getData') return null;
        if (call.method == 'Clipboard.hasStrings') return <String, Object?>{'value': false};
        return null;
      });

      var pasted = 0;
      await tester.pumpWidget(
        _host(
          Align(
            alignment: Alignment.bottomCenter,
            child: Composer(
              controller: controller,
              focusNode: focus,
              connected: true,
              running: false,
              onSend: () {},
              onStop: () {},
              onDesktopPaste: () async {
                pasted++;
                return true;
              },
              hasDesktopClipboardAttachment: () async => true,
            ),
          ),
        ),
      );

      final field = find.byType(TextField);
      await tester.tap(field);
      await tester.pump();

      // Open context menu via right-click (secondary mouse button).
      final center = tester.getCenter(field);
      final gesture = await tester.startGesture(center, kind: PointerDeviceKind.mouse, buttons: kSecondaryMouseButton);
      await gesture.up();
      await tester.pumpAndSettle();

      final pasteButton = find.text('粘贴');
      expect(pasteButton, findsOneWidget);
      await tester.tap(pasteButton);
      await tester.pumpAndSettle();
      expect(pasted, 1);
    });

    testWidgets('HiveInput intercepts Ctrl+V for attachments and falls back to plain text', (tester) async {
      debugDesktop = true;
      final focus = FocusNode();
      addTearDown(focus.dispose);

      messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
        if (call.method == 'Clipboard.getData') return <String, Object?>{'text': 'hive text'};
        if (call.method == 'Clipboard.hasStrings') return <String, Object?>{'value': true};
        return null;
      });

      var hasAttachment = true;
      var pasteCalls = 0;
      await tester.pumpWidget(
        _host(
          Padding(
            padding: const EdgeInsets.all(16),
            child: HiveInput(
              hint: '说点什么…',
              focusNode: focus,
              onSend: (_) async => true,
              onDesktopPaste: () async {
                pasteCalls++;
                return hasAttachment;
              },
              hasDesktopClipboardAttachment: () async => hasAttachment,
            ),
          ),
        ),
      );

      await tester.tap(find.byType(TextField));
      await tester.pump();

      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.keyV);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.keyV);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await tester.pump();
      expect(pasteCalls, 1);
      expect(tester.widget<TextField>(find.byType(TextField)).controller!.text, isEmpty);

      hasAttachment = false;
      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.keyV);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.keyV);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await tester.pump();
      expect(pasteCalls, 2);
      expect(tester.widget<TextField>(find.byType(TextField)).controller!.text, 'hive text');
    });
  });
}

class _FakeClipboardReader implements DesktopClipboardReader {
  const _FakeClipboardReader(this._data);

  final DesktopClipboardAttachment _data;

  @override
  Future<bool> hasAttachment() async => _data is! DesktopClipboardNone;

  @override
  Future<DesktopClipboardAttachment> readAttachment({int maxImageBytes = maxImageBytes}) async => _data;
}
