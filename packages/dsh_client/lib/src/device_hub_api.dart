/// The Host's device directory, issuer logout outcomes and live presence.
library;

import 'dart:async';

import 'endpoint_compat.dart';
import 'errors.dart';
import 'json.dart';
import 'session_api.dart';

class DeviceBrowserInfo {
  const DeviceBrowserInfo({required this.name, this.version});

  factory DeviceBrowserInfo.fromJson(Object? value) {
    final json = _deviceObject(value);
    return DeviceBrowserInfo(name: _deviceString(json, 'name'), version: _deviceOptionalString(json, 'version'));
  }

  final String name;
  final String? version;
}

class DevicePresenceState {
  const DevicePresenceState({required this.source, required this.status, this.streamId});

  factory DevicePresenceState.fromJson(Object? value) {
    final json = _deviceObject(value);
    return DevicePresenceState(
      source: _deviceString(json, 'source'),
      status: _deviceString(json, 'status'),
      streamId: _deviceOptionalString(json, 'streamId'),
    );
  }

  final String source;
  final String status;
  final String? streamId;
}

class DeviceInfo {
  const DeviceInfo({
    required this.id,
    required this.kind,
    required this.secure,
    required this.states,
    this.model,
    this.platform,
    this.platformVersion,
    this.browser,
    this.lastLoginAt,
    this.attributes,
  });

  factory DeviceInfo.fromJson(Object? value) {
    final json = _deviceObject(value);
    final secure = json['secure'];
    if (secure is! bool) throw const DshProtocolException('deviceHub: invalid secure');
    final lastLoginAt = json['lastLoginAt'];
    if (lastLoginAt != null && asInt(lastLoginAt) == null) {
      throw const DshProtocolException('deviceHub: invalid lastLoginAt');
    }
    return DeviceInfo(
      id: _deviceString(json, 'id'),
      kind: _deviceString(json, 'kind'),
      secure: secure,
      states: _deviceList(json, 'states').map(DevicePresenceState.fromJson).toList(growable: false),
      model: _deviceOptionalString(json, 'model'),
      platform: _deviceOptionalString(json, 'platform'),
      platformVersion: _deviceOptionalString(json, 'platformVersion'),
      browser: json['browser'] == null ? null : DeviceBrowserInfo.fromJson(json['browser']),
      lastLoginAt: asInt(lastLoginAt),
      attributes: json['attributes'] == null ? null : _deviceObject(json['attributes']),
    );
  }

  final String id;

  /// Includes kinds supplied by separately compiled Host plugins.
  final String kind;
  final bool secure;
  final List<DevicePresenceState> states;
  final String? model;
  final String? platform;
  final String? platformVersion;
  final DeviceBrowserInfo? browser;

  /// Latest reported login time in Unix milliseconds.
  final int? lastLoginAt;
  final JsonMap? attributes;

  bool get live => states.any((state) => state.source == 'dsh/gateway' && state.status == 'live');

  String? get admission {
    for (final state in states) {
      if (state.source == 'dsh/admission') return state.status;
    }
    return null;
  }
}

class DeviceHubList {
  const DeviceHubList({
    required this.hostId,
    required this.currentDeviceId,
    required this.devices,
    required this.pollIntervalMs,
  });

  factory DeviceHubList.fromJson(Object? value) {
    final json = _deviceObject(value);
    final interval = asInt(json['pollIntervalMs']);
    if (interval == null) throw const DshProtocolException('deviceHub: invalid pollIntervalMs');
    return DeviceHubList(
      hostId: _deviceString(json, 'hostId'),
      currentDeviceId: _deviceOptionalString(json, 'currentDeviceId'),
      devices: _deviceList(json, 'devices').map(DeviceInfo.fromJson).toList(growable: false),
      pollIntervalMs: interval,
    );
  }

  final String hostId;
  final String? currentDeviceId;
  final List<DeviceInfo> devices;
  final int pollIntervalMs;
}

class DeviceLogoutIssuer {
  const DeviceLogoutIssuer({required this.issuer, required this.state, this.details});

  factory DeviceLogoutIssuer.fromJson(Object? value) {
    final json = _deviceObject(value);
    return DeviceLogoutIssuer(
      issuer: _deviceString(json, 'issuer'),
      state: _deviceString(json, 'state'),
      details: json['details'],
    );
  }

  final String issuer;

  /// revoked, partial, failed or unsupported. Preserve future issuer states.
  final String state;

  /// Issuer-defined public JSON; this is not necessarily an object.
  final Object? details;
}

sealed class DeviceLogoutResult {
  const DeviceLogoutResult();

  factory DeviceLogoutResult.fromJson(Object? value) {
    final json = _deviceObject(value);
    final status = _deviceString(json, 'status');
    if (status == 'rejected') return DeviceLogoutRejected(reason: _deviceString(json, 'reason'));
    if (status != 'completed' && status != 'failed') {
      throw const DshProtocolException('deviceHub: invalid logout status');
    }
    final deviceId = _deviceString(json, 'deviceId');
    final issuers = _deviceList(json, 'issuers').map(DeviceLogoutIssuer.fromJson).toList(growable: false);
    return status == 'completed'
        ? DeviceLogoutCompleted(deviceId: deviceId, issuers: issuers)
        : DeviceLogoutFailed(deviceId: deviceId, issuers: issuers);
  }

  String get status;
}

final class DeviceLogoutCompleted extends DeviceLogoutResult {
  const DeviceLogoutCompleted({required this.deviceId, required this.issuers});
  final String deviceId;
  final List<DeviceLogoutIssuer> issuers;
  @override
  String get status => 'completed';
}

final class DeviceLogoutFailed extends DeviceLogoutResult {
  const DeviceLogoutFailed({required this.deviceId, required this.issuers});
  final String deviceId;
  final List<DeviceLogoutIssuer> issuers;
  @override
  String get status => 'failed';
}

final class DeviceLogoutRejected extends DeviceLogoutResult {
  const DeviceLogoutRejected({required this.reason});
  final String reason;
  @override
  String get status => 'rejected';
}

class DeviceHubPresence {
  const DeviceHubPresence({required this.hostId, required this.recognition});

  factory DeviceHubPresence.fromJson(Object? value) {
    final json = _deviceObject(value);
    return DeviceHubPresence(
      hostId: _deviceString(json, 'hostId'),
      recognition: _deviceOptionalString(json, 'recognition'),
    );
  }

  final String hostId;
  final String? recognition;
}

extension DeviceHubApi on DshClient {
  Future<DeviceHubList?> listDevices() async {
    const endpoint = 'deviceHub/list';
    try {
      return DeviceHubList.fromJson(await rpc.call(endpoint));
    } on Object catch (error) {
      if (isRemoteEndpointAbsent(error, endpoint)) return null;
      // A remote tunnel can deny this route before the Host's Gateway sees it.
      if (carrier.kind == 'remote-relay' && error is DshRemoteException && error.code == 'METHOD_NOT_ALLOWED') {
        return null;
      }
      rethrow;
    }
  }

  /// A failed issuer may already have revoked some credentials. Never replay
  /// this operation or remove a row optimistically from the directory.
  Future<DeviceLogoutResult> requestDeviceLogout(String deviceId) async =>
      DeviceLogoutResult.fromJson(await rpc.call('deviceHub/requestLogout', {'deviceId': deviceId}));

  /// One presence stream. Transport loss remains visible to its owner, which
  /// can reopen using the Host's poll interval.
  Stream<DeviceHubPresence> watchDevicePresence() {
    final controller = StreamController<DeviceHubPresence>();
    controller.onListen = () {
      try {
        final subscription = mux
            .open('deviceHub/presence', const {})
            .items
            .map(DeviceHubPresence.fromJson)
            .listen(
              controller.add,
              onError: (Object error, StackTrace stack) {
                controller.addError(error, stack);
                unawaited(controller.close());
              },
              onDone: controller.close,
              cancelOnError: true,
            );
        // Cancellation must reach MuxStream even while no item is arriving.
        // An async* await-for can remain suspended before its finally block.
        controller
          ..onPause = subscription.pause
          ..onResume = subscription.resume
          ..onCancel = subscription.cancel;
      } on Object catch (error, stack) {
        controller.addError(error, stack);
        unawaited(controller.close());
      }
    };
    return controller.stream;
  }
}

JsonMap _deviceObject(Object? value) => asMap(value) ?? (throw const DshProtocolException('deviceHub: invalid object'));

String _deviceString(JsonMap json, String key) =>
    asString(json[key]) ?? (throw DshProtocolException('deviceHub: invalid $key'));

String? _deviceOptionalString(JsonMap json, String key) => json[key] == null ? null : _deviceString(json, key);

List<Object?> _deviceList(JsonMap json, String key) =>
    asList(json[key]) ?? (throw DshProtocolException('deviceHub: invalid $key'));
