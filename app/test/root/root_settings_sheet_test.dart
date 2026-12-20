// Root 权限 sheet: what unlocked Root, the confirmation policy (loosening is a
// high-risk notice), the bridge switch, and ending every Root process.

import 'package:dsh_app/l10n/l10n.dart';
import 'package:dsh_app/state/android_features.dart';
import 'package:dsh_app/state/plugins_state.dart' show localSafeModeProvider;
import 'package:dsh_app/state/root_state.dart';
import 'package:dsh_app/ui/common/app_sheet.dart';
import 'package:dsh_app/ui/common/risk_notice.dart';
import 'package:dsh_app/ui/root/root_settings_sheet.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../shell/golden_harness.dart';
import 'support.dart';

class _Gate extends LocalRootController {
  _Gate(this.initial);

  final RootGateStatus? initial;

  @override
  RootGateStatus? build() => initial;
}

Future<FakeRootChannel> _pump(WidgetTester tester, {Map<String, Object?>? gate}) async {
  tester.view.devicePixelRatio = 2;
  tester.view.physicalSize = const Size(390 * 2, 1400 * 2);
  addTearDown(tester.view.reset);
  final channel = FakeRootChannel(gate: gate ?? gateMap(activePtyCount: 2));
  await tester.pumpWidget(
    goldenApp(
      brightness: Brightness.light,
      overrides: [
        operatingSystemProvider.overrideWithValue('android'),
        localSafeModeProvider.overrideWithValue(false),
        rootChannelProvider.overrideWithValue(channel),
        localRootStateProvider.overrideWith(() => _Gate(RootGateStatus.fromMap(gate ?? gateMap(activePtyCount: 2)))),
      ],
      home: const Scaffold(body: RootSettingsSheet()),
    ),
  );
  await tester.pumpAndSettle();
  return channel;
}

Future<void> _tap(WidgetTester tester, String key) async {
  await tester.ensureVisible(find.byKey(ValueKey(key)));
  await tester.pumpAndSettle();
  await tester.tap(find.byKey(ValueKey(key)));
  await tester.pumpAndSettle();
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  testWidgets('shows the unlocking plugin, the grant and the running terminals', (tester) async {
    await _pump(tester);
    expect(find.text(appL10n.rootSettingsTitle), findsOneWidget);
    expect(find.text('@acme/dsh-root'), findsOneWidget);
    expect(find.text(appL10n.rootSettingsAuthorizedNo), findsOneWidget);
    expect(find.text('2'), findsOneWidget);
    expect(find.text(appL10n.rootPolicyAskEveryTime), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('loosening the policy needs the high-risk notice; declining changes nothing', (tester) async {
    final channel = await _pump(tester);
    await _tap(tester, 'root-policy-askForWrites');
    expect(find.byType(RiskNoticeSheet), findsOneWidget);
    expect(find.text(appL10n.rootPolicyRiskTitle), findsOneWidget);
    // High risk: nothing to silence it.
    expect(find.byKey(const ValueKey('risk-silence')), findsNothing);
    // × declines.
    await tester.tap(find.descendant(of: find.byType(SheetHeader), matching: find.byType(SheetIconButton)));
    await tester.pumpAndSettle();
    expect(find.byType(RiskNoticeSheet), findsNothing);
    expect(channel.calls, ['status']);

    await _tap(tester, 'root-policy-askForWrites');
    await tester.tap(find.byKey(const ValueKey('risk-confirm')));
    await tester.pumpAndSettle();
    expect(channel.calls, ['status', 'setPolicy:askForWrites']);
  });

  testWidgets('back to asking every time needs no notice', (tester) async {
    final channel = await _pump(tester, gate: gateMap(policy: 'askForWrites'));
    await _tap(tester, 'root-policy-askEveryTime');
    expect(find.byType(RiskNoticeSheet), findsNothing);
    expect(channel.calls, ['status', 'setPolicy:askEveryTime']);
  });

  testWidgets('turning the bridge on is confirmed; ending all Root processes is not', (tester) async {
    final channel = await _pump(tester);
    await _tap(tester, 'root-settings-bridge');
    expect(find.text(appL10n.rootAuthorizeRiskTitle), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('risk-confirm')));
    await tester.pumpAndSettle();
    expect(channel.calls, ['status', 'setBridgeEnabled:true']);
    await _tap(tester, 'root-settings-revoke');
    expect(channel.calls.last, 'revokeAll');
    expect(find.text(appL10n.rootSettingsRevoked), findsOneWidget);
  });

  testWidgets('a refused action shows its stable code, never native text', (tester) async {
    final channel = await _pump(tester);
    channel.onAction = (method) => const RootActionResult(false, errorCode: 'maxPtysReached');
    await _tap(tester, 'root-settings-revoke');
    expect(find.text(appL10n.rootSettingsFailed('maxPtysReached')), findsOneWidget);
  });

  testWidgets('locked: only says Root was taken back', (tester) async {
    await _pump(tester, gate: gateMap(unlocked: false));
    expect(find.byKey(const ValueKey('root-settings-locked')), findsOneWidget);
    expect(find.byKey(const ValueKey('root-settings-revoke')), findsNothing);
    expect(find.byKey(const ValueKey('root-policy-askForWrites')), findsNothing);
  });
}
