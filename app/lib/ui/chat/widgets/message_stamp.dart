// A message's moment: its time, shown when the message is tapped, and the
// soft light behind a prompt the chat just jumped to.

import 'package:flutter/material.dart';

import '../../common/expand_reveal.dart';
import '../../theme/theme.dart';

/// One quiet line under a message, for when it was sent (or answered, and by
/// which model). Hidden while reading; the message's tap opens it, the next
/// tap or a tap on another message folds it. [open] holds the one message
/// whose line shows.
class MessageStampLine extends StatelessWidget {
  const MessageStampLine({super.key, required this.id, required this.open, required this.label, this.end = false});

  final String id;
  final ValueNotifier<String?> open;

  /// Read when the line opens: 「今天」 is still today then, however long the
  /// message has been on screen.
  final String Function() label;

  /// Under a sent bubble: the line ends 8 in from its straight edge, like the
  /// sending line it replaces.
  final bool end;

  @override
  Widget build(BuildContext context) {
    final style = AppType.tabular(
      Theme.of(context).textTheme.labelSmall!.copyWith(color: DshColors.of(context).textTertiary),
    );
    return ValueListenableBuilder<String?>(
      valueListenable: open,
      builder: (context, shown, _) => ExpandReveal(
        open: shown == id,
        duration: AppMotion.standard,
        curve: AppMotion.std,
        child: Padding(
          padding: EdgeInsetsDirectional.only(top: 4, end: end ? 8 : 0),
          child: Text(label(), style: style, textAlign: end ? TextAlign.end : TextAlign.start),
        ),
      ),
    );
  }
}

/// The prompt the chat just jumped to: a band of the theme's colour comes up
/// behind it, stays a moment and fades, so the eye finds where it landed.
/// Plays when [glow] turns to [id]; nothing with animations off.
class LandingGlow extends StatefulWidget {
  const LandingGlow({super.key, required this.id, required this.glow, required this.child});

  final String id;
  final ValueNotifier<String?> glow;
  final Widget child;

  @override
  State<LandingGlow> createState() => _LandingGlowState();
}

class _LandingGlowState extends State<LandingGlow> with SingleTickerProviderStateMixin {
  static const _length = Duration(milliseconds: 1600);

  late final _controller = AnimationController(vsync: this);

  @override
  void initState() {
    super.initState();
    widget.glow.addListener(_onGlow);
  }

  @override
  void didUpdateWidget(LandingGlow oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.glow != widget.glow) {
      oldWidget.glow.removeListener(_onGlow);
      widget.glow.addListener(_onGlow);
    }
  }

  @override
  void dispose() {
    widget.glow.removeListener(_onGlow);
    _controller.dispose();
    super.dispose();
  }

  void _onGlow() {
    if (widget.glow.value != widget.id) return;
    final length = AppMotion.of(context, _length);
    if (length == Duration.zero) return;
    _controller
      ..duration = length
      ..forward(from: 0);
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final strength = Theme.of(context).brightness == Brightness.dark ? 0.18 : 0.12;
    // Painted behind the message, not around it in the tree: the message keeps
    // its element whether or not it glows, and only this row repaints.
    return CustomPaint(
      painter: _GlowPainter(_controller, scheme.primary.withValues(alpha: strength)),
      child: widget.child,
    );
  }
}

class _GlowPainter extends CustomPainter {
  _GlowPainter(this.progress, this.color) : super(repaint: progress);

  final AnimationController progress;
  final Color color;

  /// Up fast, held while the eye arrives, then a long ease away.
  static double _envelope(double t) {
    if (t < 0.12) return Curves.easeOut.transform(t / 0.12);
    if (t < 0.42) return 1;
    return 1 - Curves.easeInOutCubic.transform((t - 0.42) / 0.58);
  }

  @override
  void paint(Canvas canvas, Size size) {
    if (!progress.isAnimating) return;
    final strength = _envelope(progress.value);
    if (strength <= 0) return;
    // Into the gutter at the sides and a little into the gaps above and below.
    final band = RRect.fromRectAndRadius((Offset.zero & size).inflate(8), const Radius.circular(18));
    canvas.drawRRect(band, Paint()..color = color.withValues(alpha: color.a * strength));
  }

  @override
  bool? hitTest(Offset position) => false;

  @override
  bool shouldRepaint(_GlowPainter old) => old.color != color || old.progress != progress;
}
