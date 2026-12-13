// The inputs of a live chat card, in the card's own quiet style rather than a
// plugin view's high-contrast boxes: a soft slider with its value beside the
// label, a stepper pill at the end of its row, a segmented track whose
// selection slides, a switch. Same drafts and checks as the plugin inputs
// (`PluginDraftController`); only the drawing differs. A plugin view never
// reaches this file.

import 'dart:math' as math;

import 'package:clock/clock.dart';
import 'package:flutter/material.dart';

import '../../../feel/feel.dart';
import '../../../l10n/l10n.dart';
import '../../common/pressable.dart';
import '../../theme/app_icons.dart';
import '../../theme/theme.dart';
import 'dsh_ui_model.dart';
import 'dsh_ui_plugin_controls.dart' show PluginControlsScope;
import 'dsh_ui_rolling.dart';
import 'dsh_ui_style.dart';

/// Marks a live chat card: its inputs, stats and form button take this file's style.
class DshUiLiveMarker extends InheritedWidget {
  const DshUiLiveMarker({super.key, required super.child});

  static bool of(BuildContext context) => context.dependOnInheritedWidgetOfExactType<DshUiLiveMarker>() != null;

  @override
  bool updateShouldNotify(DshUiLiveMarker old) => false;
}

/// Kinds drawn here; the rest keep the plugin rendering.
bool dshUiLiveStyled(DshUiInput node) => switch (node.kind) {
  'slider' => !node.range,
  'stepper' || 'toggle' => true,
  'segmented' => node.options.length >= 2 && node.options.length <= 5,
  'chips' => node.options.isNotEmpty,
  _ => false,
};

/// A light tick per step while a finger moves a value, never closer than this.
const _tickGap = Duration(milliseconds: 40);
DateTime? _lastTick;

void _tick() {
  final now = clock.now();
  if (_lastTick != null && now.difference(_lastTick!) < _tickGap) return;
  _lastTick = now;
  Feel.tick();
}

double _number(Object? v, double fallback) => switch (v) {
  final num n when n.isFinite => n.toDouble(),
  final String s => double.tryParse(s) ?? fallback,
  _ => fallback,
};

class DshUiLiveInput extends StatelessWidget {
  const DshUiLiveInput({super.key, required this.node});

  final DshUiInput node;

  @override
  Widget build(BuildContext context) {
    final controller = PluginControlsScope.maybeOf(context);
    final value = controller == null ? node.value : controller.value(node);
    final enabled = controller?.editable(node) ?? false;
    void change(Object? next) => controller?.edit(node, next);
    final error = node.bind == null ? null : controller?.errors[node.bind];
    final Widget body = switch (node.kind) {
      'slider' => _LiveSlider(node: node, value: _number(value, node.min), onChanged: enabled ? change : null),
      'stepper' => _LiveStepper(node: node, value: _number(value, node.min), onChanged: enabled ? change : null),
      'segmented' => _LiveSegmented(node: node, value: value, onChanged: enabled ? change : null),
      'chips' => _LiveChips(node: node, value: value, onChanged: enabled ? change : null),
      _ => _LiveToggle(node: node, value: value == true, onChanged: enabled ? change : null),
    };
    if (error == null) return body;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        body,
        const SizedBox(height: 4),
        Text(error, style: Theme.of(context).textTheme.bodySmall?.copyWith(color: Theme.of(context).colorScheme.error)),
      ],
    );
  }
}

TextStyle _labelStyle(BuildContext context) =>
    Theme.of(context).textTheme.bodyMedium!.copyWith(color: Theme.of(context).colorScheme.onSurfaceVariant);

// ───────────────────────── slider ─────────────────────────

class _LiveSlider extends StatefulWidget {
  const _LiveSlider({required this.node, required this.value, required this.onChanged});

  final DshUiInput node;
  final double value;
  final ValueChanged<Object?>? onChanged;

  @override
  State<_LiveSlider> createState() => _LiveSliderState();
}

class _LiveSliderState extends State<_LiveSlider> {
  bool _held = false;

  @override
  Widget build(BuildContext context) {
    final node = widget.node;
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final dsh = DshColors.of(context);
    final dark = theme.brightness == Brightness.dark;
    final value = widget.value.clamp(node.min, node.max);
    final divisions = ((node.max - node.min) / node.step).round().clamp(1, 1000);
    final shown = dshUiLiveNumber(node, value);
    final duration = AppMotion.of(context, AppMotion.quick);
    final edge = theme.textTheme.labelSmall!.copyWith(color: dsh.textTertiary, fontSize: 11);
    return Semantics(
      container: true,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(child: Text(node.label, style: _labelStyle(context))),
              const SizedBox(width: 12),
              // While held, the value lifts into a tinted pill: what the finger changes.
              AnimatedContainer(
                duration: duration,
                curve: AppMotion.std,
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 3),
                decoration: ShapeDecoration(
                  color: _held
                      ? colors.primary.withValues(alpha: dark ? 0.2 : 0.1)
                      : colors.primary.withValues(alpha: 0),
                  shape: const StadiumBorder(),
                ),
                child: Text(
                  shown,
                  key: ValueKey('slider-value:${node.path}'),
                  style: AppType.tabular(
                    theme.textTheme.titleSmall!.copyWith(
                      color: _held ? colors.primary : colors.onSurface,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ),
            ],
          ),
          SliderTheme(
            data: SliderTheme.of(context).copyWith(
              trackHeight: 6,
              activeTrackColor: colors.primary,
              inactiveTrackColor: colors.onSurface.withValues(alpha: dark ? 0.12 : 0.08),
              disabledActiveTrackColor: colors.onSurface.withValues(alpha: 0.24),
              disabledInactiveTrackColor: colors.onSurface.withValues(alpha: 0.06),
              thumbColor: dark ? const Color(0xFFF3F4F7) : Colors.white,
              disabledThumbColor: colors.surfaceContainerHighest,
              overlayColor: colors.primary.withValues(alpha: 0.12),
              overlayShape: const RoundSliderOverlayShape(overlayRadius: 20),
              thumbShape: _SoftThumb(ring: colors.primary.withValues(alpha: dark ? 0.55 : 0.35)),
              tickMarkShape: SliderTickMarkShape.noTickMark,
              trackShape: const RoundedRectSliderTrackShape(),
              showValueIndicator: ShowValueIndicator.never,
            ),
            child: Slider(
              value: value,
              min: node.min,
              max: node.max,
              divisions: divisions,
              padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 14),
              semanticFormatterCallback: (v) => '${node.label}: ${dshUiLiveNumber(node, v)}',
              onChangeStart: (_) => setState(() => _held = true),
              onChangeEnd: (_) => setState(() => _held = false),
              onChanged: widget.onChanged == null
                  ? null
                  : (v) {
                      if (v != value) _tick();
                      widget.onChanged!(v);
                    },
            ),
          ),
          // The ends of the scale, under the ends of the track.
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 4),
            child: Row(
              children: [
                Text(dshUiLiveNumber(node, node.min), style: AppType.tabular(edge)),
                const Spacer(),
                Text(dshUiLiveNumber(node, node.max), style: AppType.tabular(edge)),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// A white thumb with a soft shadow and a thin accent ring; it grows a
/// little while held.
class _SoftThumb extends SliderComponentShape {
  const _SoftThumb({required this.ring});

  final Color ring;
  static const _radius = 11.0;

  @override
  Size getPreferredSize(bool isEnabled, bool isDiscrete) => const Size.fromRadius(_radius);

  @override
  void paint(
    PaintingContext context,
    Offset center, {
    required Animation<double> activationAnimation,
    required Animation<double> enableAnimation,
    required bool isDiscrete,
    required TextPainter labelPainter,
    required RenderBox parentBox,
    required SliderThemeData sliderTheme,
    required TextDirection textDirection,
    required double value,
    required double textScaleFactor,
    required Size sizeWithOverflow,
  }) {
    final canvas = context.canvas;
    final r = _radius + 2 * activationAnimation.value;
    final shadow = Path()..addOval(Rect.fromCircle(center: center.translate(0, 1), radius: r));
    canvas.drawShadow(shadow, Colors.black.withValues(alpha: 0.5), 2.5, false);
    canvas.drawCircle(center, r, Paint()..color = sliderTheme.thumbColor ?? Colors.white);
    canvas.drawCircle(
      center,
      r - 0.5,
      Paint()
        ..color = ring.withValues(alpha: ring.a * enableAnimation.value)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1,
    );
  }
}

/// Decimals [n] is written with (0.25 → 2, 1.01e-9 → 11, 3 → 0).
int _decimals(double n) {
  final text = n.abs().toString();
  final e = text.indexOf('e');
  final mantissa = e < 0 ? text : text.substring(0, e);
  final exponent = e < 0 ? 0 : int.parse(text.substring(e + 1));
  final dot = mantissa.indexOf('.');
  final fraction = dot < 0 || mantissa.endsWith('.0') ? 0 : mantissa.length - dot - 1;
  return math.max(0, fraction - exponent);
}

/// [n] without binary noise (0.1 + 0.2 is 0.3): 15 significant digits, the
/// most a double always keeps, at any size.
double _clean(double n) => n.isFinite ? double.parse(n.toStringAsPrecision(15)) : n;

/// A slider's or stepper's [value] as the card shows it and a form sends it:
/// every decimal it has (a 0.25 step shows 100.25, not 100), with its prefix
/// and unit.
String dshUiLiveNumber(DshUiInput input, double value) {
  final clean = _clean(value);
  final places = _decimals(clean).clamp(0, 15);
  if (places == 0 || clean.abs() >= 1e15) return dshUiInputShown(input, formatDshUiNumber(clean));
  var fixed = formatDshUiFixed(clean, places);
  if (fixed.contains('.')) fixed = fixed.replaceFirst(RegExp(r'\.?0+$'), '');
  return dshUiInputShown(input, fixed);
}

// ───────────────────────── stepper ─────────────────────────

class _LiveStepper extends StatelessWidget {
  const _LiveStepper({required this.node, required this.value, required this.onChanged});

  final DshUiInput node;
  final double value;
  final ValueChanged<Object?>? onChanged;

  /// One step from [from], as the plugin stepper does (6 by 10 is 16), with
  /// float noise rounded away and kept within the ends.
  double _step(double from, double by) => _clean(from + by).clamp(node.min, node.max);

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final current = value.clamp(node.min, node.max);
    final down = _step(current, -node.step);
    final up = _step(current, node.step);
    final number = AppType.tabular(
      theme.textTheme.titleMedium!.copyWith(color: colors.onSurface, fontWeight: FontWeight.w600),
    );
    final unit = theme.textTheme.bodySmall!.copyWith(color: colors.onSurfaceVariant);
    Widget button({required bool plus}) {
      final target = plus ? up : down;
      final can = onChanged != null && (plus ? target > current : target < current);
      return _RoundButton(
        key: ValueKey('stepper-${plus ? 'up' : 'down'}:${node.path}'),
        icon: plus ? AppIcons.increment : AppIcons.decrement,
        semanticLabel: plus ? context.l10n.plugInputIncrease(node.label) : context.l10n.plugInputDecrease(node.label),
        onTap: can
            ? () {
                Feel.tick();
                onChanged!(target);
              }
            : null,
      );
    }

    return Row(
      children: [
        Expanded(child: Text(node.label, style: _labelStyle(context))),
        const SizedBox(width: 12),
        DecoratedBox(
          decoration: ShapeDecoration(color: context.dshUiWell, shape: const StadiumBorder()),
          child: Padding(
            padding: const EdgeInsets.all(3),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                button(plus: false),
                ConstrainedBox(
                  constraints: const BoxConstraints(minWidth: 52),
                  child: Semantics(
                    value: dshUiLiveNumber(node, current),
                    liveRegion: true,
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 6),
                      child: Center(
                        widthFactor: 1,
                        child: DshUiRollingValue(dshUiLiveNumber(node, current), number: number, unit: unit),
                      ),
                    ),
                  ),
                ),
                button(plus: true),
              ],
            ),
          ),
        ),
      ],
    );
  }
}

class _RoundButton extends StatelessWidget {
  const _RoundButton({super.key, required this.icon, required this.semanticLabel, required this.onTap});

  final IconData icon;
  final String semanticLabel;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final dark = theme.brightness == Brightness.dark;
    final on = onTap != null;
    // Pressable carries the label with its tap action, so a screen reader
    // can press it.
    return Pressable(
      enabled: on,
      onTap: onTap,
      semanticLabel: semanticLabel,
      haptic: false,
      behavior: HitTestBehavior.opaque,
      child: AnimatedContainer(
        duration: AppMotion.of(context, AppMotion.quick),
        width: 36,
        height: 36,
        decoration: ShapeDecoration(
          // The live button stands up from the well a little.
          color: on ? (dark ? colors.onSurface.withValues(alpha: 0.1) : Colors.white) : Colors.transparent,
          shape: const CircleBorder(),
          shadows: on && !dark
              ? [BoxShadow(color: Colors.black.withValues(alpha: 0.06), blurRadius: 3, offset: const Offset(0, 1))]
              : const [],
        ),
        child: Icon(icon, size: 16, color: on ? colors.onSurface : colors.onSurface.withValues(alpha: 0.28)),
      ),
    );
  }
}

// ───────────────────────── segmented ─────────────────────────

class _LiveSegmented extends StatelessWidget {
  const _LiveSegmented({required this.node, required this.value, required this.onChanged});

  final DshUiInput node;
  final Object? value;
  final ValueChanged<Object?>? onChanged;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final dark = theme.brightness == Brightness.dark;
    final options = node.options;
    final selected = options.indexWhere((o) => o.value == value);
    final duration = AppMotion.of(context, AppMotion.emphasized);
    final on = theme.textTheme.labelLarge!.copyWith(color: colors.onSurface, fontWeight: FontWeight.w600);
    final off = theme.textTheme.labelLarge!.copyWith(color: colors.onSurfaceVariant, fontWeight: FontWeight.w500);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(node.label, style: _labelStyle(context)),
        const SizedBox(height: 8),
        Container(
          height: 40,
          padding: const EdgeInsets.all(3),
          decoration: ShapeDecoration(color: context.dshUiWell, shape: Squircle.border(12)),
          child: LayoutBuilder(
            builder: (context, box) {
              final width = box.maxWidth / options.length;
              return Stack(
                children: [
                  // The selection is one piece that slides to its place.
                  if (selected >= 0)
                    AnimatedPositioned(
                      duration: duration,
                      curve: AppMotion.glide,
                      left: width * selected,
                      top: 0,
                      bottom: 0,
                      width: width,
                      child: DecoratedBox(
                        decoration: ShapeDecoration(
                          color: dark ? colors.onSurface.withValues(alpha: 0.13) : Colors.white,
                          shape: Squircle.border(9),
                          shadows: dark
                              ? const []
                              : [
                                  BoxShadow(
                                    color: Colors.black.withValues(alpha: 0.08),
                                    blurRadius: 6,
                                    offset: const Offset(0, 1),
                                  ),
                                ],
                        ),
                      ),
                    ),
                  Row(
                    children: [
                      for (var i = 0; i < options.length; i++)
                        Expanded(
                          child: Semantics(
                            button: true,
                            selected: i == selected,
                            child: GestureDetector(
                              behavior: HitTestBehavior.opaque,
                              onTap: onChanged == null || i == selected
                                  ? null
                                  : () {
                                      Feel.tick();
                                      onChanged!(options[i].value);
                                    },
                              child: Center(
                                child: AnimatedDefaultTextStyle(
                                  duration: AppMotion.of(context, AppMotion.quick),
                                  style: i == selected ? on : off,
                                  child: Text(options[i].label, maxLines: 1, overflow: TextOverflow.ellipsis),
                                ),
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
                ],
              );
            },
          ),
        ),
      ],
    );
  }
}

// ───────────────────────── chips ─────────────────────────

class _LiveChips extends StatelessWidget {
  const _LiveChips({required this.node, required this.value, required this.onChanged});

  final DshUiInput node;
  final Object? value;
  final ValueChanged<Object?>? onChanged;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final dark = theme.brightness == Brightness.dark;
    final chosen = node.multi && value is List ? (value as List) : [value];
    final duration = AppMotion.of(context, AppMotion.quick);
    void pick(String option) {
      Feel.tick();
      if (!node.multi) {
        onChanged!(option);
        return;
      }
      onChanged!([
        for (final o in node.options)
          if (o.value == option ? !chosen.contains(option) : chosen.contains(o.value)) o.value,
      ]);
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(node.label, style: _labelStyle(context)),
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final option in node.options)
              Builder(
                builder: (context) {
                  final on = chosen.contains(option.value);
                  return Semantics(
                    button: true,
                    selected: on,
                    child: Pressable(
                      enabled: onChanged != null,
                      onTap: onChanged == null ? null : () => pick(option.value),
                      haptic: false,
                      child: AnimatedContainer(
                        duration: duration,
                        curve: AppMotion.std,
                        height: 36,
                        padding: EdgeInsets.only(left: on ? 10 : 14, right: 14),
                        decoration: ShapeDecoration(
                          color: on
                              ? Color.alphaBlend(
                                  colors.primary.withValues(alpha: dark ? 0.24 : 0.12),
                                  context.dshUiWell,
                                )
                              : context.dshUiWell,
                          shape: StadiumBorder(
                            side: BorderSide(color: on ? colors.primary.withValues(alpha: 0.45) : Colors.transparent),
                          ),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            // The check grows in beside the label; nothing jumps.
                            AnimatedSize(
                              duration: duration,
                              curve: AppMotion.std,
                              child: on
                                  ? Padding(
                                      padding: const EdgeInsets.only(right: 4),
                                      child: Icon(AppIcons.selected, size: 14, color: colors.primary),
                                    )
                                  : const SizedBox.shrink(),
                            ),
                            Flexible(
                              child: Text(
                                option.label,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: theme.textTheme.labelLarge?.copyWith(
                                  color: on ? colors.primary : colors.onSurface,
                                  fontWeight: on ? FontWeight.w600 : FontWeight.w500,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  );
                },
              ),
          ],
        ),
      ],
    );
  }
}

// ───────────────────────── toggle ─────────────────────────

class _LiveToggle extends StatelessWidget {
  const _LiveToggle({required this.node, required this.value, required this.onChanged});

  final DshUiInput node;
  final bool value;
  final ValueChanged<Object?>? onChanged;

  @override
  Widget build(BuildContext context) {
    return MergeSemantics(
      child: Row(
        children: [
          Expanded(child: Text(node.label, style: _labelStyle(context))),
          const SizedBox(width: 12),
          Switch.adaptive(
            value: value,
            onChanged: onChanged == null
                ? null
                : (on) {
                    Feel.toggle(on);
                    onChanged!(on);
                  },
          ),
        ],
      ),
    );
  }
}

// ───────────────────────── stats ─────────────────────────

/// A row of metrics in a live card: one quiet panel, the numbers side by
/// side between hairlines, each rolling as the inputs move it.
class DshUiStatStrip extends StatelessWidget {
  const DshUiStatStrip({super.key, required this.metrics});

  final List<DshUiMetric> metrics;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final dsh = DshColors.of(context);
    final hairline = colors.outlineVariant.withValues(alpha: 0.6);
    // Two fit large; more come down a size so the row still reads at a glance.
    final big = metrics.length <= 2;
    Widget stat(DshUiMetric m) {
      final tone = switch (m.tone) {
        DshUiTone.good => dsh.success,
        DshUiTone.warn => dsh.warning,
        DshUiTone.bad => dsh.danger,
        DshUiTone.info => dsh.info,
        _ => null,
      };
      final number = (big ? AppType.display(size: 30) : AppType.display(size: 22)).copyWith(
        color: tone ?? colors.onSurface,
        fontWeight: FontWeight.w400,
      );
      final unit = theme.textTheme.titleSmall!.copyWith(
        color: tone ?? colors.onSurfaceVariant,
        fontWeight: FontWeight.w400,
      );
      return Semantics(
        container: true,
        label: context.l10n.viewMetricSemantics(m.label, m.value),
        child: ExcludeSemantics(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                m.label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.labelMedium?.copyWith(color: colors.onSurfaceVariant),
              ),
              const SizedBox(height: 2),
              FittedBox(
                fit: BoxFit.scaleDown,
                alignment: Alignment.centerLeft,
                child: DshUiRollingValue(m.value, number: number, unit: unit),
              ),
              if (m.caption case final caption?)
                Text(
                  caption,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodySmall?.copyWith(color: dsh.textTertiary),
                ),
            ],
          ),
        ),
      );
    }

    return DecoratedBox(
      decoration: ShapeDecoration(color: context.dshUiWell, shape: Squircle.border(16)),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
        child: IntrinsicHeight(
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (var i = 0; i < metrics.length; i++) ...[
                if (i > 0)
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 14),
                    child: VerticalDivider(width: 1, thickness: 1, color: hairline),
                  ),
                Expanded(child: stat(metrics[i])),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

/// The one strong button of a live card: a form's send.
class DshUiLiveSubmit extends StatelessWidget {
  const DshUiLiveSubmit({super.key, required this.label, required this.busy, required this.onPressed});

  final String label;
  final bool busy;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Pressable(
      enabled: onPressed != null && !busy,
      child: FilledButton(
        onPressed: busy ? null : onPressed,
        style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(46), shape: const StadiumBorder()),
        child: AnimatedSwitcher(
          duration: AppMotion.of(context, AppMotion.quick),
          child: busy
              ? SizedBox.square(
                  key: const ValueKey('busy'),
                  dimension: 18,
                  child: CircularProgressIndicator(strokeWidth: 2, color: colors.onSurfaceVariant),
                )
              : Text(label, key: const ValueKey('label')),
        ),
      ),
    );
  }
}
