// Saved SSH hosts on the desktop Devices page: compact empty state, live status
// for active/Hive-joined hosts only, edit trigger, and TOFU-gated Hive toggle.

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../l10n/l10n.dart';
import '../../state/connection_state.dart';
import '../../state/hosts_state.dart';
import '../../ui/common/status_dot.dart';
import '../../ui/remote/host_key_dialog.dart';
import '../../ui/remote/host_status.dart';
import '../../ui/remote/ssh_host_form.dart';
import '../../ui/theme/app_icons.dart';
import '../../ui/theme/theme.dart';
import 'desktop_bits.dart';

class SshHostsCard extends ConsumerWidget {
  const SshHostsCard({super.key});

  static void _openForm(BuildContext context, {SshHostConfig? existing}) {
    unawaited(
      Navigator.of(context).push<SshHostConfig>(
        MaterialPageRoute(
          builder: (_) => SshHostFormPage(
            existing: existing,
            initialDshMode: existing == null ? SshDshMode.none : null,
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n, theme = Theme.of(context), colors = DshColors.of(context);
    final hairline = DshSurfaces.of(context).card.hairline;
    final hosts = ref.watch(hostsProvider.select((s) => s.ssh));
    final anyInHive = hosts.any((h) => h.joinHive && (h.hostKeyFingerprint?.isNotEmpty ?? false));

    return GlassSurface(
      key: const ValueKey('devices-ssh-card'),
      tier: GlassTier.card,
      borderRadius: AppShape.radiusXl,
      padding: const EdgeInsets.fromLTRB(22, 16, 20, 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              Icon(
                hostKindIcon(HostKind.ssh),
                size: 17,
                color: anyInHive ? theme.colorScheme.primary : colors.textTertiary,
              ),
              const SizedBox(width: 9),
              Expanded(
                child: Wrap(
                  crossAxisAlignment: WrapCrossAlignment.center,
                  spacing: 8,
                  runSpacing: 4,
                  children: [
                    Text(
                      l10n.desktopSshTitle,
                      style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w600),
                    ),
                    if (hosts.isNotEmpty)
                      DecoratedBox(
                        decoration: ShapeDecoration(
                          color: desktopWell(context),
                          shape: StadiumBorder(side: BorderSide(color: hairline, width: 0.5)),
                        ),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                          child: Text(
                            '${hosts.length}',
                            style: AppType.tabular(
                              theme.textTheme.labelSmall!.copyWith(
                                color: theme.colorScheme.onSurfaceVariant,
                                fontWeight: FontWeight.w500,
                              ),
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
              const SizedBox(width: 10),
              DesktopHover(
                key: const ValueKey('devices-ssh-add'),
                onTap: () => _openForm(context),
                semanticLabel: l10n.remoteAddSshHost,
                borderRadius: AppShape.radiusSm,
                cursor: SystemMouseCursors.click,
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
                  child: Text(
                    l10n.commonAdd,
                    style: theme.textTheme.labelMedium?.copyWith(
                      color: theme.colorScheme.primary,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                ),
              ),
            ],
          ),
          if (hosts.isEmpty) ...[
            const SizedBox(height: 6),
            Text(
              l10n.desktopSshHint,
              style: theme.textTheme.bodySmall?.copyWith(color: colors.textTertiary, height: 1.45),
            ),
          ] else ...[
            const SizedBox(height: 12),
            Divider(height: 1, thickness: 0.5, color: hairline),
            const SizedBox(height: 6),
            for (final host in hosts) _SshHostRow(host: host, onEdit: () => _openForm(context, existing: host)),
          ],
        ],
      ),
    );
  }
}

class _SshHostRow extends ConsumerStatefulWidget {
  const _SshHostRow({required this.host, required this.onEdit});

  final SshHostConfig host;
  final VoidCallback onEdit;

  @override
  ConsumerState<_SshHostRow> createState() => _SshHostRowState();
}

class _SshHostRowState extends ConsumerState<_SshHostRow> {
  bool _toggling = false;

  Future<void> _toggleHive() async {
    if (_toggling) return;
    final host = widget.host;
    final pinned = host.hostKeyFingerprint?.isNotEmpty ?? false;
    final hiveActive = host.joinHive && pinned;
    setState(() => _toggling = true);
    try {
      if (hiveActive) {
        await ref.read(hostsProvider.notifier).setSshJoinHive(host.id, false);
      } else {
        if (!pinned) {
          final ok = await ensureSshHostKeyPinned(context, ref, host);
          if (!ok || !mounted) return;
        }
        if (!host.joinHive) {
          await ref.read(hostsProvider.notifier).setSshJoinHive(host.id, true);
        }
      }
    } finally {
      if (mounted) setState(() => _toggling = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n, theme = Theme.of(context), colors = DshColors.of(context);
    final host = widget.host;
    final refHost = HostRef.ssh(host.id);
    final active = ref.watch(activeHostProvider);
    final pinned = host.hostKeyFingerprint?.isNotEmpty ?? false;
    final hiveActive = host.joinHive && pinned;
    // Watch live link status only for pinned Hive-joined or active hosts so unpinned/unjoined hosts never auto-dial.
    final observeLive = hiveActive || active == refHost;
    final status = observeLive
        ? (ref.watch(hostLinkStatusProvider(refHost)).value ?? HostLinkStatus.idle)
        : HostLinkStatus.idle;
    final tone = switch (status.phase) {
      HostLinkPhase.connected => StatusTone.ok,
      HostLinkPhase.connecting => StatusTone.busy,
      HostLinkPhase.reconnecting => StatusTone.warn,
      HostLinkPhase.failed => StatusTone.error,
      HostLinkPhase.idle => StatusTone.idle,
    };
    final connected = status.phase == HostLinkPhase.connected;
    final modeLabel = host.dshMode == SshDshMode.none ? l10n.remoteAgentsOnly : 'DSH';
    final hiveLabel = hiveActive
        ? (connected ? l10n.desktopRemoteInHive : l10n.desktopSshHiveEnabled)
        : (host.joinHive ? l10n.desktopSshHiveUnverified : null);

    final actionStyle = ButtonStyle(
      minimumSize: const WidgetStatePropertyAll(Size(0, 30)),
      padding: const WidgetStatePropertyAll(EdgeInsets.symmetric(horizontal: 11)),
      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
      visualDensity: VisualDensity.compact,
      textStyle: WidgetStatePropertyAll(theme.textTheme.labelMedium?.copyWith(fontWeight: FontWeight.w500)),
    );

    return Padding(
      key: ValueKey('devices-ssh-row-${host.id}'),
      padding: const EdgeInsets.symmetric(vertical: 5),
      child: Row(
        children: [
          Icon(
            hostKindIcon(HostKind.ssh),
            size: 18,
            color: observeLive ? theme.colorScheme.onSurface : colors.textTertiary,
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Row(
                  children: [
                    Flexible(
                      child: Text(
                        host.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.bodyMedium?.copyWith(fontWeight: FontWeight.w500),
                      ),
                    ),
                    const SizedBox(width: 6),
                    StatusDot(tone: tone, size: 6, animateColor: true),
                  ],
                ),
                Text.rich(
                  TextSpan(
                    style: theme.textTheme.bodySmall?.copyWith(color: colors.textTertiary),
                    children: [
                      TextSpan(text: '${host.address} · $modeLabel'),
                      if (hiveLabel != null)
                        TextSpan(
                          text: ' · $hiveLabel',
                          style: connected ? TextStyle(color: colors.success, fontWeight: FontWeight.w500) : null,
                        ),
                    ],
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          DesktopKey(
            key: ValueKey('devices-ssh-edit-${host.id}'),
            icon: AppIcons.configure,
            tooltip: l10n.commonEdit,
            onPressed: _toggling ? null : widget.onEdit,
          ),
          const SizedBox(width: 6),
          if (hiveActive)
            TextButton(
              key: ValueKey('devices-ssh-hive-${host.id}'),
              style: actionStyle.copyWith(foregroundColor: WidgetStatePropertyAll(colors.textTertiary)),
              onPressed: _toggling ? null : () => unawaited(_toggleHive()),
              child: _toggling
                  ? const SizedBox.square(dimension: 13, child: CircularProgressIndicator(strokeWidth: 1.8))
                  : Text(l10n.desktopSshLeaveHive),
            )
          else
            FilledButton.tonal(
              key: ValueKey('devices-ssh-hive-${host.id}'),
              style: actionStyle,
              onPressed: _toggling ? null : () => unawaited(_toggleHive()),
              child: _toggling
                  ? const SizedBox.square(dimension: 13, child: CircularProgressIndicator(strokeWidth: 1.8))
                  : Text(l10n.desktopRemoteJoinHive),
            ),
        ],
      ),
    );
  }
}
