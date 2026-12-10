import 'dart:async';

import 'package:dsh_app/companion/social/diplomatic_runner.dart';
import 'package:dsh_app/companion/social/social_models.dart';
import 'package:flutter_test/flutter_test.dart';

const _guest = SocialCard(fishId: 'a', fishName: 'Ash', ownerAlias: 'Rowan');
const _host = SocialCard(fishId: 'b', fishName: 'Bee', ownerAlias: 'Kay');

void main() {
  test('a withdrawn outing sends no request', () async {
    var calls = 0;
    final runner = DiplomaticRunner(({required system, required input, required maxTokens, cancelled}) async {
      calls++;
      fail('A pre-cancelled visit dispatched');
    }, () => 'en');
    final cancel = Completer<void>()..complete();
    await expectLater(
      runner.run(guest: _guest, host: _host, gift: VisitGift.tea, cancel: cancel),
      throwsA(isA<VisitCancelled>()),
    );
    expect(calls, 0);
  });

  for (final stage in [1, 2]) {
    test('waits for stage $stage to settle when its owner cancels', () async {
      final waiting = Completer<void>();
      final drain = Completer<void>();
      final receipt = <int>[];
      var calls = 0;
      final runner = DiplomaticRunner(({required system, required input, required maxTokens, cancelled}) async {
        final n = ++calls;
        try {
          if (n < stage) {
            return '{"guestGift":"mint tea","hostGift":"spoon","rounds":[{"guest":"A warm cup?","host":"Come in."}]}';
          }
          waiting.complete();
          await cancelled!;
          await drain.future;
          throw const SocialException(SocialFailure.offline);
        } finally {
          receipt.add(n);
        }
      }, () => 'en');
      final cancel = Completer<void>();
      final outcome = expectLater(
        runner.run(guest: _guest, host: _host, gift: VisitGift.tea, cancel: cancel),
        throwsA(isA<VisitCancelled>()),
      );
      await waiting.future;
      cancel.complete();
      expect(receipt.length, stage - 1);
      drain.complete();
      await outcome;
      expect(receipt, [for (var i = 1; i <= stage; i++) i]);
      expect(calls, stage);
    });
  }

  test('cancellation wins over both a completed reply and a reply that would need a retry', () async {
    for (final reply in [
      '{"guestGift":"mint tea","hostGift":"spoon","rounds":[{"guest":"Tea?","host":"Thanks."}]}',
      '{',
    ]) {
      final cancel = Completer<void>();
      var calls = 0;
      final runner = DiplomaticRunner(({required system, required input, required maxTokens, cancelled}) async {
        calls++;
        cancel.complete();
        return reply;
      }, () => 'en');
      await expectLater(
        runner.run(guest: _guest, host: _host, gift: VisitGift.tea, cancel: cancel),
        throwsA(isA<VisitCancelled>()),
      );
      expect(calls, 1);
    }
  });
}
