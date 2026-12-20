// SPDX-FileCopyrightText: 2026 CikeSeven
// SPDX-License-Identifier: MIT
// See THIRD_PARTY_NOTICES.md.
// Local changes: rewritten for dsh_client / Riverpod state; keeps the
// floating-composer height sync and the "content scrolls under glass" layout.

import 'dart:async';

import 'package:dsh_client/dsh_client.dart';
import 'package:flutter/foundation.dart' show defaultTargetPlatform;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../agents/header_agents.dart' show HeaderBack;
import '../engine/file_sharing_actions.dart';
import '../engine/root_maintenance_banner.dart';
import '../../diagnostics/app_error_log.dart';
import '../../desktop/clipboard_attachments.dart';
import '../../desktop/platform.dart';
import '../../desktop/ui/file_drop_overlay.dart';
import '../../feel/feel.dart';
import '../../l10n/l10n.dart';
import '../../remote/computer/computer_link.dart' show ComputerLink;
import '../../remote/computer/unified_computer_link.dart' show UnifiedComputerLink;
import '../../notify/chat_alerts.dart' show AlertKind, approvalText, questionText;
import '../../runtime/local_footprint.dart' show RuntimeMissing;
import '../../runtime/runtime_bridge.dart' show RuntimePhase;
import '../../runtime/runtime_state.dart' show localRuntimeProvider;
import '../../speech/read_aloud.dart';
import '../remote/agents_page.dart' show AgentsPage;
import '../speech/voice_call_page.dart';
import '../../state/agents_state.dart' show subagentParentProvider;
import '../../state/attachments.dart';
import '../../state/balance_state.dart';
import '../../state/chat_error_text.dart';
import '../../state/chat_state.dart';
import '../../state/commands_state.dart';
import '../../state/compose_inbox.dart';
import '../../state/composer_insert.dart';
import '../../state/prompt_enhance_local.dart';
import '../../companion/companion_state.dart' show companionLightClientProvider;
import '../../state/phone_skill_use.dart';
import '../../state/composer_quote.dart';
import '../../state/connection_state.dart';
import '../../state/draft_store.dart';
import '../../state/drawer_view_state.dart';
import '../../state/engine_control.dart';
import '../../state/engine_settings_state.dart' show engineSettingsProvider;
import '../../state/exec_host_state.dart' show execHostStateProvider;
import '../../state/features_state.dart' show agentPresetsProvider, jobsProvider, permissionStateProvider;
import '../../state/fork_prompt_receipt.dart';
import '../../state/hosts_state.dart' show HostKind, HostRef, activeHostProvider, hostLabel, hostsProvider;
import '../../state/media_generation.dart';
import '../../state/mention_state.dart';
import '../../state/models_state.dart';
import '../../state/new_chat_modes.dart';
import '../../state/notify_state.dart' show isViewedChat, viewedChatProvider;
import '../../state/session_search.dart' show folderLabel;
import '../../state/reply_versions_state.dart';
import '../../state/safe_mode_state.dart';
import '../../state/session_modes.dart';
import '../../state/sessions_state.dart';
import '../../state/settings_state.dart';
import '../../state/slim_mode_state.dart';
import '../../state/usage_state.dart';
import '../../state/voice_state.dart';
import '../../state/prompt_enhance_state.dart';
import '../../state/workspaces_state.dart' show selectedWorkspaceProvider, workspaceTitle;
import 'prompt_enhance_button.dart';
import '../../usage/usage_stats.dart';
import '../common/brief_notice.dart';
import '../common/expandable_toolbar.dart';
import '../common/fluid_bits.dart';
import '../common/ui_trace.dart';
import '../common/smooth_size.dart';
import '../common/status_dot.dart';
import '../features/all_features_page.dart';
import '../features/session_export_page.dart';
import '../onboarding/local_install.dart';
import '../pets/pet_perch.dart';
import '../pets/pet_stage.dart';
import '../plugins/native/composer_strip.dart' show ComposerStripSlot;
import '../../plugins/native/native_state.dart'
    show
        emitNativeSessionOpened,
        nativeAuthorizedBeforeSendPluginsProvider,
        nativeBridgeProvider,
        nativeComposerMentionsProvider,
        nativeLocaleProvider,
        nativePluginTitleProvider;
import '../plugins/native/native_before_send_guard.dart';
import '../plugins/native/native_composer_bar.dart';
import '../plugins/native/native_dock_slot.dart';
import '../plugins/native/native_empty_starters.dart';
import '../plugins/native/native_taps.dart'
    show NativeAttachmentComposerHost, NativeBackendComposerHost, NativeComposerScope, runNativeAction;
import '../plugins/seats/plugin_overlay_layer.dart';
import '../remote/host_status.dart';
import '../safe_mode/engine_failure_card.dart';
import '../safe_mode/safe_mode_banner.dart';
import '../session/exec_host_sheet.dart' show execHostLabel;
import '../session/session_detail_page.dart';
import '../settings/media_settings_page.dart' show MediaSettingsPage, showMediaInstallSheet, showMediaUnavailableSheet;
import '../shell/adaptive/adaptive_layout.dart' show WindowClass;
import '../shell/drawer/folder_sheets.dart';
import '../terminal/terminal_open.dart';
import '../theme/theme.dart';
import '../wallpaper/wallpaper_backdrop.dart';
import '../workspace/workspace_switcher.dart' show showWorkspaceSheet;
import '../workspace/workspaces_page.dart';
import 'balance_widgets.dart';
import 'chat_chrome.dart';
import 'chat_header.dart';
import 'chat_list.dart';
import 'composer.dart';
import 'composer_toast.dart';
import 'reply_feel.dart';
import 'dock/chat_dock.dart';
import 'dock/dock_stack.dart';
import 'dock/timeline_bar.dart';
import 'empty_state.dart';
import 'new_chat_options.dart';
import 'media/generate_mode.dart';
import 'media/generate_sheet.dart';
import 'media/media_card.dart' show MediaCardActions, mediaItemBytes;
import 'media/media_format.dart' show chatTitleShown;
import 'mention/mention_controller.dart';
import 'mention/mention_picker.dart';
import 'mention/mention_text_controller.dart';
import 'model_sheet.dart';
import 'run_info.dart';
import 'slash_palette.dart';
import 'trajectory_sheet.dart';
import 'usage_sheet.dart';
import 'voice/chat_voice.dart';
import 'voice/voice_controller.dart';
import 'widgets/activity_strip.dart';
import 'widgets/attachments.dart';
import 'widgets/notice_row.dart';
import 'widgets/permission_pill.dart';
import 'widgets/plus_panel.dart';
import 'widgets/quote_chip.dart';
import 'widgets/send_mode.dart';
import 'widgets/read_only_bar.dart';
import 'widgets/phone_skill_banner.dart';
import 'widgets/unknown_results_banner.dart';

/// 聊天页:玻璃顶栏 + 消息列表 + 玻璃输入条。
///
/// 读 [currentSessionProvider];为 null 时是"新对话"空状态,第一次发送时
/// 才建会话(create → select → send)。
class ChatScreen extends ConsumerStatefulWidget {
  const ChatScreen({super.key, this.onOpenDrawer, this.back, this.backdrop = true});

  /// Opens the sessions drawer (the shell owns the drawer).
  final VoidCallback? onOpenDrawer;

  /// Opened over another page (伙伴小屋): the header's 「‹」 returns to it.
  final HeaderBack? back;

  /// False when the shell already paints the page backdrop.
  final bool backdrop;

  @override
  ConsumerState<ChatScreen> createState() => _ChatScreenState();
}

class _ChatScreenState extends ConsumerState<ChatScreen> with WidgetsBindingObserver {
  final _toTop = defaultTargetPlatform == TargetPlatform.iOS ? StatusBarTop() : null;

  void Function()? _endInteraction;
  bool _routeCurrent = true;
  ModalRoute<Object?>? _interactionRoute;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _keyboardInset ??= View.of(context).viewInsets.bottom;
    _interactionRoute = ModalRoute.of<Object?>(context);
    final current = ModalRoute.isCurrentOf(context) ?? true;
    if (current == _routeCurrent) return;
    _routeCurrent = current;
    if (current) {
      // A chat opened over this one (伙伴小屋's) may have changed the same draft.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || !_routeCurrent) return;
        final stored = ref.read(draftStoreProvider).drafts[_draftKey];
        if ((stored?.text ?? '') != _input.text || (stored?.attachments.length ?? 0) != _drafts.length) {
          _showDraft(stored);
        }
      });
      _scheduleInteraction();
    } else {
      _sendToolbar = null;
      _endInteraction?.call();
      _endInteraction = null;
    }
  }

  void _scheduleInteraction() {
    _endInteraction?.call();
    _endInteraction = null;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_routeCurrent) return;
      _endInteraction?.call();
      final sessionId = ref.read(currentSessionProvider);
      if (sessionId == null) return;
      _endInteraction = ref.read(chatProvider(sessionId).notifier).beginInteraction(() {
        final lifecycle = WidgetsBinding.instance.lifecycleState;
        return mounted &&
            (_interactionRoute?.isCurrent ?? true) &&
            ref.read(currentSessionProvider) == sessionId &&
            (lifecycle == null || lifecycle == AppLifecycleState.resumed);
      });
    });
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _scheduleInteraction();
  }

  @override
  void didChangeMetrics() {
    final inset = View.of(context).viewInsets.bottom;
    final hidden = (_keyboardInset ?? 0) > 0 && inset == 0;
    _keyboardInset = inset;
    if (hidden && (_interactionRoute?.isCurrent ?? true)) _dismissSlashPalette();
  }

  final _input = MentionTextController();

  /// The reply streaming in, as its pieces feel (声音与触感).
  final _texture = StreamTexture();

  /// The composer as plugin controls and ui.json capsules see it.
  late final _nativeHost = _ChatComposerHost(this);

  /// The `@` picker over [_input].
  late final _mentions = MentionPickerController(
    input: _input,
    source: () => ref.read(mentionSourceProvider),
    sessionId: () => ref.read(currentSessionProvider),
    localSessions: () => ref.read(sessionsProvider.future),
    recents: ref.read(mentionRecentsProvider),
    backend: () => 'dsh',
    pluginSources: () => ref.read(nativeComposerMentionsProvider('dsh')),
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

  /// Dictation into [_input]. Made in [initState], not on first use: a
  /// read-only conversation never builds the composer, and [dispose] must not
  /// create it from an unmounted ref.
  late final VoiceInputController _voice;

  /// Where [_voice] says it is on, for what waits for a quiet moment.
  late final VoiceInputActiveController _voiceFlag;
  final _focus = FocusNode();

  // Keep this slash draft closed until it leaves slash input or starts again at "/".
  String? _dismissedSlashText;
  final _slashDraft = ValueNotifier<TextEditingValue?>(null);
  double? _keyboardInset;
  final _composerGroup = Object();
  bool _fullscreenDraft = false;

  void _setDraftEditor(bool open) {
    if (open && _voice.active) return;
    setState(() {
      _sendToolbar = null;
      _fullscreenDraft = open;
    });
    if (open) _focus.requestFocus();
  }

  void _updateSlashDraft() {
    final value = _input.value;
    final text = value.text;
    if (_sendToolbar != null && text != _sendToolbar!.text) {
      setState(() => _sendToolbar = null);
    }
    final slash = text.trimLeft().startsWith('/');
    _slashDraft.value = slash ? value : null;
    final dismissed = _dismissedSlashText;
    if (dismissed == null) return;
    final newSlash = text.trim() == '/' && dismissed.trim() != '/';
    _dismissedSlashText = !slash || newSlash ? null : text;
  }

  void _dismissSlashPalette() {
    if (_dismissedSlashText != null || parseSlashInput(_input.text) == null) return;
    setState(() => _dismissedSlashText = _input.text);
  }

  PaletteContent? _slashContent(List<SlashCommand> commands) => _dismissedSlashText != null
      ? null
      : PaletteContent.of(
          commands,
          _input.text,
          caret: _input.selection.isCollapsed ? _input.selection.extentOffset : -1,
        );

  KeyEventResult _composerKey(FocusNode node, KeyEvent event) {
    final composing = _input.value.composing;
    if (composing.isValid && !composing.isCollapsed) return KeyEventResult.ignored;
    if (event is KeyDownEvent && event.logicalKey == LogicalKeyboardKey.escape && _sendToolbar != null) {
      _dismissSendToolbar();
      return KeyEventResult.handled;
    }
    final mention = _mentions.handleKey(node, event);
    if (mention != KeyEventResult.ignored) return mention;
    if (event is KeyDownEvent && event.logicalKey == LogicalKeyboardKey.escape && _slashContent(_commands) != null) {
      _dismissSlashPalette();
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  /// The list's edges under the page's glass (see [ChatChrome]).
  final _edges = ChatScrollEdges();

  /// Active inline send-mode toolbar intent (when `AppMotion.dynamicToolbar` is on).
  _SendToolbarIntent? _sendToolbar;

  void _dismissSendToolbar() {
    if (_sendToolbar != null) setState(() => _sendToolbar = null);
  }

  /// Picked in the ＋ menu, not sent yet.
  List<DraftAttachment> _drafts = const [];

  /// Only this creation may own the composer's busy state.
  Object? _creating;

  /// Only one apply of a session's owed new-chat setup at a time.
  Object? _applyingSetup;

  /// A page/client change retires an intent even when its draft key returns.
  Object _draftScope = Object();

  /// Only this wait may resume a send or clear the composer's busy state.
  Object? _syncWait;

  /// How the last turn ended, for the header's live region.
  String? _spoken;

  /// 每个对话一份草稿:换对话时输入条换成那个对话的字和附件。
  late final DraftStore _draftStore;

  /// The open conversation's id, or `new`.
  late String _draftKey;

  /// 提示词增强的请求代次：取消/切会话后旧请求的结果直接丢弃。
  int _enhanceSeq = 0;

  /// 取消在途的增强（上游调用无法真正掐断，这里丢掉结果并回 idle）。
  void _cancelEnhance() {
    _enhanceSeq += 1;
    ref.read(promptEnhanceProvider.notifier).reset(sessionKey: _draftKey);
  }

  /// 增强用的会话上文：最近 6 条可见正文（用户消息 + 助手正文，不含 reasoning）。
  List<PromptEnhanceContextMessage> _enhanceContext(String? sessionId) {
    if (sessionId == null) return const [];
    final items = ref.read(chatProvider(sessionId)).items;
    final recent = <PromptEnhanceContextMessage>[];
    for (final item in items) {
      if (item is UserChatItem) {
        final text = item.text.trim();
        if (text.isNotEmpty) recent.add(PromptEnhanceContextMessage(role: 'user', text: text));
      } else if (item is AssistantChatItem) {
        final text = item.text.trim();
        if (text.isNotEmpty && !item.streaming) {
          recent.add(PromptEnhanceContextMessage(role: 'assistant', text: text));
        }
      }
    }
    if (recent.isEmpty) return const [];
    final tail = recent.length > 6 ? recent.sublist(recent.length - 6) : recent;
    return [
      ...tail.sublist(0, tail.length - 1),
      PromptEnhanceContextMessage(role: tail.last.role, text: tail.last.text, focus: true),
    ];
  }

  /// 点 ✨：把草稿交给模型改写，成功才写回输入框。
  ///
  /// 优先走手机本地直连（App 自带 API key 调模型）：远程主机模式下宿主插件
  /// 路由转不过来，本地直连是唯一两边都成立的路。本地没配 key 或调用失败时，
  /// 再退回宿主那条（本机引擎/桌面插件）。
  Future<void> _enhancePrompt(String? sessionId, ModelSelection? selection) async {
    final l10n = context.l10n;
    final original = _input.text;
    if (original.trim().isEmpty) {
      _toast(l10n.chatEnhanceEmptyInput);
      return;
    }
    final key = _draftKey;
    final seq = ++_enhanceSeq;
    final enhanceContext = _enhanceContext(sessionId);
    final client = ref.read(activeConnectionProvider).value?.client;
    if (client == null) {
      // 静默 return 会让人以为按钮坏了：这里必须说清是没连上。
      _toast(l10n.chatEnhanceNotConnected);
      return;
    }
    final settings = ref.read(settingsProvider);
    final apiKey = settings.apiKey.trim();
    final model = settings.promptEnhanceModel;
    ref.read(promptEnhanceProvider.notifier).start(key);
    try {
      // ① 手机本地直连。
      PromptEnhanceResult result;
      if (apiKey.isNotEmpty) {
        final local = await enhancePromptLocally(
          client: ref.read(companionLightClientProvider)(),
          apiKey: apiKey,
          text: original,
          model: model,
          context: enhanceContext,
        );
        result = PromptEnhanceResult(
          text: local.text,
          unchanged: local.text == original,
          limit: 800,
          compressed: false,
          trimmed: false,
          inputLength: original.length,
          outputLength: local.text.length,
          elapsedMs: 0,
          provider: 'deepseek',
          model: local.model,
          contextUsed: local.contextUsed,
          contextMessageCount: enhanceContext.length,
        );
      } else {
        // ② 没配 key：退回宿主那条，它会用自己的模型。
        result = await client.promptEnhance(
          text: original,
          context: enhanceContext,
          selection: selection,
        );
      }
      if (!mounted || seq != _enhanceSeq) return;
      if (_input.text != original) {
        // 生成期间草稿被改过：不覆盖用户的新内容。
        ref.read(promptEnhanceProvider.notifier).reset(sessionKey: key);
        _toast(l10n.chatEnhanceInputChanged);
        return;
      }
      _input.value = TextEditingValue(
        text: result.text,
        selection: TextSelection.collapsed(offset: result.text.length),
      );
      _focus.requestFocus();
      ref.read(promptEnhanceProvider.notifier).succeeded(
        sessionKey: key,
        original: original,
        result: result.text,
        contextUsed: result.contextUsed,
        trimmed: result.trimmed,
      );
      final base = result.contextUsed ? l10n.chatEnhanceFilledWithContext : l10n.chatEnhanceFilled;
      _toast(result.trimmed ? '$base${l10n.chatEnhanceTrimmedSuffix(result.limit)}' : base);
    } on PromptEnhanceFailure catch (error) {
      if (!mounted || seq != _enhanceSeq) return;
      ref.read(promptEnhanceProvider.notifier).reset(sessionKey: key, failureCode: error.code);
      _toast(_enhanceFailureText(error));
    } catch (error) {
      if (!mounted || seq != _enhanceSeq) return;
      ref.read(promptEnhanceProvider.notifier).reset(sessionKey: key, failureCode: 'LLM_ERROR');
      _toast(l10n.chatEnhanceFailed('$error'));
    }
  }

  String _enhanceFailureText(PromptEnhanceFailure error) {
    final l10n = context.l10n;
    switch (error.code) {
      case 'ROUTE_NOT_FOUND':
        return l10n.chatEnhanceUnavailable;
      case 'NO_MODEL':
        return l10n.chatEnhanceNoModel;
      case 'BUSY':
        return l10n.chatEnhanceBusy;
      case 'TIMEOUT':
        return l10n.chatEnhanceTimeout;
      case 'OUTPUT_TRUNCATED':
      case 'STREAM_CLOSED':
      case 'UNEXPECTED_FINISH':
        return l10n.chatEnhanceIncomplete;
      default:
        return l10n.chatEnhanceFailed(error.message);
    }
  }

  /// 点 ↺：恢复增强前的原文（只有草稿仍等于结果时才成立）。
  void _undoEnhance() {
    final state = ref.read(promptEnhanceProvider);
    final original = state.original;
    if (original == null || !state.canUndoFor(_input.text)) {
      ref.read(promptEnhanceProvider.notifier).reset(sessionKey: _draftKey);
      return;
    }
    _input.value = TextEditingValue(
      text: original,
      selection: TextSelection.collapsed(offset: original.length),
    );
    _focus.requestFocus();
    ref.read(promptEnhanceProvider.notifier).reset(sessionKey: _draftKey);
  }

  PreparedPhoneSkill? _preparedPhoneSkill;
  PreparedPhoneSkill? _sendingPhoneSkill;
  bool get _phoneSkillSending => _sendingPhoneSkill != null;

  void _dropPreparedPhoneSkill() {
    final prepared = _preparedPhoneSkill;
    _preparedPhoneSkill = null;
    // If send is waiting, its final source predicate will reject. If it already
    // dispatched, only its own completion can report what was accepted.
    if (prepared != null && !identical(prepared, _sendingPhoneSkill)) unawaited(prepared.discard());
  }

  bool _phoneSkillCurrent(PreparedPhoneSkill prepared) =>
      mounted &&
      identical(_preparedPhoneSkill, prepared) &&
      prepared.origin.current(ProviderScope.containerOf(context, listen: false));

  Future<void> _sendPhoneSkill() async {
    final prepared = _preparedPhoneSkill;
    if (prepared == null || _phoneSkillSending) return;
    if (!_phoneSkillCurrent(prepared)) {
      setState(_dropPreparedPhoneSkill);
      _composerToast(appL10n.phoneSkillReplaySourceChanged);
      return;
    }
    setState(() => _sendingPhoneSkill = prepared);
    final chat = ref.read(chatProvider(prepared.origin.sessionId).notifier);
    bool ok = false;
    try {
      // No ordinary input, quote or attachments are consumed. Queue rather than
      // steer an existing turn; the final predicate runs beside client.prompt.
      ok = await chat.send(prepared.text, mode: SendMode.queue, deliveryAllowed: () => _phoneSkillCurrent(prepared));
    } finally {
      if (!ok) unawaited(prepared.discard());
      if (mounted) {
        final showReceipt = _phoneSkillCurrent(prepared);
        setState(() {
          if (identical(_preparedPhoneSkill, prepared)) _preparedPhoneSkill = null;
          if (identical(_sendingPhoneSkill, prepared)) _sendingPhoneSkill = null;
        });
        if (showReceipt) _composerToast(ok ? appL10n.phoneSkillReplayQueued : appL10n.phoneSkillReplaySendUncertain);
      }
    }
  }

  void _saveDraft() => _draftStore.save(_draftKey, _input.text, _drafts);

  /// Attachments first: setting the text saves both.
  void _showDraft(ChatDraft? draft) {
    _drafts = draft?.attachments ?? const [];
    _input.restoreDraft(draft?.text ?? '');
  }

  void _reportVoice() => _voiceFlag.set(_voice.active);

  void _switchDraft(String? sessionId) {
    final key = sessionId ?? 'new';
    if (key == _draftKey) return;
    _dropPreparedPhoneSkill();
    _fullscreenDraft = false;
    _draftScope = Object();
    _creating = null;
    _syncWait = null;
    _composerToastWait?.cancel();
    if (_voice.active) unawaited(_voice.cancel());
    _mentions.dismiss();
    _dismissedSlashText = null;
    _sendToolbar = null;
    _edges.resetBottom();
    _saveDraft();
    _draftKey = key;
    _spoken = null;
    _editing = false;
    setState(() => _showDraft(ref.read(draftStoreProvider).drafts[key]));
  }

  /// 没有会话时的错误(建会话失败),会话内的错误走 ChatState.error。
  ChatError? _localError;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _scheduleInteraction();
    ref.listenManual(currentSessionProvider, (_, _) => _scheduleInteraction());
    _voice = chatVoiceInput(ref, _input, () => mounted);
    _voiceFlag = ref.read(voiceInputActiveProvider.notifier);
    _voice.addListener(_reportVoice);
    _draftKey = ref.read(currentSessionProvider) ?? 'new';
    _draftStore = ref.read(draftStoreProvider.notifier);
    // Start reading what earlier sessions still owe before the first send.
    ref.read(owedSetupsProvider.notifier);
    _input.addListener(_updateSlashDraft);
    _showDraft(ref.read(draftStoreProvider).drafts[_draftKey]);
    _input.addListener(_saveDraft);
    ref.listenManual(currentSessionProvider, (previous, next) {
      // Another conversation: nothing of this one is read aloud any more.
      ref.read(readAloudProvider.notifier).stop();
      _switchDraft(next);
      if (next != null && next != previous) {
        emitNativeSessionOpened(ref, sessionId: next, backend: 'dsh');
      }
    });
    ref.listenManual(activeConnectionProvider.select((c) => c.value?.client), (_, _) {
      _dropPreparedPhoneSkill();
      _draftScope = Object();
      // A create failure (and its Host's raw error) belongs to the old client.
      if (_creating != null || _syncWait != null || _sendToolbar != null || _fullscreenDraft || _localError != null) {
        setState(() {
          _fullscreenDraft = false;
          _creating = null;
          _syncWait = null;
          _sendToolbar = null;
          _localError = null;
        });
      }
    });
    // A create, and its failure, belong to their host, and another host may
    // keep the client (an unknown SSH host falls back to this one).
    ref.listenManual(activeHostProvider, (previous, next) {
      if (previous == next || (_creating == null && _localError == null)) return;
      setState(() {
        _creating = null;
        _localError = null;
      });
    });
    // Saved drafts arrive a moment after launch.
    ref.listenManual(draftStoreProvider.select((s) => s.loaded), (_, loaded) {
      if (loaded && _input.text.isEmpty) {
        setState(() => _showDraft(ref.read(draftStoreProvider).drafts[_draftKey]));
      }
    });
    // Opening the chat counts as "open" for the balance (throttled to 1/min).
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) ref.read(balanceProvider.notifier).refresh();
      if (mounted) {
        if (ref.read(currentSessionProvider) case final sid?) {
          emitNativeSessionOpened(ref, sessionId: sid, backend: 'dsh');
        }
      }
      // Asked for from another page before this one was built.
      if (mounted && ref.read(repairDraftProvider) != null) _takeRepairDraft();
      if (mounted && ref.read(composerInsertProvider) != null) {
        _takeComposerInsert();
      }
      if (mounted && ref.read(readyComposeProvider) != null) _takeCompose();
    });
  }

  void _takeRepairDraft() {
    final text = ref.read(repairDraftProvider.notifier).take();
    if (text == null || !mounted) return;
    ref.read(currentSessionProvider.notifier).select(null);
    _input.value = TextEditingValue(
      text: text,
      selection: TextSelection.collapsed(offset: text.length),
    );
    _focus.requestFocus();
  }

  /// Skills handed over from 技能: `/name` alone is then a message, never a
  /// command whose name merely starts the same way (a new chat has no skill
  /// list to tell them apart).
  final _handedSkills = <String>{};

  /// 技能 › 「在对话里用」/「新对话里用」: the word into that conversation's
  /// composer (null: a new one) at the caret, focused, confirmed above it.
  void _takeComposerInsert() {
    final insert = ref.read(composerInsertProvider.notifier).take();
    if (insert == null || !mounted) return;
    if (insert.phoneSkill case final prepared?) {
      if (!prepared.origin.current(ProviderScope.containerOf(context, listen: false)) ||
          insert.sessionId != prepared.origin.sessionId) {
        unawaited(prepared.discard());
        _composerToast(appL10n.phoneSkillReplaySourceChanged);
        return;
      }
      setState(() {
        _dropPreparedPhoneSkill();
        _preparedPhoneSkill = prepared;
      });
      return;
    }
    if (ref.read(currentSessionProvider) != insert.sessionId) {
      ref.read(currentSessionProvider.notifier).select(insert.sessionId);
    }
    _switchDraft(insert.sessionId);
    if (insert.skill case final name?) _handedSkills.add(name);
    if (insert.attachments.isNotEmpty) {
      _addPluginDrafts(insert.attachments);
    }
    if (insert.token.isNotEmpty) {
      _input.value = insertComposerToken(_input.value, insert.token);
      _focus.requestFocus();
      _composerToast(composerInsertedText);
    }
  }

  /// Accepts plugin `attach` drafts under the same file/image staging rules as
  /// manual drops and pastes; never auto-sends.
  void _addPluginDrafts(List<DraftAttachment> drafts) {
    if (drafts.isEmpty) return;
    final allowFiles = canStageFiles(ref.read(activeConnectionProvider).value, ref.read(activeHostProvider));
    final accepted = allowFiles ? drafts : [for (final d in drafts) if (d.isImage) d];
    final droppedNonImage = !allowFiles && accepted.length < drafts.length;
    _addDrafts(accepted, problem: droppedNonImage ? appL10n.stateShareImagesOnly : null);
  }

  /// A toast about the composer (a fork's 「返回原对话」, an inserted skill): above
  /// it, once the frame has laid out whatever just went into it (编辑后重发's text)
  /// and the capsule has finished growing to it.
  void _composerToast(String message, {String? actionLabel, VoidCallback? onAction}) {
    void show() {
      if (!mounted) return;
      showComposerToast(
        context,
        message,
        composerHeight: _edges.veilHeight.value + ChatLayout.overlap,
        actionLabel: actionLabel,
        onAction: onAction,
      );
    }

    WidgetsBinding.instance
      ..addPostFrameCallback((_) {
        if (!mounted) return;
        _composerToastWait?.cancel();
        // A composer that has just been focused is still opening.
        final opening = _composerOpens(context) && _focus.hasFocus;
        _composerToastWait = Timer(AppMotion.of(context, opening ? AppMotion.emphasized : AppMotion.quick), show);
      })
      ..ensureVisualUpdate();
  }

  Timer? _composerToastWait;

  /// A phone's composer opens into two rows while typing. A window too short for the
  /// extra row keeps it on one: the model is on the side panel's 信息 there.
  bool _composerOpens(BuildContext context) {
    final size = MediaQuery.sizeOf(context);
    return size.width < WindowClass.mediumMin && size.height >= WindowClass.compactHeight;
  }

  @override
  void dispose() {
    _toTop?.dispose();
    _dropPreparedPhoneSkill();
    WidgetsBinding.instance.removeObserver(this);
    _endInteraction?.call();
    _endInteraction = null;
    _draftScope = Object();
    _creating = null;
    _syncWait = null;
    _composerToastWait?.cancel();
    _input.removeListener(_updateSlashDraft);
    _slashDraft.dispose();
    _input.removeListener(_saveDraft);
    _mentions.dispose();
    _voice.removeListener(_reportVoice);
    _voice.dispose();
    // The page is gone, and its dictation with it.
    final flag = _voiceFlag;
    scheduleMicrotask(() => flag.set(false));
    _input.dispose();
    _focus.dispose();
    _edges.dispose();
    super.dispose();
  }

  /// The open session, or a new one (create → select → apply the model picked
  /// on the new-chat screen). Null when it could not be created.
  /// [onCreated]: the session this call made, once it is selected, even when its
  /// picks then fail to apply and null comes back.
  Future<String?> _ensureSession({required bool Function() isCurrent, void Function(String id)? onCreated}) async {
    if (!isCurrent()) return null;
    final current = ref.read(currentSessionProvider);
    if (current != null) {
      // A session made on the new-chat screen may still owe its picks (a
      // failed apply, kept across screens and restarts): settle them first.
      // (The saved ones are read when this screen starts, long before a send.)
      final host = ref.read(activeHostProvider);
      final owed = ref.read(owedSetupsProvider.notifier).of(host, current);
      if (owed != null && !await _applyOwedSetup(host, current, owed, isCurrent)) return null;
      return current;
    }
    if (_creating != null) return null;
    final host = ref.read(activeHostProvider);
    final pendingFolder = ref.read(pendingSessionFolderProvider);
    // What the chips show is what the session gets: a pick the Host no
    // longer offers falls back to the default, a Host default not offered
    // (hidden, or gone with its plugin) to the offered one. It goes with the
    // create itself: a Host default that is gone would fail that first.
    final presets = ref.read(agentPresetsProvider).value;
    final picked = ref.read(pendingNewChatModesProvider).preset;
    final preset = newChatPresetToApply(presets, picked);
    final attempt = Object();
    bool ownsCreation() => identical(_creating, attempt) && isCurrent();
    setState(() {
      _creating = attempt;
      _localError = null;
    });
    try {
      final String sessionId;
      try {
        sessionId = await ref
            .read(sessionsProvider.notifier)
            .create(
              agentPreset: preset,
              onPresetFallback: (missing, used) {
                if (!ownsCreation()) return;
                final name = presets?.where((p) => p.id == used).firstOrNull?.name ?? used;
                _toast(
                  missing == null
                      ? appL10n.chatPresetFallbackNoDefault(name)
                      : appL10n.chatPresetFallback(missing, name),
                );
              },
            );
      } catch (e) {
        if (ownsCreation()) {
          // Like a failed send: the kind and Host code only, never its message.
          appErrorLog.record(
            AppErrorSource.session,
            'chat_create_failure host=${host.kind.name} category=${chatFailureCategory(e)}${chatFailureCode(e)}',
            StackTrace.empty,
          );
          setState(() => _localError = chatError(e, action: appL10n.chatCreateFailed));
        }
        return null;
      }
      // A completed create may outlive its page, client or new-chat draft.
      // Check before any selection, migration, deletion or model side effect.
      if (!ownsCreation() || _draftKey != 'new' || ref.read(currentSessionProvider) != null) return null;
      if (ref.read(pendingSessionFolderProvider) != pendingFolder) return null;
      if (pendingFolder != null) {
        await ref
            .read(drawerViewProvider.notifier)
            .moveSessions(
              [sessionId],
              pendingFolder,
              isCurrent: () => ownsCreation() && ref.read(pendingSessionFolderProvider) == pendingFolder,
            );
        if (!ownsCreation() || ref.read(pendingSessionFolderProvider) != pendingFolder) return null;
      }
      // Picked again while the session was being made: switched to after,
      // as any pick was before it went with the create.
      final repicked = ref.read(pendingNewChatModesProvider).preset;
      final latest = ref.read(agentPresetsProvider).value;
      final setup = OwedSetup(
        preset: repicked == picked
            ? null
            : newChatPresetToApply(latest, repicked) ?? defaultPreset(newChatPresets(latest))?.id,
        permission: newChatPermissionToApply(
          ref.read(permissionStateProvider(null)).value,
          ref.read(pendingNewChatModesProvider).permission,
        ),
        model: ref.read(pendingModelProvider),
      );
      _draftKey = sessionId;
      _saveDraft();
      if (!ownsCreation() || _draftKey != sessionId) return null;
      ref.read(currentSessionProvider.notifier).select(sessionId);
      if (!ownsCreation() || _draftKey != sessionId || ref.read(currentSessionProvider) != sessionId) return null;
      onCreated?.call(sessionId);
      ref.read(composerQuoteProvider.notifier).move('new', sessionId);
      ref.read(generateModeProvider.notifier).move('new', sessionId);
      if (!ownsCreation() || _draftKey != sessionId) return null;
      _draftStore.clear('new');
      if (preset != null || !setup.isEmpty) {
        if (!ownsCreation()) return null;
        // The picks move to the session: the preset came with it, the rest
        // owed until the Host confirms each.
        ref.read(pendingNewChatModesProvider.notifier).clear();
        ref.read(pendingModelProvider.notifier).select(null);
      }
      if (!setup.isEmpty) {
        ref.read(owedSetupsProvider.notifier).put(host, sessionId, setup);
        if (!ownsCreation()) return null;
        if (!await _applyOwedSetup(host, sessionId, setup, ownsCreation)) return null;
      }
      if (!ownsCreation() || _draftKey != sessionId || ref.read(currentSessionProvider) != sessionId) return null;
      return sessionId;
    } finally {
      if (mounted && identical(_creating, attempt)) setState(() => _creating = null);
    }
  }

  /// Applies what [sessionId] still owes from the new-chat screen before its
  /// first prompt: the preset first (it may bring its own defaults), then the
  /// permission and model picks on top. Each pick stays owed (owedSetupsProvider,
  /// across screens and restarts) until the Host confirms it, and is retried
  /// on the next send: the message must not go out under a setup the person
  /// did not choose.
  Future<bool> _applyOwedSetup(HostRef host, String sessionId, OwedSetup owed, bool Function() isCurrent) async {
    if (_applyingSetup != null) return false;
    final client = ref.read(activeConnectionProvider).value?.client;
    if (client == null) return false;
    // What the Host confirms is recorded even if this screen goes meanwhile.
    final container = ProviderScope.containerOf(context, listen: false);
    final setups = ref.read(owedSetupsProvider.notifier);
    final attempt = Object();
    _applyingSetup = attempt;
    bool current() => identical(_applyingSetup, attempt) && mounted && isCurrent();
    try {
      if (owed.preset case final preset?) {
        await client.selectAgentPreset(sessionId, preset);
        setups.settled(host, sessionId, preset: preset);
        if (!current()) return false;
      }
      if (owed.permission case final permission?) {
        final CommandResult result;
        try {
          result = await client.setPermissionPreset(sessionId, permission);
        } finally {
          container.invalidate(permissionStateProvider(sessionId));
        }
        if (!result.success) throw DshRemoteException('permission', result.text ?? permission);
        setups.settled(host, sessionId, permission: permission);
        if (!current()) return false;
      }
      if (owed.model case final model?) {
        // setModel says itself what went wrong.
        if (!await ref.read(chatProvider(sessionId).notifier).setModel(model)) return false;
        setups.settled(host, sessionId, model: model);
        if (!current()) return false;
      }
      return true;
    } catch (e) {
      // The session exists by now, so the new-chat error slot is gone: say it
      // where the person is looking. The message stays in the composer.
      if (current()) _toast(chatErrorText(e, action: appL10n.viewNewChatModesFailed));
      return false;
    } finally {
      if (identical(_applyingSetup, attempt)) _applyingSetup = null;
    }
  }

  Future<void> _send({SendMode mode = SendMode.now}) async {
    _dismissSendToolbar();
    // The `@` picker is open on a typed name: sending picks its marked row.
    if (_mentions.pickHighlighted()) return;
    final typed = _input.text.trim();
    final drafts = _drafts;
    if ((typed.isEmpty && drafts.isEmpty) || _creating != null || _syncWait != null) return;
    // Generation mode: an ordinary message whose first line is the
    // parameter header (media-generation §8, revision of 2026-10-28).
    final generate = ref.read(generateModeProvider).byKey[_draftKey];
    if (generate != null && !_generateReady(generate, typed, drafts)) return;
    final client = ref.read(activeConnectionProvider).value?.client;
    if (client == null) return;
    final generation = client.mux.generation;
    final scope = _draftScope;
    bool ownsDraft() => identical(_draftScope, scope) && _sameConnection(client, generation);
    // 引用追问: the passage above the composer goes in front, as a quote.
    final quote = ref.read(composerQuoteProvider)[_draftKey];
    final asked = quote == null ? typed : withQuote(quote, typed);
    // The header grammar refuses what it can't carry (§4.6.4): nothing goes.
    final written = generate?.tryMessage(asked);
    if (written != null && written.text == null) {
      _toast(switch (written.code) {
        GenerateHeaderCode.missingPrompt => appL10n.mediaNoDescription,
        GenerateHeaderCode.tooLong => appL10n.mediaDescriptionTooLong,
        _ => appL10n.mediaErrorGeneric,
      });
      return;
    }
    final text = written?.text ?? asked;

    // With attachments or a quote the line is a message, even if it starts
    // with "/".
    if (drafts.isEmpty && quote == null && generate == null) {
      final input = parseSlashInput(text);
      // A bare "/": the palette is open, the person picks a row.
      if (input != null && !input.hasArgs && input.token.isEmpty) return;
      final slash = _slashFor(text);
      if (slash != null) {
        final (command, line, picked) = slash;
        if (picked) {
          _pick(command, atCaret: false);
        } else {
          await _runSlash(command, line);
        }
        return;
      }
    }

    var sendText = text;
    if (ref.read(nativeAuthorizedBeforeSendPluginsProvider).isNotEmpty) {
      final decision = await runNativeBeforeSendGuard(
        context,
        ref,
        text: text,
        attachments: drafts,
        sessionId: ref.read(currentSessionProvider),
        backend: 'dsh',
        stillCurrent: () =>
            ownsDraft() &&
            _input.text.trim() == typed &&
            identical(_drafts, drafts) &&
            ref.read(composerQuoteProvider)[_draftKey] == quote,
      );
      switch (decision) {
        case BeforeSendCancel():
          return;
        case BeforeSendProceed(:final text):
          sendText = text;
      }
    }

    final sessionId = await _ensureSession(isCurrent: ownsDraft);
    if (sessionId == null || !ownsDraft() || _draftKey != sessionId) return;
    final chat = ref.read(chatProvider(sessionId).notifier);
    if (!ref.read(chatProvider(sessionId)).controlReady) {
      if (mode == SendMode.interrupt) return;
      // session/create can finish before its first follow snapshot. Keep
      // the draft visible while waiting; a timeout must not eat the message.
      final wait = Object();
      bool current() => identical(_syncWait, wait) && _draftKey == sessionId && ownsDraft();
      setState(() => _syncWait = wait);
      try {
        final ready = await chat.waitForSync(isCurrent: current);
        if (!ready ||
            !current() ||
            _input.text.trim() != typed ||
            !identical(_drafts, drafts) ||
            ref.read(composerQuoteProvider)[sessionId] != quote) {
          return;
        }
      } finally {
        if (mounted && identical(_syncWait, wait)) setState(() => _syncWait = null);
      }
    }
    // Creation/model application can also await while the composer is edited,
    // even when the session's baseline is already available on return.
    if (!ownsDraft() ||
        _draftKey != sessionId ||
        _input.text.trim() != typed ||
        !identical(_drafts, drafts) ||
        ref.read(composerQuoteProvider)[sessionId] != quote) {
      return;
    }
    setState(() => _drafts = const []);
    // A new message: the reply being read aloud is old news.
    ref.read(readAloudProvider.notifier).stop();
    _input.clear();
    // An already empty field does not notify, and the saved draft still holds the attachments.
    _saveDraft();
    ref.read(composerQuoteProvider.notifier).clear(sessionId);

    // One open question and nothing else waiting: the text is its answer
    // (a steer would wait behind the question).
    final current = ref.read(chatProvider(sessionId));
    final bool ok;
    if (current.singleQuestion case final request?
        when drafts.isEmpty &&
            quote == null &&
            generate == null &&
            mode == SendMode.now &&
            current.openApproval == null) {
      ok = await chat.answer(request, [QuestionAnswer(request.questions.single.id, custom: sendText)]);
    } else {
      ok = await _sendVersionPrompt(chat, sessionId, sendText, client, attachments: drafts, mode: mode);
      // A generation request, counted on top of its turn.
      if (ok && generate != null && mounted) ref.read(usageStatsProvider.notifier).count(UsageCount.gen);
    }
    // The send sound once it has really gone: not for a slash command, an @ pick, or a failed send.
    if (ok) Feel.cue(Cue.send);
    if (!ok && _sameHost(client)) _giveBack(sessionId, typed, drafts, quote: quote);
  }

  // A failed send belongs to the Host that accepted it. The controller may
  // retire its continuation after reconnect; do not restore its draft into a
  // replacement Host merely because it uses the same session id.
  bool _sameConnection(DshClient client, MuxGeneration? generation) =>
      mounted &&
      identical(ref.read(activeConnectionProvider).value?.client, client) &&
      identical(client.mux.generation, generation);

  /// A send that did not go out (`send` is false only then) comes back on the Host that had
  /// it, over a reconnect too (#1416); never into a replacement Host.
  bool _sameHost(DshClient client) => mounted && identical(ref.read(activeConnectionProvider).value?.client, client);

  /// 没发出去:把字、附件和引用还给那个对话(用户还没开始打新的才还)。
  void _giveBack(String sessionId, String text, List<DraftAttachment> attachments, {String? quote}) {
    final quotes = ref.read(composerQuoteProvider.notifier);
    if (quote != null && ref.read(composerQuoteProvider)[sessionId] == null) {
      quotes.set(sessionId, quote);
    }
    if (_draftKey != sessionId) {
      // Moved on to another conversation: back into its own draft.
      if (ref.read(draftStoreProvider).drafts[sessionId] == null) {
        _draftStore.save(sessionId, text, attachments);
      }
      return;
    }
    if (_drafts.isEmpty) setState(() => _drafts = attachments);
    if (_input.text.isEmpty) {
      _input.value = TextEditingValue(
        text: text,
        selection: TextSelection.collapsed(offset: text.length),
      );
    }
    _saveDraft();
  }

  Future<bool> _sendVersionPrompt(
    ChatController chat,
    String sessionId,
    String text,
    DshClient client, {
    required List<DraftAttachment> attachments,
    SendMode mode = SendMode.now,
  }) async {
    final host = ref.read(activeHostProvider);
    final index = ref.read(replyVersionsProvider).value;
    if (index == null || index.host != host || !index.needsPrompt(sessionId)) {
      return chat.send(text, attachments: attachments, mode: mode);
    }
    final container = ProviderScope.containerOf(context, listen: false);
    final versions = ref.read(replyVersionsProvider.notifier);
    String? requestId;
    final sent = await chat.send(
      text,
      attachments: attachments,
      mode: mode,
      beforeDeliver: (id) async {
        requestId = id;
        return true;
      },
    );
    final dispatched = requestId;
    if (dispatched != null && (sent || chat.awaitingPromptOutcome(dispatched))) {
      unawaited(_bindVersionPrompt(container, versions, host, client, sessionId, dispatched));
    }
    return sent;
  }

  Future<void> _bindVersionPrompt(
    ProviderContainer container,
    ReplyVersionsController versions,
    HostRef host,
    DshClient client,
    String sessionId,
    String requestId,
  ) async {
    final seq = await waitForForkPrompt(container, sessionId: sessionId, requestId: requestId, client: client);
    if (seq == null) return;
    try {
      if (container.read(activeHostProvider) != host) return;
    } on StateError {
      // The scope closed after the receipt arrived.
      return;
    }
    await versions.bindChildPrompt(host, sessionId, seq);
  }

  /// Send the original prompt in the new version. A failed send keeps its
  /// draft; [send] false only puts it there.
  Future<void> _resend(String sessionId, String text, List<DraftAttachment> images, {bool send = true}) async {
    if (send) {
      final client = ref.read(activeConnectionProvider).value?.client;
      if (client == null) return;
      final chat = ref.read(chatProvider(sessionId).notifier);
      final ok = await _sendVersionPrompt(chat, sessionId, text, client, attachments: images);
      if (ok || !_sameHost(client)) return;
    }
    final (:quote, :body) = splitQuote(text);
    _giveBack(sessionId, quote == null ? text : body, images, quote: quote);
  }

  /// 「引用」 on a reply of [sessionId]: the passage above its composer.
  void _quote(String sessionId, String passage) {
    ref.read(composerQuoteProvider.notifier).set(sessionId, passage);
    _focus.requestFocus();
  }

  /// [message] into the composer, its leading quote back above it as the
  /// chip (「编辑后重发」 of a message that quoted something), a generation
  /// request's header back as the mode. [quoteChip] false
  /// keeps it all as text (shared text: the chip would cut a long quote);
  /// [restoreMode] false takes a leading header as text too (a description
  /// from a card); [focus] false leaves the keyboard down (dictation).
  void _compose(String message, {bool quoteChip = true, bool restoreMode = true, bool focus = true}) {
    var text = message;
    // A valid generation request, where this host can generate: its header
    // becomes the mode again, the description (as it was) the text. Anywhere
    // else the whole message stays as it was, header and all (§4.6.6).
    if (quoteChip && restoreMode && _generationOn) {
      if (GenerateHeader.parse(text) case (:final header, :final description)) {
        _restoreGenerate(header);
        text = description;
      }
    }
    final (:quote, :body) = quoteChip ? splitQuote(text) : (quote: null, body: text);
    if (quote != null) {
      ref.read(composerQuoteProvider.notifier).set(_draftKey, quote);
    }
    final shown = quote == null ? text : body;
    _input.value = TextEditingValue(
      text: shown,
      selection: TextSelection.collapsed(offset: shown.length),
    );
    if (focus) _focus.requestFocus();
  }

  bool _takingCompose = false;

  /// The share sheet, a launcher shortcut, the tile, a file opened with the
  /// app (ui/shell/system_entry_host.dart): 新对话, its composer filled — the
  /// shared text under what was there, attachments after its own — and
  /// focused, or listening for 「语音输入」. Nothing is sent.
  void _takeCompose() {
    if (_takingCompose) return;
    _takingCompose = true;
    try {
      // The queue itself, not readyComposeProvider: this runs inside its
      // notification.
      while (mounted && ref.read(draftStoreProvider).loaded) {
        final request = ref.read(composeInboxProvider.notifier).take();
        if (request == null) break;
        if (ref.read(currentSessionProvider) != null) {
          ref.read(currentSessionProvider.notifier).select(null);
        }
        _switchDraft(null);
        final merged = mergeIntoDraft(
          text: _input.text,
          attachments: _drafts,
          request: request,
          filesAllowed: canStageFiles(ref.read(activeConnectionProvider).value, ref.read(activeHostProvider)),
        );
        setState(() => _drafts = merged.attachments);
        _compose(merged.text, quoteChip: false, focus: !request.voice);
        _saveDraft();
        if (request.voice) {
          _fullscreenDraft = false;
          _focus.unfocus();
          unawaited(_voice.start());
        }
        if (merged.problem ?? request.note case final line?) {
          showComposerToast(context, line, composerHeight: _edges.veilHeight.value + ChatLayout.overlap);
        }
      }
    } finally {
      _takingCompose = false;
    }
  }

  _SendToolbarIntent _captureSendIntent(String sessionId) {
    final client = ref.read(activeConnectionProvider).value?.client;
    return _SendToolbarIntent(
      scope: _draftScope,
      sessionId: sessionId,
      client: client,
      generation: client?.mux.generation,
      readyNumber: client?.mux.lastReadyGenerationNumber,
      text: _input.text,
      drafts: _drafts,
      quote: ref.read(composerQuoteProvider)[sessionId],
    );
  }

  bool _matchesSendIntent(_SendToolbarIntent intent) =>
      mounted &&
      identical(_draftScope, intent.scope) &&
      _draftKey == intent.sessionId &&
      ref.read(currentSessionProvider) == intent.sessionId &&
      intent.client != null &&
      _sameConnection(intent.client!, intent.generation) &&
      intent.client!.mux.lastReadyGenerationNumber == intent.readyNumber &&
      _input.text == intent.text &&
      identical(_drafts, intent.drafts) &&
      ref.read(composerQuoteProvider)[intent.sessionId] == intent.quote;

  void _pickSendToolbarMode(SendMode mode) {
    final intent = _sendToolbar;
    if (intent == null) return;
    setState(() => _sendToolbar = null);
    if (!_matchesSendIntent(intent)) return;
    Feel.tick();
    unawaited(_send(mode: mode));
  }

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
    final sessionId = ref.read(currentSessionProvider);
    final running = sessionId != null && ref.read(chatProvider(sessionId)).running;
    if (!running) return (_dictateMore ?? _send)();
    // The choice belongs to the draft and connection that opened this menu.
    // A surviving sheet or toolbar must not send a newly selected conversation or draft.
    final intent = _captureSendIntent(sessionId);
    if (AppMotion.dynamicToolbar(context)) {
      setState(() => _sendToolbar = intent);
      return;
    }
    final mode = await showSendModeSheet(context, onDictate: _dictateMore);
    if (mode == null || !_matchesSendIntent(intent)) {
      return;
    }
    await _send(mode: mode);
  }

  /// 「立即发送」 / 「发送」 on a waiting message.
  Future<void> _sendNow(PendingPrompt prompt) async {
    final sessionId = ref.read(currentSessionProvider);
    if (sessionId == null) return;
    final client = ref.read(activeConnectionProvider).value?.client;
    if (client == null) return;
    final generation = client.mux.generation;
    final lost = await ref.read(chatProvider(sessionId).notifier).sendNow(prompt);
    if (_sameConnection(client, generation)) _giveBackLost(sessionId, lost);
  }

  /// A waiting message taken out to go again did not make it back: into the
  /// composer, like any send that failed.
  void _giveBackLost(String sessionId, List<PendingPrompt> lost) {
    final prompt = lost.firstOrNull;
    if (prompt == null) return;
    final (:quote, :body) = splitQuote(prompt.text);
    _giveBack(sessionId, quote == null ? prompt.text : body, prompt.attachments, quote: quote);
  }

  /// "撤回" on a queued message: out of the inbox and back into the composer
  /// (unless the person already started typing something new).
  Future<void> _withdraw(PendingPrompt prompt) async {
    final sessionId = ref.read(currentSessionProvider);
    if (sessionId == null) return;
    final client = ref.read(activeConnectionProvider).value?.client;
    if (client == null) return;
    final generation = client.mux.generation;
    final readyNumber = client.mux.lastReadyGenerationNumber;
    final ok = await ref.read(chatProvider(sessionId).notifier).withdrawQueued(prompt);
    if (!ok ||
        !mounted ||
        !_sameConnection(client, generation) ||
        client.mux.lastReadyGenerationNumber != readyNumber) {
      return;
    }
    if (_draftKey != sessionId) {
      // The queue removal succeeded, but its text still belongs to that chat.
      // Preserve an existing draft as a whole, including its quote.
      if (ref.read(draftStoreProvider).drafts[sessionId] == null) {
        _giveBackLost(sessionId, [prompt]);
      }
      return;
    }
    var restored = false;
    if (_input.text.trim().isEmpty && prompt.text.isNotEmpty) {
      final (:quote, :body) = splitQuote(prompt.text);
      if (quote != null && ref.read(composerQuoteProvider)[sessionId] == null) {
        ref.read(composerQuoteProvider.notifier).set(sessionId, quote);
      }
      _input.text = quote == null ? prompt.text : body;
      restored = true;
    }
    if (_drafts.isEmpty && prompt.attachments.isNotEmpty) {
      setState(() => _drafts = prompt.attachments);
      _saveDraft();
      restored = true;
    }
    if (restored) _focus.requestFocus();
    showBriefNotice(context, restored ? appL10n.chatWithdrawnEditable : appL10n.chatWithdrawn);
  }

  // ---------------------------------------------------------------------------
  // 附件

  Future<void> _attach() async {
    final room = maxAttachments - _drafts.length;
    final client = ref.read(activeConnectionProvider).value?.client;
    // A draft or connection that changes away and back still retires this pick.
    final scope = _draftScope;
    final generation = client?.mux.generation;
    final readyNumber = client?.mux.lastReadyGenerationNumber;
    var hostRetired = false;
    bool ownsDraft() =>
        mounted &&
        !hostRetired &&
        identical(_draftScope, scope) &&
        identical(ref.read(activeConnectionProvider).value?.client, client) &&
        identical(client?.mux.generation, generation) &&
        client?.mux.lastReadyGenerationNumber == readyNumber;
    // A derived connection can coalesce A -> B -> A before its next read.
    // Observe the selected Host directly for this picker attempt only.
    final hostChanges = ref.listenManual(activeHostProvider, (previous, next) {
      if (previous != next) hostRetired = true;
    });
    try {
      final sessionId = ref.read(currentSessionProvider);
      final usage = sessionId == null ? null : ref.read(sessionUsageProvider(sessionId));
      final choice = await showPlusPanel(
        context,
        files: canStageFiles(ref.read(activeConnectionProvider).value, ref.read(activeHostProvider)),
        sessionId: sessionId,
        contextUse: (fraction: usage?.contextFraction, used: usage?.contextTokens, window: usage?.contextWindow),
        generate: ref.read(mediaPluginProvider) != MediaPluginState.absent,
        call: !isDesktop,
      );
      if (choice is CallChoice) {
        if (ownsDraft() && mounted) await _startCall(ownsDraft);
        return;
      }
      if (choice is ContextChoice) {
        if (sessionId != null && ownsDraft()) _openUsage(sessionId, ref.read(chatProvider(sessionId)).model);
        return;
      }
      if (choice is GenerateChoice) {
        if (ownsDraft()) _enterGenerate();
        return;
      }
      if (choice is NativeToolChoice) {
        if (ownsDraft() && mounted) {
          final scope = DshGoScope(sessionId: ref.read(currentSessionProvider));
          unawaited(runNativeAction(context, ref, choice.action, scope: scope, composer: _nativeHost));
        }
        return;
      }
      if (choice is! AttachChoice || !ownsDraft()) return;
      if (room <= 0) {
        _toast(appL10n.chatAttachmentLimit(maxAttachments));
        return;
      }
      final source = choice.source;
      final picker = ref.read(attachmentPickerProvider);
      final PickedAttachments picked;
      try {
        picked = switch (source) {
          AttachSource.gallery => PickedAttachments(await picker.pickImages(limit: room)),
          AttachSource.camera => PickedAttachments([?await picker.takePhoto()]),
          AttachSource.files => await picker.pickFiles(limit: room, heldBytes: totalAttachmentBytes(_drafts)),
        };
      } on PlatformException catch (e) {
        if (!ownsDraft()) return;
        _toast(
          e.code.contains('denied') || e.code.contains('permission')
              ? appL10n.chatAttachmentPermission
              : chatErrorText(e, action: appL10n.chatOpenAttachmentFailed),
        );
        return;
      } catch (e) {
        if (!ownsDraft()) return;
        _toast(chatErrorText(e, action: appL10n.chatReadFailed));
        return;
      }
      if (!ownsDraft()) return;
      _addDrafts(picked.attachments, problem: picked.problem);
    } finally {
      hostChanges.close();
    }
  }

  /// An image from the keyboard (screenshot, sticker): into the tray, not sent.
  void _pasteContent(KeyboardInsertedContent content) {
    final picture = keyboardPicture(content);
    if (picture == null) return _toast(appL10n.chatReadImageFailed);
    _addDrafts([picture]);
  }

  /// Desktop Ctrl/Cmd+V or right-click Paste: reads clipboard files or image.
  /// Returns `false` when clipboard has no attachment so plain text pastes.
  Future<bool> _pasteDesktop() async {
    final connection = ref.read(activeConnectionProvider).value;
    final host = ref.read(activeHostProvider);
    final client = connection?.client;
    final scope = _draftScope;
    final generation = client?.mux.generation;
    final readyNumber = client?.mux.lastReadyGenerationNumber;
    var hostRetired = false;
    bool ownsDraft() =>
        mounted &&
        !hostRetired &&
        identical(_draftScope, scope) &&
        identical(ref.read(activeConnectionProvider).value?.client, client) &&
        identical(client?.mux.generation, generation) &&
        client?.mux.lastReadyGenerationNumber == readyNumber;
    final hostChanges = ref.listenManual(activeHostProvider, (previous, next) {
      if (previous != next) hostRetired = true;
    });
    try {
      final picked = await readDesktopClipboardAttachments(
        ref.read(desktopClipboardProvider),
        limit: maxAttachments - _drafts.length,
        heldBytes: totalAttachmentBytes(_drafts),
        imagesOnly: !canStageFiles(connection, host),
      );
      if (picked == null) return false;
      if (!ownsDraft()) return true;
      if (picked.attachments.isNotEmpty) Feel.tick();
      _addDrafts(picked.attachments, problem: picked.problem);
      return true;
    } finally {
      hostChanges.close();
    }
  }

  /// Files dropped onto the desktop chat window from Explorer.
  Future<void> _dropFiles(List<String> paths) async {
    if (paths.isEmpty) return;
    final connection = ref.read(activeConnectionProvider).value;
    final host = ref.read(activeHostProvider);
    final client = connection?.client;
    final scope = _draftScope;
    final generation = client?.mux.generation;
    final readyNumber = client?.mux.lastReadyGenerationNumber;
    var hostRetired = false;
    bool ownsDraft() =>
        mounted &&
        !hostRetired &&
        identical(_draftScope, scope) &&
        identical(ref.read(activeConnectionProvider).value?.client, client) &&
        identical(client?.mux.generation, generation) &&
        client?.mux.lastReadyGenerationNumber == readyNumber;
    final hostChanges = ref.listenManual(activeHostProvider, (previous, next) {
      if (previous != next) hostRetired = true;
    });
    try {
      final picked = await readAttachmentFilePaths(
        paths,
        limit: maxAttachments - _drafts.length,
        heldBytes: totalAttachmentBytes(_drafts),
        imagesOnly: !canStageFiles(connection, host),
      );
      if (!ownsDraft()) return;
      if (picked.attachments.isNotEmpty) Feel.tick();
      _addDrafts(picked.attachments, problem: picked.problem);
    } finally {
      hostChanges.close();
    }
  }

  void _addDrafts(List<DraftAttachment> picked, {String? problem}) {
    final (:ok, problem: said) = admitDrafts(_drafts, picked, problem: problem);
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

  // ---------------------------------------------------------------------------
  // 生成模式 (docs/design/media-generation.md §4.2)

  /// The last mode came from 编辑: the hint asks how to change it.
  bool _editing = false;

  /// This host can generate now: the plugin runs, its catalogue reads, and a
  /// configured service with its key offers a model (media-generation §4.3).
  bool get _generationOn =>
      ref.read(mediaPluginProvider) == MediaPluginState.ready && ref.read(mediaCatalogProvider).configured;

  /// Into generation mode for this conversation: its own mode if it has one,
  /// else the kind used last ([kind] picks one). A host that only offers the
  /// plugin gets 「在此主机上安装」; a catalogue that is missing, damaged or
  /// of an unknown version, 「生成模式不可用」 (chat goes on as usual).
  void _enterGenerate({GenerateKind? kind, bool edit = false}) {
    if (ref.read(mediaPluginProvider) != MediaPluginState.ready) {
      unawaited(showMediaInstallSheet(context));
      return;
    }
    final catalog = ref.read(mediaCatalogProvider);
    if (catalog.status == MediaCatalogStatus.loading) {
      _whenSettingsRead(() => _enterGenerate(kind: kind, edit: edit));
      return;
    }
    if (!catalog.usable) {
      unawaited(showMediaUnavailableSheet(context));
      return;
    }
    if (!catalog.configured) {
      unawaited(_configureMedia(kind: kind, edit: edit));
      return;
    }
    final modes = ref.read(generateModeProvider);
    // This conversation's own mode keeps its model even when the host no
    // longer has it (the sheet then asks); a fresh one starts on this host's.
    final own = modes.byKey[_draftKey];
    var params = own ?? (kind == null ? modes.start : modes.startOf(kind)).startOn(catalog);
    if (kind != null && params.kind != kind) params = modes.startOf(kind).startOn(catalog);
    // A kind the host has no model for: the one it has.
    final kinds = catalog.kinds;
    if (!kinds.contains(params.kind)) params = modes.startOf(kinds.first).startOn(catalog);
    ref.read(generateModeProvider.notifier).set(_draftKey, params.fitTo(catalog));
    setState(() => _editing = edit);
    _focus.requestFocus();
  }

  /// [then] once the engine settings (and with them the catalogue) are read,
  /// if this draft is still the one on screen.
  void _whenSettingsRead(VoidCallback then) {
    final key = _draftKey;
    unawaited(
      ref.read(engineSettingsProvider.future).then<void>((_) {}, onError: (Object _) {}).whenComplete(() {
        if (!mounted || _draftKey != key) return;
        if (ref.read(mediaCatalogProvider).status == MediaCatalogStatus.loading) return;
        then();
      }),
    );
  }

  /// The plugin is there with no service yet: 图像与视频 first, then the
  /// mode once a service is set up.
  Future<void> _configureMedia({GenerateKind? kind, bool edit = false}) async {
    final key = _draftKey;
    await Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const MediaSettingsPage()));
    if (!mounted || _draftKey != key || !ref.read(mediaCatalogProvider).configured) return;
    _enterGenerate(kind: kind, edit: edit);
  }

  /// A generation request back in the composer (编辑后重发): exactly its
  /// values become this conversation's mode, its model by marker or by a
  /// name only one choice has; otherwise the sheet asks (§4.6.5).
  void _restoreGenerate(GenerateHeader header) {
    ref
        .read(generateModeProvider.notifier)
        .set(_draftKey, GenerateParams.fromHeader(header, ref.read(mediaCatalogProvider)));
    setState(() => _editing = false);
  }

  /// × on the capsule: out of the mode; the text stays.
  void _exitGenerate() {
    ref.read(generateModeProvider.notifier).set(_draftKey, null);
    setState(() => _editing = false);
  }

  void _openGenerateSheet(GenerateParams params) {
    final key = _draftKey;
    unawaited(
      showGenerateSheet(
        context,
        params: params,
        onChanged: (next) {
          if (ref.read(generateModeProvider).byKey[key] != null) {
            ref.read(generateModeProvider.notifier).set(key, next);
          }
        },
      ),
    );
  }

  /// Whether [params] can go with [typed] and [drafts]; says why not.
  bool _generateReady(GenerateParams params, String typed, List<DraftAttachment> drafts) {
    if (typed.isEmpty) {
      _toast(appL10n.mediaNoDescription);
      return false;
    }
    // A model this host can't pin to one service is never guessed (§4.6.5).
    final model = ref.read(mediaCatalogProvider).resolve(params.model, params.kind)?.model;
    if (model == null) {
      _toast(appL10n.mediaPickModelFirst);
      return false;
    }
    final pictures = drafts.where((d) => d.isImage).length;
    if (pictures > 0 && model.maxRefs == 0) {
      _toast(appL10n.mediaNoRefs);
      return false;
    }
    if (params.isVideo && pictures >= 2 && !model.lastFrame) {
      _toast(appL10n.mediaNoLastFrame);
      return false;
    }
    if (pictures > model.maxRefs) {
      _toast(appL10n.mediaRefLimit(model.maxRefs));
      return false;
    }
    return true;
  }

  /// ↻ on a card: the same request again, as a new generation message — when
  /// the card's model pins one of this host's choices. Otherwise it is 修改:
  /// the person sees the values and picks.
  Future<void> _regenerateMedia(String sessionId, MediaMeta meta) async {
    final prompt = meta.prompt ?? '';
    if (prompt.trim().isEmpty) return;
    if (_generationOn) {
      final catalog = ref.read(mediaCatalogProvider);
      final params = GenerateParams.fromMeta(meta, catalog);
      final text = catalog.resolve(params.model, params.kind) == null ? null : params.tryMessage(prompt).text;
      if (text != null) {
        Feel.tick();
        await ref.read(chatProvider(sessionId).notifier).send(text);
        return;
      }
    }
    _reviseMedia(meta);
  }

  /// 修改: the card's description back in the composer as it was, in
  /// generation mode with the card's values where this host can generate.
  void _reviseMedia(MediaMeta meta) {
    final prompt = meta.prompt ?? '';
    if (prompt.trim().isEmpty) return;
    if (_generationOn) {
      ref
          .read(generateModeProvider.notifier)
          .set(_draftKey, GenerateParams.fromMeta(meta, ref.read(mediaCatalogProvider)));
      setState(() => _editing = false);
    }
    _compose(prompt, restoreMode: false);
  }

  /// ⋯ › 编辑 / 做成视频: the picture into the tray, generation mode on.
  Future<void> _reuseMedia(String sessionId, MediaMeta meta, MediaItem item, {required bool video}) async {
    final scope = _draftScope;
    try {
      final bytes = await mediaItemBytes(ref, sessionId, item);
      if (!mounted || !identical(scope, _draftScope)) return;
      _addDrafts([DraftAttachment.sniff(item.name, bytes)]);
      _enterGenerate(kind: video ? GenerateKind.video : GenerateKind.image, edit: !video);
    } catch (e) {
      if (mounted) _toast(chatErrorText(e, action: appL10n.chatReadImageFailed));
    }
  }

  Future<void> _pickNewChatFolder() async {
    final scope = _draftScope;
    final host = ref.read(activeHostProvider);
    bool current() =>
        mounted &&
        identical(scope, _draftScope) &&
        ref.read(activeHostProvider) == host &&
        ref.read(currentSessionProvider) == null;
    final view = ref.read(drawerViewProvider);
    final selected = ref.read(pendingSessionFolderProvider);
    final pick = await showMoveToFolderSheet(
      context,
      folders: view.folders,
      counts: {for (final f in view.folders) f.id: f.sessionIds.length},
      currentFolder: selected,
      anyFiled: selected != null,
      title: context.l10n.shellFolders,
      allowCreate: false,
    );
    if (pick == null || !current()) return;
    final String? folderId;
    switch (pick) {
      case PickFolder(:final folderId):
        if (ref.read(drawerViewProvider).byId(folderId) == null) return;
        ref.read(pendingSessionFolderProvider.notifier).select(folderId);
        return;
      case PickNoFolder():
        folderId = null;
      case PickNewFolder():
        return;
    }
    ref.read(pendingSessionFolderProvider.notifier).select(folderId);
  }

  // ---------------------------------------------------------------------------
  // 斜杠指令

  List<SlashCommand> get _commands => ref.read(slashCommandsProvider(ref.read(currentSessionProvider)));

  /// What sending [text] means as a command: an exact name runs as typed;
  /// a partial name picks the palette's first row (`picked`). Null = a
  /// normal message (not a command line, or an unknown name with input,
  /// such as a path).
  (SlashCommand, String, bool)? _slashFor(String text) {
    final input = parseSlashInput(text);
    if (input == null) return null;
    final commands = _commands;
    final exact = resolveSlashCommand(commands, input.token);
    // `/skill …` is a message: the Host loads the skill from its text.
    if (exact?.kind == SlashCommandKind.skill) return null;
    if (exact != null) {
      return (exact, '/${exact.name}${input.rest ?? ''}', false);
    }
    if (input.hasArgs) return null;
    if (_handedSkills.contains(input.token)) return null;
    final matches = filterSlashCommands(commands, input.token);
    if (matches.isEmpty) return null;
    return (matches.first, '/${matches.first.name}', true);
  }

  /// A row picked in the palette: app commands and commands without input run
  /// now; commands that take input go into the composer for the arguments.
  void _pick(SlashCommand command, {bool atCaret = true}) {
    _dismissSlashPalette();
    final value = _input.value;
    final caret = atCaret && value.selection.isValid ? value.selection.end : value.text.length;
    final (:leading, :suffix) = slashCompletionContext(_commands, value.text, caret);
    if (slashPickInsertsText(command, hasSuffix: suffix.isNotEmpty)) {
      final prefix = '${value.text.substring(0, leading)}/${command.name}';
      final separator = suffix.isEmpty || !RegExp(r'^\s').hasMatch(suffix) ? ' ' : '';
      final text = '$prefix$separator$suffix';
      _input.value = TextEditingValue(
        text: text,
        selection: TextSelection.collapsed(offset: (prefix.length + 1).clamp(0, text.length)),
      );
      _focus.requestFocus();
      return;
    }
    _runSlash(command, '/${command.name}');
  }

  Future<void> _runSlash(SlashCommand command, String line) async {
    Feel.tick();
    switch (command.kind) {
      case SlashCommandKind.app:
        _input.clear();
        switch (command.name) {
          case 'new':
            ref.read(currentSessionProvider.notifier).select(null);
          case 'model':
            await _showModelSheet();
          case 'features':
            await Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const AllFeaturesPage()));
          case 'terminal':
            await openTerminal(context, ref, sessionId: ref.read(currentSessionProvider));
          case 'export':
            final sessionId = ref.read(currentSessionProvider);
            if (sessionId == null) {
              _toast(appL10n.chatOpenChatFirst);
              return;
            }
            await Navigator.of(context)
                .push(MaterialPageRoute<void>(builder: (_) => SessionExportPage(sessionId: sessionId)));
        }
      case SlashCommandKind.skill:
        _pick(command);
      case SlashCommandKind.plugin:
        final native = command.nativeCommand;
        if (native == null) return;
        final rest = parseSlashInput(line)?.rest?.trim() ?? '';
        _input.clear();
        await runNativeSlashCommand(
          context,
          ref,
          native,
          args: rest,
          sessionId: ref.read(currentSessionProvider),
          backend: 'dsh',
          composer: _nativeHost,
        );
      case SlashCommandKind.host:
        final client = ref.read(activeConnectionProvider).value?.client;
        if (client == null) return;
        final generation = client.mux.generation;
        final scope = _draftScope;
        final text = _input.text;
        final drafts = _drafts;
        final quote = ref.read(composerQuoteProvider)[_draftKey];
        bool ownsDraft() => identical(_draftScope, scope) && _sameConnection(client, generation);
        final sessionId = await _ensureSession(isCurrent: ownsDraft);
        if (sessionId == null ||
            !ownsDraft() ||
            _draftKey != sessionId ||
            _input.text != text ||
            !identical(_drafts, drafts) ||
            ref.read(composerQuoteProvider)[sessionId] != quote) {
          return;
        }
        _input.clear();
        await ref.read(chatProvider(sessionId).notifier).runCommand(line);
    }
  }

  void _openUsage(String sessionId, ModelSelection? model) {
    final turns = ref.read(chatProvider(sessionId)).turns;
    showUsageSheet(context, sessionId: sessionId, model: model, speed: speedFigure(tracesTokensPerSecond(turns)));
  }

  /// The header's 语音通话 key: a call with the conversation on screen.
  void _callFromHeader() {
    Feel.tick();
    final scope = _draftScope;
    unawaited(_startCall(() => mounted && identical(_draftScope, scope)));
  }

  /// 「语音通话」 with this conversation (a new chat gets its conversation
  /// with the first thing said); [ownsDraft]: still the conversation it was asked from.
  Future<void> _startCall(bool Function() ownsDraft) async {
    final host = ref.read(activeHostProvider);
    // Dictation gives the microphone back first (what it heard so far goes, as on a draft switch).
    await _voice.cancel();
    if (!mounted || !ownsDraft() || ref.read(activeHostProvider) != host) return;
    final sessionId = ref.read(currentSessionProvider);
    final listed = sessionId == null ? null : ref.read(chatProvider(sessionId)).title;
    final title = listed != null && listed.trim().isNotEmpty ? chatTitleShown(listed.trim()) : appL10n.commonNewChat;
    // The call stays with the conversation it began in, whatever is opened meanwhile.
    var pinned = sessionId;
    unawaited(
      openChatCall(
        context,
        title: title,
        session: () async {
          // Another host now: its conversation of the same id is not this call's.
          if (!mounted || ref.read(activeHostProvider) != host) return null;
          final id = pinned;
          if (id == null) {
            // Begun on the new-chat screen: another conversation opened since is not this call's.
            if (ref.read(currentSessionProvider) != null) return null;
            String? created;
            final made = await _ensureSession(isCurrent: () => mounted, onCreated: (id) => created = id);
            // Made but its picks failed to apply: still this call's, the next line retries them.
            pinned = made ?? created;
            return made;
          }
          // Picks it still owes (a failed apply on the new-chat screen) are settled before it is spoken to.
          final owed = ref.read(owedSetupsProvider.notifier).of(host, id);
          if (owed != null && !await _applyOwedSetup(host, id, owed, () => mounted)) return null;
          return id;
        },
      ),
    );
  }

  /// The stop key; what waits in the inbox goes right away (see
  /// [ChatController.cancel]).
  Future<void> _stop() async {
    final sessionId = ref.read(currentSessionProvider);
    if (sessionId == null) return;
    final client = ref.read(activeConnectionProvider).value?.client;
    if (client == null) return;
    final generation = client.mux.generation;
    final lost = await ref.read(chatProvider(sessionId).notifier).cancel();
    if (_sameConnection(client, generation)) _giveBackLost(sessionId, lost);
  }

  /// The engine could not be reached: try again.
  void _reconnect() {
    final host = ref.read(activeHostProvider);
    if (host.kind == HostKind.local) {
      ref.invalidate(localConnectionProvider);
    } else {
      ref.read(remoteConnectionProvider(host).notifier).retry();
    }
  }

  void _onSuggestion(ChatSuggestion suggestion) {
    _input.value = TextEditingValue(
      text: suggestion.prompt,
      selection: TextSelection.collapsed(offset: suggestion.prompt.length),
    );
    _focus.requestFocus();
  }

  Future<void> _showModelSheet() {
    final sessionId = ref.read(currentSessionProvider);
    final selection = sessionId == null ? ref.read(pendingModelProvider) : ref.read(chatProvider(sessionId)).model;
    return showModelSheet(
      context,
      current: selection ?? ref.read(currentModelCatalogProvider)?.defaultSelection,
      onSelected: _modelTarget(),
    );
  }

  /// 「换模型」 after the engine refused the model. DSH follows the official
  /// model listing, so the catalog read earlier may be stale: read it again.
  void _switchModel() {
    ref.invalidate(modelCatalogProvider);
    unawaited(_showModelSheet());
  }

  /// Where a model picked in a sheet opened now goes: the conversation open
  /// now (with none, the next new chat), on this host. The sheet can outlive
  /// that — the conversation deleted on the host while the catalog is read
  /// again, another conversation or host chosen — and a pick then goes to
  /// neither, rather than to whatever is open by then.
  ValueChanged<ModelSelection> _modelTarget() {
    final scope = ref.read(modelSelectionScopeProvider);
    final client = ref.read(activeConnectionProvider).value?.client;
    final generation = client?.mux.generation;
    final sessionId = ref.read(currentSessionProvider);
    return (selection) {
      if (!mounted ||
          client == null ||
          !_sameConnection(client, generation) ||
          ref.read(activeConnectionProvider).isLoading ||
          ref.read(activeConnectionProvider).hasError ||
          !identical(ref.read(modelSelectionScopeProvider), scope) ||
          ref.read(currentSessionProvider) != sessionId) {
        return;
      }
      if (sessionId == null) {
        ref.read(pendingModelProvider.notifier).select(selection);
      } else {
        // A newer pick replaces a model still owed from the new-chat screen.
        ref.read(owedSetupsProvider.notifier).dropModel(ref.read(activeHostProvider), sessionId);
        ref.read(chatProvider(sessionId).notifier).setModel(selection);
      }
    };
  }

  /// What a host without DSH offers: start/install on a computer, open external agents on SSH,
  /// or show an explanatory message on agents-only DSH Remote hosts.
  ChatIdleAction _noDshAction(HostRef host) {
    final l10n = context.l10n;
    final link = ref.read(hostLinkProvider(host));
    final ComputerLink? computerLink = switch (link) {
      ComputerLink() => link,
      UnifiedComputerLink() => link.activeComputerLink,
      _ => null,
    };
    if (computerLink != null) {
      final install = !computerLink.dshInstalled;
      return ChatIdleAction(
        message: install ? l10n.computerNoDshTitle : l10n.computerDshIdleTitle,
        label: install ? l10n.computerInstallDsh : l10n.computerStartDsh,
        onTap: () async {
          final messenger = ScaffoldMessenger.maybeOf(context);
          try {
            await computerLink.useDsh(install: install);
          } catch (e) {
            messenger?.showSnackBar(SnackBar(content: Text(l10n.computerDshFailed('$e'))));
          }
        },
      );
    }
    if (host.kind == HostKind.ssh) {
      return ChatIdleAction(
        message: l10n.remoteAgentsOnlyConnected,
        label: l10n.agentBackendGroup,
        onTap: () => unawaited(Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const AgentsPage()))),
      );
    }
    return ChatIdleAction(message: l10n.computerNoDshTitle);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final sessionId = ref.watch(currentSessionProvider);
    final connAsync = ref.watch(activeConnectionProvider);
    final conn = connAsync.value;
    final host = ref.watch(activeHostProvider);
    // A computer without DSH is connected for its agents, not for conversations.
    final connected = conn != null && conn.hasDsh;
    final local = host.isLocal;
    final starting = local && ref.watch(localRuntimeProvider.select((s) => s.status.phase == RuntimePhase.starting));
    final tidying = starting && ref.watch(localRuntimeProvider.select((s) => s.status.tidyingFiles));
    // The engine stopped on its own: the failure card above the empty state
    // carries the recovery, so the empty state offers no second one.
    final failureCard = local && ref.watch(localRuntimeProvider.select((s) => EngineFailureCard.visibleFor(s.status)));
    // 本机 down for good: no runtime (notInstalled), or stopped with auto
    // start off (installed). Null otherwise.
    final localMaintenance = local && ref.watch(localRuntimeProvider.select((s) => s.status.rootMaintenanceEnabled));
    final localIdle = local && !failureCard
        ? ref.watch(
            localRuntimeProvider.select(
              (s) => s.status.runtimeMissing
                  ? RuntimePhase.notInstalled
                  : s.status.phase == RuntimePhase.installed
                  ? RuntimePhase.installed
                  : null,
            ),
          )
        : null;
    final idle = localMaintenance
        ? ChatIdleAction(
            message: l10n.fileSharingBannerTitle,
            label: l10n.fileSharingBannerExitAndStart,
            onTap: () => unawaited(FileSharingActions.disableRootMaintenance(context, restart: true)),
          )
        : switch (localIdle) {
            RuntimePhase.notInstalled => switch (localMissingCopy(
              l10n,
              available: ref.watch(localRuntimeProvider.select((s) => s.available)),
            )) {
              final copy => ChatIdleAction(
                message: copy.title,
                label: copy.action,
                onTap: () => unawaited(openLocalInstall(context)),
              ),
            },
            RuntimePhase.installed => ChatIdleAction(
              message: l10n.shellEngineNotRunning,
              label: l10n.shellStartEngine,
              onTap: () => unawaited(EngineControl.ensureStarted(ProviderScope.containerOf(context, listen: false))),
            ),
            _ => null,
          };
    // A conversation open with nothing loaded while 本机 is down (a cold
    // start back into the last one, auto start off): the empty page with its
    // one fix rather than a blank list.
    final idleBlank =
        idle != null && sessionId != null && ref.watch(chatProvider(sessionId).select((s) => s.items.isEmpty));

    final enhanceState = ref.watch(promptEnhanceProvider);
    // 只盯顶栏 / 输入条需要的几个字段:流式增量不重建整页。
    final chat = sessionId == null
        ? null
        : ref.watch(
            chatProvider(sessionId).select(
              (s) => (
                title: s.title,
                running: s.running,
                stopping: s.stopping,
                streamLost: s.streamLost,
                syncing: s.syncing,
                resyncing: s.resyncing,
                controlReady: s.controlReady,
                connection: s.connection,
                approval: s.openApproval,
                question: s.questions.firstOrNull,
                singleQuestion: s.singleQuestion != null,
                model: s.model,
                error: s.error,
                errorDetail: s.errorDetail,
                syncError: s.syncError,
                defaultModelSaveFailed: s.defaultModelSaveFailed,
                notice: s.notice,
                autoApprove: s.autoApprove,
              ),
            ),
          );
    final listedTitle = sessionId == null
        ? null
        : ref.watch(
            sessionsProvider.select((async) => async.value?.where((s) => s.sessionId == sessionId).firstOrNull?.title),
          );
    final pendingModel = ref.watch(pendingModelProvider);
    final newFolder = sessionId == null
        ? ref.watch(drawerViewProvider).byId(ref.watch(pendingSessionFolderProvider))
        : null;
    final hasFolders = sessionId == null && ref.watch(drawerViewProvider).folders.isNotEmpty;
    final commands = ref.watch(slashCommandsProvider(sessionId));
    final contextFraction = sessionId == null
        ? null
        : ref.watch(sessionUsageProvider(sessionId).select((u) => u.contextFraction));
    // 「帮我修复」: a fresh chat with the repair prompt in the composer,
    // not sent — the person reads it first.
    ref.listen(repairDraftProvider, (_, next) {
      if (next != null) _takeRepairDraft();
    });
    ref.listen(composerInsertProvider, (_, next) {
      if (next != null) _takeComposerInsert();
    });
    // Heard while providers refresh: switching the conversation right there
    // would rebuild the ones already refreshed this frame.
    ref.listen(readyComposeProvider, (_, next) {
      if (next != null) scheduleMicrotask(_takeCompose);
    });
    if (sessionId != null) {
      // A finished turn spent money: re-read the balance (throttled).
      ref.listen(chatProvider(sessionId).select((s) => s.running), (previous, running) {
        if (running) {
          _spoken = null;
        } else if (previous == true) {
          _dismissSendToolbar();
          final last = ref.read(chatProvider(sessionId)).turns.lastOrNull;
          final end = turnEndOf(last);
          _spoken = switch (end) {
            AlertKind.stopped => l10n.commonStopped,
            AlertKind.done => l10n.chatTurnCompleted,
            _ => l10n.chatTurnError,
          };
          // 声音与触感, while this conversation is the page in front (under a sheet the alerts
          // say it, notify_state.dart): a failure always; a finish in full only after a turn
          // long enough to have looked away from, else barely; a stop was the person's own, felt
          // and heard at the stop key (composer.dart).
          if (ModalRoute.isCurrentOf(context) ?? true) feelTurnEnd(end, last?.duration);
          ref.read(balanceProvider.notifier).refresh();
        }
      });
      // Something waits on the person in the conversation they are looking at (a call's too):
      // felt here exactly when the alerts don't deliver it (isViewedChat, notify_state.dart).
      bool viewed() => isViewedChat(ref.read(viewedChatProvider), host, sessionId);
      ref.listen(chatProvider(sessionId).select((s) => s.openApproval?.eventId), (previous, next) {
        if (next != null && next != previous && viewed()) AlertKind.approval.feel();
      });
      ref.listen(chatProvider(sessionId).select((s) => s.questions.lastOrNull?.eventId), (previous, next) {
        if (next != null && next != previous && viewed()) AlertKind.question.feel();
      });
      bool inFront() => ModalRoute.isCurrentOf(context) ?? true;
      // The reply coming in, felt while this page is the one in front: its words, its paragraphs
      // and code, its tools starting and coming back.
      ref.listen(chatProvider(sessionId).select((s) => streamingReplyText(s.items)), (previous, next) {
        if (next == null) return _texture.reset();
        final beat = _texture.next(next);
        if (beat != null && inFront()) Feel.stream(beat);
      });
      ref.listen(chatProvider(sessionId).select((s) => toolBeats(s.items)), (previous, next) {
        if (previous == null || !ref.read(chatProvider(sessionId)).running || !inFront()) return;
        feelToolBeats(previous, next);
      });
    }

    final title = switch (chat?.title ?? listedTitle) {
      final t? when t.trim().isNotEmpty => chatTitleShown(t.trim()),
      _ => l10n.commonNewChat,
    };
    final approval = chat?.approval;
    final question = chat?.question;
    final remoteStatus = local ? null : watchHostStatus(ref, host, showRelayPath: true);
    // The link and the conversation recover separately, even on the same client.
    final linkReady = remoteStatus?.tone == StatusTone.ok;
    // The live region reads out what is waiting, or how the turn ended.
    final spoken = approval != null
        ? approvalText(approval)
        : question != null
        ? questionText(question)
        : _spoken;
    final sessionStatus = connected && (local || linkReady)
        ? _sessionStatus(
            remote: !local,
            streamLost: chat?.streamLost ?? false,
            syncing: chat?.syncing ?? false,
            connection: chat?.connection,
            running: chat?.running ?? false,
            stopping: chat?.stopping ?? false,
            waiting: approval != null
                ? l10n.commonWaitingApproval
                : question != null
                ? l10n.commonWaitingAnswer
                : null,
            spoken: spoken,
          )
        : null;
    final status = switch (remoteStatus) {
      final remote? => HeaderStatus(
        remote.tone,
        remote.label,
        spoken: linkReady && sessionStatus == null ? spoken : null,
      ),
      null when sessionStatus != null => sessionStatus,
      null when conn != null => HeaderStatus(StatusTone.ok, conn.label, spoken: spoken),
      _ => _localOfflineStatus(
        starting: starting,
        connecting: connAsync.isLoading,
        idleLabel: localMaintenance
            ? l10n.fileSharingEngineLocked
            : switch (localIdle) {
                RuntimePhase.notInstalled => l10n.phoneEngineNotInstalled,
                RuntimePhase.installed => l10n.commonStopped,
                _ => null,
              },
      ),
    };
    final viewport = ChatViewport.of(context);
    final narrow = viewport.narrow;
    // Where a new conversation starts (the drawer's workspace, else the one a
    // remote host falls back to, so the host's start directory is never silent).
    final newChat = sessionId == null;
    final workspace =
        ref.watch(selectedWorkspaceProvider) ?? (newChat ? ref.watch(recentWorkspaceForNewChatProvider) : null);
    final inHostDefault = newChat && workspace == null && ref.watch(newChatInHostDefaultProvider);
    // A one-shot subagent takes no messages: DSH Web shows it read-only.
    final readOnly =
        sessionId != null &&
        ref.watch(subagentParentProvider(sessionId).select((p) => p?.address.mode == SubagentMode.oneShot));
    // A subagent conversation: 「‹ 上级对话」 takes the menu key's place, so
    // the 新对话 key would have nothing to mirror.
    final isChild = sessionId != null && ref.watch(subagentParentProvider(sessionId).select((p) => p != null));
    // A dev server still running after the turn: said under the title, as DSH Web's header does.
    final liveJobs = sessionId == null
        ? 0
        : ref.watch(jobsProvider(sessionId).select((jobs) => jobs.value?.where((job) => job.live).length ?? 0));
    // Commands running on another computer: that computer and its folder
    // take the folder's place, since the folder is the one over there. Only
    // the phone's engine runs on the phone's saved computers, so the header
    // asks only then; elsewhere the side panel row shows it.
    final canRunElsewhere = local && ref.watch(hostsProvider.select((hosts) => hosts.ssh.isNotEmpty));
    final execHost = sessionId == null || !canRunElsewhere ? null : ref.watch(execHostStateProvider(sessionId)).value;
    final headerDetails = [
      if (!local) hostLabel(host.kind, ref.watch(hostNameProvider(host))),
      if (liveJobs > 0) l10n.chatHeaderJobs(liveJobs),
      if (execHost != null && execHost.selection != null)
        execHostLabel(l10n, execHost, phone: local)
      else if (narrow && !isChild)
        ?folderLabel(
          ref.watch(
            sessionsProvider.select(
              (s) => s.value?.where((session) => session.sessionId == sessionId).firstOrNull?.cwd,
            ),
          ),
        ),
    ];
    // 生成模式: this conversation's, and what the host can do.
    final generate = ref.watch(generateModeProvider.select((m) => m.byKey[_draftKey]));
    final mediaReady = ref.watch(mediaPluginProvider) == MediaPluginState.ready;
    // What the catalogue really offers here (§4.3): a picture can go in as a
    // reference, or as a video's first frame, only where a model takes one.
    final mediaEdit =
        mediaReady &&
        ref.watch(
          mediaCatalogProvider.select((c) => c.of(GenerateKind.image).any((e) => e.model.edit || e.model.maxRefs > 0)),
        );
    final mediaVideo =
        mediaReady &&
        ref.watch(
          mediaCatalogProvider.select(
            (c) => c.of(GenerateKind.video).any((e) => e.model.firstFrame || e.model.maxRefs > 0),
          ),
        );
    final generateModel = generate == null
        ? null
        : ref.watch(mediaCatalogProvider.select((c) => c.resolve(generate.model, generate.kind)?.model));
    // 引用追问: the passage waiting above this conversation's composer.
    final quote = ref.watch(composerQuoteProvider.select((quotes) => quotes[_draftKey]));
    // Mirror _send for ordinary text; attachments, quotes and generation
    // stay messages even while a question is waiting.
    final answerInComposer =
        (chat?.singleQuestion ?? false) && approval == null && _drafts.isEmpty && quote == null && generate == null;
    final modelDefaultWarning = sessionId != null && chat?.error == null && (chat?.defaultModelSaveFailed ?? false);
    final error = sessionId == null
        ? _localError?.text
        : chat?.error ?? (modelDefaultWarning ? l10n.engineModelDefaultSaveFailed : null);
    final errorDetail = sessionId == null ? _localError?.detail : chat?.errorDetail;
    // An error wins the slot; a notice shows when there is none.
    final notice = error == null && sessionId != null ? chat?.notice : null;
    // A phone on its side typing: the header and the dock step aside.
    final typing = ChatChrome.typingOf(context);
    // 「自动允许中」/「完全权限」 ride on the bar right above the composer, not a
    // row of their own: beside the activity strip while a reply generates, at
    // the start of the capsule row otherwise. Their own row only where neither
    // shows (read only; a phone on its side typing folds both away).
    final running = chat?.running ?? false;
    final pillsBesideStrip = sessionId != null && running && !typing;
    final pillsInCapsules = !readOnly && !running && !typing;
    final composerPills = _composerPills(
      sessionId,
      autoApprove: chat?.autoApprove ?? false,
      generate: readOnly ? null : generate,
      risk: !pillsBesideStrip,
    );
    final headerHeight = ChatChrome.headerHeightOf(context, typing: typing);

    Widget backdrop(Widget child) {
      final framed = widget.backdrop ? WallpaperBackdrop(child: child) : child;
      return _toTop == null ? framed : PrimaryScrollController(controller: _toTop, child: framed);
    }

    final screen = AnnotatedRegion<SystemUiOverlayStyle>(
      value: dshSystemOverlay(Theme.of(context).brightness),
      child: backdrop(
        Scaffold(
          backgroundColor: Colors.transparent,
          resizeToAvoidBottomInset: true,
          // The pet stands over the page on the capsules above the
          // composer (they report themselves with PetPerch).
          body: NativeComposerScope(
            host: _nativeHost,
            ref: ref,
            child: PetStage(
              sessionId: sessionId,
              aside: typing,
              child: ChatChrome(
                edges: _edges,
                veiled: sessionId != null && !idleBlank,
                aside: typing,
                body: sessionId == null || idleBlank
                    ? Padding(
                        padding: EdgeInsets.only(top: headerHeight, bottom: ChatLayout.overlap),
                        child: Align(
                          alignment: const Alignment(0, -0.25),
                          child: SingleChildScrollView(
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                // The on-device engine stopped on its
                                // own (a remote host has its own errors).
                                if (failureCard) const EngineFailureCard(padding: EdgeInsets.fromLTRB(16, 0, 16, 20)),
                                ChatEmptyState(
                                  connected: connected,
                                  suggestions: ref.watch(settingsProvider.select((s) => s.chatSuggestions))
                                      ? mergedEmptyStateSuggestions(
                                          context,
                                          ref,
                                          defaults: defaultSuggestions,
                                          backend: 'dsh',
                                          sessionId: sessionId,
                                        )
                                      : const [],
                                  tips: defaultTips(hidden: ref.watch(slimModeProvider.select((s) => s.hidden))),
                                  connecting: connAsync.isLoading,
                                  starting: starting,
                                  tidying: tidying,
                                  idle: idle ?? (conn != null && !conn.hasDsh ? _noDshAction(host) : null),
                                  onReconnect: connAsync.hasError && !connAsync.isLoading && !failureCard
                                      ? _reconnect
                                      : null,
                                  onSuggestion: _onSuggestion,
                                  options: NewChatOptions(
                                    folderLabel: !hasFolders
                                        ? null
                                        : newFolder == null
                                        ? context.l10n.shellFolders
                                        : context.l10n.shellFolderLabel(newFolder.name),
                                    onFolder: hasFolders ? _pickNewChatFolder : null,
                                  ),
                                  workspace: workspace != null
                                      ? workspaceTitle(workspace)
                                      : inHostDefault
                                      ? context.l10n.viewEmptyHostDefaultDirectory
                                      : null,
                                  onWorkspace: () => showWorkspaceSheet(
                                    context,
                                    onManage: () =>
                                        Navigator.of(context)
                                            .push(MaterialPageRoute<void>(builder: (_) => const WorkspacesPage())),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      )
                    : ChatTextScale(
                        child: MediaCardActions(
                          regenerate: readOnly ? null : (meta) => unawaited(_regenerateMedia(sessionId, meta)),
                          revise: readOnly || !mediaReady ? null : _reviseMedia,
                          edit: readOnly || !mediaEdit
                              ? null
                              : (meta, item) => unawaited(_reuseMedia(sessionId, meta, item, video: false)),
                          makeVideo: readOnly || !mediaVideo
                              ? null
                              : (meta, item) => unawaited(_reuseMedia(sessionId, meta, item, video: true)),
                          // Keyed by conversation: opening another one fades it in.
                          child: FluidFadeIn(
                            key: ValueKey(sessionId),
                            child: NotificationListener<ScrollMetricsNotification>(
                              onNotification: (n) {
                                if (n.depth == 0) _edges.reportBottom(n.metrics);
                                return false;
                              },
                              child: NotificationListener<ScrollNotification>(
                                onNotification: (n) {
                                  if (n.depth == 0) _edges.reportBottom(n.metrics);
                                  return false;
                                },
                                child: ChatList(
                                  key: ValueKey(sessionId),
                                  sessionId: sessionId,
                                  toTop: _toTop,
                                  topInset: headerHeight,
                                  bottomInset: ChatLayout.overlap,
                                  scrolledUnder: _edges.scrolledUnder,
                                  onWithdraw: _withdraw,
                                  onSendNow: _sendNow,
                                  onEditPrompt: _compose,
                                  onResend: _resend,
                                  onQuote: readOnly ? null : (passage) => _quote(sessionId, passage),
                                  onToast: _composerToast,
                                  onSwitchModel: readOnly ? null : _switchModel,
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                pluginOverlay: _ZeroInsetPluginOverlay(sessionId: sessionId),
                header: ChatHeader(
                  scrolledUnder: sessionId == null ? null : _edges.scrolledUnder,
                  title: title,
                  status: status,
                  sessionStatus: local ? null : sessionStatus,
                  detail: headerDetails.isEmpty ? null : headerDetails.join(' · '),
                  sessionId: sessionId,
                  backend: 'dsh',
                  onOpenDrawer: widget.onOpenDrawer,
                  back: widget.back,
                  onNewChat: sessionId == null || isChild || widget.back != null
                      ? null
                      : () {
                          Feel.tick();
                          ref.read(currentSessionProvider.notifier).select(null);
                        },
                  onCall: isChild || isDesktop ? null : _callFromHeader,
                  // The title pill opens the whole session's details (on a
                  // wide window it folds and unfolds the panel beside us).
                  onTitleTap: sessionId == null ? null : () => SessionDetailPage.open(context, sessionId, toggle: true),
                  // A phone's conversation has no room for it beside its title: the
                  // model is shown and picked at the composer's foot while typing.
                  // A new chat's title is only 「新对话」, so the model takes the
                  // header's right like on a wide window — picked before typing,
                  // once there is an engine to send to.
                  trailing: narrow && (sessionId != null || !connected)
                      ? null
                      : ModelChip(
                          selection: sessionId == null ? pendingModel : chat?.model,
                          onSelected: _modelTarget(),
                          grouped: true,
                        ),
                ),
                palette: ListenableBuilder(
                  listenable: Listenable.merge([_slashDraft, _mentions]),
                  builder: (context, _) {
                    // The `@` word at the caret wins over a "/" line.
                    final editing = _fullscreenDraft && !readOnly;
                    final live = connected && !readOnly && !editing;
                    final mention = live && _mentions.isOpen;
                    final content = live && !mention ? _slashContent(commands) : null;
                    // The pet steps aside while a panel is up.
                    final sendToolbarOpen =
                        _sendToolbar != null &&
                        !readOnly &&
                        connected &&
                        (chat?.running ?? false) &&
                        AppMotion.dynamicToolbar(context);
                    return PopScope<Object?>(
                      canPop: !editing && content == null && !sendToolbarOpen,
                      onPopInvokedWithResult: (didPop, _) {
                        if (!didPop) {
                          if (editing) {
                            _setDraftEditor(false);
                          } else if (sendToolbarOpen) {
                            _dismissSendToolbar();
                          } else {
                            _dismissSlashPalette();
                          }
                        }
                      },
                      child: PaletteSwitcher(
                        active: mention || content != null,
                        child: mention
                            ? MentionPicker(key: const ValueKey('mention'), controller: _mentions)
                            : content == null
                            ? const SizedBox(key: ValueKey('none'), width: double.infinity)
                            : TextFieldTapRegion(
                                key: ValueKey(content is PaletteHint),
                                groupId: _composerGroup,
                                onTapOutside: (_) => _dismissSlashPalette(),
                                child: SlashPalette(content: content, onPick: _pick),
                              ),
                      ),
                    );
                  },
                ),
                composer: [
                  // Banners are capsules too: the pet stands on
                  // the topmost one (an empty slot is 0 high).
                  PetPerch(
                    kind: PerchKind.banner,
                    child: SmoothSize(
                      duration: AppMotion.of(context, AppMotion.standard),
                      curve: AppMotion.std,
                      alignment: Alignment.bottomCenter,
                      child: connected && sessionId != null && !(chat?.controlReady ?? true)
                          ? Padding(
                              padding: const EdgeInsets.only(bottom: 8),
                              child: ErrorBanner(
                                maxLines: null,
                                info: !(chat?.streamLost ?? false),
                                message: chat?.streamLost ?? false
                                    ? chat?.syncError ?? l10n.stateChatSyncInterrupted
                                    : l10n.stateChatSynchronizing,
                                action: chat?.resyncing ?? false
                                    ? null
                                    : (
                                        label: l10n.stateChatSyncRetry,
                                        onPressed: () {
                                          unawaited(ref.read(chatProvider(sessionId).notifier).resync());
                                        },
                                      ),
                              ),
                            )
                          : error == null && notice == null
                          ? const SizedBox(width: double.infinity)
                          : notice != null
                          ? Padding(
                              padding: const EdgeInsets.only(bottom: 8),
                              child: ErrorBanner(
                                info: true,
                                message: notice,
                                onDismiss: () => ref.read(chatProvider(sessionId!).notifier).dismissNotice(),
                              ),
                            )
                          : Padding(
                              padding: const EdgeInsets.only(bottom: 8),
                              child: ErrorBanner(
                                message: error!,
                                details: errorDetail,
                                onDismiss: () {
                                  if (sessionId == null) {
                                    setState(() => _localError = null);
                                  } else if (modelDefaultWarning) {
                                    ref.read(chatProvider(sessionId).notifier).dismissDefaultModelSaveWarning();
                                  } else {
                                    ref.read(chatProvider(sessionId).notifier).dismissError();
                                  }
                                },
                              ),
                            ),
                    ),
                  ),
                  PetPerch(
                    kind: PerchKind.banner,
                    child: SmoothSize(
                      duration: AppMotion.of(context, AppMotion.standard),
                      curve: AppMotion.std,
                      alignment: Alignment.bottomCenter,
                      child: connected ? const _BalanceBannerSlot() : const SizedBox(width: double.infinity),
                    ),
                  ),
                  // Safe mode / trial banner; draws nothing otherwise.
                  const PetPerch(
                    kind: PerchKind.banner,
                    child: SafeModeBanner(padding: EdgeInsets.only(bottom: 8)),
                  ),
                  const PetPerch(
                    kind: PerchKind.banner,
                    child: RootMaintenanceBanner(padding: EdgeInsets.only(bottom: 8)),
                  ),
                  PetPerch(
                    kind: PerchKind.banner,
                    child: SmoothSize(
                      duration: AppMotion.of(context, AppMotion.standard),
                      curve: AppMotion.std,
                      alignment: Alignment.bottomCenter,
                      child: connected && sessionId != null
                          ? UnknownResultsBanner(sessionId: sessionId, padding: const EdgeInsets.only(bottom: 8))
                          : const SizedBox(width: double.infinity),
                    ),
                  ),
                  SmoothSize(
                    duration: AppMotion.of(context, AppMotion.standard),
                    curve: AppMotion.std,
                    alignment: Alignment.bottomCenter,
                    child: sessionId != null && !readOnly
                        ? PhoneSkillBanner(sessionId: sessionId, padding: const EdgeInsets.only(bottom: 8))
                        : const SizedBox(width: double.infinity),
                  ),
                  SmoothSize(
                    duration: AppMotion.of(context, AppMotion.standard),
                    curve: AppMotion.std,
                    alignment: Alignment.bottomLeft,
                    child: switch (pillsInCapsules ? null : composerPills) {
                      final pill? => Padding(
                        padding: const EdgeInsets.only(bottom: 8),
                        child: Align(
                          alignment: Alignment.centerLeft,
                          child: PetPerch(kind: PerchKind.banner, child: pill),
                        ),
                      ),
                      null => const SizedBox(width: double.infinity),
                    },
                  ),
                  // The status bars as one deck: the todo and
                  // goal bars (official input dock), the
                  // activity strip, a plugin's status line;
                  // each zero high when empty. Folded, they take
                  // one row (dock_stack.dart). They fold away
                  // while a phone on its side types.
                  DockAside(
                    aside: typing,
                    child: BackdropGroup(
                      child: DockStack(
                        cards: [
                          ...nativeDockSlots(sessionId: sessionId, backend: 'dsh', visible: !readOnly),
                          if (sessionId != null) ...[
                            TimelineDockSlot(sessionId: sessionId),
                            TodoDockSlot(sessionId: sessionId),
                            GoalDockSlot(sessionId: sessionId),
                            ActivityStripSlot(
                              sessionId: sessionId,
                              onTap: () => _openRunningTrajectory(sessionId),
                              // The todo bar shows it, unless it is folded behind the strip.
                              todoProgress: ref.watch(dockFoldedProvider),
                            ),
                          ],
                          // It gives the activity strip its place while a reply generates.
                          if (!readOnly) ComposerStripSlot(sessionId: sessionId, visible: !running),
                        ],
                        accessory: pillsBesideStrip
                            ? _stripRisk(sessionId, autoApprove: chat?.autoApprove ?? false)
                            : null,
                      ),
                    ),
                  ),
                  // The capsules (ui.json's and plugins'), led
                  // by the chat's pills; they step aside while a
                  // reply generates; nothing at all without any.
                  if (!readOnly)
                    DockAside(
                      aside: typing,
                      child: NativeComposerBar(
                        sessionId: sessionId,
                        visible: !running,
                        leading: pillsInCapsules ? composerPills : null,
                        strip: false,
                      ),
                    ),
                  if (_preparedPhoneSkill case final prepared?)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 8),
                      child: GlassSurface(
                        tier: GlassTier.card,
                        borderRadius: AppShape.radiusLg,
                        padding: const EdgeInsets.all(14),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(l10n.phoneSkillReplayReview, style: Theme.of(context).textTheme.titleSmall),
                            const SizedBox(height: 6),
                            SelectableText(prepared.text, style: Theme.of(context).textTheme.bodyMedium),
                            const SizedBox(height: 10),
                            Row(
                              mainAxisAlignment: MainAxisAlignment.end,
                              children: [
                                TextButton(
                                  onPressed: _phoneSkillSending ? null : () => setState(_dropPreparedPhoneSkill),
                                  child: Text(l10n.commonClose),
                                ),
                                const SizedBox(width: 8),
                                FilledButton(
                                  onPressed: _phoneSkillSending || readOnly || !connected ? null : _sendPhoneSkill,
                                  child: Text(l10n.phoneSkillReplayQueue),
                                ),
                              ],
                            ),
                          ],
                        ),
                      ),
                    ),
                  if (readOnly)
                    const ReadOnlyBar()
                  else
                    PetCover(
                      active:
                          _sendToolbar != null &&
                          connected &&
                          (chat?.running ?? false) &&
                          AppMotion.dynamicToolbar(context),
                      child: ExpandableToolbar(
                        expanded:
                            _sendToolbar != null &&
                            connected &&
                            (chat?.running ?? false) &&
                            AppMotion.dynamicToolbar(context),
                        expandUpward: true,
                        gap: 8,
                        tapGroupId: _composerGroup,
                        decoratePanel: false,
                        deferEscapeToFocus: _focus,
                        onDismiss: _dismissSendToolbar,
                        panel: SendModeToolbar(onPick: _pickSendToolbarMode, onDictate: _dictateMore),
                        bar: Composer(
                          // Same-host reconnects must not detach an active hold or its editor.
                          key: ValueKey((host, sessionId)),
                          fullscreen: _fullscreenDraft,
                          onFullscreenChanged: _setDraftEditor,
                          hardwareEnterSends: ref.watch(settingsProvider.select((s) => s.hardwareEnterSends)),
                          // The send sound plays from _send, once the message has gone.
                          sendSound: false,
                          controller: _input,
                          groupId: _composerGroup,
                          // The page's context: Scaffold drops the keyboard inset below.
                          maxLines: Composer.linesFor(context),
                          focusNode: _focus,
                          connected: connected,
                          running: chat?.running ?? false,
                          stopping: chat?.stopping ?? false,
                          sessionReady: chat?.controlReady ?? true,
                          busy: _creating != null || _syncWait != null,
                          // The header, the tool row and the strip
                          // already say an approval waits: the hint
                          // stays the plain one.
                          waiting: approval != null || question != null,
                          modeLabel: question == null
                              ? null
                              : answerInComposer
                              ? l10n.chatAnswerMode
                              : l10n.chatMessageMode,
                          waitHint: approval != null
                              ? null
                              : answerInComposer
                              ? l10n.chatAnswerHint
                              : question != null
                              ? l10n.commonWaitingAnswer
                              : null,
                          placeholder: generate == null
                              ? null
                              : _editing && !generate.isVideo
                              ? l10n.mediaHintEdit
                              : generate.isVideo
                              ? l10n.mediaHintVideo
                              : l10n.mediaHintImage,
                          onSend: _send,
                          onSendOptions: chat?.controlReady ?? true ? _sendOptions : null,
                          voice: _voice,
                          onKeyEvent: _composerKey,
                          onContentInserted: connected ? _pasteContent : null,
                          onDesktopPaste: isDesktop && connected ? _pasteDesktop : null,
                          hasDesktopClipboardAttachment:
                              isDesktop && connected ? () => ref.read(desktopClipboardProvider).hasAttachment() : null,
                          onStop: _stop,
                          hasAttachments: _drafts.isNotEmpty,
                          enhance: PromptEnhanceButton(
                            controller: _input,
                            phase: enhanceState.phase,
                            undoResult: enhanceState.result,
                            connected: connected,
                            // 增强是桥的一次独立调用，不参与会话的发送/同步状态：
                            // 回复生成中、会话同步中都应当照常可用。只有真正的连接
                            // 建立（connected）才决定能不能点。
                            ready: true,
                            onEnhance: () => _enhancePrompt(
                              sessionId,
                              sessionId == null ? pendingModel : chat?.model,
                            ),
                            onCancel: _cancelEnhance,
                            onUndo: _undoEnhance,
                          ),
                          leading: TextFieldTapRegion(
                            groupId: _composerGroup,
                            child: AttachButton(
                              onPressed: connected ? _attach : null,
                              onExpand: _creating == null && _syncWait == null ? () => _setDraftEditor(true) : null,
                              contextFraction: contextFraction,
                            ),
                          ),
                          keyboardInset: MediaQuery.viewInsetsOf(context).bottom,
                          footer: viewport.composerOpens && !isChild
                              ? ComposerModelPill(
                                  selection: sessionId == null ? pendingModel : chat?.model,
                                  onSelected: _modelTarget(),
                                )
                              : null,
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
                            attachments: _drafts.isEmpty
                                ? null
                                : ComposerTray(
                                    items: _drafts,
                                    onRemove: _removeDraft,
                                    labels: frameLabels(generate, generateModel, _drafts.length),
                                  ),
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
    final droppable = DesktopDropOverlay(
      enabled: connected && !readOnly,
      imagesOnly: !canStageFiles(ref.read(activeConnectionProvider).value, host),
      onDrop: (paths) => unawaited(_dropFiles(paths)),
      child: screen,
    );
    return UiTrace(scope: 'chat', child: droppable);
  }

  /// What sits on the composer's top-left edge: 「自动允许中 ×」 while this
  /// client allows everything, else 「⚠ 完全权限 ›」 for a conversation looser
  /// than 工作区内修改 (unless [risk] is false: they are beside the activity
  /// strip), then the generation mode's capsule; nothing otherwise.
  Widget? _composerPills(String? sessionId, {required bool autoApprove, GenerateParams? generate, bool risk = true}) {
    final capsule = generate == null
        ? null
        : GenerateCapsule(params: generate, onTap: () => _openGenerateSheet(generate), onExit: _exitGenerate);
    Widget? pill;
    if (!risk) {
      // Beside the activity strip ([_stripRisk]).
    } else if (sessionId != null && autoApprove) {
      pill = AutoApprovePill(onDisable: () => ref.read(chatProvider(sessionId).notifier).setAutoApprove(false));
    } else if (sessionId != null) {
      final risky = ref.watch(sessionModesProvider(sessionId).select((m) => m.risky ? m.preset : null));
      if (risky != null) {
        // Beside the mode capsule it shrinks to its ⚠ (§4.2).
        pill = PermissionPill(
          preset: risky,
          compact: capsule != null,
          onTap: () => unawaited(showPermissionSheet(context, sessionId)),
        );
      }
    }
    if (capsule == null) return pill;
    if (pill == null) return capsule;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        pill,
        const SizedBox(width: GenerateCapsuleMetrics.gap),
        Flexible(child: capsule),
      ],
    );
  }

  /// 「自动允许中」/「完全权限」 beside the activity strip while a reply generates.
  Widget? _stripRisk(String sessionId, {required bool autoApprove}) {
    if (autoApprove) {
      return StripRiskChip.autoApprove(
        context,
        onDisable: () => ref.read(chatProvider(sessionId).notifier).setAutoApprove(false),
      );
    }
    final risky = ref.watch(sessionModesProvider(sessionId).select((m) => m.risky ? m.preset : null));
    if (risky == null) return null;
    return StripRiskChip.permission(
      context,
      preset: risky,
      onTap: () => unawaited(showPermissionSheet(context, sessionId)),
    );
  }

  /// A capsule or a plugin's `insert`: into the composer at the caret as a
  /// word of its own, focused. Never sent.
  void _insertText(String text) {
    _input.value = insertComposerToken(_input.value, text);
    _focus.requestFocus();
  }

  /// The activity strip: the running turn's trajectory.
  void _openRunningTrajectory(String sessionId) {
    final turn = ref.read(chatProvider(sessionId)).runningTurn?.turn;
    if (turn == null) return;
    showTrajectorySheet(context, sessionId: sessionId, turn: turn);
  }

  static HeaderStatus _localOfflineStatus({required bool starting, required bool connecting, String? idleLabel}) {
    if (starting) return HeaderStatus(StatusTone.busy, appL10n.chatStarting);
    return connecting
        ? HeaderStatus(StatusTone.busy, appL10n.chatConnecting)
        : HeaderStatus(StatusTone.idle, idleLabel ?? appL10n.commonNotConnected);
  }

  static HeaderStatus? _sessionStatus({
    required bool remote,
    required bool streamLost,
    required bool syncing,
    required DshConnectionState? connection,
    required bool running,
    required bool stopping,
    required String? waiting,
    String? spoken,
  }) {
    final disconnected = remote ? appL10n.stateChatSyncInterrupted : appL10n.chatDisconnected;
    if (streamLost) return HeaderStatus(StatusTone.error, disconnected);
    switch (connection) {
      case DshConnectionState.reconnecting || DshConnectionState.connecting:
        return remote
            ? HeaderStatus(StatusTone.busy, appL10n.stateChatSynchronizing)
            : HeaderStatus(StatusTone.warn, appL10n.chatReconnecting);
      case DshConnectionState.unauthorized || DshConnectionState.closed:
        return HeaderStatus(StatusTone.error, disconnected);
      default:
        break;
    }
    if (syncing) return HeaderStatus(StatusTone.busy, appL10n.stateChatSynchronizing);
    if (stopping) return HeaderStatus(StatusTone.busy, appL10n.commonStopping);
    if (waiting != null) {
      return HeaderStatus(StatusTone.warn, waiting, spoken: spoken);
    }
    if (running) {
      return HeaderStatus(StatusTone.busy, appL10n.chatGenerating, spoken: spoken);
    }
    return null;
  }
}

/// The chat screen's composer, lent to plugin controls and capsules.
class _ChatComposerHost implements NativeAttachmentComposerHost, NativeBackendComposerHost {
  _ChatComposerHost(this._state);

  final _ChatScreenState _state;

  @override
  String? get sessionId => _state.ref.read(currentSessionProvider);

  @override
  String get backend => 'dsh';

  @override
  Object get draftOwner => _state._draftScope;

  @override
  String get draft => _state._input.text;

  @override
  void insert(String text) => _state._insertText(text);

  @override
  void attach(List<DraftAttachment> drafts) => _state._addPluginDrafts(drafts);

  @override
  String? replyMessageId(Object item) {
    final sid = sessionId;
    if (sid == null || item is! AssistantChatItem) return null;
    return _state.ref.read(chatProvider(sid).notifier).replyMessageId(item);
  }

  @override
  String? userMessageId(Object item) {
    final sid = sessionId;
    if (sid == null || item is! UserChatItem) return null;
    return _state.ref.read(chatProvider(sid).notifier).userMessageId(item);
  }

  @override
  BuildContext? get context => _state.mounted ? _state.context : null;
}

/// 低余额横幅的位置:没有要说的时候是零高。
class _BalanceBannerSlot extends ConsumerWidget {
  const _BalanceBannerSlot();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final show = ref.watch(balanceProvider.select((b) => b.showBanner));
    if (!show) return const SizedBox(width: double.infinity);
    return const Padding(padding: EdgeInsets.only(bottom: 8), child: LowBalanceBanner());
  }
}

/// Strips outer padding and keyboard viewInsets for [PluginOverlayLayer] inside
/// its own build scope so [ChatScreen.build] does not subscribe to [MediaQuery.of].
class _ZeroInsetPluginOverlay extends StatelessWidget {
  const _ZeroInsetPluginOverlay({required this.sessionId});

  final String? sessionId;

  @override
  Widget build(BuildContext context) => ClipRect(
    child: MediaQuery(
      // The layout already reserves the native chrome and keyboard.
      data: MediaQuery.of(context).copyWith(padding: EdgeInsets.zero, viewInsets: EdgeInsets.zero),
      child: PluginOverlayLayer(sessionId: sessionId),
    ),
  );
}

/// Captures the exact draft & connection ownership when opening the send-mode menu.
class _SendToolbarIntent {
  const _SendToolbarIntent({
    required this.scope,
    required this.sessionId,
    required this.client,
    required this.generation,
    required this.readyNumber,
    required this.text,
    required this.drafts,
    required this.quote,
  });

  final Object scope;
  final String sessionId;
  final DshClient? client;
  final MuxGeneration? generation;
  final int? readyNumber;
  final String text;
  final List<DraftAttachment> drafts;
  final String? quote;
}
