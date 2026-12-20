// The channel form's first half: a preset to start from (it only fills the
// fields), the name and an optional note, the addresses per protocol (an
// aggregator lists several and one key serves every agent), and the key.
//
// ```
//   快捷预设  ( DeepSeek ) ( Anthropic ) … ( 自定义 )
//   名称      [ DeepSeek                    ]
//   备注      [                              ]
//     接口地址
//   Anthropic 地址                       删除
//   [ https://api.deepseek.com/anthropic ]
//   添加其他协议地址  ( + OpenAI ) ( + Gemini )
//   API Key                              粘贴
//   [ sk-…                           👁 ]
// ```

import 'package:flutter/material.dart';

import '../../../l10n/l10n.dart';
import '../../../state/model_channels_state.dart';
import '../../common/capsule_chip.dart';
import '../../providers/provider_widgets.dart';
import '../../settings/settings_widgets.dart';
import '../../theme/app_icons.dart';
import '../../theme/theme.dart';
import 'channel_draft.dart';

class ChannelBasicsSection extends StatelessWidget {
  const ChannelBasicsSection({
    super.key,
    required this.draft,
    required this.enabled,
    required this.isNew,
    this.keyLost = false,
    this.keyTail,
    this.endpointError,
    this.badProtocol,
    this.keyError,
    required this.onPaste,
    required this.onKeyEdited,
  });

  final ChannelDraft draft;
  final bool enabled;
  final bool isNew;

  /// An existing channel whose key the Host no longer has.
  final bool keyLost;
  final String? keyTail;

  /// What is wrong with the address of [badProtocol].
  final String? endpointError;
  final String? badProtocol;
  final String? keyError;
  final VoidCallback onPaste;
  final VoidCallback onKeyEdited;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final scheme = Theme.of(context).colorScheme;
    final mono = AppType.mono(size: 15, color: scheme.onSurface, height: 1.4);
    final free = draft.freeProtocols;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SettingsSection(
          title: l10n.engineProviderBasicInfo,
          children: [
            FormFieldGroup(
              children: [
                FormFieldBlock(
                  label: l10n.channelPreset,
                  helper: l10n.channelPresetHint,
                  child: Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      for (final preset in channelPresets)
                        CapsuleChoiceChip(
                          key: ValueKey('channel-preset-${preset.id}'),
                          label: preset.name,
                          selected: draft.preset == preset,
                          onSelected: () {
                            if (enabled) draft.fill(preset);
                          },
                        ),
                      CapsuleChoiceChip(
                        key: const ValueKey('channel-preset-custom'),
                        label: l10n.agentApiKeyCustom,
                        selected: draft.preset == null,
                        onSelected: () {
                          if (enabled) draft.fill(null);
                        },
                      ),
                    ],
                  ),
                ),
                FormFieldBlock(
                  label: l10n.agentEndpointName,
                  child: TextField(
                    key: const ValueKey('channel-name'),
                    controller: draft.name,
                    enabled: enabled,
                    autocorrect: false,
                    textInputAction: TextInputAction.next,
                    decoration: InputDecoration(hintText: draft.resolvedName),
                  ),
                ),
                FormFieldBlock(
                  label: l10n.channelNote,
                  child: TextField(
                    key: const ValueKey('channel-note'),
                    controller: draft.note,
                    enabled: enabled,
                    textInputAction: TextInputAction.next,
                    decoration: InputDecoration(hintText: l10n.channelNoteHint),
                  ),
                ),
              ],
            ),
          ],
        ),
        SettingsSection(
          title: l10n.channelEndpoints,
          children: [
            FormFieldGroup(
              children: [
                for (final endpoint in draft.endpoints)
                  FormFieldBlock(
                    key: endpoint.key,
                    label: l10n.channelEndpointOf(channelProtocolLabel(endpoint.protocol)),
                    error: badProtocol == endpoint.protocol ? endpointError : null,
                    helper: endpoint.protocol == 'gemini' ? l10n.modelChannelGeminiUrlHint : null,
                    trailing: draft.endpoints.length > 1
                        ? FormSmallButton(
                            label: l10n.commonDelete,
                            onPressed: enabled ? () => draft.removeEndpoint(endpoint) : null,
                          )
                        : null,
                    // One address: its protocol can still be changed in place.
                    below: draft.endpoints.length == 1
                        ? Wrap(
                            spacing: 8,
                            runSpacing: 8,
                            children: [
                              for (final protocol in channelProtocols)
                                CapsuleChoiceChip(
                                  key: ValueKey('channel-protocol-$protocol'),
                                  label: channelProtocolLabel(protocol),
                                  selected: endpoint.protocol == protocol,
                                  onSelected: () {
                                    if (enabled) draft.edit(() => endpoint.protocol = protocol);
                                  },
                                ),
                            ],
                          )
                        : null,
                    child: TextField(
                      key: ValueKey('channel-url-${endpoint.protocol}'),
                      controller: endpoint.url,
                      enabled: enabled,
                      style: mono,
                      autocorrect: false,
                      keyboardType: TextInputType.url,
                      textInputAction: TextInputAction.next,
                      decoration: InputDecoration(
                        hintText: endpoint.protocol == 'anthropic'
                            ? 'https://api.example.com'
                            : endpoint.protocol == 'gemini'
                            ? 'https://generativelanguage.googleapis.com'
                            : 'https://api.example.com/v1',
                        error: badProtocol == endpoint.protocol && endpointError != null
                            ? const SizedBox.shrink()
                            : null,
                      ),
                    ),
                  ),
                if (free.isNotEmpty)
                  FormFieldBlock(
                    label: l10n.channelEndpointAdd,
                    helper: l10n.channelEndpointAddHint,
                    child: Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        for (final protocol in free)
                          CapsuleChoiceChip(
                            key: ValueKey('channel-endpoint-add-$protocol'),
                            icon: AppIcons.add,
                            label: channelProtocolLabel(protocol),
                            selected: false,
                            onSelected: () {
                              if (enabled) draft.addEndpoint(protocol);
                            },
                          ),
                      ],
                    ),
                  ),
                FormFieldBlock(
                  label: 'API Key',
                  error: keyError,
                  helper: isNew
                      ? l10n.agentApiKeyStaysOnHost
                      : keyLost
                      ? l10n.channelKeyLost
                      : l10n.modelChannelKeyKeep(keyTail?.isNotEmpty == true ? '…$keyTail' : '••••'),
                  trailing: FormSmallButton(label: l10n.commonPaste, onPressed: enabled ? onPaste : null),
                  child: StatefulBuilder(
                    builder: (context, setLocal) => TextField(
                      key: const ValueKey('channel-key'),
                      controller: draft.key,
                      enabled: enabled,
                      autocorrect: false,
                      enableIMEPersonalizedLearning: false,
                      textInputAction: TextInputAction.done,
                      onChanged: (_) => onKeyEdited(),
                      decoration: InputDecoration(
                        hintText: 'sk-…',
                        error: keyError == null ? null : const SizedBox.shrink(),
                        suffixIcon: IconButton(
                          tooltip: draft.key.masked ? l10n.engineFieldShow : l10n.commonHide,
                          icon: Icon(draft.key.masked ? AppIcons.showSecret : AppIcons.hideSecret, size: 20),
                          onPressed: () => setLocal(() => draft.key.masked = !draft.key.masked),
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ],
        ),
      ],
    );
  }
}
