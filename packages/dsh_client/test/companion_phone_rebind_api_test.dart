import 'dart:convert';
import 'dart:io';

import 'package:dsh_client/dsh_client.dart';
import 'package:test/test.dart';

void main() {
  late HttpServer server;
  late DshClient client;
  late Future<void> Function(HttpRequest) handler;

  Future<void> reply(HttpRequest request, int status, Object body, {ContentType? type}) async {
    request.response
      ..statusCode = status
      ..headers.contentType = type ?? ContentType.json
      ..write(jsonEncode(body));
    await request.response.close();
  }

  setUp(() async {
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    handler = (req) => reply(req, 404, {});
    server.listen((req) async => handler(req));
    client = DshClient(
      DshConnection(
        Uri.parse('http://127.0.0.1:${server.port}'),
        cookie: DshCookie(name: 'dsh-auth-fixture', value: 'synthetic', authority: '127.0.0.1:${server.port}'),
      ),
    );
  });

  tearDown(() async {
    await client.close();
    await server.close(force: true);
  });

  test('rebindCompanionPhoneMemory posts exact payload and confirms matching response', () async {
    Map<String, Object?>? seen;
    handler = (req) async {
      expect(req.method, 'POST');
      expect(req.uri.path, '$dshGoCompanionPath/phone-memory/rebind');
      seen = (jsonDecode(await utf8.decoder.bind(req).join()) as Map).cast<String, Object?>();
      await reply(req, 200, seen!);
    };
    final ok = await client.rebindCompanionPhoneMemory(
      sessionId: 'legacy-session',
      archiveId: 'phone-arc',
      controlRevision: 3,
      historyAfterSeq: 12,
    );
    expect(ok, isTrue);
    expect(seen, {
      'sessionId': 'legacy-session',
      'archiveId': 'phone-arc',
      'controlRevision': 3,
      'historyAfterSeq': 12,
    });
  });

  test('rebindCompanionPhoneMemory sends ifUnowned when requested and verifies 4-field echo', () async {
    Map<String, Object?>? seen;
    handler = (req) async {
      seen = (jsonDecode(await utf8.decoder.bind(req).join()) as Map).cast<String, Object?>();
      await reply(req, 200, {
        'sessionId': seen!['sessionId'],
        'archiveId': seen!['archiveId'],
        'controlRevision': seen!['controlRevision'],
        'historyAfterSeq': seen!['historyAfterSeq'],
      });
    };
    final ok = await client.rebindCompanionPhoneMemory(
      sessionId: 'legacy-session',
      archiveId: 'phone-arc',
      controlRevision: 3,
      historyAfterSeq: 12,
      ifUnowned: true,
    );
    expect(ok, isTrue);
    expect(seen, {
      'sessionId': 'legacy-session',
      'archiveId': 'phone-arc',
      'controlRevision': 3,
      'historyAfterSeq': 12,
      'ifUnowned': true,
    });
  });

  test('rebindCompanionPhoneMemory returns false for older bridges and unsupported engines', () async {
    for (final (status, body) in [
      (404, {'error': {'code': 'companion/not-found'}}),
      (404, <String, Object?>{}),
      (409, {'error': {'code': 'companion/phone-memory-unsupported'}}),
    ]) {
      handler = (req) => reply(req, status, body);
      expect(
        await client.rebindCompanionPhoneMemory(
          sessionId: 'legacy-session',
          archiveId: 'phone-arc',
          controlRevision: 0,
          historyAfterSeq: 0,
        ),
        isFalse,
      );
    }
  });

  test('rebindCompanionPhoneMemory surfaces bridge rejections and protocol mismatches', () async {
    handler = (req) => reply(req, 409, {'error': {'code': 'companion/wrong-session', 'message': 'not companion'}});
    await expectLater(
      client.rebindCompanionPhoneMemory(
        sessionId: 'ordinary',
        archiveId: 'phone-arc',
        controlRevision: 0,
        historyAfterSeq: 0,
      ),
      throwsA(isA<DshRemoteException>().having((e) => e.code, 'code', 'companion/wrong-session')),
    );

    handler = (req) => reply(req, 200, {
      'sessionId': 'other-session',
      'archiveId': 'phone-arc',
      'controlRevision': 0,
      'historyAfterSeq': 0,
    });
    await expectLater(
      client.rebindCompanionPhoneMemory(
        sessionId: 'legacy-session',
        archiveId: 'phone-arc',
        controlRevision: 0,
        historyAfterSeq: 0,
      ),
      throwsA(isA<DshProtocolException>()),
    );
  });
}
