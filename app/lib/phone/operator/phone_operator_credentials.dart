import 'dart:convert';

import 'package:dsh_client/dsh_client.dart';

import '../../secrets/secure_storage.dart';
import 'phone_operator_config.dart';

class PhoneOperatorCredentialStore {
  const PhoneOperatorCredentialStore();
  static const _storage = AppSecureStorage();
  static String _key(String route) => 'phone_operator_binding_$route';

  Future<PhoneOperatorCredentialBinding?> read(String route) async {
    final raw = await _storage.read(key: _key(route));
    if (raw == null) return null;
    try {
      return PhoneOperatorCredentialBinding.fromJson(jsonDecode(raw));
    } on FormatException {
      return null;
    }
  }

  Future<void> save(
    String route, {
    required ProviderApi api,
    required String baseUrl,
    required String keyRef,
    required String key,
    Map<String, String> headers = const {},
  }) async {
    final value = PhoneOperatorCredentialBinding.saved(
      api: api,
      baseUrl: baseUrl,
      keyRef: keyRef,
      key: key,
      headers: headers,
    );
    await _storage.write(key: _key(route), value: value == null ? null : jsonEncode(value.toJson()));
  }

  Future<void> delete(String route) => _storage.delete(key: _key(route));
}
