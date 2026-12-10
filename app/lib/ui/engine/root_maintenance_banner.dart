import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../l10n/l10n.dart';
import '../../runtime/runtime_bridge.dart';
import '../../runtime/runtime_state.dart';
import '../theme/app_icons.dart';
import '../theme/theme.dart';
import 'file_sharing_actions.dart';

/// Persistent banner shown in the drawer, chat, and engine screens while
/// Ubuntu rootfs maintenance mode is active and engine startup is locked.
class RootMaintenanceBanner extends ConsumerStatefulWidget {
  const RootMaintenanceBanner({super.key, this.onDetails, this.padding = EdgeInsets.zero});

  final VoidCallback? onDetails;
  final EdgeInsetsGeometry padding;

  static bool visibleFor(RuntimeStatus status) => status.rootMaintenanceEnabled;

  @override
  ConsumerState<RootMaintenanceBanner> createState() => _RootMaintenanceBannerState();
}

class _RootMaintenanceBannerState extends ConsumerState<RootMaintenanceBanner> {
  bool _busy = false;

  Future<void> _exitAndStart() async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await FileSharingActions.disableRootMaintenance(context, restart: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final status = ref.watch(localRuntimeProvider.select((s) => s.status));
    if (!RootMaintenanceBanner.visibleFor(status)) return const SizedBox.shrink();
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final colors = DshColors.of(context);
    final background = colors.warningContainer;
    final foreground = colors.onWarningContainer;
    final buttonStyle = TextButton.styleFrom(
      foregroundColor: foreground,
      visualDensity: VisualDensity.compact,
      padding: const EdgeInsets.symmetric(horizontal: 10),
    );

    return Padding(
      padding: widget.padding,
      child: Semantics(
        container: true,
        liveRegion: true,
        label: '${l10n.fileSharingBannerTitle}。${l10n.fileSharingBannerBody}',
        child: Material(
          key: const ValueKey('root-maintenance-banner'),
          color: background,
          shape: const RoundedRectangleBorder(borderRadius: AppShape.radiusMd),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: widget.onDetails,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(14, 10, 6, 6),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Padding(
                        padding: const EdgeInsets.only(top: 1),
                        child: Icon(AppIcons.tool, size: 20, color: foreground),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: ExcludeSemantics(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                l10n.fileSharingBannerTitle,
                                style: theme.textTheme.titleSmall?.copyWith(color: foreground),
                              ),
                              const SizedBox(height: 2),
                              Text(
                                l10n.fileSharingBannerBody,
                                style: theme.textTheme.bodySmall?.copyWith(color: foreground),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ],
                  ),
                  Align(
                    alignment: AlignmentDirectional.centerEnd,
                    child: Wrap(
                      spacing: 4,
                      children: [
                        TextButton(
                          key: const ValueKey('root-maintenance-banner-open'),
                          style: buttonStyle,
                          onPressed: _busy
                              ? null
                              : () => unawaited(FileSharingActions.openExternalFiles(context, scope: 'rootfs')),
                          child: Text(l10n.fileSharingBannerOpen),
                        ),
                        TextButton(
                          key: const ValueKey('root-maintenance-banner-exit'),
                          style: buttonStyle,
                          onPressed: _busy ? null : () => unawaited(_exitAndStart()),
                          child: Text(_busy ? l10n.fileSharingWorking : l10n.fileSharingBannerExitAndStart),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
