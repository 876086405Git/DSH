import 'dart:async';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../feel/feel.dart';
import '../../l10n/l10n.dart';
import '../../plugins/native/native_state.dart';
import '../../runtime/runtime_state.dart';
import '../../share_code/guest_fs.dart';
import '../../state/android_features.dart';
import '../../state/hosts_state.dart';
import '../../state/market_stats.dart';
import '../../state/plugins/local_plugin_archive.dart';
import '../../state/plugins_state.dart';
import '../common/app_dialog.dart';
import '../common/ask_ai.dart';
import '../common/brief_notice.dart';
import '../common/segmented_pill.dart';
import '../features/feature_kit.dart';
import '../shell/page_frame.dart';
import '../theme/app_icons.dart';
import 'installed_tab.dart';
import 'market_disclaimer.dart';
import 'market_tab.dart';
import 'plugin_actions.dart';

enum PluginsTab { installed, market }

/// 插件: what is installed on the active host (switch, remove) and the
/// market (DSH Go's official market and community format-1 indexes) to install from.
///
/// Installs go to the host picked in the host switcher, into the `web`
/// profile its `dsh web` runs with. Over the relay only switching works;
/// installs show the command to run on that computer.
class PluginsScreen extends ConsumerStatefulWidget {
  const PluginsScreen({super.key, this.initialTab = PluginsTab.installed});

  final PluginsTab initialTab;

  @override
  ConsumerState<PluginsScreen> createState() => _PluginsScreenState();
}

class _PluginsScreenState extends ConsumerState<PluginsScreen> {
  PluginsTab _tab = PluginsTab.installed;
  bool _refreshing = false;
  bool _importing = false;

  @override
  void initState() {
    super.initState();
    if (widget.initialTab == PluginsTab.market) {
      if (ref.read(marketDisclaimerProvider).value == true) {
        _tab = PluginsTab.market;
      } else {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) unawaited(_selectTab(PluginsTab.market));
        });
      }
    }
    // A list read earlier (the chat page keeps it) may miss what was added
    // since, in the terminal or by the agent: read it again, quietly.
    if (ref.read(installedPluginsProvider).hasValue) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        rereadNativeContributions(ref);
        unawaited(ref.read(installedPluginsProvider.notifier).refresh().catchError((Object _) {}));
      });
    }
  }

  Future<void> _selectTab(PluginsTab tab) async {
    if (tab == PluginsTab.market && ref.read(marketDisclaimerProvider).value != true) {
      if (!await ref.read(marketDisclaimerProvider.notifier).confirm(context)) return;
    }
    if (mounted && _tab != tab) setState(() => _tab = tab);
  }

  Future<void> _refresh() async {
    if (_refreshing) return;
    final messenger = ScaffoldMessenger.maybeOf(context);
    setState(() => _refreshing = true);
    try {
      if (_tab == PluginsTab.installed) {
        // Installed entries use the official catalog for update and withdrawal notices.
        ref.invalidate(officialMarketProvider);
        rereadNativeContributions(ref);
        await ref.read(installedPluginsProvider.notifier).refresh();
      } else {
        final view = ref.read(marketBrowseProvider).view;
        ref.invalidate(officialMarketProvider);
        ref.invalidate(marketStatsProvider);
        if (view == MarketView.official) {
          // Only refresh the active official view; don't fetch or block on
          // multi-megabyte community mirrors while browsing DSH Go Market.
          await ref.read(officialMarketProvider.future);
        } else {
          // Refresh the active community source and let official overlays
          // refresh asynchronously via marketAllProvider without blocking here.
          ref.invalidate(marketCatalogProvider);
          await ref.read(marketCatalogProvider.future);
        }
      }
    } on Object catch (error) {
      final text = error is MarketFetchException ? error.message : describePluginError(error).message;
      messenger?.showSnackBar(SnackBar(content: Text(appL10n.pluginsRefreshFailure(text))));
    } finally {
      if (mounted) setState(() => _refreshing = false);
    }
  }

  Future<void> _importLocal(PluginHost host) async {
    if (_importing) return;
    final l10n = context.l10n;
    final messenger = ScaffoldMessenger.maybeOf(context);
    final mux = host.client.mux;
    final generation = mux.generation;
    final ready = mux.lastReadyGenerationNumber;
    final direct = ref.read(localRuntimeProvider).status.directEngineActive;
    bool currentHost() =>
        mounted &&
        identical(host, ref.read(pluginHostProvider)) &&
        mux.generation == generation &&
        mux.lastReadyGenerationNumber == ready &&
        ref.read(localRuntimeProvider).status.directEngineActive == direct;

    setState(() => _importing = true);
    LocalPluginArchive? archive;
    var keep = false;
    try {
      final file = (await FilePicker.pickFiles()).firstOrNull;
      if (file == null || !mounted) return;
      if (!currentHost()) {
        messenger?.showBriefNotice(l10n.pluginsOperationHostChanged);
        return;
      }
      final path = file.path;
      if (!file.name.toLowerCase().endsWith('.tgz')) throw LocalPluginArchiveProblem.invalid;
      final guest = await GuestFs.local();
      if (path == null || guest == null) throw const FileSystemException('Plugin archive unavailable');
      final staged = await LocalPluginArchive.stage(File(path), guest);
      archive = staged;
      if (!mounted) return;
      if (!currentHost()) {
        messenger?.showBriefNotice(l10n.pluginsOperationHostChanged);
        return;
      }
      final confirmed = await showAppDialog<bool>(
        context: context,
        builder: (dialog) => AlertDialog(
          title: Text(l10n.pluginsImportLocal),
          scrollable: true,
          content: Text(l10n.pluginsImportLocalConfirm(staged.name, staged.version)),
          actions: [
            TextButton(onPressed: () => Navigator.pop(dialog, false), child: Text(l10n.commonCancel)),
            FilledButton(onPressed: () => Navigator.pop(dialog, true), child: Text(l10n.commonInstall)),
          ],
        ),
      );
      if (confirmed != true || !mounted) return;
      if (!currentHost()) {
        messenger?.showBriefNotice(l10n.pluginsOperationHostChanged);
        return;
      }
      final spec = staged.specFor(direct: direct);
      final job = await runPluginInstall(
        context,
        PluginInstallRequest(name: staged.name, spec: spec, localArchive: true),
      );
      keep =
          job.request.spec == spec &&
          (job.result?.succeeded == true ||
              job.result?.bundle != null ||
              job.failure?.canApproveBuilds == true ||
              job.failure?.kind == PluginFailureKind.resultUnknown);
    } on Object catch (error) {
      if (mounted) {
        messenger?.showBriefNotice(switch (error) {
          LocalPluginArchiveProblem.invalid => l10n.pluginsImportLocalInvalid,
          LocalPluginArchiveProblem.tooLarge => l10n.pluginsImportLocalTooLarge,
          _ => l10n.pluginsImportLocalReadFailed,
        });
      }
    } finally {
      try {
        if (!keep) await archive?.discard();
      } on FileSystemException {
        messenger?.showBriefNotice(l10n.pluginsImportLocalReadFailed);
      } finally {
        if (mounted) setState(() => _importing = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final host = ref.watch(pluginHostProvider);
    // Engine plugins changed (contributions say so): the list follows.
    ref.listen(nativePluginsSyncProvider, (_, _) {});
    final scroll = ScrollConfiguration.of(context);
    // Pull down to read again, however short the list.
    return ScrollConfiguration(
      behavior: scroll.copyWith(physics: AlwaysScrollableScrollPhysics(parent: scroll.getScrollPhysics(context))),
      child: RefreshIndicator(
        onRefresh: feelRefresh(_refresh),
        edgeOffset: MediaQuery.paddingOf(context).top + 56,
        child: _page(context, l10n, host),
      ),
    );
  }

  Widget _page(BuildContext context, L10n l10n, PluginHost? host) {
    final importHost =
        _tab == PluginsTab.installed &&
            ref.watch(operatingSystemProvider) == 'android' &&
            (host?.isLocal ?? false) &&
            (host?.canInstall ?? false)
        ? host
        : null;
    return AppPage(
      title: l10n.pluginsTitle,
      subtitle: Text(_subtitle(host)),
      actions: [
        const AskAiButton(AskAiTopic.plugins),
        GlassIconButton(
          icon: AppIcons.refresh,
          tooltip: l10n.pluginsRefresh,
          onPressed: _refreshing ? null : () => unawaited(_refresh()),
        ),
      ],
      slivers: [
        SliverToBoxAdapter(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
            child: SegmentedPill<PluginsTab>(
              segments: [
                PillSegment(PluginsTab.installed, l10n.commonInstalled),
                PillSegment(PluginsTab.market, l10n.pluginsMarketTitle),
              ],
              selected: _tab,
              onChanged: (t) => unawaited(_selectTab(t)),
            ),
          ),
        ),
        if (importHost != null)
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
              child: Align(
                alignment: AlignmentDirectional.centerStart,
                child: TextButton.icon(
                  onPressed: _importing ? null : () => unawaited(_importLocal(importHost)),
                  icon: const Icon(AppIcons.folderOpen, size: 18),
                  label: Text(_importing ? l10n.pluginsInstalling : l10n.pluginsImportLocal),
                ),
              ),
            ),
          ),
        switch (_tab) {
          PluginsTab.installed when host == null && ref.watch(pluginListViewProvider).value == null =>
            const SliverToBoxAdapter(child: _NotConnected()),
          PluginsTab.installed => InstalledPluginsSliver(onBrowse: () => unawaited(_selectTab(PluginsTab.market))),
          PluginsTab.market => const MarketSliver(),
        },
      ],
    );
  }

  static String _subtitle(PluginHost? host) {
    if (host == null) return appL10n.pluginsConnectToManage;
    if (host.safeMode) return appL10n.pluginsSafeModeOperationsBlocked;
    if (host.installRefused) return appL10n.marketInstallRefused;
    if (!host.canInstall) return appL10n.pluginsRelayToggleOnly(host.label);
    return host.kind == HostKind.local ? appL10n.pluginsInstallThisPhone : appL10n.pluginsInstallHost(host.label);
  }
}

class _NotConnected extends StatelessWidget {
  const _NotConnected();

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    return EmptyView(
      icon: AppIcons.disconnected,
      title: l10n.commonEngineUnreachable,
      message: l10n.pluginsOfflineDescription,
      padding: EdgeInsets.fromLTRB(32, 24, 32, 8),
    );
  }
}

/// A failure with one retry, shared by both tabs.
class PluginsErrorCard extends StatelessWidget {
  const PluginsErrorCard({super.key, required this.title, required this.message, required this.onRetry});

  final String title;
  final String message;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    return EmptyView(
      icon: AppIcons.error,
      title: title,
      message: message,
      actionLabel: l10n.commonRetry,
      onAction: onRetry,
      padding: const EdgeInsets.fromLTRB(32, 24, 32, 8),
    );
  }
}

/// Loading: a small quiet ring with one line.
class PluginsLoading extends StatelessWidget {
  const PluginsLoading(this.text, {super.key});

  final String text;

  @override
  Widget build(BuildContext context) => QuietSpinner(label: text);
}
