// Plugin composer docks (`composer.docks`) for `DockStack`: at most
// [NativeLimits.docksPinnedMax] (2) compact collapsible cards placed at the
// top of the dock deck so built-in `ActivityStrip` / `TodoDock` / `GoalDock`
// keep front-card priority. Shared by DSH and external-agent chat screens.

import 'package:dsh_client/dsh_client.dart' show DshGoScope;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../feel/feel.dart';
import '../../../l10n/l10n.dart';
import '../../../plugins/native/native_capabilities.dart';
import '../../../plugins/native/native_icons.dart';
import '../../../plugins/native/native_model.dart';
import '../../../plugins/native/native_state.dart';
import '../../../plugins/native/native_surface.dart';
import '../../../state/android_features.dart';
import '../../../state/hosts_state.dart';
import '../../chat/dock/dock_pill.dart';
import '../../chat/dsh_ui/dsh_ui_plugin_controls.dart' show DshUiControlButton;
import '../../common/expand_reveal.dart';
import '../../theme/app_icons.dart';
import '../../theme/theme.dart';
import '../view/plugin_view.dart';
import 'native_taps.dart';

/// Fixed [NativeLimits.docksPinnedMax] (2) slot widgets to prepend to
/// `DockStack.cards`. Fixed slots keep `DockStack` child indices stable while
/// empty slots measure to 0 height.
List<Widget> nativeDockSlots({
  required String? sessionId,
  String backend = 'dsh',
  bool visible = true,
}) => [
  for (var i = 0; i < NativeLimits.docksPinnedMax; i++)
    NativeDockSlot(
      key: ValueKey('native-dock-slot-$backend-$i'),
      index: i,
      sessionId: sessionId,
      backend: backend,
      visible: visible,
    ),
];

/// One slot in `DockStack` holding the [index]-th pinned plugin dock for
/// [backend], or 0 height when absent / hidden.
class NativeDockSlot extends ConsumerWidget {
  const NativeDockSlot({
    super.key,
    required this.index,
    required this.sessionId,
    this.backend = 'dsh',
    this.visible = true,
  });

  final int index;
  final String? sessionId;
  final String backend;
  final bool visible;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (!visible) return const DockSlot(child: null);
    final docks = ref.watch(nativeComposerDocksProvider(backend));
    if (index < 0 || index >= docks.length) return const DockSlot(child: null);
    final dock = docks[index];
    return DockSlot(
      key: ValueKey('native-dock|${dock.package}|${dock.id}'),
      child: _NativeDockCard(
        key: ValueKey('native-dock-card|${dock.package}|${dock.id}|$sessionId|$backend'),
        dock: dock,
        sessionId: sessionId,
        backend: backend,
      ),
    );
  }
}

class _NativeDockCard extends ConsumerStatefulWidget {
  const _NativeDockCard({
    super.key,
    required this.dock,
    required this.sessionId,
    required this.backend,
  });

  final NativeDock dock;
  final String? sessionId;
  final String backend;

  /// Upper bound on an expanded dock card's body so it never swallows the chat.
  static const maxBodyHeight = 180.0;

  @override
  ConsumerState<_NativeDockCard> createState() => _NativeDockCardState();
}

class _NativeDockCardState extends ConsumerState<_NativeDockCard> {
  late bool _expanded = !widget.dock.collapsible || !widget.dock.defaultCollapsed;

  NativeSurfaceKey get _surfaceKey => NativeSurfaceKey(
    package: widget.dock.package,
    surface: NativeSurface.composerDocks,
    id: widget.dock.id,
    scope: DshGoScope(sessionId: widget.sessionId, backend: widget.backend),
    live: widget.dock.live,
  );

  void _toggle() {
    if (!widget.dock.collapsible) return;
    Feel.tick();
    setState(() => _expanded = !_expanded);
  }

  @override
  Widget build(BuildContext context) {
    ref.watch(nativeCapabilityDiscoveryProvider);
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final dsh = DshColors.of(context);
    final dock = widget.dock;
    final key = _surfaceKey;
    final host = ref.watch(activeHostProvider);
    final title = ref.watch(nativePluginTitleProvider(dock.package));
    final pluginIcon = ref.watch(nativeContributionsProvider.select((c) => c.plugin(dock.package)?.icon));
    final glyph = nativeIcon(dock.icon ?? pluginIcon);
    final state = ref.watch(nativeSurfaceProvider(key));
    final showSource = title.trim().isNotEmpty && title.trim() != dock.title.trim();

    final header = Semantics(
      button: dock.collapsible,
      expanded: dock.collapsible ? _expanded : null,
      label: showSource ? '${dock.title} · ${l10n.plugslotsPluginSource(title)}' : dock.title,
      excludeSemantics: true,
      child: InkWell(
        key: ValueKey('native-dock-header-${dock.id}'),
        onTap: dock.collapsible ? _toggle : null,
        customBorder: const RoundedSuperellipseBorder(borderRadius: DockMetrics.shape),
        child: DockRow(
          leading: DockGlyph(
            child: glyph != null
                ? Icon(glyph, size: DockGlyph.iconSize, color: colors.onSurfaceVariant)
                : PluginMark(name: title, icon: dock.icon ?? pluginIcon),
          ),
          content: Row(
            children: [
              Flexible(
                child: Text(
                  dock.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: DockText.title(context),
                ),
              ),
              if (showSource) ...[
                const SizedBox(width: 6),
                Flexible(
                  child: Text(
                    title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: DockText.detail(context),
                  ),
                ),
              ],
            ],
          ),
          trailing: dock.collapsible
              ? DockGlyph(
                  child: AnimatedRotation(
                    turns: _expanded ? 0.5 : 0,
                    duration: AppMotion.of(context, AppMotion.standard),
                    curve: AppMotion.std,
                    child: Icon(AppIcons.collapse, size: DockGlyph.iconSize, color: dsh.textTertiary),
                  ),
                )
              : null,
        ),
      ),
    );

    final editableV2 = state.view is Map && (state.view as Map)['v'] == 2;
    final Widget body;
    if (state.hasView && (editableV2 || (!state.offline && state.failure == null))) {
      final bridge = ref.watch(nativeBridgeProvider);
      body = ConstrainedBox(
        constraints: const BoxConstraints(maxHeight: _NativeDockCard.maxBodyHeight),
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(12, 2, 12, 10),
          child: PluginView(
            key: ValueKey((host, key)),
            view: state.view,
            data: state.data,
            clock: ref.watch(nativeClockProvider),
            showTitle: false,
            imageResolver: (src) =>
                src.startsWith('asset:') && bridge != null ? bridge.asset(dock.package, src.substring(6)) : null,
            onAction: state.offline || state.failure != null || bridge == null
                ? null
                : (action) => runNativeTap(
                    context,
                    ref,
                    package: dock.package,
                    surface: NativeSurface.composerDocks,
                    id: dock.id,
                    scope: key.scope,
                    action: action.id,
                    value: action.args,
                    userGesture: action.source != PluginActionSource.change,
                    gestureAt: action.gestureAt,
                    target: key,
                    stillCurrent: () => mounted && _surfaceKey == key,
                  ),
          ),
        ),
      );
    } else if (state.loading) {
      body = const Padding(
        padding: EdgeInsets.symmetric(vertical: 12),
        child: Center(child: SizedBox.square(dimension: 16, child: CircularProgressIndicator(strokeWidth: 1.8))),
      );
    } else {
      body = Padding(
        padding: const EdgeInsets.fromLTRB(12, 0, 12, 10),
        child: Row(
          children: [
            Expanded(
              child: Text(
                state.offline ? l10n.plugslotsPanelOffline : nativeIssueText(state.failure ?? 'plugin-error'),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.bodySmall?.copyWith(color: dsh.textTertiary),
              ),
            ),
            const SizedBox(width: 8),
            DshUiControlButton(
              label: l10n.commonRetry,
              onPressed: () => ref.read(nativeSurfaceProvider(key).notifier).refresh(),
            ),
          ],
        ),
      );
    }

    return GlassSurface(
      tier: GlassTier.chrome,
      borderRadius: DockMetrics.shape,
      grouped: true,
      style: ref.watch(operatingSystemProvider) == 'android'
          ? DshSurfaces.of(context).chrome.copyWith(blurSigma: 0)
          : null,
      child: Material(
        type: MaterialType.transparency,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            header,
            ExpandReveal(open: _expanded, child: body),
          ],
        ),
      ),
    );
  }
}
