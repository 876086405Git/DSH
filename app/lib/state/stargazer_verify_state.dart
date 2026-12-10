// Verifies a person's GitHub Star on `ccch1mneyyy/dsh-go` using the zero-scope
// GitHub OAuth credential shared with Creative Workshop (`workshopAccountProvider`),
// then claims their global sequential Whale Island number & authoritative DNA.

import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../companion/social/social_identity.dart';
import '../update/update_config.dart' show updateRepo;
import '../whale_island/whale_island_client.dart';
import '../workshop/workshop_models.dart';
import 'easter_egg_state.dart';
import 'star_prompt.dart';
import 'workshop_account_state.dart';

enum StargazerVerifyPhase { idle, checking, notStarred, authRequired, unconfigured, networkError, verified }

class StargazerVerifyState {
  const StargazerVerifyState({
    this.phase = StargazerVerifyPhase.idle,
    this.checkedLogin,
    this.newlyForged = false,
    this.syncingClaim = false,
    this.claimError,
  });

  final StargazerVerifyPhase phase;
  final String? checkedLogin;
  final bool newlyForged;

  /// True while an explicit or follow-up `/api/island/claim` call is in flight.
  final bool syncingClaim;

  /// Non-null when Star `204` succeeded but `/api/island/claim` could not complete.
  final WhaleIslandClaimError? claimError;
}

/// Injectable backend check for widget tests; defaults to real `GitHubDeviceFlow.checkRepoStarred`.
typedef StargazerRepoCheck = Future<({bool starred, int? starredAtMs})> Function(Ref ref, String token);

/// Injectable Whale Island claim call for tests; defaults to `WhaleIslandClient.claim`.
typedef WhaleIslandClaimCheck = Future<WhaleIslandClaimResult> Function(Ref ref, String token);

final stargazerRepoCheckProvider = Provider<StargazerRepoCheck>((_) {
  return (ref, token) => ref.read(workshopGitHubProvider).checkRepoStarred(token, updateRepo);
});

final whaleIslandClaimProvider = Provider<WhaleIslandClaimCheck>((_) {
  return (ref, token) async {
    final client = ref.read(whaleIslandClientProvider);
    final identityState = ref.read(socialIdentityProvider);
    if (identityState.hasError && !identityState.isLoading) {
      ref.invalidate(socialIdentityProvider);
    }
    final identity = await ref.read(socialIdentityProvider.future);
    return client.claim(token, fishId: identity.fishId);
  };
});

final stargazerVerifyProvider = NotifierProvider.autoDispose<StargazerVerifyController, StargazerVerifyState>(
  StargazerVerifyController.new,
);

class StargazerVerifyController extends Notifier<StargazerVerifyState> {
  @override
  StargazerVerifyState build() {
    final existing = ref.read(easterEggProvider).stargazer;
    if (existing != null) {
      return StargazerVerifyState(phase: StargazerVerifyPhase.verified, checkedLogin: existing.login);
    }
    return const StargazerVerifyState();
  }

  /// Verifies the signed-in GitHub account's star status and claims their Whale Island.
  ///
  /// Returns `true` when GitHub `204` succeeds (even if the Whale Island registry is
  /// temporarily unreachable; in that case [StargazerVerifyState.claimError] surfaces a
  /// recoverable sync action instead of locking out the verified star).
  Future<bool> verifySignedInAccount() async {
    final account = ref.read(workshopAccountProvider);
    final credential = account.credential;
    final id = account.id;
    final login = account.login;
    if (account.phase != WorkshopAccountPhase.signedIn || credential == null || id == null || login == null) {
      state = const StargazerVerifyState(phase: StargazerVerifyPhase.authRequired);
      return false;
    }

    state = StargazerVerifyState(phase: StargazerVerifyPhase.checking, checkedLogin: login);
    try {
      final check = ref.read(stargazerRepoCheckProvider);
      final res = await check(ref, credential.token);
      if (!ref.mounted) return false;
      if (!res.starred) {
        state = StargazerVerifyState(phase: StargazerVerifyPhase.notStarred, checkedLogin: login);
        return false;
      }

      final egg = ref.read(easterEggProvider.notifier);
      await egg.ready;
      final newlyForged = egg.recordVerifiedStargazer(githubId: id, login: login, starredAtMs: res.starredAtMs);
      unawaited(ref.read(starPromptProvider.notifier).finish());

      final claimError = await _claimIsland(credential.token);
      if (!ref.mounted) return true;
      state = StargazerVerifyState(
        phase: StargazerVerifyPhase.verified,
        checkedLogin: login,
        newlyForged: newlyForged,
        claimError: claimError,
      );
      return true;
    } on WorkshopException catch (e) {
      if (!ref.mounted) return false;
      if (e.code == 'workshop_account_auth_invalid') {
        await ref.read(workshopAccountProvider.notifier).markInvalid();
        if (ref.mounted) {
          state = const StargazerVerifyState(phase: StargazerVerifyPhase.authRequired);
        }
        return false;
      }
      state = StargazerVerifyState(
        phase: e.code == 'workshop_account_unconfigured' || e.code == 'workshop_unconfigured'
            ? StargazerVerifyPhase.unconfigured
            : StargazerVerifyPhase.networkError,
        checkedLogin: login,
      );
      return false;
    } on Object {
      if (ref.mounted) {
        state = StargazerVerifyState(phase: StargazerVerifyPhase.networkError, checkedLogin: login);
      }
      return false;
    }
  }

  /// Retries claiming the global sequential number & authoritative DNA for a
  /// Stargazer whose local star is already verified.
  Future<bool> syncWhaleIslandClaim() async {
    final account = ref.read(workshopAccountProvider);
    final credential = account.credential;
    final login = account.login ?? ref.read(easterEggProvider).stargazer?.login;
    if (account.phase != WorkshopAccountPhase.signedIn || credential == null) {
      state = StargazerVerifyState(
        phase: ref.read(easterEggProvider).isStargazer
            ? StargazerVerifyPhase.verified
            : StargazerVerifyPhase.authRequired,
        checkedLogin: login,
        claimError: WhaleIslandClaimError.unauthorized,
      );
      return false;
    }

    state = StargazerVerifyState(phase: StargazerVerifyPhase.verified, checkedLogin: login, syncingClaim: true);
    final claimError = await _claimIsland(credential.token);
    if (!ref.mounted) return claimError == null;
    if (claimError == WhaleIslandClaimError.unauthorized) {
      await ref.read(workshopAccountProvider.notifier).markInvalid();
    }
    if (!ref.mounted) return claimError == null;
    state = StargazerVerifyState(
      phase: StargazerVerifyPhase.verified,
      checkedLogin: login,
      syncingClaim: false,
      claimError: claimError,
    );
    return claimError == null;
  }

  Future<WhaleIslandClaimError?> _claimIsland(String token) async {
    try {
      final claim = await ref.read(whaleIslandClaimProvider)(ref, token);
      if (!ref.mounted) return null;
      final egg = ref.read(easterEggProvider.notifier);
      await egg.ready;
      egg.recordWhaleIslandClaim(claim);
      return null;
    } on WhaleIslandClaimException catch (e) {
      return e.error;
    } on Object {
      return WhaleIslandClaimError.networkError;
    }
  }
}
