// Compact permission mode badge and in-place seat mode picker for Hive rooms,
// new-room setup, and member detail panels.

import 'dart:async';

import 'package:dsh_client/dsh_client.dart' show AgentOption, DshException;
import 'package:flutter/material.dart';

import '../../feel/feel.dart';
import '../../l10n/l10n.dart';
import '../../state/agent_settings_state.dart';
import '../chat/agent/agent_mode_sheet.dart' show agentModeSubtitle;
import '../common/app_sheet.dart';
import '../common/fluid_bits.dart';
import '../common/list_page_row.dart';
import '../common/risk_notice.dart';
import '../common/sheet_title_bar.dart';
import '../theme/app_icons.dart';
import '../theme/theme.dart';

/// Default permission mode id for [agentId] when no saved default exists.
String hiveDefaultModeFor(String agentId) => agentId == 'codex' ? 'auto' : 'default';

/// Selectable permission modes for [agentId] in Hive (falls back to
/// `[default, bypassPermissions]` for any generic ACP agent).
List<AgentOption> hiveModeOptionsFor(L10n l10n, String agentId) {
  final known = agentKnownModes(agentId);
  if (known.isNotEmpty) return known;
  return [
    AgentOption(id: 'default', label: l10n.commonDefault),
    AgentOption(id: 'bypassPermissions', label: l10n.agentModeBypass),
  ];
}

/// Maps any backend mode id to a concise human-readable badge label.
String hiveModeLabel(L10n l10n, String? mode) {
  if (agentModeIsBypass(mode)) return l10n.hiveModeBypass;
  return switch (mode) {
    'acceptEdits' || 'accept-edits' || 'auto' => l10n.hiveModeAuto,
    'plan' => l10n.hiveModePlan,
    'read-only' => l10n.hiveModeReadOnly,
    _ => l10n.hiveModeAsk,
  };
}

/// Compact pill displaying a Hive agent's effective permission mode.
/// Interactive when [onTap] is provided.
class HiveModeBadge extends StatelessWidget {
  const HiveModeBadge({
    super.key,
    required this.mode,
    this.memberName,
    this.syntheticBypass = false,
    this.compact = false,
    this.onTap,
  });

  final String? mode;
  final String? memberName;
  final bool syntheticBypass;
  final bool compact;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final dsh = DshColors.of(context);
    final dark = theme.brightness == Brightness.dark;
    final label = hiveModeLabel(l10n, mode);
    final bypass = agentModeIsBypass(mode);
    final auto = mode == 'acceptEdits' || mode == 'accept-edits' || mode == 'auto';
    final plan = mode == 'plan';
    final readOnly = mode == 'read-only';

    final (IconData icon, Color bg, Color fg, Color? rim) = bypass
        ? (
            AppIcons.permissionRisky,
            Color.alphaBlend(dsh.warningContainer.withValues(alpha: dark ? 0.72 : 0.92), scheme.surface),
            dsh.onWarningContainer,
            dsh.warning.withValues(alpha: 0.38),
          )
        : auto
        ? (AppIcons.autoApprove, scheme.primary.withValues(alpha: dark ? 0.20 : 0.10), scheme.primary, null)
        : plan
        ? (AppIcons.planMode, dsh.info.withValues(alpha: dark ? 0.20 : 0.10), dsh.info, null)
        : readOnly
        ? (AppIcons.lock, scheme.onSurface.withValues(alpha: dark ? 0.10 : 0.06), scheme.onSurfaceVariant, null)
        : (
            AppIcons.permissions,
            scheme.onSurface.withValues(alpha: dark ? 0.08 : 0.055),
            scheme.onSurfaceVariant,
            null,
          );

    final height = compact ? 22.0 : 26.0;
    final iconSize = compact ? 11.5 : 13.0;
    final shape = StadiumBorder(side: rim == null ? BorderSide.none : BorderSide(color: rim, width: 0.5));
    final body = SizedBox(
      height: height,
      child: Padding(
        padding: EdgeInsets.symmetric(horizontal: compact ? 7 : 9),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          spacing: 4,
          children: [
            Icon(icon, size: iconSize, color: fg),
            Text(
              label,
              maxLines: 1,
              softWrap: false,
              overflow: TextOverflow.ellipsis,
              style: (compact ? theme.textTheme.labelSmall : theme.textTheme.labelMedium)?.copyWith(
                color: fg,
                fontWeight: bypass ? FontWeight.w600 : FontWeight.w500,
                height: 1.1,
              ),
            ),
            if (onTap != null) Icon(AppIcons.dropdown, size: compact ? 10 : 11, color: fg.withValues(alpha: 0.78)),
          ],
        ),
      ),
    );

    final semanticsLabel = memberName == null ? label : l10n.hiveModeSemantics(memberName!, label);
    final pill = Material(
      color: bg,
      shape: shape,
      clipBehavior: Clip.antiAlias,
      child: onTap == null ? body : InkWell(onTap: feelTap(onTap!), customBorder: shape, child: body),
    );
    return Semantics(
      button: onTap != null,
      label: semanticsLabel,
      onTap: onTap,
      excludeSemantics: true,
      child: pill,
    );
  }
}

/// Opens an in-place permission mode sheet for one Hive member/seat.
///
/// When [onApply] is provided (live room member), awaits [onApply] with a busy
/// spinner, shows an inline error inside the sheet on failure, and auto-closes
/// with the picked mode on success. When [onApply] is null (pre-room setup),
/// pops immediately with the picked mode after any bypass risk confirmation.
Future<String?> showHiveSeatModeSheet(
  BuildContext context, {
  required String agentId,
  required String name,
  required String? currentMode,
  bool syntheticBypass = false,
  Future<void> Function(String mode)? onApply,
}) => showAppSheet<String>(
  context,
  isScrollControlled: true,
  builder: (_) => _HiveSeatModeSheet(
    agentId: agentId,
    name: name,
    currentMode: currentMode,
    syntheticBypass: syntheticBypass,
    onApply: onApply,
  ),
);

class _HiveSeatModeSheet extends StatefulWidget {
  const _HiveSeatModeSheet({
    required this.agentId,
    required this.name,
    required this.currentMode,
    required this.syntheticBypass,
    required this.onApply,
  });

  final String agentId;
  final String name;
  final String? currentMode;
  final bool syntheticBypass;
  final Future<void> Function(String mode)? onApply;

  @override
  State<_HiveSeatModeSheet> createState() => _HiveSeatModeSheetState();
}

class _HiveSeatModeSheetState extends State<_HiveSeatModeSheet> {
  String? _picking;
  String? _error;

  String _effectiveCurrent(List<AgentOption> options) {
    final current = widget.currentMode;
    if (current != null && options.any((o) => o.id == current)) return current;
    return hiveDefaultModeFor(widget.agentId);
  }

  Future<void> _select(String mode, String current) async {
    if (_picking != null) return;
    if (mode == current) {
      Navigator.of(context).pop();
      return;
    }
    if (agentModeIsBypass(mode) && !await confirmRisk(context, RiskNotices.fullAccess)) return;
    if (!mounted) return;
    final apply = widget.onApply;
    if (apply == null) {
      Feel.tick();
      Navigator.of(context).pop(mode);
      return;
    }
    Feel.tick();
    setState(() {
      _picking = mode;
      _error = null;
    });
    try {
      await apply(mode);
      if (!mounted) return;
      Navigator.of(context).pop(mode);
    } catch (error) {
      if (!mounted) return;
      final message = error is DshException ? error.message : '$error';
      setState(() {
        _picking = null;
        _error = message.trim().isEmpty ? context.l10n.hiveAskFailed : message.trim();
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final dsh = DshColors.of(context);
    final options = hiveModeOptionsFor(l10n, widget.agentId);
    final current = _picking ?? _effectiveCurrent(options);

    Widget busyGlyph() => AppMotion.fluid(context)
        ? QuietArc(size: 18, color: theme.colorScheme.primary)
        : SizedBox.square(
            dimension: 18,
            child: CircularProgressIndicator(strokeWidth: 2, color: theme.colorScheme.primary),
          );

    return SafeArea(
      top: false,
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SheetTitleBar(l10n.hiveSeatModeTitle(widget.name)),
            if (_error case final error?)
              Padding(
                padding: const EdgeInsets.fromLTRB(kSheetGutter, 0, kSheetGutter, 10),
                child: DecoratedBox(
                  key: const ValueKey('hive-seat-mode-error'),
                  decoration: BoxDecoration(
                    color: dsh.danger.withValues(alpha: 0.10),
                    borderRadius: AppShape.radiusSm,
                  ),
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      spacing: 8,
                      children: [
                        Padding(
                          padding: const EdgeInsets.only(top: 1),
                          child: Icon(AppIcons.error, size: 15, color: dsh.danger),
                        ),
                        Expanded(
                          child: Text(
                            error,
                            style: theme.textTheme.bodySmall?.copyWith(color: dsh.danger, height: 1.35),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            SheetGroup(
              children: [
                for (final option in options)
                  Semantics(
                    selected: option.id == current,
                    inMutuallyExclusiveGroup: true,
                    child: ListPageRow(
                      title: option.label,
                      subtitle: agentModeSubtitle(l10n, widget.agentId, option),
                      subtitleMaxLines: 2,
                      onTap: _picking == null ? () => unawaited(_select(option.id, _effectiveCurrent(options))) : null,
                      trailing: _picking == option.id
                          ? busyGlyph()
                          : option.id == current
                          ? Icon(AppIcons.selected, size: 22, color: theme.colorScheme.primary)
                          : agentModeIsBypass(option.id)
                          ? Icon(AppIcons.permissionRisky, size: 18, color: dsh.warning)
                          : const SizedBox.square(dimension: 22),
                    ),
                  ),
              ],
            ),
            if (widget.syntheticBypass)
              Padding(
                padding: const EdgeInsets.fromLTRB(kSheetGutter, 10, kSheetGutter, 0),
                child: Text(
                  l10n.agentControlModeSyntheticNote,
                  key: const ValueKey('hive-seat-mode-synthetic-note'),
                  textAlign: TextAlign.center,
                  style: theme.textTheme.bodySmall?.copyWith(color: dsh.textTertiary),
                ),
              ),
            const SizedBox(height: 16),
          ],
        ),
      ),
    );
  }
}
