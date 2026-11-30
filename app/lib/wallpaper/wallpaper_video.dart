// A clip as the wallpaper, playing: one player for the whole app ([wallpaperVideoProvider]), on
// the platform's texture (`dsh/launch_clip`, as a custom launch screen's clip), looping, at the
// wallpaper's volume (0, the default, is silent; the ringer on silent or vibrate keeps it quiet).
//
// Like an animated picture (wallpaper_frames.dart) it plays only while a page shows it: the
// provider lives while a backdrop watches it, and a page under another page's route doesn't. The
// app in the background (or hidden) pauses it; back in front, it goes on. Only losing focus
// (the shade pulled down, the other side of a split screen tapped) doesn't: it is still seen.
// Until its first frame is on the texture, the bake of its poster shows in its place.

import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../launch/launch_video.dart';
import '../ui/theme/backdrop.dart' show BackdropClip;

/// The wallpaper clip at [String] (its path), playing while watched.
final wallpaperVideoProvider = Provider.autoDispose.family<WallpaperVideo, String>((ref, path) {
  final video = WallpaperVideo(path);
  ref.onDispose(video.dispose);
  return video;
});

class WallpaperVideo extends ChangeNotifier implements BackdropClip, ClipListener {
  WallpaperVideo(this.path, {LaunchClipChannel? channel}) : _channel = channel ?? LaunchClipChannel.instance {
    _life = AppLifecycleListener(onStateChange: _lifecycle);
    unawaited(_open());
  }

  final String path;
  final LaunchClipChannel _channel;
  late final AppLifecycleListener _life;

  int? _texture;
  int _rotation = 0;
  bool _showing = false;
  bool _disposed = false;
  bool _playing = false;
  double _volume = 0;

  /// The app is where it can be seen.
  bool _front = switch (WidgetsBinding.instance.lifecycleState) {
    AppLifecycleState.paused || AppLifecycleState.hidden || AppLifecycleState.detached => false,
    _ => true,
  };

  @override
  int? get texture => _showing ? _texture : null;

  @override
  int get quarterTurns => _rotation ~/ 90;

  /// 0–1; set by whoever shows it, from the wallpaper.
  double get volume => _volume;
  set volume(double value) {
    final v = value.clamp(0.0, 1.0);
    if (v == _volume) return;
    _volume = v;
    if (_texture case final id?) unawaited(_channel.setVolume(id, v));
  }

  Future<void> _open() async {
    final opened = await _channel.open(path, loop: true, volume: _volume);
    if (opened == null) return;
    final id = opened.texture;
    if (_disposed) {
      unawaited(_channel.close(id));
      return;
    }
    _texture = id;
    _rotation = opened.rotation;
    _channel.listen(id, this);
    // The volume may have been set while it opened.
    unawaited(_channel.setVolume(id, _volume));
    _follow();
  }

  void _lifecycle(AppLifecycleState state) {
    _front = switch (state) {
      AppLifecycleState.paused || AppLifecycleState.hidden || AppLifecycleState.detached => false,
      AppLifecycleState.resumed || AppLifecycleState.inactive => true,
    };
    _follow();
  }

  /// Plays in front, holds where it is behind.
  void _follow() {
    final id = _texture;
    if (id == null || _disposed || _playing == _front) return;
    _playing = _front;
    unawaited(_front ? _channel.play(id) : _channel.pause(id));
  }

  @override
  void clipShowing() {
    if (_showing || _disposed) return;
    _showing = true;
    notifyListeners();
  }

  /// A looping clip only ends when it can't go on: its last frame stays.
  @override
  void clipDone() {}

  @override
  void dispose() {
    _disposed = true;
    _life.dispose();
    if (_texture case final id?) unawaited(_channel.close(id));
    super.dispose();
  }
}
