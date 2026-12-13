// A notice from the DeepSeek account, in the drawer: its title and words,
// its buttons, and a close. One at a time; the next slides in when this one
// goes.

import 'package:dsh_client/dsh_client.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../feel/feel.dart';
import '../../l10n/l10n.dart';
import '../../state/account_notices_state.dart';
import '../account/account_page.dart';
import '../common/expand_reveal.dart';
import '../theme/app_icons.dart';
import '../theme/theme.dart';

class AccountNoticeCard extends ConsumerWidget {
  const AccountNoticeCard({super.key, required this.onLeave, this.padding = EdgeInsets.zero});

  /// Called after opening a page over the drawer, to close it behind.
  final VoidCallback onLeave;
  final EdgeInsetsGeometry padding;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final notice = ref.watch(accountNoticesProvider).firstOrNull;
    return ExpandReveal(
      open: notice != null,
      child: notice == null
          ? const SizedBox.shrink()
          : Padding(
              padding: padding,
              child: AnimatedSwitcher(
                duration: AppMotion.of(context, AppMotion.standard),
                switchInCurve: AppMotion.enter,
                switchOutCurve: AppMotion.exit,
                transitionBuilder: (child, animation) => FadeTransition(
                  opacity: animation,
                  child: SlideTransition(
                    position: Tween(begin: const Offset(0.05, 0), end: Offset.zero).animate(animation),
                    child: child,
                  ),
                ),
                child: _Notice(key: ValueKey(notice.id), notice: notice, onLeave: onLeave),
              ),
            ),
    );
  }
}

class _Notice extends ConsumerStatefulWidget {
  const _Notice({super.key, required this.notice, required this.onLeave});

  final AccountNotification notice;
  final VoidCallback onLeave;

  @override
  ConsumerState<_Notice> createState() => _NoticeState();
}

class _NoticeState extends ConsumerState<_Notice> {
  @override
  void initState() {
    super.initState();
    // Reported once it has actually been laid out on screen.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) ref.read(accountNoticesProvider.notifier).displayed(widget.notice.id);
    });
  }

  void _press(AccountNotificationAction action) {
    Feel.tick();
    final notices = ref.read(accountNoticesProvider.notifier);
    switch (action.target) {
      case AccountNotificationTarget.dismiss:
        notices.dismissed(widget.notice.id);
      case AccountNotificationTarget.account:
        notices.acted(widget.notice.id);
        Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const AccountPage()));
        Future<void>.delayed(AppMotion.slow, widget.onLeave);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final dsh = DshColors.of(context);
    final notice = widget.notice;
    return Material(
      color: colors.surfaceContainerLow,
      shape: RoundedRectangleBorder(
        borderRadius: AppShape.radiusMd,
        side: BorderSide(color: colors.outlineVariant.withValues(alpha: 0.5), width: 0.6),
      ),
      clipBehavior: Clip.antiAlias,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 10, 4, 6),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Padding(
                  padding: const EdgeInsets.only(top: 3),
                  child: Icon(AppIcons.info, size: 16, color: colors.primary),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Padding(
                    padding: const EdgeInsets.only(top: 2),
                    child: Text(notice.title, style: theme.textTheme.bodyMedium!.copyWith(fontWeight: FontWeight.w600)),
                  ),
                ),
                SizedBox.square(
                  dimension: 28,
                  child: IconButton(
                    padding: EdgeInsets.zero,
                    iconSize: 16,
                    tooltip: l10n.commonClose,
                    onPressed: () {
                      Feel.tick();
                      ref.read(accountNoticesProvider.notifier).dismissed(notice.id);
                    },
                    icon: Icon(AppIcons.close, color: dsh.textTertiary),
                  ),
                ),
              ],
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(24, 2, 10, 0),
              child: Text(
                notice.body,
                style: theme.textTheme.bodySmall!.copyWith(color: colors.onSurfaceVariant, height: 1.5),
              ),
            ),
            if (notice.actions.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.end,
                  children: [
                    for (final action in notice.actions)
                      TextButton(
                        style: TextButton.styleFrom(
                          visualDensity: VisualDensity.compact,
                          padding: const EdgeInsets.symmetric(horizontal: 10),
                          foregroundColor: action.style == 'primary' ? colors.primary : dsh.textTertiary,
                          textStyle: theme.textTheme.labelLarge!.copyWith(
                            fontWeight: action.style == 'primary' ? FontWeight.w600 : FontWeight.w500,
                          ),
                        ),
                        onPressed: () => _press(action),
                        child: Text(action.label),
                      ),
                  ],
                ),
              )
            else
              const SizedBox(height: 8),
          ],
        ),
      ),
    );
  }
}
