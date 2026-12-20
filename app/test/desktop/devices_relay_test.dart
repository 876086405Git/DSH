// Desktop DevicesPage Remote Relay UI states, form validation/submit, QR link update,
// paired LAN + Relay badges, and joining another computer with a relay-auth token retry.

import 'package:dsh_app/desktop/this_computer.dart';
import 'package:dsh_app/desktop/ui/devices_page.dart';
import 'package:dsh_app/ui/common/status_dot.dart';
import 'package:dsh_app/ui/theme/theme.dart';
import 'package:dsh_client/dsh_client.dart';
import 'package:dsh_remote/dsh_remote.dart' show GatewayPairLink, X25519KeyPair;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../chat/support/harness.dart';
import '../shell/adaptive/support.dart';
import 'support.dart';

Future<void> _settle(WidgetTester tester, [int frames = 30]) async {
  for (var i = 0; i < frames; i++) {
    await tester.pump(const Duration(milliseconds: 16));
  }
}

Widget _harness(FakeComputer fake) => ProviderScope(
  overrides: desktopOverrides(fake: fake),
  child: testApp(const DevicesPage()),
);

void main() {
  setUpAll(loadDesktopFonts);

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    freezeClocks();
  });

  tearDown(thawClocks);

  testWidgets('shows off, connected (with URL + token badge + LAN/Relay devices), connecting and error states', (
    tester,
  ) async {
    useDesktop(tester, const Size(1100, 760));
    mockClipboard(tester);

    // Off state
    final offFake = FakeComputer(
      ThisComputer(
        phase: ThisComputerPhase.ready,
        gateway: sampleGateway(pairing: samplePairing(), relay: const GatewayRelayState()),
      ),
    );
    await tester.pumpWidget(_harness(offFake));
    await _settle(tester);

    final relayCard = find.byKey(const ValueKey('devices-relay-card'));
    expect(relayCard, findsOneWidget);
    expect(tester.widget<GlassSurface>(relayCard).tier, GlassTier.card);
    expect(find.byType(BackdropFilter), findsNothing);
    expect(find.text('自建中继'), findsOneWidget);
    expect(find.byKey(const ValueKey('devices-relay-nologin-badge')), findsOneWidget);
    expect(find.text('已关闭'), findsOneWidget);
    final offDot = tester.widget<StatusDot>(find.descendant(of: relayCard, matching: find.byType(StatusDot)));
    expect(offDot.tone, StatusTone.idle);
    expect(find.byKey(const ValueKey('devices-relay-url-input')), findsNothing);

    // Connected state with URL + hasToken + paired devices showing LAN and Relay badges
    final connectedFake = FakeComputer(
      ThisComputer(
        phase: ThisComputerPhase.ready,
        gateway: sampleGateway(
          pairing: samplePairing(),
          relay: const GatewayRelayState(
            enabled: true,
            url: 'https://relay.example.com/gw',
            hasToken: true,
            status: GatewayRelayStatus.connected,
          ),
        ),
      ),
    );
    await tester.pumpWidget(KeyedSubtree(key: const ValueKey('connected'), child: _harness(connectedFake)));
    await _settle(tester);

    expect(find.text('已连接'), findsOneWidget);
    expect(find.text('https://relay.example.com/gw'), findsOneWidget);
    expect(find.byKey(const ValueKey('devices-relay-token-badge')), findsOneWidget);
    expect(find.text('已配置令牌'), findsOneWidget);
    final okDot = tester.widget<StatusDot>(
      find.descendant(of: find.byKey(const ValueKey('devices-relay-card')), matching: find.byType(StatusDot)),
    );
    expect(okDot.tone, StatusTone.ok);
    // Paired device badges: LAN and Relay both visible.
    expect(find.text('局域网'), findsOneWidget);
    expect(find.text('中转'), findsOneWidget);

    // Error state shows error detail clearly
    final errorFake = FakeComputer(
      ThisComputer(
        phase: ThisComputerPhase.ready,
        gateway: sampleGateway(
          pairing: samplePairing(),
          relay: const GatewayRelayState(
            enabled: true,
            url: 'https://relay.example.com/gw',
            hasToken: true,
            status: GatewayRelayStatus.error,
            error: 'unauthorized: invalid relay token',
          ),
        ),
      ),
    );
    await tester.pumpWidget(KeyedSubtree(key: const ValueKey('error'), child: _harness(errorFake)));
    await _settle(tester);

    expect(find.text('连接出错'), findsOneWidget);
    expect(find.byKey(const ValueKey('devices-relay-error')), findsOneWidget);
    expect(find.text('unauthorized: invalid relay token'), findsOneWidget);
    final errDot = tester.widget<StatusDot>(
      find.descendant(of: find.byKey(const ValueKey('devices-relay-card')), matching: find.byType(StatusDot)),
    );
    expect(errDot.tone, StatusTone.error);
    expect(tester.takeException(), isNull);
  });

  testWidgets('validates URL, submits relay settings, updates PairCard link with &r=, and clears token cleanly', (
    tester,
  ) async {
    useDesktop(tester, const Size(1100, 760));
    mockClipboard(tester);

    String? savedUrl;
    String? savedToken;
    bool? savedEnabled;
    bool? savedClearToken;

    final fake = FakeComputer(
      ThisComputer(
        phase: ThisComputerPhase.ready,
        gateway: sampleGateway(pairing: samplePairing(), relay: const GatewayRelayState()),
      ),
      onConfigureRelay: ({enabled, url, clearUrl = false, token, clearToken = false}) async {
        savedEnabled = enabled;
        savedUrl = url;
        savedToken = token;
        savedClearToken = clearToken;
      },
    );
    await tester.pumpWidget(_harness(fake));
    await _settle(tester);

    // Turning switch ON with no URL opens the editor instead of calling the host with empty URL.
    await tester.tap(find.byKey(const ValueKey('devices-relay-switch')));
    await _settle(tester);
    expect(fake.calls, isEmpty);
    expect(find.byKey(const ValueKey('devices-relay-url-input')), findsOneWidget);

    // Invalid public http:// URL is rejected inline without calling the host.
    await tester.enterText(find.byKey(const ValueKey('devices-relay-url-input')), 'http://public.example.com');
    await tester.ensureVisible(find.byKey(const ValueKey('devices-relay-save')));
    await tester.tap(find.byKey(const ValueKey('devices-relay-save')));
    await _settle(tester);
    expect(fake.calls, isEmpty);
    expect(find.textContaining('https://'), findsWidgets);

    // Valid URL + obscured token saves, normalizes trailing slash, and updates PairCard link with &r=.
    final tokenField = tester.widget<TextField>(find.byKey(const ValueKey('devices-relay-token-input')));
    expect(tokenField.obscureText, isTrue);

    await tester.enterText(find.byKey(const ValueKey('devices-relay-url-input')), 'https://relay.example.com/sub/');
    await tester.enterText(find.byKey(const ValueKey('devices-relay-token-input')), 'secret-tok');
    await tester.ensureVisible(find.byKey(const ValueKey('devices-relay-save')));
    await tester.tap(find.byKey(const ValueKey('devices-relay-save')));
    await _settle(tester);

    expect(savedEnabled, isTrue);
    expect(savedUrl, 'https://relay.example.com/sub');
    expect(savedToken, 'secret-tok');
    expect(savedClearToken, isFalse);
    expect(find.byKey(const ValueKey('devices-relay-url-input')), findsNothing);
    expect(find.text('https://relay.example.com/sub'), findsOneWidget);
    expect(find.byKey(const ValueKey('devices-relay-token-badge')), findsOneWidget);
    // Stored token is never displayed anywhere in the UI.
    expect(find.textContaining('secret-tok'), findsNothing);
    // Pairing link updated to carry &r=.
    final updatedPairing = ProviderScope.containerOf(
      tester.element(find.byType(DevicesPage)),
    ).read(thisComputerProvider).gateway!.pairing!;
    expect(Uri.parse(updatedPairing.link).queryParameters['r'], 'https://relay.example.com/sub');

    // Re-open editor and clear token.
    await tester.ensureVisible(find.byKey(const ValueKey('devices-relay-configure')));
    await tester.tap(find.byKey(const ValueKey('devices-relay-configure')));
    await _settle(tester);
    await tester.ensureVisible(find.byKey(const ValueKey('devices-relay-token-clear')));
    await tester.tap(find.byKey(const ValueKey('devices-relay-token-clear')));
    await _settle(tester);
    await tester.ensureVisible(find.byKey(const ValueKey('devices-relay-save')));
    await tester.tap(find.byKey(const ValueKey('devices-relay-save')));
    await _settle(tester);

    expect(savedClearToken, isTrue);
    expect(find.byKey(const ValueKey('devices-relay-token-badge')), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('changing or clearing relay URL clears previous server token unless a new token is entered', (
    tester,
  ) async {
    useDesktop(tester, const Size(1100, 760));
    mockClipboard(tester);

    final calls = <({bool? enabled, String? url, bool clearUrl, String? token, bool clearToken})>[];
    final fake = FakeComputer(
      ThisComputer(
        phase: ThisComputerPhase.ready,
        gateway: sampleGateway(
          pairing: samplePairing(),
          relay: const GatewayRelayState(
            enabled: true,
            url: 'https://relay-a.example.com',
            hasToken: true,
            status: GatewayRelayStatus.connected,
          ),
        ),
      ),
      onConfigureRelay: ({enabled, url, clearUrl = false, token, clearToken = false}) async {
        calls.add((enabled: enabled, url: url, clearUrl: clearUrl, token: token, clearToken: clearToken));
      },
    );
    await tester.pumpWidget(_harness(fake));
    await _settle(tester);
    expect(find.byKey(const ValueKey('devices-relay-token-badge')), findsOneWidget);

    // 1. Change URL A -> B without entering a new token -> must clear old token automatically.
    await tester.ensureVisible(find.byKey(const ValueKey('devices-relay-configure')));
    await tester.tap(find.byKey(const ValueKey('devices-relay-configure')));
    await _settle(tester);
    await tester.enterText(find.byKey(const ValueKey('devices-relay-url-input')), 'https://relay-b.example.com');
    await tester.ensureVisible(find.byKey(const ValueKey('devices-relay-save')));
    await tester.tap(find.byKey(const ValueKey('devices-relay-save')));
    await _settle(tester);

    expect(calls, hasLength(1));
    expect(calls.last.url, 'https://relay-b.example.com');
    expect(calls.last.clearUrl, isFalse);
    expect(calls.last.token, isNull);
    expect(calls.last.clearToken, isTrue);
    expect(find.byKey(const ValueKey('devices-relay-token-badge')), findsNothing);

    // 2. Change URL B -> C WITH a new token -> sends new token and clearToken: false.
    await tester.ensureVisible(find.byKey(const ValueKey('devices-relay-configure')));
    await tester.tap(find.byKey(const ValueKey('devices-relay-configure')));
    await _settle(tester);
    await tester.enterText(find.byKey(const ValueKey('devices-relay-url-input')), 'https://relay-c.example.com');
    await tester.enterText(find.byKey(const ValueKey('devices-relay-token-input')), 'relay-c-secret');
    await tester.ensureVisible(find.byKey(const ValueKey('devices-relay-save')));
    await tester.tap(find.byKey(const ValueKey('devices-relay-save')));
    await _settle(tester);

    expect(calls, hasLength(2));
    expect(calls.last.url, 'https://relay-c.example.com');
    expect(calls.last.token, 'relay-c-secret');
    expect(calls.last.clearToken, isFalse);
    expect(find.byKey(const ValueKey('devices-relay-token-badge')), findsOneWidget);

    // 3. Clear URL -> must pass clearUrl: true, clearToken: true, enabled: false, and drop hasToken.
    await tester.ensureVisible(find.byKey(const ValueKey('devices-relay-configure')));
    await tester.tap(find.byKey(const ValueKey('devices-relay-configure')));
    await _settle(tester);
    await tester.enterText(find.byKey(const ValueKey('devices-relay-url-input')), '');
    await tester.ensureVisible(find.byKey(const ValueKey('devices-relay-save')));
    await tester.tap(find.byKey(const ValueKey('devices-relay-save')));
    await _settle(tester);

    expect(calls, hasLength(3));
    expect(calls.last.url, isNull);
    expect(calls.last.clearUrl, isTrue);
    expect(calls.last.token, isNull);
    expect(calls.last.clearToken, isTrue);
    expect(calls.last.enabled, isFalse);
    expect(find.byKey(const ValueKey('devices-relay-token-badge')), findsNothing);
    expect(
      ProviderScope.containerOf(tester.element(find.byType(DevicesPage))).read(thisComputerProvider).gateway!.relay!.hasToken,
      isFalse,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('Join another computer accepts &r= links and prompts for relay token on 502 unauthorized', (
    tester,
  ) async {
    useDesktop(tester, const Size(1100, 760));
    mockClipboard(tester);

    final seenJoins = <({String link, String? token})>[];
    final fake = FakeComputer(
      ThisComputer(
        phase: ThisComputerPhase.ready,
        gateway: sampleGateway(pairing: samplePairing()),
      ),
      onJoin: (link, {relayToken}) async {
        seenJoins.add((link: link, token: relayToken));
        if (relayToken != 'join-secret') {
          throw const DshHttpException(502, 'invalid relay token');
        }
      },
    );
    await tester.pumpWidget(_harness(fake));
    await _settle(tester);

    final peerLink = GatewayPairLink(
      key: X25519KeyPair.generate().publicKeyBase64Url,
      secret: 'c2VjcmV0',
      name: 'WorkPC',
      relay: 'https://relay.example.com/gw',
    ).toUri().toString();

    await tester.tap(find.text('加入另一台电脑'));
    await _settle(tester);
    await tester.enterText(find.byType(TextField), peerLink);
    await tester.tap(find.widgetWithText(FilledButton, '加入'));
    await _settle(tester);

    // First call failed with 502 unauthorized -> prompted cleanly for obscured relay token.
    expect(seenJoins, hasLength(1));
    expect(seenJoins.single.token, isNull);
    expect(find.text('需要中继访问令牌'), findsOneWidget);
    final tokenField = tester.widget<TextField>(find.byType(TextField));
    expect(tokenField.obscureText, isTrue);

    await tester.enterText(find.byType(TextField), 'join-secret');
    await tester.tap(find.widgetWithText(FilledButton, '加入'));
    await _settle(tester);

    expect(seenJoins, hasLength(2));
    expect(seenJoins.last.link, peerLink);
    expect(seenJoins.last.token, 'join-secret');
    expect(find.text('需要中继访问令牌'), findsNothing);
    expect(tester.takeException(), isNull);
  });
}
