// `checklist` of a live card on the phone: lines ticked off with a drawn
// check, a quiet count and bar above them, and the ticks kept with the
// message (scrolling away or rebuilding the card keeps them). Nothing is
// sent to the model.

import 'package:flutter/material.dart';

import '../../../feel/feel.dart';
import '../../../l10n/l10n.dart';
import '../../common/fluid_bits.dart' show DrawnCheck;
import '../../common/pressable.dart';
import '../../theme/theme.dart';
import 'dsh_ui_model.dart';
import 'dsh_ui_style.dart';
import 'dsh_ui_widgets.dart' show dshUiCardMemoryKey;

/// Ticks of checklists in a card with a memory key ([dshUiCardMemoryKey]).
final _ticks = <String, Set<int>>{};

/// The ticks remembered under [key]; [current] when there are none yet.
Set<int> _remembered(String key, Set<int> current) {
  final hit = _ticks.remove(key) ?? current;
  _ticks[key] = hit;
  if (_ticks.length > 64) _ticks.remove(_ticks.keys.first);
  return hit;
}

/// Forgets every checklist's ticks (tests).
@visibleForTesting
void resetDshUiChecklists() => _ticks.clear();

class DshUiChecklistView extends StatefulWidget {
  const DshUiChecklistView({super.key, required this.node});

  final DshUiChecklist node;

  @override
  State<DshUiChecklistView> createState() => _DshUiChecklistViewState();
}

class _DshUiChecklistViewState extends State<DshUiChecklistView> {
  late Set<int> _done = {
    for (final (i, item) in widget.node.items.indexed)
      if (item.done) i,
  };

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (dshUiCardMemoryKey(context) case final key?) _done = _remembered('$key/${widget.node.path}', _done);
  }

  void _toggle(int i) {
    final total = widget.node.items.length;
    setState(() => _done.contains(i) ? _done.remove(i) : _done.add(i));
    if (_done.length == total) {
      Feel.moment(Haptic.success);
    } else {
      Feel.tick();
    }
  }

  void _clear() {
    Feel.tap();
    setState(_done.clear);
  }

  @override
  Widget build(BuildContext context) {
    final node = widget.node;
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final dsh = DshColors.of(context);
    final l10n = context.l10n;
    final total = node.items.length;
    final done = _done.length;
    final all = done == total;
    final duration = AppMotion.of(context, AppMotion.standard);
    final accent = all ? dsh.success : colors.primary;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                node.label ?? (all ? l10n.viewUiChecklistAllDone : ''),
                style: theme.textTheme.labelLarge?.copyWith(color: colors.onSurfaceVariant),
              ),
            ),
            if (done > 0)
              Pressable(
                onTap: _clear,
                haptic: false,
                semanticLabel: l10n.viewUiChecklistClear,
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
                  child: Text(
                    l10n.viewUiChecklistClear,
                    style: theme.textTheme.labelSmall?.copyWith(color: dsh.textTertiary),
                  ),
                ),
              ),
            AnimatedDefaultTextStyle(
              duration: duration,
              style: AppType.tabular(theme.textTheme.labelLarge!.copyWith(color: accent, fontWeight: FontWeight.w600)),
              child: Text(l10n.viewUiChecklistProgress(done, total)),
            ),
          ],
        ),
        const SizedBox(height: 8),
        ClipRRect(
          borderRadius: BorderRadius.circular(2),
          child: SizedBox(
            height: 4,
            child: Stack(
              children: [
                Positioned.fill(child: ColoredBox(color: context.dshUiWell)),
                AnimatedFractionallySizedBox(
                  duration: duration,
                  curve: AppMotion.std,
                  widthFactor: total == 0 ? 0 : done / total,
                  child: AnimatedContainer(duration: duration, color: accent),
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 6),
        for (final (i, item) in node.items.indexed)
          _Line(
            key: ValueKey('check:${node.path}:$i'),
            item: item,
            done: _done.contains(i),
            color: accent,
            onTap: () => _toggle(i),
          ),
      ],
    );
  }
}

class _Line extends StatelessWidget {
  const _Line({super.key, required this.item, required this.done, required this.color, required this.onTap});

  final DshUiCheckItem item;
  final bool done;

  /// The ticks' colour: the card's accent, green once every line is done.
  final Color color;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final dsh = DshColors.of(context);
    final duration = AppMotion.of(context, AppMotion.quick);
    return Semantics(
      checked: done,
      child: Pressable(
        onTap: onTap,
        haptic: false,
        semanticLabel: item.detail == null ? item.label : '${item.label}, ${item.detail}',
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: DshUiMetrics.control),
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 8),
            child: Row(
              children: [
                AnimatedContainer(
                  duration: duration,
                  curve: AppMotion.std,
                  width: 22,
                  height: 22,
                  decoration: ShapeDecoration(
                    color: done ? color.withValues(alpha: 0.16) : Colors.transparent,
                    shape: CircleBorder(
                      side: BorderSide(color: done ? color.withValues(alpha: 0.6) : dsh.textTertiary, width: 1.5),
                    ),
                  ),
                  alignment: Alignment.center,
                  child: done ? DrawnCheck(size: 13, color: color) : null,
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      AnimatedDefaultTextStyle(
                        duration: duration,
                        style: theme.textTheme.bodyMedium!.copyWith(
                          color: done ? dsh.textTertiary : colors.onSurface,
                          decoration: done ? TextDecoration.lineThrough : TextDecoration.none,
                          decorationColor: dsh.textTertiary,
                        ),
                        child: Text(item.label),
                      ),
                      if (item.detail case final detail?)
                        Text(detail, style: theme.textTheme.bodySmall?.copyWith(color: dsh.textTertiary)),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
