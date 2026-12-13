// 连接器与 MCP (DSH 0.3): the official connectors (installed and switched
// here, official_connectors.dart), the accounts they sign in to, and the MCP
// servers the Host runs with how each is doing. Everything an account says
// (status, buttons, confirmations) comes from the Host in its own words; this
// only lays it out. Custom servers (the profile's own rows) are added,
// edited, switched, removed and imported here.

import 'dart:async';

import 'package:dsh_client/dsh_client.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../feel/feel.dart';
import '../../l10n/l10n.dart';
import '../../state/connection_state.dart' show activeConnectionProvider;
import '../../state/custom_mcp_state.dart';
import '../common/app_dialog.dart';
import '../common/brief_notice.dart';
import '../common/empty_view.dart';
import '../common/fade_in.dart';
import '../common/list_page_row.dart';
import '../common/status_chip.dart';
import '../shell/page_frame.dart';
import '../theme/app_icons.dart';
import '../theme/theme.dart';
import 'mcp/custom_mcp_errors.dart';
import 'mcp/mcp_import_sheet.dart';
import 'mcp/mcp_probe.dart';
import 'mcp/mcp_server_form_page.dart';
import 'official_connectors.dart';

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

  /// Servers being restarted, probed or switched here.
  final _busy = <String>{};

  /// Switching the Connectors bundle on before a first change.
  bool _enabling = false;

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

  Future<void> _restart(String name) async {
    final client = _client;
    if (client == null) return;
    setState(() => _busy.add(name));
    await restartMcpServer(context, client, name);
    if (mounted) setState(() => _busy.remove(name));
  }

  Future<void> _probe(String name) async {
    final client = _client;
    if (client == null) return;
    setState(() => _busy.add(name));
    await probeMcpServer(context, client, name);
    if (mounted) setState(() => _busy.remove(name));
  }

  /// The custom server list, with the Connectors bundle switched on first
  /// when it is off; null (said in a notice) when that didn't work.
  Future<CustomMcpServerList?> _ensure() async {
    if (_enabling) return null;
    setState(() => _enabling = true);
    try {
      return await ref.read(customMcpActionsProvider).ensure();
    } catch (error) {
      if (mounted) ScaffoldMessenger.maybeOf(context)?.showBriefNotice(customMcpErrorText(context.l10n, error));
      return null;
    } finally {
      if (mounted) setState(() => _enabling = false);
    }
  }

  Future<void> _add() async {
    if (await _ensure() == null || !mounted) return;
    await openMcpServerForm(context);
  }

  Future<void> _import() async {
    if (await _ensure() == null || !mounted) return;
    await showMcpImportSheet(context);
  }

  /// A running server's row, opened before the custom list was there.
  Future<void> _editRunning(McpManagedServer server) async {
    final list = await _ensure();
    if (list == null || !mounted) return;
    final row = list.servers.where((row) => row.name == server.name).firstOrNull;
    if (row?.raw == null) {
      ScaffoldMessenger.maybeOf(context)?.showBriefNotice(context.l10n.mcpNotEditable);
      return;
    }
    await openMcpServerForm(context, existing: row);
  }

  Future<void> _switch(CustomMcpServer server, bool on) async {
    Feel.tick();
    setState(() => _busy.add(server.name));
    try {
      await ref.read(customMcpActionsProvider).setEnabled(server.id, on);
    } catch (error) {
      if (mounted) ScaffoldMessenger.maybeOf(context)?.showBriefNotice(customMcpErrorText(context.l10n, error));
    } finally {
      if (mounted) setState(() => _busy.remove(server.name));
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    ref.listen(connectorAccountsProvider, (_, next) => _handOff(next.value ?? const []));
    final accounts = ref.watch(connectorAccountsProvider);
    final servers = ref.watch(mcpServersProvider);
    final custom = ref.watch(customMcpServersProvider).value;
    final manageable = ref.watch(customMcpManageableProvider);
    final official = ref.watch(connectorsBundleProvider).value != null;
    final accountList = accounts.value ?? const <ConnectorAccount>[];
    final serverList = servers.value ?? const <McpManagedServer>[];
    final rows = custom != null && custom.available ? custom.servers : const <CustomMcpServer>[];
    final running = {for (final server in serverList) server.name: server};
    // Servers a connector registers have no row of their own.
    final others = [
      for (final server in serverList)
        if (!rows.any((row) => row.name == server.name)) server,
    ];
    final empty = accountList.isEmpty && serverList.isEmpty && rows.isEmpty;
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
        else if (accounts.value == null && servers.value == null && !manageable)
          EmptyView(
            icon: AppIcons.plugin,
            title: _client == null ? l10n.commonEngineUnreachable : l10n.remoteWorkspaceErrUnsupported,
          )
        else if (empty && !manageable && !official)
          EmptyView(icon: AppIcons.plugin, title: l10n.connectorsEmpty, message: l10n.connectorsEmptyHint)
        else ...[
          if (accountList.isNotEmpty) ...[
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
            const SizedBox(height: 24),
          ],
          if (rows.isNotEmpty || others.isNotEmpty || manageable) ...[
            ListPageCard(
              title: l10n.connectorsServers,
              children: [
                ...FadeInList.wrap([
                  for (final row in rows)
                    _CustomServerRow(
                      server: row,
                      running: running[row.name],
                      busy: _busy.contains(row.name),
                      onSwitch: (on) => _switch(row, on),
                      onOpen: () => openMcpServerForm(context, existing: row),
                    ),
                  for (final server in others)
                    _ServerRow(
                      server: server,
                      busy: _busy.contains(server.name),
                      onRestart: () => _restart(server.name),
                      onProbe: () => _probe(server.name),
                      // Before the custom list is there, any running server may be one.
                      onEdit: manageable && custom == null ? () => _editRunning(server) : null,
                    ),
                ]),
                if (manageable) ...[
                  ListPageRow(
                    icon: AppIcons.add,
                    title: l10n.mcpAddTitle,
                    trailing: _enabling ? const _Spinner() : null,
                    onTap: _enabling ? null : _add,
                  ),
                  ListPageRow(icon: AppIcons.download, title: l10n.mcpImport, onTap: _enabling ? null : _import),
                ],
              ],
            ),
            const SizedBox(height: 24),
          ],
          const OfficialConnectorsCard(),
          const SizedBox(height: 8),
        ],
      ],
    );
  }
}

class _Spinner extends StatelessWidget {
  const _Spinner();

  @override
  Widget build(BuildContext context) =>
      const SizedBox.square(dimension: 16, child: CircularProgressIndicator(strokeWidth: 1.8));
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

/// A running server's state in words, with the Host's own words for what
/// went wrong (its reason codes are not for people).
String _runningText(L10n l10n, McpManagedServer server) {
  final state = server.status.state;
  final fields = server.status.fields;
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
  return [label, if (!server.configured) l10n.connectorsRemoved, ?problem].join(' · ');
}

StatusTone _runningTone(McpManagedServer server) => switch (server.status.state) {
  'connected' => StatusTone.ok,
  'connecting' || 'reconnecting' => StatusTone.busy,
  'failed' => StatusTone.error,
  'waiting-authorization' || 'waiting-credentials' => StatusTone.warn,
  _ => StatusTone.idle,
};

Widget _dot(StatusTone tone) => SizedBox.square(
  dimension: 20,
  child: Center(child: AnimatedStatusDot(tone: tone)),
);

const _rowSpinner = Padding(
  key: ValueKey('busy'),
  padding: EdgeInsets.all(12),
  child: SizedBox.square(dimension: 16, child: CircularProgressIndicator(strokeWidth: 1.8)),
);

/// A running server no row of the profile holds (a connector's), or any
/// running server before the custom list is there: a status dot, its state
/// in words with any reason, and test / restart (/ edit) behind a menu.
class _ServerRow extends StatelessWidget {
  const _ServerRow({
    required this.server,
    required this.busy,
    required this.onRestart,
    required this.onProbe,
    this.onEdit,
  });

  final McpManagedServer server;
  final bool busy;
  final VoidCallback onRestart;
  final VoidCallback onProbe;
  final VoidCallback? onEdit;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final dsh = DshColors.of(context);
    final tone = _runningTone(server);
    return ListPageRow(
      leading: _dot(tone),
      title: server.name,
      subtitle: _runningText(l10n, server),
      subtitleColor: tone == StatusTone.error || tone == StatusTone.warn ? dsh.warning : null,
      subtitleMaxLines: 2,
      trailing: AnimatedSwitcher(
        duration: AppMotion.of(context, AppMotion.quick),
        child: busy
            ? _rowSpinner
            : PopupMenuButton<VoidCallback>(
                key: const ValueKey('menu'),
                icon: Icon(AppIcons.more, size: 18, color: dsh.textTertiary),
                tooltip: l10n.connectorsActions,
                onSelected: (run) => run(),
                itemBuilder: (_) => [
                  PopupMenuItem(value: onProbe, child: Text(l10n.connectorsProbe)),
                  PopupMenuItem(value: onRestart, child: Text(l10n.connectorsRestart)),
                  if (onEdit case final edit?) PopupMenuItem(value: edit, child: Text(l10n.commonEdit)),
                ],
              ),
      ),
    );
  }
}

/// A row of the profile: its state (how it runs while it is on), what it
/// reaches, and its switch. Opens its page unless the form can't read it.
class _CustomServerRow extends StatelessWidget {
  const _CustomServerRow({
    required this.server,
    required this.running,
    required this.busy,
    required this.onSwitch,
    required this.onOpen,
  });

  final CustomMcpServer server;
  final McpManagedServer? running;
  final bool busy;
  final ValueChanged<bool> onSwitch;
  final VoidCallback onOpen;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final dsh = DshColors.of(context);
    final raw = server.raw;
    final running = this.running;
    final (tone, state) = switch (server.state) {
      'off' => (StatusTone.idle, l10n.mcpOff),
      'failed' => (StatusTone.error, [l10n.connectorsStateFailed, ?server.error].join(' · ')),
      _ when running != null => (_runningTone(running), _runningText(l10n, running)),
      _ => (StatusTone.busy, l10n.connectorsStateConnecting),
    };
    final target = switch (raw) {
      null => l10n.mcpUnrecognized,
      {'transport': 'stdio', 'command': final String command} => command,
      {'url': final String url} => Uri.tryParse(url)?.host ?? url,
      _ => null,
    };
    return ListPageRow(
      leading: _dot(tone),
      title: server.name,
      subtitle: [state, ?target].join(' · '),
      subtitleColor: tone == StatusTone.error || tone == StatusTone.warn ? dsh.warning : null,
      subtitleMaxLines: 2,
      onTap: raw == null ? null : onOpen,
      trailing: AnimatedSwitcher(
        duration: AppMotion.of(context, AppMotion.quick),
        child: busy
            ? _rowSpinner
            : Switch.adaptive(
                key: const ValueKey('switch'),
                value: server.state != 'off',
                onChanged: raw == null ? null : onSwitch,
              ),
      ),
    );
  }
}
