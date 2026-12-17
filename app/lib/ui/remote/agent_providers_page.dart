// 「登录 Pi」: an agent that runs on many model services signs in to each of
// them here. What is connected comes first; under it the services that take
// an account (a plan already paid for), then the ones that take an API key,
// then a custom address. A tap opens that service's sign-in, which the Host
// runs: the page shows what it asks for, step by step, and nothing is typed
// into a terminal.
//
// ```
//   登录 Pi
//   已连接 2 个服务
//     已连接
//   ╭──────────────────────────────────╮
//   │ D  DeepSeek            API Key ✓ │
//   │ C  ChatGPT                账号 ✓ │
//   ╰──────────────────────────────────╯
//     用账号登录
//   ╭──────────────────────────────────╮
//   │ G  GitHub Copilot              › │
//   ╰──────────────────────────────────╯
//     用 API Key
//   ╭──────────────────────────────────╮
//   │ A  Anthropic                   › │
//   │ ⌄  全部服务商（38）               │
//   │ ⛓  自定义地址                  › │
//   ╰──────────────────────────────────╯
// ```

import 'dart:async';

import 'package:dsh_client/dsh_client.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../feel/feel.dart';
import '../../l10n/l10n.dart';
import '../../state/agent_backend_state.dart';
import '../../state/connection_state.dart';
import '../../state/model_channels_state.dart';
import '../bots/bot_sheets.dart' show confirmDelete;
import '../common/expand_reveal.dart';
import '../common/list_page_row.dart';
import '../common/masked_text_controller.dart';
import '../common/smooth_size.dart';
import '../common/status_chip.dart';
import '../features/feature_kit.dart';
import '../features/feature_widgets.dart';
import '../features/schedule_editor/schedule_pickers.dart' show SelectedMark;
import '../providers/provider_widgets.dart';
import '../shell/page_frame.dart';
import '../theme/app_icons.dart';
import '../theme/theme.dart';
import 'agent_api_keys_page.dart';
import 'agent_sign_in_page.dart' show AgentCodePill, AgentRowSpinner;
import 'model_channels_page.dart';

/// An agent whose sign-in is a list of services rather than one account.
bool agentSignsInPerService(String backend) => backend == 'acp:pi';

/// Shown before 「全部服务商」, in this order, where the agent offers them.
const _common = [
  'deepseek',
  'openai',
  'anthropic',
  'google',
  'openrouter',
  'kimi-coding',
  'moonshotai',
  'zai',
  'minimax',
  'xai',
];

class AgentProvidersPage extends ConsumerStatefulWidget {
  const AgentProvidersPage({super.key, required this.backendId, this.choose = false});

  final String backendId;

  /// Opened to start using the agent: once a service is connected it becomes
  /// the chat's agent and the page closes.
  final bool choose;

  @override
  ConsumerState<AgentProvidersPage> createState() => _AgentProvidersPageState();
}

class _AgentProvidersPageState extends ConsumerState<AgentProvidersPage> {
  AgentChannel? _channel;
  AgentBackendAuthView? _view;
  var _checking = true;
  String? _checkError;
  var _all = false;

  /// The service being disconnected.
  String? _busy;

  String get _id => widget.backendId;

  @override
  void initState() {
    super.initState();
    final connection = ref.read(activeConnectionProvider).value;
    if (connection == null) {
      _checking = false;
    } else {
      _channel = connection.client.openAgentChannel();
      unawaited(_check());
    }
  }

  @override
  void dispose() {
    unawaited(_channel?.dispose());
    super.dispose();
  }

  Future<void> _check({bool quiet = false}) async {
    if (!quiet) {
      setState(() {
        _checking = true;
        _checkError = null;
      });
    }
    try {
      final view = await _channel!.backendAuthStatus(_id);
      if (!mounted) return;
      setState(() {
        _view = view;
        _checking = false;
      });
    } on DshException catch (error) {
      if (!mounted || quiet) return;
      // Not installed on the Host: the page says so in its own words.
      final absent = error is DshRemoteException && error.code == 'agent-backends/not-installed';
      setState(() {
        _checking = false;
        _view = absent ? null : _view;
        _checkError = absent ? null : error.message;
      });
    }
  }

  Future<void> _connect(AgentAuthProvider provider, String type) async {
    final connected = await Navigator.of(context).push(
      MaterialPageRoute<bool>(
        builder: (_) => _ProviderLoginPage(backendId: _id, provider: provider, type: type),
      ),
    );
    if (!mounted) return;
    await _check(quiet: true);
    if (connected != true || !mounted) return;
    ref.read(agentBackendsRefreshProvider.notifier).refresh();
    ref.invalidate(modelChannelsProvider);
    if (widget.choose) _choose();
  }

  void _choose() {
    final navigator = Navigator.of(context);
    unawaited(ref.read(agentBackendChoiceProvider.notifier).select(_id));
    navigator.pop();
  }

  Future<void> _disconnect(AgentAuthProvider provider) async {
    final l10n = context.l10n;
    final sure = await confirmDelete(
      context,
      title: l10n.agentProvidersDisconnectTitle(provider.name),
      body: l10n.agentProvidersDisconnectBody,
    );
    if (!sure || !mounted) return;
    setState(() => _busy = provider.id);
    try {
      final view = await _channel!.logoutBackendProvider(_id, provider.id);
      if (!mounted) return;
      Feel.thud();
      setState(() => _view = view);
      ref.read(agentBackendsRefreshProvider.notifier).refresh();
      ref.invalidate(modelChannelsProvider);
    } on DshException catch (error) {
      if (mounted) ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(content: Text(error.message)));
    } finally {
      if (mounted) setState(() => _busy = null);
    }
  }

  /// The Host's shared channels reach pi as custom endpoints; an older Host has pi's own list.
  Future<void> _openEndpoints() async {
    final shared = ref.read(modelChannelsProvider).value != null;
    await Navigator.of(context).push(shared ? ModelChannelsPage.route(_id) : AgentApiKeysPage.route(_id));
    if (mounted) ref.read(agentBackendsRefreshProvider.notifier).refresh();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final snapshot = ref.watch(agentBackendsProvider);
    final backend = snapshot.value?.backends.where((b) => b.id == _id).firstOrNull;
    final label = backend?.label ?? _id;
    final view = _view;
    final ready = view?.providers.where((p) => p.ready).length ?? 0;
    return AppPage.list(
      title: l10n.agentLoginTitle(label),
      subtitle: view == null || _checking
          ? null
          : Text(ready == 0 ? l10n.agentProvidersNone : l10n.agentProvidersReadyCount(ready)),
      children: [
        if (_channel == null)
          const FeatureOffline()
        else if (_checking)
          QuietSpinner(label: l10n.agentLoginChecking)
        else if (_checkError case final error?)
          FeatureMessage(
            icon: AppIcons.error,
            title: l10n.agentLoginFailed,
            body: error,
            action: (l10n.commonRetry, () => unawaited(_check())),
          )
        else if (view == null || view.providers.isEmpty)
          FeatureMessage(
            icon: AppIcons.unsupported,
            title: l10n.agentProvidersUnavailable(label),
            action: (l10n.commonRetry, () => unawaited(_check())),
          )
        else
          ..._body(context, view),
      ],
    );
  }

  List<Widget> _body(BuildContext context, AgentBackendAuthView view) {
    final l10n = context.l10n;
    final scheme = Theme.of(context).colorScheme;
    final idle = _busy == null;
    final connected = view.providers.where((p) => p.ready).toList();
    final accounts = view.providers.where((p) => p.signIn != null).toList();
    final byId = {for (final p in view.providers.where((p) => p.apiKey != null)) p.id: p};
    final common = [for (final id in _common) ?byId[id]];
    final rest = byId.values.where((p) => !_common.contains(p.id)).toList();
    const gap = SizedBox(height: 24);

    Widget row(AgentAuthProvider provider, String type) {
      final on = provider.ready && provider.via == type;
      return ListPageRow(
        leading: Monogram(provider.name, size: 28),
        title: provider.name,
        trailing: on ? const SelectedMark() : null,
        chevron: !on,
        onTap: idle ? () => unawaited(_connect(provider, type)) : null,
      );
    }

    return [
      if (connected.isNotEmpty) ...[
        ListPageCard(
          title: l10n.agentProvidersConnected,
          children: [
            for (final provider in connected)
              ListPageRow(
                leading: Monogram(provider.name, size: 28),
                title: provider.name,
                subtitle: _how(l10n, provider),
                trailing: _busy == provider.id
                    ? const AgentRowSpinner()
                    : const AnimatedStatusDot(tone: StatusTone.ok, size: 8),
                chevron: false,
                // What an environment variable on the Host supplies is not the App's to remove.
                onTap: idle && provider.source == 'stored' ? () => unawaited(_disconnect(provider)) : null,
              ),
          ],
        ),
        gap,
      ],
      if (accounts.isNotEmpty) ...[
        ListPageCard(
          title: l10n.agentProvidersAccounts,
          children: [for (final provider in accounts) row(provider, 'oauth')],
        ),
        FeatureNote(l10n.agentProvidersPlan),
        gap,
      ],
      ListPageCard(
        title: l10n.agentProvidersKeys,
        children: [
          for (final provider in common) row(provider, 'api_key'),
          if (rest.isNotEmpty) ...[
            ListPageRow(
              icon: AppIcons.expand,
              iconColor: scheme.onSurfaceVariant,
              title: l10n.agentProvidersAll(rest.length),
              chevron: false,
              trailing: AnimatedRotation(
                turns: _all ? 0.5 : 0,
                duration: AppMotion.of(context, AppMotion.quick),
                child: Icon(AppIcons.expand, size: 16, color: DshColors.of(context).textTertiary),
              ),
              onTap: () {
                Feel.tick();
                setState(() => _all = !_all);
              },
            ),
            ExpandReveal(
              open: _all,
              child: Column(children: [for (final provider in rest) row(provider, 'api_key')]),
            ),
          ],
          ListPageRow(
            icon: AppIcons.link,
            title: l10n.agentProvidersCustom,
            subtitle: l10n.agentProvidersCustomHint,
            subtitleMaxLines: 2,
            chevron: true,
            onTap: idle ? () => unawaited(_openEndpoints()) : null,
          ),
        ],
      ),
      FeatureNote(l10n.agentProvidersNote),
      if (widget.choose)
        Padding(
          padding: const EdgeInsets.only(top: 24),
          child: Center(
            child: TextButton(onPressed: _choose, child: Text(l10n.agentBackendUseAnyway)),
          ),
        ),
    ];
  }

  /// How a connected service is connected, in a few words.
  static String _how(L10n l10n, AgentAuthProvider provider) => switch ((provider.via, provider.source)) {
    ('oauth', _) => l10n.agentProvidersViaAccount,
    ('api_key', 'stored') => 'API Key',
    (_, final source?) when source.isNotEmpty && source != 'stored' => l10n.agentProvidersFromHost(source),
    ('api_key', _) => 'API Key',
    _ => l10n.agentProvidersViaHost,
  };
}

/// One service's sign-in, as the Host runs it: its page to open, the code to
/// type there, what it asks to be typed here.
class _ProviderLoginPage extends ConsumerStatefulWidget {
  const _ProviderLoginPage({required this.backendId, required this.provider, required this.type});

  final String backendId;
  final AgentAuthProvider provider;

  /// `oauth` or `api_key`.
  final String type;

  @override
  ConsumerState<_ProviderLoginPage> createState() => _ProviderLoginPageState();
}

enum _Step { starting, waiting, done, failed }

class _ProviderLoginPageState extends ConsumerState<_ProviderLoginPage> {
  static const _pollEvery = Duration(seconds: 2);

  AgentChannel? _channel;
  var _step = _Step.starting;
  AgentBackendAuthView? _job;
  String? _problem;
  Timer? _timer;

  final _answer = MaskedTextController();
  var _submitting = false;
  String? _answerError;

  /// The prompt the field is for: a new one starts empty.
  String? _asked;

  /// The sign-in page opened by itself (once).
  String? _opened;
  var _copied = false;
  Timer? _copiedTimer;

  String get _id => widget.backendId;
  bool get _key => widget.type == 'api_key';

  @override
  void initState() {
    super.initState();
    final connection = ref.read(activeConnectionProvider).value;
    if (connection == null) {
      _step = _Step.failed;
    } else {
      _channel = connection.client.openAgentChannel();
      unawaited(_start());
    }
  }

  @override
  void dispose() {
    _timer?.cancel();
    _copiedTimer?.cancel();
    _answer.dispose();
    final channel = _channel;
    if (channel != null) unawaited(_release(channel, _step == _Step.waiting ? _job?.loginId : null));
    super.dispose();
  }

  /// A sign-in left running would keep the Host refusing the next one.
  Future<void> _release(AgentChannel channel, String? loginId) async {
    try {
      if (loginId != null) await channel.cancelBackendLogin(_id, loginId);
    } on DshException {
      // It had already ended.
    } finally {
      await channel.dispose();
    }
  }

  Future<void> _start() async {
    _timer?.cancel();
    setState(() {
      _step = _Step.starting;
      _problem = null;
      _job = null;
      _asked = null;
      _answer.clear();
      _answerError = null;
    });
    try {
      _apply(await _channel!.loginBackend(_id, provider: widget.provider.id, type: widget.type));
    } on DshException catch (error) {
      _fail(error.message);
    }
  }

  void _fail(String? message) {
    if (!mounted) return;
    _timer?.cancel();
    setState(() {
      _step = _Step.failed;
      _problem = message;
    });
  }

  void _apply(AgentBackendAuthView job) {
    if (!mounted) return;
    switch (job.state) {
      case 'done':
        _timer?.cancel();
        Feel.finished();
        setState(() {
          _job = job;
          _step = _Step.done;
        });
        _timer = Timer(const Duration(milliseconds: 900), () {
          if (mounted) Navigator.of(context).pop(true);
        });
      case 'failed':
        _fail(job.error ?? job.tail.lastOrNull);
      case 'cancelled':
        Navigator.of(context).pop(false);
      default:
        final asked = job.prompt == null ? null : '${job.prompt!.type}\n${job.prompt!.message}';
        setState(() {
          _job = job;
          _step = _Step.waiting;
          if (asked != _asked) {
            _asked = asked;
            _answer.clear();
            _answerError = null;
            _answer.masked = job.prompt?.type == 'secret';
          }
        });
        // A sign-in with only a page to visit: there is nothing to read first.
        final url = job.url;
        if (url != null && job.code == null && _opened != url) {
          _opened = url;
          _open(url);
        }
        _timer?.cancel();
        _timer = Timer(_pollEvery, _poll);
    }
  }

  Future<void> _poll() async {
    final loginId = _job?.loginId;
    if (!mounted || loginId == null || _submitting) return;
    try {
      _apply(await _channel!.backendAuthStatus(_id, loginId: loginId));
    } on DshRemoteException catch (error) {
      _fail(error.message);
    } on DshException {
      // The link dropped (the browser has the screen): asked again shortly.
      if (mounted) _timer = Timer(_pollEvery, _poll);
    }
  }

  Future<void> _submit(String answer) async {
    final loginId = _job?.loginId;
    if (loginId == null || _submitting) return;
    _timer?.cancel();
    FocusManager.instance.primaryFocus?.unfocus();
    setState(() {
      _submitting = true;
      _answerError = null;
    });
    try {
      final job = await _channel!.submitBackendLoginCode(_id, loginId, answer);
      if (!mounted) return;
      setState(() => _submitting = false);
      _apply(job);
    } on DshRemoteException catch (error) {
      if (!mounted) return;
      setState(() {
        _submitting = false;
        _answerError = error.message;
      });
      _timer = Timer(_pollEvery, _poll);
    } on DshException catch (error) {
      // It may have gone through: the next poll tells.
      if (!mounted) return;
      setState(() {
        _submitting = false;
        _answerError = error.message;
      });
      _timer = Timer(_pollEvery, _poll);
    }
  }

  void _open(String url) =>
      unawaited(launchUrl(Uri.parse(url), mode: LaunchMode.externalApplication).catchError((_) => false));

  void _copyCode() {
    unawaited(Clipboard.setData(ClipboardData(text: _job!.code!)));
    setState(() => _copied = true);
    _copiedTimer?.cancel();
    _copiedTimer = Timer(const Duration(milliseconds: 1500), () {
      if (mounted) setState(() => _copied = false);
    });
  }

  Future<void> _paste() async {
    final text = (await Clipboard.getData(Clipboard.kTextPlain))?.text?.trim() ?? '';
    if (text.isEmpty || !mounted) return;
    _answer.value = TextEditingValue(
      text: text,
      selection: TextSelection.collapsed(offset: text.length),
    );
    setState(() => _answerError = null);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    return AppPage.list(
      title: l10n.agentProviderLoginTitle(widget.provider.name),
      subtitle: Text(_key ? 'API Key' : (widget.provider.signIn ?? l10n.agentProvidersViaAccount)),
      children: [
        ListPageCard(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 16, 16, 16),
              child: SmoothSize(
                duration: AppMotion.of(context, AppMotion.standard),
                curve: AppMotion.std,
                alignment: Alignment.topCenter,
                child: AnimatedSwitcher(
                  duration: AppMotion.of(context, AppMotion.quick),
                  layoutBuilder: (current, previous) =>
                      Stack(alignment: Alignment.topCenter, children: [...previous, ?current]),
                  child: KeyedSubtree(key: ValueKey((_step, _asked, _job?.code)), child: _content(context)),
                ),
              ),
            ),
          ],
        ),
        if (_key && _step != _Step.done) FeatureNote(l10n.agentApiKeyStaysOnHost),
      ],
    );
  }

  Widget _content(BuildContext context) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final colors = DshColors.of(context);
    final quiet = theme.textTheme.bodyMedium?.copyWith(color: scheme.onSurfaceVariant);

    Widget line(Widget lead, String text) => Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(padding: const EdgeInsets.only(top: 5), child: lead),
        const SizedBox(width: 10),
        Expanded(child: Text(text, style: quiet)),
      ],
    );
    Widget actions(List<Widget> children) => Padding(
      padding: const EdgeInsets.only(top: 16),
      child: Row(mainAxisAlignment: MainAxisAlignment.end, spacing: 8, children: children),
    );

    switch (_step) {
      case _Step.starting:
        return Row(
          children: [
            const AgentRowSpinner(),
            const SizedBox(width: 12),
            Expanded(child: Text(l10n.agentProviderStarting, style: quiet)),
          ],
        );
      case _Step.done:
        return Row(
          children: [
            Icon(AppIcons.success, size: 20, color: scheme.primary),
            const SizedBox(width: 10),
            Expanded(child: Text(l10n.agentProviderDone(widget.provider.name), style: theme.textTheme.bodyLarge)),
          ],
        );
      case _Step.failed:
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Icon(AppIcons.error, size: 20, color: colors.danger),
                const SizedBox(width: 10),
                Expanded(child: Text(l10n.agentProviderFailed, style: theme.textTheme.bodyLarge)),
              ],
            ),
            if (_problem case final problem? when problem.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text(problem, style: quiet),
              ),
            actions([
              TextButton(onPressed: () => Navigator.of(context).pop(false), child: Text(l10n.commonClose)),
              if (_channel != null) FilledButton(onPressed: () => unawaited(_start()), child: Text(l10n.commonRetry)),
            ]),
          ],
        );
      case _Step.waiting:
        final job = _job!;
        final prompt = job.prompt;
        final url = job.url;
        final code = job.code;
        final busyDot = const AnimatedStatusDot(tone: StatusTone.busy, size: 7);
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (code != null) ...[
              line(busyDot, l10n.agentProviderDeviceHint),
              const SizedBox(height: 16),
              Center(
                child: AgentCodePill(code: code, copied: _copied, onTap: _copyCode),
              ),
            ] else if (url != null && prompt?.type != 'select')
              line(busyDot, prompt?.type == 'code' ? l10n.agentProviderPasteHint : l10n.agentProviderBrowserHint)
            else if (prompt == null)
              line(const AgentRowSpinner(), job.message ?? l10n.agentProviderWorking),
            // Beside a code to type, the service's own word is only that it is waiting.
            if (job.message case final message?
                when message.isNotEmpty && code == null && (url != null || prompt != null))
              Padding(
                padding: const EdgeInsets.only(top: 10),
                child: Text(message, style: theme.textTheme.bodySmall?.copyWith(color: colors.textTertiary)),
              ),
            if (prompt != null && prompt.type == 'select') ...[
              if (prompt.message.isNotEmpty) Text(prompt.message, style: quiet),
              const SizedBox(height: 8),
              for (final option in prompt.options)
                ListPageRow(
                  title: option.label,
                  subtitle: option.description,
                  subtitleMaxLines: 3,
                  chevron: true,
                  onTap: _submitting ? null : () => unawaited(_submit(option.id)),
                ),
            ] else if (prompt != null) ...[
              const SizedBox(height: 16),
              _field(context, prompt),
            ],
            actions([
              if (url != null)
                (code != null || prompt == null)
                    ? FilledButton(
                        onPressed: () {
                          if (code != null) _copyCode();
                          _open(url);
                        },
                        child: Text(l10n.agentProviderOpen),
                      )
                    : TextButton(onPressed: () => _open(url), child: Text(l10n.agentProviderOpen)),
              if (prompt != null && prompt.type != 'select')
                FilledButton(
                  onPressed: _submitting || (prompt.type != 'text' && _answer.text.trim().isEmpty)
                      ? null
                      : () => unawaited(_submit(_answer.text.trim())),
                  child: _submitting
                      ? SizedBox.square(
                          dimension: 16,
                          child: CircularProgressIndicator(strokeWidth: 2, color: scheme.onPrimary),
                        )
                      : Text(l10n.commonContinue),
                ),
            ]),
          ],
        );
    }
  }

  Widget _field(BuildContext context, AgentAuthPrompt prompt) {
    final l10n = context.l10n;
    final scheme = Theme.of(context).colorScheme;
    final secret = prompt.type == 'secret';
    return FormFieldBlock(
      label: secret && _key ? 'API Key' : prompt.message,
      helper: secret && _key && prompt.message.isNotEmpty ? prompt.message : null,
      error: _answerError,
      trailing: prompt.type == 'text'
          ? null
          : FormSmallButton(label: l10n.commonPaste, onPressed: _submitting ? null : () => unawaited(_paste())),
      child: TextField(
        controller: _answer,
        enabled: !_submitting,
        autofocus: true,
        style: AppType.mono(size: 15, color: scheme.onSurface, height: 1.4),
        autocorrect: false,
        enableIMEPersonalizedLearning: false,
        keyboardType: secret ? TextInputType.text : TextInputType.url,
        textInputAction: TextInputAction.done,
        onChanged: (_) => setState(() => _answerError = null),
        onSubmitted: (value) {
          if (!_submitting && (prompt.type == 'text' || value.trim().isNotEmpty)) unawaited(_submit(value.trim()));
        },
        decoration: InputDecoration(
          hintText: prompt.placeholder,
          error: _answerError == null ? null : const SizedBox.shrink(),
          suffixIcon: secret
              ? IconButton(
                  tooltip: _answer.masked ? l10n.engineFieldShow : l10n.commonHide,
                  icon: Icon(_answer.masked ? AppIcons.showSecret : AppIcons.hideSecret, size: 20),
                  onPressed: () => setState(() => _answer.masked = !_answer.masked),
                )
              : null,
        ),
      ),
    );
  }
}
