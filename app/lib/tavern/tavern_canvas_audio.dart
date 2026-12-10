// A chat's two card players on the canvas (酒馆助手's 播放音频 pages, 'bgm'
// and 'ambient'): the lists and settings its scripts set, kept on this phone
// per chat. The page plays; what is playing goes with the page.

import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart' show AppLifecycleListener;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

const tavernAudioChannels = ['bgm', 'ambient'];
const tavernAudioModes = {'repeat_one', 'repeat_all', 'shuffle', 'play_one_and_stop'};

/// [json] as it is kept: for each channel its list ({title, url}, every one
/// with a url) and the settings it names that are right (enabled, mode,
/// muted, volume 0–100). What is missing or wrong is left out.
Map<String, Object?> tavernAudioState(Object? json) {
  if (json is! Map) return const {};
  return {
    for (final type in tavernAudioChannels)
      if (json[type] case final Map<Object?, Object?> channel)
        type: {
          'list': [
            if (channel['list'] case final List<Object?> items)
              for (final item in items)
                if (item case {'url': final String url} when url.isNotEmpty)
                  {'title': item['title'] is String ? item['title'] : '', 'url': url},
          ],
          'settings': {
            if (channel['settings'] case final Map<Object?, Object?> s) ...{
              if (s['enabled'] case final bool enabled) 'enabled': enabled,
              if (s['mode'] case final String mode when tavernAudioModes.contains(mode)) 'mode': mode,
              if (s['muted'] case final bool muted) 'muted': muted,
              if (s['volume'] case final num volume when volume.isFinite) 'volume': volume.clamp(0, 100),
            },
          },
        },
  };
}

String _key(String chatId) => 'tavern.audio.$chatId';

Map<String, Object?> _readSavedAudio(SharedPreferences prefs, String chatId) {
  final raw = prefs.getString(_key(chatId));
  return raw == null ? const {} : tavernAudioState(jsonDecode(raw));
}

Map<String, Object?> _readAudio(SharedPreferences prefs, String chatId) {
  try {
    return _readSavedAudio(prefs, chatId);
  } on Object {
    return const {};
  }
}

final _audioQueue = <String, Future<void>>{};

Future<T> _withAudioQueue<T>(String chatId, Future<T> Function() run) async {
  final previous = _audioQueue[chatId];
  final done = Completer<void>();
  _audioQueue[chatId] = done.future;
  try {
    if (previous != null) await previous;
    return await run();
  } finally {
    if (identical(_audioQueue[chatId], done.future)) _audioQueue.remove(chatId);
    done.complete();
  }
}

// A page has already applied these edits to its player. Keep just the edits,
// so the next confirmed write can rebase them on the latest stored chat.
final _unsavedEdits = <String, List<Map>>{};

/// What [chatId]'s players were left at; nothing when never set, or unreadable.
Future<Map<String, Object?>> tavernLoadAudio(String chatId) async =>
    await tavernReadAudioForRestore(chatId) ?? const {};

Future<Map<String, Object?>?> tavernReadAudioForRestore(String chatId) async {
  try {
    return await _loadSavedAudio(chatId);
  } on Object {
    return null;
  }
}

Future<Map<String, Object?>> _loadSavedAudio(String chatId) => _withAudioQueue(
  chatId,
  () async => _readSavedAudio(await SharedPreferences.getInstance(), chatId),
);

/// Each live page knows its own players. Apply what that page changed to
/// the latest saved chat, preserving independent edits from other pages.
Map<String, Object?> _applyAudioChange(Map<String, Object?> saved, Map change, String type) {
  final stored = saved[type] as Map? ?? const {};
  final cleaned =
      tavernAudioState({
            type: {'list': change['list'] ?? change['append'], 'settings': change['settings']},
          })[type]
          as Map;
  var list = (stored['list'] as List?) ?? const [];
  if (change['list'] is List) {
    list = cleaned['list'] as List;
  } else if (change['append'] is List) {
    // The app's add button uses URL identity. A card's append also checks
    // the title, including edits the other live page made meanwhile.
    final urls = {for (final item in list) item['url']};
    final titles = {for (final item in list) item['title']};
    final merged = [...list];
    for (final item in cleaned['list'] as List) {
      if (urls.contains(item['url']) || (change['uniqueTitle'] == true && titles.contains(item['title']))) continue;
      merged.add(item);
      urls.add(item['url']);
      titles.add(item['title']);
    }
    list = merged;
  } else if (change['settings'] is! Map) {
    return saved;
  }
  return {
    ...saved,
    type: {
      'list': list,
      'settings': {...?stored['settings'] as Map?, ...cleaned['settings'] as Map},
    },
  };
}

/// Saves page edits in arrival order per chat. Earlier pages and backups
/// can still submit the full two-player state.
Future<void> tavernSaveAudio(String chatId, Object? state) => _saveAudio(chatId, state, retainOnFailure: false);

Future<void> _saveAudio(String chatId, Object? state, {required bool retainOnFailure}) {
  return _withAudioQueue(chatId, () async {
    final delta = state is Map && state.containsKey('channel') ? state : null;
    if (delta != null && !tavernAudioChannels.contains(delta['channel'])) return;
    try {
      final prefs = await SharedPreferences.getInstance();
      final Map<String, Object?> saved;
      if (delta == null) {
        saved = tavernAudioState(state);
      } else {
        var current = _readAudio(prefs, chatId);
        for (final edit in _unsavedEdits[chatId] ?? const <Map>[]) {
          current = _applyAudioChange(current, edit, edit['channel'] as String);
        }
        saved = _applyAudioChange(current, delta, delta['channel'] as String);
      }
      await _writeAudio(prefs, chatId, saved);
      _unsavedEdits.remove(chatId);
    } on Object {
      if (retainOnFailure && delta != null) (_unsavedEdits[chatId] ??= []).add(delta);
      rethrow;
    }
  });
}

Future<void> _writeAudio(SharedPreferences prefs, String chatId, Map<String, Object?> saved) async {
  final key = _key(chatId);
  final prior = prefs.get(key);
  final encoded = jsonEncode(saved);
  if (prior == encoded) return;
  try {
    if (!await prefs.setString(key, encoded)) throw StateError('Audio preferences were not saved');
  } on Object {
    // Legacy SharedPreferences updates its cache before the platform replies.
    // Restore this key before handing the next edit its input snapshot.
    try {
      await switch (prior) {
        String v => prefs.setString(key, v),
        bool v => prefs.setBool(key, v),
        int v => prefs.setInt(key, v),
        double v => prefs.setDouble(key, v),
        List v when v.every((item) => item is String) => prefs.setStringList(key, v.cast<String>()),
        _ => prefs.remove(key),
      };
    } on Object {
      // The synchronous cache has the prior value even if storage stays unavailable.
    }
    rethrow;
  }
}

/// One of a page's players as the page last said it was: the track it is on
/// (its title; empty when none or not in the list), whether it is playing,
/// how many tracks its list has, and its settings.
class TavernAudioNow {
  const TavernAudioNow({
    this.title = '',
    this.playing = false,
    this.hasCurrent = false,
    this.tracks = 0,
    this.enabled = true,
    this.mode = 'repeat_all',
    this.volume = 100,
  });

  static TavernAudioNow? fromJson(Object? json) {
    if (json is! Map) return null;
    final settings = json['settings'] is Map ? json['settings'] as Map : const {};
    return TavernAudioNow(
      title: json['title'] is String ? json['title'] as String : '',
      playing: json['playing'] == true,
      hasCurrent: json['hasCurrent'] == true,
      tracks: json['tracks'] is num ? (json['tracks'] as num).toInt() : 0,
      enabled: settings['enabled'] != false,
      mode: tavernAudioModes.contains(settings['mode']) ? settings['mode'] as String : 'repeat_all',
      volume: settings['volume'] is num && (settings['volume'] as num).isFinite
          ? (settings['volume'] as num).clamp(0, 100)
          : 100,
    );
  }

  final String title;
  final bool playing;
  /// A current track, including one removed from the playlist.
  final bool hasCurrent;
  final int tracks;
  final bool enabled;
  final String mode;
  final num volume;

  /// Anything for the player to see: a list, or a track on.
  bool get any => hasCurrent || playing || tracks > 0 || title.isNotEmpty;

  @override
  bool operator ==(Object other) =>
      other is TavernAudioNow &&
      other.title == title &&
      other.playing == playing &&
      other.hasCurrent == hasCurrent &&
      other.tracks == tracks &&
      other.enabled == enabled &&
      other.mode == mode &&
      other.volume == volume;

  @override
  int get hashCode => Object.hash(title, playing, hasCurrent, tracks, enabled, mode, volume);
}

/// [chatId]'s canvas players as its page says they are ('bgm', 'ambient'),
/// and the way to tell that page what the player wants; empty while no page
/// is up.
final tavernCanvasAudioProvider = NotifierProvider.family<TavernCanvasAudio, Map<String, TavernAudioNow>, String>(
  TavernCanvasAudio.new,
);

typedef TavernAudioCommandSender = Future<void> Function(Map<String, Object?> command);

class TavernCanvasAudio extends Notifier<Map<String, TavernAudioNow>> {
  TavernCanvasAudio(this.chatId);

  final String chatId;
  final _pages = <TavernAudioCommandSender, Map<String, TavernAudioNow>>{};
  TavernAudioCommandSender? _send;
  final _restore = <TavernAudioCommandSender, Future<void> Function(Map<String, Object?>)>{};
  var _owner = 0, _revision = 0;
  var _needsRestore = false;
  Future<void>? _restoring;
  final _waiting = <({Map<String, Object?> command, Completer<void> done})>[];

  void _changeOwner() {
    _owner++;
    _restoring = null;
    for (final entry in _waiting) {
      entry.done.complete();
    }
    _waiting.clear();
  }

  @override
  Map<String, TavernAudioNow> build() => const {};

  /// The last page opened takes commands until it leaves the chat.
  void attach(TavernAudioCommandSender send, {Future<void> Function(Map<String, Object?>)? restore}) {
    if (restore != null) _restore[send] = restore;
    if (_send == send) return;
    final last = _pages.remove(send) ?? (_send == null ? state : const <String, TavernAudioNow>{});
    _pages[send] = last;
    _send = send;
    _changeOwner();
    _needsRestore = false;
    if (identical(last, state)) return;
    // A page attaches in initState, while the widget tree is building.
    scheduleMicrotask(() {
      if (ref.mounted && _send == send) _publish(_pages[send]!);
    });
  }

  /// Return control and the last live report to the page exposed underneath.
  void detach(TavernAudioCommandSender send) {
    _pages.remove(send);
    _restore.remove(send);
    if (_send != send) return;
    _send = _pages.keys.lastOrNull;
    _publish(_pages[_send] ?? const {});
    _changeOwner();
    _needsRestore = _restore.containsKey(_send);
    if (_needsRestore) unawaited(_restorePage());
  }

  /// The page's current players. Covered pages keep their own readout for
  /// when they resume control. A disposed page has no readout to update.
  void report(Object? json, {TavernAudioCommandSender? source}) {
    if (source != null && !_pages.containsKey(source)) return;
    final next = {
      if (json is Map)
        for (final type in tavernAudioChannels) type: ?TavernAudioNow.fromJson(json[type]),
    };
    final sender = source ?? _send;
    if (sender != null) _pages[sender] = next;
    if (sender == _send) _publish(next);
  }

  void _publish(Map<String, TavernAudioNow> next) {
    if (next.length != state.length || next.entries.any((e) => state[e.key] != e.value)) state = next;
  }

  /// Let a returning page read the result of earlier page saves.
  Future<void> save(Object? value) {
    _revision++;
    return _saveAudio(chatId, value, retainOnFailure: true);
  }

  Future<void> _restorePage() {
    final pending = _restoring;
    if (pending != null) return pending;
    final owner = _owner, restore = _restore[_send]!;
    final operation =
        () async {
          while (owner == _owner) {
            final revision = _revision;
            final saved = await _loadSavedAudio(chatId);
            if (owner != _owner) return;
            if (revision != _revision) continue;
            await restore(saved);
            if (owner == _owner && revision == _revision) {
              _needsRestore = false;
              final waiting = _waiting.toList();
              _waiting.clear();
              for (final entry in waiting) {
                entry.done.complete(_sendIfCurrent(owner, entry.command));
              }
              return;
            }
          }
        }().catchError((Object error, StackTrace stack) {
          if (owner == _owner) _report(error, stack, 'restoring the returning audio player');
        });
    _restoring = operation;
    return operation.whenComplete(() {
      if (identical(_restoring, operation)) _restoring = null;
    });
  }

  /// Plays or pauses [type]'s player.
  Future<void> toggle(String type) => _command({'type': type, 'action': 'toggle'});

  /// Adds the track at [url] to [type]'s list, as a script would (kept with
  /// the chat); not twice.
  Future<void> append(String type, String url) => _command({
    'type': type,
    'append': [
      {'url': url},
    ],
  });

  /// Changes [type]'s settings as a script would (kept with the chat).
  Future<void> settle(String type, Map<String, Object?> settings) => _command({'type': type, 'settings': settings});

  Future<void> _command(Map<String, Object?> command) {
    if (!_needsRestore) return _sendIfCurrent(_owner, command);
    final done = Completer<void>();
    _waiting.add((command: command, done: done));
    unawaited(_restorePage());
    return done.future;
  }

  Future<void> _sendIfCurrent(int owner, Map<String, Object?> command) async {
    if (owner != _owner) return;
    try {
      await _send?.call(command);
    } on Object catch (error, stack) {
      // A native error can arrive after delivery. Never replay a sent command.
      if (owner == _owner) _report(error, stack, 'sending an audio command');
    }
  }

  void _report(Object error, StackTrace stack, String action) {
    FlutterError.reportError(
      FlutterErrorDetails(
        exception: error,
        stack: stack,
        library: 'tavern canvas audio',
        context: ErrorDescription(action),
      ),
    );
  }
}

/// A canvas's players while the app is out of sight: [suspend] (true) when it
/// goes, so a card's music does not play on behind other apps, and (false)
/// when it is back, for what was playing to go on.
class TavernCanvasAudioLifecycle {
  TavernCanvasAudioLifecycle(this.suspend) {
    _listener = AppLifecycleListener(onHide: () => suspend(true), onShow: () => suspend(false));
  }

  final void Function(bool on) suspend;
  late final AppLifecycleListener _listener;

  void dispose() => _listener.dispose();
}
