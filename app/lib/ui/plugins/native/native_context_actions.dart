// Context-bound native plugin seams for NA v1.5:
// - `overview.cards`: compact, error-isolated declarative cards inside conversation overview;
// - `files.actions`, `artifacts.actions`, `diff.actions`: context-menu groups with extension
//   filtering, extended `DshGoScope` (`path`/`artifactId`/`hunk`/`backend`), and bounded diff
//   context (<= 16 KiB UTF-8) for plugins declaring `wants: ["diff"]`.

import 'dart:async';

import 'package:dsh_client/dsh_client.dart' show DshGoScope;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../feel/feel.dart';
import '../../../l10n/l10n.dart';
import '../../../plugins/native/native_capabilities.dart';
import '../../../plugins/native/native_model.dart';
import '../../../plugins/native/native_state.dart';
import '../../../plugins/native/native_surface.dart';
import '../../../state/artifacts.dart' show Artifact;
import '../../../state/hosts_state.dart';
import '../../chat/dsh_ui/dsh_ui_plugin_controls.dart' show DshUiControlButton;
import '../../chat/turn_summary.dart' show DiffHunk, FileChange;
import '../../common/app_sheet.dart' show SheetGroup, groupTitleStyle, showAppSheet;
import '../../settings/settings_widgets.dart' show SettingsTile;
import '../../theme/app_icons.dart';
import '../../theme/theme.dart';
import '../view/plugin_view.dart';
import 'native_taps.dart';

/// Maximum UTF-8 bytes forwarded in `context.diff` for `diff.actions`.
const int nativeDiffContextMaxBytes = 16 * 1024;

/// Height budget per overview card body so no single plugin card dominates the overview list.
const double _overviewCardMaxHeight = 240;

/// Stable synthetic artifact identifier (`${seq ?? turn}:$path`) for `artifacts.actions`.
String nativeArtifactId(Artifact artifact) => '${artifact.seq ?? artifact.turn}:${artifact.path}';

/// Normalizes [path] relative to [root] when it sits inside the workspace root.
String nativeRelativeWorkspacePath(String? root, String path) {
  if (root == null || root.isEmpty) return path;
  final trimmed = root.endsWith('/') && root.length > 1 ? root.substring(0, root.length - 1) : root;
  if (path == trimmed) return '';
  if (path.startsWith('$trimmed/')) return path.substring(trimmed.length + 1);
  return path;
}

/// Filters [actions] against [path]'s extension; directories only match actions with no extension filter.
List<NativeAction> filterNativeActionsForPath(
  List<NativeAction> actions,
  String path, {
  bool isDirectory = false,
}) => [
  for (final action in actions)
    if (isDirectory ? action.extensions.isEmpty : action.matchesExtension(path)) action,
];

/// Compact hunk locator for `DshGoScope.hunk` (`oldStart:oldCount,newStart:newCount`).
String nativeDiffHunkScope(DiffHunk hunk, {int? index}) {
  if (hunk.oldStart != null || hunk.newStart != null) {
    final oldStart = hunk.oldCount == 0 ? 0 : (hunk.oldStart ?? 1);
    final newStart = hunk.newCount == 0 ? 0 : (hunk.newStart ?? 1);
    return '$oldStart:${hunk.oldCount},$newStart:${hunk.newCount}';
  }
  return index == null ? 'edit:${hunk.edit}' : 'edit:${hunk.edit}#${index + 1}';
}

/// Truncates [diff] cleanly on UTF-8 rune boundaries to at most [nativeDiffContextMaxBytes].
String capNativeDiffContext(String diff) {
  if (diff.isEmpty) return '';
  if (diff.length * 3 <= nativeDiffContextMaxBytes) return diff;
  final runes = diff.runes.toList();
  var bytes = 0;
  var end = 0;
  for (; end < runes.length; end++) {
    final r = runes[end];
    bytes += r < 0x80 ? 1 : (r < 0x800 ? 2 : (r < 0x10000 ? 3 : 4));
    if (bytes > nativeDiffContextMaxBytes) break;
  }
  return String.fromCharCodes(runes.take(end));
}

/// Builds a unified diff snippet for a single [hunk] inside [file], capped to 16 KiB UTF-8.
String nativeDiffHunkPatch(FileChange file, DiffHunk hunk) {
  final shown = file.shownPath;
  final oldCount = hunk.oldCount;
  final newCount = hunk.newCount;
  final oldStart = oldCount == 0 ? 0 : (hunk.oldStart ?? 1);
  final newStart = newCount == 0 ? 0 : (hunk.newStart ?? 1);
  final out = StringBuffer()
    ..writeln(file.created ? '--- /dev/null' : '--- a/$shown')
    ..writeln('+++ b/$shown')
    ..writeln('@@ -$oldStart,$oldCount +$newStart,$newCount @@');
  for (final line in hunk.lines) {
    out.writeln(line.text);
  }
  return capNativeDiffContext(out.toString());
}

/// Surface key for one `overview.cards` instance in [scope].
NativeSurfaceKey nativeOverviewCardKey(NativeOverviewCard card, DshGoScope scope) => NativeSurfaceKey(
  package: card.package,
  surface: NativeSurface.overviewCards,
  id: card.id,
  scope: scope,
  live: card.live,
);

// ── Overview cards ───────────────────────────────────────────────────────────

/// Renders all enabled `overview.cards` for [sessionId] and [backend] (at most
/// [NativeLimits.overviewCardsTotal]). Each card isolates its own loading,
/// error, and view failures.
class NativeOverviewCards extends ConsumerWidget {
  const NativeOverviewCards({super.key, required this.sessionId, this.backend = 'dsh'});

  final String sessionId;
  final String backend;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final cards = ref.watch(nativeOverviewCardsProvider(backend));
    if (cards.isEmpty) return const SizedBox.shrink();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        for (final card in cards)
          _NativeOverviewCardTile(
            key: ValueKey('overview-card|${card.package}|${card.id}'),
            card: card,
            sessionId: sessionId,
            backend: backend,
          ),
      ],
    );
  }
}

class _NativeOverviewCardTile extends ConsumerWidget {
  const _NativeOverviewCardTile({
    super.key,
    required this.card,
    required this.sessionId,
    required this.backend,
  });

  final NativeOverviewCard card;
  final String sessionId;
  final String backend;

  NativeSurfaceKey get surfaceKey =>
      nativeOverviewCardKey(card, DshGoScope(sessionId: sessionId, backend: backend));

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    ref.watch(nativeCapabilityDiscoveryProvider);
    final l10n = context.l10n;
    final key = surfaceKey;
    final host = ref.watch(activeHostProvider);
    final state = ref.watch(nativeSurfaceProvider(key));
    final pluginTitle = ref.watch(nativePluginTitleProvider(card.package));
    final pluginIcon = ref.watch(nativeContributionsProvider.select((c) => c.plugin(card.package)?.icon));
    final heading = (state.title ?? card.title).trim();

    final editableV2 = state.view is Map && (state.view as Map)['v'] == 2;
    final Widget body;
    if (state.hasView && (editableV2 || (!state.offline && state.failure == null))) {
      final bridge = ref.watch(nativeBridgeProvider);
      final view = PluginView(
        key: ValueKey((host, key)),
        view: state.view,
        data: state.data,
        budget: PluginViewBudget.panel,
        clock: ref.watch(nativeClockProvider),
        showTitle: false,
        imageResolver: (src) =>
            src.startsWith('asset:') && bridge != null ? bridge.asset(card.package, src.substring(6)) : null,
        onAction: state.offline || state.failure != null || bridge == null
            ? null
            : (action) => runNativeTap(
                context,
                ref,
                package: card.package,
                surface: NativeSurface.overviewCards,
                id: card.id,
                scope: key.scope,
                action: action.id,
                value: action.args,
                userGesture: action.source != PluginActionSource.change,
                gestureAt: action.gestureAt,
                target: key,
                stillCurrent: () {
                  if (!context.mounted) return false;
                  final current = context.widget;
                  return current is _NativeOverviewCardTile && current.surfaceKey == key;
                },
              ),
      );
      final content = !editableV2
          ? view
          : Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              mainAxisSize: MainAxisSize.min,
              children: [
                if (state.offline || state.failure != null) ...[
                  Text(
                    state.offline ? l10n.plugslotsPanelOffline : nativeIssueText(state.failure!),
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                  const SizedBox(height: 8),
                  DshUiControlButton(
                    label: l10n.commonRetry,
                    onPressed: () => ref.read(nativeSurfaceProvider(key).notifier).refresh(),
                  ),
                  const SizedBox(height: 12),
                ],
                view,
              ],
            );
      body = ConstrainedBox(
        constraints: const BoxConstraints(maxHeight: _overviewCardMaxHeight),
        child: SingleChildScrollView(child: content),
      );
    } else if (state.loading) {
      body = const SizedBox(
        height: 48,
        child: Center(child: SizedBox.square(dimension: 18, child: CircularProgressIndicator(strokeWidth: 2))),
      );
    } else {
      final dsh = DshColors.of(context);
      body = Row(
        children: [
          Icon(AppIcons.plugin, size: 18, color: dsh.textTertiary),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              state.offline ? l10n.plugslotsPanelOffline : nativeIssueText(state.failure ?? 'plugin-error'),
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: Theme.of(context).textTheme.bodySmall?.copyWith(color: dsh.textTertiary),
            ),
          ),
          TextButton(
            key: ValueKey('overview-card-retry|${card.package}|${card.id}'),
            onPressed: () => ref.read(nativeSurfaceProvider(key).notifier).refresh(),
            child: Text(l10n.commonRetry),
          ),
        ],
      );
    }

    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          if (heading.isNotEmpty) ...[
            Padding(
              padding: const EdgeInsets.fromLTRB(8, 4, 6, 4),
              child: Text(heading, maxLines: 1, overflow: TextOverflow.ellipsis, style: groupTitleStyle(context)),
            ),
            const SizedBox(height: 2),
          ],
          PluginFrame(pluginName: pluginTitle, icon: card.icon ?? pluginIcon, child: body),
        ],
      ),
    );
  }
}

// ── Context menu groups (files / artifacts / diff) ───────────────────────────

/// Renders plugin action groups inside an existing bottom sheet for
/// [NativeSurface.filesActions], [NativeSurface.artifactsActions], or
/// [NativeSurface.diffActions], filtered by [pathForFilter] extensions.
class NativeContextActionGroups extends ConsumerWidget {
  const NativeContextActionGroups({
    super.key,
    required this.surface,
    required this.scope,
    required this.pathForFilter,
    required this.hostContext,
    required this.hostRef,
    this.isDirectory = false,
    this.diff,
    this.onBeforeRun,
  });

  final NativeSurface surface;
  final DshGoScope scope;
  final String pathForFilter;
  final BuildContext hostContext;
  final WidgetRef hostRef;
  final bool isDirectory;
  final String? diff;
  final VoidCallback? onBeforeRun;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final backend = scope.backend ?? 'dsh';
    final all = switch (surface) {
      NativeSurface.filesActions => ref.watch(nativeFilesActionsProvider(backend)),
      NativeSurface.artifactsActions => ref.watch(nativeArtifactsActionsProvider(backend)),
      NativeSurface.diffActions => ref.watch(nativeDiffActionsProvider(backend)),
      _ => const <NativeAction>[],
    };
    final matching = filterNativeActionsForPath(all, pathForFilter, isDirectory: isDirectory);
    if (matching.isEmpty) return const SizedBox.shrink();

    final grouped = <String, List<NativeAction>>{};
    for (final action in matching) {
      (grouped[action.package] ??= []).add(action);
    }

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final MapEntry(key: pkg, value: actions) in grouped.entries)
          SheetGroup(
            title: ref.watch(nativePluginTitleProvider(pkg)),
            children: [
              for (final action in actions) _tile(context, ref, action),
            ],
          ),
      ],
    );
  }

  Widget _tile(BuildContext context, WidgetRef ref, NativeAction action) {
    final work = action.effects.isEmpty
        ? ref.watch(
            nativeWorkOfProvider(
              nativeControlKey(
                action.package,
                action.surface,
                action.id,
                messageId: scope.messageId,
                sessionId: scope.sessionId,
              ),
            ),
          )
        : null;
    final busy = work != null;
    return SettingsTile(
      key: ValueKey('context-action|${action.surface.wire}|${action.package}|${action.id}'),
      icon: action.icon ?? AppIcons.plugin,
      tinted: false,
      title: action.label,
      subtitle: busy ? (work.label ?? context.l10n.plugslotsWorking) : action.subtitle,
      chevron: false,
      trailing: busy ? const SizedBox.square(dimension: 16, child: CircularProgressIndicator(strokeWidth: 1.8)) : null,
      onTap: busy
          ? null
          : () {
              onBeforeRun?.call();
              if (!hostContext.mounted || !hostRef.context.mounted) return;
              unawaited(
                runNativeAction(
                  hostContext,
                  hostRef,
                  action,
                  scope: scope,
                  diff: diff,
                ),
              );
            },
    );
  }
}

/// Opens a sheet listing matching `diff.actions` for either the whole [file]
/// or one specific [hunk], forwarding bounded unified diff text (<= 16 KiB UTF-8)
/// to plugins that declare `wants: ["diff"]`.
Future<void> showNativeDiffActionsSheet(
  BuildContext context,
  WidgetRef ref, {
  required FileChange file,
  DiffHunk? hunk,
  int? hunkIndex,
  String? hunkLabel,
  String? sessionId,
  String backend = 'dsh',
}) {
  final scope = DshGoScope(
    sessionId: sessionId,
    path: file.path,
    hunk: hunk == null ? null : nativeDiffHunkScope(hunk, index: hunkIndex),
    backend: backend,
  );
  final diffText = hunk == null ? capNativeDiffContext(file.patch) : nativeDiffHunkPatch(file, hunk);
  Feel.tick();
  return showAppSheet<void>(
    context,
    isScrollControlled: true,
    builder: (sheet) {
      final theme = Theme.of(sheet);
      final dsh = DshColors.of(sheet);
      final label = hunkLabel?.trim();
      return SafeArea(
        top: false,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(24, 0, 24, 10),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      label != null && label.isNotEmpty ? '${file.fileName} · $label' : file.fileName,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.titleMedium,
                    ),
                    const SizedBox(height: 4),
                    Text(
                      file.shownPath,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: AppType.mono(size: 12, height: 1.4, color: dsh.textTertiary),
                    ),
                  ],
                ),
              ),
              NativeContextActionGroups(
                surface: NativeSurface.diffActions,
                scope: scope,
                pathForFilter: file.path,
                diff: diffText,
                hostContext: context,
                hostRef: ref,
                onBeforeRun: () => Navigator.pop(sheet),
              ),
              const SizedBox(height: 12),
            ],
          ),
        ),
      );
    },
  );
}
