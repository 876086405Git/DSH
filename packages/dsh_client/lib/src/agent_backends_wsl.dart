part of 'agent_backends_api.dart';

/// A matching CLI found inside a WSL distribution for an external backend.
class AgentWslMatch {
  const AgentWslMatch({
    required this.distro,
    required this.executablePath,
    this.version,
    this.source,
    this.state = 'running',
  });

  factory AgentWslMatch.fromJson(Object? json) {
    final map = asMapOrEmpty(json);
    return AgentWslMatch(
      distro: asString(map['distro']) ?? '',
      executablePath: asString(map['executablePath']) ?? '',
      version: _nonEmptyString(map['version']),
      source: _nonEmptyString(map['source']),
      state: _nonEmptyString(map['state']) ?? 'running',
    );
  }

  final String distro;
  final String executablePath;
  final String? version;
  final String? source;

  /// `running` or `asleep` (cached from an earlier scan without waking the distro).
  final String state;

  bool get isRunning => state == 'running';
  bool get isAsleep => state == 'asleep';

  Map<String, Object?> toJson() => {
    'distro': distro,
    'executablePath': executablePath,
    'version': ?version,
    'source': ?source,
    'state': state,
  };
}

/// One CLI binary discovered inside a WSL distribution.
class AgentWslCli {
  const AgentWslCli({
    required this.backendId,
    required this.command,
    required this.executablePath,
    this.version,
    this.source,
  });

  factory AgentWslCli.fromJson(Object? json) {
    final map = asMapOrEmpty(json);
    return AgentWslCli(
      backendId: asString(map['backendId']) ?? '',
      command: asString(map['command']) ?? '',
      executablePath: asString(map['executablePath']) ?? '',
      version: _nonEmptyString(map['version']),
      source: _nonEmptyString(map['source']),
    );
  }

  final String backendId;
  final String command;
  final String executablePath;
  final String? version;
  final String? source;

  Map<String, Object?> toJson() => {
    'backendId': backendId,
    'command': command,
    'executablePath': executablePath,
    'version': ?version,
    'source': ?source,
  };
}

/// One WSL distribution as reported by the Host.
class AgentWslDistro {
  const AgentWslDistro({
    required this.name,
    this.state = 'asleep',
    this.probedAt,
    this.clis = const [],
  });

  factory AgentWslDistro.fromJson(Object? json) {
    final map = asMapOrEmpty(json);
    return AgentWslDistro(
      name: asString(map['name']) ?? '',
      state: _nonEmptyString(map['state']) ?? 'asleep',
      probedAt: asEpochMs(map['probedAt']),
      clis: [
        for (final row in asListOrEmpty(map['clis']))
          if (_nonEmptyString(asMap(row)?['backendId']) != null) AgentWslCli.fromJson(row),
      ],
    );
  }

  final String name;

  /// `running` or `asleep`.
  final String state;

  /// When [clis] were last probed inside this distro; null when never probed.
  final DateTime? probedAt;
  final List<AgentWslCli> clis;

  bool get isRunning => state == 'running';
  bool get isAsleep => state == 'asleep';

  Map<String, Object?> toJson() => {
    'name': name,
    'state': state,
    if (probedAt != null) 'probedAt': probedAt!.millisecondsSinceEpoch,
    'clis': [for (final cli in clis) cli.toJson()],
  };
}

/// Host-level WSL CLI discovery summary (Windows Hosts only; null on older Hosts).
class AgentWslSnapshot {
  const AgentWslSnapshot({
    required this.available,
    this.enabled = true,
    this.distros = const [],
  });

  static AgentWslSnapshot? fromJson(Object? json) {
    final map = asMap(json);
    if (map == null) return null;
    return AgentWslSnapshot(
      available: asBool(map['available']) ?? false,
      enabled: asBool(map['enabled']) ?? true,
      distros: [
        for (final row in asListOrEmpty(map['distros']))
          if (_nonEmptyString(asMap(row)?['name']) != null) AgentWslDistro.fromJson(row),
      ],
    );
  }

  final bool available;
  final bool enabled;
  final List<AgentWslDistro> distros;

  bool get hasRunningDistros => distros.any((d) => d.isRunning);
  bool get hasClis => distros.any((d) => d.clis.isNotEmpty);

  Map<String, Object?> toJson() => {
    'available': available,
    'enabled': enabled,
    'distros': [for (final distro in distros) distro.toJson()],
  };
}

/// Result of setting or clearing a built-in backend's custom CLI path override.
class AgentBackendPathResult {
  const AgentBackendPathResult({
    required this.backend,
    this.overridePath,
    this.item,
  });

  factory AgentBackendPathResult.fromJson(Object? json) {
    final map = asMapOrEmpty(json);
    final rawItem = asMap(map['item']);
    return AgentBackendPathResult(
      backend: asString(map['backend']) ?? '',
      overridePath: _nonEmptyString(map['overridePath']),
      item: rawItem != null && _nonEmptyString(rawItem['id']) != null ? AgentBackendInfo.fromJson(rawItem) : null,
    );
  }

  final String backend;
  final String? overridePath;

  /// Fresh detection row returned immediately by the Host for [backend].
  final AgentBackendInfo? item;
}
