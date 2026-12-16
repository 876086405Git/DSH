// A custom server's advanced options: how its tools load, its timeouts, how it
// reconnects, an OAuth server's timeouts. They sit in the server's own row
// beside what the server form writes, so this page reads only them (the
// bridge's plugin-config route for MCP server rows) and writes only the ones
// the person changed, to the Host the page opened on.

import 'dart:convert';

import 'package:dsh_client/dsh_client.dart'
    show CustomMcpServer, DshGoApi, DshRemoteException, PluginConfigBridgeApi, PluginConfigEntryDetail, SettingsOp;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../feel/feel.dart';
import '../../../l10n/l10n.dart';
import '../../../state/connection_state.dart' show activeConnectionProvider;
import '../../../state/plugin_config/plugin_config_api.dart' show pluginConfigFailureOf;
import '../../common/discard_guard.dart';
import '../../common/smooth_size.dart';
import '../../providers/provider_widgets.dart' show FormBottomBar, FormFieldGroup;
import '../../settings/settings_widgets.dart';
import '../../shell/page_frame.dart';
import '../../theme/theme.dart';
import 'mcp_advanced_fields.dart';

/// Why the options cannot be read: nothing here answers for them.
const _unavailable = #unavailable;

/// Reads and writes a server row's plugin-config entry.
typedef McpServerRowApi = ({
  Future<PluginConfigEntryDetail> Function(String id) read,
  Future<PluginConfigEntryDetail> Function(String id, String revision, List<SettingsOp> ops) write,
});

/// The rows' entries on the Host shown now; null when the connection cannot
/// reach the bridge's routes (a relayed one).
final mcpServerRowApiProvider = Provider<McpServerRowApi?>((ref) {
  final client = ref.watch(activeConnectionProvider).value?.client;
  if (client == null || !client.canReachDshGo) return null;
  return (
    read: client.readPluginConfig,
    write: (id, revision, ops) => client.writePluginConfig(id, revision: revision, ops: ops),
  );
});

/// Opens [server]'s advanced options; true when it saved.
Future<bool> openMcpServerAdvanced(BuildContext context, CustomMcpServer server) async =>
    await Navigator.of(context)
        .push<bool>(MaterialPageRoute<bool>(builder: (_) => McpServerAdvancedPage(server: server))) ??
    false;

class McpServerAdvancedPage extends ConsumerStatefulWidget {
  const McpServerAdvancedPage({super.key, required this.server});

  final CustomMcpServer server;

  @override
  ConsumerState<McpServerAdvancedPage> createState() => _McpServerAdvancedPageState();
}

class _McpServerAdvancedPageState extends ConsumerState<McpServerAdvancedPage> {
  /// Bound to the Host the page opened on.
  late final McpServerRowApi? _api = ref.read(mcpServerRowApiProvider);
  PluginConfigEntryDetail? _detail;
  McpAdvancedFields? _fields;
  Object? _loadError;
  bool _saving = false;
  String? _formError;
  String _clean = '';

  /// Bumped by every edit, so [DiscardGuard] hears it.
  final _edits = ValueNotifier(0);

  String _signature() => jsonEncode(_fields?.signature);

  void _edited() => _edits.value++;

  void _choose(VoidCallback change) {
    setState(change);
    _edited();
  }

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _fields?.dispose();
    _edits.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    setState(() => _loadError = null);
    try {
      final api = _api;
      if (api == null) {
        setState(() => _loadError = _unavailable);
        return;
      }
      final detail = await api.read(widget.server.id);
      if (!mounted) return;
      final fields = McpAdvancedFields(detail.value, inherited: detail.base ?? const {});
      for (final t in fields.texts) {
        t.addListener(_edited);
      }
      setState(() {
        _detail = detail;
        _fields = fields;
        _clean = _signature();
      });
    } catch (error) {
      if (mounted) setState(() => _loadError = error);
    }
  }

  Future<void> _save() async {
    FocusManager.instance.primaryFocus?.unfocus();
    final l10n = context.l10n;
    final (:ops, :problem) = _fields!.changes(l10n);
    setState(() => _formError = problem);
    if (problem != null) return;
    if (ops.isEmpty) {
      Navigator.of(context).pop(false);
      return;
    }
    setState(() => _saving = true);
    try {
      await _api!.write(_detail!.entryId, _detail!.revision, ops);
      if (!mounted) return;
      Feel.tick();
      _clean = _signature();
      Navigator.of(context).pop(true);
    } catch (error) {
      if (!mounted) return;
      setState(
        () => _formError = error is DshRemoteException && error.code == 'plugin-config/conflict'
            ? l10n.mcpChangedElsewhere
            : pluginConfigFailureOf(error).message,
      );
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final colors = DshColors.of(context);
    final fields = _fields;
    final writable = _detail?.writable ?? false;
    final locked = _saving || !writable;
    final note = theme.textTheme.bodySmall?.copyWith(color: colors.textTertiary);

    final page = AppPage.list(
      title: l10n.mcpAdvanced,
      subtitle: Text(widget.server.name),
      children: [
        if (fields == null)
          Padding(
            padding: const EdgeInsets.fromLTRB(24, 32, 24, 0),
            child: _loadError == null
                ? const Center(child: CircularProgressIndicator())
                : Column(
                    children: [
                      Text(
                        switch (_loadError) {
                          _unavailable ||
                          DshRemoteException(code: 'plugin-config/entry-unavailable') => l10n.mcpAdvancedUnavailable,
                          final error => pluginConfigFailureOf(error!).message,
                        },
                        textAlign: TextAlign.center,
                        style: note,
                      ),
                      const SizedBox(height: 12),
                      TextButton(onPressed: _load, child: Text(l10n.commonRetry)),
                    ],
                  ),
          )
        else
          Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              ...fields.sections(context, busy: locked, choose: _choose),
              if (_detail!.value['oauth'] is Map)
                SettingsSection(
                  title: 'OAuth',
                  children: [FormFieldGroup(children: fields.oauthFields(context, busy: locked))],
                ),
              if (!writable)
                Padding(
                  padding: const EdgeInsets.fromLTRB(24, 0, 24, 16),
                  child: Text(l10n.mcpAdvancedReadOnly, style: note),
                ),
              SmoothSize(
                duration: AppMotion.of(context, AppMotion.standard),
                curve: AppMotion.std,
                alignment: Alignment.topCenter,
                child: _formError == null
                    ? const SizedBox(width: double.infinity)
                    : Padding(
                        padding: const EdgeInsets.fromLTRB(24, 0, 24, 16),
                        child: Text(_formError!, style: theme.textTheme.bodySmall?.copyWith(color: colors.danger)),
                      ),
              ),
              const SizedBox(height: FormBottomBar.height),
            ],
          ),
      ],
    );

    // A write under way settles on this page, which tells the form it saved.
    return PopScope(
      canPop: !_saving,
      child: DiscardGuard(
        listenable: _edits,
        isDirty: () => !_saving && _fields != null && _signature() != _clean,
        child: Stack(
          children: [
            page,
            Positioned(
              left: 0,
              right: 0,
              bottom: MediaQuery.viewInsetsOf(context).bottom,
              child: FormBottomBar(
                child: FilledButton(
                  key: const ValueKey('mcp-advanced-save'),
                  onPressed: fields == null || locked ? null : _save,
                  child: _saving
                      ? SizedBox.square(
                          dimension: 16,
                          child: CircularProgressIndicator(strokeWidth: 2, color: theme.colorScheme.onPrimary),
                        )
                      : Text(l10n.commonSave),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
