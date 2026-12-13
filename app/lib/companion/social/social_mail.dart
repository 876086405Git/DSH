import 'dart:convert';
import 'dart:typed_data';

import 'package:dsh_remote/dsh_remote.dart' show NoiseIkSession, NoiseRole, NoiseSessionError;

import 'social_card_codec.dart';
import 'social_identity.dart';
import 'social_public_text.dart';
import 'social_visit_mail.dart';

const maxSocialMailBytes = 8192;
// IK message one has a 32-byte ephemeral, a 48-byte sealed static and a 16-byte payload tag.
const _firstMessageOverhead = 96;

typedef SocialMail = ({String kind, SignedSocialCard from, int at, Map<String, Object?> body});

List<int> _prologue(String fishId) => utf8.encode('dsh.fish.mail.v1\n$fishId');

/// Size of the complete encrypted envelope, without performing a handshake.
/// Validation remains at the send/receive boundary.
int socialMailByteLength({
  required Map<String, Object?> from,
  required String kind,
  required int at,
  required Map<String, Object?> body,
}) => _mailPayload(from, kind, at, body).length + _firstMessageOverhead;

List<int> _mailPayload(Map<String, Object?> from, String kind, int at, Map<String, Object?> body) =>
    utf8.encode(jsonEncode({'v': 1, 'kind': kind, 'from': from, 'at': at, 'body': body}));

Uint8List sealSocialMail({
  required SocialIdentity self,
  required SignedSocialCard from,
  required SignedSocialCard to,
  required String kind,
  required int at,
  required Map<String, Object?> body,
}) {
  if (from.signingKey != self.signingKey || from.publicKey != self.publicKey) {
    throw const FormatException('Mail sender and card do not match');
  }
  _checkContent(kind, at, body);
  final payload = _mailPayload(from.json, kind, at, body);
  if (payload.length + _firstMessageOverhead > maxSocialMailBytes) {
    throw const FormatException('Mail frame exceeds 8 KiB');
  }
  return self.withExchangeKey((key) {
    final session = NoiseIkSession(
      role: NoiseRole.initiator,
      localPrivateKey: key.privateKeyBase64Url,
      localPublicKey: key.publicKeyBase64Url,
      remotePublicKey: to.publicKey,
      prologue: _prologue(to.card.fishId),
    );
    try {
      return session.writeHandshake(payload);
    } on NoiseSessionError {
      throw const FormatException('Invalid peer encryption key');
    } finally {
      session.destroy();
    }
  });
}

Future<SocialMail> openSocialMail(
  SocialIdentity self,
  Uint8List frame, {
  SocialCardCodec codec = const SocialCardCodec(),
}) async {
  if (frame.length > maxSocialMailBytes) throw const FormatException('Mail frame exceeds 8 KiB');
  if (frame.length < _firstMessageOverhead) throw const FormatException('Invalid mail ciphertext');
  final ({Uint8List payload, Uint8List senderPublicKey}) opened;
  try {
    opened = self.withExchangeKey(
      (key) => NoiseIkSession.openFirstMessage(recipient: key, prologue: _prologue(self.fishId), message: frame),
    );
  } on NoiseSessionError {
    throw const FormatException('Invalid mail ciphertext');
  }
  final raw = jsonDecode(utf8.decode(opened.payload));
  if (raw is! Map<String, dynamic> || raw['v'] is! int || raw['v'] != 1) {
    throw const FormatException('Unsupported mail envelope');
  }
  final kind = raw['kind'];
  final at = raw['at'];
  final body = raw['body'];
  if (kind is! String || at is! int || body is! Map<String, dynamic>) {
    throw const FormatException('Invalid mail envelope');
  }
  final from = await codec.verify(raw['from']);
  if (from.publicKey != encodeSocialBase64(opened.senderPublicKey)) {
    throw const FormatException('Mail sender and card do not match');
  }
  _checkContent(kind, at, body);
  checkSocialTextEncoding([...socialCardText(from.card), from.card.island?.handle, body]);
  return (kind: kind, from: from, at: at, body: body);
}

bool _timestamp(Object? value) => value is int && value >= 0 && value <= 8640000000000000;

void _checkContent(String kind, int at, Map<String, Object?> body) {
  if (!_timestamp(at)) throw const FormatException('Invalid mail timestamp');
  switch (kind) {
    case 'pair':
    case 'pair_ok':
      final token = body['token'];
      if (body.length != 1 || token is! String) throw const FormatException('Invalid pairing body');
      decodeSocialBase64(token, 16);
      return;
    case 'pair_no':
      final token = body['token'];
      if (body.length != 2 || token is! String || !const {'expired', 'used', 'invalid'}.contains(body['reason'])) {
        throw const FormatException('Invalid pairing refusal body');
      }
      decodeSocialBase64(token, 16);
      return;
    case 'card':
      if (body.isNotEmpty) throw const FormatException('Unexpected mail body fields');
      return;
    case 'visit_open':
    case 'visit_decline':
    case 'visit_reply':
    case 'visit_end':
      checkSocialVisitContent(kind, body);
      return;
    case 'postcard':
      final id = body['id'];
      final transcript = body['transcript'];
      if (body.length != 6 ||
          id is! String ||
          id.isEmpty ||
          !_timestamp(body['at']) ||
          body['reportForHostOwner'] is! String ||
          body['guestGift'] is! String ||
          body['hostGift'] is! String ||
          transcript is! List ||
          transcript.length > 8) {
        throw const FormatException('Invalid postcard body');
      }
      for (final line in transcript) {
        if (line is! Map ||
            line.length != 2 ||
            line['text'] is! String ||
            (line['speaker'] != 'guest' && line['speaker'] != 'host')) {
          throw const FormatException('Invalid postcard transcript');
        }
      }
      return;
    default:
      throw const FormatException('Unknown mail kind');
  }
}
