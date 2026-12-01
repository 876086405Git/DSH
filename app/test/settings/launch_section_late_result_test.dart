import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:dsh_app/launch/custom_launch.dart';
import 'package:dsh_app/launch/launch_import.dart';
import 'package:dsh_app/runtime/container_paths.dart';
import 'package:dsh_app/state/app_icon_state.dart';
import 'package:dsh_app/state/launch_screen_state.dart';
import 'package:dsh_app/ui/settings/appearance/launch_screen_section.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../shell/golden_harness.dart';

class _HeldImport extends LaunchImport {
  final reply = Completer<(CustomLaunch?, LaunchImportProblem?)>();
  int started = 0;
  bool finished = false;

  @override
  Future<(CustomLaunch?, LaunchImportProblem?)> pick({CustomLaunch? previous}) async {
    started++;
    try {
      return await reply.future;
    } finally {
      finished = true;
    }
  }
}

class _Launcher extends LauncherIconChannel {
  const _Launcher();

  @override
  Future<AppIconState?> state() async => const AppIconState(current: AppIcon.mist);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('settings during a pending launch import', () {
    late Directory directory;
    late _HeldImport importer;
    late ProviderContainer container;

    setUp(() {
      SharedPreferences.setMockInitialValues({});
      directory = Directory.systemTemp.createTempSync('launch-choice-');
      Directory('${directory.path}/launch').createSync();
      importer = _HeldImport();
      container = ProviderContainer(overrides: [launchImportProvider.overrideWithValue(importer)]);
    });

    tearDown(() {
      container.dispose();
      directory.deleteSync(recursive: true);
    });

    CustomLaunch media(String name, {bool clip = false}) {
      final file = File('${directory.path}/launch/$name')..createSync();
      final poster = clip ? (File('${file.path}.png')..createSync()).path : null;
      return CustomLaunch(
        kind: clip ? LaunchMediaKind.video : LaunchMediaKind.image,
        path: file.path,
        poster: poster,
        width: 64,
        height: 32,
        audio: clip,
      );
    }

    test('default tapped during a first import keeps the new file available but disabled', () async {
      await container.read(customLaunchProvider.future);
      final controller = container.read(customLaunchProvider.notifier);
      final result = controller.choose();
      await controller.use(false);
      final chosen = media('new.png');
      importer.reply.complete((chosen, null));
      expect(await result, isNull);
      expect(await CustomLaunch.load(), chosen.copyWith(on: false));
    });

    test('replacement retains later fit, background, mute and default without carrying over the crop', () async {
      final old = media('prior.mp4', clip: true).copyWith(zoom: 3);
      final chosen = media('new.mp4', clip: true);
      await CustomLaunch.save(old);
      await container.read(customLaunchProvider.future);
      final controller = container.read(customLaunchProvider.notifier);
      final result = controller.choose();
      await controller.setFit(LaunchFit.center);
      await controller.setBackdrop(LaunchBackdrop.black);
      await controller.setSound(false);
      await controller.use(false);
      importer.reply.complete((chosen, null));
      expect(await result, isNull);
      expect(
        await CustomLaunch.load(),
        chosen.copyWith(on: false, fit: LaunchFit.center, backdrop: LaunchBackdrop.black, sound: false),
      );
      expect(File(old.path).existsSync(), isFalse);
      expect(File(old.poster!).existsSync(), isFalse);
    });

    test('choosing fill again during import overrides centered fit on the new picture', () async {
      await CustomLaunch.save(media('prior.png'));
      await container.read(customLaunchProvider.future);
      final controller = container.read(customLaunchProvider.notifier);
      final result = controller.choose();
      await controller.setFit(LaunchFit.center);
      await controller.setFit(LaunchFit.fill);
      final chosen = media('logo.png').copyWith(fit: LaunchFit.center);
      importer.reply.complete((chosen, null));
      expect(await result, isNull);
      expect(await CustomLaunch.load(), chosen.copyWith(fit: LaunchFit.fill));
    });

    test('an ordinary import from default preserves the imported picture defaults', () async {
      await CustomLaunch.save(media('prior.mp4', clip: true).copyWith(on: false, sound: false));
      await container.read(customLaunchProvider.future);
      final result = container.read(customLaunchProvider.notifier).choose();
      final chosen = media('logo.png').copyWith(fit: LaunchFit.center);
      importer.reply.complete((chosen, null));
      expect(await result, isNull);
      expect(await CustomLaunch.load(), chosen);
    });

    test('a previous clip preference write cannot leave the saved picture pointing at the removed clip', () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
      const channel = MethodChannel('dsh/runtime');
      final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(channel, (call) async => {'supportRoot': directory.path});
      ContainerPaths.resetForTest();
      addTearDown(() {
        ContainerPaths.resetForTest();
        messenger.setMockMethodCallHandler(channel, null);
        debugDefaultTargetPlatformOverride = null;
      });

      final old = media('prior.mp4', clip: true);
      final chosen = media('new.png');
      await CustomLaunch.save(old);
      await container.read(customLaunchProvider.future);
      final controller = container.read(customLaunchProvider.notifier);
      final result = controller.choose();
      final mute = controller.setSound(false);
      importer.reply.complete((chosen, null));
      await mute;
      expect(await result, isNull);
      expect(File(old.path).existsSync(), isFalse);
      expect(await CustomLaunch.load(), chosen);
    });
  });

  for (final success in [false, true]) {
    testWidgets('launch selection ${success ? 'success' : 'cancellation'} after page pop is owned', (tester) async {
      SharedPreferences.setMockInitialValues({});
      final directory = Directory.systemTemp.createTempSync('launch-late-result-');
      final image = File('${directory.path}/selected.png')
        ..writeAsBytesSync(
          base64Decode('iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+aX1cAAAAASUVORK5CYII='),
        );
      final custom = CustomLaunch(kind: LaunchMediaKind.image, path: image.path, width: 1, height: 1);
      final importer = _HeldImport();
      ProviderContainer? container;
      try {
        await tester.pumpWidget(
          goldenApp(
            brightness: Brightness.light,
            overrides: [
              launchImportProvider.overrideWithValue(importer),
              launcherIconChannelProvider.overrideWithValue(const _Launcher()),
            ],
            home: Builder(
              builder: (context) {
                container = ProviderScope.containerOf(context, listen: false);
                return Scaffold(
                  body: TextButton(
                    onPressed: () => Navigator.of(context).push<void>(
                      MaterialPageRoute<void>(
                        builder: (_) => Scaffold(
                          appBar: AppBar(title: const Text('Launch settings')),
                          body: const SingleChildScrollView(child: LaunchScreenSection()),
                        ),
                      ),
                    ),
                    child: const Text('Open launch settings'),
                  ),
                );
              },
            ),
          ),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.text('Open launch settings'));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('launch-custom')));
        await tester.pump();
        expect(importer.started, 1, reason: 'the real section action must own the pending import');
        expect(importer.finished, false);

        // Pop only the settings route. The App scope and real controller survive.
        final back = find.byType(BackButton);
        expect(back, findsOneWidget);
        await tester.tap(back);
        await tester.pumpAndSettle();
        expect(find.byType(LaunchScreenSection), findsNothing);
        expect(importer.finished, false);
        expect(tester.takeException(), isNull);

        importer.reply.complete(success ? (custom, null) : (null, LaunchImportProblem.cancelled));
        await tester.pumpAndSettle();
        expect(importer.finished, true);
        expect(tester.takeException(), isNull, reason: 'late completion must not read a disposed widget ref');
        expect(container!.read(customLaunchProvider).value?.path, success ? image.path : null);
        final prefs = await SharedPreferences.getInstance();
        expect(prefs.getString(CustomLaunch.prefsKey), success ? contains(image.path) : isNull);
      } finally {
        // Release the input even when a preceding assertion fails; no predicted
        // native-success gate or timeout is needed to join this real seam.
        if (!importer.reply.isCompleted) importer.reply.complete((null, LaunchImportProblem.cancelled));
        await tester.pump();
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump();
        directory.deleteSync(recursive: true);
      }
    });
  }
}
