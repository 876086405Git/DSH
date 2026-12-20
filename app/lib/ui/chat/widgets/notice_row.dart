import 'package:dsh_client/dsh_client.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../feel/feel.dart';
import '../../../l10n/l10n.dart';
import '../../../state/subscriptions_state.dart' show subscriptionLabel;
import '../../common/brief_notice.dart';
import '../../common/expand_reveal.dart';
import '../../onboarding/api_key_page.dart';
import '../../providers/providers_page.dart';
import '../../providers/subscription_sheet.dart';
import '../../theme/app_icons.dart';
import '../../theme/theme.dart';
import 'stream_row.dart';
import 'turn_failure_text.dart';

/// pi-ai's wording when a subscription's stored grant can't be refreshed
/// (revoked, expired, signed out elsewhere) or is gone from its route.
final _grantLost = RegExp(
  r'OAuth (?:refresh failed|refresh returned a token that expires too soon'
  r'|auth derivation failed) for ([\w.-]+)'
  r'|no credential for provider route "([\w.-]+)"',
);

/// The subscription (ChatGPT, Claude) whose sign-in a turn [failure] says
/// has lapsed; null for any other failure.
Subscription? lapsedSubscription(LlmFailure? failure, [String text = '']) {
  for (final source in [?failure?.message, text]) {
    final m = _grantLost.firstMatch(source);
    if (m == null) continue;
    final subscription = Subscription.fromWire(m.group(1) ?? m.group(2));
    // These pi-ai errors must not offer the official, local-only login.
    return subscription == Subscription.chatgptOfficial ? null : subscription;
  }
  return null;
}

/// A turn that failed for want of DeepSeek's own API key (pi-ai routes are the
/// 模型渠道, with keys of their own; lapsed subscriptions have their own login).
bool deepSeekKeyMissing(NoticeChatItem item) {
  final failure = item.failure;
  return item.kind == 'error' &&
      failure != null &&
      failure.code == 'MISSING_CREDENTIAL' &&
      !failure.message.startsWith('llm-pi-ai') &&
      lapsedSubscription(failure, item.text) == null;
}

/// 说明行行尾的一个键(「重试」「继续」)。
typedef NoticeAction = ({String label, VoidCallback onPressed});

/// 一轮结束时的说明行:出错 / 停止 / 重试 / 输出上限……
///
/// 和过程行同一套几何([StreamRow]):图标在 24 的图形列里居中,文字从 32 起。
/// 出错时图形是 danger 浅底的小方块、文字 danger 色;其余只是一行三级文字,
/// 不打断阅读。带错误详情的点一下,下面展开原始的错误码和消息。
class NoticeRow extends StatefulWidget {
  const NoticeRow({super.key, required this.item, this.action, this.useAccount, this.onAccount = false});

  final NoticeChatItem item;
  final NoticeAction? action;

  /// For [deepSeekKeyMissing] while the signed-in DeepSeek account can run
  /// this conversation: moves it to the account and runs the turn again.
  final VoidCallback? useAccount;

  /// For [deepSeekKeyMissing] once the conversation runs on the DeepSeek
  /// account: the key is no longer wanted, so [action] (the retry) stands.
  final bool onAccount;

  @override
  State<NoticeRow> createState() => _NoticeRowState();
}

class _NoticeRowState extends State<NoticeRow> {
  bool _expanded = false;
  NoticeChatItem get item => widget.item;

  static final _retryCount = RegExp(r'\((\d+)(?:/(\d+))?\)');

  (IconData, String) _content(Subscription? lapsed) {
    final failure = item.failure;
    switch (item.kind) {
      case 'error':
        if (lapsed != null) {
          return (AppIcons.noApiKey, appL10n.chatSubscriptionExpired(subscriptionLabel(lapsed)));
        }
        if (failure?.code == 'MISSING_CREDENTIAL') {
          if (!deepSeekKeyMissing(item)) return (AppIcons.noApiKey, appL10n.chatProviderKeyMissing);
          if (widget.onAccount) return (AppIcons.noApiKey, appL10n.chatMovedToDeepSeekAccount);
          if (widget.useAccount != null) return (AppIcons.noApiKey, appL10n.chatStillOnApiKeyChannel);
          return (AppIcons.noApiKey, appL10n.chatDeepSeekKeyMissing);
        }
        return (AppIcons.error, turnFailureText(failure?.code, message: failure?.message));
      case 'aborted':
        return (AppIcons.stopped, appL10n.commonStopped);
      case 'max-tokens':
        return (AppIcons.outputLimit, appL10n.chatOutputLimitReached);
      case 'blocked':
        return (AppIcons.blocked, appL10n.chatTurnBlocked);
      case 'interrupted':
        return (AppIcons.restart, appL10n.chatTurnEngineRestarted);
      case 'retry':
        final m = _retryCount.firstMatch(item.text);
        final text = m == null
            ? appL10n.chatRequestRetrying
            : m.group(2) == null
            ? appL10n.chatRequestRetryAttempt(int.parse(m.group(1)!))
            : appL10n.chatRequestRetryLimit(int.parse(m.group(1)!), int.parse(m.group(2)!));
        return (AppIcons.retry, text);
      default:
        return (AppIcons.info, item.text);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final dsh = DshColors.of(context);
    final isError = item.kind == 'error';
    final lapsed = isError ? lapsedSubscription(item.failure, item.text) : null;
    final (icon, text) = _content(lapsed);
    final style = StreamRow.detail(context)?.copyWith(height: 1.45, color: isError ? dsh.danger : null);

    // 一行最多一个键:登录失效、缺 Key 有自己的去处,其余用列表给的。
    final deepSeekMissing = deepSeekKeyMissing(item);
    final useAccount = widget.useAccount;
    final NoticeAction? action;
    if (lapsed != null) {
      action = (label: l10n.chatSignInAgain, onPressed: () => showSubscriptionLogin(context, lapsed));
    } else if (deepSeekMissing && widget.onAccount) {
      action = widget.action;
    } else if (deepSeekMissing && useAccount != null) {
      action = (label: l10n.chatUseDeepSeekAccount, onPressed: useAccount);
    } else if (isError && item.failure?.code == 'MISSING_CREDENTIAL') {
      action = (
        label: l10n.chatGoToSettings,
        onPressed: () => Navigator.of(context).push(
          MaterialPageRoute<void>(
            builder: (_) => deepSeekMissing ? const ApiKeyPage(onboarding: false) : const ProvidersPage(),
          ),
        ),
      );
    } else {
      action = widget.action;
    }
    final failure = item.failure;
    final details = failure == null ? null : '${failure.code}\n${failure.message}'.trim();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        StreamRowFrame(
          onTap: details == null
              ? null
              : () {
                  Feel.tick();
                  setState(() => _expanded = !_expanded);
                },
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SizedBox.square(
                dimension: StreamRow.lead,
                child: DecoratedBox(
                  // 出错时图形块是 danger 浅底(和工具图标块同形),其余不铺底。
                  decoration: ShapeDecoration(
                    color: isError ? dsh.dangerContainer : null,
                    shape: Squircle.border(StreamRow.lead * 0.32),
                  ),
                  child: Icon(
                    icon,
                    size: isError ? StreamRow.lead * 0.6 : 16,
                    color: isError ? dsh.onDangerContainer : dsh.textTertiary,
                  ),
                ),
              ),
              const SizedBox(width: StreamRow.gap),
              Expanded(
                // 文字首行与 24 的图形格竖直居中。
                child: Padding(
                  padding: const EdgeInsets.only(top: 2.5),
                  child: Text(text, style: style),
                ),
              ),
              AnimatedSwitcher(
                duration: AppMotion.of(context, AppMotion.quick),
                child: action == null
                    ? const SizedBox.shrink()
                    : Padding(
                        key: ValueKey(action.label),
                        padding: const EdgeInsets.only(left: 8),
                        child: _NoticeKey(label: action.label, onPressed: action.onPressed),
                      ),
              ),
            ],
          ),
        ),
        ExpandReveal(
          open: _expanded,
          child: Padding(
            padding: const EdgeInsets.only(left: StreamRow.indent, bottom: 8),
            child: SelectableText(details ?? '', style: StreamRow.detail(context)),
          ),
        ),
      ],
    );
  }
}

/// 行尾的键:和图形格同高(24)的胶囊。
class _NoticeKey extends StatelessWidget {
  const _NoticeKey({required this.label, required this.onPressed});

  final String label;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return SizedBox(
      height: StreamRow.lead,
      child: TextButton(
        onPressed: onPressed,
        style: TextButton.styleFrom(
          padding: const EdgeInsets.symmetric(horizontal: 10),
          minimumSize: const Size(0, StreamRow.lead),
          tapTargetSize: MaterialTapTargetSize.padded,
          visualDensity: VisualDensity.compact,
          shape: const StadiumBorder(),
          textStyle: theme.textTheme.labelLarge?.copyWith(fontSize: 13),
        ),
        child: Text(label),
      ),
    );
  }
}

/// `ChatState.error` 的行内横幅:浮在输入条上方,可关闭。
/// [info] 用于 `ChatState.notice`:提示而非失败,换成信息色和图标。
/// 带 [details] 的点一下展开原始的错误码和消息,可选中、可复制,方便反馈。
class ErrorBanner extends StatefulWidget {
  const ErrorBanner({
    super.key,
    required this.message,
    this.details,
    this.onDismiss,
    this.info = false,
    this.action,
    this.maxLines = 3,
  });

  final String message;

  /// The raw error behind [message]; null when the wording says it all.
  final String? details;
  final VoidCallback? onDismiss;
  final bool info;
  final NoticeAction? action;
  final int? maxLines;

  @override
  State<ErrorBanner> createState() => _ErrorBannerState();
}

class _ErrorBannerState extends State<ErrorBanner> with WidgetsBindingObserver {
  bool _open = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  // The keyboard coming or going changes the room the details may take.
  @override
  void didChangeMetrics() {
    if (_open && mounted) setState(() {});
  }

  /// A fifth of the height the keyboard leaves, so the controls above stay on
  /// screen in landscape with it open. Read from the view: the Scaffold above
  /// takes the keyboard out of this subtree's MediaQuery.
  double _detailsHeight() {
    final view = View.of(context);
    final room = (view.physicalSize.height - view.viewInsets.bottom) / view.devicePixelRatio;
    return (room / 5).clamp(40.0, 160.0);
  }

  @override
  void didUpdateWidget(ErrorBanner oldWidget) {
    super.didUpdateWidget(oldWidget);
    // Another error folds back up: its details are not the ones opened.
    if (widget.details != oldWidget.details) _open = false;
  }

  void _toggle() {
    Feel.tick();
    setState(() => _open = !_open);
  }

  Future<void> _copy() async {
    final messenger = ScaffoldMessenger.maybeOf(context);
    final copied = context.l10n.commonCopied;
    Feel.tap();
    await Clipboard.setData(ClipboardData(text: '${widget.message}\n${widget.details}'));
    messenger?.showBriefNotice(copied);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final dsh = DshColors.of(context);
    final info = widget.info;
    final details = widget.details;
    final container = info ? dsh.infoContainer : dsh.dangerContainer;
    final accent = info ? dsh.info : dsh.danger;
    final onContainer = info ? dsh.onInfoContainer : dsh.onDangerContainer;
    final message = Text(
      widget.message,
      maxLines: _open ? null : widget.maxLines,
      overflow: _open || widget.maxLines == null ? TextOverflow.visible : TextOverflow.ellipsis,
      style: theme.textTheme.bodySmall?.copyWith(color: onContainer),
    );
    final row = Row(
      children: [
        Icon(info ? AppIcons.info : AppIcons.error, size: 17, color: accent),
        const SizedBox(width: 8),
        Expanded(
          child: details == null
              ? message
              : GestureDetector(behavior: HitTestBehavior.opaque, onTap: _toggle, child: message),
        ),
        if (details != null)
          IconButton(
            tooltip: l10n.commonDetails,
            onPressed: _toggle,
            iconSize: 18,
            style: IconButton.styleFrom(minimumSize: const Size(40, 40), foregroundColor: onContainer),
            icon: AnimatedRotation(
              turns: _open ? 0.5 : 0,
              duration: AppMotion.of(context, AppMotion.quick),
              curve: AppMotion.std,
              child: const Icon(AppIcons.expand),
            ),
          ),
        if (widget.action case final action?)
          TextButton(
            style: TextButton.styleFrom(minimumSize: const Size(48, 48), foregroundColor: onContainer),
            onPressed: action.onPressed,
            child: Text(action.label),
          ),
        if (widget.onDismiss case final onDismiss?)
          IconButton(
            tooltip: l10n.commonClose,
            onPressed: onDismiss,
            iconSize: 18,
            style: IconButton.styleFrom(minimumSize: const Size(40, 40), foregroundColor: onContainer),
            icon: const Icon(AppIcons.close),
          ),
      ],
    );
    return Semantics(
      liveRegion: true,
      child: DecoratedBox(
        decoration: ShapeDecoration(
          color: Color.alphaBlend(container.withValues(alpha: 0.92), theme.colorScheme.surface),
          shape: Squircle.border(AppShape.md, side: BorderSide(color: accent.withValues(alpha: 0.3), width: 0.5)),
          shadows: [
            BoxShadow(
              color: NeutralTones.current(context).shadowInk.withValues(alpha: 0.08),
              blurRadius: 16,
              offset: const Offset(0, 4),
            ),
          ],
        ),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 4, 4, 4),
          child: details == null
              ? row
              : Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    row,
                    ExpandReveal(
                      open: _open,
                      child: Padding(
                        // Under the text, past the icon column.
                        padding: const EdgeInsets.only(left: 25, right: 8),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            ConstrainedBox(
                              constraints: BoxConstraints(maxHeight: _detailsHeight()),
                              child: SingleChildScrollView(
                                child: SelectableText(
                                  details,
                                  style: AppType.monoSmall(color: onContainer.withValues(alpha: 0.8)),
                                ),
                              ),
                            ),
                            Align(
                              alignment: AlignmentDirectional.centerEnd,
                              child: TextButton.icon(
                                style: TextButton.styleFrom(
                                  minimumSize: const Size(48, 40),
                                  foregroundColor: onContainer,
                                  visualDensity: VisualDensity.compact,
                                ),
                                onPressed: _copy,
                                icon: const Icon(AppIcons.copy, size: 16),
                                label: Text(l10n.commonCopy),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
        ),
      ),
    );
  }
}
