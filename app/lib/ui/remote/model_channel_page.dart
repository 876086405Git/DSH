// 添加 / 编辑一个模型渠道. A preset fills the form and nothing is locked by it:
// name, addresses (several protocols for an aggregator, one key for all its
// agents), key, models (asked of the service, or typed when it will not list
// them) and a connection test up front; how agents reach it and the rest are
// folded under 高级配置; who runs on it at the end. A new channel is handed
// to the agents ticked once it is saved; an existing one's switches act at
// once. The Host keeps the key: after saving only its last characters come
// back. DSH keeps its keys itself, so it takes the channel only while the key
// is typed here.

import 'dart:async';

import 'package:dsh_client/dsh_client.dart' hide SettingsSection;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../feel/feel.dart';
import '../../l10n/l10n.dart';
import '../../state/agent_backend_state.dart';
import '../../state/agent_channel_switch.dart';
import '../../state/model_channels_state.dart';
import '../../state/providers_state.dart' show normalizeProviderKey;
import '../common/discard_guard.dart';
import '../common/field_paste.dart';
import '../common/list_page_row.dart';
import '../common/smooth_size.dart';
import '../providers/provider_widgets.dart';
import '../shell/page_frame.dart';
import '../theme/app_icons.dart';
import '../theme/theme.dart';
import 'channels/channel_draft.dart';
import 'channels/channel_form_advanced.dart';
import 'channels/channel_form_basics.dart';
import 'channels/channel_form_models.dart';
import 'channels/channel_form_users.dart';
import 'channels/channel_ops.dart' show removeChannelWithConfirm;
import 'channels/channel_switch_flow.dart';

class ModelChannelPage extends ConsumerStatefulWidget {
  const ModelChannelPage({super.key, this.existing, required this.all, this.forBackend});

  /// The channel being edited; its key is typed again only to change it.
  final ModelChannel? existing;

  /// The Host's channels and agents as the center had them.
  final ModelChannels all;

  /// The agent the channel is being added for: ticked from the start.
  final String? forBackend;

  @override
  ConsumerState<ModelChannelPage> createState() => _ModelChannelPageState();
}

class _ModelChannelPageState extends ConsumerState<ModelChannelPage> with FieldPaste<ModelChannelPage> {
  late ModelChannel? _channel = widget.existing;
  late final _draft = ChannelDraft(widget.existing);
  late String _clean;

  /// A new channel: who gets it once it is saved.
  final _staged = <String>{};

  /// An existing one: the switch that is being flipped.
  String? _busy;
  var _saving = false;
  String? _badProtocol;
  String? _endpointError;
  String? _keyError;
  String? _modelError;
  String? _error;

  bool get _new => _channel == null;

  /// A new channel, or one whose key the Host has lost: a key has to be typed.
  bool get _needsKey => _new || !_channel!.hasKey;
  List<ModelChannelTarget> get _targets => widget.all.targets;

  @override
  void initState() {
    super.initState();
    _clean = _draft.signature();
    if (_new) {
      // pi holds many: a new channel goes to it as well, unless unticked.
      for (final target in _targets) {
        final wanted = target.backend == widget.forBackend || (target.many && target.installed);
        if (wanted && _couldServe(target)) _staged.add(target.backend);
      }
    }
    _draft.addListener(_edited);
  }

  @override
  void dispose() {
    _draft.removeListener(_edited);
    _draft.dispose();
    super.dispose();
  }

  bool _couldServe(ModelChannelTarget target) => channelCouldServe(
    target,
    endpoints: _draft.endpointMap,
    transport: _draft.transport,
    models: _draft.models,
    modelSlots: _draft.slotMap,
    piProvider: _draft.piProvider,
  );

  void _edited() => setState(() {
    if (_draft.badEndpoint != _badProtocol) _endpointError = null;
    if (_draft.models.isNotEmpty) _modelError = null;
    _error = null;
  });

  void _say(String text) => ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(content: Text(text)));

  Future<void> _paste() async {
    final text = normalizeProviderKey(await readClipboard(say: (message) => setState(() => _keyError = message)) ?? '');
    if (text.isEmpty || !mounted) return;
    _draft.key.value = TextEditingValue(
      text: text,
      selection: TextSelection.collapsed(offset: text.length),
    );
    setState(() => _keyError = null);
  }

  String _labelOf(String backend) =>
      backend == channelDshId ? 'DSH' : _targets.where((t) => t.backend == backend).firstOrNull?.label ?? backend;

  Future<void> _save() async {
    final l10n = context.l10n;
    final key = _draft.typedKey;
    final endpoints = _draft.endpointMap;
    FocusManager.instance.primaryFocus?.unfocus();
    setState(() {
      _keyError = _needsKey && key.isEmpty ? l10n.agentApiKeyMissing : null;
      _badProtocol = _draft.badEndpoint;
      _endpointError = _badProtocol == null ? null : l10n.agentApiKeyUrlInvalid;
      // A known service's agents know its models; an address of one's own has to name them.
      _modelError = presetOfEndpoints(endpoints) == null && _draft.models.isEmpty ? l10n.channelModelsMissing : null;
      _error = null;
    });
    if (_keyError != null || _endpointError != null || _modelError != null) return;
    setState(() => _saving = true);
    final actions = ref.read(modelChannelActionsProvider);
    final staged = {..._staged};
    try {
      var saved = await actions.save(
        id: _channel?.id,
        name: _draft.resolvedName,
        endpoints: endpoints,
        models: _draft.models,
        key: key.isEmpty ? null : key,
        piProvider: _draft.piProvider,
        note: _draft.note.text.trim(),
        modelSlots: _draft.slotMap,
        authHeader: _draft.authHeader,
        headers: ChannelDraft.pairsOf(_draft.headers),
        extraEnv: ChannelDraft.pairsOf(_draft.extraEnv),
        transport: _draft.transport,
        fallbackIds: [..._draft.fallbackIds],
      );
      final failed = <String>[];
      var restart = false;
      for (final target in _targets.where((t) => staged.contains(t.backend))) {
        // Offered here, refused by the Host: said, not skipped silently.
        if (!saved.fits.contains(target.backend)) {
          if (_couldServe(target)) failed.add(target.label);
          continue;
        }
        try {
          if (target.many) {
            saved = await actions.use(saved.id, target.backend, on: true);
          } else {
            final result = await switchAgentChannel(ref, backend: target.backend, channel: saved);
            restart = restart || result.restartRequired;
          }
        } on DshException {
          failed.add(target.label);
        }
      }
      // DSH's route follows the channel: made when asked for, renewed with a new key.
      if (key.isNotEmpty &&
          (staged.contains(channelDshId) || saved.dsh != null) &&
          channelFitsDsh(endpoints, saved.models)) {
        try {
          saved = await actions.giveToDsh(saved, key);
        } on Object {
          failed.add('DSH');
        }
      }
      ref.read(agentBackendsRefreshProvider.notifier).refresh();
      Feel.finished();
      if (!mounted) return;
      if (failed.isNotEmpty) {
        _say(l10n.modelChannelGiveFailed(failed.join('、')));
      } else if (restart) {
        _say(l10n.channelSavedRestartHint);
      }
      Navigator.of(context).pop();
    } on DshException catch (error) {
      if (!mounted) return;
      setState(() {
        _saving = false;
        switch (error) {
          case DshRemoteException(code: 'agent-backends/api-key-url-invalid'):
            _badProtocol = endpoints.keys.first;
            _endpointError = l10n.agentApiKeyUrlInvalid;
          case DshRemoteException(code: 'agent-backends/api-key-invalid'):
            _keyError = l10n.agentApiKeyInvalid;
          default:
            _error = l10n.agentApiKeySaveFailed(error.message);
        }
      });
    }
  }

  /// A new channel's switch is only remembered; an existing one's acts at once.
  Future<void> _toggle(String backend, bool on) async {
    if (_new) {
      Feel.tick();
      setState(() => on ? _staged.add(backend) : _staged.remove(backend));
      return;
    }
    final channel = _channel!;
    final l10n = context.l10n;
    final actions = ref.read(modelChannelActionsProvider);
    final key = _draft.typedKey;
    if (backend == channelDshId && on && key.isEmpty) {
      setState(() => _keyError = l10n.modelChannelDshNeedsKey);
      return;
    }
    final target = _targets.where((t) => t.backend == backend).firstOrNull;
    setState(() => _busy = backend);
    try {
      if (backend == channelDshId) {
        _channel = on ? await actions.giveToDsh(channel, key) : await actions.takeFromDsh(channel);
      } else if (target != null && target.many) {
        _channel = await actions.use(channel.id, backend, on: on);
      } else {
        final current = target?.active ?? widget.all.usedBy(backend)?.id;
        await switchChannelWithNotice(
          context,
          ref,
          backend: backend,
          agentLabel: _labelOf(backend),
          channel: on ? channel : null,
          current: on ? current : channel.id,
        );
        final all = await ref.read(modelChannelsProvider.future).catchError((_) => null);
        _channel = all?.channels.where((c) => c.id == channel.id).firstOrNull ?? _channel;
      }
      Feel.tick();
      ref.read(agentBackendsRefreshProvider.notifier).refresh();
    } on Object catch (error) {
      if (mounted) _say(l10n.agentApiKeySwitchFailed(error is DshException ? error.message : '$error'));
    } finally {
      if (mounted) setState(() => _busy = null);
    }
  }

  Future<void> _remove() async {
    setState(() => _saving = true);
    final gone = await removeChannelWithConfirm(context, ref, _channel!);
    if (!mounted) return;
    if (gone) {
      Navigator.of(context).pop();
    } else {
      setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final colors = DshColors.of(context);
    final channel = _channel;
    final enabled = !_saving;

    final page = AppPage.list(
      title: _new ? l10n.modelChannelsAdd : channel!.name,
      subtitle: _new
          ? null
          : Text(
              !channel!.hasKey
                  ? l10n.channelKeyLostShort
                  : channel.keyTail?.isNotEmpty == true
                  ? 'API Key …${channel.keyTail}'
                  : 'API Key',
            ),
      children: [
        Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            ChannelBasicsSection(
              draft: _draft,
              enabled: enabled,
              isNew: _new,
              keyLost: !_new && !channel!.hasKey,
              keyTail: channel?.keyTail,
              badProtocol: _badProtocol,
              endpointError: _endpointError,
              keyError: _keyError,
              onPaste: () => unawaited(_paste()),
              onKeyEdited: () {
                if (_keyError != null) setState(() => _keyError = null);
              },
            ),
            ChannelModelsSection(
              draft: _draft,
              enabled: enabled,
              // The saved key is used while none is typed, when the Host still has it.
              channelId: channel != null && channel.hasKey ? channel.id : null,
              modelError: _modelError,
              onModelsEdited: () => setState(() => _modelError = null),
            ),
            ChannelAdvancedSection(
              draft: _draft,
              enabled: enabled,
              others: [
                for (final other in widget.all.channels)
                  if (other.id != channel?.id) other,
              ],
              initiallyOpen: channel != null && (channel.modelSlots.isNotEmpty || channel.headers.isNotEmpty),
            ),
            ChannelUsersSection(
              draft: _draft,
              targets: _targets,
              channel: channel,
              staged: _staged,
              busy: _busy,
              enabled: enabled,
              onToggle: (backend, on) => unawaited(_toggle(backend, on)),
            ),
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
                    key: const ValueKey('channel-remove'),
                    icon: AppIcons.delete,
                    title: l10n.modelChannelRemove,
                    danger: true,
                    chevron: false,
                    onTap: enabled ? () => unawaited(_remove()) : null,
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
      listenable: _draft,
      isDirty: () => !_saving && _draft.signature() != _clean,
      child: Stack(
        children: [
          page,
          Positioned(
            left: 0,
            right: 0,
            bottom: MediaQuery.viewInsetsOf(context).bottom,
            child: FormBottomBar(
              child: FilledButton(
                key: const ValueKey('channel-save'),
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
