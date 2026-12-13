// The mini app card's parts: the card itself (glass behind, the app's page
// over it, nothing of Flutter's painted on top of the WebView), its header,
// the skeleton, the still placeholder, the error pill and panel, and the
// source fallbacks.

import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../l10n/l10n.dart';
import '../../common/app_sheet.dart';
import '../../common/text_shimmer.dart';
import '../../theme/app_icons.dart';
import '../../theme/theme.dart';
import '../render/code_block.dart';
import 'dsh_ui_app_document.dart' show DshAppLimits;
import 'dsh_ui_style.dart';

/// The card: glass under a header, an optional panel and the body. The body
/// runs to the card's edges; its bottom corners are the card's.
class DshAppFrame extends StatelessWidget {
  const DshAppFrame({super.key, required this.header, required this.body, this.panel});

  final Widget header;
  final Widget? panel;
  final Widget body;

  static const _bottom = BorderRadius.vertical(bottom: Radius.circular(AppShape.lg));

  @override
  Widget build(BuildContext context) => Stack(
    children: [
      // Behind, not around: a WebView under Flutter paint costs an extra
      // layer on iOS.
      const Positioned.fill(
        child: GlassSurface(tier: GlassTier.card, borderRadius: AppShape.radiusLg),
      ),
      Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          header,
          ?panel,
          ClipRRect(borderRadius: _bottom, child: body),
        ],
      ),
    ],
  );
}

/// The app's mark, its name and what goes at the end (status or actions).
class DshAppHeader extends StatelessWidget {
  const DshAppHeader({super.key, required this.title, this.trailing});

  final String title;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final accent = theme.colorScheme.primary;
    return SizedBox(
      height: 52,
      child: Padding(
        padding: const EdgeInsetsDirectional.fromSTEB(DshUiMetrics.cardPadding, 0, 8, 0),
        child: Row(
          children: [
            DecoratedBox(
              decoration: ShapeDecoration(color: accent.withValues(alpha: 0.12), shape: Squircle.border(8)),
              child: SizedBox.square(dimension: 28, child: Icon(AppIcons.browser, size: 16, color: accent)),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: AnimatedSwitcher(
                duration: AppMotion.of(context, AppMotion.quick),
                switchInCurve: AppMotion.enter,
                switchOutCurve: AppMotion.exit,
                layoutBuilder: (current, previous) =>
                    Stack(alignment: AlignmentDirectional.centerStart, children: [...previous, ?current]),
                child: Semantics(
                  key: ValueKey(title),
                  header: true,
                  child: Text(
                    title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.titleSmall?.copyWith(
                      color: theme.colorScheme.onSurface,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ),
            ),
            ?trailing,
          ],
        ),
      ),
    );
  }
}

/// 「正在编写 · 42 行」 at the header's end while the fence streams.
class DshAppWriting extends StatelessWidget {
  const DshAppWriting({super.key, required this.lines});

  final int lines;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final style = Theme.of(context).textTheme.bodySmall?.copyWith(color: DshColors.of(context).textTertiary);
    return Padding(
      padding: const EdgeInsetsDirectional.only(start: 12, end: 8),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          TextShimmer(l10n.viewAppWriting, style: style, exclusive: true),
          if (lines > 0) Text(' · ${l10n.viewAppLines(lines)}', style: AppType.tabular(style ?? const TextStyle())),
        ],
      ),
    );
  }
}

/// A small icon action in the header.
class DshAppAction extends StatelessWidget {
  const DshAppAction({super.key, required this.icon, required this.tooltip, required this.onPressed});

  final IconData icon;
  final String tooltip;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) => IconButton(
    onPressed: onPressed,
    tooltip: tooltip,
    icon: Icon(icon, size: 18),
    color: DshColors.of(context).textTertiary,
    style: IconButton.styleFrom(
      minimumSize: const Size.square(36),
      fixedSize: const Size.square(36),
      padding: EdgeInsets.zero,
      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
    ),
  );
}

/// The body while the app is written or loads: soft blocks, breathing
/// slowly (still when animations are off).
class DshAppGhost extends StatefulWidget {
  const DshAppGhost({super.key, this.height = DshAppLimits.placeholderHeight, this.breathing = true});

  final double height;

  /// False: still (a card not started yet must not tick off screen).
  final bool breathing;

  @override
  State<DshAppGhost> createState() => _DshAppGhostState();
}

class _DshAppGhostState extends State<DshAppGhost> with SingleTickerProviderStateMixin {
  late final AnimationController _pulse = AnimationController(vsync: this, duration: AppMotion.breath);

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _sync();
  }

  @override
  void didUpdateWidget(DshAppGhost old) {
    super.didUpdateWidget(old);
    if (old.breathing != widget.breathing) _sync();
  }

  void _sync() {
    if (!widget.breathing || AppMotion.reduced(context)) {
      _pulse
        ..stop()
        ..value = 1;
    } else if (!_pulse.isAnimating) {
      _pulse.repeat();
    }
  }

  @override
  void dispose() {
    _pulse.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final ghost = Theme.of(context).brightness == Brightness.dark
        ? const Color(0xFFFFFFFF).withValues(alpha: 0.08)
        : NeutralTones.current(context).shadowInk.withValues(alpha: 0.07);
    Widget bar(double fraction, double height) => FractionallySizedBox(
      alignment: AlignmentDirectional.centerStart,
      widthFactor: fraction,
      child: Container(
        height: height,
        decoration: ShapeDecoration(color: ghost, shape: Squircle.border(4)),
      ),
    );
    final body = Padding(
      padding: const EdgeInsets.fromLTRB(
        DshUiMetrics.cardPadding,
        4,
        DshUiMetrics.cardPadding,
        DshUiMetrics.cardPadding,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          bar(0.42, 14),
          const SizedBox(height: 12),
          bar(0.86, 10),
          const SizedBox(height: 8),
          bar(0.64, 10),
          const SizedBox(height: 16),
          Expanded(
            child: DecoratedBox(
              decoration: ShapeDecoration(color: ghost, shape: Squircle.border(DshUiMetrics.wellRadius)),
            ),
          ),
        ],
      ),
    );
    return SizedBox(
      height: widget.height,
      child: RepaintBoundary(
        child: AnimatedBuilder(
          animation: _pulse,
          child: body,
          // 0.55 ↔ 1, like the dsh-ui skeleton.
          builder: (context, child) =>
              Opacity(opacity: 0.775 + 0.225 * math.cos(_pulse.value * 2 * math.pi), child: child),
        ),
      ),
    );
  }
}

/// The body when the app isn't running here: 「点按运行」 (with [onTap]) or
/// a note (running full screen).
class DshAppStill extends StatelessWidget {
  const DshAppStill({super.key, required this.height, required this.icon, required this.label, this.onTap});

  final double height;
  final IconData icon;
  final String label;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final accent = theme.colorScheme.primary;
    final tertiary = DshColors.of(context).textTertiary;
    final content = Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        DecoratedBox(
          decoration: ShapeDecoration(
            color: onTap == null ? context.dshUiWell : accent.withValues(alpha: 0.12),
            shape: const CircleBorder(),
          ),
          child: SizedBox.square(dimension: 44, child: Icon(icon, size: 20, color: onTap == null ? tertiary : accent)),
        ),
        const SizedBox(height: 10),
        Text(label, style: theme.textTheme.bodySmall?.copyWith(color: tertiary)),
      ],
    );
    return Semantics(
      button: onTap != null,
      label: label,
      // The inner gesture's semantics are excluded: the tap goes here.
      onTap: onTap,
      excludeSemantics: true,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: SizedBox(
          height: height,
          child: Center(child: content),
        ),
      ),
    );
  }
}

/// 「2 个错误」 in the header: quiet, tap to see them.
class DshAppErrorPill extends StatelessWidget {
  const DshAppErrorPill({super.key, required this.count, required this.open, required this.onTap});

  final int count;
  final bool open;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final danger = DshColors.of(context).danger;
    final label = context.l10n.viewAppErrors(count);
    return Semantics(
      button: true,
      expanded: open,
      label: label,
      onTap: onTap,
      excludeSemantics: true,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 4),
          child: DecoratedBox(
            decoration: ShapeDecoration(color: danger.withValues(alpha: 0.10), shape: const StadiumBorder()),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(8, 3, 10, 3),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(AppIcons.warning, size: 13, color: danger),
                  const SizedBox(width: 4),
                  Text(label, style: Theme.of(context).textTheme.labelSmall?.copyWith(color: danger)),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// The errors under the header: each on a few lines, copy, and 「让 AI 修复」
/// when the reply can be answered.
class DshAppErrorPanel extends StatelessWidget {
  const DshAppErrorPanel({super.key, required this.errors, this.onFix, this.busy = false});

  final List<String> errors;
  final VoidCallback? onFix;
  final bool busy;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final colors = DshColors.of(context);
    final mono = AppType.mono(size: 12, height: 1.45, color: theme.colorScheme.onSurfaceVariant);
    const compact = Size(0, 32);
    return Padding(
      padding: const EdgeInsets.fromLTRB(DshUiMetrics.cardPadding, 0, DshUiMetrics.cardPadding, 12),
      child: DecoratedBox(
        decoration: ShapeDecoration(color: context.dshUiWell, shape: Squircle.border(DshUiMetrics.wellRadius)),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 10, 8, 6),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (var i = 0; i < errors.length; i++) ...[
                if (i > 0) const SizedBox(height: 6),
                Text(errors[i], maxLines: 3, overflow: TextOverflow.ellipsis, style: mono),
              ],
              const SizedBox(height: 4),
              Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  TextButton(
                    onPressed: () => Clipboard.setData(ClipboardData(text: errors.join('\n'))),
                    style: TextButton.styleFrom(
                      minimumSize: compact,
                      padding: const EdgeInsets.symmetric(horizontal: 12),
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      foregroundColor: colors.textTertiary,
                    ),
                    child: Text(l10n.commonCopy),
                  ),
                  if (onFix != null || busy)
                    TextButton.icon(
                      onPressed: busy ? null : onFix,
                      style: TextButton.styleFrom(
                        minimumSize: compact,
                        padding: const EdgeInsets.symmetric(horizontal: 12),
                        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      ),
                      icon: busy
                          ? SizedBox.square(
                              dimension: 14,
                              child: CircularProgressIndicator(strokeWidth: 2, color: theme.colorScheme.primary),
                            )
                          : const Icon(AppIcons.askAi, size: 16),
                      label: Text(l10n.viewAppFix),
                    ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Not running: a line saying why, then the source (inline, or behind a
/// button when it is too long to lay out in the reply).
class DshAppSourceNote extends StatelessWidget {
  const DshAppSourceNote({
    super.key,
    required this.title,
    required this.source,
    required this.message,
    this.inline = true,
  });

  final String title;
  final String source;
  final String message;
  final bool inline;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final tertiary = DshColors.of(context).textTertiary;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SizedBox(
          height: 32,
          child: Row(
            children: [
              Icon(AppIcons.info, size: 16, color: tertiary),
              const SizedBox(width: 8),
              Expanded(
                child: Text(message, style: theme.textTheme.bodySmall?.copyWith(color: tertiary)),
              ),
              if (!inline)
                TextButton(
                  onPressed: () => showDshAppSource(context, title: title, source: source),
                  style: TextButton.styleFrom(
                    minimumSize: const Size(0, 32),
                    padding: const EdgeInsets.symmetric(horizontal: 12),
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    shape: const StadiumBorder(),
                  ),
                  child: Text(context.l10n.viewAppSource),
                ),
            ],
          ),
        ),
        if (inline) ...[const SizedBox(height: 8), CodeBlock(code: source.trim(), language: 'html', maxHeight: 360)],
      ],
    );
  }
}

/// The app's source in a sheet (copy from the code block's header).
Future<void> showDshAppSource(BuildContext context, {required String title, required String source}) =>
    showAppSheet<void>(
      context,
      heightFactor: 0.88,
      builder: (context) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SheetHeader(title),
          Expanded(
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(kSheetGutter, 0, kSheetGutter, 24),
              child: CodeBlock(code: source.trim(), language: 'html'),
            ),
          ),
        ],
      ),
    );
