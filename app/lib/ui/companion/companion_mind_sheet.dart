// 她的模型 in light mode: DeepSeek's two, the models of the providers already
// set up on this phone, and 别的模型, any service by its address and key.

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../companion/companion_light.dart';
import '../../companion/companion_state.dart' show companionLightClientProvider;
import '../../feel/feel.dart';
import '../../l10n/l10n.dart';
import '../../state/android_features.dart';
import '../../state/companion_agent_state.dart' show companionProviderMindsProvider;
import '../../state/providers_state.dart'
    show baseUrlError, modelIdError, normalizeBaseUrl, normalizeProviderKey, protocolLabel, providerKeyError;
import '../../state/settings_state.dart';
import '../../tavern/tavern_channels.dart' show TavernModelsException, fetchTavernModels;
import '../common/app_sheet.dart';
import '../common/capsule_chip.dart';
import '../common/discard_guard.dart';
import '../common/field_paste.dart';
import '../common/masked_text_controller.dart';
import '../common/sheet_title_bar.dart';
import '../providers/provider_widgets.dart';
import '../settings/settings_widgets.dart';
import '../tavern/tavern_channels_page.dart' show pickTavernModel;
import '../theme/app_icons.dart';
import '../theme/theme.dart';

String companionMindLabel(L10n l10n, CompanionMind mind) => switch (mind) {
  CompanionMind(provider: 'deepseek', model: 'deepseek-flash') => l10n.companionModelFlash,
  CompanionMind(provider: 'deepseek', model: 'deepseek-v4-pro') => l10n.companionModelPro,
  _ => mind.label,
};

/// What a failed round means to the person, in her words; null when there is
/// nothing they can do but say it again. [mind]: what she was thinking with.
String? companionLightFailureText(L10n l10n, CompanionLightFailure failure, CompanionMind mind) => switch (failure) {
  CompanionLightFailure.noKey => l10n.companionLightNoKey,
  CompanionLightFailure.badKey => l10n.companionLightBadKey,
  CompanionLightFailure.noModel => l10n.companionLightNoModel,
  CompanionLightFailure.noCredit => l10n.companionLightNoCredit,
  CompanionLightFailure.busy => l10n.companionLightBusy,
  // Only an address the person chose can be the wrong one.
  CompanionLightFailure.network => mind.deepSeek ? null : l10n.companionLightUnreachable,
  CompanionLightFailure.server => null,
};

Future<void> showCompanionMindSheet(BuildContext context) => showAppSheet<void>(
  context,
  isScrollControlled: true,
  builder: (_) => _MindSheet(onOther: () => unawaited(_showOtherMindSheet(context))),
);

class _MindSheet extends ConsumerWidget {
  const _MindSheet({required this.onOther});

  final VoidCallback onOther;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final settings = ref.watch(settingsProvider);
    final now = settings.companionMind, typed = settings.companionTyped;
    bool isNow(CompanionMind mind) => (mind.provider, mind.model, mind.keyRef) == (now.provider, now.model, now.keyRef);
    final offered = ref.watch(companionProviderMindsProvider).value ?? const <CompanionMind>[];
    final providers = <String, List<CompanionMind>>{};
    for (final mind in [
      ...offered,
      // The engine's list goes with the engine; the one she uses stays.
      if (settings.companionPicked case final picked? when picked != typed && !offered.any(isNow)) picked,
    ]) {
      (providers[mind.provider] ??= []).add(mind);
    }

    Widget row(CompanionMind mind, {String? subtitle, required Future<void> Function(SettingsController) pick}) =>
        SettingsTile(
          key: ValueKey('companion-mind-${mind.provider}-${mind.model}'),
          tinted: false,
          title: companionMindLabel(l10n, mind),
          subtitle: subtitle,
          chevron: false,
          trailing: isNow(mind) ? const Icon(AppIcons.selected, size: 20) : null,
          onTap: () {
            Navigator.of(context).pop();
            unawaited(pick(ref.read(settingsProvider.notifier)));
          },
        );
    const margin = EdgeInsets.fromLTRB(SheetTitleBar.inset, 0, SheetTitleBar.inset, 12);
    return SafeArea(
      top: false,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SheetTitleBar(l10n.companionModelTitle),
          Flexible(
            child: SingleChildScrollView(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  SheetGroup(
                    margin: margin,
                    children: [
                      for (final (model, hint) in [
                        (companionLightModels.first, l10n.companionModelFlashHint),
                        (companionLightModels.last, l10n.companionModelProHint),
                      ])
                        row(
                          CompanionMind.deepseek(model: model),
                          subtitle: hint,
                          pick: (settings) => settings.setCompanionLightModel(model),
                        ),
                    ],
                  ),
                  for (final minds in providers.values)
                    SheetGroup(
                      title: minds.first.service,
                      margin: margin,
                      children: [
                        for (final mind in minds) row(mind, pick: (settings) => settings.setCompanionMind(mind)),
                      ],
                    ),
                  SheetGroup(
                    margin: margin,
                    children: [
                      if (typed != null)
                        row(typed, subtitle: typed.service, pick: (settings) => settings.setCompanionMind(typed)),
                      SettingsTile(
                        key: const ValueKey('companion-mind-other'),
                        tinted: false,
                        title: l10n.companionMindOther,
                        subtitle: l10n.companionMindOtherHint,
                        onTap: () {
                          Navigator.of(context).pop();
                          onOther();
                        },
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

Future<void> _showOtherMindSheet(BuildContext context) =>
    showAppSheet<void>(context, isScrollControlled: true, builder: (_) => const CompanionOtherMindSheet());

/// 别的模型: the service's format, address, key and model, filled in with the
/// last one typed here.
class CompanionOtherMindSheet extends ConsumerStatefulWidget {
  const CompanionOtherMindSheet({super.key});

  @override
  ConsumerState<CompanionOtherMindSheet> createState() => _CompanionOtherMindSheetState();
}

class _CompanionOtherMindSheetState extends ConsumerState<CompanionOtherMindSheet>
    with FieldPaste<CompanionOtherMindSheet> {
  late final _before = ref.read(settingsProvider).companionTyped;
  late ProviderApi _api = _before?.api ?? ProviderApi.openaiCompletions;
  late final _url = TextEditingController(text: _before?.baseUrl);
  late final _key = MaskedTextController(text: _before?.apiKey);
  late final _model = TextEditingController(text: _before?.model);
  late bool _readsImages = _before?.readsImages ?? false;
  late final _edits = Listenable.merge([_url, _key, _model]);
  String? _urlError, _keyError, _modelError, _listNote;

  /// Asking the service for its models, or for one round: one thing at a time.
  bool _listing = false, _trying = false;
  ({bool ok, String text})? _tried;

  bool get _busy => _listing || _trying;
  bool get _anthropic => _api == ProviderApi.anthropicMessages;

  @override
  void dispose() {
    _url.dispose();
    _key.dispose();
    _model.dispose();
    super.dispose();
  }

  bool get _dirty =>
      (_url.text, _key.text, _model.text, _api, _readsImages) !=
      (
        _before?.baseUrl ?? '',
        _before?.apiKey ?? '',
        _before?.model ?? '',
        _before?.api ?? ProviderApi.openaiCompletions,
        _before?.readsImages ?? false,
      );

  void _edited() => setState(() => _urlError = _keyError = _modelError = _listNote = _tried = null);

  /// The service as typed; null with what is wrong said under its field.
  CompanionMind? _typed({bool needsModel = true}) {
    final key = normalizeProviderKey(_key.text), model = _model.text.trim();
    setState(() {
      _urlError = baseUrlError(_url.text);
      _keyError = providerKeyError(key, required: false);
      _modelError = needsModel ? modelIdError(model, const []) : null;
    });
    if (_urlError != null || _keyError != null || _modelError != null) return null;
    final baseUrl = normalizeBaseUrl(_url.text, _api), host = Uri.parse(baseUrl).host;
    return CompanionMind(
      provider: host,
      service: host,
      label: model,
      api: _api,
      baseUrl: baseUrl,
      model: model,
      readsImages: _readsImages,
      apiKey: key,
    );
  }

  Future<void> _paste() async {
    final text = normalizeProviderKey(await readClipboard(say: (message) => setState(() => _keyError = message)) ?? '');
    if (text.isEmpty || !mounted) return;
    _key.text = text;
    _edited();
  }

  Future<void> _list() async {
    final l10n = context.l10n, mind = _typed(needsModel: false);
    if (mind == null) return;
    setState(() {
      _listing = true;
      _listNote = null;
    });
    final client = ref.read(companionLightClientProvider)();
    Future<List<String>> ask(String url) => _anthropic
        ? fetchTavernModels(
            '$url/v1',
            null,
            headers: {if (mind.apiKey.isNotEmpty) 'x-api-key': mind.apiKey, 'anthropic-version': '2023-06-01'},
            client: client,
          )
        : fetchTavernModels(url, mind.apiKey, client: client);
    try {
      List<String> models;
      try {
        models = await ask(mind.baseUrl);
      } on TavernModelsException {
        // A bare OpenAI-style address usually only lacks its /v1.
        if (_anthropic || Uri.parse(mind.baseUrl).path.isNotEmpty) rethrow;
        models = await ask('${mind.baseUrl}/v1');
        if (mounted) _url.text = '${mind.baseUrl}/v1';
      }
      if (!mounted) return;
      if (models.isEmpty) return setState(() => _listNote = l10n.tavernChannelNoModels);
      final picked = await pickTavernModel(context, models, _model.text.trim());
      if (picked == null || !mounted) return;
      _model.text = picked;
      _edited();
    } on TavernModelsException catch (error) {
      if (mounted) setState(() => _listNote = l10n.tavernChannelFetchFailed(error.detail));
    } finally {
      client.close();
      if (mounted) setState(() => _listing = false);
    }
  }

  /// One tiny round, with a tool as her real ones have: some models take none.
  Future<void> _try() async {
    final l10n = context.l10n, mind = _typed();
    if (mind == null) return;
    setState(() {
      _trying = true;
      _tried = null;
    });
    final client = ref.read(companionLightClientProvider)();
    ({bool ok, String text}) result;
    try {
      await streamCompanionAgentReply(
        client: client,
        mind: mind,
        system: 'Answer with one word.',
        messages: const [
          {'role': 'user', 'content': 'Hi'},
        ],
        tools: const [
          CompanionAgentTool(
            name: 'wave',
            description: 'Wave. Not needed for a greeting.',
            inputSchema: {'type': 'object', 'properties': <String, Object?>{}},
          ),
        ],
        onMessage: (_) {},
      ).drain<void>();
      Feel.finished();
      result = (ok: true, text: l10n.companionMindWorks);
    } on CompanionLightError catch (error) {
      result = (
        ok: false,
        text:
            companionLightFailureText(l10n, error.failure, mind) ??
            l10n.companionMindFailed(_serviceWords(error.detail ?? '')),
      );
    } finally {
      client.close();
    }
    if (!mounted) return;
    setState(() {
      _trying = false;
      _tried = result;
    });
  }

  Future<void> _use() async {
    final mind = _typed();
    if (mind == null) return;
    await ref.read(settingsProvider.notifier).setCompanionMind(mind, typed: true);
    if (mounted) Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n, theme = Theme.of(context), colors = DshColors.of(context);
    final mono = AppType.mono(size: 15, color: theme.colorScheme.onSurface, height: 1.4);
    InputDecoration field(String hint, String? error, {Widget? suffix}) =>
        InputDecoration(hintText: hint, error: error == null ? null : const SizedBox.shrink(), suffixIcon: suffix);
    const size = Size.fromHeight(48);
    return DiscardGuard(
      listenable: _edits,
      isDirty: () => _dirty,
      child: SafeArea(
        top: false,
        child: Padding(
          padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              SheetTitleBar(l10n.companionMindOther),
              Flexible(
                child: SingleChildScrollView(
                  child: SheetGroup(
                    margin: const EdgeInsets.symmetric(horizontal: SheetTitleBar.inset),
                    children: [
                      FormFieldGroup(
                        children: [
                          FormFieldBlock(
                            label: l10n.engineProviderCompatibleProtocol,
                            child: Wrap(
                              spacing: 8,
                              runSpacing: 8,
                              children: [
                                for (final api in [ProviderApi.openaiCompletions, ProviderApi.anthropicMessages])
                                  CapsuleChoiceChip(
                                    label: protocolLabel(api),
                                    selected: _api == api,
                                    onSelected: () {
                                      _api = api;
                                      _edited();
                                    },
                                  ),
                              ],
                            ),
                          ),
                          FormFieldBlock(
                            label: 'Base URL',
                            error: _urlError,
                            child: TextField(
                              key: const ValueKey('companion-mind-url'),
                              controller: _url,
                              style: mono,
                              autocorrect: false,
                              keyboardType: TextInputType.url,
                              textInputAction: TextInputAction.next,
                              onChanged: (_) => _edited(),
                              decoration: field(
                                _anthropic ? 'https://api.example.com' : 'https://api.example.com/v1',
                                _urlError,
                              ),
                            ),
                          ),
                          FormFieldBlock(
                            label: 'API Key',
                            error: _keyError,
                            helper: l10n.tavernChannelKeyOptional,
                            trailing: FormSmallButton(label: l10n.commonPaste, onPressed: () => unawaited(_paste())),
                            child: TextField(
                              key: const ValueKey('companion-mind-key'),
                              controller: _key,
                              autocorrect: false,
                              enableIMEPersonalizedLearning: false,
                              textInputAction: TextInputAction.next,
                              onChanged: (_) => _edited(),
                              decoration: field(
                                'sk-…',
                                _keyError,
                                suffix: IconButton(
                                  tooltip: _key.masked ? l10n.engineFieldShow : l10n.commonHide,
                                  icon: Icon(_key.masked ? AppIcons.showSecret : AppIcons.hideSecret, size: 20),
                                  onPressed: () => setState(() => _key.masked = !_key.masked),
                                ),
                              ),
                            ),
                          ),
                          FormFieldBlock(
                            label: l10n.tavernSettingsModel,
                            error: _modelError,
                            helper: _listNote,
                            trailing: FormSmallButton(
                              key: const ValueKey('companion-mind-list'),
                              label: _listing ? l10n.tavernChannelFetching : l10n.tavernChannelFetchModels,
                              onPressed: _busy ? null : () => unawaited(_list()),
                            ),
                            child: TextField(
                              key: const ValueKey('companion-mind-model'),
                              controller: _model,
                              style: mono,
                              autocorrect: false,
                              onChanged: (_) => _edited(),
                              decoration: field(l10n.tavernChannelModelHint, _modelError),
                            ),
                          ),
                        ],
                      ),
                      if (ref.watch(androidSystemFeaturesProvider))
                        SettingsSwitchTile(
                          key: const ValueKey('companion-mind-images'),
                          title: l10n.companionMindImages,
                          subtitle: l10n.companionMindImagesHint,
                          value: _readsImages,
                          onChanged: (on) => setState(() => _readsImages = on),
                        ),
                    ],
                  ),
                ),
              ),
              if (_tried case final tried?)
                Padding(
                  padding: const EdgeInsets.fromLTRB(SheetTitleBar.inset + 4, 12, SheetTitleBar.inset + 4, 0),
                  child: Semantics(
                    liveRegion: true,
                    child: Text(
                      tried.text,
                      maxLines: 4,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodySmall?.copyWith(color: tried.ok ? colors.success : colors.danger),
                    ),
                  ),
                ),
              Padding(
                padding: const EdgeInsets.fromLTRB(SheetTitleBar.inset, 16, SheetTitleBar.inset, 12),
                child: Row(
                  spacing: 12,
                  children: [
                    Expanded(
                      child: OutlinedButton(
                        key: const ValueKey('companion-mind-try'),
                        style: OutlinedButton.styleFrom(minimumSize: size),
                        onPressed: _busy ? null : () => unawaited(_try()),
                        child: _trying
                            ? const SizedBox.square(dimension: 18, child: CircularProgressIndicator(strokeWidth: 2))
                            : Text(l10n.companionMovesTry),
                      ),
                    ),
                    Expanded(
                      child: FilledButton(
                        key: const ValueKey('companion-mind-use'),
                        style: FilledButton.styleFrom(minimumSize: size),
                        onPressed: () => unawaited(_use()),
                        child: Text(l10n.companionMindUse),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// The sentence inside a service's JSON error, which may be cut short; else all of it.
String _serviceWords(String detail) =>
    RegExp(r'"message"\s*:\s*"((?:[^"\\]|\\.)+)').firstMatch(detail)?.group(1) ?? detail;
