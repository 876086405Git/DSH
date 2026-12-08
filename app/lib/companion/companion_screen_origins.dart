// Phone-side routing evidence for stable screen IDs. The Host receives the same
// ID as the phone. Neither spoken content nor observation details are stored.
import 'dart:convert';

import 'package:dsh_client/companion.dart';
import 'package:shared_preferences/shared_preferences.dart';

typedef _Room = ({String archive, String? role, String session});

class CompanionScreenOrigins {
  static const _prefix = 'companion_screen_origins_v1:';
  final _rooms = <_Room, _RoomOrigins>{};
  SharedPreferences? _preferences;
  Future<void>? _loading;
  final _dirty = <_Room, _RoomOrigins>{};
  final _failed = <_Room>{};
  Future<void>? _writing;
  CompanionMemoryStore? _prunedStore;
  int? _lastDeletion;

  bool get loaded => _preferences != null;

  Future<void> get ready => loaded ? Future.value() : _loading ??= _load();

  Future<void> _load() async {
    try {
      attach(await SharedPreferences.getInstance());
    } on Object {
      // Unknown durable history cannot authorize a legacy row.
    } finally {
      _loading = null;
    }
  }

  void attach(SharedPreferences preferences) {
    if (identical(_preferences, preferences)) return;
    _preferences = preferences;
    for (final entry in _rooms.entries) {
      final disk = _readSaved(preferences, entry.key);
      final local = entry.value;
      local.hosts.addAll(disk.hosts);
      local.uncertain = local.uncertain || disk.uncertain;
      for (final row in disk.sources.entries) {
        final other = local.sources[row.key];
        local.sources[row.key] = other == null || other == row.value ? row.value : '';
      }
      if (_failed.contains(entry.key)) _save(entry.key, local);
    }
  }

  String _key(_Room room) => '$_prefix${jsonEncode([room.archive, room.role, room.session])}';

  _RoomOrigins _read(_Room room) => _rooms.putIfAbsent(room,
      () => _dirty[room] ?? (_preferences == null ? _RoomOrigins() : _readSaved(_preferences!, room)));

  _RoomOrigins _readSaved(SharedPreferences preferences, _Room room) {
    try {
      final raw = preferences.getString(_key(room));
      if (raw == null) return _RoomOrigins();
      final data = jsonDecode(raw) as Map<String, Object?>;
      final hosts = data['hosts'];
      final sources = data['sources'];
      // An incomplete directory cannot establish a sole Host. An explicit
      // source in the same record can still name the Host that displayed it.
      final origins = _RoomOrigins()..uncertain = data.containsKey('uncertain') && data['uncertain'] != false;
      if (hosts is List<Object?>) {
        for (final host in hosts) {
          if (host is String) {
            origins.hosts.add(host);
          } else {
            origins.uncertain = true;
          }
        }
      } else {
        origins.uncertain = true;
      }
      if (sources is Map<String, Object?>) {
        for (final entry in sources.entries) {
          final host = entry.value;
          if (host is String) {
            origins.sources[entry.key] = host;
            if (host.isEmpty || !origins.hosts.contains(host)) {
              origins.uncertain = true;
            }
          } else {
            origins.uncertain = true;
          }
        }
      } else {
        origins.uncertain = true;
      }
      return origins;
    } on Object {
      // An unreadable record cannot attribute a legacy source to one Host.
      return _RoomOrigins()..uncertain = true;
    }
  }

  void _save(_Room room, _RoomOrigins data) {
    _dirty[room] = data;
    _writing ??= _flush();
  }

  Future<void> _flush() async {
    try {
      await ready;
      while (_dirty.isNotEmpty) {
        final room = _dirty.keys.first;
        final data = _dirty.remove(room)!;
        final key = _key(room);
        try {
          final preferences = _preferences;
          final saved = preferences != null && (data.hosts.isEmpty && data.sources.isEmpty
              ? await preferences.remove(key)
              : await preferences.setString(key, jsonEncode({
                  'hosts': data.hosts.toList(), 'sources': data.sources, if (data.uncertain) 'uncertain': true,
                })));
          if (saved) {
            _failed.remove(room);
          } else {
            _failed.add(room);
          }
        } on Object {
          // A later local read or capture can retry this preference write.
          _failed.add(room);
        }
      }
    } finally {
      _writing = null;
    }
  }

  Future<void> get settled => _writing ?? Future.value();

  void record({required String archive, required String? role, required String session,
      required String source, required String host}) {
    final room = (archive: archive, role: role, session: session);
    final data = _read(room);
    final previous = data.sources[source];
    if (previous == host) return;
    data.hosts.add(host);
    // Conflicting claims for the same original source authorize neither.
    data.sources[source] = previous == null ? host : '';
    _save(room, data);
  }

  /// A single original row can have evidence even in a room shared by several hosts.
  /// A room binding by itself does not identify the host of a reply.
  String? recordedHost(String archive, String? role, String session, String source) {
    final host = _read((archive: archive, role: role, session: session)).sources[source];
    return host == null || host.isEmpty ? null : host;
  }

  bool _unbound(String id) => id.startsWith('screen::') && id.length > 8 && id.lastIndexOf(':') == 7;

  List<MemoryRow> select({required String archive, required String? role, required String session,
      required String host, required Set<String> possibleHosts, bool hadSharedRoom = false,
      required List<MemoryRow> rows, CompanionMemoryStore? store}) {
    if (rows.every((row) => _unbound(row['id'] as String))) return rows;
    final room = (archive: archive, role: role, session: session);
    final data = _read(room);
    final before = data.hosts.length;
    data.hosts.addAll(possibleHosts);
    if (data.hosts.length != before || _failed.contains(room)) _save(room, data);
    final legacy = loaded && !hadSharedRoom && !data.uncertain && data.hosts.length == 1 && data.hosts.contains(host);
    final prefix = 'screen:$session:';
    final matches = store?.screenSourceHostMatches(hostKey: host, sourceIds: rows.map((row) => row['id'] as String));
    bool belongs(String id) {
      final proven = matches?[id];
      if (proven != null) return proven;
      final saved = data.sources[id];
      return saved == null ? legacy : saved == host;
    }
    return [
      for (final row in rows)
        if (_unbound(row['id'] as String) ||
            ((row['id'] as String).startsWith(prefix) && (row['id'] as String).lastIndexOf(':') == prefix.length - 1 &&
             belongs(row['id'] as String))) row,
    ];
  }

  // Called after source controls and on opening an archive. Only IDs remain
  // in preferences, and an empty/deleted room leaves no routing record.
  void prune(CompanionMemoryStore store) {
    if (!loaded) return;
    final lastDeletion = store.latestMessageDeletion;
    if (identical(_prunedStore, store) && _lastDeletion == lastDeletion && _failed.isEmpty) return;
    final archive = store.archive['id'] as String;
    final rooms = {
      ..._rooms.keys.where((room) => room.archive == archive),
      ..._failed.where((room) => room.archive == archive),
    };
    final prefix = '$_prefix[${jsonEncode(archive)},';
    for (final key in _preferences?.getKeys() ?? const <String>{}) {
      if (!key.startsWith(prefix)) continue;
      try {
        final parts = jsonDecode(key.substring(_prefix.length)) as List;
        rooms.add((archive: archive, role: parts[1] as String?, session: parts[2] as String));
      } on Object {
        continue;
      }
    }
    for (final room in rooms) {
      final data = _read(room);
      final retained = store.boundScreenSourceIds(sessionId: room.session, characterId: room.role);
      if (retained.isEmpty) {
        _rooms.remove(room);
        _save(room, _RoomOrigins());
      } else {
        final before = data.sources.length;
        data.sources.removeWhere((id, _) => !retained.contains(id));
        if (data.sources.length != before || _failed.contains(room)) _save(room, data);
      }
    }
    _prunedStore = store;
    _lastDeletion = lastDeletion;
  }
}

class _RoomOrigins {
  final hosts = <String>{};
  final sources = <String, String>{};
  bool uncertain = false;
}
