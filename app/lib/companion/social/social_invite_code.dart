import 'dart:math';

import 'social_identity.dart';

class SocialInviteCode {
  const SocialInviteCode._(this.fishId, this.publicKey, this.signingKey, this.token);

  final String fishId, publicKey, signingKey, token;
  static const hosts = {'go.chimneys.ai', 'go.dshtui.com'};

  Uri get link => Uri.https('go.chimneys.ai', '/f').replace(fragment: 'v1.$fishId.$publicKey.$signingKey.$token');

  factory SocialInviteCode.create(SocialIdentity self) =>
      SocialInviteCode._(self.fishId, self.publicKey, self.signingKey, randomSocialId());

  static SocialInviteCode? parse(Uri uri) {
    if (!{'https', 'dshgo'}.contains(uri.scheme) ||
        !hosts.contains(uri.host) ||
        uri.userInfo.isNotEmpty ||
        uri.hasPort ||
        uri.path != '/f' ||
        uri.hasQuery) {
      return null;
    }
    final fields = uri.fragment.split('.');
    if (fields.length != 5 || fields[0] != 'v1') return null;
    try {
      if (fishIdForKey(decodeSocialBase64(fields[3], 32)) != fields[1]) return null;
      decodeSocialBase64(fields[2], 32);
      decodeSocialBase64(fields[4], 16);
      return SocialInviteCode._(fields[1], fields[2], fields[3], fields[4]);
    } on FormatException {
      return null;
    }
  }

  // A copied share message may wrap the URL in prose or punctuation.
  static final _candidate = RegExp(
    r'(?<![A-Za-z0-9_+./@?=%&-])((?:https|dshgo)://(?:go\.chimneys\.ai|go\.dshtui\.com)/f#'
    r'v1\.[a-f0-9]{20}\.[A-Za-z0-9_-]{43}\.[A-Za-z0-9_-]{43}\.[A-Za-z0-9_-]{22})'
    r'''(?=$|[\s)\]】」>），。！？,!?;'"”’]|[^\x00-\x7F]|\.(?:$|\s))''',
    caseSensitive: false,
  );
  static SocialInviteCode? fromText(String text) {
    for (final match in _candidate.allMatches(text.trim())) {
      final uri = Uri.tryParse(match[1]!);
      if (uri == null) continue;
      final code = parse(uri);
      if (code != null) return code;
    }
    return null;
  }
}

String randomSocialId() {
  final random = Random.secure();
  return encodeSocialBase64(List.generate(16, (_) => random.nextInt(256)));
}
