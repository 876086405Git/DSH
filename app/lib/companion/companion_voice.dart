// Her voice. Off until the person turns it on (Pro C205/C309: first silent).
// The source is theirs to pick (companion_voice_source.dart): the phone's own
// text-to-speech, or an external speech API whose audio the app fetches
// sentence by sentence and plays in order. Both play through the native side
// (android CompanionVoicePlugin.kt, channel `dsh/companion_voice`); the app
// keeps no audio once a sentence has played.

import 'dart:async';
import 'dart:collection';
import 'dart:io';
import 'dart:math';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart' show CharacterRange;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';

import '../phone/phone_channel.dart';
import '../speech/deepseek_speech.dart';
import '../speech/speech_audio.dart';
import '../speech/speech_out.dart';
import '../state/android_features.dart';
import 'companion_agent_phone_tools.dart' show companionPhoneWindow;
import 'companion_voice_source.dart';

enum CompanionVoiceEventType {
  start,
  range,
  done,
  stopped,
  error,

  /// The external voice failed for this sentence; the phone's own reads it.
  fallback,
}

class CompanionVoiceEvent {
  const CompanionVoiceEvent(this.type, this.id, {this.start, this.end, this.loudness});

  final CompanionVoiceEventType type;
  final String id;

  /// For [CompanionVoiceEventType.range]: the characters being spoken now.
  final int? start;
  final int? end;

  /// For [CompanionVoiceEventType.start] of fetched WAV audio: how open her
  /// mouth should be every 40 ms (companionLoudness).
  final List<double>? loudness;
}

/// The native side, as it is.
class CompanionVoice {
  CompanionVoice([MethodChannel? channel]) : _channel = channel ?? const MethodChannel('dsh/companion_voice') {
    _channel.setMethodCallHandler(_heard);
  }

  final MethodChannel _channel;
  final _events = StreamController<CompanionVoiceEvent>.broadcast();

  /// Her pitch and pace in the phone's own voice: a little higher than its default.
  static const pitch = 1.12;
  static const rate = 1.0;

  Stream<CompanionVoiceEvent> get events => _events.stream;

  Future<void> _heard(MethodCall call) async {
    if (call.method != 'event') return;
    final args = call.arguments;
    if (args is! Map) return;
    final type = CompanionVoiceEventType.values.asNameMap()[args['type']];
    final id = args['id'];
    if (type == null || id is! String) return;
    _events.add(
      CompanionVoiceEvent(type, id, start: (args['start'] as num?)?.toInt(), end: (args['end'] as num?)?.toInt()),
    );
  }

  /// Whether the phone's engine can speak [language] (starting it the first time).
  Future<bool> ready({String language = 'zh-CN'}) async {
    try {
      return await _channel.invokeMethod<bool>('ready', {'language': language}) ?? false;
    } on Object {
      return false;
    }
  }

  /// Queues [text] under [id] in the phone's voice, or replaces what it is saying with [flush].
  Future<bool> speak(String id, String text, {bool flush = false, bool ohosCall = false}) async {
    try {
      return await _channel.invokeMethod<bool>('speak', {
            'id': id,
            'text': text,
            'flush': flush,
            'pitch': pitch,
            'rate': rate,
            if (Platform.operatingSystem == 'ohos' && ohosCall) 'call': true,
          }) ??
          false;
    } on Object {
      return false;
    }
  }

  /// Plays one fetched sentence from [path] under [id].
  Future<bool> play(String id, String path) async {
    try {
      return await _channel.invokeMethod<bool>('play', {'id': id, 'path': path}) ?? false;
    } on Object {
      return false;
    }
  }

  Future<void> stop() async {
    try {
      await _channel.invokeMethod<void>('stop');
    } on Object {
      // Nothing was speaking, or there is no engine.
    }
  }

  void dispose() => unawaited(_events.close());
}

final companionVoiceProvider = Provider<CompanionVoice>((ref) {
  final voice = CompanionVoice();
  ref.onDispose(voice.dispose);
  return voice;
});

/// Where fetched requests go out, and where their audio waits to be played; tests answer both.
final companionVoiceClientProvider = Provider<http.Client Function()>((ref) => http.Client.new);
final companionVoiceFolderProvider = Provider<Future<Directory> Function()>((ref) => getTemporaryDirectory);

/// Where the recording to clone her voice from is kept (it outlives the cache).
final companionVoiceSampleFolderProvider = Provider<Future<Directory> Function()>(
  (ref) =>
      () async => Directory('${(await getApplicationSupportDirectory()).path}/companion'),
);

/// Picks a recording: its bytes and, when the system says, its size. Null when cancelled.
final companionVoicePickerProvider = Provider<Future<(Stream<List<int>>, int?)?> Function()>(
  (ref) => () async {
    final picked = await FilePicker.pickFile(type: FileType.audio);
    if (picked == null) return null;
    return (picked.readAsByteStream(), picked.lengthSync());
  },
);

class _Line {
  _Line(this.id, this.text, this.generation, this.audio);

  final String id;
  final String text;
  final int generation;
  final Future<CompanionVoiceAudio?> audio;
}

// A configured HTTP voice can answer with a second URL. A late response from
// a closed transport must not start a new request for an abandoned sentence.
class _VoiceDownload extends http.BaseClient {
  _VoiceDownload(this.client);

  final http.Client client;
  final cancelled = Completer<void>();
  bool _closed = false;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) {
    if (_closed) throw const CompanionVoiceError('cancelled');
    return client.send(request);
  }

  void cancel() {
    cancelled.complete();
    close();
  }

  @override
  void close() {
    if (_closed) return;
    _closed = true;
    client.close();
  }
}

/// Her lines, in whichever voice is chosen, in order. External sentences are
/// fetched as soon as they are queued, so the next is ready while one plays; a
/// sentence that can't be fetched or played is read in the phone's own voice
/// when it has one. Events carry the loudness of fetched WAV audio for her mouth.
class CompanionSpeaker {
  CompanionSpeaker(
    this._voice,
    this._client,
    this._folder, [
    this._deepseek,
    this._ohosCall,
    this._ohosOutput,
    this._ohos = false,
  ]) {
    _native = _voice.events.listen(_heard);
  }

  final CompanionVoice _voice;
  final http.Client Function() _client;
  final Future<Directory> Function() _folder;

  /// Who pays for DeepSeek's voice, asked per sentence (an account may sign in or out).
  final DeepSeekSpeechResolver? _deepseek;
  // OH's system TTS needs communication usage for call audio. Android's
  // native payload remains unchanged; this optional route is only wired on OH.
  final bool Function()? _ohosCall;
  final Object? Function()? _ohosOutput;
  // OH's ordinary companion uses system TTS; fetched files have no player.
  final bool _ohos;
  late final StreamSubscription<CompanionVoiceEvent> _native;
  final _events = StreamController<CompanionVoiceEvent>.broadcast();

  CompanionVoiceSettings _settings = const CompanionVoiceSettings();
  final _stops = StreamController<void>.broadcast(sync: true);
  bool _phoneReady = false;
  Future<void> _phoneLines = Future.value();
  int _generation = 0;
  // The room and shared voice settings use the same native player and cache.
  static int _previews = 0;
  // Private native receipts distinguish the parts of a single failed external line.
  static const _fallbackPrefix = 'companion-fallback-';
  static int _fallbackSerial = 0;
  void Function(CompanionVoiceEvent)? _fallbackReceipt;
  bool _pumping = false;
  final _queue = Queue<_Line>();
  final _downloads = <_VoiceDownload>{};
  final _ends = <String, Completer<void>>{};
  final _loudness = <String, List<double>>{};
  final _files = <String, File>{};
  var _cut = Completer<void>();

  /// Why the last fetched sentence failed, for the settings page.
  String? lastError;

  Stream<CompanionVoiceEvent> get events => _events.stream;
  /// A preview or another caller can stop a sentence before native playback knows its ID.
  Stream<void> get stops => _stops.stream;

  /// The settings to speak with from now on; a different source cuts what is under way.
  set settings(CompanionVoiceSettings next) {
    if (next.source != _settings.source) stop();
    _settings = next;
  }

  /// Whether [next] can speak now: the engine for the phone's voice; for an
  /// external one, that it is filled in (and the phone's voice warms up as its stand-in).
  Future<bool> ready(CompanionVoiceSettings next) async {
    settings = next;
    if (next.source == CompanionVoiceSource.system) return _phoneReady = await _voice.ready();
    unawaited(_voice.ready().then((ok) => _phoneReady = ok));
    if (next.source == CompanionVoiceSource.deepseek) {
      final speech = await _deepseek?.call();
      speech?.close();
      return speech != null;
    }
    return next.configured;
  }

  /// Starts the phone's engine, leaving what is under way alone (a voice
  /// chosen while she reads: [ready] would cut her off).
  Future<bool> warmPhone() async => _phoneReady = await _voice.ready();

  /// Queues [text] under [id]; [flush] first drops whatever she is saying.
  void speak(String id, String text, {bool flush = false}) {
    if (flush) stop();
    if (_settings.source == CompanionVoiceSource.system) {
      // In order, each after the engine is up; a line it won't take ends as
      // an error, or whoever waits for its end would wait for good.
      final generation = _generation;
      final ohosCall = _ohosCall?.call() ?? false;
      final ohosOutput = _ohosOutput?.call();
      _phoneLines = _phoneLines.then((_) async {
        if (generation != _generation) return;
        if (!_phoneReady) await warmPhone();
        if (generation != _generation || (_ohosOutput != null && !identical(ohosOutput, _ohosOutput()))) return;
        final accepted = await _voice.speak(id, text, flush: flush, ohosCall: ohosCall);
        if (!accepted && generation == _generation && !_events.isClosed) {
          _events.add(CompanionVoiceEvent(CompanionVoiceEventType.error, id));
        }
      });
      return;
    }
    _queue.add(_Line(id, text, _generation, _fetch(_settings, text)));
    unawaited(_pump());
  }

  /// Silence now: nothing queued plays, nothing on its way is waited for.
  void stop() {
    _generation++;
    // A retired native admission can answer after the next generation has started.
    _phoneLines = Future.value();
    _queue.clear();
    for (final download in _downloads) {
      download.cancel();
    }
    _downloads.clear();
    for (final end in _ends.values) {
      if (!end.isCompleted) end.complete();
    }
    _ends.clear();
    if (!_cut.isCompleted) _cut.complete();
    _cut = Completer<void>();
    if (!_stops.isClosed) _stops.add(null);
    unawaited(_voice.stop());
  }

  /// Says [text] with [next] at once, for the person to hear what they set up.
  /// Null when it played; else why not.
  Future<String?> preview(CompanionVoiceSettings next, String text) async {
    settings = next;
    stop();
    final generation = _generation;
    final id = 'preview-${++_previews}';
    if (next.source == CompanionVoiceSource.system) {
      final ready = await _voice.ready();
      if (generation != _generation) return 'cancelled';
      if (!ready) return 'no-phone-voice';
      final accepted = await _voice.speak(id, text, flush: true);
      if (generation != _generation) return 'cancelled';
      return accepted ? null : 'no-phone-voice';
    }
    if (!next.configured) return 'not-set-up';
    if (_ohos) return lastError = 'unsupported voice format';
    try {
      final audio = await _download(next, text);
      if (generation != _generation) return 'cancelled';
      final file = await _write(id, audio);
      _files[id] = file;
      if (generation != _generation) return 'cancelled';
      final accepted = await _voice.play(id, file.path);
      if (generation != _generation) return 'cancelled';
      return accepted ? null : 'cannot play ${audio.ext}';
    } on CompanionVoiceError catch (error) {
      return generation == _generation ? error.reason : 'cancelled';
    } finally {
      // Android has opened the descriptor and iOS has loaded the clip before
      // play answers. A refusal or a later stop may send no terminal event.
      _finish(id);
    }
  }

  Future<CompanionVoiceAudio?> _fetch(CompanionVoiceSettings settings, String text) async {
    if (_ohos) {
      lastError = 'unsupported voice format';
      return null;
    }
    final generation = _generation;
    try {
      final audio = await _download(settings, text);
      if (generation == _generation) lastError = null;
      return audio;
    } on CompanionVoiceError catch (error) {
      if (generation == _generation) lastError = error.reason;
      return null;
    }
  }

  Future<CompanionVoiceAudio> _download(CompanionVoiceSettings settings, String text) async {
    if (settings.source == CompanionVoiceSource.deepseek) {
      try {
        return await fetchDeepSeekCompanionVoice(settings, text, _deepseek, stopped: _stops.stream);
      } on http.ClientException catch (error) {
        throw CompanionVoiceError(error.message);
      }
    }
    final download = _VoiceDownload(_client());
    try {
      final audio = fetchCompanionVoice(settings, text, download);
      _downloads.add(download);
      return await Future.any([
        audio,
        download.cancelled.future.then<CompanionVoiceAudio>((_) => throw const CompanionVoiceError('cancelled')),
      ]);
    } on http.ClientException catch (error) {
      throw CompanionVoiceError(error.message);
    } finally {
      _downloads.remove(download);
      download.close();
    }
  }

  Future<File> _write(String id, CompanionVoiceAudio audio) async {
    final file = File('${(await _folder()).path}/companion-voice-$id.${audio.ext}');
    await file.writeAsBytes(audio.bytes, flush: true);
    return file;
  }

  Future<void> _pump() async {
    if (_pumping) return;
    _pumping = true;
    try {
      while (_queue.isNotEmpty) {
        final line = _queue.removeFirst();
        if (line.generation != _generation) continue;
        final cut = _cut.future;
        CompanionVoiceAudio? audio;
        // Complete with nothing: the long-lived cut keeps every race's result
        // until the next stop, and the audio bytes shouldn't stay with it.
        await Future.any([
          line.audio.then<void>((a) {
            audio = a;
          }),
          cut,
        ]);
        if (line.generation != _generation) continue;
        final end = _ends[line.id] = Completer<void>();
        try {
          var started = false;
          if (audio case final fetched?) {
            try {
              final file = await _write(line.id, fetched);
              _files[line.id] = file;
              if (line.generation != _generation) continue;
              if (fetched.ext == 'wav') {
                if (companionLoudness(fetched.bytes) case final levels?) _loudness[line.id] = levels;
              }
              started = await _voice.play(line.id, file.path);
            } on FileSystemException {
              started = false;
            }
          }
          if (line.generation != _generation) continue;
          if (!started && !_phoneReady) {
            // The phone may still be starting when the first external line fails.
            await Future.any([warmPhone(), cut]);
            if (line.generation != _generation) continue;
          }
          if (!started && _phoneReady) {
            _events.add(CompanionVoiceEvent(CompanionVoiceEventType.fallback, line.id));
            if (line.text.length > _systemSpeechLimit) {
              await _speakLongFallback(line);
              continue;
            }
            started = await Future.any([_voice.speak(line.id, line.text), cut.then((_) => false)]);
            if (line.generation != _generation) continue;
          }
          if (!started) {
            _events.add(CompanionVoiceEvent(CompanionVoiceEventType.error, line.id));
          } else {
            await end.future.timeout(const Duration(minutes: 1), onTimeout: () {});
          }
        } finally {
          _finish(line.id);
        }
      }
    } finally {
      _pumping = false;
    }
  }

  /// One paid request has already failed. Admit one short native utterance at
  /// a time; the page and any reader keep the original ID until the last one.
  Future<void> _speakLongFallback(_Line line) async {
    var announced = false;
    var offset = 0;
    try {
      // Use the reader's normal group size under the existing one-minute
      // watchdog. A 3999-unit utterance can take many minutes to say.
      for (final part in companionSystemSpeechParts(line.text, limit: SpeechChunker().target)) {
        final nativeId = '$_fallbackPrefix${++_fallbackSerial}';
        final end = _ends[line.id] = Completer<void>();
        var result = CompanionVoiceEventType.error;
        void finish(CompanionVoiceEventType type) {
          if (end.isCompleted) return;
          result = type;
          end.complete();
        }

        Timer? watchdog;
        void progress() {
          watchdog?.cancel();
          watchdog = Timer(const Duration(minutes: 1), () => finish(CompanionVoiceEventType.error));
        }

        _fallbackReceipt = (event) {
          if (event.id != nativeId || end.isCompleted || line.generation != _generation) return;
          switch (event.type) {
            case CompanionVoiceEventType.start:
              progress();
              if (announced) return;
              announced = true;
              _events.add(CompanionVoiceEvent(event.type, line.id));
            case CompanionVoiceEventType.range:
              progress();
              _events.add(
                CompanionVoiceEvent(
                  event.type,
                  line.id,
                  start: event.start == null ? null : offset + event.start!,
                  end: event.end == null ? null : offset + event.end!,
                ),
              );
            case CompanionVoiceEventType.done || CompanionVoiceEventType.stopped || CompanionVoiceEventType.error:
              finish(event.type);
            case CompanionVoiceEventType.fallback:
              break;
          }
        };
        progress();
        unawaited(
          _voice.speak(nativeId, part).then((ok) {
            if (!ok) finish(CompanionVoiceEventType.error);
          }),
        );
        await end.future;
        watchdog?.cancel();
        if (line.generation != _generation) {
          if (!_events.isClosed) _events.add(CompanionVoiceEvent(CompanionVoiceEventType.stopped, line.id));
          return;
        }
        if (result != CompanionVoiceEventType.done) {
          _events.add(CompanionVoiceEvent(result, line.id));
          return;
        }
        offset += part.length;
      }
      _events.add(CompanionVoiceEvent(CompanionVoiceEventType.done, line.id));
    } finally {
      _fallbackReceipt = null;
    }
  }

  void _heard(CompanionVoiceEvent event) {
    if (event.id.startsWith(_fallbackPrefix)) {
      _fallbackReceipt?.call(event);
      return;
    }
    switch (event.type) {
      case CompanionVoiceEventType.start:
        _events.add(CompanionVoiceEvent(event.type, event.id, loudness: _loudness[event.id]));
        return;
      case CompanionVoiceEventType.done || CompanionVoiceEventType.stopped || CompanionVoiceEventType.error:
        final end = _ends.remove(event.id);
        if (end != null && !end.isCompleted) end.complete();
      case CompanionVoiceEventType.range || CompanionVoiceEventType.fallback:
        break;
    }
    _events.add(event);
  }

  void _finish(String id) {
    _ends.remove(id);
    _loudness.remove(id);
    final file = _files.remove(id);
    if (file != null) unawaited(file.delete().then((_) {}, onError: (Object _) {}));
  }

  void dispose() {
    stop();
    unawaited(_native.cancel());
    unawaited(_stops.close());
    unawaited(_events.close());
  }
}

final companionSpeakerProvider = Provider<CompanionSpeaker>((ref) {
  final speaker = CompanionSpeaker(
    ref.watch(companionVoiceProvider),
    ref.watch(companionVoiceClientProvider),
    ref.watch(companionVoiceFolderProvider),
    ref.watch(deepSeekSpeechProvider),
    null,
    null,
    ref.watch(operatingSystemProvider) == 'ohos',
  );
  ref.onDispose(speaker.dispose);
  return speaker;
});

/// The same kind of speaker for 朗读 and 语音通话 when their voice isn't
/// DeepSeek's (that one streams: speech_out.dart). Its own queue: reading a
/// reply aloud never cuts into her lines' bookkeeping.
final speechSpeakerProvider = Provider<CompanionSpeaker>((ref) {
  if (Platform.operatingSystem == 'ohos') {
    late final OhosSpeechSpeaker speaker;
    speaker = OhosSpeechSpeaker(
      ref.watch(deepSeekSpeechProvider),
      ref.watch(speechAudioProvider),
      CompanionSpeaker(
        ref.watch(companionVoiceProvider),
        ref.watch(companionVoiceClientProvider),
        ref.watch(companionVoiceFolderProvider),
        null,
        () => speaker.systemCall,
        () => speaker.systemOutput,
      ),
    );
    ref.onDispose(speaker.dispose);
    return speaker;
  }
  final speaker = CompanionSpeaker(
    ref.watch(companionVoiceProvider),
    ref.watch(companionVoiceClientProvider),
    ref.watch(companionVoiceFolderProvider),
    ref.watch(deepSeekSpeechProvider),
  );
  ref.onDispose(speaker.dispose);
  return speaker;
});

// Android 9 rejects even exactly getMaxSpeechInputLength() (4000 UTF-16 units).
const _systemSpeechLimit = 3999;
// Only an utterance with audible content may replace the sentences already queued.
final companionSpokenContent = RegExp(r'[^\s\p{P}\p{Cc}\p{Default_Ignorable_Code_Point}~～]', unicode: true);
final companionSentenceEnd = RegExp(r'[。！？!?…~～]');
final _speechBreaks = RegExp(r'[。！？!?…~～\n\v\f\u2028\u2029]+');
final _speechSelectors = RegExp(r'\p{Variation_Selector}', unicode: true);
final _clausePause = RegExp(r'[,，;；:：、]');

/// Lossless, bounded text for the phone synthesizer. Keep a written character
/// in one utterance when it fits, preferring complete sentences.
Iterable<String> companionSystemSpeechParts(String text, {int limit = _systemSpeechLimit}) sync* {
  for (var start = 0; start < text.length;) {
    var end = text.length;
    if (end - start > limit) {
      end = start + limit;
      final whole = CharacterRange.at(text, end).stringBeforeLength;
      if (whole > start) {
        final stop = companionSentenceEnd.allMatches(text.substring(start, whole)).lastOrNull;
        end = stop == null ? whole : text.length - CharacterRange.at(text, start + stop.end).stringAfterLength;
      } else if ((text.codeUnitAt(end - 1) & 0xfc00) == 0xd800) {
        // One grapheme exceeds the native limit. Keep its Unicode scalars intact.
        end--;
      }
    }
    yield text.substring(start, end);
    start = end;
  }
}

// A late selector extends the written stop that was already spoken.
int? _extendedStopEnd(String words, int from) {
  final current = CharacterRange.at(words, from);
  final left = current.stringBeforeLength;
  if (left == from || !_speechBreaks.hasMatch(words.substring(left, from))) return null;
  return words.length - current.stringAfterLength;
}

/// The offset occupied by already queued words in the Host's current text.
/// A stop's presentation selector can change when the streamed text is saved;
/// letters, accents and other graphemes still have to agree.
int? companionSpokenPrefixEnd(String words, String queued) {
  if (words.startsWith(queued)) return queued.length;
  if (!_speechSelectors.hasMatch(queued) && !_speechSelectors.hasMatch(words)) return null;
  final old = CharacterRange(queued);
  final current = CharacterRange(words);
  while (old.moveNext()) {
    if (!current.moveNext()) return null;
    if (old.current == current.current) continue;
    if (_speechBreaks.matchAsPrefix(old.current) == null || _speechBreaks.matchAsPrefix(current.current) == null) {
      return null;
    }
    final before = old.current.replaceAll(_speechSelectors, '');
    final after = current.current.replaceAll(_speechSelectors, '');
    if (before != after) return null;
  }
  return words.length - current.stringAfterLength;
}

/// The sentences ready to be read aloud in [words] after [from]: up to the last
/// sentence end, or all of it once [final_] (a reply that has finished).
(String, int) companionSpeakable(String words, int from, {required bool final_}) {
  if (from >= words.length) return ('', words.length.clamp(0, from));
  final extended = _extendedStopEnd(words, from);
  final start = extended ?? CharacterRange.at(words, from).stringBeforeLength;
  final rest = words.substring(start);
  final end = final_ ? rest.length : _speechBreaks.allMatches(rest).lastOrNull?.end;
  if (end == null) return ('', extended == null ? start : from);
  final range = CharacterRange.at(words, start + end);
  if (range.stringBeforeLength == start + end) range.moveBack();
  final stop = _speechBreaks.matchAsPrefix(range.current);
  // A presentation selector may disappear in the Host's committed text.
  // It does not belong to the stable prefix kept by the room's speech queue.
  final to = stop != null
      ? range.stringBeforeLength + stop.end
      : words.length - range.stringAfterLength;
  return (to <= start ? '' : words.substring(start, to).trim(), to);
}

enum _StepEvidence { provisional, observedStop, retained }

typedef _StepCut = ({int offset, _StepEvidence evidence});

/// One reply's words while she works on the phone, line by line as she goes:
/// the [line] since her last step for her bubble, and what to [say] now. Whole
/// sentences as they come; the rest once she starts a step (what she said
/// before it is done) or the reply is in.
class CompanionPhoneLines {
  int _steps = 0;
  int _said = 0;
  int _lineFrom = 0;
  int? _rollbackLength;
  String _words = '';

  ({String text, int cut, _StepCut? mapped})? _beforeEdit;

  int _commonPrefix(String previous, String words, int limit) {
    var same = 0;
    while (same < limit && previous.codeUnitAt(same) == words.codeUnitAt(same)) {
      same++;
    }
    final left = CharacterRange.at(previous, same).stringBeforeLength;
    final right = CharacterRange.at(words, same).stringBeforeLength;
    // Removing the selector from an already heard stop does not make the stop new.
    if (right == same && left < same && _speechBreaks.matchAsPrefix(previous, left) != null) return same;
    return min(left, right);
  }

  _StepCut? _mappedLineStart(String previous, int cut, String words) {
    final same = _commonPrefix(previous, words, min(cut, words.length));
    if (same == cut) return (offset: same, evidence: _StepEvidence.retained);
    if (same == words.length) return (offset: same, evidence: _StepEvidence.provisional);
    final fixed = min(cut, words.length);
    final last = CharacterRange.at(previous, cut)..moveBack();
    final closed = _speechBreaks.matchAsPrefix(last.current) != null;
    final tail = previous.substring(cut);
    final tailAt = tail.isEmpty ? -1 : words.indexOf(tail, same);
    final foundTail = tailAt >= 0 && words.indexOf(tail, tailAt + 1) < 0;
    final replacement = CharacterRange.at(words, same)..moveNext();
    final firstEnd = words.length - replacement.stringAfterLength;
    if (closed) {
      // If the last completed sentence survived, it still locates the split
      // after prefix edits, with or without an already observed tail.
      final beforeStop = previous.substring(0, last.stringBeforeLength);
      final sentence = _speechBreaks.allMatches(beforeStop).lastOrNull?.end ?? 0;
      if (sentence >= same && sentence < beforeStop.length) {
        final ending = previous.substring(sentence, cut);
        final at = words.indexOf(ending, same);
        if (at >= 0 && words.indexOf(ending, at + 1) < 0) {
          final opening = _speechBreaks.allMatches(words.substring(0, at)).lastOrNull?.end ?? 0;
          if (sentence == 0 ? opening == 0 : opening == at) {
            return (
              offset: words.length - CharacterRange.at(words, at + ending.length).stringAfterLength,
              evidence: _StepEvidence.retained,
            );
          }
        }
      }
      // A unique tail still abutting the word before the old stop anchors both sides.
      // If text was inserted before that tail, it may belong to the current step.
      final lastLetter = CharacterRange.at(beforeStop, beforeStop.length);
      final lastWord = lastLetter.moveBack() ? lastLetter.current : null;
      if (foundTail && lastWord != null) {
        final beforeTail = words.substring(0, tailAt);
        final inner = _speechBreaks.allMatches(beforeTail).lastOrNull?.end;
        // Deleting the final letters of the old step can still leave a unique
        // run between an interior stop and the already observed tail.
        final run = inner == null ? '' : beforeTail.substring(inner);
        final at = run.isEmpty ? -1 : beforeStop.indexOf(run);
        final retainedRun = at >= 0 && beforeStop.indexOf(run, at + 1) < 0 && beforeTail.indexOf(run) == inner;
        if (beforeTail.endsWith(lastWord) || retainedRun) {
          return (offset: CharacterRange.at(words, tailAt).stringBeforeLength, evidence: _StepEvidence.retained);
        }
      }
      // The stop at the original split takes precedence over punctuation
      // in an appended sentence or in the middle of a rewritten step.
      final here = CharacterRange.at(words, fixed)..moveBack();
      var end = _speechBreaks.matchAsPrefix(words, here.stringBeforeLength)?.end;
      final next = _speechBreaks.firstMatch(words.substring(same));
      if (end == null && next != null) {
        final stop = same + next.end;
        // A changed stop can mark the end of a wholly rewritten step. A pause
        // before it can separate later speech, so keep the existing split there.
        final prefix = words.substring(0, same + next.start);
        final replacedEnd = next.group(0) != _speechBreaks.matchAsPrefix(last.current)?.group(0) &&
            lastWord != null && !prefix.contains(lastWord) && !_clausePause.hasMatch(prefix);
        if (stop <= fixed || same + next.start <= firstEnd || replacedEnd) {
          end = stop;
        }
      }
      if (end != null) {
        final offset = words.length - CharacterRange.at(words, end).stringAfterLength;
        return (offset: offset, evidence: offset == words.length ? _StepEvidence.observedStop : _StepEvidence.provisional);
      }
    } else if (last.stringBeforeLength == same) {
      return (offset: firstEnd, evidence: _StepEvidence.provisional);
    } else {
      // A retained ending can move an unpunctuated step. Repeated text is
      // ambiguous, so keep its previous position instead of the first match.
      var old = previous.length;
      var next = words.length;
      while (old > same && next > same && previous.codeUnitAt(old - 1) == words.codeUnitAt(next - 1)) {
        old--;
        next--;
      }
      if (old < cut) {
        final suffix = previous.substring(old);
        if (words.indexOf(suffix, same) == next && words.indexOf(suffix, next + 1) < 0) {
          return (offset: CharacterRange.at(words, next + cut - old).stringBeforeLength, evidence: _StepEvidence.retained);
        }
      }
    }
    return foundTail ? (offset: CharacterRange.at(words, tailAt).stringBeforeLength, evidence: _StepEvidence.retained) : null;
  }

  ({String line, String say}) read(String words, {required int steps, required bool running, bool endsHardLine = false}) {
    final stepped = steps > _steps;
    _steps = steps;
    // What was read holds up to the first change. A retry can take words
    // back, and what was said stays said; the Host's saved reply can rewrite
    // them ("东。" saved as "西。"), and that is read again from the change.
    final appended = words.startsWith(_words);
    final extendedStep = appended && _lineFrom == _words.length ? _extendedStopEnd(words, _lineFrom) : null;
    final read = min(max(_said, _lineFrom), min(words.length, _words.length));
    final same = _commonPrefix(_words, words, read);
    var lineStart = CharacterRange.at(words, min(_lineFrom, same)).stringBeforeLength;
    // A prefix rollback can end inside the finished step. Its intact text
    // still identifies that step when the stream restores or edits it.
    final rollback = _rollbackLength;
    final continuesSpoken = appended || (rollback != null && words.startsWith(_words.substring(0, rollback)));
    final visiblePrefix = rollback == null ? null : _commonPrefix(_words, words, min(rollback, words.length));
    final rolledBack = !stepped && words.length < _lineFrom && _words.startsWith(words);
    // Keep the step anchor, but show the words restored since the last visible frame.
    _rollbackLength = rolledBack ? words.length : null;
    if (!rolledBack) {
      final extendingEdit = _beforeEdit != null && words.startsWith(_words);
      if (!extendingEdit) {
        if (same < _lineFrom) {
          _beforeEdit = (text: _words, cut: _lineFrom, mapped: null);
        } else if (_beforeEdit?.mapped case final known? when known.evidence != _StepEvidence.provisional) {
          // Only the current line changed. Later words cannot remap its already confirmed start.
          _beforeEdit = null;
        }
      }
      final before = _beforeEdit;
      if (before != null) {
        var mapped = _mappedLineStart(before.text, before.cut, words);
        final earlier = before.mapped;
        // Appending a sentence can repeat the old ending or put a new stop at
        // the old offset. Neither displaces a split already identified more precisely.
        if (extendingEdit && earlier != null && earlier.evidence != _StepEvidence.provisional &&
            (mapped == null || earlier.evidence.index >= mapped.evidence.index)) {
          // A selector can extend the stop's written character across the old offset.
          mapped = (offset: words.length - CharacterRange.at(words, earlier.offset).stringAfterLength,
              evidence: earlier.evidence);
        }
        final cut = mapped?.offset ?? earlier?.offset ?? before.cut;
        _lineFrom = CharacterRange.at(words, min(cut, words.length)).stringBeforeLength;
        if (mapped != null) _beforeEdit = (text: before.text, cut: before.cut, mapped: mapped);
        // New chunks can supply the missing end of the same correction.
        if (extendingEdit) lineStart = _lineFrom;
      }
      if (extendedStep != null) {
        // The completed step includes the selector; a decoration alone starts no new bubble.
        lineStart = extendedStep;
        _lineFrom = extendedStep;
      }
      if (stepped) {
        _lineFrom = words.length;
        _beforeEdit = null;
      }
      _words = words;
    }
    final (say, said) = companionSpeakable(words, continuesSpoken ? _said : min(_said, same), final_: !running || stepped || endsHardLine);
    _said = said;
    final line = words.substring(visiblePrefix == null ? lineStart : min(visiblePrefix, lineStart)).trim();
    return (line: line, say: say);
  }
}

/// Each time the person stops her phone work from outside her room (the
/// island, the pill, the notification): a task of hers seen running, now
/// stopped by them. Her voice stops with it.
/// A local Full room's native tools retain the Host session ID.
Stream<void> companionPhoneUserStops(Stream<PhoneStatus> statuses, {String? Function()? fullSessionId}) {
  final running = <(String, int?)>{};
  return statuses.expand((status) {
    var stopped = false;
    for (final task in status.tasks) {
      final id = task.sessionId;
      if (id == null || (companionPhoneWindow(id) == null && id != fullSessionId?.call())) continue;
      // A stopped old task can remain beside a new one in the same Full session.
      final key = (id, task.id);
      if (!task.stopped) {
        running.add(key);
      } else if (running.remove(key) && task.stopSource == 'USER') {
        stopped = true;
      }
    }
    return [if (stopped) null];
  });
}
