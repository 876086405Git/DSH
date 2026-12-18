// The desktop window: the title bar across the top, the sidebar on the left, and beside it
// the part in front (对话, 蜂巢, 设备, Agent), each with its own stack of pages, so a page
// opened from one pushes in beside the sidebar and comes back to where it was. The
// conversation keeps 对话详情 on its right, as on a tablet.
//
// ```
//   [▣]           ( ⌕ 搜索对话   Ctrl K )                       —  ▢  ✕
//   ▢ 对话        │                                     │ 对话详情
//   ⬡ 蜂巢        │            the chat                 │
//   ▭ 设备        │      (reading column, 720 at most)  │
//   ◎ Agent       │                                     │
//   最近  ⋯ ✎     │                                     │
//   …             │                                     │
//   ● 书房电脑  ⚙ │      ( composer )                   │
// ```

import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' show lerpDouble;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../l10n/l10n.dart';
import '../../state/adaptive_layout_state.dart';
import '../../state/agent_backend_state.dart';
import '../../state/sessions_state.dart' show currentSessionProvider;
import '../../ui/chat/chat_chrome.dart' show ChatViewport;
import '../../ui/features/all_features_page.dart';
import '../../ui/hive/hive_front.dart';
import '../../ui/hive/hive_page.dart';
import '../../ui/remote/agent_sign_in_page.dart';
import '../../ui/remote/agents_page.dart';
import '../../ui/settings/settings_screen.dart';
import '../../ui/shell/adaptive/adaptive_layout.dart';
import '../../ui/shell/adaptive/adaptive_scaffold.dart';
import '../../ui/shell/session_search_page.dart' show showSessionSearch;
import '../../ui/theme/theme.dart';
import '../../ui/update/update_sheet.dart' show checkForUpdates, showUpdateSheet;
import '../../ui/workspace/workspaces_page.dart';
import '../platform.dart';
import '../window.dart';
import 'desktop_bits.dart';
import 'desktop_layout_state.dart';
import 'desktop_shortcuts.dart';
import 'desktop_sidebar.dart';
import 'desktop_title_bar.dart';
import 'devices_page.dart';
import 'first_run.dart';
import 'right_click.dart';

class DesktopFrame extends ConsumerStatefulWidget {
  const DesktopFrame({super.key, required this.chat, required this.panel});

  /// The conversation (DSH's or an agent's).
  final Widget chat;

  /// 对话详情 beside it, when there is a conversation.
  final Widget? panel;

  @override
  ConsumerState<DesktopFrame> createState() => DesktopFrameState();
}

class DesktopFrameState extends ConsumerState<DesktopFrame> with SingleTickerProviderStateMixin {
  late final AnimationController _fold = AnimationController(
    vsync: this,
    value: ref.read(desktopLayoutProvider).folded ? 1 : 0,
  );
  final _navigators = {for (final section in DesktopSection.values) section: GlobalKey<NavigatorState>()};

  /// Built once first shown, then kept: each part stays as it was left.
  final _shown = <DesktopSection>{};
  late final AppLifecycleListener _lifecycle;
  StreamSubscription<void>? _updateCheckRequests;
  bool _searching = false;
  bool _featuresOn = false;
  final _settingsOn = <DesktopSection>{};

  @override
  void initState() {
    super.initState();
    _lifecycle = AppLifecycleListener(
      onResume: () {
        if (mounted) unawaited(ref.read(agentBackendsScanProvider.notifier).maybeRefresh());
      },
    );
    if (isDesktop) {
      void runCheck() {
        if (!mounted) return;
        unawaited(checkForUpdates(context, ref));
      }
      _updateCheckRequests = DesktopWindow.instance.onUpdateCheckRequested.listen((_) => runCheck());
      if (DesktopWindow.instance.consumeUpdateCheckRequest()) {
        WidgetsBinding.instance.addPostFrameCallback((_) => runCheck());
      }
    }
  }

  // Memoize derived desktop themes: desktopScrollbars() allocates fresh
  // WidgetStateProperty closures on each call, which would otherwise invalidate
  // every Theme.of(context) descendant whenever the frame rebuilds.
  ThemeData? _cachedBaseTheme;
  late ThemeData _desktopTheme;
  late ScrollbarThemeData _sidebarScrollbarTheme;
  late ThemeData _sectionTheme;

  void _syncThemes(ThemeData theme) {
    if (identical(_cachedBaseTheme, theme) || _cachedBaseTheme == theme) return;
    _cachedBaseTheme = theme;
    final scrollbars = desktopScrollbars(theme);
    _desktopTheme = theme.copyWith(scrollbarTheme: scrollbars);
    // Keep the sidebar scrollbar thumb clear of the 4px resize strip that overlaps its right edge.
    _sidebarScrollbarTheme = scrollbars.copyWith(crossAxisMargin: _Edge.hitExtent + 2);
    _sectionTheme = _desktopTheme.copyWith(pageTransitionsTheme: _quietPush);
  }

  @override
  void dispose() {
    unawaited(_updateCheckRequests?.cancel());
    _lifecycle.dispose();
    _fold.dispose();
    super.dispose();
  }

  NavigatorState? get _front => _navigators[ref.read(desktopSectionProvider)]!.currentState;

  void show(DesktopSection section) {
    if (section == DesktopSection.agents) {
      unawaited(ref.read(agentBackendsScanProvider.notifier).maybeRefresh());
    }
    if (ref.read(desktopSectionProvider) == section) {
      // Again: back to its first page.
      _front?.popUntil((route) => route.isFirst);
      return;
    }
    ref.read(desktopSectionProvider.notifier).show(section);
  }

  /// The conversation in front, without the pages over it.
  void _showChat() {
    ref.read(desktopSectionProvider.notifier).show(DesktopSection.chat);
    _navigators[DesktopSection.chat]!.currentState?.popUntil((route) => route.isFirst);
  }

  void _signInAgent(String backendId) {
    _showChat();
    unawaited(_navigators[DesktopSection.chat]!.currentState?.push(AgentSignInPage.route(backendId, choose: true)));
  }

  void _newChat() {
    if (ref.read(activeAgentBackendProvider) != null) {
      unawaited(ref.read(agentChatProvider.notifier).newChat());
    } else {
      ref.read(currentSessionProvider.notifier).select(null);
    }
    _showChat();
  }

  Future<void> _search() async {
    ref.read(desktopSectionProvider.notifier).show(DesktopSection.chat);
    if (_searching) return;
    final navigator = _navigators[DesktopSection.chat]!.currentState;
    if (navigator == null) return;
    _searching = true;
    try {
      final id = await showSessionSearch(navigator.context);
      if (id == null || !mounted) return;
      if (ref.read(agentBackendChoiceProvider) != null) {
        await ref.read(agentBackendChoiceProvider.notifier).select(null);
        if (!mounted) return;
      }
      ref.read(currentSessionProvider.notifier).select(id);
      _showChat();
    } finally {
      _searching = false;
    }
  }

  /// Settings, and every other page, open beside the sidebar over the part in front.
  void push(Widget page) => unawaited(_front?.push(MaterialPageRoute<void>(builder: (_) => page)));

  void _openFeatures() {
    ref.read(desktopSectionProvider.notifier).show(DesktopSection.chat);
    if (_featuresOn) return;
    final navigator = _navigators[DesktopSection.chat]!.currentState;
    if (navigator == null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && ref.read(desktopSectionProvider) == DesktopSection.chat) _openFeatures();
      });
      return;
    }
    _featuresOn = true;
    unawaited(
      navigator.push(MaterialPageRoute<void>(builder: (_) => const AllFeaturesPage())).whenComplete(() {
        _featuresOn = false;
      }),
    );
  }

  void _openSettings() {
    final section = ref.read(desktopSectionProvider);
    if (_settingsOn.contains(section)) return;
    final front = _front;
    if (front == null) return;
    _settingsOn.add(section);
    unawaited(
      front.push(MaterialPageRoute<void>(builder: (_) => const SettingsScreen())).whenComplete(() {
        _settingsOn.remove(section);
      }),
    );
  }

  void _back() => unawaited(_front?.maybePop());

  void _toggleFold() => unawaited(ref.read(desktopLayoutProvider.notifier).toggle());

  @override
  Widget build(BuildContext context) {
    final layout = ref.watch(desktopLayoutProvider), section = ref.watch(desktopSectionProvider);
    // Not known yet counts as done: the frame, not a flash of the first run.
    final firstRun = ref.watch(desktopFirstRunDoneProvider) == false;
    _shown.add(section);
    _syncFold(layout);
    final theme = Theme.of(context);
    _syncThemes(theme);
    return _FrameContent(
      chat: widget.chat,
      panel: widget.panel,
      section: section,
      onChatShown: _showChat,
      child: Theme(
        data: _desktopTheme,
        child: RightClickAsLongPress(
          child: DesktopShortcuts(
            onSearch: () {
              if (!firstRun) unawaited(_search());
            },
            onNewChat: () {
              if (!firstRun) _newChat();
            },
            onSection: (s) {
              if (!firstRun) show(s);
            },
            onFold: () {
              if (!firstRun) _toggleFold();
            },
            onSettings: () {
              if (!firstRun) _openSettings();
            },
            onBack: () {
              if (!firstRun) _back();
            },
            child: Focus(
              autofocus: true,
              onKeyEvent: desktopNewLine,
              child: MediaQuery.removePadding(
                context: context,
                removeTop: true,
                removeBottom: true,
                removeLeft: true,
                removeRight: true,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    RepaintBoundary(
                      child: DesktopTitleBar(
                        folded: layout.folded,
                        bare: firstRun,
                        onFold: _toggleFold,
                        onSearch: _search,
                        searchKeys: commandKeys('K'),
                      ),
                    ),
                    Expanded(
                      child: AnimatedSwitcher(
                        duration: AppMotion.of(context, AppMotion.slow),
                        switchInCurve: AppMotion.enter,
                        child: firstRun
                            ? DesktopFirstRun(
                                key: const ValueKey('first-run'),
                                onDone: () => unawaited(ref.read(desktopFirstRunDoneProvider.notifier).finish()),
                              )
                            : KeyedSubtree(
                                key: const ValueKey('frame'),
                                child: _columns(context, layout, section),
                              ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  bool _wasLoaded = false;
  double? _foldTarget;

  /// Folding moves; the stored choice arriving at launch snaps.
  void _syncFold(DesktopLayout layout) {
    final target = layout.folded ? 1.0 : 0.0;
    if (target == _foldTarget && layout.loaded == _wasLoaded) return;
    final snap = !layout.loaded || !_wasLoaded;
    _foldTarget = target;
    _wasLoaded = layout.loaded;
    if (snap) {
      _fold.value = target;
    } else {
      _fold.animateTo(target, duration: AppMotion.of(context, AppMotion.emphasized), curve: AppMotion.glide);
    }
  }

  Widget _columns(BuildContext context, DesktopLayout layout, DesktopSection section) {
    final hairline = DshSurfaces.of(context).chrome.hairline;
    final sidebar = RepaintBoundary(
      child: ScrollbarTheme(
        data: _sidebarScrollbarTheme,
        child: DesktopSidebar(
          foldListenable: _fold,
          openWidth: layout.sidebarWidth,
          section: section,
          onSection: show,
          onNewChat: _newChat,
          onChatShown: _showChat,
          onFeatures: _openFeatures,
          onSettings: _openSettings,
          onManageWorkspaces: () => push(const WorkspacesPage()),
          onAgentSignIn: _signInAgent,
          onUpdate: () => unawaited(showUpdateSheet(context)),
        ),
      ),
    );
    return Stack(
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            AnimatedBuilder(
              animation: _fold,
              child: sidebar,
              builder: (context, child) => SizedBox(
                width: lerpDouble(layout.sidebarWidth, DesktopLayout.foldedWidth, _fold.value)!,
                child: child,
              ),
            ),
            // Folded keeps the static hairline; unfolded lets the overlay handle draw it once.
            SizedBox(width: 1, child: layout.folded ? ColoredBox(color: hairline) : null),
            Expanded(
              child: RepaintBoundary(
                // Pages measure the room beside the sidebar, not the whole window.
                child: LayoutBuilder(
                  builder: (context, box) => Stack(
                    fit: StackFit.expand,
                    children: [
                      for (final each in DesktopSection.values)
                        if (_shown.contains(each))
                          _Layer(
                            key: ValueKey(each),
                            front: each == section,
                            size: box.biggest,
                            child: HeroControllerScope.none(
                              child: Theme(
                                data: _sectionTheme,
                                child: Navigator(
                                  key: _navigators[each],
                                  onGenerateRoute: (_) => MaterialPageRoute<void>(builder: (_) => _Root(each)),
                                ),
                              ),
                            ),
                          ),
                    ],
                  ),
                ),
              ),
            ),
          ],
        ),
        // Mounted in the outer Stack so the full 9px hit strip stays inside its parent bounds.
        if (!layout.folded)
          AnimatedBuilder(
            animation: _fold,
            child: const _Edge(),
            builder: (context, child) {
              final edge = lerpDouble(layout.sidebarWidth, DesktopLayout.foldedWidth, _fold.value)!;
              return Positioned(
                left: edge - _Edge.hitExtent,
                width: _Edge.hitExtent * 2 + 1,
                top: 0,
                bottom: 0,
                child: IgnorePointer(ignoring: _fold.value != 0, child: child),
              );
            },
          ),
      ],
    );
  }
}

/// What the pages at the bottom of each stack show; they read it from here, so the
/// conversation they hold follows the shell.
class _FrameContent extends InheritedWidget {
  const _FrameContent({
    required this.chat,
    required this.panel,
    required this.section,
    required this.onChatShown,
    required super.child,
  });

  final Widget chat;
  final Widget? panel;
  final DesktopSection section;
  final VoidCallback onChatShown;

  static _FrameContent of(BuildContext context) => context.dependOnInheritedWidgetOfExactType<_FrameContent>()!;

  @override
  bool updateShouldNotify(_FrameContent old) => old.chat != chat || old.panel != panel || old.section != section;
}

class _Root extends StatelessWidget {
  const _Root(this.section);

  final DesktopSection section;

  @override
  Widget build(BuildContext context) => switch (section) {
    DesktopSection.chat => const _ChatColumns(),
    DesktopSection.hive => const HiveInFront(child: HivePage()),
    DesktopSection.devices => const DevicesPage(),
    DesktopSection.agents => AgentsPage(onSelected: _FrameContent.of(context).onChatShown),
  };
}

/// The conversation and 对话详情 beside it: the tablet's columns without the rail, which
/// the sidebar has taken over.
class _ChatColumns extends ConsumerStatefulWidget {
  const _ChatColumns();

  /// The conversation keeps at least this much beside the panel.
  static const chatMin = 480.0;

  @override
  ConsumerState<_ChatColumns> createState() => _ChatColumnsState();
}

class _ChatColumnsState extends ConsumerState<_ChatColumns> {
  Size? _layoutWindow;
  double _panelWidth = 0;
  bool _panelAvailable = false;
  bool _wasPanelShown = false;

  @override
  Widget build(BuildContext context) {
    final content = _FrameContent.of(context);
    final prefs = ref.watch(layoutPrefsProvider);
    return LayoutBuilder(
      builder: (context, box) {
        final area = box.biggest;
        final panel = math.min(AdaptiveMetrics.panelIdeal(area.width), area.width - _ChatColumns.chatMin);
        final available = content.panel != null && panel >= AdaptiveMetrics.panelMin;
        final panelShown = available && prefs.panelOpen;
        // Keep AdaptiveLayout stable while the detail panel is closed and its
        // availability does not change so sidebar folding / window resizing does
        // not notify AdaptiveChrome dependents (ChatHeader, DetailPanelKey) every tick.
        if (_layoutWindow == null || panelShown || available != _panelAvailable) {
          if (_layoutWindow == null || (panelShown && _wasPanelShown) || available != _panelAvailable) {
            _layoutWindow = area;
          }
          _panelWidth = available ? panel : 0;
          _panelAvailable = available;
        }
        _wasPanelShown = panelShown;
        final layout = AdaptiveLayout(
          windowClass: WindowClass.expanded,
          window: _layoutWindow!,
          padding: EdgeInsets.zero,
          left: LeftPane.rail,
          panelWidth: _panelWidth,
          panelAvailable: _panelAvailable,
          panelShown: panelShown,
          sidebarFits: false,
        );
        final chatWidth = panelShown ? math.max(0.0, area.width - _panelWidth) : area.width;
        final narrow = chatWidth < WindowClass.mediumMin;
        final composerOpens = narrow && area.height >= WindowClass.compactHeight;
        return AdaptiveScaffold(
          layout: layout,
          animate: prefs.loaded,
          body: ChatViewport(narrow: narrow, composerOpens: composerOpens, child: content.chat),
          panel: content.panel,
        );
      },
    );
  }
}

/// One part of the app: in front it fades up into place; behind, it stops drawing and
/// ticking, keeps its pages, and freezes its [MediaQuery] so hidden tabs do not rebuild
/// during sidebar fold or window resize.
class _Layer extends StatefulWidget {
  const _Layer({super.key, required this.front, required this.size, required this.child});

  final bool front;
  final Size size;
  final Widget child;

  @override
  State<_Layer> createState() => _LayerState();
}

class _LayerState extends State<_Layer> with SingleTickerProviderStateMixin {
  late final AnimationController _in = AnimationController(vsync: this, value: widget.front ? 1 : 0);
  MediaQueryData? _media;

  @override
  void didUpdateWidget(_Layer old) {
    super.didUpdateWidget(old);
    if (widget.front == old.front) return;
    if (widget.front) {
      _in.value = 0;
      _in.animateTo(1, duration: AppMotion.of(context, AppMotion.standard), curve: AppMotion.enter);
    } else {
      _in.value = 0;
    }
  }

  @override
  void dispose() {
    _in.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final hidden = !widget.front;
    if (!hidden || _media == null) {
      _media = MediaQuery.of(context).copyWith(size: widget.size);
    }
    return Offstage(
      offstage: hidden,
      child: TickerMode(
        enabled: !hidden,
        child: FocusScope(
          canRequestFocus: !hidden,
          child: MediaQuery(
            data: _media!,
            child: AnimatedBuilder(
              animation: _in,
              child: RepaintBoundary(child: widget.child),
              builder: (context, child) => _in.value == 1
                  ? child!
                  : Opacity(
                      opacity: _in.value,
                      child: Transform.translate(offset: Offset(0, 6 * (1 - _in.value)), child: child),
                    ),
            ),
          ),
        ),
      ),
    );
  }
}

/// The sidebar's edge: a 1px hairline centered inside a 9px handle to drag it wider or narrower.
class _Edge extends ConsumerStatefulWidget {
  const _Edge();

  static const hitExtent = 4.0;

  @override
  ConsumerState<_Edge> createState() => _EdgeState();
}

class _EdgeState extends ConsumerState<_Edge> {
  bool _hover = false;
  bool _dragging = false;
  // Unclamped width accumulated via delta.dx so pointer overshoot stays aligned and semantics drags work.
  double? _dragWidth;
  bool _foldedByDrag = false;

  void _finishDrag(DesktopLayoutController prefs) {
    final started = _dragWidth != null;
    _dragWidth = null;
    final folded = _foldedByDrag;
    _foldedByDrag = false;
    if (_dragging) setState(() => _dragging = false);
    if (started && !folded) unawaited(prefs.keep());
  }

  @override
  Widget build(BuildContext context) {
    final hairline = DshSurfaces.of(context).chrome.hairline;
    final active = _hover || _dragging;
    final prefs = ref.read(desktopLayoutProvider.notifier);
    return MouseRegion(
      cursor: SystemMouseCursors.resizeColumn,
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: Semantics(
        label: context.l10n.desktopResizeSidebar,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onHorizontalDragStart: (_) {
            _dragWidth = ref.read(desktopLayoutProvider).sidebarWidth;
            _foldedByDrag = false;
            setState(() => _dragging = true);
          },
          onHorizontalDragUpdate: (d) {
            if (_foldedByDrag) return;
            final next = (_dragWidth ?? ref.read(desktopLayoutProvider).sidebarWidth) + d.delta.dx;
            _dragWidth = next;
            // Pulled well past its narrowest: it folds.
            if (next < DesktopLayout.minWidth - 64) {
              _foldedByDrag = true;
              _dragWidth = null;
              setState(() {
                _dragging = false;
                _hover = false;
              });
              // Persist the narrowed width too so restarting before unfolding matches this run.
              unawaited(prefs.keep());
              unawaited(prefs.setFolded(true));
              return;
            }
            prefs.resize(next);
          },
          onHorizontalDragEnd: (_) => _finishDrag(prefs),
          onHorizontalDragCancel: () => _finishDrag(prefs),
          onDoubleTap: () => unawaited(prefs.setFolded(true)),
          child: Center(
            child: SizedBox(
              width: 1,
              height: double.infinity,
              child: ColoredBox(color: active ? desktopFocusRing(context) : hairline),
            ),
          ),
        ),
      ),
    );
  }
}

/// Thin bars that keep out of the way: 6 wide, 8 under the pointer, the page's quiet ink.
ScrollbarThemeData desktopScrollbars(ThemeData theme) {
  final ink = theme.colorScheme.onSurface;
  return ScrollbarThemeData(
    thickness: WidgetStateProperty.resolveWith((states) => states.contains(WidgetState.hovered) ? 8 : 5),
    radius: const Radius.circular(4),
    crossAxisMargin: 2,
    mainAxisMargin: 4,
    minThumbLength: 36,
    interactive: true,
    thumbColor: WidgetStateProperty.resolveWith(
      (states) => ink.withValues(
        alpha: states.contains(WidgetState.dragged)
            ? 0.4
            : states.contains(WidgetState.hovered)
            ? 0.3
            : 0.18,
      ),
    ),
    trackVisibility: const WidgetStatePropertyAll(false),
  );
}

final _quietPush = PageTransitionsTheme(
  builders: {for (final platform in TargetPlatform.values) platform: const _QuietPush()},
);

/// Pages beside the sidebar come in short and quiet: a fade and a little way from the
/// right, the page below staying where it is.
class _QuietPush extends PageTransitionsBuilder {
  const _QuietPush();

  @override
  Duration get transitionDuration => AppMotion.standard;

  @override
  Duration get reverseTransitionDuration => AppMotion.quick;

  @override
  Widget buildTransitions<T>(
    PageRoute<T> route,
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) {
    if (AppMotion.reduced(context)) return child;
    final curved = CurvedAnimation(parent: animation, curve: AppMotion.enter, reverseCurve: AppMotion.exit);
    return FadeTransition(
      opacity: curved,
      child: AnimatedBuilder(
        animation: curved,
        child: child,
        builder: (context, child) => Transform.translate(offset: Offset(24 * (1 - curved.value), 0), child: child),
      ),
    );
  }
}
