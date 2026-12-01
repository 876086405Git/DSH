// The side panel's 「PR」 row and its sheet: what the row says for each lookup,
// and what the sheet lists and opens.

import 'dart:convert';

import 'package:dsh_app/l10n/l10n.dart';
import 'package:dsh_app/remote/secret_store.dart';
import 'package:dsh_app/state/account_state.dart';
import 'package:dsh_app/state/pull_request/pull_request_state.dart';
import 'package:dsh_app/state/workshop_account_state.dart';
import 'package:dsh_app/ui/session/pull_request_panel.dart';
import 'package:dsh_app/ui/theme/app_icons.dart';
import 'package:dsh_app/ui/theme/theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../chat/support/harness.dart';

const _repo = GitHubRepo('octo', 'app');
const _git = WorkspaceGit(branch: 'feat/x', head: _repo, bases: [_repo]);

PullRequestStatus _pull({
  PullState state = PullState.open,
  List<PullCheck> checks = const [],
  ReviewDecision review = ReviewDecision.none,
  MergeState merge = MergeState.ready,
}) => PullRequestStatus(
  repo: _repo,
  number: 12,
  title: 'Add the PR row',
  url: Uri.parse('https://github.com/octo/app/pull/12'),
  state: state,
  head: 'feat/x',
  base: 'main',
  checks: checks,
  review: review,
  merge: merge,
);

final _checks = [
  PullCheck(name: 'test', outcome: CheckOutcome.failed, url: Uri.parse('https://github.com/octo/app/runs/1')),
  const PullCheck(name: 'lint', outcome: CheckOutcome.running),
  const PullCheck(name: 'build', outcome: CheckOutcome.passed),
  const PullCheck(name: 'docs', outcome: CheckOutcome.skipped),
];

class _Lookup extends PullRequestController {
  _Lookup(super.sessionId, this.lookup, this.refreshes);

  final PullRequestLookup lookup;
  final List<String> refreshes;

  @override
  PullRequestLookup build() => lookup;

  @override
  Future<void> refresh() async => refreshes.add(sessionId);
}

class _Browser implements AccountBrowser {
  final opened = <Uri>[];

  @override
  Future<bool> open(Uri url) async {
    opened.add(url);
    return true;
  }
}

void main() {
  group('pullRequestRowValue', () {
    final zh = lookupL10n(AppLocale.zhCN);
    final en = lookupL10n(AppLocale.en);

    test('an open PR: number, CI without the skipped, then the review', () {
      final lookup = PullRequestLookup(
        git: _git,
        pull: _pull(checks: _checks, review: ReviewDecision.required),
      );
      expect(pullRequestRowValue(zh, lookup, signedIn: false), '#12 · CI 1/3 · 待审');
      expect(pullRequestRowValue(en, lookup, signedIn: false), '#12 · CI 1/3 · Review required');
    });

    test('conflicts come before the review; the state is the glyph, not words', () {
      final conflicted = _pull(merge: MergeState.conflicts, review: ReviewDecision.approved);
      expect(pullRequestRowValue(zh, PullRequestLookup(git: _git, pull: conflicted), signedIn: false), '#12 · 有冲突');
      final merged = _pull(state: PullState.merged, checks: _checks, review: ReviewDecision.approved);
      expect(pullRequestRowValue(zh, PullRequestLookup(git: _git, pull: merged), signedIn: false), '#12');
      expect(
        pullRequestRowValue(
          zh,
          PullRequestLookup(
            git: _git,
            pull: _pull(state: PullState.draft),
          ),
          signedIn: false,
        ),
        '#12',
      );
    });

    test('without a PR: a way to see one, or nothing', () {
      const missing = PullRequestLookup(git: _git, failure: GitHubFailure.notFound);
      expect(pullRequestRowValue(zh, missing, signedIn: false), '登录后可看');
      expect(pullRequestRowValue(zh, missing, signedIn: true), '看不到仓库');
      expect(
        pullRequestRowValue(
          zh,
          const PullRequestLookup(git: _git, failure: GitHubFailure.rateLimited),
          signedIn: false,
        ),
        'GitHub 限流',
      );
      for (final quiet in const [
        PullRequestLookup(),
        PullRequestLookup(git: _git),
        PullRequestLookup(git: _git, failure: GitHubFailure.unavailable),
        PullRequestLookup(failure: GitHubFailure.notFound),
      ]) {
        expect(pullRequestRowValue(zh, quiet, signedIn: false), isNull);
      }
    });

    test('ciStanding is the worst outcome of a live PR', () {
      expect(ciStanding(_pull(checks: _checks)), CheckOutcome.failed);
      expect(ciStanding(_pull(checks: _checks.skip(1).toList())), CheckOutcome.running);
      expect(ciStanding(_pull(checks: _checks.skip(2).toList())), CheckOutcome.passed);
      expect(ciStanding(_pull(checks: [_checks.last])), isNull);
      expect(
        ciStanding(
          _pull(
            checks: const [PullCheck(name: 'e2e', outcome: CheckOutcome.cancelled)],
          ),
        ),
        CheckOutcome.cancelled,
      );
      expect(ciStanding(_pull(state: PullState.merged, checks: _checks)), isNull);
    });
  });

  group('the row and its sheet', () {
    Future<(_Browser, List<String>)> pump(WidgetTester tester, PullRequestLookup lookup, {String? login}) async {
      final browser = _Browser();
      final refreshes = <String>[];
      final store = MemorySecretStore({
        if (login != null) pullRequestAccountKey: jsonEncode({'token': 'gho_test', 'id': 7, 'login': login}),
      });
      await tester.pumpWidget(
        testApp(
          const Scaffold(
            body: Material(child: PullRequestRow(sessionId: 's1', under: false)),
          ),
          overrides: [
            pullRequestProvider.overrideWith2((id) => _Lookup(id, lookup, refreshes)),
            workshopAccountStoreProvider.overrideWithValue(store),
            accountBrowserProvider.overrideWithValue(browser),
          ],
        ),
      );
      await tester.pumpAndSettle();
      return (browser, refreshes);
    }

    testWidgets('shows nothing without a PR to tell of', (tester) async {
      await pump(tester, const PullRequestLookup(git: _git));
      expect(find.byKey(const ValueKey('overview-pull-request')), findsNothing);
    });

    testWidgets('the sheet lists the checks, review and merge state and opens GitHub', (tester) async {
      final (browser, refreshes) = await pump(
        tester,
        PullRequestLookup(
          git: _git,
          pull: _pull(checks: _checks, review: ReviewDecision.changesRequested, merge: MergeState.blocked),
        ),
        login: 'octocat',
      );
      expect(find.text('#12 · CI 1/3 · 要求修改'), findsOneWidget);
      expect(find.byWidgetPredicate((w) => w is Semantics && w.properties.label == '有检查失败'), findsOneWidget);
      // The state is the glyph: the PR one, green, read out as 开着.
      final glyph = find.byWidgetPredicate((w) => w is Semantics && w.properties.label == '开着');
      expect(glyph, findsOneWidget);
      final icon = tester.widget<Icon>(find.descendant(of: glyph, matching: find.byType(Icon)));
      expect(icon.icon, AppIcons.pullRequest);
      expect(icon.color, DshColors.of(tester.element(glyph)).success);

      await tester.tap(find.byKey(const ValueKey('overview-pull-request')));
      await tester.pumpAndSettle();
      expect(find.text('#12 Add the PR row'), findsOneWidget);
      expect(find.text('开着 · feat/x → main · octo/app'), findsOneWidget);
      expect(find.text('检查 · 1 项失败 · 1 项进行中 · 1 项通过 · 1 项跳过'), findsOneWidget);
      // Only the failed check until the rest are asked for.
      expect(find.text('test'), findsOneWidget);
      for (final name in ['lint', 'build', 'docs']) {
        expect(find.text(name), findsNothing);
      }
      await tester.tap(find.text('其余 3 项'));
      await tester.pumpAndSettle();
      for (final name in ['test', 'lint', 'build', 'docs']) {
        expect(find.text(name), findsOneWidget);
      }
      expect(find.text('收起'), findsOneWidget);
      expect(find.text('要求修改'), findsOneWidget);
      expect(find.text('被分支保护拦着'), findsOneWidget);
      expect(find.text('用 GitHub 账号 @octocat 查询'), findsOneWidget);

      await tester.tap(find.text('test'));
      await tester.tap(find.byTooltip('刷新'));
      await tester.ensureVisible(find.byKey(const ValueKey('pull-request-open')));
      await tester.tap(find.byKey(const ValueKey('pull-request-open')));
      await tester.pump();
      expect(browser.opened, [
        Uri.parse('https://github.com/octo/app/runs/1'),
        Uri.parse('https://github.com/octo/app/pull/12'),
      ]);
      expect(refreshes, ['s1']);
    });

    testWidgets('a merged PR is the purple merge glyph; all passed folds every check', (tester) async {
      await pump(
        tester,
        PullRequestLookup(
          git: _git,
          pull: _pull(state: PullState.merged),
        ),
      );
      final glyph = find.byWidgetPredicate((w) => w is Semantics && w.properties.label == '已合并');
      expect(
        tester.widget<Icon>(find.descendant(of: glyph, matching: find.byType(Icon))).icon,
        AppIcons.pullRequestMerged,
      );
      expect(find.text('#12'), findsOneWidget);

      await tester.pumpWidget(const SizedBox());
      await pump(
        tester,
        PullRequestLookup(
          git: _git,
          pull: _pull(checks: _checks.skip(2).toList()),
        ),
      );
      await tester.tap(find.byKey(const ValueKey('overview-pull-request')));
      await tester.pumpAndSettle();
      expect(find.text('build'), findsNothing);
      expect(find.text('其余 2 项'), findsOneWidget);
    });

    testWidgets('a private repository offers the sign-in and the branch on GitHub', (tester) async {
      final (browser, _) = await pump(tester, const PullRequestLookup(git: _git, failure: GitHubFailure.notFound));
      expect(find.text('登录后可看'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('overview-pull-request')));
      await tester.pumpAndSettle();
      expect(find.text('octo/app 可能是私有仓库，登录 GitHub 后才能看到它的 PR 和检查。'), findsOneWidget);
      expect(find.widgetWithText(TextButton, '登录 GitHub'), findsOneWidget);
      await tester.ensureVisible(find.byKey(const ValueKey('pull-request-open')));
      await tester.tap(find.byKey(const ValueKey('pull-request-open')));
      await tester.pump();
      expect(browser.opened.single, Uri.https('github.com', '/octo/app/pulls', {'q': 'is:pr head:feat/x'}));
    });
  });
}
