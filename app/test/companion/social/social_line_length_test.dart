import 'package:dsh_app/companion/social/social_generation.dart';
import 'package:flutter/widgets.dart' show StringCharacters;
import 'package:flutter_test/flutter_test.dart';

void main() {
  final crossings = [socialInput, socialOutput];

  test('a family emoji sketch under its visible-character limit survives both crossings', () {
    const family = '👩‍👩‍👧‍👧';
    final sketch = family * 200;
    for (final scrub in crossings) {
      final text = scrub(sketch);
      expect(text.length, sketch.length);
      expect(text, sketch);
      expect(socialClip(text, 1200), sketch);
    }
  });

  test('the per-line ceiling counts the ellipsis and leaves later lines intact', () {
    const leaf = 'e\u0301';
    final exact = leaf * 2000;
    for (final scrub in crossings) {
      expect(scrub(exact).characters.length, 2000);
      final text = scrub('$exact$leaf\r\n$exact');
      final lines = text.split('\r\n');
      expect(lines, hasLength(2));
      expect(lines.first.characters.length, 2000);
      expect(lines.first, '${leaf * 1999}…');
      expect(lines.last, exact);
    }
  });

  test('long prose ends on a whole punctuation cluster', () {
    final prose = '${'叶' * 1990}。\u0301${'枝' * 20}';
    for (final scrub in crossings) {
      expect(scrub(prose), '${'叶' * 1990}。\u0301…');
    }
  });
}
