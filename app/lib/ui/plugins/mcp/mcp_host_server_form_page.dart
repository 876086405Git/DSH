// A server in the Host's own MCP settings (`mcp-manager.servers`): what it
// reaches, plus what only these entries can set: how its tools load, its
// timeouts, how it reconnects, and an OAuth server's options. Values are kept
// as written in the Host's settings (no credential store), which validates the
// entry. Fields and values the page did not change stay exactly as they were,
// and a save goes only to the Host the page opened on, over the entry it read.

import 'dart:async';
import 'dart:convert';

import 'package:dsh_client/dsh_client.dart' show CustomMcpServer, McpManagedServer;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../feel/feel.dart';
import '../../../l10n/l10n.dart';
import '../../../state/connection_state.dart' show activeConnectionProvider;
import '../../../state/custom_mcp_state.dart';
import '../../../state/engine_settings_state.dart' show SettingsEditSession;
import '../../../state/mcp_host_servers_state.dart';
import '../../common/app_dialog.dart';
import '../../common/discard_guard.dart';
import '../../common/smooth_size.dart';
import '../../providers/provider_widgets.dart' show FormBottomBar, FormFieldBlock, FormFieldGroup;
import '../../settings/settings_widgets.dart';
import '../../shell/page_frame.dart';
import '../../theme/app_icons.dart';
import '../../theme/theme.dart';
import '../connector_accounts.dart';
import '../connectors_page.dart' show mcpServersProvider;
import 'mcp_advanced_fields.dart';
import 'mcp_probe.dart';

/// Opens [existing]'s page, or an empty one to add a server; true when it
/// saved or deleted.
Future<bool> openMcpHostServerForm(BuildContext context, {McpHostServer? existing}) async =>
    await Navigator.of(
      context,
    ).push<bool>(MaterialPageRoute<bool>(builder: (_) => McpHostServerFormPage(existing: existing))) ??
    false;

const _stdioKeys = ['command', 'args', 'env', 'cwd'];
const _httpKeys = ['url', 'headers', 'oauth'];

enum _F { name, url, command, headers, env, number }

class McpHostServerFormPage extends ConsumerStatefulWidget {
  const McpHostServerFormPage({super.key, this.existing});

  final McpHostServer? existing;

  @override
  ConsumerState<McpHostServerFormPage> createState() => _McpHostServerFormPageState();
}

class _McpHostServerFormPageState extends ConsumerState<McpHostServerFormPage> {
  late final Map<String, Object?> _entry = widget.existing?.entry ?? const {};
  late final Map<String, Object?> _oauth = _map(_entry['oauth']);
  late final _advanced = McpAdvancedFields(_entry);

  late final _name = TextEditingController(text: widget.existing?.name ?? '');
  late final _url = TextEditingController(text: _string(_entry['url']));
  late final _headers = TextEditingController(text: _headersText);
  late final String _headersText = [
    for (final MapEntry(:key, :value) in _map(_entry['headers']).entries) '$key: $value',
  ].join('\n');
  late final _command = TextEditingController(text: _string(_entry['command']));
  late final _args = TextEditingController(text: _argsText);
  late final String _argsText = [
    for (final arg in _entry['args'] is List ? _entry['args'] as List : const []) '$arg',
  ].join('\n');
  late final _env = TextEditingController(text: _envText);
  late final String _envText = [for (final MapEntry(:key, :value) in _map(_entry['env']).entries) '$key=$value'].join('\n');
  late final _cwd = TextEditingController(text: _string(_entry['cwd']));
  late final _clientId = TextEditingController(text: _string(_oauth['clientId']));
  late final _scope = TextEditingController(text: _string(_oauth['scope']));

  late bool _http = widget.existing?.http ?? true;
  late bool _enabled = widget.existing?.enabled ?? true;
  late bool _useOAuth = _entry['oauth'] is Map;

  /// Writes go only to the Host this page opened on.
  late final SettingsEditSession? _session = ref.read(mcpHostActionsProvider).session();

  /// Bumped by every choice that is not a text field, so [DiscardGuard] hears it.
  final _choices = ValueNotifier(0);
  bool _saving = false;
  bool _deleting = false;
  String? _formError;
  Map<_F, String> _errors = const {};
  late String _clean = _signature();

  static Map<String, Object?> _map(Object? value) => value is Map ? value.cast<String, Object?>() : const {};
  static String _string(Object? value) => value is String ? value : '';

  List<TextEditingController> get _texts => [
    _name,
    _url,
    _headers,
    _command,
    _args,
    _env,
    _cwd,
    _clientId,
    _scope,
    ..._advanced.texts,
  ];

  Listenable get _edits => Listenable.merge([_choices, ..._texts]);

  String _signature() =>
      jsonEncode([for (final t in _texts) t.text, _http, _enabled, _useOAuth, ..._advanced.signature]);

  void _choose(VoidCallback change) {
    setState(change);
    _choices.value++;
  }

  @override
  void initState() {
    super.initState();
    _session;
  }

  @override
  void dispose() {
    for (final t in _texts) {
      t.dispose();
    }
    _choices.dispose();
    super.dispose();
  }

  /// `Name: value` / `NAME=value` lines; null when a line has no name. A
  /// header's value loses the spaces around it; an environment value is kept
  /// as typed.
  static Map<String, String>? _pairs(String text, String separator, {bool trim = false}) {
    final pairs = <String, String>{};
    for (final line in const LineSplitter().convert(text)) {
      if (line.trim().isEmpty) continue;
      final at = line.indexOf(separator);
      final key = at < 0 ? '' : line.substring(0, at).trim();
      if (key.isEmpty) return null;
      final value = line.substring(at + 1);
      pairs[key] = trim ? value.trim() : value;
    }
    return pairs;
  }

  String _fold(String name) => name.toLowerCase().replaceAll('_', '-');

  /// The entry to write, or null with [_errors] set.
  Map<String, Object?>? _build() {
    final l10n = context.l10n;
    final errors = <_F, String>{};
    final name = _name.text.trim();
    if (widget.existing == null) {
      if (name.isEmpty) {
        errors[_F.name] = l10n.mcpNameRequired;
      } else if (!mcpServerNamePattern.hasMatch(name)) {
        errors[_F.name] = l10n.mcpProblemNameInvalid;
      } else {
        final taken = {
          for (final s in ref.read(mcpHostServersProvider) ?? const <McpHostServer>[]) _fold(s.name),
          for (final s in ref.read(customMcpServersProvider).value?.servers ?? const <CustomMcpServer>[]) _fold(s.name),
          for (final s in ref.read(mcpServersProvider).value ?? const <McpManagedServer>[]) _fold(s.name),
        };
        if (taken.contains(_fold(name))) errors[_F.name] = l10n.mcpProblemNameTaken;
      }
    }
    final entry = {..._entry};
    for (final key in _http ? _stdioKeys : _httpKeys) {
      entry.remove(key);
    }
    entry['transport'] = _http ? 'streamable-http' : 'stdio';
    entry['enabled'] = _enabled;
    if (_http) {
      final text = _url.text.trim();
      final url = Uri.tryParse(text);
      // A value the Host expands (`${...}`) is its to check, as is one left as it was.
      final checked = text != _string(_entry['url']) && !text.contains(r'${');
      if (text.isEmpty) {
        errors[_F.url] = l10n.mcpUrlRequired;
      } else if (checked && (url == null || !(url.isScheme('http') || url.isScheme('https')) || url.host.isEmpty)) {
        errors[_F.url] = l10n.mcpProblemUrlInvalid;
      }
      entry['url'] = text;
      final headers = _headers.text == _headersText ? _map(_entry['headers']) : _pairs(_headers.text, ':', trim: true);
      if (headers == null) {
        errors[_F.headers] = l10n.mcpProblemRowKeyMissing;
      } else if (_useOAuth && headers.keys.any((k) => k.toLowerCase() == 'authorization')) {
        errors[_F.headers] = l10n.mcpProblemAuthorizationHeader;
      }
      entry['headers'] = headers ?? const <String, Object?>{};
      if (_useOAuth) {
        final oauth = {..._oauth, 'credentialKey': _oauth['credentialKey'] ?? 'mcp-client/$name'}
          ..remove('clientId')
          ..remove('scope');
        if (_clientId.text.trim() case final id when id.isNotEmpty) oauth['clientId'] = id;
        if (_scope.text.trim() case final scope when scope.isNotEmpty) oauth['scope'] = scope;
        if (_advanced.writeOAuthInto(oauth, l10n) case final problem?) errors[_F.number] = problem;
        entry['oauth'] = oauth;
      } else {
        entry.remove('oauth');
      }
    } else {
      if (_command.text.trim().isEmpty) errors[_F.command] = l10n.mcpCommandRequired;
      entry['command'] = _command.text.trim();
      // Untouched, the arguments stay exactly as they were (spaces, empty ones).
      entry['args'] = _args.text == _argsText
          ? (_entry['args'] is List ? _entry['args'] as List : const <Object?>[])
          : [
              for (final arg in const LineSplitter().convert(_args.text))
                if (arg.isNotEmpty) arg,
            ];
      final env = _env.text == _envText ? _map(_entry['env']) : _pairs(_env.text, '=');
      if (env == null) errors[_F.env] = l10n.mcpProblemRowKeyMissing;
      entry['env'] = env ?? const <String, Object?>{};
      if (_cwd.text.trim().isEmpty) {
        entry.remove('cwd');
      } else {
        entry['cwd'] = _cwd.text.trim();
      }
    }
    if (_advanced.writeInto(entry, l10n) case final problem?) errors[_F.number] = problem;
    setState(() => _errors = errors);
    return errors.isEmpty ? entry : null;
  }

  Future<void> _save() async {
    FocusManager.instance.primaryFocus?.unfocus();
    setState(() => _formError = null);
    final entry = _build();
    if (entry == null) return;
    final name = widget.existing?.name ?? _name.text.trim();
    final session = _session;
    if (session == null) return;
    setState(() => _saving = true);
    final refused = await ref.read(mcpHostActionsProvider).save(session, name, entry, base: widget.existing?.entry);
    if (!mounted) return;
    setState(() {
      _saving = false;
      _formError = refused;
    });
    if (refused != null) return;
    Feel.tick();
    _clean = _signature();
    Navigator.of(context).pop(true);
  }

  Future<void> _delete() async {
    final existing = widget.existing!;
    final l10n = context.l10n;
    final ok = await showAppDialog<bool>(
      context: context,
      builder: (dialog) => AlertDialog(
        title: Text(l10n.mcpDeleteTitle(existing.name)),
        content: Text(l10n.mcpHostDeleteBody),
        actions: [
          TextButton(onPressed: () => Navigator.pop(dialog, false), child: Text(l10n.commonCancel)),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: DshColors.of(dialog).danger,
              foregroundColor: DshColors.of(dialog).onDanger,
            ),
            onPressed: () => Navigator.pop(dialog, true),
            child: Text(l10n.commonDelete),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    setState(() {
      _deleting = true;
      _formError = null;
    });
    final session = _session;
    final refused = session == null
        ? l10n.commonEngineUnreachable
        : await ref.read(mcpHostActionsProvider).remove(session, existing.name, base: existing.entry);
    if (!mounted) return;
    setState(() {
      _deleting = false;
      _formError = refused;
    });
    if (refused != null) return;
    Feel.thud();
    _clean = _signature();
    Navigator.of(context).pop(true);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final colors = DshColors.of(context);
    final mono = AppType.mono(size: 15, color: theme.colorScheme.onSurface, height: 1.4);
    final busy = _saving || _deleting;
    final existing = widget.existing;
    final writable = ref.watch(mcpHostWritableProvider);
    final running = existing == null
        ? null
        : ref.watch(mcpServersProvider).value?.where((s) => s.name == existing.name).firstOrNull;
    final authorizationUrl = running?.authorization?.authorizationUrl;

    InputDecoration flagged(_F field, {String? hint}) =>
        InputDecoration(hintText: hint, error: _errors[field] == null ? null : const SizedBox.shrink());
    Widget lines(_F? field, TextEditingController controller, String label, String hint) => FormFieldBlock(
      label: label,
      error: _errors[field],
      helper: hint,
      child: TextField(
        controller: controller,
        enabled: !busy,
        minLines: 2,
        maxLines: 6,
        autocorrect: false,
        enableSuggestions: false,
        style: mono,
        decoration: field == null ? null : flagged(field),
      ),
    );

    final page = AppPage.list(
      title: existing?.name ?? l10n.mcpHostAdd,
      subtitle: Text(l10n.mcpHostHint),
      children: [
        Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SettingsSection(
              children: [
                SettingsSwitchTile(
                  icon: AppIcons.power,
                  title: l10n.commonEnable,
                  value: _enabled,
                  onChanged: busy ? null : (v) => _choose(() => _enabled = v),
                ),
              ],
            ),
            SettingsSection(
              footer: Text(l10n.mcpHostPlainValues),
              children: [
                FormFieldGroup(
                  children: [
                    FormFieldBlock(
                      label: l10n.commonName,
                      error: _errors[_F.name],
                      helper: existing != null ? l10n.mcpNameFixed : l10n.mcpNameHint,
                      child: TextField(
                        key: const ValueKey('mcp-host-name'),
                        controller: _name,
                        readOnly: existing != null,
                        enabled: !busy,
                        autocorrect: false,
                        enableSuggestions: false,
                        style: mono,
                        decoration: flagged(_F.name, hint: 'my-server'),
                      ),
                    ),
                    FormFieldBlock(
                      label: l10n.mcpTransport,
                      helper: _http ? null : l10n.mcpCommandHelp,
                      child: SegmentedPill<bool>(
                        segments: [
                          PillSegment(true, l10n.mcpTransportHttp),
                          PillSegment(false, l10n.mcpTransportStdio),
                        ],
                        selected: _http,
                        onChanged: busy ? (_) {} : (v) => _choose(() => _http = v),
                      ),
                    ),
                    if (_http) ...[
                      FormFieldBlock(
                        label: l10n.mcpUrl,
                        error: _errors[_F.url],
                        child: TextField(
                          key: const ValueKey('mcp-host-url'),
                          controller: _url,
                          enabled: !busy,
                          keyboardType: TextInputType.url,
                          autocorrect: false,
                          style: mono,
                          decoration: flagged(_F.url, hint: 'https://example.com/mcp'),
                        ),
                      ),
                      lines(_F.headers, _headers, l10n.mcpHeaders, l10n.mcpHeaderLines),
                    ] else ...[
                      FormFieldBlock(
                        label: l10n.mcpCommand,
                        error: _errors[_F.command],
                        child: TextField(
                          key: const ValueKey('mcp-host-command'),
                          controller: _command,
                          enabled: !busy,
                          autocorrect: false,
                          style: mono,
                          decoration: flagged(_F.command, hint: 'npx'),
                        ),
                      ),
                      lines(null, _args, l10n.mcpArgs, l10n.mcpArgLines),
                      lines(_F.env, _env, l10n.mcpEnv, l10n.mcpEnvLines),
                      FormFieldBlock(
                        label: l10n.mcpCwd,
                        helper: l10n.mcpCwdHint,
                        child: TextField(controller: _cwd, enabled: !busy, autocorrect: false, style: mono),
                      ),
                    ],
                  ],
                ),
              ],
            ),
            ..._advanced.sections(context, busy: busy, choose: _choose),
            // Signing in to a new OAuth server takes a custom server's account,
            // so only an entry that has OAuth shows its options here.
            if (_http && _entry['oauth'] is Map)
              SettingsSection(
                title: 'OAuth',
                footer: Text(l10n.mcpHostOAuthHelp),
                children: [
                  SettingsSwitchTile(
                    title: l10n.mcpUseOAuth,
                    value: _useOAuth,
                    onChanged: busy ? null : (v) => _choose(() => _useOAuth = v),
                  ),
                  if (_useOAuth)
                    FormFieldGroup(
                      children: [
                        FormFieldBlock(
                          label: l10n.mcpClientId,
                          child: TextField(controller: _clientId, enabled: !busy, autocorrect: false, style: mono),
                        ),
                        FormFieldBlock(
                          label: l10n.mcpScope,
                          child: TextField(controller: _scope, enabled: !busy, autocorrect: false, style: mono),
                        ),
                        ..._advanced.oauthFields(context, busy: busy),
                      ],
                    ),
                ],
              ),
            if (existing != null) ...[
              ConnectorAccountSection(
                title: l10n.mcpSignIn,
                where: (account) => account.key == mcpAccountKey(existing.name),
                hint: true,
                gap: kSettingsGroupMargin.bottom,
              ),
              if (authorizationUrl != null)
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
                  child: FilledButton.tonalIcon(
                    onPressed: () => unawaited(
                      launchUrl(
                        Uri.parse(authorizationUrl),
                        mode: LaunchMode.externalApplication,
                      ).catchError((_) => false),
                    ),
                    icon: const Icon(AppIcons.openExternal, size: 18),
                    label: Text(l10n.mcpOpenAuthorization),
                  ),
                ),
              if (existing.enabled)
                ListenableBuilder(
                  listenable: _edits,
                  builder: (context, _) {
                    final client = ref.read(activeConnectionProvider).value?.client;
                    final idle = !busy && client != null && _signature() == _clean;
                    return Padding(
                      padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
                      child: Row(
                        children: [
                          Expanded(
                            child: OutlinedButton.icon(
                              onPressed: idle ? () => probeMcpServer(context, client, existing.name) : null,
                              icon: const Icon(AppIcons.testConnection, size: 18),
                              label: Text(l10n.connectorsProbe),
                            ),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: OutlinedButton(
                              onPressed: idle ? () => restartMcpServer(context, client, existing.name) : null,
                              child: Text(l10n.connectorsRestart),
                            ),
                          ),
                        ],
                      ),
                    );
                  },
                ),
              if (!existing.own)
                Padding(
                  padding: const EdgeInsets.fromLTRB(24, 0, 24, 16),
                  child: Text(
                    l10n.mcpHostInherited,
                    style: theme.textTheme.bodySmall?.copyWith(color: colors.textTertiary),
                  ),
                ),
            ],
            SmoothSize(
              duration: AppMotion.of(context, AppMotion.standard),
              curve: AppMotion.std,
              alignment: Alignment.topCenter,
              child: _formError == null && !_errors.containsKey(_F.number)
                  ? const SizedBox(width: double.infinity)
                  : Padding(
                      padding: const EdgeInsets.fromLTRB(24, 0, 24, 16),
                      child: Text(
                        _formError ?? _errors[_F.number]!,
                        style: theme.textTheme.bodySmall?.copyWith(color: colors.danger),
                      ),
                    ),
            ),
            if (existing != null && existing.own)
              Center(
                child: TextButton.icon(
                  style: TextButton.styleFrom(foregroundColor: colors.danger),
                  onPressed: busy || !writable ? null : _delete,
                  icon: const Icon(AppIcons.delete, size: 19),
                  label: Text(l10n.mcpDelete),
                ),
              ),
            const SizedBox(height: FormBottomBar.height),
          ],
        ),
      ],
    );

    return DiscardGuard(
      listenable: _edits,
      isDirty: () => !busy && _signature() != _clean,
      child: Stack(
        children: [
          page,
          Positioned(
            left: 0,
            right: 0,
            bottom: MediaQuery.viewInsetsOf(context).bottom,
            child: FormBottomBar(
              child: FilledButton(
                key: const ValueKey('mcp-host-save'),
                onPressed: busy || !writable ? null : _save,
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
    );
  }
}
