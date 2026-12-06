// Verifies a person's GitHub Star on `ccch1mneyyy/dsh-go` using the zero-scope
// GitHub OAuth credential shared with Creative Workshop (`workshopAccountProvider`).

import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../update/update_config.dart' show updateRepo;
import '../workshop/workshop_models.dart';
import 'easter_egg_state.dart';
import 'star_prompt.dart';
import 'workshop_account_state.dart';

enum StargazerVerifyPhase {
  idle,
  checking,
  notStarred,
  authRequired,
  unconfigured,
  networkError,
  verified,
}

class StargazerVerifyState {
  const StargazerVerifyState({
    this.phase = StargazerVerifyPhase.idle,
    this.checkedLogin,
    this.newlyForged = false,
  });

  final StargazerVerifyPhase phase;
  final String? checkedLogin;
  final bool newlyForged;
}

/// Injectable backend check for widget tests; defaults to real `GitHubDeviceFlow.checkRepoStarred`.
typedef StargazerRepoCheck = Future<({bool starred, int? starredAtMs})> Function(Ref ref, String token);

final stargazerRepoCheckProvider = Provider<StargazerRepoCheck>((_) {
  return (ref, token) => ref.read(workshopGitHubProvider).checkRepoStarred(token, updateRepo);
});

final stargazerVerifyProvider = NotifierProvider.autoDispose<StargazerVerifyController, StargazerVerifyState>(
  StargazerVerifyController.new,
);

class StargazerVerifyController extends Notifier<StargazerVerifyState> {
  @override
  StargazerVerifyState build() {
    final existing = ref.read(easterEggProvider).stargazer;
    if (existing != null) {
      return StargazerVerifyState(
        phase: StargazerVerifyPhase.verified,
        checkedLogin: existing.login,
      );
    }
    return const StargazerVerifyState();
  }

  /// Verifies the signed-in GitHub account's star status. Returns `true` when verified.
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
      final newlyForged = egg.recordVerifiedStargazer(
        githubId: id,
        login: login,
        starredAtMs: res.starredAtMs,
      );
      unawaited(ref.read(starPromptProvider.notifier).finish());
      if (!ref.mounted) return true;
      state = StargazerVerifyState(
        phase: StargazerVerifyPhase.verified,
        checkedLogin: login,
        newlyForged: newlyForged,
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
}
