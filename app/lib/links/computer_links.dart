import 'dart:async';

import 'package:dsh_remote/dsh_remote.dart' show GatewayPairLink;
import 'package:flutter/material.dart';

import '../ui/remote/pairing_page.dart';
import 'link_router.dart';

/// Routes `dshgo://pair?…`, the code a computer shows, to the page that confirms and pairs it.
VoidCallback registerComputerLinks(LinkRouter router) => router.registerLinkHandler('pair', (uri) async {
  final context = router.context;
  if (GatewayPairLink.tryParse(uri.toString()) == null || context == null || !context.mounted) return false;
  unawaited(Navigator.of(context).push(RemotePairingPage.route(link: uri.toString())));
  return true;
});
