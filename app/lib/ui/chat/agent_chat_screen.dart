import 'dart:async';
import 'dart:math' show min;

import 'package:dsh_client/dsh_client.dart';
import 'package:flutter/foundation.dart' show defaultTargetPlatform;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../desktop/clipboard_attachments.dart';
import '../../desktop/platform.dart';
import '../../desktop/ui/file_drop_overlay.dart';
import '../../feel/feel.dart';
import '../../l10n/l10n.dart';
import '../../notify/chat_alerts.dart' show AlertKind, approvalText, questionText;
import '../../plugins/native/native_model.dart';
import '../../plugins/native/native_state.dart';
import '../../plugins/native/native_surface.dart';
import '../../speech/read_aloud.dart';
import '../../state/agent_backend_state.dart';
import '../../state/agent_settings_state.dart' show agentChatControlsProvider, agentChatDefaultsProvider;
import '../../state/engine_settings_state.dart' show FieldRef, engineSettingsProvider;
import '../../state/android_features.dart';
import '../../state/attachments.dart';
import '../../state/chat_error_text.dart';
import '../../state/chat_state.dart' show SendMode;
import '../../state/commands_state.dart';
import '../../state/composer_insert.dart';
import '../../state/composer_quote.dart';
import '../../state/connection_state.dart';
import '../../state/draft_store.dart';
import '../../state/hosts_state.dart' show activeHostProvider, hostLabel;
import '../../state/mention_state.dart';
import '../../state/plugins_state.dart';
import '../../state/run_activity.dart';
import '../../state/session_search.dart' show folderLabel;
import '../../state/settings_state.dart';
import '../../state/voice_state.dart';
import '../../ui_config/ui_config_model.dart';
import '../../ui_config/ui_config_state.dart';
import '../agents/header_agents.dart' show HeaderBack;
import '../common/brief_notice.dart';
import '../common/expandable_toolbar.dart';
import '../common/fluid_bits.dart';
import '../common/smooth_size.dart';
import '../common/status_dot.dart';
import '../hive/second_look_sheet.dart';
import '../pets/pet_perch.dart';
import '../pets/pet_stage.dart';
import '../plugins/native/composer_capsules.dart';
import '../plugins/native/composer_strip.dart';
import '../plugins/native/native_before_send_guard.dart';
import '../plugins/native/native_capability_scope.dart';
import '../plugins/native/native_panel.dart';
import '../plugins/native/native_taps.dart';
import '../plugins/native/rise_reveal.dart';
import '../remote/agent_inventory_pages.dart';
import '../remote/agent_settings_page.dart';
import '../remote/agent_sign_in_page.dart';
import '../remote/channels/agent_channel_sheet.dart';
import '../remote/channels/channel_bits.dart' show agentHasChannels;
import '../session/agent_conversation_panel.dart' show AgentConversationPanel, openAgentDetail;
import '../terminal/terminal_open.dart';
import '../theme/app_icons.dart';
import '../theme/theme.dart';
import '../share/share_entry.dart' show AgentShareScope;
import 'agent/agent_commands.dart';
import 'agent/agent_docks.dart';
import 'agent/agent_empty_state.dart';
import 'agent/agent_history_sheet.dart';
import 'agent/agent_lane_page.dart';
import 'agent/agent_mode_sheet.dart';
import 'agent/agent_model_sheet.dart';
import 'agent/agent_usage_sheet.dart';
import 'agent_chat_list.dart';
import 'chat_chrome.dart';
import 'chat_header.dart';
import 'chat_list.dart' show StatusBarTop;
import 'composer.dart';
import 'dock/dock_stack.dart' show dockFoldedProvider;
import 'mention/mention_controller.dart';
import 'mention/mention_picker.dart';
import 'mention/mention_text_controller.dart';
import 'reply_feel.dart';
import 'run_info.dart' show narrationOf, toolVerb;
import 'slash_palette.dart';
import 'tool_view.dart';
import 'voice/chat_voice.dart';
import 'voice/voice_controller.dart';
import 'widgets/activity_strip.dart';
import 'widgets/attachments.dart';
import 'widgets/notice_row.dart' show ErrorBanner;
import 'widgets/plus_panel.dart' show AttachChoice, ContextChoice, NativeToolChoice, showPlusPanel;
import 'widgets/quote_chip.dart';
import 'widgets/send_mode.dart';

/// What a plain send does while the agent works, as the Host's DSH has it for
/// its web chat (`queue` or `steer`); null on a Host without DSH's settings.
final _busySendProvider = Provider.autoDispose<String?>((ref) {
  final conn = ref.watch(passiveActiveConnectionProvider);
  if (conn == null || !conn.hasDsh) return null;
  final value = ref.watch(
    engineSettingsProvider.select((s) => s.value?.valueOf(const FieldRef('ui-conversation', ['busyEnter']))),
  );
  return value is String ? value : null;
});

/// The chat when the Host's agent engine is an external one (Claude Agent,
/// Codex, an ACP agent): DSH's own page ([ChatChrome]: the glass header and
/// composer, the list scrolling under them, the pet, the 对话字号), rows,
/// cards and composer, fed by [agentChatProvider], plus what those agents
/// have that DSH does not (plan review, sign-in steps, subagent lanes,
/// background tasks, goals, permission modes, reasoning effort, rate limits).
///
/// The composer is DSH's whole: ＋ (pictures, where the agent takes them;
/// held: the full-screen editor), the tray, the quote, dictation, send modes
/// while a turn runs, the model at its foot, a draft kept per conversation.
class AgentChatScreen extends ConsumerStatefulWidget {
  const AgentChatScreen({super.key, this.onOpenDrawer, this.back});

  final VoidCallback? onOpenDrawer;

  /// Opened over another page (the hive, a room): the header's 「‹」 returns to it.
  final HeaderBack? back;

  @override
  ConsumerState<AgentChatScreen> createState() => _AgentChatScreenState();
}

/// The draft a send-mode choice belongs to (see DSH's).
typedef _SendIntent = ({String key, String text, List<DraftAttachment> drafts});

class _AgentChatScreenState extends ConsumerState<AgentChatScreen> with WidgetsBindingObserver {
  final _toTop = defaultTargetPlatform == TargetPlatform.iOS ? StatusBarTop() : null;
  final _input = MentionTextController();
  final _focus = FocusNode();
  StreamSubscription<String>? _toasts;
  String? _dismissedSlash;
  double? _keyboardInset;

  /// Draft ownership token retired on conversation switch or dispose.
  Object _draftScope = Object();

  /// Last external session id emitted via `session.opened`.
  String? _lastOpenedExtSession;

  /// Composer host lent to native plugin controls, capsules, and message menus.
  late final _nativeHost = _AgentComposerHost(this);

  /// Plugin `@` mention picker over [_input] (built-in DSH file/session sources disabled).
  late final _mentions = MentionPickerController(
    input: _input,
    source: () => null,
    sessionId: () => _extSessionIdOf(ref.read(agentChatProvider)),
    localSessions: () async => const [],
    recents: MentionRecents(persist: false),
    backend: () => ref.read(agentChatProvider).backendId,
    pluginSources: () {
      if (ref.read(nativeBridgeProvider) == null) return const [];
      return ref.read(nativeComposerMentionsProvider(ref.read(agentChatProvider).backendId));
    },
    pluginTitleOf: (pkg) => ref.read(nativePluginTitleProvider(pkg)),
    queryPluginMentions: ({required query, prefix, required scope}) {
      final bridge = ref.read(nativeBridgeProvider);
      if (bridge == null) return Future.value(DshGoMentionResult.empty);
      return bridge.queryMentions(
        query: query,
        prefix: prefix,
        scope: scope,
        locale: ref.read(nativeLocaleProvider),
      );
    },
  );

  static String? _extSessionIdOf(AgentChatView view) =>
      view.sessionId == null || view.sessionId!.isEmpty ? null : 'ext:${view.backendId}:${view.sessionId}';

  bool _hasPluginMentions(String backendId) =>
      ref.read(nativeBridgeProvider) != null && ref.read(nativeComposerMentionsProvider(backendId)).isNotEmpty;

  /// The list's edges under the page's glass (see [ChatChrome]).
  final _edges = ChatScrollEdges();

  /// The composer and the palette over it: a tap in either keeps the palette.
  final _composerGroup = Object();

  /// The conversation the list shows, for its fade-in. A new chat getting its
  /// session goes on being the same one, and so does a saved conversation
  /// getting its session back; another session, a new chat or another agent
  /// is a new one ([AgentChatView.conversation]).
  var _conversation = 0;

  /// The reply streaming in, as its pieces feel (声音与触感).
  final _texture = StreamTexture();

  /// Dictation into [_input], as DSH's composer has it.
  late final VoiceInputController _voice;
  late final VoiceInputActiveController _voiceFlag;

  /// Pictures picked in the ＋ panel, not sent yet.
  List<DraftAttachment> _drafts = const [];

  /// The composer moved into the full-screen editor (a held ＋).
  bool _fullscreenDraft = false;

  /// The send-mode toolbar is up for this draft (`AppMotion.dynamicToolbar`).
  _SendIntent? _sendToolbar;

  /// 每个对话一份草稿, as DSH's: this conversation's slot in [DraftStore].
  late final DraftStore _draftStore;
  late String _draftKey;

  /// A new chat's first send is opening its session: the session it gets
  /// takes this draft's place, unlike another conversation opening.
  bool _openingNew = false;

  /// How the last turn ended, for the header's live region.
  String? _spoken;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _toasts = ref.read(agentChatProvider.notifier).toasts.listen((text) {
      if (mounted) showBriefNotice(context, text);
    });
    _voice = chatVoiceInput(ref, _input, () => mounted);
    _voiceFlag = ref.read(voiceInputActiveProvider.notifier);
    _voice.addListener(_reportVoice);
    _draftStore = ref.read(draftStoreProvider.notifier);
    final view = ref.read(agentChatProvider);
    _draftKey = _keyOf(view.backendId, view.conversationKey);
    _showDraft(ref.read(draftStoreProvider).drafts[_draftKey]);
    _input.addListener(_onInput);
    // Saved drafts arrive a moment after launch.
    ref.listenManual(draftStoreProvider.select((s) => s.loaded), (_, loaded) {
      if (loaded && _input.text.isEmpty) setState(() => _showDraft(ref.read(draftStoreProvider).drafts[_draftKey]));
    });
    _takeDraft(ref.read(agentDraftProvider));
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _syncOpenedSession(ref.read(agentChatProvider));
      _takeComposerInsert();
    });
  }

  /// Emits `session.opened` when entering or switching to an external conversation.
  void _syncOpenedSession(AgentChatView view) {
    final extSid = _extSessionIdOf(view);
    if (extSid == null) {
      _lastOpenedExtSession = null;
      return;
    }
    if (extSid == _lastOpenedExtSession) return;
    if (ref.read(nativeBridgeProvider) == null) return;
    // Wait for contributions to resolve before locking the emitted session id so
    // hook-declaring plugins never miss the initial `session.opened` event.
    if ((ref.read(nativeContributionsProvider).rev ?? '').isEmpty) return;
    _lastOpenedExtSession = extSid;
    emitNativeSessionOpened(ref, sessionId: extSid, backend: view.backendId);
  }

  /// Consumes a cross-page plugin insert/attach targeting this external conversation.
  void _takeComposerInsert() {
    final pending = ref.read(composerInsertProvider);
    if (pending == null || !mounted) return;
    final extSid = _extSessionIdOf(ref.read(agentChatProvider));
    if (extSid == null || pending.sessionId != extSid || !pending.sessionId!.startsWith('ext:')) return;
    final insert = ref.read(composerInsertProvider.notifier).take();
    if (insert == null) return;
    if (insert.attachments.isNotEmpty) _addDrafts(insert.attachments);
    if (insert.token.isNotEmpty) _insertText(insert.token);
  }

  void _insertText(String text) {
    _input.value = insertComposerToken(_input.value, text);
    _focus.requestFocus();
  }

  /// A handoff's first message: into the composer, for the user to send.
  void _takeDraft(String? text) {
    if (text == null) return;
    _input.text = text;
    _focus.requestFocus();
    Future.microtask(() => ref.read(agentDraftProvider.notifier).put(null));
  }

  /// A suggestion goes into the composer, as on DSH's new chat.
  void _suggest(String prompt) {
    _input.value = TextEditingValue(
      text: prompt,
      selection: TextSelection.collapsed(offset: prompt.length),
    );
    _focus.requestFocus();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _draftScope = Object();
    unawaited(_toasts?.cancel());
    _mentions.dispose();
    _voice.removeListener(_reportVoice);
    _voice.dispose();
    // The page is gone, and its dictation with it.
    final flag = _voiceFlag;
    scheduleMicrotask(() => flag.set(false));
    _input.dispose();
    _focus.dispose();
    _edges.dispose();
    _toTop?.dispose();
    super.dispose();
  }

  /// The keyboard going down closes the slash palette, as on DSH's chat.
  @override
  void didChangeMetrics() {
    final inset = View.of(context).viewInsets.bottom;
    final hidden = (_keyboardInset ?? 0) > 0 && inset == 0;
    _keyboardInset = inset;
    if (hidden && (ModalRoute.isCurrentOf(context) ?? true) && _input.text.trimLeft().startsWith('/')) {
      _dismissPalette();
    }
  }

  void _reportVoice() => _voiceFlag.set(_voice.active);

  void _onInput() {
    if (_dismissedSlash != null && _dismissedSlash != _input.text) _dismissedSlash = null;
    if (_sendToolbar != null && _sendToolbar!.text != _input.text) _sendToolbar = null;
    _saveDraft();
    setState(() {});
  }

  void _dismissPalette() => setState(() => _dismissedSlash = _input.text);

  // ---------------------------------------------------------------------------
  // 草稿

  /// [backend]'s conversation [session] on the active Host (null: its new chat).
  String _keyOf(String backend, String? session) {
    final host = ref.read(activeHostProvider);
    return 'agent:${host.kind.name}.${host.id}:$backend:${session ?? 'new'}';
  }

  void _saveDraft() => _draftStore.save(_draftKey, _input.text, _drafts);

  /// Attachments first: setting the text saves both.
  void _showDraft(ChatDraft? draft) {
    _drafts = draft?.attachments ?? const [];
    _input.restoreDraft(draft?.text ?? '');
  }

  /// The list's own scrolling (not a code block's inside it), for the glass.
  bool _onListScroll(int depth, ScrollMetrics metrics) {
    if (depth == 0) {
      _edges.reportTop(metrics);
      _edges.reportBottom(metrics);
    }
    return false;
  }

  void _onConversation((String, String?, int)? previous, (String, String?, int) next) {
    if (previous == null) return;
    final key = _keyOf(next.$1, next.$2);
    final sameChat = previous.$1 == next.$1 && previous.$3 == next.$3;
    if (sameChat && key != _draftKey && (previous.$2 != null || _openingNew)) {
      // The new chat got its session (or the Host names a saved one's
      // differently): its draft and quote go with it.
      final from = _draftKey;
      _draftStore.clear(from);
      ref.read(composerQuoteProvider.notifier).move(from, key);
      _draftKey = key;
      _saveDraft();
    } else {
      // Another conversation, or the one this agent was last on coming back.
      _switchDraft(key);
    }
    if (sameChat) return;
    _conversation++;
    _edges.resetTop();
    _edges.resetBottom();
  }

  /// Another conversation (or Host): its own draft in the composer.
  void _switchDraft(String key) {
    if (key == _draftKey) return;
    _draftScope = Object();
    _mentions.dismiss();
    // Nothing of the last conversation is read aloud any more.
    ref.read(readAloudProvider.notifier).stop();
    _saveDraft();
    if (_voice.active) unawaited(_voice.cancel());
    _draftKey = key;
    _spoken = null;
    setState(() {
      _fullscreenDraft = false;
      _sendToolbar = null;
      _dismissedSlash = null;
      _showDraft(ref.read(draftStoreProvider).drafts[key]);
    });
  }

  AgentChatController get _controller => ref.read(agentChatProvider.notifier);

  // ---------------------------------------------------------------------------
  // 发送

  /// One open question that typed text can answer (not a plan to approve or
  /// a sign-in step), and nothing else waiting: as DSH's composer answers it.
  static UserQuestionRequest? _composerQuestion(AgentChatView view) => switch (view.questions) {
    [final request] when request.questions.length == 1 && !request.isPlanReview && !request.isSignIn =>
      view.approvals.isEmpty ? request : null,
    _ => null,
  };

  Future<void> _send([SendMode mode = SendMode.now]) async {
    _dismissSendToolbar();
    final view = ref.read(agentChatProvider);
    if (_hasPluginMentions(view.backendId) && _mentions.pickHighlighted()) return;
    final typed = _input.text.trim();
    final drafts = _drafts;
    final quoteKey = _draftKey;
    final quote = ref.read(composerQuoteProvider)[quoteKey];
    if (typed.isEmpty && drafts.isEmpty) return;
    // A plain answer to the one open question, as DSH's composer gives it.
    final question = drafts.isEmpty && quote == null && mode == SendMode.now ? _composerQuestion(view) : null;
    if (view.running && question == null && mode == SendMode.now) mode = _busyMode(view);
    if (view.running && question == null && mode == SendMode.queue && !view.queuesWhileRunning) {
      showBriefNotice(context, context.l10n.agentBackendBusy);
      return;
    }
    // With pictures or a quote the line is a message, even if it starts with "/".
    if (drafts.isEmpty && quote == null) {
      final commands = _commandsOf(view);
      final parsed = parseSlashInput(typed);
      if (parsed != null) {
        final exact = resolveSlashCommand(commands, parsed.token);
        if (exact != null && exact.kind == SlashCommandKind.plugin && exact.nativeCommand != null) {
          if (!parsed.hasArgs && exact.takesInput) {
            return _pick(exact);
          }
          _input.clear();
          await runNativeSlashCommand(
            context,
            ref,
            exact.nativeCommand!,
            args: parsed.rest?.trim() ?? '',
            sessionId: _extSessionIdOf(view),
            backend: view.backendId,
            composer: _nativeHost,
          );
          return;
        }
      }
      final palette = _palette(commands);
      if (palette case PaletteMatches(:final commands, typed: true) when commands.isNotEmpty) {
        return _pick(commands.first);
      }
    }
    final rawText = quote == null ? typed : withQuote(quote, typed);
    var sendText = rawText;
    final scope = _draftScope;
    if (ref.read(nativeBridgeProvider) != null &&
        ref.read(nativeAuthorizedBeforeSendPluginsForBackendProvider(view.backendId)).isNotEmpty) {
      final decision = await runNativeBeforeSendGuard(
        context,
        ref,
        text: rawText,
        attachments: drafts,
        sessionId: _extSessionIdOf(view),
        backend: view.backendId,
        stillCurrent: () =>
            mounted &&
            identical(_draftScope, scope) &&
            _draftKey == quoteKey &&
            _input.text.trim() == typed &&
            identical(_drafts, drafts) &&
            ref.read(composerQuoteProvider)[quoteKey] == quote,
      );
      switch (decision) {
        case BeforeSendCancel():
          return;
        case BeforeSendProceed(:final text):
          sendText = text;
      }
    }
    _input.clear();
    if (question != null) {
      Feel.cue(Cue.send);
      await _controller.answer(question, [QuestionAnswer(question.questions.single.id, custom: sendText)]);
      return;
    }
    setState(() => _drafts = const []);
    _saveDraft();
    ref.read(composerQuoteProvider.notifier).clear(quoteKey);
    // A new message: the reply being read aloud is old news.
    ref.read(readAloudProvider.notifier).stop();
    _openingNew = view.conversationKey == null;
    final bool ok;
    try {
      ok = await switch (mode) {
        SendMode.interrupt => _controller.interruptAndSend(sendText, images: drafts),
        SendMode.steer => _controller.send(sendText, steer: true, images: drafts),
        _ => _controller.send(sendText, images: drafts),
      };
    } finally {
      _openingNew = false;
    }
    if (ok) {
      Feel.cue(Cue.send);
    } else if (mounted) {
      _giveBack(typed, drafts, quote);
    }
  }

  /// 没发出去: the words, pictures and quote back into the composer (only
  /// where the person has not started on something new).
  void _giveBack(String text, List<DraftAttachment> drafts, String? quote) {
    if (quote != null && ref.read(composerQuoteProvider)[_draftKey] == null) {
      ref.read(composerQuoteProvider.notifier).set(_draftKey, quote);
    }
    if (_drafts.isEmpty && drafts.isNotEmpty) setState(() => _drafts = drafts);
    if (_input.text.isEmpty) {
      _input.value = TextEditingValue(
        text: text,
        selection: TextSelection.collapsed(offset: text.length),
      );
    }
    _saveDraft();
  }

  _SendIntent _intent() => (key: _draftKey, text: _input.text, drafts: _drafts);

  bool _matches(_SendIntent intent) =>
      mounted && intent.key == _draftKey && intent.text == _input.text && identical(intent.drafts, _drafts);

  void _dismissSendToolbar() {
    if (_sendToolbar != null) setState(() => _sendToolbar = null);
  }

  void _pickSendToolbarMode(SendMode mode) {
    final intent = _sendToolbar;
    if (intent == null) return;
    setState(() => _sendToolbar = null);
    if (!_matches(intent)) return;
    Feel.tick();
    unawaited(_send(mode));
  }

  /// Where a plain send goes while a turn runs: what the Host's
  /// 「AI 工作时发送」 says, queued without one. An agent that cannot be told
  /// mid-turn is stopped for it instead.
  SendMode _busyMode(AgentChatView view) => switch (ref.read(_busySendProvider)) {
    'steer' => view.steersWhileRunning ? SendMode.steer : SendMode.interrupt,
    _ => SendMode.queue,
  };

  static Set<SendMode> _sendModes(AgentChatView view) => {
    if (view.steersWhileRunning) SendMode.steer,
    SendMode.interrupt,
    if (view.queuesWhileRunning) SendMode.queue,
  };

  /// 「接着说」: what is said goes into the draft at the caret; null without dictation.
  VoidCallback? get _dictateMore => !_voice.available || _voice.active
      ? null
      : () {
          _dismissSendToolbar();
          Feel.tick();
          _focus.unfocus();
          unawaited(_voice.start());
        };

  /// Long-press on send: how this message should land while a turn runs, else 接着说.
  Future<void> _sendOptions() async {
    final view = ref.read(agentChatProvider);
    if (!view.running) return (_dictateMore ?? _send)();
    final intent = _intent();
    if (AppMotion.dynamicToolbar(context)) {
      setState(() => _sendToolbar = intent);
      return;
    }
    final mode = await showSendModeSheet(context, modes: _sendModes(view), onDictate: _dictateMore);
    if (mode != null && _matches(intent)) await _send(mode);
  }

  /// The composer's own keys: Esc closes the send-mode toolbar, mention picker,
  /// then the slash palette. Never intercepts active IME composition.
  KeyEventResult _composerKey(FocusNode node, KeyEvent event) {
    final composing = _input.value.composing;
    if (composing.isValid && !composing.isCollapsed) return KeyEventResult.ignored;
    if (event is KeyDownEvent && event.logicalKey == LogicalKeyboardKey.escape && _sendToolbar != null) {
      _dismissSendToolbar();
      return KeyEventResult.handled;
    }
    final view = ref.read(agentChatProvider);
    if (_hasPluginMentions(view.backendId)) {
      final mention = _mentions.handleKey(node, event);
      if (mention != KeyEventResult.ignored) return mention;
    }
    if (event is! KeyDownEvent || event.logicalKey != LogicalKeyboardKey.escape) return KeyEventResult.ignored;
    if (_palette(_commandsOf(view)) == null) return KeyEventResult.ignored;
    _dismissPalette();
    return KeyEventResult.handled;
  }

  void _setDraftEditor(bool open) {
    if (open && _voice.active) return;
    setState(() {
      _sendToolbar = null;
      _fullscreenDraft = open;
    });
    if (open) _focus.requestFocus();
  }

  // ---------------------------------------------------------------------------
  // 附件 (pictures go with the message; files into the session's folder on the Host)

  /// Whether this chat reads pictures as pictures: the open session says;
  /// before one, Claude, Codex and agy always do, another agent as its last
  /// session did. Where it does not, a picture goes as a file.
  bool _takesPictures(AgentChatView view) {
    if (view.started) return view.capabilities.images;
    return const {'claude', 'codex', 'acp:agy'}.contains(view.backendId) ||
        ref.read(agentChatDefaultsProvider(view.backendId)).images;
  }

  /// Pictures one message may carry here.
  int _maxPictures(AgentChatView view) =>
      min(maxAttachments, view.capabilities.imageLimits?.maxImagesPerMessage ?? maxAttachments);

  Future<void> _attach() async {
    final key = _draftKey;
    final view = ref.read(agentChatProvider);
    final choice = await showPlusPanel(
      context,
      contextUse: (
        fraction: view.contextFraction,
        used: view.transcript.contextUsed,
        window: view.transcript.contextMax,
      ),
      dsh: false,
      backend: view.backendId,
    );
    if (choice is ContextChoice && mounted && key == _draftKey) return showAgentUsageSheet(context);
    if (choice is NativeToolChoice && mounted && key == _draftKey) {
      return runNativeAction(
        context,
        ref,
        choice.action,
        scope: DshGoScope(sessionId: _extSessionIdOf(view), backend: view.backendId),
        composer: _nativeHost,
      );
    }
    if (choice is! AttachChoice || !mounted || key != _draftKey) return;
    final room = maxAttachments - _drafts.length;
    if (room <= 0) {
      _toast(appL10n.chatAttachmentLimit(maxAttachments));
      return;
    }
    final picker = ref.read(attachmentPickerProvider);
    final PickedAttachments picked;
    try {
      picked = switch (choice.source) {
        AttachSource.gallery => PickedAttachments(await picker.pickImages(limit: room)),
        AttachSource.camera => PickedAttachments([?await picker.takePhoto()]),
        AttachSource.files => await picker.pickFiles(limit: room, heldBytes: totalAttachmentBytes(_drafts)),
      };
    } on PlatformException catch (e) {
      if (!mounted) return;
      _toast(
        e.code.contains('denied') || e.code.contains('permission')
            ? appL10n.chatAttachmentPermission
            : chatErrorText(e, action: appL10n.chatOpenAttachmentFailed),
      );
      return;
    } catch (e) {
      if (mounted) _toast(chatErrorText(e, action: appL10n.chatReadFailed));
      return;
    }
    if (mounted && key == _draftKey) _addDrafts(picked.attachments, problem: picked.problem);
  }

  /// An image from the keyboard (screenshot, sticker): into the tray, not sent.
  void _pasteContent(KeyboardInsertedContent content) {
    final picture = keyboardPicture(content);
    if (picture == null) return _toast(appL10n.chatReadImageFailed);
    _addDrafts([picture]);
  }

  Future<bool> _pasteDesktop() async {
    final key = _draftKey;
    final picked = await readDesktopClipboardAttachments(
      ref.read(desktopClipboardProvider),
      limit: maxAttachments - _drafts.length,
      heldBytes: totalAttachmentBytes(_drafts),
    );
    if (picked == null) return false;
    if (!mounted || key != _draftKey) return true;
    if (picked.attachments.isNotEmpty) Feel.tick();
    _addDrafts(picked.attachments, problem: picked.problem);
    return true;
  }

  Future<void> _dropFiles(List<String> paths) async {
    if (paths.isEmpty) return;
    final key = _draftKey;
    final picked = await readAttachmentFilePaths(
      paths,
      limit: maxAttachments - _drafts.length,
      heldBytes: totalAttachmentBytes(_drafts),
    );
    if (!mounted || key != _draftKey) return;
    if (picked.attachments.isNotEmpty) Feel.tick();
    _addDrafts(picked.attachments, problem: picked.problem);
  }

  /// As DSH's: what fits goes into the tray, the first problem is said.
  void _addDrafts(List<DraftAttachment> picked, {String? problem}) {
    final view = ref.read(agentChatProvider);
    final asPictures = _takesPictures(view);
    var pictureRoom = _maxPictures(view) - _drafts.where((d) => d.isImage).length;
    final wanted = <DraftAttachment>[];
    for (final draft in picked) {
      if (!draft.isImage) {
        wanted.add(draft);
      } else if (!asPictures) {
        // Read by path like any other file.
        wanted.add(DraftAttachment(name: draft.name, bytes: draft.bytes));
      } else if (pictureRoom-- > 0) {
        wanted.add(draft);
      } else {
        problem ??= appL10n.chatAttachmentLimit(_maxPictures(view));
      }
    }
    final (:ok, problem: said) = admitDrafts(_drafts, wanted, problem: problem);
    if (ok.isNotEmpty) {
      setState(() {
        _drafts = [..._drafts, ...ok];
        _sendToolbar = null;
      });
      _saveDraft();
    }
    if (said != null) _toast(said);
  }

  void _removeDraft(DraftAttachment a) {
    setState(() {
      _drafts = [
        for (final d in _drafts)
          if (d.id != a.id) d,
      ];
      _sendToolbar = null;
    });
    _saveDraft();
  }

  void _toast(String message) {
    ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(content: Text(message)));
  }

  /// 「引用」 on a message: the passage above the composer.
  Future<void> _secondLook(String backend) async {
    final ask = await showSecondLookSheet(context, self: backend);
    if (ask != null) await ref.read(agentChatProvider.notifier).send(ask);
  }

  void _quote(String passage) {
    ref.read(composerQuoteProvider.notifier).set(_draftKey, passage);
    _focus.requestFocus();
  }

  // ---------------------------------------------------------------------------
  // 斜杠指令

  /// The agent's name, as the Host lists it.
  String _label(String backendId) =>
      ref.read(agentBackendsProvider).value?.backends.where((b) => b.id == backendId).firstOrNull?.label ?? backendId;

  /// The palette ([agentSlashCommands]): the App's rows, then the agent's own.
  /// While no session is running (a new chat, or one asleep) the agent's own
  /// are the ones its last session listed; picking one starts the session
  /// with it, and the agent reads it as it would any typed command.
  List<SlashCommand> _commandsOf(AgentChatView view) {
    final caps = view.capabilities;
    final shown = caps.commands.isNotEmpty
        ? view
        : view.withCapabilities(caps.copyWith(commands: ref.read(agentChatDefaultsProvider(view.backendId)).commands));
    final base = agentSlashCommands(
      context.l10n,
      shown,
      agent: _label(view.backendId),
      channels: agentHasChannels(_backendInfo(view.backendId)),
    );
    if (ref.read(nativeBridgeProvider) == null) return base;
    final plugins = ref.read(nativeSlashCommandsProvider(view.backendId));
    if (plugins.isEmpty) return base;
    final seen = {for (final c in base) c.name.toLowerCase()};
    final group = context.l10n.plugslotsChatEntry;
    return [
      ...base,
      for (final c in plugins)
        if (agentSlashAction(c.name) == null && seen.add(c.name.toLowerCase()))
          SlashCommand(
            name: c.name,
            label: c.label,
            description: c.description,
            hint: c.hint,
            kind: c.kind,
            acceptsAttachments: c.acceptsAttachments,
            group: c.group ?? group,
            nativeCommand: c.nativeCommand,
            pluginTitle: c.pluginTitle,
          ),
    ];
  }

  static IconData _slashIconOf(SlashCommand command) =>
      command.kind == SlashCommandKind.plugin ? (command.nativeCommand?.icon ?? AppIcons.plugin) : agentSlashIcon(command);

  AgentBackendInfo? _backendInfo(String backendId) =>
      ref.read(agentBackendsProvider).value?.backends.where((b) => b.id == backendId).firstOrNull;

  /// Whether `/login` runs the agent's own sign-in in the session; else it
  /// opens the sign-in page. Before a session opens, the Host's list says.
  bool _signsInInSession(AgentChatView view) =>
      view.capabilities.login ||
      (view.session == null &&
          (ref
                  .read(agentBackendsProvider)
                  .value
                  ?.backends
                  .where((b) => b.id == view.backendId)
                  .firstOrNull
                  ?.loginInSession ??
              false));

  /// One of the App's rows (or an agent command that needs a screen).
  void _runOwn(String name) {
    final view = ref.read(agentChatProvider);
    final backend = view.backendId;
    void push(Route<void> route) => unawaited(Navigator.of(context).push(route));
    switch (agentSlashAction(name)) {
      case AgentSlashAction.login when _signsInInSession(view):
        unawaited(_controller.send('/login'));
      case AgentSlashAction.login:
        push(AgentSignInPage.route(backend));
      case AgentSlashAction.channel:
        unawaited(showAgentChannelSheet(context, ref, backend));
      case AgentSlashAction.model:
        unawaited(showAgentModelSheet(context));
      case AgentSlashAction.mode:
        unawaited(showAgentModeSheet(context));
      case AgentSlashAction.usage:
        unawaited(showAgentUsageSheet(context));
      case AgentSlashAction.goal:
        unawaited(editAgentGoal(context, ref));
      case AgentSlashAction.compact:
        unawaited(_controller.compact());
      case AgentSlashAction.init:
        unawaited(_controller.init());
      case AgentSlashAction.details:
        openAgentDetail(context);
      case AgentSlashAction.subagents:
        openAgentDetail(context, pane: AgentConversationPanel.subagents);
      case AgentSlashAction.history:
        unawaited(showAgentHistorySheet(context, label: _label(backend)));
      case AgentSlashAction.settings:
        push(AgentSettingsPage.route(backend));
      case AgentSlashAction.mcp:
        push(AgentInventoryPage.route(backend, AgentInventoryPart.mcp));
      case AgentSlashAction.terminal:
        final view = ref.read(agentChatProvider);
        unawaited(openTerminal(context, ref, cwd: view.transcript.cwd ?? view.session?.cwd));
      case AgentSlashAction.newChat || null:
        unawaited(_controller.newChat());
    }
  }

  PaletteContent? _palette(List<SlashCommand> commands) => _dismissedSlash != null
      ? null
      : PaletteContent.of(
          commands,
          _input.text,
          caret: _input.selection.isCollapsed ? _input.selection.extentOffset : -1,
        );

  void _pick(SlashCommand command) {
    Feel.tick();
    if (command.kind == SlashCommandKind.app) {
      _input.clear();
      _runOwn(command.name);
      return;
    }
    if (command.kind == SlashCommandKind.plugin) {
      if (command.takesInput) {
        final text = '/${command.name} ';
        _input.value = TextEditingValue(
          text: text,
          selection: TextSelection.collapsed(offset: text.length),
        );
        _focus.requestFocus();
        return;
      }
      final native = command.nativeCommand;
      if (native == null) return;
      final view = ref.read(agentChatProvider);
      _input.clear();
      unawaited(
        runNativeSlashCommand(
          context,
          ref,
          native,
          args: '',
          sessionId: _extSessionIdOf(view),
          backend: view.backendId,
          composer: _nativeHost,
        ),
      );
      return;
    }
    if (command.takesInput) {
      final text = '/${command.name} ';
      _input.value = TextEditingValue(
        text: text,
        selection: TextSelection.collapsed(offset: text.length),
      );
      _focus.requestFocus();
      return;
    }
    _input.clear();
    unawaited(_controller.send('/${command.name}'));
  }

  bool _openLane(String callId) {
    if (ref.read(agentChatProvider).transcript.lanes[callId] == null) return false;
    unawaited(Navigator.of(context).push(AgentLanePage.route(callId)));
    return true;
  }

  /// The strip and a turn's footnote: where the turn's steps are (DSH's open
  /// the turn's trajectory).
  void _openProgress() => openAgentDetail(context, pane: AgentConversationPanel.progress);

  /// How the reply feels while this page is in front, as on DSH's chat: its
  /// words and tools, the turn ending, an approval or a question knocking.
  void _listenFeel() {
    bool inFront() => ModalRoute.isCurrentOf(context) ?? true;
    ref.listen(agentChatProvider.select((v) => v.running), (previous, running) {
      if (running) _spoken = null;
      if (running || previous != true) return;
      _dismissSendToolbar();
      final last = ref.read(agentChatProvider).turns.lastOrNull;
      final end = turnEndOf(last);
      _spoken = switch (end) {
        AlertKind.stopped => context.l10n.commonStopped,
        AlertKind.done => context.l10n.chatTurnCompleted,
        _ => context.l10n.chatTurnError,
      };
      if (inFront()) feelTurnEnd(end, last?.duration);
    });
    ref.listen(agentChatProvider.select((v) => v.approvals.lastOrNull?.eventId), (previous, next) {
      if (next != null && next != previous && inFront()) AlertKind.approval.feel();
    });
    ref.listen(agentChatProvider.select((v) => v.questions.lastOrNull?.eventId), (previous, next) {
      if (next != null && next != previous && inFront()) AlertKind.question.feel();
    });
    ref.listen(agentChatProvider.select((v) => streamingReplyText(v.items)), (previous, next) {
      if (next == null) return _texture.reset();
      final beat = _texture.next(next);
      if (beat != null && inFront()) Feel.stream(beat);
    });
    ref.listen(agentChatProvider.select((v) => toolBeats(v.items)), (previous, next) {
      if (previous == null || !ref.read(agentChatProvider).running || !inFront()) return;
      feelToolBeats(previous, next);
    });
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final view = ref.watch(agentChatProvider);
    ref.listen(agentDraftProvider, (_, text) => _takeDraft(text));
    ref.listen(agentChatProvider.select((v) => (v.backendId, v.conversationKey, v.conversation)), _onConversation);
    ref.listen(agentChatProvider.select((v) => (v.backendId, v.sessionId)), (_, _) {
      _syncOpenedSession(ref.read(agentChatProvider));
    });
    ref.listen(composerInsertProvider, (_, next) {
      if (next != null) _takeComposerInsert();
    });
    ref.listen(activeHostProvider, (_, _) {
      final view = ref.read(agentChatProvider);
      _switchDraft(_keyOf(view.backendId, view.conversationKey));
    });
    _listenFeel();
    final connection = ref.watch(agentBackendsConnectionProvider);
    final host = ref.watch(activeHostProvider);
    final label = ref.watch(
      agentBackendsProvider.select(
        (s) => s.value?.backends.where((b) => b.id == view.backendId).firstOrNull?.label ?? view.backendId,
      ),
    );
    final controller = _controller;
    // As short as DSH's own: the pill has room for a few words beside the
    // title, and the agent's name is what tells this chat apart.
    final started = view.started || view.saved != null || view.items.isNotEmpty;
    final connected = view.connected && connection != null;
    final viewport = ChatViewport.of(context);
    final narrow = viewport.narrow;
    // DSH's rule for the model at the composer's foot: a phone held upright.
    final composerOpens = viewport.composerOpens;
    final approval = view.approvals.firstOrNull;
    final question = view.questions.firstOrNull;
    // As DSH's header: what waits on you, else how the turn went, read out.
    final spoken = approval != null
        ? approvalText(approval)
        : question != null
        ? questionText(question)
        : _spoken;
    // What is starting: an asleep conversation's agent again, a new chat's, or
    // a conversation of which nothing is here yet. Asking the Host whether a
    // conversation runs there, with its rows already on screen, says nothing.
    final starting = !view.opening
        ? null
        : view.waking
        ? l10n.agentWaking
        : view.saved == null
        ? l10n.chatStarting
        : view.loading
        ? l10n.agentOpeningSession
        : null;
    final status = !view.connected
        ? HeaderStatus(StatusTone.warn, l10n.chatReconnecting)
        : starting != null
        ? HeaderStatus(StatusTone.busy, starting)
        // No process on the Host: the next message starts its agent again.
        : view.session == null && view.saved != null
        ? HeaderStatus(StatusTone.idle, l10n.agentAsleep)
        : view.stopping
        ? HeaderStatus(StatusTone.busy, l10n.commonStopping)
        : approval != null || question != null
        ? HeaderStatus(
            StatusTone.warn,
            approval != null ? l10n.commonWaitingApproval : l10n.commonWaitingAnswer,
            spoken: spoken,
          )
        : view.running
        ? HeaderStatus(StatusTone.busy, l10n.agentBackendRunning, spoken: spoken)
        : HeaderStatus(StatusTone.ok, label, spoken: spoken);
    // As DSH's: the Host's name off this phone, live background work, and on
    // a phone the folder the conversation runs in.
    final liveTasks = view.transcript.tasks.where((t) => t.background && t.live).length;
    // A channel in place of the official sign-in is worth knowing at a glance.
    final channel = ref.watch(
      agentBackendsProvider.select(
        (s) => s.value?.backends.where((b) => b.id == view.backendId).firstOrNull?.activeChannel?.name,
      ),
    );
    final headerDetails = [
      if (!host.isLocal) hostLabel(host.kind, ref.watch(hostNameProvider(host))),
      ?channel,
      if (liveTasks > 0) l10n.chatHeaderJobs(liveTasks),
      if (narrow && started) ?folderLabel(view.cwd),
    ];
    // A phone on its side typing: the header and the bars step aside.
    final typing = ChatChrome.typingOf(context);
    final headerHeight = ChatChrome.headerHeightOf(context, typing: typing);
    final empty = view.items.isEmpty && view.pending == null;
    // A conversation whose log is on its way is not a new chat: the place
    // waits for it, as DSH's list does while a session loads.
    final awaited = empty && (view.loading || view.saved != null);
    ref.watch(agentChatDefaultsProvider(view.backendId).select((defaults) => defaults.commands));
    ref.watch(_busySendProvider);
    final extSessionId = _extSessionIdOf(view);
    final hasBridge = ref.watch(nativeBridgeProvider) != null;
    if (hasBridge) {
      ref.listen(nativeContributionsProvider.select((c) => c.rev), (_, rev) {
        if (rev != null && rev.isNotEmpty) _syncOpenedSession(ref.read(agentChatProvider));
      });
    }
    final hasPluginMentions = hasBridge && ref.watch(nativeComposerMentionsProvider(view.backendId)).isNotEmpty;
    if (hasBridge) ref.watch(nativeSlashCommandsProvider(view.backendId));
    final commands = _commandsOf(view);
    final palette = _fullscreenDraft || !connected ? null : _palette(commands);
    final activity = _activityOf(view);
    final fraction = view.contextFraction;
    final quote = ref.watch(composerQuoteProvider.select((quotes) => quotes[_draftKey]));
    // Mirrors _send: pictures and a quote stay a message while a question waits.
    final answerInComposer = _composerQuestion(view) != null && _drafts.isEmpty && quote == null;
    final toolbarOpen = _sendToolbar != null && connected && view.running && AppMotion.dynamicToolbar(context);
    // Permission mode stays accessible above the composer (or beside the run strip)
    // even in default/auto mode so users can always inspect or switch it.
    final modes = ref.watch(agentChatControlsProvider).view;
    final hasModeEntry = agentShowsMode(modes);
    final modeBesideStrip = activity != null && !typing && hasModeEntry;

    final scaffold = Scaffold(
      backgroundColor: Colors.transparent,
      resizeToAvoidBottomInset: true,
      // The pet stands over the page on the capsules above the composer
      // (they report themselves with PetPerch). It follows no conversation
      // here: what it reads from one is DSH's.
      body: NativeComposerScope(
        host: _nativeHost,
        ref: ref,
        child: PetStage(
          aside: typing,
          child: ChatChrome(
            edges: _edges,
            veiled: !empty,
            aside: typing,
            body: awaited
                ? _ConversationLoading(top: headerHeight, loading: view.loading)
                : empty
                ? Padding(
                    padding: EdgeInsets.only(top: headerHeight, bottom: ChatLayout.overlap),
                    child: AgentEmptyState(
                      backendId: view.backendId,
                      label: label,
                      opening: view.opening,
                      sessionId: extSessionId,
                      onSuggestion: _suggest,
                    ),
                  )
                : ChatTextScale(
                    // Keyed by conversation: opening another one fades it in.
                    child: FluidFadeIn(
                      key: ValueKey(_conversation),
                      child: NotificationListener<ScrollMetricsNotification>(
                        onNotification: (n) => _onListScroll(n.depth, n.metrics),
                        child: NotificationListener<ScrollNotification>(
                          onNotification: (n) => _onListScroll(n.depth, n.metrics),
                          child: AgentChatList(
                            items: view.items,
                            turns: view.turns,
                            running: view.running,
                            transcript: view.transcript,
                            approvals: view.approvals,
                            questions: view.questions,
                            pending: view.pending,
                            sessionId: extSessionId,
                            backend: view.backendId,
                            onRespond: controller.respond,
                            onAllowAlways: controller.allowAlways,
                            onAllowForSession: controller.allowForSession,
                            onAnswer: controller.answer,
                            onDismissQuestion: controller.dismissQuestion,
                            onOpenSubagent: _openLane,
                            onQuote: _quote,
                            onSecondLook: ref.watch(secondLookProvider(view.backendId)).isEmpty
                                ? null
                                : () => unawaited(_secondLook(view.backendId)),
                            onOpenTurn: _openProgress,
                            toTop: _toTop,
                            // Under the header and the composer, as DSH's list.
                            topPadding: headerHeight,
                            bottomPadding: ChatLayout.overlap,
                          ),
                        ),
                      ),
                    ),
                  ),
            header: ChatHeader(
              scrolledUnder: empty ? null : _edges.scrolledUnder,
              title: view.title?.isNotEmpty == true ? view.title! : l10n.commonNewChat,
              status: status,
              detail: headerDetails.isEmpty ? null : headerDetails.join(' · '),
              onOpenDrawer: widget.onOpenDrawer,
              back: widget.back,
              onNewChat: started
                  ? () {
                      Feel.tick();
                      unawaited(controller.newChat());
                    }
                  : null,
              // The title opens the conversation's details, as DSH's does
              // (on a wide window it folds and unfolds the panel beside us).
              onTitleTap: () => openAgentDetail(context, toggle: true),
              // As DSH: on a phone a started conversation's title needs the
              // room, and the model moves to the composer's foot. A new chat's
              // title is only 「新对话」: the model it will start on sits here,
              // once there is a Host to send to.
              trailing: narrow && (started || !connected) ? null : const AgentModelChip(),
              dshSession: false,
              sessionId: extSessionId,
              backend: view.backendId,
            ),
            palette: ListenableBuilder(
              listenable: _mentions,
              builder: (context, _) {
                final mention = connected && !_fullscreenDraft && hasPluginMentions && _mentions.isOpen;
                final activePalette = mention ? null : palette;
                return PopScope<Object?>(
                  canPop: !_fullscreenDraft && !mention && activePalette == null && !toolbarOpen,
                  onPopInvokedWithResult: (didPop, _) {
                    if (didPop) return;
                    if (_fullscreenDraft) {
                      _setDraftEditor(false);
                    } else if (toolbarOpen) {
                      _dismissSendToolbar();
                    } else if (mention) {
                      _mentions.dismiss();
                    } else {
                      _dismissPalette();
                    }
                  },
                  child: PaletteSwitcher(
                    active: mention || activePalette != null,
                    child: mention
                        ? MentionPicker(key: const ValueKey('mention'), controller: _mentions)
                        : activePalette == null
                        ? const SizedBox(key: ValueKey('none'), width: double.infinity)
                        : TextFieldTapRegion(
                            key: ValueKey(activePalette is PaletteHint),
                            groupId: _composerGroup,
                            onTapOutside: (_) => _dismissPalette(),
                            child: SlashPalette(content: activePalette, onPick: _pick, iconOf: _slashIconOf),
                          ),
                  ),
                );
              },
            ),
            composer: [
              // Banners are capsules too: the pet stands on the topmost one
              // (an empty slot is 0 high).
              PetPerch(
                kind: PerchKind.banner,
                child: SmoothSize(
                  duration: AppMotion.of(context, AppMotion.standard),
                  curve: AppMotion.std,
                  alignment: Alignment.bottomCenter,
                  child: view.error == null
                      ? const SizedBox(width: double.infinity)
                      : Padding(
                          padding: const EdgeInsets.only(bottom: 8),
                          child: ErrorBanner(
                            message: view.error!,
                            onDismiss: controller.dismissError,
                            action: view.retryable
                                ? (label: l10n.commonRetry, onPressed: () => unawaited(controller.retry()))
                                : null,
                          ),
                        ),
                ),
              ),
              // Always show the compact permission entry above the composer when idle
              // (calm on default, highlighted with quick-reset on bypass).
              SmoothSize(
                duration: AppMotion.of(context, AppMotion.standard),
                curve: AppMotion.std,
                alignment: Alignment.bottomLeft,
                child: activity == null && !typing && !awaited && hasModeEntry
                    ? Padding(
                        padding: const EdgeInsets.only(bottom: 8),
                        child: Align(
                          alignment: Alignment.centerLeft,
                          child: PetPerch(
                            kind: PerchKind.banner,
                            child: AgentModeCapsule(view: modes),
                          ),
                        ),
                      )
                    : const SizedBox(width: double.infinity),
              ),
              // The messages waiting for the turn, then the bars as DSH's
              // deck: the todo list, the goal, tasks, compaction, limits and
              // the run strip. They fold away while a phone on its side types.
              DockAside(
                aside: typing,
                child: BackdropGroup(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      AgentQueuedSlot(view: view),
                      AgentDocks(
                        view: view,
                        strip: ActivityStripRise(
                          activity: activity,
                          // As DSH's: the slowest beat while it waits on you, else an even one.
                          speedLevel: activity == null || activity.waiting || activity.kind == ActivityKind.stopping
                              ? 0
                              : 1,
                          onTap: _openProgress,
                          // The todo bar shows it, unless it is folded behind the strip.
                          todoProgress: ref.watch(dockFoldedProvider),
                          operatingSystem: ref.watch(operatingSystemProvider),
                        ),
                        // The mode stays a tap away beside the strip, as DSH's 「完全权限」 does.
                        accessory: modeBesideStrip ? AgentModeStripChip(view: modes) : null,
                      ),
                      _AgentNativeComposerBar(
                        sessionId: extSessionId,
                        backend: view.backendId,
                        visible: !view.running && !awaited,
                      ),
                    ],
                  ),
                ),
              ),
              PetCover(
                active: toolbarOpen,
                child: ExpandableToolbar(
                  expanded: toolbarOpen,
                  expandUpward: true,
                  gap: 8,
                  tapGroupId: _composerGroup,
                  decoratePanel: false,
                  deferEscapeToFocus: _focus,
                  onDismiss: _dismissSendToolbar,
                  panel: SendModeToolbar(onPick: _pickSendToolbarMode, modes: _sendModes(view), onDictate: _dictateMore),
                  bar: Composer(
                    key: ValueKey(_draftKey),
                    fullscreen: _fullscreenDraft,
                    onFullscreenChanged: _setDraftEditor,
                    controller: _input,
                    focusNode: _focus,
                    groupId: _composerGroup,
                    hardwareEnterSends: ref.watch(settingsProvider.select((s) => s.hardwareEnterSends)),
                    // The send sound plays from _send, once the message has gone.
                    sendSound: false,
                    connected: connected,
                    running: view.running,
                    stopping: view.stopping,
                    busy: view.opening || view.pending != null,
                    // The tool row and the strip already say an approval waits:
                    // the hint stays the plain one.
                    waiting: approval != null || question != null,
                    modeLabel: question == null
                        ? null
                        : answerInComposer
                        ? l10n.chatAnswerMode
                        : view.queuesWhileRunning
                        ? l10n.chatMessageMode
                        : null,
                    waitHint: approval != null
                        ? null
                        : answerInComposer
                        ? l10n.chatAnswerHint
                        : question != null
                        ? l10n.commonWaitingAnswer
                        : null,
                    runningHint: switch (_busyMode(view)) {
                      SendMode.steer => null,
                      SendMode.interrupt => l10n.agentRunningHintInterrupt,
                      _ when view.queuesWhileRunning => l10n.agentRunningHintQueue,
                      _ => isDesktop ? l10n.desktopAgentRunningHintBusy : l10n.agentRunningHintBusy,
                    },
                    placeholder: l10n.agentBackendPlaceholder(label),
                    // The page's context: Scaffold drops the keyboard inset below.
                    maxLines: Composer.linesFor(context),
                    onSend: () => unawaited(_send()),
                    onSendOptions: _sendOptions,
                    onStop: () => unawaited(controller.stop()),
                    voice: _voice,
                    onKeyEvent: _composerKey,
                    onContentInserted: connected ? _pasteContent : null,
                    onDesktopPaste: isDesktop && connected ? _pasteDesktop : null,
                    hasDesktopClipboardAttachment:
                        isDesktop && connected ? () => ref.read(desktopClipboardProvider).hasAttachment() : null,
                    hasAttachments: _drafts.isNotEmpty,
                    leading: TextFieldTapRegion(
                      groupId: _composerGroup,
                      child: AttachButton(
                        onPressed: connected ? _attach : null,
                        onExpand: view.opening ? null : () => _setDraftEditor(true),
                        contextFraction: fraction,
                      ),
                    ),
                    keyboardInset: MediaQuery.viewInsetsOf(context).bottom,
                    footer: composerOpens ? const AgentComposerModelPill() : null,
                    tray: ComposerTrayStack.maybe(
                      quote: switch (quote) {
                        final quote? => QuoteChip(
                          quote: quote,
                          onRemove: () {
                            _dismissSendToolbar();
                            ref.read(composerQuoteProvider.notifier).clear(_draftKey);
                          },
                        ),
                        null => null,
                      },
                      attachments: _drafts.isEmpty ? null : ComposerTray(items: _drafts, onRemove: _removeDraft),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );

    final droppable = DesktopDropOverlay(
      enabled: connected,
      onDrop: (paths) => unawaited(_dropFiles(paths)),
      child: scaffold,
    );

    // 「分享」 in here shares this conversation, not the DSH chat behind it.
    return AgentShareScope(
      title: view.title?.isNotEmpty == true ? view.title! : label,
      items: view.items,
      turns: view.turns,
      model: view.model,
      child: _toTop == null ? droppable : PrimaryScrollController(controller: _toTop, child: droppable),
    );
  }
}

/// External-agent composer host lent to plugin controls, capsules, and message menus.
class _AgentComposerHost implements NativeAttachmentComposerHost, NativeBackendComposerHost {
  _AgentComposerHost(this._state);

  final _AgentChatScreenState _state;

  @override
  String? get sessionId => _AgentChatScreenState._extSessionIdOf(_state.ref.read(agentChatProvider));

  @override
  String get backend => _state.ref.read(agentChatProvider).backendId;

  @override
  Object get draftOwner => _state._draftScope;

  @override
  String get draft => _state._input.text;

  @override
  void insert(String text) => _state._insertText(text);

  @override
  void attach(List<DraftAttachment> drafts) => _state._addDrafts(drafts);

  @override
  String? replyMessageId(Object item) => item is AssistantChatItem ? item.id : null;

  @override
  String? userMessageId(Object item) => item is UserChatItem ? (item.requestId ?? 'u${item.seq}') : null;

  @override
  BuildContext? get context => _state.mounted ? _state.context : null;
}

/// Backend-aware native plugin bar (`composer.strip` + `composer.actions`) for
/// external-agent chats. Silently renders nothing when no host bridge exists
/// (pure `agent-host` mode), never triggering a `dsh web` cold start.
class _AgentNativeComposerBar extends ConsumerStatefulWidget {
  const _AgentNativeComposerBar({required this.sessionId, required this.backend, required this.visible});

  final String? sessionId;
  final String backend;
  final bool visible;

  @override
  ConsumerState<_AgentNativeComposerBar> createState() => _AgentNativeComposerBarState();
}

class _AgentNativeComposerBarState extends ConsumerState<_AgentNativeComposerBar> {
  @override
  void didUpdateWidget(_AgentNativeComposerBar oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!oldWidget.visible && widget.visible && ref.read(nativeBridgeProvider) != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && ref.read(nativeBridgeProvider) != null) rereadNativeContributions(ref);
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    if (ref.watch(nativeBridgeProvider) == null) return const SizedBox.shrink();
    ref.listen(nativePluginsSyncProvider, (_, _) {});
    return NativeCapabilityScope(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _AgentComposerStripSlot(sessionId: widget.sessionId, backend: widget.backend, visible: widget.visible),
          _AgentComposerCapsuleBar(sessionId: widget.sessionId, backend: widget.backend, visible: widget.visible),
        ],
      ),
    );
  }
}

class _AgentComposerStripSlot extends ConsumerStatefulWidget {
  const _AgentComposerStripSlot({required this.sessionId, required this.backend, required this.visible});

  final String? sessionId;
  final String backend;
  final bool visible;

  @override
  ConsumerState<_AgentComposerStripSlot> createState() => _AgentComposerStripSlotState();
}

class _AgentComposerStripSlotState extends ConsumerState<_AgentComposerStripSlot> with WidgetsBindingObserver {
  Timer? _turn;
  int _index = 0;
  int _readyCount = 0;
  bool _tickerEnabled = true;
  bool _routeCurrent = true;
  ({NativeStrip strip, String text, String? icon, String? tone})? _last;

  bool get _canRotate {
    final lifecycle = WidgetsBinding.instance.lifecycleState;
    return widget.visible &&
        _tickerEnabled &&
        _routeCurrent &&
        (lifecycle == null || lifecycle == AppLifecycleState.resumed);
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _tickerEnabled = TickerMode.valuesOf(context).enabled;
    _routeCurrent = ModalRoute.of(context)?.isCurrent ?? true;
    _schedule(_readyCount);
  }

  @override
  void didUpdateWidget(_AgentComposerStripSlot oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.visible != widget.visible) _schedule(_readyCount);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) => _schedule(_readyCount);

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _turn?.cancel();
    super.dispose();
  }

  void _schedule(int count) {
    _readyCount = count;
    if (count < 2 || !_canRotate) {
      _turn?.cancel();
      _turn = null;
      return;
    }
    _turn ??= Timer.periodic(StripMetrics.turn, (_) {
      if (mounted) setState(() => _index++);
    });
  }

  void _tap(NativeStrip strip) {
    final plugin = ref.read(nativeContributionsProvider).plugin(strip.package);
    final panel = plugin?.panels.where((p) => p.id == strip.panel).firstOrNull;
    if (panel != null) {
      unawaited(openNativePanel(context, panel, sessionId: widget.sessionId, backend: widget.backend));
    } else if (strip.tappable) {
      unawaited(
        runNativeTap(
          context,
          ref,
          package: strip.package,
          surface: NativeSurface.composerStrip,
          id: strip.id,
          scope: DshGoScope(sessionId: widget.sessionId, backend: widget.backend),
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final strips = ref.watch(nativeStripsForBackendProvider(widget.backend)).take(StripMetrics.live).toList();
    final scope = DshGoScope(sessionId: widget.sessionId, backend: widget.backend);
    final ready = <({NativeStrip strip, String text, String? icon, String? tone})>[];
    for (final strip in strips) {
      final state = ref.watch(
        nativeSurfaceProvider(
          NativeSurfaceKey(
            package: strip.package,
            surface: NativeSurface.composerStrip,
            id: strip.id,
            scope: scope,
            live: strip.live,
          ),
        ),
      );
      final line = nativeStripLine(strip, state);
      if (line.text.isNotEmpty) ready.add((strip: strip, text: line.text, icon: line.icon, tone: line.tone));
    }
    _schedule(ready.length);
    final shown = ready.isEmpty ? null : ready[_index % ready.length];
    if (shown != null) _last = shown;
    final last = _last;
    Widget? strip;
    if (last != null) {
      final package = last.strip.package;
      final plugin = ref.watch(nativeContributionsProvider.select((c) => c.plugin(package)));
      final bundle = ref.watch(
        installedPluginsProvider.select((s) => s.value?.where((b) => b.name == package).firstOrNull),
      );
      final opens = plugin?.panels.any((p) => p.id == last.strip.panel) ?? false;
      strip = Padding(
        padding: const EdgeInsets.only(bottom: StripMetrics.below),
        child: PetPerch(
          kind: PerchKind.plugin,
          active: widget.visible && shown != null,
          child: AnimatedSwitcher(
            duration: AppMotion.of(context, AppMotion.standard),
            child: ComposerStrip(
              key: ValueKey('${last.strip.package}#${last.strip.id}'),
              package: package,
              title: ref.watch(nativePluginTitleProvider(package)),
              icon: last.icon ?? plugin?.icon,
              avatar: bundle?.meta?.icon,
              tone: last.tone,
              text: last.text,
              onTap: opens || last.strip.tappable ? () => _tap(last.strip) : null,
            ),
          ),
        ),
      );
    }
    return RiseReveal(
      open: widget.visible && shown != null,
      child: strip ?? const SizedBox(width: double.infinity),
    );
  }
}

class _AgentComposerCapsuleBar extends ConsumerStatefulWidget {
  const _AgentComposerCapsuleBar({required this.sessionId, required this.backend, required this.visible});

  final String? sessionId;
  final String backend;
  final bool visible;

  @override
  ConsumerState<_AgentComposerCapsuleBar> createState() => _AgentComposerCapsuleBarState();
}

class _AgentComposerCapsuleBarState extends ConsumerState<_AgentComposerCapsuleBar> {
  List<CapsuleItem> _last = const [];

  @override
  Widget build(BuildContext context) {
    final quick = ref.watch(uiOverridesProvider.select((o) => o.config.quickActions)) ?? const <UiQuickAction>[];
    final plugins = ref.watch(nativeComposerActionsForBackendProvider(widget.backend));
    final scope = DshGoScope(sessionId: widget.sessionId, backend: widget.backend);
    final items = <CapsuleItem>[];
    for (final (i, q) in quick.indexed) {
      if (q.action is UiCommandAction) continue;
      if (items.length >= NativeLimits.capsulesTotal) break;
      items.add(CapsuleItem(id: 'ui:$i', label: q.label, onTap: () => unawaited(runUiAction(context, ref, q.action))));
    }
    for (final a in plugins) {
      if (items.length >= NativeLimits.capsulesTotal) break;
      items.add(
        CapsuleItem(
          id: '${a.package}#${a.id}',
          label: a.label,
          icon: a.icon,
          source: ref.read(nativePluginTitleProvider(a.package)),
          busyKey: a.effects.isEmpty && a.panel == null
              ? nativeControlKey(a.package, a.surface, a.id, sessionId: widget.sessionId)
              : null,
          onTap: () => unawaited(runNativeAction(context, ref, a, scope: scope)),
        ),
      );
    }
    final open = widget.visible && items.isNotEmpty;
    if (open) _last = items;
    return RiseReveal(
      open: open,
      child: _last.isEmpty
          ? const SizedBox(width: double.infinity)
          : PetPerch(
              kind: PerchKind.plugin,
              active: open,
              child: ComposerCapsuleRow(items: _last),
            ),
    );
  }
}

/// A conversation opening with nothing of it kept on this phone: where its
/// rows will be, with the small ring DSH's list shows at its top while a
/// session loads ([loading]; without it, the open failed and the banner says
/// so). The ring waits a moment: an open that answers at once shows none.
class _ConversationLoading extends StatelessWidget {
  const _ConversationLoading({required this.top, required this.loading});

  /// The header's height, as the list's top padding.
  final double top;
  final bool loading;

  @override
  Widget build(BuildContext context) {
    final primary = Theme.of(context).colorScheme.primary;
    return Align(
      alignment: Alignment.topCenter,
      child: Padding(
        padding: EdgeInsets.only(top: top + AppSpace.sm),
        child: SizedBox(
          height: 48,
          child: Center(
            child: AnimatedSwitcher(
              duration: AppMotion.of(context, AppMotion.quick),
              child: !loading
                  ? const SizedBox.shrink(key: ValueKey('idle'))
                  : Semantics(
                      key: const ValueKey('loading'),
                      label: context.l10n.agentOpeningSession,
                      child: TweenAnimationBuilder<double>(
                        tween: Tween(begin: 0, end: 1),
                        duration: AppMotion.of(context, AppMotion.slow),
                        curve: const Interval(0.5, 1),
                        builder: (context, opacity, child) => Opacity(opacity: opacity, child: child),
                        child: AppMotion.fluid(context)
                            ? QuietArc(size: 16, color: primary)
                            : SizedBox.square(
                                dimension: 16,
                                child: CircularProgressIndicator(strokeWidth: 1.8, color: primary),
                              ),
                      ),
                    ),
            ),
          ),
        ),
      ),
    );
  }
}

/// What the agent is doing right now, for DSH's activity strip: waiting on
/// you > a running tool > the reply or reasoning streaming > compacting >
/// waiting for the first word.
RunActivity? _activityOf(AgentChatView view) {
  if (!view.running && view.transcript.compacting == null) return null;
  final trace = view.turns.where((t) => t.end == null).lastOrNull;
  final spans = trace?.spans ?? const <TraceSpan>[];
  final todos = view.transcript.todos;
  RunActivity make(
    ActivityKind kind,
    String title, {
    String detail = '',
    bool code = false,
    String? tool,
    DateTime? since,
  }) => RunActivity(
    kind: kind,
    title: title,
    detail: detail,
    detailIsCode: code,
    toolName: tool,
    since: since ?? trace?.start,
    todoDone: todos.where((t) => t.status == 'completed').length,
    todoTotal: todos.length,
    turnStart: trace?.start,
    narration: kind == ActivityKind.writing ? narrationOf(view.items) : null,
    firstStep: spans.where((s) => s.kind == TraceKind.model).length <= 1,
    toolsDone: spans.where((s) => s.kind == TraceKind.tool && !s.open).length,
  );
  if (view.stopping) return make(ActivityKind.stopping, appL10n.commonStopping);
  if (view.transcript.compacting != null) return make(ActivityKind.compaction, appL10n.activityCompacting);
  if (view.questions.isNotEmpty) {
    final question = view.questions.first.questions.firstOrNull?.question ?? '';
    return make(
      ActivityKind.question,
      appL10n.commonWaitingAnswer,
      detail: question.trim().replaceAll(RegExp(r'\s+'), ' '),
    );
  }
  if (view.approvals.isNotEmpty) {
    final request = view.approvals.first;
    final tool = view.items.whereType<ToolChatItem>().where((t) => t.callId == request.callId).lastOrNull;
    final detail = tool == null
        ? request.toolName
        : '${toolVerb(tool, ToolView.of(tool))} ${ToolView.of(tool).summary}';
    return make(ActivityKind.approval, appL10n.commonWaitingApproval, detail: detail.trim(), tool: request.toolName);
  }
  for (final item in view.items.reversed) {
    switch (item) {
      case ToolChatItem(:final status) when status == ToolStatus.running || status == ToolStatus.streaming:
        final tool = ToolView.of(item);
        final since = spans.where((s) => s.callId == item.callId).lastOrNull?.start;
        return make(
          ActivityKind.tool,
          toolVerb(item, tool),
          detail: tool.summary,
          code: tool.summaryIsCode,
          tool: item.name,
          since: since,
        );
      case AssistantChatItem(:final streaming, :final text, :final reasoning) when streaming:
        final writing = text.trimLeft().isNotEmpty;
        return make(
          writing
              ? ActivityKind.writing
              : reasoning.trimLeft().isNotEmpty
              ? ActivityKind.thinking
              : ActivityKind.waiting,
          writing ? appL10n.activityWriting : appL10n.activityThinkingNow,
        );
      case UserChatItem():
        break;
      default:
        continue;
    }
    break;
  }
  return make(ActivityKind.waiting, appL10n.activityThinkingNow);
}
