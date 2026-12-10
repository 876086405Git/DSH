import 'dart:convert';

import 'package:dsh_app/companion/companion_light.dart' show CompanionHostError, CompanionHostFailure;
import 'package:dsh_app/companion/companion_memory_worker.dart' show CompanionAuxiliaryReply, CompanionMemoryTransport;
import 'package:dsh_app/companion/social/social_models.dart';
import 'package:dsh_app/state/companion_agent_state.dart' show companionSocialRouteProvider;
import 'package:dsh_app/state/settings_state.dart' show AppSettings, settingsProvider;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

/// Her Host route as the porch sees it: any provider, no phone key behind it.
class _HostRoute implements CompanionMemoryTransport {
  final requests = <({String requestId, String category})>[];

  @override
  bool get configured => true;
  @override
  String get provider => 'openrouter';
  @override
  String get model => 'deepseek/deepseek-v4.1-flash-1017-free';

  @override
  Future<CompanionAuxiliaryReply> call({
    required String requestId,
    String? reservedModel,
    required String category,
    required String system,
    required String input,
    required int maxTokens,
    required Future<void> cancelled,
    required void Function() onDispatchUncertain,
    required void Function() onSent,
    required void Function(Map<String, Object?>) onUsage,
  }) async {
    requests.add((requestId: requestId, category: category));
    return CompanionAuxiliaryReply(
      text: jsonEncode({
        'publicPersona': '在窗台上晒太阳。',
        'tags': ['晒太阳'],
        'greetingLine': '进来坐坐吧。',
      }),
      terminal: 'complete',
      complete: true,
    );
  }
}

ProviderContainer _porch(Future<CompanionMemoryTransport> Function() route) {
  final container = ProviderContainer(
    overrides: [
      companionSocialRouteProvider.overrideWithValue(route),
      // No DeepSeek key: only her own route can draft.
      settingsProvider.overrideWithBuild((_, _) => const AppSettings()),
    ],
  );
  addTearDown(container.dispose);
  return container;
}

void main() {
  const base = SocialCard(fishId: 'f', fishName: '鹅鲸', ownerAlias: 'Q');

  test('a card drafts through her own route with no DeepSeek key, as a followup a Host accepts', () async {
    final route = _HostRoute();
    final drafter = _porch(() async => route).read(socialCardDrafterProvider);
    final first = await drafter.draft(base: base, persona: '', variant: 0);
    await drafter.draft(base: base, persona: '', variant: 1);

    expect(first.greetingLine, '进来坐坐吧。');
    expect(route.requests.map((r) => r.category), everyElement('followup'));
    // A Host refuses an ID it has seen before, so a relaunch can't start again from social-0.
    final ids = route.requests.map((r) => r.requestId).toList();
    expect(ids.toSet(), hasLength(2));
    expect(ids, everyElement(matches(RegExp(r'^social-\d{13,}-\d+$'))));
  });

  test('a Host she can not reach reads as offline, not as a missing model', () async {
    final drafter = _porch(() async => throw const CompanionHostError(CompanionHostFailure.disconnected))
        .read(socialCardDrafterProvider);
    await expectLater(
      drafter.draft(base: base, persona: '', variant: 0),
      throwsA(isA<SocialException>().having((e) => e.failure, 'failure', SocialFailure.offline)),
    );
  });
}
