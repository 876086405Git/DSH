import 'dart:async';

import 'package:dsh_client/dsh_client.dart' show LocalizedText, ModelSelection, SessionSummary;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'read_list_data.dart';
import 'read_list_identity.dart';

export 'read_list_data.dart';

enum ReadListKind { models, providers, plugins, sessions }

typedef ReadListKey = ({ReadListIdentity identity, ReadListKind kind, String workspace});

ReadListKey? readListKey(ReadListIdentity? identity, ReadListKind kind, [String workspace = 'profile-global']) =>
    identity == null || workspace.length > 256 ? null : (identity: identity, kind: kind, workspace: workspace);

/// Attached weakly to authoritative responses. The cache never owns the raw
/// response, client, credentials or a write revision through these stamps.
class ReadListOrigin {
  const ReadListOrigin(this.identity, this.client, this.at, this.revision, {this.confirmed = true, int? readRevision})
    : readRevision = readRevision ?? revision;
  final ReadListIdentity? identity;
  final Object client;
  final DateTime at;
  final int revision;
  final int readRevision;
  final bool confirmed;
}

class ReadListEntry {
  const ReadListEntry(this.data, this.at, this.revision, this.bytes, this.projection);
  final ReadListData data;
  final DateTime at;
  final int revision;
  final int bytes;
  final String? projection;
}

class ReadListRefresh {
  const ReadListRefresh(this.identity, this.revision, {this.pending = false, this.failed = false});
  final ReadListIdentity? identity;
  final int revision;
  final bool pending;
  final bool failed;
}

/// Bounded, process-local, display-only snapshots. Bounds refer to encoded
/// whitelist data, not total Dart heap; row/text limits additionally bound
/// object counts. No persistence and no automatic retry/write behavior.
class ReadListCache {
  ReadListCache({
    DateTime Function()? now,
    this.ttl = const Duration(minutes: 10),
    this.maxEntries = 32,
    this.maxEntryBytes = 256 * 1024,
    this.maxBytes = 2 * 1024 * 1024,
  }) : now = now ?? _monotonicClock();

  static DateTime Function() _monotonicClock() {
    final start = DateTime.now();
    final elapsed = Stopwatch()..start();
    return () => start.add(elapsed.elapsed);
  }

  final DateTime Function() now;
  final Duration ttl;
  final int maxEntries;
  final int maxEntryBytes;
  final int maxBytes;
  final _entries = <ReadListKey, ReadListEntry>{};
  final _refreshes = <ReadListKind, ReadListRefresh>{};
  final _origins = Expando<ReadListOrigin>();
  final _changes = StreamController<void>.broadcast();
  Timer? _expiry;
  int _bytes = 0;
  int _revision = 0;
  bool _closed = false;

  Stream<void> get changes => _changes.stream;
  int get encodedBytes => _bytes;
  int get entryCount => _entries.length;
  ReadListOrigin? origin(Object? value) => value == null ? null : _origins[value];

  int beginRefresh(ReadListKind kind, ReadListIdentity? identity) {
    final revision = ++_revision;
    _refreshes[kind] = ReadListRefresh(identity, revision, pending: true);
    _notify();
    return revision;
  }

  void finishRefresh(ReadListKind kind, int revision, {bool failed = false}) {
    final refresh = _refreshes[kind];
    if (refresh == null || refresh.revision != revision) return;
    _refreshes[kind] = ReadListRefresh(refresh.identity, revision, failed: failed);
    _notify();
  }

  ReadListRefresh? refresh(ReadListKind kind, ReadListIdentity? identity, Object? value) {
    final refresh = _refreshes[kind];
    if (refresh == null || refresh.identity != identity || (origin(value)?.readRevision ?? 0) > refresh.revision) {
      return null;
    }
    return refresh;
  }

  T stamp<T extends Object>(T value, ReadListIdentity? identity, Object client) {
    _origins[value] = ReadListOrigin(identity, client, now(), ++_revision);
    return value;
  }

  /// Re-filtering the same successful session list keeps its age, but changes
  /// the projection revision. Optimistic writes are never cached as success.
  T derive<T extends Object>(T value, ReadListOrigin? source, {bool confirmed = true}) {
    if (source != null) {
      _origins[value] = ReadListOrigin(
        source.identity,
        source.client,
        source.at,
        ++_revision,
        confirmed: confirmed && source.confirmed,
        readRevision: source.readRevision,
      );
    }
    return value;
  }

  bool current(Object value, ReadListIdentity? identity, Object? client) {
    final source = origin(value);
    // Explicit provider overrides may supply their own authoritative value.
    // Untagged values remain live-only: put() below never admits them.
    return source == null || client != null && identical(source.client, client) && source.identity == identity;
  }

  T? get<T extends ReadListData>(ReadListKey? key) {
    if (key == null) return null;
    _prune();
    final entry = _entries.remove(key);
    if (entry == null) return null;
    _entries[key] = entry;
    return entry.data is T ? entry.data as T : null;
  }

  void invalidate(ReadListKey? key) {
    if (key != null && _remove(key)) {
      _arm();
      _notify();
    }
  }

  /// Invalidate every workspace projection after a server-confirmed mutation.
  void invalidateKind(ReadListKind kind, ReadListIdentity? identity) {
    final keys = _entries.keys.where((key) => key.kind == kind && key.identity == identity).toList();
    for (final key in keys) {
      _remove(key);
    }
    if (keys.isNotEmpty) {
      _arm();
      _notify();
    }
  }

  /// Projection is evaluated only for a confirmed, correctly attributed
  /// result; repeated widget builds cannot refresh its age or extend TTL.
  bool put(ReadListKey? key, Object source, ReadListData Function() project, {String? projection}) {
    final stamp = origin(source);
    if (_closed ||
        key == null ||
        stamp == null ||
        !stamp.confirmed ||
        stamp.identity != key.identity ||
        !now().isBefore(stamp.at.add(ttl))) {
      return false;
    }
    final previous = _entries[key];
    if (previous?.revision == stamp.revision && previous?.projection == projection) return true;
    ReadListData data;
    int bytes;
    try {
      data = project();
      bytes = _encodedJsonBytes(data);
    } on FormatException {
      if (_remove(key)) _notify();
      return false;
    }
    if (bytes > maxEntryBytes || bytes > maxBytes) {
      if (_remove(key)) _notify();
      return false;
    }
    _prune();
    _remove(key);
    while (_entries.isNotEmpty && (_entries.length >= maxEntries || _bytes + bytes > maxBytes)) {
      _remove(_entries.keys.first);
    }
    if (maxEntries <= 0) return false;
    _entries[key] = ReadListEntry(data, stamp.at, stamp.revision, bytes, projection);
    _bytes += bytes;
    _arm();
    _notify();
    return true;
  }

  bool _remove(ReadListKey key) {
    final old = _entries.remove(key);
    if (old != null) _bytes -= old.bytes;
    return old != null;
  }

  void _prune() {
    final expired = [
      for (final e in _entries.entries)
        if (!now().isBefore(e.value.at.add(ttl))) e.key,
    ];
    for (final key in expired) {
      _remove(key);
    }
  }

  void _arm() {
    _expiry?.cancel();
    if (_entries.isEmpty || _closed) return;
    final until = _entries.values.map((e) => e.at.add(ttl)).reduce((a, b) => a.isBefore(b) ? a : b);
    _expiry = Timer(until.difference(now()), () {
      _prune();
      _notify();
      _arm();
    });
  }

  void _notify() {
    if (!_closed) _changes.add(null);
  }

  void close() {
    _closed = true;
    _expiry?.cancel();
    unawaited(_changes.close());
  }
}

/// Computes the exact UTF-8 byte length of `jsonEncode(data.toJson())` without
/// allocating temporary JSON maps, lists, strings, or byte buffers on the UI
/// isolate.
int _encodedJsonBytes(ReadListData data) => switch (data) {
  CachedModels(:final value) => _modelsBytes(value.defaultSelection, value.routableProviders, value.groups),
  CachedProviders(:final supported, :final rows) => _providersBytes(supported, rows),
  CachedPlugins(:final rows) => _pluginsBytes(rows),
  CachedSessions(:final workspaceVersion, :final scoped, :final workspaceLabel, :final sessions, :final bots) =>
    _sessionsBytes(workspaceVersion, scoped, workspaceLabel, sessions, bots),
};

int _jsonStringBytes(String value) {
  var bytes = 2;
  final len = value.length;
  for (var i = 0; i < len; i++) {
    final unit = value.codeUnitAt(i);
    if (unit < 0x20) {
      bytes += (unit == 0x08 || unit == 0x09 || unit == 0x0a || unit == 0x0c || unit == 0x0d) ? 2 : 6;
    } else if (unit < 0x80) {
      bytes += (unit == 0x22 || unit == 0x5c) ? 2 : 1;
    } else if (unit < 0x800) {
      bytes += 2;
    } else if (unit >= 0xd800 && unit <= 0xdbff) {
      if (i + 1 < len) {
        final next = value.codeUnitAt(i + 1);
        if (next >= 0xdc00 && next <= 0xdfff) {
          bytes += 4;
          i++;
          continue;
        }
      }
      // Dart's jsonEncode escapes unpaired UTF-16 surrogates as \uXXXX (6 ASCII bytes).
      bytes += 6;
    } else if (unit >= 0xdc00 && unit <= 0xdfff) {
      bytes += 6;
    } else {
      bytes += 3;
    }
  }
  return bytes;
}

int _jsonOptStringBytes(String? value) => value == null ? 4 : _jsonStringBytes(value);
int _jsonBoolBytes(bool value) => value ? 4 : 5;

int _jsonIntBytes(int value) {
  if (value == 0) return 1;
  var len = 0;
  var n = value;
  if (n < 0) {
    if (n == -9223372036854775808) return 20;
    len = 1;
    n = -n;
  }
  while (n > 0) {
    len++;
    n ~/= 10;
  }
  return len;
}

int _modelSelectionBytes(ModelSelection? selection) {
  if (selection == null) return 4;
  // {"provider":...,"model":...} plus optional ,"reasoningEffort":...
  var bytes = 2 + 11 + _jsonStringBytes(selection.provider) + 1 + 8 + _jsonStringBytes(selection.model);
  if (selection.reasoningEffort case final effort?) {
    bytes += 1 + 18 + _jsonStringBytes(effort);
  }
  return bytes;
}

int _modelsBytes(ModelSelection? selection, List<String> routes, List<dynamic> groups) {
  // {"default":...,"routes":[...],"groups":[...]}
  var bytes = 2 + 10 + _modelSelectionBytes(selection) + 1 + 9 + 2;
  for (var i = 0; i < routes.length; i++) {
    if (i > 0) bytes++;
    bytes += _jsonStringBytes(routes[i]);
  }
  bytes += 1 + 9 + 2;
  for (var i = 0; i < groups.length; i++) {
    if (i > 0) bytes++;
    final g = groups[i];
    // {"id":...,"name":...,"models":[...]}
    bytes += 2 + 5 + _jsonStringBytes(g.id as String) + 1 + 7 + _jsonStringBytes(g.name as String) + 1 + 9 + 2;
    final models = g.models as List<dynamic>;
    for (var j = 0; j < models.length; j++) {
      if (j > 0) bytes++;
      final m = models[j];
      // {"provider":...,"id":...,"name":...,"description":...,"defaultEffort":...,"efforts":[...]}
      bytes +=
          2 +
          11 +
          _jsonStringBytes(m.provider as String) +
          1 +
          5 +
          _jsonStringBytes(m.id as String) +
          1 +
          7 +
          _jsonStringBytes(m.name as String) +
          1 +
          14 +
          _jsonOptStringBytes(m.description as String?) +
          1 +
          16 +
          _jsonOptStringBytes(m.defaultEffort as String?) +
          1 +
          10 +
          2;
      final efforts = m.efforts as List<dynamic>;
      for (var k = 0; k < efforts.length; k++) {
        if (k > 0) bytes++;
        final e = efforts[k];
        // {"id":...,"name":...,"description":...}
        bytes +=
            2 +
            5 +
            _jsonStringBytes(e.id as String) +
            1 +
            7 +
            _jsonStringBytes(e.name as String) +
            1 +
            14 +
            _jsonOptStringBytes(e.description as String?);
      }
    }
  }
  return bytes;
}

int _providersBytes(bool supported, List<CachedProvider> rows) {
  // {"supported":...,"rows":[...]}
  var bytes = 2 + 12 + _jsonBoolBytes(supported) + 1 + 7 + 2;
  for (var i = 0; i < rows.length; i++) {
    if (i > 0) bytes++;
    final r = rows[i];
    // {"id":...,"name":...,"api":...,"models":...,"health":...}
    bytes +=
        2 +
        5 +
        _jsonStringBytes(r.id) +
        1 +
        7 +
        _jsonStringBytes(r.name) +
        1 +
        6 +
        _jsonOptStringBytes(r.api?.name) +
        1 +
        9 +
        _jsonIntBytes(r.models) +
        1 +
        9 +
        _jsonStringBytes(r.health.name);
  }
  return bytes;
}

int _localizedTextBytes(LocalizedText? text) {
  if (text == null) return 4;
  final values = text.values;
  if (values.length == 1 && values.containsKey('')) return _jsonStringBytes(values['']!);
  var bytes = 2;
  var first = true;
  for (final entry in values.entries) {
    if (!first) bytes++;
    first = false;
    bytes += _jsonStringBytes(entry.key) + 1 + _jsonStringBytes(entry.value);
  }
  return bytes;
}

int _pluginsBytes(List<CachedPlugin> rows) {
  // {"rows":[...]}
  var bytes = 2 + 7 + 2;
  for (var i = 0; i < rows.length; i++) {
    if (i > 0) bytes++;
    final r = rows[i];
    final b = r.bundle;
    // {"name":...,"group":...,"version":...,"official":...,"enabled":...,"installed":...,"optional":...,"title":...,"summary":...,"description":...}
    bytes +=
        2 +
        7 +
        _jsonStringBytes(b.name) +
        1 +
        8 +
        _jsonStringBytes(r.group.name) +
        1 +
        10 +
        _jsonOptStringBytes(b.version) +
        1 +
        11 +
        _jsonBoolBytes(b.official) +
        1 +
        10 +
        _jsonBoolBytes(b.enabled) +
        1 +
        12 +
        _jsonBoolBytes(b.installed) +
        1 +
        11 +
        _jsonBoolBytes(b.optional) +
        1 +
        8 +
        _localizedTextBytes(b.meta?.title) +
        1 +
        10 +
        _localizedTextBytes(b.meta?.description) +
        1 +
        14 +
        _jsonOptStringBytes(b.description);
  }
  return bytes;
}

int _sessionListBytes(List<SessionSummary> list) {
  var bytes = 2;
  for (var i = 0; i < list.length; i++) {
    if (i > 0) bytes++;
    final s = list[i];
    // {"id":...,"title":...,"updated":...}
    bytes +=
        2 +
        5 +
        _jsonStringBytes(s.sessionId) +
        1 +
        8 +
        _jsonOptStringBytes(s.title) +
        1 +
        10 +
        _jsonIntBytes(s.updatedAt.millisecondsSinceEpoch);
  }
  return bytes;
}

int _sessionsBytes(
  String? workspaceVersion,
  bool scoped,
  String? workspaceLabel,
  List<SessionSummary> sessions,
  List<SessionSummary> bots,
) {
  // {"workspaceVersion":...,"scoped":...,"workspaceLabel":...,"sessions":[...],"bots":[...]}
  return 2 +
      19 +
      _jsonOptStringBytes(workspaceVersion) +
      1 +
      9 +
      _jsonBoolBytes(scoped) +
      1 +
      17 +
      _jsonOptStringBytes(workspaceLabel) +
      1 +
      11 +
      _sessionListBytes(sessions) +
      1 +
      7 +
      _sessionListBytes(bots);
}

final readListCacheProvider = Provider((ref) {
  final cache = ReadListCache();
  ref.onDispose(cache.close);
  return cache;
});

/// A new value per change: two `AsyncData(null)` compare equal, so a `void`
/// stream would reach its watchers only once.
final readListCacheChangesProvider = StreamProvider<Object>(
  (ref) => ref.watch(readListCacheProvider).changes.map((_) => Object()),
);

enum ReadListStatus { current, updating, offline, failed }

class ReadListView<T> {
  const ReadListView({
    this.value,
    this.status = ReadListStatus.current,
    this.readOnly = false,
    this.authoritative = false,
  });
  final T? value;
  final ReadListStatus status;
  final bool readOnly;

  /// A same-source response can remain visible while it refreshes, even if
  /// too large to cache. This flag does not grant writes while [readOnly].
  final bool authoritative;
}
