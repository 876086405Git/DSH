import 'package:dsh_app/companion/social/social_generation.dart';
import 'package:dsh_app/diagnostics/redact.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final crossings = [socialInput, socialOutput];
  test('a numeric part does not split a recognized synthetic credential', () {
    const tail = 'OpaqueTailFixture';
    final sample = 'sk-${'3' * 10}-${tail}7';
    expect(redactDiagnostics(sample), isNot(contains(tail)));
    for (final clean in crossings) {
      expect(clean('A leaf. $sample A cup.'), isNot(contains(tail)));
    }
  });

  test('recognizes a contact after terminal styling is removed', () {
    for (final clean in crossings) {
      final text = clean('Mail river@re\x1b[32med.example by noon.');
      expect(text, isNot(contains('river@')));
      expect(text, isNot(contains('reed.example')));
      expect(text, contains('by noon.'));
    }
  });

  test('a line boundary cannot make a synthetic credential look like ordinary prose', () {
    const marker = 'fixtureHead';
    final sample = '${' ' * (maxLineLength - 12)}sk-$marker${'n' * 40}5';
    for (final clean in crossings) {
      expect(clean(sample), isNot(contains('fixtureH')));
    }
    // Diagnostics retain the historical per-line size limit.
    expect(redactDiagnostics('a' * (maxLineLength + 10)), '${'a' * maxLineLength}…');
  });
}
