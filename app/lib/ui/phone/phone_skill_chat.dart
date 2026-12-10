import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../state/hosts_state.dart';
import '../../state/sessions_state.dart';

/// A saved phone skill and its source session belong to the local Android engine.
Future<void> openLocalPhoneSkillChat(BuildContext context, void Function(ProviderContainer) open) async {
  if (ModalRoute.of(context)?.isCurrent != true) return;
  final container = ProviderScope.containerOf(context, listen: false);
  final navigator = Navigator.of(context);
  final host = container.read(activeHostProvider);
  late Route<dynamic> root;
  navigator.popUntil((route) {
    root = route;
    return route.isFirst;
  });
  if (!host.isLocal && container.read(currentSessionProvider) != null) {
    final session = container.read(currentSessionProvider.notifier)..select(null);
    final revision = session.selectionRevision;
    // Release the old chat's subscription before switching its client.
    await WidgetsBinding.instance.endOfFrame;
    if (!navigator.mounted ||
        !root.isCurrent ||
        !identical(ProviderScope.containerOf(navigator.context, listen: false), container) ||
        container.read(activeHostProvider) != host ||
        session.selectionRevision != revision) {
      return;
    }
  }
  container.read(activeHostProvider.notifier).select(HostRef.local);
  open(container);
}
