// The workspace's pull request in the side panel's 信息: one row in the basics
// (its state as the glyph's colour, 「#123 · CI 4/5 · 待审」, a dot for how CI
// stands) and, a tap away, a sheet with the failing checks (the rest a tap
// further), the review, whether it can merge and 「在 GitHub 打开」.
//
// The row only shows once there is something to say: a pull request, or a way to
// see one (sign in for a private repository, wait out GitHub's hourly limit). A
// workspace that is not a GitHub checkout, or a branch with no PR, adds nothing.

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../l10n/l10n.dart';
import '../../state/account_state.dart' show accountBrowserProvider;
import '../../state/pull_request/pull_request_state.dart';
import '../../state/workshop_account_state.dart';
import '../common/app_sheet.dart';
import '../common/brief_notice.dart';
import '../common/list_page_row.dart';
import '../common/sheet_title_bar.dart';
import '../theme/app_icons.dart';
import '../theme/theme.dart';
import '../workshop/workshop_sign_in.dart' show showGitHubSignInSheet;

/// What the row says, or null when it should not show.
String? pullRequestRowValue(L10n l10n, PullRequestLookup lookup, {required bool signedIn}) {
  if (lookup.pull case final pull?) {
    // The state is the row's glyph (pullStateGlyph).
    return [
      '#${pull.number}',
      if (pull.live && pull.counted > 0) l10n.pullRequestChecksShort(pull.count(CheckOutcome.passed), pull.counted),
      if (pull.live) _attention(l10n, pull),
    ].nonNulls.join(' · ');
  }
  if (lookup.git == null) return null;
  return switch (lookup.failure) {
    GitHubFailure.notFound => signedIn ? l10n.pullRequestNoAccessValue : l10n.pullRequestSignInValue,
    GitHubFailure.rateLimited => l10n.pullRequestRateLimitedValue,
    _ => null,
  };
}

String pullStateLabel(L10n l10n, PullState state) => switch (state) {
  PullState.open => l10n.pullRequestOpen,
  PullState.draft => l10n.pullRequestDraft,
  PullState.merged => l10n.pullRequestMerged,
  PullState.closed => l10n.pullRequestClosed,
};

/// A PR's state as GitHub (and Claude) draw it: the PR glyph green while open,
/// grey as a draft, red once closed; merged is the merge glyph in purple.
(IconData, Color) pullStateGlyph(BuildContext context, PullState state) {
  final colors = DshColors.of(context);
  return switch (state) {
    PullState.open => (AppIcons.pullRequest, colors.success),
    PullState.draft => (AppIcons.pullRequest, colors.textTertiary),
    PullState.closed => (AppIcons.pullRequest, colors.danger),
    PullState.merged => (
      AppIcons.pullRequestMerged,
      Theme.of(context).brightness == Brightness.dark ? const Color(0xFFA371F7) : const Color(0xFF8250DF),
    ),
  };
}

Widget _stateGlyph(BuildContext context, PullState state, {double size = 20}) {
  final (icon, color) = pullStateGlyph(context, state);
  return Semantics(
    label: pullStateLabel(context.l10n, state),
    child: Icon(icon, size: size, color: color),
  );
}

/// The one thing about an open PR most worth knowing after its checks.
String? _attention(L10n l10n, PullRequestStatus pull) {
  if (pull.merge == MergeState.conflicts) return l10n.pullRequestConflicts;
  return switch (pull.review) {
    ReviewDecision.changesRequested => l10n.pullRequestChangesRequested,
    ReviewDecision.approved => l10n.pullRequestApproved,
    ReviewDecision.required => l10n.pullRequestReviewRequired,
    ReviewDecision.none => null,
  };
}

/// How an open PR's CI stands, worst first; null without checks.
CheckOutcome? ciStanding(PullRequestStatus? pull) {
  if (pull == null || !pull.live || pull.counted == 0) return null;
  for (final outcome in const [CheckOutcome.failed, CheckOutcome.running, CheckOutcome.cancelled]) {
    if (pull.count(outcome) > 0) return outcome;
  }
  return CheckOutcome.passed;
}

Color _outcomeColor(BuildContext context, CheckOutcome outcome) {
  final colors = DshColors.of(context);
  return switch (outcome) {
    CheckOutcome.failed => colors.danger,
    CheckOutcome.running => colors.warning,
    CheckOutcome.passed => colors.success,
    CheckOutcome.cancelled || CheckOutcome.skipped => colors.textTertiary,
  };
}

IconData _outcomeIcon(CheckOutcome outcome) => switch (outcome) {
  CheckOutcome.failed => AppIcons.stepFailed,
  CheckOutcome.running => AppIcons.inProgress,
  CheckOutcome.passed => AppIcons.success,
  CheckOutcome.cancelled => AppIcons.stopped,
  CheckOutcome.skipped => AppIcons.stepSkipped,
};

/// The basics card's 「PR」 row; nothing while there is nothing to say.
class PullRequestRow extends ConsumerWidget {
  const PullRequestRow({super.key, required this.sessionId, required this.under});

  final String sessionId;

  /// The value goes under the title (a narrow panel for the text size).
  final bool under;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final lookup = ref.watch(pullRequestProvider(sessionId));
    final signedIn = ref.watch(pullRequestAccountProvider.select((s) => s.phase == WorkshopAccountPhase.signedIn));
    final value = pullRequestRowValue(l10n, lookup, signedIn: signedIn);
    if (value == null) return const SizedBox.shrink();
    final standing = ciStanding(lookup.pull);
    return ListPageRow(
      key: const ValueKey('overview-pull-request'),
      icon: AppIcons.pullRequest,
      leading: switch (lookup.pull) {
        final pull? => _stateGlyph(context, pull.state),
        null => null,
      },
      title: l10n.pullRequestRowTitle,
      badge: standing == null
          ? null
          : Semantics(
              label: switch (standing) {
                CheckOutcome.failed => l10n.pullRequestCiFailing,
                CheckOutcome.running => l10n.pullRequestCiRunning,
                CheckOutcome.cancelled => l10n.pullRequestCiCancelled,
                _ => l10n.pullRequestCiPassing,
              },
              child: Padding(
                padding: const EdgeInsetsDirectional.only(start: 6),
                child: DecoratedBox(
                  decoration: ShapeDecoration(color: _outcomeColor(context, standing), shape: const CircleBorder()),
                  child: const SizedBox.square(dimension: 7),
                ),
              ),
            ),
      value: under ? null : value,
      subtitle: under ? value : null,
      onTap: () => unawaited(showPullRequestSheet(context, sessionId)),
    );
  }
}

Future<void> showPullRequestSheet(BuildContext context, String sessionId) =>
    showAppSheet<void>(context, isScrollControlled: true, builder: (_) => PullRequestSheet(sessionId: sessionId));

/// The PR at length: its checks, review and merge state, and the GitHub account.
class PullRequestSheet extends ConsumerWidget {
  const PullRequestSheet({super.key, required this.sessionId});

  final String sessionId;

  Future<void> _open(BuildContext context, WidgetRef ref, Uri url) async {
    if (await ref.read(accountBrowserProvider).open(url) || !context.mounted) return;
    showBriefNotice(context, context.l10n.pullRequestOpenFailed);
  }

  Future<void> _signIn(BuildContext context) {
    final l10n = context.l10n;
    return showGitHubSignInSheet(
      context,
      account: pullRequestAccountProvider,
      title: l10n.pullRequestSignInTitle,
      lead: l10n.pullRequestSignInLead,
    );
  }

  Future<void> _signOut(BuildContext context, WidgetRef ref) async {
    try {
      await ref.read(pullRequestAccountProvider.notifier).signOut();
    } on Object {
      if (context.mounted) showBriefNotice(context, context.l10n.commonFailed);
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final colors = DshColors.of(context);
    final lookup = ref.watch(pullRequestProvider(sessionId));
    final account = ref.watch(pullRequestAccountProvider);
    final login = account.phase == WorkshopAccountPhase.signedIn ? account.login : null;
    final pull = lookup.pull;
    final git = lookup.git;
    final bottom = MediaQuery.paddingOf(context).bottom;

    Widget note(String text, {Color? color}) => Padding(
      padding: const EdgeInsets.fromLTRB(SheetTitleBar.inset, 0, SheetTitleBar.inset, 12),
      child: Text(
        text,
        style: theme.textTheme.bodyMedium?.copyWith(color: color ?? theme.colorScheme.onSurfaceVariant),
      ),
    );

    final failure = switch (lookup.failure) {
      GitHubFailure.rateLimited => note(
        l10n.pullRequestRateLimited(
          lookup.resetAt == null
              ? '—'
              : MaterialLocalizations.of(context).formatTimeOfDay(
                  TimeOfDay.fromDateTime(lookup.resetAt!.toLocal()),
                  alwaysUse24HourFormat: MediaQuery.alwaysUse24HourFormatOf(context),
                ),
        ),
        color: colors.warning,
      ),
      GitHubFailure.notFound when git != null => note(
        login == null
            ? l10n.pullRequestSignInNeeded(git.bases.first.toString())
            : l10n.pullRequestNoAccess(login, git.bases.first.toString()),
      ),
      GitHubFailure.unavailable when pull != null => note(l10n.pullRequestStale, color: colors.warning),
      _ => null,
    };

    // Where GitHub has it: the PR, or the branch's PRs (a browser signed in to
    // GitHub can see a private repository this app cannot).
    final Uri? web = switch ((pull, git)) {
      (final pull?, _) => pull.url,
      (null, final git?) => Uri.https('github.com', '/${git.bases.first}/pulls', {'q': 'is:pr head:${git.branch}'}),
      _ => null,
    };

    return ConstrainedBox(
      constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * 0.85),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SheetHeader(
            pull == null ? l10n.pullRequestRowTitle : '#${pull.number} ${pull.title}',
            maxLines: 2,
            actions: [
              if (lookup.checking)
                const SizedBox.square(
                  dimension: 44,
                  child: Center(
                    child: SizedBox.square(dimension: 16, child: CircularProgressIndicator(strokeWidth: 2)),
                  ),
                )
              else
                SheetIconButton(
                  icon: AppIcons.refresh,
                  tooltip: l10n.pullRequestRefresh,
                  onPressed: () => unawaited(ref.read(pullRequestProvider(sessionId).notifier).refresh()),
                ),
            ],
          ),
          Flexible(
            child: SingleChildScrollView(
              padding: EdgeInsets.only(bottom: bottom + 16),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (pull != null)
                    Padding(
                      padding: const EdgeInsets.fromLTRB(SheetTitleBar.inset, 0, SheetTitleBar.inset, 12),
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Padding(
                            padding: const EdgeInsets.only(top: 2),
                            child: ExcludeSemantics(child: _stateGlyph(context, pull.state, size: 16)),
                          ),
                          const SizedBox(width: 6),
                          Expanded(
                            child: Text(
                              [
                                pullStateLabel(l10n, pull.state),
                                '${pull.head} → ${pull.base}',
                                pull.repo.toString(),
                              ].join(' · '),
                              style: theme.textTheme.bodyMedium?.copyWith(color: theme.colorScheme.onSurfaceVariant),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ?failure,
                  if (pull != null && pull.live) ..._live(context, ref, pull),
                  if (web != null)
                    Padding(
                      padding: const EdgeInsets.fromLTRB(SheetTitleBar.inset, 8, SheetTitleBar.inset, 0),
                      child: FilledButton.icon(
                        key: const ValueKey('pull-request-open'),
                        style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(48)),
                        onPressed: () => unawaited(_open(context, ref, web)),
                        icon: const Icon(AppIcons.openExternal, size: 18),
                        label: Text(l10n.pullRequestOpenOnGitHub),
                      ),
                    ),
                  const SizedBox(height: 12),
                  _account(context, ref, login, wantsSignIn: lookup.failure == GitHubFailure.notFound),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  List<Widget> _live(BuildContext context, WidgetRef ref, PullRequestStatus pull) {
    final l10n = context.l10n;
    final summary = [
      for (final (outcome, text) in [
        (CheckOutcome.failed, l10n.pullRequestChecksFailed),
        (CheckOutcome.running, l10n.pullRequestChecksRunning),
        (CheckOutcome.passed, l10n.pullRequestChecksPassed),
        (CheckOutcome.cancelled, l10n.pullRequestChecksCancelled),
        (CheckOutcome.skipped, l10n.pullRequestChecksSkipped),
      ])
        if (pull.count(outcome) case final count when count > 0) text(count),
    ].join(' · ');
    return [
      _PullChecks(
        // Folded again for another PR, not on every refresh of this one.
        key: ValueKey(pull.url),
        pull: pull,
        title: summary.isEmpty ? l10n.pullRequestChecks : '${l10n.pullRequestChecks} · $summary',
        open: (url) => unawaited(_open(context, ref, url)),
      ),
      SheetGroup(
        children: [
          ListPageRow(
            icon: AppIcons.team,
            title: l10n.pullRequestReview,
            value: switch (pull.review) {
              ReviewDecision.approved => l10n.pullRequestApproved,
              ReviewDecision.changesRequested => l10n.pullRequestChangesRequested,
              ReviewDecision.required => l10n.pullRequestReviewWaiting,
              ReviewDecision.none => l10n.pullRequestReviewNone,
            },
          ),
          ListPageRow(
            icon: AppIcons.pullRequestMerged,
            title: l10n.pullRequestMerge,
            value: switch (pull.merge) {
              MergeState.ready => l10n.pullRequestMergeReady,
              MergeState.conflicts => l10n.pullRequestMergeConflicts,
              MergeState.blocked => l10n.pullRequestMergeBlocked,
              MergeState.behind => l10n.pullRequestMergeBehind(pull.base),
              MergeState.unknown => l10n.pullRequestMergeUnknown,
            },
          ),
        ],
      ),
    ];
  }

  /// Who asks GitHub: the account and its way out, or the way in.
  Widget _account(BuildContext context, WidgetRef ref, String? login, {required bool wantsSignIn}) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final text = login == null ? l10n.pullRequestAnonymous : l10n.pullRequestSignedIn(login);
    final (String label, Future<void> Function() act) = switch ((login, wantsSignIn)) {
      (null, _) => (l10n.pullRequestSignIn, () => _signIn(context)),
      (_, true) => (
        l10n.pullRequestSwitchAccount,
        () async {
          await _signOut(context, ref);
          if (context.mounted) await _signIn(context);
        },
      ),
      _ => (l10n.pullRequestSignOut, () => _signOut(context, ref)),
    };
    return Padding(
      padding: const EdgeInsets.fromLTRB(SheetTitleBar.inset, 0, SheetTitleBar.inset - 8, 0),
      child: Row(
        children: [
          Expanded(
            child: Text(text, style: theme.textTheme.bodySmall?.copyWith(color: DshColors.of(context).textTertiary)),
          ),
          TextButton(
            key: const ValueKey('pull-request-account'),
            onPressed: () => unawaited(act()),
            child: Text(label),
          ),
        ],
      ),
    );
  }
}

/// The checks: the failed ones, the rest folded behind one row.
class _PullChecks extends StatefulWidget {
  const _PullChecks({super.key, required this.pull, required this.title, required this.open});

  final PullRequestStatus pull;
  final String title;
  final void Function(Uri url) open;

  @override
  State<_PullChecks> createState() => _PullChecksState();
}

class _PullChecksState extends State<_PullChecks> {
  bool _all = false;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final checks = widget.pull.checks;
    final failed = checks.where((check) => check.outcome == CheckOutcome.failed).toList();
    final rest = checks.length - failed.length;
    return SheetGroup(
      title: widget.title,
      children: [
        if (checks.isEmpty) ListPageRow(icon: AppIcons.pending, title: l10n.pullRequestChecksNone),
        for (final check in _all ? checks : failed)
          ListPageRow(
            icon: _outcomeIcon(check.outcome),
            iconColor: _outcomeColor(context, check.outcome),
            title: check.name,
            onTap: switch (check.url) {
              final url? => () => widget.open(url),
              null => null,
            },
          ),
        if (rest > 0)
          ListPageRow(
            key: const ValueKey('pull-request-checks-more'),
            leading: AnimatedRotation(
              turns: _all ? 0.5 : 0,
              duration: AppMotion.of(context, AppMotion.collapse),
              curve: AppMotion.collapseCurve,
              child: Icon(AppIcons.expand, size: 20, color: Theme.of(context).colorScheme.onSurfaceVariant),
            ),
            title: _all ? l10n.pullRequestChecksHideRest : l10n.pullRequestChecksShowRest(rest),
            chevron: false,
            onTap: () => setState(() => _all = !_all),
          ),
        if (widget.pull.checksTruncated && (_all || rest == 0))
          ListPageRow(icon: AppIcons.info, title: l10n.pullRequestChecksTruncated),
      ],
    );
  }
}
