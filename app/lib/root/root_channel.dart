// The Android side of plugin-gated Root (`RootPlugin.kt`): the gate, the
// approval policy and the interactive UID 0 terminals. Android only; the
// native gate is the single source of truth for whether Root is unlocked.

import 'package:flutter/services.dart';

Map<Object?, Object?> _map(Object? value) => value is Map ? value.cast<Object?, Object?>() : const {};

String? _code(Object? value) =>
    value is String && RegExp(r'^[a-zA-Z][a-zA-Z0-9_:]{0,63}$').hasMatch(value) ? value : null;

int _int(Object? value) => value is int ? value : 0;

/// How plugin requests over the Root bridge are confirmed natively.
enum RootApprovalPolicy {
  askEveryTime,
  askForWrites,

  /// Never survives a process restart; ends early when the screen locks.
  timedSession;

  static RootApprovalPolicy parse(Object? value) =>
      values.where((policy) => policy.name == value).firstOrNull ?? askEveryTime;
}

class RootAuditEntry {
  const RootAuditEntry({required this.at, required this.client, required this.method, required this.target, required this.outcome});

  factory RootAuditEntry.fromMap(Map<Object?, Object?> value) => RootAuditEntry(
    at: DateTime.fromMillisecondsSinceEpoch(_int(value['at'])),
    client: value['client'] is String ? value['client'] as String : '',
    method: value['method'] is String ? value['method'] as String : '',
    target: value['target'] is String ? value['target'] as String : '',
    outcome: value['outcome'] is String ? value['outcome'] as String : '',
  );

  final DateTime at;
  final String client;
  final String method;
  final String target;
  final String outcome;
}

/// `status` / `refreshGate` and every `kind: gate` event.
class RootGateStatus {
  const RootGateStatus({
    this.unlocked = false,
    this.safeModeBlocked = false,
    this.reasonCode,
    this.providers = const [],
    this.revision = 0,
    this.authorized = false,
    this.bridgeEnabled = false,
    this.bridgeListening = false,
    this.policy = RootApprovalPolicy.askEveryTime,
    this.sessionExpiresAt,
    this.activePtyCount = 0,
    this.ptyHelperAvailable = false,
    this.audit = const [],
  });

  factory RootGateStatus.fromMap(Map<Object?, Object?> value) => RootGateStatus(
    unlocked: value['unlocked'] == true,
    safeModeBlocked: value['safeModeBlocked'] == true,
    reasonCode: _code(value['reasonCode']),
    providers: [
      for (final provider in value['providers'] is List ? value['providers'] as List : const [])
        if (provider is String) provider,
    ],
    revision: _int(value['revision']),
    authorized: value['authorized'] == true,
    bridgeEnabled: value['bridgeEnabled'] == true,
    bridgeListening: value['bridgeListening'] == true,
    policy: RootApprovalPolicy.parse(value['policy']),
    sessionExpiresAt: value['sessionExpiresAt'] is int
        ? DateTime.fromMillisecondsSinceEpoch(value['sessionExpiresAt'] as int)
        : null,
    activePtyCount: _int(value['activePtyCount']),
    ptyHelperAvailable: value['ptyHelperAvailable'] == true,
    audit: [
      for (final entry in value['audit'] is List ? value['audit'] as List : const [])
        if (entry is Map) RootAuditEntry.fromMap(_map(entry)),
    ],
  );

  final bool unlocked;
  final bool safeModeBlocked;
  final String? reasonCode;

  /// Enabled plugins whose manifest declares `host-root`.
  final List<String> providers;

  /// Bumped natively on every gate change; older answers never replace newer ones.
  final int revision;
  final bool authorized;
  final bool bridgeEnabled;
  final bool bridgeListening;
  final RootApprovalPolicy policy;
  final DateTime? sessionExpiresAt;
  final int activePtyCount;
  final bool ptyHelperAvailable;
  final List<RootAuditEntry> audit;
}

/// `authorize`, `setBridgeEnabled`, `setPolicy` and `revokeAll`.
class RootActionResult {
  const RootActionResult(this.ok, {this.errorCode, this.uid, this.status});

  factory RootActionResult.fromMap(Map<Object?, Object?> value) => RootActionResult(
    value['ok'] == true,
    errorCode: value['ok'] == true ? null : _code(value['errorCode']) ?? 'invalidResponse',
    uid: value['uid'] is int ? value['uid'] as int : null,
    status: value['status'] is Map ? RootGateStatus.fromMap(_map(value['status'])) : null,
  );

  final bool ok;
  final String? errorCode;
  final int? uid;
  final RootGateStatus? status;
}

class RootChannel {
  const RootChannel();

  static const _methods = MethodChannel('dsh/root');

  // One shared native subscription: a second `receiveBroadcastStream` would
  // replace the first listener on the native side.
  static final Stream<Map<Object?, Object?>> _events = const EventChannel(
    'dsh/root/events',
  ).receiveBroadcastStream().where((event) => event is Map).map((event) => _map(event));

  /// `kind: gate` (a full status) and `kind: pty` (`output` / `state` / `closed`).
  Stream<Map<Object?, Object?>> get events => _events;

  /// Null when the native side is missing or failed: callers stay locked.
  Future<RootGateStatus?> status() => _status('status');

  /// Rescans the enabled plugins on disk now.
  Future<RootGateStatus?> refreshGate() => _status('refreshGate');

  Future<RootActionResult> authorize() => _action('authorize');

  Future<RootActionResult> setBridgeEnabled(bool enabled) => _action('setBridgeEnabled', {'enabled': enabled});

  Future<RootActionResult> setPolicy(RootApprovalPolicy policy, {Duration? ttl}) =>
      _action('setPolicy', {'policy': policy.name, 'ttlMs': ?ttl?.inMilliseconds});

  /// Kills every live Root process and terminal.
  Future<RootActionResult> revokeAll() => _action('revokeAll');

  // ── Terminals (errors surface as [PlatformException] with a stable code) ──

  Future<Map<Object?, Object?>> ptyEnvironment() async => _map(await _methods.invokeMethod<Object?>('ptyEnvironment'));

  Future<List<Object?>> ptyShells() async => _list(await _methods.invokeMethod<Object?>('ptyShells'));

  Future<List<Object?>> ptyList() async => _list(await _methods.invokeMethod<Object?>('ptyList'));

  Future<Map<Object?, Object?>> ptyCreate(String id, {required int cols, required int rows, String? shellPath, String? cwd}) async =>
      _map(
        await _methods.invokeMethod<Object?>('ptyCreate', {
          'id': id,
          'cols': cols,
          'rows': rows,
          'shellPath': ?shellPath,
          'cwd': ?cwd,
        }),
      );

  Future<bool> ptyRename(String id, String title) async =>
      await _methods.invokeMethod<Object?>('ptyRename', {'id': id, 'title': title}) == true;

  Future<bool> ptyClose(String id) async => await _methods.invokeMethod<Object?>('ptyClose', {'id': id}) == true;

  Future<bool> ptyRetain(String id) async => await _methods.invokeMethod<Object?>('ptyRetain', {'id': id}) == true;

  /// `attachmentId`, `sequence`, `snapshot` (bytes), `info`, `writable`.
  Future<Map<Object?, Object?>> ptyAttach(String id) async =>
      _map(await _methods.invokeMethod<Object?>('ptyAttach', {'id': id}));

  Future<bool> ptyDetach(String id, String attachmentId) async =>
      await _methods.invokeMethod<Object?>('ptyDetach', {'id': id, 'attachmentId': attachmentId}) == true;

  Future<bool> ptyWrite(String id, String data) async =>
      await _methods.invokeMethod<Object?>('ptyWrite', {'id': id, 'data': data}) == true;

  Future<bool> ptyResize(String id, int cols, int rows) async =>
      await _methods.invokeMethod<Object?>('ptyResize', {'id': id, 'cols': cols, 'rows': rows}) == true;

  Future<bool> ptySignal(String id, int signal) async =>
      await _methods.invokeMethod<Object?>('ptySignal', {'id': id, 'signal': signal}) == true;

  static List<Object?> _list(Object? value) => value is List ? value.cast<Object?>() : const [];

  Future<RootGateStatus?> _status(String method) async {
    try {
      final value = await _methods.invokeMethod<Object?>(method);
      return value is Map ? RootGateStatus.fromMap(_map(value)) : null;
    } on MissingPluginException {
      return null;
    } on PlatformException {
      return null;
    }
  }

  Future<RootActionResult> _action(String method, [Map<String, Object?>? arguments]) async {
    try {
      return RootActionResult.fromMap(_map(await _methods.invokeMethod<Object?>(method, arguments)));
    } on MissingPluginException {
      return const RootActionResult(false, errorCode: 'nativeUnavailable');
    } on PlatformException catch (error) {
      return RootActionResult(false, errorCode: _code(error.code) ?? 'invalidResponse');
    }
  }
}
