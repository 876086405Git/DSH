import 'package:dsh_app/companion/social/social_models.dart';
import 'package:dsh_app/companion/social/visit_gift_ideas.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('every gift supplies two distinct suggestions in the local language', () {
    final han = RegExp(r'[\u3400-\u9fff]');
    for (final gift in VisitGift.values) {
      for (final english in [false, true]) {
        final names = visitGiftIdeas(gift, english: english);
        expect(names, hasLength(2));
        expect(names.toSet(), hasLength(2));
        for (final name in names) {
          expect(name.isNotEmpty, isTrue);
          expect(han.hasMatch(name), !english);
        }
      }
    }
  });
}
