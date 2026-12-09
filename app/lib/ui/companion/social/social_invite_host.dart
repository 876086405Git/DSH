// A pairing link opened from outside the app (scanned with the camera, tapped
// in a chat) asks the person to confirm before the two companions pair.

import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../links/social_invite_links.dart';
import 'porch_sheets.dart';

/// Sits in the home shell's stack next to [LinkHost]; draws nothing.
class SocialInviteHost extends ConsumerStatefulWidget {
  const SocialInviteHost({super.key});

  @override
  ConsumerState<SocialInviteHost> createState() => _SocialInviteHostState();
}

class _SocialInviteHostState extends ConsumerState<SocialInviteHost> {
  @override
  void initState() {
    super.initState();
    // After the first frame, like the link router: the home route is laid out
    // before a sheet opens, and a link that arrived cold is already staged.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) ref.listenManual(pendingSocialInviteProvider, (_, uri) => _confirm(uri), fireImmediately: true);
    });
  }

  void _confirm(Uri? uri) {
    if (uri == null) return;
    final pending = ref.read(pendingSocialInviteProvider.notifier);
    unawaited(showIncomingInviteSheet(context, uri.toString()).whenComplete(() => pending.clear(uri)));
  }

  @override
  Widget build(BuildContext context) => const SizedBox.shrink();
}
