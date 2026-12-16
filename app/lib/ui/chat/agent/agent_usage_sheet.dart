// An external agent's 用量, from the ＋ panel, a limit bar or /context:
// DSH's usage sheet with what the agent reports.
//
// ```
//                    ───
//   用量                                   (×)
//     上下文
//   ╭──────────────────────────────────╮
//   │ 34%                  68K / 200K │
//   │ ▰▰▰▰▰▰▱▱▱▱▱▱▱▱▱▱▱▱▱▱▱▱▱▱▱▱▱▱▱▱▱▱ │
//   │ 系统提示词                    3K │
//   │ 消息                        52K │
//   │ ⊞ 压缩上下文                      │
//   ╰──────────────────────────────────╯
//     用量限制
//   ╭ 5 小时          86% · 重置于 18:00 ╮
//   ╰ ▰▰▰▰▰▰▰▰▰▰▰▰▰▰▰▰▰▰▰▰▰▰▰▰▰▰▱▱▱▱▱ ╯
//   ╭ 本会话花费                   $0.42 ╮
// ```

import 'dart:async';
import 'dart:math' as math;

import 'package:dsh_client/dsh_client.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../feel/feel.dart';
import '../../../l10n/l10n.dart';
import '../../../state/agent_backend_state.dart';
import '../../common/app_dialog.dart';
import '../../common/app_sheet.dart';
import '../../common/expand_reveal.dart';
import '../../common/sheet_title_bar.dart';
import '../../common/smooth_size.dart';
import '../../features/feature_format.dart' show formatWhen;
import '../../providers/provider_widgets.dart' show FormSmallButton;
import '../../settings/settings_widgets.dart' show InfoRow, SettingsTile;
import '../../theme/app_icons.dart';
import '../../theme/theme.dart';
import '../usage_sheet.dart' show UsageBar, UsageFigure, contextTone, formatPercent, formatTokens;

/// A rate-limit window's name: 「5 小时」「7 天 · Opus」; unknown ones as sent.
String agentRateWindowLabel(L10n l10n, String name) => switch (name) {
  'five_hour' => l10n.agentControlWindowFiveHour,
  'seven_day' => l10n.agentControlWindowWeekly,
  'seven_day_opus' => l10n.agentControlWindowWeeklyOpus,
  'seven_day_sonnet' => l10n.agentControlWindowWeeklySonnet,
  _ => name,
};

/// `$0.42`; under a cent `<$0.01`.
String agentMoney(({double amount, String currency}) cost) {
  final symbol = switch (cost.currency) {
    'USD' => r'$',
    'CNY' => '¥',
    'EUR' => '€',
    final code => '$code ',
  };
  if (cost.amount > 0 && cost.amount < 0.01) return '<${symbol}0.01';
  return '$symbol${cost.amount.toStringAsFixed(2)}';
}

/// Claude's context categories in the reader's language; others as sent.
String agentContextCategory(L10n l10n, String name) {
  const suffix = ' (deferred)';
  final deferred = name.endsWith(suffix);
  final base = deferred ? name.substring(0, name.length - suffix.length) : name;
  final label = switch (base) {
    'System prompt' => l10n.agentContextSystemPrompt,
    'System tools' => l10n.agentContextSystemTools,
    'MCP tools' => l10n.agentContextMcpTools,
    'Custom agents' => l10n.agentContextCustomAgents,
    'Memory files' => l10n.agentContextMemoryFiles,
    'Skills' => l10n.agentContextSkills,
    'Messages' => l10n.agentContextMessages,
    'Autocompact buffer' => l10n.agentContextAutocompact,
    'Free space' => l10n.agentContextFree,
    _ => null,
  };
  if (label == null) return name;
  return deferred ? l10n.agentContextDeferred(label) : label;
}

Future<void> showAgentUsageSheet(BuildContext context) => showAppSheet<void>(
  context,
  isScrollControlled: true,
  builder: (sheet) => SafeArea(
    top: false,
    child: SingleChildScrollView(
      padding: const EdgeInsets.only(bottom: 20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          SheetTitleBar(sheet.l10n.activityUsage),
          AgentUsageBody(inset: SheetTitleBar.inset, onCompacting: () => Navigator.of(sheet).pop()),
        ],
      ),
    ),
  ),
);

/// 上下文, 用量限制 and what the session has cost: the usage sheet's body, and
/// 用量 in the conversation's detail.
class AgentUsageBody extends ConsumerStatefulWidget {
  const AgentUsageBody({super.key, required this.inset, this.onCompacting});

  /// The cards' side inset.
  final double inset;

  /// Compaction was confirmed and is starting.
  final VoidCallback? onCompacting;

  @override
  ConsumerState<AgentUsageBody> createState() => _AgentUsageBodyState();
}

class _AgentUsageBodyState extends ConsumerState<AgentUsageBody> {
  EdgeInsets get _margin => EdgeInsets.symmetric(horizontal: widget.inset);

  late final AgentChatController _controller = ref.read(agentChatProvider.notifier);

  /// What fills the context, read as the sheet opens and again as a turn ends:
  /// the figure above it moves with every response, the parts with this.
  AgentContextUsage? _usage;

  @override
  void initState() {
    super.initState();
    unawaited(_readUsage());
  }

  Future<void> _readUsage() async {
    final usage = await _controller.contextUsage();
    if (mounted && usage != null) setState(() => _usage = usage);
  }

  Future<void> _compact() async {
    final l10n = context.l10n;
    final ok = await showAppDialog<bool>(
      context: context,
      builder: (dialog) => AlertDialog(
        title: Text(l10n.agentControlCompactTitle),
        content: Text(l10n.agentControlCompactBody),
        actions: [
          TextButton(onPressed: () => Navigator.pop(dialog, false), child: Text(l10n.commonCancel)),
          FilledButton(onPressed: () => Navigator.pop(dialog, true), child: Text(l10n.agentControlCompactConfirm)),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    Feel.tick();
    widget.onCompacting?.call();
    unawaited(_controller.compact());
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    ref.listen(agentChatProvider.select((v) => (v.session?.key, v.running, v.transcript.compacting != null, v.model)), (
      _,
      now,
    ) {
      if (!now.$2 && !now.$3) unawaited(_readUsage());
    });
    final view = ref.watch(agentChatProvider);
    final transcript = view.transcript;
    final compacting = transcript.compacting != null;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        SheetSectionLabel(l10n.activityUsageContext, inset: widget.inset),
        SheetGroup(
          margin: _margin,
          children: [
            _ContextCard(
              used: transcript.contextUsed ?? _usage?.used,
              max: transcript.contextMax ?? _usage?.max,
              categories: _usage?.categories ?? const [],
              detail: _usage,
            ),
            if (view.capabilities.compact)
              SettingsTile(
                icon: AppIcons.compact,
                tinted: false,
                title: l10n.agentControlCompact,
                subtitle: compacting ? l10n.agentControlCompacting : l10n.agentControlCompactHint,
                chevron: false,
                onTap: compacting ? null : () => unawaited(_compact()),
              ),
          ],
        ),
        if (transcript.rateLimits.isNotEmpty) ...[
          const SizedBox(height: 16),
          SheetSectionLabel(l10n.agentControlLimits, inset: widget.inset),
          SheetGroup(
            margin: _margin,
            children: [for (final window in transcript.rateLimits) _LimitRow(window: window)],
          ),
        ],
        if (transcript.cost case final cost?) ...[
          const SizedBox(height: 16),
          SheetGroup(
            margin: _margin,
            children: [InfoRow(label: l10n.agentControlCost, value: agentMoney(cost))],
          ),
        ],
      ],
    );
  }
}

/// 「34%      68K / 200K」, the bar, then what fills it when the backend can
/// tell.
class _ContextCard extends StatelessWidget {
  const _ContextCard({required this.used, required this.max, required this.categories, this.detail});

  final int? used;
  final int? max;
  final List<({String name, int tokens})> categories;

  /// What each part is made of, where the agent itemizes it.
  final AgentContextUsage? detail;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final dsh = DshColors.of(context);
    final (used, max) = (this.used, this.max);
    final small = theme.textTheme.bodySmall!;
    if (used == null || max == null || max <= 0) {
      return Padding(
        padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
        child: Text(l10n.activityUsageWaiting, style: theme.textTheme.bodyMedium?.copyWith(color: dsh.textTertiary)),
      );
    }
    final fraction = (used / max).clamp(0.0, 1.0);
    final parts = [
      for (final c in categories)
        if (c.tokens > 0) c,
    ];
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.baseline,
            textBaseline: TextBaseline.alphabetic,
            children: [
              UsageFigure(
                formatPercent(fraction),
                style: theme.textTheme.headlineMedium!.copyWith(fontWeight: FontWeight.w500, height: 1.2),
                color: fraction >= 0.6 ? contextTone(context, fraction) : scheme.onSurface,
              ),
              const Spacer(),
              Text(
                '${formatTokens(used)} / ${formatTokens(max)}',
                style: AppType.tabular(small.copyWith(color: scheme.onSurfaceVariant)),
              ),
            ],
          ),
          const SizedBox(height: 10),
          UsageBar(fraction: fraction, color: contextTone(context, fraction)),
          SmoothSize(
            duration: AppMotion.of(context, AppMotion.standard),
            curve: AppMotion.std,
            alignment: Alignment.topCenter,
            child: parts.isEmpty
                ? const SizedBox(width: double.infinity)
                : Padding(
                    padding: const EdgeInsets.only(top: 10),
                    child: Column(
                      children: [
                        for (final part in parts)
                          Padding(
                            padding: const EdgeInsets.symmetric(vertical: 2),
                            child: Row(
                              children: [
                                Expanded(
                                  child: Text(
                                    agentContextCategory(l10n, part.name),
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: small.copyWith(color: scheme.onSurfaceVariant),
                                  ),
                                ),
                                const SizedBox(width: 12),
                                Text(
                                  formatTokens(part.tokens),
                                  style: AppType.tabular(small.copyWith(color: dsh.textTertiary)),
                                ),
                              ],
                            ),
                          ),
                      ],
                    ),
                  ),
          ),
          if (detail case final detail?) _ContextDetail(detail),
        ],
      ),
    );
  }
}

/// A file with the folder it is in: 「dsh-app/CLAUDE.md」, as several share a name.
String _shortPath(String path) {
  final parts = path.split(RegExp(r'[/\\]')).where((part) => part.isNotEmpty).toList();
  return parts.skip(math.max(0, parts.length - 2)).join('/');
}

/// 「明细」: the instruction files, skills, tools and prompt sections in the
/// context, each group largest first; folded until asked for.
class _ContextDetail extends StatefulWidget {
  const _ContextDetail(this.usage);

  final AgentContextUsage usage;

  @override
  State<_ContextDetail> createState() => _ContextDetailState();
}

class _ContextDetailState extends State<_ContextDetail> {
  /// Rows a group shows; the rest are summed up in one.
  static const _shown = 12;

  var _open = false;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final dsh = DshColors.of(context);
    final small = theme.textTheme.bodySmall!;
    final usage = widget.usage;
    final groups = [
      (l10n.agentContextMemoryFiles, [for (final f in usage.files) (_shortPath(f.path), f.tokens)]),
      (l10n.agentContextSkills, [for (final s in usage.skills) (s.name, s.tokens)]),
      (
        l10n.agentContextTools,
        [for (final t in usage.tools) (t.server == null ? t.name : '${t.server} · ${t.name}', t.tokens)],
      ),
      (l10n.agentContextSystemPrompt, [for (final s in usage.sections) (s.name, s.tokens)]),
    ].where((group) => group.$2.isNotEmpty).toList();
    if (groups.isEmpty) return const SizedBox.shrink();
    Widget row(String name, int tokens) => Padding(
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: Row(
        children: [
          Expanded(
            child: Text(
              name,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: small.copyWith(color: theme.colorScheme.onSurfaceVariant),
            ),
          ),
          const SizedBox(width: 12),
          Text(formatTokens(tokens), style: AppType.tabular(small.copyWith(color: dsh.textTertiary))),
        ],
      ),
    );
    List<Widget> rowsOf(List<(String, int)> rows) {
      final sorted = [...rows]..sort((a, b) => b.$2.compareTo(a.$2));
      final rest = sorted.skip(_shown);
      return [
        for (final (label, tokens) in sorted.take(_shown)) row(label, tokens),
        if (rest.isNotEmpty) row(l10n.agentContextMore(rest.length), rest.fold(0, (sum, each) => sum + each.$2)),
      ];
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Align(
          alignment: AlignmentDirectional.centerStart,
          child: Transform.translate(
            // The button's own inset lines up with the rows above.
            offset: const Offset(-8, 0),
            child: FormSmallButton(
              label: _open ? l10n.commonCollapse : l10n.agentContextDetail,
              onPressed: () {
                Feel.tick();
                setState(() => _open = !_open);
              },
            ),
          ),
        ),
        ExpandReveal(
          open: _open,
          duration: AppMotion.standard,
          curve: AppMotion.std,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (final (name, rows) in groups) ...[
                Padding(
                  padding: const EdgeInsets.only(top: 8, bottom: 2),
                  child: Text(name, style: theme.textTheme.labelMedium?.copyWith(color: dsh.textTertiary)),
                ),
                ...rowsOf(rows),
              ],
            ],
          ),
        ),
      ],
    );
  }
}

/// 「5 小时            86% · 重置于 今天 18:00」 over a thin bar; from 80% on
/// the bar and the figure turn the warning tone.
class _LimitRow extends StatelessWidget {
  const _LimitRow({required this.window});

  final AgentRateWindow window;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final dsh = DshColors.of(context);
    final used = window.utilization.clamp(0.0, 1.0);
    final high = used >= 0.8;
    final detail = [
      formatPercent(used),
      if (window.resetsAt case final at?) l10n.agentControlLimitResets(formatWhen(at)),
    ].join(' · ');
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.baseline,
            textBaseline: TextBaseline.alphabetic,
            children: [
              Expanded(
                child: Text(
                  agentRateWindowLabel(l10n, window.name),
                  style: theme.textTheme.bodyMedium?.copyWith(color: theme.colorScheme.onSurface),
                ),
              ),
              const SizedBox(width: 12),
              Text(
                detail,
                style: AppType.tabular(
                  theme.textTheme.bodySmall!.copyWith(color: high ? dsh.warning : theme.colorScheme.onSurfaceVariant),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          UsageBar(fraction: used, color: high ? dsh.warning : theme.colorScheme.primary),
        ],
      ),
    );
  }
}
