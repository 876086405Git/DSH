import '../../diagnostics/redact.dart';
import '../../share_code/conversation_redact.dart' show redactPaths;
import 'social_types.dart';

final _email = RegExp(r'[\w.+%-]+@[\w.-]+\.[a-zA-Z]{2,}');
final _phone = RegExp(r'(?<![\dA-Za-z])(?:\+?[1-9][\d ().-]{5,}\d)(?![\dA-Za-z])');
final _file = RegExp(
  r'''(?:file://[^\s"'<>]+|'''
  r'''(?:(?<![A-Za-z0-9_.:~/\\])(?:[A-Za-z]:[\\/]|\\\\|~/|\.\.?/|/(?=[^\s\x00-\x1f<>"'，。！？；、]*/))|'''
  r'''(?<![\p{L}\p{M}\p{N}_.:~/\\])/)[^\s<>"'，。]+|'''
  r'''/(?:Users|home|storage|data|sdcard|private|var|tmp|root|mnt)/[^\s"'<>，。]+)''',
  unicode: true,
);

String socialPublicText(String text) => redactPaths(
  redactDiagnostics(text)
      .replaceAll(_email, redactionMark)
      .replaceAllMapped(_phone, (m) {
        final digits = m[0]!.replaceAll(RegExp(r'\D'), '');
        return digits.length >= 7 ? redactionMark : m[0]!;
      })
      .replaceAll(_file, redactionMark),
);

void requirePublicText(Iterable<String> fields) {
  for (final text in fields) {
    if (socialPublicText(text) != text) throw const SocialException(SocialFailure.privateText);
  }
}

Iterable<String> socialCardText(SocialCard card) => [
  card.fishName,
  card.ownerAlias,
  card.publicPersona,
  card.greetingLine,
  ...card.tags,
  if (card.githubLogin != null) card.githubLogin!,
];
