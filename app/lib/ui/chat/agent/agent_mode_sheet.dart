// An external agent's permission mode: the capsule above the composer (beside
// the run strip while a turn runs) and the sheet it opens, DSH's 「本对话的权限」.
//
// ```
//                    ───
//   权限模式                               (×)
//   ╭──────────────────────────────────╮
//   │ 默认                           ✓ │
//   │ 改文件、跑命令前都先问你            │
//   │ 计划模式                          │
//   │ 只读，先拿出方案，你同意后再动手      │
//   │ 跳过权限确认                     ⚠ │
//   ╰──────────────────────────────────╯
//          新对话默认：默认
//          设为新对话默认 ›
// ```

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../feel/feel.dart';
import '../../../l10n/l10n.dart';
import '../../../state/agent_backend_state.dart';
import '../../../state/agent_settings_state.dart';
import '../../common/app_sheet.dart';
import '../../common/list_page_row.dart';
import '../../common/risk_notice.dart';
import '../../common/sheet_title_bar.dart';
import '../../common/smooth_size.dart';
import '../../theme/app_icons.dart';
import '../../theme/theme.dart';
import '../widgets/permission_pill.dart' show StripRiskChip;

/// The modes that skip approvals: DSH's 「完全权限」 tone, asked before.
bool agentModeRisky(String mode) => const {'bypassPermissions', 'full-access', 'danger-full-access'}.contains(mode);

/// What a mode does, for Claude's and Codex's own modes when the backend
/// sent no description.
String? agentModeHint(L10n l10n, String backend, String mode) => switch ((backend, mode)) {
  ('claude', 'default') => l10n.agentControlModeDefault,
  ('claude', 'acceptEdits') => l10n.agentControlModeAcceptEdits,
  ('claude', 'plan') => l10n.agentControlModePlan,
  ('claude', 'auto') => l10n.agentControlModeAuto,
  ('claude', 'dontAsk') => l10n.agentControlModeDontAsk,
  ('claude', 'bypassPermissions') => l10n.agentControlModeBypass,
  ('codex', 'read-only') => l10n.agentControlModeReadOnly,
  ('codex', 'auto') => l10n.agentControlModeWorkspace,
  ('codex', 'full-access' || 'danger-full-access') => l10n.agentControlModeFullAccess,
  ('codex', 'plan') => l10n.agentControlModeCodexPlan,
  ('codex', 'custom') => l10n.agentControlModeCustom,
  ('acp:agy', 'default') => l10n.agentControlModeAgyDefault,
  ('acp:agy', 'accept-edits') => l10n.agentControlModeAcceptEdits,
  ('acp:agy', 'auto') => l10n.agentControlModeAgyAuto,
  ('acp:agy', 'plan') => l10n.agentControlModePlan,
  ('acp:agy', 'bypassPermissions') => l10n.agentControlModeBypass,
  _ => null,
};

/// The capsule shows only off the default (plan, auto-accept, full access),
/// as DSH's pill does. Codex's default is `auto`; Claude's `auto` is not.
bool agentShowsMode(AgentChatView view) {
  final mode = view.mode;
  if (view.capabilities.modes.isEmpty || mode == null || mode == 'default') return false;
  return mode != 'auto' || view.backendId == 'claude';
}

/// The permission mode above the composer: 「⛨ 计划模式 ›」, as high as DSH's
/// permission pill. Plan mode reads in the accent; the modes that skip
/// approvals wear the warning tone of DSH's 「⚠ 完全权限 ›」.
class AgentModeCapsule extends StatelessWidget {
  const AgentModeCapsule({super.key, required this.view});

  final AgentChatView view;

  static const height = 34.0;

  @override
  Widget build(BuildContext context) {
    final option = view.capabilities.modes.where((o) => o.id == view.mode).firstOrNull;
    if (option == null) return const SizedBox.shrink();
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final dsh = DshColors.of(context);
    final risky = agentModeRisky(option.id);
    final (icon, glyph, text, chevron) = risky
        ? (AppIcons.permissionRisky, dsh.onWarningContainer, dsh.onWarningContainer, dsh.onWarningContainer)
        : option.id == 'plan'
        ? (AppIcons.planMode, scheme.primary, scheme.primary, dsh.textTertiary)
        : (AppIcons.permissions, scheme.onSurfaceVariant, scheme.onSurface, dsh.textTertiary);
    void open() => unawaited(showAgentModeSheet(context));
    final content = SizedBox(
      height: height,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 10),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 16, color: glyph),
            const SizedBox(width: 6),
            Flexible(
              child: Text(
                option.label,
                maxLines: 1,
                softWrap: false,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.labelMedium?.copyWith(color: text),
              ),
            ),
            const SizedBox(width: 4),
            SizedBox.square(dimension: 16, child: Icon(AppIcons.disclosure, size: 14, color: chevron)),
          ],
        ),
      ),
    );
    final capsule = risky
        ? Material(
            color: Color.alphaBlend(dsh.warningContainer.withValues(alpha: 0.94), scheme.surface),
            shape: StadiumBorder(side: BorderSide(color: dsh.warning.withValues(alpha: 0.35), width: 0.5)),
            clipBehavior: Clip.antiAlias,
            child: InkWell(onTap: open, child: content),
          )
        : GlassSurface(tier: GlassTier.chrome, stadium: true, onTap: open, child: content);
    return Semantics(
      button: true,
      label: l10n.agentControlModeSemantics(option.label),
      onTap: open,
      excludeSemantics: true,
      child: SmoothSize(
        duration: AppMotion.of(context, AppMotion.standard),
        curve: AppMotion.std,
        alignment: Alignment.centerLeft,
        child: AnimatedSwitcher(
          duration: AppMotion.of(context, AppMotion.quick),
          layoutBuilder: (current, previous) =>
              Stack(alignment: Alignment.centerLeft, children: [...previous, ?current]),
          child: KeyedSubtree(key: ValueKey(option.id), child: capsule),
        ),
      ),
    );
  }
}

/// The mode right of the run strip while a turn runs, as high as it: DSH's
/// 「⚠ 完全权限」 chip for the modes that skip approvals, else the mode's glyph
/// on the strip's glass. Either opens the sheet.
class AgentModeStripChip extends StatelessWidget {
  const AgentModeStripChip({super.key, required this.view});

  final AgentChatView view;

  @override
  Widget build(BuildContext context) {
    final option = view.capabilities.modes.where((o) => o.id == view.mode).firstOrNull;
    if (option == null) return const SizedBox.shrink();
    final l10n = context.l10n;
    void open() => unawaited(showAgentModeSheet(context));
    if (agentModeRisky(option.id)) {
      return StripRiskChip(
        icon: AppIcons.permissionRisky,
        label: option.label,
        semanticsLabel: l10n.agentControlModeSemantics(option.label),
        onTap: open,
      );
    }
    final scheme = Theme.of(context).colorScheme;
    final plan = option.id == 'plan';
    return Semantics(
      button: true,
      label: l10n.agentControlModeSemantics(option.label),
      onTap: open,
      excludeSemantics: true,
      child: GlassSurface(
        tier: GlassTier.chrome,
        stadium: true,
        onTap: open,
        child: SizedBox.square(
          dimension: StripRiskChip.height,
          child: Icon(
            plan ? AppIcons.planMode : AppIcons.permissions,
            size: StripRiskChip.glyph,
            color: plan ? scheme.primary : scheme.onSurfaceVariant,
          ),
        ),
      ),
    );
  }
}

Future<void> showAgentModeSheet(BuildContext context) =>
    showAppSheet<void>(context, isScrollControlled: true, builder: (_) => const _ModeSheet());

class _ModeSheet extends ConsumerStatefulWidget {
  const _ModeSheet();

  @override
  ConsumerState<_ModeSheet> createState() => _ModeSheetState();
}

class _ModeSheetState extends ConsumerState<_ModeSheet> {
  /// Picked here and not yet switched.
  String? _picked;

  Future<void> _pick(String mode, String? current) async {
    if (_picked != null || mode == current) return;
    if (agentModeRisky(mode) && !await confirmRisk(context, RiskNotices.fullAccess)) return;
    if (!mounted) return;
    Feel.tick();
    setState(() => _picked = mode);
    await pickAgentMode(ref, mode);
    if (mounted) setState(() => _picked = null);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final dsh = DshColors.of(context);
    // Before a session: what new chats start on.
    final view = ref.watch(agentChatControlsProvider).view;
    final modes = view.capabilities.modes;
    final current = _picked ?? view.mode;
    final agent =
        ref.watch(
          agentBackendsProvider.select(
            (s) => s.value?.backends.where((b) => b.id == view.backendId).firstOrNull?.label,
          ),
        ) ??
        view.backendId;
    // What new chats start on (agent_settings_page's 新对话默认值).
    final defaults = ref.watch(agentChatDefaultsProvider(view.backendId));
    final startsOn = switch (defaults.mode) {
      final id? => modes.where((o) => o.id == id).firstOrNull?.label ?? id,
      null => l10n.agentSettingsDefaultChoice(agent),
    };
    final canDefault = current != null && current != defaults.mode && _picked == null;

    return SafeArea(
      top: false,
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SheetTitleBar(l10n.agentControlMode),
            SheetGroup(
              children: [
                for (final option in modes)
                  Semantics(
                    selected: option.id == current,
                    inMutuallyExclusiveGroup: true,
                    child: ListPageRow(
                      title: option.label,
                      subtitle: switch (option.description?.trim()) {
                        final text? when text.isNotEmpty => text,
                        _ => agentModeHint(l10n, view.backendId, option.id),
                      },
                      subtitleMaxLines: 2,
                      onTap: _picked == null ? () => unawaited(_pick(option.id, current)) : null,
                      trailing: option.id == current
                          ? Icon(AppIcons.selected, size: 22, color: theme.colorScheme.primary)
                          : agentModeRisky(option.id)
                          ? Icon(AppIcons.permissionRisky, size: 18, color: dsh.warning)
                          : const SizedBox.square(dimension: 22),
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 8),
            Text(
              l10n.nearbyNewChatDefault(startsOn),
              textAlign: TextAlign.center,
              style: theme.textTheme.bodySmall?.copyWith(color: dsh.textTertiary),
            ),
            if (canDefault)
              Center(
                child: TextButton(
                  onPressed: () {
                    Feel.tick();
                    unawaited(ref.read(agentChatDefaultsProvider(view.backendId).notifier).pick(mode: current));
                  },
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(l10n.nearbySetAsDefault),
                      const SizedBox(width: 2),
                      const Icon(AppIcons.disclosure, size: 14),
                    ],
                  ),
                ),
              ),
            const SizedBox(height: 16),
          ],
        ),
      ),
    );
  }
}
