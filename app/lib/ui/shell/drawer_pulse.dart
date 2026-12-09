// The drawer's top line: the whale and how many people have DSH Go open right
// now, the figures rolling as the count changes (lib/state/app_pulse_state.dart).
// Until a count has arrived (offline, or the share host out of reach) it is the
// wordmark. Tapped, it opens 来过的日子 (visit_calendar.dart); a dot after it
// says today's bubble is still to light.

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../l10n/l10n.dart';
import '../../state/app_pulse_state.dart';
import '../../state/visit_days_state.dart';
import '../common/pressable.dart';
import '../common/sliding_number.dart';
import '../theme/theme.dart';
import 'brand_mark.dart';
import 'visit_calendar.dart';

class DrawerPulse extends ConsumerWidget {
  const DrawerPulse({super.key, this.height = 19});

  /// As [BrandLockup.height].
  final double height;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final scheme = Theme.of(context).colorScheme;
    final pulse = ref.watch(appPulseProvider).value;
    final visits = ref.watch(visitDaysProvider);
    final unlit = visits.loaded && visits.lit != dayKey(ref.watch(visitClockProvider)());
    final size = height * 0.95;
    final line = AnimatedSwitcher(
      duration: AppMotion.of(context, AppMotion.quick),
      layoutBuilder: (current, previous) =>
          Stack(alignment: AlignmentDirectional.centerStart, children: [...previous, ?current]),
      child: pulse == null
          ? BrandLockup(key: const ValueKey('brand'), height: height)
          : BrandLockup(
              key: const ValueKey('online'),
              height: height,
              // Figures stand on the cap band, as 「DSH」 does.
              label: '0',
              word: Row(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.baseline,
                textBaseline: TextBaseline.alphabetic,
                children: [
                  SlidingNumber(
                    pulse.online,
                    style: AppType.wordmark(size: size, color: scheme.onSurface),
                  ),
                  SizedBox(width: size * 0.3),
                  Text(
                    l10n.pulseOnline,
                    style: TextStyle(fontSize: size * 0.74, color: scheme.onSurfaceVariant),
                  ),
                ],
              ),
            ),
    );
    return Pressable(
      onTap: () => showVisitCalendar(context),
      semanticLabel: pulse == null
          ? l10n.visitCalendarTitle
          : '${l10n.pulseOnlineLine(pulse.online, pulse.today)}\n${l10n.visitCalendarTitle}',
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          line,
          // After the words, where a badge goes: by the whale it would read
          // as the bead the whale already has.
          PositionedDirectional(
            end: -10,
            top: 1,
            child: AnimatedScale(
              scale: unlit ? 1 : 0,
              duration: AppMotion.of(context, AppMotion.standard),
              curve: unlit ? Curves.easeOutBack : Curves.easeIn,
              child: Container(
                width: 6,
                height: 6,
                decoration: BoxDecoration(color: scheme.primary, shape: BoxShape.circle),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
