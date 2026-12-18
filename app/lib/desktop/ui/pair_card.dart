// The code a phone scans to pair with this computer: how long it holds, the same link to
// copy, and the moment a phone takes it, the code turns into that phone.
//
// ```
//   ╭──────────────────────╮
//   │   ▛▀▀▀▜  ▄ ▀▄  ▛▀▀▀▜  │        ╭──────────────────╮
//   │   ▌ ■ ▐ ▀▄█▀▄  ▌ ■ ▐  │   →    │        ▯         │
//   │   ▙▄▄▄▟ ▄▀ ▄▀  ▙▄▄▄▟  │        │     小米 14      │
//   ╰──────────────────────╯        │     ✓ 已连上     │
//   4:32 后失效          换一个     ╰──────────────────╯
//   ( dshgo://pair?v=1&k=…   ⧉ )         再连一台
// ```

import 'dart:async';

import 'package:dsh_client/dsh_client.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../l10n/l10n.dart';
import '../../ui/common/fluid_bits.dart' show DrawnCheck;
import '../../ui/share/qr_code.dart';
import '../../ui/theme/app_icons.dart';
import '../../ui/theme/theme.dart';
import '../this_computer.dart';
import 'desktop_bits.dart';

/// The present; tests set it.
DateTime Function() pairClock = DateTime.now;

class PairCard extends ConsumerStatefulWidget {
  const PairCard({super.key, this.size = 208, this.onArrived});

  /// The code's side.
  final double size;

  /// A device took the code.
  final ValueChanged<GatewayDevice>? onArrived;

  @override
  ConsumerState<PairCard> createState() => _PairCardState();
}

class _PairCardState extends ConsumerState<PairCard> {
  Timer? _tick;

  /// The devices known while the code was up: one more is the one that scanned it.
  Set<String>? _before;
  GatewayDevice? _arrived;
  bool _asked = false;
  bool _hadCode = false;

  @override
  void initState() {
    super.initState();
    // Opening the card is what opens the computer to pairing (docs/design/desktop.md).
    WidgetsBinding.instance.addPostFrameCallback((_) => _ask());
  }

  @override
  void dispose() {
    _tick?.cancel();
    super.dispose();
  }

  void _syncTick(bool active) {
    if (active) {
      _tick ??= Timer.periodic(const Duration(seconds: 1), (_) {
        if (mounted) setState(() {});
      });
    } else {
      _tick?.cancel();
      _tick = null;
    }
  }

  void _ask() {
    if (!mounted) return;
    final computer = ref.read(thisComputerProvider);
    if (computer.phase != ThisComputerPhase.ready || computer.gateway == null || _asked || _arrived != null) return;
    final pairing = computer.gateway?.pairing;
    if (pairing != null && pairing.expires.isAfter(pairClock())) return;
    _asked = true;
    unawaited(ref.read(thisComputerProvider.notifier).pair());
  }

  void _again() {
    final computer = ref.read(thisComputerProvider);
    if (computer.phase != ThisComputerPhase.ready || computer.gateway == null) return;
    setState(() {
      _arrived = null;
      _before = null;
      _hadCode = false;
    });
    _asked = true;
    unawaited(ref.read(thisComputerProvider.notifier).pair());
  }

  void _watch(ThisComputer? before, ThisComputer next) {
    final gateway = next.gateway;
    if (next.phase != ThisComputerPhase.ready || gateway == null) {
      // Host is starting/restarting: drop previous code tracking so returning ready requests a fresh code.
      _asked = false;
      _hadCode = false;
      _before = null;
      return;
    }
    final restarted = before != null && before.hostEpoch != next.hostEpoch;
    if (restarted) {
      _asked = false;
      _hadCode = false;
      _before = null;
    }
    // Whichever side of the change had the code up, the devices then were the ones known.
    final shown = (!restarted && before?.gateway?.pairing != null)
        ? before!.gateway
        : (gateway.pairing != null ? gateway : null);
    if (shown != null) _before ??= {for (final device in shown.devices) device.id};
    // The one that took the code was removed again: a new code, not a device that is gone.
    if (_arrived case final arrived? when !gateway.devices.any((device) => device.id == arrived.id)) {
      _again();
      return;
    }
    final known = _before;
    if (known != null && _arrived == null) {
      final fresh = gateway.devices.where((device) => !known.contains(device.id)).firstOrNull;
      if (fresh != null) {
        setState(() => _arrived = fresh);
        widget.onArrived?.call(fresh);
      }
    }
    if (restarted || before?.phase != ThisComputerPhase.ready) _ask();
  }

  @override
  Widget build(BuildContext context) {
    ref.listen(thisComputerProvider, _watch);
    final l10n = context.l10n, theme = Theme.of(context), colors = DshColors.of(context);
    final computer = ref.watch(thisComputerProvider), pairing = computer.gateway?.pairing;
    final ready = computer.phase == ThisComputerPhase.ready && computer.gateway != null;
    if (ready && pairing != null) _hadCode = true;
    final now = pairClock();
    final left = pairing?.expires.difference(now);
    final live = ready && left != null && !left.isNegative;
    final expiredCleared = ready && pairing == null && _hadCode;
    final canRenew = ready && (pairing != null || _hadCode);
    final arrived = _arrived;
    // Only tick the countdown while this tab is active and a live pairing code is shown.
    _syncTick(TickerMode.valuesOf(context).enabled && arrived == null && live);
    final small = TextButton.styleFrom(
      minimumSize: const Size(0, 28),
      padding: const EdgeInsets.symmetric(horizontal: 9),
      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
      visualDensity: VisualDensity.compact,
      textStyle: theme.textTheme.labelMedium?.copyWith(fontWeight: FontWeight.w500),
      shape: const RoundedSuperellipseBorder(borderRadius: AppShape.radiusSm),
    );

    final Widget plate = arrived != null
        ? _Arrived(key: ValueKey(arrived.id), device: arrived, size: widget.size)
        : expiredCleared
        ? _Plate(key: const ValueKey('expired'), size: widget.size, child: const Icon(AppIcons.expired))
        : !ready || pairing == null
        ? _Waiting(key: const ValueKey('waiting'), size: widget.size)
        : _Code(key: ValueKey(pairing.link), link: pairing.link, size: widget.size, faded: !live);

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Center(
          child: AnimatedSwitcher(
            duration: AppMotion.of(context, AppMotion.slow),
            switchInCurve: AppMotion.enter,
            switchOutCurve: AppMotion.exit,
            transitionBuilder: (child, animation) => FadeTransition(
              opacity: animation,
              child: ScaleTransition(scale: Tween(begin: 0.94, end: 1.0).animate(animation), child: child),
            ),
            child: plate,
          ),
        ),
        const SizedBox(height: 14),
        SizedBox(
          height: 28,
          child: arrived != null
              ? Center(
                  child: TextButton(
                    style: small,
                    onPressed: ready ? _again : null,
                    child: Text(l10n.desktopPairAnother),
                  ),
                )
              : Row(
                  children: [
                    Expanded(
                      child: Text(
                        !canRenew
                            ? ''
                            : live
                            ? l10n.desktopPairExpires(_clock(left))
                            : l10n.desktopPairExpired,
                        style: AppType.tabular(
                          theme.textTheme.bodySmall!.copyWith(color: live ? colors.textTertiary : colors.warning),
                        ),
                      ),
                    ),
                    if (canRenew) TextButton(style: small, onPressed: _again, child: Text(l10n.desktopPairRenew)),
                  ],
                ),
        ),
        const SizedBox(height: 6),
        AnimatedOpacity(
          opacity: arrived == null && live ? 1 : 0,
          duration: AppMotion.of(context, AppMotion.quick),
          child: IgnorePointer(
            ignoring: arrived != null || !live,
            child: ExcludeSemantics(
              excluding: arrived != null || !live,
              child: _LinkField(link: pairing?.link ?? ''),
            ),
          ),
        ),
      ],
    );
  }

  static String _clock(Duration left) {
    final seconds = left.inSeconds;
    return '${seconds ~/ 60}:${(seconds % 60).toString().padLeft(2, '0')}';
  }
}

/// Light modules on a white plate in either theme: phones read dark on light.
class _Code extends StatelessWidget {
  const _Code({super.key, required this.link, required this.size, required this.faded});

  final String link;
  final double size;
  final bool faded;

  @override
  Widget build(BuildContext context) => _Plate(
    size: size,
    white: true,
    child: AnimatedOpacity(
      opacity: faded ? 0.18 : 1,
      duration: AppMotion.of(context, AppMotion.standard),
      child: QrCodeView(
        data: link,
        size: size - 24,
        quietZone: 0,
        logo: true,
        semanticLabel: context.l10n.desktopPairTitle,
      ),
    ),
  );
}

class _Waiting extends StatelessWidget {
  const _Waiting({super.key, required this.size});

  final double size;

  @override
  Widget build(BuildContext context) => _Plate(
    size: size,
    child: Center(
      child: SizedBox.square(
        dimension: 18,
        child: CircularProgressIndicator(strokeWidth: 1.6, color: DshColors.of(context).textTertiary),
      ),
    ),
  );
}

class _Arrived extends StatelessWidget {
  const _Arrived({super.key, required this.device, required this.size});

  final GatewayDevice device;
  final double size;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n, theme = Theme.of(context), colors = DshColors.of(context);
    return _Plate(
      size: size,
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Container(
            width: 56,
            height: 56,
            decoration: BoxDecoration(shape: BoxShape.circle, color: desktopWell(context)),
            child: Icon(device.computer ? AppIcons.computer : AppIcons.thisPhone, size: 26),
          ),
          const SizedBox(height: 14),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Text(
              device.name,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w600),
            ),
          ),
          const SizedBox(height: 6),
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              DrawnCheck(size: 14, color: colors.success),
              const SizedBox(width: 5),
              Text(l10n.desktopPaired, style: theme.textTheme.bodySmall?.copyWith(color: colors.success)),
            ],
          ),
        ],
      ),
    );
  }
}

class _Plate extends StatelessWidget {
  const _Plate({super.key, required this.size, required this.child, this.white = false});

  final double size;
  final Widget child;
  final bool white;

  @override
  Widget build(BuildContext context) {
    final hairline = DshSurfaces.of(context).card.hairline;
    return Container(
      width: size,
      height: size,
      padding: const EdgeInsets.all(12),
      decoration: ShapeDecoration(
        color: white ? Colors.white : desktopWell(context),
        shape: RoundedSuperellipseBorder(
          borderRadius: AppShape.radiusLg,
          side: BorderSide(color: hairline, width: 0.5),
        ),
      ),
      child: child,
    );
  }
}

class _LinkField extends StatefulWidget {
  const _LinkField({required this.link});

  final String link;

  @override
  State<_LinkField> createState() => _LinkFieldState();
}

class _LinkFieldState extends State<_LinkField> {
  bool _copied = false;
  Timer? _reset;

  @override
  void dispose() {
    _reset?.cancel();
    super.dispose();
  }

  Future<void> _copy() async {
    await Clipboard.setData(ClipboardData(text: widget.link));
    if (!mounted) return;
    setState(() => _copied = true);
    _reset?.cancel();
    _reset = Timer(const Duration(seconds: 2), () {
      if (mounted) setState(() => _copied = false);
    });
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n, theme = Theme.of(context), colors = DshColors.of(context);
    final hairline = DshSurfaces.of(context).card.hairline;
    return Container(
      height: 36,
      padding: const EdgeInsets.only(left: 12, right: 4),
      decoration: ShapeDecoration(
        color: desktopWell(context),
        shape: RoundedSuperellipseBorder(
          borderRadius: AppShape.radiusSm,
          side: BorderSide(color: hairline, width: 0.5),
        ),
      ),
      child: Row(
        children: [
          Expanded(
            child: SelectionArea(
              child: Text(
                widget.link,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.bodySmall?.copyWith(
                  fontFamily: AppType.monoFamily,
                  fontFamilyFallback: AppType.monoFallback,
                  color: colors.textTertiary,
                ),
              ),
            ),
          ),
          AnimatedSwitcher(
            duration: AppMotion.of(context, AppMotion.quick),
            child: _copied
                ? Padding(
                    key: const ValueKey('copied'),
                    padding: const EdgeInsets.symmetric(horizontal: 6),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      spacing: 4,
                      children: [
                        Icon(AppIcons.done, size: 14, color: colors.success),
                        Text(
                          l10n.commonCopied,
                          style: theme.textTheme.labelSmall?.copyWith(
                            color: colors.success,
                            fontWeight: FontWeight.w500,
                          ),
                        ),
                      ],
                    ),
                  )
                : DesktopKey(
                    key: const ValueKey('copy'),
                    icon: AppIcons.copy,
                    tooltip: l10n.desktopPairCopy,
                    onPressed: widget.link.isEmpty ? null : _copy,
                  ),
          ),
        ],
      ),
    );
  }
}
