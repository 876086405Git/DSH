// SPDX-FileCopyrightText: 2026 CikeSeven
// SPDX-License-Identifier: MIT
// See THIRD_PARTY_NOTICES.md.
// Local changes: rewritten as floating chrome-glass pieces sharing one
// BackdropGroup, on a measuring row that decides which piece gives way.

import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../desktop/platform.dart';
import '../../l10n/l10n.dart';
import '../../state/agents_state.dart' show headerAgentsProvider;
import '../../state/header_schedule_state.dart';
import '../../state/sessions_state.dart' show currentSessionProvider;
import '../agents/header_agents.dart';
import '../hive/hive_key.dart';
import '../common/fluid_bits.dart';
import '../common/progressive_blur.dart';
import '../common/smooth_size.dart';
import '../common/status_dot.dart';
import '../common/text_scramble.dart';
import '../shell/adaptive/adaptive_scaffold.dart' show AdaptiveChrome;
import '../shell/adaptive/detail_panel_keys.dart';
import '../theme/app_icons.dart';
import '../theme/theme.dart';
import '../plugins/native/native_header_actions.dart';
import 'header_schedule.dart';
import 'model_sheet.dart' show ModelChip;

/// 顶栏状态行的内容:状态点 + 一句人话。颜色从不单独表达状态。
/// 计时只在活动条里,这一行不走秒。
class HeaderStatus {
  const HeaderStatus(this.tone, this.label, {this.spoken});
  final StatusTone tone;
  final String label;

  /// What a screen reader announces instead of [label] (the approval itself,
  /// how the turn ended).
  final String? spoken;
}

/// 聊天顶栏:**没有整条色带**,只有几枚浮动玻璃件;
/// 内容滚到下面时才浮现一层页面色渐隐,与二级页面同一套做法。
/// 打开着对话时最右是「新对话」圆键,与 ≡ 镜像。对话有进行中的自动化任务时,
/// 标题胶囊的尾端是一颗与它同心的时钟键([HeaderScheduleCap])。
///
/// ```
/// (≡) ( 修复登录重复提交 )   ( ✦ V4 Pro · 高 ⌄ ) (+)
///     ( ● 生成中          )
///
/// (≡) ( 每天的构建检查 (◷) )   ( ✦ V4 Pro ⌄ ) (+)
///     ( ● 本机             )
/// ```
class ChatHeader extends ConsumerStatefulWidget {
  const ChatHeader({
    super.key,
    required this.title,
    required this.status,
    this.sessionStatus,
    this.detail,
    this.trailing,
    this.onOpenDrawer,
    this.back,
    this.onTitleTap,
    this.onNewChat,
    this.onCall,
    this.scrolledUnder,
    this.dshSession = true,
    this.sessionId,
    this.backend = 'dsh',
  });

  final String title;
  final HeaderStatus status;

  /// Session activity or sync state, separate from the remote link status.
  final HeaderStatus? sessionStatus;

  /// What follows the status under the title when no session status is shown. Shortens first.
  final String? detail;

  /// 右侧件(模型胶囊 [ModelChip])。需要传 `grouped: true` 与顶栏共享一次
  /// 背景采样。顶栏按它的固有宽度(带不带「· 高」)和标题胶囊分地方。
  /// Null: the title has the room.
  final Widget? trailing;
  final VoidCallback? onOpenDrawer;

  /// Set when the chat was opened over another page: 「‹」 back to it.
  final HeaderBack? back;
  final VoidCallback? onTitleTap;
  final VoidCallback? onNewChat;

  /// 「语音通话」 with this conversation; the key sits before 新对话's.
  final VoidCallback? onCall;

  /// Whether content has scrolled under the bar, 0..1. Drives the top fade:
  /// at rest the page is one clean surface, the fade only appears once there is
  /// something to fade (same as every secondary page, see `AppPage`). Null
  /// when nothing scrolls (new chat): no fade.
  final ValueListenable<double>? scrolledUnder;

  /// Over a DSH conversation: its schedules and its parent agent show. An
  /// external agent's chat (Claude Code, Codex…) has neither.
  final bool dshSession;

  /// Active conversation id for `chat.header.actions` and `ui.json` header buttons.
  final String? sessionId;

  /// Active chat backend (`'dsh'` or an external agent backend id).
  final String backend;

  /// 顶栏的高度(不含状态栏),与二级页面的返回键栏一致。列表顶部留白按它算。
  static const barHeight = 56.0;

  /// The title pill: 44 like the keys beside it, taller when large text
  /// needs it for the title and the status line.
  static double pillHeightOf(BuildContext context) {
    final scaler = MediaQuery.textScalerOf(context);
    return math.max(44.0, scaler.scale(15) * 1.3 + scaler.scale(11) * 1.25 + 8);
  }

  static double barHeightOf(BuildContext context) => math.max(barHeight, pillHeightOf(context) + 12);

  static double heightOf(BuildContext context) => MediaQuery.paddingOf(context).top + barHeightOf(context) + 8;

  @override
  ConsumerState<ChatHeader> createState() => _ChatHeaderState();
}

class _ChatHeaderState extends ConsumerState<ChatHeader> {
  // Keep TextPainter's paragraph/layout cache across unrelated header rebuilds.
  // Its setters invalidate layout when the label, metrics or direction change.
  final _statusPainter = TextPainter(maxLines: 1);

  @override
  void initState() {
    super.initState();
    ProgressiveBlur.warmUp();
    PaintingBinding.instance.systemFonts.addListener(_fontsChanged);
  }

  void _fontsChanged() => setState(_statusPainter.markNeedsLayout);

  @override
  void dispose() {
    PaintingBinding.instance.systemFonts.removeListener(_fontsChanged);
    _statusPainter.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final dsh = DshColors.of(context);
    final themeStyle = DshThemeStyle.of(context);
    final headerButtonStyle = themeStyle.headerGlass(colors);
    final top = MediaQuery.paddingOf(context).top;
    final barHeight = ChatHeader.barHeightOf(context);
    final pillHeight = ChatHeader.pillHeightOf(context);
    final baseTitleStyle = theme.textTheme.titleSmall?.copyWith(fontSize: 15, height: 1.3);
    final titleStyle = baseTitleStyle == null ? null : themeStyle.headerTitleTextStyle(baseTitleStyle);
    final statusStyle = theme.textTheme.labelSmall?.copyWith(fontSize: 11, height: 1.25);
    final titleFloor = _titleFloor(context, statusStyle);
    // The schedule clock widens the pill by this much over its plain right
    // padding, while the bar can afford it (see [_HeaderRow]).
    final scheduled = widget.dshSession && ref.watch(headerSchedulesProvider.select((s) => s.shown));
    final clockExtra = scheduled ? HeaderScheduleCap.extraFor(pillHeight) : 0.0;
    // Wide windows: next to the rail (it has its own ≡) the key goes, and ≡
    // says what it does there (fold or unfold the list).
    final chrome = AdaptiveChrome.maybeOf(context);
    // The stack is only as tall as the bar; the fade runs 14dp past it, so it
    // must not clip (a clipped fade is a hard line right under the pills).
    return Stack(
      clipBehavior: Clip.none,
      children: [
        Positioned(
          left: 0,
          right: 0,
          top: 0,
          child: widget.scrolledUnder == null
              ? const SizedBox.shrink()
              : ValueListenableBuilder<double>(
                  valueListenable: widget.scrolledUnder!,
                  builder: (context, t, child) {
                    if (t <= 0) return const SizedBox.shrink();
                    // On desktop the chat list starts cleanly below [barHeight], so keep
                    // the top veil solid across the header and feather softly below it.
                    final feather = isDesktop ? 18.0 : math.min(top + barHeight + 24, 56.0);
                    final fadeHeight = top + barHeight + (isDesktop ? feather : 24.0);
                    final blurOverlap = math.min(math.max(0.0, fadeHeight - feather), 6.0);
                    final blurHeight = math.min(fadeHeight, feather + blurOverlap);
                    final blurTop = fadeHeight - blurHeight;
                    // Once TopFade reaches full opacity, clip out the solid-occluded overlap
                    // (keeping 1dp safety margin against subpixel rounding).
                    final occluded = t >= 0.999 ? math.max(0.0, blurOverlap - 1.0) : 0.0;
                    return SizedBox(
                      height: fadeHeight,
                      child: Stack(
                        fit: StackFit.expand,
                        children: [
                          // Align ProgressiveBlur 1:1 with TopFade's visible feather zone
                          // (+6dp tucked behind the solid status-bar veil) and keep it
                          // outside Opacity so BackdropFilter samples the chat pass directly.
                          Positioned(
                            top: blurTop,
                            left: 0,
                            right: 0,
                            height: blurHeight,
                            child: ProgressiveBlur(
                              key: const ValueKey('chat-top-progressive-blur'),
                              direction: AxisDirection.up,
                              height: blurHeight,
                              maxSigma: 8,
                              intensity: t,
                              occludedEdge: occluded,
                            ),
                          ),
                          Opacity(opacity: t, child: child),
                        ],
                      ),
                    );
                  },
                  child: TopFade(
                    height: top + barHeight + (isDesktop ? 18.0 : 24.0),
                    feather: isDesktop ? 18.0 : math.min(top + barHeight + 24, 56.0),
                  ),
                ),
        ),
        // A computer's wide window: keep the keys near the reading column purely in layout
        // so sidebar folding and window resizing never rebuild the header glass pills.
        _DesktopHeaderPadding(
          desktop: isDesktop,
          top: top,
          child: BackdropGroup(
            child: SizedBox(
              key: const ValueKey('chat-header-bar'),
              height: barHeight,
              child: _HeaderRow(
                titleFloor: titleFloor,
                clockExtra: clockExtra,
                children: [
                  // A subagent conversation shows 「‹ 上级对话」 here.
                  HeaderLeadSlot(
                    back: widget.back,
                    menu: !(chrome?.showsMenuKey ?? true)
                        ? const SizedBox.shrink()
                        : SizedBox.square(
                            key: const ValueKey('chat-menu'),
                            dimension: 44,
                            child: GlassSurface(
                              tier: GlassTier.chrome,
                              style: headerButtonStyle,
                              circle: true,
                              grouped: true,
                              onTap: widget.onOpenDrawer,
                              child: Tooltip(
                                message: chrome?.menuTooltip ?? l10n.chatChats,
                                child: Center(child: Icon(AppIcons.menu, size: 22, color: colors.onSurface)),
                              ),
                            ),
                          ),
                  ),
                  Semantics(
                    button: widget.onTitleTap != null,
                    hint: widget.onTitleTap == null ? null : l10n.chatViewChatDetails,
                    child: GlassSurface(
                      tier: GlassTier.chrome,
                      style: headerButtonStyle,
                      stadium: true,
                      grouped: true,
                      onTap: widget.onTitleTap,
                      // At least the 44 of the round key and the model
                      // chip beside it; 16 on the left, and on the right 16
                      // or the schedule clock, concentric with the end.
                      child: ConstrainedBox(
                        key: const ValueKey('chat-title-pill'),
                        constraints: BoxConstraints(minHeight: pillHeight),
                        child: Padding(
                          padding: const EdgeInsets.only(left: _pillPadding),
                          // A new title or status, or the clock coming and
                          // going, glides the pill to its new width instead
                          // of snapping.
                          child: SmoothSize(
                            duration: AppMotion.of(context, AppMotion.standard),
                            curve: AppMotion.std,
                            alignment: Alignment.centerLeft,
                            child: _PillContent(
                              textFloor: titleFloor - _pillPadding * 2,
                              text: Padding(
                                padding: const EdgeInsets.symmetric(vertical: 4),
                                child: Column(
                                  mainAxisSize: MainAxisSize.min,
                                  mainAxisAlignment: MainAxisAlignment.center,
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    _ChatHeaderTitle(widget.title, style: titleStyle, parent: widget.dshSession),
                                    _StatusLine(
                                      status: Row(
                                        mainAxisSize: MainAxisSize.min,
                                        children: [
                                          StatusDot(tone: widget.status.tone, size: _dot),
                                          const SizedBox(width: _dotGap),
                                          Flexible(
                                            child: _StatusLabel(
                                              status: widget.status,
                                              style: statusStyle?.copyWith(
                                                color: widget.status.tone == StatusTone.warn
                                                    ? dsh.warning
                                                    : dsh.textTertiary,
                                              ),
                                            ),
                                          ),
                                        ],
                                      ),
                                      detail: switch ((widget.sessionStatus, widget.detail)) {
                                        (final session?, _) => _StatusLabel(
                                          status: session,
                                          prefix: ' · ',
                                          style: statusStyle?.copyWith(
                                            color: session.tone == StatusTone.warn ? dsh.warning : dsh.textTertiary,
                                          ),
                                        ),
                                        (_, final detail?) => FluidTextSwap(
                                          value: detail,
                                          child: Text(
                                            ' · $detail',
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                            style: statusStyle?.copyWith(color: dsh.textTertiary),
                                          ),
                                        ),
                                        _ => const SizedBox.shrink(),
                                      },
                                    ),
                                  ],
                                ),
                              ),
                              // Not a DSH session: no clock, only the pill's
                              // own right padding, as the cap draws with none.
                              end: widget.dshSession
                                  ? HeaderScheduleCap(pillHeight: pillHeight)
                                  : const SizedBox(width: HeaderScheduleCap.padding),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                  // The agents capsule, then the model chip (a subagent
                  // conversation has no model chip). Flexible: the chip
                  // takes the width this row gives it.
                  HeaderTrailingSlot(
                    trailing: switch (widget.trailing) {
                      final trailing? => Flexible(child: _ChipSlot(child: trailing)),
                      null => null,
                    },
                  ),
                  // 语音通话, then 新对话: it mirrors the menu key and is gone on
                  // the new-chat screen. On a wide window the key that unfolds
                  // 对话详情 follows them.
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      // 蜂巢, always here once there is one: the way back to everybody from any conversation.
                      HeaderHiveKey(style: headerButtonStyle, gap: HeaderTrailingSlot.gap),
                      NativeHeaderActions(
                        sessionId: widget.sessionId ?? (widget.dshSession ? ref.watch(currentSessionProvider) : null),
                        backend: widget.backend,
                        style: headerButtonStyle,
                        gap: HeaderTrailingSlot.gap,
                      ),
                      SmoothSize(
                        duration: AppMotion.of(context, AppMotion.quick),
                        child: widget.onCall == null
                            ? const SizedBox.shrink()
                            : Padding(
                                padding: const EdgeInsets.only(left: HeaderTrailingSlot.gap),
                                child: SizedBox.square(
                                  key: const ValueKey('chat-call'),
                                  dimension: 44,
                                  child: GlassSurface(
                                    tier: GlassTier.chrome,
                                    style: headerButtonStyle,
                                    circle: true,
                                    grouped: true,
                                    onTap: widget.onCall,
                                    child: Tooltip(
                                      message: l10n.speechCallTile,
                                      child: Center(child: Icon(AppIcons.call, size: 21, color: colors.onSurface)),
                                    ),
                                  ),
                                ),
                              ),
                      ),
                      SmoothSize(
                        duration: AppMotion.of(context, AppMotion.quick),
                        child: widget.onNewChat == null
                            ? const SizedBox.shrink()
                            : Padding(
                                padding: const EdgeInsets.only(left: HeaderTrailingSlot.gap),
                                child: SizedBox.square(
                                  key: const ValueKey('chat-new-chat'),
                                  dimension: 44,
                                  child: GlassSurface(
                                    tier: GlassTier.chrome,
                                    style: headerButtonStyle,
                                    circle: true,
                                    grouped: true,
                                    onTap: widget.onNewChat,
                                    child: Tooltip(
                                      message: l10n.commonNewChat,
                                      child: Center(child: Icon(AppIcons.newChat, size: 22, color: colors.onSurface)),
                                    ),
                                  ),
                                ),
                              ),
                      ),
                      const DetailPanelKey(),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ),
      ],
    );
  }

  /// The pill's text inset, both sides ([HeaderScheduleCap.padding] on the
  /// right, where the clock goes).
  static const _pillPadding = HeaderScheduleCap.padding;
  static const _dot = 6.0;
  static const _dotGap = 5.0;

  /// The least the title pill keeps against the model chip: the title's first
  /// four characters (or all of a shorter one) and the whole status line, the
  /// host's name included, up to eight characters' width.
  double _titleFloor(BuildContext context, TextStyle? statusStyle) {
    final scaler = MediaQuery.textScalerOf(context);
    _statusPainter
      ..text = TextSpan(text: widget.status.label, style: DefaultTextStyle.of(context).style.merge(statusStyle))
      ..textDirection = Directionality.of(context)
      ..textScaler = scaler
      ..layout();
    final statusLine = _dot + _dotGap + _statusPainter.width;
    final title = scaler.scale(15);
    return _pillPadding * 2 + math.max(title * 5, math.min(statusLine, title * 8));
  }
}

/// Marks the model chip inside the trailing pieces, so the bar can weigh its
/// widths apart from the agents capsule beside it.
class _ChipSlot extends SingleChildRenderObjectWidget {
  const _ChipSlot({required super.child});

  @override
  RenderObject createRenderObject(BuildContext context) => _RenderChipSlot();
}

class _RenderChipSlot extends RenderProxyBox {}

/// Computes the desktop header's horizontal inset in [performLayout] from the bar's
/// live width constraints rather than subscribing [ChatHeader] to [MediaQuery.sizeOf].
class _DesktopHeaderPadding extends SingleChildRenderObjectWidget {
  const _DesktopHeaderPadding({required this.desktop, required this.top, super.child});

  final bool desktop;
  final double top;

  @override
  RenderObject createRenderObject(BuildContext context) => _RenderDesktopHeaderPadding(desktop, top);

  @override
  void updateRenderObject(BuildContext context, _RenderDesktopHeaderPadding renderObject) {
    renderObject
      ..desktop = desktop
      ..top = top;
  }
}

class _RenderDesktopHeaderPadding extends RenderShiftedBox {
  _RenderDesktopHeaderPadding(this._desktop, this._top) : super(null);

  bool _desktop;
  set desktop(bool value) {
    if (_desktop == value) return;
    _desktop = value;
    markNeedsLayout();
  }

  double _top;
  set top(double value) {
    if (_top == value) return;
    _top = value;
    markNeedsLayout();
  }

  double _sideFor(BoxConstraints constraints) => _desktop && constraints.hasBoundedWidth
      ? math.max(12.0, (constraints.maxWidth - AppSpace.readingWidth - 240) / 2).floorToDouble()
      : 12.0;

  @override
  double computeMinIntrinsicWidth(double height) =>
      (child?.getMinIntrinsicWidth(math.max(0.0, height - _top)) ?? 0) + 24.0;

  @override
  double computeMaxIntrinsicWidth(double height) =>
      (child?.getMaxIntrinsicWidth(math.max(0.0, height - _top)) ?? 0) + 24.0;

  @override
  double computeMinIntrinsicHeight(double width) =>
      (child?.getMinIntrinsicHeight(math.max(0.0, width - 24.0)) ?? 0) + _top;

  @override
  double computeMaxIntrinsicHeight(double width) =>
      (child?.getMaxIntrinsicHeight(math.max(0.0, width - 24.0)) ?? 0) + _top;

  @override
  Size computeDryLayout(covariant BoxConstraints constraints) {
    final child = this.child;
    final side = _sideFor(constraints);
    if (child == null) return constraints.constrain(Size(side * 2, _top));
    final inner = constraints.deflate(EdgeInsets.fromLTRB(side, _top, side, 0));
    final childSize = child.getDryLayout(inner);
    return constraints.constrain(Size(childSize.width + side * 2, childSize.height + _top));
  }

  @override
  void performLayout() {
    final child = this.child;
    final side = _sideFor(constraints);
    if (child == null) {
      size = constraints.constrain(Size(side * 2, _top));
      return;
    }
    final inner = constraints.deflate(EdgeInsets.fromLTRB(side, _top, side, 0));
    child.layout(inner, parentUsesSize: true);
    (child.parentData! as BoxParentData).offset = Offset(side, _top);
    size = constraints.constrain(Size(child.size.width + side * 2, child.size.height + _top));
  }
}

/// The bar's pieces on one line: the left key (≡ or the breadcrumb), the
/// title pill, the trailing pieces (agents capsule, model chip) and the
/// 新对话 key. The title pill and the model chip share what the keys leave:
///
/// 1. both whole when they fit;
/// 2. else the chip drops its depth (「· 高」) first;
/// 3. then the title shortens, down to [titleFloor] (with the schedule clock
///    beside it, when the conversation has one);
/// 4. then the chip shortens the model's name, down to ✦ ⌄;
/// 5. then the schedule clock goes, [clockExtra] back to the title;
/// 6. only then does the title go under its floor.
///
/// The pill's content ([_PillContent]) reads step 5 off the width it gets.
///
/// The title pill sits 8 after the left key; the trailing pieces end at the
/// 新对话 key (they carry their own 8s); everything centred on one line.
class _HeaderRow extends MultiChildRenderObjectWidget {
  const _HeaderRow({required this.titleFloor, required this.clockExtra, required super.children})
    : assert(children.length == 4);

  final double titleFloor;

  /// How much the schedule clock widens the title pill; 0 without one.
  final double clockExtra;

  @override
  RenderObject createRenderObject(BuildContext context) => _RenderHeaderRow(titleFloor, clockExtra);

  @override
  void updateRenderObject(BuildContext context, _RenderHeaderRow renderObject) {
    renderObject
      ..titleFloor = titleFloor
      ..clockExtra = clockExtra;
  }
}

class _HeaderRowParentData extends ContainerBoxParentData<RenderBox> {}

class _RenderHeaderRow extends RenderBox
    with
        ContainerRenderObjectMixin<RenderBox, _HeaderRowParentData>,
        RenderBoxContainerDefaultsMixin<RenderBox, _HeaderRowParentData> {
  _RenderHeaderRow(this._titleFloor, this._clockExtra);

  static const _gap = HeaderTrailingSlot.gap;

  double _titleFloor;
  set titleFloor(double value) {
    if (value == _titleFloor) return;
    _titleFloor = value;
    markNeedsLayout();
  }

  double _clockExtra;
  set clockExtra(double value) {
    if (value == _clockExtra) return;
    _clockExtra = value;
    markNeedsLayout();
  }

  @override
  void setupParentData(RenderBox child) {
    if (child.parentData is! _HeaderRowParentData) {
      child.parentData = _HeaderRowParentData();
    }
  }

  /// The model chip among the trailing pieces; null when there is none (a
  /// subagent conversation).
  static RenderBox? _chipIn(RenderObject trailing) {
    RenderBox? found;
    void visit(RenderObject node) {
      if (found != null) return;
      if (node is _RenderChipSlot) {
        found = node;
      } else {
        node.visitChildren(visit);
      }
    }

    trailing.visitChildren(visit);
    return found;
  }

  List<RenderBox> get _pieces => getChildrenAsList();

  @override
  double computeMinIntrinsicWidth(double height) =>
      _pieces.fold(_gap, (sum, child) => sum + child.getMinIntrinsicWidth(height));

  @override
  double computeMaxIntrinsicWidth(double height) =>
      _pieces.fold(_gap, (sum, child) => sum + child.getMaxIntrinsicWidth(height));

  @override
  double computeMinIntrinsicHeight(double width) =>
      _pieces.fold(0, (top, child) => math.max(top, child.getMinIntrinsicHeight(width)));

  @override
  double computeMaxIntrinsicHeight(double width) =>
      _pieces.fold(0, (top, child) => math.max(top, child.getMaxIntrinsicHeight(width)));

  @override
  Size computeDryLayout(covariant BoxConstraints constraints) => constraints.biggest;

  @override
  void performLayout() {
    assert(constraints.hasBoundedWidth && constraints.hasBoundedHeight);
    final [lead, title, trailing, fresh] = _pieces;
    final width = constraints.maxWidth;
    final height = constraints.maxHeight;
    final loose = BoxConstraints(maxWidth: width, maxHeight: height);
    lead.layout(loose, parentUsesSize: true);
    fresh.layout(loose, parentUsesSize: true);
    // What the title pill and the trailing pieces share.
    // No gap after an empty left piece (≡ handed to the rail).
    final leadEnd = lead.size.width == 0 ? 0.0 : lead.size.width + _gap;
    final room = math.max(0.0, width - leadEnd - fresh.size.width);
    final titleWhole = title.getMaxIntrinsicWidth(height);
    var trailingMax = room;
    if (_chipIn(trailing) case final chip?) {
      final chipWhole = chip.getMaxIntrinsicWidth(height);
      final others = trailing.getMaxIntrinsicWidth(height) - chipWhole;
      final named = others + chip.getMinIntrinsicWidth(height);
      final compact = others + ModelChip.compactWidth;
      // The pill's intrinsic width counts the clock; its floor doesn't.
      final plainWhole = titleWhole - _clockExtra;
      final plainFloor = math.min(_titleFloor, plainWhole);
      // Step 5: the clock stays while the title keeps its floor beside it
      // with the chip down to ✦ ⌄.
      final clock = _clockExtra > 0 && plainFloor + _clockExtra <= room - compact;
      final whole = clock ? titleWhole : plainWhole;
      final floor = clock ? plainFloor + _clockExtra : plainFloor;
      final share = math.min(math.max(floor, math.min(whole, room - named)), math.max(0.0, room - compact));
      trailingMax = room - share;
    }
    trailing.layout(BoxConstraints(maxWidth: math.max(0.0, trailingMax), maxHeight: height), parentUsesSize: true);
    title.layout(
      BoxConstraints(maxWidth: math.max(0.0, room - trailing.size.width), maxHeight: height),
      parentUsesSize: true,
    );
    void place(RenderBox child, double x) =>
        (child.parentData! as _HeaderRowParentData).offset = Offset(x, (height - child.size.height) / 2);
    place(lead, 0);
    place(title, leadEnd);
    place(fresh, width - fresh.size.width);
    place(trailing, width - fresh.size.width - trailing.size.width);
    size = constraints.constrain(Size(width, height));
  }

  @override
  void paint(PaintingContext context, Offset offset) => defaultPaint(context, offset);

  @override
  bool hitTestChildren(BoxHitTestResult result, {required Offset position}) =>
      defaultHitTestChildren(result, position: position);
}

/// The title pill's content: the title and status lines, then the pill's
/// right end ([end]: its plain padding, or the schedule clock).
///
/// The clock shows while the lines keep their floor ([textFloor], or all of
/// a shorter title) beside it in the width the bar gives; otherwise the end
/// is the plain padding and the clock is neither painted, hit nor read out.
/// The bar ([_HeaderRow]) allocates by the same rule, so the clock goes
/// before the title would shorten under its floor.
class _PillContent extends MultiChildRenderObjectWidget {
  _PillContent({required this.textFloor, required Widget text, required Widget end}) : super(children: [text, end]);

  /// The least width the title and status lines keep beside the clock.
  final double textFloor;

  @override
  RenderObject createRenderObject(BuildContext context) => _RenderPillContent(textFloor);

  @override
  void updateRenderObject(BuildContext context, _RenderPillContent renderObject) {
    renderObject.textFloor = textFloor;
  }
}

class _PillContentParentData extends ContainerBoxParentData<RenderBox> {}

class _RenderPillContent extends RenderBox
    with
        ContainerRenderObjectMixin<RenderBox, _PillContentParentData>,
        RenderBoxContainerDefaultsMixin<RenderBox, _PillContentParentData> {
  _RenderPillContent(this._textFloor);

  /// Rounding between the bar's arithmetic and the measured widths.
  static const _slack = 0.5;

  double _textFloor;
  set textFloor(double value) {
    if (value == _textFloor) return;
    _textFloor = value;
    markNeedsLayout();
  }

  /// Whether the end is the clock and on screen.
  bool _showsEnd = true;

  @override
  void setupParentData(RenderBox child) {
    if (child.parentData is! _PillContentParentData) {
      child.parentData = _PillContentParentData();
    }
  }

  RenderBox get _text => firstChild!;
  RenderBox get _end => lastChild!;

  @override
  double computeMinIntrinsicWidth(double height) => _text.getMinIntrinsicWidth(height) + _ChatHeaderState._pillPadding;

  @override
  double computeMaxIntrinsicWidth(double height) =>
      _text.getMaxIntrinsicWidth(height) + _end.getMaxIntrinsicWidth(height);

  @override
  double computeMinIntrinsicHeight(double width) =>
      math.max(_text.getMinIntrinsicHeight(width), _end.getMinIntrinsicHeight(width));

  @override
  double computeMaxIntrinsicHeight(double width) =>
      math.max(_text.getMaxIntrinsicHeight(width), _end.getMaxIntrinsicHeight(width));

  @override
  Size computeDryLayout(covariant BoxConstraints constraints) => constraints.constrain(
    Size(computeMaxIntrinsicWidth(constraints.maxHeight), computeMaxIntrinsicHeight(double.infinity)),
  );

  @override
  void performLayout() {
    final text = _text;
    final end = _end;
    final height = constraints.maxHeight;
    final endWhole = end.getMaxIntrinsicWidth(height);
    final clock = endWhole > _ChatHeaderState._pillPadding + _slack;
    final textFloor = math.min(_textFloor, text.getMaxIntrinsicWidth(height));
    _showsEnd = !clock || textFloor + endWhole <= constraints.maxWidth + _slack;
    end.layout(BoxConstraints(maxHeight: height), parentUsesSize: true);
    final endWidth = _showsEnd ? end.size.width : _ChatHeaderState._pillPadding;
    text.layout(
      BoxConstraints(maxWidth: math.max(0.0, constraints.maxWidth - endWidth), maxHeight: height),
      parentUsesSize: true,
    );
    size = constraints.constrain(
      Size(text.size.width + endWidth, math.max(text.size.height, _showsEnd ? end.size.height : 0)),
    );
    (text.parentData! as _PillContentParentData).offset = Offset(0, (size.height - text.size.height) / 2);
    (end.parentData! as _PillContentParentData).offset = Offset(text.size.width, (size.height - end.size.height) / 2);
  }

  @override
  void paint(PaintingContext context, Offset offset) {
    context.paintChild(_text, (_text.parentData! as _PillContentParentData).offset + offset);
    if (_showsEnd) {
      context.paintChild(_end, (_end.parentData! as _PillContentParentData).offset + offset);
    }
  }

  @override
  bool hitTestChildren(BoxHitTestResult result, {required Offset position}) {
    for (final child in [if (_showsEnd) _end, _text]) {
      final offset = (child.parentData! as _PillContentParentData).offset;
      final hit = result.addWithPaintOffset(
        offset: offset,
        position: position,
        hitTest: (result, transformed) => child.hitTest(result, position: transformed),
      );
      if (hit) return true;
    }
    return false;
  }

  @override
  void visitChildrenForSemantics(RenderObjectVisitor visitor) {
    visitor(_text);
    if (_showsEnd) visitor(_end);
  }
}

/// 状态文字;读屏的实时区域,变了就播报 [HeaderStatus.spoken] 或文字本身。
/// The line under the title: the status first, whatever it needs, and the detail in what
/// is left. A flex would hold back a share for each, cutting one with room beside it.
class _StatusLine extends MultiChildRenderObjectWidget {
  _StatusLine({required Widget status, required Widget detail}) : super(children: [status, detail]);

  @override
  RenderObject createRenderObject(BuildContext context) => _RenderStatusLine();
}

class _StatusLineParentData extends ContainerBoxParentData<RenderBox> {}

class _RenderStatusLine extends RenderBox
    with
        ContainerRenderObjectMixin<RenderBox, _StatusLineParentData>,
        RenderBoxContainerDefaultsMixin<RenderBox, _StatusLineParentData> {
  @override
  void setupParentData(RenderBox child) {
    if (child.parentData is! _StatusLineParentData) child.parentData = _StatusLineParentData();
  }

  @override
  double computeMinIntrinsicWidth(double height) =>
      getChildrenAsList().fold(0.0, (sum, child) => sum + child.getMinIntrinsicWidth(height));

  @override
  double computeMaxIntrinsicWidth(double height) =>
      getChildrenAsList().fold(0.0, (sum, child) => sum + child.getMaxIntrinsicWidth(height));

  @override
  double computeMinIntrinsicHeight(double width) =>
      getChildrenAsList().fold(0.0, (most, child) => math.max(most, child.getMinIntrinsicHeight(width)));

  @override
  double computeMaxIntrinsicHeight(double width) =>
      getChildrenAsList().fold(0.0, (most, child) => math.max(most, child.getMaxIntrinsicHeight(width)));

  (Size, Size) _measure(BoxConstraints constraints, ChildLayouter layoutChild) {
    final width = constraints.maxWidth;
    final status = layoutChild(firstChild!, BoxConstraints(maxWidth: width));
    final detail = layoutChild(lastChild!, BoxConstraints(maxWidth: math.max(0.0, width - status.width)));
    return (status, detail);
  }

  Size _sizeOf(BoxConstraints constraints, Size status, Size detail) =>
      constraints.constrain(Size(status.width + detail.width, math.max(status.height, detail.height)));

  @override
  Size computeDryLayout(covariant BoxConstraints constraints) {
    final (status, detail) = _measure(constraints, ChildLayoutHelper.dryLayoutChild);
    return _sizeOf(constraints, status, detail);
  }

  @override
  void performLayout() {
    final (status, detail) = _measure(constraints, ChildLayoutHelper.layoutChild);
    size = _sizeOf(constraints, status, detail);
    (firstChild!.parentData! as _StatusLineParentData).offset = Offset(0, (size.height - status.height) / 2);
    (lastChild!.parentData! as _StatusLineParentData).offset = Offset(status.width, (size.height - detail.height) / 2);
  }

  @override
  void paint(PaintingContext context, Offset offset) => defaultPaint(context, offset);

  @override
  bool hitTestChildren(BoxHitTestResult result, {required Offset position}) =>
      defaultHitTestChildren(result, position: position);
}

/// 顶栏标题文字：开启 `AppMotion.textScramble` 时零抖动解码过渡，关闭时保持原 [HeaderTitleText]。
class _ChatHeaderTitle extends ConsumerWidget {
  const _ChatHeaderTitle(this.title, {this.style, this.parent = true});

  final String title;
  final TextStyle? style;

  /// A subagent's chat shows its parent's name ([ChatHeader.dshSession]).
  final bool parent;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (!AppMotion.textScramble(context)) {
      return HeaderTitleText(title, style: style);
    }
    final sessionId = this.parent ? ref.watch(currentSessionProvider) : null;
    final parent = sessionId == null ? null : ref.watch(headerAgentsProvider(sessionId)).parent;
    final shown = parent?.label ?? title;
    return TextScramble(shown, style: style, maxLines: 1, overflow: TextOverflow.ellipsis);
  }
}

class _StatusLabel extends StatelessWidget {
  const _StatusLabel({required this.status, required this.style, this.prefix = ''});

  final HeaderStatus status;
  final TextStyle? style;
  final String prefix;

  @override
  Widget build(BuildContext context) {
    final full = '$prefix${status.label}';
    final child = AppMotion.textScramble(context)
        ? TextScramble(full, style: style, maxLines: 1, overflow: TextOverflow.ellipsis)
        : FluidTextSwap(
            value: status.label,
            child: Text(full, maxLines: 1, overflow: TextOverflow.ellipsis, style: style),
          );
    return Semantics(
      container: true,
      liveRegion: true,
      label: status.spoken ?? status.label,
      excludeSemantics: true,
      child: child,
    );
  }
}
