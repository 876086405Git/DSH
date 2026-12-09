import 'package:dsh_app/companion/social/social_generation.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('public sketches keep unbroken text before a masked contact and mixed-case web address', () {
    final prose = '叶' * 1100;
    for (final clean in [socialInput, socialOutput]) {
      expect(clean(prose), prose);
      expect(clean('a@b.test+tea@c.test'), '••••••');
      expect(clean('$prose 盆边.cha+信@小院.example。'), '$prose •••。');
      expect(clean('$prose WWW.FERN.EXAMPLE/path。'), '$prose •••。');
      expect(clean('$prose DshGo://post/1。'), '$prose •••。');
    }
  });

  test('phone masking includes fullwidth digits with the same length and word boundaries', () {
    for (final (raw, expected) in [
      ('联系我 +８６ １３８ １２３４ ５６７８', '联系我 •••'),
      ('混合 +１ (2３4) ５6７。', '混合 •••。'),
      ('数字 １２３４５６７８９０１２３４５', '数字 •••'),
      ('数字 １２３４５６', '数字 １２３４５６'),
      ('数字 １２３４５６７８９０１２３４５６', '数字 １２３４５６７８９０１２３４５６'),
      ('带２杯茶，坐第3张凳子。', '带２杯茶，坐第3张凳子。'),
      ('ID１２３４５６７', 'ID１２３４５６７'),
      ('１２３４５６７id', '１２３４５６７id'),
    ]) {
      for (final clean in [socialInput, socialOutput]) {
        expect(clean(raw), expected, reason: raw);
      }
    }
  });
}
