// Everything 伙伴小屋 draws in Flutter on top of her: the top bar with her name and
// what she's up to, her speech card, the user's bubble, floating pills, invitations,
// the composer, and the first-run / arriving / failure screens. All surfaces follow
// the room's active CompanionAppearance theme (accent, brightness, backdrop).

import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../l10n/l10n.dart';
import '../../pets/pet_signals.dart';
import '../../pets/pet_state.dart';
import '../../state/companion_appearance_state.dart';
import '../common/fade_in.dart';
import '../common/pressable.dart';
import '../common/text_scramble.dart';
import '../common/text_shimmer.dart';
import '../common/typing_indicator.dart';
import '../pets/pet_sprite.dart';
import '../theme/app_icons.dart';
import '../theme/glass.dart';
import '../theme/motion.dart';
import '../theme/semantic_colors.dart';
import '../theme/shapes.dart';
import '../theme/surfaces.dart';
import 'companion_backdrop.dart';

/// Screen edge to floating controls, and their height (polish-guide.md §1).
const companionEdge = 12.0;
const _barHeight = 44.0;

// Over her stage (companion_page.dart): every glass here but the log's close
// button sits in one BackdropGroup and shares one backdrop read between them
// (`grouped: true`). They never overlap one another, so it looks the same.

/// What she's doing, for the line under her name.
enum CompanionActivity { idle, listening, thinking, speaking, sleeping, away, snacking, playing, resting }

class CompanionRoundButton extends StatelessWidget {
  const CompanionRoundButton({
    super.key,
    required this.icon,
    required this.label,
    required this.onTap,
    this.grouped = false,
    this.active = false,
  });

  final IconData icon;
  final String label;
  final VoidCallback onTap;

  /// In the room's top bar; not over the log, which has to blur the log.
  final bool grouped;

  /// Highlights the button with a gentle primary tint when its panel/log is open.
  final bool active;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final surfaces = DshSurfaces.of(context);
    final dark = theme.brightness == Brightness.dark;
    final style = active
        ? surfaces.chrome.copyWith(
            fill: Color.lerp(surfaces.chrome.fill, scheme.primary, dark ? 0.28 : 0.18),
            fallbackFill: Color.lerp(surfaces.chrome.fallbackFill, scheme.primary, dark ? 0.24 : 0.14),
            hairline: scheme.primary.withValues(alpha: dark ? 0.55 : 0.35),
          )
        : null;

    return Pressable(
      onTap: onTap,
      semanticLabel: label,
      child: GlassSurface(
        tier: GlassTier.chrome,
        style: style,
        grouped: grouped,
        circle: true,
        child: SizedBox.square(
          dimension: _barHeight,
          child: AnimatedSwitcher(
            duration: AppMotion.of(context, AppMotion.quick),
            child: Icon(
              icon,
              key: ValueKey((icon, active)),
              size: 20,
              color: active ? scheme.primary : scheme.onSurface,
            ),
          ),
        ),
      ),
    );
  }
}

/// What she's doing, in a word or two (her name plate, the full log's header).
String companionActivityLabel(BuildContext context, CompanionActivity activity) {
  final l10n = context.l10n;
  return switch (activity) {
    CompanionActivity.idle => l10n.companionStatusIdle,
    CompanionActivity.listening => l10n.companionStatusListening,
    CompanionActivity.thinking => l10n.companionStatusThinking,
    CompanionActivity.speaking => l10n.companionStatusSpeaking,
    CompanionActivity.sleeping => l10n.companionStatusSleeping,
    CompanionActivity.away => l10n.companionStatusAway,
    CompanionActivity.snacking => l10n.companionStatusSnacking,
    CompanionActivity.playing => l10n.companionStatusPlaying,
    CompanionActivity.resting => l10n.companionStatusResting,
  };
}

/// The colour of the dot beside [companionActivityLabel].
Color companionActivityDot(BuildContext context, CompanionActivity activity) {
  final colors = DshColors.of(context);
  final scheme = Theme.of(context).colorScheme;
  return switch (activity) {
    CompanionActivity.thinking || CompanionActivity.speaking => scheme.primary,
    CompanionActivity.listening => colors.success,
    CompanionActivity.sleeping || CompanionActivity.away => colors.textTertiary,
    CompanionActivity.idle => scheme.primary.withValues(alpha: 0.78),
    CompanionActivity.snacking => colors.warning,
    CompanionActivity.playing => colors.info,
    CompanionActivity.resting => const Color(0xFF6EB5A8),
  };
}

/// Her name and what she's doing: a refined floating glass capsule with a subtle
/// glowing status indicator and smooth vertical status transitions.
class CompanionNamePlate extends StatelessWidget {
  const CompanionNamePlate({super.key, required this.name, required this.activity, this.status, this.onTap});

  final String name;
  final CompanionActivity activity;

  /// Says more than [activity]'s word would (「去阿哲家串门了」).
  final String? status;
  final VoidCallback? onTap;

  bool get _lively =>
      activity == CompanionActivity.listening ||
      activity == CompanionActivity.thinking ||
      activity == CompanionActivity.speaking;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = DshColors.of(context);
    final status = this.status ?? companionActivityLabel(context, activity);
    final dot = companionActivityDot(context, activity);
    final duration = AppMotion.of(context, AppMotion.standard);
    final statusStyle = theme.textTheme.labelMedium?.copyWith(
      color: _lively ? theme.colorScheme.onSurfaceVariant : colors.textTertiary,
      fontWeight: _lively ? FontWeight.w500 : FontWeight.w400,
    );
    final thinking = activity == CompanionActivity.thinking;
    final useScramble = AppMotion.textScramble(context);

    final plate = GlassSurface(
      tier: GlassTier.chrome,
      grouped: true,
      stadium: true,
      child: SizedBox(
        height: _barHeight,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Flexible(
                child: Text(
                  name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w600, letterSpacing: 0.1),
                ),
              ),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 9),
                child: Container(
                  width: 1,
                  height: 12,
                  color: theme.colorScheme.onSurface.withValues(alpha: 0.14),
                ),
              ),
              AnimatedContainer(
                duration: duration,
                curve: AppMotion.std,
                width: 7,
                height: 7,
                decoration: BoxDecoration(
                  color: dot,
                  shape: BoxShape.circle,
                  boxShadow: _lively
                      ? [BoxShadow(color: dot.withValues(alpha: 0.55), blurRadius: 7, spreadRadius: 1.5)]
                      : const [],
                ),
              ),
              const SizedBox(width: 6),
              if (useScramble)
                _CompanionScrambleStatus(text: status, style: statusStyle, shimmer: thinking)
              else
                AnimatedSwitcher(
                  duration: duration,
                  switchInCurve: AppMotion.enter,
                  switchOutCurve: AppMotion.exit,
                  transitionBuilder: (child, animation) => FadeTransition(
                    opacity: animation,
                    child: SlideTransition(
                      position: Tween(begin: const Offset(0, 0.22), end: Offset.zero).animate(animation),
                      child: child,
                    ),
                  ),
                  child: TextShimmer(
                    status,
                    key: ValueKey(activity),
                    maxLines: 1,
                    style: statusStyle,
                    active: thinking,
                  ),
                ),
            ],
          ),
        ),
      ),
    );

    final label = '$name，$status';
    if (onTap != null) {
      return Pressable(onTap: onTap, semanticLabel: label, child: plate);
    }
    return Semantics(
      label: label,
      child: ExcludeSemantics(child: plate),
    );
  }
}

/// 伙伴名牌开启字符解码（[AppMotion.textScramble]）时的状态词容器：
/// 状态切换先做 0px 零抖动解码，进入思考态解码落定后再柔和接棒 [TextShimmer]，两者不叠播。
class _CompanionScrambleStatus extends StatefulWidget {
  const _CompanionScrambleStatus({required this.text, required this.style, required this.shimmer});

  final String text;
  final TextStyle? style;
  final bool shimmer;

  @override
  State<_CompanionScrambleStatus> createState() => _CompanionScrambleStatusState();
}

class _CompanionScrambleStatusState extends State<_CompanionScrambleStatus> {
  // TextScramble 默认 220ms / 35ms = 7 步 (245ms)，待解码完全落定后再接思考扫光。
  static const _settleDelay = Duration(milliseconds: 260);

  Timer? _timer;
  bool _scrambling = false;
  bool _pendingMountScramble = false;

  @override
  void didUpdateWidget(_CompanionScrambleStatus oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.text == widget.text) return;
    _timer?.cancel();
    _pendingMountScramble = true;
    if (widget.shimmer) {
      _scrambling = true;
      _timer = Timer(_settleDelay, () {
        if (!mounted) return;
        setState(() {
          _scrambling = false;
          _pendingMountScramble = false;
        });
      });
    } else {
      _scrambling = false;
      _timer = null;
    }
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (widget.shimmer && !_scrambling && AppMotion.textShimmer(context)) {
      return TextShimmer(widget.text, maxLines: 1, style: widget.style, active: true);
    }
    return TextScramble(widget.text, maxLines: 1, style: widget.style, animateOnMount: _pendingMountScramble);
  }
}

/// Fades in and rises softly; uses the fluid rise spring when fluid motion is enabled.
class _Rise extends StatelessWidget {
  const _Rise({required this.child, this.onFrame});

  final Widget? child;
  final VoidCallback? onFrame;

  @override
  Widget build(BuildContext context) {
    final fluid = AppMotion.fluid(context);
    final duration = AppMotion.of(context, fluid ? AppMotion.riseCurve.duration : AppMotion.standard);
    final fadeDuration = AppMotion.of(context, AppMotion.standard);
    return AnimatedSize(
      duration: fadeDuration,
      curve: AppMotion.glide,
      alignment: Alignment.bottomCenter,
      onEnd: onFrame,
      child: AnimatedSwitcher(
        duration: duration,
        switchInCurve: AppMotion.enter,
        switchOutCurve: AppMotion.exit,
        layoutBuilder: (current, previous) =>
            Stack(alignment: Alignment.bottomCenter, children: [...previous, ?current]),
        transitionBuilder: (child, animation) {
          final opacity = CurvedAnimation(
            parent: animation,
            curve: const Interval(0.0, 0.72, curve: AppMotion.enter),
          );
          final slide = fluid
              ? CurvedAnimation(parent: animation, curve: AppMotion.riseCurve)
              : animation;
          final transition = FadeTransition(
            opacity: opacity,
            child: SlideTransition(
              position: Tween(begin: Offset(0, fluid ? 0.12 : 0.06), end: Offset.zero).animate(slide),
              child: child,
            ),
          );
          if (onFrame == null) return transition;
          return AnimatedBuilder(
            animation: animation,
            child: transition,
            builder: (_, child) {
              onFrame!();
              return child!;
            },
          );
        },
        child: child ?? const SizedBox(key: ValueKey('nothing'), width: double.infinity),
      ),
    );
  }
}

/// What she says: a refined glass dialogue card with subtle speaker indicator,
/// pull-down history affordance, soft top feathering, and a fluid thinking pill.
///
/// Must not depend on [L10n] directly so standalone tests without localization
/// delegates can mount it safely.
class CompanionSpeech extends StatelessWidget {
  const CompanionSpeech({
    super.key,
    this.text,
    this.thinking = false,
    this.error = false,
    this.onPullBack,
    this.textKey,
    this.onFrame,
    this.speakerName,
    this.activity,
  });

  final String? text;
  final bool thinking;
  final bool error;
  final Key? textKey;

  /// Optional speaker tag rendered delicately in the card header.
  final String? speakerName;

  /// Optional live activity to tint the speaker indicator dot.
  final CompanionActivity? activity;

  /// Schedules a read after this frame's paint, including a scroll or fade.
  final VoidCallback? onFrame;

  /// Pulling down past the top of what she just said: read further back.
  final VoidCallback? onPullBack;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final colors = DshColors.of(context);
    final dark = theme.brightness == Brightness.dark;
    final baseGlass = companionCardGlass(context);
    final words = text;

    Widget? bubble;
    if (thinking && words == null) {
      bubble = Align(
        key: const ValueKey('thinking'),
        alignment: Alignment.centerLeft,
        child: GlassSurface(
          tier: GlassTier.card,
          style: baseGlass.copyWith(
            hairline: scheme.primary.withValues(alpha: dark ? 0.34 : 0.24),
          ),
          grouped: true,
          borderRadius: const BorderRadius.only(
            topLeft: Radius.circular(20),
            topRight: Radius.circular(20),
            bottomRight: Radius.circular(20),
            bottomLeft: Radius.circular(8),
          ),
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 13),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 7,
                height: 7,
                decoration: BoxDecoration(
                  color: scheme.primary,
                  shape: BoxShape.circle,
                  boxShadow: [BoxShadow(color: scheme.primary.withValues(alpha: 0.5), blurRadius: 6, spreadRadius: 1)],
                ),
              ),
              if (speakerName case final name? when name.isNotEmpty) ...[
                const SizedBox(width: 8),
                Flexible(
                  child: Text(
                    name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.labelMedium?.copyWith(
                      color: scheme.onSurfaceVariant,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ],
              const SizedBox(width: 10),
              Builder(
                builder: (context) => Visibility.of(context)
                    ? TypingIndicator(color: scheme.primary.withValues(alpha: 0.85))
                    : const SizedBox.square(dimension: 18),
              ),
            ],
          ),
        ),
      );
    } else if (words != null) {
      // Reserve headroom for the delicate header bar while keeping total height
      // strictly within the 0.26*height + 40 geometry budget.
      final hasHeader = (speakerName != null && speakerName!.isNotEmpty) || onPullBack != null || error;
      final headerReserve = hasHeader ? 20.0 : 0.0;
      final maxHeight = math.max(56.0, MediaQuery.sizeOf(context).height * 0.26 - headerReserve);
      final dotColor = error
          ? colors.danger
          : (activity != null ? companionActivityDot(context, activity!) : scheme.primary);
      final cardStyle = error
          ? baseGlass.copyWith(
              hairline: colors.danger.withValues(alpha: dark ? 0.52 : 0.38),
              rim: colors.danger.withValues(alpha: dark ? 0.30 : 0.22),
            )
          : baseGlass;

      bubble = Semantics(
        key: const ValueKey('words'),
        liveRegion: true,
        child: SizedBox(
          width: double.infinity,
          child: GlassSurface(
            tier: GlassTier.card,
            style: cardStyle,
            grouped: true,
            borderRadius: const BorderRadius.only(
              topLeft: Radius.circular(24),
              topRight: Radius.circular(24),
              bottomRight: Radius.circular(24),
              bottomLeft: Radius.circular(10),
            ),
            padding: EdgeInsets.fromLTRB(18, hasHeader ? 10 : 12, 18, 13),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (hasHeader)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 5),
                    child: SizedBox(
                      height: 18,
                      child: Stack(
                        alignment: Alignment.center,
                        children: [
                          if (onPullBack != null)
                            GestureDetector(
                              behavior: HitTestBehavior.opaque,
                              onTap: onPullBack,
                              child: Padding(
                                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
                                child: Container(
                                  width: 28,
                                  height: 3,
                                  decoration: BoxDecoration(
                                    color: scheme.onSurface.withValues(alpha: 0.22),
                                    borderRadius: BorderRadius.circular(2),
                                  ),
                                ),
                              ),
                            ),
                          Row(
                            children: [
                              if (error) ...[
                                Icon(AppIcons.warning, size: 13, color: colors.danger),
                                const SizedBox(width: 6),
                              ] else if (speakerName != null && speakerName!.isNotEmpty) ...[
                                Container(
                                  width: 6,
                                  height: 6,
                                  decoration: BoxDecoration(
                                    color: dotColor,
                                    shape: BoxShape.circle,
                                    boxShadow: [BoxShadow(color: dotColor.withValues(alpha: 0.45), blurRadius: 5)],
                                  ),
                                ),
                                const SizedBox(width: 7),
                              ],
                              if (speakerName case final name? when name.isNotEmpty)
                                Flexible(
                                  child: Text(
                                    name,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: theme.textTheme.labelMedium?.copyWith(
                                      color: error ? colors.danger : scheme.onSurfaceVariant,
                                      fontWeight: FontWeight.w600,
                                      letterSpacing: 0.2,
                                    ),
                                  ),
                                ),
                            ],
                          ),
                        ],
                      ),
                    ),
                  ),
                ConstrainedBox(
                  constraints: BoxConstraints(maxHeight: maxHeight),
                  child: ShaderMask(
                    blendMode: BlendMode.dstIn,
                    shaderCallback: (rect) => const LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      stops: [0, 0.08, 1],
                      colors: [Color(0x00FFFFFF), Color(0xFFFFFFFF), Color(0xFFFFFFFF)],
                    ).createShader(rect),
                    child: _PullBack(
                      onPull: onPullBack,
                      onFrame: onFrame,
                      child: SingleChildScrollView(
                        reverse: true,
                        // Even a short line can be pulled on.
                        physics: onPullBack == null
                            ? null
                            : const AlwaysScrollableScrollPhysics(parent: ClampingScrollPhysics()),
                        child: Padding(
                          padding: const EdgeInsets.only(top: 4),
                          child: Text(
                            words,
                            key: textKey,
                            style: theme.textTheme.bodyLarge?.copyWith(
                              height: 1.56,
                              color: error ? colors.danger : scheme.onSurface,
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    }
    return _Rise(onFrame: onFrame, child: bubble);
  }
}

/// A finger dragging past the oldest end of a reversed scroll view, far enough
/// to mean it: [onPull], once per drag.
class _PullBack extends StatefulWidget {
  const _PullBack({required this.onPull, required this.child, this.onFrame});

  final VoidCallback? onPull;
  final Widget child;
  final VoidCallback? onFrame;

  @override
  State<_PullBack> createState() => _PullBackState();
}

class _PullBackState extends State<_PullBack> {
  static const _far = 48.0;
  double _pulled = 0;
  bool _fired = false;

  bool _onNotification(ScrollNotification notification) {
    if (notification.depth == 0) widget.onFrame?.call();
    final pull = widget.onPull;
    if (pull == null) return false;
    switch (notification) {
      case ScrollStartNotification():
        _pulled = 0;
        _fired = false;
      // In a reversed view the oldest end is the far end: past it is positive.
      case OverscrollNotification(:final overscroll, :final dragDetails?):
        // Down past the edge adds; any way back takes it off again.
        final dy = dragDetails.delta.dy;
        _pulled = math.max(0.0, _pulled + (dy > 0 && overscroll > 0 ? overscroll : -dy.abs()));
        if (!_fired && _pulled > _far) {
          _fired = true;
          pull();
        }
      case ScrollUpdateNotification(:final dragDetails?) when dragDetails.delta.dy < 0:
        _pulled = math.max(0.0, _pulled + dragDetails.delta.dy);
      default:
        break;
    }
    return false;
  }

  @override
  Widget build(BuildContext context) => NotificationListener<ScrollMetricsNotification>(
    onNotification: (notification) {
      if (notification.depth == 0) widget.onFrame?.call();
      return false;
    },
    child: NotificationListener<ScrollNotification>(onNotification: _onNotification, child: widget.child),
  );
}

/// What the person just said, until she starts answering: a refined sculpted
/// accent speech bubble with top highlight edge and gentle elevation.
class CompanionMyLine extends StatelessWidget {
  const CompanionMyLine({super.key, this.text});

  final String? text;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final dark = theme.brightness == Brightness.dark;
    final line = text;
    final start = scheme.primary.withValues(alpha: dark ? 0.92 : 0.94);
    final end = Color.lerp(scheme.primary, scheme.primaryContainer, dark ? 0.22 : 0.14)!;

    return _Rise(
      child: line == null
          ? null
          : Align(
              key: ValueKey(line),
              alignment: Alignment.centerRight,
              child: ConstrainedBox(
                constraints: BoxConstraints(maxWidth: MediaQuery.sizeOf(context).width * 0.76),
                child: Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment.topLeft,
                        end: Alignment.bottomRight,
                        colors: [start, end],
                      ),
                      borderRadius: const BorderRadius.only(
                        topLeft: Radius.circular(20),
                        topRight: Radius.circular(20),
                        bottomLeft: Radius.circular(20),
                        bottomRight: Radius.circular(7),
                      ),
                      border: Border.all(
                        color: Colors.white.withValues(alpha: dark ? 0.22 : 0.32),
                        width: 0.6,
                      ),
                      boxShadow: [
                        BoxShadow(
                          color: scheme.primary.withValues(alpha: dark ? 0.22 : 0.18),
                          blurRadius: 16,
                          offset: const Offset(0, 6),
                        ),
                      ],
                    ),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 15, vertical: 10),
                      child: Text(
                        line,
                        maxLines: 3,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.bodyMedium?.copyWith(
                          height: 1.45,
                          color: scheme.onPrimary,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
    );
  }
}

/// A small pill floating over the input: a first-time hint, or something that
/// needs the person elsewhere.
class CompanionPill extends StatelessWidget {
  const CompanionPill({super.key, required this.icon, required this.label, this.onTap, this.tone, this.lines = 1});

  final IconData icon;
  final String label;
  final VoidCallback? onTap;
  final Color? tone;

  /// How many lines [label] may take before it is cut short.
  final int lines;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final tint = tone ?? scheme.primary;
    final pill = GlassSurface(
      tier: GlassTier.pill,
      style: companionCardGlass(context),
      grouped: true,
      stadium: true,
      padding: EdgeInsets.fromLTRB(9, 7, onTap == null ? 14 : 11, 7),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 24,
            height: 24,
            decoration: BoxDecoration(color: tint.withValues(alpha: 0.18), shape: BoxShape.circle),
            child: Icon(icon, size: 14, color: tint),
          ),
          const SizedBox(width: 8),
          Flexible(
            child: Text(
              label,
              maxLines: lines,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.labelLarge?.copyWith(fontWeight: FontWeight.w500),
            ),
          ),
          if (onTap != null) ...[
            const SizedBox(width: 4),
            Icon(AppIcons.disclosure, size: 14, color: DshColors.of(context).textTertiary),
          ],
        ],
      ),
    );
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Center(
        child: onTap == null ? pill : Pressable(onTap: onTap, child: pill),
      ),
    );
  }
}

/// How well she knows the person: four small pearls, lit up to the step, and its name.
class CompanionBondMeter extends StatelessWidget {
  const CompanionBondMeter({super.key, required this.step, required this.label});

  final int step;
  final String label;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = DshColors.of(context);
    const pearl = Color(0xFFFF9DB5);
    return Semantics(
      label: label,
      child: ExcludeSemantics(
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(label, style: theme.textTheme.bodyMedium?.copyWith(color: colors.textTertiary)),
            const SizedBox(width: 8),
            for (var i = 0; i < 4; i++)
              Padding(
                padding: const EdgeInsets.only(left: 3.5),
                child: AnimatedContainer(
                  duration: AppMotion.of(context, AppMotion.standard),
                  width: i == step ? 12 : 6,
                  height: 6,
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(3),
                    color: i <= step ? pearl : colors.textTertiary.withValues(alpha: 0.28),
                    boxShadow: i <= step
                        ? [BoxShadow(color: pearl.withValues(alpha: 0.4), blurRadius: 5)]
                        : const [],
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// The seaweed green her cushion and the resting dot share.
const _seaweed = Color(0xFF6EB5A8);

/// Her invitation to rest on the cushion, above the input (Pro C452 §6): a quiet
/// refined card with icon badge, spring-pressable pill actions, and a soft fuse.
class CompanionInvite extends StatelessWidget {
  const CompanionInvite({
    super.key,
    required this.ticket,
    required this.text,
    required this.accept,
    required this.decline,
    required this.onAccept,
    required this.onDecline,
    this.remaining,
    this.total = const Duration(seconds: 8),
    this.mark,
  });

  /// The invitation shown, or null for none.
  final String? ticket;
  final String text;
  final String accept;
  final String decline;
  final VoidCallback onAccept;
  final VoidCallback onDecline;

  /// Until it goes by itself; null while it is held.
  final Duration? remaining;
  final Duration total;

  /// What the offer is about, at a glance; her cushion by default.
  final Widget? mark;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final id = ticket;
    final left = remaining;
    final card = id == null
        ? null
        : Padding(
            key: ValueKey('invite-$id'),
            padding: const EdgeInsets.only(bottom: 8),
            child: Semantics(
              container: true,
              explicitChildNodes: true,
              child: GlassSurface(
                tier: GlassTier.card,
                style: companionCardGlass(context),
                grouped: true,
                borderRadius: BorderRadius.circular(24),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 14, 16, 0),
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Container(
                            width: 36,
                            height: 36,
                            decoration: BoxDecoration(
                              color: scheme.primary.withValues(alpha: 0.14),
                              borderRadius: BorderRadius.circular(12),
                              border: Border.all(color: scheme.primary.withValues(alpha: 0.22), width: 0.6),
                            ),
                            child: Center(
                              child: ExcludeSemantics(child: mark ?? const CompanionCushionMark()),
                            ),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Padding(
                              padding: const EdgeInsets.only(top: 2),
                              child: Text(text, style: theme.textTheme.bodyLarge?.copyWith(height: 1.48)),
                            ),
                          ),
                        ],
                      ),
                    ),
                    Padding(
                      padding: const EdgeInsets.fromLTRB(14, 10, 14, 12),
                      // Side by side while they fit, one above the other in large type.
                      child: OverflowBar(
                        alignment: MainAxisAlignment.end,
                        overflowAlignment: OverflowBarAlignment.end,
                        spacing: 8,
                        overflowSpacing: 6,
                        children: [
                          Pressable(
                            child: TextButton(
                              style: TextButton.styleFrom(
                                foregroundColor: scheme.onSurfaceVariant,
                                backgroundColor: scheme.onSurface.withValues(alpha: 0.06),
                                shape: const StadiumBorder(),
                                padding: const EdgeInsets.symmetric(horizontal: 16),
                                minimumSize: const Size(0, 38),
                                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                              ),
                              onPressed: onDecline,
                              child: Text(decline),
                            ),
                          ),
                          Pressable(
                            child: FilledButton(
                              style: FilledButton.styleFrom(
                                shape: const StadiumBorder(),
                                padding: const EdgeInsets.symmetric(horizontal: 20),
                                minimumSize: const Size(0, 38),
                                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                              ),
                              onPressed: onAccept,
                              child: Text(accept),
                            ),
                          ),
                        ],
                      ),
                    ),
                    if (left != null && !AppMotion.reduced(context))
                      _Fuse(
                        key: ValueKey('fuse-$id-${left.inMilliseconds ~/ 250}'),
                        from: (left.inMilliseconds / total.inMilliseconds).clamp(0.0, 1.0),
                        duration: left,
                      ),
                  ],
                ),
              ),
            ),
          );
    return _Rise(child: card);
  }
}

/// How long the invitation still waits: a hairline closing in from both ends.
class _Fuse extends StatelessWidget {
  const _Fuse({super.key, required this.from, required this.duration});

  final double from;
  final Duration duration;

  @override
  Widget build(BuildContext context) => TweenAnimationBuilder<double>(
    tween: Tween(begin: from, end: 0),
    duration: duration,
    builder: (context, t, _) => Padding(
      padding: const EdgeInsets.fromLTRB(24, 0, 24, 7),
      child: Center(
        child: FractionallySizedBox(
          widthFactor: t,
          child: Container(
            height: 2.5,
            decoration: BoxDecoration(
              gradient: LinearGradient(
                colors: [
                  _seaweed.withValues(alpha: 0.25),
                  _seaweed.withValues(alpha: 0.72),
                  _seaweed.withValues(alpha: 0.25),
                ],
              ),
              borderRadius: BorderRadius.circular(2),
            ),
          ),
        ),
      ),
    ),
  );
}

/// Her seaweed cushion, small: what the invitation is about, at a glance.
class CompanionCushionMark extends StatelessWidget {
  const CompanionCushionMark({super.key});

  @override
  Widget build(BuildContext context) => const CustomPaint(size: Size(24, 17), painter: _CushionPainter());
}

class _CushionPainter extends CustomPainter {
  const _CushionPainter();

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width;
    final h = size.height;
    const shade = Color(0xFF3F8C7F);
    const light = Color(0xFF8ED2C3);
    // Leaf blades behind it on the right, like the one in her room.
    Path leaf(double baseX, double tipX, double tipY, double lean) => Path()
      ..moveTo(baseX - w * 0.05, h * 0.56)
      ..quadraticBezierTo(baseX - w * 0.06 + lean, h * 0.2, tipX, tipY)
      ..quadraticBezierTo(baseX + w * 0.07 + lean, h * 0.26, baseX + w * 0.05, h * 0.56)
      ..close();
    final blade = Paint()..color = _seaweed;
    canvas
      ..drawPath(leaf(w * 0.74, w * 0.78, 0, -w * 0.02), blade)
      ..drawPath(leaf(w * 0.86, w * 0.99, h * 0.1, w * 0.05), blade)
      ..drawRRect(RRect.fromLTRBR(0, h * 0.4, w, h, Radius.elliptical(w / 2, h * 0.32)), Paint()..color = shade)
      ..drawOval(Rect.fromLTRB(w * 0.04, h * 0.34, w * 0.96, h * 0.78), Paint()..color = light)
      // The quilting across the top.
      ..drawPath(
        Path()
          ..moveTo(w * 0.18, h * 0.58)
          ..quadraticBezierTo(w * 0.34, h * 0.48, w * 0.5, h * 0.57)
          ..quadraticBezierTo(w * 0.66, h * 0.66, w * 0.82, h * 0.56),
        Paint()
          ..color = _seaweed
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.3
          ..strokeCap = StrokeCap.round,
      );
  }

  @override
  bool shouldRepaint(_CushionPainter oldDelegate) => false;
}

class CompanionComposer extends StatelessWidget {
  const CompanionComposer({
    super.key,
    required this.input,
    required this.focus,
    required this.hint,
    required this.running,
    required this.busy,
    required this.listening,
    required this.voiceAvailable,
    required this.onSend,
    required this.onStop,
    required this.onVoice,
    this.onUserInput,
    this.onCall,
  });

  /// 语音通话 with her; null hides the key.
  final VoidCallback? onCall;

  /// The person tapped into the field or typed: not text set by the page.
  final VoidCallback? onUserInput;

  final TextEditingController input;
  final FocusNode focus;
  final String hint;
  final bool running;
  final bool busy;
  final bool listening;
  final bool voiceAvailable;
  final VoidCallback onSend;
  final VoidCallback onStop;
  final VoidCallback onVoice;

  /// Round keys sit concentric in the capsule (polish-guide.md §1).
  static const _keySize = 40.0;
  static const _keyInset = 6.0;

  /// Text or focus changes rebuild the composer, not her room.
  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([input, focus]),
    builder: (context, _) => _buildComposer(context),
  );

  Widget _buildComposer(BuildContext context) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final colors = DshColors.of(context);
    final dark = theme.brightness == Brightness.dark;
    final hasText = input.text.trim().isNotEmpty;
    final focused = focus.hasFocus;

    final Widget key;
    if (hasText) {
      key = _ComposerKey(
        key: const ValueKey('send'),
        icon: AppIcons.send,
        label: l10n.companionSend,
        filled: true,
        glow: !busy,
        onTap: busy ? null : onSend,
      );
    } else if (running) {
      key = _ComposerKey(
        key: const ValueKey('stop'),
        icon: AppIcons.stopGenerating,
        label: l10n.companionStop,
        filled: true,
        glow: true,
        onTap: onStop,
      );
    } else if (voiceAvailable) {
      key = _ComposerKey(
        key: ValueKey(listening ? 'listening' : 'voice'),
        icon: listening ? AppIcons.stopGenerating : AppIcons.voice,
        label: l10n.companionVoice,
        filled: listening,
        glow: listening,
        onTap: onVoice,
      );
    } else {
      key = _ComposerKey(key: const ValueKey('idle'), icon: AppIcons.send, label: l10n.companionSend, filled: false);
    }

    final baseStyle = companionCardGlass(context);
    final style = listening
        ? baseStyle.copyWith(
            hairline: colors.success.withValues(alpha: dark ? 0.56 : 0.44),
            rim: colors.success.withValues(alpha: dark ? 0.36 : 0.28),
          )
        : focused
        ? baseStyle.copyWith(
            hairline: scheme.primary.withValues(alpha: dark ? 0.52 : 0.40),
            rim: scheme.primary.withValues(alpha: dark ? 0.36 : 0.26),
          )
        : baseStyle;

    return GlassSurface(
      tier: GlassTier.chrome,
      style: style,
      grouped: true,
      borderRadius: BorderRadius.circular(_keySize / 2 + _keyInset),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(18, _keyInset, _keyInset, _keyInset),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            if (listening)
              Padding(
                padding: const EdgeInsets.only(right: 10, bottom: 16),
                child: Container(
                  width: 8,
                  height: 8,
                  decoration: BoxDecoration(
                    color: colors.success,
                    shape: BoxShape.circle,
                    boxShadow: [BoxShadow(color: colors.success.withValues(alpha: 0.55), blurRadius: 7, spreadRadius: 1)],
                  ),
                ),
              ),
            Expanded(
              child: ConstrainedBox(
                constraints: const BoxConstraints(minHeight: _keySize),
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: TextField(
                    controller: input,
                    focusNode: focus,
                    onTap: onUserInput,
                    onChanged: onUserInput == null ? null : (_) => onUserInput!(),
                    minLines: 1,
                    maxLines: 4,
                    textInputAction: TextInputAction.newline,
                    style: theme.textTheme.bodyLarge,
                    decoration: InputDecoration(
                      isCollapsed: true,
                      filled: false,
                      border: InputBorder.none,
                      enabledBorder: InputBorder.none,
                      focusedBorder: InputBorder.none,
                      contentPadding: const EdgeInsets.symmetric(vertical: 8),
                      hintText: listening ? l10n.companionListening : hint,
                      hintStyle: theme.textTheme.bodyLarge?.copyWith(
                        color: listening ? colors.success : colors.textTertiary,
                      ),
                    ),
                  ),
                ),
              ),
            ),
            const SizedBox(width: 8),
            if (onCall != null && !hasText && !running) ...[
              _ComposerKey(icon: AppIcons.call, label: l10n.speechCallTile, filled: false, onTap: onCall),
              const SizedBox(width: 4),
            ],
            AnimatedSwitcher(
              duration: AppMotion.of(context, AppMotion.quick),
              switchInCurve: AppMotion.enter,
              transitionBuilder: (child, animation) => FadeTransition(
                opacity: animation,
                child: ScaleTransition(scale: Tween(begin: 0.80, end: 1.0).animate(animation), child: child),
              ),
              child: key,
            ),
          ],
        ),
      ),
    );
  }
}

class _ComposerKey extends StatelessWidget {
  const _ComposerKey({
    super.key,
    required this.icon,
    required this.label,
    required this.filled,
    this.glow = false,
    this.onTap,
  });

  final IconData icon;
  final String label;
  final bool filled;
  final bool glow;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final enabled = onTap != null;
    return Pressable(
      onTap: onTap,
      enabled: enabled,
      semanticLabel: label,
      child: AnimatedContainer(
        duration: AppMotion.of(context, AppMotion.quick),
        width: CompanionComposer._keySize,
        height: CompanionComposer._keySize,
        decoration: BoxDecoration(
          color: filled ? scheme.primary.withValues(alpha: enabled ? 1 : 0.45) : Colors.transparent,
          shape: BoxShape.circle,
          boxShadow: filled && glow && enabled
              ? [BoxShadow(color: scheme.primary.withValues(alpha: 0.36), blurRadius: 12, offset: const Offset(0, 3))]
              : const [],
        ),
        child: Icon(
          icon,
          size: 20,
          color: filled ? scheme.onPrimary : scheme.onSurfaceVariant.withValues(alpha: enabled ? 1 : 0.42),
        ),
      ),
    );
  }
}

/// The room's backdrop for screens without her Live2D stage: now follows the
/// user's [CompanionAppearance] instead of a fixed blue gradient.
class CompanionWater extends ConsumerWidget {
  const CompanionWater({super.key, required this.child, this.appearanceOverride});

  final Widget child;
  final CompanionAppearance? appearanceOverride;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final CompanionAppearance appearance = appearanceOverride ?? ref.watch(companionAppearanceProvider);
    return CompanionRoomBackdrop(appearance: appearance, child: child);
  }
}

/// The little pixel whale girl the app already ships: on first run and when
/// something failed, she stands in for the Live2D one.
class CompanionPixelWhale extends ConsumerWidget {
  const CompanionPixelWhale({super.key, this.state = PetStateName.idle, this.bodyHeight = 92});

  final PetStateName state;

  /// Roughly how tall she should be, in logical pixels.
  final double bodyHeight;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final pack = ref.watch(petPackProvider('whale-girl')).value;
    final dpr = MediaQuery.devicePixelRatioOf(context);
    if (pack == null) return SizedBox(height: bodyHeight);
    // Whole device pixels per art pixel, or pixel art goes soft.
    final k = math.max(1, (bodyHeight * dpr / pack.contentBox.height).round());
    final scale = k / dpr;
    return SizedBox(
      width: pack.canvas.width * scale,
      height: pack.canvas.height * scale,
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          Positioned.fill(
            child: PetSprite(pack: pack, anim: pack.animFor(state), scale: scale),
          ),
        ],
      ),
    );
  }
}

/// First run, and the way back when she couldn't load: framed on a luminous glass
/// card with soft halo and staggered entrance.
class CompanionWelcome extends StatelessWidget {
  const CompanionWelcome({
    super.key,
    required this.title,
    required this.message,
    required this.action,
    required this.busy,
    required this.onAction,
    this.state = PetStateName.idle,
    this.error,
    this.secondary,
    this.onSecondary,
    this.tertiary,
    this.onTertiary,
  });

  final String title;
  final String message;
  final String action;
  final bool busy;
  final VoidCallback onAction;

  /// A quieter second way, under the button.
  final String? secondary;
  final VoidCallback? onSecondary;

  /// One more way in under the others (创意工坊).
  final String? tertiary;
  final VoidCallback? onTertiary;
  final PetStateName state;
  final String? error;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final colors = DshColors.of(context);
    return CompanionWater(
      child: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 64),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 372),
              child: FadeSlideIn(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Stack(
                      alignment: Alignment.center,
                      children: [
                        Container(
                          width: 132,
                          height: 132,
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            gradient: RadialGradient(
                              colors: [
                                scheme.primary.withValues(alpha: 0.24),
                                scheme.primary.withValues(alpha: 0.0),
                              ],
                            ),
                          ),
                        ),
                        CompanionPixelWhale(state: state),
                      ],
                    ),
                    const SizedBox(height: 20),
                    GlassSurface(
                      tier: GlassTier.card,
                      style: companionCardGlass(context),
                      borderRadius: AppShape.radiusXl,
                      padding: const EdgeInsets.fromLTRB(24, 24, 24, 20),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            title,
                            textAlign: TextAlign.center,
                            style: theme.textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.w600),
                          ),
                          const SizedBox(height: 10),
                          Text(
                            message,
                            textAlign: TextAlign.center,
                            style: theme.textTheme.bodyMedium?.copyWith(
                              height: 1.55,
                              color: scheme.onSurfaceVariant,
                            ),
                          ),
                          const SizedBox(height: 24),
                          AnimatedSwitcher(
                            duration: AppMotion.of(context, AppMotion.standard),
                            child: busy
                                ? const SizedBox.square(
                                    key: ValueKey('busy'),
                                    dimension: 48,
                                    child: Center(
                                      child: SizedBox.square(
                                        dimension: 22,
                                        child: CircularProgressIndicator(strokeWidth: 2.2),
                                      ),
                                    ),
                                  )
                                : SizedBox(
                                    key: const ValueKey('action'),
                                    width: double.infinity,
                                    height: 48,
                                    child: Pressable(
                                      child: FilledButton(
                                        style: FilledButton.styleFrom(
                                          shape: const StadiumBorder(),
                                          padding: const EdgeInsets.symmetric(horizontal: 28),
                                        ),
                                        onPressed: onAction,
                                        child: Text(action),
                                      ),
                                    ),
                                  ),
                          ),
                          if (secondary case final label? when !busy)
                            Padding(
                              padding: const EdgeInsets.only(top: 8),
                              child: TextButton(
                                style: TextButton.styleFrom(
                                  foregroundColor: scheme.onSurfaceVariant,
                                  shape: const StadiumBorder(),
                                ),
                                onPressed: onSecondary,
                                child: Text(label),
                              ),
                            ),
                          if (tertiary case final label? when !busy)
                            TextButton(
                              style: TextButton.styleFrom(
                                foregroundColor: scheme.onSurfaceVariant,
                                shape: const StadiumBorder(),
                              ),
                              onPressed: onTertiary,
                              child: Text(label),
                            ),
                          if (error != null) ...[
                            const SizedBox(height: 14),
                            Text(
                              error!,
                              textAlign: TextAlign.center,
                              style: theme.textTheme.bodySmall?.copyWith(color: colors.danger),
                            ),
                          ],
                        ],
                      ),
                    ),
                    if (error == null)
                      Padding(
                        padding: const EdgeInsets.only(top: 16, left: 12, right: 12),
                        child: Text(
                          context.l10n.companionPrivacyLine,
                          textAlign: TextAlign.center,
                          style: theme.textTheme.bodySmall?.copyWith(color: colors.textTertiary),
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
}

/// While the stage loads: the pixel whale in a soft ambient halo.
class CompanionArriving extends StatelessWidget {
  const CompanionArriving({super.key});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Center(
      child: FadeSlideIn(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Stack(
              alignment: Alignment.center,
              children: [
                Container(
                  width: 96,
                  height: 96,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    gradient: RadialGradient(
                      colors: [scheme.primary.withValues(alpha: 0.22), scheme.primary.withValues(alpha: 0)],
                    ),
                  ),
                ),
                const CompanionPixelWhale(bodyHeight: 64),
              ],
            ),
            const SizedBox(height: 14),
            GlassSurface(
              tier: GlassTier.pill,
              stadium: true,
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 7),
              child: Text(
                context.l10n.companionArriving,
                style: theme.textTheme.bodySmall?.copyWith(color: scheme.onSurfaceVariant),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
