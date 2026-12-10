// Standalone Android build target. Force-stop and launch the same install
// between phases; read only files/social-probe/result.json with adb run-as.
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:dsh_app/companion/social/social_card_codec.dart';
import 'package:dsh_app/companion/social/social_identity.dart';
import 'package:dsh_app/companion/social/social_mail.dart';
import 'package:dsh_app/companion/social/social_store.dart';
import 'package:dsh_app/companion/social/social_types.dart';
import 'package:dsh_app/remote/secret_store.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path_provider/path_provider.dart';
import 'package:sqlite3/sqlite3.dart';

void _write(File target, Map<String, Object?> value) {
  final next = File('${target.path}.tmp')..writeAsStringSync(jsonEncode(value), flush: true);
  next.renameSync(target.path);
}

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const SizedBox.shrink());
  final providers = ProviderContainer();
  final dir = Directory('${(await getApplicationSupportDirectory()).path}/social-probe')..createSync(recursive: true);
  final result = File('${dir.path}/result.json');
  final pins = File('${dir.path}/public-fixture.json');
  var phase = 1;
  SocialStore? store;
  try {
    if (result.existsSync()) {
      final last = jsonDecode(result.readAsStringSync()) as Map;
      phase = min(3, (last['phase'] as int) + (last['ok'] == true ? 1 : 0));
    }
    final self = await providers.read(socialIdentityProvider.future);
    final challenge = utf8.encode('dsh.social.restart.probe.v1');
    const token = 'AAAAAAAAAAAAAAAAAAAAAA'; // Synthetic, used only in this isolated DB.
    const codec = SocialCardCodec();
    if (!pins.existsSync() && phase == 1) {
      final peer = await SocialIdentity.load(MemorySecretStore());
      Future<SignedSocialCard> card(SocialIdentity id) =>
          codec.sign(SocialCard(fishId: id.fishId, fishName: 'probe', ownerAlias: ''), id, updatedAtMs: 1);
      final to = await card(peer);
      final reply = sealSocialMail(
        self: self,
        from: await card(self),
        to: to,
        kind: 'pair_ok',
        at: 1,
        body: {'token': token},
      );
      _write(pins, {
        'fish': self.fishId,
        'ed': self.signingKey,
        'x': self.publicKey,
        'signature': await self.sign(challenge),
        'peer': to.json,
        'reply': encodeSocialBase64(reply),
      });
    }
    final pin = jsonDecode(pins.readAsStringSync()) as Map;
    final keysMatch = self.fishId == pin['fish'] && self.signingKey == pin['ed'] && self.publicKey == pin['x'];
    final pinned = pin['ed'] as String;
    final signatureMatches =
        await SocialIdentity.verify(challenge, signature: pin['signature'] as String, signingKey: pinned) &&
        await SocialIdentity.verify(challenge, signature: await self.sign(challenge), signingKey: pinned);
    if (!keysMatch || !signatureMatches) {
      _write(result, {'phase': phase, 'ok': false, 'keysMatch': keysMatch, 'signatureMatches': signatureMatches});
      return;
    }
    final sql = sqlite3.open('${dir.path}/social.sqlite');
    final db = store = SocialStore(sql);
    db.bindIdentity(self.fishId);
    final peer = await codec.verify(pin['peer']);
    final encoded = pin['reply'] as String;
    final reply = base64Url.decode(base64Url.normalize(encoded));
    // The probe exercises restart, independent of how long the operator takes.
    final now = DateTime.utc(2026, 1, 1);
    if (phase == 1 && sql.select('SELECT 1 FROM invites LIMIT 1').isEmpty) {
      db.issueInvite(token, now.add(SocialStore.inviteLifetime));
    }
    bool redeem() => db.redeemInvite(
      token,
      peer.card,
      peer.json,
      now,
      reply,
      rejection: (_) => throw StateError('Unexpected probe invitation rejection'),
    );
    final wasUsed = sql.select('SELECT used FROM invites').single['used'] == 1;
    final first = phase > 1 && redeem();
    final repeat = phase > 1 && redeem();
    final pending = db.pendingMail();
    final peerPresent = db.neighborWire(peer.card.fishId) != null;
    final invites = sql.select('SELECT used,accepted_by FROM invites');
    final consumedOnce =
        invites.length == 1 && invites.single['used'] == 1 && invites.single['accepted_by'] == peer.card.fishId;
    final transactionMatches = phase == 1
        ? !peerPresent && pending.isEmpty
        : peerPresent &&
              first &&
              repeat &&
              pending.length == 1 &&
              pending.single.fishId == peer.card.fishId &&
              encodeSocialBase64(pending.single.frame) == encoded &&
              consumedOnce &&
              (phase != 3 || wasUsed);
    _write(result, {
      'phase': phase,
      'ok': transactionMatches,
      'keysMatch': keysMatch,
      'signatureMatches': signatureMatches,
      'transactionMatches': transactionMatches,
      if (phase > 1) 'redeemedNow': first && !wasUsed,
      if (phase > 1) 'duplicateRejected': !repeat,
    });
  } catch (error) {
    _write(result, {'phase': phase, 'ok': false, 'failureType': error.runtimeType.toString()});
  } finally {
    store?.close();
    providers.dispose();
  }
}
