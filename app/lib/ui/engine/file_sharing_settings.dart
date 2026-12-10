import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../l10n/l10n.dart';
import '../../runtime/runtime_bridge.dart';
import '../../runtime/runtime_state.dart';
import '../../state/android_features.dart';
import '../../state/engine_control.dart';
import '../settings/settings_widgets.dart';
import 'file_sharing_actions.dart';

/// Host-side Android SAF controls for exposing `/root/workspace` and full
/// `rootfs` maintenance mode. Works even when the guest container fails to boot.
class FileSharingSettings extends ConsumerStatefulWidget {
  const FileSharingSettings({super.key});

  @override
  ConsumerState<FileSharingSettings> createState() => _FileSharingSettingsState();
}

class _FileSharingSettingsState extends ConsumerState<FileSharingSettings> {
  bool _busy = false;
  Object? _failure;

  Future<void> _toggleWorkspaceShare(bool enabled) async {
    if (_busy) return;
    final container = ProviderScope.containerOf(context, listen: false);
    setState(() {
      _busy = true;
      _failure = null;
    });
    try {
      await EngineControl.setWorkspaceShare(container, enabled: enabled);
    } catch (error) {
      if (mounted) setState(() => _failure = error);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _toggleRootMaintenance(bool enabled) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _failure = null;
    });
    try {
      if (enabled) {
        await FileSharingActions.enableRootMaintenance(context, showErrorNotice: false);
      } else {
        await FileSharingActions.disableRootMaintenance(context, restart: false, showErrorNotice: false);
      }
    } catch (error) {
      if (mounted) setState(() => _failure = error);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (!ref.watch(androidSystemFeaturesProvider)) return const SizedBox.shrink();
    final runtime = ref.watch(localRuntimeProvider);
    final status = runtime.status;
    if (!status.safShareAvailable) return const SizedBox.shrink();
    // Hide only before any runtime has ever been unpacked (unless already active).
    if (status.phase == RuntimePhase.notInstalled &&
        status.installedVersion == null &&
        !status.rootMaintenanceEnabled &&
        !status.workspaceShareEnabled) {
      return const SizedBox.shrink();
    }

    final l10n = context.l10n;
    final canToggleWorkspace = runtime.loaded && status.phase != RuntimePhase.installing && !_busy;
    final canToggleRoot = runtime.loaded && status.phase != RuntimePhase.installing && !_busy;
    final scope = status.rootMaintenanceEnabled ? 'rootfs' : 'workspace';

    return SettingsSection(
      title: l10n.fileSharingTitle,
      children: [
        SettingsSwitchTile(
          key: const ValueKey('saf-workspace-share'),
          spot: Spots.workspaceShare,
          title: l10n.fileSharingWorkspaceTitle,
          subtitle: status.workspaceShareEnabled ? l10n.fileSharingWorkspaceActive : l10n.fileSharingWorkspaceHint,
          value: status.workspaceShareEnabled,
          onChanged: canToggleWorkspace ? (v) => unawaited(_toggleWorkspaceShare(v)) : null,
        ),
        SettingsSwitchTile(
          key: const ValueKey('saf-root-maintenance'),
          spot: Spots.rootMaintenance,
          title: l10n.fileSharingRootMaintenanceTitle,
          subtitle: status.rootMaintenanceEnabled
              ? l10n.fileSharingRootMaintenanceActive
              : l10n.fileSharingRootMaintenanceHint,
          value: status.rootMaintenanceEnabled,
          onChanged: canToggleRoot ? (v) => unawaited(_toggleRootMaintenance(v)) : null,
        ),
        SettingsTile(
          key: const ValueKey('saf-open-documents-ui'),
          spot: Spots.openDocumentsUi,
          title: l10n.fileSharingOpenFilesTitle,
          subtitle: l10n.fileSharingOpenFilesHint,
          value: _busy ? Text(l10n.fileSharingWorking) : null,
          onTap: _busy ? null : () => unawaited(FileSharingActions.openExternalFiles(context, scope: scope)),
        ),
        if (_failure case final failure?)
          Padding(
            padding: const EdgeInsets.fromLTRB(24, 0, 24, 16),
            child: Text(
              FileSharingActions.describeError(l10n, failure),
              key: const ValueKey('file-sharing-error'),
              style: Theme.of(context).textTheme.bodySmall?.copyWith(color: Theme.of(context).colorScheme.error),
            ),
          ),
      ],
    );
  }
}
