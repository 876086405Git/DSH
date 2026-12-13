// 声音与触感 (设置 → 界面): what the hand feels and the ear hears when something
// happens. The haptics are a small grammar (feel_patterns.dart); the sounds
// keep their beats (assets/sounds/, made by tool/make_feel_sounds.py).
//
// Android and iOS go through `dsh/feel` (android/.../feel/FeelPlugin.kt,
// ios/Runner/FeelChannel.swift), which get every pattern once at startup and
// play them as the phone's finest effects; without it (HarmonyOS, Android 9
// and older, tests) each beat is Flutter's own HapticFeedback and there are no
// sounds. Nothing is felt or heard with the app in the background. Android's
// sounds play at the media volume (the volume keys set it in the app), iOS's
// are system sounds at the ringer's; silent or vibrate keeps both quiet.

import 'dart:async';
import 'dart:io';
import 'dart:math' show max;

import 'package:clock/clock.dart';
import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'feel_patterns.dart';

export 'feel_patterns.dart' show Haptic;

/// The sounds: `assets/sounds/<file>.wav`.
enum Cue {
  send('send'),
  done('done'),
  approval('approval'),
  question('question'),
  error('error'),
  micOn('mic_on'),
  micOff('mic_off'),
  launch('launch'),
  modeWork('mode_work'),
  modeCompanion('mode_companion'),
  modeTavern('mode_tavern'),
  on('switch_on'),
  off('switch_off'),
  press('press'),
  thud('thud'),
  stopped('stopped'),
  settle('settle');

  const Cue(this.file);
  final String file;
}

/// What a reply adds as it streams in.
enum StreamBeat { words, paragraph, code }

final _paragraphBreak = RegExp(r'\n[ \t]*\n|\n(?:#{1,6} |[-*+] |\d+[.)] |> )');

/// A streaming reply's texture, piece by piece: inside a code block crisp, a new paragraph (or list
/// item, heading, quote, fence) a little firmer, words faint. Each piece is read on its own and a
/// few characters before it, so a long reply costs no more per piece than a short one.
class StreamTexture {
  /// How long the text was last time; -1 after a reset.
  int _last = -1;

  /// Its last few characters: the next text must go on from them to be the same reply.
  String _tail = '';

  /// Fences so far: odd while inside a code block.
  int _fences = 0;

  /// The run of backticks the text so far ends in: its third makes a fence, more are the same one.
  int _tickRun = 0;

  /// What [text] added since last time; null for the first piece after a reset, or for text that
  /// isn't the last one grown (a new reply, a restored one: they look alike, so neither is felt).
  StreamBeat? next(String text) {
    final last = _last;
    final grown = last >= 0 && text.length >= last && text.startsWith(_tail, last - _tail.length);
    if (!grown) {
      _fences = 0;
      _tickRun = 0;
      _fencesIn(text, 0);
      _remember(text);
      return null;
    }
    if (text.length == last) return null;
    final fences = _fencesIn(text, last);
    _remember(text);
    if (fences > 0) return StreamBeat.paragraph;
    if (_fences.isOdd) return StreamBeat.code;
    // A break counts only if it ends in the new text, so none is felt twice; it is looked for from
    // 8 characters back, for one split across pieces (`Intro\n##`, then ` Heading`).
    if (_paragraphBreak.allMatches(text, max(0, last - 8)).any((m) => m.end > last)) return StreamBeat.paragraph;
    return StreamBeat.words;
  }

  /// The fences [text] makes from [from] on, counted in: a run of backticks is a fence when its
  /// third arrives, in whichever piece that is.
  int _fencesIn(String text, int from) {
    var fences = 0;
    for (var i = from; i < text.length; i++) {
      if (text.codeUnitAt(i) == 0x60) {
        if (++_tickRun == 3) fences++;
      } else {
        _tickRun = 0;
      }
    }
    _fences += fences;
    return fences;
  }

  /// The next text starts a new reply.
  void reset() {
    _last = -1;
    _tail = '';
    _fences = 0;
    _tickRun = 0;
  }

  void _remember(String text) {
    _last = text.length;
    _tail = text.substring(max(0, text.length - 8));
  }
}

/// A shared row's or button's onTap with the tap felt, unless the screen's handler feels the touch
/// its own way: `InkWell(onTap: feelTap(open))`. [kind] for a firmer one: `feelTap(menu, Haptic.press)`.
VoidCallback? feelTap(VoidCallback? onTap, [Haptic kind = Haptic.tap]) =>
    onTap == null ? null : () => Feel.unlessFelt(onTap, kind);

/// A long press's handler, felt firmer: [feelTap] with [Haptic.press].
VoidCallback? feelPress(VoidCallback? onLongPress) => feelTap(onLongPress, Haptic.press);

/// A checkbox's onChanged with the check felt like a switch: `Checkbox(onChanged: feelCheck(set))`.
ValueChanged<bool?>? feelCheck(ValueChanged<bool?>? onChanged) => onChanged == null
    ? null
    : (value) {
        Feel.toggle(value ?? false);
        onChanged(value);
      };

/// A choice among several picked (a radio, a chip): `onChanged: feelPick(set)`.
ValueChanged<T>? feelPick<T>(ValueChanged<T>? onChanged) => onChanged == null
    ? null
    : (value) {
        Feel.tick();
        onChanged(value);
      };

/// A pull-to-refresh's onRefresh, felt as the pull lets go past its line.
Future<void> Function() feelRefresh(Future<void> Function() onRefresh) => () {
  Feel.threshold();
  return onRefresh();
};

/// A switch's onChanged with the toggle felt: `Switch(onChanged: feelToggle(set))`.
ValueChanged<bool>? feelToggle(ValueChanged<bool>? onChanged) => onChanged == null
    ? null
    : (value) {
        Feel.toggle(value);
        onChanged(value);
      };

@immutable
class FeelPrefs {
  const FeelPrefs({this.haptics = true, this.streamHaptics = true, this.sounds = true, this.launchSound = true});

  final bool haptics;

  /// The texture while a reply streams in: its words, paragraphs and tools (under [haptics]).
  final bool streamHaptics;
  final bool sounds;

  /// The launch screen's sound (under [sounds]).
  final bool launchSound;

  FeelPrefs copyWith({bool? haptics, bool? streamHaptics, bool? sounds, bool? launchSound}) => FeelPrefs(
    haptics: haptics ?? this.haptics,
    streamHaptics: streamHaptics ?? this.streamHaptics,
    sounds: sounds ?? this.sounds,
    launchSound: launchSound ?? this.launchSound,
  );
}

abstract final class Feel {
  static const _channel = MethodChannel('dsh/feel');
  static const _hapticsKey = 'feel.haptics';
  static const _streamKey = 'feel.stream_haptics';
  static const _soundsKey = 'feel.sounds';
  static const _launchKey = 'feel.launch_sound';

  /// The closest two texture beats come: about eleven a second.
  static const streamGap = Duration(milliseconds: 90);

  /// A paragraph's beat may come this soon after a word's.
  static const breakGap = Duration(milliseconds: 45);

  /// The person's choices; the settings rows listen to it.
  static final prefs = ValueNotifier(const FeelPrefs());

  static bool _nativeHaptics = false;
  static bool _nativeSounds = false;
  static final _fineMotor = ValueNotifier(true);
  static DateTime? _lastDetent;

  /// Haptics asked for so far: [unlessFelt] tells whether a handler asked for one.
  static int _asked = 0;
  static bool _probeDone = false;
  static bool _restDeferred = false;
  static Future<bool>? _launchLoading;
  static Future<bool>? _restLoading;
  static Future<Directory>? _soundsDirFuture;
  static DateTime? _lastTexture;

  static final _restCues = [
    for (final cue in Cue.values)
      if (cue != Cue.launch) cue,
  ];

  /// Precomputed FNV-1a digests for `assets/sounds/*.wav` (kept in sync by
  /// `app/tool/make_feel_sounds.py` and verified by `test/feel/feel_test.dart`)
  /// so cold starts can reuse cached WAV files without reading 3 MB from
  /// [rootBundle] every time.
  @visibleForTesting
  static const soundDigests = <Cue, String>{
    Cue.send: '2a8db7e4',
    Cue.done: '3845468a',
    Cue.approval: '991481f9',
    Cue.question: 'ea6b830a',
    Cue.error: '579be1ec',
    Cue.micOn: '179df6b5',
    Cue.micOff: '6b75ac6e',
    Cue.launch: 'e83317b',
    Cue.modeWork: '2650fcbc',
    Cue.modeCompanion: 'd4725eb2',
    Cue.modeTavern: 'b582c47a',
    Cue.on: '69555071',
    Cue.off: 'f20e2a9b',
    Cue.press: '4bd1fe5a',
    Cue.thud: '85c02e36',
    Cue.stopped: 'b1c01f1b',
    Cue.settle: 'bf32ca5d',
  };

  /// The launch sound waiting for its file; [hush] drops it.
  static Object? _pendingLaunch;

  /// Done once the launch sound is loaded, or once it is clear it won't be. Made as [load] starts:
  /// that runs alongside the first frames, so [launch] may come before it has reached the sounds.
  static Completer<void>? _launchReady;

  /// The launch sound reached the player.
  static bool _launchLoaded = false;

  /// The remaining non-launch sounds reached the player.
  static bool _restLoaded = false;

  /// Done once the stored choices are read (made as [load] starts): [launch] decides with them.
  static Completer<void>? _prefsLoaded;

  /// Leaving the front retires queued feedback before this app is active again.
  static AppLifecycleListener? _lifecycle;

  static void _launchSettled() {
    final ready = _launchReady;
    if (ready != null && !ready.isCompleted) ready.complete();
  }

  /// At startup: the stored choices, what the platform can do, the patterns, and the sounds when
  /// they are on (the launch sound first: it is the one wanted soonest).
  ///
  /// When [deferRest] is true, only [Cue.launch] loads immediately; call [loadRestSounds] once the
  /// first frame / launch settles so the remaining 16 WAVs stay off the cold-start path.
  static Future<void> load({bool deferRest = false}) async {
    final prefsLoaded = _prefsLoaded = Completer<void>();
    _launchReady = Completer<void>();
    _restDeferred = deferRest;
    _probeDone = false;
    try {
      final stored = await SharedPreferences.getInstance();
      prefs.value = FeelPrefs(
        haptics: stored.getBool(_hapticsKey) ?? true,
        streamHaptics: stored.getBool(_streamKey) ?? true,
        sounds: stored.getBool(_soundsKey) ?? true,
        launchSound: stored.getBool(_launchKey) ?? true,
      );
      prefsLoaded.complete();
      try {
        final probe = await _channel.invokeMapMethod<String, Object?>('probe');
        _nativeHaptics = probe?['haptics'] == true;
        _nativeSounds = probe?['sounds'] == true;
        _fineMotor.value = _nativeHaptics && (probe?['motor'] == 'composed' || probe?['motor'] == 'tuned');
        _probeDone = true;
        if (_nativeSounds) _watchPending();
        if (_nativeHaptics) {
          await _channel.invokeMethod<void>('patterns', {
            for (final h in Haptic.values) h.name: [for (final b in h.beats) b.wire],
          });
        }
      } on MissingPluginException {
        return;
      }
      if (prefs.value.sounds) {
        final launchOk = await _loadLaunchSound();
        if (launchOk && !_restDeferred && prefs.value.sounds) {
          await _loadRestSounds();
        }
      }
    } finally {
      if (!prefsLoaded.isCompleted) prefsLoaded.complete();
      _launchSettled();
    }
  }

  /// Loads the 16 non-launch WAVs deferred by `load(deferRest: true)`. Safe to
  /// call before or after [load] finishes probing.
  static Future<void> loadRestSounds() async {
    _restDeferred = false;
    if (!_probeDone || !_nativeSounds || !prefs.value.sounds) return;
    await _loadRestSounds();
  }

  static Future<void> set(FeelPrefs value) async {
    if (!value.haptics) _cancelTimedBeats();
    prefs.value = value;
    if (value.sounds) {
      _restDeferred = false;
      unawaited(_loadAllSounds());
    }
    final stored = await SharedPreferences.getInstance();
    await Future.wait([
      stored.setBool(_hapticsKey, value.haptics),
      stored.setBool(_streamKey, value.streamHaptics),
      stored.setBool(_soundsKey, value.sounds),
      stored.setBool(_launchKey, value.launchSound),
    ]);
  }

  static void tick() => haptic(Haptic.tick);
  static void tap() => haptic(Haptic.tap);

  /// The closest two [detent]s come: past that the finger is moving too fast to feel each step.
  static const detentGap = Duration(milliseconds: 35);

  /// A slider (or picker) passed one of its steps.
  static void detent() {
    final now = clock.now();
    final since = _lastDetent == null ? null : now.difference(_lastDetent!);
    // A clock set back counts as long enough.
    if (since != null && !since.isNegative && since < detentGap) return;
    _lastDetent = now;
    haptic(Haptic.detent);
  }

  /// A drag crossed the line where letting go acts, or went back over it.
  static void threshold() => haptic(Haptic.threshold);

  /// Runs a touch's [handler], then feels [kind] unless the handler felt something of its own (a
  /// jump's tick, a delete's thud, a switch's on): one touch, one beat, the most telling one.
  static void unlessFelt(VoidCallback handler, [Haptic kind = Haptic.tap]) {
    final asked = _asked;
    handler();
    if (_asked == asked) haptic(kind);
  }

  /// The motor plays faint, quick beats crisply: a linear one (Android's composition primitives or
  /// the maker's tuned clicks, the iPhone's Taptic Engine). HarmonyOS's (Flutter's own feedback)
  /// counts as one. On a rotor the [Haptic.isFine] ones are left out. Listenable: the probe may
  /// answer after the settings rows are built.
  static ValueListenable<bool> get fineMotor => _fineMotor;

  /// A long press opening a menu, or picking something up.
  static void press() => moment(Haptic.press, Cue.press);

  /// Something deleted, or a hold that went all the way.
  static void thud() => moment(Haptic.thud, Cue.thud);

  /// A switch turned [on] or off.
  static void toggle(bool on) => on ? moment(Haptic.on, Cue.on) : moment(Haptic.off, Cue.off);

  /// Something you watched to the end landed: a download, an install, an unpack, a sign-in. Weak
  /// then strong, and the done chime: the same as a long turn finishing. [once]: one landing shown
  /// in more than one place (a page and the capsule over it, two screens waiting on one install)
  /// is felt once within [finishedOnce] when each passes the same key.
  static void finished({Object? once}) {
    if (once != null) {
      final now = clock.now();
      _finishedAt.removeWhere((_, at) => now.difference(at) >= finishedOnce);
      if (_finishedAt.containsKey(once)) return;
      _finishedAt[once] = now;
    }
    moment(Haptic.success, Cue.done);
  }

  static const finishedOnce = Duration(seconds: 5);
  static final _finishedAt = <Object, DateTime>{};

  /// A haptic and its sound together: [cue] where there is one.
  static void moment(Haptic kind, [Cue? sound]) {
    haptic(kind);
    if (sound != null) cue(sound);
  }

  /// A reply grew by [beat]: a texture beat at most every [streamGap] (a paragraph's sooner).
  static void stream([StreamBeat beat = StreamBeat.words]) => _texture(switch (beat) {
    StreamBeat.words => Haptic.stream,
    StreamBeat.paragraph => Haptic.streamBreak,
    StreamBeat.code => Haptic.streamCode,
  });

  /// A tool started, came back or failed while the reply is on screen.
  static void tool({bool? ok}) => _texture(switch (ok) {
    null => Haptic.toolStart,
    true => Haptic.toolDone,
    false => Haptic.toolFail,
  });

  static void _texture(Haptic kind) {
    if (!prefs.value.streamHaptics) return;
    final now = clock.now();
    final last = _lastTexture;
    final gap = kind == Haptic.stream || kind == Haptic.streamCode ? streamGap : breakGap;
    if (last != null && now.difference(last) < gap) return;
    _lastTexture = now;
    haptic(kind);
  }

  static void haptic(Haptic kind) {
    _asked++;
    if (!prefs.value.haptics || !_inFront) return;
    if (kind.isFine && !_fineMotor.value) return;
    if (_nativeHaptics) {
      unawaited(_channel.invokeMethod<void>('haptic', kind.name).catchError((Object _) {}));
      return;
    }
    final taps = [
      for (final beat in kind.beats)
        if (beat.swell == 0) beat,
    ];
    // A swell alone is nothing Flutter's own can play.
    if (taps.isEmpty) return;
    if (!_timedBeats) {
      // One beat, the strongest: the rhythm needs timers that would outlive a test.
      _flutterBeat(taps.reduce((a, b) => b.intensity > a.intensity ? b : a));
      return;
    }
    for (final beat in taps) {
      if (beat.at == 0) {
        _flutterBeat(beat);
      } else {
        _watchPending();
        final timers = _beatsToCome.putIfAbsent(kind, () => []);
        late final Timer timer;
        timer = Timer(Duration(milliseconds: beat.at), () {
          timers.remove(timer);
          if (_inFront && prefs.value.haptics) _flutterBeat(beat);
        });
        timers.add(timer);
      }
    }
  }

  /// HarmonyOS has no `dsh/feel`: the beats are timed here.
  static bool _timedBeats = Platform.operatingSystem == 'ohos';

  /// The timed beats still to come, by haptic: [hush] cancels the launch's.
  static final _beatsToCome = <Haptic, List<Timer>>{};

  static void _cancelTimedBeats() {
    for (final timers in _beatsToCome.values) {
      for (final timer in timers) {
        timer.cancel();
      }
    }
    _beatsToCome.clear();
  }

  @visibleForTesting
  static set debugTimedBeats(bool value) => _timedBeats = value;

  /// The nearest of Flutter's four.
  static void _flutterBeat(Beat beat) => unawaited(switch (beat.intensity) {
    < .42 => HapticFeedback.selectionClick(),
    < .62 => HapticFeedback.lightImpact(),
    < .85 => HapticFeedback.mediumImpact(),
    _ => HapticFeedback.heavyImpact(),
  });

  /// Plays [cue] when sounds are on and the app is in front. The ringer on silent (or the
  /// iPhone's silent switch) keeps it quiet.
  static void cue(Cue cue) {
    if (!prefs.value.sounds || !_nativeSounds || !_inFront) return;
    if (cue != Cue.launch && !_restLoaded && (_restDeferred || _restLoading != null)) {
      unawaited(() async {
        await loadRestSounds();
        if (_restLoaded && prefs.value.sounds && _nativeSounds && _inFront) {
          await _channel.invokeMethod<void>('play', cue.file).catchError((Object _) {});
        }
      }());
      return;
    }
    unawaited(_channel.invokeMethod<void>('play', cue.file).catchError((Object _) {}));
  }

  /// The launch screen's motion starts: its haptic, and its sound if that is loaded within [wait]
  /// (late, it would no longer belong to the picture).
  static Future<void> launch({Duration wait = const Duration(milliseconds: 250)}) async {
    final pending = _pendingLaunch = Object();
    final started = clock.now();
    // Whether [done] is done, waiting for it until [wait] after the start at most.
    Future<bool> settled(Completer<void>? done) async {
      if (done == null) return false;
      if (done.isCompleted) return true;
      final left = wait - clock.now().difference(started);
      if (left <= Duration.zero) return false;
      var inTime = true;
      await done.future.timeout(
        left,
        onTimeout: () {
          inTime = false;
        },
      );
      return inTime;
    }

    // The stored choices first (read or not by then, it goes on with what there is).
    await settled(_prefsLoaded);
    // Skipped while it waited: the picture it belongs to is gone.
    if (!identical(pending, _pendingLaunch)) return;
    haptic(Haptic.launch);
    final ready = prefs.value.launchSound && await settled(_launchReady);
    if (!identical(pending, _pendingLaunch)) return;
    _pendingLaunch = null;
    if (ready && _launchLoaded && prefs.value.launchSound) cue(Cue.launch);
  }

  /// Cuts [cue] short: on Android a sound still ringing stops (an iOS system sound plays out), and a
  /// launch sound still waiting for its file doesn't start. The launch's haptic stops with it: the
  /// native side stops the haptic of the same name, and HarmonyOS's timed beats are cancelled here.
  static void hush(Cue cue) {
    if (cue == Cue.launch) {
      _pendingLaunch = null;
      for (final timer in _beatsToCome.remove(Haptic.launch) ?? const <Timer>[]) {
        timer.cancel();
      }
    }
    if (!_nativeSounds && !_nativeHaptics) return;
    unawaited(_channel.invokeMethod<void>('stop', cue.file).catchError((Object _) {}));
  }

  static void _watchPending() {
    _lifecycle ??= AppLifecycleListener(onHide: _stopPending, onPause: _stopPending);
  }

  static void _stopPending() {
    _cancelTimedBeats();
    if (_nativeSounds) unawaited(_channel.invokeMethod<void>('stopPending').catchError((Object _) {}));
  }

  static bool get _inFront => switch (WidgetsBinding.instance.lifecycleState) {
    null || AppLifecycleState.resumed => true,
    _ => false,
  };

  static Future<void> _loadAllSounds() async {
    final launchOk = await _loadLaunchSound();
    if (launchOk && prefs.value.sounds) await _loadRestSounds();
  }

  // A full or unwritable cache, or a sound or player that wouldn't load: no sounds this time;
  // turning them on again retries.
  static Future<bool> _loadLaunchSound() => _launchLoading ??= _readSounds(const [Cue.launch]).then<bool>(
    (ok) {
      if (!ok) _launchLoading = null;
      _launchSettled();
      return ok;
    },
    onError: (Object _) {
      _launchLoading = null;
      _launchSettled();
      return false;
    },
  );

  static Future<bool> _loadRestSounds() => _restLoading ??= _readSounds(_restCues).then<bool>(
    (ok) {
      if (ok) {
        _restLoaded = true;
      } else {
        _restLoading = null;
      }
      return ok;
    },
    onError: (Object _) {
      _restLoading = null;
      return false;
    },
  );

  @visibleForTesting
  static Future<Directory> Function()? debugCacheDir;

  static Future<Directory> _ensureSoundsDir() => _soundsDirFuture ??= () async {
    final base = await (debugCacheDir ?? getApplicationCacheDirectory)();
    final dir = Directory('${base.path}/sounds');
    await dir.create(recursive: true);
    return dir;
  }().catchError((Object error, StackTrace stack) {
    _soundsDirFuture = null;
    Error.throwWithStackTrace(error, stack);
  });

  /// The native players read files: each sound goes to the cache once, named by what is in it, and
  /// is written whole before it takes that name.
  static Future<bool> _readSounds(Iterable<Cue> batch) async {
    if (!_nativeSounds) return true;
    try {
      final dir = await _ensureSoundsDir();
      final files = <String, String>{};
      for (final cue in batch) {
        final known = soundDigests[cue];
        if (known != null) {
          final cached = File('${dir.path}/${cue.file}-$known.wav');
          if (await cached.exists()) {
            files[cue.file] = cached.path;
            continue;
          }
        }
        final data = await rootBundle.load('assets/sounds/${cue.file}.wav');
        final bytes = data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes);
        final file = File('${dir.path}/${cue.file}-${_digest(bytes)}.wav');
        if (!await file.exists()) {
          final part = File('${file.path}.part');
          await part.writeAsBytes(bytes, flush: true);
          await part.rename(file.path);
        }
        files[cue.file] = file.path;
      }
      await _channel.invokeMethod<void>('load', files);
      if (files.containsKey(Cue.launch.file)) {
        _launchLoaded = true;
        _launchSettled();
      }
      return true;
    } on FileSystemException {
      return false;
    }
  }

  /// FNV-1a over the length and every 61st byte: a regenerated sound changes nearly all of them.
  static String _digest(Uint8List bytes) {
    var hash = 0x811c9dc5 ^ bytes.length;
    for (var i = 0; i < bytes.length; i += 61) {
      hash = ((hash ^ bytes[i]) * 0x01000193) & 0xffffffff;
    }
    return hash.toRadixString(16);
  }

  @visibleForTesting
  static String debugDigest(Uint8List bytes) => _digest(bytes);

  @visibleForTesting
  static void debugReset({bool native = false, bool fineMotor = true}) {
    prefs.value = const FeelPrefs();
    _fineMotor.value = fineMotor;
    _lastDetent = null;
    _nativeHaptics = native;
    _nativeSounds = native;
    _probeDone = native;
    _restDeferred = false;
    _launchLoading = native ? Future.value(true) : null;
    _restLoading = native ? Future.value(true) : null;
    _soundsDirFuture = null;
    debugCacheDir = null;
    _lastTexture = null;
    _finishedAt.clear();
    _pendingLaunch = null;
    _launchReady = native ? (Completer<void>()..complete()) : null;
    _launchLoaded = native;
    _restLoaded = native;
    _lifecycle?.dispose();
    _lifecycle = null;
    _prefsLoaded = null;
    _timedBeats = Platform.operatingSystem == 'ohos';
    _cancelTimedBeats();
  }
}
