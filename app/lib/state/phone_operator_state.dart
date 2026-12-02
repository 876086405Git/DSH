import 'dart:async';

import 'package:dsh_client/dsh_client.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../phone/operator/phone_operator_bridge.dart';
import '../phone/operator/phone_operator_progress.dart';
import '../phone/operator/phone_operator_request_log.dart';
import '../phone/operator/phone_operator_session_model.dart';
import 'connection_state.dart';
import 'models_state.dart';
import 'phone_operator_settings.dart';
import 'settings_state.dart';

/// Receipts survive local connection and configuration changes until the measurement consumer takes them.
final phoneOperatorRequestLogProvider = Provider<PhoneOperatorRequestLog>((ref) {
  final log = PhoneOperatorRequestLog();
  ref.onDispose(log.dispose);
  return log;
});

/// Progress is visible only to subscribers holding the same local mux generation.
final phoneOperatorProgressProvider = Provider.autoDispose.family<PhoneOperatorProgress, MuxGeneration>((
  ref,
  generation,
) {
  final progress = PhoneOperatorProgress(generation);
  ref.onDispose(progress.dispose);
  return progress;
});

/// The caller belongs to the on-device engine, even while the user views a remote conversation.
final phoneOperatorBridgeProvider = Provider<void>((ref) {
  final local = ref.watch(localConnectionProvider);
  if (local.isLoading || local.hasError || local.value == null) return;
  final client = local.value!.client;
  final generation = client.mux.generation;
  PhoneOperatorBridge? bridge;
  void invalidate() {
    if (!ref.mounted) return;
    bridge?.dispose();
    ref.invalidateSelf();
  }

  final states = client.mux.states.listen((_) {
    if (!identical(generation, client.mux.generation)) invalidate();
  });
  ref.onDispose(() => unawaited(states.cancel()));
  // The local HTTP client may be published before the first mux welcome establishes its generation.
  if (generation == null) return;
  ref.watch(settingsProvider.select((s) => (s.apiKey, s.customProviderIds)));
  final preference = ref.watch(phoneOperatorModelPreferenceProvider);
  if (preference.isLoading || preference.hasError) return;

  final handler = PhoneOperatorBridge(
    requestLog: ref.watch(phoneOperatorRequestLogProvider),
    progress: ref.watch(phoneOperatorProgressProvider(generation)),
    loadModel: (session) async {
      final model = await loadPhoneOperatorModel(ref, session);
      if (!ref.mounted || !identical(client.mux.generation, generation)) return null;
      final source = ref.read(localConnectionProvider);
      return !source.isLoading && !source.hasError && identical(source.value?.client, client) ? model : null;
    },
  );
  bridge = handler;
  final changes = client.hostEvents.listen((event) {
    final changed = switch (event) {
      CredentialUpdatedEvent() || HostReadyEvent() => true,
      SettingsUpdatedEvent(:final namespace) =>
        namespace == piAiSettingsNs || namespace == defaultModelSettingsNs || namespace == 'llm-deepseek',
      UnknownHostEvent(:final event) => event == 'llm/adapters-updated',
      _ => false,
    };
    if (changed) invalidate();
  });
  handler.attach();
  ref.onDispose(() {
    handler.dispose();
    unawaited(changes.cancel());
  });
});
