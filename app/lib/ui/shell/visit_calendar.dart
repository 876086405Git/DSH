// 来过的日子, opened from the drawer's top line: a month of bubbles, one lit
// for each day DSH Go was opened (lib/state/visit_days_state.dart). The first
// time it opens on a day, that day's bubble lights up in front of the person
// and the counts roll on; the very first day and streaks of 3, 7, 14, 30, 100
// and 365 days get a line of their own. A lit bubble gives a little when
// tapped and lets a small bubble rise from it. Under the month, the past year
// of conversations, a square a day (talk_heatmap.dart).

import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../feel/feel.dart';
import '../../l10n/l10n.dart';
import '../../state/github_stars_state.dart';
import '../../state/visit_days_state.dart';
import '../common/app_sheet.dart';
import '../common/sheet_title_bar.dart';
import '../common/sliding_number.dart';
import '../common/smooth_size.dart';
import '../common/pressable.dart';
import '../theme/app_icons.dart';
import '../theme/theme.dart';
import '../star/star_prompt_dialog.dart' show openStarProject;
import 'brand_mark.dart';
import 'talk_heatmap.dart';

Future<void> showVisitCalendar(BuildContext context) =>
    showAppSheet<void>(context, isScrollControlled: true, builder: (_) => const VisitCalendar());

/// Today's line of its own, once today's bubble is lit: the first day ever,
/// or a streak worth marking.
String? visitMilestone(L10n l10n, VisitDays visits, int today) {
  if (visits.lit != today) return null;
  if (visits.days.length == 1) return l10n.visitMilestoneFirst;
  return switch (visits.streakTo(today)) {
    3 => l10n.visitMilestone3,
    7 => l10n.visitMilestone7,
    14 => l10n.visitMilestone14,
    30 => l10n.visitMilestone30,
    100 => l10n.visitMilestone100,
    365 => l10n.visitMilestone365,
    _ => null,
  };
}

class VisitCalendar extends ConsumerStatefulWidget {
  const VisitCalendar({super.key});

  @override
  ConsumerState<VisitCalendar> createState() => _VisitCalendarState();
}

class _VisitCalendarState extends ConsumerState<VisitCalendar> with SingleTickerProviderStateMixin {
  /// Today's bubble lighting up.
  late final _light = AnimationController(vsync: this, duration: const Duration(milliseconds: 900));
  late DateTime _month;
  Timer? _wait;

  /// The day the sheet has shown (lit, or is lighting): open across midnight,
  /// the new day lights up too.
  int? _day;

  @override
  void initState() {
    super.initState();
    final now = ref.read(visitClockProvider)();
    _month = DateTime(now.year, now.month);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      unawaited(ref.read(githubStarsProvider.notifier).refresh());
      // Open across midnight: today still counts.
      unawaited(ref.read(visitDaysProvider.notifier).mark());
      ref.listenManual(visitDaysProvider, (_, visits) => _begin(visits), fireImmediately: true);
    });
  }

  void _begin(VisitDays visits) {
    final today = ref.read(visitDaysProvider.notifier).today;
    if (!visits.loaded || _day == today) return;
    _day = today;
    _wait?.cancel();
    if (visits.lit == today) {
      _light.value = 1;
      return;
    }
    _light.value = 0;
    // Once the sheet has risen.
    _wait = Timer(AppMotion.of(context, AppMotion.sheetIn), _lightUp);
  }

  void _lightUp() {
    if (!mounted) return;
    final days = ref.read(visitDaysProvider.notifier);
    unawaited(days.light());
    final marked = visitMilestone(context.l10n, ref.read(visitDaysProvider), days.today) != null;
    Feel.haptic(marked ? Haptic.success : Haptic.tap);
    if (AppMotion.reduced(context)) {
      _light.value = 1;
    } else {
      unawaited(_light.forward(from: 0));
    }
  }

  @override
  void dispose() {
    _wait?.cancel();
    _light.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final scheme = Theme.of(context).colorScheme;
    final visits = ref.watch(visitDaysProvider);
    final stars = ref.watch(githubStarsProvider);
    final now = ref.watch(visitClockProvider)();
    final today = dayKey(now);
    // Until today's bubble is lit, the counts are yesterday's; they roll on with it.
    final pending = visits.lit != today && visits.days.contains(today) ? 1 : 0;
    final first = visits.first;
    final earliest = first == null ? _month : DateTime(first ~/ 10000, first ~/ 100 % 100);
    final latest = DateTime(now.year, now.month);
    void go(int by) {
      Feel.tick();
      setState(() => _month = DateTime(_month.year, _month.month + by));
    }

    final back = _month.isAfter(earliest);
    final on = _month.isBefore(latest);
    return SafeArea(
      top: false,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SheetTitleBar(l10n.visitCalendarTitle),
          Flexible(
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(SheetTitleBar.inset, 4, SheetTitleBar.inset, 20),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  _Counts(
                    streak: visits.streakTo(today, withDay: pending == 0),
                    month: visits.inMonth(now.year, now.month) - pending,
                    total: visits.days.length - pending,
                  ),
                  _Milestone(visitMilestone(l10n, visits, today)),
                  const SizedBox(height: 18),
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          DateFormat.yMMMM(Localizations.localeOf(context).toLanguageTag()).format(_month),
                          style: TextStyle(fontSize: 15, fontWeight: FontWeight.w600, color: scheme.onSurface),
                        ),
                      ),
                      IconButton(
                        tooltip: l10n.visitMonthPrevious,
                        onPressed: back ? () => go(-1) : null,
                        icon: const Icon(AppIcons.pagePrevious, size: 18),
                      ),
                      IconButton(
                        tooltip: l10n.visitMonthNext,
                        onPressed: on ? () => go(1) : null,
                        icon: const Icon(AppIcons.pageNext, size: 18),
                      ),
                    ],
                  ),
                  const SizedBox(height: 4),
                  GestureDetector(
                    behavior: HitTestBehavior.translucent,
                    onHorizontalDragEnd: (details) {
                      final v = details.primaryVelocity ?? 0;
                      if (v > 300 && back) go(-1);
                      if (v < -300 && on) go(1);
                    },
                    child: SmoothSize(
                      duration: AppMotion.of(context, AppMotion.standard),
                      curve: Curves.easeOutCubic,
                      alignment: Alignment.topCenter,
                      child: AnimatedSwitcher(
                        duration: AppMotion.of(context, AppMotion.quick),
                        child: _Month(
                          key: ValueKey(_month),
                          month: _month,
                          visits: visits,
                          today: today,
                          light: _light,
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(height: 28),
                  const TalkHeatmap(),
                  if (stars != null) ...[
                    const SizedBox(height: 20),
                    // Goes to the project's page, as 关于's 「给 dsh-go 点个 star」 does.
                    Pressable(
                      onTap: () => openStarProject(
                        ProviderScope.containerOf(context, listen: false),
                        ScaffoldMessenger.maybeOf(context),
                      ),
                      haptic: false,
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Icon(AppIcons.starProject, size: 13, color: scheme.onSurfaceVariant),
                          const SizedBox(width: 6),
                          Flexible(
                            child: Text(
                              l10n.visitStarsLine(stars),
                              style: AppType.tabular(TextStyle(fontSize: 12, color: scheme.onSurfaceVariant)),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _Counts extends StatelessWidget {
  const _Counts({required this.streak, required this.month, required this.total});

  final int streak;
  final int month;
  final int total;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final scheme = Theme.of(context).colorScheme;
    final label = AppType.eyebrow(color: scheme.onSurfaceVariant);
    Widget count(int value, TextStyle style, double unit) => Row(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.baseline,
      textBaseline: TextBaseline.alphabetic,
      children: [
        SlidingNumber(value, style: style),
        SizedBox(width: unit * 0.3),
        Text(
          l10n.visitDaysUnit(value),
          style: TextStyle(fontSize: unit, color: scheme.onSurfaceVariant),
        ),
      ],
    );
    Widget small(String title, int value) => Column(
      crossAxisAlignment: CrossAxisAlignment.end,
      children: [
        Text(title, style: label),
        const SizedBox(height: 4),
        count(value, TextStyle(fontSize: 22, fontWeight: FontWeight.w500, color: scheme.onSurface), 12),
      ],
    );
    return MediaQuery.withClampedTextScaling(
      maxScaleFactor: 1.5,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(l10n.visitStreakLabel, style: label),
                const SizedBox(height: 6),
                count(streak, AppType.display(size: 52, color: scheme.onSurface), 15),
              ],
            ),
          ),
          small(l10n.visitThisMonth, month),
          const SizedBox(width: 24),
          small(l10n.visitInAll, total),
        ],
      ),
    );
  }
}

/// Today's line of its own: a small capsule that comes up with the bubble.
class _Milestone extends StatelessWidget {
  const _Milestone(this.text);

  final String? text;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final text = this.text;
    return SmoothSize(
      duration: AppMotion.of(context, AppMotion.emphasized),
      curve: Curves.easeOutCubic,
      alignment: Alignment.topLeft,
      child: AnimatedSwitcher(
        duration: AppMotion.of(context, AppMotion.emphasized),
        transitionBuilder: (child, animation) => FadeTransition(
          opacity: animation,
          child: ScaleTransition(
            scale: Tween(begin: 0.9, end: 1.0).animate(CurvedAnimation(parent: animation, curve: Curves.easeOutBack)),
            alignment: Alignment.centerLeft,
            child: child,
          ),
        ),
        layoutBuilder: (current, previous) => Stack(alignment: Alignment.topLeft, children: [...previous, ?current]),
        child: text == null
            ? const SizedBox(width: double.infinity)
            : Padding(
                key: ValueKey(text),
                padding: const EdgeInsets.only(top: 14),
                child: Align(
                  alignment: AlignmentDirectional.centerStart,
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      color: scheme.primary.withValues(alpha: 0.10),
                      borderRadius: BorderRadius.circular(999),
                    ),
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(10, 7, 14, 7),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const BrandMark(size: 16),
                          const SizedBox(width: 8),
                          Flexible(
                            child: Text(text, style: TextStyle(fontSize: 13, color: scheme.onSurface)),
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

enum _Day {
  /// Before the first day kept, or still to come: just the date.
  quiet,

  /// The app wasn't opened.
  missed,

  /// It was.
  came,

  /// Today: lit by [_Month.light].
  today,
}

class _Month extends StatelessWidget {
  const _Month({super.key, required this.month, required this.visits, required this.today, required this.light});

  final DateTime month;
  final VisitDays visits;
  final int today;
  final Animation<double> light;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final scheme = Theme.of(context).colorScheme;
    final local = MaterialLocalizations.of(context);
    final start = local.firstDayOfWeekIndex;
    final lead = (DateTime(month.year, month.month).weekday % 7 - start) % 7;
    final count = DateTime(month.year, month.month + 1, 0).day;
    final rows = ((lead + count) / 7).ceil();
    final first = visits.first;
    final dateFormat = DateFormat.MMMd(Localizations.localeOf(context).toLanguageTag());
    return LayoutBuilder(
      builder: (context, box) {
        final cell = math.min(box.maxWidth / 7, 52.0);
        Widget at(int index) {
          final date = index - lead + 1;
          if (date < 1 || date > count) return SizedBox.square(dimension: cell);
          final key = dayKey(DateTime(month.year, month.month, date));
          final kind = key == today
              ? _Day.today
              : key > today || first == null || key < first
              ? _Day.quiet
              : visits.days.contains(key)
              ? _Day.came
              : _Day.missed;
          final day = dateFormat.format(DateTime(month.year, month.month, date));
          return _Bubble(
            date: date,
            kind: kind,
            size: cell,
            light: kind == _Day.today ? light : null,
            label: kind == _Day.came || kind == _Day.today ? l10n.visitDayCame(day) : day,
          );
        }

        return Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  for (var i = 0; i < 7; i++)
                    SizedBox(
                      width: cell,
                      height: 24,
                      child: Center(
                        child: Text(
                          local.narrowWeekdays[(start + i) % 7],
                          style: TextStyle(fontSize: 11, color: scheme.onSurfaceVariant),
                        ),
                      ),
                    ),
                ],
              ),
              for (var r = 0; r < rows; r++)
                Row(mainAxisSize: MainAxisSize.min, children: [for (var c = 0; c < 7; c++) at(r * 7 + c)]),
            ],
          ),
        );
      },
    );
  }
}

class _Bubble extends StatefulWidget {
  const _Bubble({required this.date, required this.kind, required this.size, required this.label, this.light});

  final int date;
  final _Day kind;
  final double size;
  final String label;

  /// Today's: 0 unlit, 1 lit, between it is lighting up.
  final Animation<double>? light;

  @override
  State<_Bubble> createState() => _BubbleState();
}

class _BubbleState extends State<_Bubble> with SingleTickerProviderStateMixin {
  /// A tap: the bubble gives, and a small one rises from it.
  AnimationController? _pop;

  void _tap() {
    Feel.tick();
    if (AppMotion.reduced(context)) return;
    if (_pop == null) {
      setState(() => _pop = AnimationController(vsync: this, duration: const Duration(milliseconds: 700)));
    }
    unawaited(_pop!.forward(from: 0));
  }

  @override
  void dispose() {
    _pop?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final light = widget.light;
    final pop = _pop;
    Widget draw(BuildContext context, Widget? _) {
      final t = light?.value ?? (widget.kind == _Day.came ? 1.0 : 0.0);
      final fill = const Interval(0.12, 0.5, curve: Curves.easeOut).transform(t);
      final ring = light == null ? 0.0 : const Interval(0.25, 1, curve: Curves.easeOutCubic).transform(t);
      final p = pop?.value ?? 0;
      // Lighting: a small squeeze, then up past full and back. A tap: a quick give.
      var scale = t < 0.12
          ? 1 - 0.16 * (t / 0.12)
          : 0.84 + 0.16 * Curves.easeOutBack.transform(const Interval(0.12, 0.7).transform(t));
      if (light == null) scale = 1;
      scale *= 1 - 0.12 * math.sin(math.pi * math.min(p / 0.4, 1));
      final textColor = switch (widget.kind) {
        _Day.quiet => scheme.onSurface.withValues(alpha: 0.28),
        _Day.missed => scheme.onSurfaceVariant,
        _Day.came || _Day.today => Color.lerp(
          widget.kind == _Day.today ? scheme.primary : scheme.onSurfaceVariant,
          scheme.onPrimary,
          fill,
        )!,
      };
      return Transform.scale(
        scale: scale,
        child: CustomPaint(
          painter: _BubblePainter(
            fill: fill,
            ring: ring,
            pop: p,
            color: scheme.primary,
            outline: switch (widget.kind) {
              _Day.quiet => null,
              _Day.missed => scheme.outlineVariant,
              _Day.came => scheme.outlineVariant,
              _Day.today => scheme.primary,
            },
            outlineWidth: widget.kind == _Day.today ? 1.6 : 1.1,
          ),
          child: SizedBox.square(
            dimension: widget.size,
            child: Center(
              child: Text(
                '${widget.date}',
                style: AppType.tabular(
                  TextStyle(
                    fontSize: math.min(13, widget.size * 0.3),
                    fontWeight: widget.kind == _Day.today ? FontWeight.w600 : FontWeight.w400,
                    color: textColor,
                    height: 1,
                  ),
                ),
              ),
            ),
          ),
        ),
      );
    }

    final lit = widget.kind == _Day.came || widget.kind == _Day.today;
    final animation = Listenable.merge([?light, ?pop]);
    return Semantics(
      container: true,
      label: widget.label,
      excludeSemantics: true,
      onTap: lit ? _tap : null,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: lit ? _tap : null,
        child: AnimatedBuilder(animation: animation, builder: draw),
      ),
    );
  }
}

class _BubblePainter extends CustomPainter {
  const _BubblePainter({
    required this.fill,
    required this.ring,
    required this.pop,
    required this.color,
    required this.outline,
    required this.outlineWidth,
  });

  final double fill;
  final double ring;
  final double pop;
  final Color color;
  final Color? outline;
  final double outlineWidth;

  @override
  void paint(Canvas canvas, Size size) {
    final c = size.center(Offset.zero);
    final r = size.shortestSide * 0.34;
    final outline = this.outline;
    if (outline != null && fill < 1) {
      canvas.drawCircle(
        c,
        r,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = outlineWidth
          ..color = outline.withValues(alpha: outline.a * (1 - fill)),
      );
    }
    if (fill > 0) {
      // A bubble: lighter where the light comes from, and a glint.
      final light = Color.lerp(color, Colors.white, 0.55)!;
      final body = Color.lerp(color, Colors.white, 0.12)!;
      canvas.drawCircle(
        c,
        r,
        Paint()
          ..shader = RadialGradient(
            center: const Alignment(-0.35, -0.45),
            colors: [
              light.withValues(alpha: fill),
              body.withValues(alpha: fill),
            ],
          ).createShader(Rect.fromCircle(center: c, radius: r)),
      );
      canvas
        ..save()
        ..translate(c.dx - r * 0.4, c.dy - r * 0.44)
        ..rotate(-0.6)
        ..drawOval(
          Rect.fromCenter(center: Offset.zero, width: r * 0.46, height: r * 0.22),
          Paint()..color = Colors.white.withValues(alpha: 0.5 * fill),
        )
        ..restore();
    }
    if (ring > 0 && ring < 1) {
      canvas.drawCircle(
        c,
        r * (1 + 0.6 * ring),
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.5
          ..color = color.withValues(alpha: 0.45 * (1 - ring)),
      );
    }
    if (pop > 0 && pop < 1) {
      final t = Curves.easeOut.transform(pop);
      final at = Offset(c.dx + r * 0.3 * math.sin(t * math.pi), c.dy - r * (1.05 + 1.4 * t));
      final small = r * 0.2 * (1 - 0.3 * t);
      canvas.drawCircle(
        at,
        small,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.2
          ..color = color.withValues(alpha: 0.7 * (1 - pop)),
      );
      canvas.drawCircle(
        at.translate(-small * 0.35, -small * 0.35),
        small * 0.22,
        Paint()..color = color.withValues(alpha: 0.5 * (1 - pop)),
      );
    }
  }

  @override
  bool shouldRepaint(_BubblePainter old) =>
      old.fill != fill ||
      old.ring != ring ||
      old.pop != pop ||
      old.color != color ||
      old.outline != outline ||
      old.outlineWidth != outlineWidth;
}
