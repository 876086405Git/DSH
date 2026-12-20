// One agent's route: its official sign-in on top, never hidden by a channel,
// then every channel it can run on. One tap switches (the agent runs on one
// at a time; pi holds several); ⋯ edits, tests or removes a channel.
//
// ```
//     官方登录
//   ╭ ◎  官方登录（OAuth）  [使用中]      ● 已登录  ✓ ╮
//     自定义与第三方渠道
//   ╭ D  DeepSeek  [网关]                       ⋯  ◯ │
//   │ +  添加渠道                                     │
//   ╰─────────────────────────────────────────────────╯
// ```

import 'dart:async';

import 'package:dsh_client/dsh_client.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../feel/feel.dart';
import '../../../l10n/l10n.dart';
import '../../../state/agent_backend_state.dart';
import '../../../state/model_channels_state.dart';
import '../../common/fade_in.dart';
import '../../common/list_page_row.dart';
import '../../features/feature_widgets.dart';
import '../../theme/app_icons.dart';
import '../agent_sign_in_page.dart';
import 'channel_ops.dart';
import 'channel_rows.dart';
import 'channel_switch_flow.dart';

class ChannelAgentView extends ConsumerStatefulWidget {
  const ChannelAgentView({super.key, required this.all, required this.target, this.compact = false, this.onSwitched});

  final ModelChannels all;
  final ModelChannelTarget target;

  /// The quick sheet's: just the choice, no editing.
  final bool compact;

  /// After a switch went through.
  final VoidCallback? onSwitched;

  @override
  ConsumerState<ChannelAgentView> createState() => _ChannelAgentViewState();
}

class _ChannelAgentViewState extends ConsumerState<ChannelAgentView> {
  /// The route being switched to; '' while going back to the official sign-in.
  String? _busy;

  /// Each tested channel's last line (「测速中…」 while it runs).
  final _probes = <String, String>{};

  ModelChannelTarget get _target => widget.target;
  String get _backend => _target.backend;

  /// The channel new chats run on, for an agent that runs on one.
  String? get _current => _target.many ? null : _target.active ?? widget.all.usedBy(_backend)?.id;

  Future<void> _switch(ModelChannel? channel) async {
    if (_busy != null) return;
    setState(() => _busy = channel?.id ?? '');
    var switched = false;
    try {
      switched = await switchChannelWithNotice(
        context,
        ref,
        backend: _backend,
        agentLabel: _target.label,
        channel: channel,
        current: _current,
      );
      await ref.read(modelChannelsProvider.future).catchError((_) => null);
    } finally {
      if (mounted) setState(() => _busy = null);
    }
    if (switched && mounted) widget.onSwitched?.call();
  }

  /// Signs in on its own page; its state is read again on the way back.
  Future<void> _signIn() async {
    await Navigator.of(context).push(AgentSignInPage.route(_backend));
    if (mounted) ref.invalidate(modelChannelsProvider);
  }

  /// pi holds several: each one is handed over or taken back on its own.
  Future<void> _toggle(ModelChannel channel) async {
    if (_busy != null) return;
    final messenger = ScaffoldMessenger.maybeOf(context);
    final l10n = context.l10n;
    setState(() => _busy = channel.id);
    try {
      await ref.read(modelChannelActionsProvider).use(channel.id, _backend, on: !channel.uses.contains(_backend));
      Feel.tick();
      ref.read(agentBackendsRefreshProvider.notifier).refresh();
      await ref.read(modelChannelsProvider.future).catchError((_) => null);
    } on DshException catch (error) {
      messenger?.showSnackBar(SnackBar(content: Text(l10n.agentApiKeySwitchFailed(error.message))));
    } finally {
      if (mounted) setState(() => _busy = null);
    }
  }

  Future<void> _more(ModelChannel channel) async {
    final action = await showChannelActions(context, channel);
    if (!mounted) return;
    switch (action) {
      case ChannelAction.edit:
        await openChannelForm(context, ref, widget.all, channel: channel);
      case ChannelAction.test:
        setState(() => _probes[channel.id] = context.l10n.channelProbing);
        final line = await probeChannel(context, ref, channel);
        if (mounted) setState(() => _probes[channel.id] = line);
      case ChannelAction.remove:
        await removeChannelWithConfirm(context, ref, channel);
      case null:
        break;
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final scheme = Theme.of(context).colorScheme;
    final all = widget.all;
    final fitting = [
      for (final channel in all.channels)
        if (channel.fits.contains(_backend)) channel,
    ];
    final current = _current;
    final idle = _busy == null;
    final compact = widget.compact;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ListPageCard(
          title: compact ? null : l10n.channelOfficialGroup,
          children: [
            OfficialLoginRow(
              target: _target,
              selected: !_target.many && current == null,
              busy: _busy == '',
              onSelect: idle ? () => unawaited(_switch(null)) : null,
              onSignIn: idle ? () => unawaited(_signIn()) : null,
            ),
          ],
        ),
        SizedBox(height: compact ? 12 : 24),
        ListPageCard(
          title: compact ? (fitting.isEmpty ? null : l10n.channelCustomGroup) : l10n.channelCustomGroup,
          children: [
            for (final (index, channel) in fitting.indexed)
              FadeSlideIn(
                key: ValueKey(channel.id),
                index: index,
                child: ChannelRow(
                  channel: channel,
                  selected: _target.many ? channel.uses.contains(_backend) : current == channel.id,
                  busy: _busy == channel.id,
                  translated: channelTranslatesFor(_target, channel),
                  probe: _probes[channel.id],
                  onSelect: !idle
                      ? null
                      : _target.many
                      ? () => unawaited(_toggle(channel))
                      : current == channel.id
                      ? null
                      : () => unawaited(_switch(channel)),
                  actions: !compact,
                  onMore: idle ? () => unawaited(_more(channel)) : null,
                ),
              ),
            if (!compact || fitting.isEmpty)
              ListPageRow(
                key: const ValueKey('channel-add'),
                icon: AppIcons.add,
                iconColor: scheme.primary,
                title: l10n.modelChannelsAdd,
                subtitle: fitting.isEmpty ? l10n.channelAddForAgent(_target.label) : null,
                subtitleMaxLines: 2,
                chevron: false,
                onTap: idle ? () => unawaited(openChannelForm(context, ref, all, forBackend: _backend)) : null,
              ),
          ],
        ),
        if (!compact) FeatureNote(_target.many ? l10n.modelChannelsManyHint : l10n.channelAgentNote),
      ],
    );
  }
}
