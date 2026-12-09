import 'package:flutter/foundation.dart' show VoidCallback;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../companion/social/social_invite_code.dart';
import 'link_router.dart';

/// An incoming invite waits in memory until the person confirms or dismisses it.
final pendingSocialInviteProvider = NotifierProvider<PendingSocialInvite, Uri?>(PendingSocialInvite.new);

class PendingSocialInvite extends Notifier<Uri?> {
  @override
  Uri? build() => null;

  Future<bool> _offer(Uri uri) async {
    if (SocialInviteCode.parse(uri) == null) return false;
    state = uri;
    return true;
  }

  /// Closing a confirmation for A must preserve B if B arrived in the meantime.
  void clear(Uri shown) {
    if (state == shown) state = null;
  }
}

VoidCallback registerSocialInviteLinks(LinkRouter router, PendingSocialInvite pending) {
  final off = [for (final host in SocialInviteCode.hosts) router.registerLinkHandler('$host/f', pending._offer)];
  return () {
    for (final unregister in off) {
      unregister();
    }
  };
}
