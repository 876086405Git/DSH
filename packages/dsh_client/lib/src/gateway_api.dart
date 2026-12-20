// What a computer's gateway says of itself (docs/design/desktop.md): whether it can be
// reached, the link that pairs a device, and the devices it knows.

import 'json.dart';

class GatewayPairing {
  const GatewayPairing({required this.link, required this.expires});

  /// `dshgo://pair?…`, what the QR code holds.
  final String link;
  final DateTime expires;

  @override
  bool operator ==(Object other) => other is GatewayPairing && link == other.link && expires == other.expires;

  @override
  int get hashCode => Object.hash(link, expires);
}

enum GatewayPath { lan, p2p, relay }

enum GatewayRelayStatus { off, connecting, connected, error }

class GatewayRelayState {
  const GatewayRelayState({
    this.enabled = false,
    this.url,
    this.hasToken = false,
    this.status = GatewayRelayStatus.off,
    this.error,
  });

  final bool enabled;
  final String? url;
  final bool hasToken;
  final GatewayRelayStatus status;
  final String? error;

  @override
  bool operator ==(Object other) =>
      other is GatewayRelayState &&
      enabled == other.enabled &&
      url == other.url &&
      hasToken == other.hasToken &&
      status == other.status &&
      error == other.error;

  @override
  int get hashCode => Object.hash(enabled, url, hasToken, status, error);

  static GatewayRelayState fromJson(JsonMap json) => GatewayRelayState(
    enabled: json['enabled'] == true,
    url: asString(json['url']),
    hasToken: json['hasToken'] == true,
    status: GatewayRelayStatus.values.asNameMap()[json['status']] ?? GatewayRelayStatus.off,
    error: asString(json['error']),
  );
}

class GatewayDevice {
  const GatewayDevice({
    required this.id,
    required this.name,
    this.platform = '',
    this.computer = false,
    this.online = false,
    this.path,
    this.lastSeen,
  });

  final String id;
  final String name;
  final String platform;

  /// Another computer with agents of its own; else an app.
  final bool computer;
  final bool online;

  /// How it is reached now; null while away.
  final GatewayPath? path;
  final DateTime? lastSeen;

  @override
  bool operator ==(Object other) =>
      other is GatewayDevice &&
      id == other.id &&
      name == other.name &&
      platform == other.platform &&
      computer == other.computer &&
      online == other.online &&
      path == other.path &&
      lastSeen == other.lastSeen;

  @override
  int get hashCode => Object.hash(id, name, platform, computer, online, path, lastSeen);
}

class GatewayState {
  const GatewayState({
    required this.id,
    required this.name,
    this.listening = false,
    this.port,
    this.addresses = const [],
    this.firewall,
    this.pairing,
    this.relay,
    this.devices = const [],
  });

  final String id;
  final String name;
  final bool listening;
  final int? port;
  final List<String> addresses;

  /// Windows only, once it listens beyond this computer: `allowed`, `blocked` (a block rule wins) or `missing`
  /// (the firewall will ask, or phones will not get in); null when unknown or not applicable.
  final String? firewall;
  final GatewayPairing? pairing;

  /// Relay configuration and connection status; null on older hosts without relay support.
  final GatewayRelayState? relay;
  final List<GatewayDevice> devices;

  @override
  bool operator ==(Object other) =>
      other is GatewayState &&
      id == other.id &&
      name == other.name &&
      listening == other.listening &&
      port == other.port &&
      _listEquals(addresses, other.addresses) &&
      firewall == other.firewall &&
      pairing == other.pairing &&
      relay == other.relay &&
      _listEquals(devices, other.devices);

  @override
  int get hashCode => Object.hash(
    id,
    name,
    listening,
    port,
    Object.hashAll(addresses),
    firewall,
    pairing,
    relay,
    Object.hashAll(devices),
  );

  static bool _listEquals<T>(List<T> a, List<T> b) {
    if (identical(a, b)) return true;
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }

  static GatewayState fromJson(JsonMap json) {
    DateTime? time(Object? value) => value is int ? DateTime.fromMillisecondsSinceEpoch(value) : null;
    final pairing = asMapOrEmpty(json['pairing']);
    final relay = asMap(json['relay']);
    return GatewayState(
      id: asString(json['id']) ?? '',
      name: asString(json['name']) ?? '',
      listening: json['listening'] == true,
      port: json['port'] is int ? json['port'] as int : null,
      addresses: [for (final each in asListOrEmpty(json['addresses'])) ?asString(each)],
      firewall: asString(json['firewall']),
      pairing: switch ((asString(pairing['link']), time(pairing['expires']))) {
        (final link?, final expires?) => GatewayPairing(link: link, expires: expires),
        _ => null,
      },
      relay: relay == null ? null : GatewayRelayState.fromJson(relay),
      devices: [
        for (final each in asListOrEmpty(json['devices']).map(asMapOrEmpty))
          GatewayDevice(
            id: asString(each['id']) ?? '',
            name: asString(each['name']) ?? '',
            platform: asString(each['platform']) ?? '',
            computer: each['kind'] == 'computer',
            online: each['online'] == true,
            path: GatewayPath.values.asNameMap()[each['path']],
            lastSeen: time(each['lastSeen']),
          ),
      ],
    );
  }
}
