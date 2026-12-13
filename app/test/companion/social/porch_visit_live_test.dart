import 'package:dsh_app/companion/social/social_models.dart';
import 'package:dsh_app/ui/companion/social/porch_page.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../chat/support/harness.dart';
import 'social_fakes.dart';

void main() {
  Future<FakeSocialController> openPorch(WidgetTester tester) async {
    final social = FakeSocialController(
      CompanionSocialState(ready: true, card: sampleMyCard, neighbors: sampleNeighbors),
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

  testWidgets('her trip shows each line as it comes, and whose turn it is', (tester) async {
    final social = await openPorch(tester);
    final host = sampleNeighbors.first.card;
    await social.sendVisit(host.fishId, gift: VisitGift.tea);
    await tester.pump();
    // A trip without a conversation yet shows nothing new.
    expect(find.text('正在串门'), findsNothing);

    const g0 = VisitLine(VisitSpeaker.guest, '我带了点茶来，你家的灯好暖。');
    const h0 = VisitLine(VisitSpeaker.host, '快进来坐，刚好烧了水。');
    const g1 = VisitLine(VisitSpeaker.guest, '你窗台上那盆是什么？');
    const h1 = VisitLine(VisitSpeaker.host, '是薄荷，掐一片给你带回去。');

    social.converse([g0], waiting: true);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('正在串门'), findsOneWidget);
    expect(find.text(g0.text), findsOneWidget);
    expect(find.text('等${host.fishName}回话…'), findsOneWidget);

    social.converse([g0, h0]);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text(h0.text), findsOneWidget);
    expect(find.text('鲸鱼娘在想下一句…'), findsOneWidget);
    expect(find.text('等${host.fishName}回话…'), findsNothing);

    social.converse([g0, h0, g1, h1]);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    for (final line in [g0, h0, g1, h1]) {
      expect(find.text(line.text), findsOneWidget);
    }
    expect(find.text('鲸鱼娘在写这趟的手账…'), findsOneWidget);
  });

  testWidgets('a line her model did not give waits for the owner to retry', (tester) async {
    final social = await openPorch(tester);
    social.stall();
    await tester.pump();
    expect(find.text('串门时有一句话没说出来'), findsOneWidget);

    await tester.tap(find.text('重试'));
    await tester.pump();
    expect(social.calls, contains('retry'));
    expect(find.text('串门时有一句话没说出来'), findsNothing);
  });

  testWidgets('she hosts visitors by default and keeps your days to herself until allowed', (tester) async {
    final social = await openPorch(tester);
    final hosts = find.text('她自己接待客人');
    final shares = find.text('串门时可以聊起你们的事');
    // Settings sit at the foot of a lazily built list.
    await tester.dragUntilVisible(shares, find.byType(CustomScrollView).last, const Offset(0, -300));
    await tester.pump(const Duration(milliseconds: 500));
    expect(social.state.receiveGuests, isTrue);
    expect(social.state.shareVisitMemories, isFalse);

    await tester.tap(hosts);
    await tester.pump();
    await tester.tap(shares);
    await tester.pump();
    expect(social.state.receiveGuests, isFalse);
    expect(social.state.shareVisitMemories, isTrue);
  });

  testWidgets('she hosts five guests a day in person unless the owner changes it', (tester) async {
    final social = await openPorch(tester);
    final cap = find.text('每天最多亲自接待');
    await tester.dragUntilVisible(cap, find.byType(CustomScrollView).last, const Offset(0, -300));
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.text('5 次'), findsOneWidget);

    await tester.tap(cap);
    await tester.pumpAndSettle();
    await tester.tap(find.text('不限').last);
    await tester.pump();
    expect(social.state.hostDailyCap, isNull);
    await tester.tap(find.text('3 次'));
    await tester.pump();
    expect(social.state.hostDailyCap, 3);
    Navigator.of(tester.element(find.text('3 次').last)).pop();
    await tester.pumpAndSettle();

    // Not hosting at all: there is no limit to set.
    await tester.tap(find.text('她自己接待客人'));
    await tester.pumpAndSettle();
    expect(cap, findsNothing);
  });
}
