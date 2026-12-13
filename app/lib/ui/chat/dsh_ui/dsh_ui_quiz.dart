// `quiz`: a question that checks itself on the phone. One answer checks on
// the tap; several are picked, then checked. The right option turns green
// with a check drawing itself, a wrong pick shakes once and turns red, the
// explanation unfolds. Nothing is sent to the model.

import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../../feel/feel.dart';
import '../../../l10n/l10n.dart';
import '../../common/expand_reveal.dart';
import '../../common/fluid_bits.dart' show DrawnCheck;
import '../../common/pressable.dart';
import '../../theme/app_icons.dart';
import '../../theme/theme.dart';
import '../render/markdown_body.dart';
import 'dsh_ui_live.dart';
import 'dsh_ui_live_controls.dart' show DshUiLiveSubmit;
import 'dsh_ui_model.dart';
import 'dsh_ui_style.dart';

class DshUiQuizView extends StatefulWidget {
  const DshUiQuizView({super.key, required this.node});

  final DshUiQuiz node;

  @override
  State<DshUiQuizView> createState() => _DshUiQuizViewState();
}

class _DshUiQuizViewState extends State<DshUiQuizView> {
  /// Without a live card around it (a preview), the quiz keeps its own state.
  DshUiQuizPick _own = DshUiQuizPick.none;

  DshUiQuizPick _pick(DshUiQuizState? shared) => shared?.of(widget.node.path) ?? _own;

  void _set(DshUiQuizState? shared, DshUiQuizPick pick) {
    if (shared != null) {
      shared.set(widget.node.path, pick);
    } else {
      setState(() => _own = pick);
    }
  }

  void _tap(DshUiQuizState? shared, int index) {
    final node = widget.node;
    final pick = _pick(shared);
    if (pick.checked) return;
    if (node.multi) {
      Feel.tick();
      final picked = {...pick.picked};
      picked.contains(index) ? picked.remove(index) : picked.add(index);
      _set(shared, DshUiQuizPick(picked));
      return;
    }
    _check(shared, {index});
  }

  void _check(DshUiQuizState? shared, Set<int> picked) {
    // A Check still on screen while its panel folds away does nothing.
    if (picked.isEmpty) return;
    final right = _same(picked, widget.node.answers);
    // Wrong: one soft low beat, which (unlike a tool's texture) every motor plays.
    right ? Feel.moment(Haptic.success) : Feel.moment(Haptic.stopped);
    _set(shared, DshUiQuizPick(picked, checked: true));
  }

  static bool _same(Set<int> a, Set<int> b) => a.length == b.length && a.containsAll(b);

  @override
  Widget build(BuildContext context) {
    final node = widget.node;
    final shared = DshUiQuizState.maybeOf(context);
    final pick = _pick(shared);
    final theme = Theme.of(context);
    final dsh = DshColors.of(context);
    final right = pick.checked && _same(pick.picked, node.answers);
    final answerText = [for (final i in node.answers.toList()..sort()) node.options[i]].join(' · ');
    return Semantics(
      container: true,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            node.question,
            style: theme.textTheme.titleSmall?.copyWith(color: theme.colorScheme.onSurface, height: 1.4),
          ),
          if (node.multi) ...[
            const SizedBox(height: 4),
            Text(context.l10n.viewUiQuizPickAll, style: theme.textTheme.bodySmall?.copyWith(color: dsh.textTertiary)),
          ],
          const SizedBox(height: 12),
          for (var i = 0; i < node.options.length; i++) ...[
            if (i > 0) const SizedBox(height: 8),
            _QuizRow(
              key: ValueKey('quiz:${node.path}:$i'),
              index: i,
              label: node.options[i],
              state: switch ((pick.checked, node.answers.contains(i), pick.picked.contains(i))) {
                (true, true, _) => _RowState.right,
                (true, false, true) => _RowState.wrong,
                (true, false, false) => _RowState.settled,
                (false, _, true) => _RowState.picked,
                _ => _RowState.open,
              },
              multi: node.multi,
              onTap: pick.checked ? null : () => _tap(shared, i),
            ),
          ],
          // The check of a pick-all, then the verdict; heights glide, no jumps.
          ExpandReveal(
            open: node.multi && !pick.checked && pick.picked.isNotEmpty,
            child: Padding(
              padding: const EdgeInsets.only(top: 12),
              child: DshUiLiveSubmit(
                key: ValueKey('quiz-check:${node.path}'),
                label: context.l10n.viewUiQuizCheck,
                busy: false,
                onPressed: () => _check(shared, pick.picked),
              ),
            ),
          ),
          ExpandReveal(
            open: pick.checked,
            child: Padding(
              padding: const EdgeInsets.only(top: 12),
              child: _Verdict(
                right: right,
                answer: answerText,
                explain: node.explain,
                onRetry: () {
                  Feel.tap();
                  _set(shared, DshUiQuizPick.none);
                },
              ),
            ),
          ),
        ],
      ),
    );
  }
}

enum _RowState { open, picked, right, wrong, settled }

class _QuizRow extends StatefulWidget {
  const _QuizRow({
    super.key,
    required this.index,
    required this.label,
    required this.state,
    required this.multi,
    required this.onTap,
  });

  final int index;
  final String label;
  final _RowState state;
  final bool multi;
  final VoidCallback? onTap;

  @override
  State<_QuizRow> createState() => _QuizRowState();
}

class _QuizRowState extends State<_QuizRow> with SingleTickerProviderStateMixin {
  /// One short shake when this pick turns out wrong (fluid tier only).
  late final AnimationController _shake = AnimationController(vsync: this, duration: const Duration(milliseconds: 360));

  @override
  void didUpdateWidget(_QuizRow old) {
    super.didUpdateWidget(old);
    if (widget.state == _RowState.wrong && old.state != _RowState.wrong && AppMotion.fluid(context)) {
      _shake.forward(from: 0);
    }
  }

  @override
  void dispose() {
    _shake.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final dsh = DshColors.of(context);
    final state = widget.state;
    final duration = AppMotion.of(context, AppMotion.standard);
    final tone = switch (state) {
      _RowState.right => dsh.success,
      _RowState.wrong => dsh.danger,
      _RowState.picked => colors.primary,
      _ => null,
    };
    final well = context.dshUiWell;
    final fill = tone == null ? well : Color.alphaBlend(tone.withValues(alpha: 0.14), well);
    final edge = tone?.withValues(alpha: state == _RowState.picked ? 0.55 : 0.4) ?? Colors.transparent;
    final letter = String.fromCharCode(0x41 + widget.index);
    final Widget badge = switch (state) {
      _RowState.right => DrawnCheck(key: const ValueKey('right'), size: 16, color: dsh.success),
      _RowState.wrong => Icon(AppIcons.close, key: const ValueKey('wrong'), size: 16, color: dsh.danger),
      _ => Text(
        letter,
        key: ValueKey('letter$state'),
        style: AppType.tabular(
          theme.textTheme.labelMedium!.copyWith(
            color: state == _RowState.picked ? colors.primary : colors.onSurfaceVariant,
            fontWeight: FontWeight.w600,
          ),
        ),
      ),
    };
    // Pressable carries the label with its tap action, so a screen reader can
    // pick the option; once checked it reads the verdict and takes no action.
    final row = Semantics(
      selected: state == _RowState.picked,
      child: Pressable(
        enabled: widget.onTap != null,
        onTap: widget.onTap,
        semanticLabel: switch (state) {
          _RowState.right => '${widget.label}, ${context.l10n.viewUiQuizCorrect}',
          _RowState.wrong => '${widget.label}, ${context.l10n.viewUiQuizWrong}',
          _ => widget.label,
        },
        haptic: false,
        child: AnimatedOpacity(
          opacity: state == _RowState.settled ? 0.55 : 1,
          duration: duration,
          curve: AppMotion.std,
          child: AnimatedContainer(
            duration: duration,
            curve: AppMotion.std,
            constraints: const BoxConstraints(minHeight: DshUiMetrics.control),
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            decoration: ShapeDecoration(
              color: fill,
              shape: Squircle.border(DshUiMetrics.wellRadius, side: BorderSide(color: edge)),
            ),
            child: Row(
              children: [
                AnimatedContainer(
                  duration: duration,
                  curve: AppMotion.std,
                  width: 28,
                  height: 28,
                  alignment: Alignment.center,
                  decoration: ShapeDecoration(
                    color: tone?.withValues(alpha: 0.16) ?? colors.onSurface.withValues(alpha: 0.06),
                    shape: widget.multi ? Squircle.border(8) : const CircleBorder(),
                  ),
                  child: AnimatedSwitcher(
                    duration: AppMotion.of(context, AppMotion.quick),
                    switchInCurve: AppMotion.enter,
                    transitionBuilder: (child, t) => FadeTransition(
                      opacity: t,
                      child: ScaleTransition(scale: Tween(begin: 0.9, end: 1.0).animate(t), child: child),
                    ),
                    child: badge,
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    widget.label,
                    style: theme.textTheme.bodyMedium?.copyWith(
                      color: colors.onSurface,
                      fontWeight: state == _RowState.right ? FontWeight.w600 : FontWeight.w400,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
    return AnimatedBuilder(
      animation: _shake,
      child: row,
      builder: (context, child) {
        final t = _shake.value;
        if (t == 0 || t == 1) return child!;
        // Two and a half swings, fading out: a "no", not an alarm.
        final dx = math.sin(t * math.pi * 5) * 6 * (1 - t);
        return Transform.translate(offset: Offset(dx, 0), child: child);
      },
    );
  }
}

class _Verdict extends StatelessWidget {
  const _Verdict({required this.right, required this.answer, required this.explain, required this.onRetry});

  final bool right;
  final String answer;
  final String? explain;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final dsh = DshColors.of(context);
    final dark = theme.brightness == Brightness.dark;
    final tone = right ? dsh.success : dsh.warning;
    return DecoratedBox(
      decoration: ShapeDecoration(
        color: Color.alphaBlend(tone.withValues(alpha: dark ? 0.16 : 0.1), context.dshUiWell),
        shape: Squircle.border(DshUiMetrics.wellRadius),
      ),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 6, 6, 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Icon(right ? AppIcons.success : AppIcons.info, size: 18, color: tone),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    right ? context.l10n.viewUiQuizCorrect : context.l10n.viewUiQuizAnswerIs(answer),
                    style: theme.textTheme.bodyMedium?.copyWith(color: tone, fontWeight: FontWeight.w600),
                  ),
                ),
                TextButton.icon(
                  onPressed: onRetry,
                  icon: const Icon(AppIcons.retry, size: 16),
                  label: Text(context.l10n.viewUiQuizRetry),
                  style: TextButton.styleFrom(
                    foregroundColor: theme.colorScheme.onSurfaceVariant,
                    minimumSize: const Size(0, 36),
                    padding: const EdgeInsets.symmetric(horizontal: 10),
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    shape: const StadiumBorder(),
                  ),
                ),
              ],
            ),
            if (explain case final text? when text.trim().isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(left: 26, right: 8),
                child: MarkdownBody(text: dshUiNoNestedViews(text), selectable: false, secondary: true),
              ),
          ],
        ),
      ),
    );
  }
}
