// 对话详情 › 插件 (docs/design/plugin-seams.md): the conversation's plugin tabs
// (`sidebar.right.pane.tab`) and plugin views (`conversation.view`). One fills
// the page under its name; several are a list, each opening a page of its own.

import 'dart:async';

import 'package:dsh_client/dsh_client.dart' show DshGoPanel;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../l10n/l10n.dart';
import '../../../plugins/native/native_icons.dart';
import '../../../plugins/native/native_model.dart';
import '../../../plugins/native/native_state.dart';
import '../../../plugins/seams/seams.dart';
import '../../../state/plugins_state.dart';
import '../../common/app_sheet.dart' show groupTitleStyle;
import '../../common/list_page_row.dart';
import '../../theme/app_icons.dart';
import '../canvas/canvas_view.dart' show NativeCanvasView;
import '../native/native_taps.dart' show openNativeCanvas;
import 'plugin_seat_page.dart';
import 'seat_links.dart';

/// Offline plugin canvases mounted in 对话详情 › 插件 (`placement: "session.tab"`).
final sessionNativeCanvasesProvider = Provider.autoDispose<List<NativeCanvas>>(
  (ref) => [
    for (final c in ref.watch(nativeCanvasesProvider('dsh')))
      if (c.placement.contains(DshGoPanel.sessionTab)) c,
  ],
);

class _NativeCanvasSeatAdapter implements NativeSlotAdapter {
  const _NativeCanvasSeatAdapter(this.canvas);

  final NativeCanvas canvas;

  @override
  String get id => 'dsh-go-canvas:${canvas.package}:${canvas.id}';

  @override
  Set<String> get slots => const {Slots.rightPaneTab};

  @override
  bool canRender(SlotOccupant o, PluginClientInfo info) => o.cell == 'dsh-go-canvas:${canvas.id}';

  @override
  NativeCoverage coverage(SlotOccupant o) => NativeCoverage.full;

  @override
  Widget build(BuildContext context, SeatContext seat, SlotOccupant o) =>
      NativeCanvasView(canvas: canvas, sessionId: seat.sessionId, embedded: true);
}

/// The detail tab and its contents share one plan: the conversation's plugin
/// tabs (including offline `session.tab` canvases), then its plugin views.
/// Without conversation tabs, global panels remain alongside those views; they
/// keep their root scope even though this entry lives inside a conversation.
final sessionPluginPlanProvider = Provider.autoDispose.family<SeatPlan, String>((ref, sessionId) {
  final tabs = ref.watch(seatPlanProvider(SessionPluginsTab.requestFor(sessionId)));
  final views = ref.watch(seatPlanProvider(SessionPluginsTab.viewsFor(sessionId)));
  final canvases = ref.watch(sessionNativeCanvasesProvider);
  final canvasItems = [
    for (final c in canvases)
      SeatItem.native(
        SlotOccupant(slot: Slots.rightPaneTab, package: c.package, cell: 'dsh-go-canvas:${c.id}', label: c.title),
        _NativeCanvasSeatAdapter(c),
      ),
  ];
  final sessionItems = [...tabs.items, ...canvasItems];
  if (sessionItems.any((i) => i.mode != SeatMode.hidden)) {
    return SeatPlan(tabs.seat, [...sessionItems, ...views.items]);
  }
  final panels = ref.watch(seatPlanProvider(const SeatRequest(slot: Slots.main, placement: SeatPlacement.page)));
  return views.isEmpty ? panels : SeatPlan(views.seat, [...views.items, ...panels.items]);
});

class SessionPluginsTab extends ConsumerWidget {
  const SessionPluginsTab({super.key, required this.sessionId});

  final String sessionId;

  /// The seat behind the tab; 对话详情 shows the tab only while it has
  /// something to show.
  static SeatRequest requestFor(String sessionId) =>
      SeatRequest(slot: Slots.rightPaneTab, placement: SeatPlacement.page, sessionId: sessionId);

  /// The seat of the conversation's plugin views.
  static SeatRequest viewsFor(String sessionId) =>
      SeatRequest(slot: Slots.conversationView, placement: SeatPlacement.page, sessionId: sessionId);

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final plan = ref.watch(sessionPluginPlanProvider(sessionId));
    final items = plan.visible;
    if (items.isEmpty) return const SizedBox.shrink();
    final bundles = ref.watch(installedPluginsProvider.select((s) => s.value));
    final inventory = ref.watch(seatInventoryProvider);

    // The tab's own title (`sidebar.right.pane.tab.title`), else the
    // occupant's name.
    String name(SlotOccupant o) => seatEntryTitle(o, inventory: inventory, bundle: seatBundleOf(bundles, o.package));

    SeatRequest pageOf(SlotOccupant o) => SeatRequest(
      slot: o.slot,
      placement: SeatPlacement.page,
      sessionId: o.slot == Slots.main ? null : plan.seat.sessionId,
      package: o.package,
      cell: o.cell,
    );

    if (items.length == 1) {
      final item = items.single;
      final o = item.occupant;
      return _SingleTab(seat: plan.seat, item: item, name: name(o));
    }

    final seat = plan.seat;
    return ListView(
      padding: EdgeInsets.fromLTRB(0, 4, 0, MediaQuery.paddingOf(context).bottom + 24),
      children: [
        ListPageCard(
          children: [
            for (final item in items)
              Builder(
                key: ValueKey('${item.occupant.slot}|${item.occupant.package}|${item.occupant.cell}'),
                builder: (context) {
                  final o = item.occupant;
                  final canvasAdapter = item.adapter is _NativeCanvasSeatAdapter
                      ? item.adapter as _NativeCanvasSeatAdapter
                      : null;
                  final title = canvasAdapter?.canvas.title ?? name(o);
                  final web = item.mode == SeatMode.webLink;
                  return ListPageRow(
                    icon: canvasAdapter != null
                        ? (nativeIcon(canvasAdapter.canvas.icon) ?? AppIcons.browser)
                        : AppIcons.plugin,
                    title: title,
                    meta: web ? l10n.commonWeb : null,
                    chevron: true,
                    onTap: () {
                      if (canvasAdapter != null) {
                        final plugin = ref.read(nativeContributionsProvider).plugin(canvasAdapter.canvas.package);
                        if (plugin != null) {
                          unawaited(
                            openNativeCanvas(context, ref, plugin, canvasAdapter.canvas, sessionId: seat.sessionId),
                          );
                        }
                      } else if (web) {
                        final target = seatWebTarget(
                          o,
                          sessionId: o.slot == Slots.main ? null : seat.sessionId,
                          bundle: seatBundleOf(bundles, o.package),
                        );
                        ref.read(seatWebOpenerProvider)(context, ref, target);
                      } else {
                        Navigator.of(context).push(PluginSeatPage.route(title: title, request: pageOf(o)));
                      }
                    },
                  );
                },
              ),
          ],
        ),
      ],
    );
  }
}

/// One plugin tab filling the page under its name; when its island can't
/// come up, the way to DSH Web alone (it names the tab itself).
class _SingleTab extends ConsumerStatefulWidget {
  const _SingleTab({required this.seat, required this.item, required this.name});

  final SeatContext seat;
  final SeatItem item;
  final String name;

  @override
  ConsumerState<_SingleTab> createState() => _SingleTabState();
}

class _SingleTabState extends ConsumerState<_SingleTab> {
  /// The island that fell back.
  IslandSpec? _fallen;

  @override
  Widget build(BuildContext context) {
    final item = widget.item;
    if (item.adapter case final _NativeCanvasSeatAdapter canvasAdapter) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _TabName(canvasAdapter.canvas.title),
          Expanded(
            child: KeyedSubtree(
              key: ValueKey('session-canvas|${canvasAdapter.canvas.package}|${canvasAdapter.canvas.id}'),
              child: NativeCanvasView(
                canvas: canvasAdapter.canvas,
                sessionId: widget.seat.sessionId,
                embedded: true,
              ),
            ),
          ),
        ],
      );
    }
    // A native panel: under the tab's name, scrolling like the page. Its
    // card is signed with the plugin's name; when that is the tab's name
    // too, the card alone says it.
    if (item.mode == SeatMode.native) {
      final signed = ref.watch(nativePluginTitleProvider(item.occupant.package));
      return ListView(
        padding: EdgeInsets.fromLTRB(0, 4, 0, MediaQuery.paddingOf(context).bottom + 24),
        children: [
          if (signed.trim() != widget.name.trim()) _TabName(widget.name),
          KeyedSubtree(
            key: ValueKey('native|${item.occupant.package}|${item.occupant.cell}'),
            child: item.adapter!.build(context, widget.seat, item.occupant),
          ),
        ],
      );
    }
    Widget web(BuildContext context) => SeatWebLink(seat: widget.seat, item: item);
    final spec = item.island;
    final island = ref.watch(seatRenderersProvider).island;
    if (item.mode != SeatMode.island || spec == null || spec == _fallen || island == null) {
      return item.mode == SeatMode.hidden ? const SizedBox.shrink() : web(context);
    }
    Widget fallback(BuildContext context) {
      if (_fallen != spec) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) setState(() => _fallen = spec);
        });
      }
      return web(context);
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _TabName(widget.name),
        Expanded(
          child: KeyedSubtree(
            key: ValueKey('island|${spec.key}'),
            child: Builder(builder: (context) => island(context, spec, [item], fallback)),
          ),
        ),
      ],
    );
  }
}

/// The tab's name over its content, on the 24 column of the page's group
/// titles.
class _TabName extends StatelessWidget {
  const _TabName(this.name);

  final String name;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(24, 4, 24, 8),
    child: Semantics(
      header: true,
      child: Text(name, maxLines: 1, overflow: TextOverflow.ellipsis, style: groupTitleStyle(context)),
    ),
  );
}
