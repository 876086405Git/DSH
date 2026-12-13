// A whole number whose digits roll to their new values, each place on its own
// spring (after motion-primitives' Sliding Number: stiffness 280, damping 18,
// mass 0.3). A place rolls the way the number moved — 9 → 10 carries its ones
// forward one step to 0 — and never more than nine steps, however far the
// number jumped. A rolling digit fades out past the place's edges instead of
// being cut there, and blurs a little along the roll while it moves fast.
// Under reduced motion the digits change in place.

import 'dart:ui' show ImageFilter;

import 'package:flutter/physics.dart';
import 'package:flutter/widgets.dart';

import '../theme/theme.dart';
import 'edge_fade.dart';

class SlidingNumber extends StatelessWidget {
  const SlidingNumber(this.value, {super.key, this.style});

  final int value;

  /// Set with tabular figures, so the digits keep their widths as they roll.
  final TextStyle? style;

  @override
  Widget build(BuildContext context) {
    // One em per line: a place is as tall as its figures, so a step of one
    // place height carries a digit wholly out of sight.
    final style = AppType.tabular(
      DefaultTextStyle.of(context).style.merge(this.style),
    ).copyWith(height: 1, leadingDistribution: TextLeadingDistribution.even);
    final digits = value.abs().toString();
    return Semantics(
      label: '$value',
      excludeSemantics: true,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.baseline,
        textBaseline: TextBaseline.alphabetic,
        children: [
          if (value < 0) Text('-', style: style),
          for (var i = 0; i < digits.length; i++)
            // Keyed by place from the right: a new leading digit leaves the
            // others (and their springs) where they are.
            _Place(
              key: ValueKey(digits.length - 1 - i),
              count: value.abs() ~/ _power(digits.length - 1 - i),
              style: style,
            ),
        ],
      ),
    );
  }

  static int _power(int place) {
    var p = 1;
    for (var i = 0; i < place; i++) {
      p *= 10;
    }
    return p;
  }
}

const _spring = SpringDescription(mass: 0.3, stiffness: 280, damping: 18);

/// The most a roll blurs, in places (ems), and the speed (places a second) it
/// takes: a one-step roll peaks near a third of that.
const _blurMax = 0.06;
const _blurAtSpeed = 24.0;

/// One place. It tracks the number down to that place ([count]: 123 is 12 at
/// the tens), so a carry is one step on, and shows its last digit.
class _Place extends StatefulWidget {
  const _Place({super.key, required this.count, required this.style});

  final int count;
  final TextStyle style;

  @override
  State<_Place> createState() => _PlaceState();
}

class _PlaceState extends State<_Place> with SingleTickerProviderStateMixin {
  late final AnimationController _at = AnimationController.unbounded(vsync: this, value: widget.count.toDouble());

  @override
  void didUpdateWidget(_Place old) {
    super.didUpdateWidget(old);
    final target = widget.count.toDouble();
    if (target == _at.value && !_at.isAnimating) return;
    if (AppMotion.reduced(context)) {
      _at.value = target;
      return;
    }
    // Whole turns of ten look the same: bring the roll within nine steps of
    // the target, on the side it came from.
    var from = _at.value;
    while (target - from > 9.999) {
      from += 10;
    }
    while (from - target > 9.999) {
      from -= 10;
    }
    final velocity = _at.velocity;
    _at
      ..value = from
      ..animateWith(SpringSimulation(_spring, from, target, velocity));
  }

  @override
  void dispose() {
    _at.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final em = MediaQuery.textScalerOf(context).scale(widget.style.fontSize ?? 14);
    return AnimatedBuilder(
      animation: _at,
      builder: (context, _) {
        // A spring settles within a hair of its target: that is the target.
        final raw = _at.value;
        final at = (raw - raw.roundToDouble()).abs() < 1e-3 ? raw.roundToDouble() : raw;
        final below = at.floorToDouble();
        final shift = at - below;
        final digit = below.toInt() % 10;
        final blur = em * _blurMax * (_at.velocity.abs() / _blurAtSpeed).clamp(0.0, 1.0);
        // Sized by a 0; the digit leaving goes up as the next comes from below,
        // fading out past the place's edges rather than cut at them.
        return RollFade(
          active: shift > 0,
          child: ImageFiltered(
            enabled: shift > 0 && blur >= 0.25,
            imageFilter: ImageFilter.blur(sigmaY: blur),
            child: Stack(
              alignment: Alignment.center,
              children: [
                Visibility.maintain(visible: false, child: Text('0', style: widget.style)),
                FractionalTranslation(
                  translation: Offset(0, -shift),
                  child: Text('$digit', style: widget.style),
                ),
                if (shift > 0)
                  FractionalTranslation(
                    translation: Offset(0, 1 - shift),
                    child: Text('${(digit + 1) % 10}', style: widget.style),
                  ),
              ],
            ),
          ),
        );
      },
    );
  }
}
