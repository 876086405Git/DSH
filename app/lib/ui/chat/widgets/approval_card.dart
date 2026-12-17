// SPDX-FileCopyrightText: 2026 CikeSeven
// SPDX-License-Identifier: MIT
// See THIRD_PARTY_NOTICES.md.
// Layout after DSH Web's ApprovalPanel (warning hairline, warning strip, title,
// monospace command, right-aligned buttons).

import 'package:dsh_client/dsh_client.dart';
import 'package:flutter/material.dart';

import '../../../feel/feel.dart';
import '../../../l10n/host_text.dart';
import '../../../l10n/l10n.dart';
import '../../common/fluid_bits.dart';
import '../../common/risk_notice.dart';
import '../../theme/app_icons.dart';
import '../../theme/theme.dart';
import '../tool_view.dart';
import 'chat_card.dart';

typedef ApprovalResponder = Future<void> Function(ApprovalRequest request, ApprovalDecision decision);

/// "本对话都允许":允许这一次,并让本对话之后的审批都自动放行。
typedef ApprovalAllowAll = Future<void> Function(ApprovalRequest request);

/// 外部 Agent 的"本对话全部放行":切到 bypass/full-access 并返回失败原因(成功为 null)。
typedef ApprovalAllowForSession = Future<String?> Function(ApprovalRequest request);

final _allowAlwaysPrefix = RegExp(
  r'^(?:always\s+allow|allow\s+always|always|总是允许|始终允许)[\s:：·\-]*',
  caseSensitive: false,
);

/// Formats a backend `allow-always` option label honestly: strips redundant
/// generic prefixes and surfaces the narrow rule scope (`允许此类 · git status`),
/// falling back to concise `允许此类` when the backend sent only a generic label.
String formatAllowAlwaysLabel(L10n l10n, String? rawLabel) {
  final trimmed = rawLabel?.trim() ?? '';
  if (trimmed.isEmpty) return l10n.chatAllowSimilar;
  final scope = trimmed.replaceFirst(_allowAlwaysPrefix, '').trim();
  if (scope.isEmpty) return l10n.chatAllowSimilar;
  return l10n.chatAllowSimilarRule(scope);
}

/// 审批卡:**屏幕上最显眼的东西,但不靠大红色**。
///
/// 本机没有 bash 沙箱,审批是最后一道闸。外壳与标题行是 [ChatCard] 的
/// 「警示」语气:警示色盾牌 + 1px 警示细线,标题直接问「允许运行这条命令？」。
///
/// ```
/// ┌──────────────────────────────────┐
/// │ ⛉ 允许运行这条命令？             │
/// │   运行登录相关测试               │  说明(次级)
/// │ ┌──────────────────────────────┐ │
/// │ │ $ flutter test test/auth     │ │  命令井
/// │ └──────────────────────────────┘ │
/// │   沙箱外运行:需要联网            │  理由(三级)
/// │ [    拒绝    ]  [   允许本次   ] │  等宽两键,主色只给"允许本次"
/// │           本对话都允许           │  更宽的授权降为文字按钮,避免误触
/// └──────────────────────────────────┘
/// ```
class ApprovalCard extends StatefulWidget {
  const ApprovalCard({
    super.key,
    required this.request,
    required this.onRespond,
    this.onAllowAll,
    this.onAllowAlways,
    this.onAllowForSession,
    this.view,
    this.onRiskRouteChanged,
  });

  final ApprovalRequest request;
  final ApprovalResponder onRespond;

  /// DSH 原生对话的"本对话都允许";null 时不显示。
  final ApprovalAllowAll? onAllowAll;

  /// 外部 Agent 后端提供的窄范围"允许此类";仅在 `request.offersAllowAlways` 为真时显示。
  final ApprovalAllowAll? onAllowAlways;

  /// 外部 Agent 的"本对话全部放行";触发风险确认后切至放行模式。
  final ApprovalAllowForSession? onAllowForSession;
  final ValueChanged<ModalRoute<Object?>>? onRiskRouteChanged;

  /// 对应的工具调用(有的话用它的命令 / 路径做正文)。
  final ToolView? view;

  @override
  State<ApprovalCard> createState() => _ApprovalCardState();
}

enum _ApprovalBusy { reject, allowOnce, allowAlways, allowForSession }

class _ApprovalCardState extends State<ApprovalCard> {
  _ApprovalBusy? _busy;

  Future<void> _respond(ApprovalDecision decision) async {
    if (_busy != null) return;
    Feel.tap();
    setState(() => _busy = decision == ApprovalDecision.reject ? _ApprovalBusy.reject : _ApprovalBusy.allowOnce);
    await widget.onRespond(widget.request, decision);
    // 成功时卡片会随 HostRequestCancelled 消失;失败时恢复可点。
    if (mounted) setState(() => _busy = null);
  }

  Future<void> _allowAll() async {
    final allowAll = widget.onAllowAll;
    if (_busy != null || allowAll == null) return;
    Feel.tap();
    // The whole conversation stops asking: said once, then trusted.
    if (!await confirmRisk(context, RiskNotices.allowForChat, onRouteChanged: widget.onRiskRouteChanged) || !mounted) {
      return;
    }
    setState(() => _busy = _ApprovalBusy.allowOnce);
    await allowAll(widget.request);
    if (mounted) setState(() => _busy = null);
  }

  Future<void> _allowAlways() async {
    final allowAlways = widget.onAllowAlways;
    if (_busy != null || allowAlways == null || !widget.request.offersAllowAlways) return;
    Feel.tap();
    setState(() => _busy = _ApprovalBusy.allowAlways);
    await allowAlways(widget.request);
    if (mounted) setState(() => _busy = null);
  }

  Future<void> _allowForSession() async {
    final allowForSession = widget.onAllowForSession;
    if (_busy != null || allowForSession == null) return;
    Feel.tap();
    if (!await confirmRisk(context, RiskNotices.allowForChat, onRouteChanged: widget.onRiskRouteChanged) || !mounted) {
      return;
    }
    setState(() => _busy = _ApprovalBusy.allowForSession);
    final error = await allowForSession(widget.request);
    if (!mounted) return;
    setState(() => _busy = null);
    if (error != null && error.trim().isNotEmpty) {
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(content: Text(error.trim())));
    }
  }

  String get _title {
    final name = widget.view?.name ?? widget.request.toolName;
    return switch (name) {
      'bash' || 'pwsh' => appL10n.chatApproveCommand,
      'write' => appL10n.chatApproveWrite,
      'edit' || 'str_replace_editor' => appL10n.chatApproveEdit,
      'web_fetch' => appL10n.chatApproveWebpage,
      'web_search' => appL10n.chatApproveSearch,
      _ => appL10n.chatApproveTool(name),
    };
  }

  String? _reason(String locale) =>
      localizedHostText(widget.request.displayReason, locale: locale, fallback: widget.request.reason);

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final dsh = DshColors.of(context);
    final view = widget.view;
    final code = view?.command ?? (view?.path == null ? null : view!.path);
    final description = view?.arg('description')?.trim();
    final reason = _reason(l10n.localeName);
    const button = Size(0, 44);

    return ChatCard(
      icon: AppIcons.approval,
      title: _title,
      tone: ChatCardTone.attention,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(ChatCard.inset, 0, ChatCard.inset, ChatCard.inset),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (description != null && description.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(bottom: 4),
                  child: Text(description, style: theme.textTheme.bodyMedium?.copyWith(color: colors.onSurfaceVariant)),
                ),
              if (code != null && code.trim().isNotEmpty) ...[
                const SizedBox(height: 8),
                _CommandWell(text: code.trim(), isCommand: view?.command != null),
              ],
              if (reason != null) ...[
                const SizedBox(height: 8),
                Text(
                  reason,
                  maxLines: 3,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodySmall?.copyWith(color: dsh.textTertiary),
                ),
              ],
              const SizedBox(height: 16),
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton(
                      onPressed: _busy == null ? () => _respond(ApprovalDecision.reject) : null,
                      style: OutlinedButton.styleFrom(
                        minimumSize: button,
                        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                        side: BorderSide(color: colors.outline.withValues(alpha: 0.5)),
                      ),
                      child: _BusySwap(busy: _busy == _ApprovalBusy.reject, child: Text(l10n.chatDecline)),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: FilledButton(
                      onPressed: _busy == null ? () => _respond(ApprovalDecision.allowOnce) : null,
                      style: FilledButton.styleFrom(
                        minimumSize: button,
                        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      ),
                      child: _BusySwap(
                        busy: _busy == _ApprovalBusy.allowOnce,
                        color: colors.onPrimary,
                        child: Text(l10n.chatAllowOnce),
                      ),
                    ),
                  ),
                ],
              ),
              if (widget.onAllowAlways != null && widget.request.offersAllowAlways) ...[
                const SizedBox(height: 8),
                Tooltip(
                  message: widget.request.allowAlwaysLabel ?? '',
                  child: FilledButton.tonal(
                    key: const ValueKey('approval-allow-always'),
                    onPressed: _busy == null ? _allowAlways : null,
                    style: FilledButton.styleFrom(
                      minimumSize: const Size(double.infinity, 40),
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      padding: const EdgeInsets.symmetric(horizontal: 14),
                    ),
                    child: _BusySwap(
                      busy: _busy == _ApprovalBusy.allowAlways,
                      color: colors.onSecondaryContainer,
                      child: Text(
                        formatAllowAlwaysLabel(l10n, widget.request.allowAlwaysLabel),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ),
                ),
              ],
              if (widget.onAllowForSession != null)
                Padding(
                  padding: const EdgeInsets.only(top: 4),
                  child: Center(
                    child: TextButton(
                      key: const ValueKey('approval-allow-session'),
                      onPressed: _busy == null ? _allowForSession : null,
                      style: TextButton.styleFrom(
                        foregroundColor: dsh.warning,
                        minimumSize: const Size(0, 40),
                        padding: const EdgeInsets.symmetric(horizontal: 16),
                        textStyle: theme.textTheme.labelMedium?.copyWith(fontSize: 13),
                      ),
                      child: _BusySwap(
                        busy: _busy == _ApprovalBusy.allowForSession,
                        color: dsh.warning,
                        child: Text(l10n.chatAllowSessionBypass),
                      ),
                    ),
                  ),
                )
              else if (widget.onAllowAll != null)
                Padding(
                  padding: const EdgeInsets.only(top: 4),
                  child: Center(
                    child: TextButton(
                      onPressed: _busy == null ? _allowAll : null,
                      style: TextButton.styleFrom(
                        foregroundColor: colors.onSurfaceVariant,
                        minimumSize: const Size(0, 40),
                        padding: const EdgeInsets.symmetric(horizontal: 16),
                        textStyle: theme.textTheme.labelMedium?.copyWith(fontSize: 13),
                      ),
                      child: Text(l10n.chatAllowForChat),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ],
    );
  }
}

class _CommandWell extends StatelessWidget {
  const _CommandWell({required this.text, required this.isCommand});

  final String text;
  final bool isCommand;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final dsh = DshColors.of(context);
    final guardedWallpaper = DshSurfaces.maybeOf(context)?.wallpaperGuarded ?? false;
    final dark = theme.brightness == Brightness.dark;
    final style = AppType.mono(color: dsh.codeWellFg);
    return DecoratedBox(
      decoration: ShapeDecoration(
        color: guardedWallpaper ? colors.onSurface.withValues(alpha: 0.045) : dsh.codeWellBg,
        shape: RoundedSuperellipseBorder(
          borderRadius: AppShape.radiusSm,
          side: BorderSide(
            color: guardedWallpaper ? colors.onSurface.withValues(alpha: dark ? 0.12 : 0.10) : dsh.codeWellBorder,
            width: 0.5,
          ),
        ),
      ),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxHeight: 148),
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
          child: SizedBox(
            width: double.infinity,
            child: SelectableText.rich(
              TextSpan(
                children: [
                  if (isCommand)
                    TextSpan(
                      text: r'$ ',
                      style: style.copyWith(color: dsh.lineNumberFg),
                    ),
                  TextSpan(text: displayPathIfPath(text, isCommand)),
                ],
              ),
              style: style,
            ),
          ),
        ),
      ),
    );
  }

  static String displayPathIfPath(String text, bool isCommand) => isCommand ? text : displayPath(text);
}

/// 按钮文字与小环交叉淡变(按钮宽度不跟着跳)。
class _BusySwap extends StatelessWidget {
  const _BusySwap({required this.busy, required this.child, this.color});

  final bool busy;
  final Widget child;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    return AnimatedSwitcher(
      duration: AppMotion.of(context, AppMotion.quick),
      child: busy
          ? AppMotion.fluid(context)
                ? QuietArc(key: const ValueKey('busy'), size: 16, color: color ?? Theme.of(context).colorScheme.primary)
                : SizedBox.square(
                    key: const ValueKey('busy'),
                    dimension: 16,
                    child: CircularProgressIndicator(strokeWidth: 2, color: color),
                  )
          : KeyedSubtree(key: const ValueKey('idle'), child: child),
    );
  }
}
