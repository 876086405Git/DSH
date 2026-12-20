// The desktop window over faked providers: the home screen's (test/shell/adaptive), the
// hive's sample hour, this computer with a phone and a computer paired, and the agents a
// computer usually has.

import 'dart:io';
import 'dart:ui' show loadFontFromList;

import 'package:dsh_app/desktop/dsh_presence.dart';
import 'package:dsh_app/desktop/platform.dart';
import 'package:dsh_app/desktop/this_computer.dart';
import 'package:dsh_app/desktop/ui/desktop_layout_state.dart';
import 'package:dsh_app/desktop/ui/pair_card.dart';
import 'package:dsh_app/l10n/l10n.dart';
import 'package:dsh_app/state/adaptive_layout_state.dart';
import 'package:dsh_app/state/agent_backend_state.dart';
import 'package:dsh_app/state/agent_known_state.dart';
import 'package:dsh_app/state/agent_live_state.dart';
import 'package:dsh_app/state/hive_state.dart';
import 'package:dsh_app/state/model_channels_state.dart';
import 'package:dsh_app/ui/chat/chat_screen.dart';
import 'package:dsh_app/ui/common/side_insets.dart';
import 'package:dsh_app/ui/hive/hive_page.dart';
import 'package:dsh_app/ui/shell/home_shell.dart';
import 'package:dsh_app/ui/theme/typography.dart';
import 'package:dsh_client/dsh_client.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';

import '../chat/support/harness.dart';
import '../hive/hive_sample.dart';
import '../shell/adaptive/support.dart';

final desktopNow = DateTime.fromMillisecondsSinceEpoch(hiveNow);

/// The desktop's own sans (AppType.desktopFamily) from the test fonts, so a desktop test
/// draws letters and not the test engine's boxes.
Future<void> loadDesktopFonts() async {
  final family = AppType.desktopFamily(Platform.operatingSystem);
  if (family == null) return;
  final folder = Platform.environment['DSH_TEST_FONT_DIR'] ?? '/usr/share/fonts/noto-cjk';
  for (final weight in ['Light', 'Regular', 'Bold']) {
    await loadFontFromList(File('$folder/NotoSansCJK-$weight.ttc').readAsBytesSync(), fontFamily: family);
  }
}

/// A window [size] at DPR 1, no system insets, as a computer has; the desktop layout on.
void useDesktop(WidgetTester tester, Size size) {
  debugDesktop = true;
  pairClock = () => desktopNow;
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = size;
  tester.view.padding = FakeViewPadding.zero;
  tester.view.viewPadding = FakeViewPadding.zero;
  addTearDown(() {
    tester.view.reset();
    debugDesktop = false;
    pairClock = DateTime.now;
  });
}

GatewayPairing samplePairing([Duration left = const Duration(minutes: 4, seconds: 32)]) => GatewayPairing(
  link:
      'dshgo://pair?v=1&k=q3Jm0x7VQpN1fW8sKc2LrYb6TgHd9ZeA4uiOE5nSvMI&s=Hk2t9wQ'
      '&n=%E4%B9%A6%E6%88%BF%E7%94%B5%E8%84%91&a=192.168.1.8:47120',
  expires: desktopNow.add(left),
);

List<GatewayDevice> sampleDevices() => [
  GatewayDevice(
    id: 'p1',
    name: '小米 14',
    platform: 'android',
    online: true,
    path: GatewayPath.lan,
    lastSeen: desktopNow,
  ),
  GatewayDevice(
    id: 'c1',
    name: '公司电脑',
    platform: 'windows',
    computer: true,
    online: true,
    path: GatewayPath.relay,
    lastSeen: desktopNow,
  ),
  GatewayDevice(id: 'p2', name: 'iPad', platform: 'ios', lastSeen: desktopNow.subtract(const Duration(hours: 3))),
];

GatewayState sampleGateway({
  GatewayPairing? pairing,
  List<GatewayDevice>? devices,
  String? firewall,
  GatewayRelayState? relay = const GatewayRelayState(),
}) => GatewayState(
  id: 'k3f9a',
  name: '书房电脑',
  listening: true,
  port: 47120,
  addresses: const ['192.168.1.8:47120'],
  firewall: firewall,
  pairing: pairing,
  relay: relay,
  devices: devices ?? sampleDevices(),
);

class FakeComputer extends ThisComputerController {
  FakeComputer(
    this.initial, {
    this.firewallResult = const WindowsFirewallResult.allowed(),
    this.onJoin,
    this.onConfigureRelay,
  });

  final ThisComputer initial;
  final WindowsFirewallResult firewallResult;
  final Future<void> Function(String link, {String? relayToken})? onJoin;
  final Future<void> Function({
    bool? enabled,
    String? url,
    bool clearUrl,
    String? token,
    bool clearToken,
  })? onConfigureRelay;
  final calls = <String>[];

  @override
  ThisComputer build() => initial;

  GatewayState get _gateway => state.gateway ?? sampleGateway(devices: const []);

  void _set({
    GatewayPairing? pairing,
    bool clearPairing = false,
    List<GatewayDevice>? devices,
    String? name,
    String? firewall,
    GatewayRelayState? relay,
    bool clearRelay = false,
  }) {
    final g = _gateway;
    state = ThisComputer(
      phase: ThisComputerPhase.ready,
      remoteAccount: state.remoteAccount,
      gateway: GatewayState(
        id: g.id,
        name: name ?? g.name,
        listening: true,
        port: g.port,
        addresses: g.addresses,
        firewall: firewall ?? g.firewall,
        pairing: clearPairing ? null : pairing ?? g.pairing,
        relay: clearRelay ? null : relay ?? g.relay,
        devices: devices ?? g.devices,
      ),
    );
  }

  static GatewayPairing _withRelayInLink(GatewayPairing pairing, GatewayRelayState? relay) {
    final uri = Uri.tryParse(pairing.link);
    if (uri == null) return pairing;
    final params = Map<String, String>.from(uri.queryParameters);
    if (relay != null && relay.enabled && relay.url != null && relay.url!.isNotEmpty) {
      params['r'] = relay.url!;
    } else {
      params.remove('r');
    }
    return GatewayPairing(link: uri.replace(queryParameters: params).toString(), expires: pairing.expires);
  }

  /// A phone took the code.
  void arrive(GatewayDevice device) => _set(clearPairing: true, devices: [device, ..._gateway.devices]);

  @override
  Future<void> retry() async => calls.add('retry');

  @override
  Future<void> pair() async {
    calls.add('pair');
    _set(pairing: _withRelayInLink(samplePairing(const Duration(minutes: 5)), _gateway.relay));
  }

  @override
  Future<void> cancelPairing() async => _set(clearPairing: true);

  @override
  Future<void> join(String link, {String? relayToken}) async {
    calls.add(relayToken == null ? 'join $link' : 'join $link [token]');
    if (onJoin != null) await onJoin!(link, relayToken: relayToken);
  }

  @override
  Future<void> configureRelay({
    bool? enabled,
    String? url,
    bool clearUrl = false,
    String? token,
    bool clearToken = false,
  }) async {
    calls.add('relay enabled=$enabled url=$url clearUrl=$clearUrl hasToken=${token != null} clearToken=$clearToken');
    if (onConfigureRelay != null) {
      await onConfigureRelay!(enabled: enabled, url: url, clearUrl: clearUrl, token: token, clearToken: clearToken);
    }
    final current = _gateway.relay ?? const GatewayRelayState();
    final nextUrl = clearUrl ? null : (url ?? current.url);
    final nextEnabled = enabled ?? (nextUrl != null ? current.enabled : false);
    final nextHasToken = clearToken ? false : (token != null && token.isNotEmpty ? true : current.hasToken);
    final nextRelay = GatewayRelayState(
      enabled: nextEnabled && nextUrl != null,
      url: nextUrl,
      hasToken: nextHasToken,
      status: nextEnabled && nextUrl != null ? GatewayRelayStatus.connected : GatewayRelayStatus.off,
    );
    final nextPairing = _gateway.pairing == null ? null : _withRelayInLink(_gateway.pairing!, nextRelay);
    _set(relay: nextRelay, pairing: nextPairing);
  }

  @override
  Future<void> rename(String name) async => _set(name: name);

  @override
  Future<void> remove(String deviceId) async {
    calls.add('remove $deviceId');
    _set(
      devices: [
        for (final d in _gateway.devices)
          if (d.id != deviceId) d,
      ],
    );
  }

  @override
  Future<WindowsFirewallResult> allowFirewall() async {
    calls.add('allowFirewall');
    if (firewallResult.isAllowed) _set(firewall: 'allowed');
    return firewallResult;
  }

  @override
  Future<void> refreshFirewall() async => calls.add('refreshFirewall');
}

const sampleAgents = [
  AgentBackendInfo(id: 'claude', label: 'Claude Code', acp: false, installed: true, auth: 'ok', version: '2.1.346'),
  AgentBackendInfo(id: 'codex', label: 'Codex', acp: false, installed: true, auth: 'missing', version: '0.177.4'),
  AgentBackendInfo(id: 'acp:agy', label: 'Antigravity', acp: true, installed: false, installVersion: '1.4.0'),
];

class _Known extends KnownAgents {
  _Known(this.items);

  final List<KnownAgent> items;

  @override
  List<KnownAgent> build() => items;
}

const sampleKnownAgents = [
  KnownAgent(id: 'claude', label: 'Claude Code'),
  KnownAgent(id: 'codex', label: 'Codex'),
  KnownAgent(id: 'acp:agy', label: 'Antigravity'),
];

class FixedDesktopLayout extends DesktopLayoutController {
  FixedDesktopLayout(this.initial);

  final DesktopLayout initial;

  @override
  DesktopLayout build() => initial;

  @override
  Future<void> keep() async {}

  @override
  Future<void> setFolded(bool folded) async => state = state.copyWith(folded: folded);
}

class FixedFirstRun extends DesktopFirstRunController {
  FixedFirstRun(this.done);

  final bool done;

  @override
  bool? build() => done;

  @override
  Future<void> finish() async => state = true;
}

class FakeDsh extends DshPresenceController {
  FakeDsh(this.presence);

  final DshPresence? presence;
  final calls = <String>[];

  @override
  Future<DshPresence?> build() async => presence;

  @override
  Future<void> start() async {
    calls.add('start');
    state = AsyncData(DshPresence(installed: true, version: state.value?.version, running: true));
  }

  @override
  Future<void> install() async {
    calls.add('install');
    state = const AsyncData(DshPresence(installed: true, version: '0.3.0'));
  }
}

const sampleDsh = DshPresence(installed: true, version: '0.3.0-rc.1');

List<Override> desktopOverrides({
  String? session = 's1',
  ThisComputer? computer,
  FakeComputer? fake,
  DesktopLayout layout = const DesktopLayout(loaded: true),
  bool persistLayout = false,
  bool firstRunDone = true,
  bool panelOpen = true,
  List<AgentBackendInfo> agents = sampleAgents,
  List<KnownAgent> knownAgents = sampleKnownAgents,
  List<AgentLiveSession> liveAgents = const [],
  List<HiveSource> Function()? hive,
  DshPresence? dsh = sampleDsh,
}) => [
  ...homeOverrides(
    session: session,
    prefs: LayoutPrefs(loaded: true, panelOpen: panelOpen),
  ),
  thisComputerProvider.overrideWith(
    () =>
        fake ??
        FakeComputer(
          computer ??
              ThisComputer(
                phase: ThisComputerPhase.ready,
                gateway: sampleGateway(pairing: samplePairing()),
              ),
        ),
  ),
  desktopLayoutProvider.overrideWith(
    persistLayout ? DesktopLayoutController.new : () => FixedDesktopLayout(layout),
  ),
  desktopFirstRunDoneProvider.overrideWith(() => FixedFirstRun(firstRunDone)),
  // On a computer the App's own device is the computer (hive_state.dart names it so).
  hiveSourcesProvider.overrideWith(
    (ref) => [
      for (final source in (hive ?? hiveSample)())
        source.phone
            ? HiveSource(
                host: source.host,
                name: '这台电脑',
                phone: true,
                view: source.view,
                client: source.client,
                watch: source.watch,
              )
            // The sample's other computer is the one paired in 设备.
            : HiveSource(
                host: source.host,
                name: source.name == '书房电脑' ? '公司电脑' : source.name,
                phone: false,
                view: source.view,
                client: source.client,
                watch: source.watch,
              ),
    ],
  ),
  knownAgentsProvider.overrideWith(() => _Known(knownAgents)),
  hiveClockProvider.overrideWithValue(() => hiveNow),
  agentNewChatCwdProvider.overrideWithValue('/work/dsh-app'),
  agentBackendsProvider.overrideWith((ref) async => AgentBackendsSnapshot(backends: agents, live: liveAgents)),
  agentLiveProvider.overrideWith((ref) async => liveAgents),
  agentHostSettingsProvider.overrideWith((ref) async => null),
  modelChannelsProvider.overrideWith((ref) async => null),
  dshPresenceProvider.overrideWith(() => FakeDsh(dsh)),
];

/// The home screen as the desktop app shows it.
Widget desktopApp({
  Brightness brightness = Brightness.light,
  Locale locale = AppLocale.zhCN,
  required List<Override> overrides,
}) {
  AppLocale.use(locale);
  addTearDown(() => AppLocale.use(AppLocale.zhCN));
  return ProviderScope(
    overrides: overrides,
    child: MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: testTheme(Brightness.light),
      darkTheme: testTheme(Brightness.dark),
      themeMode: brightness == Brightness.dark ? ThemeMode.dark : ThemeMode.light,
      locale: locale,
      supportedLocales: AppLocale.supported,
      localizationsDelegates: const [L10n.delegate, ...GlobalMaterialLocalizations.delegates],
      builder: (context, child) => MirroredSideInsets(child: child!),
      home: HomeShell(chatBuilder: (openDrawer) => ChatScreen(onOpenDrawer: openDrawer, backdrop: false)),
    ),
  );
}
