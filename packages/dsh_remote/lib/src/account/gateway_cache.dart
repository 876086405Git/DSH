part of 'remote_account.dart';

/// One logical connection owns a route. Cold opens wait for earlier cache
/// writes; a late close from a retired connection cannot erase a newer route.
class _GatewayRoute {
  _GatewayRoute(RemoteAccount account, _Credentials credentials, this.hostId)
    : _server = account.serverUrl,
      _store = account._secrets,
      _state = account._storageState,
      deviceId = credentials.deviceId {
    final scope = jsonEncode([_server.origin, credentials.account, deviceId, hostId]);
    _key = 'dsh_remote.v1.gateway.${hashes.sha256.convert(utf8.encode(scope))}';
    _state.gatewayOwners[_key] = _owner;
  }

  final Uri _server;
  final SecretStore _store;
  final _AccountStorageState _state;
  final _owner = Object();
  final String hostId;
  final String deviceId;
  late final String _key;
  late final Uri gateway;
  bool _stored = false;
  bool migrated = false;

  bool get isCurrent => _state.gatewayOwners[_key] == _owner;

  Future<Uri?> load() async {
    await _state.gatewayWrites;
    try {
      final value = asMap(tryDecodeJson(await _store.read(_key) ?? ''));
      final savedAt = asInt(value?['savedAt']);
      if (savedAt == null) return null;
      final age = DateTime.now().millisecondsSinceEpoch - savedAt;
      if (age < 0 || age >= const Duration(minutes: 5).inMilliseconds) return null;
      final cached = gatewayOrigin(_server, value?['origin']);
      _stored = cached != null;
      return cached;
    } on Object {
      return null; // Route hints are optional; discovery remains authoritative.
    }
  }

  void remember() {
    if (_stored || migrated) return; // Cache hits never extend the deadline.
    _stored = true;
    final value = jsonEncode({'origin': gateway.origin, 'savedAt': DateTime.now().millisecondsSinceEpoch});
    _write(() => _store.write(_key, value));
  }

  void rediscover() {
    migrated = true;
    invalidate();
  }

  void invalidate() {
    if (!_stored) return;
    _stored = false;
    _write(() => _store.delete(_key));
  }

  void _write(Future<void> Function() commit) {
    if (!isCurrent) return;
    _state.gatewayWrites = _state.gatewayWrites.then((_) => commit()).catchError((Object _) {});
  }
}
