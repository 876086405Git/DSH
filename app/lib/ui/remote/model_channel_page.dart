// 添加 / 编辑一个模型渠道: the service (a known one, or an address of the
// person's own), its key and models, then who runs on it. A new channel is
// handed to the agents ticked once it is saved; an existing one's switches
// act at once. The Host keeps the key; after saving only its last characters
// come back. An address of the person's own is asked which models it serves
// as soon as it and the key are in; typing them is only the fallback. DSH keeps its keys itself, so it takes the channel only while
// the key is typed here.

import 'dart:async';
import 'dart:convert';

import 'package:dsh_client/dsh_client.dart' hide SettingsSection;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../feel/feel.dart';
import '../../l10n/l10n.dart';
import '../../state/agent_backend_state.dart';
import '../../state/model_channels_state.dart';
import '../../state/providers_state.dart' show normalizeProviderKey;
import '../bots/bot_sheets.dart' show confirmDelete;
import '../chat/agent/agent_mark.dart';
import '../common/capsule_chip.dart';
import '../common/discard_guard.dart';
import '../common/field_paste.dart';
import '../common/list_page_row.dart';
import '../common/masked_text_controller.dart';
import '../common/smooth_size.dart';
import '../features/feature_widgets.dart';
import '../providers/provider_form_page.dart' show ModelPickerSheet, showModelPicker;
import '../providers/provider_widgets.dart';
import '../settings/settings_widgets.dart';
import '../shell/page_frame.dart';
import '../theme/app_icons.dart';
import '../theme/theme.dart';
import 'agent_sign_in_page.dart' show AgentRowSpinner;

const _dsh = 'dsh';

class ModelChannelPage extends ConsumerStatefulWidget {
  const ModelChannelPage({super.key, this.existing, required this.targets, this.forBackend});

  /// The channel being edited; its key is typed again only to change it.
  final ModelChannel? existing;
  final List<ModelChannelTarget> targets;

  /// The agent the channel is being added for: ticked from the start.
  final String? forBackend;

  @override
  ConsumerState<ModelChannelPage> createState() => _ModelChannelPageState();
}

class _ModelChannelPageState extends ConsumerState<ModelChannelPage> with FieldPaste<ModelChannelPage> {
  late ModelChannel? _channel = widget.existing;

  /// Null: an address of the person's own.
  ChannelPreset? _preset;
  var _protocol = channelProtocols.first;
  final _name = TextEditingController();
  final _url = TextEditingController();
  final _key = MaskedTextController();
  final _urlFocus = FocusNode();
  final _keyFocus = FocusNode();

  /// The models the channel serves; an agent that runs on one route takes the first.
  final _picked = ValueNotifier<List<String>>(const []);

  /// Typed model names, when the service would not list any.
  final _models = TextEditingController();

  /// What the service lists; null before it is asked, or when it would not say.
  List<String>? _listed;
  String? _listFailure;
  var _listing = false;

  /// What the list, or the failure, in hand was asked with.
  String? _listedFor;
  Timer? _listTimer;
  var _listRun = 0;
  var _saving = false;
  String? _urlError;
  String? _keyError;
  String? _modelError;
  String? _error;

  /// A new channel: who gets it once it is saved.
  final _staged = <String>{};

  /// An existing one: the switch that is being flipped.
  String? _busy;

  late final Listenable _edits = Listenable.merge([_name, _url, _key, _picked]);
  late String _clean;

  bool get _new => _channel == null;

  /// Several addresses that match no known service (made elsewhere): shown, not edited here.
  bool get _locked => !_new && _preset == null && _channel!.endpoints.length > 1;

  String _signature() => jsonEncode([_preset?.id, _protocol, _name.text, _url.text, _key.text, _picked.value]);

  @override
  void initState() {
    super.initState();
    final channel = _channel;
    if (channel == null) {
      _fill(channelPresets.first);
      final first = widget.forBackend;
      if (first != null) _staged.add(first);
    } else {
      _preset = presetOf(channel);
      _name.text = channel.name;
      _picked.value = channel.models;
      if (_preset == null && channel.endpoints.isNotEmpty) {
        _protocol = channel.endpoints.keys.first;
        _url.text = channel.endpoints.values.first;
      }
    }
    _clean = _signature();
    // A typed address is asked once it is finished, not at every pause: a
    // half-typed host would be sent the key.
    for (final node in [_urlFocus, _keyFocus]) {
      node.addListener(() {
        if (!node.hasFocus) _listSoon();
      });
    }
    _listSoon();
  }

  @override
  void dispose() {
    _name.dispose();
    _url.dispose();
    _key.dispose();
    _models.dispose();
    _picked.dispose();
    _urlFocus.dispose();
    _keyFocus.dispose();
    _listTimer?.cancel();
    super.dispose();
  }

  void _fill(ChannelPreset? preset) {
    _preset = preset;
    _picked.value = preset?.models ?? const [];
    _listed = null;
    _listFailure = null;
    _listedFor = null;
    _urlError = null;
    _modelError = null;
    _error = null;
    _settleStaged();
    _listSoon();
  }

  Map<String, String> get _endpoints =>
      _preset?.endpoints ?? (_locked ? _channel!.endpoints : {_protocol: _url.text.trim()});

  List<String> get _modelList => _picked.value;

  /// The service would not list its models: they are typed.
  bool get _manual => _listFailure != null && !_listing;

  /// What a model list would be asked with now; null while the form cannot ask.
  String? get _listKey {
    if (_preset != null) return null;
    final endpoints = _endpoints;
    final key = normalizeProviderKey(_key.text);
    if (key.isEmpty && _new) return null;
    for (final MapEntry(key: protocol, value: url) in endpoints.entries) {
      if (url.isEmpty ? protocol != 'gemini' : Uri.tryParse(url)?.hasAuthority != true) return null;
    }
    return jsonEncode([endpoints, key]);
  }

  void _listSoon() {
    _listTimer?.cancel();
    final asked = _listKey;
    if (asked != null && asked != _listedFor) _listTimer = Timer(Duration.zero, () => unawaited(_list()));
  }

  /// Asks the service, through the Host, which models it serves.
  Future<void> _list({bool again = false}) async {
    final asked = _listKey;
    if (!mounted || asked == null || (!again && asked == _listedFor)) return;
    final run = ++_listRun;
    final key = normalizeProviderKey(_key.text);
    setState(() {
      _listing = true;
      _listedFor = asked;
    });
    List<String>? listed;
    String? failure;
    try {
      listed = await ref
          .read(modelChannelActionsProvider)
          .models(_endpoints, key: key.isEmpty ? null : key, id: key.isEmpty ? _channel?.id : null);
    } on DshException catch (error) {
      failure = error.message;
    }
    if (!mounted || run != _listRun) return;
    setState(() {
      _listing = false;
      _listed = listed;
      _listFailure = failure;
      if (listed == null) {
        _models.text = _picked.value.join(', ');
        return;
      }
      _modelError = null;
      if (_new) {
        // Another service's models do not carry over; a short list is taken
        // whole, a long one is the person's to choose from.
        final kept = [..._picked.value.where(listed.contains)];
        _picked.value = kept.isEmpty && listed.length <= ModelPickerSheet.shortList ? listed : kept;
      }
      _settleStaged();
    });
  }

  Future<void> _choose() async {
    final listed = _listed;
    if (listed == null) return;
    final before = _picked.value;
    final chosen = await showModelPicker(
      context,
      // What was typed by hand before stays choosable.
      candidates: [
        for (final id in {...before, ...listed}) DiscoveredModel(id: id),
      ],
      added: const {},
      picked: {...before},
      confirmLabel: context.l10n.modelChannelModelsUse,
    );
    if (chosen == null || !mounted) return;
    final ids = [for (final model in chosen) model.id];
    setState(() {
      // What was chosen before keeps its place, so the default stays first.
      _picked.value = [...before.where(ids.contains), ...ids.where((id) => !before.contains(id))];
      _modelError = null;
      _settleStaged();
    });
  }

  String get _channelName => switch (_preset?.name ??
      (_name.text.trim().isNotEmpty ? _name.text.trim() : null) ??
      Uri.tryParse(_url.text.trim())?.host) {
    final name? when name.isNotEmpty => name,
    _ => _url.text.trim(),
  };

  /// Whether [backend] could run on the channel as the form has it; the Host
  /// has the last word once it is saved ([ModelChannel.fits]).
  bool _fits(String backend) {
    final endpoints = _endpoints;
    return switch (backend) {
      _dsh => channelFitsDsh(endpoints, _modelList, preset: _preset),
      'claude' => (endpoints['anthropic'] ?? '').isNotEmpty,
      'codex' => (endpoints['responses'] ?? '').isNotEmpty,
      'acp:agy' => endpoints['gemini'] == '',
      'acp:pi' =>
        _preset?.piProvider != null || (endpoints.values.any((url) => url.isNotEmpty) && _modelList.isNotEmpty),
      _ => false,
    };
  }

  /// A new channel goes to pi by default (it holds many); an agent that runs
  /// on one route is only switched when asked.
  void _settleStaged() {
    if (!_new) return;
    _staged.removeWhere((backend) => !_fits(backend));
    final pi = widget.targets.where((t) => t.backend == 'acp:pi' && t.installed).firstOrNull;
    if (pi != null && _fits('acp:pi')) _staged.add('acp:pi');
    final first = widget.forBackend;
    if (first != null && _fits(first)) _staged.add(first);
  }

  void _say(String text) => ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(content: Text(text)));

  Future<void> _paste() async {
    final text = normalizeProviderKey(await readClipboard(say: (message) => setState(() => _keyError = message)) ?? '');
    if (text.isEmpty || !mounted) return;
    _key.value = TextEditingValue(
      text: text,
      selection: TextSelection.collapsed(offset: text.length),
    );
    setState(() => _keyError = null);
    _listSoon();
  }

  Future<void> _save() async {
    final l10n = context.l10n;
    final key = normalizeProviderKey(_key.text);
    final custom = _preset == null && !_locked;
    FocusManager.instance.primaryFocus?.unfocus();
    // Saved straight from the keyboard: the service has not been asked yet.
    if (custom && _modelList.isEmpty) await _list();
    if (!mounted) return;
    setState(() {
      _keyError = _new && key.isEmpty ? l10n.agentApiKeyMissing : null;
      _urlError = custom && _protocol != 'gemini' && _url.text.trim().isEmpty ? l10n.agentApiKeyUrlInvalid : null;
      _modelError = custom && _modelList.isEmpty
          ? (_listed == null ? l10n.agentEndpointModelsMissing : l10n.modelChannelModelsPick)
          : null;
      _error = null;
    });
    if (_keyError != null || _urlError != null || _modelError != null) return;
    setState(() => _saving = true);
    final actions = ref.read(modelChannelActionsProvider);
    final staged = {..._staged};
    try {
      var saved = await actions.save(
        id: _channel?.id,
        name: _channelName,
        endpoints: _endpoints,
        models: _modelList,
        key: key.isEmpty ? null : key,
        piProvider: _preset?.piProvider ?? _channel?.piProvider,
      );
      final failed = <String>[];
      for (final backend in staged.where((b) => b != _dsh && saved.fits.contains(b))) {
        try {
          saved = await actions.use(saved.id, backend, on: true);
        } on DshException {
          failed.add(widget.targets.where((t) => t.backend == backend).firstOrNull?.label ?? backend);
        }
      }
      // DSH's route follows the channel: made when asked for, renewed with a new key.
      if (key.isNotEmpty &&
          (staged.contains(_dsh) || saved.dsh != null) &&
          channelFitsDsh(saved.endpoints, saved.models, preset: _preset)) {
        try {
          saved = await actions.giveToDsh(saved, key);
        } on Object {
          failed.add('DSH');
        }
      }
      ref.read(agentBackendsRefreshProvider.notifier).refresh();
      Feel.finished();
      if (!mounted) return;
      if (failed.isNotEmpty) _say(l10n.modelChannelGiveFailed(failed.join('、')));
      Navigator.of(context).pop();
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
    }
  }

  /// An existing channel's switch: handed over or taken back at once.
  Future<void> _flip(String backend, bool on) async {
    final channel = _channel!;
    final l10n = context.l10n;
    final actions = ref.read(modelChannelActionsProvider);
    final key = normalizeProviderKey(_key.text);
    if (backend == _dsh && on && key.isEmpty) {
      setState(() => _keyError = l10n.modelChannelDshNeedsKey);
      return;
    }
    setState(() => _busy = backend);
    try {
      final next = backend != _dsh
          ? await actions.use(channel.id, backend, on: on)
          : on
          ? await actions.giveToDsh(channel, key)
          : await actions.takeFromDsh(channel);
      if (!mounted) return;
      Feel.tick();
      setState(() => _channel = next);
      ref.read(agentBackendsRefreshProvider.notifier).refresh();
    } on Object catch (error) {
      if (mounted) _say(l10n.agentApiKeySwitchFailed(error is DshException ? error.message : '$error'));
    } finally {
      if (mounted) setState(() => _busy = null);
    }
  }

  Future<void> _remove() async {
    final channel = _channel!;
    final l10n = context.l10n;
    final sure = await confirmDelete(
      context,
      title: l10n.agentApiKeyRemoveTitle(channel.name),
      body: l10n.modelChannelRemoveBody,
    );
    if (!sure || !mounted) return;
    setState(() => _saving = true);
    try {
      await ref.read(modelChannelActionsProvider).remove(channel);
      ref.read(agentBackendsRefreshProvider.notifier).refresh();
      Feel.thud();
      if (mounted) Navigator.of(context).pop();
    } on Object catch (error) {
      if (!mounted) return;
      setState(() {
        _saving = false;
        _error = l10n.agentApiKeySaveFailed(error is DshException ? error.message : '$error');
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final colors = DshColors.of(context);
    final custom = _preset == null && !_locked;
    final channel = _channel;
    final mono = AppType.mono(size: 15, color: scheme.onSurface, height: 1.4);

    final page = AppPage.list(
      title: _new ? l10n.modelChannelsAdd : channel!.name,
      subtitle: _new ? null : Text(channel!.keyTail == null ? 'API Key' : 'API Key …${channel.keyTail}'),
      children: [
        Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SettingsSection(
              title: l10n.engineProviderBasicInfo,
              children: [
                FormFieldGroup(
                  children: [
                    if (_new)
                      FormFieldBlock(
                        label: l10n.agentApiKeyProvider,
                        child: Wrap(
                          spacing: 8,
                          runSpacing: 8,
                          children: [
                            for (final preset in channelPresets)
                              CapsuleChoiceChip(
                                label: preset.name,
                                selected: _preset == preset,
                                onSelected: () {
                                  if (!_saving) setState(() => _fill(preset));
                                },
                              ),
                            CapsuleChoiceChip(
                              label: l10n.agentApiKeyCustom,
                              selected: _preset == null,
                              onSelected: () {
                                if (!_saving) setState(() => _fill(null));
                              },
                            ),
                          ],
                        ),
                      ),
                    if (custom) ...[
                      FormFieldBlock(
                        label: l10n.agentEndpointName,
                        child: TextField(
                          controller: _name,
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
                            for (final protocol in channelProtocols)
                              CapsuleChoiceChip(
                                label: channelProtocolLabel(protocol),
                                selected: _protocol == protocol,
                                onSelected: () {
                                  if (_saving) return;
                                  setState(() {
                                    _protocol = protocol;
                                    _settleStaged();
                                  });
                                  _listSoon();
                                },
                              ),
                          ],
                        ),
                      ),
                      FormFieldBlock(
                        label: 'Base URL',
                        error: _urlError,
                        helper: _protocol == 'gemini' ? l10n.modelChannelGeminiUrlHint : null,
                        child: TextField(
                          controller: _url,
                          focusNode: _urlFocus,
                          enabled: !_saving,
                          style: mono,
                          autocorrect: false,
                          keyboardType: TextInputType.url,
                          textInputAction: TextInputAction.next,
                          onChanged: (_) => setState(() {
                            _urlError = null;
                            _settleStaged();
                          }),
                          decoration: InputDecoration(
                            hintText: _protocol == 'anthropic'
                                ? 'https://api.example.com'
                                : 'https://api.example.com/v1',
                            error: _urlError == null ? null : const SizedBox.shrink(),
                          ),
                        ),
                      ),
                    ] else if (!_new)
                      FormFieldBlock(
                        label: l10n.modelChannelAddresses,
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          spacing: 6,
                          children: [
                            for (final entry in _endpoints.entries) ...[
                              Text(
                                channelProtocolLabel(entry.key),
                                style: theme.textTheme.bodySmall?.copyWith(color: colors.textTertiary),
                              ),
                              Padding(
                                padding: const EdgeInsets.only(bottom: 4),
                                child: Text(
                                  entry.value.isEmpty ? l10n.modelChannelOfficial : entry.value,
                                  style: AppType.monoSmall().copyWith(color: scheme.onSurfaceVariant),
                                ),
                              ),
                            ],
                          ],
                        ),
                      ),
                    FormFieldBlock(
                      label: 'API Key',
                      error: _keyError,
                      helper: _new
                          ? l10n.agentApiKeyStaysOnHost
                          : l10n.modelChannelKeyKeep('…${channel!.keyTail ?? ''}'),
                      trailing: FormSmallButton(
                        label: l10n.commonPaste,
                        onPressed: _saving ? null : () => unawaited(_paste()),
                      ),
                      child: TextField(
                        controller: _key,
                        focusNode: _keyFocus,
                        enabled: !_saving,
                        autocorrect: false,
                        enableIMEPersonalizedLearning: false,
                        textInputAction: TextInputAction.done,
                        onChanged: (_) {
                          if (_keyError != null) setState(() => _keyError = null);
                        },
                        decoration: InputDecoration(
                          hintText: 'sk-…',
                          error: _keyError == null ? null : const SizedBox.shrink(),
                          suffixIcon: IconButton(
                            tooltip: _key.masked ? l10n.engineFieldShow : l10n.commonHide,
                            icon: Icon(_key.masked ? AppIcons.showSecret : AppIcons.hideSecret, size: 20),
                            onPressed: () => setState(() => _key.masked = !_key.masked),
                          ),
                        ),
                      ),
                    ),
                    // A known service's models are its own business; an address of the
                    // person's own is asked what it serves.
                    if (_preset == null)
                      FormFieldBlock(
                        label: l10n.agentEndpointModels,
                        helper: _manual
                            ? l10n.modelChannelModelsManual(_listFailure!)
                            : _modelList.length > 1
                            ? l10n.modelChannelModelsDefaultHint
                            : null,
                        error: _modelError,
                        trailing: _listing
                            ? null
                            : _listed != null
                            ? FormSmallButton(
                                label: l10n.modelChannelModelsChoose,
                                onPressed: _saving ? null : () => unawaited(_choose()),
                              )
                            : _manual
                            ? FormSmallButton(
                                label: l10n.commonRetry,
                                onPressed: _saving ? null : () => unawaited(_list(again: true)),
                              )
                            : null,
                        child: _manual
                            ? TextField(
                                controller: _models,
                                enabled: !_saving,
                                style: mono,
                                autocorrect: false,
                                textInputAction: TextInputAction.done,
                                onChanged: (text) => setState(() {
                                  _picked.value = [
                                    for (final part in text.split(RegExp(r'[,，\n]')))
                                      if (part.trim().isNotEmpty) part.trim(),
                                  ];
                                  _modelError = null;
                                  _settleStaged();
                                }),
                                decoration: InputDecoration(
                                  hintText: 'model-a, model-b',
                                  error: _modelError == null ? null : const SizedBox.shrink(),
                                ),
                              )
                            : _modelsView(context),
                      ),
                  ],
                ),
              ],
            ),
            _users(context),
            SmoothSize(
              duration: AppMotion.of(context, AppMotion.standard),
              curve: AppMotion.std,
              alignment: Alignment.topCenter,
              child: _error == null
                  ? const SizedBox(width: double.infinity)
                  : Padding(
                      padding: const EdgeInsets.fromLTRB(24, 12, 24, 0),
                      child: Semantics(
                        liveRegion: true,
                        child: Text(_error!, style: theme.textTheme.bodySmall?.copyWith(color: colors.danger)),
                      ),
                    ),
            ),
            if (!_new) ...[
              const SizedBox(height: 24),
              ListPageCard(
                children: [
                  ListPageRow(
                    icon: AppIcons.delete,
                    title: l10n.modelChannelRemove,
                    danger: true,
                    chevron: false,
                    onTap: _saving ? null : () => unawaited(_remove()),
                  ),
                ],
              ),
            ],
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

  /// The chosen models as chips, the default one lit; before there are any,
  /// what the form is waiting for.
  Widget _modelsView(BuildContext context) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final colors = DshColors.of(context);
    final picked = _modelList;
    final quiet = theme.textTheme.bodyMedium?.copyWith(color: colors.textTertiary);
    if (picked.isNotEmpty) {
      return Wrap(
        spacing: 8,
        runSpacing: 8,
        children: [
          for (final id in picked)
            CapsuleChoiceChip(
              label: id,
              selected: id == picked.first,
              onSelected: () {
                if (_saving || id == picked.first) return;
                Feel.tick();
                setState(() => _picked.value = [id, ...picked.where((each) => each != id)]);
              },
            ),
        ],
      );
    }
    if (_listing) {
      return Row(
        children: [
          const AgentRowSpinner(),
          const SizedBox(width: 10),
          Text(l10n.engineProviderFetchingModels, style: quiet),
        ],
      );
    }
    final listed = _listed;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Text(
        listed == null ? l10n.modelChannelModelsWait : l10n.modelChannelModelsFound(listed.length),
        style: quiet,
      ),
    );
  }

  /// Who runs on the channel: every agent that could, each with its switch.
  Widget _users(BuildContext context) {
    final l10n = context.l10n;
    final channel = _channel;
    bool fits(String backend) => backend == _dsh || channel == null ? _fits(backend) : channel.fits.contains(backend);
    bool on(String backend) => channel == null
        ? _staged.contains(backend)
        : backend == _dsh
        ? channel.dsh != null
        : channel.uses.contains(backend);

    Widget row(String backend, String label, Widget mark, {String? note, bool enabled = true}) => ListPageRow(
      leading: mark,
      title: label,
      subtitle: note,
      subtitleMaxLines: 2,
      chevron: false,
      trailing: _busy == backend
          ? const AgentRowSpinner()
          : Switch.adaptive(
              value: on(backend),
              onChanged: !enabled || _saving || _busy != null
                  ? null
                  : (value) {
                      if (channel != null) {
                        unawaited(_flip(backend, value));
                      } else {
                        Feel.tick();
                        setState(() => value ? _staged.add(backend) : _staged.remove(backend));
                      }
                    },
            ),
    );

    final rows = [
      for (final target in widget.targets)
        if (fits(target.backend))
          row(
            target.backend,
            target.label,
            AgentMark(id: target.backend, label: target.label),
            note: !target.installed
                ? l10n.agentBackendNotInstalled
                : target.many
                ? null
                : l10n.modelChannelSwitches,
            enabled: target.installed,
          ),
      if (fits(_dsh)) row(_dsh, 'DSH', const AgentMark.dsh(), note: channel == null ? null : l10n.modelChannelDshNote),
    ];
    return Padding(
      padding: const EdgeInsets.only(top: 24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ListPageCard(
            title: l10n.modelChannelUsers,
            children: rows.isEmpty
                ? [ListPageRow(icon: AppIcons.info, title: l10n.modelChannelNoUsers, titleMaxLines: 3)]
                : rows,
          ),
          FeatureNote(l10n.agentApiKeyNewChatsOnly),
        ],
      ),
    );
  }
}
