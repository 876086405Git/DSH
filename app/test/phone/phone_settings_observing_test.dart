import 'package:dsh_app/runtime/runtime_state.dart';
import 'package:dsh_app/state/android_features.dart';
import 'package:dsh_app/state/phone_state.dart';
import 'package:dsh_app/ui/phone/dnd_mode_page.dart';
import 'package:dsh_app/ui/phone/phone_control_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../shell/golden_harness.dart';
import 'harness.dart';
import 'support.dart';

const _observingChannel = MethodChannel('dsh/phone/settings_observing');

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() => SharedPreferences.setMockInitialValues({}));

  List<bool> installObservingRecorder() {
    final recorded = <bool>[];
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(_observingChannel, (call) async {
      if (call.method == 'setSettingsObserving') {
        final args = call.arguments as Map<Object?, Object?>;
        recorded.add(args['observing'] == true);
        return null;
      }
      throw MissingPluginException(call.method);
    });
    addTearDown(() => messenger.setMockMethodCallHandler(_observingChannel, null));
    return recorded;
  }

  test('phoneStopWatcherProvider keeps event sink active without acquiring settings polling lease', () async {
    final recorded = installObservingRecorder();
    final native = FakePhoneNative()..install();
    final runtime = PhoneTestRuntime(LocalRuntimeState(loaded: true, status: runningRuntime));
    final container = ProviderContainer(
      overrides: [
        ...phoneOverrides(runtime),
        operatingSystemProvider.overrideWithValue('android'),
      ],
    );
    addTearDown(container.dispose);

    container.read(phoneStopWatcherProvider);
    for (var i = 0; i < 10; i++) {
      await Future<void>.delayed(Duration.zero);
    }

    expect(native.listening, isTrue);
    expect(recorded, isEmpty);
  });

  test('phoneSettingsObservingProvider ref-counts Android leases and stays quiet off Android', () async {
    final recorded = installObservingRecorder();
    final android = ProviderContainer(
      overrides: [operatingSystemProvider.overrideWithValue('android')],
    );
    final sub1 = android.listen(phoneSettingsObservingProvider, (_, _) {});
    final sub2 = android.listen(phoneSettingsObservingProvider, (_, _) {});
    await Future<void>.delayed(Duration.zero);
    expect(recorded, [true]);

    sub1.close();
    await Future<void>.delayed(Duration.zero);
    expect(recorded, [true]);

    sub2.close();
    await Future<void>.delayed(Duration.zero);
    expect(recorded, [true, false]);
    android.dispose();

    final ios = ProviderContainer(
      overrides: [operatingSystemProvider.overrideWithValue('ios')],
    );
    final iosSub = ios.listen(phoneSettingsObservingProvider, (_, _) {});
    await Future<void>.delayed(Duration.zero);
    iosSub.close();
    await Future<void>.delayed(Duration.zero);
    ios.dispose();
    expect(recorded, [true, false]);
  });

  testWidgets('PhoneControlScreen and PhoneDndPage hold and release observing lease cleanly', (tester) async {
    final recorded = installObservingRecorder();
    final native = FakePhoneNative()..install();
    final runtime = PhoneTestRuntime(LocalRuntimeState(loaded: true, status: runningRuntime));

    await tester.pumpWidget(
      goldenApp(
        home: const PhoneControlScreen(),
        brightness: Brightness.light,
        overrides: [
          ...phoneOverrides(runtime),
          operatingSystemProvider.overrideWithValue('android'),
        ],
      ),
    );
    await settlePhone(tester);
    expect(recorded, [true]);

    // Pushing PhoneDndPage on top keeps the single shared lease without duplicate calls.
    final nav = tester.state<NavigatorState>(find.byType(Navigator));
    nav.push(MaterialPageRoute<void>(builder: (_) => const PhoneDndPage()));
    await settlePhone(tester);
    expect(recorded, [true]);

    // Popping PhoneDndPage leaves PhoneControlScreen mounted, so lease stays active.
    nav.pop();
    await settlePhone(tester);
    expect(recorded, [true]);

    // Unmounting PhoneControlScreen releases the lease cleanly.
    await tester.pumpWidget(const SizedBox.shrink());
    await settlePhone(tester);
    expect(recorded, [true, false]);
    expect(native.callsOf('setSettingsObserving'), isEmpty);
  });
}
