import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart' show sha256;
import 'package:dsh_app/companion/social/social_card_codec.dart';
import 'package:dsh_app/companion/social/social_client.dart';
import 'package:dsh_app/companion/social/social_identity.dart';
import 'package:dsh_app/companion/social/social_models.dart';
import 'package:dsh_app/remote/secret_store.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

void main() {
  late SocialIdentity self;
  late SignedSocialCard card;
  final origin = Uri.parse('https://worker.invalid');
  SocialClient client(Future<http.Response> Function(http.Request) handler) => SocialClient(
    origin: origin,
    httpClient: MockClient(handler),
    now: () => DateTime.fromMillisecondsSinceEpoch(1000),
  );

  setUpAll(() async {
    self = await SocialIdentity.load(MemorySecretStore());
    card = await const SocialCardCodec().sign(
      SocialCard(fishId: self.fishId, fishName: '河豚', ownerAlias: ''),
      self,
      updatedAtMs: 17,
    );
  });

  test('authenticated routes sign the exact wire bytes and concurrent reads are distinct', () async {
    final times = <String>{};
    final writes = <String>[];
    final api = client((req) async {
      final key = req.headers['X-Fish-Key']!;
      final time = req.headers['X-Fish-Time']!;
      expect(times.add(time), isTrue);
      expect(key, self.signingKey);
      final payload = utf8.encode(
        'dsh.fish.req.v1\n${req.method}\n${req.url.path}\n$time\n${sha256.convert(req.bodyBytes)}',
      );
      expect(await SocialIdentity.verify(payload, signingKey: key, signature: req.headers['X-Fish-Sig']!), isTrue);
      writes.add('${req.method} ${req.url.path} ${utf8.decode(req.bodyBytes)}');
      return http.Response('{"frames":[]}', 200);
    });
    await api.putCard(self, card);
    await Future.wait([api.fetchMail(self), api.fetchMail(self)]);
    await api.ackMail(self, ['17']);
    await api.deleteCard(self);
    final base = '/api/fish/v1/${self.fishId}';
    expect(writes, [
      'PUT $base/card ${card.canonical}',
      'GET $base/mail ',
      'GET $base/mail ',
      'POST $base/mail/ack {"ids":["17"]}',
      'DELETE $base/card ',
    ]);
  });

  test('small clock corrections cannot repeat a live request signature', () async {
    var clock = DateTime.utc(2026, 12, 9, 12);
    final start = clock.millisecondsSinceEpoch;
    final times = <int>[];
    final api = SocialClient(
      origin: origin,
      now: () => clock,
      httpClient: MockClient((req) async {
        times.add(int.parse(req.headers['X-Fish-Time']!));
        return http.Response('{"frames":[]}', 200);
      }),
    );
    await api.fetchMail(self);
    clock = clock.add(const Duration(milliseconds: 1));
    await api.fetchMail(self);
    clock = clock.subtract(const Duration(milliseconds: 1));
    await api.fetchMail(self);
    // A clock corrected beyond the Worker's freshness window uses the new
    // wall clock immediately, rather than sending an out-of-window timestamp.
    clock = clock.subtract(const Duration(hours: 1));
    await api.fetchMail(self);
    expect(times, [start, start + 1, start + 2, clock.millisecondsSinceEpoch]);
  });

  test('public GET verifies the bound fish ID, and 404 is absence', () async {
    final api = client((req) async {
      expect(req.headers['X-Fish-Key'], isNull);
      return http.Response.bytes(utf8.encode(card.canonical), 200);
    });
    expect((await api.getCard(self.fishId))?.canonical, card.canonical);
    await expectLater(
      api.getCard('0' * 20),
      throwsA(isA<SocialClientException>().having((e) => e.code, 'code', 'bad_card')),
    );
    expect(await client((_) async => http.Response('', 404)).getCard(self.fishId), isNull);
  });

  test('public mail is raw bytes; pulse sends no keys or body', () async {
    final frame = Uint8List.fromList([0, 0x80, 0xff]);
    final api = client((req) async {
      expect(req.headers['X-Fish-Key'], isNull);
      if (req.url.path.endsWith('/mail')) {
        expect(req.bodyBytes, frame);
        expect(req.headers['content-type'], 'application/octet-stream');
        return http.Response('', 202);
      }
      expect(req.url.path, '/api/ocean/v1/pulse');
      expect(req.bodyBytes, isEmpty);
      return http.Response('{"online":2,"today":3,"at":5}', 200);
    });
    await api.postMail(self.fishId, frame);
    expect((await api.pulse()).online, 2);
    expect((await api.pulse(heartbeat: true)).today, 3);
  });

  test('fetchMail reports offline when the response body is interrupted', () async {
    Stream<List<int>> interruptedBody() async* {
      yield utf8.encode('{"frames":[');
      throw http.ClientException('Connection closed while receiving data');
    }

    final api = SocialClient(
      origin: origin,
      httpClient: MockClient.streaming((_, _) async => http.StreamedResponse(interruptedBody(), 200)),
    );
    await expectLater(
      api.fetchMail(self),
      throwsA(
        isA<SocialClientException>()
            .having((e) => e.code, 'code', 'offline')
            .having((e) => e.failure, 'failure', SocialFailure.offline),
      ),
    );
  });

  test('one corrupt entry retains its ack ID and does not starve later mail', () async {
    final api = client(
      (_) async => http.Response(
        jsonEncode({
          'frames': [
            {'id': 'a', 'body': '*/', 'at': 1},
            {'id': 'b', 'body': '_w', 'at': 2},
          ],
        }),
        200,
      ),
    );
    final frames = await api.fetchMail(self);
    expect(frames.map((f) => f.id), ['a', 'b']);
    expect(frames.first.body, isEmpty);
    expect(frames.last.body, [255]);
  });

  for (final (status, contentType, body, failure) in [
    (429, 'text/plain', 'Too many requests', SocialFailure.rateLimited),
    (503, 'text/html', '<html>Service unavailable</html>', SocialFailure.offline),
  ]) {
    test('mail fetch preserves HTTP $status when the error response is not JSON', () async {
      final api = client((_) async => http.Response(body, status, headers: {'content-type': contentType}));
      await expectLater(
        api.fetchMail(self),
        throwsA(
          isA<SocialClientException>()
              .having((e) => e.code, 'code', 'http_$status')
              .having((e) => e.failure, 'failure', failure),
        ),
      );
    });
  }

  test('maps Worker and network failures while retaining the Worker error code', () async {
    for (final (status, code, failure) in [
      (413, 'mailbox_full', SocialFailure.rateLimited),
      (413, 'too_large', SocialFailure.offline),
      (401, 'bad_signature', SocialFailure.offline),
      (429, 'rate_limited', SocialFailure.rateLimited),
    ]) {
      final api = client((_) async => http.Response(jsonEncode({'error': code}), status));
      await expectLater(
        api.postMail(self.fishId, Uint8List(1)),
        throwsA(
          isA<SocialClientException>().having((e) => e.code, 'code', code).having((e) => e.failure, 'failure', failure),
        ),
      );
    }
    final api = client((_) async => throw http.ClientException('closed'));
    await expectLater(
      api.pulse(),
      throwsA(isA<SocialException>().having((e) => e.failure, 'failure', SocialFailure.offline)),
    );
  });
}
