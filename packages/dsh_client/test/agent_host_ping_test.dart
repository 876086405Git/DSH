import 'dart:convert';
import 'dart:io';

import 'package:dsh_client/dsh_client.dart';
import 'package:test/test.dart';

void main() {
  test('agentHostPing sends ?ping=1 on /dsh-go/v1/agent-host and throws on HTTP error', () async {
    final seen = <Uri>[];
    var status = 200;
    String? other;
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    server.listen((request) async {
      seen.add(request.uri);
      request.response.statusCode = status;
      request.response.headers.contentType = ContentType.json;
      request.response.write(
        other ??
            jsonEncode(
              status == 200
                  ? {'v': 1, 'version': '0.1.0', 'build': 'abc', 'startedAt': 1, 'restarting': false}
                  : {
                      'error': {'code': 'disposed', 'message': 'agent host is closing'},
                    },
            ),
      );
      await request.response.close();
    });

    final connection = DshConnection(Uri(scheme: 'http', host: '127.0.0.1', port: server.port));
    addTearDown(connection.close);

    await connection.agentHostPing();
    expect(seen.single.path, '/dsh-go/v1/agent-host');
    expect(seen.single.queryParameters, {'ping': '1'});

    for (other in ['<html>Welcome</html>', '{}', '{"v":"1","version":"1"}', '{"v":1,"version":1}']) {
      await expectLater(connection.agentHostPing(), throwsA(isA<DshProtocolException>()));
    }
    other = null;
    status = 503;
    await expectLater(
      connection.agentHostPing(),
      throwsA(isA<DshHttpException>().having((e) => e.statusCode, 'statusCode', 503)),
    );
  });

  test('GatewayState, GatewayDevice, and GatewayPairing implement value equality', () {
    final t1 = DateTime.utc(2026, 12, 16, 12, 0);
    final t2 = DateTime.utc(2026, 12, 16, 12, 5);
    GatewayState make({String name = 'Desk', String? firewall = 'allowed', bool online = true}) => GatewayState(
      id: 'k1',
      name: name,
      listening: true,
      port: 47120,
      addresses: const ['192.168.1.8:47120'],
      firewall: firewall,
      pairing: GatewayPairing(link: 'dshgo://pair?v=1', expires: t2),
      devices: [
        GatewayDevice(
          id: 'p1',
          name: 'Phone',
          platform: 'android',
          online: online,
          path: GatewayPath.lan,
          lastSeen: t1,
        ),
      ],
    );

    final a = make();
    final b = make();
    expect(a, equals(b));
    expect(a.hashCode, equals(b.hashCode));
    expect(a, isNot(equals(make(name: 'Other'))));
    expect(a, isNot(equals(make(firewall: 'missing'))));
    expect(a, isNot(equals(make(online: false))));
  });
}
