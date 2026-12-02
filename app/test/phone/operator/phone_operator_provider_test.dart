import 'dart:async';

import 'package:dsh_app/phone/operator/phone_operator_bridge.dart';
import 'package:dsh_app/phone/operator/phone_operator_receipts.dart';
import 'package:dsh_app/state/phone_operator_settings.dart';
import 'package:dsh_app/state/phone_operator_state.dart';
import 'package:dsh_app/state/connection_state.dart';
import 'package:dsh_app/state/hosts_state.dart';
import 'package:dsh_app/state/settings_state.dart';
import 'package:dsh_client/dsh_client.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

class _Local extends LocalConnectionController {
  _Local(this.connection);
  final HostConnection connection;
  @override
  Future<HostConnection?> build() async => connection;
}

class _Visible extends ActiveHostController {
  @override
  HostRef build() => HostRef.local;
  @override
  void select(HostRef host) => state = host;
}

class _Settings extends SettingsController {
  @override
  AppSettings build() => const AppSettings();
}

class _Preference extends PhoneOperatorModelPreference {
  @override
  Future<ModelSelection?> build() async => null;
}

class _Mux extends Fake implements DshMux {
  final changes = StreamController<DshConnectionState>.broadcast();
  @override
  DshConnectionState state = DshConnectionState.idle;
  @override
  MuxGeneration? generation;
  @override
  Stream<DshConnectionState> get states => changes.stream;
}

class _LocalClient extends Fake implements DshClient {
  @override
  final _Mux mux = _Mux();
  final updates = StreamController<HostEvent>.broadcast();
  @override
  Stream<HostEvent> get hostEvents => updates.stream;

  void welcome(int number) {
    // DshMux publishes the generation, connection state and host ready event in this order.
    mux.generation = MuxGeneration(number, 'local', 'home');
    mux.state = DshConnectionState.connected;
    mux.changes.add(mux.state);
    updates.add(const HostReadyEvent('local', 'home'));
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'remote chat selection leaves the local operator ready; local provider edits and connection loss revoke it',
    // LocalConnectionController can publish its HTTP connection before the event stream's first welcome.
    () async {
      final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      final registrations = <bool>[];
      messenger.setMockMethodCallHandler(PhoneOperatorBridge.channel, (MethodCall call) async {
        expect(call.method, 'operatorReady');
        registrations.add((call.arguments as Map?)?['ready'] != false);
        return registrations.last;
      });
      final client = _LocalClient();
      final container = ProviderContainer(
        overrides: [
          activeHostProvider.overrideWith(_Visible.new),
          settingsProvider.overrideWith(_Settings.new),
          localConnectionProvider.overrideWith(() => _Local(HostConnection(client: client, isLocal: true))),
          phoneOperatorModelPreferenceProvider.overrideWith(_Preference.new),
        ],
      );
      try {
        await container.read(localConnectionProvider.future);
        await container.read(phoneOperatorModelPreferenceProvider.future);
        container.listen(phoneOperatorBridgeProvider, (_, _) {});
        await container.pump();
        expect(registrations, isEmpty);
        client.mux.state = DshConnectionState.connecting;
        client.mux.changes.add(client.mux.state);
        await Future<void>.delayed(Duration.zero);
        await container.pump();
        expect(registrations, isEmpty);
        client.welcome(1);
        await Future<void>.delayed(Duration.zero);
        await container.pump();
        expect(registrations, [true]);
        const receipt = PhoneOperatorRequestReceipt(
          requestId: 'local/1',
          nativeTaskId: 192,
          startedAt: Duration.zero,
          endedAt: Duration(milliseconds: 4),
          outcome: PhoneOperatorRequestOutcome.success,
          inputTokens: 0,
          outputTokens: null,
          cachedInputTokens: null,
          cachedInputSource: null,
        );
        container.read(phoneOperatorRequestLogProvider).record(receipt);
        container.read(activeHostProvider.notifier).select(const HostRef.ssh('remote'));
        await container.pump();
        expect(registrations, [true]);
        client.updates.add(const SettingsUpdatedEvent('llm-deepseek', 2));
        await Future<void>.delayed(Duration.zero);
        await container.pump();
        expect(registrations, [true, false, true]);
        client.mux.generation = null;
        client.mux.state = DshConnectionState.reconnecting;
        client.mux.changes.add(client.mux.state);
        await Future<void>.delayed(Duration.zero);
        await container.pump();
        expect(registrations, [true, false, true, false]);
        client.welcome(2);
        await Future<void>.delayed(Duration.zero);
        await container.pump();
        expect(registrations, [true, false, true, false, true]);
        final log = container.read(phoneOperatorRequestLogProvider);
        expect(log.take(191), isEmpty);
        expect(log.take(192), [receipt]);
        expect(log.take(192), isEmpty);
      } finally {
        container.dispose();
        await client.updates.close();
        await client.mux.changes.close();
        messenger.setMockMethodCallHandler(PhoneOperatorBridge.channel, null);
      }
    },
  );
}
