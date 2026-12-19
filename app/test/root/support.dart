import 'dart:async';

import 'package:dsh_app/root/root_channel.dart';
import 'package:flutter/services.dart';

/// A `status()` map as `RootController.kt` builds it.
Map<String, Object?> gateMap({
  bool unlocked = true,
  bool safeModeBlocked = false,
  String? reasonCode,
  List<String> providers = const ['@acme/dsh-root'],
  int revision = 1,
  bool authorized = false,
  bool bridgeEnabled = false,
  String policy = 'askEveryTime',
  int? sessionExpiresAt,
  int activePtyCount = 0,
}) => {
  'unlocked': unlocked,
  'safeModeBlocked': safeModeBlocked,
  'reasonCode': reasonCode ?? (unlocked ? null : 'rootPluginRequired'),
  'providers': providers,
  'revision': revision,
  'authorized': authorized,
  'bridgeEnabled': bridgeEnabled,
  'bridgeListening': bridgeEnabled,
  'policy': policy,
  'sessionExpiresAt': sessionExpiresAt,
  'activePtyCount': activePtyCount,
  'ptyHelperAvailable': true,
  'audit': [
    {'at': 1700000000000, 'client': 'plugin', 'method': 'root.exec', 'target': 'id', 'outcome': 'allowed'},
  ],
};

/// A `PtySession.infoMap()` from `RootPtyManager.kt`.
Map<String, Object?> ptyInfo(String id, {String state = 'running', String title = 'root@sh', String? error}) => {
  'id': id,
  'title': title,
  'shell': {'path': '/system/bin/sh', 'name': 'sh', 'args': <String>[]},
  'cwd': '/data/local/tmp',
  'cols': 80,
  'rows': 24,
  'state': state,
  'exitCode': null,
  'error': error,
  'origin': 'user',
};

/// In-memory `dsh/root`: records calls, answers like the Kotlin side.
class FakeRootChannel extends RootChannel {
  FakeRootChannel({Map<String, Object?>? gate}) : gate = gate ?? gateMap();

  final eventsOut = StreamController<Map<Object?, Object?>>.broadcast();
  Map<String, Object?>? gate;
  final calls = <String>[];
  final writes = <String>[];
  RootActionResult Function(String method)? onAction;
  Map<Object?, Object?> attachReply = const {};
  Completer<void>? attachGate;
  Object? createError;
  bool writeOk = true;

  @override
  Stream<Map<Object?, Object?>> get events => eventsOut.stream;

  void emit(Map<Object?, Object?> event) => eventsOut.add(event);

  RootGateStatus? get _status => gate == null ? null : RootGateStatus.fromMap(gate!);

  @override
  Future<RootGateStatus?> status() async {
    calls.add('status');
    return _status;
  }

  @override
  Future<RootGateStatus?> refreshGate() async {
    calls.add('refreshGate');
    return _status;
  }

  RootActionResult _action(String method) {
    calls.add(method);
    return onAction?.call(method) ?? RootActionResult(true, status: _status);
  }

  @override
  Future<RootActionResult> authorize() async => _action('authorize');

  @override
  Future<RootActionResult> setBridgeEnabled(bool enabled) async => _action('setBridgeEnabled:$enabled');

  @override
  Future<RootActionResult> setPolicy(RootApprovalPolicy policy, {Duration? ttl}) async =>
      _action('setPolicy:${policy.name}');

  @override
  Future<RootActionResult> revokeAll() async => _action('revokeAll');

  @override
  Future<Map<Object?, Object?>> ptyEnvironment() async {
    calls.add('ptyEnvironment');
    return {'cwd': '/data/local/tmp', 'maxInputBytes': 65536, 'maxBufferedBytes': 524288, 'maxCols': 500, 'maxRows': 200, 'scrollback': 1000};
  }

  @override
  Future<List<Object?>> ptyList() async {
    calls.add('ptyList');
    return const [];
  }

  @override
  Future<Map<Object?, Object?>> ptyCreate(String id, {required int cols, required int rows, String? shellPath, String? cwd}) async {
    calls.add('ptyCreate:$id');
    if (createError case final error?) throw error;
    return ptyInfo(id);
  }

  @override
  Future<bool> ptyRetain(String id) async {
    calls.add('ptyRetain:$id');
    return true;
  }

  @override
  Future<Map<Object?, Object?>> ptyAttach(String id) async {
    calls.add('ptyAttach:$id');
    await attachGate?.future;
    if (attachReply.isEmpty) throw PlatformException(code: 'notFound');
    return attachReply;
  }

  @override
  Future<bool> ptyDetach(String id, String attachmentId) async {
    calls.add('ptyDetach:$id:$attachmentId');
    return true;
  }

  @override
  Future<bool> ptyWrite(String id, String data) async {
    writes.add(data);
    return writeOk;
  }

  @override
  Future<bool> ptyResize(String id, int cols, int rows) async {
    calls.add('ptyResize:$cols x $rows');
    return true;
  }

  @override
  Future<bool> ptyClose(String id) async {
    calls.add('ptyClose:$id');
    return true;
  }
}
