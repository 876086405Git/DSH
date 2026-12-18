// Incoming app links (`dshgo://…`, the https landing
// links once App Links are verified) and files opened with / shared to the
// app, routed to the feature that owns them. Native side:
// android/.../links/LinksPlugin.kt (MethodChannel `dsh/links`).
//
// ── For features ────────────────────────────────────────────────────────────
//
//   final router = ref.read(linkRouterProvider);
//   final off = router.registerLinkHandler('forum', (uri) async {
//     … ;
//     return true; // took it; false → the calm 「无法打开这个链接」 toast
//   });
//   router.registerLinkHandler('forum/auth', …); // host + path prefix, longest wins
//   router.registerLinkHandler('example.com/s', …); // https: the URL's host
//   router.registerFileHandler('dshgo', (file) async { … }); // file:// by extension
//   router.registerFileFallback((file) async { … }); // files no extension claims
//   off(); // unregister
//
//   router.context — a BuildContext under the home route (sheets, dialogs,
//   toasts), null while the home shell isn't on screen.
//
// Reserved hosts: `share` (分享码, lib/share_code), `forum` (community login,
// e.g. `dshgo://forum/auth?payload=…`), `open` (a page of the app,
// links/page_links.dart), and the share host's own name for
// hosted conversation links (`dshgo://go.dshtui.com/c/…`, the same as its
// https links; registered by [LinkHost] itself, lib/ui/share_hosted/) and
// the official market's plugin pages (`dshgo://go.dshtui.com/p/…`,
// links/plugin_links.dart).
//
// ── Delivery ────────────────────────────────────────────────────────────────
//
// - Every link and file is dispatched exactly once, including the one that
//   cold-started the app ([AppLinks.links] holds arrivals until its first
//   listener, the router; the native side marks the launch intent as taken).
// - Nothing is dispatched until [LinkHost] is on screen (it sits in the home
//   shell): links that arrive during the splash or onboarding wait.
// - A link with no matching handler waits until one registers, for up to
//   [LinkRouter.grace] after [LinkHost] first appears, then gets the toast.
//   So register at startup — in a widget or provider the home shell builds —
//   not when a page opens; that covers links that cold-start the app (e.g. a
//   browser sign-in that returns after Android killed the app).
// - After that window, unhandled links get the toast right away.
// - A handler that throws counts as `false`.

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../companion/social/social_models.dart' show resumeExistingSocial;
import '../state/sessions_state.dart' show currentSessionProvider;
import '../state/slim_mode_state.dart';
import '../ui/share_hosted/hosted_link_host.dart' show registerHostedLinks;
import 'link_router.dart';
import 'page_links.dart' show pageLinkResolverProvider, registerPageLinks;
import 'plugin_links.dart' show registerPluginLinks;
import 'computer_links.dart';
import 'social_invite_links.dart';

export 'link_router.dart';

/// Put it once inside the home route (the home shell's stack, next to the
/// notification host). It draws nothing: it gives the router its context and
/// shows the toast for links nobody takes.
class LinkHost extends ConsumerStatefulWidget {
  const LinkHost({super.key});

  @override
  ConsumerState<LinkHost> createState() => _LinkHostState();
}

class _LinkHostState extends ConsumerState<LinkHost> {
  late final LinkRouter _router;
  late final VoidCallback _offHosted;
  late final VoidCallback _offPlugins;
  late final VoidCallback _offPages;
  late final VoidCallback _offSocial;
  late final VoidCallback _offComputers;

  @override
  void initState() {
    super.initState();
    _router = ref.read(linkRouterProvider);
    _offComputers = registerComputerLinks(_router);
    _offSocial = registerSocialInviteLinks(_router, ref.read(pendingSocialInviteProvider.notifier));
    unawaited(resumeExistingSocial(ref));
    // Her room back from 精简模式: the porch syncs again without a restart.
    ref.listenManual(slimModeProvider.select((s) => s.shows(SlimFeature.companion)), (was, shown) {
      if (was == false && shown) unawaited(resumeExistingSocial(ref));
    });
    // Hosted conversation links: no feature page owns them, the replay opens.
    _offHosted = registerHostedLinks(_router);
    // A plugin's page in the official market: its detail sheet.
    _offPlugins = registerPluginLinks(_router);
    // `dshgo://open/<page>`: the guide's links to the app's own pages.
    _offPages = registerPageLinks(
      _router,
      session: () => ref.read(currentSessionProvider),
      page: ref.read(pageLinkResolverProvider),
    );
    // After the first frame: the home route is laid out before a sheet opens.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _router.attach(context, toast: _toast);
    });
  }

  void _toast(String message) {
    if (!mounted) return;
    ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(content: Text(message)));
  }

  @override
  void dispose() {
    _offSocial();
    _offComputers();
    _offHosted();
    _offPlugins();
    _offPages();
    _router.detach(context);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => const SizedBox.shrink();
}
