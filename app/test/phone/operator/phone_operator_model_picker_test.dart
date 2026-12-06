import 'package:dsh_app/l10n/l10n.dart';
import 'package:dsh_app/state/hosts_state.dart';
import 'package:dsh_app/ui/phone/phone_operator_model_picker.dart';
import 'package:dsh_app/ui/providers/providers_page.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../providers/support.dart';
import '../../shell/golden_harness.dart' show goldenApp;

class _Host extends ActiveHostController {
  @override
  HostRef build() => const HostRef.ssh('remote');

  @override
  void select(HostRef host) => state = host;
}

void main() {
  testWidgets('an empty phone picker only opens custom provider settings after selecting this phone', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final backend = sampleBackend();
    await tester.pumpWidget(
      goldenApp(
        brightness: Brightness.light,
        home: const Scaffold(body: PhoneOperatorModelPicker()),
        overrides: [...providerOverrides(backend), activeHostProvider.overrideWith(_Host.new)],
      ),
    );
    await settle(tester);
    await tester.tap(find.text(appL10n.phoneOperatorModelTitle));
    await settle(tester);
    expect(find.text(appL10n.viewModelEnterKey), findsOneWidget);
    expect(find.byType(ProvidersPage), findsNothing);
    await tester.tap(find.text(appL10n.remoteSwitchToPhone));
    await settle(tester);
    expect(find.byType(ProvidersPage), findsNothing);
    await tester.tap(find.text(appL10n.viewModelManageProviders));
    await settle(tester);
    expect(find.byType(ProvidersPage), findsOneWidget);
    expect(find.text('My Gateway'), findsOneWidget);
    await tester.tap(find.byTooltip('返回'));
    await settle(tester);
    expect(find.text(appL10n.viewModelManageProviders), findsOneWidget);
    expect(backend.callNames, isNot(contains('storeKey')));
  });
}
