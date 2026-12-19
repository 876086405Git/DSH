// Opening the terminal from anywhere, the same way: from a DSH chat, an
// external agent's chat, or a place that shows a command to run on the Host.

import 'dart:async';

import 'package:dsh_client/dsh_client.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../l10n/l10n.dart';
import '../../root/root_terminal_backend.dart' show rootTerminalOwner;
import '../../state/root_state.dart';
import '../../state/sessions_state.dart';
import '../../state/terminal_state.dart';
import '../common/risk_notice.dart';
import 'terminal_page.dart';

/// [path] as one word for a POSIX shell.
String shellQuoted(String path) => "'${path.replaceAll("'", r"'\''")}'";

/// Opens the terminal: in [cwd] when given, with [command] typed but not run
/// (the person presses Enter). In a DSH chat ([sessionId]) it is that chat's
/// terminal. Outside one it is the Host's own, started in [cwd]; a Host
/// without those lends the terminal of the DSH chat last open on it (or of a
/// new one), and `cd` is typed to get to [cwd].
Future<void> openTerminal(
  BuildContext context,
  WidgetRef ref, {
  String? sessionId,
  String? cwd,
  String? command,
}) async {
  final navigator = Navigator.of(context);
  final messenger = ScaffoldMessenger.maybeOf(context);
  final folder = cwd == null || cwd.isEmpty ? null : cwd;
  final typed = command == null || command.isEmpty ? null : command;
  if (sessionId == null) {
    final onHost = await ref.read(hostTerminalsProvider.future).catchError((Object _) => false);
    if (!navigator.mounted) return;
    if (onHost) {
      unawaited(navigator.push(TerminalPage.route(hostTerminalOwner, input: typed, cwd: folder)));
      return;
    }
  }
  var owner = sessionId ?? ref.read(currentSessionProvider);
  if (owner == null) {
    try {
      owner = await ref.read(sessionsProvider.notifier).create();
    } catch (_) {
      messenger?.showSnackBar(SnackBar(content: Text(appL10n.terminalOpenFailed)));
      return;
    }
  }
  if (!navigator.mounted) return;
  final input = [if (folder != null) 'cd ${shellQuoted(folder)}\n', ?typed].join();
  unawaited(navigator.push(TerminalPage.route(owner, input: input.isEmpty ? null : input)));
}

/// The phone's own UID 0 terminal, after the high-risk notice; nothing while
/// Root is locked.
Future<void> openRootTerminal(BuildContext context, WidgetRef ref) async {
  if (!ref.read(localRootUnlockedProvider)) return;
  final navigator = Navigator.of(context);
  final accepted = await confirmRisk(context, RiskNotices.rootTerminal);
  if (!accepted || !context.mounted || !ref.read(localRootUnlockedProvider)) return;
  unawaited(navigator.push(TerminalPage.route(rootTerminalOwner)));
}
