import 'package:dsh_app/companion/social/social_models.dart';
import 'package:dsh_app/ui/companion/social/porch_page.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../chat/support/harness.dart';
import 'social_fakes.dart';

void main() {
  final many = [
    ...sampleNeighbors,
    for (final (i, name) in ['海盐', '珊瑚', '小雾'].indexed)
      SocialNeighbor(
        card: SocialCard(fishId: 'f$i', fishName: name, ownerAlias: '阿$name', tags: const ['潜水']),
        pairedAt: DateTime(2026, 12, 9),
      ),
  ];

  Future<FakeSocialController> openPorch(WidgetTester tester, List<SocialNeighbor> neighbors) async {
    final social = FakeSocialController(
      CompanionSocialState(ready: true, card: sampleMyCard, neighbors: neighbors),
    );
    await tester.pumpWidget(
      testApp(
        const Scaffold(body: PorchPage(herName: '鲸鱼娘')),
        overrides: [
          companionSocialProvider.overrideWith(() => social),
          oceanPulseProvider.overrideWith((ref) => Stream.value(const OceanPulse(online: 3, today: 12))),
        ],
      ),
    );
    await tester.pump(const Duration(milliseconds: 500));
    return social;
  }

  testWidgets('a few neighbors need no search field', (tester) async {
    await openPorch(tester, sampleNeighbors);
    expect(find.widgetWithText(TextField, '找邻居：名字、称呼或标签'), findsNothing);
  });

  testWidgets('many neighbors can be found by name, owner or tag', (tester) async {
    await openPorch(tester, many);
    final search = find.widgetWithText(TextField, '找邻居：名字、称呼或标签');
    await tester.ensureVisible(search);

    await tester.enterText(search, '阿珊');
    await tester.pump();
    expect(find.text('珊瑚'), findsOneWidget);
    expect(find.text('海盐'), findsNothing);
    expect(find.text(sampleNeighbors.first.card.fishName), findsNothing);

    await tester.enterText(search, '潜水');
    await tester.pump();
    for (final name in ['海盐', '珊瑚', '小雾']) {
      expect(find.text(name), findsOneWidget);
    }

    await tester.enterText(search, '没有这个人');
    await tester.pump();
    expect(find.text('没有对得上「没有这个人」的邻居'), findsOneWidget);
  });

  testWidgets('a long press pins a neighbor to the top', (tester) async {
    final social = await openPorch(tester, sampleNeighbors);
    final last = sampleNeighbors.last.card;
    await tester.ensureVisible(find.text(last.fishName));
    await tester.pump(const Duration(milliseconds: 500));
    await tester.longPress(find.text(last.fishName));
    await tester.pump();
    expect(social.calls, contains('pin ${last.fishId}'));
    expect(social.state.neighbors.first.card.fishId, last.fishId);
    expect(find.text('已置顶'), findsOneWidget);
    // The row itself says so, apart from the passing notice.
    expect(find.bySemanticsLabel('${last.fishName}, 已置顶'), findsOneWidget);
  });
}
