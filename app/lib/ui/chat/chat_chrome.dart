// SPDX-FileCopyrightText: 2026 CikeSeven
// SPDX-License-Identifier: MIT
// See THIRD_PARTY_NOTICES.md.
// Local changes: moved out of chat_screen.dart so DSH's conversation and an
// external agent's share one frame; keeps the floating-composer height sync
// and the "content scrolls under glass" layout.

import 'dart:math' as math;
import 'dart:ui' show lerpDouble;

import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart' show SchedulerBinding, SchedulerPhase;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../desktop/platform.dart';
import '../../state/settings_state.dart';
import '../common/progressive_blur.dart';
import '../common/ui_trace.dart';
import '../pets/pet_perch.dart';
import '../shell/adaptive/adaptive_layout.dart' show WindowClass;
import '../theme/theme.dart';
import 'chat_header.dart';

/// Viewport size breakpoints for chat screens: isolates [ChatScreen] and
/// [AgentChatScreen] from per-pixel [MediaQuery.sizeOf] rebuilds during desktop
/// sidebar folding and window resizing while still updating immediately when a
/// breakpoint is crossed.
class ChatViewport extends InheritedWidget {
  const ChatViewport({super.key, required this.narrow, required this.composerOpens, required super.child});

  final bool narrow;
  final bool composerOpens;

  static ({bool narrow, bool composerOpens}) of(BuildContext context) {
    final inherited = context.dependOnInheritedWidgetOfExactType<ChatViewport>();
    if (inherited != null) return (narrow: inherited.narrow, composerOpens: inherited.composerOpens);
    final size = MediaQuery.sizeOf(context);
    final narrow = size.width < WindowClass.mediumMin;
    return (narrow: narrow, composerOpens: narrow && size.height >= WindowClass.compactHeight);
  }

  @override
  bool updateShouldNotify(ChatViewport oldWidget) =>
      oldWidget.narrow != narrow || oldWidget.composerOpens != composerOpens;
}

/// 聊天页的整页框架:消息列表铺满整页,玻璃顶栏、斜杠面板和浮动输入条叠在上面;
/// 输入条后面的底色遮罩和渐进模糊让滚到它下面的内容淡掉。DSH 自己的对话和外部
/// agent 的对话都用它,所以两边的玻璃、留白和动效是同一套。
///
/// [body] 铺满输入条上沿往下 [ChatLayout.overlap] 以上的区域(列表自己按
/// [headerHeightOf] 和 [ChatLayout.overlap] 留出顶栏和输入条);[composer] 是
/// 输入条那一列(横幅、停靠条、输入条),[palette] 贴在它上沿。
class ChatChrome extends StatelessWidget {
  const ChatChrome({
    super.key,
    required this.edges,
    required this.veiled,
    required this.aside,
    required this.body,
    this.pluginOverlay = const SizedBox.shrink(),
    required this.header,
    required this.palette,
    required this.composer,
  });

  /// The list's edges: what the veil, its blur and the header's fade follow.
  final ChatScrollEdges edges;

  /// A conversation is on screen, so content scrolls behind the composer:
  /// the bottom veil and its progressive blur are drawn. Empty / idle
  /// new-chat views pad strictly above the composer and omit them (matching
  /// [ChatHeader]'s [TopFade]) so the wallpaper stays one uninterrupted surface.
  final bool veiled;

  /// A phone on its side is typing ([typingOf]): the header steps aside.
  final bool aside;

  final Widget body;

  /// Web content between the header and the composer (plugins' seats).
  final Widget pluginOverlay;

  /// The page's [ChatHeader].
  final Widget header;

  /// What rises above the composer (the slash palette, the `@` picker), as
  /// wide as the composer.
  final Widget palette;

  /// The column above the page's bottom edge, top to bottom: the banners,
  /// the bars, the composer.
  final List<Widget> composer;

  /// A phone on its side with the keyboard up keeps a strip of chat: the
  /// header and the dock step aside until the keyboard goes, so the latest
  /// messages stay in sight above the composer.
  static bool typingOf(BuildContext context) =>
      MediaQuery.viewInsetsOf(context).bottom > 0 && MediaQuery.sizeOf(context).height < WindowClass.compactHeight;

  /// Where the list's content starts: below the header, or only below the
  /// status bar while the header is aside ([typing]). On desktop [ChatLayout]
  /// starts the body slot directly below the header bar so scrolled content
  /// never collides with the floating header pills.
  static double headerHeightOf(BuildContext context, {required bool typing}) => typing
      ? MediaQuery.paddingOf(context).top + AppSpace.sm
      : isDesktop
      ? AppSpace.sm
      : ChatHeader.heightOf(context);

  @override
  Widget build(BuildContext context) {
    return CustomMultiChildLayout(
      delegate: ChatLayout(edges.veilHeight, desktop: isDesktop && !aside),
      children: [
        LayoutId(id: _Slot.body, child: RepaintBoundary(child: body)),
        LayoutId(id: _Slot.pluginOverlay, child: pluginOverlay),
        // Progressive blur aligned 1:1 with the bottom veil's dynamic feather
        // band (+6dp tucked behind the solid composer veil), positioned
        // synchronously by [ChatLayout] so dynamic composer growth never
        // triggers a mid-layout rebuild.
        LayoutId(
          id: _Slot.veilBlur,
          child: IgnorePointer(
            child: !veiled
                ? const SizedBox.shrink()
                : ValueListenableBuilder<double>(
                    valueListenable: edges.bottomScrolled,
                    builder: (context, t, _) {
                      if (t <= 0) return const SizedBox.shrink();
                      final currentFeather = lerpDouble(ChatLayout.bottomRestFeather, ChatLayout.bottomFeather, t)!;
                      final blurHeight = currentFeather + ChatLayout.bottomBlurOverlap;
                      // Scale blur sigma directly with scroll progress instead of
                      // wrapping in Opacity, which would isolate BackdropFilter.
                      return Align(
                        alignment: Alignment.bottomCenter,
                        child: ProgressiveBlur(
                          key: const ValueKey('chat-bottom-progressive-blur'),
                          direction: AxisDirection.down,
                          height: blurHeight,
                          maxSigma: 8,
                          intensity: t,
                          occludedEdge: t >= 0.999 ? ChatLayout.bottomBlurOverlap - 1.0 : 0.0,
                        ),
                      );
                    },
                  ),
          ),
        ),
        // The page's own backdrop again under the composer area: content
        // scrolled behind the composer and strip fades into it, so the
        // gaps between them show the background, never a sliver of text.
        // In a conversation, the 20dp rest fade stops inside the list's 8dp
        // bottom padding and widens to 44dp with progressive blur while
        // scrolled.
        LayoutId(
          id: _Slot.veil,
          child: !veiled
              ? const SizedBox.shrink()
              : BackdropVeil(
                  solidHeight: edges.veilHeight,
                  featherListenable: BackdropVeil.lerpFeather(
                    edges.bottomScrolled,
                    ChatLayout.bottomRestFeather,
                    ChatLayout.bottomFeather,
                  ),
                ),
        ),
        LayoutId(
          id: _Slot.header,
          child: _HeaderAside(aside: aside, child: header),
        ),
        LayoutId(
          id: _Slot.palette,
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: AppSpace.floatingWidth),
              child: palette,
            ),
          ),
        ),
        LayoutId(
          id: _Slot.composer,
          child: SafeArea(
            top: false,
            minimum: const EdgeInsets.only(bottom: 8),
            child: Padding(
              // A little air above the (transparent) gesture bar;
              // 12 at the sides like the header's keys above.
              padding: const EdgeInsets.fromLTRB(12, 0, 12, 8),
              child: Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: AppSpace.floatingWidth),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: composer,
                  ),
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

/// How far a chat list runs on past the page's glass, for the glass over it:
/// under the header ([scrolledUnder]), under the composer ([bottomScrolled]),
/// and the bottom veil's solid height ([veilHeight], written by [ChatLayout]).
///
/// Report the list's own metrics (depth 0) from its scroll notifications; a
/// list that grows upward (`reverse: true`) is read the right way round.
class ChatScrollEdges {
  /// 底色遮罩的实心高度:页面布局排好输入条时写入(见 [ChatLayout])。
  final veilHeight = ValueNotifier<double>(0);

  final _top = _EdgeFraction();
  final _bottom = _EdgeFraction();

  /// How far the list has scrolled under the header (0..1), for its fade.
  ValueNotifier<double> get scrolledUnder => _top.value;

  /// How far message content extends into the bottom composer veil band (0..1).
  ValueNotifier<double> get bottomScrolled => _bottom.value;

  /// Content above the viewport, under the header.
  void reportTop(ScrollMetrics metrics) {
    if (metrics.axis != Axis.vertical) return;
    final past = metrics.axisDirection == AxisDirection.up ? metrics.extentAfter : metrics.extentBefore;
    _top.report((past / 24).clamp(0.0, 1.0));
  }

  /// Content below the viewport, behind the composer.
  void reportBottom(ScrollMetrics metrics) {
    if (metrics.axis != Axis.vertical) return;
    final past = metrics.axisDirection == AxisDirection.up ? metrics.extentBefore : metrics.extentAfter;
    _bottom.report((past / 24).clamp(0.0, 1.0));
  }

  /// Another conversation: nothing under the header yet.
  void resetTop() => _top.reset();

  /// Another conversation: nothing under the composer yet.
  void resetBottom() => _bottom.reset();

  void dispose() {
    veilHeight.dispose();
    _top.dispose();
    _bottom.dispose();
  }
}

/// A 0..1 value from scroll metrics. A dimension correction can report it
/// during layout: it is then published after that frame, with the frame's
/// final value.
class _EdgeFraction {
  final value = ValueNotifier<double>(0);
  bool _scheduled = false;
  double? _pending;
  bool _disposed = false;

  void report(double next) {
    if ((value.value - next).abs() < 0.005 && _pending == null) return;
    if (SchedulerBinding.instance.schedulerPhase == SchedulerPhase.persistentCallbacks) {
      _pending = next;
      if (!_scheduled) {
        _scheduled = true;
        WidgetsBinding.instance.addPostFrameCallback((_) {
          _scheduled = false;
          final pending = _pending;
          _pending = null;
          if (!_disposed && pending != null && (value.value - pending).abs() >= 0.005) {
            value.value = pending;
          }
        });
      }
    } else {
      _pending = null;
      if ((value.value - next).abs() >= 0.005) value.value = next;
    }
  }

  void reset() {
    _pending = null;
    if (value.value != 0) value.value = 0;
  }

  void dispose() {
    _disposed = true;
    value.dispose();
  }
}

/// The slash palette (or the `@` picker) coming and going above the
/// composer: it fades and grows up from the composer; the pet steps aside
/// while one is up ([active]).
class PaletteSwitcher extends StatelessWidget {
  const PaletteSwitcher({super.key, required this.active, required this.child});

  final bool active;

  /// Keyed per content; an empty slot is a full-width zero-high box.
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return PetCover(
      active: active,
      child: AnimatedSwitcher(
        duration: AppMotion.of(context, AppMotion.quick),
        switchInCurve: AppMotion.enter,
        switchOutCurve: AppMotion.exit,
        transitionBuilder: (child, animation) => FadeTransition(
          opacity: animation,
          child: ScaleTransition(
            alignment: Alignment.bottomCenter,
            scale: Tween(begin: 0.96, end: 1.0).animate(animation),
            child: child,
          ),
        ),
        child: child,
      ),
    );
  }
}

/// The dock (todo / goal bars, the run strip) folding toward the composer
/// while a phone on its side types ([aside]).
///
/// Nothing but pass-through boxes at rest (no clip, no layer): the bars'
/// shadows and shared glass stay as they are, and the bars stay mounted, so
/// an open checklist is still open when the keyboard goes.
class DockAside extends StatefulWidget {
  const DockAside({super.key, required this.aside, required this.child});

  final bool aside;
  final Widget child;

  @override
  State<DockAside> createState() => _DockAsideState();
}

class _DockAsideState extends State<DockAside> with SingleTickerProviderStateMixin {
  late final AnimationController _shown = AnimationController(vsync: this, value: widget.aside ? 0 : 1);
  late final Animation<double> _height = CurvedAnimation(parent: _shown, curve: AppMotion.std);

  @override
  void didUpdateWidget(DockAside oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.aside == oldWidget.aside) return;
    _shown.duration = AppMotion.of(context, AppMotion.standard);
    if (widget.aside) {
      _shown.reverse();
    } else {
      _shown.forward();
    }
  }

  @override
  void dispose() {
    _shown.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: _height,
    child: widget.child,
    builder: (context, child) {
      final t = _height.value;
      return IgnorePointer(
        ignoring: widget.aside,
        child: ExcludeSemantics(
          excluding: t == 0,
          child: TickerMode(
            enabled: t > 0,
            child: Align(
              alignment: Alignment.bottomCenter,
              heightFactor: t,
              // Gone before the space closes, so nothing shows over the
              // chat while it folds.
              child: Opacity(opacity: ((t - 0.4) / 0.6).clamp(0.0, 1.0), child: child),
            ),
          ),
        ),
      );
    },
  );
}

/// The header, stepping aside ([aside]) for the keyboard on a phone on its
/// side: it fades and lifts away, and a plain fade under the status bar
/// takes its place so the chat scrolling up there still reads cleanly.
class _HeaderAside extends StatelessWidget {
  const _HeaderAside({required this.aside, required this.child});

  final bool aside;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final duration = AppMotion.of(context, AppMotion.standard);
    return Stack(
      // The header's own fade runs past its bar.
      clipBehavior: Clip.none,
      children: [
        Positioned(
          left: 0,
          right: 0,
          top: 0,
          child: IgnorePointer(
            child: AnimatedOpacity(
              opacity: aside ? 1 : 0,
              duration: duration,
              curve: AppMotion.std,
              child: TopFade(height: MediaQuery.paddingOf(context).top + 12),
            ),
          ),
        ),
        IgnorePointer(
          ignoring: aside,
          child: ExcludeSemantics(
            excluding: aside,
            child: AnimatedSlide(
              offset: aside ? const Offset(0, -0.2) : Offset.zero,
              duration: duration,
              curve: AppMotion.std,
              child: AnimatedOpacity(opacity: aside ? 0 : 1, duration: duration, curve: AppMotion.std, child: child),
            ),
          ),
        ),
      ],
    );
  }
}

enum _Slot { body, pluginOverlay, veilBlur, veil, header, palette, composer }

/// 整页布局:先排输入条区域,挂在它上沿的东西(列表的下沿、底色遮罩、
/// 斜杠面板)在同一次布局里跟上。
///
/// 不走「帧后报高度、下一帧再 setState」:那样胶囊升起 / 收回的每一帧列表
/// 都晚一拍,最后一条消息和胶囊之间时而压住、时而露出一道缝。
class ChatLayout extends MultiChildLayoutDelegate {
  ChatLayout(this.veilHeight, {this.desktop = false});

  /// 列表视口伸到输入条上沿以下的距离:底色从这里往下实心;静止贴底时向上羽化
  /// [bottomRestFeather]（恰好落在列表 8dp 底部留白内,末条消息保持清晰）,
  /// 向上回看有内容滑入底栏时平滑拓宽至 [bottomFeather]（32dp）并叠渐进模糊。
  static const overlap = 12.0;

  /// 底部羽化与渐进模糊带高度（静止 20dp 不碰末条消息，滚动延伸时扩至 44dp 平滑溶解）。
  static const bottomRestFeather = 20.0;
  static const bottomFeather = 44.0;
  static const bottomBlurOverlap = 6.0;
  static const bottomBlurHeight = bottomFeather + bottomBlurOverlap;

  /// 斜杠面板离屏幕两边、离输入条上沿的距离。
  static const _side = 12.0;
  static const _gap = 6.0;

  /// 写给底色遮罩:从输入条上沿往下 [overlap] 起实心,到页面底。遮罩在
  /// 布局之后才画,这一帧就按新高度画。
  final ValueNotifier<double> veilHeight;

  /// Desktop separates [_Slot.body] cleanly beneath [_Slot.header] so scrolled
  /// message text and footnotes never bleed behind the top-bar glass pills.
  final bool desktop;

  @override
  void performLayout(Size size) {
    final width = size.width;
    // Height unbounded, as under a bottom-anchored Positioned: the slots
    // shrink-wrap their content (their Centers would fill a bounded height).
    final along = BoxConstraints(minWidth: width, maxWidth: width);
    final composer = layoutChild(_Slot.composer, along);
    final top = size.height - composer.height;
    positionChild(_Slot.composer, Offset(0, top));
    final bodyOverlap = math.min(overlap, composer.height);
    final solid = math.max(0.0, composer.height - bodyOverlap);
    veilHeight.value = solid;

    final header = layoutChild(_Slot.header, along);
    positionChild(_Slot.header, Offset.zero);
    final bodyTop = desktop ? header.height : 0.0;
    final bodyHeight = math.max(0.0, top + bodyOverlap - bodyTop);
    layoutChild(_Slot.body, BoxConstraints.tight(Size(width, bodyHeight)));
    positionChild(_Slot.body, Offset(0, bodyTop));
    final blurOffset = math.max(0.0, solid - bottomBlurOverlap);
    layoutChild(_Slot.veilBlur, BoxConstraints.tight(Size(width, bottomBlurHeight)));
    positionChild(_Slot.veilBlur, Offset(0, size.height - blurOffset - bottomBlurHeight));
    layoutChild(_Slot.veil, BoxConstraints.tight(size));
    positionChild(_Slot.veil, Offset.zero);
    // Web content cannot paint or receive touches on native navigation/input.
    layoutChild(_Slot.pluginOverlay, BoxConstraints.tight(Size(width, math.max(0, top - header.height))));
    positionChild(_Slot.pluginOverlay, Offset(0, header.height));

    final paletteWidth = math.max(0.0, width - 2 * _side);
    final palette = layoutChild(_Slot.palette, BoxConstraints(minWidth: paletteWidth, maxWidth: paletteWidth));
    positionChild(_Slot.palette, Offset(_side, top - _gap - palette.height));
    if (uiTraceEnabled) {
      uiTrace('chat', 'slots', {
        'width': size.width,
        'height': size.height,
        'composerHeight': composer.height,
        'composerTop': top,
        'bodyHeight': bodyHeight,
        'paletteHeight': palette.height,
      });
    }
  }

  @override
  bool shouldRelayout(ChatLayout oldDelegate) => oldDelegate.veilHeight != veilHeight || oldDelegate.desktop != desktop;
}

/// Applies the 对话字号 setting to chat content only (header and composer
/// keep the system size), on top of the system font scale.
class ChatTextScale extends ConsumerWidget {
  const ChatTextScale({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final factor = ref.watch(settingsProvider.select((s) => s.chatTextScale));
    if (factor == 1.0) return child;
    final media = MediaQuery.of(context);
    return MediaQuery(
      data: media.copyWith(textScaler: _ChatScaler(media.textScaler, factor)),
      child: child,
    );
  }
}

/// The chat size on top of the system's: Android 14 scales large text less
/// than small, and that curve is kept.
class _ChatScaler extends TextScaler {
  const _ChatScaler(this.base, this.factor);
  final TextScaler base;
  final double factor;

  @override
  double scale(double fontSize) => base.scale(fontSize) * factor;

  @override
  double get textScaleFactor => scale(1);

  @override
  bool operator ==(Object other) => other is _ChatScaler && other.base == base && other.factor == factor;

  @override
  int get hashCode => Object.hash(base, factor);
}
