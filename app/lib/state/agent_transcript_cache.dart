// What this phone last saw of each external-agent conversation (its event
// log), so opening one draws it before the Host has answered.
//
// Memory: the last few conversations, as the chat held them. Disk: one file a
// conversation under the app's cache folder, its newest events only. Neither
// is the truth: the Host's log replaces what they show as soon as it arrives.

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart' show sha1;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path_provider/path_provider.dart';

/// One event of an agent session's log, as the Host sends it.
typedef AgentEvent = Map<String, Object?>;

/// The log as the Host keeps it: a reply's deltas go once its attempt ended, a
/// tool's live output once its result came (`hub.js`, `#publish`). The chat
/// runs this over what it collected while a turn streamed.
List<AgentEvent> settleAgentEvents(List<AgentEvent> events) {
  final ended = <Object?>{};
  final resulted = <(Object?, Object?)>{};
  for (final event in events) {
    switch (event['type']) {
      case 'assistant.attempt.end':
        ended.add(event['attemptId']);
      case 'assistant.message'
          when event['parentCallId'] == null && event['attemptId'] != null && event['canonical'] != false:
        ended.add(event['attemptId']);
      case 'tool.result':
        resulted.add((event['callId'], event['parentCallId']));
    }
  }
  if (ended.isEmpty && resulted.isEmpty) return events;
  return [
    for (final event in events)
      if (!switch (event['type']) {
        'assistant.delta' => ended.contains(event['attemptId']),
        'tool.output' => resulted.contains((event['callId'], event['parentCallId'])),
        _ => false,
      })
        event,
  ];
}

/// Facts a session states once and a cut log would lose: the newest of each
/// is kept in front of what remains.
const _standing = {
  'session.ready',
  'session.title',
  'session.cwd',
  'model.changed',
  'mode.changed',
  'effort.changed',
  'context.capacity',
  'context.usage',
  'todo.write',
  'goal.change',
  'rate-limit',
};

/// The newest part of [events] within [maxEvents] and about [maxBytes] of
/// JSON, starting at a turn where one begins in reach, with the session's
/// standing facts from the part left out. Returns the lines of the file.
List<String> _tail(List<AgentEvent> events, {required int maxEvents, required int maxBytes}) {
  final lines = <String>[];
  var bytes = 0;
  var from = events.length;
  while (from > 0 && lines.length < maxEvents) {
    final String line;
    try {
      line = jsonEncode(events[from - 1]);
    } catch (_) {
      break;
    }
    if (bytes + line.length > maxBytes && lines.isNotEmpty) break;
    bytes += line.length;
    lines.add(line);
    from--;
  }
  var kept = lines.reversed.toList();
  if (from == 0) return kept;
  // A whole turn reads better than the end of one.
  final turn = events.indexWhere((event) => event['type'] == 'turn.start', from);
  if (turn > from && turn < events.length - 1) {
    kept = kept.sublist(turn - from);
    from = turn;
  }
  final standing = <Object?, AgentEvent>{};
  for (var i = 0; i < from; i++) {
    final type = events[i]['type'];
    if (_standing.contains(type)) standing[type] = events[i];
  }
  return [
    // session.ready first: it sets what the others then change.
    for (final event in standing.values)
      if (event['type'] == 'session.ready') jsonEncode(event),
    for (final event in standing.values)
      if (event['type'] != 'session.ready') jsonEncode(event),
    ...kept,
  ];
}

class AgentTranscriptCache {
  AgentTranscriptCache({Future<Directory> Function()? root}) : _root = root ?? getApplicationCacheDirectory;

  /// Conversations held in memory, and the events they may hold together.
  static const memoryLimit = 8;
  static const memoryEvents = 40000;

  /// Files kept, and what one holds.
  static const fileLimit = 20;
  static const fileEvents = 1500;
  static const fileBytes = 1536 * 1024;

  static const _writeDelay = Duration(milliseconds: 600);

  final Future<Directory> Function() _root;

  /// Least recently used first.
  final _memory = <String, List<AgentEvent>>{};
  final _dirty = <String>{};
  Timer? _timer;
  Future<void> _writing = Future.value();
  Future<Directory?>? _dir;

  static String _id(String host, String key) => '$host\n$key';

  static String _file(String id) => '${sha1.convert(utf8.encode(id))}.jsonl';

  /// What memory has of [key] on [host], at once.
  List<AgentEvent>? peek(String host, String key) {
    final id = _id(host, key);
    final events = _memory.remove(id);
    if (events != null) _memory[id] = events;
    return events;
  }

  /// What is kept of [key] on [host]: memory's, else the file's.
  Future<List<AgentEvent>?> read(String host, String key) async {
    final held = peek(host, key);
    if (held != null) return held;
    final id = _id(host, key);
    try {
      final dir = await _folder();
      if (dir == null) return null;
      final file = File('${dir.path}/${_file(id)}');
      if (!file.existsSync()) return null;
      final lines = const LineSplitter().convert(await file.readAsString());
      // The first line names the conversation: a hash is not an identity.
      if (lines.isEmpty || (jsonDecode(lines.first) as Map)['id'] != id) return null;
      final events = <AgentEvent>[for (final line in lines.skip(1)) (jsonDecode(line) as Map).cast<String, Object?>()];
      // Written meanwhile: that is newer.
      return _memory[id] ?? _hold(id, events);
    } catch (_) {
      return null;
    }
  }

  /// Keeps [events] as the latest of [key] on [host]; the file follows shortly
  /// ([flush]: now).
  void write(String host, String key, List<AgentEvent> events) {
    final id = _id(host, key);
    _hold(id, events);
    _dirty.add(id);
    _timer ??= Timer(_writeDelay, () => unawaited(flush()));
  }

  /// Forgets [key] on [host] (the Host no longer has it).
  void drop(String host, String key) {
    final id = _id(host, key);
    _memory.remove(id);
    _dirty.remove(id);
    _writing = _writing.then((_) async {
      try {
        final dir = await _folder();
        final file = dir == null ? null : File('${dir.path}/${_file(id)}');
        if (file != null && file.existsSync()) await file.delete();
      } catch (_) {}
    });
  }

  /// Writes what waits.
  Future<void> flush() {
    _timer?.cancel();
    _timer = null;
    final ids = _dirty.toList();
    _dirty.clear();
    if (ids.isEmpty) return _writing;
    return _writing = _writing.then((_) async {
      try {
        final dir = await _folder();
        if (dir == null) return;
        for (final id in ids) {
          final events = _memory[id];
          if (events == null) continue;
          final lines = _tail(events, maxEvents: fileEvents, maxBytes: fileBytes);
          final file = File('${dir.path}/${_file(id)}');
          final part = File('${file.path}.part');
          await part.writeAsString('${jsonEncode({'id': id})}\n${lines.join('\n')}\n', flush: true);
          await part.rename(file.path);
        }
        await _prune(dir);
      } catch (_) {
        // A full disk or no cache folder: the conversation still opens from the Host.
      }
    });
  }

  List<AgentEvent> _hold(String id, List<AgentEvent> events) {
    _memory.remove(id);
    _memory[id] = events;
    var total = _memory.values.fold(0, (sum, list) => sum + list.length);
    while (_memory.length > 1 && (_memory.length > memoryLimit || total > memoryEvents)) {
      final oldest = _memory.keys.first;
      // Not yet on disk: its turn to be written comes first.
      if (_dirty.contains(oldest)) break;
      total -= _memory.remove(oldest)!.length;
    }
    return events;
  }

  Future<Directory?> _folder() => _dir ??= () async {
    try {
      final dir = Directory('${(await _root()).path}/agent-transcripts');
      await dir.create(recursive: true);
      return dir;
    } catch (_) {
      // No cache folder here (a test, a platform without one): memory only.
      return null;
    }
  }();

  Future<void> _prune(Directory dir) async {
    final files = [
      await for (final entry in dir.list())
        if (entry is File && entry.path.endsWith('.jsonl')) (file: entry, at: (await entry.stat()).modified),
    ]..sort((a, b) => b.at.compareTo(a.at));
    for (final old in files.skip(fileLimit)) {
      await old.file.delete();
    }
  }
}

final agentTranscriptCacheProvider = Provider<AgentTranscriptCache>((ref) => AgentTranscriptCache());
