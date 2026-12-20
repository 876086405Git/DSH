// Steps 2–4 of the desktop setup wizard: visual theme & desktop habits, two-column
// phone pairing + Windows Firewall card, and the ready receipt summary.

import 'dart:async';
import 'dart:io' show Platform;

import 'package:dsh_client/dsh_client.dart' show AgentBackendInfo, GatewayDevice;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../l10n/l10n.dart';
import '../../state/agent_backend_state.dart';
import '../../state/agent_known_state.dart' show acpDshBackendId;
import '../../state/settings_state.dart';
import '../../state/update_state.dart';
import '../../ui/common/fluid_bits.dart' show DrawnCheck;
import '../../ui/common/status_dot.dart' show StatusTone;
import '../../ui/remote/agent_settings_page.dart' show agentBackendStatus;
import '../../ui/theme/app_icons.dart';
import '../../ui/theme/theme.dart';
import '../dsh_presence.dart';
import '../window.dart';
import '../windows_firewall.dart';
import 'desktop_bits.dart';
import 'pair_card.dart';

ButtonStyle desktopWizardPrimaryButton(ThemeData theme) => FilledButton.styleFrom(
  minimumSize: const Size(112, 42),
  padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 10),
  textStyle: theme.textTheme.labelLarge?.copyWith(fontWeight: FontWeight.w600),
);

ButtonStyle desktopWizardSecondaryButton(ThemeData theme) => TextButton.styleFrom(
  minimumSize: const Size(76, 42),
  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
);

class DesktopWizardHeading extends StatelessWidget {
  const DesktopWizardHeading({super.key, required this.title, required this.text});

  final String title;
  final String text;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(title, style: theme.textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.w600)),
        const SizedBox(height: 6),
        Text(text, style: theme.textTheme.bodyMedium?.copyWith(color: theme.colorScheme.onSurfaceVariant)),
      ],
    );
  }
}

/// Step 2: live theme preview cards (Light / Dark / System) + desktop background habits.
class DesktopSetupPrefsStep extends ConsumerWidget {
  const DesktopSetupPrefsStep({super.key, required this.onBack, required this.onNext});

  final VoidCallback onBack;
  final VoidCallback onNext;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final hairline = DshSurfaces.of(context).card.hairline;
    final themeMode = ref.watch(settingsProvider.select((s) => s.themeMode));
    final autoUpdate = ref.watch(appUpdateProvider.select((u) => u.autoCheck));

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        DesktopWizardHeading(title: l10n.desktopPrefsTitle, text: l10n.desktopPrefsText),
        const SizedBox(height: 18),
        Row(
          spacing: 12,
          children: [
            Expanded(
              child: _ThemePreviewCard(
                key: const ValueKey('wizard-theme-light'),
                mode: ThemeMode.light,
                label: l10n.commonLight,
                selected: themeMode == ThemeMode.light,
                onTap: () => unawaited(ref.read(settingsProvider.notifier).setThemeMode(ThemeMode.light)),
              ),
            ),
            Expanded(
              child: _ThemePreviewCard(
                key: const ValueKey('wizard-theme-dark'),
                mode: ThemeMode.dark,
                label: l10n.commonDark,
                selected: themeMode == ThemeMode.dark,
                onTap: () => unawaited(ref.read(settingsProvider.notifier).setThemeMode(ThemeMode.dark)),
              ),
            ),
            Expanded(
              child: _ThemePreviewCard(
                key: const ValueKey('wizard-theme-system'),
                mode: ThemeMode.system,
                label: l10n.commonFollowSystem,
                selected: themeMode == ThemeMode.system,
                onTap: () => unawaited(ref.read(settingsProvider.notifier).setThemeMode(ThemeMode.system)),
              ),
            ),
          ],
        ),
        const SizedBox(height: 16),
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
                ValueListenableBuilder<bool>(
                  valueListenable: DesktopWindow.instance.autoStart,
                  builder: (context, autoStart, _) => _HabitToggleRow(
                    key: const ValueKey('wizard-auto-start'),
                    icon: AppIcons.autostart,
                    title: l10n.desktopAutoStart,
                    subtitle: l10n.desktopAutoStartHint,
                    value: autoStart,
                    onChanged: (v) => unawaited(DesktopWindow.instance.setAutoStart(v)),
                  ),
                ),
                Divider(height: 1, thickness: 0.5, indent: 16, endIndent: 16, color: hairline),
                ValueListenableBuilder<bool>(
                  valueListenable: DesktopWindow.instance.closeToTray,
                  builder: (context, closeToTray, _) => _HabitToggleRow(
                    key: const ValueKey('wizard-close-to-tray'),
                    icon: AppIcons.computer,
                    title: l10n.desktopCloseToTray,
                    subtitle: l10n.desktopCloseToTrayHint,
                    value: closeToTray,
                    onChanged: (v) => unawaited(DesktopWindow.instance.setCloseToTray(v)),
                  ),
                ),
                Divider(height: 1, thickness: 0.5, indent: 16, endIndent: 16, color: hairline),
                _HabitToggleRow(
                  key: const ValueKey('wizard-auto-update'),
                  icon: AppIcons.autoUpdate,
                  title: l10n.desktopPrefsAutoUpdate,
                  subtitle: l10n.desktopPrefsAutoUpdateHint,
                  value: autoUpdate,
                  onChanged: (v) => unawaited(ref.read(appUpdateProvider.notifier).setAutoCheck(v)),
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 22),
        Row(
          children: [
            TextButton.icon(
              style: desktopWizardSecondaryButton(theme),
              onPressed: onBack,
              icon: const Icon(AppIcons.back, size: 16),
              label: Text(l10n.desktopBack),
            ),
            const Spacer(),
            FilledButton(
              style: desktopWizardPrimaryButton(theme),
              onPressed: onNext,
              child: Text(l10n.desktopNext),
            ),
          ],
        ),
      ],
    );
  }
}

class _ThemePreviewCard extends StatelessWidget {
  const _ThemePreviewCard({
    super.key,
    required this.mode,
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final ThemeMode mode;
  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final hairline = DshSurfaces.of(context).card.hairline;
    final dark = theme.brightness == Brightness.dark;
    final rest = selected
        ? Color.alphaBlend(scheme.primary.withValues(alpha: dark ? 0.14 : 0.08), desktopWell(context))
        : desktopWell(context);

    return DesktopHover(
      onTap: onTap,
      selected: selected,
      semanticLabel: label,
      borderRadius: AppShape.radiusMd,
      rest: rest,
      border: BorderSide(
        color: selected ? scheme.primary : hairline,
        width: selected ? 1.5 : 0.6,
      ),
      hoverBorder: BorderSide(
        color: selected ? scheme.primary : scheme.primary.withValues(alpha: 0.45),
        width: selected ? 1.5 : 0.9,
      ),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(10, 10, 10, 10),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            AspectRatio(
              aspectRatio: 16 / 10,
              child: ClipRRect(
                borderRadius: BorderRadius.circular(8),
                child: _MiniWindowArt(mode: mode, accent: scheme.primary),
              ),
            ),
            const SizedBox(height: 8),
            Row(
              children: [
                Expanded(
                  child: Text(
                    label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.labelMedium?.copyWith(
                      fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
                      color: selected ? scheme.primary : scheme.onSurface,
                    ),
                  ),
                ),
                AnimatedOpacity(
                  opacity: selected ? 1 : 0,
                  duration: AppMotion.of(context, AppMotion.quick),
                  child: DrawnCheck(size: 14, color: scheme.primary),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

/// Miniature desktop window illustration styled as Light, Dark, or split System preview.
class _MiniWindowArt extends StatelessWidget {
  const _MiniWindowArt({required this.mode, required this.accent});

  final ThemeMode mode;
  final Color accent;

  Widget _window({required bool dark}) {
    final bg = dark ? const Color(0xFF13161D) : const Color(0xFFF6F7FA);
    final sidebar = dark ? const Color(0xFF1B202A) : const Color(0xFFECEFF4);
    final line = dark ? const Color(0xFF2D3442) : const Color(0xFFD8DEE9);
    final card = dark ? const Color(0xFF222835) : const Color(0xFFFFFFFF);
    return DecoratedBox(
      decoration: BoxDecoration(
        color: bg,
        border: Border.all(color: line, width: 0.8),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Row(
        children: [
          Container(
            width: 34,
            color: sidebar,
            padding: const EdgeInsets.all(6),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  spacing: 3,
                  children: [
                    _dot(line),
                    _dot(line),
                  ],
                ),
                const SizedBox(height: 8),
                _bar(18, 4, accent.withValues(alpha: 0.85)),
                const SizedBox(height: 5),
                _bar(14, 3.5, line),
                const SizedBox(height: 4),
                _bar(16, 3.5, line),
              ],
            ),
          ),
          Expanded(
            child: Padding(
              padding: const EdgeInsets.all(8),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  _bar(42, 4.5, line),
                  const SizedBox(height: 8),
                  Expanded(
                    child: Container(
                      decoration: BoxDecoration(
                        color: card,
                        borderRadius: BorderRadius.circular(5),
                        border: Border.all(color: line.withValues(alpha: 0.7), width: 0.6),
                      ),
                      padding: const EdgeInsets.all(6),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          _bar(36, 4, line),
                          const SizedBox(height: 5),
                          _bar(54, 4, line.withValues(alpha: 0.7)),
                          const Spacer(),
                          Align(
                            alignment: Alignment.centerRight,
                            child: _bar(22, 6, accent.withValues(alpha: 0.9)),
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _dot(Color c) => Container(width: 4, height: 4, decoration: BoxDecoration(color: c, shape: BoxShape.circle));

  Widget _bar(double w, double h, Color c) => Container(
    width: w,
    height: h,
    decoration: BoxDecoration(color: c, borderRadius: BorderRadius.circular(3)),
  );

  @override
  Widget build(BuildContext context) {
    if (mode == ThemeMode.light) return _window(dark: false);
    if (mode == ThemeMode.dark) return _window(dark: true);
    return Stack(
      fit: StackFit.expand,
      children: [
        _window(dark: false),
        ClipRect(
          clipper: const _RightHalfClipper(),
          child: _window(dark: true),
        ),
        IgnorePointer(
          child: DecoratedBox(
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(8),
              border: Border.all(
                color: Theme.of(context).colorScheme.outlineVariant.withValues(alpha: 0.45),
                width: 0.8,
              ),
            ),
          ),
        ),
      ],
    );
  }
}

class _RightHalfClipper extends CustomClipper<Rect> {
  const _RightHalfClipper();

  @override
  Rect getClip(Size size) => Rect.fromLTWH(size.width * 0.5, 0, size.width * 0.5, size.height);

  @override
  bool shouldReclip(_RightHalfClipper oldClipper) => false;
}

class _HabitToggleRow extends StatelessWidget {
  const _HabitToggleRow({
    super.key,
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.value,
    required this.onChanged,
  });

  final IconData icon;
  final String title;
  final String subtitle;
  final bool value;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = DshColors.of(context);
    return InkWell(
      onTap: () => onChanged(!value),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 11),
        child: Row(
          children: [
            DecoratedBox(
              decoration: ShapeDecoration(
                color: theme.colorScheme.primary.withValues(alpha: 0.10),
                shape: Squircle.border(AppShape.sm),
              ),
              child: Padding(
                padding: const EdgeInsets.all(7),
                child: Icon(icon, size: 17, color: theme.colorScheme.primary),
              ),
            ),
            const SizedBox(width: 13),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(title, style: theme.textTheme.bodyMedium?.copyWith(fontWeight: FontWeight.w500)),
                  const SizedBox(height: 1),
                  Text(
                    subtitle,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.bodySmall?.copyWith(color: colors.textTertiary, height: 1.3),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 12),
            Switch.adaptive(value: value, onChanged: onChanged),
          ],
        ),
      ),
    );
  }
}

/// Step 3: two-column QR pairing card + guided steps + interactive Windows Firewall allow card.
class DesktopSetupPhoneStep extends ConsumerStatefulWidget {
  const DesktopSetupPhoneStep({
    super.key,
    required this.onArrived,
    required this.onBack,
    required this.onNext,
    required this.phone,
  });

  final ValueChanged<GatewayDevice> onArrived;
  final VoidCallback onBack;
  final VoidCallback onNext;
  final GatewayDevice? phone;

  @override
  ConsumerState<DesktopSetupPhoneStep> createState() => _DesktopSetupPhoneStepState();
}

class _DesktopSetupPhoneStepState extends ConsumerState<DesktopSetupPhoneStep> {
  bool _allowingFirewall = false;
  WindowsFirewallResult? _firewallResult;

  Future<void> _allowFirewall() async {
    if (_allowingFirewall) return;
    setState(() => _allowingFirewall = true);
    final res = await ref.read(windowsFirewallProvider).allowHost();
    if (!mounted) return;
    setState(() {
      _allowingFirewall = false;
      _firewallResult = res;
    });
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final colors = DshColors.of(context);
    final hairline = DshSurfaces.of(context).card.hairline;

    final qrPanel = DecoratedBox(
      decoration: ShapeDecoration(
        color: desktopWell(context),
        shape: RoundedSuperellipseBorder(
          borderRadius: AppShape.radiusMd,
          side: BorderSide(color: hairline, width: 0.5),
        ),
      ),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: SizedBox(width: 212, child: PairCard(size: 212, onArrived: widget.onArrived)),
      ),
    );

    final guideAndFirewall = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        DecoratedBox(
          decoration: ShapeDecoration(
            color: desktopWell(context),
            shape: RoundedSuperellipseBorder(
              borderRadius: AppShape.radiusMd,
              side: BorderSide(color: hairline, width: 0.5),
            ),
          ),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  l10n.desktopPhoneStepsTitle,
                  style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w600),
                ),
                const SizedBox(height: 10),
                _NumberedHint(number: '1', text: l10n.desktopPhoneStep1),
                const SizedBox(height: 8),
                _NumberedHint(number: '2', text: l10n.desktopPhoneStep2),
                const SizedBox(height: 8),
                _NumberedHint(number: '3', text: l10n.desktopPhoneStep3),
              ],
            ),
          ),
        ),
        if (Platform.isWindows) ...[
          const SizedBox(height: 12),
          _FirewallQuickCard(
            allowing: _allowingFirewall,
            result: _firewallResult,
            onAllow: _allowFirewall,
          ),
        ],
        if (widget.phone != null) ...[
          const SizedBox(height: 12),
          DecoratedBox(
            decoration: ShapeDecoration(
              color: colors.successContainer,
              shape: Squircle.border(AppShape.md),
            ),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
              child: Row(
                children: [
                  DrawnCheck(size: 16, color: colors.onSuccessContainer),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      l10n.desktopReadyPhone(widget.phone!.name),
                      style: theme.textTheme.labelLarge?.copyWith(color: colors.onSuccessContainer),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ],
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        DesktopWizardHeading(title: l10n.desktopPhoneTitle, text: l10n.desktopPairHint),
        const SizedBox(height: 18),
        LayoutBuilder(
          builder: (context, box) {
            if (box.maxWidth >= 520) {
              return IntrinsicHeight(
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    qrPanel,
                    const SizedBox(width: 18),
                    Expanded(child: guideAndFirewall),
                  ],
                ),
              );
            }
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Center(child: qrPanel),
                const SizedBox(height: 14),
                guideAndFirewall,
              ],
            );
          },
        ),
        const SizedBox(height: 22),
        Row(
          children: [
            TextButton.icon(
              style: desktopWizardSecondaryButton(theme),
              onPressed: widget.onBack,
              icon: const Icon(AppIcons.back, size: 16),
              label: Text(l10n.desktopBack),
            ),
            const Spacer(),
            if (widget.phone == null)
              TextButton(
                style: desktopWizardSecondaryButton(theme),
                onPressed: widget.onNext,
                child: Text(l10n.desktopSkip),
              ),
            const SizedBox(width: 8),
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
}

class _NumberedHint extends StatelessWidget {
  const _NumberedHint({required this.number, required this.text});

  final String number;
  final String text;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Container(
          width: 20,
          height: 20,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: scheme.primary.withValues(alpha: 0.12),
            shape: BoxShape.circle,
          ),
          child: Text(
            number,
            style: AppType.tabular(
              theme.textTheme.labelSmall!.copyWith(color: scheme.primary, fontWeight: FontWeight.w700),
            ),
          ),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: Text(
            text,
            style: theme.textTheme.bodySmall?.copyWith(color: scheme.onSurfaceVariant, height: 1.4),
          ),
        ),
      ],
    );
  }
}

class _FirewallQuickCard extends StatelessWidget {
  const _FirewallQuickCard({required this.allowing, required this.result, required this.onAllow});

  final bool allowing;
  final WindowsFirewallResult? result;
  final VoidCallback onAllow;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final colors = DshColors.of(context);
    final hairline = DshSurfaces.of(context).card.hairline;
    final allowed = result?.isAllowed == true;

    final String note;
    if (allowed) {
      note = l10n.desktopFirewallAllowed;
    } else if (result?.isCancelled == true) {
      note = l10n.desktopFirewallCancelled;
    } else if (result != null && result!.outcome == WindowsFirewallOutcome.failed) {
      note = l10n.desktopFirewallFailed;
    } else {
      note = l10n.desktopFirewallMissingBody;
    }

    return DecoratedBox(
      decoration: ShapeDecoration(
        color: allowed ? colors.successContainer.withValues(alpha: 0.65) : desktopWell(context),
        shape: RoundedSuperellipseBorder(
          borderRadius: AppShape.radiusMd,
          side: BorderSide(color: allowed ? colors.success.withValues(alpha: 0.35) : hairline, width: 0.6),
        ),
      ),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(
                  allowed ? AppIcons.verified : AppIcons.permissions,
                  size: 17,
                  color: allowed ? colors.success : theme.colorScheme.primary,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    l10n.desktopFirewallMissingTitle,
                    style: theme.textTheme.labelLarge?.copyWith(fontWeight: FontWeight.w600),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 5),
            Text(
              note,
              style: theme.textTheme.bodySmall?.copyWith(color: colors.textTertiary, height: 1.4),
            ),
            if (!allowed) ...[
              const SizedBox(height: 10),
              OutlinedButton.icon(
                key: const ValueKey('wizard-allow-firewall'),
                style: OutlinedButton.styleFrom(
                  minimumSize: const Size(0, 32),
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  visualDensity: VisualDensity.compact,
                  textStyle: theme.textTheme.labelMedium,
                ),
                onPressed: allowing ? null : onAllow,
                icon: allowing
                    ? const SizedBox.square(dimension: 13, child: CircularProgressIndicator(strokeWidth: 1.8))
                    : const Icon(AppIcons.verified, size: 15),
                label: Text(allowing ? l10n.desktopFirewallAllowing : l10n.desktopFirewallMissingAction),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// Step 4: celebratory ready receipt summarizing local agents, desktop habits, and paired phone.
class DesktopSetupReadyStep extends ConsumerWidget {
  const DesktopSetupReadyStep({super.key, required this.phone, required this.onBack, required this.onStart});

  final GatewayDevice? phone;
  final VoidCallback onBack;
  final VoidCallback onStart;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final colors = DshColors.of(context);
    final dsh = ref.watch(dshPresenceProvider).value;
    final hideAcpDsh = dsh != null && dsh.installed;
    final backends = ref.watch(agentBackendsProvider).value?.backends ?? const <AgentBackendInfo>[];
    final readyCount =
        (dsh != null && dsh.installed ? 1 : 0) +
        backends
            .where((b) => (!hideAcpDsh || b.id != acpDshBackendId) && agentBackendStatus(l10n, b).$1 == StatusTone.ok)
            .length;
    final themeMode = ref.watch(settingsProvider.select((s) => s.themeMode));
    final autoUpdate = ref.watch(appUpdateProvider.select((u) => u.autoCheck));

    final themeLabel = switch (themeMode) {
      ThemeMode.light => l10n.commonLight,
      ThemeMode.dark => l10n.commonDark,
      ThemeMode.system => l10n.commonFollowSystem,
    };
    final habitsText = [
      themeLabel,
      if (DesktopWindow.instance.autoStart.value) l10n.desktopAutoStart,
      if (autoUpdate) l10n.desktopPrefsAutoUpdate,
    ].join(' · ');

    final said = [
      if (readyCount > 0) l10n.desktopReadyAgents(readyCount),
      if (phone != null) l10n.desktopReadyPhone(phone!.name),
    ].join(' · ');

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            Container(
              width: 48,
              height: 48,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: colors.successContainer,
                shape: BoxShape.circle,
              ),
              child: DrawnCheck(size: 24, color: colors.onSuccessContainer),
            ),
            const SizedBox(width: 14),
            Expanded(
              child: DesktopWizardHeading(
                title: l10n.desktopReadyTitle,
                text: said.isEmpty ? l10n.desktopReadyText : said,
              ),
            ),
          ],
        ),
        const SizedBox(height: 20),
        IntrinsicHeight(
          child: Row(
            spacing: 12,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Expanded(
                child: _ReceiptCard(
                  icon: AppIcons.engine,
                  label: l10n.desktopReadyCardAgents,
                  value: readyCount > 0 ? l10n.desktopReadyAgents(readyCount) : l10n.desktopReadyCardAgentsNone,
                ),
              ),
              Expanded(
                child: _ReceiptCard(
                  icon: AppIcons.theme,
                  label: l10n.desktopReadyCardDesktop,
                  value: habitsText,
                ),
              ),
              Expanded(
                child: _ReceiptCard(
                  icon: AppIcons.thisPhone,
                  label: l10n.desktopReadyCardPhone,
                  value: phone != null ? phone!.name : l10n.desktopReadyCardPhoneLater,
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 26),
        Row(
          children: [
            TextButton.icon(
              style: desktopWizardSecondaryButton(theme),
              onPressed: onBack,
              icon: const Icon(AppIcons.back, size: 16),
              label: Text(l10n.desktopBack),
            ),
            const Spacer(),
            FilledButton(
              style: desktopWizardPrimaryButton(theme),
              autofocus: true,
              onPressed: onStart,
              child: Text(l10n.desktopStart),
            ),
          ],
        ),
      ],
    );
  }
}

class _ReceiptCard extends StatelessWidget {
  const _ReceiptCard({required this.icon, required this.label, required this.value});

  final IconData icon;
  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = DshColors.of(context);
    final hairline = DshSurfaces.of(context).card.hairline;
    return DecoratedBox(
      decoration: ShapeDecoration(
        color: desktopWell(context),
        shape: RoundedSuperellipseBorder(
          borderRadius: AppShape.radiusMd,
          side: BorderSide(color: hairline, width: 0.5),
        ),
      ),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 13, 14, 13),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(icon, size: 15, color: theme.colorScheme.primary),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.labelMedium?.copyWith(color: colors.textTertiary),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 6),
            Text(
              value,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.bodyMedium?.copyWith(fontWeight: FontWeight.w500, height: 1.35),
            ),
          ],
        ),
      ),
    );
  }
}
