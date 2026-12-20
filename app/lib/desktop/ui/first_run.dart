// The desktop setup wizard: discovers local/WSL agents in real time, lets you preview
// theme & background habits, pairs your phone (with optional Windows Firewall allow),
// and confirms everything in one calm glass card.

import 'dart:async';

import 'package:dsh_client/dsh_client.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../l10n/l10n.dart';
import '../../state/agent_backend_state.dart';
import '../../state/agent_install_state.dart';
import '../../state/agent_known_state.dart' show acpDshBackendId;
import '../../state/connection_state.dart' show activeConnectionProvider, remoteConnectionProvider;
import '../../state/hosts_state.dart' show HostKind, activeHostProvider, defaultHostProvider;
import '../../ui/chat/agent/agent_mark.dart';
import '../../ui/common/fluid_bits.dart' show DrawnCheck;
import '../../ui/common/status_dot.dart' show StatusTone;
import '../../ui/providers/provider_widgets.dart' show ProviderDot;
import '../../ui/remote/agent_scan_widgets.dart' show truncateCliPath;
import '../../ui/remote/agent_settings_page.dart'
    show AgentSettingsPage, agentBackendCanInstall, agentBackendStatus, installAgentWithNotice;
import '../../ui/remote/agent_sign_in_page.dart' show AgentRowSpinner;
import '../../ui/shell/brand_mark.dart';
import '../../ui/theme/app_icons.dart';
import '../../ui/theme/theme.dart';
import '../dsh_presence.dart';
import '../this_computer.dart';
import 'desktop_bits.dart';
import 'first_run_steps.dart';

class DesktopFirstRun extends ConsumerStatefulWidget {
  const DesktopFirstRun({super.key, required this.onDone});

  final VoidCallback onDone;

  @override
  ConsumerState<DesktopFirstRun> createState() => _DesktopFirstRunState();
}

class _DesktopFirstRunState extends ConsumerState<DesktopFirstRun> {
  static const _stepCount = 4;
  int _step = 0;
  bool _forward = true;
  GatewayDevice? _phone;

  void _go(int step) {
    final target = step.clamp(0, _stepCount - 1);
    if (target == _step) return;
    setState(() {
      _forward = target >= _step;
      _step = target;
    });
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n, theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final colors = DshColors.of(context);
    final page = switch (_step) {
      0 => _Scan(key: const ValueKey(0), onNext: () => _go(1)),
      1 => DesktopSetupPrefsStep(key: const ValueKey(1), onBack: () => _go(0), onNext: () => _go(2)),
      2 => DesktopSetupPhoneStep(
        key: const ValueKey(2),
        onArrived: (device) => setState(() => _phone = device),
        onBack: () => _go(1),
        onNext: () => _go(3),
        phone: _phone,
      ),
      _ => DesktopSetupReadyStep(
        key: const ValueKey(3),
        phone: _phone,
        onBack: () => _go(2),
        onStart: widget.onDone,
      ),
    };
    final slideBegin = Offset(_forward ? 0.035 : -0.035, 0);

    return Material(
      type: MaterialType.transparency,
      child: Stack(
        fit: StackFit.expand,
        children: [
          IgnorePointer(child: _AmbientGlow(step: _step)),
          LayoutBuilder(
            builder: (context, box) {
              // The bare 40px title bar sits above this body; a slight upward shift balances
              // top and bottom margins against the full window frame.
              final lift = box.maxHeight >= 560 ? 18.0 : 0.0;
              return SingleChildScrollView(
                child: ConstrainedBox(
                  constraints: BoxConstraints(minHeight: box.maxHeight),
                  child: Padding(
                    padding: EdgeInsets.fromLTRB(36, 20, 36, 24 + lift),
                    child: Center(
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 700),
                        child: GlassSurface(
                          tier: GlassTier.card,
                          borderRadius: AppShape.radiusXl,
                          padding: const EdgeInsets.symmetric(horizontal: 38, vertical: 30),
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              Row(
                                children: [
                                  const BrandMark(size: 46, tile: true),
                                  const SizedBox(width: 14),
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment: CrossAxisAlignment.start,
                                      children: [
                                        Text(
                                          l10n.desktopWelcome,
                                          style: theme.textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w600),
                                        ),
                                        const SizedBox(height: 2),
                                        Text(
                                          l10n.desktopWelcomeText,
                                          style: theme.textTheme.bodySmall?.copyWith(color: colors.textTertiary),
                                        ),
                                      ],
                                    ),
                                  ),
                                  const SizedBox(width: 12),
                                  DecoratedBox(
                                    decoration: ShapeDecoration(
                                      color: scheme.primary.withValues(alpha: 0.10),
                                      shape: StadiumBorder(
                                        side: BorderSide(color: scheme.primary.withValues(alpha: 0.24), width: 0.7),
                                      ),
                                    ),
                                    child: Padding(
                                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                                      child: Text(
                                        '${_step + 1} / $_stepCount',
                                        style: AppType.tabular(
                                          theme.textTheme.labelSmall!.copyWith(
                                            color: scheme.primary,
                                            fontWeight: FontWeight.w600,
                                          ),
                                        ),
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 22),
                              _Steps(
                                step: _step,
                                labels: [
                                  l10n.desktopStepComputer,
                                  l10n.desktopStepPrefs,
                                  l10n.desktopStepPhone,
                                  l10n.desktopStepStart,
                                ],
                                onSelect: _go,
                              ),
                              const SizedBox(height: 24),
                              AnimatedSwitcher(
                                duration: AppMotion.of(context, AppMotion.page),
                                switchInCurve: AppMotion.enter,
                                switchOutCurve: AppMotion.exit,
                                layoutBuilder: (current, previous) =>
                                    Stack(alignment: Alignment.topCenter, children: [...previous, ?current]),
                                transitionBuilder: (child, animation) => FadeTransition(
                                  opacity: animation,
                                  child: SlideTransition(
                                    position: Tween(begin: slideBegin, end: Offset.zero).animate(animation),
                                    child: child,
                                  ),
                                ),
                                child: DefaultTextStyle.merge(style: theme.textTheme.bodyMedium, child: page),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              );
            },
          ),
        ],
      ),
    );
  }
}

/// Subtle theme-tinted dual radial backdrop glow that drifts gently per step.
class _AmbientGlow extends StatelessWidget {
  const _AmbientGlow({required this.step});

  final int step;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final dark = theme.brightness == Brightness.dark;
    final reduced = AppMotion.reduced(context);
    final duration = reduced ? Duration.zero : const Duration(milliseconds: 520);
    final x = -0.35 + step * 0.24;

    return Stack(
      fit: StackFit.expand,
      children: [
        AnimatedAlign(
          duration: duration,
          curve: AppMotion.glide,
          alignment: Alignment(x, -0.65),
          child: Container(
            width: 560,
            height: 420,
            decoration: BoxDecoration(
              gradient: RadialGradient(
                colors: [
                  scheme.primary.withValues(alpha: dark ? 0.15 : 0.085),
                  scheme.primary.withValues(alpha: 0),
                ],
              ),
            ),
          ),
        ),
        AnimatedAlign(
          duration: duration,
          curve: AppMotion.glide,
          alignment: Alignment(-x * 0.85, 0.72),
          child: Container(
            width: 480,
            height: 360,
            decoration: BoxDecoration(
              gradient: RadialGradient(
                colors: [
                  scheme.tertiary.withValues(alpha: dark ? 0.11 : 0.055),
                  scheme.tertiary.withValues(alpha: 0),
                ],
              ),
            ),
          ),
        ),
      ],
    );
  }
}

/// Four connected step tracks with completed checkmarks; past steps can be tapped directly.
class _Steps extends StatelessWidget {
  const _Steps({required this.step, required this.labels, required this.onSelect});

  final int step;
  final List<String> labels;
  final ValueChanged<int> onSelect;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context), scheme = theme.colorScheme, colors = DshColors.of(context);
    return Row(
      spacing: 10,
      children: [
        for (final (i, label) in labels.indexed)
          Expanded(
            child: MouseRegion(
              cursor: i != step ? SystemMouseCursors.click : MouseCursor.defer,
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: i != step ? () => onSelect(i) : null,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    ClipRRect(
                      borderRadius: BorderRadius.circular(2),
                      child: SizedBox(
                        height: 3,
                        child: Stack(
                          fit: StackFit.expand,
                          children: [
                            ColoredBox(color: desktopWell(context)),
                            AnimatedFractionallySizedBox(
                              duration: AppMotion.of(context, AppMotion.slow),
                              curve: AppMotion.glide,
                              alignment: Alignment.centerLeft,
                              widthFactor: i <= step ? 1 : 0,
                              child: ColoredBox(
                                color: i == step ? scheme.primary : scheme.primary.withValues(alpha: 0.45),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                    const SizedBox(height: 8),
                    Row(
                      children: [
                        Container(
                          width: 17,
                          height: 17,
                          alignment: Alignment.center,
                          decoration: BoxDecoration(
                            color: i < step
                                ? scheme.primary.withValues(alpha: 0.16)
                                : i == step
                                ? scheme.primary
                                : desktopWell(context),
                            shape: BoxShape.circle,
                          ),
                          child: i < step
                              ? DrawnCheck(size: 10, color: scheme.primary)
                              : Text(
                                  '${i + 1}',
                                  style: AppType.tabular(
                                    theme.textTheme.labelSmall!.copyWith(
                                      fontSize: 10,
                                      height: 1,
                                      fontWeight: FontWeight.w700,
                                      color: i == step ? scheme.onPrimary : colors.textTertiary,
                                    ),
                                  ),
                                ),
                        ),
                        const SizedBox(width: 6),
                        Expanded(
                          child: Text(
                            label,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.labelMedium?.copyWith(
                              color: i == step ? scheme.onSurface : colors.textTertiary,
                              fontWeight: i == step ? FontWeight.w600 : null,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          ),
      ],
    );
  }
}

class _Scan extends ConsumerStatefulWidget {
  const _Scan({super.key, required this.onNext});

  final VoidCallback onNext;

  @override
  ConsumerState<_Scan> createState() => _ScanState();
}

class _ScanState extends ConsumerState<_Scan> {
  @override
  void initState() {
    super.initState();
    Future.microtask(() {
      if (mounted) unawaited(ref.read(agentBackendsScanProvider.notifier).maybeRefresh());
    });
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final snapshot = ref.watch(agentBackendsProvider);
    final scanState = ref.watch(agentBackendsScanProvider);
    final activeConnection = ref.watch(activeConnectionProvider);
    final backendsConnection = ref.watch(agentBackendsConnectionProvider);
    final dsh = ref.watch(dshPresenceProvider).value;
    final computerPhase = ref.watch(thisComputerProvider.select((c) => c.phase));
    final starting = computerPhase == ThisComputerPhase.starting;
    final hideAcpDsh = dsh != null && dsh.installed;
    final backends = [
      for (final backend in snapshot.value?.backends ?? const <AgentBackendInfo>[])
        if ((!hideAcpDsh || backend.id != acpDshBackendId) &&
            (!backend.acp || backend.installed || backend.cliFound || backend.isChecking || backend.id == 'acp:agy'))
          backend,
    ];
    final rows = <Widget>[
      if (dsh != null) _DshRow(dsh: dsh, lit: true),
      for (final backend in backends) _AgentRow(backend: backend, lit: true),
    ];
    // Wait for a backend connection (direct local agent host on desktop, or activeConnection elsewhere)
    // before declaring Step 1 done, so DSH-only presence never masks CLIs still loading.
    final waitingForConnection =
        backendsConnection == null &&
        snapshot.value == null &&
        !snapshot.hasError &&
        (activeConnection.isLoading ||
            (computerPhase == ThisComputerPhase.ready && activeConnection.value == null && !activeConnection.hasError));
    // Riverpod 3 retains hasError while isLoading during invalidation/retry; keep showing loading until settled.
    final connectionFailed =
        computerPhase == ThisComputerPhase.failed ||
        (backendsConnection == null && activeConnection.hasError && !activeConnection.isLoading);
    final scanFailed = (snapshot.hasError && !snapshot.isLoading) || (scanState.error != null && !scanState.isRescanning);
    final hasError = backends.isEmpty && (connectionFailed || scanFailed);
    final looking = starting || (backends.isEmpty && !hasError && (snapshot.isLoading || waitingForConnection));
    final checkingCount = backends.where((b) => b.isChecking).length;
    final totalCount = rows.length;
    final settledCount = totalCount - checkingCount;
    final rescanning = !hasError && (scanState.isRescanning || checkingCount > 0);
    final done = !looking && !rescanning && !hasError && totalCount > 0;
    final double? progress;
    if (hasError) {
      progress = 0;
    } else if (looking || totalCount == 0 || (scanState.isRescanning && checkingCount == 0)) {
      progress = null;
    } else {
      progress = settledCount / totalCount;
    }
    final hairline = DshSurfaces.of(context).card.hairline;
    final colors = DshColors.of(context);
    final scheme = theme.colorScheme;
    final readyCount =
        (dsh != null && dsh.installed ? 1 : 0) +
        backends.where((b) => !b.isChecking && agentBackendStatus(l10n, b).$1 == StatusTone.ok).length;
    final signInCount = backends.where((b) => !b.isChecking && b.installed && b.signInMissing).length;
    final installableCount =
        (dsh != null && !dsh.installed ? 1 : 0) +
        backends
            .where((b) => !b.installed && !b.isChecking && !(b.isBroken && !b.stale) && !b.stale && b.installVersion != null)
            .length;
    final items = <Widget>[
      if (looking || (rows.isEmpty && !hasError))
        for (var i = 0; i < 3; i++) const _FoundRow(lit: false)
      else if (hasError && rows.isEmpty)
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
          child: Row(
            children: [
              Icon(AppIcons.error, size: 18, color: scheme.error),
              const SizedBox(width: 10),
              Expanded(child: Text(l10n.desktopFailed, style: theme.textTheme.bodyMedium)),
            ],
          ),
        )
      else
        ...rows,
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        DesktopWizardHeading(
          title: l10n.desktopScanTitle,
          text: hasError ? l10n.desktopFailedText : (done ? l10n.desktopScanText : l10n.desktopScanLooking),
        ),
        if (!looking && !hasError && (readyCount > 0 || signInCount > 0 || installableCount > 0)) ...[
          const SizedBox(height: 12),
          Wrap(
            spacing: 8,
            runSpacing: 6,
            children: [
              if (readyCount > 0)
                _SummaryChip(
                  label: l10n.desktopScanSummaryReady(readyCount),
                  background: colors.successContainer,
                  foreground: colors.onSuccessContainer,
                ),
              if (signInCount > 0)
                _SummaryChip(
                  label: l10n.desktopScanSummarySignIn(signInCount),
                  background: colors.warningContainer,
                  foreground: colors.onWarningContainer,
                ),
              if (installableCount > 0)
                _SummaryChip(
                  label: l10n.desktopScanSummaryInstallable(installableCount),
                  background: scheme.primary.withValues(alpha: 0.11),
                  foreground: scheme.primary,
                ),
            ],
          ),
        ],
        const SizedBox(height: 12),
        _ScanLine(progress: progress),
        const SizedBox(height: 10),
        DecoratedBox(
          decoration: ShapeDecoration(
            color: desktopWell(context),
            shape: RoundedSuperellipseBorder(
              borderRadius: AppShape.radiusMd,
              side: BorderSide(color: hairline, width: 0.5),
            ),
          ),
          child: ClipRSuperellipse(
            borderRadius: AppShape.radiusMd,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                for (var i = 0; i < items.length; i++) ...[
                  if (i > 0) Divider(height: 1, thickness: 0.5, indent: 16, endIndent: 16, color: hairline),
                  items[i],
                ],
              ],
            ),
          ),
        ),
        const SizedBox(height: 22),
        Row(
          children: [
            TextButton.icon(
              key: const ValueKey('first-run-rescan'),
              style: desktopWizardSecondaryButton(theme),
              onPressed: looking || rescanning ? null : () => _retryOrRescan(hasError, computerPhase, connectionFailed),
              icon: rescanning
                  ? const SizedBox.square(dimension: 14, child: CircularProgressIndicator(strokeWidth: 1.8))
                  : const Icon(AppIcons.refresh, size: 16),
              label: Text(
                hasError
                    ? l10n.commonRetry
                    : (rescanning ? l10n.agentScanRescanning : l10n.agentScanRescan),
              ),
            ),
            const Spacer(),
            FilledButton(
              style: desktopWizardPrimaryButton(theme),
              onPressed: widget.onNext,
              child: Text(l10n.desktopNext),
            ),
          ],
        ),
      ],
    );
  }

  void _retryOrRescan(bool hasError, ThisComputerPhase computerPhase, bool connectionFailed) {
    if (computerPhase == ThisComputerPhase.failed) {
      unawaited(ref.read(thisComputerProvider.notifier).retry());
      return;
    }
    if (hasError && connectionFailed) {
      final host = ref.read(activeHostProvider);
      final target = host.kind == HostKind.local ? ref.read(defaultHostProvider) : host;
      final container = ProviderScope.containerOf(context, listen: false);
      if (target.kind != HostKind.local && container.exists(remoteConnectionProvider(target))) {
        ref.read(remoteConnectionProvider(target).notifier).retry();
      } else {
        ref.invalidate(activeConnectionProvider);
      }
      return;
    }
    unawaited(ref.read(agentBackendsScanProvider.notifier).rescan());
  }
}

/// How far the look round has got: a hairline that fills, a quiet sweep while nothing is
/// known yet, gone once it is over.
class _ScanLine extends StatefulWidget {
  const _ScanLine({required this.progress});

  /// Null: still waiting for the host.
  final double? progress;

  @override
  State<_ScanLine> createState() => _ScanLineState();
}

class _ScanLineState extends State<_ScanLine> with SingleTickerProviderStateMixin {
  late final AnimationController _sweep = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1600),
  );

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _sync();
  }

  @override
  void didUpdateWidget(_ScanLine old) {
    super.didUpdateWidget(old);
    _sync();
  }

  void _sync() {
    if (widget.progress == null && !AppMotion.reduced(context)) {
      if (!_sweep.isAnimating) _sweep.repeat();
    } else {
      _sweep.stop();
    }
  }

  @override
  void dispose() {
    _sweep.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final primary = Theme.of(context).colorScheme.primary, progress = widget.progress;
    return AnimatedOpacity(
      opacity: progress == 1 ? 0 : 1,
      duration: AppMotion.of(context, AppMotion.slow),
      child: SizedBox(
        height: 2,
        child: ClipRRect(
          borderRadius: BorderRadius.circular(1),
          child: Stack(
            fit: StackFit.expand,
            children: [
              ColoredBox(color: desktopWell(context)),
              if (progress == null)
                AnimatedBuilder(
                  animation: _sweep,
                  builder: (context, _) => FractionallySizedBox(
                    alignment: Alignment(-1.6 + 3.2 * Curves.easeInOut.transform(_sweep.value), 0),
                    widthFactor: 0.28,
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        gradient: LinearGradient(
                          colors: [
                            primary.withValues(alpha: 0),
                            primary.withValues(alpha: 0.5),
                            primary.withValues(alpha: 0),
                          ],
                        ),
                      ),
                    ),
                  ),
                )
              else
                TweenAnimationBuilder<double>(
                  tween: Tween(end: progress),
                  duration: AppMotion.of(context, AppMotion.emphasized),
                  curve: AppMotion.glide,
                  builder: (context, value, _) => FractionallySizedBox(
                    alignment: Alignment.centerLeft,
                    widthFactor: value,
                    child: ColoredBox(color: primary.withValues(alpha: 0.55)),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

/// One thing found: a quiet place while unseen; lit, its mark, what it is and what it
/// needs, rising a little into place.
class _FoundRow extends StatelessWidget {
  const _FoundRow({required this.lit, this.mark, this.label, this.about = '', this.trailing});

  final bool lit;
  final Widget? mark;
  final String? label;
  final String about;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context), colors = DshColors.of(context);
    final shown = lit && mark != null;
    final duration = AppMotion.of(context, AppMotion.slow);
    return TweenAnimationBuilder<double>(
      tween: Tween(end: shown ? 1 : 0),
      duration: duration,
      curve: AppMotion.enter,
      builder: (context, t, child) => Opacity(
        opacity: 0.4 + 0.6 * t,
        child: Transform.translate(offset: Offset(0, 4 * (1 - t)), child: child),
      ),
      child: SizedBox(
        height: 58,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: Row(
            children: [
              AnimatedSwitcher(
                duration: duration,
                child: shown
                    ? KeyedSubtree(key: const ValueKey('mark'), child: mark!)
                    : Container(
                        key: const ValueKey('unseen'),
                        width: 34,
                        height: 34,
                        decoration: BoxDecoration(color: desktopWell(context), borderRadius: AppShape.radiusSm),
                      ),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: AnimatedSwitcher(
                  duration: duration,
                  layoutBuilder: (current, previous) =>
                      Stack(alignment: AlignmentDirectional.centerStart, children: [...previous, ?current]),
                  child: shown
                      ? Column(
                          key: const ValueKey('words'),
                          mainAxisSize: MainAxisSize.min,
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              label!,
                              style: theme.textTheme.bodyLarge?.copyWith(
                                fontSize: 15,
                                height: 1.35,
                                fontWeight: FontWeight.w500,
                              ),
                            ),
                            const SizedBox(height: 1),
                            Text(
                              about,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: AppType.tabular(theme.textTheme.bodySmall!.copyWith(color: colors.textTertiary)),
                            ),
                          ],
                        )
                      : Container(
                          key: const ValueKey('unseen'),
                          width: 112,
                          height: 10,
                          decoration: BoxDecoration(
                            color: desktopWell(context),
                            borderRadius: BorderRadius.circular(5),
                          ),
                        ),
                ),
              ),
              const SizedBox(width: 12),
              AnimatedSwitcher(
                duration: AppMotion.of(context, AppMotion.standard),
                child: shown ? (trailing ?? const SizedBox.shrink()) : const SizedBox.shrink(),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// DSH, if this computer has it: found and running, found, or one the host can install.
class _DshRow extends ConsumerWidget {
  const _DshRow({required this.dsh, required this.lit});

  final DshPresence dsh;
  final bool lit;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n, theme = Theme.of(context), colors = DshColors.of(context);
    final presence = ref.read(dshPresenceProvider.notifier);
    return _FoundRow(
      lit: lit,
      mark: const AgentMark.dsh(size: 34),
      label: l10n.agentBackendDsh,
      about: [
        ?dsh.version,
        dsh.running
            ? l10n.desktopDshRunning
            : dsh.installed
            ? l10n.desktopDshFound
            : l10n.desktopCanInstall,
      ].join(' · '),
      // Found is enough: the host starts it when a conversation needs it.
      trailing: dsh.installed
          ? DrawnCheck(size: 16, color: colors.success)
          : OutlinedButton(
              style: _AgentRow._small(theme),
              onPressed: () => unawaited(presence.install()),
              child: Text(l10n.agentSettingsInstall),
            ),
    );
  }
}

/// One agent the host found: ready, wanting a sign-in, or one it can install.
class _AgentRow extends ConsumerWidget {
  const _AgentRow({required this.backend, required this.lit});

  final AgentBackendInfo backend;
  final bool lit;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n, theme = Theme.of(context), colors = DshColors.of(context);
    final installing = ref.watch(agentInstallsProvider).containsKey(backend.id);
    final (tone, state) = agentBackendStatus(l10n, backend, installing: installing);
    final showBroken = backend.isBroken && !backend.stale;
    final updatable = !backend.isChecking && backend.stale && agentBackendCanInstall(backend);
    final installable = !backend.installed && !backend.isChecking && !showBroken && !backend.stale && backend.installVersion != null;
    final signIn = backend.installed && backend.signInMissing;
    final String about;
    if (backend.isChecking) {
      about = [state, if (backend.executablePath != null) truncateCliPath(backend.executablePath!, maxChars: 34)].join(' · ');
    } else if (backend.stale) {
      about = [?backend.version, state].join(' · ');
    } else if (showBroken) {
      about = [?backend.version, state, ?(backend.diagnostic ?? backend.hint)].join(' · ');
    } else if (backend.isNeedsComponent) {
      about = [?backend.version, state].join(' · ');
    } else {
      about = [
        ?backend.version,
        if (!installable) state else if (backend.id == 'claude') l10n.desktopNeedsPart else l10n.desktopCanInstall,
      ].join(' · ');
    }
    return _FoundRow(
      lit: lit,
      mark: AgentMark(id: backend.id, label: backend.label, size: 34),
      label: backend.label,
      about: about,
      trailing: installing || backend.isChecking
          ? const AgentRowSpinner()
          : updatable
          ? OutlinedButton(
              style: _small(theme),
              onPressed: () => unawaited(installAgentWithNotice(context, ref, backend)),
              child: Text(l10n.agentSettingsUpdate),
            )
          : showBroken
          ? ProviderDot(StatusTone.error)
          : installable
          ? OutlinedButton(
              style: _small(theme),
              onPressed: () => unawaited(installAgentWithNotice(context, ref, backend)),
              child: Text(l10n.agentSettingsInstall),
            )
          : signIn
          ? OutlinedButton(
              style: _small(theme),
              onPressed: () => unawaited(Navigator.of(context).push(AgentSettingsPage.route(backend.id))),
              child: Text(l10n.desktopSignIn),
            )
          : tone == StatusTone.ok
          ? DrawnCheck(size: 16, color: colors.success)
          : null,
    );
  }

  static ButtonStyle _small(ThemeData theme) => OutlinedButton.styleFrom(
    minimumSize: const Size(0, 32),
    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
    visualDensity: VisualDensity.compact,
    padding: const EdgeInsets.symmetric(horizontal: 14),
    textStyle: theme.textTheme.labelMedium,
  );
}

class _SummaryChip extends StatelessWidget {
  const _SummaryChip({required this.label, required this.background, required this.foreground});

  final String label;
  final Color background;
  final Color foreground;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return DecoratedBox(
      decoration: ShapeDecoration(color: background, shape: AppShape.pill),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
        child: Text(
          label,
          style: AppType.tabular(
            theme.textTheme.labelSmall!.copyWith(color: foreground, fontWeight: FontWeight.w600),
          ),
        ),
      ),
    );
  }
}
