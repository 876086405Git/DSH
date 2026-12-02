import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:dsh_app/l10n/gen/app_localizations.dart';
import 'package:dsh_app/ui/phone/phone_trace_self_check_panel.dart';
import 'package:dsh_app/ui/theme/app_theme.dart';

import 'phone_trace_self_check_test.dart' show report;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const actionChannel = MethodChannel('dsh/phone');
  const readChannel = MethodChannel('dsh/phone/trace');
  final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  Future<void> mount(WidgetTester tester) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: buildLightTheme(),
        locale: const Locale('en'),
        localizationsDelegates: L10n.localizationsDelegates,
        supportedLocales: L10n.supportedLocales,
        home: const Scaffold(body: SingleChildScrollView(child: PhoneTraceSelfCheckPanel())),
      ),
    );
    await tester.tap(find.text('Read current screen ×3'));
    await tester.pumpAndSettle();
  }

  tearDown(() {
    messenger.setMockMethodCallHandler(actionChannel, null);
    messenger.setMockMethodCallHandler(readChannel, null);
  });

  testWidgets('a failed refresh cannot retain a previously passing arithmetic result', (tester) async {
    messenger.setMockMethodCallHandler(
      actionChannel,
      (call) async =>
          call.method == 'startPhoneTraceSelfCheck' ? {'v': 1, 'accepted': true, 'run_handle': 'local-run'} : true,
    );
    var failed = false;
    messenger.setMockMethodCallHandler(readChannel, (_) async {
      if (failed) throw PlatformException(code: 'trace_read_failed');
      return report();
    });
    await mount(tester);
    await tester.ensureVisible(find.byKey(const ValueKey('trace-self-check-start')));
    await tester.tap(find.byKey(const ValueKey('trace-self-check-start')));
    await tester.pumpAndSettle();
    expect(find.textContaining('t₁ = 0 ms'), findsOneWidget);
    expect(find.textContaining('Σ + R = T:'), findsOneWidget);
    failed = true;
    await tester.ensureVisible(find.byKey(const ValueKey('trace-self-check-refresh')));
    await tester.tap(find.byKey(const ValueKey('trace-self-check-refresh')));
    await tester.pumpAndSettle();
    expect(find.textContaining('Σ + R = T:'), findsNothing);
    final status = tester.widget<Text>(find.byKey(const ValueKey('trace-self-check-state')));
    expect(status.data, 'Unconfirmed');
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
  });

  testWidgets('disposing before the start receipt cancels that exact late handle', (tester) async {
    final pending = Completer<Map<String, Object?>>();
    final calls = <String>[];
    messenger.setMockMethodCallHandler(actionChannel, (call) async {
      calls.add(call.method);
      if (call.method == 'startPhoneTraceSelfCheck') return pending.future;
      expect(call.arguments, {'v': 1, 'run_handle': 'late-local-run'});
      return true;
    });
    messenger.setMockMethodCallHandler(readChannel, (_) async => fail('a disposed panel must not read a new run'));
    await mount(tester);
    await tester.ensureVisible(find.byKey(const ValueKey('trace-self-check-start')));
    await tester.tap(find.byKey(const ValueKey('trace-self-check-start')));
    await tester.pump();
    await tester.pumpWidget(const SizedBox.shrink());
    pending.complete({'v': 1, 'accepted': true, 'run_handle': 'late-local-run'});
    await tester.pumpAndSettle();
    expect(calls, ['startPhoneTraceSelfCheck', 'cancelPhoneTraceSelfCheck']);
  });

  for (final pendingRead in [true, false]) {
    testWidgets('a busy restart preserves the handle after ${pendingRead ? 'a pending read' : 'a failed refresh'}', (
      tester,
    ) async {
      final firstRead = Completer<Map<String, Object?>>();
      final cancelled = <Object?>[];
      var starts = 0;
      var reads = 0;
      messenger.setMockMethodCallHandler(actionChannel, (call) async {
        if (call.method == 'startPhoneTraceSelfCheck') {
          return ++starts == 1
              ? {'v': 1, 'accepted': true, 'run_handle': 'local-run'}
              : {'v': 1, 'accepted': false, 'reason': 'busy'};
        }
        cancelled.add(call.arguments);
        return true;
      });
      messenger.setMockMethodCallHandler(readChannel, (call) async {
        expect(call.arguments, {'run_handle': 'local-run'});
        if (++reads == 1) {
          if (pendingRead) return firstRead.future;
          return report()..addAll({
            'state': 'running',
            'active': true,
            'sum_ms': null,
            'remainder_ms': null,
            'timing_consistent': null,
            'all_positive': null,
          });
        }
        throw PlatformException(code: 'trace_read_failed');
      });
      await mount(tester);
      final start = find.byKey(const ValueKey('trace-self-check-start'));
      await tester.ensureVisible(start);
      await tester.tap(start);
      await tester.pumpAndSettle();
      if (!pendingRead) {
        final refresh = find.byKey(const ValueKey('trace-self-check-refresh'));
        await tester.ensureVisible(refresh);
        await tester.tap(refresh);
        await tester.pumpAndSettle();
        await tester.ensureVisible(start);
      }
      await tester.tap(start);
      await tester.pumpAndSettle();
      expect(starts, 2);
      final refresh = find.byKey(const ValueKey('trace-self-check-refresh'));
      final cancel = find.byKey(const ValueKey('trace-self-check-cancel'));
      expect(refresh, findsOneWidget);
      expect(cancel, findsOneWidget);
      await tester.ensureVisible(refresh);
      await tester.tap(refresh);
      await tester.pumpAndSettle();
      expect(reads, pendingRead ? 3 : 4);
      await tester.ensureVisible(cancel);
      await tester.tap(cancel);
      await tester.pumpAndSettle();
      expect(cancelled, [
        {'v': 1, 'run_handle': 'local-run'},
      ]);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      await tester.pump();
      expect(cancelled.last, {'v': 1, 'run_handle': 'local-run'});
      expect(cancelled, hasLength(2));
      if (pendingRead) firstRead.complete(report());
      await tester.pumpWidget(const SizedBox.shrink());
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump();
    });
  }
}
