import 'dart:async';
import 'dart:ui';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'app.dart';
import 'desktop/local_computer.dart' show LocalComputerController, localHostProvider, thisComputerOverrides;
import 'desktop/platform.dart';
import 'desktop/this_computer.dart' show thisComputerProvider;
import 'desktop/ui/window_controls.dart' show windowControlsProvider;
import 'desktop/window.dart';
import 'dev/frame_probe.dart';
import 'diagnostics/app_error_log.dart';
import 'feel/feel.dart';
import 'launch/launch_state.dart';
import 'links/page_links.dart' show registerPageLink, tavernPageLink;
import 'runtime/local_paths.dart';
import 'state/agent_backend_state.dart' show AgentBackendChoiceController;
import 'state/hosts_state.dart' show HostRef;
import 'state/locale_state.dart';
import 'ui/common/third_party_licenses.dart';
import 'ui/fx/metal/metal_shader.dart';
import 'ui/fx/waves/distortion_wave.dart';
import 'ui/settings/font_licenses.dart';
import 'ui/tavern/tavern_home_page.dart';
import 'ui/theme/theme.dart';

Future<void> main([List<String> args = const []]) => runWithFrameProbe(() => _startApp(args));

Future<void> _startApp([List<String> args = const []]) async {
  if (!frameProbeEnabled) SteadyFrameBinding();
  WidgetsFlutterBinding.ensureInitialized();
  appErrorCapture.install();
  // The first frame is already in the chosen language (设置 → 语言), and is the launch
  // window's own picture (启动画面, lib/launch/launch_state.dart).
  // Preload language, launch frame, local paths, and startup agent so frame 1
  // enters the configured engine directly without flashing DSH.
  await Future.wait([
    AppLanguageController.load(),
    LaunchController.begin(),
    LocalPaths.load(),
    AgentBackendChoiceController.preload(defaultHost: isDesktop ? HostRef.thisComputer : HostRef.local),
  ]);
  // MIT / OFL notices must ship with the APK, not just the sources.
  // 声音与触感: the stored choices and the launch sound first; the remaining 16 WAVs
  // and shader warmups defer until after the first frame / launch settles.
  unawaited(Feel.load(deferRest: true));
  registerThirdPartyLicenses();
  registerFontLicenses();
  // dshgo://open/tavern: the page lives in ui/, which links/ does not import.
  registerPageLink(tavernPageLink, () => const TavernHomePage());
  // Edge-to-edge with transparent system bars; pages refine the icon brightness
  // through AnnotatedRegion(dshSystemOverlay(...)).
  if (isDesktop) {
    // No system bars to colour; the window is set up (frameless, remembered place, tray) first.
    await DesktopWindow.instance.init(startMinimized: args.contains('--minimized'));
    final container = ProviderContainer(
      overrides: [...thisComputerOverrides(), windowControlsProvider.overrideWithValue(DesktopWindow.instance)],
    );
    DesktopWindow.instance.onBeforeQuit = () => container.exists(thisComputerProvider)
        ? (container.read(thisComputerProvider.notifier) as LocalComputerController).stopForQuit()
        : container.read(localHostProvider).stop();
    runApp(UncontrolledProviderScope(container: container, child: const DshApp()));
  } else {
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    SystemChrome.setSystemUIOverlayStyle(dshSystemOverlay(PlatformDispatcher.instance.platformBrightness));
    runApp(const ProviderScope(child: DshApp()));
  }
  _scheduleDeferredWarmup();
}

void _scheduleDeferredWarmup() {
  void runWarmup() {
    unawaited(Feel.loadRestSounds());
    // The effects' shaders load off the launch path so the first wave or metal
    // word is ready without contending with cold start or the whale motion.
    unawaited(DistortionWave.precache());
    unawaited(MetalShader.load());
  }

  WidgetsBinding.instance.addPostFrameCallback((_) {
    final launch = LaunchController.active.value;
    if (launch == null || launch.phase == LaunchPhase.leaving || launch.phase == LaunchPhase.gone) {
      runWarmup();
      return;
    }
    void onLaunch() {
      if (launch.phase == LaunchPhase.leaving || launch.phase == LaunchPhase.gone) {
        launch.removeListener(onLaunch);
        runWarmup();
      }
    }

    launch.addListener(onLaunch);
  });
}
