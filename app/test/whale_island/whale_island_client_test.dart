import 'dart:convert';

import 'package:dsh_app/companion/social/social_identity.dart';
import 'package:dsh_app/remote/secret_store.dart';
import 'package:dsh_app/state/stargazer_verify_state.dart';
import 'package:dsh_app/whale_island/whale_island_client.dart';
import 'package:dsh_app/whale_island/whale_island_dna.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

const _sampleDna = WhaleIslandDna(
  theme: WhaleIslandTheme.forestLetter,
  layout: WhaleIslandLayout.windowDesk,
  windowStyle: WhaleIslandWindowStyle.bayLattice,
  whalePalette: WhaleIslandWhalePalette.matchaMint,
  whaleAccessory: WhaleIslandWhaleAccessory.sproutLeaf,
  accentPalette: WhaleIslandAccentPalette.sageLinen,
  plantStyle: WhaleIslandPlantStyle.oliveTree,
  heroProp: WhaleIslandHeroProp.brassTelescope,
  defaultMood: WhaleIslandMood.morning,
);

const _fishId = '1234567890abcdefabcd';

void main() {
  test('claims global sequential island and parses authoritative DNA payload', () async {
    http.Request? captured;
    final mock = MockClient((req) async {
      captured = req;
      return http.Response(
        jsonEncode({
          'schemaVersion': 1,
          'fishId': _fishId,
          'serialNo': 42,
          'githubId': 4242,
          'handle': 'flyingfish_dev',
          'dnaHash': 'abc123def456',
          'dna': _sampleDna.toJson(),
          'claimedAt': '2026-12-07T10:00:00Z',
          'totalClaimed': 128,
        }),
        200,
      );
    });

    final client = WhaleIslandClient(baseUrl: Uri.parse('https://go.chimneys.ai/ignored/path'), client: mock);
    final result = await client.claim('gho_sample_token', fishId: _fishId);

    expect(captured!.method, 'POST');
    expect(captured!.url, Uri.parse('https://go.chimneys.ai/api/island/claim'));
    expect(captured!.headers['Authorization'], 'Bearer gho_sample_token');
    expect(captured!.headers['Accept'], 'application/json');
    expect(captured!.headers['Content-Type'], 'application/json');
    expect(jsonDecode(captured!.body), {'fishId': _fishId});
    expect(result.fishId, _fishId);
    expect(result.toJson()['fishId'], _fishId);
    expect(result.schemaVersion, 1);
    expect(result.serialNo, 42);
    expect(result.githubId, 4242);
    expect(result.handle, 'flyingfish_dev');
    expect(result.dna, _sampleDna);
    expect(result.dnaHash, 'abc123def456');
    expect(result.claimedAt, '2026-12-07T10:00:00Z');
    expect(result.claimedAtTime, DateTime.utc(2026, 12, 7, 10, 0, 0));
    expect(result.totalClaimed, 128);
  });

  test('accepts valid claim when AUTOINCREMENT serialNo exceeds COUNT(*) totalClaimed', () async {
    final mock = MockClient(
      (_) async => http.Response(
        jsonEncode({
          'schemaVersion': 1,
          'fishId': _fishId,
          'serialNo': 45,
          'githubId': 4242,
          'handle': 'flyingfish_dev',
          'dnaHash': 'hash_45',
          'dna': _sampleDna.toJson(),
          'claimedAt': '2026-12-07T10:00:00Z',
          'totalClaimed': 42,
        }),
        200,
      ),
    );

    final client = WhaleIslandClient(client: mock);
    final result = await client.claim('gho_sample_token', fishId: _fishId);
    expect(result.serialNo, 45);
    expect(result.totalClaimed, 42);
  });

  test('claim responses require a canonical fish binding and the Star action uses the saved identity', () async {
    final payload = <String, Object?>{
      'schemaVersion': 1,
      'serialNo': 42,
      'githubId': 4242,
      'handle': 'keeper',
      'dnaHash': _sampleDna.dnaHash,
      'dna': _sampleDna.toJson(),
      'claimedAt': '2026-12-07T10:00:00Z',
      'totalClaimed': 42,
      'fishId': _fishId,
      'workerSignature': 'signature',
    };
    final parsed = WhaleIslandClaimResult.fromJson(payload)!;
    expect(parsed.fishId, _fishId);
    expect(parsed.toJson()['workerSignature'], 'signature');
    for (final invalid in [null, '', _fishId.toUpperCase(), '${_fishId}0', 42]) {
      expect(WhaleIslandClaimResult.fromJson({...payload, 'fishId': invalid}), isNull);
    }
    final sent = <String>[];
    final client = WhaleIslandClient(
      client: MockClient((request) async {
        final id = (jsonDecode(request.body) as Map)['fishId'] as String;
        sent.add(id);
        return http.Response(jsonEncode({...payload, 'fishId': id}), 200);
      }),
    );
    final container = ProviderContainer(
      overrides: [
        socialIdentityStoreProvider.overrideWithValue(MemorySecretStore()),
        whaleIslandClientProvider.overrideWithValue(client),
      ],
    );
    addTearDown(container.dispose);
    final self = await container.read(socialIdentityProvider.future);
    final claim = FutureProvider((ref) => ref.read(whaleIslandClaimProvider)(ref, 'fixtureToken'));
    final response = await container.read(claim.future);
    expect(sent, [self.fishId]);
    expect(response.fishId, self.fishId);
  });

  test('maps 401 unauthorized, 403 not_starred, and 502/network failures without leaking token', () async {
    const secretToken = 'gho_super_secret_token_never_echo';

    Future<WhaleIslandClaimException> expectError(MockClient mock, {String token = secretToken}) async {
      final client = WhaleIslandClient(client: mock);
      try {
        await client.claim(token, fishId: _fishId);
        fail('expected WhaleIslandClaimException');
      } on WhaleIslandClaimException catch (e) {
        expect(e.toString(), isNot(contains(secretToken)));
        return e;
      }
    }

    final e401 = await expectError(MockClient((_) async => http.Response('{"error":"unauthorized"}', 401)));
    expect(e401.error, WhaleIslandClaimError.unauthorized);
    expect(e401.statusCode, 401);

    final e403 = await expectError(MockClient((_) async => http.Response('{"error":"not_starred"}', 403)));
    expect(e403.error, WhaleIslandClaimError.notStarred);
    expect(e403.statusCode, 403);

    final e502 = await expectError(MockClient((_) async => http.Response('{"error":"github_upstream_error"}', 502)));
    expect(e502.error, WhaleIslandClaimError.networkError);
    expect(e502.statusCode, 502);

    final eMalformed = await expectError(
      MockClient((_) async => http.Response('{"schemaVersion":1,"serialNo":0}', 200)),
    );
    expect(eMalformed.error, WhaleIslandClaimError.networkError);

    final eNetwork = await expectError(MockClient((_) async => throw http.ClientException('offline')));
    expect(eNetwork.error, WhaleIslandClaimError.networkError);

    var hitNetwork = false;
    final eEmpty = await expectError(
      MockClient((_) async {
        hitNetwork = true;
        return http.Response('', 200);
      }),
      token: '   ',
    );
    expect(hitNetwork, isFalse);
    expect(eEmpty.error, WhaleIslandClaimError.unauthorized);
  });

  test('fetchTotalClaimed parses valid stats payload including zero', () async {
    http.Request? captured;
    final mock = MockClient((req) async {
      captured = req;
      return http.Response(jsonEncode({'schemaVersion': 1, 'totalClaimed': 42}), 200);
    });

    final client = WhaleIslandClient(baseUrl: Uri.parse('https://go.chimneys.ai/ignored/subpath'), client: mock);
    expect(await client.fetchTotalClaimed(), 42);
    expect(captured!.method, 'GET');
    expect(captured!.url, Uri.parse('https://go.chimneys.ai/api/island/stats'));
    expect(captured!.headers['Accept'], 'application/json');

    final zeroClient = WhaleIslandClient(
      client: MockClient((_) async => http.Response(jsonEncode({'schemaVersion': 1, 'totalClaimed': 0}), 200)),
    );
    expect(await zeroClient.fetchTotalClaimed(), 0);
  });

  test('fetchTotalClaimed fails silently to null on HTTP, schema, JSON, or network errors', () async {
    final cases = <MockClient>[
      MockClient((_) async => http.Response('{"error":"unavailable"}', 503)),
      MockClient((_) async => http.Response('not-json', 200)),
      MockClient((_) async => http.Response('[]', 200)),
      MockClient((_) async => http.Response(jsonEncode({'schemaVersion': 2, 'totalClaimed': 42}), 200)),
      MockClient((_) async => http.Response(jsonEncode({'schemaVersion': 1, 'totalClaimed': -1}), 200)),
      MockClient((_) async => http.Response(jsonEncode({'schemaVersion': 1, 'totalClaimed': '42'}), 200)),
      MockClient((_) async => http.Response(jsonEncode({'schemaVersion': 1}), 200)),
      MockClient((_) async => throw http.ClientException('offline')),
    ];
    for (final mock in cases) {
      final client = WhaleIslandClient(client: mock);
      expect(await client.fetchTotalClaimed(), isNull);
    }
  });

  test('whaleIslandTotalClaimedProvider reads count from whaleIslandClientProvider', () async {
    final mock = MockClient((_) async => http.Response(jsonEncode({'schemaVersion': 1, 'totalClaimed': 108}), 200));
    final container = ProviderContainer(
      overrides: [whaleIslandClientProvider.overrideWithValue(WhaleIslandClient(client: mock))],
    );
    addTearDown(container.dispose);

    expect(await container.read(whaleIslandTotalClaimedProvider.future), 108);
    expect(formatWhaleIslandSerialDigits(109), '00109');
    expect(formatWhaleIslandSerialDigits(123456), '123456');
  });
}
