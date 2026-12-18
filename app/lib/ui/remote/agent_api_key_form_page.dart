// 添加 / 编辑 API Key for Claude, Codex or agy, laid out as 添加渠道 is: the
// service (official, a compatible vendor, or a custom endpoint) and model,
// then the address and the key; one pinned 「保存」. agy takes a Gemini key
// alone: no address, no model. The Host keeps the key;
// nothing here stores it, and after saving only its last characters come back.

import 'dart:async';
import 'dart:convert';

import 'package:dsh_client/dsh_client.dart' hide SettingsSection;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../feel/feel.dart';
import '../../l10n/l10n.dart';
import '../../state/agent_backend_state.dart' show agentBackendsConnectionProvider;
import '../../state/providers_state.dart' show normalizeProviderKey;
import '../common/capsule_chip.dart';
import '../common/discard_guard.dart';
import '../common/field_paste.dart';
import '../common/masked_text_controller.dart';
import '../common/smooth_size.dart';
import '../providers/provider_widgets.dart';
import '../settings/settings_widgets.dart';
import '../shell/page_frame.dart';
import '../theme/app_icons.dart';
import '../theme/theme.dart';

/// Where a key can point. Base URLs and models are the ones each vendor's own
/// Claude / Codex guide sets; [name] is how the Host lists the key.
typedef _Preset = ({String name, String baseUrl, String model});

const _claudeOfficial = (name: 'Anthropic', baseUrl: 'https://api.anthropic.com', model: '');
const _claudeVendors = <_Preset>[
  (name: 'DeepSeek', baseUrl: 'https://api.deepseek.com/anthropic', model: 'deepseek-flash[1m]'),
  (name: 'Kimi', baseUrl: 'https://api.moonshot.cn/anthropic', model: 'kimi-k3[1m]'),
  (name: '智谱 GLM', baseUrl: 'https://open.bigmodel.cn/api/anthropic', model: 'glm-5.4[1m]'),
];
// Codex only speaks the Responses API, which few relays serve.
const _codexOfficial = (name: 'OpenAI', baseUrl: 'https://api.openai.com/v1', model: '');
// Reaches agy as GEMINI_API_KEY; the Host keeps no address for it.
const _gemini = (name: 'Gemini', baseUrl: '', model: '');

/// The protocols a custom endpoint of pi's can speak, as pi names them.
const _endpointApis = [
  (api: 'openai-completions', label: 'OpenAI'),
  (api: 'openai-responses', label: 'OpenAI Responses'),
  (api: 'anthropic-messages', label: 'Anthropic'),
  (api: 'google-generative-ai', label: 'Gemini'),
];

/// Pops with the Host's keys once saved; the saved key is the one new chats use.
class AgentApiKeyFormPage extends ConsumerStatefulWidget {
  const AgentApiKeyFormPage({super.key, required this.backend, required this.saved, this.existing});

  /// `claude`, `codex` or `acp:agy`; `acp:pi` for one of its custom endpoints.
  final String backend;

  /// What the Host already has: a key saved under the same name is replaced.
  final AgentApiKeys saved;

  /// The key being edited; its secret is typed again (the Host never sends it).
  final AgentApiKey? existing;

  @override
  ConsumerState<AgentApiKeyFormPage> createState() => _AgentApiKeyFormPageState();
}

class _AgentApiKeyFormPageState extends ConsumerState<AgentApiKeyFormPage> with FieldPaste<AgentApiKeyFormPage> {
  /// agy: a Gemini key, with no address or model to fill.
  late final _keyOnly = widget.backend == 'acp:agy';
  late final _official = switch (widget.backend) {
    'claude' => _claudeOfficial,
    'acp:agy' => _gemini,
    _ => _codexOfficial,
  };
  late final _vendors = widget.backend == 'claude' ? _claudeVendors : const <_Preset>[];

  /// pi: an address of the person's own, with the protocol it speaks, a name
  /// to list it under and the models it serves (pi cannot ask it for them).
  late final _endpoint = widget.backend == 'acp:pi';
  final _label = TextEditingController();
  late var _api = widget.existing?.api ?? _endpointApis.first.api;
  String? _modelError;

  /// Null: 自定义.
  _Preset? _preset;
  final _url = TextEditingController();
  final _key = MaskedTextController();
  final _model = TextEditingController();
  var _saving = false;
  String? _urlError;
  String? _keyError;
  String? _error;

  late final Listenable _edits = Listenable.merge([_url, _key, _model, _label]);
  late String _clean;

  String _signature() => jsonEncode([_preset?.name, _url.text, _key.text, _model.text, _label.text, _api]);

  @override
  void initState() {
    super.initState();
    final existing = widget.existing;
    if (_endpoint) {
      _fill(null);
      _label.text = existing?.name ?? '';
      _url.text = existing?.baseUrl ?? '';
      _model.text = existing?.model ?? '';
    } else if (existing == null) {
      _fill(_official);
    } else {
      _fill(_keyOnly ? _official : [_official, ..._vendors].where((p) => p.baseUrl == existing.baseUrl).firstOrNull);
      _url.text = existing.baseUrl ?? '';
      _model.text = existing.model ?? '';
    }
    _clean = _signature();
  }

  @override
  void dispose() {
    _url.dispose();
    _key.dispose();
    _model.dispose();
    _label.dispose();
    super.dispose();
  }

  void _fill(_Preset? preset) {
    _preset = preset;
    _url.text = preset?.baseUrl ?? '';
    _model.text = preset?.model ?? '';
    _urlError = null;
    _error = null;
  }

  void _pick(_Preset? preset) {
    if (!_saving) setState(() => _fill(preset));
  }

  /// A preset's name; a custom endpoint keeps the name it was saved under, a
  /// new one is listed under its host.
  String get _name => switch ((_endpoint && _label.text.trim().isNotEmpty ? _label.text.trim() : null) ??
      _preset?.name ??
      (_preset == null ? widget.existing?.name : null) ??
      Uri.tryParse(_url.text.trim())?.host) {
    final name? when name.isNotEmpty => name,
    _ => _url.text.trim(),
  };

  Future<void> _paste() async {
    final text = normalizeProviderKey(await readClipboard(say: (message) => setState(() => _keyError = message)) ?? '');
    if (text.isEmpty || !mounted) return;
    _key.value = TextEditingValue(
      text: text,
      selection: TextSelection.collapsed(offset: text.length),
    );
    setState(() => _keyError = null);
  }

  Future<void> _save() async {
    final l10n = context.l10n;
    final key = normalizeProviderKey(_key.text);
    final url = _url.text.trim();
    final model = _model.text.trim();
    setState(() {
      _keyError = key.isEmpty ? l10n.agentApiKeyMissing : null;
      _urlError = url.isEmpty && !_keyOnly ? l10n.agentApiKeyUrlInvalid : null;
      _modelError = _endpoint && model.isEmpty ? l10n.agentEndpointModelsMissing : null;
      _error = null;
    });
    final connection = ref.read(agentBackendsConnectionProvider);
    if (key.isEmpty || _urlError != null || _modelError != null || connection == null) return;
    FocusManager.instance.primaryFocus?.unfocus();
    setState(() => _saving = true);
    final channel = connection.client.openAgentChannel();
    try {
      final saved = await channel.saveApiKey(
        widget.backend,
        name: _keyOnly ? _gemini.name : _name,
        baseUrl: _keyOnly ? null : url,
        key: key,
        model: model.isEmpty || _keyOnly ? null : model,
        api: _endpoint ? _api : null,
      );
      Feel.finished();
      if (mounted) Navigator.of(context).pop(saved);
    } on DshException catch (error) {
      if (!mounted) return;
      setState(() {
        _saving = false;
        switch (error) {
          case DshRemoteException(code: 'agent-backends/api-key-url-invalid'):
            _urlError = l10n.agentApiKeyUrlInvalid;
          case DshRemoteException(code: 'agent-backends/api-key-invalid'):
            _keyError = l10n.agentApiKeyInvalid;
          default:
            _error = l10n.agentApiKeySaveFailed(error.message);
        }
      });
    } finally {
      unawaited(channel.dispose());
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final colors = DshColors.of(context);
    final custom = _preset == null;
    final replaces = widget.saved.keys.where((key) => key.name == _name && key.keyTail != null).firstOrNull;
    final mono = AppType.mono(size: 15, color: scheme.onSurface, height: 1.4);

    final page = AppPage.list(
      title: _endpoint
          ? (widget.existing == null ? l10n.agentEndpointsAdd : l10n.agentEndpointsEdit)
          : (widget.existing == null ? l10n.agentApiKeysAdd : l10n.agentApiKeysEdit),
      children: [
        Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SettingsSection(
              title: l10n.engineProviderBasicInfo,
              children: [
                FormFieldGroup(
                  children: [
                    if (_endpoint) ...[
                      FormFieldBlock(
                        label: l10n.agentEndpointName,
                        child: TextField(
                          controller: _label,
                          enabled: !_saving,
                          autocorrect: false,
                          textInputAction: TextInputAction.next,
                          decoration: InputDecoration(hintText: Uri.tryParse(_url.text.trim())?.host),
                        ),
                      ),
                      FormFieldBlock(
                        label: l10n.agentEndpointProtocol,
                        child: Wrap(
                          spacing: 8,
                          runSpacing: 8,
                          children: [
                            for (final choice in _endpointApis)
                              CapsuleChoiceChip(
                                label: choice.label,
                                selected: _api == choice.api,
                                onSelected: () {
                                  if (!_saving) setState(() => _api = choice.api);
                                },
                              ),
                          ],
                        ),
                      ),
                    ] else
                    FormFieldBlock(
                      label: l10n.agentApiKeyProvider,
                      child: Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: [
                          CapsuleChoiceChip(
                            label: _keyOnly ? _gemini.name : l10n.agentApiKeyOfficial,
                            selected: _preset == _official,
                            onSelected: () => _pick(_official),
                          ),
                          for (final vendor in _vendors)
                            CapsuleChoiceChip(
                              label: vendor.name,
                              selected: _preset == vendor,
                              onSelected: () => _pick(vendor),
                            ),
                          if (!_keyOnly)
                            CapsuleChoiceChip(
                              label: l10n.agentApiKeyCustom,
                              selected: custom,
                              onSelected: () => _pick(null),
                            ),
                        ],
                      ),
                    ),
                    if (!_keyOnly)
                      FormFieldBlock(
                        label: _endpoint ? l10n.agentEndpointModels : l10n.agentApiKeyModel,
                        helper: _endpoint ? l10n.agentEndpointModelsHint : l10n.agentApiKeyModelHint,
                        error: _modelError,
                        child: TextField(
                          controller: _model,
                          enabled: !_saving,
                          style: mono,
                          autocorrect: false,
                          textInputAction: TextInputAction.next,
                          onChanged: (_) {
                            if (_modelError != null) setState(() => _modelError = null);
                          },
                          decoration: InputDecoration(
                            hintText: _endpoint ? 'model-a, model-b' : '—',
                            error: _modelError == null ? null : const SizedBox.shrink(),
                          ),
                        ),
                      ),
                  ],
                ),
              ],
            ),
            SettingsSection(
              title: l10n.engineProviderConnection,
              children: [
                FormFieldGroup(
                  children: [
                    if (!_keyOnly)
                      FormFieldBlock(
                        label: 'Base URL',
                        error: _urlError,
                        helper: _endpoint
                            ? null
                            : custom
                            ? (widget.backend == 'codex'
                                  ? l10n.agentApiKeyCustomCodexHint
                                  : l10n.agentApiKeyCustomClaudeHint)
                            : null,
                        child: TextField(
                          controller: _url,
                          readOnly: !custom,
                          enabled: !_saving,
                          style: custom ? mono : mono.copyWith(color: scheme.onSurfaceVariant),
                          autocorrect: false,
                          keyboardType: TextInputType.url,
                          textInputAction: TextInputAction.next,
                          onChanged: (_) => setState(() => _urlError = null),
                          decoration: InputDecoration(
                            hintText: widget.backend == 'claude'
                                ? 'https://api.example.com'
                                : 'https://api.example.com/v1',
                            error: _urlError == null ? null : const SizedBox.shrink(),
                          ),
                        ),
                      ),
                    FormFieldBlock(
                      label: 'API Key',
                      error: _keyError,
                      helper: replaces != null
                          ? l10n.agentApiKeyReplaces('…${replaces.keyTail}')
                          : _keyOnly
                          ? l10n.agentApiKeyGeminiHelper
                          : l10n.agentApiKeyStaysOnHost,
                      trailing: FormSmallButton(
                        label: l10n.commonPaste,
                        onPressed: _saving ? null : () => unawaited(_paste()),
                      ),
                      child: TextField(
                        controller: _key,
                        enabled: !_saving,
                        autocorrect: false,
                        enableIMEPersonalizedLearning: false,
                        onChanged: (_) {
                          if (_keyError != null) setState(() => _keyError = null);
                        },
                        onSubmitted: (_) {
                          if (!_saving) unawaited(_save());
                        },
                        decoration: InputDecoration(
                          hintText: _keyOnly ? 'AIza…' : 'sk-…',
                          error: _keyError == null ? null : const SizedBox.shrink(),
                          suffixIcon: IconButton(
                            tooltip: _key.masked ? l10n.engineFieldShow : l10n.commonHide,
                            icon: Icon(_key.masked ? AppIcons.showSecret : AppIcons.hideSecret, size: 20),
                            onPressed: () => setState(() => _key.masked = !_key.masked),
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ],
            ),
            SmoothSize(
              duration: AppMotion.of(context, AppMotion.standard),
              curve: AppMotion.std,
              alignment: Alignment.topCenter,
              child: _error == null
                  ? const SizedBox(width: double.infinity)
                  : Padding(
                      padding: const EdgeInsets.fromLTRB(24, 0, 24, 16),
                      child: Semantics(
                        liveRegion: true,
                        child: Text(_error!, style: theme.textTheme.bodySmall?.copyWith(color: colors.danger)),
                      ),
                    ),
            ),
            const SizedBox(height: FormBottomBar.height),
          ],
        ),
      ],
    );

    return DiscardGuard(
      listenable: _edits,
      isDirty: () => !_saving && _signature() != _clean,
      child: Stack(
        children: [
          page,
          Positioned(
            left: 0,
            right: 0,
            bottom: MediaQuery.viewInsetsOf(context).bottom,
            child: FormBottomBar(
              child: FilledButton(
                onPressed: _saving ? null : _save,
                child: _saving
                    ? Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          SizedBox.square(
                            dimension: 16,
                            child: CircularProgressIndicator(strokeWidth: 2, color: scheme.onPrimary),
                          ),
                          const SizedBox(width: 10),
                          Text(l10n.agentApiKeySaving),
                        ],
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
