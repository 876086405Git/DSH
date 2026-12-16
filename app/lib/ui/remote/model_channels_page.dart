// 「模型渠道」: the API keys the Host keeps, each entered once and handed to
// the agents that can run on it, with every agent's own sign-in under them.
// Opened for one agent, it is that agent's choice instead: its account, or
// one of the channels that fit it.
//
// ```
//   模型渠道
//   Key 只填一次，能用它的 Agent 共用
//     API 渠道
//   ╭──────────────────────────────────╮
//   │ D  DeepSeek                    › │
//   │    …9f3c · Claude Agent、Pi       │
//   │ +  添加渠道                       │
//   ╰──────────────────────────────────╯
//     账号登录
//   ╭──────────────────────────────────╮
//   │ ✳  Claude Agent                › │
//   │    走 DeepSeek 渠道               │
//   │ ◎  Codex                       › │
//   │    已用账号登录                    │
//   ╰──────────────────────────────────╯
// ```

import 'dart:async';

import 'package:dsh_client/dsh_client.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../feel/feel.dart';
import '../../l10n/l10n.dart';
import '../../state/agent_backend_state.dart';
import '../../state/connection_state.dart';
import '../../state/model_channels_state.dart';
import '../chat/agent/agent_mark.dart';
import '../common/fade_in.dart';
import '../common/list_page_row.dart';
import '../features/feature_widgets.dart';
import '../features/schedule_editor/schedule_pickers.dart' show SelectedMark;
import '../providers/provider_widgets.dart' show Monogram;
import '../providers/providers_page.dart';
import '../shell/page_frame.dart';
import '../theme/app_icons.dart';
import 'agent_settings_page.dart';
import 'agent_sign_in_page.dart';
import 'model_channel_page.dart';

class ModelChannelsPage extends ConsumerStatefulWidget {
  const ModelChannelsPage({super.key, this.backendId});

  static Route<void> route([String? backendId]) =>
      MaterialPageRoute<void>(builder: (_) => ModelChannelsPage(backendId: backendId));

  /// One agent's choice among the channels that fit it; null: all of them.
  final String? backendId;

  @override
  ConsumerState<ModelChannelsPage> createState() => _ModelChannelsPageState();
}

class _ModelChannelsPageState extends ConsumerState<ModelChannelsPage> {
  /// The channel being handed over or taken back; '' while going back to the account.
  String? _busy;

  void _say(String text) => ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(content: Text(text)));

  Future<void> _open(ModelChannels all, [ModelChannel? channel]) async {
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => ModelChannelPage(existing: channel, targets: all.targets, forBackend: widget.backendId),
      ),
    );
    if (mounted) ref.read(agentBackendsRefreshProvider.notifier).refresh();
  }

  /// Hands [channel] to the page's agent, or takes it back.
  Future<void> _use(ModelChannel channel, {required bool on}) async {
    if (_busy != null) return;
    setState(() => _busy = channel.id);
    try {
      await ref.read(modelChannelActionsProvider).use(channel.id, widget.backendId!, on: on);
      await ref.read(modelChannelsProvider.future).catchError((_) => null);
      if (!mounted) return;
      Feel.finished();
      ref.read(agentBackendsRefreshProvider.notifier).refresh();
    } on DshException catch (error) {
      if (mounted) _say(context.l10n.agentApiKeySwitchFailed(error.message));
    } finally {
      if (mounted) setState(() => _busy = null);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final async = ref.watch(modelChannelsProvider);
    final connected = ref.watch(activeConnectionProvider.select((c) => c.value != null));
    final target = async.value?.targets.where((t) => t.backend == widget.backendId).firstOrNull;
    return AppPage.list(
      title: target == null ? l10n.modelChannelsTitle : l10n.modelChannelsOf(target.label),
      subtitle: Text(
        target == null
            ? l10n.modelChannelsSubtitle
            : target.many
            ? l10n.modelChannelsManyHint
            : l10n.modelChannelsOneHint,
      ),
      children: [
        switch (async) {
          AsyncValue(value: final all?) =>
            widget.backendId == null ? _everything(context, all) : _forAgent(context, all, target),
          AsyncError(:final error) => FeatureMessage.error(
            title: l10n.modelChannelsLoadFailed,
            error: error,
            onRetry: () => ref.invalidate(modelChannelsProvider),
          ),
          AsyncData() when !connected => const FeatureOffline(),
          AsyncData() => FeatureMessage(icon: AppIcons.unsupported, title: l10n.modelChannelsUnsupported),
          _ => const FeatureLoading(),
        },
      ],
    );
  }

  /// What a channel's row says under its name: its key's tail, and who runs on it.
  String _about(L10n l10n, ModelChannels all, ModelChannel channel) {
    final users = [
      for (final target in all.targets)
        if (channel.uses.contains(target.backend)) target.label,
      if (channel.dsh != null) 'DSH',
    ];
    return [
      if (channel.keyTail case final tail?) '…$tail',
      users.isEmpty ? l10n.modelChannelsUnused : users.join('、'),
    ].join(' · ');
  }

  Widget _everything(BuildContext context, ModelChannels all) {
    final l10n = context.l10n;
    final scheme = Theme.of(context).colorScheme;
    void push(Route<void> route) => unawaited(Navigator.of(context).push(route));
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ListPageCard(
          title: l10n.modelChannelsKeys,
          children: [
            for (final (index, channel) in all.channels.indexed)
              FadeSlideIn(
                key: ValueKey(channel.id),
                index: index,
                child: ListPageRow(
                  leading: Monogram(channel.name),
                  title: channel.name,
                  subtitle: _about(l10n, all, channel),
                  chevron: true,
                  onTap: () => unawaited(_open(all, channel)),
                ),
              ),
            ListPageRow(
              icon: AppIcons.add,
              iconColor: scheme.primary,
              title: l10n.modelChannelsAdd,
              subtitle: all.channels.isEmpty ? l10n.modelChannelsAddHint : null,
              subtitleMaxLines: 2,
              chevron: false,
              onTap: () => unawaited(_open(all)),
            ),
          ],
        ),
        const SizedBox(height: 24),
        ListPageCard(
          title: l10n.modelChannelsAccounts,
          children: [
            for (final target in all.targets)
              ListPageRow(
                leading: AgentMark(id: target.backend, label: target.label),
                title: target.label,
                subtitle: _route(l10n, all, target),
                chevron: true,
                onTap: () => push(
                  target.installed ? AgentSignInPage.route(target.backend) : AgentSettingsPage.route(target.backend),
                ),
              ),
            ListPageRow(
              leading: const AgentMark.dsh(),
              title: 'DSH',
              subtitle: l10n.modelChannelsDshHint,
              chevron: true,
              onTap: () => push(MaterialPageRoute<void>(builder: (_) => const ProvidersPage())),
            ),
          ],
        ),
        FeatureNote(l10n.modelChannelsAccountsNote),
      ],
    );
  }

  /// What new chats with [target] run on, in a few words.
  static String _route(L10n l10n, ModelChannels all, ModelChannelTarget target) {
    if (!target.installed) return l10n.agentBackendNotInstalled;
    final used = [
      for (final channel in all.channels)
        if (channel.uses.contains(target.backend)) channel.name,
    ];
    if (target.many) {
      return [
        if (target.account == 'ok') l10n.agentSignInAccount,
        if (used.isNotEmpty) l10n.modelChannelsCount(used.length),
        if (target.account != 'ok' && used.isEmpty) l10n.agentSignInMissing,
      ].join(' · ');
    }
    if (used.isNotEmpty) return l10n.modelChannelsRunsOn(used.first);
    return switch (target.account) {
      'ok' => l10n.agentSignInAccount,
      'missing' => l10n.agentSignInMissing,
      _ => l10n.agentSignInUnknown,
    };
  }

  Widget _forAgent(BuildContext context, ModelChannels all, ModelChannelTarget? target) {
    final l10n = context.l10n;
    final scheme = Theme.of(context).colorScheme;
    final backend = widget.backendId!;
    if (target == null) return FeatureMessage(icon: AppIcons.unsupported, title: l10n.modelChannelsUnsupported);
    final fitting = all.channels.where((channel) => channel.fits.contains(backend)).toList();
    final current = target.many ? null : all.usedBy(backend);
    final idle = _busy == null;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ListPageCard(
          children: [
            ListPageRow(
              icon: AppIcons.account,
              title: l10n.modelChannelsAccount,
              subtitle: switch (target.account) {
                'ok' => l10n.agentApiKeyAccountSignedIn,
                'missing' => l10n.agentSignInMissing,
                _ => l10n.agentSignInUnknown,
              },
              // An agent that runs on one route is on its account when no channel is on.
              trailing: _busy == ''
                  ? const AgentRowSpinner()
                  : !target.many && current == null && target.account == 'ok'
                  ? const SelectedMark()
                  : null,
              chevron: target.many || target.account != 'ok',
              onTap: !idle
                  ? null
                  : current != null
                  ? () => unawaited(_backToAccount(current))
                  : () => unawaited(Navigator.of(context).push(AgentSignInPage.route(backend))),
            ),
            for (final (index, channel) in fitting.indexed)
              FadeSlideIn(
                key: ValueKey(channel.id),
                index: index,
                child: ListPageRow(
                  leading: Monogram(channel.name),
                  title: channel.name,
                  subtitle: [
                    if (channel.keyTail case final tail?) '…$tail',
                    ?channel.models.firstOrNull?.replaceFirst(RegExp(r'\[[^\]]*\]$'), ''),
                  ].join(' · '),
                  trailing: _busy == channel.id
                      ? const AgentRowSpinner()
                      : channel.uses.contains(backend)
                      ? const SelectedMark()
                      : null,
                  chevron: false,
                  onTap: !idle
                      ? null
                      : target.many
                      ? () => unawaited(_use(channel, on: !channel.uses.contains(backend)))
                      : channel.uses.contains(backend)
                      ? null
                      : () => unawaited(_use(channel, on: true)),
                ),
              ),
            ListPageRow(
              icon: AppIcons.add,
              iconColor: scheme.primary,
              title: l10n.modelChannelsAdd,
              chevron: false,
              onTap: idle ? () => unawaited(_open(all)) : null,
            ),
          ],
        ),
        FeatureNote(l10n.agentApiKeyNewChatsOnly),
        const SizedBox(height: 24),
        ListPageCard(
          children: [
            ListPageRow(
              icon: AppIcons.apiKey,
              title: l10n.modelChannelsAll,
              subtitle: l10n.modelChannelsSubtitle,
              chevron: true,
              onTap: () => unawaited(Navigator.of(context).push(ModelChannelsPage.route())),
            ),
          ],
        ),
      ],
    );
  }

  Future<void> _backToAccount(ModelChannel current) async {
    setState(() => _busy = '');
    try {
      await ref.read(modelChannelActionsProvider).use(current.id, widget.backendId!, on: false);
      await ref.read(modelChannelsProvider.future).catchError((_) => null);
      if (!mounted) return;
      Feel.finished();
      ref.read(agentBackendsRefreshProvider.notifier).refresh();
      _say(context.l10n.agentSignInUsesAccount);
    } on DshException catch (error) {
      if (mounted) _say(context.l10n.agentApiKeySwitchFailed(error.message));
    } finally {
      if (mounted) setState(() => _busy = null);
    }
  }
}
