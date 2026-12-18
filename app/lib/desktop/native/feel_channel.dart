// `dsh/feel` on Windows: the sounds. There are no haptics on a computer, so `probe` says so and
// the app skips them. Each WAV is read into memory once and played through winmm's PlaySoundW,
// which mixes nothing: a new sound cuts the one still playing, fine for short interface cues.

import 'dart:ffi';
import 'dart:io';

import 'package:ffi/ffi.dart';
import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:flutter/services.dart' show PlatformException;

import '../channels.dart';

const _sndAsync = 0x0001;
const _sndNoDefault = 0x0002;
const _sndMemory = 0x0004;

typedef _PlaySoundC = Int32 Function(Pointer<Void> sound, Pointer<Void> module, Uint32 flags);
typedef PlaySoundFn = int Function(Pointer<Void> sound, Pointer<Void> module, int flags);

PlaySoundFn? _resolvedPlaySound;
bool _playSoundChecked = false;

@visibleForTesting
PlaySoundFn? debugPlaySoundOverride;

PlaySoundFn? _playSound() {
  final override = debugPlaySoundOverride;
  if (override != null) return override;
  if (_playSoundChecked) return _resolvedPlaySound;
  _playSoundChecked = true;
  if (!Platform.isWindows) return null;
  try {
    _resolvedPlaySound = DynamicLibrary.open('winmm.dll').lookupFunction<_PlaySoundC, PlaySoundFn>('PlaySoundW');
  } on Object {
    _resolvedPlaySound = null;
  }
  return _resolvedPlaySound;
}

/// Cue name to its WAV in native memory (kept for the life of the process: PlaySound reads it
/// while it plays).
final _loaded = <String, Pointer<Uint8>>{};
String? _playing;

/// Minimal RIFF/WAVE header check so an empty or corrupt cache file is never handed to
/// `PlaySoundW(SND_MEMORY)`.
bool _isValidWav(List<int> bytes) =>
    bytes.length >= 12 &&
    bytes[0] == 0x52 &&
    bytes[1] == 0x49 &&
    bytes[2] == 0x46 &&
    bytes[3] == 0x46 &&
    bytes[8] == 0x57 &&
    bytes[9] == 0x41 &&
    bytes[10] == 0x56 &&
    bytes[11] == 0x45;

Future<Object?> handleFeelChannel(String method, Object? arguments) async {
  final playSound = _playSound();
  switch (method) {
    case 'probe':
      return {'haptics': false, 'sounds': playSound != null};
    case 'load':
      if (playSound == null) return null;
      if (arguments is! Map) {
        throw PlatformException(code: 'invalid_args', message: 'expected cue map');
      }
      for (final entry in arguments.entries) {
        final name = entry.key;
        final path = entry.value;
        if (name is! String || path is! String) continue;
        if (_loaded.containsKey(name)) continue;
        final List<int> bytes;
        try {
          bytes = await File(path).readAsBytes();
        } on FileSystemException catch (error) {
          throw PlatformException(code: 'load_failed', message: error.message);
        }
        // Re-check after the await so overlapping loads never overwrite and leak native memory.
        if (_loaded.containsKey(name)) continue;
        if (!_isValidWav(bytes)) {
          throw PlatformException(code: 'invalid_wav', message: 'sound "$name" is empty or not a WAV file');
        }
        final buffer = malloc<Uint8>(bytes.length);
        buffer.asTypedList(bytes.length).setAll(0, bytes);
        _loaded[name] = buffer;
      }
      return null;
    case 'play':
      if (playSound == null || arguments is! String) return null;
      final data = _loaded[arguments];
      if (data == null) return null;
      _playing = arguments;
      playSound(data.cast(), nullptr, _sndMemory | _sndAsync | _sndNoDefault);
      return null;
    case 'stop':
      if (playSound != null && _playing == arguments) _stop(playSound);
      return null;
    case 'stopPending':
      if (playSound != null && _playing != null) _stop(playSound);
      return null;
  }
  return DesktopChannels.notAvailable;
}

void _stop(PlaySoundFn playSound) {
  _playing = null;
  // Passing nullptr with flags 0 stops any active asynchronous sound for this process.
  playSound(nullptr, nullptr, 0);
}

@visibleForTesting
void debugResetFeelChannel({PlaySoundFn? playSound}) {
  for (final ptr in _loaded.values) {
    malloc.free(ptr);
  }
  _loaded.clear();
  _playing = null;
  debugPlaySoundOverride = playSound;
  _resolvedPlaySound = null;
  _playSoundChecked = false;
}
