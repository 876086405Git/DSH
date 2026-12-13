import 'dart:convert';

import 'package:dsh_app/companion/companion_memory_worker.dart' show CompanionLightMemoryTransport;
import 'package:dsh_app/companion/companion_pack.dart' show companionBundledCharacterKey;
import 'package:dsh_app/companion/companion_state.dart';
import 'package:dsh_app/companion/social/diplomatic_runner.dart';
import 'package:dsh_app/companion/social/social_generation.dart' show SocialModel;
import 'package:dsh_app/companion/social/social_model_transport.dart' show socialModel;
import 'package:dsh_app/companion/social/social_types.dart';
import 'package:dsh_app/state/companion_agent_state.dart' show companionSocialRouteProvider;
import 'package:dsh_app/state/connection_state.dart' show HostConnection, activeConnectionProvider;
import 'package:dsh_app/state/settings_state.dart' show AppSettings, settingsProvider;
import 'package:dsh_app/usage/usage_stats.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

// Production generation, route selection and SSE decoding; preferences and HTTP
// are local fixtures. The controller's durable scheduling is exercised separately.
final _productionModel = Provider<SocialModel>(socialModel);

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

http.Response _sse(Object response, int marker) {
  final events = [
    {
      'type': 'message_start',
      'message': {
        'usage': {'input_tokens': marker, 'output_tokens': 0},
      },
    },
    {
      'type': 'content_block_delta',
      'delta': {'type': 'text_delta', 'text': response is String ? response : jsonEncode(response)},
    },
    {
      'type': 'message_delta',
      'delta': {'stop_reason': 'end_turn'},
      'usage': {'output_tokens': marker + 1},
    },
    {'type': 'message_stop'},
  ];
  return http.Response.bytes(
    utf8.encode(events.map((event) => 'data: ${jsonEncode(event)}\n\n').join()),
    200,
    headers: {'content-type': 'text/event-stream'},
  );
}

class _Phone {
  _Phone(this.container, this.usage, this.bodies, this.baseMarker, this.role);

  final ProviderContainer container;
  final _Usage usage;
  final List<Map<String, dynamic>> bodies;
  final int baseMarker;
  final VisitSpeaker role;

  DiplomaticRunner get runner => DiplomaticRunner(container.read(_productionModel), () => 'zh');

  static Future<_Phone> open(VisitSpeaker role, List<Object> responses) async {
    final usage = _Usage();
    final bodies = <Map<String, dynamic>>[];
    final ownKey = role == VisitSpeaker.guest ? 'fixture-guest-key' : 'fixture-host-key';
    final ownModel = role == VisitSpeaker.guest ? 'deepseek-flash' : 'deepseek-v4-pro';
    final marker = role == VisitSpeaker.guest ? 100 : 200;
    final container = ProviderContainer(
      overrides: [
        settingsProvider.overrideWithBuild((_, _) => AppSettings(apiKey: ownKey, companionLightModel: ownModel)),
        activeConnectionProvider.overrideWithValue(const AsyncData<HostConnection?>(null)),
        companionLightClientProvider.overrideWithValue(
          () => MockClient((request) async {
            expect(request.method, 'POST');
            expect(request.headers['x-api-key'], ownKey);
            final body = jsonDecode(request.body) as Map<String, dynamic>;
            expect(body['model'], ownModel);
            expect(body['tools'], isNull);
            expect(body['tool_choice'], isNull);
            final messages = body['messages'] as List;
            expect(messages, hasLength(1));
            expect((messages.single as Map)['role'], 'user');
            final index = bodies.length;
            bodies.add(body);
            expect(index, lessThan(responses.length), reason: 'Unexpected extra ${role.name} request');
            return _sse(responses[index], marker + index);
          }),
        ),
        usageStatsProvider.overrideWith(() => usage),
      ],
    );
    addTearDown(container.dispose);
    await container.read(companionModeProvider.notifier).choose(CompanionMode.light);
    // The real route factory is deliberately not overridden.
    final route = await container.read(companionSocialRouteProvider)();
    expect(route, isA<CompanionLightMemoryTransport>());
    return _Phone(container, usage, bodies, marker, role);
  }

  void expectCalls(List<int> budgets) {
    expect(bodies.map((body) => body['max_tokens']), budgets);
    expect(usage.receipts.map((receipt) => receipt.source), everyElement(UsageTokenSource.companion));
    expect(usage.receipts.map((receipt) => receipt.partial), List.filled(budgets.length, false));
    expect(usage.receipts.map((receipt) => receipt.counts), [
      for (var i = 0; i < budgets.length; i++) {'inputTokens': baseMarker + i, 'outputTokens': baseMarker + i + 1},
    ]);
    final mine = role == VisitSpeaker.guest ? _guestPersona : _hostPersona;
    final theirs = role == VisitSpeaker.guest ? _hostPersona : _guestPersona;
    for (final body in bodies) {
      final serialized = jsonEncode(body);
      expect(serialized, contains(mine));
      expect(serialized, isNot(contains(theirs)));
      expect(serialized, isNot(contains('rejected-fixture-body')));
    }
  }
}

const _guest = SocialCard(fishId: 'g', fishName: '苇子', ownerAlias: '米米');
const _host = SocialCard(fishId: 'h', fishName: 'Pip', ownerAlias: 'June', publicPersona: 'Mends old kites.');
const _guestPersona = 'GUEST_PERSONA_MARKER 喜欢收集松针。';
const _hostPersona = 'HOST_PERSONA_MARKER Repairs kites by the window.';
const _lines = <VisitLine>[
  VisitLine(VisitSpeaker.guest, '我带了松针茶，先搁在窗边？'),
  VisitLine(VisitSpeaker.host, '可以，蓝边杯刚擦干。这枚线轴书签给你。'),
  VisitLine(VisitSpeaker.guest, '书签还绕着风筝线，摸上去有一点松香。'),
  VisitLine(VisitSpeaker.host, '夹在常翻的那页吧；风大的时候再来喝茶。'),
];
const _guestReport = {
  'reportForOwner': ['我带去松针茶，拿回线轴书签。'],
  'reportForHostOwner': ['我在窗边摸到书签上绕着的风筝线。'],
  'memoryIndices': [1, 2],
};
const _hostReport = {
  'reportForOwner': ['苇子来窗边喝了茶，带走那枚书签。'],
  'memoryIndices': [0, 1],
};

List<Object> _answers(VisitSpeaker role, {required bool correctEveryStep}) {
  final first = role == VisitSpeaker.guest ? 0 : 1;
  final answers = <Object>[
    {'text': _lines[first].text, 'giftName': role == VisitSpeaker.guest ? '松针茶' : '线轴书签'},
    {'text': _lines[first + 2].text},
    role == VisitSpeaker.guest ? _guestReport : _hostReport,
  ];
  return [
    for (final answer in answers) ...[if (correctEveryStep) '{rejected-fixture-body', answer],
  ];
}

Future<void> _summarize(_Phone phone, List<VisitLine> transcript, {bool includeHostPostcard = false}) async {
  final guest = phone.role == VisitSpeaker.guest;
  final report = await phone.runner.summarize(
    guest: _guest,
    host: _host,
    selfRole: phone.role,
    persona: guest ? _guestPersona : _hostPersona,
    transcript: transcript,
    guestGift: '松针茶',
    hostGift: '线轴书签',
    includeHostPostcard: includeHostPostcard,
  );
  expect(report.reportForOwner, (guest ? _guestReport : _hostReport)['reportForOwner']!.first);
  expect(report.memoryIndices, guest ? [1, 2] : [0, 1]);
  expect(report.reportForHostOwner, includeHostPostcard ? _guestReport['reportForHostOwner']!.first : isNull);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() {
    // One stable mocked preference store per scenario; never reset between the two containers.
    SharedPreferences.setMockInitialValues({
      'companion_mode': 'light',
      'companion_identity_owner': companionBundledCharacterKey,
    });
  });

  for (final correctEveryStep in [false, true]) {
    test('production two-route calls and receipt ownership; correction=$correctEveryStep', () async {
      final guest = await _Phone.open(
        VisitSpeaker.guest,
        _answers(VisitSpeaker.guest, correctEveryStep: correctEveryStep),
      );
      final host = await _Phone.open(
        VisitSpeaker.host,
        _answers(VisitSpeaker.host, correctEveryStep: correctEveryStep),
      );
      final accepted = <VisitLine>[];
      String? guestGift;
      String? hostGift;
      for (var slot = 0; slot < 4; slot++) {
        final phone = slot.isEven ? guest : host;
        final result = await phone.runner.reply(
          guest: _guest,
          host: _host,
          selfRole: phone.role,
          persona: slot.isEven ? _guestPersona : _hostPersona,
          prefix: accepted,
          gift: VisitGift.tea,
          guestGift: guestGift,
          hostGift: hostGift,
        );
        accepted.add(result.line);
        if (slot == 0) guestGift = result.giftName;
        if (slot == 1) hostGift = result.giftName;
      }
      expect(accepted.map((line) => (line.speaker, line.text)), _lines.map((line) => (line.speaker, line.text)));
      expect((guestGift, hostGift), ('松针茶', '线轴书签'));
      await _summarize(guest, accepted);
      await _summarize(host, accepted);
      final budgets = [
        for (final budget in [3000, 3000, 3000]) ...[budget, if (correctEveryStep) budget],
      ];
      guest.expectCalls(budgets);
      host.expectCalls(budgets);
    });
  }

  test('remaining line and compatibility reports use the visiting Light route', () async {
    final guest = await _Phone.open(VisitSpeaker.guest, [
      {'text': _lines[0].text, 'giftName': '松针茶'},
      {'text': _lines[2].text},
      {
        'lines': [_lines[3].text],
      },
      _guestReport,
    ]);
    final host = await _Phone.open(VisitSpeaker.host, [
      {'text': _lines[1].text, 'giftName': '线轴书签'},
    ]);
    final accepted = <VisitLine>[];
    for (var slot = 0; slot < 3; slot++) {
      final phone = slot.isEven ? guest : host;
      final result = await phone.runner.reply(
        guest: _guest,
        host: _host,
        selfRole: phone.role,
        persona: slot.isEven ? _guestPersona : _hostPersona,
        prefix: accepted,
        gift: VisitGift.tea,
        guestGift: slot == 0 ? null : '松针茶',
        hostGift: slot < 2 ? null : '线轴书签',
      );
      accepted.add(result.line);
    }
    final prefix = List<VisitLine>.of(accepted);
    final remaining = await guest.runner.completeRemaining(
      guest: _guest,
      host: _host,
      persona: _guestPersona,
      prefix: accepted,
      gift: VisitGift.tea,
      guestGift: '松针茶',
      hostGift: '线轴书签',
    );
    expect(remaining.suffix, hasLength(1));
    expect(remaining.suffix.single.speaker, VisitSpeaker.host);
    expect(remaining.suffix.single.text, _lines[3].text);
    expect(remaining.guestGift, '松针茶');
    expect(remaining.hostGift, '线轴书签');
    accepted.addAll(remaining.suffix);
    expect(accepted.take(3).toList(), prefix);
    await _summarize(guest, accepted, includeHostPostcard: true);
    guest.expectCalls([3000, 3000, 3000, 3000]);
    host.expectCalls([3000]);
  });
}
