// The live "what is happening now" pill above the composer while a turn runs
// (layer 1 of the run information): live status, the model's `⏵` narration,
// rotating copy and easter eggs (see activity_copy.dart), and the turn clock.

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../desktop/platform.dart';
import '../../../feel/feel.dart';
import '../../../l10n/l10n.dart';
import '../../../state/android_features.dart';
import '../../../state/chat_state.dart';
import '../../../state/run_pulse.dart';
import '../../../ui_config/ui_config.dart' show UiHideItem, uiHiddenProvider;
import '../../common/fluid_bits.dart';
import '../../common/text_shimmer.dart';
import '../../pets/pet_perch.dart';
import '../../theme/theme.dart';
import '../activity_copy.dart';
import '../dock/dock_pill.dart';
import '../run_info.dart';
import 'live_clock.dart';
import 'whale_tail.dart';

/// 生成中,输入条正上方的一颗玻璃胶囊:鲸尾(游速 = 出字速度)+ 此刻在做
/// 什么 + 一句自述或趣味文案 + 本轮用时,有待办时右端是进度。点一下看本轮
/// 轨迹;长按几秒内换成这一步的用时和估算速度。
///
/// ```
/// ( 🐋 跑  flutter test test/auth           0:19 │ 进度 3/5 ▰▰▰▱▱ )
/// ( 🐋 思考中  脑子在冒烟                    0:07 )
/// ```
///
/// 只订阅 [runActivityOf] 的结果(值相等不重建)和 [RunPulse](换档、压缩
/// 开始结束时才通知);走秒和文案轮换只重建文字那一段。
class ActivityStripSlot extends ConsumerWidget {
  const ActivityStripSlot({super.key, required this.sessionId, this.onTap, this.todoProgress = true});

  final String sessionId;
  final VoidCallback? onTap;

  /// See [ActivityStrip.todoProgress].
  final bool todoProgress;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final hideStrip = ref.watch(uiHiddenProvider(UiHideItem.activityStrip));
    final showTokens = !ref.watch(uiHiddenProvider(UiHideItem.tokenCount));
    final showWhale = !ref.watch(uiHiddenProvider(UiHideItem.whaleTail));
    final activity = ref.watch(runActivityProvider(sessionId));
    final pulse = ref.watch(runPulseProvider(sessionId));
    final operatingSystem = ref.watch(operatingSystemProvider);
    return ListenableBuilder(
      listenable: pulse,
      builder: (context, _) {
        final compacting = pulse.compactingSince;
        final shown = hideStrip
            ? null
            : (compacting != null ? compactionActivity(ref.read(chatProvider(sessionId)), compacting) : activity);
        return ActivityStripRise(
          activity: shown,
          // 等你时最慢的一档(0),不停下。
          speedLevel: shown == null || shown.waiting || shown.kind == ActivityKind.stopping ? 0 : pulse.level,
          tokensPerSecond: () => pulse.tokensPerSecond,
          onTap: onTap,
          todoProgress: todoProgress,
          showTokens: showTokens,
          showWhale: showWhale,
          operatingSystem: operatingSystem,
        );
      },
    );
  }
}

/// The activity strip in its place above the composer, for any conversation
/// (DSH's, an external agent's): [activity] null sinks it, a new one raises it.
///
/// 出现时胶囊从输入条背后升起,收起时沉回去:插槽高度跟着动画走(列表的
/// 底边距随之变化),胶囊本身始终整颗画出、不裁不淡。露在插槽外的下半截
/// 被后画的输入条盖住,隔着它的毛玻璃只看得到一团模糊,不会和后面的消息
/// 文字叠在一起,也没有被裁出来的硬边。
class ActivityStripRise extends StatefulWidget {
  const ActivityStripRise({
    super.key,
    required this.activity,
    this.speedLevel = 1,
    this.tokensPerSecond,
    this.onTap,
    this.todoProgress = true,
    this.showTokens = true,
    this.showWhale = true,
    this.operatingSystem,
  });

  /// Null: nothing runs.
  final RunActivity? activity;

  /// See [ActivityStrip.speedLevel]; kept from the last activity while it sinks.
  final int speedLevel;
  final double Function()? tokensPerSecond;
  final VoidCallback? onTap;

  /// See [ActivityStrip.todoProgress].
  final bool todoProgress;

  /// See [ActivityStrip.showTokens].
  final bool showTokens;

  /// Whether to show the whale tail when no pet occupies the strip.
  final bool showWhale;
  final String? operatingSystem;

  @override
  State<ActivityStripRise> createState() => _ActivityStripRiseState();
}

class _ActivityStripRiseState extends State<ActivityStripRise> with SingleTickerProviderStateMixin {
  late final AnimationController _rise = AnimationController(vsync: this, duration: AppMotion.standard)
    ..addStatusListener(_onStatus);
  // Sinking decelerates too (not the rise played backwards), in step with
  // the reply actions and new rows that grow while it sinks.
  late final CurvedAnimation _height = CurvedAnimation(
    parent: _rise,
    curve: AppMotion.std,
    reverseCurve: AppMotion.std.flipped,
  );

  /// The last activity shown, kept on screen while the strip sinks away.
  RunActivity? _last;
  int _lastLevel = 1;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _rise.duration = AppMotion.of(context, AppMotion.standard);
  }

  @override
  void dispose() {
    _height.dispose();
    _rise.dispose();
    super.dispose();
  }

  void _onStatus(AnimationStatus status) {
    if (status != AnimationStatus.dismissed) return;
    // May fire inside build (no animations: sinking ends at once).
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _rise.isDismissed) setState(() => _last = null);
    });
  }

  /// Starts rising / sinking right away, from build: its clock then counts
  /// from this frame, like the reply actions and the "发送中" line that
  /// start in didUpdateWidget, so they all move in step.
  void _drive(bool visible) {
    final status = _rise.status;
    final going = visible
        ? status != AnimationStatus.forward && status != AnimationStatus.completed
        : status != AnimationStatus.reverse && status != AnimationStatus.dismissed;
    if (!going) return;
    visible ? _rise.forward() : _rise.reverse();
  }

  @override
  Widget build(BuildContext context) {
    final shown = widget.activity;
    if (shown != null) {
      _last = shown;
      _lastLevel = widget.speedLevel;
    }
    _drive(shown != null);
    final strip = _last;
    if (strip == null) return const SizedBox(width: double.infinity);
    // The chat page's pet stands on the strip: one mascot a screen, so
    // the whale tail steps aside while it does.
    final perches = PetPerchScope.maybeOf(context);
    return AnimatedBuilder(
      animation: _height,
      builder: (context, child) => Align(alignment: Alignment.topCenter, heightFactor: _height.value, child: child),
      child: Padding(
        padding: const EdgeInsets.only(bottom: 6),
        child: PetPerch(
          kind: PerchKind.strip,
          active: shown != null,
          child: DockCardFace(
            stadium: true,
            child: ValueListenableBuilder<PerchKind?>(
              valueListenable: perches?.occupied ?? _noPet,
              builder: (context, occupied, _) => ActivityStrip(
                activity: strip,
                speedLevel: _lastLevel,
                tokensPerSecond: widget.tokensPerSecond,
                onTap: shown == null ? null : widget.onTap,
                todoProgress: widget.todoProgress,
                whale: widget.showWhale && occupied != PerchKind.strip,
                showTokens: widget.showTokens,
                operatingSystem: widget.operatingSystem,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Outside a pet stage nothing ever stands on the strip.
final _noPet = ValueNotifier<PerchKind?>(null);

class ActivityStrip extends StatefulWidget {
  const ActivityStrip({
    super.key,
    required this.activity,
    this.speedLevel = 1,
    this.tokensPerSecond,
    this.onTap,
    this.whaleColor,
    this.todoProgress = true,
    this.whale = true,
    this.showTokens = true,
    this.operatingSystem,
  });

  final RunActivity activity;

  /// 鲸尾档位:0 等你,1–4 见 [SpeedGauge](见 [WhaleTail])。
  final int speedLevel;

  /// 长按时读一次当前估算速度。
  final double Function()? tokensPerSecond;
  final VoidCallback? onTap;

  /// 鲸尾颜色;缺省是 DeepSeek 蓝(深色模式提亮),等你时是警示色。
  final Color? whaleColor;

  /// 右端的待办进度;聊天页上方有待办条时关掉,免得说两遍。
  final bool todoProgress;

  /// 左端的鲸尾。宠物站在胶囊上或 `ui.json` 隐藏时收起(位置一起收掉,左右内边距相等)。
  final bool whale;

  /// Whether long-press stats include token speed (`ui.json` `hide: ["tokenCount"]`).
  final bool showTokens;

  /// 当前运行平台(`operatingSystemProvider`),用于混入对应平台的专属技巧。
  final String? operatingSystem;

  /// 长按后统计显示多久。
  static const statsFor = Duration(seconds: 4);

  @override
  State<ActivityStrip> createState() => _ActivityStripState();
}

class _ActivityStripState extends State<ActivityStrip> {
  Timer? _statsTimer;

  @override
  void dispose() {
    _statsTimer?.cancel();
    super.dispose();
  }

  void _showStats() {
    Feel.tick();
    _statsTimer?.cancel();
    _statsTimer = Timer(ActivityStrip.statsFor, () {
      if (mounted) setState(() => _statsTimer = null);
    });
    setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final dsh = DshColors.of(context);
    final a = widget.activity;
    final whale = widget.whaleColor ?? (a.waiting ? dsh.warning : whaleColorFor(theme.brightness));

    final glass = GlassSurface(
      tier: GlassTier.chrome,
      stadium: true,
      // One backdrop sample with the deck's other bars (chat page).
      grouped: true,
      onTap: widget.onTap,
      onLongPress: _showStats,
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 36),
        child: TweenAnimationBuilder<double>(
          tween: Tween(end: widget.whale ? 1 : 0),
          duration: AppMotion.of(context, AppMotion.standard),
          curve: AppMotion.std,
          builder: (context, t, _) => Padding(
            // 9 + whale: the tail's own air makes up the difference; without
            // it both ends are 14.
            padding: EdgeInsets.fromLTRB(14 - 5 * t, 6, 14, 6),
            child: Row(
              children: [
                if (t > 0)
                  ClipRect(
                    child: Align(
                      alignment: Alignment.centerLeft,
                      widthFactor: t,
                      child: Opacity(
                        opacity: t,
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            // 自己一层:鲸尾每帧在动,不连累玻璃里的其余内容重绘。
                            RepaintBoundary(
                              child: WhaleTail(level: widget.speedLevel, color: whale, height: 20),
                            ),
                            const SizedBox(width: 6),
                          ],
                        ),
                      ),
                    ),
                  ),
                Expanded(
                  child: LiveElapsed(
                    since: a.turnStart ?? a.since,
                    skew: a.skew,
                    builder: (context, elapsed) => _Line(
                      activity: a,
                      elapsed: elapsed,
                      stats: _statsTimer == null
                          ? null
                          : _stats(a, widget.tokensPerSecond?.call() ?? 0, showTokens: widget.showTokens),
                      operatingSystem: widget.operatingSystem,
                    ),
                  ),
                ),
                if (widget.todoProgress && a.todoTotal > 0) ...[
                  Container(
                    width: 0.5,
                    height: 14,
                    margin: const EdgeInsets.symmetric(horizontal: 10),
                    color: theme.colorScheme.outlineVariant,
                  ),
                  TodoProgress(done: a.todoDone, total: a.todoTotal),
                ],
              ],
            ),
          ),
        ),
      ),
    );
    return Semantics(
      button: widget.onTap != null,
      label: '${a.title} ${a.detail}',
      onTapHint: l10n.chatViewTurnTrace,
      onTap: widget.onTap,
      onLongPress: _showStats,
      excludeSemantics: true,
      child: isDesktop && widget.onTap != null
          ? Tooltip(message: l10n.chatViewTurnTrace, waitDuration: const Duration(milliseconds: 500), child: glass)
          : glass,
    );
  }

  /// 长按的那几秒:这一步多久了 + 估算的出字速度。
  static String? _stats(RunActivity a, double tps, {bool showTokens = true}) {
    final since = a.since;
    final step = since == null ? null : formatClock(LiveElapsed.elapsedSince(since, a.skew));
    final speed = showTokens
        ? (tps >= 1 ? appL10n.chatTokensPerSecond(tps.round()) : appL10n.chatNoTokensStreaming)
        : null;
    final parts = [if (step != null) appL10n.chatCurrentStep(step), ?speed];
    return parts.isEmpty ? null : parts.join(' · ');
  }
}

/// 标题 + 第二段(工具目标 / 自述 / 文案 / 统计)+ 本轮用时。
class _Line extends StatelessWidget {
  const _Line({required this.activity, required this.elapsed, this.stats, this.operatingSystem});

  final RunActivity activity;
  final Duration? elapsed;
  final String? stats;
  final String? operatingSystem;

  // Leave the transition unkeyed so AnimatedSwitcher assigns each fade its own key.
  // The same activity can return while an older copy is still fading out.
  static Widget _fade(Widget child, Animation<double> animation) => FadeTransition(opacity: animation, child: child);

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final dsh = DshColors.of(context);
    final a = activity;

    // Three tiers: what (title, onSurface 600) › on what (detail, secondary)
    // › colour (narration secondary, fun copy and the clock tertiary).
    final flavor = stats != null
        ? null
        : activityFlavor(a, runClock(), operatingSystem: operatingSystem, desktop: isDesktop);
    final secondary = colors.onSurfaceVariant;
    final body = theme.textTheme.bodySmall?.copyWith(height: 1.3);
    final spans = <TextSpan>[
      if (stats != null)
        TextSpan(
          text: stats,
          style: body?.copyWith(color: secondary),
        )
      else ...[
        if (a.detail.isNotEmpty)
          TextSpan(
            text: a.detail,
            style: a.detailIsCode
                ? AppType.mono(size: 12, color: secondary, height: 1.3)
                : body?.copyWith(color: secondary),
          ),
        if (flavor != null)
          TextSpan(
            text: a.detail.isNotEmpty ? ' · ${flavor.text}' : flavor.text,
            style: body?.copyWith(
              color: flavor.source == FlavorSource.narration && a.detail.isEmpty ? secondary : dsh.textTertiary,
            ),
          ),
      ],
    ];
    final second = spans.map((s) => s.text).join();

    final titleStyle = theme.textTheme.labelMedium?.copyWith(
      color: a.waiting ? dsh.warning : colors.onSurface,
      height: 1.3,
    );
    final clockStyle = AppType.tabular(
      theme.textTheme.labelSmall!.copyWith(fontSize: 12, color: a.waiting ? dsh.warning : dsh.textTertiary),
    );

    final switcher = AnimatedSwitcher(
      duration: AppMotion.of(context, isDesktop ? AppMotion.standard : AppMotion.quick),
      switchInCurve: isDesktop ? const Interval(0.45, 1.0, curve: AppMotion.enter) : Curves.linear,
      switchOutCurve: isDesktop ? const Interval(0.62, 1.0, curve: Curves.easeOut) : Curves.linear,
      transitionBuilder: !kIsWeb && defaultTargetPlatform == TargetPlatform.iOS
          ? _fade
          : AnimatedSwitcher.defaultTransitionBuilder,
      layoutBuilder: (current, previous) => Stack(alignment: Alignment.centerLeft, children: [...previous, ?current]),
      child: Row(
        key: ValueKey('${a.title}\u0000$second'),
        children: [
          TextShimmer(a.title, style: titleStyle, active: !a.waiting),
          if (second.isNotEmpty) ...[
            const SizedBox(width: 6),
            Flexible(
              child: Text.rich(
                TextSpan(children: spans),
                maxLines: 1,
                softWrap: false,
                overflow: TextOverflow.ellipsis,
              ),
            ),
          ],
        ],
      ),
    );
    return Row(
      children: [
        Expanded(child: isDesktop ? ClipRect(child: switcher) : switcher),
        if (elapsed != null) ...[const SizedBox(width: 8), Text(formatClock(elapsed!), style: clockStyle)],
      ],
    );
  }
}

/// `进度 3/5` + 一根 3dp 细条。
class TodoProgress extends StatelessWidget {
  const TodoProgress({super.key, required this.done, required this.total, this.barWidth = 30, this.showLabel = true});

  final int done;
  final int total;
  final double barWidth;
  final bool showLabel;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final dsh = DshColors.of(context);
    final fraction = total == 0 ? 0.0 : (done / total).clamp(0.0, 1.0);
    final duration = AppMotion.of(context, AppMotion.standard);
    final barColor = fraction >= 1 ? dsh.success : colors.primary;
    return Semantics(
      label: l10n.chatTodoProgress(done, total),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          RollingCount(
            showLabel ? l10n.chatProgress(done, total) : '$done/$total',
            style: AppType.tabular(theme.textTheme.labelSmall!.copyWith(fontSize: 12, color: dsh.textTertiary)),
          ),
          const SizedBox(width: 7),
          Container(
            width: barWidth,
            height: 3,
            alignment: Alignment.centerLeft,
            decoration: ShapeDecoration(color: colors.onSurface.withValues(alpha: 0.10), shape: const StadiumBorder()),
            child: TweenAnimationBuilder<double>(
              tween: Tween(end: fraction),
              duration: duration,
              curve: AppMotion.std,
              builder: (context, value, _) => FractionallySizedBox(
                widthFactor: value,
                child: AnimatedContainer(
                  duration: duration,
                  curve: AppMotion.std,
                  height: 3,
                  decoration: ShapeDecoration(color: barColor, shape: const StadiumBorder()),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
