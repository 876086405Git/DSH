// The computers this device is paired with (docs/design/desktop.md): who they are and where they
// were last seen, kept on this device; its own key, kept in the secret store. A computer is
// known by its public key and nothing else.

import 'dart:async';
import 'dart:convert';
import 'dart:io' show Platform;

import 'package:dsh_remote/dsh_remote.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'hosts_state.dart';

@immutable
class PairedComputer {
  const PairedComputer({required this.id, required this.name, required this.key, this.addresses = const []});

  static PairedComputer? fromJson(Object? json) {
    if (json is! Map) return null;
    final name = json['name'], key = json['key'], addresses = json['addresses'];
    if (name is! String || key is! String) return null;
    try {
      return PairedComputer(
        id: gatewayKeyHash(key),
        name: name,
        key: key,
        addresses: [if (addresses is List) ...addresses.whereType<String>()],
      );
    } on FormatException {
      return null;
    }
  }

  /// [gatewayKeyHash] of [key]: what the app calls it, and what the network search asks for.
  final String id;
  final String name;

  /// Its X25519 public key, base64url.
  final String key;

  /// `ip:port`, the one that worked last first.
  final List<String> addresses;

  PairedComputer copyWith({String? name, List<String>? addresses}) =>
      PairedComputer(id: id, name: name ?? this.name, key: key, addresses: addresses ?? this.addresses);

  GatewayTarget get target => GatewayTarget(key: key, addresses: addresses);

  Map<String, Object?> toJson() => {'name': name, 'key': key, 'addresses': addresses};
}

@immutable
class ComputersState {
  const ComputersState({this.computers = const [], this.loaded = false});

  final List<PairedComputer> computers;
  final bool loaded;

  PairedComputer? byId(String id) {
    for (final each in computers) {
      if (each.id == id) return each;
    }
    return null;
  }
}

/// This device as a computer knows it: tests give fixed values.
final gatewayDeviceProvider = Provider<({String name, String platform})>((ref) {
  String name;
  try {
    name = Platform.localHostname;
  } on Object {
    name = '';
  }
  return (name: name.isEmpty ? 'DSH Go' : name, platform: Platform.operatingSystem);
});

typedef GatewayDialerFactory = GatewayDialer Function(
  GatewayIdentity identity,
  ({String name, String platform}) device,
);

/// Builds the dialer; tests swap in one that reaches an in-process computer.
final gatewayDialerFactoryProvider = Provider<GatewayDialerFactory>(
  (ref) =>
      (identity, device) => GatewayDialer(identity: identity, name: device.name, platform: device.platform),
);

class ComputersController extends Notifier<ComputersState> {
  static const prefsKey = 'paired_computers';
  static const _privateKey = 'gateway.private';
  static const _publicKey = 'gateway.public';

  Future<void>? _loadAttempt;
  Future<void> _writeQueue = Future.value();
  GatewayIdentity? _identity;

  @override
  ComputersState build() {
    _loadAttempt = _load();
    return const ComputersState();
  }

  Future<void> get ready => _loadAttempt ??= _load();

  Future<void> _load() async {
    final owner = ref;
    var computers = const <PairedComputer>[];
    try {
      final raw = (await SharedPreferences.getInstance()).getString(prefsKey);
      final list = raw == null ? null : jsonDecode(raw);
      if (list is List) computers = list.map(PairedComputer.fromJson).whereType<PairedComputer>().toList();
    } catch (_) {
      // Nothing readable: as if none was paired.
    }
    if (owner.mounted) state = ComputersState(computers: computers, loaded: true);
  }

  Future<void> _persist(List<PairedComputer> computers) async {
    final saved = await (await SharedPreferences.getInstance()).setString(
      prefsKey,
      jsonEncode([for (final each in computers) each.toJson()]),
    );
    if (!saved) throw StateError('could not save paired computers');
    if (ref.mounted) state = ComputersState(computers: List.unmodifiable(computers), loaded: true);
  }

  Future<void> _mutate(List<PairedComputer>? Function(List<PairedComputer> current) transform) {
    final op = _writeQueue.then((_) async {
      await ready;
      if (!ref.mounted) return;
      final next = transform(state.computers);
      if (next == null) return;
      await _persist(next);
    });
    _writeQueue = op.catchError((Object _) {});
    return op;
  }

  /// This device's key; made the first time it is asked for.
  Future<GatewayIdentity> identity() async {
    if (_identity case final known?) return known;
    final secrets = ref.read(secretStoreProvider);
    final private = await secrets.read(_privateKey), public = await secrets.read(_publicKey);
    final GatewayIdentity identity;
    if (private != null && public != null) {
      identity = GatewayIdentity(privateKey: private, publicKey: public);
    } else {
      identity = GatewayIdentity.generate();
      await secrets.write(_privateKey, identity.privateKey);
      await secrets.write(_publicKey, identity.publicKey);
    }
    return _identity = identity;
  }

  Future<GatewayDialer> _dialer() async =>
      ref.read(gatewayDialerFactoryProvider)(await identity(), ref.read(gatewayDeviceProvider));

  /// Pairs with the computer [link] came from and keeps it. Throws [GatewayException].
  Future<PairedComputer> pair(GatewayPairLink link) async {
    await ready;
    final dialer = await _dialer();
    String? used;
    final session = await dialer.dial(
      GatewayTarget(key: link.key, addresses: link.addresses),
      pair: link.secret,
      onAddress: (address) => used = address,
    );
    final name = session.host.name.isNotEmpty ? session.host.name : link.name;
    await session.close();
    final id = gatewayKeyHash(link.key);
    final computer = PairedComputer(
      id: id,
      name: name.isEmpty ? (used ?? id) : name,
      key: link.key,
      addresses: [
        ?used,
        for (final each in link.addresses)
          if (each != used) each,
      ],
    );
    await _mutate(
      (computers) => [
        for (final each in computers)
          if (each.id != id) each,
        computer,
      ],
    );
    return computer;
  }

  /// A session with [computer]; the address that worked goes first the next time.
  Future<GatewaySession> dial(PairedComputer computer) async {
    String? used;
    final session = await (await _dialer()).dial(computer.target, onAddress: (address) => used = address);
    if (used != null && ref.mounted) _seenAt(computer.id, used!).ignore();
    return session;
  }

  Future<void> _seenAt(String id, String address) => _mutate((computers) {
    final computer = computers.where((each) => each.id == id).firstOrNull;
    if (computer == null || computer.addresses.firstOrNull == address) return null;
    return [
      for (final each in computers)
        if (each.id == id) each.copyWith(addresses: [address, ...each.addresses.where((a) => a != address)]) else each,
    ];
  });

  Future<void> rename(String id, String name) async {
    final trimmed = name.trim();
    if (trimmed.isEmpty) return;
    await _mutate(
      (computers) => [
        for (final each in computers)
          if (each.id == id) each.copyWith(name: trimmed) else each,
      ],
    );
  }

  Future<void> remove(String id) async {
    await _mutate((computers) => [...computers.where((each) => each.id != id)]);
    unawaited(ref.read(activeHostProvider.notifier).forget((host) => host == HostRef.computer(id)));
  }
}

final computersProvider = NotifierProvider<ComputersController, ComputersState>(ComputersController.new);
