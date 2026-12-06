import 'dart:async';
import 'dart:ui' show SemanticsAction;

import 'package:dsh_app/l10n/l10n.dart';
import 'package:dsh_app/state/android_features.dart';
import 'package:dsh_app/state/phone_state.dart';
import 'package:dsh_app/ui/phone/phone_control_screen.dart';
import 'package:dsh_app/ui/phone/phone_widgets.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'harness.dart';
import 'support.dart';

Future<void> settlePolicies() async {
  for (var i = 0; i < 20; i++) {
    await Future<void>.delayed(Duration.zero);
  }
}

Future<ProviderContainer> startPolicies(FakePhoneNative native) async {
  native.install();
  final container = ProviderContainer();
  addTearDown(container.dispose);
  container.read(phoneProvider);
  await settlePolicies();
  return container;
}

FakePhoneNative dismissNative() => FakePhoneNative(
  policies: {...defaultPolicies(), 'localOcrEnabled': false, 'autoDismissEnabled': true},
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => SharedPreferences.setMockInitialValues({}));

  test('only Boolean dismissal values are known and ordinary writes omit the flag', () {
    expect(const PhonePolicies().autoDismissEnabled, isNull);
    expect(PhonePolicies.fromMap({}).autoDismissEnabled, isNull);
    for (final value in <Object?>[null, 0, 1, 'true', 'false', {}, []]) {
      expect(PhonePolicies.fromMap({'autoDismissEnabled': value}).autoDismissEnabled, isNull);
    }
    for (final enabled in [true, false]) {
      final policies = PhonePolicies.fromMap({'autoDismissEnabled': enabled});
      expect(policies.autoDismissEnabled, enabled);
      for (final copy in [
        policies.withConfirmMode(PhoneConfirmMode.task),
        policies.withUnlock(PhoneUnlock.ownApp, true),
        policies.withRule('example.app', AppRule.deny),
        policies.withAlwaysAllow(enabled: true, packages: ['allowed.app']),
        policies.withLocalOcrEnabled(false),
      ]) {
        expect(copy.autoDismissEnabled, enabled);
        expect(copy.toWire().containsKey('autoDismissEnabled'), isFalse);
      }
      expect(policies.toWire().containsKey('autoDismissEnabled'), isFalse);
      expect(policies.withAutoDismissEnabled(null).autoDismissEnabled, isNull);
    }
  });

  test('changing the local dismissal mirror preserves every other policy field', () {
    const policies = PhonePolicies(
      denyPackages: ['denied.app'],
      confirmEveryWritePackages: ['confirmed.app'],
      alwaysAllowEnabled: true,
      alwaysAllowPackages: ['allowed.app'],
      labels: {'allowed.app': 'Allowed'},
      defaultDeny: ['default.denied'],
      defaultConfirm: ['default.confirmed'],
      confirmMode: PhoneConfirmMode.task,
      unlocks: {PhoneUnlock.ownApp},
      localOcrEnabled: false,
      autoDismissEnabled: true,
    );
    final copy = policies.withAutoDismissEnabled(false);
    expect(copy.autoDismissEnabled, isFalse);
    expect(copy.toWire(), policies.toWire());
    expect(copy.labels, policies.labels);
    expect(copy.defaultDeny, policies.defaultDeny);
    expect(copy.defaultConfirm, policies.defaultConfirm);
    expect(copy.unlocks, policies.unlocks);
    expect(copy.localOcrEnabled, isFalse);
  });

  for (final enabled in [false, true]) {
    test('channel sends only the dismissal field when writing $enabled', () async {
      final native = dismissNative()..install();
      expect(await PhoneChannel().setAutoDismissEnabled(enabled), isTrue);
      expect(native.methods, ['setPolicies']);
      expect(native.calls.single.arguments, {'autoDismissEnabled': enabled});
    });
  }

  for (final accepted in [true, false]) {
    for (final readable in [true, false]) {
      test('write $accepted and readback $readable retain separate facts', () async {
        final native = dismissNative();
        final container = await startPolicies(native);
        native.calls.clear();
        native.onSetPolicies = (args) async {
          expect(args, {'autoDismissEnabled': false});
          return accepted;
        };
        native.onGetPolicies = () async => readable ? {...defaultPolicies(), 'autoDismissEnabled': false} : null;
        final result = await container.read(phoneProvider.notifier).setAutoDismissEnabled(false);
        expect(result, accepted);
        final policies = container.read(phoneProvider).policies!;
        expect(policies.autoDismissEnabled, readable ? isFalse : isNull);
        expect(policies.localOcrEnabled, isFalse);
        expect(native.methods, ['setPolicies', 'getPolicies']);
      });
    }
  }

  test('write completion waits for native readback without an optimistic value', () async {
    final native = dismissNative();
    final container = await startPolicies(native);
    native.calls.clear();
    final write = Completer<bool>();
    final read = Completer<Map<String, Object?>?>();
    native.onSetPolicies = (_) => write.future;
    native.onGetPolicies = () => read.future;
    var completed = false;
    final result = container.read(phoneProvider.notifier).setAutoDismissEnabled(false).then((value) {
      completed = true;
      return value;
    });
    await settlePolicies();
    expect(native.methods, ['setPolicies']);
    expect(completed, isFalse);
    write.complete(true);
    await settlePolicies();
    expect(native.methods, ['setPolicies', 'getPolicies']);
    expect(completed, isFalse);
    expect(container.read(phoneProvider).policies!.autoDismissEnabled, isTrue);
    read.complete({...defaultPolicies(), 'autoDismissEnabled': false});
    expect(await result, isTrue);
    expect(container.read(phoneProvider).policies!.autoDismissEnabled, isFalse);
  });

  test('an unknown dismissal setting is not silently treated as a Boolean', () async {
    final native = FakePhoneNative();
    final container = await startPolicies(native);
    native.calls.clear();
    expect(await container.read(phoneProvider.notifier).setAutoDismissEnabled(false), isFalse);
    expect(native.calls, isEmpty);
    expect(container.read(phoneProvider).policies!.autoDismissEnabled, isNull);
  });

  test('failed refresh clears dismissal knowledge and preserves unrelated policies', () async {
    final native = dismissNative();
    final container = await startPolicies(native);
    final before = container.read(phoneProvider).policies!;
    native.onGetPolicies = () async => null;
    await container.read(phoneProvider.notifier).refreshPolicies();
    final after = container.read(phoneProvider).policies!;
    expect(after.autoDismissEnabled, isNull);
    expect(after.localOcrEnabled, isNull);
    expect(after.toWire(), before.toWire());
    expect(after.unlocks, before.unlocks);
  });

  test('an older full-policy write cannot restore the previous dismissal value', () async {
    final native = dismissNative();
    final container = await startPolicies(native);
    final write = Completer<bool>();
    native.onSetPolicies = (args) {
      if (args.containsKey('autoDismissEnabled')) {
        expect(args, {'autoDismissEnabled': false});
        return Future.value(true);
      }
      return write.future;
    };
    native.onGetPolicies = () async => {...defaultPolicies(), 'autoDismissEnabled': false};
    final controller = container.read(phoneProvider.notifier);
    final olderWrite = controller.setRule('new.denied', AppRule.deny);
    await settlePolicies();
    expect(await controller.setAutoDismissEnabled(false), isTrue);
    write.complete(true);
    expect(await olderWrite, isTrue);
    final policies = container.read(phoneProvider).policies!;
    expect(policies.autoDismissEnabled, isFalse);
    expect(policies.denyPackages, contains('new.denied'));
    final olderArgs = native.callsOf('setPolicies').first.arguments as Map;
    expect(olderArgs.containsKey('autoDismissEnabled'), isFalse);
  });

  testWidgets('an accepted write with unreadable state keeps a labelled read-only retry', (tester) async {
    final native = dismissNative();
    await pumpPhone(
      tester,
      ProviderScope(
        overrides: [operatingSystemProvider.overrideWithValue('android')],
        child: const PhoneControlScreen(),
      ),
      native: native,
    );
    await openPhoneFold(tester, 'phone-more-options');
    final toggle = find.byKey(const ValueKey('phone-auto-dismiss-switch'));
    await tester.ensureVisible(toggle);
    native.calls.clear();
    native.onSetPolicies = (args) async {
      expect(args, {'autoDismissEnabled': false});
      return true;
    };
    native.onGetPolicies = () async => null;
    await tester.tap(toggle);
    await settlePhone(tester);
    final retry = find.byKey(const ValueKey('phone-auto-dismiss-retry'));
    expect(toggle, findsNothing);
    expect(find.text(appL10n.phoneAutoDismissTitle), findsOneWidget);
    expect(retry, findsOneWidget);
    expect(native.methods, ['setPolicies', 'getPolicies']);
    final merged = find.ancestor(of: retry, matching: find.byType(MergeSemantics)).first;
    final retrySemantics = tester.getSemantics(merged).getSemanticsData();
    expect(retrySemantics.label, contains(appL10n.phoneAutoDismissTitle));
    expect(retrySemantics.label, contains(appL10n.phoneCheckUnknown));
    expect(retrySemantics.label, contains(appL10n.commonRetry));
    expect(retrySemantics.hasAction(SemanticsAction.tap), isTrue);

    native.calls.clear();
    final read = Completer<Map<String, Object?>?>();
    native.onGetPolicies = () => read.future;
    await tester.ensureVisible(retry);
    await tester.tap(retry);
    await settlePhone(tester);
    expect(tester.widget<FixButton>(retry).onPressed, isNull);
    expect(tester.getSemantics(merged).getSemanticsData().hasAction(SemanticsAction.tap), isFalse);
    await tester.tap(retry);
    await settlePhone(tester);
    expect(native.methods, ['getPolicies']);
    read.complete(null);
    await settlePhone(tester);
    expect(toggle, findsNothing);
    expect(tester.widget<FixButton>(retry).onPressed, isNotNull);
    expect(tester.getSemantics(merged).getSemanticsData().hasAction(SemanticsAction.tap), isTrue);

    native.onGetPolicies = () async => {...defaultPolicies(), 'autoDismissEnabled': false};
    await tester.tap(retry);
    await settlePhone(tester);
    expect(retry, findsNothing);
    expect(tester.widget<Switch>(toggle).value, isFalse);
    expect(tester.widget<Switch>(toggle).onChanged, isNotNull);
    expect(native.methods, ['getPolicies', 'getPolicies']);
    final restored = find.ancestor(of: toggle, matching: find.byType(MergeSemantics)).first;
    expect(tester.getSemantics(restored).getSemanticsData().label, contains(appL10n.phoneAutoDismissTitle));
  });
}
