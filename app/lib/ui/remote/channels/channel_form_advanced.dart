// The channel form's folded advanced part: how agents reach the channel
// (through the Host's gateway, which translates protocols, switches without
// a restart and fails over; or directly), Claude Code's model per tier, the
// key's header, the channels to fall back to, extra request headers and
// environment variables for custom agents.
//
// ```
//   高级配置                                         ⌄
//   接入方式   (( 本地网关（推荐） )   直连   )
//   分档模型   默认   [ deepseek-chat        ]
//             Opus   [                       ] …
//   鉴权头     ( 自动 ) ( Bearer ) ( x-api-key ) …
//   故障转移   ( Kimi ) ( OpenRouter )
//   请求头     [ name ] [ value ] ×            + 添加
// ```

import 'package:dsh_client/dsh_client.dart' hide SettingsSection;
import 'package:flutter/material.dart';

import '../../../l10n/l10n.dart';
import '../../../state/model_channels_state.dart';
import '../../common/capsule_chip.dart';
import '../../common/expand_reveal.dart';
import '../../providers/provider_widgets.dart';
import '../../settings/settings_widgets.dart';
import '../../theme/app_icons.dart';
import '../../theme/theme.dart';
import 'channel_draft.dart';

/// At most this many channels to fall back to: more only hides a broken one longer.
const _fallbackLimit = 2;

class ChannelAdvancedSection extends StatefulWidget {
  const ChannelAdvancedSection({
    super.key,
    required this.draft,
    required this.enabled,
    required this.others,
    this.initiallyOpen = false,
  });

  final ChannelDraft draft;
  final bool enabled;

  /// The Host's other channels, to fall back to.
  final List<ModelChannel> others;
  final bool initiallyOpen;

  @override
  State<ChannelAdvancedSection> createState() => _ChannelAdvancedSectionState();
}

class _ChannelAdvancedSectionState extends State<ChannelAdvancedSection> {
  late var _open = widget.initiallyOpen;

  ChannelDraft get _draft => widget.draft;

  String _slotLabel(L10n l10n, String slot) => switch (slot) {
    'default' => l10n.commonDefault,
    'fast' => l10n.channelSlotFast,
    'subagent' => l10n.channelSlotSubagent,
    _ => '${slot[0].toUpperCase()}${slot.substring(1)}',
  };

  String _authLabel(L10n l10n, String header) => switch (header) {
    'auto' => l10n.channelAuthAuto,
    'bearer' => 'Bearer',
    _ => header,
  };

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final colors = DshColors.of(context);
    final enabled = widget.enabled;
    final gateway = _draft.transport == 'gateway';
    final mono = AppType.mono(size: 14, color: theme.colorScheme.onSurface, height: 1.4);
    final full = _draft.fallbackIds.length >= _fallbackLimit;
    return SettingsSection(
      children: [
        SettingsTile(
          key: const ValueKey('channel-advanced'),
          title: l10n.channelAdvanced,
          subtitle: l10n.channelAdvancedHint,
          trailing: AnimatedRotation(
            turns: _open ? 0.5 : 0,
            duration: AppMotion.of(context, AppMotion.collapse),
            curve: AppMotion.collapseCurve,
            child: const Icon(AppIcons.expand, size: 18),
          ),
          onTap: () => setState(() => _open = !_open),
        ),
        ExpandReveal(
          open: _open,
          child: FormFieldGroup(
            children: [
              FormFieldBlock(
                label: l10n.channelTransport,
                helper: gateway ? l10n.channelTransportGatewayHint : l10n.channelTransportDirectHint,
                child: SegmentedPill<String>(
                  key: const ValueKey('channel-transport'),
                  segments: [
                    PillSegment('gateway', l10n.channelTransportGatewayLong),
                    PillSegment('direct', l10n.channelTransportDirect),
                  ],
                  selected: _draft.transport,
                  onChanged: enabled ? (value) => _draft.edit(() => _draft.transport = value) : null,
                ),
              ),
              FormFieldBlock(
                label: l10n.channelSlots,
                helper: l10n.channelSlotsHint,
                child: Column(
                  spacing: 8,
                  children: [
                    for (final slot in channelModelSlots)
                      Row(
                        children: [
                          SizedBox(
                            width: 64,
                            child: Text(
                              _slotLabel(l10n, slot),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: theme.textTheme.bodyMedium?.copyWith(color: colors.textTertiary),
                            ),
                          ),
                          Expanded(
                            child: TextField(
                              key: ValueKey('channel-slot-$slot'),
                              controller: _draft.slots[slot],
                              enabled: enabled,
                              style: mono,
                              autocorrect: false,
                              textInputAction: TextInputAction.next,
                              decoration: InputDecoration(hintText: _draft.models.firstOrNull ?? 'model-id'),
                            ),
                          ),
                        ],
                      ),
                  ],
                ),
              ),
              FormFieldBlock(
                label: l10n.channelAuthHeader,
                child: Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    for (final header in channelAuthHeaders)
                      CapsuleChoiceChip(
                        key: ValueKey('channel-auth-$header'),
                        label: _authLabel(l10n, header),
                        selected: _draft.authHeader == header,
                        onSelected: () {
                          if (enabled) _draft.edit(() => _draft.authHeader = header);
                        },
                      ),
                  ],
                ),
              ),
              if (gateway && widget.others.isNotEmpty)
                FormFieldBlock(
                  label: l10n.channelFallback,
                  helper: l10n.channelFallbackHint(_fallbackLimit),
                  child: Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      for (final other in widget.others)
                        CapsuleChoiceChip(
                          key: ValueKey('channel-fallback-${other.id}'),
                          label: other.name,
                          selected: _draft.fallbackIds.contains(other.id),
                          onSelected: () {
                            if (!enabled) return;
                            final on = _draft.fallbackIds.contains(other.id);
                            if (!on && full) return;
                            _draft.edit(
                              () => on ? _draft.fallbackIds.remove(other.id) : _draft.fallbackIds.add(other.id),
                            );
                          },
                        ),
                    ],
                  ),
                ),
              _Pairs(
                label: l10n.channelHeaders,
                helper: l10n.channelHeadersHint,
                nameHint: 'x-custom-header',
                draft: _draft,
                pairs: _draft.headers,
                enabled: enabled,
              ),
              _Pairs(
                label: l10n.channelExtraEnv,
                helper: l10n.channelExtraEnvHint,
                nameHint: 'ENV_NAME',
                draft: _draft,
                pairs: _draft.extraEnv,
                enabled: enabled,
              ),
            ],
          ),
        ),
      ],
    );
  }
}

/// Name = value rows, each with its ×; 「添加」 in the label row.
class _Pairs extends StatelessWidget {
  const _Pairs({
    required this.label,
    required this.helper,
    required this.nameHint,
    required this.draft,
    required this.pairs,
    required this.enabled,
  });

  final String label;
  final String helper;
  final String nameHint;
  final ChannelDraft draft;
  final List<PairDraft> pairs;
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final mono = AppType.mono(size: 14, color: theme.colorScheme.onSurface, height: 1.4);
    return FormFieldBlock(
      label: label,
      helper: helper,
      trailing: FormSmallButton(label: l10n.channelPairAdd, onPressed: enabled ? () => draft.addPair(pairs) : null),
      child: pairs.isEmpty
          ? const SizedBox.shrink()
          : Column(
              spacing: 8,
              children: [
                for (final pair in pairs)
                  Row(
                    key: pair.key,
                    spacing: 8,
                    children: [
                      Expanded(
                        child: TextField(
                          controller: pair.name,
                          enabled: enabled,
                          style: mono,
                          autocorrect: false,
                          decoration: InputDecoration(hintText: nameHint),
                        ),
                      ),
                      Expanded(
                        child: TextField(
                          controller: pair.value,
                          enabled: enabled,
                          style: mono,
                          autocorrect: false,
                          decoration: InputDecoration(hintText: l10n.channelPairValue),
                        ),
                      ),
                      IconButton(
                        tooltip: l10n.commonDelete,
                        visualDensity: VisualDensity.compact,
                        icon: const Icon(AppIcons.close, size: 18),
                        onPressed: enabled ? () => draft.removePair(pairs, pair) : null,
                      ),
                    ],
                  ),
              ],
            ),
    );
  }
}
