import 'dart:convert';
import 'dart:io';

import 'package:dsh_app/companion/companion_light.dart' show CompanionHostError, CompanionHostFailure;
import 'package:dsh_app/companion/companion_memory_worker.dart' show CompanionAuxiliaryReply, CompanionMemoryTransport;
import 'package:dsh_app/companion/companion_pack.dart' show companionBundledCharacterKey;
import 'package:dsh_app/companion/companion_state.dart';
import 'package:dsh_app/companion/social/social_models.dart';
import 'package:dsh_app/state/companion_agent_state.dart' show companionSocialRouteProvider;
import 'package:dsh_app/state/connection_state.dart' show HostConnection, activeConnectionProvider;
import 'package:dsh_app/state/hosts_state.dart' show ActiveHostController, HostRef, activeHostProvider;
import 'package:dsh_app/state/settings_state.dart' show AppSettings, settingsProvider;
import 'package:dsh_app/usage/usage_stats.dart';
import 'package:dsh_client/dsh_client.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../../tooling/companion/offline_http.dart';

/// Her Host route as the porch sees it: any provider, no phone key behind it.
class _HostRoute implements CompanionMemoryTransport {
  final requests = <({String requestId, String category})>[];

  @override
  bool get configured => true;
  @override
  String get provider => 'openrouter';
  @override
  String get model => 'deepseek/deepseek-v4.1-flash-1017-free';

  @override
  Future<CompanionAuxiliaryReply> call({
    required String requestId,
    String? reservedModel,
    required String category,
    required String system,
    required String input,
    required int maxTokens,
    required Future<void> cancelled,
    required void Function() onDispatchUncertain,
    required void Function() onSent,
    required void Function(Map<String, Object?>) onUsage,
  }) async {
    requests.add((requestId: requestId, category: category));
    return CompanionAuxiliaryReply(
      text: jsonEncode({
        'publicPersona': '在窗台上晒太阳。',
        'tags': ['晒太阳'],
        'greetingLine': '进来坐坐吧。',
      }),
      terminal: 'complete',
      complete: true,
    );
  }
}

ProviderContainer _porch(Future<CompanionMemoryTransport> Function() route) {
  final container = ProviderContainer(
    overrides: [
      companionSocialRouteProvider.overrideWithValue(route),
      // No DeepSeek key: only her own route can draft.
      settingsProvider.overrideWithBuild((_, _) => const AppSettings()),
    ],
  );
  addTearDown(container.dispose);
  return container;
}

class _ActiveHost extends ActiveHostController {
  @override
  HostRef build() => HostRef.local;
}

class _Usage extends UsageStatsController {
  final receipts = <({UsageTokenSource source, Map<String, Object?>? counts, bool partial})>[];

  @override
  UsageStatsState build() => const UsageStatsState();

  @override
  void tokenUsage(UsageTokenSource source, Map<String, Object?>? rawUsage, {bool partial = false}) {
    receipts.add((source: source, counts: rawUsage, partial: partial));
  }
}

/// Saved-binding loading, route selection, SDK discovery and phone SSE parsing
/// use production code. Preference storage and HTTP responses are local fixtures.
class _Discovery {
  _Discovery(this.container, this.hostRequests, this.phoneRequests, this.usage);

  static const session = 'social-discovery-fixture';
  static const path = '/dsh-go/v1/companion/auxiliary';

  final ProviderContainer container;
  final List<({String method, Uri uri})> hostRequests;
  final List<http.Request> phoneRequests;
  final _Usage usage;

  static Future<_Discovery> open(int status, {String? code, bool phoneKey = false}) async {
    SharedPreferences.setMockInitialValues({
      'companion_mode': 'full',
      'companion_identity_owner': companionBundledCharacterKey,
      'companion_sessions': jsonEncode({
        'local:local': {'id': session, 'full': true},
      }),
    });
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    final hostRequests = <({String method, Uri uri})>[];
    server.listen((request) async {
      hostRequests.add((method: request.method, uri: request.uri));
      await request.drain<void>();
      if (request.method == 'GET' && request.uri.path == path) {
        request.response
          ..statusCode = status
          ..headers.contentType = code == null ? ContentType.text : ContentType.json
          ..write(
            code == null
                ? 'Synthetic discovery refusal'
                : jsonEncode({
                    'error': {'code': code},
                    'dispatched': false,
                  }),
          );
      } else {
        request.response
          ..statusCode = 500
          ..write('Unexpected fixture request');
      }
      await request.response.close();
    });
    // No DNS or external socket is available to the real SDK connection.
    final hostHttp = CompanionOfflineHttpOverrides().createHttpClient(null);
    addTearDown(() => hostHttp.close(force: true));
    final uri = Uri.parse('http://127.0.0.1:${server.port}');
    final client = DshClient(
      DshConnection(
        uri,
        httpClient: hostHttp,
        cookie: DshCookie(name: 'dsh-auth-test', value: 'fixture-cookie', authority: uri.authority),
      ),
    );
    addTearDown(client.close);
    final phoneRequests = <http.Request>[];
    final usage = _Usage();
    final container = ProviderContainer(
      overrides: [
        activeHostProvider.overrideWith(_ActiveHost.new),
        activeConnectionProvider.overrideWithValue(AsyncData(HostConnection(client: client, isLocal: true))),
        settingsProvider.overrideWithBuild((_, _) => AppSettings(apiKey: phoneKey ? 'fixture-key' : '')),
        companionLightClientProvider.overrideWithValue(
          () => MockClient((request) async {
            phoneRequests.add(request);
            return _phoneReply();
          }),
        ),
        usageStatsProvider.overrideWith(() => usage),
      ],
    );
    addTearDown(container.dispose);
    await container.read(companionModeProvider.notifier).choose(CompanionMode.full);
    final bindings = container.read(companionSessionsProvider.notifier);
    await bindings.ready;
    expect(bindings.ofCharacter(HostRef.local, companionBundledCharacterKey)?.sessionId, session);
    return _Discovery(container, hostRequests, phoneRequests, usage);
  }

  void expectRequests({required int phoneCalls}) {
    // Exactly one discovery GET, no Host POST or other session operation.
    expect(hostRequests.map((request) => request.method), ['GET']);
    expect(hostRequests.single.uri.path, path);
    expect(hostRequests.single.uri.queryParameters, {'sessionId': session});
    expect(phoneRequests, hasLength(phoneCalls));
    expect(usage.receipts, hasLength(phoneCalls));
  }
}

http.Response _phoneReply() {
  final events = [
    {
      'type': 'message_start',
      'message': {
        'usage': {'input_tokens': 10, 'output_tokens': 0},
      },
    },
    {
      'type': 'content_block_delta',
      'delta': {
        'type': 'text_delta',
        'text': jsonEncode({
          'publicPersona': '在窗台上晒太阳。',
          'tags': ['晒太阳'],
          'greetingLine': '进来坐坐吧。',
        }),
      },
    },
    {
      'type': 'message_delta',
      'delta': {'stop_reason': 'end_turn'},
      'usage': {'output_tokens': 11},
    },
    {'type': 'message_stop'},
  ];
  return http.Response.bytes(
    utf8.encode(events.map((event) => 'data: ${jsonEncode(event)}\n\n').join()),
    200,
    headers: {'content-type': 'text/event-stream'},
  );
}

void main() {
  const base = SocialCard(fishId: 'f', fishName: '鹅鲸', ownerAlias: 'Q');

  test('a card drafts through her own route with no DeepSeek key, as a followup a Host accepts', () async {
    final route = _HostRoute();
    final drafter = _porch(() async => route).read(socialCardDrafterProvider);
    final first = await drafter.draft(base: base, persona: '', variant: 0);
    await drafter.draft(base: base, persona: '', variant: 1);

    expect(first.greetingLine, '进来坐坐吧。');
    expect(route.requests.map((r) => r.category), everyElement('followup'));
    // A Host retains IDs; each model call supplies a fresh opaque ID.
    final ids = route.requests.map((r) => r.requestId).toList();
    expect(ids.toSet(), hasLength(2));
    for (final id in ids) {
      expect(id, isNotEmpty);
      expect(id.runes.length, lessThanOrEqualTo(128));
      expect(id, startsWith('social-'));
      expect(id, isNot(matches(RegExp(r'[\u0000-\u001f\u007f]'))));
    }
  });

  test('a Host she can not reach reads as offline, not as a missing model', () async {
    final drafter = _porch(() async => throw const CompanionHostError(CompanionHostFailure.disconnected))
        .read(socialCardDrafterProvider);
    await expectLater(
      drafter.draft(base: base, persona: '', variant: 0),
      throwsA(isA<SocialException>().having((e) => e.failure, 'failure', SocialFailure.offline)),
    );
  });

  // A gateway's 429 need not use the Host's auxiliary-busy code. Exercise
  // both SDK exception paths through actual HTTP, before any model POST.
  for (final (status, code, failure) in [
    (429, null, SocialFailure.rateLimited),
    (429, 'rate-limited', SocialFailure.rateLimited),
    (503, null, SocialFailure.offline),
    (403, 'companion/auxiliary-forbidden', SocialFailure.offline),
    (409, 'companion/auxiliary-busy', SocialFailure.rateLimited),
  ]) {
    test('discovery $status/${code ?? 'plain'} reports $failure without a model POST or usage', () async {
      final fixture = await _Discovery.open(status, code: code);
      final outcome = await fixture.container
          .read(socialCardDrafterProvider)
          .draft(base: base, persona: '', variant: 0)
          .then<Object>((card) => card, onError: (Object error) => error);

      fixture.expectRequests(phoneCalls: 0);
      expect(outcome, isA<SocialException>().having((error) => error.failure, 'failure', failure));
    });
  }

  for (final code in [null, 'rate-limited']) {
    test('discovery 429/${code ?? 'plain'} keeps one configured phone fallback', () async {
      final fixture = await _Discovery.open(429, code: code, phoneKey: true);
      final card = await fixture.container.read(socialCardDrafterProvider).draft(base: base, persona: '', variant: 0);

      fixture.expectRequests(phoneCalls: 1);
      expect(card.greetingLine, '进来坐坐吧。');
      expect(fixture.phoneRequests.single.method, 'POST');
      expect((jsonDecode(fixture.phoneRequests.single.body) as Map)['max_tokens'], 384);
      expect(fixture.usage.receipts.single.source, UsageTokenSource.companion);
      expect(fixture.usage.receipts.single.partial, isFalse);
      expect(fixture.usage.receipts.single.counts, {'inputTokens': 10, 'outputTokens': 11});
    });
  }

  test('discovery selection changed stays offline without falling back to a configured phone', () async {
    final fixture = await _Discovery.open(409, code: 'companion/auxiliary-selection-changed', phoneKey: true);
    final outcome = await fixture.container
        .read(socialCardDrafterProvider)
        .draft(base: base, persona: '', variant: 0)
        .then<Object>((card) => card, onError: (Object error) => error);

    fixture.expectRequests(phoneCalls: 0);
    expect(outcome, isA<SocialException>().having((error) => error.failure, 'failure', SocialFailure.offline));
  });
}
