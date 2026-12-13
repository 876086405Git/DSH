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

  test('phone masking accepts horizontal whitespace without rewriting ordinary prose', () {
    for (final space in [
      '\t',
      '\u00a0',
      '\u1680',
      '\u2000',
      '\u2007',
      '\u2009',
      '\u202f',
      '\u205f',
      '\u3000',
      '\ufeff',
      ' \t\u00a0',
    ]) {
      for (final (raw, expected) in [
        ('Hi 202${space}555${space}0147.', 'Hi •••.'),
        ('Hi +１$space(２０２)${space}555${space}0147.', 'Hi •••.'),
        ('Hi 555${space}0147.', 'Hi •••.'),
        ('Hi 555${space}014.', 'Hi 555${space}014.'),
        ('ID555${space}0147', 'ID555${space}0147'),
        ('555${space}0147ID', '555${space}0147ID'),
        ('Two${space}cups, three${space}chairs.', 'Two${space}cups, three${space}chairs.'),
      ]) {
        for (final clean in [socialInput, socialOutput]) {
          expect(clean(raw), expected, reason: raw);
        }
      }
    }
  });

  test('a tab splits two phone numbers but not the groups of one', () {
    for (final clean in [socialInput, socialOutput]) {
      expect(clean('202 555 0147\t+1 202 555 0148'), '•••\t•••');
      expect(clean('Hi 202\t555 0147.'), 'Hi •••.');
      expect(clean('Hi 5550148\t202\t555\t0147.'), 'Hi •••.');
    }
  });

  test('long runs of phone-like groups are masked in one pass', () {
    for (final gap in [' ', '\t']) {
      expect(socialInput('5550147$gap' * 20000), isNot(contains('555')));
    }
  });

  test('phone masking treats typographic dashes like the ASCII separator', () {
    for (final separator in ['-', '\u2011', '\u2013']) {
      for (final (raw, expected) in [
        ('Hi 202${separator}555${separator}0147.', 'Hi •••.'),
        ('AB${separator}12', 'AB${separator}12'),
        ('2023${separator}2024', '•••'),
      ]) {
        for (final clean in [socialInput, socialOutput]) {
          expect(clean(raw), expected, reason: raw);
        }
      }
    }
  });

  test('phone masking does not join separate lines into a phone number', () {
    for (final lineBreak in ['\r', '\n', '\r\n', '\u000b', '\u000c', '\u0085', '\u2028', '\u2029']) {
      final text = 'Notes: 202${lineBreak}555${lineBreak}0147.';
      for (final clean in [socialInput, socialOutput]) {
        expect(clean(text), text);
      }
    }
  });
}
