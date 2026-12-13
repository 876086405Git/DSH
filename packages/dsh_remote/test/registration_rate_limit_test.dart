import 'package:dsh_remote/dsh_remote.dart';
import 'package:test/test.dart';

import 'support/fake_remote.dart';

void main() {
  late FakeRemoteServer server;
  late MemorySecretStore secrets;
  late RemoteAccount account;
  late RemoteUser user;

  Future<RemoteUser> login() => account.loginWithPassword(FakeRemoteServer.account, FakeRemoteServer.password);
  int registrations() => server.requests.where((request) => request == 'POST /api/v1/devices/register').length;

  setUp(() async {
    server = await FakeRemoteServer.start();
    secrets = MemorySecretStore();
    account = RemoteAccount(secrets: secrets, serverUrl: server.url);
    user = await login();
    server.requests.clear();
  });

  tearDown(() async {
    await account.close();
    await server.close();
  });

  for (final (kind, text) in [
    ('misleading JSON', '{"error":{"code":"DEVICE_REVOKED","retryable":false}}'),
    ('HTML', '<html>Too many requests</html>'),
    ('text', 'Too many requests'),
    ('empty', ''),
  ]) {
    test('HTTP 429 with $kind keeps the registered device and credentials without replay', () async {
      final stored = Map.of(secrets.values);
      final token = await account.accessToken();
      server.registrationRateLimit = text;
      await expectLater(
        login(),
        throwsA(
          isA<RemoteConnectException>()
              .having((e) => e.code, 'code', 'RATE_LIMITED')
              .having((e) => e.failure.retryable, 'retryable', isTrue),
        ),
      );
      expect(registrations(), 1);
      expect((await account.currentUser())!.deviceId, user.deviceId);
      expect(secrets.values, stored);
      expect(await account.accessToken(), token);
      expect(await account.listHosts(), isEmpty);
    });
  }

  test('a real revocation still re-registers with a fresh identity', () async {
    final previous = server.devices[user.deviceId]!;
    previous.revoked = true;
    final next = await login();
    expect(registrations(), 2);
    expect(next.deviceId, isNot(user.deviceId));
    expect(server.devices[next.deviceId]!.descriptor['identityKey'], isNot(previous.descriptor['identityKey']));
    expect((await account.currentUser())!.deviceId, next.deviceId);
  });
}
