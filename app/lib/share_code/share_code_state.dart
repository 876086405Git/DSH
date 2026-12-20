// Providers behind the share-code sheets.

import 'dart:async';

import 'package:flutter/foundation.dart' show compute;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../l10n/l10n.dart';
import '../state/android_features.dart';
import '../state/connection_state.dart';
import '../state/market_stats.dart';
import '../state/plugins_state.dart';
import '../state/runtime_capabilities_state.dart';
import '../state/workshop_catalog_state.dart';
import '../state/workshop_dependencies.dart';
import '../state/workshop_installed_state.dart';
import '../workshop/workshop_models.dart';
import '../workshop/workshop_repository.dart';
import 'guest_fs.dart';
import 'profile_export.dart';
import 'share_codec.dart';
import 'share_import.dart';
import 'share_link.dart';
import 'share_models.dart';
import 'share_net.dart';

/// The code a link points at: inline, or fetched from its Gist (and checked
/// against the checksum the link carries).
Future<SharePayload> resolveShareLink(ShareLink link, ShareNet net) async =>
    decodeShareFile(await fetchShareLinkText(link, net));

/// What a link points at, as `.dshgo` file text (or a bare code): the code
/// inline, or the file in its Gist, checked against the checksum the link
/// carries.
Future<String> fetchShareLinkText(ShareLink link, ShareNet net) async {
  if (!link.isGist) return link.code!;
  final text = await net.fetchGist(link.gistId!);
  final code = await compute(_codeOf, text);
  if (code == null || !code.endsWith('.${link.gistSum}')) throw const ShareDecodeException('gist changed');
  return text;
}

String? _codeOf(String fileText) {
  try {
    final code = readShareEnvelope(fileText).code;
    return RegExp(r'^[A-Za-z0-9_-]+\.[A-Za-z0-9_-]{8}$').hasMatch(code) ? code : null;
  } on ShareDecodeException {
    return null;
  }
}

/// Engines an import can go to: 本机 when its engine runs, and the active
/// remote host when connected. The active host comes first.
final importTargetsProvider = Provider.autoDispose<List<ImportTarget>>((ref) {
  final local = ref.watch(localConnectionProvider).value;
  final active = ref.watch(activeConnectionProvider).value;
  final safeMode = ref.watch(localSafeModeProvider);
  // The capability is the active engine's; HarmonyOS's own refuses whichever is active.
  final ohos = ref.watch(operatingSystemProvider) == 'ohos';
  final refused = ohos && ref.watch(marketInstallRefusedProvider);
  return [
    if (active != null && !active.isLocal) ImportTarget(active, isActive: true, installRefused: refused),
    if (local != null)
      ImportTarget(local, isActive: active?.isLocal ?? false, safeMode: safeMode, installRefused: ohos),
  ];
});

/// Reads installed Workshop creations on this phone (for setup/profile share).
/// Failures fall back cleanly to an empty list without blocking engine export.
Future<List<SharedWorkshopItem>> loadInstalledWorkshopShareItems(Ref ref) async {
  try {
    final origin = ref.read(workshopOriginProvider);
    if (origin == null) return const [];
    final repo = await ref.read(workshopRepositoryProvider.future);
    final local = await repo.installed();
    final snapshot = ref.read(workshopCatalogProvider).snapshot;
    final catalog = snapshot?.catalog;
    final lang = AppLocale.current.languageCode;
    final out = <SharedWorkshopItem>[];
    final seen = <String>{};
    for (final entry in local.whereType<WorkshopInstalled>()) {
      final receipt = entry.receipt;
      if (!receipt.matchesOrigin(origin)) continue;
      if (!shareWorkshopKinds.contains(receipt.kind)) continue;
      if (!seen.add(receipt.identity)) continue;
      final publicMeta = catalog?.find(receipt.kind, receipt.id)?.metadata;
      final title = publicMeta == null
          ? null
          : (publicMeta.title[lang]?.trim().isNotEmpty == true
                ? publicMeta.title[lang]!.trim()
                : (lang != 'zh' && publicMeta.title['en']?.trim().isNotEmpty == true)
                ? publicMeta.title['en']!.trim()
                : publicMeta.title.values.where((v) => v.trim().isNotEmpty).firstOrNull?.trim());
      out.add(
        SharedWorkshopItem(
          kind: receipt.kind,
          id: receipt.id,
          version: receipt.version,
          title: title,
          author: publicMeta?.author,
        ),
      );
      if (out.length >= ProfileShare.maxWorkshopItems) break;
    }
    return out;
  } on Object {
    return const [];
  }
}

/// The checklist for 「分享配置」 on the active engine; null while disconnected
/// and no installed Workshop creations are available.
final profileExportProvider = FutureProvider.autoDispose<ProfileExportSource?>((ref) async {
  final connection = ref.watch(activeConnectionProvider).value;
  final workshop = await loadInstalledWorkshopShareItems(ref);
  if (connection == null) {
    if (workshop.isEmpty) return null;
    return buildWorkshopSetupExportSource(workshop: workshop);
  }
  final fs = connection.isLocal ? await ref.watch(guestFsProvider.future) : null;
  return loadProfileExport(
    connection.client,
    hostLabel: connection.label,
    isLocal: connection.isLocal,
    fs: fs,
    workshop: workshop,
  );
});

/// How plugin steps reach [target]: the active host's install queue, or
/// its client directly. Tests override it.
final pluginRunnerFactoryProvider = Provider<ImportPluginRunner Function(ProviderContainer, ImportTarget)>(
  (ref) =>
      (container, target) => target.isActive
      ? QueuedPluginRunner(container.read(pluginInstallsProvider.notifier), target.client, isLocal: target.isLocal)
      : DirectPluginRunner(target.client, isLocal: target.isLocal),
);

/// Default [ImportWorkshopRunner]: always resolves `(kind, id)` from the current
/// trusted Workshop catalog and installs via [WorkshopRepository.install] (full
/// SHA-256, size, and manifest verification).
class DefaultWorkshopRunner implements ImportWorkshopRunner {
  DefaultWorkshopRunner(this.container);

  final ProviderContainer container;

  @override
  Future<Map<String, WorkshopImportItemState>> inspect(List<SharedWorkshopItem> items) async {
    if (items.isEmpty) return const {};
    if (container.read(workshopOriginProvider) == null) {
      return {
        for (final item in items) item.identity: WorkshopImportItemState(unavailable: appL10n.pluginsWorkshopUnavailable),
      };
    }
    final WorkshopRepository repo;
    final WorkshopCatalog catalog;
    final List<WorkshopItemState> states;
    try {
      repo = await container.read(workshopRepositoryProvider.future);
      catalog = (await repo.client.catalog(requireFresh: false)).catalog;
      states = await repo.states(catalog);
    } on Object {
      return {
        for (final item in items) item.identity: WorkshopImportItemState(unavailable: appL10n.pluginsWorkshopUnavailable),
      };
    }
    final byId = {for (final s in states) s.entry.metadata.identity: s};
    final out = <String, WorkshopImportItemState>{};
    for (final item in items) {
      final state = byId[item.identity];
      if (state == null) {
        out[item.identity] = WorkshopImportItemState(unavailable: appL10n.pluginsWorkshopNotFound);
        continue;
      }
      if (state.unavailable case final code?) {
        out[item.identity] = WorkshopImportItemState(
          entry: state.entry,
          installedVersion: state.installed?.receipt.version,
          unavailable: _workshopErrorLabel(code),
        );
        continue;
      }
      final installed = state.installed;
      out[item.identity] = WorkshopImportItemState(
        entry: state.entry,
        installedVersion: installed?.receipt.version,
        installedSameOrNewer: installed != null && !state.updateAvailable,
      );
    }
    return out;
  }

  @override
  Future<PluginStepOutcome> install(WorkshopEntry entry) async {
    try {
      final repo = await container.read(workshopRepositoryProvider.future);
      final installed = await repo.install(entry);
      unawaited(
        container
            .read(marketEngagementProvider.notifier)
            .reportInstall(workshopStatsTarget(entry.metadata.kind, entry.metadata.id))
            .catchError((Object _) {}),
      );
      try {
        await container.read(workshopPackageChangedProvider)(installed, removed: false);
      } on Object {
        // Keep the install outcome even if a live listener could not reload immediately.
      }
      unawaited(container.read(workshopCatalogProvider.notifier).reloadLocal());
      unawaited(container.read(workshopInstalledProvider.notifier).refresh());
      return const PluginStepOutcome.ok();
    } on WorkshopException catch (error) {
      return PluginStepOutcome.failed(_workshopErrorLabel(error.code));
    } on Object {
      return PluginStepOutcome.failed(appL10n.pluginsWorkshopInstallFailed);
    }
  }

  static String _workshopErrorLabel(String code) => switch (code) {
    'workshop_not_found' => appL10n.pluginsWorkshopNotFound,
    'workshop_version_withdrawn' || 'workshop_version_rewritten' => appL10n.workshopErrorWithdrawn,
    'workshop_min_app' || 'workshop_app_version_unknown' || 'workshop_app_too_old' => appL10n.workshopErrorMinApp,
    'workshop_companion_disabled' => appL10n.workshopErrorCompanionOff,
    'workshop_no_space' => appL10n.workshopErrorNoSpace,
    'workshop_runtime_missing' => appL10n.workshopErrorRuntimeMissing,
    'workshop_readers_busy' => appL10n.workshopErrorReadersBusy,
    'workshop_network' || 'workshop_download_unavailable' => appL10n.workshopErrorNetwork,
    'workshop_timeout' => appL10n.workshopErrorTimeout,
    'workshop_sha_mismatch' || 'workshop_size_mismatch' => appL10n.workshopErrorIntegrity,
    _ => appL10n.pluginsWorkshopInstallFailed,
  };
}

/// How Workshop steps resolve and install. Tests override it.
final workshopRunnerFactoryProvider = Provider<ImportWorkshopRunner Function(ProviderContainer)>(
  (ref) => DefaultWorkshopRunner.new,
);

/// GitHub token for Gist links, kept for this app session only.
class GistTokenController extends Notifier<String?> {
  @override
  String? build() => null;

  void set(String? token) => state = (token?.trim().isEmpty ?? true) ? null : token!.trim();
}

final gistTokenProvider = NotifierProvider<GistTokenController, String?>(GistTokenController.new);
