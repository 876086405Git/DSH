// 设置 › 插件 › 某插件, the plugin's native part: a switch per place it shows
// up, and one quiet status line — problems, the last view's size, the last tap's round trip — that opens the
// problems with their paths. Plugins without a native part get nothing here.

import 'package:dsh_client/dsh_client.dart' show DshGoPanel, PluginBundle;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../feel/feel.dart';
import '../../../l10n/l10n.dart';
import '../../../plugins/native/native_capabilities.dart';
import '../../../plugins/native/native_model.dart';
import '../../../plugins/native/native_state.dart';
import '../../../state/android_features.dart';
import '../../../state/hosts_state.dart';
import '../../common/empty_view.dart';
import '../../common/list_page_row.dart';
import '../../shell/page_frame.dart';
import '../../theme/app_icons.dart';
import '../canvas/canvas_view.dart' show NativeCanvasEntryCard;
import 'native_panel.dart';

/// `3.2 KB`, `860 B`.
String nativeBytes(int bytes) =>
    bytes < 1024 ? '$bytes B' : '${(bytes / 1024).toStringAsFixed(bytes < 10 * 1024 ? 1 : 0)} KB';

/// The plugin's problems: the bridge's (declaration) and this run's.
List<NativeIssue> nativeIssuesOf(NativePlugin plugin, NativeDiagnostics diagnostics) => [
  ...diagnostics.issues,
  ...plugin.issues,
];

IconData _surfaceIcon(NativeSurface surface) => switch (surface) {
  NativeSurface.composerActions => AppIcons.write,
  NativeSurface.messageActions => AppIcons.chat,
  NativeSurface.composerStrip => AppIcons.info,
  NativeSurface.panel => AppIcons.panel,
  NativeSurface.composerTools => AppIcons.add,
  NativeSurface.sessionActions => AppIcons.more,
  NativeSurface.turnNote => AppIcons.info,
  NativeSurface.settingsItems => AppIcons.settings,
  NativeSurface.chatHeaderActions => AppIcons.allFeatures,
  NativeSurface.emptyStateStarters => AppIcons.featured,
  NativeSurface.quickPanelEntries => AppIcons.sidebar,
  NativeSurface.drawerShortcuts => AppIcons.menu,
  NativeSurface.drawerSessionBadge => AppIcons.badgeEarned,
  NativeSurface.overviewCards => AppIcons.sessionDetails,
  NativeSurface.filesActions => AppIcons.files,
  NativeSurface.diffActions => AppIcons.diff,
  NativeSurface.artifactsActions => AppIcons.artifacts,
  NativeSurface.terminalToolbar => AppIcons.terminal,
  NativeSurface.composerCommands => AppIcons.command,
  NativeSurface.composerMentions => AppIcons.mention,
  NativeSurface.messageFences => AppIcons.code,
  NativeSurface.composerDocks => AppIcons.modes,
  NativeSurface.themes => AppIcons.theme,
  NativeSurface.canvases => AppIcons.browser,
};

String _pinLabel(L10n l10n, NativeSurface surface) => switch (surface) {
  NativeSurface.composerDocks => l10n.plugslotsDockPin,
  NativeSurface.chatHeaderActions => l10n.plugslotsHeaderPin,
  NativeSurface.drawerShortcuts => l10n.plugslotsDrawerPin,
  _ => surface.label,
};

/// The packages a bundle's native parts can sit in: its own, and each component's.
List<String> nativePackagesOf(PluginBundle bundle) => {
  bundle.name,
  for (final row in bundle.rows)
    if (row.moduleName.isNotEmpty) row.moduleName,
}.toList();

/// The panels and offline canvases [package] asked to show on its own detail page.
class NativePluginPanels extends ConsumerWidget {
  const NativePluginPanels({super.key, required this.package});

  final String package;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final panelsOn = ref.watch(nativeSurfaceOnProvider((package, NativeSurface.panel)));
    final canvasesOn = ref.watch(nativeSurfaceOnProvider((package, NativeSurface.canvases)));
    final panels = panelsOn
        ? ref.watch(
            nativeContributionsProvider.select(
              (c) => c.plugin(package)?.panels.where((p) => p.placement.contains(DshGoPanel.pluginPage)).toList(),
            ),
          )
        : null;
    final canvases = canvasesOn
        ? ref.watch(
            nativeContributionsProvider.select(
              (c) => c.plugin(package)?.canvases.where((x) => x.placement.contains(DshGoPanel.pluginPage)).toList(),
            ),
          )
        : null;
    if ((panels == null || panels.isEmpty) && (canvases == null || canvases.isEmpty)) {
      return const SizedBox.shrink();
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (panels != null)
          for (final panel in panels)
            Padding(
              key: ValueKey('plugin-page-panel|$package|${panel.id}'),
              padding: const EdgeInsets.only(top: 12),
              child: NativePanelView(panel: panel),
            ),
        if (canvases != null)
          for (final canvas in canvases)
            Padding(
              key: ValueKey('plugin-page-canvas|$package|${canvas.id}'),
              padding: const EdgeInsets.only(top: 12),
              child: NativeCanvasEntryCard(canvas: canvas),
            ),
      ],
    );
  }
}

/// The rows in the plugin's sheet; nothing for a plugin without a native
/// part.
class NativePluginSection extends ConsumerWidget {
  const NativePluginSection({super.key, required this.package, this.named = false});

  final String package;

  /// A component on its bundle's page: says whose it is, or two of these would read the same.
  final bool named;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final plugin = ref.watch(nativeContributionsProvider.select((c) => c.plugin(package)));
    if (plugin == null) return const SizedBox.shrink();
    final diagnostics = ref.watch(nativePluginDiagnosticsProvider(package));
    final issues = nativeIssuesOf(plugin, diagnostics);
    final host = ref.watch(activeHostProvider);
    final stats = [
      if (diagnostics.lastViewBytes case final bytes?) l10n.plugslotsViewSize(nativeBytes(bytes)),
      if (diagnostics.lastInvoke case final elapsed?) l10n.plugslotsInvokeMs(elapsed.inMilliseconds),
    ];
    final String status;
    if (!plugin.native) {
      status = nativeIssueText(plugin.state);
    } else if (issues.isNotEmpty) {
      status = l10n.plugslotsIssueCount(issues.length);
    } else {
      status = l10n.plugslotsAllGood;
    }
    return Padding(
      padding: const EdgeInsets.only(top: 16),
      child: ListPageCard(
        margin: EdgeInsets.zero,
        children: [
          for (final surface in NativeSurface.values)
            if (plugin.declared.contains(surface)) ...[
              Builder(
                builder: (context) {
                  final on = ref.watch(nativeSurfaceOnProvider((package, surface)));
                  void set(bool value) =>
                      ref.read(nativeSurfacePrefsProvider.notifier).set(host, package, surface, value);
                  return MergeSemantics(
                    child: ListPageRow(
                      key: ValueKey('native-switch-${surface.wire}'),
                      icon: _surfaceIcon(surface),
                      title: surface.label,
                      onTap: () => set(!on),
                      trailing: Switch.adaptive(value: on, onChanged: feelToggle(set)),
                    ),
                  );
                },
              ),
              if (surface.pinnable && ref.watch(nativeSurfaceOnProvider((package, surface))))
                Builder(
                  builder: (context) {
                    final pinned = ref.watch(nativeSurfacePinnedProvider((package, surface)));
                    Future<void> togglePin(bool value) async {
                      final ok = await ref
                          .read(nativeSurfacePinsProvider.notifier)
                          .setPinned(host, package, surface, value);
                      if (!ok && context.mounted) {
                        ScaffoldMessenger.maybeOf(context)
                          ?..hideCurrentSnackBar()
                          ..showSnackBar(SnackBar(content: Text(l10n.plugslotsPinLimit(surface.maxPins))));
                      }
                    }

                    return MergeSemantics(
                      child: ListPageRow(
                        key: ValueKey('native-pin-${surface.wire}'),
                        icon: pinned ? AppIcons.pinActive : AppIcons.pin,
                        title: _pinLabel(l10n, surface),
                        onTap: () => togglePin(!pinned),
                        trailing: Switch.adaptive(value: pinned, onChanged: feelToggle(togglePin)),
                      ),
                    );
                  },
                ),
            ],
          // Explicit per-plugin opt-in for beforeSend hooks (default OFF).
          if (plugin.native && plugin.capabilities.contains('before-send'))
            Builder(
              builder: (context) {
                final allowed = ref.watch(nativeBeforeSendAllowedProvider(package));
                void set(bool value) =>
                    ref.read(nativeBeforeSendConsentProvider.notifier).setAllowed(host, package, value);
                return MergeSemantics(
                  child: ListPageRow(
                    key: const ValueKey('native-switch-before-send'),
                    icon: AppIcons.securityWarning,
                    title: l10n.plugslotsBeforeSendSwitch,
                    subtitle: l10n.plugslotsBeforeSendSubtitle,
                    subtitleMaxLines: 2,
                    onTap: () => set(!allowed),
                    trailing: Switch.adaptive(value: allowed, onChanged: feelToggle(set)),
                  ),
                );
              },
            ),
          // v1.2: whether it may hear the person speak (asked on first use).
          if (plugin.native && plugin.capabilities.contains('voice'))
            Builder(
              builder: (context) {
                final on = ref.watch(nativeVoiceConsentProvider)[NativeVoiceConsents.keyOf(host, package)] == true;
                // HarmonyOS says whether it can listen at all: no dead switch where it can't.
                final cannot =
                    ref.watch(operatingSystemProvider) == 'ohos' &&
                    !(ref.watch(nativePlatformFeaturesProvider).value?.contains('voice') ?? true);
                void set(bool value) => ref.read(nativeVoiceConsentProvider.notifier).set(host, package, value);
                return MergeSemantics(
                  child: ListPageRow(
                    key: const ValueKey('native-switch-voice'),
                    icon: AppIcons.voice,
                    title: l10n.plugslotsVoiceSwitch,
                    subtitle: cannot ? l10n.harmonyPluginVoiceUnavailable : null,
                    onTap: cannot ? null : () => set(!on),
                    trailing: Switch.adaptive(value: on && !cannot, onChanged: feelToggle(cannot ? null : set)),
                  ),
                );
              },
            ),
          ListPageRow(
            key: const ValueKey('native-status'),
            icon: AppIcons.diagnostics,
            title: named
                ? '${ref.watch(nativePluginTitleProvider(package))} · ${l10n.plugslotsNativeUi}'
                : l10n.plugslotsNativeUi,
            subtitle: stats.isEmpty ? null : stats.join(' · '),
            value: status,
            chevron: true,
            onTap: () =>
                Navigator.of(context)
                    .push(MaterialPageRoute<void>(builder: (_) => NativePluginIssuesPage(package: package))),
          ),
        ],
      ),
    );
  }
}

/// The problems, each with where it is.
class NativePluginIssuesPage extends ConsumerWidget {
  const NativePluginIssuesPage({super.key, required this.package});

  final String package;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final plugin = ref.watch(nativeContributionsProvider.select((c) => c.plugin(package)));
    final diagnostics = ref.watch(nativePluginDiagnosticsProvider(package));
    final issues = plugin == null ? diagnostics.issues : nativeIssuesOf(plugin, diagnostics);
    return AppPage.list(
      title: l10n.plugslotsNativeUi,
      children: [
        if (diagnostics.lastViewBytes != null || diagnostics.lastInvoke != null) ...[
          ListPageCard(
            children: [
              if (diagnostics.lastViewBytes case final bytes?)
                ListPageRow(title: l10n.plugslotsLastView, value: nativeBytes(bytes)),
              if (diagnostics.lastInvoke case final elapsed?)
                ListPageRow(title: l10n.plugslotsLastInvoke, value: '${elapsed.inMilliseconds} ms'),
            ],
          ),
          const SizedBox(height: 24),
        ],
        if (issues.isEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 48),
            child: EmptyView(icon: AppIcons.success, title: l10n.plugslotsNoProblems),
          )
        else
          ListPageCard(
            title: l10n.plugslotsProblems,
            children: [
              for (final issue in issues)
                ListPageRow(
                  icon: issue.error ? AppIcons.error : AppIcons.warning,
                  title: issue.message,
                  titleMaxLines: 2,
                  subtitle: issue.pointer.isEmpty ? null : issue.pointer,
                  subtitleMaxLines: 2,
                ),
            ],
          ),
      ],
    );
  }
}
