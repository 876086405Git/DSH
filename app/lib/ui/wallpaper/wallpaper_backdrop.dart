// The page behind 首页 / 对话 and the drawer over them: the custom wallpaper when one is in use,
// else the usual gradient ([AppBackdrop]). Settings and other pages keep the gradient, and so
// does every page with the system's high contrast on.
//
// The picture is baked once for this screen and mode (lib/wallpaper/wallpaper_render.dart) and
// only drawn after that; a new bake fades in over the old one. While it shows, text colours
// fainter than the secondary one are guarded for it (WallpaperLook.guardTheme), unless the user
// switched that off (CustomWallpaper.guard).
//
// An animated picture plays (lib/wallpaper/wallpaper_frames.dart) over the bake of its first
// frame, each frame painted by the backdrop's own painter. A clip plays (wallpaper_video.dart) on
// a texture over the bake of its poster, a layer of its own. Neither does with motion reduced, the
// playing switched off, the lightweight profile on (a clip), or this page covered by another; the
// bake alone shows then.
//
// [WallpaperBackdrop.scene] does the same for a page's own picture (a tavern chat's background)
// in place of the app's wallpaper: the gradient when it has none. A scene is always the guarded
// bake of its first frame.

import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../performance/performance_state.dart';
import '../../state/wallpaper_state.dart';
import '../../wallpaper/custom_wallpaper.dart';
import '../../wallpaper/wallpaper_frames.dart';
import '../../wallpaper/wallpaper_look.dart';
import '../../wallpaper/wallpaper_render.dart';
import '../../wallpaper/wallpaper_video.dart';
import '../chat/chat_header.dart' show ChatHeader;
import '../launch/launch_overlay.dart' show LaunchUnder;
import '../theme/theme.dart';

class WallpaperBackdrop extends ConsumerStatefulWidget {
  const WallpaperBackdrop({super.key, required this.child}) : scene = false, picture = null;

  /// [picture] instead of the app's wallpaper; null: the gradient.
  const WallpaperBackdrop.scene({super.key, required this.picture, required this.child}) : scene = true;

  final Widget child;

  /// A page's own picture ([picture]) rather than the app's wallpaper.
  final bool scene;
  final CustomWallpaper? picture;

  /// The composer and what's around it, over the navigation bar (dp).
  static const composerZone = 96.0;

  /// What the page [context] is on bakes for: the window, its bars, the page's look. Insets come
  /// from the view's own padding, so the keyboard doesn't ask for a new bake.
  static WallpaperFrame frameOf(BuildContext context) {
    final padding = MediaQuery.viewPaddingOf(context);
    return WallpaperFrame(
      size: MediaQuery.sizeOf(context),
      pixelRatio: MediaQuery.devicePixelRatioOf(context),
      look: WallpaperLook.of(context),
      top: padding.top + ChatHeader.barHeightOf(context) + 8,
      bottom: padding.bottom + composerZone,
      // The system's setting and the app's own (lib/app.dart folds it in).
      motion: !MediaQuery.disableAnimationsOf(context),
    );
  }

  @override
  ConsumerState<WallpaperBackdrop> createState() => _WallpaperBackdropState();
}

class _WallpaperBackdropState extends ConsumerState<WallpaperBackdrop> with SingleTickerProviderStateMixin {
  late final AnimationController _fade = AnimationController(vsync: this, duration: AppMotion.standard, value: 1)
    ..addStatusListener(_faded);

  /// The provider's image last taken (compared by identity), and this widget's own handles:
  /// the picture shown, and the one it is fading in over (null: the gradient).
  ui.Image? _taken;
  ui.Image? _image;
  ui.Image? _from;
  bool _fading = false;

  /// The wallpaper [_image] is a bake of; null for a scene's picture.
  CustomWallpaper? _shown;

  ThemeData? _theme;
  bool? _themeGuarded;
  ThemeData? _wallpaperTheme;

  @override
  void dispose() {
    _fade.dispose();
    _image?.dispose();
    _from?.dispose();
    super.dispose();
  }

  void _take(ui.Image? next, [CustomWallpaper? of, bool skipFade = false]) {
    _shown = next == null ? null : of;
    if (identical(next, _taken)) return;
    _taken = next;
    _from?.dispose();
    _from = _image;
    _image = next?.clone();
    if (skipFade || MediaQuery.disableAnimationsOf(context) || (_from == null && _image == null)) {
      _from?.dispose();
      _from = null;
      _fading = false;
      _fade.value = 1;
      return;
    }
    _fading = true;
    _fade.forward(from: 0);
  }

  void _faded(AnimationStatus status) {
    if (status != AnimationStatus.completed || !_fading || !mounted) return;
    setState(() {
      _from?.dispose();
      _from = null;
      _fading = false;
    });
  }

  /// [wallpaper]'s frames as they play over its bake for [frame].
  BackdropLive _live(CustomWallpaper wallpaper, WallpaperFrame frame) {
    final window = wallpaper.window(frame.size);
    final look = frame.look;
    return BackdropLive(
      // One decoder however many pages show it; it stops when none does.
      frames: ref.watch(pictureFramesProvider(WallpaperBake.motionSource(wallpaper))),
      window: Rect.fromLTRB(
        window.left / wallpaper.width,
        window.top / wallpaper.height,
        window.right / wallpaper.width,
        window.bottom / wallpaper.height,
      ),
      veilTop: look.veilTop,
      veilBottom: look.veilBottom,
      sigma: WallpaperBake.sigmaOf(wallpaper, frame),
      tone: wallpaper.toneFor(look.brightness).clamp(0.0, 1.0) * WallpaperBake.maxTone,
    );
  }

  /// [wallpaper]'s clip as it plays over the bake of its poster for [frame].
  BackdropVideo _video(CustomWallpaper wallpaper, WallpaperFrame frame) {
    // One player however many pages show it; it stops when none does.
    final clip = ref.watch(wallpaperVideoProvider(wallpaper.path))..volume = wallpaper.volume;
    final window = wallpaper.window(frame.size);
    final look = frame.look;
    return BackdropVideo(
      clip: clip,
      size: Size(wallpaper.width.toDouble(), wallpaper.height.toDouble()),
      window: Rect.fromLTRB(
        window.left / wallpaper.width,
        window.top / wallpaper.height,
        window.right / wallpaper.width,
        window.bottom / wallpaper.height,
      ),
      veilTop: look.veilTop,
      veilBottom: look.veilBottom,
      sigma: WallpaperBake.sigmaOf(wallpaper, frame),
      tone: wallpaper.toneFor(look.brightness).clamp(0.0, 1.0) * WallpaperBake.maxTone,
    );
  }

  @override
  Widget build(BuildContext context) {
    final frame = WallpaperBackdrop.frameOf(context);
    final lightweight = ref.watch(performanceDefaultsProvider.select((p) => p.lightweight));
    final highContrast = MediaQuery.maybeHighContrastOf(context) ?? false;
    final stored = highContrast || widget.scene ? null : ref.watch(customWallpaperProvider).value;
    final activeWallpaper = stored != null && stored.on ? stored : null;
    // A page under another one's route doesn't tick, and doesn't decode either; nor does the app
    // under the launch screen (a clip would be heard behind it).
    final on = frame.copyWith(lightweight: lightweight);
    final visible = TickerMode.valuesOf(context).enabled && !LaunchUnder.covers(context);
    BackdropVideo? video;
    if (highContrast) {
      // The system's high contrast: the plain page.
      _take(null);
    } else if (widget.scene) {
      final scene = widget.picture;
      if (scene == null) {
        _take(null);
      } else {
        final baked = ref.watch(sceneImageProvider((scene, frame)));
        // Not as the bake of [scene]: a scene neither plays nor goes unguarded.
        if (!baked.isLoading) _take(baked.value);
      }
    } else {
      final baked = ref.watch(wallpaperImageProvider(frame));
      final bakedFailed = !baked.isLoading && baked.value == null;
      // Start video playback or GIF decoding in parallel with the poster bake so warm players
      // render on frame 1 and cold opens never wait behind the full-screen poster decode/blur.
      final motion = activeWallpaper != null && !bakedFailed && on.plays(activeWallpaper) && visible;
      if (motion && activeWallpaper.video) {
        video = _video(activeWallpaper, on);
      } else if (motion) {
        ref.watch(pictureFramesProvider(WallpaperBake.motionSource(activeWallpaper)));
      }
      // While a new bake runs, the picture on screen stays; skip the fade-from-0 when a live video
      // texture is already covering the page so it never flashes when the poster finishes baking.
      if (!baked.isLoading) {
        _take(baked.value, stored, video != null && video.clip.texture != null);
      }
    }
    final shown = _shown;
    final live = shown != null && !shown.video && on.plays(shown) && visible ? _live(shown, on) : null;
    final picture = _image == null && !_fading && video == null
        ? null
        : BackdropPicture(
            image: _image,
            from: _from,
            fade: _fading ? _fade : kAlwaysCompleteAnimation,
            live: live,
            video: video,
          );
    final theme = Theme.of(context);
    final videoShowing = video != null && video.clip.texture != null;
    final hasBackdrop = _image != null || videoShowing;
    final guardSource = videoShowing ? (activeWallpaper ?? shown) : (shown ?? activeWallpaper);
    final guard = hasBackdrop && (guardSource?.guard ?? true);
    if (hasBackdrop && (!identical(theme, _theme) || _themeGuarded != guard)) {
      _theme = theme;
      _themeGuarded = guard;
      _wallpaperTheme = wallpaperThemeFor(guard ? frame.look.guardTheme(theme) : theme, guarded: guard);
    }
    // Always a Theme, so the page under it keeps its state when a wallpaper comes or goes.
    return AppBackdrop(
      picture: picture,
      child: Theme(data: hasBackdrop ? _wallpaperTheme! : theme, child: widget.child),
    );
  }
}

/// Returns [theme] marked with `DshSurfaces.hasWallpaper = true` and softened card/pill
/// surfaces for a custom wallpaper, keeping any theme pack's explicit `cardFill`.
@visibleForTesting
ThemeData wallpaperThemeFor(ThemeData theme, {bool guarded = true}) {
  final surfaces = theme.extension<DshSurfaces>();
  if (surfaces == null) return theme;
  final pack = theme.extension<DshThemeStyle>()?.pack;
  final overrides = pack == null
      ? null
      : (theme.brightness == Brightness.dark ? pack.palette.dark : pack.palette.light);
  final next = surfaces.forWallpaper(theme.brightness, preserveCardFill: overrides?.cardFill != null, guarded: guarded);
  return theme.copyWith(
    extensions: [
      for (final e in theme.extensions.values)
        if (e is! DshSurfaces) e,
      next,
    ],
  );
}
