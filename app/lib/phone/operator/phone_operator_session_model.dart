import 'dart:async';

import 'package:dsh_client/dsh_client.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../state/connection_state.dart';
import '../../state/models_state.dart' show findModel;
import '../../state/phone_operator_settings.dart';
import '../../state/provider_keys.dart';
import '../../state/settings_state.dart';
import 'phone_operator_config.dart';
import 'phone_operator_credentials.dart';
import 'phone_operator_model.dart';

/// Native session IDs belong to the local engine, independently of which host
/// or chat is currently visible. Never activate a session to inspect its model.
Future<PhoneOperatorModel?> loadPhoneOperatorModel(Ref ref, String sessionId) async {
  final connection = ref.read(localConnectionProvider).value;
  if (connection == null) return null;
  final client = connection.client;
  final preference = ref.read(phoneOperatorModelPreferenceProvider.future);
  final officialKey = ref.read(settingsProvider).apiKey;
  final vault = ref.read(providerKeyVaultProvider);
  final (projections, catalog, preferred) = await (client.projections(sessionId), client.listModels(), preference).wait;
  if (projections == null) return null;
  final model = findModel(catalog, preferred ?? projections.nextModel ?? catalog.defaultSelection);
  if (model == null) return null;
  if (model.provider == 'deepseek-official') {
    if (officialKey.trim().isEmpty) return null;
    final section = await client.settingsSection('llm-deepseek');
    return officialPhoneOperatorModel(model, officialKey, verified: await _officialEndpoint(client, section?.value));
  }
  final section = await client.settingsSection(piAiSettingsNs);
  final profile = section == null ? null : ProviderSettings.fromSection(section).byRoute(model.provider);
  if (profile == null || !keyedPhoneOperatorRoute(profile)) return null;
  final lookup = await _localRoute(profile, vault.readAll(), section);
  return lookup?.call(model);
}

Future<bool> _officialEndpoint(DshClient client, Map<String, Object?>? settings) async {
  if (settings == null) return false;
  final status = settings['baseURL'] == null ? await client.describeCredentials(['DEEPSEEK_BASE_URL']) : null;
  return phoneOperatorUsesOfficialEndpoint(
    settings,
    baseEnvironmentAbsent: status?['DEEPSEEK_BASE_URL']?.configured == false,
  );
}

Future<PhoneOperatorModelLookup?> _localRoute(
  ProviderProfile profile,
  Future<Map<String, String>> keys,
  SettingsSection? section,
) async {
  final (stored, binding) = await (keys, const PhoneOperatorCredentialStore().read(profile.route)).wait;
  return bindPhoneOperatorRoute(profile, stored[profile.route], binding, _providerCompat(section, profile.route));
}

/// Lists models the phone can call directly using this device's configuration.
Future<List<ModelInfo>> listPhoneOperatorModels(Ref ref) async {
  final connection = ref.watch(localConnectionProvider.future);
  final officialKey = ref.watch(settingsProvider.select((settings) => settings.apiKey));
  final vault = ref.watch(providerKeyVaultProvider);
  final local = await connection;
  if (local == null || !local.isLocal) return const [];
  final client = local.client;
  final (catalog, settings) = await (client.listModels(), client.describeSettings()).wait;
  final official = settings.namespaces['llm-deepseek']?.value;
  final custom = settings.namespaces[piAiSettingsNs]?.section;
  final providers = custom == null ? null : ProviderSettings.fromSection(custom);
  final models = catalog.models;
  final routes = models.map((model) => model.provider).toSet();
  final keyed = [
    for (final p in providers?.profiles ?? const <ProviderProfile>[])
      if (routes.contains(p.route) && keyedPhoneOperatorRoute(p)) p,
  ];
  final keys = keyed.isEmpty ? Future.value(const <String, String>{}) : vault.readAll();
  ({Object error, StackTrace stack})? firstFailure;
  Future<T?> checkRoute<T>(Future<T> lookup) async {
    try {
      return await lookup;
    } catch (error, stack) {
      firstFailure ??= (error: error, stack: stack);
      return null;
    }
  }

  final (verified, customModels) = await (
    routes.contains('deepseek-official') && officialKey.trim().isNotEmpty
        ? checkRoute(_officialEndpoint(client, official))
        : Future.value(false),
    Future.wait(keyed.map((p) async => MapEntry(p.route, await checkRoute(_localRoute(p, keys, custom))))),
  ).wait;
  final lookups = Map.fromEntries(customModels);
  final available = [
    for (final model in models)
      if (model.provider == 'deepseek-official' ? verified == true : lookups[model.provider]?.call(model) != null)
        model,
  ];
  final failure = firstFailure;
  if (available.isEmpty && failure != null) Error.throwWithStackTrace(failure.error, failure.stack);
  return available;
}

Map<String, Object?> _providerCompat(SettingsSection? section, String route) {
  final routes = section?.value['providers'];
  final profile = routes is Map ? routes[route] : null;
  final compat = profile is Map ? profile['compat'] : null;
  return compat is Map<String, Object?> ? compat : const {};
}
