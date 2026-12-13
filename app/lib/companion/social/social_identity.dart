import 'dart:async';
import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart' show sha256;
import 'package:cryptography/cryptography.dart' show Ed25519, KeyPairType, Signature, SimpleKeyPair, SimplePublicKey;
import 'package:dsh_remote/dsh_remote.dart' show X25519KeyPair;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../remote/secret_store.dart';
import '../../secrets/secure_storage.dart';

const socialIdentityKey = 'companion.social.identity.v1';

class _SocialSecretStore implements SecretStore {
  const _SocialSecretStore();
  static const _storage = AppSecureStorage();

  @override
  Future<String?> read(String key) => _storage.read(key: key);
  @override
  Future<void> write(String key, String value) => _storage.write(key: key, value: value);
  @override
  Future<void> delete(String key) => _storage.delete(key: key);
}

final socialIdentityStoreProvider = Provider<SecretStore>((ref) => const _SocialSecretStore());
final socialIdentityProvider = FutureProvider<SocialIdentity>(
  (ref) => SocialIdentity.load(ref.watch(socialIdentityStoreProvider)),
  retry: (_, _) => null,
);

String encodeSocialBase64(List<int> bytes) => base64Url.encode(bytes).replaceAll('=', '');

Uint8List decodeSocialBase64(String value, int length) {
  if (value.length != (length * 8 + 5) ~/ 6) throw const FormatException('Invalid base64url length');
  final Uint8List bytes;
  try {
    bytes = base64Url.decode(base64Url.normalize(value));
  } on FormatException {
    // A stored key may be the source. Never include it in an error.
    throw const FormatException('Invalid base64url encoding');
  }
  if (bytes.length != length || encodeSocialBase64(bytes) != value) {
    throw const FormatException('Invalid base64url encoding');
  }
  return bytes;
}

String fishIdForKey(List<int> signingPublicKey) =>
    sha256.convert([...utf8.encode('dsh.fish.id.v1\n'), ...signingPublicKey]).toString().substring(0, 20);

class SocialIdentity {
  SocialIdentity._(this._store, this._signingPair, this._exchangePair, SimplePublicKey signingPublicKey)
    : signingKey = encodeSocialBase64(signingPublicKey.bytes),
      fishId = fishIdForKey(signingPublicKey.bytes);

  final SecretStore _store;
  final SimpleKeyPair _signingPair;
  final X25519KeyPair _exchangePair;
  final String signingKey;
  final String fishId;
  String get publicKey => _exchangePair.publicKeyBase64Url;

  static final _loading = Expando<Future<SocialIdentity>>();
  static final _publicationWrites = Expando<Future<void>>();
  static final _recovering = Expando<Future<void>>();

  // A second startup/reader must wait until both keys are durably written.
  static Future<SocialIdentity> load(SecretStore store) {
    final recovering = _recovering[store];
    if (recovering != null) return recovering.then((_) => load(store));
    return _loading[store] ??= _load(store).whenComplete(() => _loading[store] = null);
  }

  /// Retire cached holders before clearing, then reopen the durable slot.
  static Future<void> recoverStorage(
    SecretStore store,
    Future<void> Function() clear,
    void Function() release,
  ) async {
    final gate = Completer<void>();
    _recovering[store] = gate.future;
    release();
    try {
      try {
        await _loading[store];
      } catch (_) {
        // An unreadable old slot is why the person may be recovering it.
      }
      await _publicationWrites[store];
      await clear();
    } finally {
      release();
      _recovering[store] = null;
      gate.complete();
    }
  }

  static Future<SocialIdentity> _load(SecretStore store) async {
    final saved = await store.read(socialIdentityKey);
    final SimpleKeyPair signing;
    final X25519KeyPair exchange;
    if (saved == null) {
      signing = await Ed25519().newKeyPair();
      exchange = X25519KeyPair.generate();
      await store.write(
        socialIdentityKey,
        jsonEncode({
          'ed25519': encodeSocialBase64(await signing.extractPrivateKeyBytes()),
          'x25519': exchange.privateKeyBase64Url,
        }),
      );
    } else {
      final Object? keys;
      try {
        keys = jsonDecode(saved);
      } on FormatException {
        throw const FormatException('Invalid saved social identity');
      }
      if (keys is! Map || keys['ed25519'] is! String || keys['x25519'] is! String) {
        throw const FormatException('Invalid saved social identity');
      }
      signing = await Ed25519().newKeyPairFromSeed(decodeSocialBase64(keys['ed25519'] as String, 32));
      exchange = X25519KeyPair.fromPrivateKey(decodeSocialBase64(keys['x25519'] as String, 32));
    }
    return SocialIdentity._(store, signing, exchange, await signing.extractPublicKey());
  }

  /// Import an older database's clock before it can be lost independently.
  Future<void> preservePublicationTime(int? publishedAtMs) async {
    if (publishedAtMs != null) await _publicationTime(publishedAtMs, advance: false);
  }

  /// Reserve durably before signing; a failed publication may leave a gap.
  Future<int> nextPublicationTime(int nowMs, {int? after}) => _publicationTime(nowMs, after: after, advance: true);

  Future<int> _publicationTime(int minimum, {int? after, required bool advance}) {
    // Sequential loads can produce separate identities backed by the same store.
    final next = (_publicationWrites[_store] ?? Future<void>.value()).then((_) async {
      final key = 'companion.social.publication.v1.$fishId';
      final previous = int.tryParse(await _store.read(key) ?? '');
      final floor = max(previous ?? -1, after ?? -1);
      final stamp = max(minimum, advance ? floor + 1 : floor);
      if (stamp != previous) await _store.write(key, stamp.toString());
      return stamp;
    });
    _publicationWrites[_store] = next.then<void>((_) {}, onError: (Object _) {});
    return next;
  }

  Future<String> sign(List<int> bytes) async =>
      encodeSocialBase64((await Ed25519().sign(bytes, keyPair: _signingPair)).bytes);

  static Future<bool> verify(List<int> bytes, {required String signature, required String signingKey}) {
    return Ed25519().verify(
      bytes,
      signature: Signature(
        decodeSocialBase64(signature, 64),
        publicKey: SimplePublicKey(decodeSocialBase64(signingKey, 32), type: KeyPairType.ed25519),
      ),
    );
  }

  /// Runs the synchronous Noise operation with a disposable key pair.
  T withExchangeKey<T>(T Function(X25519KeyPair key) action) {
    final key = X25519KeyPair.fromPrivateKey(_exchangePair.privateKey);
    try {
      return action(key);
    } finally {
      key.destroy();
    }
  }
}
