// 添加 / 编辑 MCP 服务器: the official Connectors form on a phone — a remote
// server (URL, headers, token or OAuth) or a local command (one row per
// argument, environment, working directory). The Host validates, stores
// secrets under credential references and refuses with its own words; the
// page only checks what would make a save pointless.

import 'dart:convert';

import 'package:dsh_client/dsh_client.dart'
    show CustomMcpServer, McpAuthentication, McpDraftRow, McpServerDraft, McpTransport;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../feel/feel.dart';
import '../../../l10n/l10n.dart';
import '../../../state/connection_state.dart' show activeConnectionProvider;
import '../../../state/custom_mcp_state.dart';
import '../../common/app_dialog.dart';
import '../../common/discard_guard.dart';
import '../../common/smooth_size.dart';
import '../../providers/provider_widgets.dart' show FormBottomBar, FormFieldBlock, FormFieldGroup, FormSmallButton;
import '../../settings/settings_widgets.dart';
import '../../shell/page_frame.dart';
import '../../theme/app_icons.dart';
import '../../theme/theme.dart';
import '../connector_accounts.dart';
import 'custom_mcp_errors.dart';
import 'mcp_probe.dart';
import 'mcp_server_advanced_page.dart';

/// Names that hold a secret: their environment rows start out as secrets.
final _secretName = RegExp('key|token|secret|passw|auth|credential|cookie', caseSensitive: false);

class McpServerFormPage extends ConsumerStatefulWidget {
  const McpServerFormPage({super.key, this.existing});

  /// Null to add one; an editable row (its [CustomMcpServer.draft] is set).
  final CustomMcpServer? existing;

  @override
  ConsumerState<McpServerFormPage> createState() => _McpServerFormPageState();
}

/// One header or environment row. A stored secret keeps its [ref] until a
/// value replaces it.
class _Pair {
  _Pair(McpDraftRow row, {this.autoSecret = false})
    : key = TextEditingController(text: row.key),
      value = TextEditingController(text: row.value),
      secret = row.secret,
      ref = row.ref;

  final TextEditingController key;
  final TextEditingController value;
  bool secret;
  final String? ref;

  /// Follows the name until the person sets it ([_secretName]).
  bool autoSecret;
  final id = UniqueKey();

  McpDraftRow get row => McpDraftRow(key: key.text.trim(), value: value.text, secret: secret, ref: secret ? ref : null);

  void dispose() {
    key.dispose();
    value.dispose();
  }
}

enum _F { name, url, command, token }

class _McpServerFormPageState extends ConsumerState<McpServerFormPage> {
  late final McpServerDraft _initial = widget.existing?.draft ?? const McpServerDraft(name: '');
  late final _name = TextEditingController(text: _initial.name);
  late final _url = TextEditingController(text: _initial.url);
  late final _command = TextEditingController(text: _initial.command);
  late final _cwd = TextEditingController(text: _initial.cwd);
  late final _token = TextEditingController(text: _initial.token);
  late final _clientId = TextEditingController(text: _initial.clientId);
  late final _scope = TextEditingController(text: _initial.scope);
  late final _args = [for (final arg in _initial.args) TextEditingController(text: arg)];
  late final _headers = [for (final row in _initial.headers) _Pair(row)];
  late final _env = [for (final row in _initial.env) _Pair(row)];
  late McpTransport _transport = _initial.transport;
  late McpAuthentication _auth = _initial.auth;

  bool _saving = false;
  bool _deleting = false;
  String? _formError;
  Map<_F, String> _errors = const {};

  /// Bumped on every row added or removed, so [DiscardGuard] hears it.
  final _rows = ValueNotifier(0);
  late String _clean = _signature();

  bool get _editing => widget.existing != null;

  /// The row a save or delete goes over: the one the page opened with, or the
  /// one its advanced options page saved.
  late CustomMcpServer? _base = widget.existing;

  Listenable get _edits => Listenable.merge([
    _rows,
    _name,
    _url,
    _command,
    _cwd,
    _token,
    _clientId,
    _scope,
    ..._args,
    for (final pair in [..._headers, ..._env]) ...[pair.key, pair.value],
  ]);

  McpServerDraft _draft() {
    final http = _transport == McpTransport.streamableHttp;
    return McpServerDraft(
      name: _name.text.trim(),
      transport: _transport,
      url: http ? _url.text.trim() : '',
      headers: http ? [for (final pair in _headers) pair.row] : const [],
      command: http ? '' : _command.text.trim(),
      args: http ? const [] : [for (final arg in _args) arg.text],
      env: http ? const [] : [for (final pair in _env) pair.row],
      cwd: http ? '' : _cwd.text.trim(),
      auth: http ? _auth : McpAuthentication.none,
      token: http && _auth == McpAuthentication.token ? _token.text.trim() : '',
      tokenRef: http && _auth == McpAuthentication.token ? _initial.tokenRef : null,
      clientId: http && _auth == McpAuthentication.oauth ? _clientId.text.trim() : '',
      scope: http && _auth == McpAuthentication.oauth ? _scope.text.trim() : '',
    );
  }

  String _signature() => jsonEncode(_draft().toJson());

  @override
  void dispose() {
    for (final c in [_name, _url, _command, _cwd, _token, _clientId, _scope, ..._args]) {
      c.dispose();
    }
    for (final pair in [..._headers, ..._env]) {
      pair.dispose();
    }
    _rows.dispose();
    super.dispose();
  }

  void _editRows(VoidCallback change) {
    setState(change);
    _rows.value++;
  }

  void _edited(_F field) {
    if (_errors.containsKey(field)) setState(() => _errors = {..._errors}..remove(field));
  }

  Map<_F, String> _check(McpServerDraft draft) {
    final l10n = context.l10n;
    final http = draft.transport == McpTransport.streamableHttp;
    return {
      if (draft.name.isEmpty) _F.name: l10n.mcpNameRequired,
      if (http && draft.url.isEmpty) _F.url: l10n.mcpUrlRequired,
      if (!http && draft.command.isEmpty) _F.command: l10n.mcpCommandRequired,
      if (http && draft.auth == McpAuthentication.token && draft.token.isEmpty && draft.tokenRef == null)
        _F.token: l10n.mcpTokenRequired,
    };
  }

  Future<void> _save() async {
    FocusManager.instance.primaryFocus?.unfocus();
    final draft = _draft();
    final errors = _check(draft);
    setState(() {
      _errors = errors;
      _formError = null;
    });
    if (errors.isNotEmpty) return;
    setState(() => _saving = true);
    try {
      await ref.read(customMcpActionsProvider).save(draft, base: _base);
      if (!mounted) return;
      Feel.tick();
      _clean = _signature();
      Navigator.of(context).pop(true);
    } catch (error) {
      if (mounted) setState(() => _formError = customMcpErrorText(context.l10n, error));
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _delete() async {
    final existing = widget.existing!;
    final l10n = context.l10n;
    final ok = await showAppDialog<bool>(
      context: context,
      builder: (dialog) => AlertDialog(
        title: Text(l10n.mcpDeleteTitle(existing.name)),
        content: Text(l10n.mcpDeleteBody),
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
    try {
      await ref.read(customMcpActionsProvider).remove(_base ?? existing);
      if (!mounted) return;
      Feel.thud();
      _clean = _signature();
      Navigator.of(context).pop(true);
    } catch (error) {
      if (mounted) setState(() => _formError = customMcpErrorText(l10n, error));
    } finally {
      if (mounted) setState(() => _deleting = false);
    }
  }

  Future<void> _openAdvanced(CustomMcpServer server) async {
    final host = ref.read(activeConnectionProvider).value?.client;
    if (!await openMcpServerAdvanced(context, server) || !mounted) return;
    // A row read from another Host is no base for this form.
    if (ref.read(activeConnectionProvider).value?.client != host) return;
    try {
      final list = await ref.read(customMcpActionsProvider).ensure();
      final now = list.servers.where((row) => row.id == server.id).firstOrNull;
      // Only the advanced options may have moved: a server whose other fields
      // changed elsewhere keeps the old base, so this form's save still stops.
      final before = _base;
      if (now == null || before == null || jsonEncode(now.draft?.toJson()) != jsonEncode(before.draft?.toJson())) return;
      if (mounted) setState(() => _base = now);
    } catch (_) {
      // The next save reads the list again and says what is wrong.
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final colors = DshColors.of(context);
    final mono = AppType.mono(size: 15, color: theme.colorScheme.onSurface, height: 1.4);
    final busy = _saving || _deleting;
    final http = _transport == McpTransport.streamableHttp;
    final existing = widget.existing;

    InputDecoration flagged(_F field, {String? hint}) =>
        InputDecoration(hintText: hint, error: _errors[field] == null ? null : const SizedBox.shrink());

    final page = AppPage.list(
      title: existing?.name ?? l10n.mcpAddTitle,
      subtitle: existing == null ? null : Text(l10n.connectorsServers),
      children: [
        Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SettingsSection(
              children: [
                FormFieldGroup(
                  children: [
                    FormFieldBlock(
                      label: l10n.commonName,
                      error: _errors[_F.name],
                      helper: _editing ? l10n.mcpNameFixed : l10n.mcpNameHint,
                      child: TextField(
                        key: const ValueKey('mcp-name'),
                        controller: _name,
                        readOnly: _editing,
                        enabled: !busy,
                        autocorrect: false,
                        enableSuggestions: false,
                        style: mono,
                        onChanged: (_) => _edited(_F.name),
                        decoration: flagged(_F.name, hint: 'my-server'),
                      ),
                    ),
                    FormFieldBlock(
                      label: l10n.mcpTransport,
                      helper: http ? null : l10n.mcpCommandHelp,
                      child: SegmentedPill<McpTransport>(
                        segments: [
                          PillSegment(McpTransport.streamableHttp, l10n.mcpTransportHttp),
                          PillSegment(McpTransport.stdio, l10n.mcpTransportStdio),
                        ],
                        selected: _transport,
                        onChanged: busy ? (_) {} : (v) => _editRows(() => _transport = v),
                      ),
                    ),
                  ],
                ),
              ],
            ),
            if (http) ..._remote(l10n, mono, busy, flagged) else ..._local(l10n, mono, busy, flagged),
            // Its own page writes the row: not while this one holds changes.
            if (existing != null && existing.state == 'on' && ref.watch(mcpServerRowApiProvider) != null)
              ListenableBuilder(
                listenable: _edits,
                builder: (context, _) => SettingsSection(
                  children: [
                    SettingsTile(
                      key: const ValueKey('mcp-advanced'),
                      icon: AppIcons.configure,
                      title: l10n.mcpAdvanced,
                      subtitle: l10n.mcpAdvancedHint,
                      onTap: !busy && _signature() == _clean ? () => _openAdvanced(existing) : null,
                    ),
                  ],
                ),
              ),
            // The manager's probe and restart run the saved row: not while
            // the page holds changes it would not test.
            if (existing != null && existing.state == 'on')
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
            if (existing != null && existing.inherited)
              Padding(
                padding: const EdgeInsets.fromLTRB(24, 0, 24, 16),
                child: Text(
                  l10n.mcpInheritedNote,
                  style: theme.textTheme.bodySmall?.copyWith(color: colors.textTertiary),
                ),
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
            if (existing != null && !existing.inherited)
              Center(
                child: TextButton.icon(
                  style: TextButton.styleFrom(foregroundColor: colors.danger),
                  onPressed: busy ? null : _delete,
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
                onPressed: busy ? null : _save,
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

  List<Widget> _remote(
    L10n l10n,
    TextStyle mono,
    bool busy,
    InputDecoration Function(_F, {String? hint}) flagged,
  ) => [
    SettingsSection(
      children: [
        FormFieldGroup(
          children: [
            FormFieldBlock(
              label: l10n.mcpUrl,
              error: _errors[_F.url],
              child: TextField(
                key: const ValueKey('mcp-url'),
                controller: _url,
                enabled: !busy,
                keyboardType: TextInputType.url,
                autocorrect: false,
                style: mono,
                onChanged: (_) => _edited(_F.url),
                decoration: flagged(_F.url, hint: 'https://example.com/mcp'),
              ),
            ),
          ],
        ),
      ],
    ),
    SettingsSection(
      title: l10n.mcpAuth,
      footer: _auth == McpAuthentication.oauth ? Text(l10n.mcpOAuthHelp) : null,
      children: [
        FormFieldGroup(
          children: [
            Padding(
              padding: const EdgeInsets.only(bottom: 16),
              child: SegmentedPill<McpAuthentication>(
                segments: [
                  PillSegment(McpAuthentication.none, l10n.mcpAuthNone),
                  PillSegment(McpAuthentication.token, l10n.mcpAuthToken),
                  const PillSegment(McpAuthentication.oauth, 'OAuth'),
                ],
                selected: _auth,
                onChanged: busy ? (_) {} : (v) => _editRows(() => _auth = v),
              ),
            ),
            if (_auth == McpAuthentication.token)
              FormFieldBlock(
                label: l10n.mcpToken,
                error: _errors[_F.token],
                helper: _initial.tokenRef != null ? l10n.mcpSecretKept : null,
                child: _SecretField(
                  key: const ValueKey('mcp-token'),
                  controller: _token,
                  enabled: !busy,
                  onChanged: (_) => _edited(_F.token),
                  error: _errors[_F.token] != null,
                ),
              ),
            if (_auth == McpAuthentication.oauth) ...[
              FormFieldBlock(
                label: l10n.mcpClientId,
                child: TextField(controller: _clientId, enabled: !busy, autocorrect: false, style: mono),
              ),
              FormFieldBlock(
                label: l10n.mcpScope,
                child: TextField(controller: _scope, enabled: !busy, autocorrect: false, style: mono),
              ),
            ],
          ],
        ),
      ],
    ),
    // Its grant, once saved with OAuth: 连接 here or on the connectors page.
    if (widget.existing case final existing? when _initial.auth == McpAuthentication.oauth)
      ConnectorAccountSection(
        title: l10n.mcpSignIn,
        where: (account) => account.key == mcpAccountKey(existing.name),
        hint: true,
        margin: const EdgeInsets.fromLTRB(16, 0, 16, 0),
        gap: kSettingsGroupMargin.bottom,
      ),
    _PairSection(
      kind: 'header',
      title: l10n.mcpHeaders,
      addLabel: l10n.mcpHeaderAdd,
      pairs: _headers,
      busy: busy,
      onChanged: _editRows,
      newPair: () => _Pair(const McpDraftRow(key: '')),
    ),
  ];

  List<Widget> _local(
    L10n l10n,
    TextStyle mono,
    bool busy,
    InputDecoration Function(_F, {String? hint}) flagged,
  ) => [
    SettingsSection(
      children: [
        FormFieldGroup(
          children: [
            FormFieldBlock(
              label: l10n.mcpCommand,
              error: _errors[_F.command],
              child: TextField(
                key: const ValueKey('mcp-command'),
                controller: _command,
                enabled: !busy,
                autocorrect: false,
                enableSuggestions: false,
                style: mono,
                onChanged: (_) => _edited(_F.command),
                decoration: flagged(_F.command, hint: 'npx'),
              ),
            ),
            for (final (index, arg) in _args.indexed)
              FormFieldBlock(
                key: ObjectKey(arg),
                label: l10n.mcpArg(index + 1),
                trailing: FormSmallButton(
                  label: l10n.commonDelete,
                  onPressed: busy ? null : () => _editRows(() => _args.remove(arg)),
                ),
                child: TextField(
                  key: ValueKey('mcp-arg-$index'),
                  controller: arg,
                  enabled: !busy,
                  autocorrect: false,
                  enableSuggestions: false,
                  style: mono,
                ),
              ),
            Padding(
              padding: const EdgeInsets.only(bottom: 16),
              child: Align(
                alignment: Alignment.centerLeft,
                child: TextButton.icon(
                  onPressed: busy ? null : () => _editRows(() => _args.add(TextEditingController())),
                  icon: const Icon(AppIcons.add, size: 18),
                  label: Text(l10n.mcpArgAdd),
                ),
              ),
            ),
            FormFieldBlock(
              label: l10n.mcpCwd,
              child: TextField(
                controller: _cwd,
                enabled: !busy,
                autocorrect: false,
                style: mono,
                decoration: InputDecoration(hintText: l10n.mcpCwdHint),
              ),
            ),
          ],
        ),
      ],
    ),
    _PairSection(
      kind: 'env',
      title: l10n.mcpEnv,
      addLabel: l10n.mcpEnvAdd,
      pairs: _env,
      busy: busy,
      onChanged: _editRows,
      newPair: () => _Pair(const McpDraftRow(key: ''), autoSecret: true),
    ),
  ];
}

/// Header or environment rows: name, value, whether the value is a secret
/// (stored in the Host's credentials, the config keeps a reference).
class _PairSection extends StatelessWidget {
  const _PairSection({
    required this.kind,
    required this.title,
    required this.addLabel,
    required this.pairs,
    required this.busy,
    required this.onChanged,
    required this.newPair,
  });

  /// header / env: names the fields' keys.
  final String kind;
  final String title;
  final String addLabel;
  final List<_Pair> pairs;
  final bool busy;
  final void Function(VoidCallback change) onChanged;
  final _Pair Function() newPair;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final mono = AppType.mono(size: 15, color: Theme.of(context).colorScheme.onSurface, height: 1.4);
    return SettingsSection(
      title: title,
      footer: pairs.any((pair) => pair.secret) ? Text(l10n.mcpRowSecretHelp) : null,
      children: [
        FormFieldGroup(
          children: [
            for (final (index, pair) in pairs.indexed)
              Column(
                key: pair.id,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  FormFieldBlock(
                    label: l10n.commonName,
                    trailing: FormSmallButton(
                      label: l10n.commonDelete,
                      onPressed: busy ? null : () => onChanged(() => pairs.remove(pair)),
                    ),
                    child: TextField(
                      key: ValueKey('mcp-$kind-key-$index'),
                      controller: pair.key,
                      enabled: !busy,
                      autocorrect: false,
                      enableSuggestions: false,
                      style: mono,
                      onChanged: (name) {
                        if (pair.autoSecret && pair.ref == null && _secretName.hasMatch(name) != pair.secret) {
                          onChanged(() => pair.secret = !pair.secret);
                        }
                      },
                    ),
                  ),
                  FormFieldBlock(
                    label: l10n.mcpRowValue,
                    helper: pair.secret && pair.ref != null ? l10n.mcpSecretKept : null,
                    trailing: _SecretToggle(
                      on: pair.secret,
                      onChanged: busy
                          ? null
                          : (on) => onChanged(() {
                              pair
                                ..secret = on
                                ..autoSecret = false;
                            }),
                    ),
                    child: _SecretField(
                      key: ValueKey('mcp-$kind-value-$index'),
                      controller: pair.value,
                      enabled: !busy,
                      secret: pair.secret,
                      style: mono,
                    ),
                  ),
                ],
              ),
            Padding(
              padding: const EdgeInsets.only(bottom: 16),
              child: Align(
                alignment: Alignment.centerLeft,
                child: TextButton.icon(
                  onPressed: busy ? null : () => onChanged(() => pairs.add(newPair())),
                  icon: const Icon(AppIcons.add, size: 18),
                  label: Text(addLabel),
                ),
              ),
            ),
          ],
        ),
      ],
    );
  }
}

/// 「密钥」 beside a value's label: a lock that is filled while it is on.
class _SecretToggle extends StatelessWidget {
  const _SecretToggle({required this.on, required this.onChanged});

  final bool on;
  final ValueChanged<bool>? onChanged;

  @override
  Widget build(BuildContext context) {
    final colors = DshColors.of(context);
    final color = on ? Theme.of(context).colorScheme.primary : colors.textTertiary;
    return Semantics(
      toggled: on,
      child: TextButton.icon(
        style: TextButton.styleFrom(
          padding: const EdgeInsets.symmetric(horizontal: 6),
          minimumSize: const Size(0, 28),
          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
          visualDensity: VisualDensity.compact,
          foregroundColor: color,
          textStyle: Theme.of(context).textTheme.labelMedium,
        ),
        onPressed: onChanged == null ? null : () => onChanged!(!on),
        icon: Icon(on ? AppIcons.lockActive : AppIcons.lock, size: 15),
        label: Text(context.l10n.mcpRowSecret),
      ),
    );
  }
}

/// A value nobody should read over a shoulder, with a show / hide eye. A row
/// flips [secret] while its name is typed; one field for both keeps its
/// focus and text input connection through the flip.
class _SecretField extends StatefulWidget {
  const _SecretField({
    super.key,
    required this.controller,
    required this.enabled,
    this.onChanged,
    this.error = false,
    this.secret = true,
    this.style,
  });

  final TextEditingController controller;
  final bool enabled;
  final ValueChanged<String>? onChanged;
  final bool error;
  final bool secret;
  final TextStyle? style;

  @override
  State<_SecretField> createState() => _SecretFieldState();
}

class _SecretFieldState extends State<_SecretField> {
  bool _obscure = true;

  @override
  void didUpdateWidget(_SecretField old) {
    super.didUpdateWidget(old);
    // A value made secret again starts hidden, whatever it showed before.
    if (widget.secret && !old.secret) _obscure = true;
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final secret = widget.secret;
    return TextField(
      controller: widget.controller,
      enabled: widget.enabled,
      style: widget.style,
      obscureText: secret && _obscure,
      obscuringCharacter: '•',
      autocorrect: false,
      enableSuggestions: false,
      enableIMEPersonalizedLearning: !secret,
      keyboardType: secret ? TextInputType.visiblePassword : TextInputType.text,
      onChanged: widget.onChanged,
      decoration: InputDecoration(
        error: widget.error ? const SizedBox.shrink() : null,
        suffixIcon: secret
            ? IconButton(
                tooltip: _obscure ? l10n.engineFieldShow : l10n.commonHide,
                icon: Icon(_obscure ? AppIcons.showSecret : AppIcons.hideSecret, size: 20),
                onPressed: () => setState(() => _obscure = !_obscure),
              )
            : null,
      ),
    );
  }
}

/// Opens the form; true once it saved or deleted.
Future<bool> openMcpServerForm(BuildContext context, {CustomMcpServer? existing}) async =>
    await Navigator.of(
      context,
    ).push<bool>(MaterialPageRoute<bool>(builder: (_) => McpServerFormPage(existing: existing))) ??
    false;
