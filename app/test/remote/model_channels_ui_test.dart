// The channel center end to end against a fake Host: the official sign-in
// first and switching to and from a channel (gateway hot switch, restart
// prompt), the form (editable presets, several protocol addresses, typed
// models, the connection test, the advanced part, what is saved), the quick
// switch sheet, and every view laid out without overflow on a 375 phone and
// a 1280 window, light and dark.

import 'package:dsh_app/l10n/l10n.dart';
import 'package:dsh_app/state/agent_backend_state.dart';
import 'package:dsh_app/state/agent_live_state.dart';
import 'package:dsh_app/state/model_channels_state.dart';
import 'package:dsh_app/ui/remote/channels/agent_channel_sheet.dart';
import 'package:dsh_app/ui/remote/channels/channel_bits.dart';
import 'package:dsh_app/ui/remote/model_channel_page.dart';
import 'package:dsh_app/ui/remote/model_channels_page.dart';
import 'package:dsh_client/dsh_client.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../shell/golden_harness.dart' show goldenApp, loadGoldenFonts;

const _codex = ModelChannelTarget(backend: 'codex', label: 'Codex', installed: true, account: 'missing');

const _deepseek = ModelChannel(
  id: 'ds',
  name: 'DeepSeek',
  endpoints: {'anthropic': 'https://api.deepseek.com/anthropic', 'openai': 'https://api.deepseek.com'},
  models: ['deepseek-chat'],
  keyTail: '9f3c',
  fits: {'claude', 'codex'},
  transport: 'gateway',
  note: '按量计费',
);

const _relay = ModelChannel(
  id: 'relay',
  name: 'My Relay',
  endpoints: {'openai': 'https://relay.example.com/v1'},
  models: ['gpt-x'],
  keyTail: 'abcd',
  fits: {'codex'},
  transport: 'direct',
);

ModelChannels _state({String? claudeOn, String claudeAccount = 'ok'}) => ModelChannels(
  channels: [
    for (final channel in [_deepseek, _relay])
      ModelChannel(
        id: channel.id,
        name: channel.name,
        endpoints: channel.endpoints,
        models: channel.models,
        keyTail: channel.keyTail,
        fits: channel.fits,
        uses: {if (claudeOn == channel.id) 'claude'},
        transport: channel.transport,
        note: channel.note,
      ),
  ],
  targets: [
    ModelChannelTarget(
      backend: 'claude',
      label: 'Claude Code',
      installed: true,
      account: claudeAccount,
      active: claudeOn,
      liveCount: 1,
    ),
    _codex,
  ],
  gateway: const AgentGatewayStatus(
    running: true,
    port: 47821,
    routes: [AgentGatewayRoute(backend: 'claude', channelId: 'ds', channelName: 'DeepSeek', requests: 3)],
  ),
);

/// What the fake Host was asked, and what it answers.
class _Host {
  ModelChannels state = _state();
  bool hot = true;
  bool restart = false;
  final switches = <(String backend, String? channel)>[];
  final saves = <Map<String, Object?>>[];
  final listed = <String?>[];
}

class _FakeActions extends ModelChannelActions {
  _FakeActions(this.ref, this.host) : super(ref);

  final Ref ref;
  final _Host host;

  @override
  Future<ModelChannelUseResult> switchChannel({required String backend, String? channelId, String? current}) async {
    host.switches.add((backend, channelId));
    host.state = _state(claudeOn: channelId);
    // As the real one: the listing is read again after a change.
    ref.invalidate(modelChannelsProvider);
    return ModelChannelUseResult(state: host.state, hotSwitched: host.hot, restartRequired: host.restart);
  }

  @override
  Future<ModelChannel> save({
    String? id,
    required String name,
    required Map<String, String> endpoints,
    required List<String> models,
    String? key,
    String? piProvider,
    String note = '',
    Map<String, String> modelSlots = const {},
    String authHeader = 'auto',
    Map<String, String> headers = const {},
    Map<String, String> extraEnv = const {},
    String transport = 'gateway',
    List<String> fallbackIds = const [],
  }) async {
    host.saves.add({
      'name': name,
      'endpoints': endpoints,
      'models': models,
      'key': key,
      'piProvider': piProvider,
      'note': note,
      'transport': transport,
      'authHeader': authHeader,
      'modelSlots': modelSlots,
    });
    return ModelChannel(id: id ?? 'new', name: name, endpoints: endpoints, models: models, transport: transport);
  }

  @override
  Future<List<String>> models(
    Map<String, String> endpoints, {
    String? key,
    String? channelId,
    String? authHeader,
    Map<String, String>? headers,
  }) async {
    host.listed.add(channelId ?? key);
    return ['deepseek-chat', 'deepseek-reasoner'];
  }

  @override
  Future<ModelChannelTestResult> test({
    String? channelId,
    String? protocol,
    String? baseUrl,
    String? key,
    String? model,
    String? authHeader,
    Map<String, String>? headers,
  }) async => const ModelChannelTestResult(ok: true, latencyMs: 128, method: 'models', modelCount: 12);
}

List<Override> _overrides(_Host host, {List<AgentLiveSession> live = const []}) => [
  modelChannelsProvider.overrideWith((ref) async => host.state),
  modelChannelActionsProvider.overrideWith((ref) => _FakeActions(ref, host)),
  agentLiveProvider.overrideWith((ref) async => live),
  agentBackendsProvider.overrideWith(
    (ref) async => AgentBackendsSnapshot(
      backends: [
        AgentBackendInfo(
          id: 'claude',
          label: 'Claude Code',
          acp: false,
          installed: true,
          auth: 'ok',
          oauth: 'ok',
          activeChannel: host.state.targets.first.active == null
              ? null
              : const AgentActiveChannelSummary(id: 'ds', name: 'DeepSeek'),
        ),
      ],
      live: live,
    ),
  ),
];

Future<void> _settle(WidgetTester tester) async {
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 400));
  await tester.pump(const Duration(milliseconds: 400));
}

/// Scrolls [finder] to the middle of the page, clear of the form's bottom bar.
Future<void> _reveal(WidgetTester tester, Finder finder) async {
  await tester.ensureVisible(finder);
  await Scrollable.ensureVisible(tester.element(finder), alignment: 0.5);
  await _settle(tester);
}

Future<void> _pump(
  WidgetTester tester,
  Widget home,
  List<Override> overrides, {
  Size size = const Size(375, 1400),
  Brightness brightness = Brightness.light,
}) async {
  await tester.runAsync(loadGoldenFonts);
  tester.view.devicePixelRatio = 2;
  tester.view.physicalSize = size * 2;
  tester.view.padding = const FakeViewPadding(top: 64, bottom: 48);
  tester.view.viewPadding = const FakeViewPadding(top: 64, bottom: 48);
  addTearDown(tester.view.reset);
  await tester.pumpWidget(goldenApp(home: home, brightness: brightness, overrides: overrides));
  await _settle(tester);
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  group('logic', () {
    const pi = ModelChannelTarget(backend: 'acp:pi', label: 'Pi', installed: true, many: true);
    test('pi through the gateway needs a model named; directly its provider name will do', () {
      const endpoints = {'anthropic': 'https://api.anthropic.com'};
      expect(
        channelCouldServe(pi, endpoints: endpoints, transport: 'gateway', models: const [], piProvider: 'anthropic'),
        isFalse,
      );
      expect(
        channelCouldServe(
          pi,
          endpoints: endpoints,
          transport: 'gateway',
          models: const [],
          modelSlots: {'default': 'm'},
        ),
        isTrue,
      );
      expect(
        channelCouldServe(pi, endpoints: endpoints, transport: 'direct', models: const [], piProvider: 'anthropic'),
        isTrue,
      );
      // Claude directly needs an Anthropic address; through the gateway any will do.
      expect(
        channelCouldServe(
          _state().targets.first,
          endpoints: {'openai': 'https://x.example/v1'},
          transport: 'direct',
          models: const ['m'],
        ),
        isFalse,
      );
      expect(
        channelCouldServe(
          _state().targets.first,
          endpoints: {'openai': 'https://x.example/v1'},
          transport: 'gateway',
          models: const ['m'],
        ),
        isTrue,
      );
    });

    test('DSH\'s own adapter has no channels; machine words for the sign-in are not shown', () {
      const dsh = AgentBackendInfo(id: 'acp:dsh', label: 'DSH', acp: true, installed: true, oauth: 'unknown');
      const claude = AgentBackendInfo(id: 'claude', label: 'Claude', acp: false, installed: true, oauth: 'ok');
      expect(agentHasChannels(dsh), isFalse);
      expect(agentHasChannels(claude), isTrue);
      expect(channelOauthSource(appL10n, 'keychain'), appL10n.channelOauthFromKeychain);
      expect(channelOauthSource(appL10n, 'credentials-file'), appL10n.channelOauthFromFile);
      expect(channelOauthSource(appL10n, 'something-new'), isNull);
    });
  });

  group('one agent', () {
    testWidgets('the official sign-in comes first; a gateway channel switches at once', (tester) async {
      final host = _Host();
      await _pump(tester, const ModelChannelsPage(backendId: 'claude'), _overrides(host));
      expect(find.text('Claude Code 的模型渠道'), findsWidgets);
      final official = find.byKey(const ValueKey('channel-official'));
      expect(official, findsOneWidget);
      expect(find.descendant(of: official, matching: find.text('官方登录（OAuth）')), findsOneWidget);
      expect(find.descendant(of: official, matching: find.text('已登录')), findsOneWidget);
      expect(find.descendant(of: official, matching: find.text('使用中')), findsOneWidget);
      // Only what fits Claude: the direct relay speaks OpenAI, so it is not offered.
      expect(find.byKey(const ValueKey('channel-row-ds')), findsOneWidget);
      expect(find.byKey(const ValueKey('channel-row-relay')), findsNothing);
      expect(find.text('网关'), findsWidgets);

      await tester.tap(find.byKey(const ValueKey('channel-row-ds')));
      await _settle(tester);
      expect(host.switches, [('claude', 'ds')]);
      expect(find.text('已切到 DeepSeek，下条消息生效'), findsOneWidget);
      expect(find.descendant(of: official, matching: find.text('使用中')), findsNothing);
    });

    testWidgets('back to the official sign-in with sessions running asks about a restart', (tester) async {
      final host = _Host()
        ..state = _state(claudeOn: 'ds')
        ..hot = false
        ..restart = true;
      await _pump(
        tester,
        const ModelChannelsPage(backendId: 'claude'),
        _overrides(
          host,
          live: const [
            AgentLiveSession(key: 'claude/c1', backendId: 'claude', sessionId: 'c1', cwd: '/work', status: 'idle'),
          ],
        ),
      );
      await tester.tap(find.byKey(const ValueKey('channel-official')));
      await _settle(tester);
      expect(host.switches, [('claude', null)]);
      expect(find.text('正在进行的会话还走旧的路'), findsOneWidget);
      expect(find.text('立即重启当前会话'), findsOneWidget);
      await tester.tap(find.text('仅新对话生效'));
      await _settle(tester);
      expect(find.text('已切到 官方登录，新对话生效'), findsOneWidget);
    });

    testWidgets('not signed in but on a channel: the official row still takes it back', (tester) async {
      final host = _Host()..state = _state(claudeOn: 'ds', claudeAccount: 'missing');
      await _pump(tester, const ModelChannelsPage(backendId: 'claude'), _overrides(host));
      final official = find.byKey(const ValueKey('channel-official'));
      expect(find.descendant(of: official, matching: find.text('登录')), findsOneWidget);
      await tester.tap(find.descendant(of: official, matching: find.text('官方登录（OAuth）')));
      await _settle(tester);
      expect(host.switches, [('claude', null)]);
    });

    testWidgets('a channel\'s ⋯ edits, tests and removes it', (tester) async {
      final host = _Host();
      await _pump(tester, const ModelChannelsPage(backendId: 'claude'), _overrides(host));
      await tester.tap(find.byKey(const ValueKey('channel-more-ds')));
      await _settle(tester);
      expect(find.text('编辑'), findsOneWidget);
      expect(find.text('测速'), findsOneWidget);
      expect(find.text('删除渠道'), findsOneWidget);
      await tester.tap(find.text('测速'));
      await _settle(tester);
      expect(find.text('128 ms · /models 返回 12 个模型'), findsOneWidget);
    });
  });

  testWidgets('all channels: each agent\'s route, then the gateway; an agent opens its choice', (tester) async {
    final host = _Host()..state = _state(claudeOn: 'ds');
    await _pump(tester, const ModelChannelsPage(), _overrides(host));
    expect(find.text('全部渠道'), findsOneWidget);
    expect(find.text('DeepSeek · 网关'), findsOneWidget);
    expect(find.text('2 种协议'), findsOneWidget);
    expect(find.text('本地网关'), findsOneWidget);
    expect(find.textContaining('127.0.0.1:47821'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('channel-target-claude')));
    await _settle(tester);
    expect(find.byKey(const ValueKey('channel-official')), findsOneWidget);
  });

  group('form', () {
    testWidgets('a preset fills everything and locks nothing; several addresses, typed models, a test, saved whole', (
      tester,
    ) async {
      final host = _Host();
      await _pump(tester, ModelChannelPage(all: host.state, forBackend: 'claude'), _overrides(host));
      // DeepSeek's addresses, editable.
      final anthropic = find.byKey(const ValueKey('channel-url-anthropic'));
      expect(tester.widget<TextField>(anthropic).enabled, isTrue);
      expect(tester.widget<TextField>(anthropic).controller!.text, 'https://api.deepseek.com/anthropic');
      await tester.enterText(find.byKey(const ValueKey('channel-name')), '公司 DeepSeek');
      await tester.enterText(anthropic, 'https://relay.example.com/anthropic');

      // A custom relay starting from one address, then a second protocol.
      await tester.tap(find.byKey(const ValueKey('channel-preset-custom')));
      await _settle(tester);
      expect(find.byKey(const ValueKey('channel-url-openai')), findsNothing);
      await tester.enterText(find.byKey(const ValueKey('channel-url-anthropic')), 'https://relay.example.com');
      await tester.tap(find.byKey(const ValueKey('channel-endpoint-add-openai')));
      await _settle(tester);
      await tester.enterText(find.byKey(const ValueKey('channel-url-openai')), 'https://relay.example.com/v1');
      await tester.enterText(find.byKey(const ValueKey('channel-key')), 'sk-test-1234');

      // The relay won't list models: typed by hand instead.
      await tester.enterText(find.byKey(const ValueKey('channel-model-typed')), 'claude-relay-1');
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await _settle(tester);
      expect(find.byKey(const ValueKey('channel-model-claude-relay-1')), findsOneWidget);

      await _reveal(tester, find.byKey(const ValueKey('channel-probe')));
      await tester.tap(find.byKey(const ValueKey('channel-probe')));
      await _settle(tester);
      expect(find.text('128 ms · /models 返回 12 个模型'), findsOneWidget);

      await _reveal(tester, find.byKey(const ValueKey('channel-advanced')));
      await tester.tap(find.byKey(const ValueKey('channel-advanced')));
      await _settle(tester);
      expect(find.text('本地网关（推荐）'), findsOneWidget);
      await tester.enterText(find.byKey(const ValueKey('channel-slot-opus')), 'claude-relay-opus');

      await tester.tap(find.byKey(const ValueKey('channel-save')));
      await _settle(tester);
      expect(host.saves, hasLength(1));
      final saved = host.saves.single;
      expect(saved['name'], '公司 DeepSeek');
      expect(saved['endpoints'], {'anthropic': 'https://relay.example.com', 'openai': 'https://relay.example.com/v1'});
      expect(saved['models'], ['claude-relay-1']);
      expect(saved['key'], 'sk-test-1234');
      expect(saved['transport'], 'gateway');
      expect(saved['modelSlots'], {'opus': 'claude-relay-opus'});
    });

    testWidgets('editing keeps every model tier, fast and ones the form has no field for', (tester) async {
      final host = _Host();
      const tiered = ModelChannel(
        id: 'tiered',
        name: 'Tiered',
        endpoints: {'anthropic': 'https://relay.example.com'},
        models: ['m'],
        keyTail: '1111',
        transport: 'gateway',
        modelSlots: {'opus': 'big', 'fast': 'quick', 'future-tier': 'x'},
      );
      await _pump(tester, ModelChannelPage(all: host.state, existing: tiered), _overrides(host));
      await tester.enterText(find.byKey(const ValueKey('channel-note')), '改个备注');
      await tester.tap(find.byKey(const ValueKey('channel-save')));
      await _settle(tester);
      expect(host.saves.single['modelSlots'], {'future-tier': 'x', 'opus': 'big', 'fast': 'quick'});
      expect(host.saves.single['key'], isNull);
    });

    testWidgets('a preset whose address was edited is no longer that preset', (tester) async {
      final host = _Host();
      await _pump(tester, ModelChannelPage(all: host.state), _overrides(host));
      final chip = find.byKey(const ValueKey('channel-preset-deepseek'));
      expect(tester.widget<ChoiceChip>(find.descendant(of: chip, matching: find.byType(ChoiceChip))).selected, isTrue);
      await tester.enterText(
        find.byKey(const ValueKey('channel-url-anthropic')),
        'https://relay.example.com/anthropic',
      );
      await _settle(tester);
      expect(tester.widget<ChoiceChip>(find.descendant(of: chip, matching: find.byType(ChoiceChip))).selected, isFalse);
      await tester.enterText(find.byKey(const ValueKey('channel-key')), 'sk-test-1234');
      await tester.tap(find.byKey(const ValueKey('channel-save')));
      await _settle(tester);
      expect(host.saves.single['piProvider'], isNull);
    });

    testWidgets('a channel whose key the Host lost asks for it again', (tester) async {
      final host = _Host();
      const lost = ModelChannel(
        id: 'lost',
        name: 'Lost',
        endpoints: {'anthropic': 'https://relay.example.com'},
        models: ['m'],
        keyTail: '',
        hasKey: false,
      );
      await _pump(tester, ModelChannelPage(all: host.state, existing: lost), _overrides(host));
      expect(find.text('缺少 API Key'), findsOneWidget);
      expect(find.text('主机上找不到这条渠道的 Key，请重新填写'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('channel-save')));
      await _settle(tester);
      expect(host.saves, isEmpty);
    });

    testWidgets('an existing channel fetches its models with its saved key', (tester) async {
      final host = _Host();
      await _pump(tester, ModelChannelPage(all: host.state, existing: _deepseek), _overrides(host));
      await _reveal(tester, find.byKey(const ValueKey('channel-models-fetch')));
      await tester.tap(find.byKey(const ValueKey('channel-models-fetch')));
      await _settle(tester);
      expect(host.listed, ['ds']);
    });

    testWidgets('an address that is not one keeps the form from saving', (tester) async {
      final host = _Host();
      await _pump(tester, ModelChannelPage(all: host.state), _overrides(host));
      await tester.tap(find.byKey(const ValueKey('channel-preset-custom')));
      await _settle(tester);
      await tester.enterText(find.byKey(const ValueKey('channel-url-anthropic')), 'not a url');
      await tester.tap(find.byKey(const ValueKey('channel-save')));
      await _settle(tester);
      expect(host.saves, isEmpty);
      expect(find.text('至少要一个模型：拉取或手动添加'), findsOneWidget);
    });
  });

  testWidgets('the quick sheet switches and closes', (tester) async {
    final host = _Host();
    await _pump(
      tester,
      Consumer(
        builder: (context, ref, _) => Scaffold(
          body: Center(
            child: TextButton(
              onPressed: () => showAgentChannelSheet(context, ref, 'claude'),
              child: const Text('open'),
            ),
          ),
        ),
      ),
      _overrides(host),
    );
    await tester.tap(find.text('open'));
    await _settle(tester);
    expect(find.text('Claude Code 走哪条路'), findsOneWidget);
    expect(find.byKey(const ValueKey('channel-official')), findsOneWidget);
    expect(find.byKey(const ValueKey('channel-more-ds')), findsNothing);
    expect(find.text('管理与新增渠道'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('channel-row-ds')));
    await _settle(tester);
    expect(host.switches, [('claude', 'ds')]);
    expect(find.text('Claude Code 走哪条路'), findsNothing);
  });

  group('no overflow', () {
    for (final (name, size) in [('phone 375', const Size(375, 812)), ('desktop 1280', const Size(1280, 800))]) {
      for (final brightness in Brightness.values) {
        testWidgets('$name ${brightness.name}', (tester) async {
          final host = _Host()..state = _state(claudeOn: 'ds');
          for (final home in <Widget>[
            const ModelChannelsPage(),
            const ModelChannelsPage(backendId: 'claude'),
            ModelChannelPage(all: host.state, existing: _deepseek),
            ModelChannelPage(all: host.state),
          ]) {
            await _pump(tester, home, _overrides(host), size: size, brightness: brightness);
            expect(tester.takeException(), isNull);
          }
        });
      }
    }
  });
}
