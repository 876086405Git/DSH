// Deep-sea boarding pass dialog and keepsake badge cabinet unlocked by ten
// rapid knocks on the author row in About DSH Go.

import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../feel/feel.dart';
import '../../l10n/l10n.dart';
import '../../state/app_info.dart';
import '../../state/easter_egg_state.dart';
import '../../state/update_state.dart';
import '../common/app_dialog.dart';
import '../common/app_sheet.dart';
import '../common/sheet_title_bar.dart';
import '../shell/brand_mark.dart';
import '../theme/app_icons.dart';
import '../theme/theme.dart';
import 'stargazer_plaque.dart' show StargazerMedallion, showStargazerSheet;

enum _TicketChoice { openCabinet, keep }

/// Shows the Deep-Sea Boarding Pass dialog; if the person chooses "Open
/// keepsake box", smoothly transitions into [showEasterEggCabinetSheet].
Future<void> showEasterEggTicketDialog(BuildContext context, WidgetRef ref) async {
  final choice = await showAppDialog<_TicketChoice>(
    context: context,
    builder: (_) => const EasterEggTicketDialog(),
  );
  if (choice == _TicketChoice.openCabinet && context.mounted) {
    Feel.tap();
    await showEasterEggCabinetSheet(context, ref);
  }
}

/// Shows the frosted-glass Deep-Sea Keepsake Cabinet bottom sheet.
Future<void> showEasterEggCabinetSheet(BuildContext context, WidgetRef ref) async {
  final notifier = ref.read(easterEggProvider.notifier);
  final signals = await notifier.readAmbientSignals();
  notifier.syncAmbientBadges(hasCompanion: signals.hasCompanion, hasRemoteHost: signals.hasRemoteHost);
  if (!context.mounted) return;
  final reopenTicket = await showAppSheet<bool>(
    context,
    glass: true,
    isScrollControlled: true,
    builder: (_) => const EasterEggCabinetSheet(),
  );
  if (reopenTicket == true && context.mounted) {
    Feel.tap();
    await showEasterEggTicketDialog(context, ref);
  }
}

String _formatEchoDate(int? utcMs) {
  final dt = utcMs == null ? DateTime.now() : DateTime.fromMillisecondsSinceEpoch(utcMs, isUtc: true).toLocal();
  final y = dt.year.toString().padLeft(4, '0');
  final m = dt.month.toString().padLeft(2, '0');
  final d = dt.day.toString().padLeft(2, '0');
  return '$y.$m.$d';
}

class EasterEggTicketDialog extends ConsumerWidget {
  const EasterEggTicketDialog({super.key});

  static const maxWidth = 368.0;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final colors = DshColors.of(context);
    final scale = MediaQuery.textScalerOf(context);
    final egg = ref.watch(easterEggProvider);
    final hull = ref.watch(appUpdateProvider.select((s) => s.current.name));
    final callsign = egg.callsign ?? '042A';
    final total = EasterEggBadgeId.values.length;

    return Dialog(
      key: const ValueKey('easter-egg-ticket-dialog'),
      insetPadding: const EdgeInsets.symmetric(horizontal: 22, vertical: 24),
      constraints: const BoxConstraints(minWidth: 280, maxWidth: maxWidth),
      shape: Squircle.border(AppShape.xl),
      clipBehavior: Clip.antiAlias,
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _SonarTicketHeader(
              eyebrow: l10n.easterEggTicketEyebrow,
              callsign: '#$callsign',
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(24, 20, 24, 14),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Semantics(
                    header: true,
                    child: Text(
                      l10n.easterEggTicketTitle,
                      key: const ValueKey('easter-egg-ticket-title'),
                      textAlign: TextAlign.center,
                      style: theme.textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w700),
                    ),
                  ),
                  const SizedBox(height: 10),
                  Text(
                    l10n.easterEggTicketBody,
                    textAlign: TextAlign.center,
                    style: theme.textTheme.bodyMedium?.copyWith(color: scheme.onSurfaceVariant, height: 1.5),
                  ),
                  const SizedBox(height: 12),
                  Text(
                    '— ${AppInfo.author} · ${AppInfo.authorWebsiteHost}',
                    textAlign: TextAlign.center,
                    style: AppType.tabular(
                      (theme.textTheme.labelMedium ?? const TextStyle(fontSize: 12)).copyWith(
                        color: colors.textTertiary,
                        letterSpacing: 0.3,
                      ),
                    ),
                  ),
                ],
              ),
            ),
            _TicketPerforation(
              cutoutColor: Colors.black.withValues(alpha: theme.brightness == Brightness.dark ? 0.52 : 0.24),
              dashColor: scheme.outlineVariant.withValues(alpha: 0.65),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 10, 20, 18),
              child: Row(
                children: [
                  Expanded(
                    child: _StubMetric(
                      label: l10n.easterEggTicketFirstEcho,
                      value: _formatEchoDate(egg.unlockedAtMs),
                    ),
                  ),
                  Expanded(
                    child: _StubMetric(
                      label: l10n.easterEggTicketHull,
                      value: hull,
                    ),
                  ),
                  Expanded(
                    child: _StubMetric(
                      label: l10n.easterEggTicketBadges,
                      value: '${egg.unlockedCount} / $total',
                      accent: true,
                    ),
                  ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(24, 0, 24, 16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  FilledButton.icon(
                    key: const ValueKey('easter-egg-open-cabinet'),
                    style: FilledButton.styleFrom(
                      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 11),
                    ),
                    onPressed: () => Navigator.pop(context, _TicketChoice.openCabinet),
                    icon: Icon(AppIcons.badgeEarned, size: scale.scale(18)),
                    label: Text(l10n.easterEggOpenCabinet, textAlign: TextAlign.center),
                  ),
                  const SizedBox(height: 6),
                  TextButton(
                    key: const ValueKey('easter-egg-keep-ticket'),
                    style: TextButton.styleFrom(
                      minimumSize: const Size.fromHeight(42),
                      foregroundColor: colors.textTertiary,
                    ),
                    onPressed: () => Navigator.pop(context, _TicketChoice.keep),
                    child: Text(l10n.easterEggKeepTicket, textAlign: TextAlign.center),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _SonarTicketHeader extends StatefulWidget {
  const _SonarTicketHeader({required this.eyebrow, required this.callsign});

  final String eyebrow;
  final String callsign;

  @override
  State<_SonarTicketHeader> createState() => _SonarTicketHeaderState();
}

class _SonarTicketHeaderState extends State<_SonarTicketHeader> with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1400),
  );
  late final Animation<double> _wave = CurvedAnimation(parent: _controller, curve: Curves.easeOutCubic);
  bool _started = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (AppMotion.reduced(context)) {
      _controller.stop();
      _controller.value = 1.0;
    } else if (!_started) {
      _started = true;
      unawaited(_controller.forward(from: 0));
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final dark = theme.brightness == Brightness.dark;
    final fg = dark ? const Color(0xFFE2EEFF) : const Color(0xFF17345C);
    final subFg = dark ? const Color(0xFF93B4E2) : const Color(0xFF426799);

    return SizedBox(
      height: 168,
      child: AnimatedBuilder(
        animation: _wave,
        builder: (context, child) => CustomPaint(
          painter: _DeepSeaSonarPainter(progress: (_wave.value * 1.35) % 1.0, dark: dark),
          child: child,
        ),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 14, 20, 14),
          child: Column(
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      widget.eyebrow,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.labelSmall?.copyWith(
                        color: subFg,
                        fontWeight: FontWeight.w600,
                        letterSpacing: 0.7,
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Text(
                    widget.callsign,
                    key: const ValueKey('easter-egg-callsign'),
                    style: AppType.tabular(
                      (theme.textTheme.labelSmall ?? const TextStyle(fontSize: 11)).copyWith(
                        color: fg,
                        fontWeight: FontWeight.w700,
                        letterSpacing: 0.6,
                      ),
                    ),
                  ),
                ],
              ),
              Expanded(
                child: Center(
                  child: Transform.translate(
                    offset: BrandMark.opticalShift(52),
                    child: const BrandMark(size: 52),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _DeepSeaSonarPainter extends CustomPainter {
  const _DeepSeaSonarPainter({required this.progress, required this.dark});

  final double progress;
  final bool dark;

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    canvas.save();
    canvas.clipRect(rect);
    final bgColors = dark
        ? const [Color(0xFF0A1D37), Color(0xFF102A4C), Color(0xFF191D3A)]
        : const [Color(0xFFE3F0FF), Color(0xFFEDF4FF), Color(0xFFF3EEFF)];
    canvas.drawRect(
      rect,
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: bgColors,
        ).createShader(rect),
    );

    final center = Offset(size.width * 0.5, size.height * 0.58);
    final maxR = size.width * 0.48;

    // Soft radial aurora behind the flying-fish glyph.
    final glowRect = Rect.fromCircle(center: center, radius: maxR * 0.78);
    canvas.drawCircle(
      center,
      maxR * 0.78,
      Paint()
        ..shader = RadialGradient(
          colors: dark
              ? const [Color(0x5238BDF8), Color(0x28A78BFA), Color(0x00102A4C)]
              : const [Color(0x403B82F6), Color(0x248B5CF6), Color(0x00EDF4FF)],
          stops: const [0.0, 0.52, 1.0],
        ).createShader(glowRect),
    );

    // Three concentric expanding sonar ripples.
    final ringBase = dark ? const Color(0xFF7DD3FC) : const Color(0xFF2563EB);
    for (var i = 0; i < 3; i++) {
      final phase = (progress + i / 3.0) % 1.0;
      final radius = 26.0 + phase * (maxR - 26.0);
      final alpha = (1.0 - phase) * (dark ? 0.30 : 0.22);
      canvas.drawCircle(
        center,
        radius,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.1
          ..color = ringBase.withValues(alpha: alpha),
      );
    }

    // Quiet compass crosshair ticks on the inner orbit.
    final orbitR = 44.0;
    final tickPaint = Paint()
      ..strokeWidth = 1.2
      ..strokeCap = StrokeCap.round
      ..color = ringBase.withValues(alpha: dark ? 0.34 : 0.26);
    for (var k = 0; k < 4; k++) {
      final angle = k * math.pi / 2;
      final p1 = center + Offset(math.cos(angle) * (orbitR - 4), math.sin(angle) * (orbitR - 4));
      final p2 = center + Offset(math.cos(angle) * (orbitR + 4), math.sin(angle) * (orbitR + 4));
      canvas.drawLine(p1, p2, tickPaint);
    }

    // Subtle deep-sea starlight motes.
    const motes = [
      (0.16, 0.36, 1.6),
      (0.27, 0.74, 1.3),
      (0.76, 0.34, 1.8),
      (0.85, 0.68, 1.4),
      (0.64, 0.80, 1.2),
      (0.35, 0.28, 1.2),
    ];
    final moteBase = dark ? const Color(0xFFBAE6FD) : const Color(0xFF3B82F6);
    for (var i = 0; i < motes.length; i++) {
      final (fx, fy, r) = motes[i];
      final twinkle = 0.45 + 0.55 * math.sin((progress * 2 * math.pi) + i * 1.3);
      canvas.drawCircle(
        Offset(size.width * fx, size.height * fy),
        r,
        Paint()..color = moteBase.withValues(alpha: (dark ? 0.55 : 0.36) * twinkle),
      );
    }
    canvas.drawLine(
      Offset(0, size.height - 0.5),
      Offset(size.width, size.height - 0.5),
      Paint()
        ..strokeWidth = 1
        ..color = ringBase.withValues(alpha: dark ? 0.16 : 0.12),
    );
    canvas.restore();
  }

  @override
  bool shouldRepaint(_DeepSeaSonarPainter old) => old.progress != progress || old.dark != dark;
}

class _TicketPerforation extends StatelessWidget {
  const _TicketPerforation({required this.cutoutColor, required this.dashColor});

  final Color cutoutColor;
  final Color dashColor;

  @override
  Widget build(BuildContext context) => SizedBox(
    height: 20,
    child: CustomPaint(
      painter: _PerforationPainter(cutoutColor: cutoutColor, dashColor: dashColor),
    ),
  );
}

class _PerforationPainter extends CustomPainter {
  const _PerforationPainter({required this.cutoutColor, required this.dashColor});

  final Color cutoutColor;
  final Color dashColor;

  @override
  void paint(Canvas canvas, Size size) {
    final cy = size.height / 2;
    const notchR = 8.0;
    final notchPaint = Paint()..color = cutoutColor;
    canvas.drawCircle(Offset(0, cy), notchR, notchPaint);
    canvas.drawCircle(Offset(size.width, cy), notchR, notchPaint);

    final dashPaint = Paint()
      ..color = dashColor
      ..strokeWidth = 1.1
      ..strokeCap = StrokeCap.round;
    var x = notchR + 10.0;
    final end = size.width - notchR - 10.0;
    while (x < end) {
      canvas.drawLine(Offset(x, cy), Offset(math.min(x + 4.5, end), cy), dashPaint);
      x += 9.5;
    }
  }

  @override
  bool shouldRepaint(_PerforationPainter old) => old.cutoutColor != cutoutColor || old.dashColor != dashColor;
}

class _StubMetric extends StatelessWidget {
  const _StubMetric({required this.label, required this.value, this.accent = false});

  final String label;
  final String value;
  final bool accent;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final colors = DshColors.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 4),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            textAlign: TextAlign.center,
            style: theme.textTheme.labelSmall?.copyWith(color: colors.textTertiary),
          ),
          const SizedBox(height: 3),
          Text(
            value,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            textAlign: TextAlign.center,
            style: AppType.tabular(
              (theme.textTheme.labelLarge ?? const TextStyle(fontSize: 13)).copyWith(
                fontWeight: FontWeight.w700,
                color: accent ? scheme.primary : scheme.onSurface,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class EasterEggCabinetSheet extends ConsumerWidget {
  const EasterEggCabinetSheet({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final colors = DshColors.of(context);
    final egg = ref.watch(easterEggProvider);
    final total = EasterEggBadgeId.values.length;

    final stargazer = egg.stargazer;
    final specs = [
      _BadgeSpec(
        id: EasterEggBadgeId.stargazer,
        icon: AppIcons.favoriteActive,
        slot: 2,
        gilded: true,
        title: l10n.stargazerBadgeTitle,
        desc: l10n.stargazerBadgeDesc(stargazer?.login ?? 'github'),
        hint: l10n.stargazerBadgeHint,
        onTapUnlit: () async {
          Navigator.of(context).pop();
          if (context.mounted) await showStargazerSheet(context);
        },
      ),
      _BadgeSpec(
        id: EasterEggBadgeId.chimneyKnocker,
        icon: AppIcons.generating,
        slot: 2,
        title: l10n.easterEggBadgeKnockerTitle,
        desc: l10n.easterEggBadgeKnockerDesc,
        hint: l10n.easterEggBadgeKnockerDesc,
      ),
      _BadgeSpec(
        id: EasterEggBadgeId.nightWatch,
        icon: AppIcons.scheduled,
        slot: 5,
        title: l10n.easterEggBadgeNightTitle,
        desc: l10n.easterEggBadgeNightDesc,
        hint: l10n.easterEggBadgeNightHint,
      ),
      _BadgeSpec(
        id: EasterEggBadgeId.cabinConfidant,
        icon: AppIcons.postLikeActive,
        slot: 3,
        title: l10n.easterEggBadgeCabinTitle,
        desc: l10n.easterEggBadgeCabinDesc,
        hint: l10n.easterEggBadgeCabinHint,
      ),
      _BadgeSpec(
        id: EasterEggBadgeId.horizonVoyager,
        icon: AppIcons.web,
        slot: 0,
        title: l10n.easterEggBadgeVoyagerTitle,
        desc: l10n.easterEggBadgeVoyagerDesc,
        hint: l10n.easterEggBadgeVoyagerHint,
      ),
      _BadgeSpec(
        id: EasterEggBadgeId.workshopCreator,
        icon: AppIcons.workshop,
        slot: 4,
        title: l10n.easterEggBadgeWorkshopTitle,
        desc: l10n.easterEggBadgeWorkshopDesc,
        hint: l10n.easterEggBadgeWorkshopHint,
      ),
    ];

    return SafeArea(
      top: false,
      child: SingleChildScrollView(
        key: const ValueKey('easter-egg-cabinet-sheet'),
        padding: const EdgeInsets.only(bottom: 16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SheetTitleBar(
              l10n.easterEggCabinetTitle,
              actions: [
                Center(
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 8),
                    child: Text(
                      '${egg.unlockedCount} / $total',
                      style: AppType.tabular(
                        (theme.textTheme.labelLarge ?? const TextStyle(fontSize: 13)).copyWith(
                          color: scheme.primary,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(kSheetGutter, 0, kSheetGutter, 14),
              child: Text(
                l10n.easterEggCabinetSubtitle,
                style: theme.textTheme.bodySmall?.copyWith(color: colors.textTertiary),
              ),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: kSheetGutter),
              child: Column(
                children: [
                  for (var i = 0; i < specs.length; i++) ...[
                    if (i > 0) const SizedBox(height: 10),
                    _BadgeCard(
                      spec: specs[i],
                      unlockedAtMs: egg.badgeUnlockedAtMs(specs[i].id),
                      unlitLabel: l10n.easterEggBadgeUnlit,
                    ),
                  ],
                ],
              ),
            ),
            if (egg.isUnlocked) ...[
              const SizedBox(height: 14),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: kSheetGutter),
                child: TextButton.icon(
                  key: const ValueKey('easter-egg-reopen-ticket'),
                  style: TextButton.styleFrom(minimumSize: const Size.fromHeight(44)),
                  onPressed: () => Navigator.pop(context, true),
                  icon: const Icon(AppIcons.fullLog, size: 18),
                  label: Text(l10n.easterEggViewTicket),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _BadgeSpec {
  const _BadgeSpec({
    required this.id,
    required this.icon,
    required this.slot,
    required this.title,
    required this.desc,
    required this.hint,
    this.gilded = false,
    this.onTapUnlit,
  });

  final EasterEggBadgeId id;
  final IconData icon;
  final int slot;
  final String title;
  final String desc;
  final String hint;
  final bool gilded;
  final VoidCallback? onTapUnlit;
}

class _BadgeCard extends StatelessWidget {
  const _BadgeCard({required this.spec, required this.unlockedAtMs, required this.unlitLabel});

  final _BadgeSpec spec;
  final int? unlockedAtMs;
  final String unlitLabel;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final colors = DshColors.of(context);
    final dark = theme.brightness == Brightness.dark;
    final lit = unlockedAtMs != null;
    final slot = spec.slot % colors.identity.length;
    final goldFg = dark ? const Color(0xFF93C5FD) : const Color(0xFF1D4ED8);
    final badgeBg = lit ? colors.identity[slot] : scheme.surfaceContainerHighest.withValues(alpha: 0.55);
    final badgeFg = lit ? (spec.gilded ? goldFg : colors.onIdentity[slot]) : colors.textTertiary;
    final cardFill = lit
        ? scheme.surfaceContainerLow.withValues(alpha: dark ? 0.72 : 0.88)
        : scheme.surfaceContainerLowest.withValues(alpha: dark ? 0.36 : 0.55);
    final borderColor = lit
        ? scheme.outlineVariant.withValues(alpha: 0.45)
        : scheme.outlineVariant.withValues(alpha: 0.30);

    final shape = Squircle.border(
      AppShape.lg,
      side: BorderSide(color: borderColor, width: 1.0),
    );

    final row = Padding(
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          if (spec.gilded)
            StargazerMedallion(size: 50, lit: lit)
          else
            _BadgeMedallion(
              icon: spec.icon,
              lit: lit,
              bg: badgeBg,
              fg: badgeFg,
            ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        spec.title,
                        style: theme.textTheme.titleSmall?.copyWith(
                          fontWeight: FontWeight.w600,
                          color: lit ? scheme.onSurface : scheme.onSurfaceVariant,
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Text(
                      lit ? _formatEchoDate(unlockedAtMs) : unlitLabel,
                      style: AppType.tabular(
                        (theme.textTheme.labelSmall ?? const TextStyle(fontSize: 11)).copyWith(
                          color: lit ? badgeFg : colors.textTertiary,
                          fontWeight: lit ? FontWeight.w600 : FontWeight.w400,
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 4),
                Text(
                  lit ? spec.desc : spec.hint,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: lit ? scheme.onSurfaceVariant : colors.textTertiary,
                    height: 1.38,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );

    return Material(
      key: ValueKey('easter-egg-badge-${spec.id.wireId}'),
      color: cardFill,
      shape: shape,
      clipBehavior: Clip.antiAlias,
      child: !lit && spec.onTapUnlit != null ? InkWell(onTap: spec.onTapUnlit, customBorder: shape, child: row) : row,
    );
  }
}

class _BadgeMedallion extends StatelessWidget {
  const _BadgeMedallion({
    required this.icon,
    required this.lit,
    required this.bg,
    required this.fg,
  });

  final IconData icon;
  final bool lit;
  final Color bg;
  final Color fg;

  @override
  Widget build(BuildContext context) => SizedBox(
    width: 46,
    height: 46,
    child: CustomPaint(
      painter: _MedallionRingPainter(lit: lit, bg: bg, fg: fg),
      child: Center(
        child: Icon(icon, size: 21, color: lit ? fg : fg.withValues(alpha: 0.55)),
      ),
    ),
  );
}

class _MedallionRingPainter extends CustomPainter {
  const _MedallionRingPainter({required this.lit, required this.bg, required this.fg});

  final bool lit;
  final Color bg;
  final Color fg;

  @override
  void paint(Canvas canvas, Size size) {
    final center = size.center(Offset.zero);
    final radius = size.shortestSide / 2;
    canvas.drawCircle(center, radius - 1, Paint()..color = bg);

    if (lit) {
      canvas.drawCircle(
        center,
        radius - 1,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.2
          ..color = fg.withValues(alpha: 0.32),
      );
      canvas.drawCircle(
        center,
        radius - 4.5,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 0.8
          ..color = fg.withValues(alpha: 0.16),
      );
    } else {
      final ring = Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.1
        ..strokeCap = StrokeCap.round
        ..color = fg.withValues(alpha: 0.32);
      const segments = 12;
      const sweep = (2 * math.pi / segments) * 0.52;
      final rect = Rect.fromCircle(center: center, radius: radius - 1.5);
      for (var i = 0; i < segments; i++) {
        canvas.drawArc(rect, i * (2 * math.pi / segments), sweep, false, ring);
      }
    }
  }

  @override
  bool shouldRepaint(_MedallionRingPainter old) => old.lit != lit || old.bg != bg || old.fg != fg;
}
