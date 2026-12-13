// 连接器与 MCP (DSH 0.3): the accounts official connectors sign in to, and
// the MCP servers the Host runs with how each is doing. Everything a
// connector says (status, buttons, confirmations) comes from the Host in its
// own words; this only lays it out.

import 'dart:async';

import 'package:dsh_client/dsh_client.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../feel/feel.dart';
import '../../l10n/l10n.dart';
import '../../state/connection_state.dart' show activeConnectionProvider;
import '../common/app_dialog.dart';
import '../common/app_sheet.dart';
import '../common/brief_notice.dart';
import '../common/empty_view.dart';
import '../common/fade_in.dart';
import '../common/list_page_row.dart';
import '../common/sheet_title_bar.dart';
import '../common/status_chip.dart';
import '../shell/page_frame.dart';
import '../theme/app_icons.dart';
import '../theme/theme.dart';

/// Connector accounts, live; null when the Host has none to offer.
final connectorAccountsProvider = StreamProvider.autoDispose<List<ConnectorAccount>?>((ref) {
  final client = ref.watch(activeConnectionProvider.select((c) => c.value?.client));
  return client == null ? Stream.value(null) : client.watchConnectorAccounts();
});

/// MCP servers the Host manages, live; null when it does not say.
final mcpServersProvider = StreamProvider.autoDispose<List<McpManagedServer>?>((ref) {
  final client = ref.watch(activeConnectionProvider.select((c) => c.value?.client));
  return client == null ? Stream.value(null) : client.watchMcpServers();
}, retry: (_, _) => null);

String _text(Object? json) => LocalizedText.fromJson(json)?.resolve(AppLocale.isEnglish ? 'en' : 'zh') ?? '';

/// The plugins page's way in, on a link that carries either list. It opens
/// no stream itself: the lists load when the page does.
class ConnectorsEntry extends ConsumerWidget {
  const ConnectorsEntry({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final client = ref.watch(activeConnectionProvider.select((c) => c.value?.client));
    if (client == null ||
        !(client.supportsEndpoint('connectorAccounts/watch') || client.supportsEndpoint('mcpManager/watch'))) {
      return const SizedBox.shrink();
    }
    return Padding(
      padding: const EdgeInsets.only(bottom: 16),
      child: ListPageCard(
        children: [
          ListPageRow(
            icon: AppIcons.plugin,
            title: l10n.connectorsTitle,
            subtitle: l10n.connectorsEntrySubtitle,
            onTap: () => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const ConnectorsPage())),
          ),
        ],
      ),
    );
  }
}

class ConnectorsPage extends ConsumerStatefulWidget {
  const ConnectorsPage({super.key});

  @override
  ConsumerState<ConnectorsPage> createState() => _ConnectorsPageState();
}

class _ConnectorsPageState extends ConsumerState<ConnectorsPage> {
  /// Operations this App started, by account key: only these open a browser.
  final _mine = <String, String>{};
  final _opened = <String>{};

  /// Servers being restarted or probed here.
  final _busy = <String>{};

  DshClient? get _client => ref.read(activeConnectionProvider).value?.client;

  Future<void> _press(ConnectorAccount account, Map<String, Object?> button) async {
    final client = _client;
    final command = button['command'];
    if (client == null || command is! Map || command['operation'] is! String) return;
    final confirm = button['confirm'];
    if (confirm is Map) {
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
      if (ok != true || !mounted) return;
    }
    Feel.tick();
    final messenger = ScaffoldMessenger.maybeOf(context);
    final l10n = context.l10n;
    try {
      final id = await client.startConnectorAccountOperation(account.key, command['operation'] as String);
      _mine[account.key] = id;
    } on DshRemoteException catch (e) {
      messenger?.showBriefNotice(e.message.isEmpty ? l10n.connectorsFailed : e.message);
    } catch (_) {
      messenger?.showBriefNotice(l10n.connectorsFailed);
    }
  }

  Future<void> _cancel(ConnectorAccount account) async {
    final id = account.operationId;
    final client = _client;
    if (id == null || client == null) return;
    try {
      await client.cancelConnectorAccountOperation(account.key, id);
    } catch (_) {
      if (mounted) ScaffoldMessenger.maybeOf(context)?.showBriefNotice(context.l10n.connectorsFailed);
    }
  }

  /// Opens the sign-in page of an operation this App started, once.
  void _handOff(List<ConnectorAccount> accounts) {
    for (final account in accounts) {
      final url = account.authorizationUrl;
      final id = account.operationId;
      if (url == null || id == null || _mine[account.key] != id || !_opened.add(id)) continue;
      final uri = Uri.tryParse(url);
      if (uri != null) unawaited(launchUrl(uri, mode: LaunchMode.externalApplication).catchError((_) => false));
    }
  }

  Future<void> _restart(McpManagedServer server) async {
    final client = _client;
    if (client == null) return;
    Feel.tick();
    setState(() => _busy.add(server.name));
    try {
      await client.restartMcpServer(server.name);
    } catch (error) {
      if (!mounted) return;
      final message = client.isOptionalEndpointAbsent(error, 'mcpManager/restart')
          ? context.l10n.remoteWorkspaceErrUnsupported
          : context.l10n.connectorsFailed;
      ScaffoldMessenger.maybeOf(context)?.showBriefNotice(message);
    } finally {
      if (mounted) setState(() => _busy.remove(server.name));
    }
  }

  Future<void> _probe(McpManagedServer server) async {
    final client = _client;
    if (client == null) return;
    Feel.tick();
    setState(() => _busy.add(server.name));
    McpProbeResult? result;
    Object? error;
    try {
      result = await client.probeMcpServer(server.name);
    } catch (e) {
      error = e;
    } finally {
      if (mounted) setState(() => _busy.remove(server.name));
    }
    if (!mounted) return;
    if (error != null && client.isOptionalEndpointAbsent(error, 'mcpManager/probe')) {
      ScaffoldMessenger.maybeOf(context)?.showBriefNotice(context.l10n.remoteWorkspaceErrUnsupported);
      return;
    }
    unawaited(
      showAppSheet<void>(
        context,
        builder: (_) => _ProbeSheet(name: server.name, result: result, error: error),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    ref.listen(connectorAccountsProvider, (_, next) => _handOff(next.value ?? const []));
    final accounts = ref.watch(connectorAccountsProvider);
    final servers = ref.watch(mcpServersProvider);
    final accountList = accounts.value ?? const <ConnectorAccount>[];
    final serverList = servers.value ?? const <McpManagedServer>[];
    final empty = accountList.isEmpty && serverList.isEmpty;
    return AppPage.list(
      title: l10n.connectorsTitle,
      subtitle: Text(l10n.connectorsHint),
      children: [
        if (empty && (accounts.hasError || servers.hasError))
          EmptyView(
            icon: AppIcons.plugin,
            title: l10n.connectorsFailed,
            actionLabel: l10n.commonRetry,
            onAction: () {
              if (accounts.hasError) ref.invalidate(connectorAccountsProvider);
              if (servers.hasError) ref.invalidate(mcpServersProvider);
            },
          )
        else if (empty && (accounts.isLoading || servers.isLoading))
          const Padding(
            padding: EdgeInsets.all(48),
            child: Center(child: SizedBox.square(dimension: 22, child: CircularProgressIndicator(strokeWidth: 2))),
          )
        else if (accounts.value == null && servers.value == null)
          EmptyView(
            icon: AppIcons.plugin,
            title: _client == null ? l10n.commonEngineUnreachable : l10n.remoteWorkspaceErrUnsupported,
          )
        else if (empty)
          EmptyView(icon: AppIcons.plugin, title: l10n.connectorsEmpty, message: l10n.connectorsEmptyHint)
        else ...[
          if (accountList.isNotEmpty)
            ListPageCard(
              title: l10n.connectorsAccounts,
              children: FadeInList.wrap([
                for (final account in accountList)
                  _AccountRow(
                    account: account,
                    mine: _mine[account.key] == account.operationId && account.operationId != null,
                    onPress: (button) => _press(account, button),
                    onCancel: () => _cancel(account),
                  ),
              ]),
            ),
          if (serverList.isNotEmpty) ...[
            const SizedBox(height: 24),
            ListPageCard(
              title: l10n.connectorsServers,
              children: FadeInList.wrap([
                for (final server in serverList)
                  _ServerRow(
                    server: server,
                    busy: _busy.contains(server.name),
                    onRestart: () => _restart(server),
                    onProbe: () => _probe(server),
                  ),
              ]),
            ),
          ],
          const SizedBox(height: 32),
        ],
      ],
    );
  }
}

StatusTone _tone(String phase) => switch (phase) {
  'connected' => StatusTone.ok,
  'connecting' || 'checking' || 'authorizing' || 'waiting-browser' => StatusTone.busy,
  'unavailable' || 'failed' => StatusTone.warn,
  _ => StatusTone.idle,
};

/// A connector's account as the Host lays it out: title, a status chip, the
/// detail line, a failure, and its buttons in their order.
class _AccountRow extends StatelessWidget {
  const _AccountRow({required this.account, required this.mine, required this.onPress, required this.onCancel});

  final ConnectorAccount account;

  /// An operation this App started is running: it can be cancelled here.
  final bool mine;
  final void Function(Map<String, Object?> button) onPress;
  final VoidCallback onCancel;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final dsh = DshColors.of(context);
    final display = account.display;
    final phase = display['phase'] is String ? display['phase'] as String : 'checking';
    final status = _text(display['badge'] ?? display['status']);
    final detail = _text(display['detail']);
    final failure = display['failure'] is Map ? _text((display['failure'] as Map)['text']) : '';
    final buttons = [
      for (final b in display['buttons'] is List ? display['buttons'] as List : const [])
        if (b is Map) b.cast<String, Object?>(),
    ];
    final notice = account.resultNotice?.resolve(AppLocale.isEnglish ? 'en' : 'zh');
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 12, 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  _text(account.copy['title']).isEmpty ? account.key : _text(account.copy['title']),
                  style: theme.textTheme.bodyLarge,
                ),
              ),
              if (status.isNotEmpty) StatusChip(tone: _tone(phase), label: status),
            ],
          ),
          if (detail.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 3),
              child: Text(detail, style: theme.textTheme.bodySmall!.copyWith(color: dsh.textTertiary, height: 1.45)),
            ),
          if (failure.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 3),
              child: Text(failure, style: theme.textTheme.bodySmall!.copyWith(color: dsh.warning)),
            ),
          if (notice != null && notice.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 3),
              child: Text(notice, style: theme.textTheme.bodySmall!.copyWith(color: dsh.success)),
            ),
          if (buttons.isNotEmpty || mine)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Wrap(
                spacing: 8,
                runSpacing: 4,
                children: [
                  for (final button in buttons)
                    button['variant'] == 'primary'
                        ? FilledButton.tonal(
                            style: FilledButton.styleFrom(
                              minimumSize: const Size(0, 34),
                              padding: const EdgeInsets.symmetric(horizontal: 14),
                              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                              visualDensity: VisualDensity.compact,
                            ),
                            onPressed: () => onPress(button),
                            child: Text(_text(button['label'])),
                          )
                        : OutlinedButton(
                            style: OutlinedButton.styleFrom(
                              minimumSize: const Size(0, 34),
                              padding: const EdgeInsets.symmetric(horizontal: 14),
                              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                              visualDensity: VisualDensity.compact,
                            ),
                            onPressed: () => onPress(button),
                            child: Text(_text(button['label'])),
                          ),
                  if (mine && phase != 'connected')
                    TextButton(
                      style: TextButton.styleFrom(
                        visualDensity: VisualDensity.compact,
                        foregroundColor: colors.onSurfaceVariant,
                      ),
                      onPressed: onCancel,
                      child: Text(l10n.commonCancel),
                    ),
                ],
              ),
            ),
        ],
      ),
    );
  }
}

/// An MCP server: a status dot, its state in words with any reason, and
/// restart / test behind a menu.
class _ServerRow extends StatelessWidget {
  const _ServerRow({required this.server, required this.busy, required this.onRestart, required this.onProbe});

  final McpManagedServer server;
  final bool busy;
  final VoidCallback onRestart;
  final VoidCallback onProbe;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final dsh = DshColors.of(context);
    final state = server.status.state;
    final fields = server.status.fields;
    // The Host's words for what went wrong; its reason codes are not for people.
    final problem = [
      fields['lastError'],
      server.authorization?.lastError,
    ].whereType<String>().where((s) => s.isNotEmpty).firstOrNull;
    final tools = fields['toolCount'] is num ? (fields['toolCount'] as num).toInt() : null;
    final label = switch (state) {
      'connected' => tools == null ? l10n.connectorsStateConnected : l10n.connectorsStateTools(tools),
      'connecting' || 'reconnecting' => l10n.connectorsStateConnecting,
      'waiting-authorization' => l10n.connectorsStateAuthorize,
      'waiting-credentials' => l10n.connectorsStateCredentials,
      'failed' => l10n.connectorsStateFailed,
      'disabled' || 'closed' => l10n.connectorsStateStopped,
      _ => state,
    };
    final tone = switch (state) {
      'connected' => StatusTone.ok,
      'connecting' || 'reconnecting' => StatusTone.busy,
      'failed' => StatusTone.error,
      'waiting-authorization' || 'waiting-credentials' => StatusTone.warn,
      _ => StatusTone.idle,
    };
    return ListPageRow(
      leading: SizedBox.square(
        dimension: 20,
        child: Center(child: AnimatedStatusDot(tone: tone)),
      ),
      title: server.name,
      subtitle: [label, if (!server.configured) l10n.connectorsRemoved, ?problem].join(' · '),
      subtitleColor: tone == StatusTone.error || tone == StatusTone.warn ? dsh.warning : null,
      subtitleMaxLines: 2,
      trailing: AnimatedSwitcher(
        duration: AppMotion.of(context, AppMotion.quick),
        child: busy
            ? const Padding(
                key: ValueKey('busy'),
                padding: EdgeInsets.all(12),
                child: SizedBox.square(dimension: 16, child: CircularProgressIndicator(strokeWidth: 1.8)),
              )
            : PopupMenuButton<VoidCallback>(
                key: const ValueKey('menu'),
                icon: Icon(AppIcons.more, size: 18, color: dsh.textTertiary),
                tooltip: l10n.connectorsActions,
                onSelected: (run) => run(),
                itemBuilder: (_) => [
                  PopupMenuItem(value: onProbe, child: Text(l10n.connectorsProbe)),
                  PopupMenuItem(value: onRestart, child: Text(l10n.connectorsRestart)),
                ],
              ),
      ),
    );
  }
}

/// What a test connection found: whether it answered and how fast, the
/// server's name and version, and the tools it offers.
class _ProbeSheet extends StatelessWidget {
  const _ProbeSheet({required this.name, required this.result, required this.error});

  final String name;
  final McpProbeResult? result;
  final Object? error;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final dsh = DshColors.of(context);
    final result = this.result;
    final ok = result?.ok ?? false;
    final info = result?.serverInfo;
    final serverName = [info?['name'], info?['version']].whereType<String>().join(' ');
    final message = result?.message ?? (error is DshRemoteException ? (error as DshRemoteException).message : null);
    return SafeArea(
      top: false,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SheetTitleBar(name),
          Padding(
            padding: const EdgeInsets.fromLTRB(SheetTitleBar.inset, 0, SheetTitleBar.inset, 20),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    TweenAnimationBuilder<double>(
                      tween: Tween(begin: 0.6, end: 1),
                      duration: AppMotion.of(context, AppMotion.slow),
                      curve: Curves.easeOutBack,
                      builder: (context, scale, child) => Transform.scale(scale: scale, child: child),
                      child: Icon(ok ? AppIcons.done : AppIcons.error, size: 22, color: ok ? dsh.success : dsh.warning),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        ok ? l10n.connectorsProbeOk((result!.durationMs).round()) : l10n.connectorsProbeFailed,
                        style: theme.textTheme.titleSmall,
                      ),
                    ),
                  ],
                ),
                if (serverName.isNotEmpty) ...[
                  const SizedBox(height: 6),
                  Text(serverName, style: theme.textTheme.bodySmall!.copyWith(color: dsh.textTertiary)),
                ],
                if (message != null && message.isNotEmpty) ...[
                  const SizedBox(height: 8),
                  Text(message, style: theme.textTheme.bodySmall!.copyWith(color: ok ? dsh.textTertiary : dsh.warning)),
                ],
                if (result != null && result.toolNames.isNotEmpty) ...[
                  const SizedBox(height: 14),
                  Text(
                    l10n.connectorsTools(result.toolNames.length),
                    style: theme.textTheme.labelMedium!.copyWith(color: dsh.textTertiary),
                  ),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    children: [
                      for (final tool in result.toolNames)
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                          decoration: BoxDecoration(
                            color: colors.onSurface.withValues(alpha: 0.05),
                            borderRadius: BorderRadius.circular(8),
                          ),
                          child: Text(tool, style: AppType.monoLabel(color: colors.onSurfaceVariant)),
                        ),
                    ],
                  ),
                  if (result.truncated == true)
                    Padding(
                      padding: const EdgeInsets.only(top: 6),
                      child: Text(
                        l10n.connectorsToolsTruncated,
                        style: theme.textTheme.labelSmall!.copyWith(color: dsh.textTertiary),
                      ),
                    ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }
}
