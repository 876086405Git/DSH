import 'package:flutter/widgets.dart' show StringCharacters;

import 'social_identity.dart';
import 'social_public_text.dart';
import 'social_types.dart';

/// These bounds match the runner's character budgets and the porch's note.
/// The complete UTF-8 envelope still has to fit the existing 8 KiB mail limit.
void checkSocialVisitContent(String kind, Map<String, Object?> body) {
  final id = body['id'];
  if (id is! String) throw const FormatException('Invalid visit identity');
  decodeSocialBase64(id, 16);
  switch (kind) {
    case 'visit_open':
      final gift = body['gift'];
      if (body.length != 7 ||
          !body.containsKey('note') ||
          !_timestamp(body['startedAt']) ||
          !_timestamp(body['hostStamp']) ||
          !VisitGift.values.any((value) => value.name == gift)) {
        throw const FormatException('Invalid visit opening');
      }
      _text(body['text'], 120);
      _text(body['guestGift'], 40, empty: gift == 'none');
      if (gift == 'none' && body['guestGift'] != '') throw const FormatException('Unexpected guest gift');
      if (body['note'] != null) _text(body['note'], 40, empty: true);
      return;
    case 'visit_decline':
      if (body.length != 2 || body['turn'] is! int || body['turn'] != 1) {
        throw const FormatException('Invalid visit decline');
      }
      return;
    case 'visit_reply':
      final turn = body['turn'];
      if (body.length != 4 || !body.containsKey('giftName') || turn is! int || turn < 1 || turn > 3) {
        throw const FormatException('Invalid visit turn');
      }
      _text(body['text'], 120);
      if (turn == 1) {
        _text(body['giftName'], 40);
      } else if (body['giftName'] != null) {
        throw const FormatException('Visit gift is already fixed');
      }
      return;
    case 'visit_end':
      final realCount = body['realCount'];
      final transcript = body['transcript'];
      if (body.length != 7 ||
          !body.containsKey('reportForHostOwner') ||
          !_timestamp(body['at']) ||
          realCount is! int ||
          realCount < 0 ||
          realCount > 4 ||
          transcript is! List ||
          transcript.length != 4) {
        throw const FormatException('Invalid visit ending');
      }
      _text(body['guestGift'], 40, empty: true);
      _text(body['hostGift'], 40);
      for (var i = 0; i < transcript.length; i++) {
        final line = transcript[i];
        if (line is! Map || line.length != 2 || line['speaker'] != (i.isEven ? 'guest' : 'host')) {
          throw const FormatException('Invalid visit transcript');
        }
        _text(line['text'], 120);
      }
      if (realCount == 4) {
        if (body['reportForHostOwner'] != null) throw const FormatException('Unexpected fallback report');
      } else {
        _text(body['reportForHostOwner'], null);
      }
      return;
  }
}

bool _timestamp(Object? value) => value is int && value >= 0 && value <= 8640000000000000;

void _text(Object? value, int? limit, {bool empty = false}) {
  if (value is! String || (!empty && value.trim().isEmpty) || (limit != null && value.characters.length > limit)) {
    throw const FormatException('Invalid public visit text');
  }
  try {
    requirePublicText([value]);
  } on SocialException {
    throw const FormatException('Private visit text');
  }
}
