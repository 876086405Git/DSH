// Borderless 3D Voxel Nameplate presentation & 360° Inspect ("视检") stage.
//
// Design philosophy: zero flashy frames, zero neon gradients around the card —
// all craft lives inside the physical 3D voxel metal nameplate itself, with
// smooth 360° turntable inspection and front/back flip.

import 'dart:async';
import 'dart:io' show Platform;
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../feel/feel.dart';
import '../../l10n/l10n.dart';
import '../../state/easter_egg_state.dart';
import '../../state/stargazer_verify_state.dart';
import '../../state/workshop_account_state.dart';
import '../common/app_sheet.dart';
import '../common/sheet_title_bar.dart';
import '../star/star_prompt_dialog.dart' show openStarProject;
import '../theme/app_icons.dart';
import '../theme/theme.dart';
import '../workshop/workshop_sign_in.dart' show showGitHubSignInSheet;
import 'voxel_badge.dart';

bool get _inAutomatedTest {
  try {
    return Platform.environment.containsKey('FLUTTER_TEST');
  } on Object {
    return false;
  }
}

/// Overrides ambient continuous motion in tests/captures (`null` = auto).
final stargazerLiveMotionProvider = Provider<bool?>((_) => null);

bool _shouldAnimateContinuously(BuildContext context, WidgetRef ref) {
  if (AppMotion.reduced(context)) return false;
  final override = ref.watch(stargazerLiveMotionProvider);
  if (override != null) return override;
  return !_inAutomatedTest;
}

String formatStargazerDate(int utcMs) {
  final dt = DateTime.fromMillisecondsSinceEpoch(utcMs, isUtc: true).toLocal();
  final y = dt.year.toString().padLeft(4, '0');
  final m = dt.month.toString().padLeft(2, '0');
  final d = dt.day.toString().padLeft(2, '0');
  return '$y.$m.$d';
}

String _stargazerYear(int? utcMs) {
  if (utcMs == null) return '----';
  return DateTime.fromMillisecondsSinceEpoch(utcMs, isUtc: true).toLocal().year.toString();
}

Future<void> showStargazerSheet(BuildContext context) => showAppSheet<void>(
  context,
  glass: true,
  isScrollControlled: true,
  builder: (_) => const StargazerSheet(),
);

/// Quiet, understated version + star indicator on the Settings Hub's About row.
class StargazerHubPill extends StatelessWidget {
  const StargazerHubPill({super.key, required this.version});

  final String version;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final dark = theme.brightness == Brightness.dark;
    final starColor = dark ? const Color(0xFFEAB308) : const Color(0xFFB45309);
    return Row(
      key: const ValueKey('settings-hub-stargazer-pill'),
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(AppIcons.favoriteActive, size: 13, color: starColor),
        const SizedBox(width: 5),
        Text(version, style: AppType.tabular(theme.textTheme.bodyMedium!)),
      ],
    );
  }
}

/// Borderless floating 3D Voxel Nameplate atop `AboutPage`.
///
/// No card border, no background box — the 3D machined voxel object hovers
/// cleanly above the page with a subtle ground shadow. Drag horizontally to
/// turn it in place, or tap to enter full 360° Inspect ("3D 视检").
class StargazerPlaqueCard extends ConsumerStatefulWidget {
  const StargazerPlaqueCard({super.key});

  @override
  ConsumerState<StargazerPlaqueCard> createState() => _StargazerPlaqueCardState();
}

class _StargazerPlaqueCardState extends ConsumerState<StargazerPlaqueCard> with SingleTickerProviderStateMixin {
  late final AnimationController _idle = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 9000),
    value: 0.18,
  );

  double _dragYaw = 0.0;

  @override
  void dispose() {
    _idle.dispose();
    super.dispose();
  }

  void _syncIdle(bool animate) {
    if (animate) {
      if (!_idle.isAnimating) unawaited(_idle.repeat());
    } else if (_idle.isAnimating) {
      _idle
        ..stop()
        ..value = 0.18;
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final colors = DshColors.of(context);
    final stargazer = ref.watch(easterEggProvider.select((s) => s.stargazer));
    final lit = stargazer != null;
    final animate = _shouldAnimateContinuously(context, ref);
    _syncIdle(animate);

    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 20),
      child: Semantics(
        button: true,
        child: GestureDetector(
          key: const ValueKey('stargazer-plaque-card'),
          behavior: HitTestBehavior.opaque,
          onTap: () {
            Feel.tap();
            unawaited(showStargazerSheet(context));
          },
          onHorizontalDragUpdate: (d) {
            setState(() {
              _dragYaw += d.delta.dx * 0.014;
            });
          },
          child: AnimatedBuilder(
            animation: _idle,
            builder: (context, _) {
              final sway = animate ? math.sin(_idle.value * 2 * math.pi) * 0.24 : 0.0;
              final nod = animate ? math.cos(_idle.value * 2 * math.pi) * 0.05 : 0.0;
              final yaw = -0.36 + sway + _dragYaw;
              final pitch = (0.14 + nod).clamp(-0.6, 0.6);

              return Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  VoxelTagView(
                    size: 138,
                    lit: lit,
                    yaw: yaw,
                    pitch: pitch,
                    handle: stargazer?.login ?? '',
                    year: _stargazerYear(stargazer?.starredAtMs),
                  ),
                  const SizedBox(height: 6),
                  if (lit) ...[
                    Text(
                      '@${stargazer.login}  ·  ${formatStargazerDate(stargazer.starredAtMs)}',
                      key: const ValueKey('stargazer-plaque-engraving'),
                      textAlign: TextAlign.center,
                      style: AppType.tabular(
                        (theme.textTheme.labelMedium ?? const TextStyle(fontSize: 12.5)).copyWith(
                          color: scheme.onSurface,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                    const SizedBox(height: 3),
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          l10n.stargazerPlaqueTitle,
                          style: theme.textTheme.labelSmall?.copyWith(color: colors.textTertiary),
                        ),
                        const SizedBox(width: 2),
                        Icon(AppIcons.disclosure, size: 12, color: colors.textTertiary),
                      ],
                    ),
                  ] else ...[
                    Text(
                      l10n.stargazerInviteTitle,
                      textAlign: TextAlign.center,
                      style: theme.textTheme.titleSmall?.copyWith(
                        color: scheme.onSurface,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 3),
                    Text(
                      l10n.stargazerInviteBody,
                      textAlign: TextAlign.center,
                      style: theme.textTheme.bodySmall?.copyWith(color: colors.textTertiary),
                    ),
                  ],
                ],
              );
            },
          ),
        ),
      ),
    );
  }
}

/// Compact 3D Voxel Tag thumbnail for the Keepsake Cabinet row.
class StargazerMedallion extends StatelessWidget {
  const StargazerMedallion({
    super.key,
    this.size = 50,
    required this.lit,
    this.handle = 'STAR',
    this.year = '2026',
  });

  final double size;
  final bool lit;
  final String handle;
  final String year;

  @override
  Widget build(BuildContext context) => VoxelTagView(
    size: size,
    lit: lit,
    yaw: -0.36,
    pitch: 0.14,
    handle: handle,
    year: year,
    showShadow: false,
  );
}

/// Full 360° 3D Inspect ("视检") & GitHub `204` Verification Sheet.
class StargazerSheet extends ConsumerStatefulWidget {
  const StargazerSheet({super.key});

  @override
  ConsumerState<StargazerSheet> createState() => _StargazerSheetState();
}

class _StargazerSheetState extends ConsumerState<StargazerSheet> with TickerProviderStateMixin {
  late final AnimationController _snapAnim = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 580),
  );
  late final Animation<double> _snapCurve = CurvedAnimation(parent: _snapAnim, curve: Curves.easeOutBack);

  double _yaw = -0.34;
  double _pitch = 0.14;
  double _fromYaw = -0.34;
  double _fromPitch = 0.14;
  double _toYaw = -0.34;
  double _toPitch = 0.14;
  bool _showingBack = false;
  bool _macroZoom = false;

  @override
  void initState() {
    super.initState();
    _snapAnim.addListener(() {
      final t = _snapCurve.value;
      setState(() {
        _yaw = _fromYaw + (_toYaw - _fromYaw) * t;
        _pitch = _fromPitch + (_toPitch - _fromPitch) * t;
      });
    });
  }

  @override
  void dispose() {
    _snapAnim.dispose();
    super.dispose();
  }

  void _animatePose(double targetYaw, double targetPitch, {required bool back}) {
    Feel.tap();
    _snapAnim.stop();
    _fromYaw = _yaw;
    _fromPitch = _pitch;
    // Pick shortest angular turn around 2*pi so flipping feels crisp and physical.
    final diff = (targetYaw - _fromYaw) % (2 * math.pi);
    final shortest = diff > math.pi ? diff - 2 * math.pi : diff;
    _toYaw = _fromYaw + shortest;
    _toPitch = targetPitch;
    _showingBack = back;
    if (AppMotion.reduced(context)) {
      setState(() {
        _yaw = targetYaw;
        _pitch = targetPitch;
      });
    } else {
      unawaited(_snapAnim.forward(from: 0));
    }
  }

  Future<void> _verifyNow() async {
    Feel.tap();
    final ok = await ref.read(stargazerVerifyProvider.notifier).verifySignedInAccount();
    if (!mounted) return;
    if (ok) {
      Feel.moment(Haptic.launch, Cue.done);
      // Spin a celebratory full 360° turn settling onto the newly inlaid gold star!
      _snapAnim.stop();
      _fromYaw = _yaw;
      _fromPitch = _pitch;
      _toYaw = _yaw + 2 * math.pi;
      _toPitch = 0.14;
      _showingBack = false;
      if (!AppMotion.reduced(context)) {
        unawaited(_snapAnim.forward(from: 0));
      }
    } else {
      Feel.moment(Haptic.question);
    }
  }

  Future<void> _connectAndVerify() async {
    final l10n = context.l10n;
    Feel.tap();
    await showGitHubSignInSheet(
      context,
      account: workshopAccountProvider,
      title: l10n.stargazerSignInTitle,
      lead: l10n.stargazerSignInLead,
    );
    if (!mounted) return;
    if (ref.read(workshopAccountProvider).phase == WorkshopAccountPhase.signedIn) {
      await _verifyNow();
    }
  }

  Future<void> _switchAccount() async {
    Feel.tap();
    await ref.read(workshopAccountProvider.notifier).signOut();
    if (!mounted) return;
    await _connectAndVerify();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final colors = DshColors.of(context);
    final egg = ref.watch(easterEggProvider);
    final stargazer = egg.stargazer;
    final verify = ref.watch(stargazerVerifyProvider);
    final account = ref.watch(workshopAccountProvider);
    final signedInLogin = account.phase == WorkshopAccountPhase.signedIn ? account.login : null;
    final lit = stargazer != null;

    return SafeArea(
      top: false,
      child: SingleChildScrollView(
        key: const ValueKey('stargazer-sheet'),
        padding: const EdgeInsets.only(bottom: 22),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SheetTitleBar(l10n.stargazerSheetTitle),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: kSheetGutter),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  // Interactive 360° 3D Voxel Turntable Stage (borderless studio space).
                  GestureDetector(
                    key: const ValueKey('stargazer-inspect-stage'),
                    behavior: HitTestBehavior.opaque,
                    onPanUpdate: (d) {
                      _snapAnim.stop();
                      setState(() {
                        _yaw += d.delta.dx * 0.016;
                        _pitch = (_pitch - d.delta.dy * 0.012).clamp(-1.05, 1.05);
                        _showingBack = math.cos(_yaw) < 0;
                      });
                    },
                    child: SizedBox(
                      height: 236,
                      width: double.infinity,
                      child: Center(
                        child: AnimatedScale(
                          scale: _macroZoom ? 1.24 : 1.0,
                          duration: AppMotion.of(context, AppMotion.quick),
                          curve: Curves.easeOutCubic,
                          child: VoxelTagView(
                            size: 196,
                            lit: lit,
                            yaw: _yaw,
                            pitch: _pitch,
                            handle: stargazer?.login ?? signedInLogin ?? '',
                            year: _stargazerYear(stargazer?.starredAtMs),
                          ),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    l10n.stargazerTiltHint,
                    textAlign: TextAlign.center,
                    style: theme.textTheme.labelSmall?.copyWith(color: colors.textTertiary),
                  ),
                  const SizedBox(height: 12),
                  // Minimalist Inspect Control Strip: Front | Back | Macro
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    alignment: WrapAlignment.center,
                    children: [
                      _InspectChip(
                        key: const ValueKey('stargazer-flip-front'),
                        label: l10n.stargazerInspectFront,
                        active: !_showingBack,
                        onTap: () => _animatePose(-0.32, 0.14, back: false),
                      ),
                      _InspectChip(
                        key: const ValueKey('stargazer-flip-back'),
                        label: l10n.stargazerInspectBack,
                        active: _showingBack,
                        onTap: () => _animatePose(math.pi - 0.28, 0.12, back: true),
                      ),
                      _InspectChip(
                        key: const ValueKey('stargazer-toggle-zoom'),
                        label: l10n.stargazerInspectZoom,
                        active: _macroZoom,
                        onTap: () {
                          Feel.tick();
                          setState(() => _macroZoom = !_macroZoom);
                        },
                      ),
                    ],
                  ),
                  const SizedBox(height: 18),
                  if (lit) ...[
                    Row(
                      key: const ValueKey('stargazer-certificate-plate'),
                      children: [
                        Expanded(
                          child: _QuietMetaItem(
                            label: l10n.stargazerEngravedAccount,
                            value: '@${stargazer.login}',
                          ),
                        ),
                        Expanded(
                          child: _QuietMetaItem(
                            label: l10n.stargazerEngravedDate,
                            value: formatStargazerDate(stargazer.starredAtMs),
                          ),
                        ),
                      ],
                    ),
                  ] else ...[
                    Text(
                      l10n.stargazerSheetLead,
                      textAlign: TextAlign.center,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: scheme.onSurfaceVariant,
                        height: 1.45,
                      ),
                    ),
                    const SizedBox(height: 16),
                    if (verify.phase == StargazerVerifyPhase.checking) ...[
                      Padding(
                        padding: const EdgeInsets.symmetric(vertical: 14),
                        child: Row(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            const SizedBox.square(
                              dimension: 16,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            ),
                            const SizedBox(width: 10),
                            Flexible(
                              child: Text(
                                l10n.stargazerChecking(verify.checkedLogin ?? signedInLogin ?? 'GitHub'),
                                style: theme.textTheme.bodySmall?.copyWith(color: colors.textTertiary),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ] else ...[
                      if (verify.phase == StargazerVerifyPhase.notStarred && verify.checkedLogin != null) ...[
                        _QuietNotice(
                          tone: colors.warningContainer,
                          fg: colors.onWarningContainer,
                          text: l10n.stargazerNotYetStarred(verify.checkedLogin!),
                        ),
                        const SizedBox(height: 14),
                      ] else if (verify.phase == StargazerVerifyPhase.networkError) ...[
                        _QuietNotice(
                          tone: colors.dangerContainer,
                          fg: colors.onDangerContainer,
                          text: l10n.stargazerNetworkError,
                        ),
                        const SizedBox(height: 14),
                      ] else if (verify.phase == StargazerVerifyPhase.unconfigured) ...[
                        _QuietNotice(
                          tone: colors.warningContainer,
                          fg: colors.onWarningContainer,
                          text: l10n.stargazerUnconfigured,
                        ),
                        const SizedBox(height: 14),
                      ],
                      SizedBox(
                        width: double.infinity,
                        child: FilledButton.icon(
                          key: const ValueKey('stargazer-verify-primary'),
                          style: FilledButton.styleFrom(
                            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                          ),
                          onPressed: signedInLogin != null
                              ? () => unawaited(_verifyNow())
                              : () => unawaited(_connectAndVerify()),
                          icon: const Icon(AppIcons.favoriteActive, size: 18),
                          label: Text(
                            verify.phase == StargazerVerifyPhase.notStarred && signedInLogin != null
                                ? l10n.stargazerVerifyAgain
                                : signedInLogin != null
                                ? l10n.stargazerVerifySignedIn(signedInLogin)
                                : l10n.stargazerConnectAndVerify,
                            textAlign: TextAlign.center,
                          ),
                        ),
                      ),
                      const SizedBox(height: 8),
                      SizedBox(
                        width: double.infinity,
                        child: OutlinedButton.icon(
                          key: const ValueKey('stargazer-open-github'),
                          style: OutlinedButton.styleFrom(
                            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 11),
                          ),
                          onPressed: () => unawaited(
                            openStarProject(
                              ProviderScope.containerOf(context, listen: false),
                              ScaffoldMessenger.maybeOf(context),
                            ),
                          ),
                          icon: const Icon(AppIcons.openExternal, size: 17),
                          label: Text(l10n.stargazerOpenRepo, textAlign: TextAlign.center),
                        ),
                      ),
                      if (signedInLogin != null) ...[
                        const SizedBox(height: 4),
                        TextButton(
                          key: const ValueKey('stargazer-switch-account'),
                          style: TextButton.styleFrom(foregroundColor: colors.textTertiary),
                          onPressed: () => unawaited(_switchAccount()),
                          child: Text(l10n.stargazerSwitchAccount),
                        ),
                      ],
                    ],
                  ],
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _InspectChip extends StatelessWidget {
  const _InspectChip({
    super.key,
    required this.label,
    required this.active,
    required this.onTap,
  });

  final String label;
  final bool active;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final bg = active ? scheme.secondaryContainer : scheme.surfaceContainerHighest.withValues(alpha: 0.55);
    final fg = active ? scheme.onSecondaryContainer : scheme.onSurfaceVariant;
    return Material(
      color: bg,
      shape: const StadiumBorder(),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        customBorder: const StadiumBorder(),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 6.5),
          child: Text(
            label,
            style: theme.textTheme.labelMedium?.copyWith(
              color: fg,
              fontWeight: active ? FontWeight.w600 : FontWeight.w500,
            ),
          ),
        ),
      ),
    );
  }
}

class _QuietMetaItem extends StatelessWidget {
  const _QuietMetaItem({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = DshColors.of(context);
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          label,
          style: theme.textTheme.labelSmall?.copyWith(color: colors.textTertiary),
        ),
        const SizedBox(height: 3),
        Text(
          value,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: AppType.tabular(
            (theme.textTheme.titleSmall ?? const TextStyle(fontSize: 14)).copyWith(
              fontWeight: FontWeight.w600,
            ),
          ),
        ),
      ],
    );
  }
}

class _QuietNotice extends StatelessWidget {
  const _QuietNotice({required this.tone, required this.fg, required this.text});

  final Color tone;
  final Color fg;
  final String text;

  @override
  Widget build(BuildContext context) => DecoratedBox(
    decoration: ShapeDecoration(color: tone, shape: Squircle.border(AppShape.md)),
    child: Padding(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
      child: Text(
        text,
        textAlign: TextAlign.center,
        style: Theme.of(context).textTheme.bodySmall?.copyWith(color: fg, height: 1.4),
      ),
    ),
  );
}
