// A metric's value that rolls its changed characters when a live card is
// edited: up for more, down for less. At rest it is the same Text.rich the
// card always drew, so a static card looks exactly as before.

import 'dart:async';

import 'package:clock/clock.dart';
import 'package:flutter/widgets.dart';

import '../../common/edge_fade.dart';
import '../../theme/theme.dart';
import 'dsh_ui_style.dart';

class DshUiRollingValue extends StatefulWidget {
  const DshUiRollingValue(this.text, {super.key, required this.number, required this.unit});

  final String text;
  final TextStyle number;
  final TextStyle unit;

  /// Changes closer together than this (a slider being dragged) are shown
  /// at once: a roll would only trail behind the finger.
  static const steady = Duration(milliseconds: 140);

  @override
  State<DshUiRollingValue> createState() => _DshUiRollingValueState();
}

class _DshUiRollingValueState extends State<DshUiRollingValue> with SingleTickerProviderStateMixin {
  late final AnimationController _roll = AnimationController(vsync: this, duration: AppMotion.standard)
    ..addStatusListener((status) {
      if (status == AnimationStatus.completed && mounted) setState(() => _from = null);
    });
  late CurvedAnimation _curved = CurvedAnimation(parent: _roll, curve: AppMotion.enter);

  /// What it rolls from; null at rest.
  String? _from;
  bool _up = true;
  DateTime? _changedAt;

  @override
  void didUpdateWidget(DshUiRollingValue old) {
    super.didUpdateWidget(old);
    if (old.text == widget.text) return;
    final now = clock.now();
    final quick = _changedAt != null && now.difference(_changedAt!) < DshUiRollingValue.steady;
    _changedAt = now;
    // Only one-line text of single code units rolls character by character;
    // a line break or an emoji (a surrogate pair) just changes.
    if (quick || AppMotion.reduced(context) || !_rolls(old.text) || !_rolls(widget.text)) {
      _roll.stop();
      _from = null;
      return;
    }
    final before = _numberIn(old.text);
    final after = _numberIn(widget.text);
    _up = before == null || after == null || after >= before;
    _from = old.text;
    // A spring may overshoot here: it only moves the digits, never fades them.
    _curved.dispose();
    _curved = CurvedAnimation(parent: _roll, curve: AppMotion.fluid(context) ? AppMotion.thumbCurve : AppMotion.enter);
    unawaited(_roll.forward(from: 0));
  }

  @override
  void dispose() {
    _curved.dispose();
    _roll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final from = _from;
    final to = widget.text;
    if (from == null) {
      return Text.rich(dshUiNumberSpan(to, number: widget.number, unit: widget.unit), maxLines: 1);
    }
    // Lined up from the right, as digits are.
    final length = from.length > to.length ? from.length : to.length;
    final oldChars = from.padLeft(length);
    final newChars = to.padLeft(length);
    final oldStyles = _charStyles(oldChars);
    final newStyles = _charStyles(newChars);
    final distance = (widget.number.fontSize ?? 28) * 1.1;
    final sign = _up ? 1.0 : -1.0;
    Widget char(String c, TextStyle style) => Text(c, style: style);
    return AnimatedBuilder(
      animation: _curved,
      builder: (context, _) {
        final t = _curved.value;
        return Row(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.baseline,
          textBaseline: TextBaseline.alphabetic,
          children: [
            for (var i = 0; i < length; i++)
              if (oldChars[i] == newChars[i])
                if (newChars[i] != ' ' || i >= length - to.length) char(newChars[i], newStyles[i]) else const SizedBox()
              else
                // Faded out past the line rather than cut at it.
                RollFade(
                  child: Stack(
                    alignment: Alignment.bottomCenter,
                    children: [
                      if (oldChars[i] != ' ')
                        Transform.translate(
                          offset: Offset(0, -sign * distance * t),
                          child: char(oldChars[i], oldStyles[i]),
                        ),
                      Transform.translate(
                        offset: Offset(0, sign * distance * (1 - t)),
                        child: char(newChars[i], newStyles[i]),
                      ),
                    ],
                  ),
                ),
          ],
        );
      },
    );
  }

  /// Each character's style, as [dshUiNumberSpan] would give it: the number
  /// in tabular figures, what is around it in the unit style.
  List<TextStyle> _charStyles(String text) {
    final number = AppType.tabular(widget.number);
    final match = _numberPattern.firstMatch(text);
    if (match == null) return List.filled(text.length, widget.number);
    final rest = text.substring(0, match.start) + text.substring(match.end);
    if (_digit.hasMatch(rest)) return List.filled(text.length, number);
    return [for (var i = 0; i < text.length; i++) i >= match.start && i < match.end ? number : widget.unit];
  }
}

bool _rolls(String text) => !text.codeUnits.any((u) => u == 0x0A || u == 0x0D || (u >= 0xD800 && u <= 0xDFFF));

final _numberPattern = RegExp(r'[-+−]?\d[\d,]*(?:\.\d+)?');
final _digit = RegExp(r'\d');

double? _numberIn(String text) {
  final match = _numberPattern.firstMatch(text);
  return match == null ? null : double.tryParse(match.group(0)!.replaceAll(',', '').replaceAll('−', '-'));
}
