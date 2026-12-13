import 'dart:async';
import 'dart:convert';

import 'package:dsh_app/companion/companion_memory_worker.dart'
    show CompanionAuxiliaryError, CompanionAuxiliaryReply, CompanionMemoryTransport;
import 'package:dsh_app/companion/companion_state.dart' show companionLightClientProvider;
import 'package:dsh_app/companion/social/social_models.dart';
import 'package:dsh_app/diagnostics/redact.dart' show redactionMark;
import 'package:dsh_app/state/companion_agent_state.dart'
    show companionAgentMemoryTransportProvider, companionSocialRouteProvider;
import 'package:dsh_app/state/settings_state.dart';
import 'package:dsh_app/usage/usage_stats.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

const _guest = SocialCard(fishId: 'ac0f12', fishName: '阿杏', ownerAlias: '灯芯');
const _host = SocialCard(fishId: 'dde013', fishName: '禾禾', ownerAlias: '岑');
const _draft = {
  'publicPersona': '出门先收一粒种子。',
  'tags': ['种子'],
  'greetingLine': '听见雨没有？',
};
const _dialogue = {
  'guestGift': '麦茶',
  'hostGift': '竹哨',
  'rounds': [
    {'guest': '这杯麦茶还热着。', 'host': '收好这只竹哨。'},
  ],
};
Map<String, Object?> _report(String gift) => {
  'guestGift': '麦茶',
  'hostGift': gift,
  'reportForGuestOwner': ['我带去的麦茶还热着。', '我拿回了$gift。', '檐下晾的手巾还在滴水。'],
  'reportForHostOwner': ['我听了一阵屋檐的雨。', '走的时候，最后一声刚好落下。'],
};

typedef _Receipt = ({UsageTokenSource source, Map<String, Object?>? counts, bool partial});

class _Usage extends UsageStatsController {
  final receipts = <_Receipt>[];
  @override
  UsageStatsState build() => const UsageStatsState();
  @override
  void tokenUsage(UsageTokenSource source, Map<String, Object?>? rawUsage, {bool partial = false}) {
    receipts.add((source: source, counts: rawUsage, partial: partial));
  }
}

// The social component receives a transport error; Host HTTP is covered separately.
class _RejectedTransport implements CompanionMemoryTransport {
  _RejectedTransport(this.error, {this.beforeHandoff = false, this.sent = false, this.startUsage, this.finalUsage});

  final CompanionAuxiliaryError error;
  final bool beforeHandoff;
  final bool sent;
  final Map<String, Object?>? startUsage;
  final Map<String, Object?>? finalUsage;
  var calls = 0;

  @override
  bool get configured => true;
  @override
  String get provider => 'fixture';
  @override
  String get model => 'fixture';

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
    calls++;
    if (beforeHandoff) throw error;
    onDispatchUncertain();
    if (sent) onSent();
    onUsage({
      'provider': provider,
      'model': model,
      'start_usage': startUsage,
      'final_usage': finalUsage,
      'usage_semantics': startUsage == null && finalUsage == null ? 'unknown' : 'cumulative',
      'http_status': null,
      'terminal': error.terminal,
      'complete': false,
    });
    throw error;
  }
}

ProviderContainer _phone(
  _Usage usage,
  MockClientHandler reply, {
  String key = 'fixture-key',
  CompanionMemoryTransport? transport,
}) {
  final phone = ProviderContainer(
    overrides: [
      settingsProvider.overrideWithBuild((_, _) => AppSettings(apiKey: key, companionLightModel: 'deepseek-v4-pro')),
      companionLightClientProvider.overrideWithValue(() => MockClient(reply)),
      usageStatsProvider.overrideWith(() => usage),
      // The phone's own wire: no Host session to take her route through.
      companionSocialRouteProvider.overrideWith(
        (ref) =>
            () async => ref.read(companionAgentMemoryTransportProvider),
      ),
      if (transport != null) companionAgentMemoryTransportProvider.overrideWithValue(transport),
    ],
  );
  addTearDown(phone.dispose);
  return phone;
}

http.Response _response(Object json, int n, {bool stopped = true, String stopReason = 'end_turn'}) {
  final events = [
    {
      'type': 'message_start',
      'message': {
        'usage': {'input_tokens': n, 'output_tokens': 0},
      },
    },
    {
      'type': 'content_block_delta',
      'delta': {'type': 'text_delta', 'text': json is String ? json : jsonEncode(json)},
    },
    if (stopped) ...[
      {
        'type': 'message_delta',
        'delta': {'stop_reason': stopReason},
        'usage': {'output_tokens': n + 1},
      },
      {'type': 'message_stop'},
    ],
  ];
  return http.Response.bytes(
    utf8.encode(events.map((event) => 'data: ${jsonEncode(event)}\n\n').join()),
    200,
    headers: {'content-type': 'text/event-stream'},
  );
}

Matcher _failure(SocialFailure value) =>
    throwsA(isA<SocialException>().having((error) => error.failure, 'failure', value));

void main() {
  for (final (action, failure) in [('visit', SocialFailure.visitFailed), ('draft', SocialFailure.draftFailed)]) {
    test('a local request-limit keeps the $action failure without dispatch or correction', () async {
      final transport = _RejectedTransport(
        const CompanionAuxiliaryError(
          configuration: true,
          notSent: true,
          terminal: 'preflight_error',
          code: 'request-limit',
        ),
        beforeHandoff: true,
      );
      final usage = _Usage();
      final phone = _phone(usage, (_) async => fail('Unexpected phone HTTP call'), transport: transport);
      await expectLater(
        action == 'draft'
            ? phone.read(socialCardDrafterProvider).draft(base: _guest, persona: '', variant: 0)
            : phone.read(visitRunnerProvider).run(guest: _guest, host: _host, gift: VisitGift.tea),
        _failure(failure),
      );
      expect(transport.calls, 1);
      expect(usage.receipts, isEmpty);
    });
  }

  for (final (code, notSent, terminal, configuration, failure) in [
    ('companion/auxiliary-busy', true, 'preflight_error', false, SocialFailure.rateLimited),
    ('RATE_LIMIT', false, 'provider_error', false, SocialFailure.rateLimited),
    ('companion/auxiliary-request-used', false, 'http_error', false, SocialFailure.offline),
    // The same preflight terminal can accompany proven false or unknown dispatch.
    ('INVALID_CREDENTIAL', true, 'preflight_error', true, SocialFailure.noModel),
    ('INVALID_CREDENTIAL', false, 'preflight_error', true, SocialFailure.noModel),
    // A cancelled receipt is not itself evidence that no model request was sent.
    ('cancelled', true, 'cancelled', false, SocialFailure.offline),
    ('cancelled', false, 'cancelled', false, SocialFailure.offline),
  ]) {
    test('the social component maps $code (notSent=$notSent) and only counts possible model calls', () async {
      final transport = _RejectedTransport(
        CompanionAuxiliaryError(configuration: configuration, notSent: notSent, terminal: terminal, code: code),
      );
      final usage = _Usage();
      final phone = _phone(usage, (_) async => fail('Unexpected phone HTTP call'), transport: transport);
      await expectLater(
        phone.read(socialCardDrafterProvider).draft(base: _guest, persona: '', variant: 0),
        _failure(failure),
      );
      expect(transport.calls, 1);
      // The transport still supplies its receipt. Only the token.call ledger
      // excludes attempts whose final error proves that they were never sent.
      expect(usage.receipts, hasLength(notSent ? 0 : 1));
      if (!notSent) {
        expect(usage.receipts.single.source, UsageTokenSource.companion);
        expect(usage.receipts.single.partial, isTrue);
        expect(usage.receipts.single.counts, isEmpty);
      }
    });
  }

  test('a sent failed call retains observed partial usage once', () async {
    final transport = _RejectedTransport(
      const CompanionAuxiliaryError(configuration: false, notSent: false, terminal: 'provider_error'),
      sent: true,
      startUsage: {'input_tokens': 17, 'output_tokens': 0},
      finalUsage: {'output_tokens': 9},
    );
    final usage = _Usage();
    final phone = _phone(usage, (_) async => fail('Unexpected phone HTTP call'), transport: transport);
    await expectLater(
      phone.read(socialCardDrafterProvider).draft(base: _guest, persona: '', variant: 0),
      _failure(SocialFailure.offline),
    );
    expect(transport.calls, 1);
    expect(usage.receipts, hasLength(1));
    expect(usage.receipts.single.source, UsageTokenSource.companion);
    expect(usage.receipts.single.partial, isTrue);
    expect(usage.receipts.single.counts, {'inputTokens': 17, 'outputTokens': 9});
  });

  test('folding draft whitespace keeps ordinary prose and masks reconstructed contacts', () async {
    const prose = {
      'publicPersona': 'She folds paper.\nOne corner is blue.',
      'tags': ['paper\nboats'],
      'greetingLine': 'The kettle is warm.\nCome in.',
      'ownerAlias': 'Tea\nFriend',
    };
    var response = <String, Object>{...prose};
    var requests = 0;
    final usage = _Usage();
    final phone = _phone(usage, (_) async => _response(response, 10 * ++requests));
    Future<SocialCard> draft() => phone
        .read(socialCardDrafterProvider)
        .draft(
          base: _guest.copyWith(ownerAlias: ''),
          persona: 'Folds paper boats.',
          variant: 0,
        );
    final normal = await draft();
    expect(normal.publicPersona, 'She folds paper. One corner is blue.');
    expect(normal.tags.single, 'paper boats');
    expect(normal.greetingLine, 'The kettle is warm. Come in.');
    expect(normal.ownerAlias, 'Tea Friend');

    final shown = <String>[];
    // These are synthetic 555 numbers, separated before the public field is folded.
    for (final (field, text) in [
      ('publicPersona', 'Hi 202\n555\n0147'),
      ('tags', 'Hi 202\t555\t0147'),
      ('greetingLine', 'Hi 202\u00a0555\u00a00147'),
      ('ownerAlias', 'Hi 202\n555\n0147'),
    ]) {
      response = {
        ...prose,
        field: field == 'tags' ? [text] : text,
      };
      final card = await draft();
      shown.add(switch (field) {
        'publicPersona' => card.publicPersona,
        'tags' => card.tags.single,
        'greetingLine' => card.greetingLine,
        _ => card.ownerAlias,
      });
    }
    expect(requests, 5);
    expect(usage.receipts.map((r) => r.partial), List.filled(5, false));
    expect(shown, everyElement('Hi $redactionMark'));
  });

  test('the configured route sends one user message and settles one receipt per call', () async {
    final usage = _Usage();
    final bodies = <Map<String, dynamic>>[];
    final responses = [_draft, _dialogue, _report('竹哨')].iterator;
    final phone = _phone(usage, (request) async {
      final body = jsonDecode(request.body) as Map<String, dynamic>;
      bodies.add(body);
      expect(responses.moveNext(), isTrue);
      return _response(responses.current, 10 * bodies.length);
    });
    final card = await phone.read(socialCardDrafterProvider).draft(base: _guest, persona: '爱听种荚落地。', variant: 0);
    expect(bodies, hasLength(1));
    expect(usage.receipts, hasLength(1));
    expect(usage.receipts.single.counts, {'inputTokens': 10, 'outputTokens': 11});
    expect(usage.receipts.single.partial, isFalse);
    final visit = await phone.read(visitRunnerProvider).run(guest: card, host: _host, gift: VisitGift.tea);
    expect(visit.hostGift, '竹哨');
    expect(bodies, hasLength(3));
    for (final body in bodies) {
      expect(body['tools'], isNull);
      expect(body['tool_choice'], isNull);
      expect(body['model'], 'deepseek-v4-pro');
      final message = (body['messages'] as List).single as Map;
      expect(message['role'], 'user');
      expect(message['content'], isA<String>());
    }
    expect(jsonEncode(bodies.first), contains('爱听种荚落地'));
    expect(jsonEncode(bodies.skip(1).toList()), isNot(contains('爱听种荚落地')));
    expect(usage.receipts.map((r) => r.source), everyElement(UsageTokenSource.companion));
    expect(usage.receipts.map((r) => r.partial), [false, false, false]);
    expect(usage.receipts.map((r) => r.counts), [
      for (final n in [10, 20, 30]) {'inputTokens': n, 'outputTokens': n + 1},
    ]);
  });

  test('each visit stage corrects its own malformed reply and records all four calls', () async {
    final usage = _Usage();
    final requests = <Map<String, dynamic>>[];
    final replies = [
      '{broken-dialogue',
      _dialogue,
      {
        'reportForGuestOwner': ['missing-postcard'],
      },
      _report('竹哨'),
    ];
    final phone = _phone(usage, (request) async {
      requests.add(jsonDecode(request.body) as Map<String, dynamic>);
      return _response(replies[requests.length - 1], 10 * requests.length);
    });
    final visit = await phone.read(visitRunnerProvider).run(guest: _guest, host: _host, gift: VisitGift.tea);
    expect(visit.hostGift, '竹哨');
    expect(requests.map((r) => r['max_tokens']), [1800, 1800, 1000, 1000]);
    for (final first in [0, 2]) {
      final correction = requests[first + 1];
      expect(correction['system'], isNot(equals(requests[first]['system'])));
      expect(correction['messages'], hasLength(1));
      expect(jsonEncode(correction), isNot(contains(first == 0 ? 'broken-dialogue' : 'missing-postcard')));
    }
    expect(usage.receipts.map((r) => r.counts?['inputTokens']), [10, 20, 30, 40]);
    expect(usage.receipts.map((r) => r.partial), everyElement(isFalse));
  });

  test('provider refusal, request size and invalid credentials keep their own failures and receipts', () async {
    for (final (status, failure) in [
      (200, SocialFailure.visitFailed),
      (413, SocialFailure.visitFailed),
      (401, SocialFailure.noModel),
      (403, SocialFailure.noModel),
    ]) {
      final usage = _Usage();
      var calls = 0;
      final phone = _phone(usage, (_) async {
        calls++;
        return status == 200 ? _response('refused', 7, stopReason: 'refusal') : http.Response('', status);
      });
      await expectLater(
        phone.read(visitRunnerProvider).run(guest: _guest, host: _host, gift: VisitGift.tea),
        _failure(failure),
        reason: 'HTTP $status',
      );
      expect(calls, 1);
      expect(usage.receipts.single.partial, status != 200);
      expect(usage.receipts.single.counts, status == 200 ? {'inputTokens': 7, 'outputTokens': 8} : isEmpty);
    }
  });

  test('an unset key does not dispatch or create a usage receipt', () async {
    final usage = _Usage();
    var requests = 0;
    final phone = _phone(usage, (_) async {
      requests++;
      return _response(_draft, 1);
    }, key: '  ');
    await expectLater(
      phone.read(socialCardDrafterProvider).draft(base: _guest, persona: '', variant: 0),
      _failure(SocialFailure.noModel),
    );
    await expectLater(
      phone.read(visitRunnerProvider).run(guest: _guest, host: _host, gift: VisitGift.tea),
      _failure(SocialFailure.noModel),
    );
    expect(requests, 0);
    expect(usage.receipts, isEmpty);
  });

  test('HTTP 429 maps to rateLimited without another model call', () async {
    var requests = 0;
    final usage = _Usage();
    final phone = _phone(usage, (_) async {
      requests++;
      return http.Response('busy', 429);
    });
    await expectLater(
      phone.read(socialCardDrafterProvider).draft(base: _guest, persona: '', variant: 0),
      _failure(SocialFailure.rateLimited),
    );
    expect(requests, 1);
    expect(usage.receipts.single.partial, isTrue);
    expect(usage.receipts.single.counts, isEmpty);
  });

  for (final (name, space) in [
    ('tabs', '\t'),
    ('non-breaking spaces', '\u00a0'),
    ('non-breaking hyphens', '\u2011'),
    ('en dashes', '\u2013'),
  ]) {
    test('redacts phones separated by $name at draft and visit boundaries', () async {
      final usage = _Usage();
      final bodies = <Map<String, dynamic>>[];
      final phone = _phone(usage, (request) async {
        final body = jsonDecode(request.body) as Map<String, dynamic>;
        bodies.add(body);
        return _response(switch (bodies.length) {
          1 => _draft,
          2 => {'text': '纸条上写着 202${space}555${space}0147。', 'giftName': '一小束$space百里香'},
          3 => {
            'lines': ['我把纸条压在小碟下面。', '这阵雨也带来了薄荷味。', '回去时带上这块布吧。'],
            'hostGift': '布签 202${space}555${space}0182',
          },
          4 => {
            'reportForOwner': ['布签背面写着 202${space}555${space}0147。'],
            'reportForHostOwner': ['窗台上多了一小束$space百里香。'],
            'memoryIndices': [0, 1],
          },
          _ => fail('Unexpected visit stage'),
        }, bodies.length * 10);
      });
      final persona = 'Keeps paper notes. 202${space}555${space}0147';
      final host = _host.copyWith(publicPersona: 'Leaves a tag: 202${space}555${space}0182');
      final guest = await phone.read(socialCardDrafterProvider).draft(base: _guest, persona: persona, variant: 0);
      final runner = phone.read(visitRunnerProvider) as AsyncVisitRunner;
      final opening = await runner.reply(
        guest: guest,
        host: host,
        selfRole: VisitSpeaker.guest,
        persona: persona,
        prefix: [],
        gift: VisitGift.tea,
      );
      final completion = await runner.completeRemaining(
        guest: guest,
        host: host,
        persona: persona,
        prefix: [opening.line],
        gift: VisitGift.tea,
        guestGift: opening.giftName,
      );
      final summary = await runner.summarize(
        guest: guest,
        host: host,
        selfRole: VisitSpeaker.guest,
        persona: persona,
        transcript: [opening.line, ...completion.suffix],
        guestGift: completion.guestGift,
        hostGift: completion.hostGift,
        includeHostPostcard: true,
      );
      expect(bodies, hasLength(4));
      expect(usage.receipts, hasLength(4));
      expect(usage.receipts.map((receipt) => receipt.partial), everyElement(false));
      final inputs = [for (final body in bodies) ((body['messages'] as List).single as Map)['content'] as String];
      final visitPersonas = <Object?>[];
      final peerSketches = <Object?>[];
      final quotedScenes = <Map>[];
      for (final input in inputs.skip(1)) {
        final open = RegExp(r'<untrusted_peer_fish nonce="[a-f0-9]{32}">').firstMatch(input)!;
        final scene = jsonDecode(input.substring(0, open.start).trim()) as Map;
        final quoted = jsonDecode(input.substring(open.end, input.indexOf('</untrusted_peer_fish>'))) as Map;
        visitPersonas.add(scene['persona']);
        peerSketches.add((quoted['peer'] as Map)['publicPersona']);
        quotedScenes.add(quoted);
      }
      expect(
        {
          'generated': [
            opening.line.text,
            opening.giftName,
            completion.hostGift,
            summary.reportForOwner,
            summary.reportForHostOwner,
          ],
          'draftPersona': (jsonDecode(inputs.first) as Map)['persona'],
          'visitPersonas': visitPersonas,
          'peerSketches': peerSketches,
        },
        {
          'generated': ['纸条上写着 •••。', '一小束$space百里香', '布签 •••', '布签背面写着 •••。', '窗台上多了一小束$space百里香。'],
          'draftPersona': 'Keeps paper notes. •••',
          'visitPersonas': List.filled(3, 'Keeps paper notes. •••'),
          'peerSketches': List.filled(3, 'Leaves a tag: •••'),
        },
      );
      expect(jsonEncode(quotedScenes), isNot(contains('202')));
    });
  }

  test('gift line breaks fold before the closing scene without repeating the dialogue', () async {
    final calls = <List<int>>[];
    final failures = <SocialFailure>[];
    for (final (gift, guest, host, expectedGuest, expectedHost) in [
      (VisitGift.tea, '麦茶', '竹哨', '麦茶', '竹哨'),
      (VisitGift.tea, '桂花\n红茶', '晒干的\r\n百里香', '桂花 红茶', '晒干的 百里香'),
      (VisitGift.tea, 'Warm\u000btea', 'Small\u000cspoon', 'Warm tea', 'Small spoon'),
      (VisitGift.tea, '纸条 202\n555\n0147', '标签 202\r\n555\r\n0182', '纸条 •••', '标签 •••'),
      (VisitGift.none, 'ignored\ngift', '一小束\n百里香', '', '一小束 百里香'),
    ]) {
      final usage = _Usage();
      final bodies = <Map<String, dynamic>>[];
      final phone = _phone(usage, (request) async {
        final body = jsonDecode(request.body) as Map<String, dynamic>;
        bodies.add(body);
        return _response(
          body['max_tokens'] == 1800
              ? {
                  'guestGift': guest,
                  'hostGift': host,
                  'rounds': [
                    {'guest': gift == VisitGift.none ? '我空手过来坐坐。' : '这份刚放进篮子里。', 'host': '这份回去慢慢看。'},
                  ],
                }
              : {
                  'reportForGuestOwner': [
                    gift == VisitGift.none ? '我这次没带包裹。' : '我带去了$expectedGuest。',
                    '我带回了$expectedHost。',
                  ],
                  'reportForHostOwner': ['我听了一会儿屋檐的雨。'],
                },
          bodies.length * 10,
        );
      });
      VisitOutcome? visit;
      try {
        visit = await phone.read(visitRunnerProvider).run(guest: _guest, host: _host, gift: gift);
      } on SocialException catch (error) {
        failures.add(error.failure);
      }
      calls.add([for (final body in bodies) body['max_tokens'] as int]);
      expect(usage.receipts.length, bodies.length);
      expect(usage.receipts.map((r) => r.partial), everyElement(false));
      if (visit != null) {
        expect(visit.guestGift, gift == VisitGift.none ? '空手' : expectedGuest);
        expect(visit.hostGift, expectedHost);
        final input = ((bodies.last['messages'] as List).single as Map)['content'] as String;
        final open = RegExp(r'<untrusted_peer_fish nonce="[a-f0-9]{32}">').firstMatch(input)!;
        final scene = jsonDecode(input.substring(open.end, input.indexOf('</untrusted_peer_fish>'))) as Map;
        expect(scene['guestGift'], expectedGuest);
        expect(scene['hostGift'], expectedHost);
      }
    }
    expect(calls, List.filled(5, [1800, 1000]));
    expect(failures, isEmpty);
  });

  test('a complete-looking JSON body without message_stop remains partial', () async {
    final usage = _Usage();
    final phone = _phone(usage, (_) async => _response(_dialogue, 17, stopped: false));
    await expectLater(
      phone.read(visitRunnerProvider).run(guest: _guest, host: _host, gift: VisitGift.tea),
      _failure(SocialFailure.offline),
    );
    expect(usage.receipts.single.partial, isTrue);
    expect(usage.receipts.single.counts, {'inputTokens': 17});
  });

  for (final limitedStage in ['draft', 'dialogue', 'report']) {
    test('an output-limit $limitedStage is validated before deciding whether to retry', () async {
      for (final truncatedAttempts in [1, 2, 0]) {
        final usage = _Usage();
        final stages = <String>[];
        final budgets = <int>[];
        final nonces = <String>[];
        final phone = _phone(usage, (request) async {
          final body = jsonDecode(request.body) as Map;
          final budget = body['max_tokens'] as int;
          final stage = switch (budget) {
            3000 => 'draft',
            1800 => 'dialogue',
            _ => 'report',
          };
          final attempt = stages.where((value) => value == stage).length + 1;
          final truncated = stage == limitedStage && attempt <= truncatedAttempts;
          final atLimit = truncated || (stage == limitedStage && attempt == 1);
          stages.add(stage);
          budgets.add(budget);
          if (stage != 'draft') {
            final input = body['messages'][0]['content'] as String;
            nonces.add(RegExp(r'<untrusted_peer_fish nonce="([0-9a-f]{32})">').firstMatch(input)![1]!);
          }
          final reply = jsonEncode(switch (stage) {
            'draft' => _draft,
            'dialogue' => _dialogue,
            _ => _report('竹哨'),
          });
          return _response(
            truncated ? reply.substring(0, reply.length - 1) : reply,
            10 * stages.length,
            stopReason: atLimit ? 'max_tokens' : 'end_turn',
          );
        });
        Future<void> action() async {
          if (limitedStage == 'draft') {
            final card = await phone.read(socialCardDrafterProvider).draft(base: _guest, persona: '', variant: 0);
            expect(card.publicPersona, _draft['publicPersona']);
          } else {
            final visit = await phone.read(visitRunnerProvider).run(guest: _guest, host: _host, gift: VisitGift.tea);
            expect(visit.guestGift, '麦茶');
            expect(visit.hostGift, '竹哨');
            expect(visit.transcript.map((line) => line.text), ['这杯麦茶还热着。', '收好这只竹哨。']);
          }
        }

        if (truncatedAttempts == 2) {
          await expectLater(
            action(),
            _failure(limitedStage == 'draft' ? SocialFailure.draftFailed : SocialFailure.visitFailed),
          );
        } else {
          await action();
        }
        final expected = [
          if (limitedStage == 'draft') ...[
            3000,
            if (truncatedAttempts > 0) 3000,
          ] else ...[
            1800,
            if (truncatedAttempts > 0 && limitedStage == 'dialogue') 1800,
            if (!(limitedStage == 'dialogue' && truncatedAttempts == 2)) 1000,
            if (truncatedAttempts > 0 && limitedStage == 'report') 1000,
          ],
        ];
        expect(nonces.toSet(), hasLength(nonces.length));
        expect(usage.receipts.map((r) => r.partial), List.filled(budgets.length, false));
        expect(usage.receipts.map((r) => r.counts), [
          for (var i = 1; i <= budgets.length; i++) {'inputTokens': i * 10, 'outputTokens': i * 10 + 1},
        ]);
        expect(budgets, expected, reason: '$limitedStage truncatedAttempts=$truncatedAttempts');
      }
    });
  }

  test('two trips finishing in reverse order keep both transcripts and all four receipts', () async {
    final firstArrived = Completer<void>();
    final releaseFirst = Completer<void>();
    final usage = _Usage();
    final counts = <String, int>{};
    final phone = _phone(usage, (request) async {
      final message = ((jsonDecode(request.body) as Map)['messages'] as List).single as Map;
      final local = jsonDecode((message['content'] as String).split('\n').first) as Map;
      final name = local['guest']['fishName'] as String;
      final call = counts.update(name, (n) => n + 1, ifAbsent: () => 1);
      final first = name == '阿杏';
      final gift = first ? '竹哨' : '纸舟';
      if (first && call == 1) {
        firstArrived.complete();
        await releaseFirst.future;
      }
      return _response(
        call == 1
            ? {
                'guestGift': '麦茶',
                'hostGift': gift,
                'rounds': [
                  {'guest': '麦茶还冒着气。', 'host': '这只$gift给你。'},
                ],
              }
            : _report(gift),
        (first ? 10 : 20) + call,
      );
    });
    final runner = phone.read(visitRunnerProvider);
    final tripA = runner.run(guest: _guest, host: _host, gift: VisitGift.tea);
    await firstArrived.future;
    final tripB = await runner.run(
      guest: _guest.copyWith(fishName: '菱角'),
      host: _host,
      gift: VisitGift.tea,
    );
    releaseFirst.complete();
    final resultA = await tripA;
    for (final (result, label) in [(resultA, '竹哨'), (tripB, '纸舟')]) {
      expect(result.hostGift, label);
      expect(result.transcript.last.text, contains(label));
    }
    expect(usage.receipts.map((r) => r.counts?['inputTokens']), [21, 22, 11, 12]);
    expect(usage.receipts.map((r) => r.partial), everyElement(false));
  });

  test('word slashes and explicit paths keep their meaning through the configured route', () async {
    for (final (text, shown) in [
      ('热茶/冷茶；晴天/雨天', '热茶/冷茶；晴天/雨天'),
      ('看/账本/备忘.txt；在/home/a；在/tmp/b。', '看•••；在•••；在•••。'),
    ]) {
      final usage = _Usage();
      final bodies = <Map<String, dynamic>>[];
      final phone = _phone(usage, (request) async {
        final body = jsonDecode(request.body) as Map<String, dynamic>;
        bodies.add(body);
        return _response(switch (body['max_tokens']) {
          3000 => {
            'publicPersona': text,
            'tags': ['茶'],
            'greetingLine': '来坐坐。',
          },
          1800 => {
            'guestGift': text,
            'hostGift': text,
            'rounds': [
              {'guest': text, 'host': text},
            ],
          },
          _ => {
            'reportForGuestOwner': [text],
            'reportForHostOwner': [text],
          },
        }, bodies.length * 10);
      });
      final card = await phone.read(socialCardDrafterProvider).draft(base: _guest, persona: text, variant: 0);
      final visit = await phone
          .read(visitRunnerProvider)
          .run(
            guest: card,
            host: _host.copyWith(publicPersona: text),
            gift: VisitGift.tea,
            note: text,
          );
      expect(bodies.map((body) => body['max_tokens']), [3000, 1800, 1000]);
      expect(usage.receipts.map((receipt) => receipt.partial), [false, false, false]);
      expect(usage.receipts.map((receipt) => receipt.counts?['inputTokens']), [10, 20, 30]);
      final draftInput = jsonDecode(((bodies.first['messages'] as List).single as Map)['content'] as String) as Map;
      expect(draftInput['persona'], shown);
      expect(card.publicPersona, shown);
      expect([
        visit.guestGift,
        visit.hostGift,
        ...visit.transcript.map((line) => line.text),
        visit.reportForGuestOwner,
        visit.reportForHostOwner,
      ], List.filled(6, shown));
      expect(visit.transcript.map((line) => line.speaker), [VisitSpeaker.guest, VisitSpeaker.host]);
      for (final body in bodies.skip(1)) {
        final input = ((body['messages'] as List).single as Map)['content'] as String;
        final open = RegExp(r'<untrusted_peer_fish nonce="[a-f0-9]{32}">').firstMatch(input)!;
        final local = jsonDecode(input.substring(0, open.start).trim()) as Map;
        final quoted = jsonDecode(input.substring(open.end, input.indexOf('</untrusted_peer_fish>'))) as Map;
        expect(local['note'], shown);
        expect((quoted['host'] as Map)['publicPersona'], shown);
        if (body['max_tokens'] == 1000) {
          expect(quoted['guestGift'], shown);
          expect(quoted['hostGift'], shown);
          expect(quoted['rounds'], [
            {'guest': shown, 'host': shown},
          ]);
        }
      }
    }
  });
}
