// 声音与触感 (设置 → 界面): what the hand feels on a tap and what the ear hears
// when something happens. Android and iOS go through `dsh/feel`
// (android/.../feel/FeelPlugin.kt, ios/Runner/FeelChannel.swift), which plays
// each kind as the phone's finest effect; without it (HarmonyOS, Android 9 and
// older, tests) the haptics are Flutter's own HapticFeedback and there are no
// sounds.

import 'dart:async';
import 'dart:io';

import 'package:clock/clock.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// What a haptic means; the platform decides how it feels.
enum Haptic {
  /// A selection moved: a tab, a segment, a picker step, a drag across items.
  tick,

  /// A light press: a button, a chip, a row's action.
  tap,

  /// A firmer one: a long press opening a menu, a drag picking something up.
  press,

  /// The heaviest: a hold that went through.
  thud,

  /// A switch turned on, or off.
  on,
  off,

  /// Done; waiting on you; failed.
  success,
  warning,
  error,

  /// A reply coming in ([Feel.stream]).
  stream,
}

/// The UI sounds: assets/sounds/, made by tool/make_feel_sounds.py.
enum Cue {
  send('send'),
  done('done'),
  notice('notice'),
  error('error'),
  micOn('mic_on'),
  micOff('mic_off');

  const Cue(this.file);
  final String file;
}

/// A switch's onChanged with the toggle felt: `Switch(onChanged: feelToggle(set))`.
ValueChanged<bool>? feelToggle(ValueChanged<bool>? onChanged) => onChanged == null
    ? null
    : (value) {
        Feel.toggle(value);
        onChanged(value);
      };

@immutable
class FeelPrefs {
  const FeelPrefs({this.haptics = true, this.streamHaptics = true, this.sounds = true});

  final bool haptics;

  /// The light ticks while a reply streams in (under [haptics]).
  final bool streamHaptics;
  final bool sounds;

  FeelPrefs copyWith({bool? haptics, bool? streamHaptics, bool? sounds}) => FeelPrefs(
    haptics: haptics ?? this.haptics,
    streamHaptics: streamHaptics ?? this.streamHaptics,
    sounds: sounds ?? this.sounds,
  );
}

abstract final class Feel {
  static const _channel = MethodChannel('dsh/feel');
  static const _hapticsKey = 'feel.haptics';
  static const _streamKey = 'feel.stream_haptics';
  static const _soundsKey = 'feel.sounds';

  /// The closest two [stream] ticks come: about eleven a second.
  static const streamGap = Duration(milliseconds: 90);

  /// The person's choices; the settings rows listen to it.
  static final prefs = ValueNotifier(const FeelPrefs());

  static bool _nativeHaptics = false;
  static bool _nativeSounds = false;
  static bool _soundsLoaded = false;
  static DateTime? _lastStream;

  /// At startup: the stored choices, what the platform can do, and the
  /// sounds when they are on.
  static Future<void> load() async {
    final stored = await SharedPreferences.getInstance();
    prefs.value = FeelPrefs(
      haptics: stored.getBool(_hapticsKey) ?? true,
      streamHaptics: stored.getBool(_streamKey) ?? true,
      sounds: stored.getBool(_soundsKey) ?? true,
    );
    try {
      final probe = await _channel.invokeMapMethod<String, Object?>('probe');
      _nativeHaptics = probe?['haptics'] == true;
      _nativeSounds = probe?['sounds'] == true;
    } on MissingPluginException {
      return;
    }
    if (prefs.value.sounds) await _loadSounds();
  }

  static Future<void> set(FeelPrefs value) async {
    prefs.value = value;
    if (value.sounds) unawaited(_loadSounds());
    final stored = await SharedPreferences.getInstance();
    await Future.wait([
      stored.setBool(_hapticsKey, value.haptics),
      stored.setBool(_streamKey, value.streamHaptics),
      stored.setBool(_soundsKey, value.sounds),
    ]);
  }

  static void tick() => haptic(Haptic.tick);
  static void tap() => haptic(Haptic.tap);
  static void press() => haptic(Haptic.press);
  static void thud() => haptic(Haptic.thud);
  static void toggle(bool on) => haptic(on ? Haptic.on : Haptic.off);
  static void success() => haptic(Haptic.success);
  static void warning() => haptic(Haptic.warning);
  static void error() => haptic(Haptic.error);

  /// A reply grew: a light tick at most every [streamGap], only with the app
  /// in front.
  static void stream() {
    if (!prefs.value.streamHaptics || !_inFront) return;
    final now = clock.now();
    final last = _lastStream;
    if (last != null && now.difference(last) < streamGap) return;
    _lastStream = now;
    haptic(Haptic.stream);
  }

  static void haptic(Haptic kind) {
    if (!prefs.value.haptics) return;
    if (_nativeHaptics) {
      unawaited(_channel.invokeMethod<void>('haptic', kind.name));
      return;
    }
    unawaited(switch (kind) {
      Haptic.tick || Haptic.off || Haptic.stream => HapticFeedback.selectionClick(),
      Haptic.tap || Haptic.on => HapticFeedback.lightImpact(),
      Haptic.press || Haptic.success || Haptic.warning => HapticFeedback.mediumImpact(),
      Haptic.thud || Haptic.error => HapticFeedback.heavyImpact(),
    });
  }

  /// Plays [cue] when sounds are on and the app is in front. The ringer on
  /// silent (or the iPhone's silent switch) keeps it quiet.
  static void cue(Cue cue) {
    if (!prefs.value.sounds || !_nativeSounds || !_inFront) return;
    unawaited(_channel.invokeMethod<void>('play', cue.file));
  }

  static bool get _inFront => switch (WidgetsBinding.instance.lifecycleState) {
    null || AppLifecycleState.resumed => true,
    _ => false,
  };

  /// The native players read files: each sound goes to the cache once, named
  /// by its size so a changed sound is a new file.
  static Future<void> _loadSounds() async {
    if (!_nativeSounds || _soundsLoaded) return;
    _soundsLoaded = true;
    try {
      final dir = Directory('${(await getApplicationCacheDirectory()).path}/sounds');
      await dir.create(recursive: true);
      final files = <String, String>{};
      for (final cue in Cue.values) {
        final data = await rootBundle.load('assets/sounds/${cue.file}.wav');
        final file = File('${dir.path}/${cue.file}-${data.lengthInBytes}.wav');
        if (!file.existsSync()) {
          await file.writeAsBytes(data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes), flush: true);
        }
        files[cue.file] = file.path;
      }
      await _channel.invokeMethod<void>('load', files);
    } on FileSystemException {
      // A full or unwritable cache: no sounds this time; turning them on again retries.
      _soundsLoaded = false;
    }
  }

  @visibleForTesting
  static void debugReset({bool native = false}) {
    prefs.value = const FeelPrefs();
    _nativeHaptics = native;
    _nativeSounds = native;
    _soundsLoaded = false;
    _lastStream = null;
  }
}
