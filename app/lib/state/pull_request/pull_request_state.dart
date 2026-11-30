// The pull request of a conversation's workspace, the way Claude Code's desktop app
// tracks it: while something shows it (the 信息 row, its sheet), read when shown,
// again every minute (every five without a GitHub account, or when the hour's
// requests refill if they run low), right after each turn ends (it may have pushed)
// and when the App comes back to the front. Nothing watches it, nothing is asked:
// the provider is autoDispose, and a backgrounded App skips its ticks.
//
// The checkout is read again each time, so a branch switched in the terminal shows
// on the next tick; a host that is not connected is read once it connects. The account is the workshop's GitHub sign-in under its own key
// with the `repo` scope: private repositories need it, public ones do not.

import 'dart:async';

import 'package:dsh_client/dsh_client.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:http/http.dart' as http;

import '../connection_state.dart';
import '../sessions_state.dart';
import '../workshop_account_state.dart';
import 'github_pulls.dart';
import 'workspace_git.dart';

export 'github_pulls.dart';
export 'workspace_git.dart' show GitHubRepo, WorkspaceGit;

const pullRequestAccountKey = 'github.pulls.account.v1';

/// Signed in to read private repositories' pull requests (and 5000 requests an
/// hour instead of 60). Optional: nothing asks for it until a repository needs it.
final pullRequestAccountProvider = NotifierProvider<WorkshopAccountController, WorkshopAccountState>(
  () => WorkshopAccountController(storageKey: pullRequestAccountKey, scope: 'repo'),
);

final gitHubHttpClientProvider = Provider<http.Client>((ref) {
  final client = http.Client();
  ref.onDispose(client.close);
  return client;
});

/// One client per token, so an answer cached for one never answers for the other.
final gitHubPullsProvider = Provider<GitHubPulls>((ref) {
  final token = ref.watch(pullRequestAccountProvider.select((s) => s.credential?.token));
  return GitHubPulls(ref.watch(gitHubHttpClientProvider), token: token);
});

/// Between ticks: an open PR costs up to five requests a read, so without an
/// account (60 an hour) it is read every five minutes.
const _signedInEvery = Duration(minutes: 1);
const _anonymousEvery = Duration(minutes: 5);

/// A merged or closed PR rarely changes again, nor does a folder that is not a
/// GitHub checkout.
const _settledEvery = Duration(minutes: 5);

class PullRequestLookup {
  const PullRequestLookup({this.git, this.pull, this.failure, this.resetAt, this.checking = false});

  /// The GitHub checkout; null while unknown or when there is none (nothing shows).
  final WorkspaceGit? git;

  /// Its branch's pull request, as last read (kept through a failed read).
  final PullRequestStatus? pull;

  /// Why the latest read failed.
  final GitHubFailure? failure;
  final DateTime? resetAt;

  /// A read is under way.
  final bool checking;

  PullRequestLookup checkingAgain() =>
      PullRequestLookup(git: git, pull: pull, failure: failure, resetAt: resetAt, checking: true);
}

class PullRequestController extends Notifier<PullRequestLookup> {
  PullRequestController(this.sessionId);

  final String sessionId;

  Timer? _timer;

  /// Bumped by every rebuild: a read begun for an earlier one drops its answer.
  int _generation = 0;
  Future<void>? _reading;
  bool _again = false;

  /// What [state] was read for, and what it last was: a rebuild for another
  /// reason (the account changed) keeps showing it while it reads again.
  DshClient? _client;
  String? _cwd;
  PullRequestLookup? _kept;

  void _show(PullRequestLookup lookup) => state = _kept = lookup;

  @override
  PullRequestLookup build() {
    final client = ref.watch(activeConnectionProvider.select((c) => c.value?.client));
    final cwd = ref.watch(sessionsProvider.select((s) => _summary(s.value)?.cwd));
    ref.watch(gitHubPullsProvider);
    // Asked once the stored account is back, not once without it and again with it.
    final restoring = ref.watch(pullRequestAccountProvider.select((s) => s.phase == WorkshopAccountPhase.restoring));
    ref.listen(sessionsProvider.select((s) => _summary(s.value)?.running ?? false), (was, now) {
      if (was == true && !now) unawaited(refresh());
    });
    final generation = ++_generation;
    _timer?.cancel();
    final lifecycle = AppLifecycleListener(onResume: () => unawaited(refresh()));
    // Nothing is asked of a host that is not connected; it is read once it is.
    final links = client?.mux.states.listen((link) {
      if (link == DshConnectionState.connected) unawaited(refresh());
    });
    ref.onDispose(() {
      lifecycle.dispose();
      unawaited(links?.cancel());
      _timer?.cancel();
      _generation++;
    });
    final same = identical(client, _client) && cwd == _cwd;
    _client = client;
    _cwd = cwd;
    if (client == null || cwd == null || cwd.isEmpty) return _kept = const PullRequestLookup();
    final shown = (same ? _kept?.checkingAgain() : null) ?? const PullRequestLookup(checking: true);
    if (restoring) return _kept = shown;
    scheduleMicrotask(() {
      if (generation == _generation) unawaited(refresh());
    });
    return _kept = shown;
  }

  SessionSummary? _summary(List<SessionSummary>? sessions) =>
      sessions?.where((session) => session.sessionId == sessionId).firstOrNull;

  /// Reads the checkout and its pull request now; one already under way is
  /// followed by one more.
  Future<void> refresh() async {
    if (!ref.mounted) return;
    if (_reading case final reading?) {
      _again = true;
      return reading;
    }
    final reading = _read().whenComplete(() => _reading = null);
    _reading = reading;
    await reading;
    if (_again && ref.mounted) {
      _again = false;
      await refresh();
    }
  }

  Future<void> _read() async {
    final generation = _generation;
    final client = _client, cwd = _cwd;
    if (client == null || cwd == null || cwd.isEmpty || client.mux.state != DshConnectionState.connected) return;
    if (ref.read(pullRequestAccountProvider).phase == WorkshopAccountPhase.restoring) return;
    // A backgrounded App asks again when it comes back (onResume).
    final lifecycle = WidgetsBinding.instance.lifecycleState;
    if (lifecycle != null && lifecycle != AppLifecycleState.resumed) return;
    _timer?.cancel();
    final pulls = ref.read(gitHubPullsProvider);
    _show(state.checkingAgain());
    bool stale() => !ref.mounted || generation != _generation;
    final WorkspaceGit? git;
    try {
      git = await readWorkspaceGit(workspaceFileReader(client, sessionId), cwd);
    } on Object {
      // The Host is unreachable for now: keep what shows, ask on the next tick.
      if (stale()) return;
      _show(PullRequestLookup(git: state.git, pull: state.pull, failure: state.failure, resetAt: state.resetAt));
      _schedule(pulls);
      return;
    }
    if (stale()) return;
    // Not on a GitHub branch: nothing to show. The checkout is looked at again
    // now and then (a remote added, a branch checked out); GitHub is not asked.
    if (git == null) {
      _show(const PullRequestLookup());
      _schedule(pulls);
      return;
    }
    final same = git.sameBranchAs(state.git);
    try {
      final pull = await pulls.find(git);
      if (stale()) return;
      _show(PullRequestLookup(git: git, pull: pull));
    } on GitHubException catch (error) {
      if (stale()) return;
      if (error.failure == GitHubFailure.unauthorized) {
        unawaited(ref.read(pullRequestAccountProvider.notifier).markInvalid());
      }
      _show(
        PullRequestLookup(
          git: git,
          // Kept through a passing failure, not once GitHub says it cannot be
          // seen (signed out of the account that could see it).
          pull: same && (error.failure == GitHubFailure.rateLimited || error.failure == GitHubFailure.unavailable)
              ? state.pull
              : null,
          failure: error.failure,
          resetAt: error.resetAt ?? pulls.resetAt,
        ),
      );
    }
    _schedule(pulls);
  }

  void _schedule(GitHubPulls pulls) {
    var wait = state.git == null || state.pull?.live == false
        ? _settledEvery
        : pulls.signedIn
        ? _signedInEvery
        : _anonymousEvery;
    // Out of requests, or nearly: wait for the hour's refill.
    final reset = state.resetAt ?? pulls.resetAt;
    if ((state.failure == GitHubFailure.rateLimited || (pulls.remaining ?? 60) < 10) && reset != null) {
      final untilReset = reset.difference(DateTime.now()) + const Duration(seconds: 5);
      if (untilReset > wait) wait = untilReset;
    }
    _timer?.cancel();
    _timer = Timer(wait, () => unawaited(refresh()));
  }
}

final pullRequestProvider = NotifierProvider.autoDispose.family<PullRequestController, PullRequestLookup, String>(
  PullRequestController.new,
);
