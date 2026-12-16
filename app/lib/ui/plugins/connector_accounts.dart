// A connector's account (飞书, Notion, a custom server's OAuth grant ...) as the
// Host lays it out: its status, detail, failure and buttons, all in the Host's
// own words. Shown wherever the account belongs: the connectors page, the
// plugin's sheet, the custom server's page. Signing in works in each, and the
// sign-in page opens in the browser only for an operation this App started.

import 'dart:async';

import 'package:dsh_client/dsh_client.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show KeepAliveLink;
import 'package:url_launcher/url_launcher.dart';

import '../../feel/feel.dart';
import '../../l10n/l10n.dart';
import '../../state/connection_state.dart' show activeConnectionProvider;
import '../common/app_dialog.dart';
import '../common/brief_notice.dart';
import '../common/fade_in.dart';
import '../common/list_page_row.dart';
import '../common/status_chip.dart';
import '../theme/theme.dart';

/// Connector accounts, live; null when the Host has none to offer.
final connectorAccountsProvider = StreamProvider.autoDispose<List<ConnectorAccount>?>((ref) {
  final client = ref.watch(activeConnectionProvider.select((c) => c.value?.client));
  return client == null ? Stream.value(null) : client.watchConnectorAccounts();
});

/// The account DSH keeps an MCP server's OAuth grant under.
String mcpAccountKey(String server) => 'mcp:$server';

String _text(Object? json) => LocalizedText.fromJson(json)?.resolve(AppLocale.isEnglish ? 'en' : 'zh') ?? '';

/// Operations this App started, by account key. Each one's sign-in page opens
/// once, whichever page started it, and the watch outlives that page until
/// the operation ends.
final connectorAccountOpsProvider = NotifierProvider.autoDispose<ConnectorAccountOps, Map<String, String>>(
  ConnectorAccountOps.new,
);

class ConnectorAccountOps extends Notifier<Map<String, String>> {
  final _opened = <String>{};
  final _seen = <String>{};
  KeepAliveLink? _hold;

  /// Starts not answered yet: they hold the watch too.
  int _starting = 0;

  void _release() {
    if (state.isNotEmpty || _starting > 0) return;
    _hold?.close();
    _hold = null;
  }

  @override
  Map<String, String> build() {
    ref.listen(connectorAccountsProvider, (_, next) => _handOff(next.value));
    ref.onDispose(() => _hold = null);
    return const {};
  }

  void _handOff(List<ConnectorAccount>? accounts) {
    if (accounts == null) return;
    final running = {...state};
    for (final MapEntry(:key, value: id) in state.entries) {
      final account = accounts.where((a) => a.key == key).firstOrNull;
      if (account != null && account.operationId == id) {
        _seen.add(id);
        final uri = Uri.tryParse(account.authorizationUrl ?? '');
        if (uri != null && uri.hasScheme && _opened.add(id)) {
          unawaited(launchUrl(uri, mode: LaunchMode.externalApplication).catchError((_) => false));
        }
      } else if (account == null || account.resultId == id || _seen.contains(id)) {
        // Ended: reported done, or no longer reported after it was.
        running.remove(key);
      }
    }
    if (running.length != state.length) state = running;
    _release();
  }

  /// Starts [operation] on [account]; false (said in a notice) when refused.
  Future<bool> start(ConnectorAccount account, String operation, {ScaffoldMessengerState? messenger}) async {
    final client = ref.read(activeConnectionProvider).value?.client;
    if (client == null) return false;
    // Watching until the operation ends, whatever page closes meanwhile.
    _hold ??= ref.keepAlive();
    _starting++;
    try {
      final id = await client.startConnectorAccountOperation(account.key, operation);
      _starting--;
      if (ref.mounted) {
        state = {...state, account.key: id};
        // Its sign-in page may already be in the last snapshot.
        _handOff(ref.read(connectorAccountsProvider).value);
      }
      return true;
    } on DshRemoteException catch (e) {
      _starting--;
      messenger?.showBriefNotice(e.message.isEmpty ? appL10n.connectorsFailed : e.message);
    } catch (_) {
      _starting--;
      messenger?.showBriefNotice(appL10n.connectorsFailed);
    }
    if (ref.mounted) _release();
    return false;
  }

  Future<void> cancel(ConnectorAccount account, {ScaffoldMessengerState? messenger}) async {
    final id = account.operationId;
    final client = ref.read(activeConnectionProvider).value?.client;
    if (id == null || client == null) return;
    try {
      await client.cancelConnectorAccountOperation(account.key, id);
    } catch (_) {
      messenger?.showBriefNotice(appL10n.connectorsFailed);
    }
  }
}

/// The card of the accounts [where] picks, titled [title]; nothing when there
/// are none. [onOpen] answers an account's 「打开」 (its plugin's page); without
/// it that button is left out.
class ConnectorAccountSection extends ConsumerWidget {
  const ConnectorAccountSection({
    super.key,
    required this.where,
    this.title,
    this.hint = false,
    this.margin = const EdgeInsets.fromLTRB(16, 0, 16, 0),
    this.gap = 0,
    this.onOpen,
  });

  final bool Function(ConnectorAccount account) where;
  final String? title;

  /// Show each account's line on where it is shared or authorized.
  final bool hint;
  final EdgeInsetsGeometry margin;

  /// Space under the card.
  final double gap;
  final void Function(ConnectorAccount account)? onOpen;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    // Kept alive with the section: it opens the sign-in page.
    ref.watch(connectorAccountOpsProvider);
    final accounts = [...?ref.watch(connectorAccountsProvider).value?.where(where)];
    if (accounts.isEmpty) return const SizedBox.shrink();
    return Padding(
      padding: EdgeInsets.only(bottom: gap),
      child: ListPageCard(
        title: title,
        margin: margin,
        children: FadeInList.wrap([
          for (final account in accounts)
            ConnectorAccountTile(
              key: ValueKey('account-${account.key}'),
              account: account,
              hint: hint,
              onOpen: onOpen == null ? null : () => onOpen!(account),
            ),
        ]),
      ),
    );
  }
}

StatusTone connectorAccountTone(String phase) => switch (phase) {
  'connected' => StatusTone.ok,
  'connecting' || 'checking' || 'authorizing' || 'waiting-browser' => StatusTone.busy,
  'unavailable' || 'failed' => StatusTone.warn,
  _ => StatusTone.idle,
};

/// The account's status in the Host's words: its tag, else its status line.
String connectorAccountStatus(ConnectorAccount account) =>
    _text(account.display['badge'] ?? account.display['status']);

/// One account: title and status, its detail, failure and notes, and its
/// buttons in their order (with 取消 for a sign-in this App started).
class ConnectorAccountTile extends ConsumerWidget {
  const ConnectorAccountTile({super.key, required this.account, this.hint = false, this.onOpen});

  final ConnectorAccount account;
  final bool hint;
  final VoidCallback? onOpen;

  Future<void> _press(BuildContext context, WidgetRef ref, Map<String, Object?> button) async {
    final command = button['command'];
    if (command is! Map) return;
    final ops = ref.read(connectorAccountOpsProvider.notifier);
    final messenger = ScaffoldMessenger.maybeOf(context);
    switch (command['kind']) {
      case 'open':
        onOpen?.call();
        return;
      case 'cancel':
        Feel.tick();
        await ops.cancel(account, messenger: messenger);
        return;
    }
    final operation = command['operation'];
    if (operation is! String) return;
    final confirm = button['confirm'];
    if (confirm is Map) {
      if (!context.mounted) return;
      final ok = await showAppDialog<bool>(
        context: context,
        builder: (dialog) => AlertDialog(
          title: Text(_text(confirm['title'])),
          content: Text(_text(confirm['body'])),
          actions: [
            TextButton(onPressed: () => Navigator.pop(dialog, false), child: Text(context.l10n.commonCancel)),
            FilledButton(onPressed: () => Navigator.pop(dialog, true), child: Text(_text(confirm['label']))),
          ],
        ),
      );
      // The tile may be gone (its plugin switched off elsewhere).
      if (ok != true || !context.mounted) return;
    }
    Feel.tick();
    await ops.start(account, operation, messenger: messenger);
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final dsh = DshColors.of(context);
    final display = account.display;
    final phase = display['phase'] is String ? display['phase'] as String : 'checking';
    final mine = account.operationId != null &&
        ref.watch(connectorAccountOpsProvider.select((ops) => ops[account.key])) == account.operationId;
    final status = connectorAccountStatus(account);
    final title = _text(account.copy['title']);
    final line = hint ? _text(account.copy['hint']) : '';
    final detail = _text(display['detail']);
    final failure = display['failure'] is Map ? _text((display['failure'] as Map)['text']) : '';
    final notice = account.resultNotice?.resolve(AppLocale.isEnglish ? 'en' : 'zh');
    bool usable(Map<String, Object?> button) =>
        onOpen != null || (button['command'] is Map && (button['command'] as Map)['kind'] != 'open');
    final buttons = [
      for (final b in display['buttons'] is List ? display['buttons'] as List : const [])
        if (b is Map && usable(b.cast<String, Object?>())) b.cast<String, Object?>(),
    ];
    final notes = [
      for (final n in display['notes'] is List ? display['notes'] as List : const [])
        if (n is Map) n.cast<String, Object?>(),
    ];
    final small = theme.textTheme.bodySmall!;
    Widget subLine(String text, Color color) => Padding(
      padding: const EdgeInsets.only(top: 3),
      child: Text(text, style: small.copyWith(color: color, height: 1.45)),
    );
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 12, 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(child: Text(title.isEmpty ? account.key : title, style: theme.textTheme.bodyLarge)),
              if (status.isNotEmpty) StatusChip(tone: connectorAccountTone(phase), label: status),
            ],
          ),
          if (line.isNotEmpty) subLine(line, dsh.textTertiary),
          if (detail.isNotEmpty) subLine(detail, dsh.textTertiary),
          if (failure.isNotEmpty) subLine(failure, dsh.warning),
          if (notice != null && notice.isNotEmpty) subLine(notice, dsh.success),
          for (final note in notes)
            Padding(
              padding: const EdgeInsets.only(top: 3),
              child: Row(
                children: [
                  Expanded(
                    child: Text(_text(note['text']), style: small.copyWith(color: dsh.textTertiary, height: 1.45)),
                  ),
                  if (note['button'] case final Map button when usable(button.cast<String, Object?>()))
                    TextButton(
                      style: TextButton.styleFrom(visualDensity: VisualDensity.compact),
                      onPressed: () => unawaited(_press(context, ref, button.cast<String, Object?>())),
                      child: Text(_text(button['label'])),
                    ),
                ],
              ),
            ),
          if (buttons.isNotEmpty || mine)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Wrap(
                spacing: 8,
                runSpacing: 4,
                children: [
                  for (final button in buttons) _button(context, ref, button),
                  if (mine && phase != 'connected' && !buttons.any((b) => (b['command'] as Map?)?['kind'] == 'cancel'))
                    TextButton(
                      style: TextButton.styleFrom(
                        visualDensity: VisualDensity.compact,
                        foregroundColor: theme.colorScheme.onSurfaceVariant,
                      ),
                      onPressed: () => unawaited(
                        ref
                            .read(connectorAccountOpsProvider.notifier)
                            .cancel(account, messenger: ScaffoldMessenger.maybeOf(context)),
                      ),
                      child: Text(l10n.commonCancel),
                    ),
                ],
              ),
            ),
        ],
      ),
    );
  }

  Widget _button(BuildContext context, WidgetRef ref, Map<String, Object?> button) {
    const padding = EdgeInsets.symmetric(horizontal: 14);
    void press() => unawaited(_press(context, ref, button));
    final label = Text(_text(button['label']));
    return switch (button['variant']) {
      'primary' => FilledButton.tonal(
        style: FilledButton.styleFrom(
          minimumSize: const Size(0, 34),
          padding: padding,
          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
          visualDensity: VisualDensity.compact,
        ),
        onPressed: press,
        child: label,
      ),
      'ghost' => TextButton(
        style: TextButton.styleFrom(
          minimumSize: const Size(0, 34),
          padding: padding,
          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
          visualDensity: VisualDensity.compact,
        ),
        onPressed: press,
        child: label,
      ),
      _ => OutlinedButton(
        style: OutlinedButton.styleFrom(
          minimumSize: const Size(0, 34),
          padding: padding,
          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
          visualDensity: VisualDensity.compact,
        ),
        onPressed: press,
        child: label,
      ),
    };
  }
}

/// After [packageName]'s plugin is switched on: its account's own prompt to
/// connect, when the account settles disconnected. 连接 starts the account's
/// connect operation, else [onOpen] (the plugin's page). Says nothing when the
/// plugin has no account or it is already connected; stops waiting for one at
/// [until] (the page that asked going away).
Future<void> offerConnectorActivation(
  BuildContext context,
  String packageName, {
  VoidCallback? onOpen,
  Future<void>? until,
}) async {
  final container = ProviderScope.containerOf(context, listen: false);
  // The sign-in page opens from here, even when no account is on screen.
  final ops = container.listen(connectorAccountOpsProvider, (_, _) {});
  try {
    final account = await _settled(container, packageName, until);
    final copy = account?.copy['activation'];
    if (account == null || account.display['phase'] != 'disconnected' || copy is! Map || !context.mounted) return;
    final ok = await showAppDialog<bool>(
      context: context,
      builder: (dialog) => AlertDialog(
        title: Text(_text(copy['title'])),
        content: Text(_text(copy['body'])),
        actions: [
          TextButton(onPressed: () => Navigator.pop(dialog, false), child: Text(dialog.l10n.commonLater)),
          FilledButton(onPressed: () => Navigator.pop(dialog, true), child: Text(_text(copy['connect']))),
        ],
      ),
    );
    if (ok != true || !context.mounted) return;
    final connect = account.display['connect'];
    if (connect is Map && connect['operation'] is String) {
      Feel.tick();
      await container
          .read(connectorAccountOpsProvider.notifier)
          .start(account, connect['operation'] as String, messenger: ScaffoldMessenger.maybeOf(context));
    } else {
      onOpen?.call();
    }
  } finally {
    ops.close();
  }
}

/// [packageName]'s account once it is past checking; null if it doesn't show
/// up settled in a while, or by [until].
Future<ConnectorAccount?> _settled(ProviderContainer container, String packageName, Future<void>? until) {
  final done = Completer<ConnectorAccount?>();
  until?.whenComplete(() {
    if (!done.isCompleted) done.complete(null);
  });
  final sub = container.listen(connectorAccountsProvider, (_, next) {
    final account = next.value?.where((a) => a.packageName == packageName).firstOrNull;
    final phase = account?.display['phase'];
    if (account != null && phase != 'checking' && phase != 'connecting' && !done.isCompleted) done.complete(account);
  }, fireImmediately: true);
  return done.future.timeout(const Duration(seconds: 20), onTimeout: () => null).whenComplete(sub.close);
}
